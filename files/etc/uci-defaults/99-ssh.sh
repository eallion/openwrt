#!/bin/sh

# 确保 root 的 SSH 公钥与权限正确。
#
# 说明：openssh-server 自带 /lib/upgrade/keep.d/openssh-server，已声明
# /etc/ssh/sshd_config.d/ 与 /root/.ssh/authorized_keys，sysupgrade 会原样保留，
# 因此这里不再重复写入 /etc/sysupgrade.conf；仅做所有权/权限修正与默认公钥兜底。
KEY='ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBOOhhY0sU/07iQ9lZp9Ketr+v+7pcZVc8ftNgJ15HSkPXuMygibmB5hs+BuuI1Ie3KvEVnn7AmjqD5kDrIH3/F3o84jiKzfBSE7rzWS6KiBqWkgLhiZseQ6kMyBbkq+EvQ== Dec 6 2026 ecdsa-384 eallions@gmail.com'
BLOB=$(echo "$KEY" | cut -d' ' -f2)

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
