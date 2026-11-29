#!/usr/bin/env bash
set -euo pipefail

echo '--- sudo check ---'
sudo -n true && echo SUDO_OK

echo '--- extend root ---'
sudo lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
sudo resize2fs /dev/ubuntu-vg/ubuntu-lv
df -h /

echo '--- apt sources before ---'
grep -R -n 'security.ubuntu.com\|archive.ubuntu.com' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null || true

for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.sources /etc/apt/sources.list.d/*.list; do
  [ -f "$f" ] || continue
  sudo sed -i 's|http://security.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g; s|http://archive.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g; s|https://security.ubuntu.com/ubuntu|https://vn.archive.ubuntu.com/ubuntu|g; s|https://archive.ubuntu.com/ubuntu|https://vn.archive.ubuntu.com/ubuntu|g' "$f"
done

echo '--- apt sources after ---'
grep -R -n 'URIs:\|^deb ' /etc/apt/sources.list /etc/apt/sources.list.d 2>/dev/null || true

echo '--- apt update ---'
sudo apt-get update
