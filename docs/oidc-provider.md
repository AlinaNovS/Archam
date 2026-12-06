# The app as an OpenID Connect provider

`arkhamhorror.app` can sign people in to other things with their game account.
It exists for one relying party — the forge at `git.arkhamhorror.app`, see
[the self-hosted forge](./self-hosted-forge.md) — but nothing about it is
specific to that one.

The code is `Api.Handler.OAuth2` (the endpoints) and `Auth.OIDC` (clients, the
signing key, the id token). The consent screen is a route of the frontend,
`frontend/src/views/SsoConsent.vue`.

## It is off unless you configure it

No signing key, or no clients, and **every endpoint 404s** — discovery
included. A deployment that cannot answer an authorization request should not
advertise that it might, and development, the offline package and every Docker
install are in that state by default.

| setting | env | |
| --- | --- | --- |
| `oidc-issuer` | `OIDC_ISSUER` | the origin tokens are issued by; defaults to `https://arkhamhorror.app`, or `http://localhost:8080` in development |
| `oidc-signing-key` | `OIDC_SIGNING_KEY` | an RSA private key, as a JWK |
| `oidc-clients` | `OIDC_CLIENTS` | a JSON array of relying parties |
| `oidc-required-feature` | `OIDC_REQUIRED_FEATURE` | a word that must be in `users.features` to sign in anywhere; unset means every account may |

A key:

```
scripts/gen-oidc-key.sh            # kid defaults to today's date
scripts/gen-oidc-key.sh 2026-12    # or name it yourself
```

That prints an RSA private JWK on stdout. It belongs in terraform's
`app_secrets`, or in an environment variable — never in this repository.

A client:

```json
[
  {
    "id": "forgejo",
    "secret": "<48 random characters>",
    "name": "The forge",
    "redirectUris": ["https://git.arkhamhorror.app/user/oauth2/arkhamhorror/callback"]
  }
]
```

Clients are **configured, not registered**: there is no dynamic registration
endpoint and no table of client records, because this server has one relying
party and the way to add another is a deploy. `redirectUris` are compared as
exact strings — no prefix matching, no wildcards — so they must be written
character for character as the relying party has them.

Note that an environment variable is parsed as YAML before the settings parser
sees it, so `OIDC_CLIENTS` may be given as the JSON above without quoting it as
a string, and so may the JWK.

## The endpoints

| | |
| --- | --- |
| `GET /.well-known/openid-configuration` | discovery; a relying party needs only this URL |
| `GET /oauth2/jwks` | the public half of the signing key |
| `GET /oauth2/authorize` | validates the request, then 302s to the consent screen |
| `POST /oauth2/token` | the code exchange |
| `GET /oauth2/userinfo` | the profile, for a client holding an access token |
| `GET,POST /api/v1/oauth2/consent` | what the consent screen itself calls |

They are at the root rather than under `/api` because a relying party builds
them out of the issuer. `prod.nginxconf` and `frontend/vite.config.js` both
proxy them to the backend; the consent screen is **not** among them, being a
route of the SPA.

## How a sign-in goes

1. The relying party sends the browser to `GET /oauth2/authorize`. That checks
   the client and the redirect URI **before anything else**, and then redirects
   to `/#/sso/consent` with the query string untouched. (`/#/` because the
   frontend router is hash-based.)
2. The consent screen is `requiresAuth`, so a visitor who is not signed in goes
   through the ordinary sign-in page and comes back by `nextUrl`. This is the
   whole reason the screen lives in the frontend: the browser's credential here
   is a token the app holds, and an authorization server must not have a second
   way to be logged in.
3. It calls `GET /api/v1/oauth2/consent` to find out what is being asked, shows
   it, and on approval `POST`s the same parameters back. That mints the
   authorization code and answers with the URL to go to; the page navigates
   there. Declining navigates to a `cancelUrl` the server built, which carries
   `error=access_denied` back to the relying party.
4. The relying party exchanges the code at `POST /oauth2/token`, with its
   secret and the PKCE verifier, for an id token and an access token.
5. It may then read `GET /oauth2/userinfo` with that access token.

Neither the approval nor the refusal builds a URL in the browser: both navigate
to an address the server returned, because the server is the side that has
matched the redirect URI against what the client registered.

## The claims

`sub` is the account's database id, as a string. It never changes, which is the
one thing a subject has to do — a username can be edited, an email can be
changed, and a relying party that keyed on either would lose the account.

| claim | scope | from |
| --- | --- | --- |
| `sub` | always | `users.id` |
| `name`, `nickname`, `preferred_username` | `profile` | `users.username` |
| `email` | `email` | `users.email` |
| `email_verified` | `email` | always `false` |
| `forgejo` | always | `"admin"` for `users.admin`, otherwise `"user"` |
| `groups` | always | the same value, as a one-element list |
| `nonce` | id token only | echoed from the request |

`email_verified` is `false` because this server does not verify email addresses
— there is no such column on `users`, and the truthful answer is the one that
keeps a relying party from trusting it. It is why account linking by email must
stay **off** at the Forgejo end.

`forgejo` and `groups` carry the same thing in the two shapes a relying party
might be configured to read: a claim that only appears for administrators
cannot be used as a required claim, and one that is only ever a list cannot be
used as a scalar.

## What it deliberately does not do

- **No refresh tokens.** An access token lives five minutes and reads one
  thing, a profile. A relying party that wants to know whether someone is still
  a user can ask again, through a sign-in the person can see.
- **PKCE is required**, S256 only, for the confidential client as much as for a
  public one. It costs the relying party nothing and takes a stolen code off
  the table.
- **No consent memory.** The screen is shown every time. It is one click, it is
  the only place a person is told what is being shared, and remembering an
  answer is a thing to get wrong.
- **One table for codes and tokens.** `oauth2_grants` stores the SHA-256 digest
  of each, never the value, so a database copy cannot be used to sign in as
  anyone. A row is marked used rather than deleted, which is what makes a
  replayed code a refusal instead of a mystery; expired rows are swept at the
  next exchange.
- **No sign-out propagation.** Signing out of the game does not sign anyone out
  of the forge, and this server has no back-channel logout.

## Eligibility

`oidc-required-feature` names a word that must appear in `users.features`
before an account may sign in to a relying party at all. The gate is here
rather than at the relying party because this is the server that knows who
people are.

Reading the forge needs no account, so what an account grants is the ability to
write — and that is worth a decision. Leaving the setting unset lets every
account in, which is the right starting point for an invite-only forge and the
wrong one the moment the forge accepts pull requests from strangers.

## Rotating the key

Generate a new one with a new `kid` and swap `OIDC_SIGNING_KEY`. Tokens signed
by the old key stay valid for their five minutes and then stop; the `kid`
travels in both the JWS header and the JWKS, so a relying party that cached the
old key set fetches the new one when it sees an unfamiliar `kid`.

Publishing both keys at once is not supported — the setting holds one key. For
a forge whose tokens live five minutes, the gap is five minutes.

## The table has to exist first

`oauth2_grants` is a `persistLowerCase` entity, and this project does not
auto-migrate — `runMigration migrateAll` is commented out in
`Application.hs`, and sqitch is present but is not what deploys. So a new
deployment needs `migrations/deploy/oauth2_grants.sql` applied by hand:

```
DATABASE_URL=$(awk -F\" '/^database_url[[:space:]]*=/ {print $2; exit}' terraform/terraform.tfvars)
psql "$DATABASE_URL" -X -v ON_ERROR_STOP=1 -f migrations/deploy/oauth2_grants.sql
```

Worth knowing what it looks like when that is forgotten, because nothing says
"migration": discovery answers, `/oauth2/authorize` redirects, the consent
screen loads and shows the right application — and then approving it fails with
"Could not complete the sign-in", because the screen has no error description to
show. The server's own log is where the answer is:

```
[Error#yesod-core] SqlError {sqlState = "42P01",
  sqlErrorMsg = "relation \"oauth2_grants\" does not exist"}
POST /api/v1/oauth2/consent  500
```

Everything up to the authorization code is read-only, which is exactly why the
flow gets so far before falling over.

## Checking it works

With the provider configured, the flow can be driven end to end with nothing
but `curl` and the discovery document. The things worth asserting, in the order
they matter:

- an unregistered `redirect_uri` is a 400 and **not** a redirect;
- the state comes back byte for byte;
- the id token verifies against the published JWKS, and `exp`/`iat` are whole
  seconds (a fractional `exp` is legal JSON and is rejected by half the
  libraries that read it);
- a code cannot be used twice, with the wrong verifier, from another client, or
  against a different redirect URI;
- `refresh_token` is refused as an unsupported grant.
