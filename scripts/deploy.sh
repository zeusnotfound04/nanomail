#!/usr/bin/env bash
# Installs or updates NanoMail on an Ubuntu/Debian server. Safe to re-run.
#
#   curl -fsSL https://raw.githubusercontent.com/zeusnotfound04/nanomail/main/scripts/deploy.sh | sudo bash
#
# Overrides: DOMAIN, APP_DIR, BRANCH, LETSENCRYPT_EMAIL
set -Eeuo pipefail

DOMAIN="${DOMAIN:-nanomail.in}"
APP_DIR="${APP_DIR:-/opt/nanomail}"
BRANCH="${BRANCH:-main}"
LETSENCRYPT_EMAIL="${LETSENCRYPT_EMAIL:-}"
REPO="https://github.com/zeusnotfound04/nanomail.git"
NGINX_SITE="/etc/nginx/sites-available/nanomail"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf '\nWARNING: %s\n' "$*" >&2; }
die()  { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

preflight() {
  [ "$(id -u)" -eq 0 ] || die "Run as root (sudo)."
  command -v apt-get >/dev/null || die "Only Ubuntu/Debian is supported."

  # Port owners other than our own containers mean an older install is still live.
  local port name
  for port in 25 3000; do
    name=nanomail-smtp; [ "$port" = 3000 ] && name=nanomail-ui
    if [ -n "$(ss -Hltn "sport = :$port")" ] &&
       ! { command -v docker >/dev/null && docker ps --format '{{.Names}}' | grep -qx "$name"; }; then
      ss -Hltnp "sport = :$port" >&2
      die "Port $port is in use. Stop the old service first (PM2: 'pm2 delete nanomail-smtp nanomail-ui && pm2 save'; Postfix: 'systemctl disable --now postfix')."
    fi
  done

  local other
  other="$(grep -rlE "server_name[^;]*[[:space:]]$DOMAIN" /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null |
    grep -v '^/etc/nginx/sites-enabled/nanomail$' || true)"
  [ -z "$other" ] || die "Another nginx site already serves $DOMAIN: $other. Remove it and re-run."
}

install_packages() {
  log "Installing packages"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq ca-certificates curl git openssl nginx certbot python3-certbot-nginx >/dev/null
  if ! docker compose version >/dev/null 2>&1; then
    curl -fsSL https://get.docker.com | sh >/dev/null
  fi
  systemctl enable --now docker nginx >/dev/null 2>&1
}

# `next build` gets OOM-killed on 1 GB instances without swap.
ensure_swap() {
  local mem swap
  mem="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  swap="$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)"
  if [ "$mem" -ge 3000 ] || [ "$swap" -gt 0 ] || [ -e /swapfile ]; then return; fi
  log "Adding 2 GB swap"
  dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
}

fetch_code() {
  log "Fetching $BRANCH into $APP_DIR"
  if [ -d "$APP_DIR/.git" ]; then
    git -C "$APP_DIR" fetch -q origin "$BRANCH"
    git -C "$APP_DIR" checkout -q -B "$BRANCH" FETCH_HEAD
  else
    git clone -q --branch "$BRANCH" "$REPO" "$APP_DIR"
  fi
  cd "$APP_DIR"
}

ensure_env() {
  if [ ! -f .env ]; then
    # Postgres only applies its password on first init, so a new one would lock us out.
    if docker volume inspect "$(basename "$APP_DIR")_pgdata" >/dev/null 2>&1; then
      die "The database volume exists but $APP_DIR/.env is missing. Restore .env; new credentials would not work."
    fi
    log "Generating $APP_DIR/.env"
    (
      umask 077
      cat > .env <<ENV
POSTGRES_DB=nanomail
POSTGRES_USER=nanomail
POSTGRES_PASSWORD=$(openssl rand -hex 24)
REDIS_PASSWORD=$(openssl rand -hex 24)
SMTP_DOMAIN=zeus.$DOMAIN
SMTP_ALLOWED_DOMAINS=
RETENTION_PERIOD=168h
RETENTION_INTERVAL=15m
LOG_LEVEL=info
ENV
    )
  fi
  if ! grep -q '^REDIS_PASSWORD=.' .env; then
    printf '\nREDIS_PASSWORD=%s\n' "$(openssl rand -hex 24)" >> .env
  fi
  chmod 600 .env
}

start_stack() {
  log "Building and starting containers (first run takes a few minutes)"
  docker compose up -d --build --wait --wait-timeout 300 || {
    docker compose ps >&2
    docker compose logs --tail 40 >&2
    die "Containers did not become healthy."
  }
  docker image prune -f >/dev/null

  local banner="" _
  for _ in 1 2 3 4 5; do
    banner="$(timeout 5 bash -c 'exec 3<>/dev/tcp/127.0.0.1/25; head -c 3 <&3' 2>/dev/null || true)"
    [ "$banner" = 220 ] && return
    sleep 2
  done
  docker compose logs --tail 40 smtp >&2
  die "The SMTP server is not answering on port 25."
}

configure_nginx() {
  # certbot edits this file in place, so only write it once.
  if [ ! -f "$NGINX_SITE" ]; then
    log "Configuring nginx"
    cat > "$NGINX_SITE" <<'NGINX'
server {
    listen 80;
    listen [::]:80;
    server_name __DOMAIN__ www.__DOMAIN__;

    # Inbox URLs contain mailbox names, which must not be written to logs.
    access_log off;
    error_log /var/log/nginx/nanomail.error.log crit;

    if ($host = www.__DOMAIN__) {
        return 301 https://__DOMAIN__$request_uri;
    }

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_connect_timeout 5s;
        proxy_read_timeout 60s;
    }
}
NGINX
    sed -i "s/__DOMAIN__/$DOMAIN/g" "$NGINX_SITE"
  fi
  ln -sfn "$NGINX_SITE" /etc/nginx/sites-enabled/nanomail
  nginx -t -q
  systemctl reload nginx
}

enable_https() {
  log "Setting up HTTPS"
  local contact=(--register-unsafely-without-email)
  [ -n "$LETSENCRYPT_EMAIL" ] && contact=(-m "$LETSENCRYPT_EMAIL")
  if ! certbot --nginx -n --agree-tos "${contact[@]}" --redirect --keep-until-expiring \
      --cert-name "$DOMAIN" -d "$DOMAIN" -d "www.$DOMAIN"; then
    warn "No HTTPS certificate. Point the $DOMAIN and www.$DOMAIN A records at this server ($(curl -fsS -m 5 https://checkip.amazonaws.com || echo 'IP unknown')), open ports 80 and 443 in the firewall, then re-run."
    return 1
  fi
}

main() {
  preflight
  install_packages
  ensure_swap
  fetch_code
  ensure_env
  start_stack
  configure_nginx
  enable_https || exit 1
  log "NanoMail is live at https://$DOMAIN (settings: $APP_DIR/.env)"
}

main "$@" </dev/null
