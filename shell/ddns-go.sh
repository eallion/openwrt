#!/bin/bash
# ==============================================================================
# DDNS-GO 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从当前 ImmortalWrt 25.12 源提取官方 ddns-go-*.apk 作为系统骨架
#    (保留官方 init.d 服务、默认 config、.rusers 用户声明与元数据)，同时
#    下载配套的 luci-app-ddns-go 及 luci-i18n-ddns-go-zh-cn APK
# 2. 获取 jeessy2/ddns-go 官方最新 Release 的纯静态 linux_x86_64 二进制替换
#    骨架内 /usr/bin/ddns-go，并使用 apk mkpkg 重打包为
#    ddns-go-<upstream_ver>-r99.apk 注入 /home/build/immortalwrt/packages/
# 3. 仅当本地签名私钥存在时更新 /home/build/immortalwrt/packages/packages.adb 索引
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/ddns-go.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 DDNS-GO 模块准备工作 (25.12 APK) ==="

UPSTREAM_REPO="jeessy2/ddns-go"
PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/ddns-go-build"
DEFAULT_PKG_FEED="https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/packages"
DEFAULT_LUCI_FEED="https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/luci"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "${TMP_DIR}/extract" "${TMP_DIR}/bin-unpack" "${TMP_DIR}/scripts"

# 1. 解析当前 ImageBuilder 配置的 packages 与 luci 软件源地址（带官方 25.12.2 回退）
PKG_FEED_URL=""
LUCI_FEED_URL=""
if [ -f /home/build/immortalwrt/repositories ]; then
    PKG_FEED_URL=$(grep -v '^[[:space:]]*#' /home/build/immortalwrt/repositories | grep -oE 'https?://[^[:space:]]+/packages/packages\.adb' | grep -v '/targets/' | head -n1 | sed 's|/packages\.adb$||' || true)
    LUCI_FEED_URL=$(grep -v '^[[:space:]]*#' /home/build/immortalwrt/repositories | grep -oE 'https?://[^[:space:]]+/luci/packages\.adb' | head -n1 | sed 's|/packages\.adb$||' || true)
fi
[ -n "$PKG_FEED_URL" ] || PKG_FEED_URL="$DEFAULT_PKG_FEED"
[ -n "$LUCI_FEED_URL" ] || LUCI_FEED_URL="$DEFAULT_LUCI_FEED"

DDNS_GO_SKEL_NAME=""
if fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'ddns-go-[0-9][^"]*\.apk'; then
    DDNS_GO_SKEL_NAME="$IMMORTALWRT_PKG_NAME"
elif [ "$PKG_FEED_URL" != "$DEFAULT_PKG_FEED" ]; then
    gha_warn "$SELF_FILE" "DDNS-GO 镜像源回退" "从 ${PKG_FEED_URL} 获取骨架包名失败（${LAST_HTTP_REASON}），已回退官方源 ${DEFAULT_PKG_FEED}"
    PKG_FEED_URL="$DEFAULT_PKG_FEED"
    fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'ddns-go-[0-9][^"]*\.apk' && DDNS_GO_SKEL_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if [ -z "$DDNS_GO_SKEL_NAME" ]; then
    gha_error "$SELF_FILE" "DDNS-GO 骨架包检索失败" "${LAST_HTTP_REASON:-无法从 ${PKG_FEED_URL} 检索 ddns-go APK}"
    exit 1
fi

LUCI_APP_NAME=""
LUCI_I18N_NAME=""
fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-app-ddns-go-[0-9][^"]*\.apk' && LUCI_APP_NAME="$IMMORTALWRT_PKG_NAME" || true
if [ -n "$LUCI_APP_NAME" ]; then
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-i18n-ddns-go-zh-cn-[0-9][^"]*\.apk' && LUCI_I18N_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if { [ -z "$LUCI_APP_NAME" ] || [ -z "$LUCI_I18N_NAME" ]; } && [ "$LUCI_FEED_URL" != "$DEFAULT_LUCI_FEED" ]; then
    gha_warn "$SELF_FILE" "DDNS-GO LuCI 镜像源回退" "从 ${LUCI_FEED_URL} 获取 LuCI 包名失败（${LAST_HTTP_REASON}），已回退官方源 ${DEFAULT_LUCI_FEED}"
    LUCI_FEED_URL="$DEFAULT_LUCI_FEED"
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-app-ddns-go-[0-9][^"]*\.apk' && LUCI_APP_NAME="$IMMORTALWRT_PKG_NAME" || true
    fetch_immortalwrt_pkg_filename "$LUCI_FEED_URL" 'luci-i18n-ddns-go-zh-cn-[0-9][^"]*\.apk' && LUCI_I18N_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if [ -z "$LUCI_APP_NAME" ] || [ -z "$LUCI_I18N_NAME" ]; then
    gha_error "$SELF_FILE" "DDNS-GO LuCI 包检索失败" "${LAST_HTTP_REASON:-无法从 ${LUCI_FEED_URL} 检索 luci-app-ddns-go 或中文语言包}"
    exit 1
fi

# 2. 获取 jeessy2/ddns-go 官方最新 Release 版本号与 linux_x86_64.tar.gz 下载直链
if ! resolve_github_latest_release "$UPSTREAM_REPO" "$SELF_FILE" "DDNS-GO"; then
    gha_error "$SELF_FILE" "DDNS-GO Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${UPSTREAM_REPO} 最新版本}"
    exit 1
fi

LATEST_TAG="$GITHUB_LATEST_TAG"
UPSTREAM_VER="${LATEST_TAG#v}"
if [ -z "$UPSTREAM_VER" ] || ! printf '%s' "$UPSTREAM_VER" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
    gha_error "$SELF_FILE" "DDNS-GO 版本号校验失败" "获取到的版本号不符合 APK 规范: '${LATEST_TAG}'"
    exit 1
fi

TAR_URL=""
if [ -n "$GITHUB_ASSETS_URLS" ]; then
    TAR_URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E 'linux_x86_64\.tar\.gz$' | head -n1 || true)
fi
if [ -z "$TAR_URL" ]; then
    TAR_URL="https://github.com/${UPSTREAM_REPO}/releases/download/${LATEST_TAG}/ddns-go_${UPSTREAM_VER}_linux_x86_64.tar.gz"
fi

APK_VER="${UPSTREAM_VER}-r99"
SKELETON_APK="${TMP_DIR}/${DDNS_GO_SKEL_NAME}"
LUCI_APP_APK="${TMP_DIR}/${LUCI_APP_NAME}"
LUCI_I18N_APK="${TMP_DIR}/${LUCI_I18N_NAME}"
TAR_FILE="${TMP_DIR}/ddns-go.tar.gz"
OUT_APK="${TMP_DIR}/ddns-go-${APK_VER}.apk"

echo "正在下载 ImmortalWrt 骨架包: ${PKG_FEED_URL}/${DDNS_GO_SKEL_NAME}"
if ! http_fetch_to_file "${PKG_FEED_URL}/${DDNS_GO_SKEL_NAME}" "$SKELETON_APK"; then
    gha_error "$SELF_FILE" "DDNS-GO 骨架包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 LuCI 与中文语言包 APK:"
echo "  ${LUCI_FEED_URL}/${LUCI_APP_NAME}"
echo "  ${LUCI_FEED_URL}/${LUCI_I18N_NAME}"
if ! http_fetch_to_file "${LUCI_FEED_URL}/${LUCI_APP_NAME}" "$LUCI_APP_APK"; then
    gha_error "$SELF_FILE" "DDNS-GO LuCI 包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi
if ! http_fetch_to_file "${LUCI_FEED_URL}/${LUCI_I18N_NAME}" "$LUCI_I18N_APK"; then
    gha_error "$SELF_FILE" "DDNS-GO 中文包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载上游最新版 DDNS-GO (${UPSTREAM_VER}): $TAR_URL"
if ! http_fetch_to_file "$TAR_URL" "$TAR_FILE"; then
    gha_error "$SELF_FILE" "DDNS-GO 上游压缩包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

if ! tar -xzf "$TAR_FILE" -C "${TMP_DIR}/bin-unpack"; then
    gha_error "$SELF_FILE" "DDNS-GO 上游压缩包解压失败" "tar 解压 ${TAR_FILE} 失败，文件可能已损坏"
    exit 1
fi

NEW_BIN=$(find "${TMP_DIR}/bin-unpack" -type f -name "ddns-go" | head -n1 || true)
ELF_MAGIC=""
[ -n "$NEW_BIN" ] && ELF_MAGIC=$(head -c 4 "$NEW_BIN" | od -An -tx1 | tr -d ' \n' || true)
if [ -z "$NEW_BIN" ] || [ ! -s "$NEW_BIN" ] || [ "$ELF_MAGIC" != "7f454c46" ]; then
    gha_error "$SELF_FILE" "DDNS-GO 二进制校验失败" "解压后的文件无效或非 ELF 可执行文件 (${TAR_URL})"
    exit 1
fi

# 3. 提取官方 APK 骨架并替换二进制，按 OpenWrt 25.12 package-pack.mk 规范重打包
echo "正在解包骨架并将 ddns-go 核心升级为 ${APK_VER}..."
"$APK_BIN" extract --destination "${TMP_DIR}/extract" "$SKELETON_APK"

mkdir -p "${TMP_DIR}/extract/usr/bin"
cp -f "$NEW_BIN" "${TMP_DIR}/extract/usr/bin/ddns-go"
chmod 0755 "${TMP_DIR}/extract/usr/bin/ddns-go"
chown 0:0 "${TMP_DIR}/extract/usr/bin/ddns-go" 2>/dev/null || true

cat > "${TMP_DIR}/scripts/post-install" << 'EOF'
#!/bin/sh
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="ddns-go"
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
export pkgname="ddns-go"
add_group_and_user
default_postinst
EOF

cat > "${TMP_DIR}/scripts/pre-deinstall" << 'EOF'
#!/bin/sh
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="ddns-go"
default_prerm
EOF

chmod 0755 "${TMP_DIR}/scripts/post-install" "${TMP_DIR}/scripts/post-upgrade" "${TMP_DIR}/scripts/pre-deinstall"

"$APK_BIN" mkpkg \
    --info "name:ddns-go" \
    --info "version:${APK_VER}" \
    --info "description:Simple and easy-to-use Dynamic DNS client" \
    --info "arch:x86_64" \
    --info "license:MIT" \
    --info "origin:feeds/packages/net/ddns-go" \
    --info "url:https://github.com/jeessy2/ddns-go" \
    --info "maintainer:Tianling Shen <cnsztl@immortalwrt.org>" \
    --info "depends:libc ca-bundle" \
    --script "post-install:${TMP_DIR}/scripts/post-install" \
    --script "post-upgrade:${TMP_DIR}/scripts/post-upgrade" \
    --script "pre-deinstall:${TMP_DIR}/scripts/pre-deinstall" \
    --files "${TMP_DIR}/extract" \
    --output "$OUT_APK"

if [ ! -s "$OUT_APK" ] || [ ! -s "$LUCI_APP_APK" ] || [ ! -s "$LUCI_I18N_APK" ]; then
    gha_error "$SELF_FILE" "DDNS-GO 打包输出异常" "生成的 DDNS-GO APK 包文件不完整"
    exit 1
fi

# 清理旧版本同名包并复制到 packages 目录
rm -f "${PKG_DIR}"/ddns-go-[0-9]*.apk "${PKG_DIR}"/luci-app-ddns-go-*.apk "${PKG_DIR}"/luci-i18n-ddns-go-zh-cn-*.apk
cp -v "$OUT_APK" "$LUCI_APP_APK" "$LUCI_I18N_APK" "$PKG_DIR/"
rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== DDNS-GO 模块准备完成 ==="
