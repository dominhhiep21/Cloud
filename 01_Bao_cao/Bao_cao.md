# BÁO CÁO BÀI TẬP LỚN MÔN ĐIỆN TOÁN ĐÁM MÂY

## Hạ tầng IaaS trên một máy tính cá nhân: OpenNebula, Prometheus/Grafana và tự động co giãn theo tải

**Nhóm:** CloudLab · **Thành viên:** Đỗ Minh Hiệp · **GVHD:** [Giảng viên] · **Ngày:** 29/11/2026

**Tóm tắt.** Báo cáo trình bày hệ IaaS mã nguồn mở trên một laptop Windows 10: Hyper-V lồng nhau chạy máy ảo Ubuntu 24.04 chứa OpenNebula 6.10, host KVM, Prometheus, Grafana và autoscaler. Hệ thống cấp máy ảo qua GUI và API, mạng ảo 172.16.100.0/24 có NAT, cloud-init tự cài nginx và node_exporter, Prometheus tự phát hiện máy ảo qua file_sd, autoscaler gọi API theo ngưỡng CPU 80/20. JMeter 5.6.3 tạo 824.386 yêu cầu trong 120 giây (khoảng 6.866 req/s, không lỗi), đẩy CPU lên 99% và kích hoạt tạo rồi thu hồi một máy ảo.

### 1. Mở đầu

#### 1.1. Bài toán

Đề bài yêu cầu IaaS mã nguồn mở trên laptop đáp ứng: cấp máy ảo (1a), mạng ảo ra Internet (1b), GUI và API (1c); giám sát tự cài khi tạo máy (2a), tự gửi số liệu (2b); sinh tải, quan sát tải (3a), co giãn qua API theo ngưỡng (3b). Ba phần chiếm 30/40/30 và phải chứng minh bằng hệ thống chạy thật.

Ràng buộc là laptop i5-13420H, 15,7 GB RAM, khoảng 67 GB trống và WSL2 không có `/dev/kvm`. Cách làm là dùng Hyper-V để tạo máy ảo Ubuntu 24.04 4 vCPU/4 GB, bật virtualization lồng nhau và đặt IaaS, giám sát, điều khiển trong đó. Vì 2a/2b cấm SSH cài agent và 3b cấm script chỉ ghi log, agent phải do cloud-init cài và autoscaler phải gọi API.

#### 1.2. Mục tiêu

- Tạo máy ảo từ Sunstone và từ dòng lệnh, sau đó SSH vào được máy ảo.
- Chứng minh máy ảo trong mạng ảo truy cập Internet bằng một yêu cầu HTTP ra ngoài.
- Chứng minh máy mới có node_exporter chạy sẵn và tự xuất hiện trong Prometheus mà không sửa cấu hình scrape.
- Hiển thị trên Grafana cả CPU từng máy ảo lẫn số máy ảo đang được giám sát.
- Đẩy CPU vượt 80% để autoscaler tạo thêm máy ảo; dừng tải, CPU xuống dưới 20% thì máy ảo bị thu hồi, không đụng máy gốc.

#### 1.3. Phạm vi

Hệ thống ở quy mô phòng thí nghiệm: một front-end, một host KVM, một mạng ảo, một template và tối đa hai máy ảo; ứng dụng là nginx tĩnh. Báo cáo không đề cập multi-tenant, cước, sao lưu, cân bằng tải hay TLS vì ngoài yêu cầu và vượt tài nguyên 4 GB RAM.

### 2. Cơ sở lý thuyết

**IaaS và ảo hóa.** IaaS cấp tài nguyên tính toán, lưu trữ và mạng qua API; người dùng quản lý hệ điều hành nhưng không quản phần cứng. Một hệ IaaS gồm mặt phẳng quản trị (điều phối, lập lịch, ảnh, mạng) và mặt phẳng thực thi (hypervisor); KVM là hypervisor tiêu biểu trên Linux.

**OpenNebula.** Nền tảng quản lý ảo hóa mã nguồn mở theo mô hình front-end và host. Front-end chạy tiến trình quản lý, cơ sở dữ liệu, Sunstone và XML-RPC; host chạy hypervisor. Các đối tượng chính là datastore, image, virtual network, template và VM. Template mô tả vCPU, bộ nhớ, đĩa, NIC và ngữ cảnh hóa; instantiate biến template thành VM. Bài dùng bản 6.10, cài all-in-one bằng minione.

**KVM và libvirt.** KVM dùng các lệnh ảo hóa của CPU; QEMU mô phỏng thiết bị; libvirt cung cấp API quản lý domain. OpenNebula giao việc chạy máy ảo cho libvirt. Máy ảo lồng nhau cần hypervisor cha lộ VT-x; trên Hyper-V là thuộc tính `ExposeVirtualizationExtensions`, nếu thiếu thì bên trong khách không có `/dev/kvm`.

**cloud-init.** Agent khởi tạo của ảnh cloud, đọc metadata và user-data ở lần boot đầu để đặt hostname, cấu hình mạng, cài gói và chạy lệnh. Với OpenNebula, đĩa ngữ cảnh là nguồn NoCloud: `NETWORK = "YES"` sinh cấu hình mạng, `SSH_PUBLIC_KEY` đưa khóa vào máy, `USER_DATA` chứa cloud-config. Log nằm ở `/var/log/cloud-init-output.log`.

**Prometheus và node_exporter.** Prometheus pull `/metrics` theo chu kỳ, lưu chuỗi thời gian và truy vấn bằng PromQL. node_exporter phơi chỉ số hệ điều hành; `node_cpu_seconds_total` là counter theo chế độ CPU, nên phần trăm đã dùng bằng 100 trừ tốc độ idle. `file_sd_config` nạp danh sách target từ tệp JSON mỗi khi tệp thay đổi.

**Grafana.** Lớp trực quan hóa, nhận Prometheus làm datasource và vẽ panel bằng PromQL. Datasource và dashboard có thể provisioning bằng tệp thay vì thao tác tay.

**JMeter.** Thread group gồm số luồng, ramp-up và thời lượng; sampler gửi request. Kết quả có số mẫu, thông lượng, độ trễ và tỷ lệ lỗi; chế độ dòng lệnh phù hợp để đo tự động.

**Tự động co giãn.** Vòng điều khiển kín gồm đo chỉ số, so ngưỡng, quyết định và gọi API. Hai ngưỡng khác nhau, nhiều mẫu liên tiếp và cooldown chống dao động; giới hạn min/max bảo vệ tài nguyên vật lý.

### 3. Kiến trúc hệ thống

#### 3.1. Tổng thể

![Kiến trúc CloudLab: OpenNebula, giám sát và tự động co giãn](../05_Hinh_anh/cloudlab-architecture.png)

*Hình 1. Kiến trúc tổng thể, từ máy vật lý đến máy ảo tầng hai và vòng điều khiển co giãn.*

Ba tầng: laptop Windows 10 với Hyper-V; máy ảo `CloudLab` chứa OpenNebula, host KVM, Prometheus, Grafana, autoscaler; các máy ảo nối mạng 172.16.100.0/24. Người dùng và JMeter truy cập qua `<FRONTEND_IP>`.

#### 3.2. Hai tầng máy ảo

| Tầng | Thành phần | Cấu hình | Vai trò |
|---|---|---|---|
| L0 | Windows 10 Pro, Hyper-V | i5-13420H, 15,7 GB RAM | Hypervisor gốc |
| L1 | VM `CloudLab`, Ubuntu 24.04.5 | 4 vCPU, 4 GB RAM, virtualization lồng nhau | Front-end OpenNebula, host KVM, Prometheus, Grafana, autoscaler |
| L2 | `ubuntu-web-2`, `autoscale-*` | 1 vCPU, 1 GB RAM, 1 NIC | nginx và node_exporter |

Máy L1 vừa là khách của Hyper-V vừa là hypervisor của L2, nên bài toán là ảo hóa lồng nhau hai cấp. `onehost list` cho thấy host ON với 4 vCPU và khoảng 3,8 GB khả dụng; mỗi máy L2 dùng 1 vCPU/1 GB nên chỉ nên chạy hai máy cùng lúc.

#### 3.3. Mạng ảo

Mạng `vnet` (ID 0) dùng 172.16.100.0/24, gateway .1, DNS 8.8.8.8, cấp .2 đến .101. OpenNebula gán địa chỉ tĩnh qua ngữ cảnh hóa nên không cần DHCP. Máy L1 bật chuyển tiếp gói và NAT cho dải này ra Default Switch, nhờ đó máy L2 ra Internet.

Địa chỉ L1 là DHCP và có thể đổi sau reboot, nên báo cáo dùng `<FRONTEND_IP>`. Windows không định tuyến vào 172.16.100.0/24, nên khi đo tải, một tunnel SSH 18080 được mở tới cổng 80 của máy đích.

#### 3.4. Luồng dữ liệu và điều khiển

1. Người dùng mở Sunstone tại `http://<FRONTEND_IP>/` hoặc gửi XML-RPC tới cổng 2633; OpenNebula xác thực và lập lịch.
2. OpenNebula yêu cầu libvirt/KVM khởi động máy ảo từ ảnh Ubuntu với 1 vCPU, 1 GB RAM.
3. Máy ảo đọc đĩa ngữ cảnh, nhận cấu hình mạng và chạy cloud-config để cài, bật nginx cùng node_exporter.
4. Prometheus gọi cổng 9100 của từng máy ảo; danh sách target do timer systemd cập nhật mỗi 10 giây từ API OpenNebula qua file_sd.
5. Grafana truy vấn Prometheus để vẽ CPU và số máy ảo.
6. JMeter gửi yêu cầu HTTP vào máy ảo gốc qua đường hầm SSH.
7. Autoscaler đọc CPU từ Prometheus rồi gọi API OpenNebula để tạo hoặc xóa máy ảo.

#### 3.5. Quyết định thiết kế

Chọn OpenNebula vì bản all-in-one nhẹ, hợp 4 GB RAM. Dùng file_sd để máy động không cần reload cấu hình. Autoscaler mở rộng theo CPU lớn nhất, thu hẹp theo trung bình, ba mẫu liên tiếp và cooldown 60 giây để tránh bỏ sót máy quá tải và tránh dao động.

### 4. Triển khai

#### 4.1. Môi trường

Windows 10 Pro (i5-13420H, 15,7 GB RAM); máy L1 Ubuntu 24.04.5, 4 vCPU/4 GB, ổ ảo trên D:. Phần mềm: OpenNebula 6.10, Prometheus và node_exporter từ kho Ubuntu, Grafana từ `apt.grafana.com`, JMeter 5.6.3, autoscaler và discovery bằng Python 3.12 chỉ dùng thư viện chuẩn. Trước khi cài, kiểm tra `/dev/kvm` và module `kvm_intel`; thiếu thì OpenNebula không chạy được máy ảo.

#### 4.2. Chuẩn bị máy ảo tầng giữa

Máy ảo Hyper-V thế hệ 2 cài Ubuntu 24.04 Server, 4 vCPU/4 GB. Trước boot đầu, bật `ExposeVirtualizationExtensions`; sau cài, tạo user sudo không mật khẩu, mở SSH bằng khóa và kiểm tra lại ảo hóa lồng nhau. Nguồn APT đổi sang `vn.archive.ubuntu.com` vì mirror mặc định không ổn định; thay đổi này lặp lại trong cloud-config.

#### 4.3. Cài OpenNebula 6.10

Cài bằng minione all-in-one: cài gói, khởi tạo cơ sở dữ liệu, tạo `oneadmin`, cấu hình host KVM, cài Sunstone và XML-RPC. Kiểm tra bằng `onehost list`, `oneimage list`, `onevnet list`, `onevm list`. Sunstone cổng 80, API 2633; mật khẩu lưu ngoài báo cáo.

Datastore có Alpine 3.20, Ubuntu 24.04 cloud image 3,5 GB và CirrOS 0.6.2; ảnh Ubuntu được chọn vì có cloud-init.

#### 4.4. Mạng ảo và NAT

Mạng `vnet` dùng dải 172.16.100.0/24, gateway 172.16.100.1, DNS 8.8.8.8, cấp phát từ .2 đến .101. Trên máy L1, chuyển tiếp IP được bật và một quy tắc NAT được thêm cho dải này ra card hướng ngoài; kiểm tra bằng `onevnet show 0` và bảng NAT. Không có DHCP: OpenNebula cấp địa chỉ tĩnh và cloud-init ghi vào NIC, nên biết trước địa chỉ khi máy được lập lịch; máy gốc nhận 172.16.100.3.

#### 4.5. Image, template và cloud-init

Template `ubuntu-web` (ID 1) khai báo 1 vCPU, 1024 MB, đĩa từ ảnh Ubuntu, một NIC gắn `vnet`, đồ họa VNC và phần `CONTEXT`. Trong đó, `NETWORK = "YES"` yêu cầu OpenNebula sinh cấu hình mạng, `SSH_PUBLIC_KEY` lấy khóa công khai của người dùng, `USER_DATA` chứa cloud-config.

Cloud-config đổi mirror APT, cài `nginx` và `prometheus-node-exporter`, bật cả hai và ghi `/var/tmp/web-install-ok` để kiểm tra. Instantiate lần đầu tạo `ubuntu-web-2` (ID 4); mọi lần scale-out dùng lại template này nên máy mới cũng có agent, nhờ đó 2a đúng cho cả máy tạo tự động.

#### 4.6. GUI và API

Sunstone tại `http://<FRONTEND_IP>/` cho xem host, VM, ảnh, mạng, template, tạo VM và mở VNC. XML-RPC tại cổng 2633; bộ lệnh `one*` là client cùng API. Discovery gọi `one.vmpool.info`, autoscaler gọi `onetemplate instantiate` và `onevm terminate`, nên 1c và 3b được chứng minh bằng thành phần vận hành thật.

#### 4.7. Prometheus và tự phát hiện máy ảo

Prometheus từ gói Ubuntu, scrape 15 giây; job `opennebula-vms` dùng `file_sd_config` trỏ `/etc/prometheus/targets/*.json`, nạp lại 10 giây. Thư mục thuộc `oneadmin` để discovery ghi không cần root.

Script discovery chạy dưới `oneadmin`, đọc `one_auth`, gọi `one.vmpool.info`, lọc máy có `STATE` và `LCM_STATE` bằng 3, tên `ubuntu-web`/`autoscale-`, lấy IP NIC đầu; ghi target `<ip>:9100` kèm nhãn `vm_name`, `role` qua tệp tạm và thay thế nguyên tử. Timer chạy 10 giây; trễ tối đa khoảng 10 + 10 + 15 giây và không ai sửa `prometheus.yml`, đúng 2b.

#### 4.8. Grafana

Grafana cài từ kho chính thức; datasource provision trỏ `127.0.0.1:9090`; dashboard UID `cloudlab`, refresh 10 giây, gồm CPU theo máy (100 trừ trung bình rate idle một phút) và số target `up` bằng 1 của job.

#### 4.9. Autoscaler

Dịch vụ systemd dưới `oneadmin`, restart khi lỗi; tham số: HIGH 80, LOW 20, MIN 1, MAX 2, INTERVAL 15, COOLDOWN 60, CONSEC 3, TEMPLATE_ID 1.

Mỗi chu kỳ, tiến trình truy vấn Prometheus lấy CPU từng instance, chạy `onevm list --csv` để đếm máy web đang chạy, cập nhật bộ đếm mẫu cao/thấp rồi quyết định. Nếu CPU lớn nhất vượt 80% trong ba mẫu liên tiếp, số máy nhỏ hơn 2 và đã qua cooldown, tiến trình gọi `onetemplate instantiate` với tên `autoscale-<timestamp>` rồi gắn nhãn `AUTOSCALED=YES`. Nếu CPU trung bình không vượt 20% trong ba mẫu, số máy lớn hơn 1 và đã qua cooldown, tiến trình chọn máy `autoscale-*` có ID lớn nhất rồi gọi `onevm terminate --hard`.

Dùng hai loại metric cho hai chiều là có chủ đích: khi một máy bận 99% còn máy kia rảnh, trung bình chỉ khoảng 50% nên scale out theo trung bình sẽ không đạt ngưỡng 80%; ngược lại, khi tải giảm, một máy có thể còn xử lý nốt nên scale in theo giá trị lớn nhất sẽ không thu hồi. Máy gốc không khớp tên `autoscale-` nên không bị xóa.

#### 4.10. Sinh tải và trình tự chạy

JMeter 5.6.3 trên Windows: 50 luồng, ramp 5 giây, 120 giây, GET `/` tới `127.0.0.1:18080`, cổng chuyển tiếp SSH tới cổng 80 máy gốc; chạy non-GUI, ghi JTL và log. Đặt ngoài máy đích và ngoài front-end để không lẫn CPU và không tranh tài nguyên với Prometheus/autoscaler.

Trình tự: bật L1, kiểm tra `onehost list`, `onevnet show 0`, `oneimage list`, ba dịch vụ `prometheus`, `grafana-server`, `one-discover-targets.timer` và `vms.json`; mở Grafana; mở tunnel, chạy JMeter, theo dõi dashboard và `journalctl -u one-autoscaler -f`; kết thúc bằng `onevm list`.

### 5. Kết quả thực nghiệm

#### 5.1. Đối chiếu với yêu cầu

| Mã | Yêu cầu | Cách đáp ứng | Minh chứng | Kết quả |
|---|---|---|---|---|
| 1a | Cung cấp máy ảo | Template `ubuntu-web`, instantiate từ Sunstone và CLI | `onevm list` có máy RUNNING; SSH vào được | Đạt |
| 1b | Mạng ảo ra Internet | `vnet` 172.16.100.0/24, NAT trên L1, DNS 8.8.8.8 | `curl -I https://example.com` trả 2xx/3xx; APT cài gói được | Đạt |
| 1c | GUI và API | Sunstone cổng 80; XML-RPC cổng 2633; bộ lệnh `one*` | Tạo máy ảo bằng GUI và bằng CLI; autoscaler gọi API | Đạt |
| 2a | Giám sát tự cài | cloud-init trong `CONTEXT` cài, bật node_exporter | Dịch vụ active, cổng 9100 trả metric, tệp đánh dấu tồn tại | Đạt |
| 2b | Tự gửi số liệu | Discovery XML-RPC ghi file_sd, timer 10 giây | IP máy mới vào `vms.json`; `up{job="opennebula-vms"}` bằng 1 | Đạt |
| 3a | Theo dõi tải | JMeter 50 luồng; dashboard CPU và số máy | CPU khoảng 99%; số máy 1 → 2 → 1 | Đạt |
| 3b | Co giãn qua API | Autoscaler 80/20, ba mẫu, cooldown 60 giây, min 1/max 2 | Log `scaled out`/`scaled in`; `onevm list` đổi tương ứng | Đạt |

#### 5.2. Kết quả đo tải

JMeter ghi 824.386 yêu cầu trong 120 giây, khoảng 6.866 yêu cầu/giây, không lỗi; CPU đích khoảng 99%, số máy 1 → 2 → 1. Thông lượng này cho thấy tunnel SSH không phải điểm nghẽn; mục tiêu là tạo tải CPU đủ lớn để kích hoạt ngưỡng.

#### 5.3. Diễn biến co giãn

| Thời điểm tương đối | Sự kiện | Bằng chứng |
|---|---|---|
| 0 giây | Bắt đầu JMeter, 50 luồng ramp trong 5 giây | Log JMeter, CPU bắt đầu tăng |
| 15 đến 30 giây | CPU vượt 80%, ghi nhận mẫu cao đầu tiên | Log chu kỳ có `max_cpu` lớn hơn 80 |
| 45 đến 60 giây | Đủ ba mẫu, hết cooldown, gọi API tạo máy | Log `scaled out: autoscale-... (VM n)` |
| Sau khi máy khởi động | cloud-init cài node_exporter; timer thêm IP; Prometheus scrape | `vms.json` có thêm mục; dashboard hiện 2 máy |
| 120 giây | JMeter kết thúc, tải giảm | Log JMeter, CPU trên dashboard giảm |
| 45 đến 90 giây sau khi dừng | CPU trung bình dưới 20% đủ ba mẫu, gọi API thu hồi | Log `scaled in: VM n`; `onevm list` còn 1 máy |

Thời gian 45 đến 60 giây khớp thiết kế: ba mẫu cách 15 giây cộng độ trễ của cửa sổ `rate` một phút; chiều giảm lâu hơn vì phải chờ CPU tụt hẳn.

#### 5.4. Nhận xét

Ba yêu cầu phần IaaS được chứng minh trên cùng hệ thống: máy ảo tạo được từ hai đường, mạng ảo ra Internet, và API là nền tảng cho cả GUI lẫn tự động hóa. Việc dùng chung một API cho ba đường cho thấy kiến trúc OpenNebula được khai thác đúng.

Với phần giám sát, không có bước thủ công nào: máy ảo do autoscaler tạo, vốn không được biết trước địa chỉ, vẫn tự xuất hiện trong Prometheus và trên Grafana nhờ file_sd kết hợp timer 10 giây. Với phần co giãn, log cho thấy quyết định dựa trên số liệu của chính Prometheus và mỗi hành động đều để lại dấu vết trong `onevm list`. JMeter chỉ gửi yêu cầu vào máy gốc; máy thứ hai được tạo và giám sát nhưng không nhận lưu lượng vì chưa có bộ cân bằng tải. Thí nghiệm chứng minh vòng điều khiển, không chứng minh phân phối tải.

#### 5.5. Kết luận thực nghiệm

Hệ thống đáp ứng đủ bảy yêu cầu con: 824.386 yêu cầu, khoảng 6.866 yêu cầu/giây, không lỗi, CPU đỉnh 99%, một lần scale out và một lần scale in. Quá trình lặp lại được bằng các script theo trình tự ở mục 4.10.

### 6. Hạn chế và hướng phát triển

Hạn chế đầu tiên là tài nguyên: máy L1 chỉ có 4 GB RAM nên tối đa 2 máy ảo, mỗi máy 1 vCPU. Đủ để chứng minh cơ chế nhưng không đủ quan sát co giãn ở quy mô lớn.

Hạn chế thứ hai là chưa có bộ cân bằng tải: máy mới được tạo nhưng không nhận lưu lượng, nên scale out hiện chỉ tăng năng lực dự phòng, chưa tăng thông lượng phục vụ.

Hạn chế thứ ba là ràng buộc theo tên: discovery và autoscaler nhận diện máy qua tiền tố `ubuntu-web` và `autoscale-`, nên máy đặt tên khác không được giám sát và máy lỡ mang tiền tố `autoscale-` có thể bị thu hồi. Nhãn `AUTOSCALED` đã gắn nhưng chưa dùng làm điều kiện chọn; scale in terminate cứng, không có giai đoạn rút máy khỏi vòng phục vụ.

Hạn chế thứ tư là mặt phẳng quản trị chưa được gia cố: Prometheus và Grafana chạy chung máy với front-end, không Alertmanager, không TLS, không phân quyền, địa chỉ front-end là DHCP. Việc cài agent phụ thuộc Internet lúc boot đầu, nên sự cố mạng sẽ khiến máy mới không có node_exporter.

Hướng phát triển: thêm HAProxy hoặc nginx reverse proxy với backend sinh từ discovery để máy mới nhận lưu lượng; mở rộng tiêu chí co giãn sang số yêu cầu mỗi giây và độ trễ; thay quy ước tên bằng nhãn OpenNebula; tự động hóa bằng Terraform/Ansible; tách Prometheus và Grafana sang máy riêng có TLS và Alertmanager.

### 7. Phân chia công việc

Báo cáo do một thành viên thực hiện; mã số sinh viên và tỷ lệ đóng góp do sinh viên điền trước khi nộp.

| Thành viên | Vai trò | Công việc chính | Sản phẩm |
|---|---|---|---|
| Đỗ Minh Hiệp | Triển khai, kiểm thử, báo cáo | Dựng Hyper-V và virtualization lồng nhau; cài Ubuntu, OpenNebula 6.10 bằng minione; tạo `vnet`, NAT, DNS; viết template và cloud-config; cài Prometheus, discovery, Grafana; viết autoscaler; chạy JMeter; kiểm thử đầu-cuối | Repo mã nguồn, báo cáo, evidence (log, ảnh, kết quả JMeter) |

Các phần việc được gom theo đường đi của dữ liệu, từ hạ tầng ảo hóa đến mạng, giám sát, vòng điều khiển và bản nộp cuối.

### 8. Tài liệu tham khảo

#### 8.1. Tài liệu kỹ thuật

1. OpenNebula, *OpenNebula 6.10 Documentation*, https://docs.opennebula.io/6.10/, truy cập 29/11/2026.
2. OpenNebula, *XML-RPC API Reference*, https://docs.opennebula.io/6.10/integration_and_automation/system_interfaces/api.html, truy cập 29/11/2026.
3. OpenNebula, *minione installer*, https://github.com/OpenNebula/minione, truy cập 29/11/2026.
4. Prometheus, *Prometheus Documentation*, https://prometheus.io/docs/introduction/overview/, truy cập 29/11/2026.
5. Prometheus, *Configuration: file_sd_config*, https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config, truy cập 29/11/2026.
6. Prometheus, *node_exporter*, https://github.com/prometheus/node_exporter, truy cập 29/11/2026.
7. Grafana Labs, *Grafana Documentation*, https://grafana.com/docs/grafana/latest/, truy cập 29/11/2026.
8. Grafana Labs, *Provisioning Grafana*, https://grafana.com/docs/grafana/latest/administration/provisioning/, truy cập 29/11/2026.
9. Apache Software Foundation, *Apache JMeter User's Manual*, https://jmeter.apache.org/usermanual/, truy cập 29/11/2026.
10. cloud-init, *cloud-init Documentation*, https://cloudinit.readthedocs.io/en/latest/, truy cập 29/11/2026.
11. Canonical, *Ubuntu Server Documentation*, https://ubuntu.com/server/docs, truy cập 29/11/2026.
12. KVM Project, *KVM*, https://www.linux-kvm.org/page/Main_Page, truy cập 29/11/2026.
13. libvirt Project, *libvirt Documentation*, https://libvirt.org/docs.html, truy cập 29/11/2026.
14. Netfilter Project, *netfilter/iptables Documentation*, https://netfilter.org/documentation/, truy cập 29/11/2026.
15. nginx, *nginx Documentation*, https://nginx.org/en/docs/, truy cập 29/11/2026.

#### 8.2. Thành phần mã nguồn mở sử dụng lại

Các gói cài đặt được dùng nguyên bản, không sao chép mã nguồn. Các tệp cấu hình, unit systemd, script Python và test plan trong `04_Ma_nguon/cloudlab` do tác giả viết, chỉ dùng thư viện chuẩn Python 3.

| Thành phần | Giấy phép | Phạm vi sử dụng | Tham chiếu |
|---|---|---|---|
| OpenNebula 6.10 | Apache-2.0 | Nền tảng IaaS, Sunstone, XML-RPC, bộ lệnh `one*` | [1], [2] |
| minione | Apache-2.0 | Script cài đặt all-in-one | [3] |
| Prometheus | Apache-2.0 | Thu thập, lưu trữ, truy vấn số liệu | [4], [5] |
| node_exporter | Apache-2.0 | Phơi bày số liệu hệ điều hành trong máy ảo | [6] |
| Grafana | AGPL-3.0 | Dashboard và datasource | [7], [8] |
| Apache JMeter 5.6.3 | Apache-2.0 | Sinh tải HTTP | [9] |
| cloud-init | Apache-2.0 / GPL-3.0 | Cấu hình máy ảo ở lần boot đầu | [10] |
| Ubuntu 24.04 cloud image | Nhiều giấy phép tự do | Hệ điều hành cho máy ảo | [11] |
| KVM, QEMU, libvirt | GPL-2.0, LGPL-2.1 | Ảo hóa và quản lý máy ảo | [12], [13] |
| nginx | BSD-2-Clause | Máy chủ web trong máy ảo | [15] |

Phần cloud-config dựa trên cú pháp của cloud-init [10] và hướng dẫn Ubuntu [11]; NAT dựa trên tài liệu netfilter [14]; dashboard dùng PromQL [4]. Không dùng mã nguồn nào khác ngoài các thành phần đã liệt kê.
