-- Revert arkham-horror-backend:oauth2_grants from pg

BEGIN;

DROP TABLE IF EXISTS oauth2_grants;

COMMIT;
