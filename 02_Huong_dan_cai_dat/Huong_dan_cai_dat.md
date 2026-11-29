# Hướng dẫn cài đặt CloudLab

Tài liệu này dựng lại toàn bộ hệ thống trong bài tập lớn: OpenNebula 6.10 trên một máy ảo Hyper-V, mạng ảo có NAT, Prometheus + Grafana tự phát hiện máy ảo, autoscaler gọi API OpenNebula, và JMeter trên Windows để tạo tải.

- Thời gian dựng lại: khoảng 90–120 phút, phần lớn nằm ở cài Ubuntu và miniONE.
- Kết quả cuối: Sunstone/API chạy, một VM `ubuntu-web-2` được giám sát, JMeter đẩy CPU lên trên 80% thì hệ thống tạo thêm VM, dừng tải thì VM đó bị xóa.
- Mã nguồn dùng trong tài liệu: `04_Ma_nguon/cloudlab`.

## Quy ước placeholder

Không lưu mật khẩu thật trong tài liệu, repo hay báo cáo. Các giá trị dưới đây do người vận hành điền. Thay hết placeholder `<...>` trước khi chạy; dấu `<` và `>` không phải cú pháp shell.

| Placeholder | Ý nghĩa |
|---|---|
| `<FRONTEND_IP>` | IP của VM Hyper-V `CloudLab`, lấy sau mỗi lần reboot bằng `ip -4 a` |
| `<USER>` | User SSH trên front-end, trong lab là `hiepdm` |
| `<USER_PASSWORD>` | Mật khẩu của user đó, do người cài đặt chọn |
| `<SSH_KEY>` | Đường dẫn private key trên Windows, ví dụ `D:\CloudLab\ssh\cloudlab` |
| `<ONEADMIN_PASSWORD>` | Mật khẩu tài khoản `oneadmin` (Sunstone và XML-RPC API) |
| `<GRAFANA_PASSWORD>` | Mật khẩu tài khoản `admin` của Grafana |
| `<VM_ID>`, `<VM_IP>` | ID và IP của VM con, lấy từ `onevm list` / `onevm show` |

## 0. Kiến trúc

```text
Windows 10 host (i5, 16 GB RAM)
└─ Hyper-V VM "CloudLab" — Ubuntu 24.04, 4 vCPU / 4 GB, nested virtualization
   ├─ OpenNebula 6.10
   │  ├─ Sunstone  http://<FRONTEND_IP>/
   │  ├─ XML-RPC   http://<FRONTEND_IP>:2633/RPC2
   │  ├─ host KVM  localhost (ID 0)
   │  └─ vnet      172.16.100.0/24, gateway 172.16.100.1, DNS 8.8.8.8, NAT ra Internet
   ├─ Prometheus   http://<FRONTEND_IP>:9090/
   ├─ Grafana      http://<FRONTEND_IP>:3000/  (dashboard UID `cloudlab`)
   ├─ one-discover-targets.timer  (10 giây/lần, sinh file_sd)
   └─ one-autoscaler.service      (80/20, min 1, max 2)
      ├─ VM base  ubuntu-web-2 (1 vCPU / 1 GB), cloud-init cài nginx + node_exporter
      └─ VM auto  autoscale-<timestamp> (cùng template, tự xóa khi tải giảm)
```

Luồng dữ liệu:

1. Template `ubuntu-web` chèn cloud-init vào VM: cài `nginx` và `prometheus-node-exporter`, exporter lắng nghe cổng 9100.
2. `one-discover-targets.py` gọi XML-RPC `one.vmpool.info`, lọc VM đang chạy, ghi `/etc/prometheus/targets/vms.json`.
3. Prometheus đọc file đó qua `file_sd_configs` nên VM mới tự xuất hiện, không sửa scrape target bằng tay.
4. Autoscaler truy vấn Prometheus, tính CPU từng VM, rồi gọi `onetemplate instantiate` / `onevm terminate` khi vượt ngưỡng.

## 1. Yêu cầu

### 1.1. Phần cứng

| Thành phần | Tối thiểu | Khuyến nghị | Máy đã dùng |
|---|---:|---:|---:|
| CPU | 4 core | 8 core | i5-13420H, 8C/12T |
| RAM host | 8 GB | 16 GB | 15,7 GB |
| RAM cho VM `CloudLab` | 4 GB | 4–6 GB | 4 GB static |
| Dung lượng trống ổ D: | 40 GB | 60 GB | ~34 GB lúc dựng |
| Kết nối | Có Internet | Có Internet | NAT qua Default Switch |

Lưu ý về RAM:

- VM front-end 4 GB, mỗi VM web 1 GB, tối đa 2 VM web (base + 1 autoscale). Như vậy phần OpenNebula dùng khoảng 2–3 GB, còn lại cho OS.
- Không đặt `MAX_VMS` cao hơn 2 khi front-end chỉ có 4 GB. VM thứ ba sẽ tranh RAM với Prometheus/Grafana và dễ bị OOM.
- Trên Windows nên đóng Chrome, Docker Desktop, WSL trước khi khởi động VM: host chỉ còn khoảng 5–6 GB trống.

### 1.2. Phần mềm và file cần có

| Thành phần | Dùng cho | Ghi chú |
|---|---|---|
| Windows 10/11 Pro | Hyper-V | Bản Home không có Hyper-V |
| PowerShell (Administrator) | Tạo VM, chỉnh firmware | Có sẵn |
| OpenSSH client | SSH/SCP từ Windows | Có sẵn trong Windows 10 |
| Java 17 hoặc 21 | JMeter | Lab dùng JDK 21 |
| Apache JMeter 5.6.3 | Tạo tải | `D:\CloudLab\tools\apache-jmeter-5.6.3` |
| Ubuntu Server 24.04.5 ISO | Cài front-end | `D:\CloudLab\downloads\ubuntu-24.04.5-live-server-amd64.iso` |
| Ubuntu 24.04 cloud image | Image cho VM con | `noble-server-cloudimg-amd64.img` |
| CirrOS 0.6.2 | Image test nhanh | Không bắt buộc |
| miniONE 6.10.3 | Cài OpenNebula | `D:\CloudLab\downloads\minione-6.10.3` |

Checksum của các file tải về nằm trong `D:\CloudLab\downloads\README.md`. Nên đối chiếu trước khi cài.

### 1.3. Cảnh báo WSL2

Không cài OpenNebula trong WSL2. WSL2 là máy ảo Hyper-V nhưng không được cấp nested virtualization cho KVM:

```bash
# Trong WSL2
ls -l /dev/kvm          # thường không tồn tại
lsmod | grep kvm        # thường rỗng
sudo modprobe kvm_intel # lỗi: module không có
```

Vì vậy KVM — thành phần bắt buộc để OpenNebula chạy máy ảo — không hoạt động trong WSL2. Cách đúng là tạo một VM Hyper-V riêng, bật `ExposeVirtualizationExtensions`, rồi cài Ubuntu và OpenNebula trong VM đó. Nếu dùng máy thật thì bỏ qua phần Hyper-V.

### 1.4. Vì sao chọn OpenNebula 6.10

- OpenNebula 7.4 là bản mới hơn nhưng tài liệu yêu cầu front-end khoảng 16 GiB RAM và 80 GiB disk, vượt máy 15,7 GB RAM và ổ D: còn trống.
- OpenNebula 6.10 vẫn được hỗ trợ trên Ubuntu 24.04, miniONE 6.10.3 cài một node all-in-one gọn, đủ cho demo.
- Không dùng `minione-7.4.2` với `--version 6.10` nếu chưa đối chiếu checksum; dùng đúng script 6.10.3.

## 2. Tạo máy ảo Hyper-V

### 2.1. Bật Hyper-V

Mở PowerShell với quyền Administrator:

```powershell
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All
```

Reboot nếu Windows yêu cầu. Kiểm tra:

```powershell
Get-VMSwitch | Format-Table Name, SwitchType
Get-VM | Format-Table Name, State, MemoryAssigned, ProcessorCount
```

Phải thấy switch `Default Switch`. Switch này tạo NAT ra Internet và cấp DHCP; IP của VM có thể đổi sau khi host reboot.

### 2.2. Tạo VM

Chạy trong PowerShell Administrator. Đổi đường dẫn nếu ổ D: khác:

```powershell
$vmName = "CloudLab"
$dir    = "D:\CloudLab"
$vhdx   = "$dir\CloudLab.vhdx"
$iso    = "$dir\downloads\ubuntu-24.04.5-live-server-amd64.iso"

New-Item -ItemType Directory -Force -Path $dir | Out-Null
New-Item -ItemType Directory -Force -Path "$dir\downloads" | Out-Null

New-VM -Name $vmName `
  -Generation 2 `
  -MemoryStartupBytes 4GB `
  -NewVHDPath $vhdx `
  -NewVHDSizeBytes 40GB `
  -SwitchName "Default Switch"

Set-VMProcessor -VMName $vmName -Count 4
Set-VMProcessor -VMName $vmName -ExposeVirtualizationExtensions $true
Set-VMMemory -VMName $vmName -DynamicMemoryEnabled $false
```

Giải thích các tham số quan trọng:

- `-Generation 2`: firmware UEFI, cần cho Ubuntu 24.04 và nested virtualization.
- `-MemoryStartupBytes 4GB` + `DynamicMemoryEnabled $false`: RAM cố định. Dynamic memory có thể làm KVM thiếu bộ nhớ khóa (locked memory).
- `-NewVHDPath` đặt trên D: vì ổ C: thường chỉ còn 20–30 GB, không đủ cho VHDX + image.
- `-ExposeVirtualizationExtensions $true`: mở `vmx` cho VM, đây là điều kiện để có `/dev/kvm`.
- 4 vCPU: miniONE và KVM cần ít nhất 2; 4 giúp tạo VM con nhanh hơn nhưng vẫn phù hợp 8C/12T của host.

VM phải đang tắt khi đổi `ExposeVirtualizationExtensions`. Lệnh trên chạy ngay sau `New-VM` nên VM vẫn tắt.

### 2.3. Gắn ISO và chỉnh boot

```powershell
Add-VMDvdDrive -VMName $vmName -Path $iso
$dvd = Get-VMDvdDrive -VMName $vmName
Set-VMFirmware -VMName $vmName -FirstBootDevice $dvd

# Nếu Ubuntu không boot với Secure Boot (màn hình Security Violation hoặc quay lại UEFI shell)
Set-VMFirmware -VMName $vmName -EnableSecureBoot Off
```

Kiểm tra cấu hình trước khi bật:

```powershell
Get-VM -Name $vmName | Format-List Name, State, MemoryStartup, ProcessorCount
Get-VMProcessor -VMName $vmName | Format-List Count, ExposeVirtualizationExtensions
Get-VMFirmware -VMName $vmName | Format-List EnableSecureBoot, FirstBootDevice
```

### 2.4. Khởi động và mở console

```powershell
Start-VM -Name $vmName
Start-Sleep -Seconds 3
vmconnect.exe localhost $vmName
```

Nếu console báo không kết nối được, chờ 10–20 giây rồi mở lại. Lần đầu Ubuntu installer cần 1–2 phút để load.

## 3. Cài Ubuntu Server 24.04

### 3.1. Các lựa chọn trong installer

1. Chọn `Try or Install Ubuntu Server`.
2. Ngôn ngữ: English. Keyboard: English (US).
3. Type: `Ubuntu Server`.
4. Network: để DHCP trên card mạng Hyper-V. Ghi lại IP hiển thị (dải do `Default Switch` cấp).
5. Proxy: để trống.
6. Ubuntu archive mirror: `http://vn.archive.ubuntu.com/ubuntu`. Nếu mirror này lỗi, dùng mặc định rồi đổi sau.
7. Storage: `Use an entire disk`, bật LVM, không mã hóa. Ổ 40 GB.
8. Xác nhận xóa dữ liệu ổ ảo.
9. Profile:
   - Your name: `CloudLab`
   - Server name: `cloudlab`
   - Username: `hiepdm` (hoặc `<USER>`)
   - Password: `<USER_PASSWORD>`
10. Ubuntu Pro: skip.
11. SSH: chọn `Install OpenSSH server`. Nên chọn cho phép password authentication để lần đầu đăng nhập.
12. Featured snaps: không chọn gì.
13. Reboot khi hoàn tất.

### 3.2. Sau lần boot đầu

Trong console Ubuntu, lấy IP:

```bash
ip -4 -br a
hostname -I
```

Từ Windows, kiểm tra cùng địa chỉ:

```powershell
Get-VMNetworkAdapter -VMName CloudLab | Select-Object -ExpandProperty IPAddresses
```

Nếu danh sách rỗng, dùng IP trong console. Thử SSH:

```powershell
ssh <USER>@<FRONTEND_IP>
```

Lần đầu nhập `<USER_PASSWORD>`.

Tháo ISO và cho VM boot từ đĩa để lần sau không vào lại installer. Các lệnh firmware cần VM đang tắt:

```powershell
Stop-VM -Name CloudLab -Force
Set-VMDvdDrive -VMName CloudLab -Path $null
$disk = Get-VMHardDiskDrive -VMName CloudLab
Set-VMFirmware -VMName CloudLab -FirstBootDevice $disk
Start-VM -Name CloudLab
```

Nếu `Set-VMDvdDrive -Path $null` báo lỗi, dùng:

```powershell
Remove-VMDvdDrive -VMName CloudLab
$disk = Get-VMHardDiskDrive -VMName CloudLab
Set-VMFirmware -VMName CloudLab -FirstBootDevice $disk
Start-VM -Name CloudLab
```

### 3.3. Tạo SSH key trên Windows

Mở PowerShell (không cần Administrator):

```powershell
ssh-keygen -t ed25519 -a 100 -f "$env:USERPROFILE\.ssh\cloudlab"
```

Copy public key sang front-end (nhập mật khẩu một lần):

```powershell
Get-Content "$env:USERPROFILE\.ssh\cloudlab.pub" -Raw |
  ssh <USER>@<FRONTEND_IP> "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
```

Kiểm tra không còn hỏi mật khẩu:

```powershell
ssh -i "$env:USERPROFILE\.ssh\cloudlab" <USER>@<FRONTEND_IP> "hostname; whoami"
```

Từ đây có thể dùng `<SSH_KEY>` thay cho đường dẫn đầy đủ.

### 3.4. Sudo không mật khẩu và kiểm tra KVM

Trên front-end:

```bash
echo "<USER> ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/90-cloudlab
sudo chmod 440 /etc/sudoers.d/90-cloudlab
sudo visudo -c
```

Kiểm tra nested virtualization — bước bắt buộc trước khi cài OpenNebula:

```bash
ls -l /dev/kvm
sudo apt-get update
sudo apt-get install -y cpu-checker
sudo kvm-ok
```

Kết quả đúng:

```text
INFO: /dev/kvm exists
KVM acceleration can be used
```

Nếu `/dev/kvm` không có:

1. Tắt VM: `Stop-VM -Name CloudLab -Force` (trên Windows).
2. Chạy lại `Set-VMProcessor -VMName CloudLab -ExposeVirtualizationExtensions $true`.
3. Bật lại VM và kiểm tra `lsmod | grep kvm`.

Không tiếp tục cài OpenNebula khi chưa có `/dev/kvm`; host KVM sẽ không lên.

### 3.5. Đặt hostname và múi giờ

```bash
sudo hostnamectl set-hostname cloudlab
sudo timedatectl set-timezone Asia/Ho_Chi_Minh
timedatectl
```

Đăng xuất/đăng nhập lại để prompt đổi tên.

## 4. Chuẩn bị Ubuntu

### 4.1. Đổi APT mirror

Mạng lab gặp lỗi HTTP 520 khi gọi `security.ubuntu.com`. Đổi cả archive và security sang mirror Việt Nam:

```bash
sudo cp /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list.d/ubuntu.sources.bak
sudo sed -i \
  -e 's|http://archive.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g' \
  -e 's|http://security.ubuntu.com/ubuntu|http://vn.archive.ubuntu.com/ubuntu|g' \
  /etc/apt/sources.list.d/ubuntu.sources
grep -n 'URIs:' /etc/apt/sources.list.d/ubuntu.sources
sudo apt-get update
```

Nếu `vn.archive.ubuntu.com` cũng chậm, đổi sang mirror khác hoặc bỏ tạm stanza `noble-security`. Không để `apt-get update` lỗi rồi vẫn cài tiếp: miniONE sẽ dừng ở bước cài package.

### 4.2. Mở rộng LVM

Installer chỉ dùng một phần ổ ảo cho LVM. Mở rộng về toàn bộ 40 GB:

```bash
sudo lvextend -l +100%FREE /dev/ubuntu-vg/ubuntu-lv
sudo resize2fs /dev/ubuntu-vg/ubuntu-lv
df -h /
lsblk
```

Nếu tên volume group khác, xem bằng `sudo vgdisplay` và `sudo lvdisplay` rồi thay đường dẫn. Kết quả mong đợi: `/` khoảng 38–39 GB, còn 30 GB trống sau khi cài OpenNebula và image.

### 4.3. Cài gói cơ bản

```bash
sudo apt-get install -y \
  curl wget gnupg jq htop tmux unzip ca-certificates cpu-checker
```

`tmux` dùng cho bước miniONE vì SSH có thể bị ngắt khi tạo bridge.

## 5. Cài OpenNebula 6.10 bằng miniONE

### 5.1. Copy script lên front-end

Từ Windows:

```powershell
scp -i "$env:USERPROFILE\.ssh\cloudlab" `
  "D:/CloudLab/downloads/minione-6.10.3" `
  <USER>@<FRONTEND_IP>:/tmp/minione
```

Luôn dùng dấu `/` trong đường dẫn nguồn khi chạy `scp` trên Windows; dấu `:` của `D:` dễ bị hiểu là đích remote.

### 5.2. Chạy miniONE

Trên front-end:

```bash
chmod +x /tmp/minione
tmux new -s minione

read -rsp "oneadmin password: " ONE_PW; echo
sudo nohup bash /tmp/minione --yes --version 6.10 \
  --password "$ONE_PW" \
  > /tmp/minione.log 2>&1 &
unset ONE_PW
```

Các giá trị mặc định của miniONE 6.10 khớp thiết kế:

| Tham số | Giá trị |
|---|---|
| Vùng mạng ảo | `172.16.100.0/24` |
| Gateway / bridge | `172.16.100.1` trên `minionebr` |
| Dải IP | `172.16.100.2` + 100 địa chỉ |
| Sunstone | cổng 80 |
| NAT | bật trên card mạng đầu tiên |
| KVM node | cài cùng front-end |

`--yes` bỏ câu hỏi xác nhận. Nếu không truyền `--password`, miniONE sinh mật khẩu ngẫu nhiên và in ra log; phải đọc và lưu lại. Không ghi mật khẩu vào repo.

Theo dõi:

```bash
tail -f /tmp/minione.log
```

Quá trình mất 10–25 phút: cài package OpenNebula, tạo database, cấu hình libvirt/KVM, tạo bridge, NAT, dnsmasq, import appliance Alpine.

### 5.3. SSH bị ngắt ở bước tạo bridge

miniONE gọi `netplan apply` khi tạo `minionebr`. Việc này cấu hình lại network, SSH session có thể đứt 10–60 giây. Nếu chạy miniONE trực tiếp trong SSH, tiến trình có thể nhận SIGHUP và dừng giữa chừng.

Cách xử lý:

1. Chờ 30–60 giây, SSH lại vào `<FRONTEND_IP>`.
2. Kiểm tra tiến trình còn chạy không:

   ```bash
   pgrep -af minione
   tail -n 30 /tmp/minione.log
   ```

3. Nếu còn chạy, tiếp tục chờ. Không chạy lại lần hai khi tiến trình đầu chưa kết thúc.
4. Nếu đã dừng, đọc 50 dòng cuối log để biết dừng ở bước nào. Kiểm tra bridge:

   ```bash
   ip -br addr show minionebr
   sudo netplan apply
   ```

5. Chạy lại trong `tmux` hoặc với `nohup`:

   ```bash
   sudo bash /tmp/minione --yes --force --version 6.10 --password '<ONEADMIN_PASSWORD>'
   ```

   `--force` bỏ qua các kiểm tra không nghiêm trọng. Nếu vẫn lỗi vì trạng thái cài dở, dùng `sudo bash /tmp/minione --purge` rồi cài lại; lệnh purge xóa OpenNebula và database, chỉ làm khi chấp nhận mất state.

6. Sau khi xong, xác nhận bridge và NAT:

   ```bash
   ip -br addr show minionebr
   ip route
   sudo sysctl net.ipv4.ip_forward
   sudo iptables -t nat -S POSTROUTING
   ```

   Mong đợi: `minionebr` có `172.16.100.1/24`, `net.ipv4.ip_forward = 1`, có rule `MASQUERADE` cho `172.16.100.0/24`.

### 5.4. Kiểm tra OpenNebula

```bash
sudo -iu oneadmin onehost list
sudo -iu oneadmin oneuser show
sudo systemctl status opennebula opennebula-sunstone opennebula-fireedge --no-pager
curl -s -o /dev/null -w 'sunstone=%{http_code}\n' http://127.0.0.1/
ss -lntp | grep -E ':(80|2616|2633|9869)'
```

Kết quả mong đợi:

- `onehost list`: host ID 0, `STAT` = `ON`, khoảng 4 vCPU / 3,8 GB.
- `oneuser show`: user `oneadmin`, ID 0.
- Cổng 80 (Sunstone), 2616 (FireEdge), 2633 (XML-RPC), 9869 (Sunstone nội bộ) đang mở.

Các lệnh `onehost`, `onevm`, `oneimage`, `onetemplate` là client của XML-RPC API; chúng chạy được nghĩa là API hoạt động, không chỉ giao diện web.

Nếu host ở trạng thái `ERR`:

```bash
sudo systemctl restart opennebula
sleep 20
sudo -iu oneadmin onehost list
sudo -iu oneadmin onehost show 0
```

Nếu quên mật khẩu `oneadmin`:

```bash
sudo -iu oneadmin oneuser passwd 0 '<NEW_PASSWORD>'
```

## 6. Image, mạng ảo, template và VM base

### 6.1. Copy mã nguồn lên front-end

Từ Windows:

```powershell
ssh -i "$env:USERPROFILE\.ssh\cloudlab" <USER>@<FRONTEND_IP> "rm -rf /tmp/cloudlab"
scp -r -i "$env:USERPROFILE\.ssh\cloudlab" `
  "C:/Users/Admin/Desktop/Cloud/04_Ma_nguon/cloudlab" `
  <USER>@<FRONTEND_IP>:/tmp/
```

Trên front-end:

```bash
rm -rf ~/cloudlab
mv /tmp/cloudlab ~/cloudlab
ls ~/cloudlab
```

Các bước sau dùng `~/cloudlab/opennebula/ubuntu-web.tmpl` và `~/cloudlab/grafana/...`. Nếu bỏ qua bước này, có thể copy riêng từng file bằng `scp`.

### 6.2. Kiểm tra mạng ảo và đổi DNS

```bash
sudo -iu oneadmin onevnet list
sudo -iu oneadmin onevnet show 0
```

Cần thấy:

- `BRIDGE = "minionebr"`
- `AR` bắt đầu `172.16.100.2`, 100 địa chỉ
- `GATEWAY = "172.16.100.1"`

Đổi DNS của vnet sang `8.8.8.8`. Lý do: DNS mặc định là gateway `172.16.100.1`, nhưng host dùng `systemd-resolved` ở `127.0.0.53`; dnsmasq trên gateway có thể không phân giải được tên miền, trong khi VM vẫn ping được IP.

Cách 1 — Sunstone:

1. `Networks` → `vnet` → `Update`.
2. Thêm hoặc sửa `DNS = "8.8.8.8"`.
3. Lưu, kiểm tra lại.

Cách 2 — CLI, dùng editor:

```bash
sudo -iu oneadmin onevnet update 0
```

Thêm dòng sau vào template rồi lưu (nếu là `vi`: `i`, gõ, `Esc`, `:wq`):

```text
DNS = "8.8.8.8"
```

Kiểm tra:

```bash
sudo -iu oneadmin onevnet show 0 | grep -i dns
```

VM đang chạy cần reboot để nhận DNS mới; VM tạo sau tự nhận.

### 6.3. Upload image

Từ Windows:

```powershell
scp -i "$env:USERPROFILE\.ssh\cloudlab" `
  "D:/CloudLab/downloads/noble-server-cloudimg-amd64.img" `
  <USER>@<FRONTEND_IP>:/tmp/

scp -i "$env:USERPROFILE\.ssh\cloudlab" `
  "D:/CloudLab/downloads/cirros-0.6.2-x86_64-disk.img" `
  <USER>@<FRONTEND_IP>:/tmp/
```

Trên front-end:

```bash
sudo -iu oneadmin oneimage create \
  --name "Ubuntu 24.04" \
  --path /tmp/noble-server-cloudimg-amd64.img \
  --datastore default \
  --driver qcow2 --format qcow2

sudo -iu oneadmin oneimage create \
  --name "CirrOS 0.6.2" \
  --path /tmp/cirros-0.6.2-x86_64-disk.img \
  --datastore default \
  --driver qcow2 --format qcow2

watch -n 2 'sudo -iu oneadmin oneimage list'
```

Chờ `STAT` = `rdy`. Image Ubuntu khoảng 3,5 GB sau khi vào datastore, mất 1–3 phút. Sau khi `rdy` có thể xóa file tạm:

```bash
rm -f /tmp/noble-server-cloudimg-amd64.img /tmp/cirros-0.6.2-x86_64-disk.img
```

Không upload ISO 3,8 GB làm image VM con; ISO chỉ dùng cài front-end.

### 6.4. Khóa SSH cho oneadmin

miniONE/OpenNebula tạo keypair trong `/root/.ssh` (hoặc dùng key có sẵn), keypair `/var/lib/one/.ssh/id_rsa`, và gán cả hai vào `SSH_PUBLIC_KEY` của `oneadmin`. Template dùng `$USER[SSH_PUBLIC_KEY]`, nên khi `oneadmin` instantiate, VM nhận đúng key.

Kiểm tra:

```bash
sudo -iu oneadmin ls -l ~/.ssh
sudo -iu oneadmin oneuser show | grep -A2 SSH_PUBLIC_KEY
```

Nếu thiếu, thêm key trong Sunstone: `Users` → `oneadmin` → `Update` → dán public key, hoặc:

```bash
sudo -iu oneadmin oneuser update 0
```

và thêm `SSH_PUBLIC_KEY="ssh-ed25519 AAAA..."`.

### 6.5. Tạo template `ubuntu-web`

Copy template từ repo đã copy ở mục 6.1:

```bash
cp ~/cloudlab/opennebula/ubuntu-web.tmpl /tmp/ubuntu-web.tmpl
sudo -iu oneadmin onetemplate create /tmp/ubuntu-web.tmpl
sudo -iu oneadmin onetemplate list
```

Template có các phần chính:

```text
CPU = 1, VCPU = 1, MEMORY = 1024
DISK  = [ IMAGE = "Ubuntu 24.04" ]
NIC   = [ NETWORK = "vnet" ]
GRAPHICS = [ TYPE = "VNC", LISTEN = "0.0.0.0" ]
CONTEXT = [ NETWORK = "YES", SSH_PUBLIC_KEY = "$USER[SSH_PUBLIC_KEY]", USER_DATA = "#cloud-config ..." ]
```

Cloud-init trong `USER_DATA` thực hiện:

1. Đổi mirror APT sang `vn.archive.ubuntu.com`.
2. `apt-get update`.
3. Cài `nginx` và `prometheus-node-exporter`.
4. Bật hai service.
5. Ghi `/var/tmp/web-install-ok` để kiểm tra.

Nếu tên image không đúng `Ubuntu 24.04`, sửa `DISK` trong template rồi `onetemplate update <ID>` hoặc tạo lại.

### 6.6. Tạo VM base

```bash
sudo -iu oneadmin onetemplate instantiate 1 --name ubuntu-web-2
sudo -iu oneadmin onevm list
```

Nếu template không phải ID 1, dùng ID từ `onetemplate list`. Chờ VM ở trạng thái `runn`:

```bash
watch -n 2 'sudo -iu oneadmin onevm list'
```

Lấy IP:

```bash
sudo -iu oneadmin onevm show <VM_ID> | grep -iE 'IP|STATE'
```

Trong lab, VM base thường nhận `172.16.100.3` (IP đầu tiên còn trống). Không hardcode: luôn đọc lại sau khi tạo lại VM.

Kiểm tra từ front-end:

```bash
curl -I http://<VM_IP>/
curl -s http://<VM_IP>:9100/metrics | head -n 3
```

Nếu `curl` chưa trả về, chờ cloud-init 1–3 phút rồi thử lại. Kiểm tra cloud-init:

```bash
sudo -iu oneadmin ssh -i /var/lib/one/.ssh/id_rsa ubuntu@<VM_IP> \
  'cloud-init status --long; sudo tail -n 30 /var/log/cloud-init-output.log; cat /var/tmp/web-install-ok'
```

Kiểm tra egress từ trong VM — yêu cầu 1b:

```bash
sudo -iu oneadmin ssh -i /var/lib/one/.ssh/id_rsa ubuntu@<VM_IP> \
  'curl -sS -I https://example.com | head -n 1; ping -c1 8.8.8.8'
```

Mong đợi `HTTP/2 200` (hoặc 301/302) và ping thành công. Nếu ping IP được nhưng `curl` tên miền lỗi, xem mục 9.4.

## 7. Prometheus, Grafana, discovery và autoscaler

### 7.1. Kiểm tra mã nguồn trên front-end

Mã nguồn đã được copy ở mục 6.1. Kiểm tra:

```bash
ls ~/cloudlab/autoscaler ~/cloudlab/discovery ~/cloudlab/grafana \
   ~/cloudlab/prometheus ~/cloudlab/scripts
```

Nếu chưa có, làm lại bước copy ở mục 6.1 trước khi cài service.

### 7.2. Cài Prometheus

```bash
sudo apt-get install -y prometheus
sudo systemctl enable --now prometheus
curl -s http://127.0.0.1:9090/-/healthy
prometheus --version | head -n 1
```

Gói `prometheus` của Ubuntu tạo user `prometheus`, config `/etc/prometheus/prometheus.yml`, dữ liệu `/var/lib/prometheus`. Service phải `active`.

### 7.3. Cài Grafana

```bash
sudo apt-get install -y apt-transport-https software-properties-common
sudo mkdir -p /etc/apt/keyrings

wget -q -O - https://apt.grafana.com/gpg.key | \
  sudo gpg --batch --yes --dearmor -o /etc/apt/keyrings/grafana.gpg

echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | \
  sudo tee /etc/apt/sources.list.d/grafana.list > /dev/null

sudo apt-get update
sudo apt-get install -y grafana
sudo systemctl enable grafana-server

# Dừng Grafana trước khi reset mật khẩu để tránh khóa SQLite
sudo systemctl stop grafana-server
sudo grafana cli admin reset-admin-password '<GRAFANA_PASSWORD>' \
  || sudo grafana-cli admin reset-admin-password '<GRAFANA_PASSWORD>'
sudo systemctl start grafana-server
```

Kiểm tra:

```bash
systemctl is-active grafana-server
curl -s http://127.0.0.1:3000/api/health
```

### 7.4. Cấu hình datasource và dashboard

Hai file Grafana trong repo được lưu từ Windows nên có BOM ở đầu. Bỏ BOM trước khi dùng, nếu không Grafana có thể báo lỗi YAML/JSON:

```bash
sed '1s/^\xEF\xBB\xBF//' ~/cloudlab/grafana/grafana-datasource.yml \
  > /tmp/grafana-datasource.yml
sed '1s/^\xEF\xBB\xBF//' ~/cloudlab/grafana/grafana-dashboard.json \
  > /tmp/grafana-dashboard.json
```

Datasource provisioning:

```bash
sudo install -m 644 /tmp/grafana-datasource.yml \
  /etc/grafana/provisioning/datasources/prometheus.yml
sudo chown root:grafana /etc/grafana/provisioning/datasources/prometheus.yml
sudo systemctl restart grafana-server
sleep 3
```

File này đặt datasource tên `Prometheus`, UID `prometheus`, URL `http://127.0.0.1:9090`, làm mặc định. Dashboard trong repo tham chiếu đúng UID này.

Import dashboard bằng giao diện:

1. Đăng nhập `http://<FRONTEND_IP>:3000/`.
2. `Dashboards` → `New` → `Import`.
3. Upload `/tmp/grafana-dashboard.json`, chọn datasource `Prometheus`, `Import`.

Hoặc bằng API:

```bash
curl -s -u "admin:<GRAFANA_PASSWORD>" \
  -H 'Content-Type: application/json' \
  -X POST http://127.0.0.1:3000/api/dashboards/db \
  --data-binary @/tmp/grafana-dashboard.json
```

Dashboard có UID `cloudlab`, hai panel: CPU theo từng VM và `Active VMs = count(up{job="opennebula-vms"} == 1)`.

### 7.5. Cài discovery và autoscaler

```bash
cd ~/cloudlab
sudo sh scripts/install-cloudlab-services.sh
```

Script thực hiện:

- Copy `one-discover-targets.py`, `one-autoscaler.py` vào `/usr/local/bin`.
- Copy ba unit systemd vào `/etc/systemd/system`.
- Tạo `/etc/prometheus/targets`, giao cho `oneadmin`.
- Ghi đè `/etc/prometheus/prometheus.yml` bằng cấu hình file_sd trong repo, backup bản cũ.
- Restart Prometheus, bật timer 10 giây và autoscaler.

Kiểm tra:

```bash
systemctl status prometheus one-discover-targets.timer one-autoscaler --no-pager
cat /etc/prometheus/targets/vms.json
```

Mong đợi file JSON có VM base:

```json
[
  {
    "targets": ["172.16.100.3:9100"],
    "labels": {"vm_name": "ubuntu-web-2", "role": "web"}
  }
]
```

Nếu file rỗng hoặc chưa có, chạy tay:

```bash
sudo -u oneadmin /usr/local/bin/one-discover-targets.py
sudo journalctl -u one-discover-targets -n 20 --no-pager
```

Prometheus nhận target sau tối đa 10 giây:

```bash
curl -sG http://127.0.0.1:9090/api/v1/query \
  --data-urlencode 'query=up{job="opennebula-vms"}' | jq
```

Kết quả phải có `value` = `"1"` cho `ubuntu-web-2`.

### 7.6. Cấu hình autoscaler

Unit `/etc/systemd/system/one-autoscaler.service` đặt:

| Biến | Giá trị | Ý nghĩa |
|---|---:|---|
| `TEMPLATE_ID` | 1 | Template `ubuntu-web` |
| `HIGH` | 80 | CPU tối đa của một VM ≥ 80% thì scale out |
| `LOW` | 20 | CPU trung bình ≤ 20% thì scale in |
| `MIN_VMS` | 1 | Không xóa VM base |
| `MAX_VMS` | 2 | Tối đa 2 VM web (base + 1 autoscale) |
| `INTERVAL` | 15 | Giây giữa hai lần đo |
| `CONSEC` | 3 | 3 lần liên tiếp vượt ngưỡng mới hành động |
| `COOLDOWN` | 60 | Giây tối thiểu giữa hai hành động |

Xem log:

```bash
sudo journalctl -u one-autoscaler -n 20 --no-pager
```

Mong đợi các dòng dạng:

```text
max_cpu=8.4 avg_cpu=8.1 vms=1 high=0 low=1
```

Nếu `max_cpu=None`, Prometheus chưa có dữ liệu; xem mục 9.8 trước khi chạy JMeter.

Đổi ngưỡng bằng drop-in, không sửa file gốc:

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
```

Không tăng `MAX_VMS` quá 2 khi front-end còn 4 GB RAM.

### 7.7. Kiểm tra tổng thể trước khi tạo tải

```bash
systemctl is-active opennebula prometheus grafana-server \
  one-discover-targets.timer one-autoscaler
sudo -iu oneadmin onevm list
curl -s http://127.0.0.1:9090/-/healthy
curl -s http://127.0.0.1:3000/api/health
```

Tất cả phải `active`/`ok`, VM base `runn`, Grafana `database: ok`.

## 8. JMeter trên Windows

### 8.1. Cài và kiểm tra

```powershell
Expand-Archive -Path "D:\CloudLab\downloads\apache-jmeter-5.6.3.zip" `
  -DestinationPath "D:\CloudLab\tools" -Force
java -version
```

JMeter cần Java 8+; lab dùng JDK 21. Không chạy JMeter trên front-end: nó sẽ tranh CPU/RAM với OpenNebula và làm sai kết quả đo.

### 8.2. Mở SSH tunnel tới VM con

Lấy `<VM_IP>` từ front-end:

```bash
sudo -iu oneadmin onevm list
sudo -iu oneadmin onevm show <VM_ID> | grep -i ip
```

Mở PowerShell riêng và giữ cửa sổ này trong suốt lần chạy:

```powershell
ssh -i <SSH_KEY> -N -L 18080:<VM_IP>:80 <USER>@<FRONTEND_IP>
```

Tunnel không in gì và không trả prompt — đúng. Kiểm tra ở PowerShell thứ hai:

```powershell
curl.exe -s -o NUL -w "%{http_code}`n" http://127.0.0.1:18080/
```

Mong đợi `200`. Nếu `000`, tunnel chưa lên hoặc VM không chạy nginx.

### 8.3. Chạy test plan

```powershell
Remove-Item D:\CloudLab\jmeter-results.jtl -ErrorAction SilentlyContinue
Remove-Item D:\CloudLab\jmeter.log -ErrorAction SilentlyContinue

java -jar D:\CloudLab\tools\apache-jmeter-5.6.3\bin\ApacheJMeter.jar `
  -n -t D:\CloudLab\jmeter-cloudlab.jmx `
  -l D:\CloudLab\jmeter-results.jtl `
  -j D:\CloudLab\jmeter.log
```

Test plan: 50 thread, ramp-up 5 giây, chạy 120 giây, gọi `GET http://127.0.0.1:18080/`.

Kết quả tham khảo trên laptop lab: **824.386 request, ~6.866 req/s, 0 lỗi, trung bình 7 ms**. Con số thay đổi theo CPU host và số VM.

### 8.4. Quan sát scale out/in

Trong lúc JMeter chạy:

```bash
watch -n 2 'sudo -iu oneadmin onevm list'
sudo journalctl -u one-autoscaler -f
```

Dự kiến:

- CPU VM base lên 95–100%.
- Sau 3 lần đo liên tiếp ≥ 80% (khoảng 45 giây) và hết cooldown, autoscaler tạo `autoscale-<timestamp>`.
- Grafana `Active VMs` = 2; `onevm list` có VM mới.
- Sau khi JMeter dừng, CPU giảm; sau 3 lần ≤ 20%, autoscaler xóa VM autoscale, còn 1 VM.

Chi tiết kịch bản demo nằm trong `07_Chay_lai_demo/Chay_lai_demo.md`.

## 9. Troubleshooting

### 9.1. Hyper-V báo `0x800705AA` khi cấp 8 GB RAM

**Triệu chứng:** `Start-VM` hoặc `Set-VMMemory` lỗi `Insufficient system resources exist to complete the requested service`.

**Nguyên nhân:** host không còn đủ RAM vật lý liên tục. Máy 15,7 GB nhưng Windows + Chrome/Docker/WSL đã chiếm phần lớn; yêu cầu 8 GB khi chỉ còn ~5,5 GB sẽ thất bại.

**Xử lý:**

```powershell
Get-CimInstance Win32_OperatingSystem |
  Select-Object @{n='FreeGB';e={[math]::Round($_.FreePhysicalMemory/1MB,1)}},
                @{n='TotalGB';e={[math]::Round($_.TotalVisibleMemorySize/1MB,1)}}

wsl --shutdown
# Đóng Docker Desktop, Chrome, Visual Studio nếu đang mở

Stop-VM -Name CloudLab -Force
Set-VMMemory -VMName CloudLab -StartupBytes 4GB -DynamicMemoryEnabled $false
Start-VM -Name CloudLab
```

Giữ 4 GB và `MAX_VMS=2`. Nếu thật sự cần 8 GB, phải giải phóng để host còn trên 9 GB trống trước khi đổi.

### 9.2. VM không boot, màn hình Security Violation hoặc quay về UEFI Shell

**Nguyên nhân:** Secure Boot của Generation 2 không chấp nhận loader, hoặc thứ tự boot sai.

**Xử lý:**

```powershell
Stop-VM -Name CloudLab -Force
Set-VMFirmware -VMName CloudLab -EnableSecureBoot Off

$dvd = Get-VMDvdDrive -VMName CloudLab
Set-VMFirmware -VMName CloudLab -FirstBootDevice $dvd
Start-VM -Name CloudLab
```

Sau khi cài xong, trả boot order về đĩa (VM phải tắt):

```powershell
Stop-VM -Name CloudLab
$disk = Get-VMHardDiskDrive -VMName CloudLab
Set-VMFirmware -VMName CloudLab -FirstBootDevice $disk
Start-VM -Name CloudLab
```

### 9.3. IP front-end đổi sau reboot

**Nguyên nhân:** `Default Switch` dùng NAT + DHCP của Hyper-V; subnet và IP có thể đổi mỗi lần host reboot.

**Xử lý:**

1. Trong console VM: `ip -4 -br a`.
2. Từ Windows: `Get-VMNetworkAdapter -VMName CloudLab | Select-Object -ExpandProperty IPAddresses`.
3. Thay `<FRONTEND_IP>` trong SSH, bookmark Sunstone/Grafana/Prometheus và lệnh tunnel.
4. Nếu SSH báo host key thay đổi: `ssh-keygen -R <OLD_IP>`.

Không đặt IP tĩnh trong guest khi dùng Default Switch; subnet do Hyper-V quản lý. Nếu cần IP ổn định cho demo, tạo Internal switch + ICS hoặc External switch, nhưng phải cấu hình lại NAT.

### 9.4. VM con không phân giải được tên miền

**Triệu chứng:** `ping 8.8.8.8` được, `curl https://example.com` hoặc `apt-get update` lỗi `Could not resolve`.

**Nguyên nhân:** VM nhận DNS `172.16.100.1`; dnsmasq trên gateway không chuyển tiếp đúng khi host dùng `systemd-resolved` stub.

**Xử lý:**

```bash
# Trong VM
resolvectl status
cat /etc/resolv.conf
getent hosts archive.ubuntu.com
```

Trên front-end, đổi DNS của vnet sang `8.8.8.8` (mục 6.2), rồi reboot VM:

```bash
sudo netplan apply
resolvectl query example.com
```

Kiểm tra dnsmasq trên front-end:

```bash
pgrep -a dnsmasq
ss -lunp | grep ':53'
```

### 9.5. `apt-get update` lỗi 520 từ `security.ubuntu.com`

**Nguyên nhân:** mạng hiện tại bị Cloudflare chặn hoặc mirror security không phản hồi.

**Xử lý:** đổi mirror như mục 4.1. Kiểm tra:

```bash
grep -n 'URIs:' /etc/apt/sources.list.d/ubuntu.sources
sudo apt-get -o Acquire::Retries=3 update
```

Nếu chỉ stanza `noble-security` lỗi, có thể comment stanza đó tạm thời; các gói bảo mật sẽ được lấy từ mirror chính nếu mirror có pocket security.

### 9.6. SSH đứt khi miniONE tạo bridge

Xem mục 5.3. Tóm tắt: chạy bằng `tmux`/`nohup`, chờ 30–60 giây, SSH lại, kiểm tra `pgrep -af minione` và `tail /tmp/minione.log`; chỉ chạy lại khi tiến trình đã dừng, dùng `--force`.

Không reboot VM giữa lúc miniONE đang cài; database và package có thể ở trạng thái dở.

### 9.7. Grafana không khởi động, log báo migration SQLite

**Triệu chứng:** `grafana-server` restart liên tục; log có `migration failed`, `database is locked`, `no such column`, hoặc `Error 1292`.

**Nguyên nhân:** database `/var/lib/grafana/grafana.db` được tạo bởi bản Grafana khác, bị khóa bởi tiến trình thứ hai, hỏng, hoặc ổ đầy.

**Xử lý:**

```bash
sudo systemctl stop grafana-server
pgrep -a grafana

sudo cp -a /var/lib/grafana/grafana.db /var/lib/grafana/grafana.db.bak
sudo chown -R grafana:grafana /var/lib/grafana
df -h /var/lib/grafana

sudo apt-get install -y sqlite3
sudo -u grafana sqlite3 /var/lib/grafana/grafana.db 'PRAGMA integrity_check;'
sudo journalctl -u grafana-server -n 80 --no-pager
```

Nếu database hỏng và đây là lab mới (chưa có dashboard quan trọng):

```bash
sudo mv /var/lib/grafana/grafana.db /var/lib/grafana/grafana.db.corrupt
sudo systemctl start grafana-server
```

Sau đó import lại dashboard (mục 7.4). Không hạ cấp Grafana mà giữ database của bản mới hơn; Grafana không hỗ trợ migration ngược.

### 9.8. Prometheus target `opennebula-vms` DOWN

Kiểm tra theo thứ tự:

```bash
# 1. VM có chạy và có IP?
sudo -iu oneadmin onevm list
sudo -iu oneadmin onevm show <VM_ID> | grep -i ip

# 2. node_exporter trong VM
sudo -iu oneadmin ssh -i /var/lib/one/.ssh/id_rsa ubuntu@<VM_IP> \
  'systemctl status prometheus-node-exporter --no-pager; curl -s localhost:9100/metrics | head'

# 3. Từ front-end
curl -s -o /dev/null -w '%{http_code}\n' http://<VM_IP>:9100/metrics

# 4. Discovery và Prometheus
cat /etc/prometheus/targets/vms.json
sudo journalctl -u one-discover-targets -n 30 --no-pager
curl -s http://127.0.0.1:9090/api/v1/targets | jq '.data.activeTargets[] | select(.labels.job=="opennebula-vms")'
```

Thường gặp:

- VM mới tạo, cloud-init còn cài package: chờ 1–3 phút.
- VM không có IP vì AR hết hoặc host lỗi.
- `vms.json` có IP cũ sau khi VM tạo lại: chờ timer 10 giây hoặc chạy tay discovery.
- Prometheus chưa restart sau khi đổi config: `sudo systemctl restart prometheus`.

### 9.9. Autoscaler không scale out/in

Kiểm tra log:

```bash
sudo journalctl -u one-autoscaler -n 40 --no-pager
```

Các nguyên nhân thường gặp:

| Log / hiện tượng | Nguyên nhân | Xử lý |
|---|---|---|
| `max_cpu=None` | Prometheus không trả series CPU | Sửa target trước (9.8) |
| `high=2` rồi về 0 | CPU dao động, chưa đủ 3 lần liên tiếp | Giữ tải lâu hơn hoặc giảm `CONSEC` |
| `vms=2` | Đã đạt `MAX_VMS` | Bình thường; đợi scale in |
| `error: ... onevm` | Thiếu `ONE_AUTH` hoặc quyền | Chạy `sudo -u oneadmin env HOME=/var/lib/one ONE_AUTH=/var/lib/one/.one/one_auth onevm list` |
| `error: ... template` | Sai `TEMPLATE_ID` | Sửa `Environment=TEMPLATE_ID` |
| Scale out nhưng VM `fail` | Thiếu RAM/datastore | Xem `/var/log/one/<VM_ID>.log`, `onehost show 0` |

Kiểm tra thủ công quyền gọi API:

```bash
sudo -u oneadmin env HOME=/var/lib/one ONE_AUTH=/var/lib/one/.one/one_auth \
  onetemplate list
sudo -u oneadmin env HOME=/var/lib/one ONE_AUTH=/var/lib/one/.one/one_auth \
  onevm list --csv | head
```

Autoscaler dùng `max_cpu` cho scale out và `avg_cpu` cho scale in. Nếu một VM mới đang cài cloud-init, CPU của nó cao có thể làm `low_count` reset; chờ thêm 1–2 chu kỳ.

### 9.10. Sunstone 502 / không đăng nhập được

```bash
sudo systemctl status opennebula opennebula-sunstone opennebula-fireedge --no-pager
ss -lntp | grep -E ':(80|2616|2633|9869)'
curl -I http://127.0.0.1/
curl -I http://127.0.0.1:2616/
```

Xử lý:

```bash
sudo systemctl restart opennebula opennebula-sunstone opennebula-fireedge
```

Nếu cổng 80 bị service khác chiếm (ví dụ nginx cài ngoài ý muốn), stop service đó. Nếu quên mật khẩu:

```bash
sudo -iu oneadmin oneuser passwd 0 '<NEW_PASSWORD>'
```

FireEdge ở cổng 2616 có thể dùng như đường dự phòng nếu Sunstone 80 lỗi.

### 9.11. VM ở trạng thái pending, không có IP

```bash
sudo -iu oneadmin onehost list
sudo -iu oneadmin onehost show 0
sudo -iu oneadmin onevm show <VM_ID>
sudo tail -n 80 /var/log/one/<VM_ID>.log
df -h /var/lib/one
```

Nguyên nhân thường gặp:

- Host `OFF`/`ERR`: restart OpenNebula, chờ host `ON`.
- Hết dung lượng datastore: xóa image/VM không dùng, kiểm tra `df`.
- Hết IP trong AR: `onevnet show 0`, tăng dải hoặc xóa VM cũ.
- Lỗi prolog: log VM ghi rõ, thường do image hoặc quyền `/var/lib/one/datastores`.

Không chạy quá 2 VM web trên front-end 4 GB.

### 9.12. JMeter không kết nối được `127.0.0.1:18080`

- Kiểm tra tunnel còn sống; nếu PowerShell đã đóng, mở lại.
- Kiểm tra `<VM_IP>` đúng: VM tạo lại có thể nhận IP khác.
- Từ front-end: `curl -I http://<VM_IP>/` phải 200.
- Kiểm tra nginx trong VM: `systemctl status nginx`.
- Cổng 18080 bận:

  ```powershell
  Get-NetTCPConnection -LocalPort 18080 -ErrorAction SilentlyContinue
  ```

  Dùng cổng khác, ví dụ `18081`, và sửa `HTTPSampler.port` trong JMX hoặc mở JMeter GUI sửa.

### 9.13. `oneimage create` chậm hoặc treo ở `lock`

Image Ubuntu 3,5 GB cần copy vào datastore; trên ổ HDD/SSD chậm có thể mất vài phút. Không Ctrl+C giữa lúc copy.

```bash
sudo -iu oneadmin oneimage list
sudo -iu oneadmin oneimage show <IMAGE_ID>
```

Nếu treo quá 15 phút, kiểm tra `df -h /var/lib/one`, log `oned.log`, và dung lượng file nguồn.

## 10. Checklist hoàn tất

- [ ] Hyper-V VM `CloudLab` 4 vCPU / 4 GB, `ExposeVirtualizationExtensions = True`.
- [ ] Ubuntu 24.04 cài xong, SSH key hoạt động, sudo không mật khẩu.
- [ ] `/dev/kvm` tồn tại, `kvm-ok` báo dùng được KVM.
- [ ] Root LVM đã mở rộng, APT dùng mirror hoạt động.
- [ ] OpenNebula 6.10 chạy, host ID 0 `ON`, Sunstone và API trả lời.
- [ ] vnet `172.16.100.0/24`, DNS `8.8.8.8`, VM con ra Internet được.
- [ ] Image Ubuntu `rdy`, template `ubuntu-web`, VM base `ubuntu-web-2` chạy.
- [ ] VM base có nginx và node_exporter do cloud-init cài, không thao tác tay.
- [ ] `vms.json` có target, Prometheus `up{job="opennebula-vms"} = 1`.
- [ ] Grafana có datasource `prometheus` và dashboard UID `cloudlab`.
- [ ] Timer discovery chạy 10 giây/lần; autoscaler `active` với 80/20, min 1, max 2.
- [ ] JMeter qua tunnel `18080` chạy được, scale out/in quan sát được.
- [ ] Không có mật khẩu thật trong repo/tài liệu.

## Tài liệu tham khảo

- OpenNebula 6.10 documentation: <https://docs.opennebula.io/6.10/>
- miniONE: <https://github.com/OpenNebula/minione>
- Prometheus file-based service discovery: <https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config>
- Grafana provisioning: <https://grafana.com/docs/grafana/latest/administration/provisioning/>
- Apache JMeter user manual: <https://jmeter.apache.org/usermanual/>
- Ubuntu Server documentation: <https://ubuntu.com/server/docs>
- Hyper-V nested virtualization: <https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/nested-virtualization>
