# The self-hosted forge

`git.arkhamhorror.app` — Forgejo on a DigitalOcean Kubernetes cluster of its
own, holding the repository and (optionally) the container images.

Terraform lives in `terraform/forgejo/`. It is a **separate root module with its
own state**, on purpose: the repository is where a deploy comes from, so it must
not share a lifecycle with the thing it deploys. `terraform/` can be planned,
applied or destroyed — which `scripts/app-shutdown.sh` exists to do — without
this being in the blast radius, and the same in reverse.

## What it creates

| | |
| --- | --- |
| `arkham-forge-vpc` | its own VPC (10.30.0.0/16) |
| `arkham-forge-doks` | 1 × `s-2vcpu-4gb`, auto-upgrade on, Sunday 06:00 |
| one load balancer | classic (`REGIONAL`): 443 (TLS terminated, Let's Encrypt via DO), 80 redirecting to it, **and** 22 together |
| one block volume | 20Gi, `helm.sh/resource-policy: keep` |
| an A record | `git` in the `arkhamhorror.app` zone |

Roughly a node plus a load balancer per month at current DO prices, and nothing
else: Forgejo runs on **SQLite on its own volume** by default, so there is no
managed Postgres unless you ask for one with `database_url`. For a forge this
size that is the right answer — one file, inside what `forgejo dump` already
backs up.

Three ports ride one Service (`service.http.extraPorts`), which is why git over
SSH costs no second load balancer: 443 terminates TLS with a DO-managed Let's
Encrypt certificate, 80 exists only to be redirected to it, and 22 is TCP
straight through.

That depends on the balancer being a **classic** one, which is why
`do-loadbalancer-type` is pinned to `REGIONAL`. DigitalOcean now gives new
clusters a `REGIONAL_NETWORK` balancer by default, and that one is layer 4
only: it accepts the certificate, TLS-port and redirect annotations and
silently ignores every one of them, then answers 443 with the pod's plain HTTP
-- which a browser reports as "This site can't provide a secure connection".
The type cannot be changed on a balancer that already exists; the CCM writes
the live value back over the annotation. Recreating the Service
(`kubectl -n forge delete svc forgejo-http`, then re-apply it from
`helm -n forge get manifest forgejo`) is what forces a new one, and the
address changes with it, so run `terraform apply` afterwards to move the DNS
record.

## Applying it

```
cd terraform/forgejo
cp terraform.tfvars.example terraform.tfvars   # fill in do_token, admin_*
terraform init
terraform apply
```

One apply, and it takes a while: the helm release is held open until the Service
has a load balancer address, which on DigitalOcean is a minute or two after the
pods are up. That wait is load-bearing — the `git` A record is built from the
address the Service reports, so nothing else makes it available in the same
apply. The `dns_record` output prints what was created.

Then:

```
KUBECONFIG=terraform/forgejo/kubeconfig kubectl -n forge get pods
```

## Moving the repository in

Sign in as `admin_username` — the **username**, not the email address; the
address the account is created with is only a contact address, never a login.
That account owns every repository created by hand, so its name is the one in
every clone URL: set it to the name you want there (`halogenandtoast`, here)
rather than accepting the `forge-admin` default. Renaming it afterwards works
— site administration → the user, or
`POST /api/v1/admin/users/<old>/rename` — but it moves every repository URL
with it.

### Why the forge had to stop being a mirror

It was a **pull mirror of GitHub** at first: GitHub primary, the forge pulling
on a schedule, every `git push forge` refused with

```
Forgejo: Mirror Repository arkham/ArkhamHorror is read-only
```

That arrangement cannot take a pull request, which only became visible when
someone tried. A contributor with a fork and a pushed branch finds that the
upstream is not offered as a base at all — the compare page falls back to the
fork as its own base and reports that the branches are equal. The reason is one
line in `templates/repo/diff/compare.tmpl`:

```gotemplate
{{if and .RootRepo (.RootRepo.AllowsPulls ctx)}}
	{{range .RootRepoBranches}}
```

and, in `models/repo/repo.go`:

```go
func (repo *Repository) CanEnablePulls() bool {
	return !repo.IsMirror && !repo.IsEmpty
}
```

`IsMirror` therefore closes the whole contribution path: the base branches are
never rendered, the Pull Requests unit cannot be enabled upstream, and
`mustAllowPulls` rejects an API-created pull request too. **No team permission
changes this** — `readers` holding read on code and write on pull requests is
correct and makes no difference, because the gate is on the repository, not the
person. Which is why the forge is now the primary and GitHub is a push mirror.

### How it stands: forge primary, GitHub a push mirror

`arkham/ArkhamHorror` is a regular repository on the forge and the place work
lands. A push mirror forwards `+refs/heads/*` and `+refs/tags/*` to GitHub, so
`haskell.yml` and `build-offline.yml` still run there — a mirror push is an
ordinary push and triggers Actions normally. It fires on every push rather than
only on its interval, because a push calls the mirror notifier, and tag pushes
take that path too (`services/repository/push.go` calls `notify_service.PushCommits`
inside its `RefFullName.IsTag()` branch).

Those two refspecs are also why the push works at all: a true `git push --mirror`
to GitHub fails on `refs/pull/*`, which GitHub will not let anyone write.
They do mean a branch that exists **only** on GitHub is deleted on the next
sync, so nothing should be created there directly any more.

The repository lives under the `arkham` organization rather than the admin
user, so the owner segment is the organization name:

```
git remote add forge ssh://git@git.arkhamhorror.app/arkham/ArkhamHorror.git
git fetch forge
```

SSH needs a key on the forge account of its own — the forge knows nothing about
the keys GitHub holds, and without one even a fetch fails with
`Permission denied (publickey)`.

`make offline-build` pushes the release tag to **both** remotes
(`OFFLINE_BUILD_REMOTES = forge origin`). The push mirror would carry it to
GitHub on its own; pushing directly as well means a push mirror that has
quietly stopped cannot turn into a tag that triggers no build.

#### Doing the conversion (one-time, by hand)

Forgejo has no API for this, and it does not go backwards — "once the
repository is created, you can't convert it into a pull mirror anymore", so
undoing it means deleting and re-creating the repository.

1. Forge → the repository → **Settings → Danger Zone → Convert to Regular
   Repository**, confirming with the repository name.
2. Settings → check that the **Pull Requests** unit is now enabled; a mirror
   could not have it on.
3. Settings → **Mirror Settings → Add Push Mirror**, pointing at
   `https://github.com/halogenandtoast/ArkhamHorror.git` with a GitHub token
   as the password, and **Sync when commits are pushed** checked.
4. Push something small and confirm it reaches GitHub within seconds.

Do it while the pull mirror is up to date and nothing is lost: the forge
already holds every branch and tag GitHub has, so the first push mirror sync is
a no-op in the other direction.

### Releases do not travel with the tags

A tag is a ref and goes wherever the repository goes. A release is a row in
Forgejo's database with files attached, and nothing in git carries it, so the
offline tarballs built on GitHub do not appear on the forge by themselves.
While the forge was a pull mirror this was absolute: sync took a
mirror-specific path, `pullMirrorReleaseSync` in `modules/repository/repo.go`,
which rebuilt the release table from the tags and wrote every row with `IsTag`
set — and an `IsTag` row renders under **Tags**, never under **Releases**. The
Releases tab stayed empty no matter how often it synced.

So `build-offline.yml` pushes them over the API instead, in its
`Mirror release to the forge` step: ask for a mirror sync (a notice, not a
failure, now that the repository is regular), wait for the tag, promote that
tag into a release, upload both tarballs as attachments, then prune. Promotion
works on either kind of repository — the API converts an existing `IsTag` row
in place, and the release routes carry only `reqRepoWriter(unit.TypeReleases)`
with no `IsMirror` guard, unlike the git push path.

It needs a **`FORGE_TOKEN`** repository secret on GitHub — a forge API token
with `write:repository`. Without one the step logs a notice and passes, so the
GitHub release still happens.

Only the newest **two** releases are kept on the forge (`KEEP_RELEASES` in that
step), because attachments land on the 20Gi repository volume at ~420 MiB a
build and `packages_enabled` is false. Pruning is safe: `DELETE /releases/{id}`
runs `DeleteReleaseByID` with `delTag=false`, which sets `IsTag = true` rather
than deleting the row and removes each attachment from storage. An old release
therefore decays back into a plain tag, and no code or history is lost. The
blob delete is only logged on failure, never returned, so a storage hiccup
leaks the file silently.

No Forgejo config change was needed: `[attachment]` defaults to
`MAX_SIZE = 2048` (MiB) with `.gz` already in `ALLOWED_TYPES`, and
`ingress.enabled = false` means the DO load balancer reaches the pod with no
nginx body-size limit in between.

GitHub keeps its own releases either way; the forge's copy is the convenience,
and the two-release cap is what keeps it cheap.

## Nothing is readable without an account

`service.REQUIRE_SIGNIN_VIEW = true`, so the whole forge is behind the sign-in
page. Verified against the live instance:

| anonymous request | |
| --- | --- |
| `/`, `/explore/repos`, `/explore/users`, any repository page | 303 → `/user/login` |
| `/api/v1/…` | 403 |
| `<repo>.git/info/refs` (clone over HTTPS) | 401 |
| `/user/login`, `/api/healthz` | 200 |

`/api/healthz` staying open is wanted, and the load balancer never needed a
Forgejo URL anyway: DOKS health-checks kube-proxy on `10256/healthz`.

Note what that setting does **not** do. It gates on *having an account*, and
with auto-registration live every arkhamhorror.app player can get one. So this
is the gate that keeps the forge off the internet, and the only one: among
accounts, a repository's own visibility is what decides.

That is deliberately **public** for new repositories
(`var.default_repo_visibility`), meaning readable by anyone signed in. A
repository that must stay unread by other accounts is private, one repository
at a time — and nothing here retrofits either direction on a repository that
already exists. That is the one thing the UI owns, under the repository's
Settings.

Local sign-up is refused: `ALLOW_ONLY_EXTERNAL_REGISTRATION = true` with the
button hidden, and `/user/sign_up` answers "Registration is disabled. Please
contact your site administrator." Accounts come from the game's own accounts
over OIDC instead — see below — or by admin invitation.

## Signing in with an arkhamhorror.app account

The app is an OpenID Connect provider (`Api.Handler.OAuth2`, and
`docs/oidc-provider.md` for the endpoints and the claims). Both ends of the
arrangement are terraform's, in two different root modules, and they have to be
applied in that order — the forge installs a login source that it immediately
tries to discover.

### The provider half, in `terraform/`

`app_secrets` carries the signing key and the list of relying parties:

```hcl
OIDC_SIGNING_KEY = <<-OIDC_JWK
  {"kty":"RSA","kid":"20261206",...}
OIDC_JWK
OIDC_CLIENTS = <<-OIDC_CLIENTS
  [{"id":"forgejo","secret":"...","name":"The forge",
    "redirectUris":["https://git.arkhamhorror.app/user/oauth2/arkhamhorror/callback"]}]
OIDC_CLIENTS
```

The key comes from `scripts/gen-oidc-key.sh`. Without both of these the
provider is off and every endpoint 404s, discovery included, so this is what
makes the forge's half possible rather than merely configured.

Two things about applying it. The redirect URI is compared as an exact string
and `arkhamhorror` in its path is the login source's **name** below, so the two
must be written to agree. And `app_secrets` reaches the pods through `env_from`,
which is resolved at container start — a `terraform apply` alone changes
nothing a running pod can see:

```
make v2-kubeconfig-ensure
KUBECONFIG=terraform/kubeconfig kubectl -n arkham rollout restart deploy/arkham-web
curl -s https://arkhamhorror.app/.well-known/openid-configuration | head -1
```

A 404 there means the key or the client list did not arrive; everything below
would fail with Forgejo's generic "authorization failed".

### The relying-party half, in `terraform/forgejo/`

`oidc_client_secret` is the switch: set it to the same string as the client's
`secret` above and the login source appears, leave it empty and nothing is
installed. The rest have defaults that match the provider.

```hcl
oidc_client_id         = "forgejo"
oidc_client_secret     = "..."
oidc_login_source_name = "arkhamhorror"
```

The chart runs `forgejo admin auth add-oauth` from the values on every pod
start, and `update-oauth` once the source exists, so this is declared rather
than installed by hand — which matters because a login source lives in
Forgejo's own database, where terraform cannot see it and a hand-made one would
drift with nothing to notice. The flags it builds are `--provider
openidConnect`, `--auto-discover-url` under `oidc_issuer` (default the app's
own domain), `--scopes "openid profile email"`, `--group-claim-name forgejo` and
`--admin-group` from `oidc_admin_group`. The credentials are not among the values: they go in a
secret of their own, `forgejo-oidc`, because a release's values are readable to
anything that can read releases in the namespace.

Alongside it, `[oauth2_client]`:

```ini
ENABLE_AUTO_REGISTRATION = true   # var.oidc_auto_registration_enabled
USERNAME = nickname
ACCOUNT_LINKING = login           # var.oidc_account_linking
UPDATE_AVATAR = false
```

`ENABLE_AUTO_REGISTRATION` is what makes a first login create the account it
signs in to. Without it the person is told to contact the administrator, since
`ALLOW_ONLY_EXTERNAL_REGISTRATION` has closed the sign-up form behind them.

`USERNAME = nickname` is what maps the provider's handle onto the Forgejo one
(it is sent as both `nickname` and `preferred_username`). That handle is
**not** `users.username` raw — it is `forgejoHandle` in
`Api/Handler/OAuth2.hs`, because Forgejo's handle validator is ASCII only
(`^[0-9a-zA-Z][-_0-9a-zA-Z]*$`, no doubled or trailing `-`/`_`, and dots only
under `ALLOW_DOTS_IN_USERNAMES`, which is off), while a game username is any
text at all. Forgejo's `getUserName` runs `NormalizeUserName` over the claim,
but that only strips diacritics and quotes and turns space, `~` and `+` into
`-`; a name outside ASCII survives it unchanged, fails `CreateUser`, and the
auto-registration path answers `ctx.ServerError` — a **bare 500**, with nothing
on the page to say what is wrong. That is what a player named `푸른이` hit
thirteen times on 2026-12-07 before anyone knew why.

So the claim carries a **transliteration**, from `Auth.OIDC.Handle`: the game
username when Forgejo can take it unchanged, which is everyone the forge
already works for; else Latin for it, suffixed with the account id — `푸른이` →
`pureuni-57`, `Ёлка` → `Iolka-67`; else `user-<id>`, for a name nothing can be
made of. Hangul is decomposed by the arithmetic its block is built on (initial,
medial, final, in Revised Romanization), because `unidecode` has no entry for
the block; Latin diacritics, Greek, Cyrillic, Hebrew and Arabic come from
`unidecode`'s tables. Han, kana and emoji romanise to nothing and land on
`user-<id>`; ICU would transliterate those too, but `text-icu` binds no
transliterator, so that means FFI to `utrans_*` and libicu in the image.

The raw game username is still sent as `name`, which Forgejo stores as the full
name, where any text is allowed — so the Hangul name is what the profile page
shows.

**Why a derived handle carries the account id.** Transliteration is
many-to-one, which a unique username is not: `빛` (light), `빗` (comb) and `빚`
(debt) all romanise to `bit`, and `Moé` and `Moe` to `Moe`. Forgejo does not
dedupe — `CreateUser` returns `ErrUserAlreadyExist`, and `createUserInContext` answers it under
`ACCOUNT_LINKING = login` by showing the account-linking login, which asks for
a local password an externally registered player has never had: a dead end, and
not even a 500 to debug from. This server also cannot see what handles exist
over there, and asking its own relying party would be backwards. So the id goes
in and uniqueness is structural. A name needing no derivation is passed through
bare, because those are unique already.

Only account **creation** reads the claim — a returning login is matched on
`sub`, in `external_login_user` — so changing any of this can never move a
handle that already exists, in either direction.

One hole is left, and it predates all of this: Forgejo's handles are
case-insensitive (`lower_name` is the unique column) and `users.username` is
not, so game usernames `Doom` and `doom` are two accounts here and one handle
there. Both pass through bare, so the second one to sign in meets the same dead
end. Closing it means issuing handles from a table in this database rather than
deriving them per request, which is the thing to build if it ever actually
happens.

`ACCOUNT_LINKING = login` is what the **owner's own** first login goes
through, and the trigger is the email address, not the username. Forgejo looks
for an existing account matching the identity, finds the admin by
`halogenandtoast@gmail.com` — the same address the game account carries — and
refuses to take that as proof, because the app reports `email_verified: false`.
`login` is the setting that then asks for account #1's **local password**,
once, and attaches the OIDC identity to it. Auto-registration never gets a
look in: this is a link, not a signup, so the mismatch between the forge handle
(`halogenandtoast`) and the game nickname does not matter, and no second
account is created.

Two practical consequences, both learned the hard way on 2026-12-06:

- The admin's local password has to be **known** at that moment, and
  `passwordMode = initialOnlyNoReset` means tfvars holds only what the account
  was created with. If it has drifted, re-sync it before linking rather than
  guessing: `kubectl -n forge exec deploy/forgejo -- gitea admin user
  change-password --username halogenandtoast --password "$(awk -F'"'
  '/^admin_password/ {print $2; exit}' terraform/forgejo/terraform.tfvars)"`.
  `--must-change-password` is opt-in, so this will not drop a forced-change
  screen into the middle of the link.
- The other branch on that page, "Complete new account", is **not** the way
  through. It would create the second account, and it refuses anyway with "The
  email address is already used" — which is Forgejo protecting the same
  invariant from the other side.

**Not** `auto`, which links on the email alone with no challenge at all. The
app does not verify addresses, so that is an account-takeover path for any
address someone else can claim, and the validation on `oidc_account_linking`
refuses the value outright. The one-time password above is the price of not
having it, and it is the right price.

### Who is an administrator here

`oidc_admin_group` is **empty by default**, and that is deliberate: the admin
flag stays local state. The bootstrapped admin keeps it, and no account
acquires it by signing in.

Setting it to `admin` would wire it to the `forgejo` claim, which the app sets
to `admin` for any account with `users.admin`. That cuts both ways and both
ways are surprising: every game administrator would silently become a forge
site administrator on first sign-in, and an account that later lost the game
flag would be demoted here on its next login — Forgejo re-decides from the
claim at every login, it does not merely grant.

The flag is passed even when empty, as `--admin-group ""`, because the chart
syncs the source with `update-oauth`, which changes only the flags it is
handed. Omitting the key would leave a previously configured group in place
with nothing in the configuration to show for it.

To make someone an administrator with this off, do it where it is now
recorded — the account's own page under Site Administration, or `gitea admin
user ...`. If the opposite ever becomes the want (a forge that is not read at
all except by trusted people), `--restricted-group` is the other half of the
same mechanism: it marks everyone outside a named group as restricted, which
is a stronger floor than `DEFAULT_PRIVATE`.

### Who gets an account

With auto-registration on, every arkhamhorror.app account can get a forge
account by visiting the forge once, and that is the intent: an account holder
can read the repositories, fork one and open a pull request, while nobody
without an account sees anything at all.

What such an account **cannot** do is make a repository of its own.
`MAX_CREATION_LIMIT = 0` gives everyone an allowance of zero; the admin is
exempt because Forgejo never applies the limit to an administrator, so the
owner remains the only person who can create one. `ALLOW_FORK_WITHOUT_MAXIMUM_LIMIT`
is what keeps that zero from also forbidding the fork a pull request is made
from, and `DISABLE_REGULAR_ORG_CREATION` closes the documented way around the
limit — an organization of one's own.

A fork inherits the visibility of what it forked, so a fork of a public
repository is itself visible to other account holders. Nothing here prevents
that, and it is how a pull request's branch becomes readable by the person
reviewing it.

If the forge should ever need a narrower door than "any player", the gate is
`oidc-required-feature` on the app side — a word that must appear in
`users.features` before an account may sign in to any relying party at all. It
is unset, so every account may.

### Making the repositories show up for everyone

A signed-in person lands on their dashboard, and a dashboard lists what you
own, collaborate on, or reach through an organization team. An auto-registered
player owns nothing, so that page is blank and the repository is a trip to
Explore away. `LANDING_PAGE` does not help: it only decides what an
*unauthenticated* visitor gets at `/`, and `REQUIRE_SIGNIN_VIEW` sends them to
the sign-in page regardless.

The mechanism that does help is an organization team plus
`var.oidc_group_teams`, which maps the `groups` claim onto team membership at
every login. Order matters, because nothing in terraform creates an
organization and a mapping pointing at one that does not exist is a line in a
log rather than an error anyone sees:

1. As the admin, create the organization (`DISABLE_REGULAR_ORG_CREATION` means
   only an admin can).
2. Create the team with **read** permission, covering all repositories, and
   with "allow members to create repositories" **off**. An org team is
   otherwise a way straight around `MAX_CREATION_LIMIT = 0`, which is the one
   thing it must not become.
3. Transfer the repository to the organization — repository Settings, and it
   **moves every clone URL**, so the local remote and the GitHub push mirror
   both need updating afterwards.
4. Uncomment `oidc_group_teams` in tfvars and apply.

Map **both** claim values (`user` and `admin`), not just `user`. The app sends
`groups` as one element, `["admin"]` for an account with `users.admin`, and
`oidc_group_teams_removal` is on — so a map mentioning only `user` would eject
the owner from the team on their own next login.

That removal flag is close to a one-way door, and the chart is the reason: it
renders as a bare `--group-team-map-removal` whenever it is passed at all, so
`false` can only mean "stop passing it", which does not clear it from a source
that already has it. The way back is by hand:
`gitea admin auth update-oauth --id <n> --group-team-map-removal=false`.

### Why not reverse-proxy header auth

It would have been cheaper — the app's session cookie is already valid on
`git.arkhamhorror.app` (`AUTH_COOKIE_DOMAIN=.arkhamhorror.app`), so an nginx
`auth_request` to `/api/v1/whoami` plus `X-WEBAUTH-USER` would have logged
players in with no protocol work at all.

It is not used, and the terraform says so where it would have gone: Forgejo
trusts that header **from any peer that can reach it**. One stray NodePort, one
in-cluster caller, one misread NetworkPolicy, and anyone is administrator on the
box holding the deploy pipeline. It also does not cover the API, so it would not
have saved a single token.

### Cloning and pushing is separate, either way

Git clients send no cookies, so SSO logs a person into the web UI and nothing
else. To push, a contributor adds an SSH key or mints a Forgejo token from their
profile and uses it as the HTTPS password. That is true under any SSO scheme,
including the one not chosen above.

## Pull requests

Forks and pull requests work as expected. Forgejo also supports AGit flow, so a
contributor with push rights on no fork at all can open one with:

```
git push origin HEAD:refs/for/main
```

## The container registry

Off by default (`packages_enabled = false`). Turn it on only with
`packages_storage_*` pointed at a bucket: a multi-arch Haskell image per commit
is several gigabytes, and the repository volume is sized for repositories.

Keep building images on the Mac. `make v2-deploy` with a warm
`.buildx-cache/v2` beats any runner this cluster could afford; moving the
registry only changes where they are pushed:

```
V2_IMAGE=git.arkhamhorror.app/halogenandtoast/ArkhamHorror make v2-deploy
```

The cluster then needs a pull secret for that registry, and
`terraform/app.tf`'s `kubernetes_secret.registry` already exists for exactly
that (`registry_server`, `registry_username`, `registry_password` in the app's
tfvars). Set a package retention rule in Forgejo before the first week of
pushes, not after.

## CI

`actions.ENABLED` is **false**, and nothing here needs it: GitHub is the
primary, so every push reaches GitHub Actions directly and no mirror sits in the
trigger path for either `haskell.yml` or `build-offline.yml`. Switching actions
on means standing up a runner with a persistent `~/.stack` and buildkit cache —
otherwise every build is a cold GHC build — and
`build-offline.yml`'s macOS and Windows matrix has no self-hosted answer at all.

## Backups

Three things, and only the first two matter:

1. `forgejo dump` — database (SQLite file), repositories, LFS, config,
   attachments, in one archive. Run it on a schedule and put it in object
   storage.
2. The pull mirror from GitHub. It runs the other way from what this document
   first planned, so it is not a backup *of* the forge — GitHub holds the
   primary and the forge holds the copy. For the forge's own repository data,
   item 1 is the whole answer.
3. DO volume snapshots, for convenience rather than safety.

A forge whose only copy of the repositories is one `ReadWriteOnce` volume on one
node in one region is one bad Sunday from being gone. For `ArkhamHorror` that is
survivable because GitHub has the primary; for anything created *on* the forge
and mirrored nowhere, `forgejo dump` is the only copy there is.
