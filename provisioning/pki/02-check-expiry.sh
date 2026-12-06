#!/usr/bin/env bash
# 检查本目录所有证书的有效期。
# 退出码: 0 = 全部正常, 1 = 存在过期/WARN_DAYS 内到期/未找到证书。
# 可调阈值: WARN_DAYS=180 bash check-expiry.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

WARN_DAYS="${WARN_DAYS:-90}"
now=$(date +%s)

# openssl -enddate 输出形如 "Nov  9 12:00:00 2126 GMT"
# macOS 用 date -j -f，Linux 用 date -d，这里按平台分别尝试
to_epoch() {
  local s="$1" e
  e=$(date -j -f '%b %e %T %Y %Z' "$s" +%s 2>/dev/null) && { printf '%s' "$e"; return; }
  date -d "$s" +%s 2>/dev/null || printf '0'
}

printf '%-32s  %-26s  %s\n' CERT 'NOT AFTER' STATUS
printf '%-32s  %-26s  %s\n' ---- --------- ------

total=0; expired=0; warn=0
for f in *.crt *.pem; do
  [[ -f "$f" ]] || continue
  openssl x509 -in "$f" -noout -enddate >/dev/null 2>&1 || continue
  total=$((total + 1))

  end_raw=$(openssl x509 -in "$f" -noout -enddate | cut -d= -f2)
  days=$(( ($(to_epoch "$end_raw") - now) / 86400 ))

  if (( days < 0 )); then
    status="EXPIRED (${days}d)"; expired=$((expired + 1))
  elif (( days <= WARN_DAYS )); then
    status="EXPIRING in ${days}d"; warn=$((warn + 1))
  else
    status="OK (${days}d)"
  fi
  printf '%-32s  %-26s  %s\n' "$f" "$end_raw" "$status"
done

printf '\n%d certificates, %d expired, %d expiring within %dd\n' \
  "$total" "$expired" "$warn" "$WARN_DAYS"
(( total > 0 && expired == 0 && warn == 0 ))
