# App

Đây là web tier tối giản dùng để demo. Template `ubuntu-web` cài nginx và
`prometheus-node-exporter`; trang mặc định của nginx là đủ để JMeter tạo tải.

Nếu muốn dùng trang tùy chỉnh, sau khi VM chạy:

```bash
scp -i <ssh-key> app/index.html ubuntu@<vm-ip>:/tmp/index.html
ssh -i <ssh-key> ubuntu@<vm-ip> "sudo cp /tmp/index.html /var/www/html/index.html"
```

Không cần app này để đáp ứng yêu cầu môn học; phần "chương trình" chính là
autoscaler và discovery trong các thư mục tương ứng.
