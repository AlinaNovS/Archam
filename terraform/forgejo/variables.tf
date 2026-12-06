variable "do_token" {
  description = "DigitalOcean API token. Needs write on Kubernetes, LBs, certificates and DNS."
  type        = string
  sensitive   = true
}

variable "project_name" {
  description = "Prefix for every resource name."
  type        = string
  default     = "arkham-forge"
}

variable "region" {
  description = "DigitalOcean region slug. Same region as the app cluster keeps the hop to Postgres short, but nothing requires it."
  type        = string
  default     = "nyc3"
}

variable "k8s_version" {
  description = "Version slug used at cluster *creation* only; empty means the latest DigitalOcean offers. Drift from DO's auto-upgrade is ignored -- see the lifecycle block in cluster.tf, and terraform/cluster.tf for why that matters."
  type        = string
  default     = ""
}

variable "node_size" {
  description = "Droplet slug for the single worker. Forgejo itself wants a few hundred MB; the headroom is for git operations and, if you ever enable them, Actions runners."
  type        = string
  default     = "s-2vcpu-4gb"
}

variable "node_count" {
  description = "Worker count. One is correct: the repository volume is ReadWriteOnce and Forgejo runs a single replica, so a second node adds cost and no availability."
  type        = number
  default     = 1
}

variable "domain" {
  description = "The DNS zone, which must already be hosted at DigitalOcean (it is -- the app's records live there)."
  type        = string
  default     = "arkhamhorror.app"
}

variable "subdomain" {
  description = "Hostname for the forge, under var.domain."
  type        = string
  default     = "git"
}

variable "chart_version" {
  description = "forgejo-helm chart version. Pinned, because a chart bump can move app.ini defaults under a running instance."
  type        = string
  default     = "17.3.3"
}

variable "storage_size" {
  description = "Size of the repository volume. Repositories are small; this is sized for them and NOT for container images -- see var.packages_storage_* and docs/self-hosted-forge.md."
  type        = string
  default     = "20Gi"
}

variable "admin_username" {
  description = "The initial Forgejo admin, and the owner of every repository created by hand -- so set it to the name the clone URLs should carry. Renaming it afterwards works, but moves those URLs. A player username mapped in later through OIDC collides with it unless oauth2_client ACCOUNT_LINKING lets the two be joined; see docs/self-hosted-forge.md."
  type        = string
  default     = "forge-admin"
}

variable "admin_email" {
  description = "Email for the initial admin."
  type        = string
}

variable "admin_password" {
  description = "Password for the initial admin. Change it in the UI afterwards and this becomes inert -- password_mode below is set so terraform does not keep putting it back."
  type        = string
  sensitive   = true
}

variable "database_url" {
  description = <<-EOT
    Postgres for Forgejo, as a libpq URL. Leave empty to run Postgres inside the
    cluster on its own volume (cheaper, and you own the backups).

    If you point this at db-postgresql-nyc3-11312, give Forgejo its own database
    and its own role -- and note that cluster currently has no firewall rules at
    all, which is a reason to give the forge its own small cluster instead of
    widening what can reach the game's data.
  EOT
  type        = string
  default     = ""
  sensitive   = true
}

variable "registration_enabled" {
  description = "Whether strangers may create local Forgejo accounts. Off by default: the read side needs no account at all, and the write side is what OIDC is for."
  type        = bool
  default     = false
}

variable "packages_enabled" {
  description = "The built-in OCI/package registry. Off until its storage is pointed somewhere that is not the repository volume."
  type        = bool
  default     = false
}

variable "packages_storage_bucket" {
  description = "S3 (or Spaces) bucket for package and container blobs. Required when packages_enabled is true -- a multi-GB Haskell image per commit will fill a block volume."
  type        = string
  default     = ""
}

variable "packages_storage_endpoint" {
  description = "S3 endpoint for the bucket, without a scheme. AWS: s3.<region>.amazonaws.com. Spaces: <region>.digitaloceanspaces.com."
  type        = string
  default     = ""
}

variable "packages_storage_access_key" {
  description = "Access key id for packages_storage_bucket."
  type        = string
  default     = ""
  sensitive   = true
}

variable "packages_storage_secret_key" {
  description = "Secret key for packages_storage_bucket."
  type        = string
  default     = ""
  sensitive   = true
}

variable "spaces_access_id" {
  description = "Only needed if you later add a Spaces bucket to this state. Unused otherwise."
  type        = string
  default     = ""
  sensitive   = true
}

variable "spaces_secret_key" {
  description = "See spaces_access_id."
  type        = string
  default     = ""
  sensitive   = true
}

variable "ssh_enabled" {
  description = <<-EOT
    Expose git-over-SSH on port 22 of the same load balancer as HTTPS.

    One Service carries both, so this costs no second load balancer. Turning it
    off leaves HTTPS-only git, which works for clone and push with a Forgejo
    token and is one less thing on the public internet.
  EOT
  type        = bool
  default     = true
}

variable "landing_page" {
  description = <<-EOT
    What an anonymous visitor to https://<fqdn>/ gets: home, explore,
    organizations, login, or a path of your own such as "/owner/repo".

    "login" is the default here because Forgejo's stock home page is a product
    pitch for Forgejo. Signed-in users still land on their dashboard, and
    /explore and every repository URL stay open to anonymous visitors either
    way -- this only decides the front door.
  EOT
  type        = string
  default     = "login"
}

variable "internal_signin_enabled" {
  description = <<-EOT
    Whether the username-and-password form is offered on the sign-in page.

    Leave it ON until an OIDC login source exists and has been used once. Off,
    the only way in is the external provider: if that is not working yet, the
    bootstrapped admin account cannot sign in either. The way back is a shell,
    not a browser -- `kubectl -n forge exec deploy/forgejo -- forgejo admin
    user create --admin ...`, or flip this back and apply.
  EOT
  type        = bool
  default     = true
}

variable "oidc_client_id" {
  description = <<-EOT
    The client id the app knows this forge by -- the "id" field of one entry in
    the app's OIDC_CLIENTS. Both ends must agree on it.
  EOT
  type        = string
  default     = "forgejo"
}

variable "oidc_client_secret" {
  description = <<-EOT
    The client secret shared with the app, and the switch for this whole
    feature: empty means no login source is installed at all.

    It is the same string as the "secret" field of this forge's entry in the
    app's OIDC_CLIENTS, which lives in the other root module's app_secrets.
    Changing it here alone locks the forge out of the app, and the error a
    person sees for that is Forgejo's generic "authorization failed".
  EOT
  type        = string
  default     = ""
  sensitive   = true
}

variable "oidc_login_source_name" {
  description = <<-EOT
    The name of the login source, which is NOT cosmetic: Forgejo derives the
    callback path from it, as /user/oauth2/<name>/callback, and that URL has to
    be in the app's redirectUris character for character. Renaming it later
    means changing both ends in the same breath.

    It is also the label on the sign-in button.
  EOT
  type        = string
  default     = "arkhamhorror"
}

variable "oidc_issuer" {
  description = <<-EOT
    Where the provider lives. Empty means https://<var.domain>, which is the
    app itself -- the ordinary case, since the forge is a subdomain of the game.

    Discovery is appended to it (/.well-known/openid-configuration), so the
    forge learns the authorize, token, userinfo and JWKS endpoints from the app
    rather than having four more variables here.
  EOT
  type        = string
  default     = ""
}

variable "oidc_auto_registration_enabled" {
  description = <<-EOT
    Whether a first OIDC login creates the Forgejo account it signs in to.

    On, every arkhamhorror.app account can get a forge account by visiting the
    forge -- which is what REQUIRE_SIGNIN_VIEW does and does not protect, and
    why DEFAULT_PRIVATE exists. Off, an account has to be created by the admin
    before its owner can sign in, and the first attempt is an error page rather
    than a welcome.
  EOT
  type        = bool
  default     = true
}

variable "oidc_account_linking" {
  description = <<-EOT
    What happens when an OIDC identity arrives carrying the username of an
    account that already exists locally.

    "login" asks for that account's password once and attaches the identity to
    it. This is not hypothetical: the admin is named after a game username, so
    the owner's own first login is exactly this case -- and it needs
    internal_signin_enabled still on, since the password form is what answers.

    "disabled" refuses instead, leaving the collision with no way out but a
    rename.

    "auto" is rejected by the validation below. It links on the email address,
    and the app reports email_verified: false because it does not verify
    addresses -- so "auto" would turn an unverified address into a way to take
    over an existing forge account.
  EOT
  type        = string
  default     = "login"

  validation {
    condition     = contains(["login", "disabled"], var.oidc_account_linking)
    error_message = "oidc_account_linking must be \"login\" or \"disabled\". Forgejo also accepts \"auto\", which links an OIDC identity to a local account by email address alone -- and the app sends email_verified: false because it never verifies one, so that setting is an account-takeover path. See docs/oidc-provider.md."
  }
}

variable "oidc_admin_group" {
  description = <<-EOT
    The value of the `forgejo` claim that makes someone a site administrator,
    or empty to take the claim out of that decision entirely.

    Empty is the default, and it means the admin flag is **local state**: the
    bootstrapped admin keeps it, and nobody else acquires it by signing in.
    Set it to "admin" instead and Forgejo re-decides on every login from the
    claim, which the app sets to "admin" for any account with `users.admin` --
    so every game administrator silently becomes a forge site administrator,
    and an account that loses the game flag is demoted here on its next login.

    Note that this is passed even when empty, as `--admin-group ""`. The chart
    syncs the login source with `update-oauth`, which only changes the flags it
    is given, so omitting the key would leave a previously configured admin
    group in place with nothing in the configuration to show it.
  EOT
  type        = string
  default     = ""
}

variable "default_repo_visibility" {
  description = <<-EOT
    What a newly created repository is: "public", "private", or "last" to
    repeat whatever the owner chose last time.

    "public" is the default here, and on this forge it does not mean what the
    word usually means. REQUIRE_SIGNIN_VIEW refuses every repository page to
    anyone without an account, so "public" is read as *visible to people who
    have signed in* -- which, registration being open to any Arkham player,
    means any player. That is the intent: the code is already public on GitHub,
    and a player who cannot see a repository cannot fork it and so cannot open
    a pull request either.

    "private" was the original setting, on the reasoning that player accounts
    should not read anything. It is the stricter choice and it has a cost that
    is easy to miss: it applies to each new repository at creation, nothing
    retrofits an existing one either way, and a private repository silently
    takes forks and pull requests off the table.
  EOT
  type        = string
  default     = "public"

  validation {
    condition     = contains(["public", "private", "last"], var.default_repo_visibility)
    error_message = "default_repo_visibility must be \"public\", \"private\" or \"last\"."
  }
}

variable "oidc_group_teams" {
  description = <<-EOT
    Organization teams to put people in on every login, keyed by the value of
    their `groups` claim:

      { "<claim value>" = { "<org>" = ["<team>", ...] } }

    This is what makes a repository appear on a player's dashboard without
    anyone being added by hand: an org team with read permission, and every
    login mapped into it.

    The app sends `groups` as a one-element list -- ["admin"] for an account
    with `users.admin`, ["user"] for everyone else -- so covering everybody
    means mapping BOTH values. Mapping only "user" would, with removal on
    below, eject an administrator from the team on their next login.

    Empty is off, and is passed as `--group-team-map ''` even then, so clearing
    this map really does clear the mapping rather than leaving the old one in
    place with nothing in the configuration to show it.

    The organization and every team named here must EXIST first. Nothing in
    this module creates them, and `DISABLE_REGULAR_ORG_CREATION` means the
    admin creates the org. Give the team **read** permission and leave "allow
    members to create repositories" OFF -- an org team is otherwise a way
    around MAX_CREATION_LIMIT, which is the one thing it must not become.
  EOT
  type        = map(map(list(string)))
  default     = {}
}

variable "oidc_group_teams_removal" {
  description = <<-EOT
    Whether a login also REMOVES someone from a mapped team their claim no
    longer matches, so membership tracks the claim instead of only ever growing.

    On by default, and effectively a one-way door -- the chart is why. It
    renders this as a bare `--group-team-map-removal` whenever the key is passed
    at all, so `false` here means "do not pass it", and not passing it cannot
    clear it from a source that already has it. Turning it back off is a manual
    `gitea admin auth update-oauth --id <n> --group-team-map-removal=false`.
  EOT
  type        = bool
  default     = true
}
