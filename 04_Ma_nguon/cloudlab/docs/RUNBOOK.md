# Runbook vận hành CloudLab

**Cập nhật:** 2026-11-29
**Đối tượng:** người demo hoặc người trực hệ thống.
**Nguyên tắc:** mọi lệnh chạy trên front-end, trừ khi ghi rõ "trên Windows host". Không nhập mật khẩu trực tiếp vào lệnh; dùng biến phiên hoặc đọc từ file được bảo vệ.

---

## 0. Quy ước

| Placeholder | Ý nghĩa | Ví dụ |
|---|---|---|
| `<FRONTEND_IP>` | IP của máy ảo Hyper-V `CloudLab` | lấy bằng `ip -4 a` trên front-end |
| `<VM_IP>` | IP của VM con trong `vnet` | `onevm list` hoặc `vms.json` |
| `<VM_ID>` | ID VM trong OpenNebula | cột `ID` của `onevm list` |
| `<SSH_KEY>` | Khóa riêng để SSH | `D:\CloudLab\ssh\cloudlab` |
| `<SSH_USER>` | User đăng nhập front-end | `hiepdm` |
| `<JMETER_HOME>` | Thư mục cài JMeter | `D:\CloudLab\tools\apache-jmeter-5.6.3` |
| `$GRAFANA_USER`, `$GRAFANA_PASS` | Tài khoản Grafana, đặt trong phiên | không lưu vào repo |

Đặt biến phiên trên Windows PowerShell:

```powershell
$FRONTEND = "<FRONTEND_IP>"
$SSHKEY   = "<SSH_KEY>"
```

Trên front-end:

```bash
FRONTEND="<FRONTEND_IP>"
```

---

## 1. Truy cập

```bash
ssh -i <SSH_KEY> <SSH_USER>@<FRONTEND_IP>
```

Nếu IP đổi sau reboot, tìm lại trong console Hyper-V bằng `ip -4 -br a`, sau đó cập nhật biến và các URL.

Kiểm tra nhanh danh tính máy:

```bash
hostname
ip -4 -br a
free -h
df -h /
```

---

## 2. Kiểm tra sức khỏe trong 60 giây

```bash
for s in opennebula prometheus grafana-server one-discover-targets.timer one-autoscaler; do
  printf '%-30s enabled=%s active=%s\n' "$s" \
    "$(systemctl is-enabled "$s" 2>/dev/null)" \
    "$(systemctl is-active "$s" 2>/dev/null)"
done

sudo -iu oneadmin onevm list
```

Kỳ vọng:

- `opennebula`, `prometheus`, `grafana-server`, `one-autoscaler` ở trạng thái `active`.
- `one-discover-targets.timer` ở trạng thái `active (waiting)`.
- `onevm list` có ít nhất VM base `ubuntu-web-2` ở trạng thái `runn`.

Kiểm tra cổng:

```bash
ss -ltnp | grep -E ':(80|2633|3000|9090)\b'
```

Kiểm tra HTTP:

```bash
curl -s -o /dev/null -w 'sunstone=%{http_code}\n'   http://127.0.0.1/
curl -s -o /dev/null -w 'prometheus=%{http_code}\n' http://127.0.0.1:9090/-/healthy
curl -s -o /dev/null -w 'grafana=%{http_code}\n'    http://127.0.0.1:3000/api/health
```

`prometheus` và `grafana` trả `200`; Sunstone có thể trả `200` hoặc `302` (chuyển tới trang đăng nhập).

---

## 3. Quản lý service

```bash
sudo systemctl status prometheus --no-pager
sudo systemctl status grafana-server --no-pager
sudo systemctl status one-autoscaler --no-pager
sudo systemctl status one-discover-targets.timer --no-pager
```

Khởi động lại một thành phần:

```bash
sudo systemctl restart prometheus
sudo systemctl restart grafana-server
sudo systemctl restart one-autoscaler
sudo systemctl restart one-discover-targets.timer
```

Sau khi sửa file unit:

```bash
sudo systemctl daemon-reload
sudo systemctl restart one-autoscaler
```

Xem log:

```bash
sudo journalctl -u one-autoscaler -n 100 --no-pager
sudo journalctl -u one-autoscaler -f
sudo journalctl -u one-discover-targets.service -n 50 --no-pager
sudo journalctl -u prometheus -n 50 --no-pager
sudo journalctl -u grafana-server -n 50 --no-pager
```

Lọc theo thời gian:

```bash
sudo journalctl -u one-autoscaler --since "15 min ago" --no-pager
```

---

## 4. Prometheus

### 4.1 Cấu hình và tính hợp lệ

```bash
promtool check config /etc/prometheus/prometheus.yml
sudo systemctl reload prometheus 2>/dev/null || sudo systemctl restart prometheus
```

`reload` chỉ hoạt động nếu unit có `ExecReload`; nếu không, dùng `restart`.

### 4.2 Kiểm tra target

```bash
curl -s http://127.0.0.1:9090/api/v1/targets \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(t["labels"].get("vm_name"), t["scrapeUrl"], t["health"]) for t in d["data"]["activeTargets"]]'
```

Kỳ vọng mỗi VM một dòng, `health=up`. Nếu có `down`, xem mục 11.

Kiểm tra file discovery:

```bash
cat /etc/prometheus/targets/vms.json
```

File phải là JSON hợp lệ, mỗi VM một phần tử, cổng `9100`.

### 4.3 Truy vấn CPU

```bash
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)'
```

Kết quả phải có một series cho mỗi VM đang chạy. Nếu rỗng, kiểm tra target và thời gian chạy của VM (mới boot cần 15–30 giây để có đủ mẫu `rate`).

Đếm VM đang giám sát:

```bash
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=count(up{job="opennebula-vms"} == 1)'
```

### 4.4 Kiểm tra Prometheus tự scrape chính nó

```bash
curl -s http://127.0.0.1:9090/api/v1/query?query=up
```

Nếu job `prometheus` down, Prometheus có vấn đề nội bộ hoặc sai giờ hệ thống.

---

## 5. Discovery

### 5.1 Trạng thái timer

```bash
systemctl list-timers one-discover-targets.timer
systemctl status one-discover-targets.timer --no-pager
```

Kỳ vọng `NEXT` cách hiện tại không quá 10–11 giây.

### 5.2 Chạy lại ngay

```bash
sudo systemctl start one-discover-targets.service
sudo journalctl -u one-discover-targets.service -n 20 --no-pager
```

Dòng log cuối có dạng `targets=<n>`. So sánh `<n>` với số VM web đang chạy.

### 5.3 Kiểm tra quyền

```bash
ls -l /etc/prometheus/targets/vms.json
sudo -u oneadmin test -r /var/lib/one/.one/one_auth && echo AUTH_OK
```

`vms.json` phải đọc được bởi user `prometheus` (thường `644`). Thư mục `/etc/prometheus/targets` phải ghi được bởi `oneadmin`.

### 5.4 Xử lý file sai

Không sửa tay. Chạy lại service; nếu vẫn sai, kiểm tra XML-RPC:

```bash
sudo -iu oneadmin onevm list
sudo -iu oneadmin onevm list --csv | head
```

Nếu CLI đúng mà file sai, chạy script trực tiếp để thấy lỗi:

```bash
sudo -u oneadmin env HOME=/var/lib/one ONE_AUTH=/var/lib/one/.one/one_auth \
  /usr/local/bin/one-discover-targets.py
```

---

## 6. Autoscaler

### 6.1 Trạng thái và cấu hình hiện hành

```bash
systemctl status one-autoscaler --no-pager
systemctl show one-autoscaler -p Environment
```

Đối chiếu `HIGH`, `LOW`, `MIN_VMS`, `MAX_VMS`, `COOLDOWN`, `CONSEC`, `TEMPLATE_ID` với ý định demo.

### 6.2 Theo dõi log

```bash
sudo journalctl -u one-autoscaler -f
```

Dòng trạng thái mỗi 15 giây:

```text
max_cpu=99.1 avg_cpu=99.1 vms=1 high=3 low=0
```

Khi hành động:

```text
scaled out: autoscale-1764400000 (VM 7)
scaled in: VM 7 autoscale-1764400000
```

### 6.3 Chạy foreground để debug

Chỉ làm khi đã dừng service, tránh hai tiến trình cùng scale:

```bash
sudo systemctl stop one-autoscaler

sudo -u oneadmin env \
  HOME=/var/lib/one \
  ONE_AUTH=/var/lib/one/.one/one_auth \
  TEMPLATE_ID=1 HIGH=80 LOW=20 MIN_VMS=1 MAX_VMS=2 \
  INTERVAL=15 COOLDOWN=60 CONSEC=3 \
  /usr/local/bin/one-autoscaler.py
```

`Ctrl+C` để dừng, sau đó `sudo systemctl start one-autoscaler`.

### 6.4 Đổi ngưỡng

Cách an toàn là drop-in, không sửa file gốc:

```bash
sudo systemctl edit one-autoscaler
```

Thêm:

```ini
[Service]
Environment=HIGH=75
Environment=LOW=25
```

Sau đó:

```bash
sudo systemctl daemon-reload
sudo systemctl restart one-autoscaler
systemctl show one-autoscaler -p Environment
```

Kiểm tra log để chắc giá trị mới có hiệu lực. Nếu muốn khôi phục, xóa file drop-in:

```bash
sudo rm /etc/systemd/system/one-autoscaler.service.d/override.conf
sudo systemctl daemon-reload
sudo systemctl restart one-autoscaler
```

### 6.5 Kiểm tra thủ công điều kiện scale

```bash
# CPU hiện tại
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)'

# Số VM đang chạy
sudo -iu oneadmin onevm list
```

Nếu CPU thấp, `vms=1`, `low=3` mà không có `scaled in`: kiểm tra `MIN_VMS` và `COOLDOWN`. Nếu CPU cao, `vms=1`, `high=3` mà không có `scaled out`: kiểm tra `MAX_VMS`, `TEMPLATE_ID` và quyền của `oneadmin`.

---

## 7. Grafana

### 7.1 Health

```bash
curl -s http://127.0.0.1:3000/api/health
```

### 7.2 Đăng nhập không lộ mật khẩu

```bash
export GRAFANA_USER='<GRAFANA_ADMIN_USER>'
read -rsp 'Grafana password: ' GRAFANA_PASS; echo
```

Kiểm tra dashboard:

```bash
curl -s -u "$GRAFANA_USER:$GRAFANA_PASS" \
  http://127.0.0.1:3000/api/dashboards/uid/cloudlab \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("dashboard",{}).get("title"), "panels:", len(d.get("dashboard",{}).get("panels",[])))'
```

Kỳ vọng `CloudLab - OpenNebula VMs panels: 2`.

Kiểm tra datasource:

```bash
curl -s -u "$GRAFANA_USER:$GRAFANA_PASS" \
  http://127.0.0.1:3000/api/datasources \
  | python3 -c 'import json,sys; [print(d["name"], d["uid"], d["type"], d["url"]) for d in json.load(sys.stdin)]'
```

UID phải là `prometheus`. Nếu UID khác, dashboard sẽ báo không tìm thấy datasource; cài lại `grafana/grafana-datasource.yml` và restart Grafana.

### 7.3 Nạp lại dashboard

```bash
curl -sS -u "$GRAFANA_USER:$GRAFANA_PASS" \
  -H 'Content-Type: application/json' \
  -X POST http://127.0.0.1:3000/api/dashboards/db \
  --data-binary @grafana/grafana-dashboard.json
```

---

## 8. Demo tải và quan sát scale

### 8.1 Mở tunnel (Windows host)

```powershell
ssh -i <SSH_KEY> -N -L 18080:<VM_IP>:80 <SSH_USER>@<FRONTEND_IP>
```

Giữ cửa sổ này mở. Nếu báo `address already in use`, đổi cổng trái, ví dụ `-L 18081:<VM_IP>:80`, và cập nhật port trong JMeter plan.

Kiểm tra tunnel:

```powershell
curl.exe -s -o NUL -w "%{http_code}`n" http://127.0.0.1:18080/
```

### 8.2 Chạy JMeter

Chạy trong thư mục `04_Ma_nguon/cloudlab` để đường dẫn tương đối đúng:

```powershell
java -jar <JMETER_HOME>\bin\ApacheJMeter.jar `
  -n -t jmeter\jmeter-cloudlab.jmx `
  -l results.jtl -j jmeter.log
```

Test plan chạy 50 thread trong 120 giây.

### 8.3 Quan sát

Trên front-end:

```bash
sudo journalctl -u one-autoscaler -f
```

Trong cửa sổ khác (gia hạn sudo trước để `watch` không bị hỏi mật khẩu):

```bash
sudo -v
watch -n 5 'sudo -iu oneadmin onevm list'
```

Kỳ vọng:

1. CPU VM lên gần 100%, hiển thị trên Grafana.
2. Sau khoảng 45–90 giây, log có `scaled out`, `onevm list` xuất hiện `autoscale-*`.
3. VM mới xuất hiện trong `vms.json` và trên dashboard với `up=1`.
4. Dừng JMeter; sau 45–90 giây log có `scaled in`, VM `autoscale-*` biến mất.

### 8.4 Dừng tải

`Ctrl+C` ở cửa sổ JMeter. Không cần xóa `.jtl` ngay; file dùng để đối chiếu.

---

## 9. Dừng khẩn cấp

Mục tiêu: ngăn autoscaler tạo/xóa thêm VM, dọn VM autoscale, giữ nguyên base VM và dữ liệu giám sát.

### 9.1 Thứ tự

```bash
# 1. Dừng autoscaler trước, để không có hành động mới
sudo systemctl stop one-autoscaler

# 2. Xem danh sách VM
sudo -iu oneadmin onevm list

# 3. Xóa từng VM autoscale (thay <VM_ID>)
sudo -iu oneadmin onevm terminate --hard <VM_ID>

# 4. Xác nhận chỉ còn base VM
sudo -iu oneadmin onevm list
```

Trên Windows host: `Ctrl+C` cửa sổ JMeter và cửa sổ tunnel.

### 9.2 Dừng toàn bộ monitoring (nếu cần)

```bash
sudo systemctl stop one-autoscaler one-discover-targets.timer prometheus grafana-server
```

Không dừng `opennebula` trừ khi tắt lab; VM con vẫn chạy và vẫn truy cập được nếu chỉ dừng monitoring.

### 9.3 Khôi phục sau dừng khẩn cấp

```bash
sudo systemctl start prometheus grafana-server
sudo systemctl start one-discover-targets.timer
sudo systemctl start one-discover-targets.service
sudo systemctl start one-autoscaler
```

Kiểm tra lại theo mục 2.

---

## 10. Khởi động lại toàn bộ theo thứ tự

```bash
# 1. OpenNebula (tên unit có thể khác nhau tùy bản cài)
systemctl list-units 'opennebula*' --no-pager
sudo systemctl start opennebula opennebula-sunstone

# 2. Giám sát
sudo systemctl start prometheus
sudo systemctl start grafana-server

# 3. Discovery: chạy một lần rồi bật timer
sudo systemctl start one-discover-targets.service
sudo systemctl start one-discover-targets.timer

# 4. Autoscaler
sudo systemctl start one-autoscaler

# 5. Kiểm tra
sudo -iu oneadmin onevm list
cat /etc/prometheus/targets/vms.json
curl -s http://127.0.0.1:9090/api/v1/targets | head -c 500; echo
```

Thứ tự này đảm bảo autoscaler không chạy trước khi Prometheus và OpenNebula sẵn sàng.

---

## 11. Xử lý sự cố

| Triệu chứng | Nguyên nhân thường gặp | Cách xử lý |
|---|---|---|
| `vms.json` rỗng | Không có VM chạy; tên VM không khớp; `one_auth` sai; XML-RPC lỗi | `onevm list`; kiểm tra tên `ubuntu-web*`/`autoscale-*`; xem `journalctl -u one-discover-targets`; chạy script trực tiếp |
| Target `down` | node_exporter chưa cài/chưa chạy; firewall; IP sai | SSH vào VM: `systemctl status prometheus-node-exporter`; `curl -s -o /dev/null -w '%{http_code}' http://localhost:9100/metrics` |
| VM mới không lên dashboard | Chưa chạy discovery; VM chưa `runn`; cloud-init chưa xong | Chạy `systemctl start one-discover-targets.service`; chờ 10–20 giây; xem `vms.json` |
| Grafana "No data" | Datasource sai UID; Prometheus down; khoảng thời gian sai | Kiểm tra `/api/datasources`; `curl :9090/-/healthy`; chỉnh time range |
| Dashboard báo không tìm thấy datasource | Datasource UID không khớp dashboard (bản cài cũ) | Cài lại `grafana/grafana-datasource.yml`, restart Grafana |
| Autoscaler không scale out | CPU chưa đủ 3 chu kỳ; `MAX_VMS` đã chạm; `TEMPLATE_ID` sai; cooldown | Xem log `high=`, `vms=`; `systemctl show -p Environment`; kiểm tra template |
| Autoscaler không scale in | `MIN_VMS` chặn; CPU chưa đủ thấp; cooldown | Xem `low=`, `vms=`; so `MIN_VMS` với số VM |
| Scale liên tục (flapping) | `CONSEC` quá nhỏ; `COOLDOWN` quá ngắn; vùng trễ hẹp | Tăng `CONSEC`, `COOLDOWN`; giữ `LOW` thấp hơn `HIGH` đáng kể |
| Tạo quá `MAX_VMS` | VM đang boot chưa được đếm; cooldown ngắn hơn thời gian boot | Tăng `COOLDOWN`; kiểm tra `onevm list` có VM `boot`/`prol` |
| `scaled out` nhưng không thấy VM | Lệnh CLI lỗi; hết tài nguyên; template sai | Chạy lại lệnh `onetemplate instantiate` bằng tay để xem lỗi; `onehost show 0` |
| Không SSH được VM | Sai khóa; VM chưa boot; IP đổi | `onevm show <VM_ID>` lấy IP; `sudo -iu oneadmin ssh -i /var/lib/one/.ssh/id_rsa ubuntu@<VM_IP>` |
| VM không ra Internet | DNS sai; thiếu NAT/forwarding; gateway sai | Trong VM: `ip route`, `cat /etc/resolv.conf`, `curl -I https://example.com`; trên front-end kiểm tra `ip_forward` và rule NAT |
| cloud-init không cài được agent | Mirror lỗi; DNS lỗi; hết dung lượng | Trong VM: `sudo tail -100 /var/log/cloud-init-output.log`, `df -h`, `apt-get update` |
| Tunnel báo `address already in use` | Cổng 18080 đang bận | Đổi cổng `-L 18081:...`, sửa port trong JMeter plan |
| Không mở được Sunstone | Service chưa chạy; IP đổi | `systemctl status opennebula-sunstone`; kiểm tra `ip a` |
| IP front-end đổi sau reboot | DHCP | Cập nhật `<FRONTEND_IP>` trong tunnel/URL; không sửa file repo |

---

## 12. Reset trạng thái demo

Mục tiêu: đưa về đúng 1 VM base, không còn VM autoscale, dashboard sạch.

```bash
# 1. Dừng autoscaler để không tạo VM mới
sudo systemctl stop one-autoscaler

# 2. Liệt kê và xóa thủ công từng VM autoscale
sudo -iu oneadmin onevm list
sudo -iu oneadmin onevm terminate --hard <VM_ID>

# 3. Kiểm tra
sudo -iu oneadmin onevm list

# 4. Làm mới target và khởi động lại autoscaler
sudo systemctl start one-discover-targets.timer
sudo systemctl start one-discover-targets.service
sudo systemctl start one-autoscaler
```

Trên Windows host, xóa kết quả cũ nếu cần:

```powershell
Remove-Item results.jtl, jmeter.log -ErrorAction SilentlyContinue
```

Không xóa base VM `ubuntu-web-2`; nếu lỡ xóa, tạo lại từ template:

```bash
sudo -iu oneadmin onetemplate instantiate <TEMPLATE_ID> --name ubuntu-web-2
```

Sau khi tạo lại, chờ cloud-init cài agent rồi chạy discovery.

---

## 13. Những việc không nên làm

- **Không sửa tay `vms.json`.** Đó là dữ liệu dẫn xuất; sửa sẽ bị ghi đè ở chu kỳ 10 giây tiếp theo và gây khó hiểu khi debug.
- **Không chạy hai autoscaler cùng lúc.** Dừng service trước khi chạy foreground.
- **Không terminate VM base.** `scale_in` chỉ chọn `autoscale-*`, nhưng thao tác tay thì không có bảo vệ đó.
- **Không đặt `MAX_VMS` lớn hơn khả năng RAM.** Front-end 4 GB; mỗi VM 1 GB cộng overhead.
- **Không đưa mật khẩu/token vào repo, báo cáo, ảnh chụp hay lịch sử shell.** Dùng biến phiên hoặc file quyền `600`.
- **Không dùng `curl -u user:pass` trong script công khai.** Mật khẩu lộ trong file và trong `ps`.
- **Không reload Prometheus bằng cách sửa file target.** Chỉ cần chạy discovery; Prometheus tự đọc lại.
- **Không đổi tên VM đang chạy** nếu chưa hiểu quy ước `ubuntu-web*`/`autoscale-*`.
- **Không mở Prometheus/Grafana ra Internet** khi chưa có xác thực và TLS.

---

## 14. Liên hệ và tài liệu

- Kiến trúc: [KIEN_TRUC.md](KIEN_TRUC.md)
- Mô tả mã nguồn: [Mo_ta_ma_nguon.md](../../../03_Mo_ta_bo_ma_nguon/Mo_ta_ma_nguon.md)
- README mã nguồn: [../README.md](../README.md)
