{-# LANGUAGE QuasiQuotes #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE UndecidableInstances #-}

module Entity.Arkham.OAuth2Grant (
  module Entity.Arkham.OAuth2Grant,
) where

import Data.Time.Clock
import Data.UUID (UUID)
import Database.Persist.TH
import Entity
import Entity.User
import Orphans ()
import Relude

{- | The short-lived halves of an OpenID Connect login.

Two kinds of row, told apart by 'oauth2GrantKind': an authorization code, which
lives about a minute and is exchanged once, and the access token a relying party
then presents to @\/oauth2\/userinfo@.

One table because they differ only in kind and lifetime. The alternative for the
access token -- a self-contained signed JWT -- would put a verification path in
this server for a credential it issued itself, and leave no way to revoke one
before it expired. A row can be deleted.

Only the digest is stored, as for 'Entity.Arkham.ApiKey.ArkhamApiKey' and for
the same reason: these are high-entropy random bytes, so one round of SHA-256 is
right and a dump of this table hands nobody a working credential.
-}
mkEntity
  $(discoverEntities)
  [persistLowerCase|
Oauth2Grant sql=oauth2_grants
  Id UUID default=uuid_generate_v4()
  kind Text
  digest Text
  clientId Text
  userId UserId OnDeleteCascade
  scopes Text
  redirectUri Text Maybe
  nonce Text Maybe
  codeChallenge Text Maybe
  expiresAt UTCTime
  usedAt UTCTime Maybe
  createdAt UTCTime
  UniqueOauth2GrantDigest digest
  deriving Generic Show
|]
