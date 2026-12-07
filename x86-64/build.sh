#!/bin/bash
# 初始化可选开关，除非显式传入 yes 否则一律关闭
PROFILE="${PROFILE:-4096}"
[ "${INCLUDE_DOCKER:-no}" = "yes" ] || INCLUDE_DOCKER="no"
[ "${ENABLE_PPPOE:-no}" = "yes" ] || ENABLE_PPPOE="no"

# 加载公共构建辅助与 GitHub Actions 诊断函数
if [ -f shell/module-common.sh ]; then
    source shell/module-common.sh
fi

# 初始化第三方包变量，确保未显式开启时为空
CUSTOM_PACKAGES=""

# 检测版本系统（25.12 引入了 apk 包管理器与 Linux 6.12，24.10 使用传统 opkg）
IS_2410=0
if ! command -v apk >/dev/null 2>&1 && ! grep -q "CONFIG_LINUX_6_12=y" .config 2>/dev/null; then
    IS_2410=1
fi

if [ "$IS_2410" -eq 1 ]; then
    if [ -f shell/custom-packages.sh ]; then
        source shell/custom-packages.sh
    fi
else
    if [ -f shell/apk-custom-packages.sh ]; then
        source shell/apk-custom-packages.sh
    fi
fi
if [ -f shell/switch_repository.sh ]; then
    source shell/switch_repository.sh
fi

echo "第三方软件包: $CUSTOM_PACKAGES"
LOGFILE="/tmp/uci-defaults-log.txt"
echo "Starting 99-custom.sh at $(date)" >> $LOGFILE
echo "编译固件大小为: $PROFILE MB"
echo "Include Docker: $INCLUDE_DOCKER"

if [ -z "${CUSTOM_PACKAGES// }" ]; then
    echo "未选择任何第三方软件包"
else
    mkdir -p /home/build/immortalwrt/extra-packages
    if [ "$IS_2410" -eq 1 ]; then
        echo "正在同步 24.10 第三方 IPK 软件仓库..."
        if ! git clone --depth=1 https://github.com/wukongdaily/store.git /tmp/store-repo; then
            gha_error "x86-64/build.sh" "第三方 IPK 仓库克隆失败" "无法克隆 https://github.com/wukongdaily/store.git，请检查 GitHub 连通性"
            exit 1
        fi
        cp -r /tmp/store-repo/run/x86/* /home/build/immortalwrt/extra-packages/
        echo "文件已拷贝至 extra-packages，开始解压整理 IPK..."
        sh shell/prepare-packages.sh || { gha_error "x86-64/build.sh" "IPK 整理失败" "shell/prepare-packages.sh 执行失败"; exit 1; }
    else
        echo "正在同步 25.12 第三方 APK 软件仓库..."
        if ! git clone --depth=1 https://github.com/wukongdaily/apk.git /tmp/store-apk-repo; then
            gha_error "x86-64/build.sh" "第三方 APK 仓库克隆失败" "无法克隆 https://github.com/wukongdaily/apk.git，请检查 GitHub 连通性"
            exit 1
        fi
        cp -r /tmp/store-apk-repo/run/x86/* /home/build/immortalwrt/extra-packages/
        echo "文件已拷贝至 extra-packages，开始解压整理 APK..."
        sh shell/apk-prepare-packages.sh || { gha_error "x86-64/build.sh" "APK 整理失败" "shell/apk-prepare-packages.sh 执行失败"; exit 1; }
    fi
    ls -lah /home/build/immortalwrt/packages/
fi

# 输出调试信息
echo "$(date '+%Y-%m-%d %H:%M:%S') - 开始构建固件..."

# ============= ImmortalWrt 仓库内的插件 =============
PACKAGES=""
PACKAGES="$PACKAGES bind-dig"
PACKAGES="$PACKAGES curl"
PACKAGES="$PACKAGES irqbalance"
PACKAGES="$PACKAGES luci-app-autoreboot"
PACKAGES="$PACKAGES luci-app-homeproxy"
PACKAGES="$PACKAGES luci-app-netdata"
PACKAGES="$PACKAGES luci-app-nlbwmon"
PACKAGES="$PACKAGES luci-app-uhttpd"
PACKAGES="$PACKAGES luci-app-vlmcsd"
PACKAGES="$PACKAGES luci-app-wol"
PACKAGES="$PACKAGES nlbwmon"
PACKAGES="$PACKAGES luci-i18n-autoreboot-zh-cn"
PACKAGES="$PACKAGES luci-i18n-homeproxy-zh-cn"
PACKAGES="$PACKAGES luci-i18n-netdata-zh-cn"
PACKAGES="$PACKAGES luci-i18n-nlbwmon-zh-cn"
PACKAGES="$PACKAGES luci-i18n-uhttpd-zh-cn"
PACKAGES="$PACKAGES luci-i18n-vlmcsd-zh-cn"
PACKAGES="$PACKAGES luci-i18n-wol-zh-cn"
# OpenSSH Server：替代 dropbear，原生支持 ecdsa-sha2-nistp384/521 密钥登录
PACKAGES="$PACKAGES openssh-server"
# OpenSSH SFTP Server：为 sshd 提供 /usr/libexec/sftp-server（sftp 子系统）
PACKAGES="$PACKAGES openssh-sftp-server"
# Git
PACKAGES="$PACKAGES git git-http"
# TCP BBR
PACKAGES="$PACKAGES kmod-tcp-bbr"
# 默认中文与包管理
PACKAGES="$PACKAGES luci-i18n-firewall-zh-cn"
PACKAGES="$PACKAGES luci-i18n-package-manager-zh-cn"
# ACME
# PACKAGES="$PACKAGES acme acme-acmesh acme-acmesh-dnsapi luci-app-acme luci-i18n-acme-zh-cn"
# 打印机组件
# PACKAGES="$PACKAGES avahi-dbus-daemon dbus kmod-usb-printer p910nd usbutils"
# 增加几个必备组件 方便用户安装 iStore
PACKAGES="$PACKAGES fdisk cfdisk"
PACKAGES="$PACKAGES script-utils"

# 合并第三方插件
PACKAGES="$PACKAGES $CUSTOM_PACKAGES"

# 判断是否需要编译 Docker 插件
if [ "$INCLUDE_DOCKER" = "yes" ]; then
    PACKAGES="$PACKAGES luci-i18n-dockerman-zh-cn"
    echo "已添加 Docker 插件: luci-i18n-dockerman-zh-cn"
fi

# 若构建 openclash 则补充内核与规则库
if echo "$PACKAGES" | grep -q "luci-app-openclash"; then
    echo "已选择 luci-app-openclash，正在下载内核与规则库..."
    mkdir -p files/etc/openclash/core
    META_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/master/meta/clash-linux-amd64-v1.tar.gz"
    if ! http_fetch_to_file "$META_URL" /tmp/clash_meta.tar.gz || ! tar xOvzf /tmp/clash_meta.tar.gz > files/etc/openclash/core/clash_meta; then
        rm -f /tmp/clash_meta.tar.gz
        gha_error "x86-64/build.sh" "OpenClash 内核下载或解压失败" "${LAST_HTTP_REASON:-无法获取 clash_meta 内核}"
        exit 1
    fi
    rm -f /tmp/clash_meta.tar.gz
    chmod +x files/etc/openclash/core/clash_meta
    if ! http_fetch_to_file "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat" files/etc/openclash/GeoIP.dat; then
        gha_error "x86-64/build.sh" "OpenClash GeoIP 下载失败" "$LAST_HTTP_REASON"
        exit 1
    fi
    if ! http_fetch_to_file "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat" files/etc/openclash/GeoSite.dat; then
        gha_error "x86-64/build.sh" "OpenClash GeoSite 下载失败" "$LAST_HTTP_REASON"
        exit 1
    fi
    if ! resolve_github_latest_release "vernesong/OpenClash" "x86-64/build.sh" "OpenClash"; then
        gha_error "x86-64/build.sh" "OpenClash Release 解析失败" "${LAST_HTTP_REASON:-无法解析 vernesong/OpenClash 最新版本}"
        exit 1
    fi
    if [ "$IS_2410" -eq 1 ]; then
        OPENCLASH_EXT="ipk"
    else
        OPENCLASH_EXT="apk"
    fi
    URL=$(printf '%s\n' "$GITHUB_ASSETS_URLS" | grep -E "\.${OPENCLASH_EXT}$" | head -n1 || true)
    if [ -n "$URL" ]; then
        echo "下载 OpenClash 最新 ${OPENCLASH_EXT}: $URL"
        if ! http_fetch_to_file "$URL" "/home/build/immortalwrt/packages/$(basename "$URL")"; then
            gha_error "x86-64/build.sh" "OpenClash 插件包下载失败" "$LAST_HTTP_REASON"
            exit 1
        fi
    else
        gha_warn "x86-64/build.sh" "OpenClash 资产未匹配" "在 vernesong/OpenClash (${GITHUB_LATEST_TAG:-unknown}) 未匹配到 .${OPENCLASH_EXT}，将使用软件源现有版本"
    fi
fi

# EasyTier 模块
if echo "$PACKAGES" | grep -q "luci-app-easytier"; then
    if [ -f shell/easytier.sh ]; then
        bash shell/easytier.sh || exit 1
    fi
fi

# TrafficCtl 模块
if echo "$PACKAGES" | grep -q "trafficctl"; then
    if [ -f shell/trafficctl.sh ]; then
        bash shell/trafficctl.sh || exit 1
    fi
fi

# Carbon 主题模块
if echo "$PACKAGES" | grep -q "luci-theme-carbon"; then
    if [ -f shell/carbon.sh ]; then
        bash shell/carbon.sh || exit 1
    fi
fi

# Netify Agent v5 模块
if echo "$PACKAGES" | grep -q "netify"; then
    if [ -f shell/netify.sh ]; then
        bash shell/netify.sh || exit 1
    fi
fi

# Cloudflared 模块
if echo "$PACKAGES" | grep -q "cloudflared"; then
    if [ -f shell/cloudflared.sh ]; then
        bash shell/cloudflared.sh || exit 1
    fi
fi

# DDNS-GO 模块
if echo "$PACKAGES" | grep -q "ddns-go"; then
    if [ -f shell/ddns-go.sh ]; then
        bash shell/ddns-go.sh || exit 1
    fi
fi

# 若构建 ssr-plus 则补充 mihomo 内核
if echo "$PACKAGES" | grep -q "luci-app-ssr-plus"; then
    echo "已选择 luci-app-ssr-plus，正在下载 mihomo 内核..."
    mkdir -p files/usr/bin
    MIHOMO_URL="https://github.com/MetaCubeX/mihomo/releases/download/v1.19.24/mihomo-linux-amd64-compatible-v1.19.24.gz"
    if ! http_fetch_to_file "$MIHOMO_URL" /tmp/mihomo.gz || ! gzip -dc /tmp/mihomo.gz > files/usr/bin/mihomo || [ ! -s files/usr/bin/mihomo ]; then
        rm -f /tmp/mihomo.gz
        gha_error "x86-64/build.sh" "Mihomo 内核下载或解压失败" "${LAST_HTTP_REASON:-无法生成有效的 files/usr/bin/mihomo}"
        exit 1
    fi
    rm -f /tmp/mihomo.gz
    chmod +x files/usr/bin/mihomo
    echo "已下载 mihomo 内核"
fi

# 构建镜像
echo "$(date '+%Y-%m-%d %H:%M:%S') - Building image with the following packages:"
echo "$PACKAGES"

# dropbear 与 openssh-server 默认都监听 22 端口，这里禁用 dropbear 服务，
# 但保留 dropbear 包（继续提供 ssh/scp/dbclient 客户端）。
if ! make image PROFILE="generic" PACKAGES="$PACKAGES" FILES="/home/build/immortalwrt/files" ROOTFS_PARTSIZE=$PROFILE DISABLED_SERVICES="dropbear"; then
    gha_error "x86-64/build.sh" "ImageBuilder 构建镜像失败" "make image 返回非零状态，请查看上方软件包依赖、软件源连通性或磁盘空间日志"
    echo "$(date '+%Y-%m-%d %H:%M:%S') - Error: Build failed!"
    exit 1
fi

echo "$(date '+%Y-%m-%d %H:%M:%S') - Build completed successfully."
