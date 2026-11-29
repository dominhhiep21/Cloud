# Kiến trúc hệ thống CloudLab

**Cập nhật:** 2026-11-29
**Phạm vi:** kiến trúc triển khai của bộ mã nguồn trong `04_Ma_nguon/cloudlab`.

---

## 1. Mục tiêu kiến trúc

Hệ thống phải chứng minh bốn năng lực trên một laptop:

1. Tạo máy ảo từ giao diện và từ API.
2. Máy ảo có mạng riêng và ra được Internet.
3. Máy ảo mới tự động được giám sát mà không cần cấu hình tay.
4. Tải tăng/giảm được phản ánh trên dashboard và tự động kích hoạt scale out/in qua API của IaaS.

Ràng buộc thực tế quyết định kiến trúc:

- Một máy vật lý, 15,7 GB RAM; máy ảo front-end chỉ được cấp 4 GB.
- Không có `/dev/kvm` trong WSL2, nên IaaS phải chạy trong máy ảo Hyper-V có nested virtualization.
- Không có load balancer và không có cụm nhiều node; mọi thứ chạy trên một front-end.

Vì vậy kiến trúc được thiết kế **một node, hai tầng**: tầng điều khiển/giám sát nằm trên front-end, tầng tài nguyên là các VM con trong `vnet`.

---

## 2. Sơ đồ tổng thể

```text
┌───────────────────────────────────────────────────────────────────────────────┐
│ Windows 10 host — i5-13420H, 15.7 GB RAM                                      │
│                                                                               │
│  ┌──────────────────── Hyper-V VM "CloudLab" (front-end) ──────────────────┐  │
│  │ Ubuntu 24.04 · 4 vCPU · 4 GB · <FRONTEND_IP> (DHCP)                     │  │
│  │                                                                         │  │
│  │  TẦNG ĐIỀU KHIỂN                          TẦNG GIÁM SÁT                 │  │
│  │  ┌──────────────────────────────┐         ┌───────────────────────────┐ │  │
│  │  │ OpenNebula 6.10              │         │ Grafana :3000             │ │  │
│  │  │  • Sunstone          :80     │         │  dashboard UID cloudlab   │ │  │
│  │  │  • XML-RPC   :2633/RPC2      │         │                           │ │  │
│  │  │  • onevm/onetemplate (CLI)   │         │ Prometheus :9090          │ │  │
│  │  │  • KVM host localhost ID 0   │         │  job opennebula-vms       │ │  │
│  │  └──────────────▲───────────────┘         │  file_sd: targets/*.json  │ │  │
│  │                 │                         └─────────────▲─────────────┘ │  │
│  │                 │ CLI/API                               │ file_sd       │  │
│  │  ┌──────────────┴───────────────┐         ┌─────────────┴─────────────┐ │  │
│  │  │ one-autoscaler.service       │         │ one-discover-targets      │ │  │
│  │  │  đọc CPU, quyết định 80/20   │         │  .timer 10 s              │ │  │
│  │  │  COOLDOWN 60 s, CONSEC 3     │         │  XML-RPC → vms.json       │ │  │
│  │  └──────────────────────────────┘         └───────────────────────────┘ │  │
│  │                                                                         │  │
│  │  vnet 172.16.100.0/24 · gateway 172.16.100.1 · NAT → Internet           │  │
│  │    ├─ VM ubuntu-web-2   172.16.100.3   base, luôn giữ                   │  │
│  │    └─ VM autoscale-*    172.16.100.x   tối đa 1, có thể bị xóa          │  │
│  │         └─ nginx :80 · node_exporter :9100                              │  │
│  └─────────────────────────────────────────────────────────────────────────┘  │
│                                                                               │
│  JMeter 5.6.3 ──► 127.0.0.1:18080 ══ SSH tunnel ══► <VM_IP>:80                │
└───────────────────────────────────────────────────────────────────────────────┘
```

Ghi chú sơ đồ:

- Đường `══` là SSH local forward từ Windows host qua front-end tới VM con, vì host không có route tới `172.16.100.0/24`.
- Prometheus và Grafana nghe trên mọi interface; trong lab chỉ truy cập từ mạng nội bộ.
- Mũi tên autoscaler → OpenNebula là lời gọi CLI (`onetemplate instantiate`, `onevm terminate`), bên dưới CLI dùng XML-RPC.
- Luồng đọc CPU không vẽ trong sơ đồ để tránh chồng chéo: autoscaler gọi PromQL trên Prometheus, còn Prometheus scrape `IP:9100` của từng VM. Chi tiết ở mục 5.5.

---

## 3. Phân tầng

### 3.1 Tầng vật lý

| Thành phần | Vai trò |
|---|---|
| Windows 10 host | Chạy Hyper-V, JMeter, trình duyệt, SSH client |
| Hyper-V VM `CloudLab` | Máy chủ duy nhất của lab: điều khiển, giám sát, và chạy các VM con bằng KVM lồng |
| Ổ đĩa `D:` | Chứa VHDX, ISO, image, công cụ JMeter |

Nested virtualization là điều kiện bắt buộc: `Set-VMProcessor -ExposeVirtualizationExtensions $true`. Không có nó, KVM trong front-end không khởi động được.

### 3.2 Tầng điều khiển (control plane)

| Thành phần | Cổng | Vai trò |
|---|---|---|
| OpenNebula Sunstone | 80 | GUI quản trị: VM, template, image, network |
| OpenNebula XML-RPC | 2633 | API cho CLI và autoscaler |
| OpenNebula scheduler + KVM | nội bộ | Đặt VM lên host `localhost`, khởi tạo qua libvirt |
| `onevm`, `onetemplate`, `oneimage` | — | CLI dùng trong runbook và autoscaler |

OpenNebula là **nguồn sự thật duy nhất** về VM: ID, tên, trạng thái, IP. Mọi thành phần khác chỉ đọc hoặc dẫn xuất từ đây.

### 3.3 Tầng giám sát

| Thành phần | Cổng | Vai trò |
|---|---|---|
| `prometheus-node-exporter` trong từng VM | 9100 | Phơi metric CPU, RAM, disk, network |
| Prometheus | 9090 | Scrape, lưu time series, trả kết quả PromQL |
| `one-discover-targets.timer` | — | Sinh `vms.json` mỗi 10 giây |
| Grafana | 3000 | Dashboard CPU và số VM |
| `one-autoscaler.service` | — | Đọc Prometheus, gọi OpenNebula |

### 3.4 Tầng tài nguyên (data plane)

| Thành phần | Vai trò |
|---|---|
| VM `ubuntu-web-2` | Base VM, chạy nginx và node_exporter, nhận tải từ JMeter |
| VM `autoscale-*` | VM do autoscaler tạo, cùng template, cùng agent |
| `vnet` | Mạng riêng trên bridge `minionebr`, cấp IP động, NAT ra Internet |
| nginx | Trả trang web, tạo CPU load khi bị đánh đồng thời |

VM con không biết địa chỉ Prometheus. Chúng chỉ mở cổng 9100; việc thu thập do Prometheus chủ động thực hiện.

### 3.5 Tầng người dùng

| Kênh | Dùng để |
|---|---|
| Trình duyệt → `http://<FRONTEND_IP>/` | Sunstone |
| Trình duyệt → `http://<FRONTEND_IP>:3000/` | Grafana |
| SSH → front-end | Quản trị, xem log, chạy script |
| JMeter trên Windows → tunnel | Tạo tải vào VM |

---

## 4. Thành phần và trách nhiệm

| Thành phần | File | Trách nhiệm | Không làm gì |
|---|---|---|---|
| Autoscaler | `autoscaler/one-autoscaler.py` | Quyết định scale, gọi CLI | Không cài agent, không sửa Prometheus |
| Discovery | `discovery/one-discover-targets.py` | Sinh danh sách target | Không scrape, không quyết định scale |
| Prometheus | `prometheus/prometheus.yml` | Thu thập và lưu metric | Không tự tạo target |
| Grafana | `grafana/*` | Hiển thị | Không điều khiển hạ tầng |
| Template | `opennebula/ubuntu-web.tmpl` | Định nghĩa VM và cloud-init | Không chứa credential |
| Load tool | `jmeter/jmeter-cloudlab.jmx` | Tạo tải HTTP | Không chạy trong VM đích |
| Simulation | `simulation/simulate_scaling.py` | Kiểm thử logic cục bộ | Không gọi cloud |

Ranh giới này quan trọng khi trình bày: autoscaler không trực tiếp đọc `node_exporter`; nó đọc Prometheus. Nhờ vậy số liệu trên dashboard và quyết định scale dùng cùng một nguồn, không lệch nhau.

---

## 5. Luồng dữ liệu

### 5.1 Tạo máy ảo (1a, 1c)

```text
Người dùng → Sunstone :80 / XML-RPC :2633 / CLI
           → OpenNebula scheduler
           → KVM trên host localhost
           → VM boot từ image Ubuntu
           → OpenNebula cấp IP và contextualize mạng
           → cloud-init cấu hình mạng, cài nginx + node_exporter
```

Cùng một template được dùng cho cả base VM và VM autoscale. Đây là điều kiện để VM mới cũng có agent.

### 5.2 Cài agent (2a)

```text
Template CONTEXT.USER_DATA
  → cloud-init trong guest
  → đổi APT mirror
  → apt-get install nginx prometheus-node-exporter
  → systemctl enable --now
  → /var/tmp/web-install-ok
```

Không có bước SSH và không có thao tác tay. Nếu cloud-init lỗi, VM vẫn chạy nhưng không có exporter; khi đó target sẽ down và cần xem `/var/log/cloud-init-output.log`.

### 5.3 Đăng ký target (2b)

```text
one-discover-targets.timer (10 s)
  → one-discover-targets.service
  → đọc /var/lib/one/.one/one_auth
  → XML-RPC one.vmpool.info
  → lọc STATE=3, LCM_STATE=3, tên ubuntu-web* / autoscale-*
  → lấy IP từ TEMPLATE/NIC
  → ghi nguyên tử /etc/prometheus/targets/vms.json
  → Prometheus file_sd refresh (10 s)
  → scrape IP:9100 (15 s)
```

Độ trễ từ lúc VM ở trạng thái chạy đến lúc target xuất hiện: tối đa khoảng 20 giây cho discovery + `file_sd`, cộng tối đa 15 giây cho lần scrape kế tiếp. CPU có thể cần thêm 15–30 giây để `rate` đủ mẫu.

### 5.4 Hiển thị (3a)

```text
node_exporter :9100 → Prometheus :9090 → PromQL → Grafana :3000
```

Hai panel:

- CPU: `100 - avg by(instance)(rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100`.
- Active VMs: `count(up{job="opennebula-vms"} == 1)`.

### 5.5 Vòng điều khiển (3b)

```text
one-autoscaler.service (15 s)
  → PromQL lấy max/avg CPU
  → đếm VM đang chạy bằng onevm list --csv
  → nếu max ≥ 80 trong 3 chu kỳ và số VM < 2:
        onetemplate instantiate 1 --name autoscale-<epoch>
  → nếu avg ≤ 20 trong 3 chu kỳ và số VM > 1:
        onevm terminate --hard <ID mới nhất>
  → chờ COOLDOWN 60 s trước hành động kế tiếp
```

Điểm cần nhấn mạnh: quyết định dựa trên **cùng nguồn số liệu** mà Grafana đang vẽ. Không có vòng đo riêng bằng SSH hay `top`, nên biểu đồ và sự kiện scale khớp nhau.

### 5.6 Tạo tải (3a)

```text
JMeter (Windows) → 127.0.0.1:18080 → SSH tunnel → <VM_IP>:80 → nginx
```

JMeter chạy ngoài VM đích và ngoài front-end, nên tải đo được không bị nhiễu bởi chính công cụ đo.

---

## 6. Ánh xạ yêu cầu 1a–3b

| Mã | Yêu cầu | Cơ chế đáp ứng | Bằng chứng khi demo |
|---|---|---|---|
| 1a | Cung cấp máy ảo | Template `ubuntu-web`, instantiate qua Sunstone/CLI | `onevm list` có VM mới; console VNC |
| 1b | Mạng ảo ra Internet | vnet có gateway, front-end NAT | `curl -I https://example.com` trong VM |
| 1c | GUI và API | Sunstone :80, XML-RPC :2633, CLI | Tạo VM bằng GUI; tạo VM bằng `onetemplate instantiate` |
| 2a | Agent tự cài | cloud-init trong template | `/var/tmp/web-install-ok`, `systemctl status prometheus-node-exporter` |
| 2b | Dữ liệu tự về server | Discovery + `file_sd` | VM mới xuất hiện trong `vms.json` và `up=1` mà không sửa config |
| 3a | Theo dõi tải | JMeter + dashboard | CPU tăng gần 100%, panel Active VMs tăng |
| 3b | Scale tự động qua API | Autoscaler gọi CLI OpenNebula | Log `scaled out` / `scaled in`, VM `autoscale-*` xuất hiện/biến mất |

---

## 7. Quyết định thiết kế và đánh đổi

### 7.1 Mô hình kéo (pull) thay vì đẩy (push)

Prometheus scrape node_exporter thay vì để agent gửi về server.

- Ưu: không cần cấu hình địa chỉ server trong VM; thêm VM chỉ cần thêm target; agent đơn giản, không giữ hàng đợi.
- Nhược: server phải biết target; VM không gửi được nếu nằm sau NAT không có route. Trong lab, front-end ở cùng mạng với VM nên phù hợp.
- Với yêu cầu 2b, "tự động" được đáp ứng ở phía server bằng discovery, không phải ở phía agent.

### 7.2 `file_sd` thay vì sửa `static_configs`

- Ưu: Prometheus tự nạp lại target, không cần reload; discovery có thể ghi liên tục.
- Nhược: thêm một thành phần trung gian (timer + script) có thể lỗi; cần ghi nguyên tử để tránh file dở.
- Lựa chọn khác: Prometheus HTTP SD, Consul, hoặc remote write từ agent. `file_sd` là mức đơn giản nhất đủ đáp ứng.

### 7.3 CLI thay vì gọi XML-RPC trực tiếp trong autoscaler

- Ưu: `onevm list --csv` dễ parse; CLI đã xử lý auth, retry, định dạng; ít code.
- Nhược: sinh tiến trình mỗi chu kỳ; phụ thuộc định dạng text; khó xử lý lỗi chi tiết.
- Discovery thì gọi XML-RPC trực tiếp vì cần parse XML có cấu trúc và không có lệnh CLI tương đương thuận tiện.

### 7.4 Nhận diện VM theo tiền tố tên

- Ưu: đơn giản, nhìn thấy ngay trong `onevm list`.
- Nhược: đổi tên thủ công phá vỡ quy ước; nhãn `AUTOSCALED=YES` chỉ để truy vết.
- Hướng cải tiến: chọn theo nhãn, hoặc lưu ID vào state file.

### 7.5 Ngưỡng không đối xứng: max để mở, avg để đóng

- Mở rộng khi **một** VM nóng: bảo vệ trải nghiệm người dùng.
- Thu hẹp khi **toàn bộ** cụm nguội: tránh cắt tài nguyên khi còn VM đang gánh tải.
- Đánh đổi: có thể giữ VM lâu hơn cần thiết nếu một VM lẻ vẫn nhúc nhích quanh 20%.

### 7.6 Giới hạn 1–2 VM

- Xuất phát từ 4 GB RAM của front-end: mỗi VM 1 GB, cộng overhead KVM.
- Đánh đổi: demo chỉ chứng minh được một sự kiện scale out và một sự kiện scale in, không chứng minh co giãn nhiều bước.

---

## 8. Trạng thái và tính nhất quán

| Dữ liệu | Nguồn | Ai ghi | Ai đọc |
|---|---|---|---|
| Danh sách VM, trạng thái, IP | OpenNebula | OpenNebula | CLI, autoscaler, discovery |
| `vms.json` | Dẫn xuất từ OpenNebula | Discovery | Prometheus |
| Time series | Prometheus | Prometheus | Grafana, autoscaler |
| Quyết định scale | Autoscaler | Autoscaler (log) | Người vận hành |

Nguyên tắc: **không sửa tay `vms.json`**. Nếu file sai, chạy lại discovery. Nếu VM sai, sửa trong OpenNebula.

Khi có sai lệch, thứ tự kiểm tra:

1. `onevm list` — OpenNebula có đúng VM và trạng thái không?
2. `cat /etc/prometheus/targets/vms.json` — discovery có thấy không?
3. Prometheus `/api/v1/targets` — target có `up=1` không?
4. Grafana — dashboard có dữ liệu không?
5. `journalctl -u one-autoscaler` — autoscaler có đọc đúng CPU không?

---

## 9. Điểm yếu kiến trúc

| Điểm yếu | Ảnh hưởng | Giảm thiểu |
|---|---|---|
| Một front-end duy nhất | Chết front-end là mất cả điều khiển và giám sát | Chấp nhận trong lab; VM con vẫn chạy |
| 4 GB RAM | Không thể chạy nhiều VM | `MAX_VMS=2`, image nhẹ, tắt dịch vụ không dùng |
| Không có load balancer | VM mới không tự nhận traffic | Demo co giãn hạ tầng, không demo cân bằng tải |
| Prometheus không auth; Grafana dùng tài khoản admin cục bộ; cả hai không TLS | Lộ dữ liệu và quyền admin nếu mở ra ngoài | Chỉ dùng trong mạng lab; thêm reverse proxy nếu cần |
| Discovery phụ thuộc tên VM | VM đổi tên sẽ mất giám sát | Quy ước đặt tên, cân nhắc chuyển sang nhãn |
| Không có alerting | Không biết khi target down | Kiểm tra định kỳ bằng runbook |

---

## 10. Sơ đồ triển khai theo địa chỉ

```text
Internet
   ▲
   │ NAT (front-end)
   │
┌──┴────────────────────── front-end <FRONTEND_IP> ──────────────────────┐
│  Sunstone :80          Grafana :3000          Prometheus :9090         │
│  XML-RPC :2633         SSH :22                 discovery/autoscaler    │
│                                                                        │
│  vnet 172.16.100.0/24                                                  │
│  ┌──────────────────────┐      ┌──────────────────────┐                │
│  │ ubuntu-web-2         │      │ autoscale-<epoch>    │                │
│  │ 172.16.100.3         │      │ 172.16.100.x         │                │
│  │ nginx :80            │      │ nginx :80            │                │
│  │ node_exporter :9100  │      │ node_exporter :9100  │                │
│  └──────────────────────┘      └──────────────────────┘                │
└────────────────────────────────────────────────────────────────────────┘
```

IP cụ thể của front-end là DHCP và có thể đổi sau reboot. Các tài liệu vận hành dùng placeholder `<FRONTEND_IP>`; giá trị quan sát trong lần chạy 2026-11-29 là `172.19.41.163`.

---

## 11. Tài liệu liên quan

- [Runbook vận hành](RUNBOOK.md)
- [Mô tả bộ mã nguồn](../../../03_Mo_ta_bo_ma_nguon/Mo_ta_ma_nguon.md)
- [README mã nguồn](../README.md)
