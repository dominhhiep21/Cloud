#!/bin/sh
set -e
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y prometheus

systemctl enable --now prometheus
sleep 2

echo '--- health ---'
curl -sS http://127.0.0.1:9090/-/healthy
echo
echo '--- version ---'
prometheus --version 2>&1 | head -3
echo '--- config ---'
promtool check config /etc/prometheus/prometheus.yml
echo '--- node exporter from VM ---'
curl -sS -o /dev/null -w 'vm_node_exporter=%{http_code}\n' --max-time 5 http://172.16.100.3:9100/metrics
curl -sS -o /dev/null -w 'vm_nginx=%{http_code}\n' --max-time 5 http://172.16.100.3/
