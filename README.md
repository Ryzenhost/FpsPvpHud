# GodPanel

Panel quản lý game server (nền Pterodactyl 2.0, MIT) đã đổi tên và giao diện thành GodPanel.

## Cài đặt (Debian/Ubuntu, root)

    unzip godpanel.zip && cd godpanel
    bash install.sh

Menu: 1 Install | 2 Update | 3 Cloudflare Tunnel | 4 Uninstall | 0 Exit

- Update: thay thư mục `panel/` bằng source mới rồi chọn 2 (giữ .env, storage, database; tự backup DB).
- Tunnel: trên Cloudflare tạo tunnel, chọn Debian, copy lệnh dưới cùng, dán vào mục 3. Public Hostname trỏ tới `http://localhost:<port>`.

Giấy phép gốc MIT được giữ nguyên trong `panel/LICENSE.md`.
