-- Verify arkham-horror-backend:oauth2_grants on pg

BEGIN;

SELECT id, kind, digest, client_id, user_id, scopes, redirect_uri, nonce,
       code_challenge, expires_at, used_at, created_at
  FROM oauth2_grants
 WHERE FALSE;

ROLLBACK;
