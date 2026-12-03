#!/bin/bash
# ==============================================================================
# Carbon 主题独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 mrjoechen/luci-theme-carbon 官方 Releases latest 获取：
#    - 主题包：luci-theme-carbon-*.apk (或 luci-theme-carbon_*.apk)
#    - 验签公钥：carbon-apk.pem (注入 /etc/apk/keys 供系统与在线升级验签)
# 2. 通过 apk adbdump 读取包内真实 name 与 version，按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/（解决上游发布文件名与包元数据
#    不一致导致的 package mentioned in index not found 问题）
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/carbon.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 Carbon 主题模块准备工作 (25.12 APK) ==="

REPO="mrjoechen/luci-theme-carbon"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/carbon-download"
FILES_DIR="files/etc/apk/keys"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

if ! resolve_github_latest_release "$REPO" "$SELF_FILE" "Carbon 主题"; then
    gha_error "$SELF_FILE" "Carbon Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${REPO} 最新版本}"
    exit 1
fi

THEME_APK_URL=""
KEY_URL=""
if [ -n "$GITHUB_ASSETS_URLS" ]; then
    THEME_APK_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '/luci-theme-carbon[-_][0-9][^/]*\.apk$' | head -n1 || true)
    if [ -z "$THEME_APK_URL" ]; then
        THEME_APK_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '/luci-theme-carbon\.apk$' | head -n1 || true)
    fi
    KEY_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '/carbon-apk\.pem$' | head -n1 || true)
fi

if [ -z "$THEME_APK_URL" ] && [ -n "$GITHUB_LATEST_TAG" ]; then
    THEME_APK_URL="https://github.com/${REPO}/releases/download/${GITHUB_LATEST_TAG}/luci-theme-carbon.apk"
fi
if [ -z "$KEY_URL" ] && [ -n "$GITHUB_LATEST_TAG" ]; then
    KEY_URL="https://github.com/${REPO}/releases/download/${GITHUB_LATEST_TAG}/carbon-apk.pem"
fi

if [ -z "$THEME_APK_URL" ]; then
    gha_error "$SELF_FILE" "Carbon 主题下载地址解析失败" "未在 ${REPO} (${GITHUB_LATEST_TAG:-unknown}) 找到 luci-theme-carbon APK 下载地址"
    exit 1
fi

THEME_APK_FILE="${TMP_DIR}/$(basename "$THEME_APK_URL")"
echo "正在下载 luci-theme-carbon APK: $THEME_APK_URL"
if ! http_fetch_to_file "$THEME_APK_URL" "$THEME_APK_FILE"; then
    gha_error "$SELF_FILE" "Carbon APK 下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

if [ -n "$KEY_URL" ]; then
    KEY_FILE="${TMP_DIR}/carbon-apk.pem"
    echo "正在下载 Carbon 验签公钥: $KEY_URL"
    if http_fetch_to_file "$KEY_URL" "$KEY_FILE"; then
        mkdir -p "$FILES_DIR"
        cp -v "$KEY_FILE" "${FILES_DIR}/carbon-apk.pem"
        if [ -d /home/build/immortalwrt/keys ]; then
            cp -v "$KEY_FILE" /home/build/immortalwrt/keys/carbon-apk.pem 2>/dev/null || true
        fi
    else
        gha_warn "$SELF_FILE" "Carbon 公钥下载失败" "${LAST_HTTP_REASON}（将继续安装主题 APK，但系统未预置该公钥）"
    fi
fi

THEME_CANONICAL_NAME=$(get_canonical_apk_name "$APK_BIN" "$THEME_APK_FILE")
if [ -z "$THEME_CANONICAL_NAME" ]; then
    gha_error "$SELF_FILE" "Carbon APK 元数据解析失败" "无法从下载的 luci-theme-carbon APK 解析包名或版本号"
    exit 1
fi

# 清理旧版本同名包并按 <name>-<version>.apk 规范复制到 packages 目录
rm -f "${PKG_DIR}"/luci-theme-carbon*.apk
cp -v "$THEME_APK_FILE" "${PKG_DIR}/${THEME_CANONICAL_NAME}"
rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== Carbon 主题模块准备完成 ==="
