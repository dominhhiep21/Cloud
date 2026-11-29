# Hình ảnh và bằng chứng

## Có sẵn

- `cloudlab-architecture.png`: sơ đồ kiến trúc CloudLab.
- `cloudlab-opennebula-autoscaling.drawio`: bản chỉnh sửa draw.io.
- `evidence/jmeter-summary.txt`: tổng hợp lần chạy JMeter thực tế.
- `evidence/scaling-timeline.txt`: trích log autoscaler khi scale out/in.

## Ảnh cần chụp thêm khi demo

1. Sunstone: host `ON`, network `vnet`, VM base đang chạy.
2. Prometheus: trang Targets có target `opennebula-vms` trạng thái UP.
3. Grafana: dashboard CPU và Active VMs.
4. JMeter: bảng summary hoặc màn hình console.
5. `onevm list` lúc có 2 VM và sau khi scale in còn 1 VM.
6. `journalctl -u one-autoscaler` hiện dòng `scaled out` / `scaled in`.

Đặt ảnh vào thư mục này và tham chiếu trong báo cáo. Không chụp màn hình có mật khẩu/token.
