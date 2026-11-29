# Chạy lại demo CloudLab

Tài liệu dành cho người vận hành đã có hệ thống cài sẵn theo `02_Huong_dan_cai_dat/Huong_dan_cai_dat.md`. Mục tiêu: đưa hệ thống từ trạng thái máy đã tắt về trạng thái demo được, rồi chạy lại kịch bản JMeter → scale out → dừng tải → scale in trong khoảng 15–20 phút.

Không có mật khẩu thật trong tài liệu này. Lấy thông tin đăng nhập từ người vận hành (xem mục 16). Thay hết placeholder `<...>` trước khi chạy lệnh.

## Quy ước placeholder

| Placeholder | Lấy ở đâu |
|---|---|
| `<FRONTEND_IP>` | IP của VM Hyper-V `CloudLab`, đổi sau mỗi lần reboot; lấy bằng `ip -4 a` trong console |
| `<USER>` | User SSH trên front-end, trong lab là `hiepdm` |
| `<SSH_KEY>` | Private key trên Windows, ví dụ `D:\CloudLab\ssh\cloudlab` |
| `<ONEADMIN_PASSWORD>` | Mật khẩu `oneadmin`, dùng cho Sunstone và API |
| `<GRAFANA_PASSWORD>` | Mật khẩu `admin` của Grafana |
| `<VM_ID>`, `<VM_IP>` | ID/IP VM base, lấy từ `onevm list` / `onevm show` |

## 1. Chuẩn bị trong 2 phút

Mở sẵn:

1. PowerShell A: SSH vào front-end.
2. PowerShell B: giữ tunnel `localhost:18080`.
3. PowerShell C: chạy JMeter.
4. Trình duyệt: 3 tab Sunstone, Prometheus, Grafana.
5. File test plan `D:\CloudLab\jmeter-cloudlab.jmx`, JMeter ở `D:\CloudLab\tools\apache-jmeter-5.6.3`.

Trên Windows nên đóng bớt Chrome/Docker/WSL để chừa RAM cho VM. Không chạy JMeter trên front-end: sẽ tranh CPU với OpenNebula và làm sai số đo.

## 2. Khởi động VM Hyper-V

Mở PowerShell (Administrator):

```powershell
Get-VM -Name CloudLab | Format-List Name, State, MemoryAssigned, ProcessorCount

# Nếu State = Off
Start-VM -Name CloudLab

# Mở console
vmconnect.exe localhost CloudLab
```

Nếu VM đang `Saved`/`Paused`, dùng `Resume-VM -Name CloudLab` (không cần `Start-VM`).

Trong console, đăng nhập bằng tài khoản `<USER>` (mật khẩu do người vận hành cung cấp).

## 3. Lấy IP mới và SSH

Trong console front-end:

```bash
hostname -I
ip -4 -br a
```

Ghi lại IP, đặt làm `<FRONTEND_IP>`. IP này do `Default Switch` cấp DHCP nên có thể khác lần trước.

Từ Windows:

```powershell
ping <FRONTEND_IP>

ssh -i <SSH_KEY> <USER>@<FRONTEND_IP> "hostname; uptime"
```

Nếu SSH báo host key thay đổi:

```powershell
ssh-keygen -R <FRONTEND_IP>
ssh -i <SSH_KEY> <USER>@<FRONTEND_IP>
```

Nếu SSH không vào được, dùng console kiểm tra:

```bash
systemctl status ssh --no-pager
sudo systemctl restart ssh
```

## 4. Kiểm tra dịch vụ

Trên front-end:

```bash
sudo systemctl is-active opennebula prometheus grafana-server \
  one-discover-targets.timer one-autoscaler

sudo systemctl is-active opennebula-sunstone opennebula-fireedge
sudo systemctl --failed --no-pager

sudo -iu oneadmin onehost list
sudo -iu oneadmin onevm list
sudo -iu oneadmin oneimage list
sudo -iu oneadmin onetemplate list
```

Mong đợi:

- Các service `active` (Sunstone/FireEdge có thể báo `inactive` nếu bản cài dùng FireEdge gộp, nhưng cổng 80 vẫn phải trả lời).
- `onehost list`: host ID 0, `STAT = ON`.
- `onevm list`: VM `ubuntu-web-2` ở `runn`; không còn `autoscale-*`.
- Image Ubuntu `rdy`, template `ubuntu-web` tồn tại.

Nếu service chưa chạy:

```bash
sudo systemctl start opennebula opennebula-sunstone opennebula-fireedge
sudo systemctl start prometheus grafana-server
sudo systemctl start one-discover-targets.timer one-autoscaler
```

Kiểm tra host OpenNebula:

```bash
sudo systemctl restart opennebula
sleep 20
sudo -iu oneadmin onehost list
sudo -iu oneadmin onehost show 0
```

Host phải chuyển từ `ERR`/`OFF` sang `ON`. Nếu vẫn `ERR`, xem `/var/log/one/oned.log` và mục 14.

### 4.1. Nếu VM base không chạy

```bash
sudo -iu oneadmin onevm list
```

Xử lý theo `STAT`:

| Trạng thái | Lệnh |
|---|---|
| `powe` (poweroff) | `sudo -iu oneadmin onevm boot <VM_ID>` |
| `stop` / `susp` | `sudo -iu oneadmin onevm resume <VM_ID>` |
| `unkn` | `sudo -iu oneadmin onevm recover <VM_ID>` rồi kiểm tra; nếu vẫn chưa chạy: `onevm boot <VM_ID>` |
| `fail` | Xem `/var/log/one/<VM_ID>.log`; sửa lỗi datastore/host rồi `onevm boot <VM_ID>` |

Nếu VM base đã bị xóa, tạo lại từ template:

```bash
sudo -iu oneadmin onetemplate instantiate 1 --name ubuntu-web-2
```

VM mới có thể nhận IP khác; cập nhật `<VM_IP>` ở bước 8.

Đợi VM `runn` rồi kiểm tra IP:

```bash
sudo -iu oneadmin onevm show <VM_ID> | grep -iE 'IP|STATE'
```

## 5. Mở giao diện

| Thành phần | URL | Đăng nhập |
|---|---|---|
| Sunstone | `http://<FRONTEND_IP>/` | `oneadmin` / `<ONEADMIN_PASSWORD>` |
| FireEdge (dự phòng) | `http://<FRONTEND_IP>:2616/` | `oneadmin` / `<ONEADMIN_PASSWORD>` |
| Prometheus | `http://<FRONTEND_IP>:9090/` | không |
| Prometheus targets | `http://<FRONTEND_IP>:9090/targets` | không |
| Grafana | `http://<FRONTEND_IP>:3000/` | `admin` / `<GRAFANA_PASSWORD>` |
| Dashboard | `http://<FRONTEND_IP>:3000/d/cloudlab/cloudlab-opennebula-vms` | như trên |

Trong Sunstone kiểm tra nhanh:

1. `Hosts`: host `localhost` màu xanh, `ON`.
2. `Networks` → `vnet`: dải `172.16.100.0/24`, lease của VM base.
3. `Images`: Ubuntu `rdy`.
4. `Templates`: `ubuntu-web`.
5. `VMs`: `ubuntu-web-2` đang `RUNNING`.

Trong Prometheus:

1. `Status` → `Targets`.
2. Job `opennebula-vms` phải `UP`, instance `<VM_IP>:9100`.
3. Job `prometheus` `UP`.

Trong Grafana:

1. Vào dashboard `CloudLab - OpenNebula VMs` (UID `cloudlab`).
2. Đặt time range `Last 15 minutes`, refresh `10s`.
3. Panel `CPU usage (%)` có đường của `ubuntu-web-2`; panel `Active VMs` = `1`.

Nếu dashboard không có, import lại `~/cloudlab/grafana/grafana-dashboard.json` theo hướng dẫn cài đặt mục 7.4.

## 6. Kiểm tra Prometheus, discovery

```bash
cat /etc/prometheus/targets/vms.json

sudo systemctl list-timers one-discover-targets.timer --no-pager
sudo journalctl -u one-discover-targets -n 10 --no-pager
```

Mong đợi JSON có một target:

```json
[
  {
    "targets": ["172.16.100.3:9100"],
    "labels": {"vm_name": "ubuntu-web-2", "role": "web"}
  }
]
```

IP trong file phải trùng `<VM_IP>`. Nếu file rỗng hoặc IP cũ:

```bash
sudo -u oneadmin /usr/local/bin/one-discover-targets.py
sleep 5
cat /etc/prometheus/targets/vms.json
```

Kiểm tra Prometheus thấy target:

```bash
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=up{job="opennebula-vms"}' |
  jq -r '.data.result[] | "\(.metric.vm_name) \(.metric.instance) up=\(.value[1])"'
```

Mong đợi:

```text
ubuntu-web-2 172.16.100.3:9100 up=1
```

Nếu `up=0` hoặc không có kết quả, xem mục 14 và hướng dẫn cài đặt mục 9.8. Không sửa scrape target bằng tay; discovery phải tự sinh.

## 7. Kiểm tra autoscaler

```bash
sudo systemctl status one-autoscaler --no-pager
sudo systemctl cat one-autoscaler | grep -E 'Environment|ExecStart'
sudo journalctl -u one-autoscaler -n 15 --no-pager
```

Mong đợi log gần nhất:

```text
max_cpu=8.4 avg_cpu=8.1 vms=1 high=0 low=1
```

Cấu hình phải còn:

```text
HIGH=80
LOW=20
MIN_VMS=1
MAX_VMS=2
INTERVAL=15
COOLDOWN=60
CONSEC=3
TEMPLATE_ID=1
```

Nếu `max_cpu=None`, Prometheus chưa có dữ liệu — quay lại mục 6. Không chạy JMeter khi autoscaler không đọc được CPU: sẽ không có scale out và demo thất bại.

Không đổi ngưỡng trong lúc demo. Nếu buộc phải đổi, dùng `systemctl edit` rồi `daemon-reload` + `restart`, sau đó chờ ít nhất 1 chu kỳ.

## 8. Lấy IP VM và mở tunnel

Trên front-end:

```bash
sudo -iu oneadmin onevm list
sudo -iu oneadmin onevm show <VM_ID> | grep -i ip
```

Đặt `<VM_IP>` theo kết quả (lab thường là `172.16.100.3`).

Kiểm tra từ front-end:

```bash
curl -s -o /dev/null -w 'nginx=%{http_code}\n' http://<VM_IP>/
curl -s -o /dev/null -w 'node_exporter=%{http_code}\n' http://<VM_IP>:9100/metrics
```

Cả hai phải `200`. Nếu nginx `000`, xem mục 14.

Mở PowerShell B và giữ cửa sổ này:

```powershell
ssh -i <SSH_KEY> -N -L 18080:<VM_IP>:80 <USER>@<FRONTEND_IP>
```

Tunnel đúng sẽ không in gì và không trả prompt. Kiểm tra ở PowerShell khác:

```powershell
curl.exe -s -o NUL -w "%{http_code}`n" http://127.0.0.1:18080/
```

Mong đợi `200`. Nếu `000`:

- Tunnel đã chết: mở lại.
- `<VM_IP>` sai: lấy lại từ `onevm show`.
- nginx trong VM chưa chạy: kiểm tra bằng SSH từ front-end.
- Cổng 18080 bận: xem mục 14.

## 9. Chạy JMeter

PowerShell C:

```powershell
Remove-Item D:\CloudLab\jmeter-results.jtl -ErrorAction SilentlyContinue
Remove-Item D:\CloudLab\jmeter.log -ErrorAction SilentlyContinue

java -jar D:\CloudLab\tools\apache-jmeter-5.6.3\bin\ApacheJMeter.jar `
  -n -t D:\CloudLab\jmeter-cloudlab.jmx `
  -l D:\CloudLab\jmeter-results.jtl `
  -j D:\CloudLab\jmeter.log
```

Test plan: 50 thread, ramp-up 5 giây, chạy 120 giây, `GET http://127.0.0.1:18080/`.

Kết quả tham khảo lần chạy lab:

```text
summary = 824386 in 00:02:00 = 6866.8/s Avg: 7 Min: 1 Max: 63 Err: 0 (0.00%)
```

Số liệu thay đổi theo host và VM. Điều quan trọng là `Err` thấp và throughput đủ lớn để CPU lên trên 80%.

Không cần chạy GUI; nếu chạy GUI để minh họa, mở `jmeter.bat`, load JMX, bấm Start, nhưng đóng GUI sau khi xong để tiết kiệm RAM.

## 10. Kịch bản quan sát

Mở thêm hai cửa sổ SSH:

```bash
# Cửa sổ 1
watch -n 2 'sudo -iu oneadmin onevm list'

# Cửa sổ 2
sudo journalctl -u one-autoscaler -f
```

Trên Grafana để dashboard ở `Last 15 minutes`, refresh `10s`.

| Thời điểm | Việc đang diễn ra | Dấu hiệu cần thấy |
|---|---|---|
| 0–5 giây | JMeter bắt đầu | CPU bắt đầu tăng |
| 5–30 giây | 50 thread đẩy tải | CPU VM base 90–100%; `high=1`, `high=2` |
| 45–75 giây | Autoscaler scale out | Log `scaled out: autoscale-... (VM n)`; `onevm list` có 2 VM; Grafana `Active VMs = 2` |
| 75–120 giây | VM mới boot + cloud-init | VM mới `runn`; CPU có thể dao động vì cài package |
| ~120 giây | JMeter kết thúc | CPU giảm mạnh; `low` bắt đầu tăng |
| 165–225 giây | Autoscaler scale in | Log `scaled in: VM n autoscale-...`; còn 1 VM; Grafana `Active VMs = 1` |

Thời gian có thể lệch do:

- CPU host đang bận.
- VM mới cài cloud-init (apt + node_exporter) mất 1–2 phút, CPU cao tạm thời làm `low_count` reset.
- `COOLDOWN=60` giây tính từ lần scale out gần nhất.

Các bằng chứng nên chỉ ra khi demo:

1. `journalctl -u one-autoscaler` có dòng `scaled out` và `scaled in`.
2. `onevm list` trước/sau mỗi lần.
3. Grafana: CPU tăng, `Active VMs` từ 1 → 2 → 1.
4. Prometheus: target mới của `autoscale-*` xuất hiện tự động, không sửa config.
5. `onevm show <AUTOSCALE_ID>` có IP và trạng thái chạy.

Xem lại log scale gần nhất:

```bash
sudo journalctl -u one-autoscaler --since '-10 min' --no-pager |
  grep -E 'scaled|max_cpu|vms='
```

## 11. Dừng tải và scale in

JMeter tự dừng sau 120 giây. Nếu chạy GUI, bấm Stop; nếu muốn dừng sớm, `Ctrl+C` ở PowerShell C.

Sau khi tải dừng:

```bash
# CPU phải giảm
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)' |
  jq -r '.data.result[] | "\(.metric.instance) \(.value[1])"'

# Chờ autoscaler
sudo journalctl -u one-autoscaler -f
```

Điều kiện scale in: `avg_cpu <= 20` trong 3 lần liên tiếp, đã hết cooldown, và `vms > MIN_VMS`.

Kiểm tra kết quả:

```bash
sudo -iu oneadmin onevm list
sudo journalctl -u one-autoscaler -n 40 --no-pager | grep -E 'scaled|low='
```

Mong đợi VM `autoscale-*` biến mất, chỉ còn `ubuntu-web-2`.

Nếu quá 3–4 phút vẫn chưa scale in:

- VM mới đang cài cloud-init, CPU còn cao.
- `MIN_VMS=1` nhưng `web_vms()` đang đếm sai do VM base đổi tên.
- Cooldown chưa hết.
- Prometheus không trả `avg_cpu`.

Không xóa VM thủ công nếu muốn chứng minh cơ chế tự động. Nếu buộc phải dọn:

```bash
sudo -iu oneadmin onevm terminate --hard <AUTOSCALE_ID>
```

và ghi chú rằng lần dọn đó là thao tác tay, không phải bằng chứng autoscaling.

## 12. Reset và khôi phục

### 12.1. Dọn VM autoscale còn sót

```bash
sudo -iu oneadmin onevm list
```

Với từng VM tên `autoscale-*`:

```bash
sudo -iu oneadmin onevm terminate --hard <AUTOSCALE_ID>
```

Chờ `onevm list` chỉ còn VM base. Không xóa `ubuntu-web-2`.

### 12.2. Khôi phục VM base

Xem bảng ở mục 4.1. Sau khi VM chạy lại, kiểm tra:

```bash
curl -I http://<VM_IP>/
curl -s http://<VM_IP>:9100/metrics | head -n 3
```

Nếu IP đổi, cập nhật `vms.json` bằng cách chờ timer 10 giây, rồi cập nhật tunnel.

### 12.3. Sau khi reboot front-end

Thứ tự kiểm tra:

1. **IP front-end:** `ip -4 a` trong console; cập nhật `<FRONTEND_IP>`.
2. **Service:** `systemctl is-active opennebula prometheus grafana-server one-discover-targets.timer one-autoscaler`.
3. **Host OpenNebula:** `onehost list` phải `ON`; nếu `ERR`, restart `opennebula` và chờ.
4. **VM base:** thường ở `unkn` sau reboot; `onevm recover <VM_ID>` rồi `onevm boot <VM_ID>` nếu cần.
5. **Mạng/NAT:** từ trong VM `curl -I https://example.com`; nếu lỗi, kiểm tra `net.ipv4.ip_forward` và rule MASQUERADE trên front-end.
6. **DNS:** kiểm tra `resolvectl status` trong VM; vnet vẫn giữ `DNS = 8.8.8.8`.
7. **Discovery:** chờ 10 giây, `cat /etc/prometheus/targets/vms.json`; nếu rỗng chạy tay script.
8. **Grafana:** database và dashboard nằm trên đĩa, không mất; đăng nhập lại nếu session hết.
9. **Autoscaler:** bộ đếm `high/low` reset, không ảnh hưởng; service tự chạy lại.

Kiểm tra NAT thủ công:

```bash
sudo sysctl net.ipv4.ip_forward
sudo iptables -t nat -S POSTROUTING | grep 172.16.100.0

# Nếu thiếu
sudo sysctl -w net.ipv4.ip_forward=1
sudo iptables -t nat -C POSTROUTING -s 172.16.100.0/24 \
  ! -d 172.16.100.0/24 -j MASQUERADE 2>/dev/null ||
sudo iptables -t nat -A POSTROUTING -s 172.16.100.0/24 \
  ! -d 172.16.100.0/24 -j MASQUERADE
```

Nếu muốn giữ rule sau reboot:

```bash
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent
sudo netfilter-persistent save
```

### 12.4. Trước khi demo lại

- [ ] Chỉ còn 1 VM web (`ubuntu-web-2`), không có `autoscale-*`.
- [ ] CPU VM base thấp (< 20%).
- [ ] `vms.json` có đúng 1 target, Prometheus `up=1`.
- [ ] Grafana `Active VMs = 1`.
- [ ] Autoscaler log có `max_cpu` khác `None`.
- [ ] Tunnel `18080` trả `200`.
- [ ] Đã xóa `jmeter-results.jtl` cũ để không nhầm kết quả.
- [ ] Ba tab trình duyệt mở đúng `<FRONTEND_IP>`.

## 13. Kiểm tra nhanh (copy/paste)

Chạy trên front-end:

```bash
echo "== services =="
for s in opennebula prometheus grafana-server one-discover-targets.timer one-autoscaler; do
  printf '%-28s %s\n' "$s" "$(systemctl is-active "$s")"
done

echo "== opennebula =="
sudo -iu oneadmin onehost list
sudo -iu oneadmin onevm list

echo "== targets =="
cat /etc/prometheus/targets/vms.json

echo "== prometheus =="
curl -s http://127.0.0.1:9090/-/healthy
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=up{job="opennebula-vms"}' |
  jq -r '.data.result[] | "\(.metric.vm_name) up=\(.value[1])"'

echo "== grafana =="
curl -s http://127.0.0.1:3000/api/health

echo "== sunstone =="
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1/
```

Kết quả đúng: tất cả service `active`; host `ON`; một VM `runn`; một target `up=1`; Prometheus `Healthy`; Grafana `database: ok`; Sunstone `200`/`302`.

## 14. Lỗi thường gặp khi demo

| Hiện tượng | Kiểm tra | Xử lý nhanh |
|---|---|---|
| SSH báo host key đổi | IP đã đổi | `ssh-keygen -R <FRONTEND_IP>` rồi SSH lại |
| SSH connection refused | VM tắt, sshd dừng | Mở console, `systemctl status ssh`, `sudo systemctl restart ssh` |
| Sunstone 502 | `systemctl status opennebula*`, cổng 80 | Restart `opennebula opennebula-sunstone opennebula-fireedge`; kiểm tra cổng 80 |
| Grafana không đăng nhập | `systemctl status grafana-server`, log | Reset mật khẩu `grafana cli admin reset-admin-password`; xem mục 9.7 tài liệu cài đặt |
| Dashboard trống | Datasource UID `prometheus` | Kiểm tra `grafana-datasource.yml`, restart Grafana, import lại dashboard |
| Target `opennebula-vms` DOWN | `curl <VM_IP>:9100/metrics` | Chờ cloud-init, bật `prometheus-node-exporter`, chạy lại discovery |
| `max_cpu=None` | `vms.json`, query `up` | Sửa target trước; không chạy JMeter |
| Không scale out | `journalctl`, `MAX_VMS`, cooldown | Đợi đủ 3 lần ≥ 80%; kiểm tra `vms < 2`; xem mục 9.9 |
| Không scale in | CPU VM mới, `low_count`, cooldown | Đợi thêm 1–2 chu kỳ; VM mới đang cài package |
| Tunnel trả `000` | `<VM_IP>`, nginx, cổng 18080 | Mở lại tunnel; `curl` từ front-end; đổi cổng |
| JMeter trả 403/502 | nginx trong VM | `systemctl status nginx`, `curl localhost` trong VM |
| VM base `unkn` | Host vừa reboot | `onevm recover <VM_ID>`, rồi `onevm boot <VM_ID>` |
| `onehost list` `ERR` | KVM/libvirt | `systemctl restart opennebula`, chờ 20–30 giây, xem `oned.log` |

Các lỗi cài đặt sâu hơn (Secure Boot, DNS vnet, SSH đứt khi tạo bridge, Grafana SQLite, 0x800705AA) nằm ở mục 9 của `Huong_dan_cai_dat.md`.

## 15. Checklist demo

- [ ] Front-end boot, lấy đúng `<FRONTEND_IP>`.
- [ ] SSH vào được, 5 service `active`.
- [ ] OpenNebula host `ON`, VM base `runn`.
- [ ] Sunstone mở được, thấy host/network/image/template/VM.
- [ ] Prometheus target `UP`, Grafana `Active VMs = 1`.
- [ ] Autoscaler log có `max_cpu` (không `None`).
- [ ] Tunnel `18080` trả `200`.
- [ ] JMeter chạy, CPU lên ≥ 80%.
- [ ] Có log `scaled out`, VM `autoscale-*` xuất hiện, Grafana = 2.
- [ ] Dừng tải, có log `scaled in`, còn 1 VM, Grafana = 1.
- [ ] Đã dọn VM autoscale và sẵn sàng chạy lại.

## 16. Ghi chú về thông tin đăng nhập

- `<ONEADMIN_PASSWORD>`: dùng cho Sunstone và XML-RPC API (`http://<FRONTEND_IP>:2633/RPC2`).
- `<GRAFANA_PASSWORD>`: tài khoản `admin` của Grafana.
- `<USER_PASSWORD>`: mật khẩu console/SSH của `<USER>` nếu chưa dùng key.
- `<SSH_KEY>`: private key trên Windows; không copy vào repo, không gửi qua chat.
- Mật khẩu do người vận hành quản lý. Không ghi lên bảng, không hiển thị khi quay màn hình, không đưa vào báo cáo nộp bài.
- Nếu mật khẩu từng bị lộ trong lúc demo, đổi lại sau buổi demo:

  ```bash
  sudo -iu oneadmin oneuser passwd 0 '<NEW_PASSWORD>'
  sudo grafana cli admin reset-admin-password '<NEW_GRAFANA_PASSWORD>'
  ```
