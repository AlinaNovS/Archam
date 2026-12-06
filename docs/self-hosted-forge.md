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

Then create the repository and push:

```
git remote add forge git@git.arkhamhorror.app:halogenandtoast/ArkhamHorror.git
git push forge --mirror
```

Then **set up a push mirror back to GitHub** (repository settings → mirror
settings). That is the cheapest disaster recovery available: the code exists in
two places, and everything still wired to GitHub — `haskell.yml`,
`build-offline.yml`, the issue tracker, `gh`-based tooling — keeps working while
the forge becomes the origin.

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
once the OIDC source below is live with auto-registration, every
arkhamhorror.app player can get one. A repository that must stay unread is
therefore **private** as well — which `DEFAULT_PRIVATE = "private"` now makes
the default for anything newly created. A pre-existing repository keeps
whatever visibility it was made with; change it in the repository's settings.

Local sign-up is refused: `ALLOW_ONLY_EXTERNAL_REGISTRATION = true` with the
button hidden, and `/user/sign_up` answers "Registration is disabled. Please
contact your site administrator." Accounts come from the game's own accounts
over OIDC instead — see below — or by admin invitation.

## Signing in with an arkhamhorror.app account

The app is an OpenID Connect provider (`Api.Handler.OAuth2`, and
`docs/oidc-provider.md` for the endpoints). Add it as a login source once:

```
KUBECONFIG=terraform/forgejo/kubeconfig kubectl -n forge exec -it \
  deploy/forgejo -- forgejo admin auth add-oauth \
    --name arkhamhorror \
    --provider openidConnect \
    --key <ARKHAM_OIDC_CLIENT_ID> \
    --secret <ARKHAM_OIDC_CLIENT_SECRET> \
    --auto-discover-url https://arkhamhorror.app/.well-known/openid-configuration \
    --scopes "openid profile email" \
    --group-claim-name forgejo \
    --admin-group admin
```

and switch auto-registration on, so a first login creates the Forgejo account:

```ini
[oauth2_client]
ENABLE_AUTO_REGISTRATION = true
USERNAME = nickname
ACCOUNT_LINKING = login
UPDATE_AVATAR = false
```

`USERNAME = nickname` is what maps `users.username` onto the Forgejo handle (the
provider sends it as both `nickname` and `preferred_username`).

`ACCOUNT_LINKING = login` matters for exactly one account: the admin. It is
named after a game username (`halogenandtoast`), so the first OIDC login
carrying that nickname has nowhere to auto-register — the name is taken.
`login` is what lets the two be joined: Forgejo asks for that account's
password once and attaches the OIDC identity to it. **Not** `auto`, which
would link by email address alone, and the app does not verify email
addresses — that would be an account-takeover path.

`--admin-group admin` reads the `forgejo` claim, which the provider sets to
`admin` for `users.admin`.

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

`actions.ENABLED` is **false**. GitHub Actions keeps doing the work through the
push mirror. Switching it on means standing up a runner with a persistent
`~/.stack` and buildkit cache — otherwise every build is a cold GHC build — and
`build-offline.yml`'s macOS and Windows matrix has no self-hosted answer at all.

## Backups

Three things, and only the first two matter:

1. `forgejo dump` — database (SQLite file), repositories, LFS, config,
   attachments, in one archive. Run it on a schedule and put it in object
   storage.
2. The push mirror to GitHub. A second copy of every commit, continuously, for
   free.
3. DO volume snapshots, for convenience rather than safety.

A forge whose only copy of the repositories is one `ReadWriteOnce` volume on one
node in one region is one bad Sunday from being gone. The mirror is what makes
that survivable.
