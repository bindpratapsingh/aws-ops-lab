#!/usr/bin/env bash
# setup_server.sh - build the web stack on the instance. Run WITH SUDO on the
# server: sudo bash /home/ubuntu/deploy/setup_server.sh
# Why: Nginx on :80 is the public front door; gunicorn runs Flask on :5000
# bound to localhost so it is unreachable from the internet; systemd keeps
# gunicorn alive and starts it at boot.
# Creates: /home/ubuntu/app (+venv), /etc/systemd/system/app.service,
#          /etc/nginx/sites-available/app (+ enabled), and removes the default site.
set -euo pipefail

DEPLOY_DIR="/home/ubuntu/deploy"   # where 07_deploy_server.sh scp'd the files
APP_DIR="/home/ubuntu/app"
APP_USER="ubuntu"

log() { printf '[server] %s\n' "$*"; }

[[ $EUID -eq 0 ]] || { echo "run me with sudo" >&2; exit 1; }

# --- 1. packages ---------------------------------------------------------
# nginx: reverse proxy. python3-venv: Ubuntu splits venv out of python3.
# DEBIAN_FRONTEND stops apt trying to open an interactive dialog over ssh.
export DEBIAN_FRONTEND=noninteractive
log "apt-get update"
apt-get update -qq
for pkg in nginx python3-venv; do
  # dpkg -s is the idempotency check: skip work on a re-run.
  if dpkg -s "$pkg" >/dev/null 2>&1; then log "$pkg already installed"
  else log "installing $pkg"; apt-get install -y -qq "$pkg"; fi
done

# --- 2. app directory and virtualenv ------------------------------------
# Owned by ubuntu, because app.service runs gunicorn as User=ubuntu. A venv
# owned by root would work until the first dependency change, then fail oddly.
install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR"
if [[ -x "$APP_DIR/venv/bin/python" ]]; then
  log "venv already exists"
else
  log "creating venv"
  sudo -u "$APP_USER" python3 -m venv "$APP_DIR/venv"
fi
# A venv keeps Flask out of the system Python, so an apt upgrade cannot break
# the app and pip cannot break Ubuntu's own tooling.
log "installing flask + gunicorn into the venv"
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --quiet --upgrade pip
sudo -u "$APP_USER" "$APP_DIR/venv/bin/pip" install --quiet flask gunicorn

# --- 3. application code -------------------------------------------------
log "installing app.py"
install -o "$APP_USER" -g "$APP_USER" -m 644 "$DEPLOY_DIR/app.py" "$APP_DIR/app.py"

# --- 4. systemd unit -----------------------------------------------------
# systemd is the thing that makes a crash self-heal (Restart=on-failure) and
# makes the app survive a reboot (WantedBy=multi-user.target).
log "installing app.service"
install -m 644 "$DEPLOY_DIR/app.service" /etc/systemd/system/app.service
systemctl daemon-reload
systemctl enable --now app
# Give gunicorn a moment to bind before we assert it is healthy.
sleep 2
systemctl is-active --quiet app && log "app.service is active" || {
  log "app.service failed to start; last 20 journal lines:"; journalctl -u app -n 20 --no-pager; exit 1; }

# --- 5. nginx site -------------------------------------------------------
log "installing nginx site"
install -m 644 "$DEPLOY_DIR/nginx-app.conf" /etc/nginx/sites-available/app
# sites-available holds every config; sites-enabled holds the active ones as
# symlinks. -sfn makes re-running safe.
ln -sfn /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app
# Ubuntu ships a default site that also claims "default_server" on :80. Two
# default_servers is a config error, so the default has to go.
if [[ -e /etc/nginx/sites-enabled/default ]]; then
  log "removing the default nginx site"
  rm -f /etc/nginx/sites-enabled/default
fi
# Test BEFORE reloading: a bad config would otherwise take the site down.
log "nginx -t"
nginx -t
systemctl enable nginx >/dev/null 2>&1 || true
systemctl reload nginx || systemctl restart nginx
log "nginx reloaded"

# --- 6. local proof ------------------------------------------------------
# `systemctl reload nginx` is GRACEFUL: the old worker processes stay alive to
# finish in-flight requests and only then exit. For a moment after the reload,
# a request can still be answered by an old worker running the OLD config - we
# saw exactly that, getting Ubuntu's default page for a second. So poll until
# the new config is actually serving, instead of asserting on the first reply.
log "waiting for the new nginx config to take over"
for i in $(seq 1 10); do
  if curl -sS --max-time 5 http://127.0.0.1/ 2>/dev/null | grep -q "Status: OK"; then
    log "new config live after ${i}s"; break
  fi
  [[ $i -eq 10 ]] && { log "ERROR: / is not served by the app after 10s"; curl -sS -i http://127.0.0.1/ | head -5; exit 1; }
  sleep 1
done

log "local check through nginx:"
curl -sS -i --max-time 10 http://127.0.0.1/ | head -1
curl -sS --max-time 10 http://127.0.0.1/
log "local /health:"
curl -sS --max-time 10 http://127.0.0.1/health; echo
log "enabled at boot:"
systemctl is-enabled app nginx
log "setup complete"
