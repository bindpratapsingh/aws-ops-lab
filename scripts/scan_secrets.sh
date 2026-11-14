#!/usr/bin/env bash
# scan_secrets.sh - refuse to commit anything that leaks.
# Usage (Git Bash, from the repo root):  bash scripts/scan_secrets.sh
# Why: this repo is going public. It checks the files git WOULD commit for AWS
# keys and for my own real values (account id, Elastic IP, home IP, email).
# Exits: 1 on any hit, 0 if clean. Run before every commit.
set -uo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
REPO_ROOT="$PWD"
STATE_FILE="infra/state.env"
hits=0

red()  { printf '[HIT ] %s\n' "$*"; }
good() { printf '[ OK ] %s\n' "$*"; }

# The set of files git would actually commit:
#   -c  cached (tracked)      -o  other (untracked)
#   --exclude-standard        honour .gitignore, so state.env and *.pem are
#                             correctly skipped rather than reported forever.
mapfile -t FILES < <(git ls-files -co --exclude-standard)
if (( ${#FILES[@]} == 0 )); then echo "no files to scan"; exit 0; fi
echo "scanning ${#FILES[@]} files that git would commit"

# scan <label> <regex> - fixed=0 means treat the pattern as a regex.
scan() {
  local label="$1" pattern="$2" fixed="${3:-0}" out
  if (( fixed )); then
    out="$(grep -nIF -- "$pattern" "${FILES[@]}" 2>/dev/null || true)"
  else
    out="$(grep -nIE -- "$pattern" "${FILES[@]}" 2>/dev/null || true)"
  fi
  # -I skips binary files; without it a random .png byte sequence can match.
  if [[ -n "$out" ]]; then
    red "$label"
    echo "$out" | head -5 | sed 's/^/       /'
    hits=$((hits+1))
  else
    good "$label"
  fi
}

# --- generic credential shapes ------------------------------------------
# The patterns are built by concatenation so this file never CONTAINS the
# literal strings it searches for. The obvious alternative - excluding
# scan_secrets.sh from its own scan - would mean a real key pasted into this
# file goes unreported, which is exactly the wrong blind spot for a scanner.
SECRET_KEY_PAT="aws_secret""_access_key"
PRIV_KEY_PAT="PRIVATE"" KEY"

# 'AKIA' + 16 uppercase/digits. Safe to write literally: the pattern itself
# is not 16 such characters, so it cannot match itself.
scan "AWS access key id (AKIA...)"      'AKIA[0-9A-Z]{16}'
scan "aws secret access key setting"    "$SECRET_KEY_PAT"
scan "private key block"                "$PRIV_KEY_PAT"

# --- my own real values, read from the gitignored state file -------------
# These are not "secrets" in the credential sense, but the brief says the
# public repo must show placeholders instead of my account, IPs and email.
if [[ -f "$STATE_FILE" ]]; then
  # shellcheck disable=SC1090
  set -a; source "$STATE_FILE"; set +a
  # -F (fixed string) for these: an IP contains dots, which are regex
  # wildcards - as a regex, 1.2.3.4 would also match 1x2x3x4.
  [[ -n "${ACCOUNT_ID:-}"  ]] && scan "literal AWS account id"  "$ACCOUNT_ID"  1
  [[ -n "${EIP:-}"         ]] && scan "literal Elastic IP"      "$EIP"         1
  [[ -n "${MY_IP:-}"       ]] && scan "literal home IP"         "$MY_IP"       1
  [[ -n "${ALERT_EMAIL:-}" ]] && scan "literal alert email"     "$ALERT_EMAIL" 1
else
  echo "[WARN] $STATE_FILE not found - skipping the personal-value checks"
fi

echo "---"
if (( hits == 0 )); then
  good "clean: nothing to leak"
  exit 0
else
  red "$hits problem(s) found - fix these BEFORE committing"
  echo "       replace real values with <ACCOUNT_ID> <ELASTIC_IP> <MY_IP> <ALERT_EMAIL>"
  exit 1
fi
