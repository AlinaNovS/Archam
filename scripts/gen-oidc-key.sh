#!/usr/bin/env bash
#
# scripts/gen-oidc-key.sh -- an RSA signing key for the OpenID Connect
# provider, as a JWK, on stdout.
#
#   OIDC_SIGNING_KEY=$(scripts/gen-oidc-key.sh) make api.watch
#   scripts/gen-oidc-key.sh > /tmp/oidc.jwk     # then paste into tfvars
#
# A JWK rather than a PEM because the key id travels with the key: relying
# parties read /oauth2/jwks, and on a rotation both keys can be published while
# tokens signed by the old one are still alive. `kid` defaults to the date, which
# is what you want to see when there are two.
#
# openssl generates the key; the conversion is done here rather than by a
# library because a PKCS#1 private key is a DER SEQUENCE of nine integers and
# nothing more, and this repository should not grow a Python dependency to read
# nine integers.
#
# The output is a private key. It belongs in an environment variable, in
# terraform's app_secrets, or in a password manager -- not in this repository.

set -euo pipefail

KID=${1:-$(date -u +%Y%m%d)}
BITS=${OIDC_KEY_BITS:-2048}

command -v openssl >/dev/null || { echo "openssl is not on PATH" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is not on PATH" >&2; exit 1; }

PEM=$(openssl genrsa -traditional "$BITS" 2>/dev/null)

printf '%s' "$PEM" | python3 -I -c '
import base64, json, sys

pem = sys.stdin.read()
body = "".join(
    line for line in pem.splitlines() if not line.startswith("-----")
)
der = base64.b64decode(body)

def read_len(buf, i):
    n = buf[i]; i += 1
    if n < 0x80:
        return n, i
    count = n & 0x7F
    return int.from_bytes(buf[i:i + count], "big"), i + count

# SEQUENCE { version, n, e, d, p, q, dp, dq, qinv }, all INTEGERs.
assert der[0] == 0x30, "not a DER SEQUENCE"
_, i = read_len(der, 1)
values = []
while i < len(der) and len(values) < 9:
    assert der[i] == 0x02, "expected an INTEGER"
    i += 1
    length, i = read_len(der, i)
    values.append(int.from_bytes(der[i:i + length], "big"))
    i += length
assert len(values) == 9, "expected nine integers, got %d" % len(values)

_version, n, e, d, p, q, dp, dq, qi = values

def b64u(value):
    raw = value.to_bytes((value.bit_length() + 7) // 8 or 1, "big")
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()

print(json.dumps({
    "kty": "RSA",
    "kid": sys.argv[1] if len(sys.argv) > 1 else "1",
    "use": "sig",
    "alg": "RS256",
    "n": b64u(n), "e": b64u(e), "d": b64u(d),
    "p": b64u(p), "q": b64u(q),
    "dp": b64u(dp), "dq": b64u(dq), "qi": b64u(qi),
}, separators=(",", ":")))
' "$KID"
