#!/bin/bash
# ==============================================================================
# AppFlow 每应用流量统计独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 VolanticSystems/luci-app-appflow 官方 Releases latest 获取：
#    - 主程序 APK：luci-app-appflow
#    - 可选品牌图标包 APK：luci-app-appflow-icons
#    - 可选简体中文语言包 APK：luci-i18n-appflow-zh-cn（上游发布后自动启用）
# 2. 通过 apk adbdump 读取包内真实 name 与 version，按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/（依赖解析由 ImageBuilder 完成）
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/appflow.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 AppFlow 模块准备工作 (25.12 APK) ==="

REPO="VolanticSystems/luci-app-appflow"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/appflow-download"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

if ! resolve_github_latest_release "$REPO" "$SELF_FILE" "AppFlow"; then
    gha_error "$SELF_FILE" "AppFlow Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${REPO} 最新版本}"
    exit 1
fi

if [ -z "$GITHUB_LATEST_TAG" ]; then
    gha_error "$SELF_FILE" "AppFlow Release 版本解析失败" "无法从 ${REPO} 解析最新 Release tag"
    exit 1
fi

RELEASE_TAG="$GITHUB_LATEST_TAG"

find_asset_url() {
    local pattern="$1"
    if [ -n "$GITHUB_ASSETS_URLS" ]; then
        printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E "$pattern" | head -n1 || true
    fi
}

fetch_asset() {
    local url="$1"
    local dest="$2"
    local label="$3"
    echo "正在下载 ${label}: ${url}"
    if ! http_fetch_to_file "$url" "$dest"; then
        gha_error "$SELF_FILE" "${label}下载失败" "$LAST_HTTP_REASON"
        exit 1
    fi
}

MAIN_APK_URL=$(find_asset_url '/luci-app-appflow-[0-9][^/]*\.apk$')
ICONS_APK_URL=$(find_asset_url '/luci-app-appflow-icons-[0-9][^/]*\.apk$')
I18N_APK_URL=$(find_asset_url '/luci-i18n-appflow-zh-cn-[0-9][^/]*\.apk$')

if [ -z "$MAIN_APK_URL" ]; then
    gha_error "$SELF_FILE" "AppFlow APK 下载地址解析失败" "未在 ${REPO} (${RELEASE_TAG}) 找到 luci-app-appflow APK 资产"
    exit 1
fi
if [ -z "$ICONS_APK_URL" ]; then
    gha_error "$SELF_FILE" "AppFlow 图标包下载地址解析失败" "未在 ${REPO} (${RELEASE_TAG}) 找到 luci-app-appflow-icons APK 资产"
    exit 1
fi

MAIN_APK_FILE="${TMP_DIR}/$(basename "$MAIN_APK_URL")"
ICONS_APK_FILE="${TMP_DIR}/$(basename "$ICONS_APK_URL")"

fetch_asset "$MAIN_APK_URL" "$MAIN_APK_FILE" "AppFlow 主程序 APK"
fetch_asset "$ICONS_APK_URL" "$ICONS_APK_FILE" "AppFlow 图标包 APK"

MAIN_CANONICAL=$(get_canonical_apk_name "$APK_BIN" "$MAIN_APK_FILE")
if [ -z "$MAIN_CANONICAL" ]; then
    gha_error "$SELF_FILE" "AppFlow APK 元数据解析失败" "无法从 $(basename "$MAIN_APK_FILE") 读取包名或版本号"
    exit 1
fi
APPFLOW_VER="${MAIN_CANONICAL#luci-app-appflow-}"
APPFLOW_VER="${APPFLOW_VER%.apk}"

I18N_APK_FILE=""
if [ -n "$I18N_APK_URL" ]; then
    I18N_APK_FILE="${TMP_DIR}/$(basename "$I18N_APK_URL")"
    fetch_asset "$I18N_APK_URL" "$I18N_APK_FILE" "AppFlow 中文语言包 APK"
else
    echo "上游 Release 暂未提供 luci-i18n-appflow-zh-cn APK，使用仓库 po/zh_Hans/appflow.po 本地编译"
    PO_FILE="${TMP_DIR}/appflow.zh_Hans.po"
    if ! fetch_github_content_file "$REPO" "$RELEASE_TAG" "po/zh_Hans/appflow.po" "$PO_FILE"; then
        gha_error "$SELF_FILE" "AppFlow 中文翻译源文件下载失败" "${LAST_HTTP_REASON:-无法从 ${REPO} 获取 po/zh_Hans/appflow.po}"
        exit 1
    fi
    I18N_APK_FILE="${TMP_DIR}/luci-i18n-appflow-zh-cn-${APPFLOW_VER}.apk"
    build_luci_i18n_apk "$APK_BIN" "$I18N_APK_FILE" \
        "luci-i18n-appflow-zh-cn" "$APPFLOW_VER" "appflow" "$PO_FILE" \
        "luci-app-appflow" "Apache-2.0" "${SCRIPT_DIR}/po2lmo.py" "${TMP_DIR}/i18n-stage"
fi

rm -f "${PKG_DIR}"/luci-app-appflow-[0-9]*.apk "${PKG_DIR}"/luci-app-appflow-icons-*.apk "${PKG_DIR}"/luci-i18n-appflow-zh-cn-*.apk

copy_canonical_apk() {
    local pkg_name="$1"
    local apk_file="$2"
    local canonical_name
    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$apk_file")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "AppFlow APK 元数据解析失败" "无法从 $(basename "$apk_file") 读取包名或版本号"
        exit 1
    fi
    case "$canonical_name" in
        "${pkg_name}-"[0-9]*.apk) ;;
        *)
            gha_error "$SELF_FILE" "AppFlow APK 包名不匹配" "期望 ${pkg_name}，实际为 ${canonical_name}"
            exit 1
            ;;
    esac
    cp -v "$apk_file" "${PKG_DIR}/${canonical_name}"
}

copy_canonical_apk "luci-app-appflow" "$MAIN_APK_FILE"
copy_canonical_apk "luci-app-appflow-icons" "$ICONS_APK_FILE"
copy_canonical_apk "luci-i18n-appflow-zh-cn" "$I18N_APK_FILE"

rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== AppFlow 模块准备完成（${RELEASE_TAG}） ==="
