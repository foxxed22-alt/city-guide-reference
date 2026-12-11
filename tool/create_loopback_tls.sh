#!/usr/bin/env bash
set -euo pipefail

folder=${1:-.local/https}
if [[ -e "$folder/ca.key" || -e "$folder/server.key" ]]; then
  printf '%s\n' "Ключи уже существуют в $folder. Укажите новую папку для другой пары." >&2
  exit 1
fi
mkdir -p "$folder"
chmod 700 "$folder"
cd "$folder"
umask 077

cat > certificate.cnf <<'CONFIG'
[req]
prompt = no
distinguished_name = ca_name
x509_extensions = ca_extensions
[ca_name]
CN = City Guide Local Verification CA
[ca_extensions]
basicConstraints = critical,CA:TRUE
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
[server_extensions]
basicConstraints = CA:FALSE
subjectAltName = IP:127.0.0.1
keyUsage = digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
CONFIG
openssl req -x509 -newkey rsa:2048 -nodes -days 730 \
  -config certificate.cnf -keyout ca.key -out ca.pem
openssl req -new -newkey rsa:2048 -nodes -subj '/CN=127.0.0.1' \
  -keyout server.key -out server.csr
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca.key -CAcreateserial \
  -out server.pem -days 365 -extfile certificate.cnf -extensions server_extensions
openssl verify -CAfile ca.pem -verify_ip 127.0.0.1 server.pem
python3 - <<'PY'
import base64
import json
from pathlib import Path

ca = base64.b64encode(Path('ca.pem').read_bytes()).decode('ascii')
Path('loopback-build.json').write_text(
    json.dumps({'QUEST_API_BASE': 'https://127.0.0.1:18443', 'QUEST_TEST_CA_PEM_BASE64': ca}) + '\n',
    encoding='utf-8',
)
PY
printf '%s\n' "Проверочный адрес https://127.0.0.1:18443" "Параметры сборки: $folder/loopback-build.json"
