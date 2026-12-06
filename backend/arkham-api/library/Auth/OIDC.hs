{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

{- | This server as an OpenID Connect provider.

Why it exists: the self-hosted forge (@docs/self-hosted-forge.md@) needs to let
people in using the accounts they already have here, and Forgejo cannot read
this database -- its login sources are local, LDAP, SMTP, PAM and OIDC, and
copying @users.password_digest@ anywhere would make a second password oracle out
of a hash this server is the only thing that should ever see.

So the accounts stay here and only assertions leave. A relying party learns a
user's id, handle, email and whether they are an administrator, for one login,
and learns it from a signed token it can verify against a key it never holds.

Deliberately small:

* one grant type, @authorization_code@, with PKCE required rather than optional;
* no refresh tokens -- a relying party that wants a longer session keeps its own,
  and nothing here needs to be renewable;
* no dynamic registration. A client is a line of configuration (@OIDC_CLIENTS@),
  because the list of things allowed to ask who someone is should not be
  writable by whoever can reach the endpoint.

"Auth.JWT" is the account's own login token and is a different thing entirely:
it says "this is the owner, acting as themselves" to *this* server. A token from
here says "this person signed in" to *another* one.
-}
module Auth.OIDC (
  -- * Clients
  OidcClient (..),
  parseClients,
  lookupClient,
  redirectUriAllowed,

  -- * The signing key
  loadSigningKey,
  publicJwks,

  -- * Tokens
  signIdToken,

  -- * Secrets, digests and PKCE
  mintSecret,
  digestOf,
  s256Challenge,

  -- * Shapes and lifetimes
  grantKindCode,
  grantKindAccess,
  codeTtl,
  accessTokenTtl,
  idTokenTtl,
  scopeOpenid,
  supportedScopes,
  parseScopeParam,
) where

import Auth.ApiKey (digestOf)
import Control.Lens (view, (.~), (?~))
import Crypto.Hash.SHA256 qualified as SHA256
import Crypto.JWT hiding (jwsHeader, uri)
import Data.Aeson
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString.Base64.URL qualified as B64URL
import Data.ByteString.Lazy qualified as BSL
import Data.Text qualified as T
import Data.Text.Lazy qualified as TL
import Data.Text.Lazy.Encoding qualified as TL
import Data.Time.Clock
import Data.UUID qualified as UUID
import Data.UUID.V4 qualified as UUID
import Relude

-- | A relying party. Configured, never registered at runtime.
data OidcClient = OidcClient
  { oidcClientId :: Text
  , oidcClientSecret :: Text
  , oidcClientName :: Text
  {- ^ Shown on the consent screen, so a person can tell what they are signing
  in to. Defaults to the id, which is better than nothing and worse than a
  name.
  -}
  , oidcClientRedirectUris :: [Text]
  {- ^ Compared as exact strings. An OAuth redirect target that is matched by
  prefix or by pattern is how authorization codes end up delivered to
  somebody else's path on the same host.
  -}
  }
  deriving stock (Show, Eq)

instance FromJSON OidcClient where
  parseJSON = withObject "OidcClient" \o -> do
    cid <- o .: "id"
    secret <- o .: "secret"
    mName <- o .:? "name"
    uris <- o .: "redirectUris"
    pure $ OidcClient cid secret (fromMaybe cid mName) uris

{- | The configured clients, or why the configuration could not be read.

An empty list is the normal, quiet case: it means this deployment was not told
about any relying parties, and the endpoints answer 404 rather than existing as
an authorization server nobody asked for.
-}
parseClients :: Text -> Either Text [OidcClient]
parseClients raw
  | T.null (T.strip raw) = Right []
  | otherwise = first toText $ eitherDecodeStrict' (encodeUtf8 raw)

lookupClient :: Text -> [OidcClient] -> Maybe OidcClient
lookupClient cid = find ((== cid) . oidcClientId)

redirectUriAllowed :: Text -> OidcClient -> Bool
redirectUriAllowed uri = elem uri . oidcClientRedirectUris

{- | The RSA private key the id tokens are signed with, as a JWK.

A JWK rather than a PEM so that the key id travels with the key: a relying party
fetches @\/oauth2\/jwks@, and if the day comes to rotate, both keys can be
published while tokens signed by the old one are still alive.

@scripts\/gen-oidc-key.sh@ writes one.
-}
loadSigningKey :: Text -> Either Text JWK
loadSigningKey raw
  | T.null (T.strip raw) = Left "no signing key configured"
  | otherwise = first toText $ eitherDecodeStrict' (encodeUtf8 raw)

{- | The public half, as a JWKS document.

'asPublicKey' is what keeps the private exponents out of it; a provider that
publishes its signing key has published the ability to be it.
-}
publicJwks :: JWK -> Value
publicJwks signingKey = object ["keys" .= maybe [] one (view asPublicKey signingKey)]

-- | Claims beside the registered ones. See 'signIdToken'.
data WithExtras = WithExtras
  { extrasClaims :: ClaimsSet
  , extrasOther :: KM.KeyMap Value
  }

instance HasClaimsSet WithExtras where
  claimsSet f s = fmap (\c -> s {extrasClaims = c}) (f (extrasClaims s))

instance ToJSON WithExtras where
  toJSON s = case toJSON (extrasClaims s) of
    -- Left-biased, so a registered claim can never be overwritten by one of
    -- ours: `sub` means what this module says it means, not what a profile
    -- field happens to be called.
    Object o -> Object (o <> extrasOther s)
    v -> v

instance FromJSON WithExtras where
  parseJSON = withObject "WithExtras" \o ->
    WithExtras <$> parseJSON (Object o) <*> pure o

{- | An id token: who signed in, to which client, and when it stops being true.

The extra claims are the profile. @nickname@ and @preferred_username@ both carry
@users.username@ because which one a client reads is the client's business --
Forgejo's @USERNAME = nickname@ reads the first.
-}
signIdToken
  :: MonadIO m
  => JWK
  -> Text
  -- ^ issuer
  -> Text
  -- ^ audience: the client id
  -> Text
  -- ^ subject: the user's id, stable for the life of the account
  -> Maybe Text
  -- ^ the nonce the client sent, echoed back when it did
  -> KM.KeyMap Value
  -- ^ profile claims
  -> m (Either Text Text)
signIdToken signingKey issuer audience subject mNonce profile = liftIO do
  -- Whole seconds. A NumericDate carries whatever precision the UTCTime had, so
  -- an unrounded `getCurrentTime` writes `"exp": 1796517932.682186` -- legal
  -- JSON, legal NumericDate, and rejected out of hand by a verifier that reads
  -- the field into an integer, which many do.
  now <- truncateToSecond <$> getCurrentTime
  let
    registered =
      emptyClaimsSet
        & (claimIss ?~ fromString (toString issuer))
        & (claimAud ?~ Audience [fromString (toString audience)])
        & (claimSub ?~ fromString (toString subject))
        & (claimIat ?~ NumericDate now)
        & (claimExp ?~ NumericDate (addUTCTime idTokenTtl now))
    extras = maybe profile (\n -> KM.insert "nonce" (String n) profile) mNonce
    -- The key id travels in the header as well as in the JWKS, so a rotation
    -- can publish both keys and have a verifier pick the right one.
    jwsHeader =
      newJWSHeaderProtected RS256
        & kid
        .~ fmap (HeaderParam RequiredProtection) (view jwkKid signingKey)
  res <- runJOSE $ signJWT signingKey jwsHeader (WithExtras registered extras)
  pure case res of
    Left (err :: JWTError) -> Left (show err)
    Right tkn -> Right $ TL.toStrict $ TL.decodeUtf8 $ encodeCompact tkn

-- | A time with its fraction dropped, for a claim that is read as an integer.
truncateToSecond :: UTCTime -> UTCTime
truncateToSecond t =
  t {utctDayTime = fromIntegral (floor (utctDayTime t) :: Integer)}

{- | 32 random bytes, base64url: an authorization code or an access token.

The same construction as 'Auth.ApiKey.mintKey' and for the same reasons -- two
version-4 UUIDs are 244 bits out of the system CSPRNG with no new dependency --
but without the recognisable tag. A tag helps a person identify a credential
they are holding; nobody holds one of these long enough to look at it.
-}
mintSecret :: MonadIO m => m Text
mintSecret = do
  left <- liftIO UUID.nextRandom
  right <- liftIO UUID.nextRandom
  pure . decodeUtf8 . B64URL.encodeUnpadded $ raw left <> raw right
 where
  raw = BSL.toStrict . UUID.toByteString

{- | PKCE S256: @base64url(sha256(verifier))@, unpadded.

Required of every authorization request rather than offered. The flow this
serves is a browser redirect, which means the code crosses a URL bar, a referrer
and whatever sits in between; without a challenge, anything that sees it once
can spend it.
-}
s256Challenge :: Text -> Text
s256Challenge = decodeUtf8 . B64URL.encodeUnpadded . SHA256.hash . encodeUtf8

grantKindCode :: Text
grantKindCode = "code"

grantKindAccess :: Text
grantKindAccess = "access"

{- | How long an authorization code is worth anything.

Two minutes: long enough for a redirect and a token exchange over a bad
connection, short enough that one left in a log is already useless.
-}
codeTtl :: NominalDiffTime
codeTtl = 120

{- | How long the access token lasts.

Five minutes, because it has exactly one job: let the client read
@\/oauth2\/userinfo@ once, immediately after the exchange. It is not a session.
-}
accessTokenTtl :: NominalDiffTime
accessTokenTtl = 300

idTokenTtl :: NominalDiffTime
idTokenTtl = 300

scopeOpenid :: Text
scopeOpenid = "openid"

-- | Everything a client may ask for. Anything else in the request is ignored.
supportedScopes :: [Text]
supportedScopes = [scopeOpenid, "profile", "email"]

parseScopeParam :: Text -> [Text]
parseScopeParam = ordNub . filter (`elem` supportedScopes) . T.words
