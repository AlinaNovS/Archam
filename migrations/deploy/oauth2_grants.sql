-- Deploy arkham-horror-backend:oauth2_grants to pg
-- requires: users

BEGIN;

-- The short-lived halves of an OpenID Connect login: an authorization code
-- while the browser is in the middle of one, and the access token a relying
-- party then uses to read /oauth2/userinfo.
--
-- One table rather than two because the two differ only in `kind` and lifetime,
-- and because the alternative -- a self-contained signed access token -- would
-- put a verification path in the server for a credential it issued itself,
-- with no way to revoke one before its expiry. A row can be deleted.
--
-- Only the SHA-256 of each secret is stored, as for arkham_api_keys and for the
-- same reason: these are high-entropy random bytes, so one round is right, and
-- a dump of this table hands nobody a working credential.
--
-- `code_challenge` is the PKCE S256 challenge, kept so the token exchange can
-- require the verifier that matches it. It is NOT optional in practice -- the
-- authorize endpoint refuses a request without one -- but the column is
-- nullable because an access-token row has no challenge of its own.
--
-- `used_at` is set rather than the row deleted when a code is redeemed: a code
-- replayed after a successful exchange is a signal worth being able to see, and
-- the sweep below removes it soon enough either way.
CREATE TABLE IF NOT EXISTS oauth2_grants (
  id uuid PRIMARY KEY DEFAULT uuid_generate_v4(),
  kind varchar NOT NULL,
  digest varchar NOT NULL,
  client_id varchar NOT NULL,
  user_id bigint REFERENCES users (id) ON DELETE CASCADE NOT NULL,
  scopes varchar NOT NULL DEFAULT '',
  redirect_uri varchar,
  nonce varchar,
  code_challenge varchar,
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  created_at timestamptz NOT NULL,
  UNIQUE (digest)
);

-- Every lookup is by digest (already unique above) or by the sweep's expiry.
CREATE INDEX IF NOT EXISTS oauth2_grants_expires_at_idx
  ON oauth2_grants (expires_at);

COMMIT;
