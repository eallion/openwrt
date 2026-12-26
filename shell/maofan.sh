#!/bin/bash
# ==============================================================================
# MaoFan（猫点饭）主题与家庭网络仪表盘独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从 eallion/luci-theme-maofan 官方 Releases latest 获取：
#    - 三个已签名 APK：maofan-data、luci-app-maofan、luci-theme-maofan
#    - 校验清单：SHA256SUMS.txt
#    - 验签公钥：maofan-apk.pub（写入固件 /etc/apk/keys 与构建期 keys 目录）
#    - x86_64 静态 STUN 探测二进制：maofan-stun-linux-amd64（注入固件 /usr/libexec/maofan-stun）
# 2. 校验收到的 APK 与 STUN 二进制 SHA-256，再通过 apk adbdump 读取包内真实
#    name 与 version，按 <name>-<version>.apk 规范重命名后注入
#    /home/build/immortalwrt/packages/
# 3. 仅当本地签名私钥存在时生成已签名 packages.adb，否则清理旧索引交由 ImageBuilder 签发
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/maofan.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 MaoFan 主题模块准备工作 (25.12 APK) ==="

REPO="eallion/luci-theme-maofan"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/maofan-download"
KEYS_DIR="files/etc/apk/keys"
STUN_DIR="files/usr/libexec"
BUILDER_KEYS_DIR="/home/build/immortalwrt/keys"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR" "$KEYS_DIR" "$STUN_DIR" "$BUILDER_KEYS_DIR"
rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR"

if ! resolve_github_latest_release "$REPO" "$SELF_FILE" "MaoFan"; then
    gha_error "$SELF_FILE" "MaoFan Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${REPO} 最新版本}"
    exit 1
fi

if [ -z "$GITHUB_LATEST_TAG" ]; then
    gha_error "$SELF_FILE" "MaoFan Release 版本解析失败" "无法从 ${REPO} 解析最新 Release tag"
    exit 1
fi

RELEASE_TAG="$GITHUB_LATEST_TAG"
RELEASE_VER="${RELEASE_TAG#v}"

find_asset_url() {
    local pattern="$1"
    if [ -n "$GITHUB_ASSETS_URLS" ]; then
        printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E "$pattern" | head -n1 || true
    fi
}

asset_url_or_fallback() {
    local pattern="$1"
    local fallback_name="$2"
    local url
    url=$(find_asset_url "$pattern")
    if [ -z "$url" ]; then
        url="https://github.com/${REPO}/releases/download/${RELEASE_TAG}/${fallback_name}"
    fi
    printf '%s' "$url"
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

DATA_APK_URL=$(asset_url_or_fallback '/maofan-data-[0-9][^/]*\.apk$' "maofan-data-${RELEASE_VER}.apk")
APP_APK_URL=$(asset_url_or_fallback '/luci-app-maofan-[0-9][^/]*\.apk$' "luci-app-maofan-${RELEASE_VER}.apk")
THEME_APK_URL=$(asset_url_or_fallback '/luci-theme-maofan-[0-9][^/]*\.apk$' "luci-theme-maofan-${RELEASE_VER}.apk")
KEY_URL=$(asset_url_or_fallback '/maofan-apk\.pub$' "maofan-apk.pub")
STUN_URL=$(asset_url_or_fallback '/maofan-stun-linux-amd64$' "maofan-stun-linux-amd64")
SUMS_URL=$(asset_url_or_fallback '/SHA256SUMS\.txt$' "SHA256SUMS.txt")

DATA_APK_FILE="${TMP_DIR}/$(basename "$DATA_APK_URL")"
APP_APK_FILE="${TMP_DIR}/$(basename "$APP_APK_URL")"
THEME_APK_FILE="${TMP_DIR}/$(basename "$THEME_APK_URL")"
KEY_FILE="${TMP_DIR}/maofan-apk.pub"
STUN_FILE="${TMP_DIR}/maofan-stun-linux-amd64"
SUMS_FILE="${TMP_DIR}/SHA256SUMS.txt"

fetch_asset "$DATA_APK_URL" "$DATA_APK_FILE" "MaoFan 数据后端 APK"
fetch_asset "$APP_APK_URL" "$APP_APK_FILE" "MaoFan LuCI 应用 APK"
fetch_asset "$THEME_APK_URL" "$THEME_APK_FILE" "MaoFan 主题 APK"
fetch_asset "$KEY_URL" "$KEY_FILE" "MaoFan APK 验签公钥"
fetch_asset "$STUN_URL" "$STUN_FILE" "MaoFan STUN 探测二进制"
fetch_asset "$SUMS_URL" "$SUMS_FILE" "MaoFan SHA-256 校验清单"

if ! grep -q 'BEGIN PUBLIC KEY' "$KEY_FILE"; then
    gha_error "$SELF_FILE" "MaoFan 公钥格式异常" "下载的 maofan-apk.pub 不是有效的 PEM 公钥"
    exit 1
fi

VERIFY_SUMS="${TMP_DIR}/verify.sums"
: > "$VERIFY_SUMS"
for asset_file in "$DATA_APK_FILE" "$APP_APK_FILE" "$THEME_APK_FILE" "$STUN_FILE"; do
    asset_name=$(basename "$asset_file")
    sum_line=$(awk -v f="$asset_name" '$2 == f { print; exit }' "$SUMS_FILE")
    if [ -z "$sum_line" ]; then
        gha_error "$SELF_FILE" "MaoFan SHA-256 清单不完整" "SHA256SUMS.txt 中缺少 ${asset_name}"
        exit 1
    fi
    printf '%s\n' "$sum_line" >> "$VERIFY_SUMS"
done
echo "正在校验 MaoFan Release 文件 SHA-256..."
if ! (cd "$TMP_DIR" && sha256sum -c "$VERIFY_SUMS"); then
    gha_error "$SELF_FILE" "MaoFan SHA-256 校验失败" "下载的 APK 或 STUN 二进制与 SHA256SUMS.txt 不匹配"
    exit 1
fi

cp -v "$KEY_FILE" "${KEYS_DIR}/maofan-apk.pub"
cp -v "$KEY_FILE" "${BUILDER_KEYS_DIR}/maofan-apk.pub"

ELF_MAGIC=""
ELF_MAGIC=$(head -c 4 "$STUN_FILE" | od -An -tx1 | tr -d ' \n' || true)
if [ "$ELF_MAGIC" != "7f454c46" ]; then
    gha_error "$SELF_FILE" "MaoFan STUN 二进制校验失败" "下载的 maofan-stun-linux-amd64 不是有效的 ELF 可执行文件"
    exit 1
fi
cp -v "$STUN_FILE" "${STUN_DIR}/maofan-stun"
chmod 0755 "${STUN_DIR}/maofan-stun"

rm -f "${PKG_DIR}"/maofan-data-*.apk "${PKG_DIR}"/luci-app-maofan-*.apk "${PKG_DIR}"/luci-theme-maofan-*.apk

for entry in \
    "maofan-data|${DATA_APK_FILE}" \
    "luci-app-maofan|${APP_APK_FILE}" \
    "luci-theme-maofan|${THEME_APK_FILE}"; do
    pkg_name="${entry%%|*}"
    apk_file="${entry#*|}"
    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$apk_file")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "MaoFan APK 元数据解析失败" "无法从 $(basename "$apk_file") 读取包名或版本号"
        exit 1
    fi
    case "$canonical_name" in
        "${pkg_name}-"[0-9]*.apk) ;;
        *)
            gha_error "$SELF_FILE" "MaoFan APK 包名不匹配" "期望 ${pkg_name}，实际为 ${canonical_name}"
            exit 1
            ;;
    esac
    cp -v "$apk_file" "${PKG_DIR}/${canonical_name}"
done

rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== MaoFan 主题模块准备完成（${RELEASE_TAG}） ==="
