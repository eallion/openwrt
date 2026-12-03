#!/bin/sh

# 按字典序排在 ImmortalWrt default-settings (99-default-settings) 之后执行：
# 仅当 UCI /etc/config/dhcp 已配置 logfacility 时，移除 99-default-settings 写回的
# log-facility=/dev/null，避免重复定义 log-facility 导致 dnsmasq 启动失败。
if uci -q show dhcp 2>/dev/null | grep -qE "^dhcp\.[^.]+\.logfacility='[^']+'" && [ -f /etc/dnsmasq.conf ]; then
    if grep -q '^[[:space:]]*log-facility=/dev/null[[:space:]]*$' /etc/dnsmasq.conf; then
        sed -i '/^[[:space:]]*log-facility=\/dev\/null[[:space:]]*$/d' /etc/dnsmasq.conf
    fi
fi

exit 0
