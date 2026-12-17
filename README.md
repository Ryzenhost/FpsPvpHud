# GodPanel

Panel quản lý game server (nền Pterodactyl 2.0, MIT) đã đổi tên và giao diện thành GodPanel.

## Cài đặt (Debian/Ubuntu, root)
    git clone https://github.com/Ryzenhost/FpsPvpHud
    unzip godpanel.zip && cd godpanel
    bash install.sh

Menu: 1 Install | 2 Update | 3 Cloudflare Tunnel | 4 Uninstall | 0 Exit

- Update: thay thư mục `panel/` bằng source mới rồi chọn 2 (giữ .env, storage, database; tự backup DB).
- Tunnel: trên Cloudflare tạo tunnel, chọn Debian, copy lệnh dưới cùng, dán vào mục 3. Public Hostname trỏ tới `http://localhost:<port>`.

Giấy phép gốc MIT được giữ nguyên trong `panel/LICENSE.md`.

## Cài plugin (extension) từ GitHub / link

Admin → Extensions → Install → tab **GitHub / link**, dán link rồi bấm Install:

- `https://github.com/owner/repo` (nhánh mặc định), `.../tree/<nhánh>`, `.../releases/tag/<tag>`
- link file release hoặc link trực tiếp `.zip` / `.pteroext`

Repo phải có sẵn `extension.json` và thư mục `dist/` đã build (nếu chưa build thì cài sẽ báo thiếu file build).
Mặc định chỉ tải từ GitHub. Muốn cho thêm host khác, đặt trong `.env`: `EXTENSIONS_LINK_HOSTS=host1.com,host2.com`.
Tắt tính năng này: `EXTENSIONS_LINK_INSTALLS_ENABLED=false`. Dòng lệnh: `php artisan p:extension:install <link>`.

## Node local + Wings

Khi chạy `bash install.sh` → 1, script hỏi có tạo sẵn node local không (mặc định Có): tự cài Docker + Wings, tạo Location `local`
và Node `Local`, thêm sẵn port 25565-25575, chạy Wings dưới systemd. Làm sau bằng menu **5**.
Cần VPS KVM chạy được Docker. Nếu panel chạy qua domain HTTPS, nhập domain cho node (vd node1.domain.com) rồi thêm Public Hostname
đó trong Cloudflare Tunnel trỏ tới `http://localhost:8081`.

## Đăng ký / đăng nhập

Trang đăng nhập có link **Create an account** (`/auth/register`). Người đăng ký nhận tài khoản user thường, đăng nhập luôn,
chưa có server nào: admin phải cấp server cho họ (Admin → Servers → Create, chọn user đó làm Owner).
Tắt đăng ký: đặt `REGISTRATION_ENABLED=false` trong `.env` rồi `php artisan config:clear`.

## Import theme

Admin → Themes → nút **Import theme**: chọn file `.blueprint` (lấy `dashboard.css` làm theme dark), hoặc gói theme `.pteroext`/`.zip`,
hoặc tab GitHub / link. Theme được bật sẵn sau khi import, bấm **Activate** ở trang Themes để dùng.
