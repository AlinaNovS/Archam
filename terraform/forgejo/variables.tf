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
