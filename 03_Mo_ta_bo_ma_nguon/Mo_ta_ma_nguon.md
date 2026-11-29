# Mô tả bộ mã nguồn — CloudLab

**Đề tài:** Xây dựng dịch vụ IaaS mã nguồn mở trên laptop, giám sát tài nguyên máy ảo và tự động co giãn theo tải.

**Thư mục mã nguồn:** `04_Ma_nguon/cloudlab`

**Phiên bản tài liệu:** 1.0 — 2026-11-29

**Phạm vi:** mô tả toàn bộ mã nguồn và cấu hình trong `04_Ma_nguon/cloudlab`, đối chiếu với yêu cầu 1a–3b của đề bài. Tài liệu chỉ mô tả và trích dẫn tên hàm/đoạn ngắn; không sao chép mã nguồn vào báo cáo.

---

## 0. Quy ước và thuật ngữ

| Thuật ngữ | Nghĩa trong tài liệu |
|---|---|
| Front-end | Máy ảo Hyper-V chạy Ubuntu 24.04, trên đó cài OpenNebula, Prometheus, Grafana, autoscaler và discovery. Đây là "máy chủ điều khiển" của lab. |
| VM con / guest | Máy ảo do OpenNebula tạo ra trên front-end, chạy trong mạng `vnet`. |
| Base VM | Máy ảo nền `ubuntu-web-2`, luôn tồn tại để demo; autoscaler không được xóa. |
| VM autoscale | Máy ảo do autoscaler tạo, tên `autoscale-<epoch>`, có thể bị xóa khi tải giảm. |
| Exporter / agent | Tiến trình `prometheus-node-exporter` trong VM con, mở cổng 9100 để Prometheus kéo số liệu. |
| Target | Một cặp `IP:9100` mà Prometheus sẽ scrape. |
| `file_sd` | Cơ chế service discovery của Prometheus: đọc danh sách target từ file JSON, tự nạp lại khi file đổi. |
| Scale out / in | Tăng / giảm số máy ảo đang phục vụ. |

Trong tài liệu, các giá trị phụ thuộc môi trường được thay bằng placeholder: `<FRONTEND_IP>`, `<VM_IP>`, `<SSH_KEY>`, `<TEMPLATE_ID>`. Không có mật khẩu hay token nào trong tài liệu này.

---

## 1. Tổng quan bộ mã nguồn

Bộ mã nguồn gồm bốn nhóm:

1. **Logic điều khiển (Python, chỉ dùng thư viện chuẩn):**
   - `autoscaler/one-autoscaler.py` — vòng lặp tự động scale out/in.
   - `discovery/one-discover-targets.py` — sinh danh sách target cho Prometheus từ trạng thái OpenNebula.
2. **Cấu hình khai báo:** template OpenNebula, cloud-init, `prometheus.yml`, datasource/dashboard Grafana, test plan JMeter.
3. **Script vận hành:** cài đặt, kiểm tra cú pháp, báo trạng thái, chuẩn bị máy ảo front-end và host Hyper-V.
4. **Công cụ hỗ trợ:** `simulation/simulate_scaling.py` (kiểm thử logic trước khi demo thật) và `app/index.html` (trang web tối giản, không bắt buộc).

Hai script Python là phần "chương trình" chính của bài. Các file còn lại là cấu hình và công cụ để chứng minh hệ thống chạy thật.

Đặc điểm chung:

- Không có dependency Python ngoài thư viện chuẩn; không cần `pip install`.
- Không có build step; chạy trực tiếp bằng `python3`.
- Cấu hình autoscaler qua biến môi trường của systemd unit, không sửa code.
- Toàn bộ trạng thái "nguồn sự thật" nằm ở OpenNebula; `vms.json` chỉ là dữ liệu dẫn xuất, có thể sinh lại bất cứ lúc nào.

---

## 2. Bảng tổng hợp file

| File | Chức năng | Input | Output | Ngôn ngữ |
|---|---|---|---|---|
| `autoscaler/one-autoscaler.py` | Vòng lặp điều khiển: đọc CPU từ Prometheus, quyết định tạo/xóa VM qua CLI OpenNebula | Biến môi trường `HIGH`, `LOW`, `MIN_VMS`, `MAX_VMS`, `INTERVAL`, `COOLDOWN`, `CONSEC`, `TEMPLATE_ID`; Prometheus `:9090`; `onevm list --csv` | Log ra stdout; lệnh `onetemplate instantiate`, `onevm update`, `onevm terminate --hard` | Python 3 (stdlib) |
| `autoscaler/one-autoscaler.service` | Unit systemd chạy autoscaler dưới user `oneadmin`, `Restart=always` | File script đã cài vào `/usr/local/bin` | Tiến trình thường trú | systemd unit (INI) |
| `discovery/one-discover-targets.py` | Sinh file `file_sd` cho Prometheus từ danh sách VM của OpenNebula | `/var/lib/one/.one/one_auth`; XML-RPC `one.vmpool.info` | `/etc/prometheus/targets/vms.json` | Python 3 (stdlib) |
| `discovery/one-discover-targets.service` | Chạy discovery một lần (oneshot) | — | File JSON được cập nhật | systemd unit |
| `discovery/one-discover-targets.timer` | Kích hoạt service mỗi 10 giây | Đồng hồ systemd | Lần chạy service | systemd timer |
| `prometheus/prometheus.yml` | Cấu hình scrape: bản thân Prometheus + job `opennebula-vms` dùng `file_sd` | File target JSON | Time series | YAML |
| `grafana/grafana-datasource.yml` | Provisioning datasource Prometheus, UID cố định `prometheus` | — | Datasource trong Grafana | YAML |
| `grafana/grafana-dashboard.json` | Dashboard UID `cloudlab`: biểu đồ CPU và số VM đang hoạt động | PromQL | 2 panel | JSON |
| `opennebula/ubuntu-web.tmpl` | Template VM `ubuntu-web`: 1 vCPU, 1 GB RAM, image Ubuntu, NIC `vnet`, cloud-init | Image/vnet đã đăng ký | VM có nginx + node_exporter | Template OpenNebula |
| `opennebula/vnet-dns.txt` | Ghi chú cấu hình DNS cho vnet | — | — | Text |
| `cloud-init/user-data.yaml` | Bản cloud-config tham chiếu (cùng nội dung nhúng trong template) | — | nginx + node_exporter | YAML |
| `jmeter/jmeter-cloudlab.jmx` | Test plan: 50 thread, 120 giây, GET `/` qua tunnel | HTTP `127.0.0.1:18080` | File kết quả `.jtl` | XML (JMeter 5.6.3) |
| `scripts/install-cloudlab-services.sh` | Cài autoscaler, discovery, timer và `prometheus.yml` lên front-end | Repo | File trong `/usr/local/bin`, `/etc/systemd/system`, `/etc/prometheus` | POSIX sh |
| `scripts/install-prometheus.sh` | Cài Prometheus từ apt, kiểm tra health và kết nối tới VM mẫu | apt repository | Package + kết quả kiểm tra | POSIX sh |
| `scripts/install-grafana.sh` | Cài Grafana, tạo datasource, đặt lại mật khẩu admin | apt repository | Package + datasource | POSIX sh |
| `scripts/setup-monitoring.sh` | Biến thể cài monitoring từ thư mục `/tmp/cloudlab` (đường dẫn cũ) | `/tmp/cloudlab` | Như trên | POSIX sh |
| `scripts/check_all.sh` | Kiểm tra cú pháp Python/shell, `promtool`, chạy simulation | Repo | Exit code 0/khác 0 | POSIX sh |
| `scripts/status.sh` | In trạng thái service, VM, RAM/disk, HTTP của Grafana/Sunstone | systemd, OpenNebula CLI | Báo cáo dạng text | POSIX sh |
| `scripts/install-web.sh` | Cài nginx + node_exporter thủ công trên một VM | — | Package + marker | POSIX sh |
| `scripts/vm-setup-01.sh` | Mở rộng LVM root (giả định `ubuntu-vg/ubuntu-lv`), đổi APT mirror sang `vn.archive.ubuntu.com` | — | Dung lượng root tăng, apt hoạt động | Bash |
| `scripts/windows/setup-hyperv.ps1` | Cấu hình VM Hyper-V: 4 GB static, 4 vCPU, nested virtualization | Tên VM `CloudLab` | VM được cấu hình và khởi động | PowerShell |
| `scripts/windows/fix-boot.ps1` | Tắt Secure Boot, gắn lại ISO, đặt thứ tự boot | Đường dẫn ISO | VM boot từ ISO | PowerShell |
| `simulation/simulate_scaling.py` | Mô phỏng thuật toán với dãy CPU cho trước | Tham số CLI | Bảng log quyết định | Python 3 (stdlib) |
| `app/index.html` | Trang demo tĩnh, có thể thay trang mặc định của nginx | — | HTML | HTML/CSS |
| `app/README.md` | Ghi chú về web tier | — | — | Markdown |
| `docs/KIEN_TRUC.md` | Kiến trúc, thành phần, luồng dữ liệu, ánh xạ yêu cầu 1a–3b | — | Tài liệu kiến trúc | Markdown |
| `docs/RUNBOOK.md` | Lệnh kiểm tra, khởi động lại, xem log, xử lý sự cố | — | Tài liệu vận hành | Markdown |
| `README.md` | Tổng quan source, cây thư mục, thứ tự chạy | — | Hướng dẫn nhanh | Markdown |
| `requirements.txt` | Khai báo dependency (rỗng, chỉ ghi chú) | — | — | Text |

---

## 3. Autoscaler — `autoscaler/one-autoscaler.py`

### 3.1 Vai trò

Đây là bộ điều khiển (controller) chạy nền trên front-end. Mỗi chu kỳ, nó:

1. Hỏi Prometheus mức CPU hiện tại của các VM.
2. Đếm số VM web đang chạy bằng CLI OpenNebula.
3. So sánh với ngưỡng và quyết định tạo thêm hoặc xóa bớt VM.
4. Ghi log để chứng minh hành vi tự động.

Script chạy dưới user `oneadmin` (qua systemd), nên các lệnh `onevm`/`onetemplate` dùng đúng `ONE_AUTH` mà không cần truyền mật khẩu.

### 3.2 Cấu hình

Toàn bộ tham số đọc từ biến môi trường, có giá trị mặc định trong code và được đặt lại trong unit:

| Biến | Mặc định | Ý nghĩa |
|---|---|---|
| `TEMPLATE_ID` | `1` | ID template dùng để tạo VM mới. |
| `HIGH` | `80` | Ngưỡng CPU cao (phần trăm). |
| `LOW` | `20` | Ngưỡng CPU thấp (phần trăm). |
| `MIN_VMS` | `1` | Số VM tối thiểu; với base VM luôn chạy, giá trị 1 bảo vệ base VM. |
| `MAX_VMS` | `2` | Số VM tối đa, gồm cả base VM. |
| `INTERVAL` | `15` | Chu kỳ lấy mẫu, tính bằng giây. |
| `COOLDOWN` | `60` | Thời gian chờ tối thiểu giữa hai hành động, tính bằng giây. |
| `CONSEC` | `3` | Số chu kỳ liên tiếp phải vượt ngưỡng trước khi hành động. |

Địa chỉ Prometheus (`http://127.0.0.1:9090`) là hằng số trong code. Nếu Prometheus chuyển sang máy khác phải sửa trực tiếp; đây là điểm đơn giản hóa có chủ ý cho lab một máy.

### 3.3 Các hàm chính

**`onevm_rows()`** — gọi `onevm list --csv`, đọc stdout bằng `csv.DictReader`, trả về danh sách bản ghi theo tên cột (`ID`, `NAME`, `STAT`, …). Cách này tránh phải parse bảng text có căn cột.

**`web_vms()`** — lọc các bản ghi thỏa cả hai điều kiện:

- `STAT` bắt đầu bằng `runn` (VM đang ở trạng thái chạy; VM đang boot/prolog chưa được tính).
- `NAME` bắt đầu bằng `ubuntu-web` hoặc `autoscale-`.

Kết quả là tập VM "web tier" đang phục vụ. Base VM và VM autoscale được đối xử như nhau khi đếm, nhưng chỉ VM `autoscale-*` mới được phép xóa.

**`prom_cpu()`** — gửi truy vấn PromQL tới `/api/v1/query`, đọc JSON, lấy các giá trị CPU của từng series và trả về hai số:

- `max`: CPU cao nhất trong các VM.
- `avg`: CPU trung bình trên các VM.

Nếu Prometheus trả về danh sách rỗng (chưa có dữ liệu, hoặc target chưa lên), hàm trả `(None, None)`. Timeout HTTP là 8 giây.

Câu truy vấn:

```promql
100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)
```

Công thức: `node_cpu_seconds_total{mode="idle"}` là bộ đếm thời gian CPU rảnh; `rate(...[1m])` cho tỉ lệ rảnh trong 1 phút; `avg by(instance)` lấy trung bình trên các core của từng máy; lấy 100 trừ đi để ra phần trăm CPU bận.

**`scale_out()`** — sinh tên `autoscale-<epoch>`, gọi:

```text
onetemplate instantiate <TEMPLATE_ID> --name autoscale-<epoch>
```

Sau đó dùng biểu thức chính quy `VM ID:\s*(\d+)` để lấy ID từ stdout và gắn nhãn `AUTOSCALED=YES` bằng `onevm update --append`. Việc gắn nhãn là best-effort (`check=False`): nếu lệnh update lỗi thì VM vẫn được tạo, chỉ mất thông tin truy vết.

**`scale_in()`** — lấy các VM có tên `autoscale-*`, chọn VM có `ID` lớn nhất (VM mới nhất) và gọi:

```text
onevm terminate --hard <ID>
```

Chọn theo ID lớn nhất cho hiệu ứng LIFO: VM được tạo sau cùng bị thu hồi trước. `--hard` giải phóng tài nguyên ngay, không qua shutdown graceful — phù hợp với VM không giữ dữ liệu.

**`main()`** — vòng lặp vô hạn, mỗi vòng bọc trong `try/except` rộng để một lỗi mạng hoặc lỗi CLI không làm chết service. Cuối vòng luôn `sleep(INTERVAL)`.

### 3.4 Thuật toán

```text
high = 0; low = 0; last_action = 0
lặp mãi:
    (max_cpu, avg_cpu) = prom_cpu()
    vms = web_vms()                      # chỉ VM đang chạy
    nếu max_cpu >= HIGH:
        high += 1; low = 0
    ngược lại nếu avg_cpu <= LOW:
        low += 1; high = 0
    ngược lại:
        high = 0; low = 0                # vùng trễ 20–80%

    nếu high >= CONSEC và |vms| < MAX_VMS và now - last_action >= COOLDOWN:
        scale_out(); high = 0; last_action = now
    ngược lại nếu low >= CONSEC và |vms| > MIN_VMS và now - last_action >= COOLDOWN:
        scale_in(); low = 0; last_action = now

    sleep(INTERVAL)
```

Ba điểm cần nhấn mạnh khi trình bày:

1. **Scale out dựa trên `max`, scale in dựa trên `avg`.** Chỉ cần một VM nóng là đủ để mở rộng, nhưng phải toàn bộ cụm nguội mới thu hẹp. Ví dụ hai VM có CPU 95% và 5%: `max=95` kích hoạt scale out, `avg=50` không kích hoạt scale in. Cách này tránh việc vừa thấy trung bình thấp đã xóa VM trong khi một VM khác vẫn đang gánh tải.
2. **Đếm liên tiếp, không phải trung bình trượt.** Bộ đếm tăng mỗi chu kỳ đạt ngưỡng, bị đặt lại khi sang ngưỡng đối diện hoặc rơi vào vùng trễ. Với `CONSEC=3` và `INTERVAL=15`, cần giữ ngưỡng khoảng 45 giây.
3. **Hai lớp bảo vệ chống dao động:** `CONSEC` lọc nhiễu ngắn, `COOLDOWN` giới hạn tần suất hành động. `last_action` khởi tạo bằng 0 nên lần hành động đầu tiên không bị chặn bởi cooldown.

### 3.5 Điều kiện an toàn

- `len(vms) < MAX_VMS` trước khi tạo: không vượt trần.
- `len(vms) > MIN_VMS` trước khi xóa: không xóa VM cuối cùng, tức base VM được giữ lại.
- `scale_in()` chỉ chọn tên `autoscale-*`: không đụng tới `ubuntu-web-2` kể cả khi cấu hình `MIN_VMS` bị đặt sai.
- Cooldown 60 giây lớn hơn chu kỳ 15 giây, nên hai hành động luôn cách nhau ít nhất 60 giây.
- Vùng trễ 20–80% ngăn trạng thái lưỡng lự khi tải dao động quanh một ngưỡng.

### 3.6 Thời gian phản ứng

Chuỗi trễ gồm:

| Thành phần | Thời gian |
|---|---|
| Prometheus scrape | 15 giây |
| Cửa sổ `rate[1m]` cần đủ mẫu | 15–30 giây |
| Autoscaler lấy mẫu | 15 giây/chu kỳ |
| `CONSEC=3` | ~45 giây |
| Tạo và boot VM | 20–60 giây (tùy image và cloud-init) |

Các khoảng trên chồng lấn nhau, không cộng dồn. Thực tế trong lab (29/11/2026): scale out khoảng 50 giây sau khi tải tăng mạnh (tạo `autoscale-1795947194`, VM 6); scale in khoảng 90 giây sau khi tải giảm. Đây là con số quan sát, không phải cam kết cố định.

### 3.7 Nhật ký

Mỗi chu kỳ in một dòng trạng thái, và mỗi hành động in thêm một dòng:

```text
max_cpu=99.5 avg_cpu=99.5 vms=1 high=3 low=0
scaled out: autoscale-1795947194 (VM 6)
max_cpu=0.7 avg_cpu=0.7 vms=2 high=0 low=3
scaled in: VM 6 autoscale-1795947194
```

Log này là bằng chứng chính khi demo: nó cho thấy giá trị CPU, số VM, bộ đếm và hành động tương ứng. Giá trị trên lấy từ lần chạy 29/11/2026; số liệu thật nằm trong `05_Hinh_anh/evidence/scaling-timeline.txt`.

### 3.8 Hạn chế đã biết

- **Truy vấn không lọc `job`.** `prom_cpu()` lấy mọi series khớp `node_cpu_seconds_total`, không giới hạn `job="opennebula-vms"`. Nếu sau này scrape thêm node_exporter của front-end hoặc máy khác, `max_cpu` có thể bị chi phối bởi máy đó. Cách sửa: thêm `{job="opennebula-vms"}` vào biểu thức.
- **`MAX_VMS` đếm VM đang chạy, không đếm VM đang boot.** Nếu thời gian boot dài hơn `COOLDOWN`, một chu kỳ tiếp theo vẫn có thể tạo thêm VM và vượt trần. Trong lab, VM đạt trạng thái `runn` trước khi hết 60 giây nên hiện tượng này chưa xảy ra.
- **Nhận diện VM theo tiền tố tên.** Nhãn `AUTOSCALED=YES` chỉ để truy vết, không dùng để chọn VM khi xóa. Đổi tên VM thủ công có thể làm autoscaler không dọn được hoặc dọn nhầm.
- **Phụ thuộc định dạng stdout của CLI.** Regex `VM ID:` và cột CSV có thể đổi khi nâng cấp OpenNebula. Nếu regex không khớp, VM vẫn được tạo nhưng không được gắn nhãn và không có dòng log `scaled out`.
- **Lỗi CLI bị bỏ qua.** `onevm terminate` và `onevm update` dùng `check=False`; lỗi chỉ hiện ở log của lệnh, không làm autoscaler dừng.
- **Không có khóa giữa các tiến trình.** Nếu chạy hai instance autoscaler cùng lúc, cả hai có thể cùng scale. systemd chỉ chạy một instance, nhưng khi vận hành thủ công cần tránh.
- **Bộ đếm không được lưu.** Restart service sẽ đặt lại `high`, `low`, `last_action`; hành động đầu tiên sau restart có thể xảy ra ngay nếu điều kiện đã đủ.

---

## 4. Discovery — `discovery/one-discover-targets.py`

### 4.1 Vai trò

Prometheus cần biết VM nào đang chạy để scrape cổng 9100. Thay vì sửa `prometheus.yml` mỗi lần tạo VM, script này đọc trạng thái thật từ OpenNebula và ghi danh sách target ra file JSON. Đây là cơ chế đáp ứng yêu cầu 2b: VM mới tự xuất hiện trong giám sát mà người dùng không phải cấu hình gì.

### 4.2 Luồng xử lý

1. **Xác thực.** Đọc `/var/lib/one/.one/one_auth` (định dạng `user:password`, cần quyền `600` và chủ sở hữu `oneadmin`). Script chạy dưới user `oneadmin` nên không cần truyền credential qua tham số.
2. **Gọi API.** Tạo `xmlrpc.client.ServerProxy` tới `http://127.0.0.1:2633/RPC2` và gọi `one.vmpool.info` với bộ tham số cố định `(-2, -1, -1, -1)`: `filter_flag = -2`, không giới hạn khoảng `start_id`/`end_id`, `state = -1` (mọi trạng thái). Script không truyền thêm bộ lọc nào; việc lọc theo trạng thái và tên diễn ra ở các bước sau.
3. **Kiểm tra phản hồi.** XML-RPC trả về cặp `(ok, payload)`. Nếu `ok` sai, script `raise SystemExit(payload)` để systemd ghi nhận lần chạy thất bại và timer thử lại ở chu kỳ sau.
4. **Parse XML.** Dùng `xml.etree.ElementTree` trên payload, duyệt `root.findall("VM")`.
5. **Lọc VM.** Giữ VM khi:
   - `STATE == "3"` và `LCM_STATE == "3"` — tức ACTIVE và LCM RUNNING, VM đã boot xong.
   - `NAME` bắt đầu bằng `ubuntu-web` hoặc `autoscale-`.
   Việc yêu cầu LCM RUNNING đảm bảo VM đã qua giai đoạn boot; cloud-init có thể vẫn đang chạy, nên exporter có thể xuất hiện muộn hơn vài chục giây.
6. **Lấy IP.** Duyệt `./TEMPLATE/NIC`, lấy `IP` của NIC đầu tiên có giá trị. OpenNebula ghi IP đã cấp vào phần TEMPLATE của VM sau khi contextualize.
7. **Ghi file.** Tạo thư mục đích nếu chưa có, ghi ra file tạm cùng thư mục, `chmod 644`, rồi `os.replace` để thay thế nguyên tử.

### 4.3 Định dạng file đầu ra

`/etc/prometheus/targets/vms.json` là một mảng các nhóm target:

```json
[
  {
    "targets": ["172.16.100.3:9100"],
    "labels": {"vm_name": "ubuntu-web-2", "role": "web"}
  }
]
```

- `targets` chứa đúng một địa chỉ `IP:9100` cho mỗi VM.
- `labels.vm_name` được Grafana dùng làm legend (`{{vm_name}}`).
- `labels.role` dùng để phân biệt web tier nếu sau này có thêm loại VM khác.

### 4.4 Vì sao ghi nguyên tử

Prometheus đọc file theo chu kỳ `refresh_interval: 10s`. Nếu ghi trực tiếp, Prometheus có thể đọc phải file đang dở và bỏ qua toàn bộ target. Ghi ra file tạm rồi `os.replace` đảm bảo Prometheus chỉ thấy file cũ hoặc file mới hoàn chỉnh.

File tạm có tiền tố `.vms-` và không có đuôi `.json`, nên không khớp glob `/etc/prometheus/targets/*.json` — Prometheus không bao giờ đọc file tạm.

### 4.5 Lịch chạy

`one-discover-targets.timer` kích hoạt service:

- `OnBootSec=10s`: chạy lần đầu 10 giây sau khi boot.
- `OnUnitActiveSec=10s`: chạy lại mỗi 10 giây kể từ lần kích hoạt trước.
- `AccuracySec=1s`: độ chính xác 1 giây; systemd có thể gom các timer gần nhau trong khoảng này.

Service là `Type=oneshot`, chạy xong thoát. Nếu một lần chạy lỗi, file cũ vẫn còn nguyên; timer sẽ thử lại ở chu kỳ kế tiếp.

### 4.6 Hạn chế đã biết

- **Chỉ lấy NIC đầu tiên có IP.** VM nhiều NIC có thể bị scrape sai mạng.
- **Cứng địa chỉ và đường dẫn.** `ENDPOINT`, `AUTH_FILE`, `TARGETS_FILE` là hằng số; không có tham số CLI.
- **Không kiểm tra exporter có thật sự sống.** Script chỉ tin rằng VM đang chạy thì cổng 9100 mở. Prometheus sẽ đánh dấu `up=0` nếu exporter chết; Grafana và autoscaler nhìn thấy điều đó qua metric.
- **File cũ có thể chứa target đã chết.** Nếu discovery lỗi kéo dài, target của VM đã xóa vẫn nằm trong file; Prometheus scrape thất bại và `up=0`. Điều này không ảnh hưởng công thức CPU vì series `node_cpu_seconds_total` không còn dữ liệu mới.
- **Phụ thuộc quy ước đặt tên.** VM không khớp tiền tố sẽ không được giám sát, dù vẫn chạy.

---

## 5. Template OpenNebula và cloud-init

### 5.1 Template `opennebula/ubuntu-web.tmpl`

| Thuộc tính | Giá trị | Ghi chú |
|---|---|---|
| `NAME` | `ubuntu-web` | Tên template. |
| `CPU`, `VCPU` | `1` | Một vCPU, phù hợp với 4 vCPU của front-end. |
| `MEMORY` | `1024` | 1 GB, đủ cho nginx + node_exporter. |
| `DISK` | `IMAGE = "Ubuntu 24.04"` | Dùng image cloud có sẵn trong OpenNebula. |
| `NIC` | `NETWORK = "vnet"` | Nhận IP động từ dải `172.16.100.0/24`. |
| `GRAPHICS` | VNC, listen `0.0.0.0` | Xem console qua Sunstone. |
| `CONTEXT.NETWORK` | `YES` | OpenNebula contextualize cấu hình mạng cho guest. |
| `CONTEXT.SSH_PUBLIC_KEY` | `$USER[SSH_PUBLIC_KEY]` | Lấy khóa công khai từ thuộc tính của user đang instantiate; không nhúng khóa vào repo. |
| `CONTEXT.USER_DATA` | chuỗi cloud-config | Nội dung ở mục 5.2. |

Template không chứa mật khẩu. Khóa SSH được lấy từ thuộc tính `SSH_PUBLIC_KEY` của `oneadmin`, nên mọi VM tạo từ template đều đăng nhập được bằng khóa tương ứng.

### 5.2 Cloud-init

Nội dung `USER_DATA` (và bản tham chiếu `cloud-init/user-data.yaml`) thực hiện tuần tự:

1. Đặt hostname `ubuntu-web`.
2. Đổi APT mirror từ `archive.ubuntu.com` và `security.ubuntu.com` sang `vn.archive.ubuntu.com`.
3. `apt-get update`.
4. Cài `nginx` và `prometheus-node-exporter` ở chế độ non-interactive.
5. `systemctl enable --now` cả hai dịch vụ.
6. Ghi marker `/var/tmp/web-install-ok` để kiểm tra nhanh quá trình cài đặt đã chạy xong.

Điểm quan trọng:

- **Đây là cách đáp ứng 2a.** Agent được cài trong lúc VM khởi tạo, không qua SSH và không cần thao tác tay. Vì scale-out dùng lại đúng template này, VM mới cũng tự có exporter.
- **Không cần địa chỉ máy chủ giám sát trong VM.** Prometheus dùng mô hình kéo (pull): nó chủ động scrape `IP:9100`. Vì vậy cloud-init không phải cấu hình địa chỉ Prometheus, và yêu cầu "không cần cấu hình của người dùng" được đáp ứng ở phía server bằng discovery.
- **Đổi mirror là cần thiết trong môi trường lab.** Mạng hiện tại trả lỗi HTTP 520 với `security.ubuntu.com`; mirror Việt Nam ổn định hơn và giảm thời gian cài đặt.
- **Marker hữu ích khi debug.** Nếu `/var/tmp/web-install-ok` không tồn tại, xem `/var/log/cloud-init-output.log` để biết bước nào lỗi.

`cloud-init/user-data.yaml` là bản rút gọn để đọc và dùng cho VM tạo thủ công. Template đang nhúng nội dung tương đương; khi sửa phải cập nhật cả hai để tránh lệch.

---

## 6. Prometheus và Grafana

### 6.1 `prometheus/prometheus.yml`

| Mục | Giá trị | Ý nghĩa |
|---|---|---|
| `scrape_interval` | `15s` | Chu kỳ lấy mẫu. |
| `evaluation_interval` | `15s` | Chu kỳ đánh giá rule (hiện chưa có rule). |
| Job `prometheus` | static `localhost:9090` | Tự giám sát Prometheus. |
| Job `opennebula-vms` | `file_sd_configs` trỏ `/etc/prometheus/targets/*.json` | Danh sách VM do discovery sinh. |
| `refresh_interval` | `10s` | Prometheus đọc lại file target mỗi 10 giây. |

Không có `static_configs` cho VM. Đây là điểm cốt lõi của 2b: thêm VM không cần sửa hay reload Prometheus.

### 6.2 Grafana

- `grafana-datasource.yml` khai báo datasource tên `Prometheus`, UID `prometheus`, URL `http://127.0.0.1:9090`, là datasource mặc định.
- `grafana-dashboard.json` có UID `cloudlab`, refresh 10 giây, hai panel:
  - **CPU usage (%)** — cùng công thức PromQL với autoscaler, legend `{{vm_name}}`. Nhờ label từ `file_sd`, mỗi đường ứng với một VM và tên hiển thị đúng.
  - **Active VMs** — `count(up{job="opennebula-vms"} == 1)`, đếm số target đang scrape được. Đây là số VM đang được giám sát và sống, không phải tổng số VM trong OpenNebula; VM đang boot chưa xuất hiện.

### 6.3 Đồng bộ UID datasource

`scripts/install-grafana.sh` ghi datasource có `uid: prometheus`, khớp với dashboard trong `grafana/`. Nếu Grafana đang chạy đã có datasource UID khác, thay UID trong dashboard hoặc import qua UI. Khi kiểm tra máy đang chạy, xem UID thực tế trong Grafana → Connections → Data sources.

---

## 7. JMeter — `jmeter/jmeter-cloudlab.jmx`

Test plan mô phỏng người dùng truy cập trang web của VM:

| Tham số | Giá trị |
|---|---|
| Thread group | 50 thread |
| Ramp-up | 5 giây |
| Thời lượng | 120 giây (scheduler bật) |
| Loop | `-1` (lặp đến khi hết thời lượng) |
| Sampler | `GET http://127.0.0.1:18080/` |
| Keep-alive | bật |
| Hành vi khi lỗi | `continue` |

Đích `127.0.0.1:18080` là đầu mút của SSH local forward:

```text
JMeter (Windows) → 127.0.0.1:18080 → SSH tunnel → <FRONTEND_IP> → <VM_IP>:80
```

Lý do dùng tunnel: Windows host không có route tới mạng `172.16.100.0/24`; front-end thì có. Tunnel cũng giữ test plan độc lập với IP thật của VM — chỉ cần đổi tham số `-L` khi VM đổi IP.

Kết quả tham chiếu trong lần chạy lab: 824.386 request trong 120 giây, tương đương ~6.866 request/giây, 0 lỗi; CPU VM lên gần 100%. Con số này phụ thuộc máy và không phải yêu cầu của đề.

---

## 8. Script vận hành

### 8.1 Nhóm cài đặt

| Script | Việc làm | Ghi chú |
|---|---|---|
| `install-cloudlab-services.sh` | Copy hai script Python vào `/usr/local/bin`, copy unit/timer vào `/etc/systemd/system`, tạo `/etc/prometheus/targets`, sao lưu `prometheus.yml` cũ, cài file cấu hình mới, chạy `promtool`, `daemon-reload`, restart Prometheus, bật timer và autoscaler | Đây là script chuẩn để triển khai. Có backup trước khi ghi đè. |
| `setup-monitoring.sh` | Biến thể cũ, copy từ `/tmp/cloudlab` | Trùng chức năng với script trên; chỉ dùng khi đã có sẵn bộ file ở `/tmp/cloudlab`. Không nên dùng song song. |
| `install-prometheus.sh` | Cài package `prometheus`, bật service, kiểm tra `/-/healthy`, in version, `promtool check`, thử `curl` tới node_exporter và nginx của VM mẫu | Có địa chỉ VM mẫu hard-code `172.16.100.3`; cần sửa nếu IP khác. |
| `install-grafana.sh` | Thêm apt repo của Grafana, cài package, ghi datasource, bật service, đặt lại mật khẩu admin | Đọc `GRAFANA_ADMIN_PASSWORD` hoặc `/etc/cloudlab/grafana.pass`; không hard-code. |
| `install-web.sh` | Đổi mirror, cài nginx + node_exporter, bật service, ghi marker | Dùng cho VM tạo thủ công hoặc để kiểm tra lại bên trong guest. |
| `vm-setup-01.sh` | Mở rộng LVM root bằng toàn bộ dung lượng trống, đổi mirror, `apt-get update` | Chạy một lần trên front-end sau khi cài OS. Giả định VG `ubuntu-vg`, LV `ubuntu-lv`; sửa nếu tên khác. |
| `setup-hyperv.ps1` | Dừng VM, đặt 4 GB RAM tĩnh, 4 vCPU, bật nested virtualization, khởi động, mở console | Chạy trên Windows host. |
| `fix-boot.ps1` | Tắt Secure Boot, gắn lại ISO Ubuntu, đặt DVD làm thiết bị boot đầu | Dùng khi VM không boot được sau khi cài. |

### 8.2 Nhóm kiểm tra

| Script | Việc làm |
|---|---|
| `check_all.sh` | `py_compile` hai script Python và simulation; `sh -n` toàn bộ script shell; `promtool check config` nếu có; chạy simulation. Dùng trước khi demo để bắt lỗi cú pháp. Lưu ý: `py_compile` sinh thư mục `__pycache__` trong repo, nên dọn trước khi nộp nếu muốn cây file sạch. |
| `status.sh` | In trạng thái `enabled/active` của 5 service, `onevm list`, RAM/disk, mã HTTP của Grafana dashboard và Sunstone. Chỉ kiểm tra dashboard khi có `GRAFANA_PASSWORD`; không hard-code. |

### 8.3 Thứ tự chạy hợp lý

1. `scripts/windows/setup-hyperv.ps1` (trên host, nếu cần cấu hình lại VM).
2. `scripts/vm-setup-01.sh` (trên front-end, mở rộng disk + mirror).
3. Cài OpenNebula, import image, tạo vnet, đăng ký template (thao tác ngoài repo, theo tài liệu cài đặt).
4. `scripts/install-prometheus.sh`.
5. `scripts/install-grafana.sh`.
6. `scripts/install-cloudlab-services.sh`.
7. Tạo base VM từ template, kiểm tra target, chạy JMeter.

---

## 9. Công cụ mô phỏng — `simulation/simulate_scaling.py`

Script chạy hoàn toàn cục bộ, không gọi Prometheus hay OpenNebula. Nó nhận một dãy CPU qua `--cpu` và mô phỏng đúng quy tắc của autoscaler: ngưỡng, số lần liên tiếp, cooldown, min/max.

Tham số:

| Tham số | Mặc định | Ý nghĩa |
|---|---|---|
| `--cpu` | `10,20,85,88,92,95,70,40,15,10,8` | Dãy phần trăm CPU theo từng tick. |
| `--high` / `--low` | `80` / `20` | Ngưỡng. |
| `--min` / `--max` | `1` / `2` | Giới hạn VM. |
| `--consec` | `3` | Số tick liên tiếp. |
| `--cooldown` | `4` | Cooldown tính bằng **tick**, không phải giây. |
| `--interval` | `15` | Chỉ dùng để in mốc thời gian. |

Với dãy mặc định, script in ra một lần scale out tại tick 4 và một lần scale in tại tick 10. Đây là cách kiểm tra logic nhanh mà không tốn tài nguyên, và `check_all.sh` gọi script này như một smoke test.

Lưu ý: đơn vị cooldown trong simulation là tick, còn trong autoscaler thật là giây. Hai bên không dùng chung code, nên khi sửa logic phải sửa cả hai và chạy lại simulation.

---

## 10. Web tier — `app/`

`app/index.html` là trang tĩnh tối giản (tiêu đề, mô tả, nhắc cổng 9100). Trang này không bắt buộc: nginx mặc định đã đủ để JMeter tạo tải và CPU tăng. Muốn dùng trang tùy chỉnh thì copy vào `/var/www/html/index.html` trong VM.

`app/README.md` ghi rõ điều này và nhấn mạnh "chương trình" chính của bài nằm ở autoscaler và discovery, không phải web app.

---

## 11. Phụ thuộc

| Thành phần | Phiên bản / yêu cầu | Dùng ở đâu |
|---|---|---|
| Python | ≥ 3.9 (lab dùng 3.12 trên Ubuntu 24.04) | Autoscaler, discovery, simulation. |
| Thư viện Python | Chỉ stdlib: `csv`, `json`, `os`, `re`, `subprocess`, `time`, `urllib`, `tempfile`, `xml.etree`, `xmlrpc.client`, `argparse` | Không cần `pip install`. |
| OpenNebula | 6.10 | Sunstone, XML-RPC, CLI `onevm`/`onetemplate`. |
| Prometheus | 2.x (package Ubuntu) | Scrape, PromQL, `file_sd`. |
| Grafana | Package từ apt.grafana.com | Dashboard, datasource. |
| `prometheus-node-exporter` | Package Ubuntu | Agent trong VM, cổng 9100. |
| nginx | Package Ubuntu | Web server nhận tải. |
| JMeter | 5.6.3 | Load test, chạy trên Windows host. |
| Java | 17+ (lab dùng 21) | Chạy JMeter. |
| systemd | Có sẵn trên Ubuntu 24.04 | Unit, timer, service. |

Không có package Python ngoài thư viện chuẩn. `requirements.txt` chỉ ghi chú điều này.

---

## 12. Bảo mật và dữ liệu nhạy cảm

**Nguyên tắc:** không đưa mật khẩu, token, khóa riêng hay nội dung `one_auth` vào repo, báo cáo, ảnh chụp màn hình hay tài liệu nộp bài.

Các file nhạy cảm trong hệ thống thật (không nằm trong repo):

- `/var/lib/one/.one/one_auth` — chứa `user:password` của `oneadmin`; phải để quyền `600`, chủ sở hữu `oneadmin`.
- Khóa SSH dùng để vào front-end và VM con.
- Mật khẩu admin Grafana.

**Hai script đã được sửa để không chứa mật khẩu literal:**

1. `scripts/install-grafana.sh` đọc `GRAFANA_ADMIN_PASSWORD` hoặc file `/etc/cloudlab/grafana.pass` (chmod 600). Nếu thiếu cả hai, script dừng trước khi đổi mật khẩu.
2. `scripts/status.sh` chỉ gọi API dashboard khi có `GRAFANA_PASSWORD`; nếu không, in `SKIP`. Không đưa tài khoản/mật khẩu vào tham số `curl`.

Không echo mật khẩu ra log. Với môi trường thật, đặt biến trong phiên root hoặc dùng file quyền `600`; không commit file đó.

Các điểm khác:

- Prometheus và Grafana đang nghe trên mọi interface, không TLS, phù hợp với lab cô lập nhưng không nên mở ra Internet.
- XML-RPC `:2633` dùng HTTP và tài khoản `oneadmin` có toàn quyền; chỉ cho phép truy cập từ dải mạng lab.
- `one_auth` không bao giờ được đưa vào biến môi trường, tham số dòng lệnh hay log; chỉ **đường dẫn** tới file được đặt trong `ONE_AUTH`.
- Không commit file kết quả `.jtl`, log, ISO, VHD/VHDX hay qcow2; chúng không phải mã nguồn và có thể chứa thông tin môi trường.

---

## 13. Đối chiếu yêu cầu 1a–3b

| Yêu cầu | Cơ chế | File/bằng chứng |
|---|---|---|
| 1a. Cung cấp máy ảo | Template `ubuntu-web`, tạo qua Sunstone/API/CLI | `opennebula/ubuntu-web.tmpl`; `onevm list` |
| 1b. Mạng ảo ra Internet | vnet `172.16.100.0/24`, gateway/NAT trên front-end | `opennebula/vnet-dns.txt`; kiểm tra `curl -I https://example.com` trong VM |
| 1c. GUI và API | Sunstone cổng 80; XML-RPC `:2633/RPC2`; CLI | `onevm`, `onetemplate`, `oneimage` |
| 2a. Agent tự cài khi tạo VM | Cloud-init trong template cài nginx + node_exporter | `opennebula/ubuntu-web.tmpl`, `cloud-init/user-data.yaml` |
| 2b. Dữ liệu về server tự động | Discovery sinh `file_sd`; Prometheus tự scrape, không sửa target tay | `discovery/one-discover-targets.py`, `prometheus/prometheus.yml` |
| 3a. Theo dõi tải và tài nguyên | JMeter tạo tải; Grafana hiển thị CPU và số VM | `jmeter/jmeter-cloudlab.jmx`, `grafana/grafana-dashboard.json` |
| 3b. Scale out/in tự động qua API | Autoscaler đọc Prometheus, gọi CLI OpenNebula (XML-RPC) | `autoscaler/one-autoscaler.py`, `one-autoscaler.service` |

---

## 14. Giới hạn và hướng phát triển

**Giới hạn hiện tại:**

- Toàn bộ hệ thống nằm trên một front-end 4 GB RAM; `MAX_VMS=2` là mức an toàn, không phải mức tối ưu.
- Autoscaler chỉ dùng CPU, chưa xét RAM, số kết nối hay độ trễ.
- Không có load balancer; VM mới không tự động nhận traffic. Scale out chứng minh năng lực co giãn của IaaS, không phải cân bằng tải ứng dụng.
- Không có high availability: front-end chết thì cả điều khiển và giám sát dừng, VM con vẫn chạy nhưng không được quản lý.
- Chưa có alerting (Alertmanager) và chưa tích hợp SSO/phân quyền tập trung cho Prometheus/Grafana.

**Hướng phát triển:**

- Lọc PromQL theo `job` và thêm metric RAM/network.
- Chọn VM theo nhãn `AUTOSCALED` thay vì tiền tố tên.
- Thêm load balancer (nginx/HAProxy) và health check trước khi đưa VM mới vào phục vụ.
- Đưa tham số Prometheus, đường dẫn và template vào biến môi trường.
- Thêm alert khi số VM chạm trần hoặc khi target down quá lâu.

---

## 15. Tài liệu tham khảo

- OpenNebula 6.10 — tài liệu XML-RPC API (`one.vmpool.info`) và CLI.
- Prometheus — `file_sd_configs`, PromQL `rate`, `node_exporter`.
- Grafana — provisioning datasource và dashboard.
- Apache JMeter 5.6.3 — Thread Group, HTTP Sampler.
- Ubuntu cloud-init — `#cloud-config`, `runcmd`.
- Mã nguồn trong `04_Ma_nguon/cloudlab` là nguồn mô tả chính; mọi trích dẫn bên ngoài được ghi ở trên.
