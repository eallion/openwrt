#!/bin/bash
# ==============================================================================
# 独立模块公共辅助库（面向 ImmortalWrt 25.12 APK 体系与 GitHub Actions 诊断）
# 提供：
# 1. GitHub Actions ::warning / ::error 注解与标准错误提示
# 2. HTTP 下载/检查与限流（HTTP 403/429、x-ratelimit-remaining=0）、超时、404/5xx 诊断
# 3. GitHub Releases latest API 与 Releases 重定向 / expanded_assets 回退解析
# 4. apk 工具定位、apk adbdump 规范包名解析、本地签名 packages.adb 条件更新
# ==============================================================================

LAST_HTTP_CODE=""
LAST_HTTP_REASON=""
GITHUB_LATEST_TAG=""
GITHUB_ASSETS_URLS=""
IMMORTALWRT_PKG_NAME=""

_gha_sanitize() {
    printf '%s' "$1" | tr '\r\n' '  ' | sed 's/[[:space:]]\+/ /g; s/^ //; s/ $//'
}

gha_warn() {
    local file="$1"
    local title
    local msg
    title=$(_gha_sanitize "$2")
    msg=$(_gha_sanitize "$3")
    echo "警告 [${title}]: ${msg}" >&2
    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        printf '::warning file=%s,title=%s::%s\n' "$file" "$title" "$msg"
    fi
}

gha_error() {
    local file="$1"
    local title
    local msg
    title=$(_gha_sanitize "$2")
    msg=$(_gha_sanitize "$3")
    echo "错误 [${title}]: ${msg}" >&2
    if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        printf '::error file=%s,title=%s::%s\n' "$file" "$title" "$msg"
    fi
}

_classify_http_error() {
    local url="$1"
    local http_code="$2"
    local hdr_file="$3"
    local body_file="${4:-}"

    case "$http_code" in
        403|429)
            if [[ "$url" == https://api.github.com/* ]] && {
                { [ -n "$body_file" ] && grep -qi 'rate limit' "$body_file" 2>/dev/null; } ||
                grep -qi '^x-ratelimit-remaining:[[:space:]]*0' "$hdr_file" 2>/dev/null
            }; then
                local reset_ts=""
                reset_ts=$(grep -i '^x-ratelimit-reset:' "$hdr_file" 2>/dev/null | head -n1 | awk -F: '{gsub(/[^0-9]/,"",$2); print $2}' || true)
                if [ -n "$reset_ts" ]; then
                    LAST_HTTP_REASON="GitHub API 触发限流 (HTTP ${http_code}，可能为 Runner 共享出口 IP 配额耗尽，reset=${reset_ts}，URL=${url})"
                else
                    LAST_HTTP_REASON="GitHub API 触发限流 (HTTP ${http_code}，可能为 Runner 共享出口 IP 配额耗尽，URL=${url})"
                fi
            elif [ "$http_code" = "429" ]; then
                LAST_HTTP_REASON="目标服务器请求过于频繁触发限流 (HTTP 429，URL=${url})"
            else
                LAST_HTTP_REASON="目标服务器拒绝访问 (HTTP 403，可能触发限流、风控或权限受限，URL=${url})"
            fi
            ;;
        404)
            LAST_HTTP_REASON="目标资源不存在 (HTTP 404，可能上游已变更文件名或移除该版本，URL=${url})"
            ;;
        5??)
            LAST_HTTP_REASON="目标服务器或上游网关异常 (HTTP ${http_code}，URL=${url})"
            ;;
        *)
            LAST_HTTP_REASON="HTTP 请求异常 (HTTP ${http_code:-unknown}，URL=${url})"
            ;;
    esac
}

http_fetch_to_file() {
    local url="$1"
    local dest="$2"
    local hdr_file
    hdr_file=$(mktemp)
    LAST_HTTP_CODE=""
    LAST_HTTP_REASON=""

    local -a curl_args=(
        -sSL
        --connect-timeout 15
        --max-time 180
        -D "$hdr_file"
        -o "$dest"
        -w '%{http_code}'
    )
    if [[ "$url" == https://api.github.com/* ]] && [ -n "${GITHUB_TOKEN:-}" ]; then
        curl_args+=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
    fi

    local http_code=""
    local curl_rc=0
    http_code=$(curl "${curl_args[@]}" "$url" 2>"${hdr_file}.err") || curl_rc=$?
    LAST_HTTP_CODE="$http_code"

    if [ "$curl_rc" -ne 0 ]; then
        local curl_err=""
        curl_err=$(tr '\r\n' '  ' < "${hdr_file}.err" | sed 's/[[:space:]]\+/ /g; s/[[:space:]]$//')
        rm -f "$hdr_file" "${hdr_file}.err"
        if [ "$curl_rc" -eq 28 ]; then
            LAST_HTTP_REASON="网络请求超时 (${url}): ${curl_err}"
        else
            LAST_HTTP_REASON="网络连接或传输失败 (curl exit=${curl_rc}, URL=${url}): ${curl_err}"
        fi
        return 1
    fi

    case "$http_code" in
        2??)
            rm -f "$hdr_file" "${hdr_file}.err"
            if [ ! -s "$dest" ]; then
                LAST_HTTP_REASON="服务端返回 HTTP ${http_code} 但响应体为空 (${url})"
                return 1
            fi
            return 0
            ;;
        *)
            _classify_http_error "$url" "$http_code" "$hdr_file" "$dest"
            rm -f "$hdr_file" "${hdr_file}.err"
            return 1
            ;;
    esac
}

http_check_head() {
    local url="$1"
    local hdr_file
    hdr_file=$(mktemp)
    LAST_HTTP_CODE=""
    LAST_HTTP_REASON=""

    local http_code=""
    local curl_rc=0
    http_code=$(curl -sSLI --connect-timeout 15 --max-time 60 -D "$hdr_file" -o /dev/null -w '%{http_code}' "$url" 2>"${hdr_file}.err") || curl_rc=$?
    LAST_HTTP_CODE="$http_code"

    if [ "$curl_rc" -ne 0 ]; then
        local curl_err=""
        curl_err=$(tr '\r\n' '  ' < "${hdr_file}.err" | sed 's/[[:space:]]\+/ /g; s/[[:space:]]$//')
        rm -f "$hdr_file" "${hdr_file}.err"
        LAST_HTTP_REASON="HEAD 探测连接失败 (curl exit=${curl_rc}, URL=${url}): ${curl_err}"
        return 1
    fi

    case "$http_code" in
        2??)
            rm -f "$hdr_file" "${hdr_file}.err"
            return 0
            ;;
        *)
            _classify_http_error "$url" "$http_code" "$hdr_file"
            rm -f "$hdr_file" "${hdr_file}.err"
            return 1
            ;;
    esac
}

resolve_github_latest_release() {
    local repo="$1"
    local caller_file="$2"
    local label="$3"
    local api_url="https://api.github.com/repos/${repo}/releases/latest"
    local api_tmp assets_tmp hdr_file

    GITHUB_LATEST_TAG=""
    GITHUB_ASSETS_URLS=""
    api_tmp=$(mktemp)

    if http_fetch_to_file "$api_url" "$api_tmp"; then
        GITHUB_LATEST_TAG=$(grep -m1 '"tag_name"' "$api_tmp" | cut -d '"' -f 4 || true)
        GITHUB_ASSETS_URLS=$(grep '"browser_download_url"' "$api_tmp" | cut -d '"' -f 4 || true)
        rm -f "$api_tmp"
        if [ -n "$GITHUB_ASSETS_URLS" ]; then
            return 0
        fi
        gha_warn "$caller_file" "${label} GitHub API 未返回资产列表" "API 返回 200 但未匹配到任何资产链接，尝试通过 Releases 网页回退解析 (${api_url})"
    else
        rm -f "$api_tmp"
        gha_warn "$caller_file" "${label} GitHub API 异常，已切换回退" "${LAST_HTTP_REASON}；正在改用 Releases 网页解析"
    fi

    # 回退通道：解析 releases/latest 302 重定向与 expanded_assets 片段
    hdr_file=$(mktemp)
    local meta="" curl_rc=0
    meta=$(curl -sSLI --connect-timeout 15 --max-time 60 -D "$hdr_file" -o /dev/null -w '%{http_code}\t%{url_effective}' "https://github.com/${repo}/releases/latest" 2>"${hdr_file}.err") || curl_rc=$?

    if [ "$curl_rc" -ne 0 ]; then
        local curl_err=""
        curl_err=$(tr '\r\n' '  ' < "${hdr_file}.err" | sed 's/[[:space:]]\+/ /g; s/[[:space:]]$//')
        LAST_HTTP_REASON="Releases 页面重定向解析失败 (curl exit=${curl_rc}, repo=${repo}): ${curl_err}"
        rm -f "$hdr_file" "${hdr_file}.err"
        return 1
    fi

    local redir_code effective_url
    redir_code=$(printf '%s' "$meta" | cut -f1)
    effective_url=$(printf '%s' "$meta" | cut -f2)
    LAST_HTTP_CODE="$redir_code"

    case "$redir_code" in
        2??)
            rm -f "$hdr_file" "${hdr_file}.err"
            ;;
        *)
            _classify_http_error "https://github.com/${repo}/releases/latest" "$redir_code" "$hdr_file"
            rm -f "$hdr_file" "${hdr_file}.err"
            return 1
            ;;
    esac

    effective_url="${effective_url%/}"
    GITHUB_LATEST_TAG="${effective_url##*/}"
    if [ -z "$GITHUB_LATEST_TAG" ] || [ "$GITHUB_LATEST_TAG" = "latest" ]; then
        LAST_HTTP_REASON="未能从 Releases 重定向地址解析出最新版本号 tag (effective_url=${effective_url})"
        return 1
    fi

    assets_tmp=$(mktemp)
    local expanded_url="https://github.com/${repo}/releases/expanded_assets/${GITHUB_LATEST_TAG}"
    if http_fetch_to_file "$expanded_url" "$assets_tmp"; then
        local paths
        paths=$(grep -oE "/${repo}/releases/download/[^/\"[:space:]>]+/[^/\"[:space:]>]+" "$assets_tmp" | sort -u || true)
        if [ -n "$paths" ]; then
            GITHUB_ASSETS_URLS=$(printf '%s\n' "$paths" | sed 's|^|https://github.com|')
        fi
    else
        gha_warn "$caller_file" "${label} expanded_assets 获取异常" "$LAST_HTTP_REASON"
    fi
    rm -f "$assets_tmp"
    return 0
}

locate_apk_bin() {
    local caller_file="$1"
    APK_BIN="$(command -v apk || true)"
    if [ -z "$APK_BIN" ] && [ -x /home/build/immortalwrt/staging_dir/host/bin/apk ]; then
        APK_BIN="/home/build/immortalwrt/staging_dir/host/bin/apk"
    elif [ -z "$APK_BIN" ] && [ -x ./staging_dir/host/bin/apk ]; then
        APK_BIN="./staging_dir/host/bin/apk"
    fi

    if [ -z "$APK_BIN" ]; then
        gha_error "$caller_file" "缺少 apk 工具" "未找到 apk 可执行文件（请在 OpenWrt 25.12 ImageBuilder 容器环境中运行）"
        exit 1
    fi
}

get_canonical_apk_name() {
    local apk_bin="$1"
    local apk_file="$2"
    local adb_json
    adb_json=$("$apk_bin" adbdump --format json "$apk_file") || return 1
    printf '%s' "$adb_json" | python3 -c "
import json, sys
data = json.load(sys.stdin)
info = data['info']
name = info['name'].strip()
version = info['version'].strip()
if not name or not version:
    raise ValueError('missing name or version')
print(f'{name}-{version}.apk')
"
}

fetch_github_content_file() {
    local repo="$1"
    local ref="$2"
    local path="$3"
    local dest="$4"
    local api_url="https://api.github.com/repos/${repo}/contents/${path}?ref=${ref}"
    local tmp
    tmp=$(mktemp)
    if ! http_fetch_to_file "$api_url" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if ! python3 - "$tmp" "$dest" <<'PY'
import base64
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)
if data.get("encoding") != "base64" or not data.get("content"):
    raise SystemExit(1)
with open(sys.argv[2], "wb") as out:
    out.write(base64.b64decode(data["content"]))
PY
    then
        LAST_HTTP_REASON="GitHub Contents API 返回内容无法解码 (${api_url})"
        rm -f "$tmp" "$dest"
        return 1
    fi
    rm -f "$tmp"
    return 0
}

build_luci_i18n_apk() {
    local apk_bin="$1"
    local output_apk="$2"
    local pkg_name="$3"
    local pkg_ver="$4"
    local domain="$5"
    local po_file="$6"
    local depends_pkg="$7"
    local license="$8"
    local helper_script="$9"
    local stage_dir="${10}"

    mkdir -p "${stage_dir}/usr/lib/lua/luci/i18n"
    python3 "$helper_script" "$po_file" "${stage_dir}/usr/lib/lua/luci/i18n/${domain}.zh-cn.lmo"
    "$apk_bin" mkpkg \
        --info "name:${pkg_name}" \
        --info "version:${pkg_ver}" \
        --info "description:Chinese (Simplified) translations for ${depends_pkg}" \
        --info "arch:noarch" \
        --info "license:${license}" \
        --info "depends:${depends_pkg}" \
        --files "$stage_dir" \
        --output "$output_apk"
}

update_local_pkg_index() {
    local apk_bin="$1"
    local pkg_dir="$2"
    if [ -f /home/build/immortalwrt/keys/local-private-key.pem ]; then
        echo "正在为 packages 目录生成/更新已签名 APK 索引数据库 (packages.adb)..."
        (cd "$pkg_dir" && "$apk_bin" mkndx \
            --keys-dir /home/build/immortalwrt/keys \
            --sign /home/build/immortalwrt/keys/local-private-key.pem \
            --allow-untrusted \
            -o packages.adb *.apk)
        echo "APK 索引数据库更新完成"
    else
        rm -f "${pkg_dir}/packages.adb"
    fi
}

fetch_immortalwrt_pkg_filename() {
    local feed_url="$1"
    local pattern="$2"
    local html_tmp
    IMMORTALWRT_PKG_NAME=""
    html_tmp=$(mktemp)
    if http_fetch_to_file "${feed_url}/" "$html_tmp"; then
        IMMORTALWRT_PKG_NAME=$(grep -oE "href=\"(\./)?${pattern}\"" "$html_tmp" | head -n1 | cut -d '"' -f 2 | sed 's|^\./||' || true)
        rm -f "$html_tmp"
        [ -n "$IMMORTALWRT_PKG_NAME" ] && return 0
        LAST_HTTP_REASON="源目录 ${feed_url}/ 中未匹配到文件模式 ${pattern}"
        return 1
    fi
    rm -f "$html_tmp"
    return 1
}
