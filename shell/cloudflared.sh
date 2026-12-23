#!/bin/bash
# ==============================================================================
# Cloudflared 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从当前 ImmortalWrt 25.12 源提取官方 cloudflared-*.apk 作为系统骨架
#    (保留官方 init.d 服务、默认 config、conffiles 与元数据)，同时下载配套的
#    luci-app-cloudflared 及 luci-i18n-cloudflared-zh-cn APK
# 2. 获取 cloudflare/cloudflared 官方最新 Release 的纯静态 cloudflared-linux-amd64
#    二进制替换骨架内 /usr/bin/cloudflared，并使用 apk mkpkg 重打包为
#    cloudflared-<upstream_ver>-r99.apk 注入 /home/build/immortalwrt/packages/
# 3. 仅当本地签名私钥存在时更新 /home/build/immortalwrt/packages/packages.adb 索引
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/cloudflared.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 Cloudflared 模块准备工作 (25.12 APK) ==="

UPSTREAM_REPO="cloudflare/cloudflared"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/cloudflared-build"
DEFAULT_PKG_FEED="https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/packages"
DEFAULT_LUCI_FEED="https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/luci"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "${TMP_DIR}/extract" "${TMP_DIR}/scripts"

# 1. 解析当前 ImageBuilder 配置的 packages 与 luci 软件源地址（带官方 25.12.2 回退）
PKG_FEED_URL=""
LUCI_FEED_URL=""
if [ -f /home/build/immortalwrt/repositories ]; then
    PKG_FEED_URL=$(grep -v '^[[:space:]]*#' /home/build/immortalwrt/repositories | grep -oE 'https?://[^[:space:]]+/packages/packages\.adb' | grep -v '/targets/' | head -n1 | sed 's|/packages\.adb$||' || true)
    LUCI_FEED_URL=$(grep -v '^[[:space:]]*#' /home/build/immortalwrt/repositories | grep -oE 'https?://[^[:space:]]+/luci/packages\.adb' | head -n1 | sed 's|/packages\.adb$||' || true)
fi
[ -n "$PKG_FEED_URL" ] || PKG_FEED_URL="$DEFAULT_PKG_FEED"
[ -n "$LUCI_FEED_URL" ] || LUCI_FEED_URL="$DEFAULT_LUCI_FEED"

CLOUDFLARED_SKEL_NAME=""
if fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'cloudflared-[0-9][^"]*\.apk'; then
    CLOUDFLARED_SKEL_NAME="$IMMORTALWRT_PKG_NAME"
elif [ "$PKG_FEED_URL" != "$DEFAULT_PKG_FEED" ]; then
    gha_warn "$SELF_FILE" "Cloudflared 镜像源回退" "从 ${PKG_FEED_URL} 获取骨架包名失败（${LAST_HTTP_REASON}），已回退官方源 ${DEFAULT_PKG_FEED}"
    PKG_FEED_URL="$DEFAULT_PKG_FEED"
    fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'cloudflared-[0-9][^"]*\.apk' && CLOUDFLARED_SKEL_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if [ -z "$CLOUDFLARED_SKEL_NAME" ]; then
    gha_error "$SELF_FILE" "Cloudflared 骨架包检索失败" "${LAST_HTTP_REASON:-无法从 ${PKG_FEED_URL} 检索 cloudflared APK}"
    exit 1
fi

LUCI_APP_NAME=""
LUCI_I18N_NAME=""
fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-app-cloudflared-[0-9][^"]*\.apk' && LUCI_APP_NAME="$IMMORTALWRT_PKG_NAME" || true
if [ -n "$LUCI_APP_NAME" ]; then
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-i18n-cloudflared-zh-cn-[0-9][^"]*\.apk' && LUCI_I18N_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if { [ -z "$LUCI_APP_NAME" ] || [ -z "$LUCI_I18N_NAME" ]; } && [ "$LUCI_FEED_URL" != "$DEFAULT_LUCI_FEED" ]; then
    gha_warn "$SELF_FILE" "Cloudflared LuCI 镜像源回退" "从 ${LUCI_FEED_URL} 获取 LuCI 包名失败（${LAST_HTTP_REASON}），已回退官方源 ${DEFAULT_LUCI_FEED}"
    LUCI_FEED_URL="$DEFAULT_LUCI_FEED"
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-app-cloudflared-[0-9][^"]*\.apk' && LUCI_APP_NAME="$IMMORTALWRT_PKG_NAME" || true
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-i18n-cloudflared-zh-cn-[0-9][^"]*\.apk' && LUCI_I18N_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if [ -z "$LUCI_APP_NAME" ] || [ -z "$LUCI_I18N_NAME" ]; then
    gha_error "$SELF_FILE" "Cloudflared LuCI 包检索失败" "${LAST_HTTP_REASON:-无法从 ${LUCI_FEED_URL} 检索 luci-app-cloudflared 或中文语言包}"
    exit 1
fi

# 2. 获取 cloudflare/cloudflared 官方最新 Release 版本号与 linux-amd64 下载直链
if ! resolve_github_latest_release "$UPSTREAM_REPO" "$SELF_FILE" "Cloudflared"; then
    gha_error "$SELF_FILE" "Cloudflared Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${UPSTREAM_REPO} 最新版本}"
    exit 1
fi

LATEST_TAG="$GITHUB_LATEST_TAG"
UPSTREAM_VER="${LATEST_TAG#v}"
if [ -z "$UPSTREAM_VER" ] || ! printf '%s' "$UPSTREAM_VER" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
    gha_error "$SELF_FILE" "Cloudflared 版本号校验失败" "获取到的版本号不符合 APK 规范: '${LATEST_TAG}'"
    exit 1
fi

BIN_URL=""
if [ -n "$GITHUB_ASSETS_URLS" ]; then
    BIN_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E '/cloudflared-linux-amd64$' | head -n1 || true)
fi
if [ -z "$BIN_URL" ]; then
    BIN_URL="https://github.com/${UPSTREAM_REPO}/releases/download/${LATEST_TAG}/cloudflared-linux-amd64"
fi

APK_VER="${UPSTREAM_VER}-r99"
SKELETON_APK="${TMP_DIR}/${CLOUDFLARED_SKEL_NAME}"
LUCI_APP_APK="${TMP_DIR}/${LUCI_APP_NAME}"
LUCI_I18N_APK="${TMP_DIR}/${LUCI_I18N_NAME}"
NEW_BIN="${TMP_DIR}/cloudflared-linux-amd64"
OUT_APK="${TMP_DIR}/cloudflared-${APK_VER}.apk"

echo "正在下载 ImmortalWrt 骨架包: ${PKG_FEED_URL}/${CLOUDFLARED_SKEL_NAME}"
if ! http_fetch_to_file "${PKG_FEED_URL}/${CLOUDFLARED_SKEL_NAME}" "$SKELETON_APK"; then
    gha_error "$SELF_FILE" "Cloudflared 骨架包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 LuCI 与中文语言包 APK:"
echo "  ${LUCI_FEED_URL}/${LUCI_APP_NAME}"
echo "  ${LUCI_FEED_URL}/${LUCI_I18N_NAME}"
if ! http_fetch_to_file "${LUCI_FEED_URL}/${LUCI_APP_NAME}" "$LUCI_APP_APK"; then
    gha_error "$SELF_FILE" "Cloudflared LuCI 包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi
if ! http_fetch_to_file "${LUCI_FEED_URL}/${LUCI_I18N_NAME}" "$LUCI_I18N_APK"; then
    gha_error "$SELF_FILE" "Cloudflared 中文包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载上游最新版 Cloudflared (${UPSTREAM_VER}): $BIN_URL"
if ! http_fetch_to_file "$BIN_URL" "$NEW_BIN"; then
    gha_error "$SELF_FILE" "Cloudflared 上游二进制下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

ELF_MAGIC=$(head -c 4 "$NEW_BIN" | od -An -tx1 | tr -d ' \n' || true)
if [ ! -s "$NEW_BIN" ] || [ "$ELF_MAGIC" != "7f454c46" ]; then
    gha_error "$SELF_FILE" "Cloudflared 二进制校验失败" "下载的文件无效或非 ELF 可执行文件 (${BIN_URL})"
    exit 1
fi

# 3. 提取官方 APK 骨架并替换二进制，按 OpenWrt 25.12 package-pack.mk 规范重打包
echo "正在解包骨架并将 cloudflared 核心升级为 ${APK_VER}..."
"$APK_BIN" extract --destination "${TMP_DIR}/extract" "$SKELETON_APK"

mkdir -p "${TMP_DIR}/extract/usr/bin"
cp -f "$NEW_BIN" "${TMP_DIR}/extract/usr/bin/cloudflared"
chmod 0755 "${TMP_DIR}/extract/usr/bin/cloudflared"
chown 0:0 "${TMP_DIR}/extract/usr/bin/cloudflared" 2>/dev/null || true

cat > "${TMP_DIR}/scripts/post-install" << 'EOF'
#!/bin/sh
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="cloudflared"
add_group_and_user
default_postinst
EOF

cat > "${TMP_DIR}/scripts/post-upgrade" << 'EOF'
#!/bin/sh
export PKG_UPGRADE=1
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="cloudflared"
add_group_and_user
default_postinst
EOF

cat > "${TMP_DIR}/scripts/pre-deinstall" << 'EOF'
#!/bin/sh
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="cloudflared"
default_prerm
EOF

chmod 0755 "${TMP_DIR}/scripts/post-install" "${TMP_DIR}/scripts/post-upgrade" "${TMP_DIR}/scripts/pre-deinstall"

"$APK_BIN" mkpkg \
    --info "name:cloudflared" \
    --info "version:${APK_VER}" \
    --info "description:Cloudflare Tunnel client" \
    --info "arch:x86_64" \
    --info "license:Apache-2.0" \
    --info "origin:feeds/packages/net/cloudflared" \
    --info "url:https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/get-started/" \
    --info "maintainer:Tianling Shen <cnsztl@immortalwrt.org>" \
    --info "depends:libc ca-bundle" \
    --script "post-install:${TMP_DIR}/scripts/post-install" \
    --script "post-upgrade:${TMP_DIR}/scripts/post-upgrade" \
    --script "pre-deinstall:${TMP_DIR}/scripts/pre-deinstall" \
    --files "${TMP_DIR}/extract" \
    --output "$OUT_APK"

if [ ! -s "$OUT_APK" ] || [ ! -s "$LUCI_APP_APK" ] || [ ! -s "$LUCI_I18N_APK" ]; then
    gha_error "$SELF_FILE" "Cloudflared 打包输出异常" "生成的 Cloudflared APK 包文件不完整"
    exit 1
fi

# 清理旧版本同名包并复制到 packages 目录
rm -f "${PKG_DIR}"/cloudflared-[0-9]*.apk "${PKG_DIR}"/luci-app-cloudflared-*.apk "${PKG_DIR}"/luci-i18n-cloudflared-zh-cn-*.apk
cp -v "$OUT_APK" "$LUCI_APP_APK" "$LUCI_I18N_APK" "$PKG_DIR/"
rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== Cloudflared 模块准备完成 ==="
