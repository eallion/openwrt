#!/bin/sh

# 确保 root 的 SSH 公钥与权限正确，并让 SSH 配置在 sysupgrade 保留数据时不被重置。
#
# 说明：openssh-server 虽然在 Makefile 里把 /etc/ssh/sshd_config.d/ 和
# /root/.ssh/authorized_keys 声明为 conffiles，但构建 apk 时目录和未生成的文件
# 不会进入 conffiles_static，sysupgrade 默认不会备份它们。这里显式加入
# /etc/sysupgrade.conf，保证手动改的端口和新增的公钥能跨 sysupgrade 保留。
KEY='ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBOOhhY0sU/07iQ9lZp9Ketr+v+7pcZVc8ftNgJ15HSkPXuMygibmB5hs+BuuI1Ie3KvEVnn7AmjqD5kDrIH3/F3o84jiKzfBSE7rzWS6KiBqWkgLhiZseQ6kMyBbkq+EvQ== Dec 6 2026 ecdsa-384 eallions@gmail.com'
BLOB=$(echo "$KEY" | cut -d' ' -f2)

for p in /etc/ssh/sshd_config.d/ /root/.ssh/; do
    grep -qxF "$p" /etc/sysupgrade.conf 2>/dev/null || echo "$p" >> /etc/sysupgrade.conf
done

mkdir -p /root/.ssh

# ImageBuilder 以 root 运行且用 cp -p 复制 files/，镜像里的文件会保留宿主 uid；
# 这里强制改回 root，否则 sshd 的 StrictModes 会拒绝使用该 authorized_keys。
chown -R 0:0 /root/.ssh 2>/dev/null
chown -R 0:0 /etc/ssh/sshd_config.d 2>/dev/null

chmod 700 /root/.ssh
touch /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys

# 按 key blob 判重，避免注释变化导致重复追加；即使旧备份覆盖了文件也会补回默认公钥。
grep -qF "$BLOB" /root/.ssh/authorized_keys || echo "$KEY" >> /root/.ssh/authorized_keys

exit 0
