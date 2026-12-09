#!/usr/bin/env bash
# 用 pve-minipc Root CA 签发 *.svc.internal 通配符证书，供 vm-lb (192.168.5.250) TLS 终结使用。
# 幂等：证书未过期且 SAN 正确时跳过。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CA_CRT="$HERE/root-ca.crt"
CA_KEY="$HERE/root-ca.key"
OUT_DIR="${1:-$HERE/issued/svc.internal}"
DAYS="${DAYS:-397}"

CN="*.svc.internal"
CRT="$OUT_DIR/fullchain.pem"
KEY="$OUT_DIR/privkey.pem"

mkdir -p "$OUT_DIR"

# 已存在且 SAN 包含目标域名时跳过
if [ -f "$CRT" ] && [ -f "$KEY" ]; then
  if openssl x509 -in "$CRT" -noout -checkend 604800 >/dev/null 2>&1 &&
     openssl x509 -in "$CRT" -noout -ext subjectAltName 2>/dev/null | grep -q "$CN"; then
    echo "证书已存在且有效，跳过签发：$CRT"
    exit 0
  fi
fi

echo "签发通配符证书 CN=$CN (${DAYS} 天)"
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
  -keyout "$KEY" -out "$OUT_DIR/svc.csr" -subj "/CN=$CN/O=pve-minipc/OU=internal-svc"

cat > "$OUT_DIR/svc.ext" <<EOF
basicConstraints = CA:FALSE
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth, clientAuth
subjectAltName = @alt_names

[alt_names]
DNS.1 = $CN
DNS.2 = svc.internal
EOF

openssl x509 -req -in "$OUT_DIR/svc.csr" \
  -CA "$CA_CRT" -CAkey "$CA_KEY" -CAcreateserial -CAserial "$OUT_DIR/ca.srl" \
  -out "$OUT_DIR/svc.crt" -days "$DAYS" -sha256 -extfile "$OUT_DIR/svc.ext"

cat "$OUT_DIR/svc.crt" "$CA_CRT" > "$CRT"
chmod 600 "$KEY"
chmod 644 "$CRT"

echo "完成："
echo "  证书链: $CRT"
echo "  私钥:   $KEY"
openssl x509 -in "$CRT" -noout -subject -issuer -dates -ext subjectAltName
