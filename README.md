# CloudLab — OpenNebula IaaS + Prometheus/Grafana + Autoscaling

**Đề tài:** Triển khai dịch vụ đám mây IaaS mã nguồn mở trên một laptop, giám sát tài nguyên máy ảo và tự động co giãn theo tải.

**Thực hiện:** Đỗ Minh Hiệp. Thông tin thành viên, mục tiêu và kế hoạch 4 tuần ở [phiếu đăng ký đề tài](06_Dang_ky_de_tai/Dang_ky_de_tai.md).

CloudLab là một private cloud thu nhỏ chạy trên một laptop Windows dùng Hyper-V. Một máy ảo Ubuntu 24.04 đóng vai trò front-end, chạy OpenNebula 6.10, KVM/libvirt, Prometheus, Grafana và bộ tự động co giãn. Các máy ảo nghiệp vụ chạy trong mạng ảo `172.16.100.0/24`, ra Internet qua NAT, và được cài agent giám sát tự động bằng cloud-init.

**Kết quả đã chạy thực tế ngày 29/11/2026:** JMeter gửi 824.386 request trong 120 giây (~6.866,8 req/s), 0 lỗi; CPU máy ảo lên ~99%; autoscaler tạo thêm 1 máy ảo khi vượt ngưỡng và xóa khi hết tải.

> **Trạng thái:** đã triển khai và kiểm chứng end-to-end trên lab. Số liệu và log nằm trong `05_Hinh_anh/evidence/`.

## Liên kết nhanh

| Hạng mục | Đường dẫn |
|---|---|
| Báo cáo | [01_Bao_cao/](01_Bao_cao/) — [PDF](01_Bao_cao/Bao_cao.pdf), [DOCX](01_Bao_cao/Bao_cao.docx), [Markdown](01_Bao_cao/Bao_cao.md) |
| Hướng dẫn cài đặt | [02_Huong_dan_cai_dat/](02_Huong_dan_cai_dat/) — [PDF](02_Huong_dan_cai_dat/Huong_dan_cai_dat.pdf), [DOCX](02_Huong_dan_cai_dat/Huong_dan_cai_dat.docx), [Markdown](02_Huong_dan_cai_dat/Huong_dan_cai_dat.md) |
| Mô tả mã nguồn | [03_Mo_ta_bo_ma_nguon/Mo_ta_ma_nguon.md](03_Mo_ta_bo_ma_nguon/Mo_ta_ma_nguon.md) |
| Mã nguồn | [04_Ma_nguon/cloudlab/](04_Ma_nguon/cloudlab/) |
| Kiến trúc chi tiết | [04_Ma_nguon/cloudlab/docs/KIEN_TRUC.md](04_Ma_nguon/cloudlab/docs/KIEN_TRUC.md) |
| Runbook kỹ thuật | [04_Ma_nguon/cloudlab/docs/RUNBOOK.md](04_Ma_nguon/cloudlab/docs/RUNBOOK.md) |
| Sơ đồ, hình ảnh, minh chứng | [05_Hinh_anh/](05_Hinh_anh/) |
| Đăng ký đề tài | [06_Dang_ky_de_tai/Dang_ky_de_tai.md](06_Dang_ky_de_tai/Dang_ky_de_tai.md) |
| Chạy lại demo | [07_Chay_lai_demo/Chay_lai_demo.md](07_Chay_lai_demo/Chay_lai_demo.md) |
| Đề bài gốc | [Project_details.pdf](Project_details.pdf) |

## 1. Kiến trúc

Hệ thống gồm hai tầng chức năng:

- **Tầng quản trị:** máy ảo front-end Ubuntu 24.04, chạy OpenNebula (Sunstone + XML-RPC API), KVM/libvirt, Prometheus, Grafana, dịch vụ discovery và autoscaler.
- **Tầng tài nguyên:** các máy ảo do OpenNebula tạo ra, chạy nginx và `node_exporter`, kết nối vào mạng ảo `vnet`.

```text
Người dùng / JMeter trên Windows host
   │  HTTP qua SSH tunnel :18080 · GUI/API
┌──▼──────────────────────────────────────────────┐
│ TẦNG QUẢN TRỊ — CloudLab VM (Ubuntu 24.04)      │
│ OpenNebula 6.10 (Sunstone, XML-RPC)             │
│ KVM/libvirt · Prometheus · Grafana              │
│ one-discover-targets · one-autoscaler           │
└──┬──────────────────────────────────────────────┘
   │ vnet 172.16.100.0/24 — NAT ra Internet
┌──▼──────────────────────────────────────────────┐
│ TẦNG TÀI NGUYÊN — máy ảo con                    │
│ ubuntu-web-2 (base) · autoscale-* (tạo/xóa)     │
│ nginx :80 · node_exporter :9100                 │
└─────────────────────────────────────────────────┘
```

![Sơ đồ kiến trúc CloudLab](05_Hinh_anh/cloudlab-architecture.png)

Toàn bộ hệ thống nằm trên một laptop Windows 10/11 có Hyper-V. Máy ảo front-end được bật nested virtualization để KVM hoạt động; đây là mô hình lab một node, không phải cụm nhiều máy vật lý.

### Luồng hoạt động

1. Người dùng tạo máy ảo từ Sunstone hoặc gọi API/CLI. OpenNebula xác thực, lập lịch và yêu cầu libvirt/KVM khởi động image Ubuntu.
2. Khi máy ảo boot lần đầu, cloud-init đọc context CD, cấu hình mạng và cài `nginx`, `prometheus-node-exporter`.
3. Mỗi 10 giây, `one-discover-targets.timer` gọi API OpenNebula, lấy IP của các máy ảo đang chạy và ghi vào file targets của Prometheus.
4. Prometheus scrape `:9100` mỗi 15 giây; Grafana hiển thị CPU và số máy ảo đang hoạt động.
5. JMeter gửi tải HTTP qua SSH tunnel vào nginx trong máy ảo đích.
6. Autoscaler đọc CPU từ Prometheus. Khi CPU vượt ngưỡng đủ số lần, nó gọi OpenNebula để tạo hoặc xóa máy ảo.

### Vì sao chọn cách này

- OpenNebula là control plane IaaS thực sự, còn KVM/libvirt là hypervisor bên dưới; không mô phỏng bằng Docker hay script giả lập.
- Agent giám sát được đưa vào bằng cloud-init, không cài tay qua SSH. Máy ảo scale-out dùng lại đúng template nên cũng được giám sát ngay.
- Discovery dùng API của IaaS thay vì sửa danh sách target thủ công, đáp ứng yêu cầu 2b.
- Prometheus dùng mô hình kéo: `node_exporter` chỉ mở cổng 9100, target được discovery sinh tự động; không có bước cấu hình tay trên server hay agent.
- Autoscaler là một service systemd riêng, gọi CLI `one*` (bên dưới là XML-RPC API của OpenNebula), không phụ thuộc thao tác GUI.

## 2. Thành phần

| Thành phần | Vai trò | Chi tiết |
|---|---|---|
| Windows + Hyper-V | Host vật lý | Bật nested virtualization; cấp 4 vCPU / 4 GB cho front-end |
| CloudLab front-end | Máy quản trị | Ubuntu 24.04.5, chạy toàn bộ control plane và monitoring |
| OpenNebula 6.10 | IaaS control plane | Sunstone, XML-RPC `:2633/RPC2`, CLI `one*` |
| KVM/libvirt | Hypervisor | Chạy các máy ảo Ubuntu/Alpine/CirrOS |
| `vnet` | Mạng ảo | `172.16.100.0/24`, gateway `.1`, NAT ra Internet, DNS `8.8.8.8` |
| Template `ubuntu-web` | Khuôn máy ảo | 1 vCPU / 1 GB, Ubuntu 24.04, context cloud-init |
| cloud-init | Bootstrap | Cài `nginx` + `prometheus-node-exporter` ở lần boot đầu |
| `node_exporter` | Agent trên máy ảo | Xuất metrics tại `:9100` |
| Prometheus | Monitoring server | Scrape 15 giây, `file_sd` refresh 10 giây |
| `one-discover-targets` | Service discovery | Timer 10 giây, đọc API OpenNebula, ghi target |
| Grafana | Dashboard | UID `cloudlab`; panel CPU và Active VMs |
| `one-autoscaler` | Controller | Python/systemd; ngưỡng 80/20, 3 mẫu, cooldown 60 giây |
| JMeter 5.6.3 | Load generator | 50 thread, ramp 5 giây, chạy 120 giây qua SSH tunnel |
| nginx | Web target | Trả trang demo và nhận tải HTTP |

## 3. Đối chiếu yêu cầu

| Mã | Yêu cầu theo đề bài | Cách CloudLab đáp ứng | Minh chứng |
|---|---|---|---|
| 1a | Cung cấp máy ảo | OpenNebula quản lý image Ubuntu 24.04, Alpine, CirrOS; template `ubuntu-web` tạo máy ảo 1 vCPU/1 GB có SSH key và VNC. Tạo được từ Sunstone hoặc `onetemplate instantiate`. | `onevm list`; máy ảo base `ubuntu-web-2` (ID 4); ảnh Sunstone |
| 1b | Mạng ảo cho phép truy cập từ máy ảo ra Internet | `vnet` `172.16.100.0/24`, gateway `172.16.100.1`, NAT qua front-end; máy ảo nhận IP và DNS `8.8.8.8`. | `curl -I https://example.com` chạy trong máy ảo; `onevnet show 0` |
| 1c | GUI và API điều khiển IaaS | Sunstone tại `http://<FRONTEND_IP>/`; XML-RPC API tại `http://<FRONTEND_IP>:2633/RPC2`; CLI `onevm`, `onetemplate`, `oneimage` dùng cùng API. | Tạo máy ảo bằng GUI và bằng CLI; endpoint API trả lời |
| 2a | Agent giám sát tự cài khi máy ảo được tạo | Template gắn `CONTEXT/USER_DATA`; cloud-init cài `nginx` + `prometheus-node-exporter`, bật service và ghi marker `/var/tmp/web-install-ok`. Không SSH, không chạy lệnh tay. Máy ảo scale-out dùng lại cùng template. | `cloud-init/user-data.yaml`, `opennebula/ubuntu-web.tmpl`; `/var/log/cloud-init-output.log`; `systemctl status prometheus-node-exporter` |
| 2b | Agent tự gửi dữ liệu về server, không cần người dùng cấu hình | Prometheus kéo (pull) metrics từ `node_exporter` tại `:9100`. `one-discover-targets.timer` chạy mỗi 10 giây, gọi `one.vmpool.info`, lọc máy ảo đang chạy tên `ubuntu-web*` hoặc `autoscale-*`, ghi `IP:9100` vào `/etc/prometheus/targets/vms.json`; Prometheus dùng `file_sd` refresh 10 giây. | `discovery/one-discover-targets.py`, `prometheus/prometheus.yml`; target `opennebula-vms` UP; Grafana Active VMs |
| 3a | Theo dõi tải tăng/giảm và tài nguyên máy ảo qua công cụ giám sát | JMeter 5.6.3, 50 thread, ramp 5 giây, chạy 120 giây, GET `/` qua tunnel `127.0.0.1:18080` vào nginx `172.16.100.3:80`. Grafana hiển thị CPU từng máy ảo và số máy ảo đang hoạt động. | `jmeter/jmeter-cloudlab.jmx`; `05_Hinh_anh/evidence/jmeter-summary.txt`; ảnh Grafana |
| 3b | Tự động scale out/in theo ngưỡng qua API IaaS | `one-autoscaler.py` chạy systemd, 15 giây/lần, lấy CPU từ Prometheus. CPU cao nhất `>= 80%` trong 3 mẫu liên tiếp thì `onetemplate instantiate`; CPU trung bình `<= 20%` trong 3 mẫu thì `onevm terminate --hard` máy ảo `autoscale-*` mới nhất. Các CLI `one*` gọi XML-RPC API `:2633/RPC2` bên dưới. Cooldown 60 giây, min 1 / max 2; không xóa máy ảo base. | `autoscaler/one-autoscaler.py`, `one-autoscaler.service`; `05_Hinh_anh/evidence/scaling-timeline.txt`; `journalctl -u one-autoscaler` |

## 4. Cấu trúc repo

```text
Cloud/
├─ 01_Bao_cao/                  # Báo cáo và ảnh minh họa
├─ 02_Huong_dan_cai_dat/        # Cài đặt từ máy trống
├─ 03_Mo_ta_bo_ma_nguon/        # Kiến trúc, luồng, mô tả module
├─ 04_Ma_nguon/cloudlab/        # Mã nguồn chạy được
│  ├─ opennebula/               # Template ubuntu-web, ghi chú DNS vnet
│  ├─ cloud-init/               # user-data cài nginx + node_exporter
│  ├─ prometheus/               # Scrape config + file_sd
│  ├─ discovery/                # one-discover-targets + service/timer
│  ├─ grafana/                  # Datasource + dashboard
│  ├─ autoscaler/               # one-autoscaler + systemd unit
│  ├─ jmeter/                   # jmeter-cloudlab.jmx
│  ├─ app/                      # Trang web demo
│  ├─ scripts/                  # Cài đặt, kiểm tra, trạng thái
│  └─ simulation/               # Mô phỏng logic scale, không cần IaaS
├─ 05_Hinh_anh/                 # Sơ đồ, ảnh, evidence
│  ├─ cloudlab-architecture.png
│  ├─ cloudlab-opennebula-autoscaling.drawio
│  └─ evidence/                 # jmeter-summary.txt, scaling-timeline.txt
├─ 06_Dang_ky_de_tai/           # Phiếu đăng ký đề tài
├─ 07_Chay_lai_demo/            # Runbook demo
├─ docs/                        # Bản sao sơ đồ
├─ Project_details.pdf          # Đề bài gốc
└─ README.md
```

- `04_Ma_nguon/cloudlab/` là phần mã nguồn nộp kèm. Các script trong `scripts/` dùng để cài và cấu hình lại front-end.
- `app/index.html` chỉ là trang web demo để JMeter tạo tải; phần "chương trình" chính là autoscaler và discovery.
- `05_Hinh_anh/evidence/` chứa số liệu dạng văn bản. Ảnh chụp Sunstone, Prometheus, Grafana, JMeter và `onevm list` được bổ sung trực tiếp vào `05_Hinh_anh/`.

## 5. Bắt đầu nhanh

### 5.1 Điều kiện

- Windows 10/11 Pro có Hyper-V và VT-x đã bật.
- Khoảng 16 GB RAM, còn trống ít nhất 30 GB đĩa.
- Ubuntu 24.04 cloud image hoặc ISO; kết nối Internet.
- JMeter 5.6.3 trên Windows host (hoặc máy khác), Java 17+.
- SSH client trên Windows.

### 5.2 Cài đặt

Đọc hướng dẫn trong [02_Huong_dan_cai_dat/Huong_dan_cai_dat.md](02_Huong_dan_cai_dat/Huong_dan_cai_dat.md) và làm theo thứ tự. Nếu cần lệnh chi tiết theo từng file, xem [README mã nguồn](04_Ma_nguon/cloudlab/README.md) và [RUNBOOK](04_Ma_nguon/cloudlab/docs/RUNBOOK.md).

1. Bật Hyper-V, tạo máy ảo front-end Ubuntu 24.04 (4 vCPU / 4 GB), bật nested virtualization.
2. Cài OpenNebula 6.10, KVM/libvirt, Sunstone.
3. Nạp image, tạo `vnet` và template `ubuntu-web`.
4. Cài Prometheus, Grafana, `node_exporter`; cấu hình discovery.
5. Cài autoscaler và service systemd.

Kiểm tra nhanh trên front-end:

```bash
cd 04_Ma_nguon/cloudlab
sh scripts/check_all.sh
sh scripts/status.sh
```

### 5.3 Chạy demo

Nếu lab đã cài sẵn, đi thẳng vào [07_Chay_lai_demo/Chay_lai_demo.md](07_Chay_lai_demo/Chay_lai_demo.md) và làm theo runbook; runbook kỹ thuật chi tiết nằm ở [04_Ma_nguon/cloudlab/docs/RUNBOOK.md](04_Ma_nguon/cloudlab/docs/RUNBOOK.md). Tóm tắt:

1. Mở Sunstone, kiểm tra host `ON`, network `vnet`, máy ảo base đang chạy.
2. Mở Grafana dashboard `cloudlab`: CPU thấp, Active VMs = 1.
3. Mở SSH tunnel tới máy ảo đích (giữ cửa sổ này):

```bash
ssh -i <SSH_KEY> -N -L 18080:172.16.100.3:80 <USER>@<FRONTEND_IP>
```

4. Chạy JMeter từ Windows host:

```bash
java -jar <JMETER_HOME>/bin/ApacheJMeter.jar -n -t 04_Ma_nguon/cloudlab/jmeter/jmeter-cloudlab.jmx -l results.jtl -j jmeter.log
```

5. Quan sát Grafana: CPU lên ~100%, Active VMs = 2; `onevm list` có máy ảo `autoscale-*`.
6. Dừng JMeter, chờ autoscaler xóa máy ảo; Active VMs trở về 1. Kiểm tra log:

```bash
sudo journalctl -u one-autoscaler -n 50 --no-pager
```

Không chạy JMeter bên trong máy ảo đích hoặc trên front-end. Windows host không định tuyến trực tiếp tới `172.16.100.0/24`, nên phải dùng SSH tunnel.

### 5.4 URL và tài khoản

| Dịch vụ | URL |
|---|---|
| OpenNebula Sunstone | `http://<FRONTEND_IP>/` |
| OpenNebula XML-RPC | `http://<FRONTEND_IP>:2633/RPC2` |
| Prometheus | `http://<FRONTEND_IP>:9090/` |
| Grafana | `http://<FRONTEND_IP>:3000/` |
| Dashboard | `http://<FRONTEND_IP>:3000/d/cloudlab/cloudlab-opennebula-vms` |

`<FRONTEND_IP>` là IP DHCP của máy ảo front-end, có thể đổi sau reboot. Kiểm tra bằng `ip a` trong console Hyper-V hoặc qua SSH.

Tài khoản lab không nằm trong repo này. Runbook cục bộ của nhóm (ngoài repo) có thông tin đăng nhập; không chép mật khẩu vào báo cáo, README hoặc mã nguồn nộp bài.

### 5.5 Kiểm tra hệ thống

Trên front-end:

```bash
sudo -iu oneadmin onevm list
systemctl status prometheus grafana-server one-discover-targets.timer one-autoscaler
curl -s 'http://127.0.0.1:9090/api/v1/query?query=up%7Bjob%3D%22opennebula-vms%22%7D'
sudo journalctl -u one-autoscaler -n 50 --no-pager
```

## 6. Kết quả đã chạy

| Hạng mục | Kết quả |
|---|---|
| Thời điểm | 29/11/2026, laptop 15,7 GB RAM; front-end 4 vCPU / 4 GB |
| Công cụ tải | JMeter 5.6.3: 50 thread, ramp 5 giây, chạy 120 giây, GET `/` |
| Tổng request | 824.386 |
| Throughput | ~6.866,8 request/giây |
| Thời gian phản hồi | Trung bình 7 ms; min 1 ms; max 63 ms |
| Lỗi | 0 (0,00%) |
| CPU máy ảo | ~99% khi có tải |
| Scale out | CPU 99,5% ở 3 mẫu liên tiếp; tạo `autoscale-1795947194` (VM 6) lúc 10:13:17 |
| Scale in | CPU thấp ở 3 mẫu liên tiếp; xóa VM 6 lúc 10:15:52 |
| Kết quả cuối | 1 → 2 → 1 máy ảo; máy ảo base không bị xóa |

Đây là số liệu của một lần chạy trên laptop thử nghiệm, không phải benchmark chuẩn. Kết quả thay đổi theo CPU/RAM của host, image và cấu hình mạng.

Minh chứng dạng văn bản:

- [`05_Hinh_anh/evidence/jmeter-summary.txt`](05_Hinh_anh/evidence/jmeter-summary.txt)
- [`05_Hinh_anh/evidence/scaling-timeline.txt`](05_Hinh_anh/evidence/scaling-timeline.txt)
- Sơ đồ: [`05_Hinh_anh/cloudlab-architecture.png`](05_Hinh_anh/cloudlab-architecture.png) và [`05_Hinh_anh/cloudlab-opennebula-autoscaling.drawio`](05_Hinh_anh/cloudlab-opennebula-autoscaling.drawio)

## 7. Giới hạn

- Lab một node, không có HA. Front-end là điểm lỗi duy nhất; mất front-end là mất cả IaaS lẫn monitoring.
- Front-end chỉ có 4 GB RAM nên giới hạn `MAX_VMS=2`, máy ảo 1 GB. Muốn scale nhiều hơn phải tăng RAM cho máy ảo Hyper-V.
- Autoscaler lưu trạng thái trong bộ nhớ service (bộ đếm, thời điểm hành động). Restart service sẽ reset cooldown và bộ đếm.
- Scale-in dùng `onevm terminate --hard`, không drain connection. Phù hợp lab, không phù hợp production.
- Monitoring chỉ thu thập metrics mức hệ điều hành từ `node_exporter`; chưa có metrics ứng dụng, tracing hay alerting.
- IP của front-end là DHCP; IP máy ảo trong `vnet` có thể đổi. Discovery tự cập nhật target, nhưng tunnel JMeter đang trỏ tới `172.16.100.3` cần kiểm tra lại nếu IP đổi.
- Grafana "Active VMs" đếm số target `up == 1`, không phải số VM trong OpenNebula. Máy ảo đang boot hoặc lỗi agent sẽ chưa được đếm.

## 8. Trước khi nộp

- [ ] Điền MSSV và thông tin trường/lớp vào [06_Dang_ky_de_tai/Dang_ky_de_tai.md](06_Dang_ky_de_tai/Dang_ky_de_tai.md).
- [ ] Chụp ảnh Sunstone, Prometheus Targets, Grafana, JMeter, `onevm list` và `journalctl`; lưu vào `05_Hinh_anh/`.
- [ ] Kiểm tra scripts không chứa mật khẩu literal: `install-grafana.sh` dùng `GRAFANA_ADMIN_PASSWORD`, `status.sh` dùng `GRAFANA_PASSWORD`.
- [ ] Kiểm tra báo cáo dài 10–15 trang, không dán mã nguồn, có phân công công việc và trích dẫn đầy đủ.
- [ ] Chạy lại toàn bộ quy trình trên máy sạch theo `02` và `07` để chắc repo tự tái lập được.
- [ ] Không commit ISO, VHD/VHDX, qcow2, file `.jtl`, log hay khóa SSH. `.gitignore` đã cấu hình; file `.jmx` được giữ để nộp kèm.
- [ ] Giữ `Project_details.pdf` ở root làm đề bài tham chiếu.

### Bảo mật và trích dẫn

- Không đưa mật khẩu `oneadmin`, mật khẩu Grafana, token API hay khóa SSH vào README, báo cáo, ảnh chụp hoặc lịch sử git.
- Mọi thư viện, image, đoạn mã hoặc tài liệu tham khảo phải được ghi nguồn trong báo cáo. Sử dụng không trích dẫn bị tính 0 điểm theo đề bài.
- Không sao chép mã nguồn từ repo khác. Nếu dùng lại, phải ghi rõ nguồn, giấy phép và phần chức năng được dùng.

## 9. Tài liệu tham khảo

1. OpenNebula 6.10 Documentation — <https://docs.opennebula.io/6.10/>
2. OpenNebula XML-RPC API — <https://docs.opennebula.io/6.10/integration_and_development/system_interfaces/api.html>
3. Prometheus Configuration, `file_sd_config` — <https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config>
4. Grafana Provisioning — <https://grafana.com/docs/grafana/latest/administration/provisioning/>
5. Apache JMeter User Manual — <https://jmeter.apache.org/usermanual/>
6. cloud-init Documentation — <https://cloudinit.readthedocs.io/>
7. Prometheus `node_exporter` — <https://github.com/prometheus/node_exporter>
8. nginx Documentation — <https://nginx.org/en/docs/>
9. Ubuntu Cloud Images — <https://cloud-images.ubuntu.com/>
10. Đề bài gốc: [`Project_details.pdf`](Project_details.pdf)
