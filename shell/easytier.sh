#!/bin/bash
# ==============================================================================
# EasyTier 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 EasyTier/luci-app-easytier 官方 Releases latest 获取最新的 x86_64 SNAPSHOT
#    APK 安装包合辑 (EasyTier-<tag>-x86_64-SNAPSHOT.zip)，支持 API 与网页重定向双通道回退
# 2. 解压并剔除冲突的 *noweb* 包，通过 apk adbdump 按 <name>-<version>.apk 规范
#    重命名后注入 /home/build/immortalwrt/packages/
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/easytier.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 EasyTier 模块准备工作 (25.12 APK) ==="

REPO="EasyTier/luci-app-easytier"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/easytier-download"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "${TMP_DIR}/unpack"

EASYTIER_ZIP_URL=""
if ! resolve_github_latest_release "$REPO" "$SELF_FILE" "EasyTier"; then
    gha_error "$SELF_FILE" "EasyTier Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${REPO} 最新版本}"
    exit 1
fi

if [ -n "$GITHUB_ASSETS_URLS" ]; then
    EASYTIER_ZIP_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -iE 'x86_64.*SNAPSHOT\.zip$' | head -n1 || true)
fi

if [ -z "$EASYTIER_ZIP_URL" ] && [ -n "$GITHUB_LATEST_TAG" ]; then
    CANDIDATE_URL="https://github.com/${REPO}/releases/download/${GITHUB_LATEST_TAG}/EasyTier-${GITHUB_LATEST_TAG}-x86_64-SNAPSHOT.zip"
    if http_check_head "$CANDIDATE_URL"; then
        EASYTIER_ZIP_URL="$CANDIDATE_URL"
    else
        gha_warn "$SELF_FILE" "EasyTier 直链 HEAD 探测失败" "$LAST_HTTP_REASON"
    fi
fi

if [ -z "$EASYTIER_ZIP_URL" ]; then
    gha_error "$SELF_FILE" "EasyTier 下载地址解析失败" "未在 ${REPO} (${GITHUB_LATEST_TAG:-unknown}) 找到 x86_64 SNAPSHOT .zip 资产（最近错误: ${LAST_HTTP_REASON:-文件名不匹配}）"
    exit 1
fi

ZIP_FILE="${TMP_DIR}/easytier.zip"
echo "正在下载 EasyTier 25.12 APK 安装包合辑: $EASYTIER_ZIP_URL"
if ! http_fetch_to_file "$EASYTIER_ZIP_URL" "$ZIP_FILE"; then
    gha_error "$SELF_FILE" "EasyTier 压缩包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

if command -v unzip >/dev/null 2>&1; then
    if ! unzip -o -q "$ZIP_FILE" -d "${TMP_DIR}/unpack"; then
        gha_error "$SELF_FILE" "EasyTier 压缩包解压失败" "unzip 解压 ${ZIP_FILE} 失败，文件可能已损坏"
        exit 1
    fi
else
    if ! python3 -m zipfile -e "$ZIP_FILE" "${TMP_DIR}/unpack"; then
        gha_error "$SELF_FILE" "EasyTier 压缩包解压失败" "python3 zipfile 解压 ${ZIP_FILE} 失败，文件可能已损坏"
        exit 1
    fi
fi

# 排除 *noweb* 安装包，避免与完整版 easytier 产生 provider 冲突
find "${TMP_DIR}/unpack" -type f -name "*noweb*" -delete

# 清理旧版本同名包并按 <name>-<version>.apk 规范注入 packages 目录
rm -f "${PKG_DIR}"/easytier*.apk "${PKG_DIR}"/luci-app-easytier*.apk "${PKG_DIR}"/luci-i18n-easytier*.apk

COPIED_COUNT=0
while IFS= read -r -d '' apk_file; do
    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$apk_file")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "EasyTier APK 元数据解析失败" "无法从 $(basename "$apk_file") 读取包名或版本号"
        exit 1
    fi
    cp -v "$apk_file" "${PKG_DIR}/${canonical_name}"
    COPIED_COUNT=$((COPIED_COUNT + 1))
done < <(find "${TMP_DIR}/unpack" -type f -name "*.apk" -print0)

rm -rf "$TMP_DIR"

if [ "$COPIED_COUNT" -eq 0 ]; then
    gha_error "$SELF_FILE" "EasyTier 未提取到 APK" "压缩包中未提取到任何 .apk 文件 (${EASYTIER_ZIP_URL})"
    exit 1
fi

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== EasyTier 模块准备完成 ==="
