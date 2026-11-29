#!/bin/sh
set -e

for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.sources; do
  [ -f "$f" ] || continue
  sed -i 's|http://archive.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g; s|http://security.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g' "$f"
done

apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y nginx prometheus-node-exporter

systemctl enable --now nginx
systemctl enable --now prometheus-node-exporter

echo web-install-ok > /var/tmp/web-install-ok
wget -qO- http://127.0.0.1:9100/metrics | head -5
