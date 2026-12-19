#!/bin/sh
# Generate a fresh isolated local environment. Refuse to overwrite secrets.
set -eu
cd "$(dirname "$0")/.."
umask 077
if [ -e .env.local ] || [ -e .local-tls ]; then
  echo 'Local environment already exists; refusing to overwrite.' >&2
  exit 1
fi
mkdir .local-tls
trap 'rm -rf .local-tls; rm -f .env.local' EXIT
openssl req -x509 -newkey rsa:3072 -sha256 -nodes -days 30 \
  -keyout .local-tls/ca-key.pem -out .local-tls/ca.pem -subj '/CN=AZS LOCAL TEST CA' \
  -addext 'basicConstraints=critical,CA:TRUE' -addext 'keyUsage=critical,keyCertSign,cRLSign'
for service in keycloak api web; do
  openssl req -new -newkey rsa:2048 -nodes -keyout ".local-tls/$service-key.pem" \
    -out ".local-tls/$service.csr" -subj "/CN=$service.azs.test"
  printf 'subjectAltName=DNS:%s.azs.test\nextendedKeyUsage=serverAuth\nkeyUsage=digitalSignature,keyEncipherment\nbasicConstraints=CA:FALSE\n' "$service" > ".local-tls/$service.ext"
  openssl x509 -req -in ".local-tls/$service.csr" -CA .local-tls/ca.pem \
    -CAkey .local-tls/ca-key.pem -CAcreateserial -out ".local-tls/$service.pem" \
    -days 30 -sha256 -extfile ".local-tls/$service.ext"
done
# Container service UIDs differ. Grant read access only to files individually mounted
# into the relevant local container; the enclosing host directory stays mode 0700.
chmod 644 .local-tls/api-key.pem .local-tls/keycloak-key.pem .local-tls/*.pem
chmod 600 .local-tls/ca-key.pem
db=$(openssl rand -hex 32)
{
  printf 'POSTGRES_PASSWORD=%s\nAZS_DATABASE_URL=postgresql+psycopg://azs:%s@db:5432/azs\n' "$db" "$db"
  printf 'KEYCLOAK_DB_PASSWORD=%s\n' "$(openssl rand -hex 32)"
  printf 'KEYCLOAK_ADMIN_PASSWORD=%s\n' "$(openssl rand -hex 32)"
  printf 'AZS_OIDC_CLIENT_SECRET=%s\n' "$(openssl rand -hex 32)"
} > .env.local
trap - EXIT
