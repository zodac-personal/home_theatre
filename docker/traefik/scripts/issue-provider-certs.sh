#!/usr/bin/env bash
# Issues the mutual TLS certificates for traefik-provider (Valkey on SER) and traefik-kop (Main), as described in
# doc/reverse-proxy.md, "Valkey (traefik-provider) authentication".
#
# Run on Main, from the repo root:
#   bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser> [--reissue]
#
# 1. Generates a private CA, a server certificate (named 'traefik-provider', no IP) and a client certificate
#    ('traefik-kop'), each valid for 10 years, into env/secrets/ (gitignored). The CA key stays on Main.
#    Without --reissue it refuses to run if env/secrets/traefik_provider_ca.key already exists; with --reissue it
#    deletes the old certificates on Main first.
# 2. Streams the server's three files to SER's env/secrets/ with ssh + tar (scp to SER fails), replacing any old ones.
# 3. Deletes the server's files from Main.
# 4. Prints the commands still to run on SER (re-owning the files needs sudo there) and on Main.
set -euo pipefail

usage() {
  echo "Usage: bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser> [--reissue]" >&2
  exit 1
}

[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || usage
ser="$1"
ser_repo="$2"
reissue=false
if [ "$#" -eq 3 ]; then
  [ "$3" = "--reissue" ] || usage
  reissue=true
fi

[ -d env/secrets ] || { echo "Run this from the repo root on Main" >&2; exit 1; }
cd env/secrets

files=(traefik_provider_ca.key traefik_provider_ca.crt
  traefik_provider_server.key traefik_provider_server.crt
  traefik_provider_client.key traefik_provider_client.crt)

if [ -e traefik_provider_ca.key ]; then
  if [ "${reissue}" = true ]; then
    echo "== Re-issuing: current certificates expire $(openssl x509 -enddate -noout -in traefik_provider_ca.crt 2>/dev/null || echo '(unknown)')"
    rm -f "${files[@]}"
  else
    echo "env/secrets/traefik_provider_ca.key already exists. To replace every certificate, run again with --reissue" >&2
    exit 1
  fi
fi

echo "== Generating certificates in env/secrets/"
(
  umask 077
  ec="-newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes"
  openssl req -x509 ${ec} -days 3650 -subj "/CN=traefik-provider CA" \
    -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -keyout traefik_provider_ca.key -out traefik_provider_ca.crt
  for name in server client; do
    if [ "${name}" = server ]; then
      cn=traefik-provider; ext="subjectAltName=DNS:traefik-provider
extendedKeyUsage=serverAuth"
    else
      cn=traefik-kop; ext="extendedKeyUsage=clientAuth"
    fi
    openssl req -new ${ec} -subj "/CN=${cn}" -keyout "traefik_provider_${name}.key" -out "traefik_provider_${name}.csr"
    openssl x509 -req -days 3650 -in "traefik_provider_${name}.csr" \
      -CA traefik_provider_ca.crt -CAkey traefik_provider_ca.key -out "traefik_provider_${name}.crt" \
      -extfile <(printf '%s\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n' "${ext}")
    rm "traefik_provider_${name}.csr"
  done
  chmod 400 traefik_provider_ca.key traefik_provider_client.key
  chmod 644 traefik_provider_ca.crt traefik_provider_client.crt
  openssl verify -CAfile traefik_provider_ca.crt traefik_provider_server.crt traefik_provider_client.crt
) 2>&1 | grep -v '^[.+-]*$'

echo "== Copying the server's files to ${ser}:${ser_repo}/env/secrets/"
# tar replaces an existing file by unlinking it first, so old files owned by 2000 (mode 400) are no obstacle: the SSH
# user only needs write access to the env/secrets/ directory
tar -cf - traefik_provider_ca.crt traefik_provider_server.crt traefik_provider_server.key \
  | ssh "${ser}" "umask 077 && tar -C '${ser_repo}/env/secrets' -xf - && ls -l '${ser_repo}/env/secrets/' | grep 'traefik_provider_.*\.\(crt\|key\)'"

echo "== Removing the server's files from Main"
rm -f traefik_provider_server.key traefik_provider_server.crt

expiry="$(openssl x509 -enddate -noout -in traefik_provider_client.crt | cut -d= -f2)"
cat <<EOF

== Done. The certificates expire ${expiry}: update the date in doc/reverse-proxy.md, "Valkey (traefik-provider) authentication"
   and set a calendar reminder a month before it.

Next, on SER, from the repo root:
  sudo chown 2000:2000 env/secrets/traefik_provider_server.key && sudo chmod 400 env/secrets/traefik_provider_server.key
  chmod 644 env/secrets/traefik_provider_ca.crt env/secrets/traefik_provider_server.crt
  docker compose -f docker-compose-ser.yml up -d --force-recreate traefik-provider

Then on Main, from the repo root (traefik-kop runs as 2004 and can't read the key otherwise):
  sudo chown 2004:2004 env/secrets/traefik_provider_client.key
  docker compose up -d --force-recreate traefik-kop
  docker logs --since 5m traefik-kop    # 'publishing ...' lines, no 'fatal'
EOF
