#!/usr/bin/env bash
# 04_keypair.sh - create the SSH key pair used to log into the instance.
# Why: AWS keeps the public half and injects it into the instance at first
# boot; the private half exists only on my laptop and is never in the repo.
# Creates: EC2 key pair "aws-ops-lab" + ~/.ssh/aws-ops-lab.pem (chmod 600).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
state_load

KEY_NAME="${KEY_NAME:-aws-ops-lab}"
KEY_PATH="${KEY_PATH:-$HOME/.ssh/aws-ops-lab.pem}"
mkdir -p "$(dirname "$KEY_PATH")"

EXISTS_IN_AWS=false
if aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1; then
  EXISTS_IN_AWS=true
fi

if $EXISTS_IN_AWS && [[ -f "$KEY_PATH" ]]; then
  ok "key pair and local private key both already exist"
elif $EXISTS_IN_AWS && [[ ! -f "$KEY_PATH" ]]; then
  # AWS shows the private key exactly once, at creation. If the local copy is
  # gone there is no way to recover it, so do not silently move on.
  die "key pair '$KEY_NAME' exists in AWS but $KEY_PATH is missing.
AWS cannot re-send a private key. Choose one:
  a) delete the AWS key pair and re-run this script:
       aws ec2 delete-key-pair --key-name $KEY_NAME
     (only safe before the instance is launched, or you lose SSH access)
  b) restore the .pem from wherever you backed it up.
Stopping so you can decide."
else
  # ed25519: shorter and faster than RSA, and the modern default.
  info "creating ed25519 key pair $KEY_NAME"
  aws ec2 create-key-pair \
    --key-name "$KEY_NAME" \
    --key-type ed25519 \
    --tag-specifications "$(tag_spec key-pair "$KEY_NAME")" \
    --query "KeyMaterial" --output text > "$KEY_PATH"
  # Git Bash can leave CR characters in redirected output; ssh then rejects the
  # key with "invalid format", which is a maddening error to debug.
  if command -v sed >/dev/null; then sed -i 's/\r$//' "$KEY_PATH"; fi
  ok "private key written to $KEY_PATH"
fi

# POSIX permissions: owner read/write only. ssh refuses a world-readable key.
# Tolerate failure: on Windows the NTFS ACL set below is the real control, and
# once that ACL grants read-only, chmod itself can no longer write the file.
# The ssh-keygen check further down is what actually proves the key is usable.
chmod 600 "$KEY_PATH" 2>/dev/null || info "chmod skipped (NTFS ACL already read-only)"

# On Windows the POSIX bits are a fiction; OpenSSH checks the NTFS ACL and
# errors with "Permissions for ... are too open". Reset inheritance and grant
# only this user read access. Done proactively so the first ssh just works.
case "$(uname -s)" in
  MINGW*|MSYS*)
    WIN_KEY="$(cygpath -w "$KEY_PATH" 2>/dev/null || echo "$KEY_PATH")"
    icacls "$WIN_KEY" /inheritance:r /grant:r "${USERNAME}:R" >/dev/null 2>&1 \
      && ok "Windows ACL locked to $USERNAME (read only)" \
      || warn "could not set the NTFS ACL; if ssh complains, run in PowerShell:
  icacls \"\$env:USERPROFILE\.ssh\aws-ops-lab.pem\" /inheritance:r /grant:r \"\$(\$env:USERNAME):R\""
    ;;
esac

# Verify the file really is a usable private key by deriving its public half.
# A truncated or CR-polluted file fails here rather than at launch time.
if ssh-keygen -y -f "$KEY_PATH" >/dev/null 2>&1; then
  ok "private key verified (ssh-keygen -y succeeded)"
else
  die "$KEY_PATH is not a valid private key. Delete it, delete the AWS key pair, and re-run."
fi

# Cross-check: does the local private key match the public key AWS holds?
# Catches the case where an old .pem is left over from a previous key pair.
AWS_FP="$(aws ec2 describe-key-pairs --key-names "$KEY_NAME" \
          --query "KeyPairs[0].KeyFingerprint" --output text)"
LOCAL_FP="$(ssh-keygen -l -f "$KEY_PATH" | awk '{print $2}' | sed 's/^SHA256://')"
# Both are the SHA256 of the public key in base64, but `ssh-keygen -l` drops
# the trailing '=' padding while AWS keeps it. Compare with padding removed,
# or an identical key looks like a mismatch.
if [[ "${AWS_FP%%=*}" == "${LOCAL_FP%%=*}" ]]; then
  ok "local key matches the key pair registered in AWS"
else
  warn "fingerprint mismatch - AWS: ${AWS_FP:0:16}... local: ${LOCAL_FP:0:16}..."
  warn "the local .pem is probably from an older key pair of the same name."
  warn "if SSH later fails with 'Permission denied (publickey)', this is why."
fi

state_set KEY_NAME "$KEY_NAME"
state_set KEY_PATH "$KEY_PATH"
ok "key pair ready"
