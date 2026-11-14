#!/usr/bin/env bash
# update_ssh_ip.sh - point the SSH rule at my current home IP.
# Usage (Git Bash on my laptop):  bash scripts/update_ssh_ip.sh
# Run this whenever SSH times out after changing network (wifi -> hotspot,
# campus -> home, or just an ISP lease renewal).
# Changes: the security group's port 22 rule only. Nothing else is touched.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../infra/lib.sh"
require_state SG_ID

NEW_IP="$(curl -s --max-time 10 https://checkip.amazonaws.com | tr -d '\r\n')"
[[ -n "$NEW_IP" ]] || die "could not read my public IP from checkip.amazonaws.com"
mask() { echo "$1" | sed -E 's/^([0-9]+)\.([0-9]+)\..*/\1.\2.x.x/'; }
info "current public IP: $(mask "$NEW_IP")"

# Every CIDR currently allowed on port 22. Usually one; could be more if an
# earlier run was interrupted.
CURRENT_CIDRS="$(aws ec2 describe-security-groups --group-ids "$SG_ID" \
  --query "SecurityGroups[0].IpPermissions[?FromPort==\`22\`].IpRanges[].CidrIp" --output text)"

if [[ "$CURRENT_CIDRS" == "${NEW_IP}/32" ]]; then
  ok "security group already allows exactly my current IP - nothing to do"
  state_set MY_IP "$NEW_IP"
  exit 0
fi

# Add the new rule FIRST, so there is never a window with no SSH access at all
# (if the revoke succeeded and the authorize then failed, I would be locked out).
if echo "$CURRENT_CIDRS" | tr '\t' '\n' | grep -qx "${NEW_IP}/32"; then
  ok "my current IP is already allowed"
else
  info "allowing SSH from $(mask "$NEW_IP")/32"
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
    --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${NEW_IP}/32,Description='SSH from Bind'}]" >/dev/null
  ok "added"
fi

# Now remove every stale /32 so the rule stays a single current address. Leaving
# old home/campus IPs behind slowly turns a tight rule into a loose one.
for cidr in $CURRENT_CIDRS; do
  [[ "$cidr" == "${NEW_IP}/32" ]] && continue
  info "revoking stale SSH rule $(mask "$cidr")"
  aws ec2 revoke-security-group-ingress --group-id "$SG_ID" \
    --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${cidr}}]" >/dev/null
  ok "revoked"
done

state_set MY_IP "$NEW_IP"
info "port 22 now allows:"
aws ec2 describe-security-groups --group-ids "$SG_ID" \
  --query "SecurityGroups[0].IpPermissions[?FromPort==\`22\`].IpRanges[].CidrIp" --output text \
  | tr '\t' '\n' | sed -E 's/^([0-9]+)\.([0-9]+)\.[0-9]+\.[0-9]+/\1.\2.x.x/'

# A changed IP fixes the SECURITY GROUP, not a blocked network. If ssh still
# says "Connection refused" immediately (rather than timing out), the network
# itself is dropping port 22 - test with: curl -v telnet://github.com:22
