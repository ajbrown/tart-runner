#!/bin/bash
# Runs inside the base VM (as root). Makes every VM cloned from it run x86-64 binaries and
# linux/amd64 containers through Rosetta, provided tart runs it with --rosetta=rosetta.
set -euo pipefail
mkdir -p /media/rosetta
grep -q '^rosetta ' /etc/fstab || echo 'rosetta /media/rosetta virtiofs ro,nofail 0 0' >> /etc/fstab
cat > /usr/local/sbin/rosetta-binfmt <<'S'
#!/bin/sh
# x86-64 ELF magic/mask from Apple's Rosetta for Linux docs. F: open the interpreter now, so containers can use it.
[ -e /proc/sys/fs/binfmt_misc/rosetta ] && exit 0
echo ':rosetta:M::\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00:\xff\xff\xff\xff\xff\xfe\xfe\x00\xff\xff\xff\xff\xff\xff\xff\xff\xfe\xff\xff\xff:/media/rosetta/rosetta:CF' > /proc/sys/fs/binfmt_misc/register
S
chmod 755 /usr/local/sbin/rosetta-binfmt
cat > /etc/systemd/system/rosetta-binfmt.service <<'U'
[Unit]
Description=Run x86-64 binaries through Rosetta
After=media-rosetta.mount proc-sys-fs-binfmt_misc.mount
Requires=media-rosetta.mount
ConditionPathExists=/media/rosetta/rosetta
Before=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/rosetta-binfmt

[Install]
WantedBy=multi-user.target
U
systemctl daemon-reload
systemctl enable rosetta-binfmt.service >/dev/null 2>&1
