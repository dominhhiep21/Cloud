#!/bin/sh
# Cài autoscaler, discovery và Prometheus config từ repo lên front-end.
# Chạy trên máy OpenNebula, sau khi đã cài OpenNebula và Prometheus.
set -e

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

install -m 755 "$ROOT/autoscaler/one-autoscaler.py" /usr/local/bin/one-autoscaler.py
install -m 755 "$ROOT/discovery/one-discover-targets.py" /usr/local/bin/one-discover-targets.py

install -m 644 "$ROOT/autoscaler/one-autoscaler.service" /etc/systemd/system/one-autoscaler.service
install -m 644 "$ROOT/discovery/one-discover-targets.service" /etc/systemd/system/one-discover-targets.service
install -m 644 "$ROOT/discovery/one-discover-targets.timer" /etc/systemd/system/one-discover-targets.timer

mkdir -p /etc/prometheus/targets
chown oneadmin:oneadmin /etc/prometheus/targets
chmod 755 /etc/prometheus/targets

if [ -f /etc/prometheus/prometheus.yml ]; then
    cp /etc/prometheus/prometheus.yml "/etc/prometheus/prometheus.yml.bak.$(date +%s)"
fi
install -m 644 "$ROOT/prometheus/prometheus.yml" /etc/prometheus/prometheus.yml

if command -v promtool >/dev/null 2>&1; then
    promtool check config /etc/prometheus/prometheus.yml
fi

systemctl daemon-reload
systemctl restart prometheus
systemctl enable --now one-discover-targets.timer
systemctl start one-discover-targets.service
systemctl enable --now one-autoscaler.service

echo "Đã cài services. Kiểm tra:"
echo "  systemctl status one-autoscaler one-discover-targets.timer"
echo "  journalctl -u one-autoscaler -f"
