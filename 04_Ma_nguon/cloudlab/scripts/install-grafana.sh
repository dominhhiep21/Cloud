#!/bin/sh
set -e
export DEBIAN_FRONTEND=noninteractive

apt-get install -y apt-transport-https software-properties-common wget gpg

mkdir -p /etc/apt/keyrings
wget -q -O - https://apt.grafana.com/gpg.key | gpg --batch --yes --dearmor -o /etc/apt/keyrings/grafana.gpg

echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" > /etc/apt/sources.list.d/grafana.list

apt-get update
apt-get install -y grafana

mkdir -p /etc/grafana/provisioning/datasources
cat > /etc/grafana/provisioning/datasources/prometheus.yml <<'EOF'
apiVersion: 1

datasources:
  - name: Prometheus
    uid: prometheus
    type: prometheus
    access: proxy
    url: http://127.0.0.1:9090
    isDefault: true
EOF

systemctl enable --now grafana-server
sleep 3

if [ -z "${GRAFANA_ADMIN_PASSWORD:-}" ] && [ -r /etc/cloudlab/grafana.pass ]; then
  GRAFANA_ADMIN_PASSWORD=$(cat /etc/cloudlab/grafana.pass)
fi

if [ -z "${GRAFANA_ADMIN_PASSWORD:-}" ]; then
  echo "Thiếu GRAFANA_ADMIN_PASSWORD. Đặt biến môi trường hoặc tạo /etc/cloudlab/grafana.pass (chmod 600)." >&2
  exit 1
fi

grafana cli admin reset-admin-password "$GRAFANA_ADMIN_PASSWORD" 2>/dev/null \
  || grafana-cli admin reset-admin-password "$GRAFANA_ADMIN_PASSWORD" 2>/dev/null \
  || true

systemctl restart grafana-server
sleep 2

echo '--- grafana ---'
systemctl is-active grafana-server
curl -sS -o /dev/null -w 'grafana_http=%{http_code}\n' http://127.0.0.1:3000/
