{-# LANGUAGE TemplateHaskell #-}

{- | The OpenID Connect provider: the endpoints a relying party talks to.

The shape of a login, in order:

1. The relying party sends the browser to @GET \/oauth2\/authorize@. That
   validates the request against the configured client and then __redirects to
   the frontend__ at @\/sso\/consent@, carrying the query string unchanged.
2. The frontend is where the person actually is. It is already authenticated the
   ordinary way -- it holds the account's own token -- so it asks
   @GET \/api\/v1\/oauth2\/consent@ what is being requested, shows it, and on
   approval calls @POST@ on the same route, which mints the authorization code
   and hands back the URL to go to.
3. The relying party exchanges that code at @POST \/oauth2\/token@, with its
   secret and the PKCE verifier, for an id token and an access token.
4. It may then read @GET \/oauth2\/userinfo@ once with that access token.

Why the consent screen is a frontend route rather than HTML from here: this
server has no HTML, no session cookie of its own and no login form -- the
browser's credential is a token the frontend holds. Rendering a page here would
mean inventing a second way to be logged in, which is the one thing an
authorization server must not have two of.

Nothing in this module trusts a @redirect_uri@ it has not matched, exactly,
against the client's configured list before sending anything to it. An error
that happens before that match is an error page here, not a redirect: a
redirect to an unvalidated URI is how a code ends up somewhere else.
-}
module Api.Handler.OAuth2 (
  getOpenIdConfigurationR,
  getOAuth2JwksR,
  getOAuth2AuthorizeR,
  postOAuth2TokenR,
  getOAuth2UserInfoR,
  getApiV1OAuth2ConsentR,
  postApiV1OAuth2ConsentR,
) where

import Auth.OIDC
import Auth.OIDC.Handle (accountHandle)
import Control.Monad.Trans.Except (throwE)
import Crypto.JWT (JWK)
import Data.Aeson (withObject)
import Data.Aeson.KeyMap qualified as KM
import Data.ByteString qualified as BS
import Data.ByteString.Base64 qualified as B64
import Data.Text qualified as T
import Data.Time.Clock
import Database.Persist.Sql (fromSqlKey)
import Import hiding ((==.))
import Import qualified as P
import Network.HTTP.Types (Status, status302, status400, status401, status403, status500)
import Network.HTTP.Types.URI (urlEncode)
import Network.Wai qualified as W

-- * The provider, or no provider at all

data Provider = Provider
  { providerIssuer :: Text
  , providerKey :: JWK
  , providerClients :: [OidcClient]
  }

{- | Every endpoint starts here.

No key or no clients means this deployment is not an authorization server, and
then the endpoints do not exist: a 404, not a 501, because something that cannot
answer an authorization request should not advertise that it might. A key that is
configured but unreadable is the other case entirely -- that is a broken
deployment, and it says so.
-}
requireProvider :: Handler Provider
requireProvider = do
  settings <- getsYesod appSettings
  let clients = appOidcClients settings
  rawKey <- maybe notFound pure (appOidcSigningKey settings)
  when (null clients) notFound
  case loadSigningKey rawKey of
    Left err -> do
      $(logWarn) $ "oidc-signing-key is not a readable JWK: " <> err
      sendStatusJSON status500 $ object ["error" .= ("server_error" :: Text)]
    Right jwk -> pure $ Provider (appOidcIssuer settings) jwk clients

-- * Discovery and keys

{- | The discovery document, at the one path a client looks for it.

Everything a relying party needs to configure itself, which is the point: the
Forgejo side of this is one @--auto-discover-url@ rather than six endpoints
typed in by hand and one of them wrong.
-}
getOpenIdConfigurationR :: Handler Value
getOpenIdConfigurationR = do
  provider <- requireProvider
  let iss = providerIssuer provider
  pure
    $ object
      [ "issuer" .= iss
      , "authorization_endpoint" .= (iss <> "/oauth2/authorize")
      , "token_endpoint" .= (iss <> "/oauth2/token")
      , "userinfo_endpoint" .= (iss <> "/oauth2/userinfo")
      , "jwks_uri" .= (iss <> "/oauth2/jwks")
      , "response_types_supported" .= (["code"] :: [Text])
      , "response_modes_supported" .= (["query"] :: [Text])
      , "grant_types_supported" .= (["authorization_code"] :: [Text])
      , "subject_types_supported" .= (["public"] :: [Text])
      , "id_token_signing_alg_values_supported" .= (["RS256"] :: [Text])
      , "scopes_supported" .= supportedScopes
      , "claims_supported"
          .= ( [ "sub"
               , "iss"
               , "aud"
               , "exp"
               , "iat"
               , "nonce"
               , "name"
               , "nickname"
               , "preferred_username"
               , "email"
               , "email_verified"
               , "groups"
               , "forgejo"
               ]
                 :: [Text]
             )
      , "token_endpoint_auth_methods_supported"
          .= (["client_secret_basic", "client_secret_post"] :: [Text])
      , -- Required, not merely supported: see 'Auth.OIDC.s256Challenge'.
        "code_challenge_methods_supported" .= (["S256"] :: [Text])
      ]

getOAuth2JwksR :: Handler Value
getOAuth2JwksR = publicJwks . providerKey <$> requireProvider

-- * The authorization request

{- | What a client asked for, once it has been found to make sense.

'authRequestClient' is the configured client and 'authRequestRedirectUri' has
already been matched against its list, so anything holding one of these may
redirect.
-}
data AuthRequest = AuthRequest
  { authRequestClient :: OidcClient
  , authRequestRedirectUri :: Text
  , authRequestScopes :: [Text]
  , authRequestState :: Maybe Text
  , authRequestNonce :: Maybe Text
  , authRequestChallenge :: Text
  }

{- | Read an authorization request out of a parameter lookup.

The same validation serves the browser redirect and the frontend's two calls, so
it is written once over a lookup function rather than three times over three
request shapes.

'Left' is a message for a person, because every one of these is a configuration
mistake on the relying party's side -- a wrong redirect URI, a missing
challenge -- and the person who can fix it is the one looking at the screen.
-}
readAuthRequest
  :: Monad m => (Text -> m (Maybe Text)) -> [OidcClient] -> m (Either Text AuthRequest)
readAuthRequest param clients = runExceptT do
  clientId <- required "client_id"
  redirectUri <- required "redirect_uri"
  client <-
    maybe (throwE $ "unknown client_id: " <> clientId) pure
      $ lookupClient clientId clients
  unless (redirectUriAllowed redirectUri client)
    $ throwE
    $ "redirect_uri is not one this client registered: "
    <> redirectUri
  responseType <- lift (param "response_type")
  case responseType of
    Just "code" -> pure ()
    Just other -> throwE $ "unsupported response_type: " <> other
    Nothing -> throwE "response_type is required, and must be `code`"
  method <- lift (param "code_challenge_method")
  case method of
    Just "S256" -> pure ()
    Just other -> throwE $ "unsupported code_challenge_method: " <> other
    Nothing -> throwE "code_challenge_method is required, and must be `S256`"
  challenge <- required "code_challenge"
  scopes <- maybe [] parseScopeParam <$> lift (param "scope")
  unless (scopeOpenid `elem` scopes)
    $ throwE "the `openid` scope is required"
  -- `state` and `nonce` would shadow Control.Monad.State.Class.state and
  -- Crypto.JWT's nonce, both of which Import brings in.
  mState <- lift (param "state")
  mNonce <- lift (param "nonce")
  pure
    AuthRequest
      { authRequestClient = client
      , authRequestRedirectUri = redirectUri
      , authRequestScopes = scopes
      , authRequestState = mState
      , authRequestNonce = mNonce
      , authRequestChallenge = challenge
      }
 where
  required name =
    lift (param name) >>= \case
      Just v | not (T.null v) -> pure v
      _ -> throwE $ name <> " is required"

{- | Where the browser lands first, and the only thing here that is not JSON.

It validates and then gets out of the way: the person has to be asked, and the
frontend is where asking happens, so this hands the whole query string over
untouched and lets @\/sso\/consent@ read it again through the API.
-}
getOAuth2AuthorizeR :: Handler ()
getOAuth2AuthorizeR = do
  provider <- requireProvider
  result <- readAuthRequest lookupGetParam (providerClients provider)
  case result of
    Left err ->
      sendStatusJSON status400
        $ object ["error" .= ("invalid_request" :: Text), "error_description" .= err]
    Right _ -> do
      query <- decodeUtf8 . W.rawQueryString <$> waiRequest
      -- `/#/` because the frontend's router is hash-based
      -- (createWebHashHistory), so the route is in the fragment and the query
      -- with it. A path redirect would land on the SPA's index and show the
      -- home page.
      --
      -- 302 rather than Yesod's default 303: it is what RFC 6749 names and
      -- what every other authorization server sends, and a relying party's
      -- conformance tests have been known to check.
      redirectWith status302 ("/#/sso/consent" <> query :: Text)

-- * The consent screen's own two endpoints

{- | Whether this account may sign in to a relying party at all.

The gate is here rather than in the relying party because this is the server
that knows who people are. Reading the forge needs no account, so the only thing
an account grants is the ability to write -- and that is worth a decision.
-}
eligibility :: User -> Handler (Maybe Text)
eligibility user = do
  required <- getsYesod (appOidcRequiredFeature . appSettings)
  pure case required of
    Nothing -> Nothing
    Just feature
      | feature `elem` featureWords -> Nothing
      | otherwise ->
          Just
            $ "This account is not set up for single sign-on yet. Ask for the `"
            <> feature
            <> "` feature to be added to it."
 where
  featureWords = T.words $ T.map (\c -> if c == ',' then ' ' else c) (userFeatures user)

{- | What the consent screen shows.

It answers for a bad request too, with the reason, rather than 400ing: the
person is looking at a page that redirected them here, and "unknown client_id"
on screen is how a misconfigured relying party gets fixed.
-}
getApiV1OAuth2ConsentR :: Handler Value
getApiV1OAuth2ConsentR = do
  provider <- requireProvider
  userId <- getRequestUserId
  user <- runDB $ get404 userId
  result <- readAuthRequest lookupGetParam (providerClients provider)
  case result of
    Left err -> pure $ object ["ok" .= False, "error" .= err]
    Right req -> do
      mReason <- eligibility user
      pure
        $ object
          [ "ok" .= True
          , "clientName" .= oidcClientName (authRequestClient req)
          , "scopes" .= authRequestScopes req
          , "username" .= userUsername user
          , "email" .= userEmail user
          , "admin" .= userAdmin user
          , "eligible" .= isNothing mReason
          , "ineligibleReason" .= mReason
          , -- Declining is an answer the relying party is owed, so it gets the
            -- same shape as approval: a URL the browser is sent to. Built here
            -- because the redirect URI has been matched here -- the screen
            -- should not be assembling a redirect out of its own query string.
            "cancelUrl"
              .= redirectBackTo
                (authRequestRedirectUri req)
                ( ("error", "access_denied")
                    : maybe [] (\st -> [("state", st)]) (authRequestState req)
                )
          ]

-- | The approval, as the frontend sends it: the same parameters, in a body.
newtype Approval = Approval (KM.KeyMap Value)

instance FromJSON Approval where
  parseJSON = withObject "Approval" (pure . Approval)

{- | Approved: mint the code and say where to go.

The frontend navigates to the returned URL rather than this endpoint
redirecting, because the call that carries the account's token is an
@XMLHttpRequest@ and a 302 in answer to one is followed by the browser without
the page ever learning where it went.
-}
postApiV1OAuth2ConsentR :: Handler Value
postApiV1OAuth2ConsentR = do
  provider <- requireProvider
  userId <- getRequestUserId
  user <- runDB $ get404 userId
  Approval params <- requireCheckJsonBody
  let param name = pure (KM.lookup (fromString (toString name)) params >>= textOf)
  result <- readAuthRequest param (providerClients provider)
  req <- case result of
    Left err ->
      sendStatusJSON status400
        $ object ["error" .= ("invalid_request" :: Text), "error_description" .= err]
    Right req -> pure req
  eligibility user >>= \case
    Just reason ->
      sendStatusJSON status403
        $ object ["error" .= ("access_denied" :: Text), "error_description" .= reason]
    Nothing -> pure ()
  now <- liftIO getCurrentTime
  code <- mintSecret
  runDB
    $ P.insert_
      Oauth2Grant
        { oauth2GrantKind = grantKindCode
        , oauth2GrantDigest = digestOf code
        , oauth2GrantClientId = oidcClientId (authRequestClient req)
        , oauth2GrantUserId = userId
        , oauth2GrantScopes = T.unwords (authRequestScopes req)
        , oauth2GrantRedirectUri = Just (authRequestRedirectUri req)
        , oauth2GrantNonce = authRequestNonce req
        , oauth2GrantCodeChallenge = Just (authRequestChallenge req)
        , oauth2GrantExpiresAt = addUTCTime codeTtl now
        , oauth2GrantUsedAt = Nothing
        , oauth2GrantCreatedAt = now
        }
  pure
    $ object
      [ "redirectTo"
          .= redirectBackTo
            (authRequestRedirectUri req)
            (("code", code) : maybe [] (\st -> [("state", st)]) (authRequestState req))
      ]

textOf :: Value -> Maybe Text
textOf = \case
  String t -> Just t
  _ -> Nothing

{- | A redirect back to the relying party, with the parameters appended.

Appended by hand rather than through a URI library because the registered URI is
an exact string that has to come back unaltered: parsing and re-rendering one is
how a redirect stops matching what the client registered.
-}
redirectBackTo :: Text -> [(Text, Text)] -> Text
redirectBackTo uri params = uri <> separator <> T.intercalate "&" (map pair params)
 where
  separator = if "?" `T.isInfixOf` uri then "&" else "?"
  pair (k, v) = k <> "=" <> decodeUtf8 (urlEncode True (encodeUtf8 v))

-- * The token exchange

{- | A short, uniform refusal.

Every one of these is an @error@ and an @error_description@ with a status, which
is what a client is written to read; a Yesod 400 page is not.
-}
oauthError :: Status -> Text -> Text -> Handler a
oauthError st code description =
  sendStatusJSON st $ object ["error" .= code, "error_description" .= description]

requiredPost :: Text -> Handler Text
requiredPost name =
  lookupPostParam name >>= \case
    Just v | not (T.null v) -> pure v
    _ -> oauthError status400 "invalid_request" (name <> " is required")

{- | The client's own credentials, by either of the two methods we advertise.

@client_secret_basic@ first because it is what most libraries do by default, and
@client_secret_post@ because Forgejo's is one of the ones that does not.
-}
clientCredentials :: Handler (Text, Text)
clientCredentials = do
  mHeader <- lookupHeader "Authorization"
  case mHeader >>= basicCredentials of
    Just pair -> pure pair
    Nothing -> do
      cid <- requiredPost "client_id"
      secret <- requiredPost "client_secret"
      pure (cid, secret)
 where
  basicCredentials raw = do
    let (scheme, rest) = BS.break (== 32) raw
    guard (BS.map toLowerByte scheme == "basic")
    decoded <- rightToMaybe . B64.decode $ BS.dropWhile (== 32) rest
    let (cid, colonSecret) = BS.break (== 58) decoded
    secret <- BS.stripPrefix ":" colonSecret
    pure (decodeUtf8 cid, decodeUtf8 secret)
  toLowerByte b = if b >= 65 && b <= 90 then b + 32 else b

{- | Code for tokens.

The checks, in the order they matter: the client is who it says it is, the code
exists, it has not been spent, it has not expired, it was issued to this client,
it is being redeemed against the same redirect URI it was issued for, and the
PKCE verifier hashes to the challenge that came with it. A failure of any of
them is @invalid_grant@ with no detail about which -- the client cannot act on
the difference, and an attacker can.
-}
postOAuth2TokenR :: Handler Value
postOAuth2TokenR = do
  provider <- requireProvider
  addHeader "Cache-Control" "no-store"
  grantType <- fromMaybe "" <$> lookupPostParam "grant_type"
  unless (grantType == "authorization_code")
    $ oauthError status400 "unsupported_grant_type" "only authorization_code is supported"
  (clientId, clientSecret) <- clientCredentials
  client <-
    maybe (oauthError status401 "invalid_client" "unknown client") pure
      $ lookupClient clientId (providerClients provider)
  -- Compared as digests so the comparison is over two equal-length hex strings
  -- rather than over the secret itself.
  unless (digestOf clientSecret == digestOf (oidcClientSecret client))
    $ oauthError status401 "invalid_client" "client authentication failed"
  code <- requiredPost "code"
  redirectUri <- requiredPost "redirect_uri"
  verifier <- requiredPost "code_verifier"
  now <- liftIO getCurrentTime

  -- Expired rows are swept here rather than by a job: the exchange is the one
  -- moment this table is certainly being written anyway, and an hour's grace
  -- keeps a replayed code visible for as long as it is worth seeing.
  runDB $ P.deleteWhere [Oauth2GrantExpiresAt P.<. addUTCTime (-3600) now]

  mGrant <- runDB $ P.getBy (UniqueOauth2GrantDigest (digestOf code))
  Entity grantId grant <- maybe badGrant pure mGrant
  when (oauth2GrantKind grant /= grantKindCode) badGrant
  when (isJust (oauth2GrantUsedAt grant)) badGrant
  when (oauth2GrantExpiresAt grant <= now) badGrant
  when (oauth2GrantClientId grant /= clientId) badGrant
  unless (oauth2GrantRedirectUri grant == Just redirectUri) badGrant
  unless (oauth2GrantCodeChallenge grant == Just (s256Challenge verifier)) badGrant

  user <- runDB $ get404 (oauth2GrantUserId grant)
  let
    scopes = T.words (oauth2GrantScopes grant)
    claims = profileClaims scopes (oauth2GrantUserId grant) user
  signed <-
    signIdToken
      (providerKey provider)
      (providerIssuer provider)
      clientId
      (subjectOf (oauth2GrantUserId grant))
      (oauth2GrantNonce grant)
      claims
  idToken <- case signed of
    Left err -> do
      $(logWarn) $ "could not sign an id token: " <> err
      oauthError status500 "server_error" "the id token could not be signed"
    Right t -> pure t

  accessToken <- mintSecret
  runDB do
    P.update grantId [Oauth2GrantUsedAt P.=. Just now]
    P.insert_
      Oauth2Grant
        { oauth2GrantKind = grantKindAccess
        , oauth2GrantDigest = digestOf accessToken
        , oauth2GrantClientId = clientId
        , oauth2GrantUserId = oauth2GrantUserId grant
        , oauth2GrantScopes = oauth2GrantScopes grant
        , oauth2GrantRedirectUri = Nothing
        , oauth2GrantNonce = Nothing
        , oauth2GrantCodeChallenge = Nothing
        , oauth2GrantExpiresAt = addUTCTime accessTokenTtl now
        , oauth2GrantUsedAt = Nothing
        , oauth2GrantCreatedAt = now
        }
  pure
    $ object
      [ "access_token" .= accessToken
      , "token_type" .= ("Bearer" :: Text)
      , "expires_in" .= (round accessTokenTtl :: Int)
      , "id_token" .= idToken
      , "scope" .= T.unwords scopes
      ]
 where
  badGrant = oauthError status400 "invalid_grant" "the authorization code is not valid"

-- * Who the token belongs to

{- | The profile, as claims.

One function for both the id token and @\/oauth2\/userinfo@, so the two can
never disagree about who someone is.

@nickname@ and @preferred_username@ are both 'forgejoHandle', not the raw
@users.username@: which of them a relying party reads is its business, and
Forgejo's @USERNAME = nickname@ reads the first. @name@ is the game username
itself, which Forgejo keeps as a full name, where anything is allowed.

@email_verified@ is @false@ because this server does not verify email addresses
-- there is no such column on @users@ -- and saying otherwise would be a lie a
relying party might act on. It is also why account linking by email must stay
off at the Forgejo end; @docs\/self-hosted-forge.md@ says so where it is
configured.
-}
profileClaims :: [Text] -> UserId -> User -> KM.KeyMap Value
profileClaims scopes userId user =
  KM.fromList
    $ [("sub", String (subjectOf userId))]
    <> (if "profile" `elem` scopes then profile else [])
    <> (if "email" `elem` scopes then emailClaims else [])
    <> groupClaims
 where
  handle = forgejoHandle userId user
  profile =
    [ ("name", String (userUsername user))
    , ("nickname", String handle)
    , ("preferred_username", String handle)
    ]
  emailClaims =
    [ ("email", String (userEmail user))
    , ("email_verified", Bool False)
    ]
  -- Always present, in both shapes a relying party might be configured to
  -- read: a claim that is only there for administrators cannot be used as a
  -- required claim, and one that is only a list cannot be used as a scalar.
  groupClaims =
    [ ("forgejo", String (if userAdmin user then "admin" else "user"))
    , ("groups", toJSON ([if userAdmin user then "admin" else "user"] :: [Text]))
    ]

{- | An account name a relying party can actually create.

'accountHandle' transliterates: the game username when it is already ASCII the
relying party can take, and otherwise Latin for it, carrying the account id so
that no two names can derive the same handle -- @푸른이@ is @pureuni-57@,
and @user-57@ is a name it can make nothing of at all.

Creation is the only thing that reads this -- a returning login is matched on
@sub@ -- so no handle that already exists can move.
-}
forgejoHandle :: UserId -> User -> Text
forgejoHandle userId user = accountHandle (subjectOf userId) (userUsername user)

-- | Stable for the life of the account, which is what a subject has to be.
subjectOf :: UserId -> Text
subjectOf = show . fromSqlKey

{- | The profile, for a client holding an access token.

One lookup by digest, and the row's own expiry: there is no JWT to verify
because nothing here issued one for this purpose. A token that has been spent is
not rejected -- reading a profile twice is harmless -- but an expired one is.
-}
getOAuth2UserInfoR :: Handler Value
getOAuth2UserInfoR = do
  _ <- requireProvider
  token <- bearerToken
  now <- liftIO getCurrentTime
  mGrant <- runDB $ P.getBy (UniqueOauth2GrantDigest (digestOf token))
  Entity _ grant <- maybe badToken pure mGrant
  when (oauth2GrantKind grant /= grantKindAccess) badToken
  when (oauth2GrantExpiresAt grant <= now) badToken
  user <- runDB $ get404 (oauth2GrantUserId grant)
  pure . Object $ profileClaims (T.words (oauth2GrantScopes grant)) (oauth2GrantUserId grant) user
 where
  badToken = oauthError status401 "invalid_token" "the access token is not valid"

bearerToken :: Handler Text
bearerToken =
  lookupHeader "Authorization" >>= \case
    Just raw
      | Just rest <- BS.stripPrefix "Bearer " raw -> pure (decodeUtf8 rest)
      | Just rest <- BS.stripPrefix "bearer " raw -> pure (decodeUtf8 rest)
    _ -> oauthError status401 "invalid_token" "a Bearer access token is required"
