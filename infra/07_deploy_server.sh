#!/usr/bin/env bash
# 07_deploy_server.sh - push the app + configs to the instance and build it.
# Why: keep the server reproducible. Everything it runs is a file in this repo,
# copied up and applied by one idempotent script, not typed in by hand.
# Creates: /home/ubuntu/deploy on the server, then runs setup_server.sh there.
#          Also pins app/requirements.txt from what actually got installed.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state EIP KEY_PATH

REMOTE="ubuntu@$EIP"
STAGE="$(mktemp -d)"
# Always clean up the staging copy, even if scp or ssh fails.
trap 'rm -rf "$STAGE"' EXIT

# --- stage with CR stripped ---------------------------------------------
# This repo is edited on Windows. A single stray CR turns a shebang into
# "#!/usr/bin/env bash\r" and the kernel reports "bad interpreter", and in an
# nginx config it is an equally baffling syntax error. Strip before sending.
info "staging files (stripping CR)"
for f in "$REPO_ROOT/app/app.py" \
         "$REPO_ROOT/server/app.service" \
         "$REPO_ROOT/server/nginx-app.conf" \
         "$REPO_ROOT/server/setup_server.sh"; do
  [[ -f "$f" ]] || die "missing file: $f"
  tr -d '\r' < "$f" > "$STAGE/$(basename "$f")"
done
ok "staged $(ls "$STAGE" | wc -l) files"

# --- copy ----------------------------------------------------------------
info "creating /home/ubuntu/deploy on the server"
ssh -i "$KEY_PATH" "${SSH_OPTS[@]}" "$REMOTE" 'mkdir -p /home/ubuntu/deploy'
info "copying files"
scp -i "$KEY_PATH" "${SSH_OPTS[@]}" -q "$STAGE"/* "$REMOTE:/home/ubuntu/deploy/"
ok "copied"

# --- run -----------------------------------------------------------------
# -t gives a pseudo-terminal so sudo and apt behave, and output streams live.
info "running setup_server.sh on the server (this takes a minute)"
ssh -i "$KEY_PATH" "${SSH_OPTS[@]}" -t "$REMOTE" \
  'sudo bash /home/ubuntu/deploy/setup_server.sh'
ok "server setup finished"

# --- pin dependencies ----------------------------------------------------
# requirements.txt must record the versions that are really on the server, so
# the lab can be rebuilt identically. Generated, never hand-written.
info "pinning app/requirements.txt from the server's venv"
ssh -i "$KEY_PATH" "${SSH_OPTS[@]}" "$REMOTE" \
  '/home/ubuntu/app/venv/bin/pip freeze' | tr -d '\r' > "$REPO_ROOT/app/requirements.txt.all"
# Keep only the two packages we actually asked for; the rest are their
# dependencies and pip resolves those itself.
{
  echo "# Pinned from the server's venv (pip freeze) on $(ist_now)."
  echo "# Flask serves the app; gunicorn is the WSGI server systemd runs."
  grep -iE '^(flask|gunicorn)==' "$REPO_ROOT/app/requirements.txt.all"
} > "$REPO_ROOT/app/requirements.txt"
rm -f "$REPO_ROOT/app/requirements.txt.all"
ok "requirements.txt pinned:"
cat "$REPO_ROOT/app/requirements.txt"
