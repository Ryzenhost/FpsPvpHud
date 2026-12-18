#!/usr/bin/env bash
# GodPanel installer - Debian / Ubuntu (chạy bằng root)
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="/var/www/godpanel"
CONF_DIR="/etc/godpanel"
CONF="$CONF_DIR/install.conf"
export DEBIAN_FRONTEND=noninteractive

R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; B=$'\e[1m'; N=$'\e[0m'
info(){ echo "${C}[*]${N} $*"; }
ok(){ echo "${G}[+]${N} $*"; }
warn(){ echo "${Y}[!]${N} $*"; }
err(){ echo "${R}[x]${N} $*"; }
die(){ err "$*"; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Hãy chạy bằng root:  sudo bash install.sh"
command -v apt-get >/dev/null || die "Chỉ hỗ trợ Debian/Ubuntu (cần apt)."

has_systemd(){ [ -d /run/systemd/system ]; }
svc(){ # svc <action> <name>
  if has_systemd; then systemctl "$1" "$2" >/dev/null 2>&1
  else service "$2" "$1" >/dev/null 2>&1 || true; fi
}
svc_enable(){ if has_systemd; then systemctl enable --now "$1" >/dev/null 2>&1; else service "$1" start >/dev/null 2>&1 || true; fi; }
rand(){ tr -dc 'A-Za-z0-9' </dev/urandom | head -c "${1:-24}"; }
load_conf(){ [ -f "$CONF" ] && . "$CONF"; }
save_conf(){ mkdir -p "$CONF_DIR"; chmod 700 "$CONF_DIR"; cat >"$CONF" <<EOF
PORT="$PORT"
DB_NAME="$DB_NAME"
DB_USER="$DB_USER"
DB_PASS="$DB_PASS"
PHPV="$PHPV"
WPORT="${WPORT:-}"
NODE_ID="${NODE_ID:-}"
EOF
chmod 600 "$CONF"; }
setenv(){ # setenv KEY VALUE
  local k="$1" v="$2"
  if grep -q "^$k=" "$APP_DIR/.env"; then
    sed -i "s|^$k=.*|$k=$(printf '%s' "$v" | sed 's/[&|\\]/\\&/g')|" "$APP_DIR/.env"
  else echo "$k=$v" >>"$APP_DIR/.env"; fi
}
art(){ (cd "$APP_DIR" && sudo -u www-data php artisan "$@"); }
pause(){ echo; read -rp "Nhấn Enter để quay lại menu..." _; }

banner(){
  clear
  echo "${B}${C}"
  echo "   ____           _ ____                  _ "
  echo "  / ___| ___   __| |  _ \ __ _ _ __   ___| |"
  echo " | |  _ / _ \ / _\` | |_) / _\` | '_ \ / _ \ |"
  echo " | |_| | (_) | (_| |  __/ (_| | | | |  __/ |"
  echo "  \____|\___/ \__,_|_|   \__,_|_| |_|\___|_|"
  echo "${N}"
}

ensure_swap(){
  local mem; mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  if [ "$mem" -lt 2500 ] && [ "$(swapon --show | wc -l)" -eq 0 ]; then
    info "RAM thấp (${mem}MB) - tạo swap 2GB để build giao diện..."
    if fallocate -l 2G /swapfile 2>/dev/null && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile 2>/dev/null; then
      ok "Đã bật swap."
    else warn "Không tạo được swap (container?). Nếu build bị kill thì cần thêm RAM."; rm -f /swapfile; fi
  fi
}

install_php(){
  apt-get update -y >/dev/null
  apt-get install -y curl ca-certificates gnupg lsb-release apt-transport-https software-properties-common unzip git rsync cron sudo >/dev/null 2>&1
  if ! apt-cache policy php8.3-cli 2>/dev/null | grep -q 'Candidate: [0-9]'; then
    info "Thêm repo PHP 8.3..."
    . /etc/os-release
    if [ "$ID" = "ubuntu" ]; then
      add-apt-repository -y ppa:ondrej/php >/dev/null 2>&1
    else
      curl -fsSLo /tmp/sury.deb https://packages.sury.org/debsuryorg-archive-keyring.deb && dpkg -i /tmp/sury.deb >/dev/null
      echo "deb [signed-by=/usr/share/keyrings/debsuryorg-archive-keyring.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" >/etc/apt/sources.list.d/php.list
    fi
    apt-get update -y >/dev/null
  fi
  PHPV="8.3"
  apt-get install -y php$PHPV-{cli,fpm,mysql,mbstring,xml,curl,zip,intl,bcmath,gd,redis} >/dev/null || die "Cài PHP $PHPV thất bại."
}

install_node(){
  local v; v=$(node -v 2>/dev/null | sed 's/v\([0-9]*\).*/\1/')
  if [ -z "$v" ] || [ "$v" -lt 22 ]; then
    info "Cài Node.js 22..."
    curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null 2>&1
    apt-get install -y nodejs >/dev/null || die "Cài Node.js thất bại."
  fi
}

install_composer(){
  command -v composer >/dev/null && return
  info "Cài Composer..."
  curl -fsSL https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer >/dev/null || die "Cài Composer thất bại."
}

write_nginx(){
  rm -f /etc/nginx/sites-enabled/default
  cat >/etc/nginx/sites-available/godpanel.conf <<EOF
server {
    listen $PORT;
    listen [::]:$PORT;
    server_name _;
    root $APP_DIR/public;
    index index.php;
    charset utf-8;
    client_max_body_size 100m;

    location / { try_files \$uri \$uri/ /index.php?\$query_string; }

    location ^~ /assets/ {
        gzip on; gzip_types text/css text/javascript application/javascript application/json image/svg+xml;
        location ~ /\. { deny all; }
        location ^~ /assets/extensions/ {
            add_header Content-Security-Policy "sandbox" always;
            add_header X-Content-Type-Options nosniff always;
            try_files \$uri =404;
        }
        try_files \$uri =404;
    }

    location ~ \.php\$ {
        fastcgi_split_path_info ^(.+\.php)(/.+)\$;
        fastcgi_pass unix:/run/php/php$PHPV-fpm.sock;
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_read_timeout 300;
    }
    location ~ /\.ht { deny all; }
}
EOF
  ln -sf /etc/nginx/sites-available/godpanel.conf /etc/nginx/sites-enabled/godpanel.conf
  nginx -t >/dev/null 2>&1 || { nginx -t; die "Cấu hình nginx lỗi."; }
  svc_enable nginx; svc reload nginx || svc restart nginx
}

setup_workers(){
  echo "* * * * * www-data php $APP_DIR/artisan schedule:run >> /dev/null 2>&1" >/etc/cron.d/godpanel
  chmod 644 /etc/cron.d/godpanel; svc_enable cron
  if has_systemd; then
    cat >/etc/systemd/system/godpanel-queue.service <<EOF
[Unit]
Description=GodPanel Queue Worker
After=redis-server.service

[Service]
User=www-data
Group=www-data
Restart=always
ExecStart=/usr/bin/php $APP_DIR/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3
StartLimitInterval=180
StartLimitBurst=30
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload; systemctl enable --now godpanel-queue >/dev/null 2>&1
  else
    warn "Không có systemd: chạy queue worker bằng nohup."
    pkill -f "godpanel.*queue:work" 2>/dev/null
    nohup sudo -u www-data php "$APP_DIR/artisan" queue:work --queue=high,standard,low --sleep=3 --tries=3 >/var/log/godpanel-queue.log 2>&1 &
  fi
}

build_assets(){
  info "Build giao diện (npm ci + build) - có thể mất vài phút..."
  ensure_swap
  (cd "$APP_DIR" && npm ci --no-audit --no-fund && NODE_OPTIONS=--max-old-space-size=2048 npm run build:force) || die "Build giao diện thất bại."
}

fix_perms(){
  mkdir -p "$APP_DIR"/{bootstrap/cache,storage/app/private,storage/framework/{cache/data,sessions,views},storage/logs,var,extensions,public/assets/extensions}
  chown -R www-data:www-data "$APP_DIR"
  chmod -R u=rwX,g=rwX,o=rX "$APP_DIR"
}

# Ghi APP_URL vào allowed_origins của Wings để console/websocket chạy được.
set_wings_origin(){
  [ -f /etc/pterodactyl/config.yml ] || return 0
  local url; url=$(grep '^APP_URL=' "$APP_DIR/.env" 2>/dev/null | head -1 | cut -d= -f2- | sed 's#/*$##')
  [ -n "$url" ] || return 0
  sed -i "s#^allowed_origins:.*#allowed_origins: ['$url']#" /etc/pterodactyl/config.yml
}

# ---------------------------------------------------------------- LOCAL NODE (WINGS)
# Tạo sẵn Location + Node "Local" trong panel, cài Docker + Wings và chạy luôn trên máy này.
setup_local_node(){
  local NODE_FQDN_IN="${1:-}" ip arch wport mem disk loc_id node_id
  [ -d "$APP_DIR" ] || { err "Chưa cài panel (mục 1)."; return 1; }
  load_conf
  PHPV=${PHPV:-8.3}

  info "Cài Docker..."
  if ! command -v docker >/dev/null; then
    curl -fsSL https://get.docker.com | sh >/dev/null 2>&1 || { err "Cài Docker thất bại."; return 1; }
  fi
  svc_enable docker
  sleep 3
  if ! docker info >/dev/null 2>&1; then
    err "Docker không chạy được trên máy này (có thể là container/Termux, cần VPS KVM). Bỏ qua phần Wings."
    return 1
  fi

  wport=8081; [ "$wport" = "$PORT" ] && wport=8082
  ip=$(curl -fsS -m 5 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')
  mem=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  disk=$(df -m --output=avail /var/lib 2>/dev/null | tail -1 | tr -d ' ')
  disk=$(( ${disk:-20000} * 8 / 10 ))

  info "Tạo Location và Node trong panel..."
  loc_id=$(mysql -N -u root -e "SELECT id FROM \`$DB_NAME\`.locations WHERE short='local' LIMIT 1" 2>/dev/null)
  if [ -z "$loc_id" ]; then
    art p:location:make --short=local --long="Local" >/dev/null 2>&1
    loc_id=$(mysql -N -u root -e "SELECT id FROM \`$DB_NAME\`.locations WHERE short='local' LIMIT 1" 2>/dev/null)
  fi
  [ -n "$loc_id" ] || { err "Không tạo được Location."; return 1; }

  node_id=$(mysql -N -u root -e "SELECT id FROM \`$DB_NAME\`.nodes WHERE name='Local' LIMIT 1" 2>/dev/null)
  if [ -z "$node_id" ]; then
    local scheme fqdn proxy dport
    if [ -n "$NODE_FQDN_IN" ]; then scheme=https; fqdn="$NODE_FQDN_IN"; proxy=1; dport=443
    else scheme=http; fqdn="$ip"; proxy=0; dport=$wport; fi
    art p:node:make --name=Local --description="Node chạy cùng máy với panel" --locationId="$loc_id" \
      --fqdn="$fqdn" --public=1 --scheme="$scheme" --proxy="$proxy" --maintenance=0 \
      --maxMemory="$mem" --overallocateMemory=0 --maxDisk="$disk" --overallocateDisk=0 \
      --uploadSize=100 --daemonListeningPort="$dport" --daemonSFTPPort=2022 --daemonBase=/var/lib/pterodactyl/volumes \
      || { err "Tạo node thất bại."; return 1; }
    node_id=$(mysql -N -u root -e "SELECT id FROM \`$DB_NAME\`.nodes WHERE name='Local' LIMIT 1" 2>/dev/null)
  fi
  [ -n "$node_id" ] || { err "Không lấy được ID của node."; return 1; }

  info "Thêm sẵn port 25565-25575 cho Minecraft..."
  local p
  for p in $(seq 25565 25575); do
    mysql -u root -e "INSERT INTO \`$DB_NAME\`.allocations (node_id, ip, port, created_at, updated_at) SELECT $node_id, '0.0.0.0', $p, NOW(), NOW() FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM \`$DB_NAME\`.allocations WHERE node_id=$node_id AND ip='0.0.0.0' AND port=$p)" 2>/dev/null \
      || { warn "Không thêm được allocation tự động - hãy thêm trong panel (Node → Allocation)."; break; }
  done

  info "Cài Wings..."
  arch=$([ "$(uname -m)" = "x86_64" ] && echo amd64 || echo arm64)
  mkdir -p /etc/pterodactyl /var/lib/pterodactyl/volumes
  curl -fsSL -o /usr/local/bin/wings "https://github.com/pterodactyl/wings/releases/latest/download/wings_linux_$arch" || { err "Tải Wings thất bại."; return 1; }
  chmod +x /usr/local/bin/wings

  art p:node:configuration "$node_id" >/etc/pterodactyl/config.yml
  sed -i "s/^  port: .*/  port: $wport/" /etc/pterodactyl/config.yml
  sed -i '/ssl:/,/key:/ s/enabled: true/enabled: false/' /etc/pterodactyl/config.yml
  sed -i "s#^remote:.*#remote: \"http://127.0.0.1:$PORT\"#" /etc/pterodactyl/config.yml
  # Wings chỉ nhận websocket từ địa chỉ panel trong remote hoặc allowed_origins; remote là localhost
  # nên phải khai báo địa chỉ trình duyệt dùng để vào panel (APP_URL).
  set_wings_origin
  sed -i 's/^ignore_panel_config_updates:.*/ignore_panel_config_updates: true/' /etc/pterodactyl/config.yml
  chmod 600 /etc/pterodactyl/config.yml

  if has_systemd; then
    cat >/etc/systemd/system/wings.service <<EOF
[Unit]
Description=Wings
After=docker.service
Requires=docker.service

[Service]
User=root
WorkingDirectory=/etc/pterodactyl
ExecStart=/usr/local/bin/wings
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload; systemctl enable wings >/dev/null 2>&1; systemctl restart wings
  else
    warn "Không có systemd: chạy Wings bằng nohup."
    pkill -x wings 2>/dev/null
    (cd /etc/pterodactyl && nohup /usr/local/bin/wings >/var/log/wings.log 2>&1 &)
  fi

  WPORT="$wport"; NODE_ID="$node_id"; save_conf
  sleep 6
  local code; code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "http://127.0.0.1:$wport/" 2>/dev/null)
  if [ -n "$code" ] && [ "$code" != "000" ]; then ok "Wings đang chạy (port $wport). Node 'Local' sẽ hiện Online trong panel sau vài giây."
  else warn "Wings chưa trả lời. Xem log: journalctl -u wings -n 30 --no-pager"; fi
  echo "   Node Local: id $node_id, API port $wport, SFTP 2022, port game 25565-25575."
  if [ -n "$NODE_FQDN_IN" ]; then
    echo "   Cloudflare Tunnel: thêm Public Hostname ${B}$NODE_FQDN_IN${N} -> http://localhost:$wport (mục 3 để cài tunnel)."
  else
    echo "   Panel chạy HTTPS (qua domain) thì sửa FQDN của node thành domain + SSL + Behind Proxy, daemon port 443."
  fi
  return 0
}

do_node(){
  banner
  load_conf
  [ -d "$APP_DIR" ] || { err "Chưa cài panel (mục 1)."; pause; return; }
  echo "${B}== Cài Wings (node local) ==${N}"
  local d; read -rp "Domain của node (vd node1.domain.com, Enter = dùng IP máy, không SSL): " d
  setup_local_node "$d"
  pause
}

# Tạo .env (dùng .env.example nếu có) và đặt APP_KEY trước khi composer chạy artisan.
prepare_env(){
  if [ ! -f .env ]; then
    if [ -f .env.example ]; then
      cp .env.example .env
    else
      warn "Không thấy .env.example - tạo .env mặc định."
      cat >.env <<'ENVEOF'
APP_NAME=GodPanel
APP_ENV=production
APP_DEBUG=false
APP_KEY=
APP_THEME=pterodactyl
APP_TIMEZONE=UTC
APP_URL=http://panel.example.com
APP_LOCALE=en
APP_ENVIRONMENT_ONLY=true

LOG_CHANNEL=daily
LOG_DEPRECATIONS_CHANNEL=null
LOG_LEVEL=debug

DB_CONNECTION=mysql
DB_HOST=127.0.0.1
DB_PORT=3306
DB_DATABASE=panel
DB_USERNAME=pterodactyl
DB_PASSWORD=

REDIS_HOST=127.0.0.1
REDIS_PASSWORD=null
REDIS_PORT=6379

CACHE_DRIVER=file
QUEUE_CONNECTION=redis
SESSION_DRIVER=file

HASHIDS_SALT=
HASHIDS_LENGTH=8

MAIL_MAILER=smtp
MAIL_HOST=smtp.example.com
MAIL_PORT=25
MAIL_USERNAME=
MAIL_PASSWORD=
MAIL_ENCRYPTION=tls
MAIL_FROM_ADDRESS=no-reply@example.com
MAIL_FROM_NAME="GodPanel"
ENVEOF
    fi
  fi
  grep -q '^APP_KEY=base64:' .env || setenv APP_KEY "base64:$(head -c32 /dev/urandom | base64)"
}

# ---------------------------------------------------------------- ANTI-DDOS (nftables)
# Cài script root godpanel-antiddos: nó đọc cài đặt trong Admin → Anti-DDoS và nạp luật nftables.
install_antiddos(){
  [ -f "$SCRIPT_DIR/antiddos/godpanel-antiddos" ] || { err "Thiếu thư mục antiddos/ cạnh install.sh"; return 1; }
  apt-get update -y >/dev/null 2>&1
  apt-get install -y nftables python3 >/dev/null 2>&1 || { err "Cài nftables/python3 thất bại."; return 1; }
  install -m 755 "$SCRIPT_DIR/antiddos/godpanel-antiddos" /usr/local/sbin/godpanel-antiddos
  mkdir -p /var/lib/godpanel && chmod 755 /var/lib/godpanel
  if has_systemd; then
    local f
    for f in godpanel-antiddos.service godpanel-antiddos.path godpanel-antiddos-status.service godpanel-antiddos-status.timer; do
      install -m 644 "$SCRIPT_DIR/antiddos/$f" "/etc/systemd/system/$f"
    done
    systemctl daemon-reload
    systemctl enable godpanel-antiddos.service >/dev/null 2>&1
    systemctl enable --now godpanel-antiddos.path godpanel-antiddos-status.timer >/dev/null 2>&1
    systemctl restart godpanel-antiddos.service
  else
    warn "Không có systemd: chỉ nạp luật một lần, không tự áp dụng khi đổi cài đặt."
    /usr/local/sbin/godpanel-antiddos apply
  fi
  sleep 1
  /usr/local/sbin/godpanel-antiddos status
  if nft list table inet godpanel_antiddos >/dev/null 2>&1; then
    ok "Anti-DDoS đang chạy. Chỉnh trong panel: Admin → Anti-DDoS."
  else
    warn "Chưa nạp được luật (kernel/container có thể không hỗ trợ nftables). Xem: /usr/local/sbin/godpanel-antiddos apply"
  fi
  return 0
}

do_antiddos(){
  banner
  echo "${B}== Anti-DDoS (nftables) ==${N}"
  install_antiddos
  pause
}

# ---------------------------------------------------------------- 1. INSTALL
do_install(){
  banner
  if [ -f "$CONF" ] && [ -d "$APP_DIR" ]; then
    warn "GodPanel đã được cài. Dùng mục 2 để update hoặc 4 để gỡ."; pause; return
  fi
  [ -f "$SCRIPT_DIR/panel/artisan" ] || { err "Không thấy thư mục panel/ cạnh install.sh"; pause; return; }

  echo "${B}== Cài đặt GodPanel ==${N}"
  local APP_URL_IN ADMIN_EMAIL ADMIN_USER ADMIN_PASS ADMIN_PASS2
  read -rp "Port chạy web (dùng để trỏ domain/tunnel) [8080]: " PORT; PORT=${PORT:-8080}
  [[ "$PORT" =~ ^[0-9]+$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || { err "Port không hợp lệ."; pause; return; }
  if ss -ltn 2>/dev/null | awk '{print $4}' | grep -qE "[:.]$PORT$"; then warn "Port $PORT đang được dùng - nginx có thể không chạy được."; fi
  read -rp "Email admin: " ADMIN_EMAIL
  [[ "$ADMIN_EMAIL" == *@*.* ]] || { err "Email không hợp lệ."; pause; return; }
  read -rp "Username admin [admin]: " ADMIN_USER; ADMIN_USER=${ADMIN_USER:-admin}
  while :; do
    read -rsp "Password admin (>= 8 ký tự): " ADMIN_PASS; echo
    read -rsp "Nhập lại password: " ADMIN_PASS2; echo
    [ "${#ADMIN_PASS}" -ge 8 ] && [ "$ADMIN_PASS" = "$ADMIN_PASS2" ] && break
    err "Password quá ngắn hoặc không khớp, nhập lại."
  done
  read -rp "Domain/URL của panel (vd https://panel.domain.com, Enter = http://IP:$PORT): " APP_URL_IN
  if [ -z "$APP_URL_IN" ]; then
    local ip; ip=$(curl -fsS -m 5 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')
    APP_URL_IN="http://${ip}:${PORT}"
  fi

  local WANT_NODE NODE_FQDN
  read -rp "Tạo sẵn node local + cài Wings trên máy này? (Y/n): " WANT_NODE
  if [[ ! "$WANT_NODE" =~ ^[Nn]$ ]]; then
    read -rp "Domain của node (vd node1.domain.com, Enter = dùng IP máy, không SSL): " NODE_FQDN
  fi

  local WANT_DDOS
  read -rp "Bật Anti-DDoS (tường lửa nftables, chỉnh trong Admin)? (Y/n): " WANT_DDOS

  info "Cài gói hệ thống..."
  apt-get update -y >/dev/null
  apt-get install -y mariadb-server redis-server nginx >/dev/null || die "Cài mariadb/redis/nginx thất bại."
  install_php; install_node; install_composer
  svc_enable mariadb; svc_enable redis-server; svc_enable "php$PHPV-fpm"

  info "Tạo database..."
  DB_NAME="godpanel"; DB_USER="godpanel"; DB_PASS="$(rand 24)"
  mysql -u root <<EOF || die "Tạo database thất bại (mariadb chưa chạy?)."
CREATE DATABASE IF NOT EXISTS \`$DB_NAME\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '$DB_USER'@'127.0.0.1' IDENTIFIED BY '$DB_PASS';
ALTER USER '$DB_USER'@'127.0.0.1' IDENTIFIED BY '$DB_PASS';
GRANT ALL PRIVILEGES ON \`$DB_NAME\`.* TO '$DB_USER'@'127.0.0.1';
FLUSH PRIVILEGES;
EOF

  info "Copy source sang $APP_DIR ..."
  mkdir -p "$APP_DIR"
  rsync -a "$SCRIPT_DIR/panel/" "$APP_DIR/"
  cd "$APP_DIR" || die "Không vào được $APP_DIR"
  prepare_env
  fix_perms

  info "Cài thư viện PHP (composer)..."
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction || die "composer install thất bại."

  setenv APP_NAME GodPanel
  setenv APP_ENV production
  setenv APP_DEBUG false
  setenv APP_URL "$APP_URL_IN"
  setenv DB_HOST 127.0.0.1
  setenv DB_PORT 3306
  setenv DB_DATABASE "$DB_NAME"
  setenv DB_USERNAME "$DB_USER"
  setenv DB_PASSWORD "$DB_PASS"
  setenv HASHIDS_SALT "$(rand 20)"
  setenv MAIL_FROM_ADDRESS "$ADMIN_EMAIL"
  setenv QUEUE_CONNECTION redis
  setenv CACHE_DRIVER file
  setenv SESSION_DRIVER file
  case "$APP_URL_IN" in https://*) setenv TRUSTED_PROXIES '*';; esac
  fix_perms

  info "Migrate database..."
  art migrate --seed --force || die "Migrate thất bại."

  build_assets
  fix_perms

  info "Tạo tài khoản admin..."
  art p:user:make --email="$ADMIN_EMAIL" --username="$ADMIN_USER" --name-first=God --name-last=Admin --password="$ADMIN_PASS" --admin=1 || warn "Tạo admin lỗi - thử lại bằng: cd $APP_DIR && php artisan p:user:make"

  art optimize:clear >/dev/null 2>&1
  write_nginx
  setup_workers
  save_conf

  if [[ ! "$WANT_NODE" =~ ^[Nn]$ ]]; then
    setup_local_node "$NODE_FQDN" || warn "Chưa cài được node local - thử lại bằng mục 5 trong menu."
  fi

  if [[ ! "$WANT_DDOS" =~ ^[Nn]$ ]]; then
    install_antiddos || warn "Chưa cài được Anti-DDoS - thử lại bằng mục 6 trong menu."
  fi

  echo
  ok "Cài xong GodPanel!"
  echo "   URL      : ${B}$APP_URL_IN${N}  (nginx lắng nghe port $PORT)"
  echo "   Email    : $ADMIN_EMAIL"
  echo "   Username : $ADMIN_USER"
  echo "   Dùng mục 3 nếu muốn đưa panel lên domain bằng Cloudflare Tunnel."
  pause
}

# ---------------------------------------------------------------- 2. UPDATE
do_update(){
  banner
  load_conf
  [ -d "$APP_DIR" ] || { err "Chưa cài GodPanel (mục 1)."; pause; return; }
  echo "${B}== Update GodPanel ==${N}"
  local src; read -rp "Thư mục source mới [$SCRIPT_DIR/panel]: " src; src=${src:-$SCRIPT_DIR/panel}
  [ -f "$src/artisan" ] || { err "$src không phải source panel."; pause; return; }
  read -rp "Update từ $src? Dữ liệu và .env được giữ nguyên. (y/N): " a
  [[ "$a" =~ ^[Yy]$ ]] || return
  PHPV=${PHPV:-8.3}
  cd "$APP_DIR" && art down >/dev/null 2>&1
  info "Sao lưu database..."
  mkdir -p /var/backups/godpanel
  mysqldump -u root "$DB_NAME" 2>/dev/null | gzip >"/var/backups/godpanel/db-$(date +%F-%H%M%S).sql.gz" && ok "Backup ở /var/backups/godpanel"
  info "Cập nhật source..."
  rsync -a --delete --exclude '/.env' --exclude '/storage/' --exclude '/node_modules/' --exclude '/vendor/' --exclude '/extensions/' --exclude '/bootstrap/cache/' "$src/" "$APP_DIR/"
  cd "$APP_DIR"
  fix_perms
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction || { err "composer lỗi"; art up; pause; return; }
  art migrate --force || warn "Migrate báo lỗi."
  build_assets
  fix_perms
  art optimize:clear >/dev/null 2>&1
  [ -x /usr/local/sbin/godpanel-antiddos ] && install_antiddos >/dev/null 2>&1
  svc restart "php$PHPV-fpm"
  if has_systemd; then systemctl restart godpanel-queue; else art queue:restart >/dev/null 2>&1; fi
  art up
  ok "Update xong."
  pause
}

# ---------------------------------------------------------------- 3. TUNNEL
do_tunnel(){
  banner
  load_conf
  echo "${B}== Cloudflare Tunnel ==${N}"
  echo "Trên Cloudflare Zero Trust: Networks > Tunnels > Create a tunnel > Cloudflared"
  echo "Chọn hệ điều hành ${B}Debian${N}, copy lệnh ở dưới cùng (cloudflared service install ...)."
  echo
  if ! command -v cloudflared >/dev/null; then
    info "Cài cloudflared..."
    mkdir -p /usr/share/keyrings
    curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg
    echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" >/etc/apt/sources.list.d/cloudflared.list
    apt-get update -y >/dev/null
    if ! apt-get install -y cloudflared >/dev/null 2>&1; then
      warn "Repo lỗi, tải trực tiếp bản .deb..."
      local arch; arch=$(dpkg --print-architecture)
      curl -fsSL -o /tmp/cloudflared.deb "https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-$arch.deb" && dpkg -i /tmp/cloudflared.deb >/dev/null || { err "Cài cloudflared thất bại."; pause; return; }
    fi
    ok "Đã cài cloudflared."
  fi
  echo "Dán token (hoặc cả lệnh 'sudo cloudflared service install <token>') rồi Enter:"
  read -r line
  local token; token=$(echo "$line" | awk '{print $NF}')
  [ "${#token}" -ge 40 ] || { err "Token không hợp lệ."; pause; return; }

  cloudflared service uninstall >/dev/null 2>&1
  if has_systemd; then
    cloudflared service install "$token" || { err "service install lỗi."; pause; return; }
    ok "Tunnel đã chạy dưới dạng service (tự khởi động cùng máy)."
  else
    warn "Không có systemd - chạy tunnel nền bằng nohup."
    pkill -f "cloudflared tunnel" 2>/dev/null
    nohup cloudflared tunnel --no-autoupdate run --token "$token" >/var/log/cloudflared.log 2>&1 &
    echo "$token" >"$CONF_DIR/tunnel.token" 2>/dev/null; chmod 600 "$CONF_DIR/tunnel.token" 2>/dev/null
  fi

  echo
  echo "Bước tiếp theo trên Cloudflare, tab ${B}Public Hostname${N}:"
  echo "   Domain  : panel.domain-cua-ban.com"
  echo "   Service : HTTP  ->  localhost:${PORT:-<port panel>}"
  echo
  if [ -d "$APP_DIR" ]; then
    read -rp "Nhập domain đã trỏ (vd panel.domain.com) để cập nhật APP_URL, Enter để bỏ qua: " dom
    if [ -n "$dom" ]; then
      dom=${dom#http://}; dom=${dom#https://}; dom=${dom%%/*}
      setenv APP_URL "https://$dom"; setenv TRUSTED_PROXIES '*'
      art optimize:clear >/dev/null 2>&1
      set_wings_origin && svc restart wings
      ok "APP_URL = https://$dom"
    fi
  fi
  pause
}

# ---------------------------------------------------------------- 4. UNINSTALL
do_uninstall(){
  banner
  load_conf
  echo "${R}${B}== Gỡ GodPanel ==${N}"
  [ -d "$APP_DIR" ] || [ -f "$CONF" ] || { warn "Không thấy GodPanel đã cài."; pause; return; }
  echo "Sẽ XÓA: source ($APP_DIR), database, nginx site, queue worker, cron."
  read -rp "Gõ 'yes' để xác nhận: " a
  [ "$a" = "yes" ] || { info "Đã hủy."; pause; return; }
  if [ -n "${DB_NAME:-}" ]; then
    mkdir -p /var/backups/godpanel
    mysqldump -u root "$DB_NAME" 2>/dev/null | gzip >"/var/backups/godpanel/db-final-$(date +%F-%H%M%S).sql.gz" && info "Đã backup DB cuối tại /var/backups/godpanel"
  fi
  if has_systemd; then
    systemctl disable --now godpanel-queue >/dev/null 2>&1; rm -f /etc/systemd/system/godpanel-queue.service; systemctl daemon-reload
  else pkill -f "godpanel.*queue:work" 2>/dev/null; pkill -f "$APP_DIR/artisan" 2>/dev/null; fi
  if [ -f /etc/systemd/system/wings.service ] || [ -f /etc/pterodactyl/config.yml ]; then
    read -rp "Gỡ luôn Wings (giữ nguyên dữ liệu server trong /var/lib/pterodactyl)? (y/N): " w
    if [[ "$w" =~ ^[Yy]$ ]]; then
      if has_systemd; then systemctl disable --now wings >/dev/null 2>&1; rm -f /etc/systemd/system/wings.service; systemctl daemon-reload; else pkill -x wings 2>/dev/null; fi
      rm -f /usr/local/bin/wings; rm -rf /etc/pterodactyl
      ok "Đã gỡ Wings."
    fi
  fi
  if [ -x /usr/local/sbin/godpanel-antiddos ]; then
    /usr/local/sbin/godpanel-antiddos remove >/dev/null 2>&1
    if has_systemd; then
      systemctl disable --now godpanel-antiddos.path godpanel-antiddos-status.timer godpanel-antiddos.service >/dev/null 2>&1
      rm -f /etc/systemd/system/godpanel-antiddos.service /etc/systemd/system/godpanel-antiddos.path /etc/systemd/system/godpanel-antiddos-status.service /etc/systemd/system/godpanel-antiddos-status.timer
      systemctl daemon-reload
    fi
    rm -f /usr/local/sbin/godpanel-antiddos
    rm -rf /var/lib/godpanel
  fi
  rm -f /etc/cron.d/godpanel /etc/nginx/sites-enabled/godpanel.conf /etc/nginx/sites-available/godpanel.conf
  svc reload nginx
  if [ -n "${DB_NAME:-}" ]; then
    mysql -u root -e "DROP DATABASE IF EXISTS \`$DB_NAME\`; DROP USER IF EXISTS '$DB_USER'@'127.0.0.1'; FLUSH PRIVILEGES;" 2>/dev/null
  fi
  rm -rf "$APP_DIR" "$CONF"
  if command -v cloudflared >/dev/null; then
    read -rp "Gỡ luôn Cloudflare Tunnel service? (y/N): " t
    if [[ "$t" =~ ^[Yy]$ ]]; then cloudflared service uninstall >/dev/null 2>&1; pkill -f "cloudflared tunnel" 2>/dev/null; rm -f "$CONF_DIR/tunnel.token"; ok "Đã gỡ tunnel."; fi
  fi
  ok "Đã gỡ GodPanel. (Các gói php/nginx/mariadb/redis vẫn được giữ lại.)"
  pause
}

# ---------------------------------------------------------------- MENU
while :; do
  banner
  echo "  ${B}1${N}) Install panel"
  echo "  ${B}2${N}) Update panel"
  echo "  ${B}3${N}) Cloudflare Tunnel setup"
  echo "  ${B}4${N}) Uninstall panel"
  echo "  ${B}5${N}) Install Wings (node local)"
  echo "  ${B}6${N}) Install Anti-DDoS (nftables)"
  echo "  ${B}0${N}) Exit"
  echo
  read -rp "Chọn: " c
  case "$c" in
    1) do_install ;;
    2) do_update ;;
    3) do_tunnel ;;
    4) do_uninstall ;;
    5) do_node ;;
    6) do_antiddos ;;
    0) echo "Bye!"; exit 0 ;;
    *) warn "Lựa chọn không hợp lệ."; sleep 1 ;;
  esac
done
