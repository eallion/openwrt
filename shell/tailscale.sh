#!/bin/bash
# ==============================================================================
# Tailscale 独立安装模块 (面向 ImmortalWrt 25.12 APK 体系)
# 功能：
# 1. 从当前 ImmortalWrt 25.12 源提取官方 tailscale-*.apk 作为系统骨架
#    (保留官方 init.d 服务、默认 config、conffiles、/lib/upgrade/keep.d/tailscale
#    与元数据)
# 2. 从 Tokisaki-Galaxy/luci-app-tailscale-community 最新 Releases 获取
#    luci-app-tailscale-community 与 luci-i18n-tailscale-community-zh-cn APK
# 3. 获取 pkgs.tailscale.com 官方 stable 通道最新的
#    tailscale_<ver>_amd64.tgz (纯静态 tailscale / tailscaled 二进制)，
#    替换骨架内 /usr/sbin/tailscaled 与 /usr/sbin/tailscale，并使用 apk mkpkg
#    重打包为 tailscale-<upstream_ver>-r99.apk 注入 /home/build/immortalwrt/packages/
# 4. 仅当本地签名私钥存在时更新 /home/build/immortalwrt/packages/packages.adb 索引
#
# 说明：ImmortalWrt 官方包在编译时开启 ts_include_cli，把 tailscale 做成指向
#       tailscaled 的符号链接以节省空间；而上游静态包是 tailscale / tailscaled
#       两个独立二进制（tailscaled 本身不带 CLI，已验证 v1.106.4）。
#       因此这里删除符号链接，分别安装 CLI 与守护进程。
# ==============================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF_FILE="shell/tailscale.sh"
source "${SCRIPT_DIR}/module-common.sh"

echo "=== 正在执行 Tailscale 模块准备工作 (25.12 APK) ==="

PKG_DIR="/home/build/immortalwrt/packages"
TMP_DIR="/tmp/tailscale-build"
DEFAULT_PKG_FEED="https://downloads.immortalwrt.org/releases/25.12.2/packages/x86_64/packages"
TAILSCALE_STABLE_URL="https://pkgs.tailscale.com/stable/"

locate_apk_bin "$SELF_FILE"

mkdir -p "$PKG_DIR"
rm -rf "$TMP_DIR"
mkdir -p "${TMP_DIR}/extract" "${TMP_DIR}/bin-unpack" "${TMP_DIR}/scripts"

# 1. 解析当前 ImageBuilder 配置的 packages 软件源地址（带官方 25.12.2 回退）
PKG_FEED_URL=""
if [ -f /home/build/immortalwrt/repositories ]; then
    PKG_FEED_URL=$(grep -v '^[[:space:]]*#' /home/build/immortalwrt/repositories | grep -oE 'https?://[^[:space:]]+/packages/packages\.adb' | grep -v '/targets/' | head -n1 | sed 's|/packages\.adb$||' || true)
fi
[ -n "$PKG_FEED_URL" ] || PKG_FEED_URL="$DEFAULT_PKG_FEED"

TAILSCALE_SKEL_NAME=""
if fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'tailscale-[0-9][^"]*\.apk'; then
    TAILSCALE_SKEL_NAME="$IMMORTALWRT_PKG_NAME"
elif [ "$PKG_FEED_URL" != "$DEFAULT_PKG_FEED" ]; then
    gha_warn "$SELF_FILE" "Tailscale 镜像源回退" "从 ${PKG_FEED_URL} 获取骨架包名失败（${LAST_HTTP_REASON}），已回退官方源 ${DEFAULT_PKG_FEED}"
    PKG_FEED_URL="$DEFAULT_PKG_FEED"
    fetch_immortalwrt_pkg_filename "$PKG_FEED_URL" 'tailscale-[0-9][^"]*\.apk' && TAILSCALE_SKEL_NAME="$IMMORTALWRT_PKG_NAME" || true
fi

if [ -z "$TAILSCALE_SKEL_NAME" ]; then
    gha_error "$SELF_FILE" "Tailscale 骨架包检索失败" "${LAST_HTTP_REASON:-无法从 ${PKG_FEED_URL} 检索 tailscale APK}"
    exit 1
fi

# 2. 获取上游 Tokisaki-Galaxy/luci-app-tailscale-community 最新 Releases
#    的 LuCI 应用与简体中文语言包 APK（不依赖 ImmortalWrt 官方 feed 中
#    可能滞后的 LuCI 包版本）
LUCI_APP_REPO="Tokisaki-Galaxy/luci-app-tailscale-community"
if ! resolve_github_latest_release "$LUCI_APP_REPO" "$SELF_FILE" "Tailscale LuCI"; then
    gha_error "$SELF_FILE" "Tailscale LuCI Release 解析失败" "${LAST_HTTP_REASON:-无法解析 ${LUCI_APP_REPO} 最新版本}"
    exit 1
fi
if [ -z "$GITHUB_LATEST_TAG" ]; then
    gha_error "$SELF_FILE" "Tailscale LuCI Release 版本解析失败" "无法从 ${LUCI_APP_REPO} 解析最新 Release tag"
    exit 1
fi

find_asset_url() {
    local pattern="$1"
    if [ -n "$GITHUB_ASSETS_URLS" ]; then
        printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E "$pattern" | head -n1 || true
    fi
}

LUCI_APP_URL=$(find_asset_url '/luci-app-tailscale-community-[0-9][^/]*\.apk$')
LUCI_I18N_URL=$(find_asset_url '/luci-i18n-tailscale-community-zh-cn-[0-9][^/]*\.apk$')
if [ -z "$LUCI_APP_URL" ] || [ -z "$LUCI_I18N_URL" ]; then
    gha_error "$SELF_FILE" "Tailscale LuCI 下载地址解析失败" "未在 ${LUCI_APP_REPO} (${GITHUB_LATEST_TAG}) 找到 luci-app-tailscale-community 或中文语言包 APK"
    exit 1
fi

# 3. 解析 pkgs.tailscale.com stable 通道最新版本号
#    上游静态包只在 pkgs.tailscale.com 发布，GitHub Releases 中只有源码，
#    因此这里直接解析 stable 目录而不是走 GitHub API。
INDEX_FILE="${TMP_DIR}/stable-index.html"
echo "正在获取 Tailscale stable 版本列表: ${TAILSCALE_STABLE_URL}"
if ! http_fetch_to_file "$TAILSCALE_STABLE_URL" "$INDEX_FILE"; then
    gha_error "$SELF_FILE" "Tailscale 版本列表获取失败" "${LAST_HTTP_REASON:-无法访问 ${TAILSCALE_STABLE_URL}}"
    exit 1
fi

UPSTREAM_VER=$(grep -oE 'tailscale_[0-9]+\.[0-9]+\.[0-9]+_amd64\.tgz' "$INDEX_FILE" \
    | sed -E 's/^tailscale_(.*)_amd64\.tgz$/\1/' | sort -V | tail -n1 || true)
if [ -z "$UPSTREAM_VER" ] || ! printf '%s' "$UPSTREAM_VER" | grep -qE '^[0-9]+(\.[0-9]+)*$'; then
    gha_error "$SELF_FILE" "Tailscale 版本号校验失败" "未能从 ${TAILSCALE_STABLE_URL} 解析到合法的 amd64 静态包版本"
    exit 1
fi

APK_VER="${UPSTREAM_VER}-r99"
TAR_URL="${TAILSCALE_STABLE_URL}tailscale_${UPSTREAM_VER}_amd64.tgz"
SKELETON_APK="${TMP_DIR}/${TAILSCALE_SKEL_NAME}"
LUCI_APP_APK="${TMP_DIR}/$(basename "$LUCI_APP_URL")"
LUCI_I18N_APK="${TMP_DIR}/$(basename "$LUCI_I18N_URL")"
TAR_FILE="${TMP_DIR}/tailscale.tar.gz"
OUT_APK="${TMP_DIR}/tailscale-${APK_VER}.apk"

echo "正在下载 ImmortalWrt 骨架包: ${PKG_FEED_URL}/${TAILSCALE_SKEL_NAME}"
if ! http_fetch_to_file "${PKG_FEED_URL}/${TAILSCALE_SKEL_NAME}" "$SKELETON_APK"; then
    gha_error "$SELF_FILE" "Tailscale 骨架包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载 Tailscale LuCI 应用与中文语言包 APK (${GITHUB_LATEST_TAG}):"
echo "  ${LUCI_APP_URL}"
echo "  ${LUCI_I18N_URL}"
if ! http_fetch_to_file "$LUCI_APP_URL" "$LUCI_APP_APK"; then
    gha_error "$SELF_FILE" "Tailscale LuCI 包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi
if ! http_fetch_to_file "$LUCI_I18N_URL" "$LUCI_I18N_APK"; then
    gha_error "$SELF_FILE" "Tailscale 中文包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

echo "正在下载上游最新版 Tailscale (${UPSTREAM_VER}): $TAR_URL"
if ! http_fetch_to_file "$TAR_URL" "$TAR_FILE"; then
    gha_error "$SELF_FILE" "Tailscale 上游压缩包下载失败" "$LAST_HTTP_REASON"
    exit 1
fi

if ! tar -xzf "$TAR_FILE" -C "${TMP_DIR}/bin-unpack"; then
    gha_error "$SELF_FILE" "Tailscale 上游压缩包解压失败" "tar 解压 ${TAR_FILE} 失败，文件可能已损坏"
    exit 1
fi

NEW_DAEMON=$(find "${TMP_DIR}/bin-unpack" -type f -name "tailscaled" | head -n1 || true)
NEW_CLI=$(find "${TMP_DIR}/bin-unpack" -type f -name "tailscale" | head -n1 || true)
for bin in "$NEW_DAEMON" "$NEW_CLI"; do
    ELF_MAGIC=""
    [ -n "$bin" ] && ELF_MAGIC=$(head -c 4 "$bin" | od -An -tx1 | tr -d ' \n' || true)
    if [ -z "$bin" ] || [ ! -s "$bin" ] || [ "$ELF_MAGIC" != "7f454c46" ]; then
        gha_error "$SELF_FILE" "Tailscale 二进制校验失败" "解压后的 tailscale/tailscaled 无效或非 ELF 可执行文件 (${TAR_URL})"
        exit 1
    fi
done

# 4. 提取官方 APK 骨架并替换二进制，按 OpenWrt 25.12 package-pack.mk 规范重打包
echo "正在解包骨架并将 Tailscale 核心升级为 ${APK_VER}..."
# 只取官方骨架中的 init/config/conffiles，二进制稍后整体替换；镜像源签名证书
# 不一定安装在宿主机默认 keys 目录，这里放宽签名校验避免构建被镜像差异阻断。
"$APK_BIN" extract --allow-untrusted --destination "${TMP_DIR}/extract" "$SKELETON_APK"

for f in usr/sbin/tailscaled etc/init.d/tailscale etc/config/tailscale; do
    if [ ! -e "${TMP_DIR}/extract/${f}" ]; then
        gha_error "$SELF_FILE" "Tailscale 骨架内容异常" "骨架包中缺少 /${f}，无法安全重打包"
        exit 1
    fi
done

# Go 静态二进制默认带完整调试信息（合计约 76MB），构建期 strip 到约 54MB；
# strip 不可用或失败时回退为原始二进制，保证构建不因宿主机工具差异而中断。
strip_binary() {
    local src="$1"
    local dst="$2"
    if command -v strip >/dev/null 2>&1 && strip -s -o "$dst" "$src" >/dev/null 2>&1 && [ -s "$dst" ]; then
        chmod 0755 "$dst"
        return 0
    fi
    cp -f "$src" "$dst"
}

mkdir -p "${TMP_DIR}/extract/usr/sbin"
strip_binary "$NEW_DAEMON" "${TMP_DIR}/extract/usr/sbin/tailscaled"
# 官方包中 tailscale 是指向 tailscaled 的符号链接，上游静态包是独立 CLI，
# 必须先删除链接再写入真实文件，避免 cp 穿透链接覆盖守护进程。
rm -f "${TMP_DIR}/extract/usr/sbin/tailscale"
strip_binary "$NEW_CLI" "${TMP_DIR}/extract/usr/sbin/tailscale"
chown 0:0 "${TMP_DIR}/extract/usr/sbin/tailscaled" "${TMP_DIR}/extract/usr/sbin/tailscale" 2>/dev/null || true

cat > "${TMP_DIR}/scripts/post-install" << 'EOF'
#!/bin/sh
[ "${IPKG_NO_SCRIPT}" = "1" ] && exit 0
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="tailscale"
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
export pkgname="tailscale"
add_group_and_user
default_postinst
EOF

cat > "${TMP_DIR}/scripts/pre-deinstall" << 'EOF'
#!/bin/sh
[ -s "${IPKG_INSTROOT}/lib/functions.sh" ] || exit 0
. ${IPKG_INSTROOT}/lib/functions.sh
export root="${IPKG_INSTROOT}"
export pkgname="tailscale"
default_prerm
EOF

chmod 0755 "${TMP_DIR}/scripts/post-install" "${TMP_DIR}/scripts/post-upgrade" "${TMP_DIR}/scripts/pre-deinstall"

"$APK_BIN" mkpkg \
    --info "name:tailscale" \
    --info "version:${APK_VER}" \
    --info "description:It creates a secure network between your servers, computers, and cloud instances. Even when separated by firewalls or subnets." \
    --info "arch:x86_64" \
    --info "license:BSD-3-Clause" \
    --info "origin:feeds/packages/net/tailscale" \
    --info "url:https://tailscale.com" \
    --info "maintainer:Zephyr Lykos <self@mochaa.ws>, Sandro Jäckel <sandro.jaeckel@gmail.com>" \
    --info "provides:tailscale-any tailscaled=${APK_VER}" \
    --info "depends:libc ca-bundle kmod-tun" \
    --script "post-install:${TMP_DIR}/scripts/post-install" \
    --script "post-upgrade:${TMP_DIR}/scripts/post-upgrade" \
    --script "pre-deinstall:${TMP_DIR}/scripts/pre-deinstall" \
    --files "${TMP_DIR}/extract" \
    --output "$OUT_APK"

if [ ! -s "$OUT_APK" ] || [ ! -s "$LUCI_APP_APK" ] || [ ! -s "$LUCI_I18N_APK" ]; then
    gha_error "$SELF_FILE" "Tailscale 打包输出异常" "生成的 Tailscale APK 包文件不完整"
    exit 1
fi

# 校验 LuCI APK 并规范重命名后注入 packages 目录，避免版本名与包内元数据不一致
copy_canonical_apk() {
    local pkg_name="$1"
    local apk_file="$2"
    local canonical_name
    canonical_name=$(get_canonical_apk_name "$APK_BIN" "$apk_file")
    if [ -z "$canonical_name" ]; then
        gha_error "$SELF_FILE" "Tailscale LuCI APK 元数据解析失败" "无法从 $(basename "$apk_file") 读取包名或版本号"
        exit 1
    fi
    case "$canonical_name" in
        "${pkg_name}-"[0-9]*.apk) ;;
        *)
            gha_error "$SELF_FILE" "Tailscale LuCI APK 包名不匹配" "期望 ${pkg_name}，实际为 ${canonical_name}"
            exit 1
            ;;
    esac
    cp -v "$apk_file" "${PKG_DIR}/${canonical_name}"
}

# 清理旧版本同名包并复制到 packages 目录（不要误删 luci-* 包）
rm -f "${PKG_DIR}"/tailscale-[0-9]*.apk "${PKG_DIR}"/luci-app-tailscale-community-*.apk "${PKG_DIR}"/luci-i18n-tailscale-community-zh-cn-*.apk
cp -v "$OUT_APK" "$PKG_DIR/"
copy_canonical_apk "luci-app-tailscale-community" "$LUCI_APP_APK"
copy_canonical_apk "luci-i18n-tailscale-community-zh-cn" "$LUCI_I18N_APK"
rm -rf "$TMP_DIR"

update_local_pkg_index "$APK_BIN" "$PKG_DIR"

echo "当前 packages 目录内容清单:"
ls -lah "$PKG_DIR/"

echo "=== Tailscale 模块准备完成（${APK_VER}） ==="
