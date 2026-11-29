#!/bin/sh

for s in opennebula prometheus grafana-server one-discover-targets.timer one-autoscaler; do
  printf '%-28s enabled=%s active=%s\n' "$s" "$(systemctl is-enabled "$s" 2>/dev/null)" "$(systemctl is-active "$s" 2>/dev/null)"
done

echo '--- vms ---'
sudo -iu oneadmin onevm list

echo '--- mem ---'
free -h

echo '--- disk ---'
df -h /

echo '--- dashboard ---'
if [ -n "${GRAFANA_PASSWORD:-}" ]; then
  curl -sS -u "${GRAFANA_USER:-admin}:$GRAFANA_PASSWORD" \
    -o /dev/null -w 'grafana_dashboard=%{http_code}\n' \
    http://127.0.0.1:3000/api/dashboards/uid/cloudlab
else
  echo 'grafana_dashboard=SKIP (đặt GRAFANA_PASSWORD để kiểm tra)'
fi
curl -sS -o /dev/null -w 'sunstone=%{http_code}\n' http://127.0.0.1/
