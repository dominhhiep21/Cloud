#!/bin/sh
set -e

install -m 755 /tmp/cloudlab/one-discover-targets.py /usr/local/bin/one-discover-targets.py
install -m 755 /tmp/cloudlab/one-autoscaler.py /usr/local/bin/one-autoscaler.py

install -m 644 /tmp/cloudlab/one-discover-targets.service /etc/systemd/system/one-discover-targets.service
install -m 644 /tmp/cloudlab/one-discover-targets.timer /etc/systemd/system/one-discover-targets.timer
install -m 644 /tmp/cloudlab/one-autoscaler.service /etc/systemd/system/one-autoscaler.service

mkdir -p /etc/prometheus/targets
chown oneadmin:oneadmin /etc/prometheus/targets
chmod 755 /etc/prometheus/targets

cp /etc/prometheus/prometheus.yml /etc/prometheus/prometheus.yml.bak.$(date +%s)
install -m 644 /tmp/cloudlab/prometheus.yml /etc/prometheus/prometheus.yml
chown root:root /etc/prometheus/prometheus.yml

promtool check config /etc/prometheus/prometheus.yml

systemctl daemon-reload
systemctl restart prometheus
systemctl enable --now one-discover-targets.timer
systemctl start one-discover-targets.service
sleep 2

echo '--- targets ---'
cat /etc/prometheus/targets/vms.json

systemctl enable --now one-autoscaler.service
sleep 2

echo '--- autoscaler ---'
systemctl --no-pager -l status one-autoscaler.service | tail -15 || true

echo '--- prometheus targets ---'
curl -s 'http://127.0.0.1:9090/api/v1/query?query=up%7Bjob%3D%22opennebula-vms%22%7D'
echo
