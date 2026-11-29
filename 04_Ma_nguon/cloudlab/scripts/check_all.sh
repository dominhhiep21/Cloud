#!/bin/sh
# Kiểm tra cú pháp source và cấu hình trước khi demo.
set -e

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)

echo "== Python syntax =="
python3 -m py_compile \
  "$ROOT/autoscaler/one-autoscaler.py" \
  "$ROOT/discovery/one-discover-targets.py" \
  "$ROOT/simulation/simulate_scaling.py"

echo "== Shell syntax =="
for script in "$ROOT"/scripts/*.sh; do
  sh -n "$script"
done

echo "== Prometheus config =="
if command -v promtool >/dev/null 2>&1; then
  promtool check config "$ROOT/prometheus/prometheus.yml"
else
  echo "promtool chưa có, bỏ qua."
fi

echo "== Simulation =="
python3 "$ROOT/simulation/simulate_scaling.py" >/dev/null
echo "OK"
