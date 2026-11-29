# PHIẾU ĐĂNG KÝ ĐỀ TÀI BÀI TẬP LỚN

> Phiếu đăng ký đề tài. Thay các placeholder `[...]` trước khi nộp. Không ghi mật khẩu, khóa SSH, token hay thông tin bí mật vào file này.

## 1. Thông tin chung

| Mục | Nội dung |
|---|---|
| Trường / Khoa | `[Tên trường]` / `[Tên khoa]` |
| Môn học | `[Tên môn học]` |
| Học kỳ / Năm học | `[Học kỳ]` / `[Năm học]` |
| Giảng viên hướng dẫn | `[Tên giảng viên]` |
| Nhóm | CloudLab |
| Ngày đăng ký | `[dd/mm/yyyy]` |

## 2. Tên đề tài

**Tiếng Việt:** CloudLab — Triển khai IaaS OpenNebula trên laptop, giám sát bằng Prometheus/Grafana và tự động co giãn theo tải.

**Tiếng Anh:** CloudLab — OpenNebula IaaS on a Laptop with Prometheus/Grafana Monitoring and Load-Based Autoscaling.

## 3. Thành viên nhóm

| STT | Họ và tên | MSSV | Vai trò dự kiến | Ghi chú |
|---|---|---|---|---|
| 1 | Đỗ Minh Hiệp | `[MSSV]` | IaaS/OpenNebula, Hyper-V, mạng/NAT, cloud-init, Prometheus/Grafana, autoscaler, JMeter, báo cáo | `[Ghi chú]` |

## 4. Mục tiêu

1. Triển khai một dịch vụ IaaS mã nguồn mở trên một laptop, có máy ảo, mạng ảo ra Internet và cả giao diện GUI lẫn API điều khiển.
2. Giám sát tài nguyên máy ảo theo cơ chế zero-touch: agent tự cài khi máy ảo được tạo và dữ liệu tự về server mà không cần cấu hình tay.
3. Dùng công cụ tạo tải để chứng minh tải tăng/giảm được phản ánh trên dashboard.
4. Tự động scale out/in qua API của IaaS khi CPU vượt ngưỡng, có giới hạn min/max và cooldown để tránh dao động.
5. Chứng minh toàn bộ bằng demo hệ thống thật, kèm mã nguồn, hướng dẫn chạy lại và báo cáo 10–15 trang.

## 5. Phạm vi

### Trong phạm vi

- Một front-end OpenNebula 6.10 all-in-one chạy trong máy ảo Hyper-V (Ubuntu 24.04, 4 vCPU / 4 GB).
- Hypervisor KVM/libvirt; image Ubuntu 24.04, Alpine và CirrOS.
- Một mạng ảo `vnet` `172.16.100.0/24` có NAT ra Internet.
- Template `ubuntu-web` 1 vCPU / 1 GB, cài `nginx` và `prometheus-node-exporter` bằng cloud-init.
- Prometheus, Grafana, discovery tự động và autoscaler Python.
- JMeter 5.6.3 chạy từ Windows host qua SSH tunnel.
- Ngưỡng minh họa 80/20, min 1 / max 2 máy ảo, cooldown 60 giây.

### Ngoài phạm vi

- High availability, multi-node, load balancer phần cứng, SLA production.
- TLS/SSO, phân quyền nhiều tenant, billing, backup và disaster recovery.
- Kubernetes/container orchestration.
- Đo hiệu năng chuẩn trên nhiều cấu hình phần cứng.

## 6. Công nghệ sử dụng

| Nhóm | Công nghệ | Mục đích |
|---|---|---|
| Ảo hóa | Hyper-V, nested virtualization, KVM/libvirt | Host laptop và hypervisor bên dưới |
| IaaS | OpenNebula 6.10: Sunstone, XML-RPC API, CLI `one*` | Quản lý máy ảo, image, template, mạng |
| Hệ điều hành | Ubuntu 24.04 cloud image, cloud-init | Máy ảo front-end và máy ảo nghiệp vụ |
| Web/agent | nginx, `prometheus-node-exporter` | Trang web nhận tải và xuất metrics |
| Giám sát | Prometheus, `file_sd`, Grafana | Thu thập, lưu trữ và hiển thị metrics |
| Tự động hóa | Python 3 (thư viện chuẩn), systemd | Discovery và autoscaler |
| Tạo tải | Apache JMeter 5.6.3 | Gửi tải HTTP qua SSH tunnel |
| Mạng | `vnet` `172.16.100.0/24`, NAT, SSH tunnel | Kết nối máy ảo và ra Internet |

## 7. Sản phẩm dự kiến

- Mã nguồn và script cài đặt trong repo, gồm template OpenNebula, cloud-init, cấu hình Prometheus, dashboard Grafana, autoscaler và JMeter plan.
- Hướng dẫn cài đặt từ máy trống và runbook chạy lại demo.
- Sơ đồ kiến trúc, ảnh chụp và log minh chứng cho từng yêu cầu 1a–3b.
- Báo cáo 10–15 trang (PDF/DOCX), không dán mã nguồn, có phân công công việc và trích dẫn tài liệu.
- Buổi demo trực tiếp: tạo máy ảo, giám sát, chạy JMeter, quan sát scale out/in.
- Phiếu đăng ký đề tài này.

## 8. Kế hoạch 4 tuần

| Tuần | Thời gian | Công việc chính | Kết quả cần đạt |
|---|---|---|---|
| 1 | `[dd/mm – dd/mm]` | Khảo sát; bật Hyper-V và nested virtualization; cài Ubuntu front-end; cài OpenNebula, KVM/libvirt; nạp image, tạo `vnet` và template | Tạo máy ảo từ GUI và CLI/API; máy ảo ra được Internet |
| 2 | `[dd/mm – dd/mm]` | Viết cloud-init cài agent; cài Prometheus, Grafana; làm discovery timer; kiểm tra target tự xuất hiện | Máy ảo mới tự lên monitoring không cần sửa target; dashboard CPU/Active VMs chạy |
| 3 | `[dd/mm – dd/mm]` | Viết autoscaler và systemd service; dựng JMeter plan, SSH tunnel; chạy tải, chỉnh ngưỡng/cooldown; ghi log | Scale out/in tự động qua API; có số liệu JMeter và timeline |
| 4 | `[dd/mm – dd/mm]` | Chạy lại end-to-end; dọn mã nguồn; viết báo cáo, phân công, trích dẫn; chụp minh chứng; kiểm tra và nộp | Báo cáo + mã nguồn + demo hoàn chỉnh, tái lập được |

## 9. Tiêu chí nghiệm thu

| Mã | Tiêu chí | Cách kiểm chứng |
|---|---|---|
| 1a | Tạo được máy ảo từ Sunstone và từ CLI/API; máy ảo chạy và SSH được | `onevm list` hiển thị trạng thái chạy; SSH vào máy ảo bằng key |
| 1b | Máy ảo trong `vnet` truy cập được Internet | Chạy `curl -I https://example.com` trong máy ảo, nhận HTTP 2xx/3xx |
| 1c | Có cả GUI và API điều khiển IaaS | Sunstone mở được; XML-RPC `:2633/RPC2` trả lời; CLI `one*` thao tác được |
| 2a | Máy ảo mới tự có agent giám sát, không cài tay | `systemctl status prometheus-node-exporter` active; có marker `/var/tmp/web-install-ok`; kiểm tra `/var/log/cloud-init-output.log` |
| 2b | Target tự xuất hiện và metrics tự về Prometheus | `vms.json` có IP máy ảo mới; query `up{job="opennebula-vms"} == 1`; Grafana Active VMs tăng; không sửa cấu hình tay |
| 3a | Tải tăng/giảm và tài nguyên máy ảo hiển thị trên dashboard | JMeter chạy 50 thread / 120 giây; Grafana CPU tăng rõ rệt; summary có số request, throughput, lỗi |
| 3b | Tự động scale out/in qua API IaaS theo ngưỡng | CPU `>= 80%` trong 3 mẫu → có VM `autoscale-*` mới; CPU trung bình `<= 20%` trong 3 mẫu → VM bị xóa; log có `scaled out`/`scaled in`; VM base còn nguyên |
| Chung | Hệ thống tái lập được từ repo | Làm theo `02_Huong_dan_cai_dat/` và `07_Chay_lai_demo/` trên máy sạch |
| Chung | Báo cáo đúng quy định | 10–15 trang, không dán mã nguồn, có phân công công việc, trích dẫn đầy đủ |
| Chung | Không lộ bí mật | Không có mật khẩu, token, khóa SSH trong repo, báo cáo hoặc ảnh chụp |

**Định nghĩa hoàn thành:** đạt 7/7 yêu cầu 1a–3b, demo chạy trực tiếp không cần thao tác cấu hình monitoring thủ công, repo tái lập được, báo cáo và mã nguồn được nộp đúng hạn.

## 10. Rủi ro chính và phương án

| Rủi ro | Phương án |
|---|---|
| Host không đủ RAM khi chạy nhiều máy ảo | Giữ front-end 4 GB, máy ảo 1 GB, `MAX_VMS=2`; đóng ứng dụng host khi demo |
| Nested virtualization không hoạt động | Kiểm tra `/dev/kvm` trong front-end; bật `ExposeVirtualizationExtensions` trong Hyper-V |
| IP DHCP thay đổi sau reboot | Kiểm tra `ip a`, cập nhật URL/tunnel; discovery lấy IP qua API nên target tự cập nhật |
| cloud-init lỗi hoặc cài agent chậm | Xem `/var/log/cloud-init-output.log`; kiểm tra mirror APT và DNS; chờ target lên trước khi kết luận |
| Autoscaler dao động liên tục | Dùng 3 mẫu liên tiếp, cooldown 60 giây, min/max rõ ràng; chỉ xóa VM `autoscale-*` |
| Mất thời gian do cài lại từ đầu | Giữ runbook `02`/`07` và script kiểm tra; chạy lại end-to-end trước khi nộp |

## 11. Xác nhận

| Đại diện nhóm | Giảng viên hướng dẫn |
|---|---|
| Đỗ Minh Hiệp | `[Họ tên giảng viên]` |
| `[Ký, ghi rõ họ tên]` | `[Ký, ghi rõ họ tên]` |
| Ngày: `[dd/mm/yyyy]` | Ngày: `[dd/mm/yyyy]` |
