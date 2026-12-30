#!/bin/sh
# Starts the three login services. Needs Docker with host networking, and openssl.
set -eu
cd "$(dirname "$0")"
docker compose down --volumes --remove-orphans
rm -rf run && mkdir -p run/authelia
cp authelia/configuration.yml run/authelia/
openssl genrsa -out run/authelia/oidc.pem 2048 2>/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1 \
  -keyout run/authelia/key.pem -out run/authelia/cert.pem 2>/dev/null
mkdir run/tls && cp run/authelia/cert.pem run/authelia/key.pem run/tls/ && chmod 644 run/tls/*  # Keycloak is not root.
hash=$(docker run --rm docker.io/authelia/authelia:4.39.28 authelia crypto hash generate argon2 \
  --iterations 1 --memory 8192 --password trial-only | sed 's/^Digest: //')
echo "$hash" > run/authelia/hash
printf 'users:\n  first:\n    displayname: first\n    password: "%s"\n    email: first@example.com\n' "$hash" > run/authelia/users.yml
docker compose up -d
