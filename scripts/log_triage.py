import sys
from collections import Counter

SUSPICIOUS = ("/.env", "/.git", "/wp-login.php", "/wp-admin", "/phpmyadmin")
path = sys.argv[1] if len(sys.argv) > 1 else "/var/log/nginx/access.log"

ips, statuses, flagged = Counter(), Counter(), Counter()
total = 0
with open(path) as log:
    for line in log:
        parts = line.split('"')          # "GET /path HTTP/1.1" sits in quotes
        if len(parts) < 3:
            continue
        total += 1
        ip = line.split()[0]
        request = parts[1].split()
        url = request[1] if len(request) > 1 else ""
        status = parts[2].split()[0]
        ips[ip] += 1
        statuses[status[0] + "xx"] += 1
        if url.startswith(SUSPICIOUS):
            flagged[ip] += 1

print(f"Requests: {total}  by status: {dict(statuses)}")
print("Top 5 IPs:", ips.most_common(5))
print("IPs probing sensitive paths:", flagged.most_common(5))
