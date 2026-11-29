# CloudLab — mã nguồn

Bộ mã nguồn cho bài tập lớn: dựng IaaS mã nguồn mở (OpenNebula) trên một laptop, giám sát máy ảo bằng Prometheus/Grafana và tự động co giãn số máy ảo theo tải.

Toàn bộ hệ thống chạy trong một máy ảo Hyper-V tên `CloudLab` (front-end). Các máy ảo do OpenNebula tạo ra nằm trong mạng riêng `vnet` và được giám sát qua node_exporter.

## Thành phần

| Thành phần | Vai trò |
|---|---|
| OpenNebula 6.10 | IaaS: tạo/quản lý máy ảo, mạng ảo; Sunstone + XML-RPC API + CLI |
| Prometheus | Kéo metric từ node_exporter của từng VM |
| `one-discover-targets.timer` | Sinh danh sách target cho Prometheus từ trạng thái OpenNebula mỗi 10 giây |
| Grafana | Dashboard CPU và số VM đang hoạt động |
| `one-autoscaler.service` | Scale out/in theo ngưỡng CPU, gọi API OpenNebula |
| JMeter | Tạo tải HTTP vào VM để kích hoạt autoscale |

## Cây thư mục

```text
cloudlab/
├── autoscaler/                 # Bộ điều khiển autoscale
│   ├── one-autoscaler.py       # Vòng lặp đọc Prometheus, gọi onevm/onetemplate
│   └── one-autoscaler.service  # Unit systemd (env: ngưỡng, min/max, cooldown)
├── discovery/                  # Đăng ký target tự động
│   ├── one-discover-targets.py # XML-RPC one.vmpool.info -> vms.json
│   ├── one-discover-targets.service
│   └── one-discover-targets.timer
├── prometheus/
│   └── prometheus.yml          # job opennebula-vms dùng file_sd
├── grafana/
│   ├── grafana-datasource.yml  # datasource UID "prometheus"
│   └── grafana-dashboard.json  # dashboard UID "cloudlab"
├── opennebula/
│   ├── ubuntu-web.tmpl         # template VM 1 vCPU / 1 GB, cloud-init
│   └── vnet-dns.txt            # ghi chú DNS cho vnet
├── cloud-init/
│   └── user-data.yaml          # bản tham chiếu của cloud-config trong template
├── jmeter/
│   └── jmeter-cloudlab.jmx     # 50 thread, 120 giây, GET /
├── scripts/
│   ├── install-cloudlab-services.sh   # cài autoscaler + discovery + prometheus.yml
│   ├── install-prometheus.sh
│   ├── install-grafana.sh
│   ├── setup-monitoring.sh            # biến thể cũ, đọc từ /tmp/cloudlab
│   ├── check_all.sh                   # kiểm tra cú pháp + simulation
│   ├── status.sh                      # báo trạng thái service/VM
│   ├── install-web.sh                 # cài nginx + exporter thủ công
│   ├── vm-setup-01.sh                 # LVM + APT mirror cho front-end
│   └── windows/
│       ├── setup-hyperv.ps1           # 4 GB, 4 vCPU, nested virtualization
│       └── fix-boot.ps1               # Secure Boot off, boot từ ISO
├── simulation/
│   └── simulate_scaling.py     # mô phỏng thuật toán, không cần cloud
├── app/
│   ├── index.html              # trang demo tĩnh (không bắt buộc)
│   └── README.md
├── docs/
│   ├── KIEN_TRUC.md            # kiến trúc, luồng dữ liệu, ánh xạ yêu cầu
│   └── RUNBOOK.md              # lệnh kiểm tra, khởi động lại, xử lý sự cố
├── requirements.txt            # không cần package Python ngoài stdlib
└── README.md
```

## Chạy nhanh

Các lệnh dưới đây chạy trên front-end (Ubuntu 24.04), trừ bước 1 và phần chạy JMeter của bước 7 (trên Windows host). Trước khi bắt đầu, copy thư mục này lên front-end và `cd` vào đó, ví dụ:

```powershell
scp -r -i <SSH_KEY> 04_Ma_nguon\cloudlab <SSH_USER>@<FRONTEND_IP>:~/cloudlab
```

```bash
cd ~/cloudlab
```

Thay placeholder trước khi chạy.

### 1. Chuẩn bị máy ảo Hyper-V (trên Windows host)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\windows\setup-hyperv.ps1
```

Script đặt 4 GB RAM tĩnh, 4 vCPU, bật nested virtualization và mở console. Nếu VM không boot sau khi cài, dùng `fix-boot.ps1`.

### 2. Chuẩn bị Ubuntu front-end

```bash
sudo bash scripts/vm-setup-01.sh
```

Mở rộng LVM root và đổi APT mirror sang `vn.archive.ubuntu.com`.

### 3. Cài OpenNebula và tài nguyên nền

Cài OpenNebula 6.10 theo tài liệu chính thức, sau đó:

- Import image Ubuntu 24.04 (cloud image).
- Tạo vnet `172.16.100.0/24`, gateway `172.16.100.1`, DNS `8.8.8.8`, dải IP `.2`–`.101`.
- Đăng ký template từ `opennebula/ubuntu-web.tmpl`:

  ```bash
  sudo -iu oneadmin onetemplate create opennebula/ubuntu-web.tmpl
  ```

- Bật IP forwarding và NAT để VM con ra Internet.

Kiểm tra:

```bash
sudo -iu oneadmin onehost list
sudo -iu oneadmin oneimage list
sudo -iu oneadmin onevnet show 0
sudo -iu oneadmin onetemplate list
```

### 4. Cài Prometheus và Grafana

```bash
sudo sh scripts/install-prometheus.sh

read -rsp 'Grafana admin password: ' GRAFANA_ADMIN_PASSWORD; echo
sudo mkdir -p /etc/cloudlab
printf '%s\n' "$GRAFANA_ADMIN_PASSWORD" | sudo tee /etc/cloudlab/grafana.pass >/dev/null
sudo chmod 600 /etc/cloudlab/grafana.pass
unset GRAFANA_ADMIN_PASSWORD

sudo sh scripts/install-grafana.sh
```

`install-grafana.sh` đọc `GRAFANA_ADMIN_PASSWORD` hoặc file `/etc/cloudlab/grafana.pass` (chmod 600). Script không chứa mật khẩu literal.

Datasource trong `grafana/grafana-datasource.yml` đã có UID `prometheus`; dashboard dùng cùng UID. Nếu Grafana đã có datasource UID khác, thay UID trong dashboard hoặc import qua UI:

```bash
sudo install -m 644 grafana/grafana-datasource.yml \
  /etc/grafana/provisioning/datasources/prometheus.yml
sudo systemctl restart grafana-server

export GRAFANA_USER='<GRAFANA_ADMIN_USER>'
read -rsp 'Grafana password: ' GRAFANA_PASS; echo
curl -sS -u "$GRAFANA_USER:$GRAFANA_PASS" \
  -H 'Content-Type: application/json' \
  -X POST http://127.0.0.1:3000/api/dashboards/db \
  --data-binary @grafana/grafana-dashboard.json
```

### 5. Cài autoscaler và discovery

```bash
sudo sh scripts/install-cloudlab-services.sh
```

Script copy file vào `/usr/local/bin`, cài unit/timer, sao lưu `prometheus.yml`, restart Prometheus, bật timer và autoscaler.

### 6. Tạo VM nền và kiểm tra

```bash
sudo -iu oneadmin onetemplate instantiate 1 --name ubuntu-web-2
sudo systemctl start one-discover-targets.service
cat /etc/prometheus/targets/vms.json
curl -s 'http://127.0.0.1:9090/api/v1/query?query=up%7Bjob%3D%22opennebula-vms%22%7D'
```

VM mới phải xuất hiện trong `vms.json` sau vài giây; target chỉ `up=1` khi VM đã ở trạng thái `runn` và cloud-init cài xong node_exporter (thường 30–90 giây kể từ lúc tạo).

### 7. Tạo tải (trên Windows host)

Mở tunnel giữ cửa sổ:

```powershell
ssh -i <SSH_KEY> -N -L 18080:<VM_IP>:80 <SSH_USER>@<FRONTEND_IP>
```

Chạy trong thư mục `04_Ma_nguon/cloudlab` để đường dẫn tương đối đúng:

```powershell
java -jar <JMETER_HOME>\bin\ApacheJMeter.jar `
  -n -t jmeter\jmeter-cloudlab.jmx `
  -l results.jtl -j jmeter.log
```

Theo dõi autoscaler:

```bash
sudo journalctl -u one-autoscaler -f
```

## Cấu hình autoscaler

Các biến nằm trong `autoscaler/one-autoscaler.service`:

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `TEMPLATE_ID` | `1` | Template dùng để tạo VM mới |
| `HIGH` | `80` | Ngưỡng CPU cao (%) |
| `LOW` | `20` | Ngưỡng CPU thấp (%) |
| `MIN_VMS` | `1` | Số VM tối thiểu (bảo vệ base VM) |
| `MAX_VMS` | `2` | Số VM tối đa |
| `INTERVAL` | `15` | Chu kỳ lấy mẫu (giây) |
| `COOLDOWN` | `60` | Chờ tối thiểu giữa hai hành động (giây) |
| `CONSEC` | `3` | Số chu kỳ liên tiếp trước khi hành động |

Đổi ngưỡng: sửa file unit (hoặc dùng `systemctl edit one-autoscaler`), sau đó:

```bash
sudo systemctl daemon-reload
sudo systemctl restart one-autoscaler
systemctl show one-autoscaler -p Environment
```

## Kiểm tra trước khi demo

```bash
sh scripts/check_all.sh
sh scripts/status.sh
```

`check_all.sh` kiểm tra cú pháp Python/shell, `promtool` và chạy simulation. `status.sh` in trạng thái service, VM, RAM/disk; phần kiểm tra dashboard chỉ chạy khi có `GRAFANA_PASSWORD`, nếu không sẽ in `SKIP`.

## Tài liệu

- [Kiến trúc hệ thống](docs/KIEN_TRUC.md) — sơ đồ, thành phần, luồng dữ liệu, ánh xạ yêu cầu 1a–3b.
- [Runbook](docs/RUNBOOK.md) — lệnh kiểm tra, khởi động lại, xem log, xử lý sự cố, dừng khẩn cấp.
- [Hướng dẫn cài đặt](../../02_Huong_dan_cai_dat/Huong_dan_cai_dat.md) — cài từ máy trống, chi tiết từng bước.
- [Mô tả bộ mã nguồn](../../03_Mo_ta_bo_ma_nguon/Mo_ta_ma_nguon.md) — mô tả chi tiết từng file và thuật toán.

## Bảo mật

Không commit hoặc đưa vào báo cáo:

- Nội dung `/var/lib/one/.one/one_auth` (tài khoản `oneadmin`).
- Khóa SSH riêng.
- Mật khẩu admin Grafana.
- Bất kỳ token API nào.

Hai script đã được sửa để không chứa credential literal: `scripts/install-grafana.sh` đọc `GRAFANA_ADMIN_PASSWORD` hoặc `/etc/cloudlab/grafana.pass`; `scripts/status.sh` chỉ kiểm tra dashboard khi có `GRAFANA_PASSWORD`. Chi tiết ở mục 12 của tài liệu mô tả mã nguồn.

## Ghi chú

- Front-end chỉ có 4 GB RAM; `MAX_VMS=2` để tránh thiếu RAM. Muốn nhiều VM hơn phải tăng RAM cho máy ảo Hyper-V và kiểm tra lại `MAX_VMS`.
- Không chạy IaaS KVM trong WSL2: WSL2 không có `/dev/kvm`.
- IP front-end là DHCP, có thể đổi sau reboot; kiểm tra bằng `ip a` trước khi mở tunnel hoặc dashboard.
- Mọi thao tác tạo/xóa VM trong demo nên đi qua OpenNebula để log và dashboard khớp nhau.
