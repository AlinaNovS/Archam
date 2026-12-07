resource "kubernetes_namespace" "forge" {
  metadata {
    name = "forge"
  }
}

# Let's Encrypt through DO, validated by DNS-01 against the zone the token
# already manages -- the same arrangement as the app's certificate, and the
# reason no cert-manager is needed on this cluster.
resource "digitalocean_certificate" "forge" {
  name    = "${local.name}-cert"
  type    = "lets_encrypt"
  domains = [local.fqdn]

  lifecycle {
    create_before_destroy = true
  }
}

resource "kubernetes_secret" "admin" {
  metadata {
    name      = "forgejo-admin"
    namespace = kubernetes_namespace.forge.metadata[0].name
  }

  data = {
    username = var.admin_username
    password = var.admin_password
    email    = var.admin_email
  }
}

# Only created when the registry is switched on, and only to keep the keys out
# of the Helm release's own values (which are readable to anyone who can read
# releases in this namespace).
resource "kubernetes_secret" "packages_storage" {
  count = var.packages_enabled ? 1 : 0

  metadata {
    name      = "forgejo-packages-storage"
    namespace = kubernetes_namespace.forge.metadata[0].name
  }

  data = {
    FORGEJO__storage__MINIO_ACCESS_KEY_ID     = var.packages_storage_access_key
    FORGEJO__storage__MINIO_SECRET_ACCESS_KEY = var.packages_storage_secret_key
  }
}

# The forge's half of the OIDC client credentials. A secret of its own rather
# than two lines of the Helm release's values, which are readable to anything
# that can read releases in this namespace -- and the chart only substitutes
# the credentials from a secret when the login source below omits them.
#
# The two key names are the chart's, not ours: `key` is the client id and
# `secret` is the client secret. Both must match the app's OIDC_CLIENTS entry.
resource "kubernetes_secret" "oidc" {
  count = local.oidc_enabled ? 1 : 0

  metadata {
    name      = "forgejo-oidc"
    namespace = kubernetes_namespace.forge.metadata[0].name
  }

  data = {
    key    = var.oidc_client_id
    secret = var.oidc_client_secret
  }
}

locals {
  # TLS stops at the load balancer and plain HTTP goes to the pod, exactly as
  # terraform/ingress.tf does for the app: Forgejo needs no certificate of its
  # own and no sidecar.
  lb_annotations = {
    "service.beta.kubernetes.io/do-loadbalancer-name" = "${local.name}-lb"

    # Asked for by name, because DigitalOcean now hands new clusters a
    # REGIONAL_NETWORK load balancer by default. That one is layer 4 only: it
    # ignores the certificate, the TLS port, the redirect and the health check
    # below without a word of complaint, and answers 443 with the pod's plain
    # HTTP -- which a browser reports as "This site can't provide a secure
    # connection". Only the classic REGIONAL balancer terminates TLS.
    "service.beta.kubernetes.io/do-loadbalancer-type" = "REGIONAL"

    "service.beta.kubernetes.io/do-loadbalancer-certificate-id"         = digitalocean_certificate.forge.uuid
    "service.beta.kubernetes.io/do-loadbalancer-tls-ports"              = "443"
    "service.beta.kubernetes.io/do-loadbalancer-http-ports"             = "80"
    "service.beta.kubernetes.io/do-loadbalancer-redirect-http-to-https" = "true"

    # Git over HTTPS pushes one long request; the default idle timeout is
    # short enough to cut a large push off mid-transfer.
    "service.beta.kubernetes.io/do-loadbalancer-http-idle-timeout-seconds" = "600"

    # There are no healthcheck-port/protocol/path annotations here on purpose:
    # DOKS health-checks kube-proxy on 10256/healthz and ignores them outright,
    # as both balancers this cluster has had can attest. Node health is what
    # decides routing; Forgejo's own readiness is the pod probe's job.
  }

  # 80 exists only to be redirected: `redirect-http-to-https` needs a real
  # HTTP:80 forwarding rule to rewrite, and without one anybody who types the
  # hostname without a scheme gets a refused connection.
  extra_ports = concat(
    [
      {
        # Not "http": the chart's own 443 port already has that name, and a
        # Service may not repeat one.
        name       = "http-redirect"
        port       = 80
        targetPort = 3000
        protocol   = "TCP"
      }
    ],
    var.ssh_enabled ? [
      # 22 is TCP straight through -- no TLS, no HTTP -- which is what the
      # absence of it from tls-ports and http-ports means to the CCM.
      {
        name       = "ssh"
        port       = 22
        targetPort = 2222
        protocol   = "TCP"
      }
    ] : []
  )

  # Nobody signs up here with a username and a password: accounts come from
  # the game's own accounts over OIDC.
  #
  # DISABLE_REGISTRATION is the obvious way to say that, and it is NOT used,
  # because Forgejo's documentation does not say whether it also refuses the
  # OAuth2 auto-registration that creates an account on a first OIDC login --
  # and locking the players out of their own forge is the one failure that
  # matters here. ALLOW_ONLY_EXTERNAL_REGISTRATION states the intent exactly:
  # registration only through a third-party service. The button is hidden
  # separately because its default is keyed off DISABLE_REGISTRATION.
  registration_config = var.registration_enabled ? {
    DISABLE_REGISTRATION = false
    } : {
    DISABLE_REGISTRATION             = false
    ALLOW_ONLY_EXTERNAL_REGISTRATION = true
    SHOW_REGISTRATION_BUTTON         = false
  }

  database_config = var.database_url == "" ? {} : {
    DB_TYPE = "postgres"
    # Parsed here rather than asked for in five variables, so the knob is the
    # same libpq URL the app is configured with.
    HOST     = "${regex("^postgres(?:ql)?://[^@]*@([^/?]+)", var.database_url)[0]}"
    NAME     = "${regex("^postgres(?:ql)?://[^@]*@[^/]+/([^?]+)", var.database_url)[0]}"
    USER     = "${regex("^postgres(?:ql)?://([^:@]+)", var.database_url)[0]}"
    PASSWD   = "${regex("^postgres(?:ql)?://[^:@]+:([^@]+)@", var.database_url)[0]}"
    SSL_MODE = "require"
  }

  # Signing in with an arkhamhorror.app account. The provider is the game
  # itself -- Api.Handler.OAuth2, and docs/oidc-provider.md for the endpoints
  # and the claims -- so the only thing the forge needs to be told is where it
  # is and who the forge is.
  #
  # Gated on the client secret rather than on a boolean of its own: a login
  # source with no credentials is not a disabled feature, it is a button that
  # fails. Without one, ENABLE_INTERNAL_SIGNIN stays the only way in, which is
  # why that defaults to on.
  oidc_enabled = var.oidc_client_secret != ""

  oidc_issuer = var.oidc_issuer != "" ? var.oidc_issuer : "https://${var.domain}"

  # The chart turns each key here into a flag of `forgejo admin auth
  # add-oauth` (camelCase becomes kebab-case), and re-runs it as
  # `update-oauth` on every pod start. That is the reason the login source is
  # declared here instead of installed by hand once: a login source lives in
  # Forgejo's database, where terraform cannot see it, and a hand-made one
  # would drift with nothing to notice.
  #
  # `key` and `secret` are deliberately absent: the chart reads them from
  # existingSecret only when the source omits them, and naming either here
  # would copy the client secret into the release's values.
  # Keyed by the `groups` claim; see var.oidc_group_teams. Passed even when
  # empty so that emptying the variable clears the mapping, and built with
  # merge() because the removal flag has to be ABSENT rather than false: the
  # chart renders it as a bare flag whenever the key is there at all.
  oidc_group_teams_json = length(var.oidc_group_teams) > 0 ? jsonencode(var.oidc_group_teams) : ""

  oidc_group_teams_removal = (
    length(var.oidc_group_teams) > 0 && var.oidc_group_teams_removal
    ? { groupTeamMapRemoval = true }
    : {}
  )

  oauth_sources = local.oidc_enabled ? [
    merge(local.oidc_group_teams_removal, {
      groupTeamMap    = local.oidc_group_teams_json
      name            = var.oidc_login_source_name
      provider        = "openidConnect"
      existingSecret  = kubernetes_secret.oidc[0].metadata[0].name
      autoDiscoverUrl = "${local.oidc_issuer}/.well-known/openid-configuration"
      scopes          = "openid profile email"

      # The app sets `forgejo` to "admin" for an administrator and "user" for
      # everyone else, and sends the same value as a one-element `groups` list.
      # It is always present on purpose: a claim that appeared only for
      # administrators could not be used as a required claim at all.
      groupClaimName = "forgejo"

      # Empty by default, which keeps the claim OUT of who is an
      # administrator here -- see var.oidc_admin_group for both directions of
      # what setting it would do. Passed even when empty, because
      # `update-oauth` only changes the flags it is handed.
      adminGroup = var.oidc_admin_group
    })
  ] : []

  oauth2_client_config = local.oidc_enabled ? {
    # Without this a first login has nowhere to land: the username is unknown
    # locally and ALLOW_ONLY_EXTERNAL_REGISTRATION has closed the sign-up form,
    # so the person is told to contact the administrator. With it, the account
    # is created from the claims as they arrive.
    ENABLE_AUTO_REGISTRATION = var.oidc_auto_registration_enabled

    # Which claim becomes the Forgejo handle; this is the one Forgejo has
    # always read. What arrives in it is NOT the raw game username but
    # `Auth.OIDC.Handle`, which transliterates: this validator is ASCII-only
    # and auto-registration answers a bare 500 on a name it refuses, so a
    # Hangul name locked its owner out. Setting this to "email" would not help
    # -- Forgejo normalizes neither dots nor anything outside ASCII.
    USERNAME = "nickname"

    ACCOUNT_LINKING = var.oidc_account_linking

    # The app serves no avatar URL, and an empty one would blank the avatar a
    # person set here on every login.
    UPDATE_AVATAR = false
  } : {}

  # A plan prints this whole map as `values = (sensitive value)`, so a config
  # change here cannot be reviewed from the plan. The cause is
  # database_config: it descends from var.database_url, which is sensitive
  # because with a Postgres URL it carries the password, and sensitivity
  # spreads to every value computed from it -- including the empty map the
  # SQLite case produces. It is not fixable with nonsensitive() for the same
  # reason it is sensitive.
  #
  # To see what was actually applied: `helm -n forge get values forgejo`. To
  # see what a change WOULD render, template the chart with the same values
  # before applying it.
  forgejo_values = {
    strategy = {
      # One replica on one ReadWriteOnce volume: a rolling update would need
      # two pods holding the same disk, which the volume will not allow.
      type = "Recreate"
    }

    replicaCount = 1

    service = {
      http = {
        type        = "LoadBalancer"
        port        = 443
        annotations = local.lb_annotations
        extraPorts  = local.extra_ports
      }
      ssh = {
        # Published on the http service above instead, so the whole forge costs
        # one load balancer rather than two.
        type = "ClusterIP"
        port = 2222
      }
    }

    ingress = {
      enabled = false
    }

    persistence = {
      enabled      = true
      size         = var.storage_size
      storageClass = "do-block-storage"
      accessModes  = ["ReadWriteOnce"]
      annotations = {
        # The repositories are the thing that cannot be rebuilt from anywhere
        # else. Keep the claim even if the release is deleted.
        "helm.sh/resource-policy" = "keep"
      }
    }

    gitea = {
      admin = {
        existingSecret = kubernetes_secret.admin.metadata[0].name

        # The secret carries an email too, and the chart does not read it:
        # only `username` and `password` are taken from there, so without
        # this line the admin is created as gitea@local.domain. It is applied
        # when the account is created and never again -- an existing admin's
        # address has to be changed in the UI.
        email = var.admin_email

        # Otherwise every apply writes the password in var.admin_password back
        # over whatever it was changed to in the UI.
        passwordMode = "initialOnlyNoReset"
      }

      additionalConfigFromEnvs = var.packages_enabled ? [
        {
          name = "FORGEJO__storage__MINIO_ACCESS_KEY_ID"
          valueFrom = {
            secretKeyRef = {
              name = kubernetes_secret.packages_storage[0].metadata[0].name
              key  = "FORGEJO__storage__MINIO_ACCESS_KEY_ID"
            }
          }
        },
        {
          name = "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY"
          valueFrom = {
            secretKeyRef = {
              name = kubernetes_secret.packages_storage[0].metadata[0].name
              key  = "FORGEJO__storage__MINIO_SECRET_ACCESS_KEY"
            }
          }
        },
      ] : []

      oauth = local.oauth_sources

      config = {
        APP_NAME = "Arkham Horror LCG"

        server = {
          DOMAIN          = local.fqdn
          ROOT_URL        = "https://${local.fqdn}/"
          HTTP_PORT       = 3000
          SSH_LISTEN_PORT = 2222
          SSH_PORT        = 22
          DISABLE_SSH     = !var.ssh_enabled
          # Card art in the history makes this worth having from the start.
          LFS_START_SERVER = true

          # The front door. Forgejo's stock home page is a pitch for Forgejo
          # ("A painless, self-hosted Git service") and this instance needs
          # none of it: var.landing_page sends an anonymous visitor straight
          # to the sign-in page. Signed-in users still get their dashboard.
          #
          # This is cosmetic on its own -- what actually closes /explore and
          # every repository URL is REQUIRE_SIGNIN_VIEW below.
          LANDING_PAGE = var.landing_page
        }

        database = local.database_config

        service = merge(local.registration_config, {
          # The whole forge is behind the sign-in page: "any page or ... the
          # API", in the documentation's words, and anonymous git-over-HTTPS
          # with it. /explore stops listing repositories to strangers, which
          # is what this was turned on for.
          #
          # It gates on having an ACCOUNT, not on being trusted. Once the
          # OIDC source is live with auto-registration, every
          # arkhamhorror.app player can get one -- so a repository that must
          # stay unread is private as well (DEFAULT_PRIVATE below), not
          # merely signed-in-only.
          #
          # The load balancer is unaffected: DOKS health-checks kube-proxy on
          # 10256, never a Forgejo URL.
          REQUIRE_SIGNIN_VIEW = true

          REGISTER_EMAIL_CONFIRM            = false
          ENABLE_NOTIFY_MAIL                = false
          DEFAULT_KEEP_EMAIL_PRIVATE        = true
          DEFAULT_ALLOW_CREATE_ORGANIZATION = false

          # Whether the username-and-password form appears at all. Turning it
          # off leaves the OIDC button as the only way in -- including for the
          # bootstrapped admin, which is why it is a variable and why it
          # defaults to on until a login source has been proved to work.
          ENABLE_INTERNAL_SIGNIN = var.internal_signin_enabled
          # A contributor can open a pull request without forking
          # (`git push origin HEAD:refs/for/main`), which is the cheapest path
          # for a drive-by fix.
          ENABLE_BASIC_AUTHENTICATION = true
        })

        repository = {
          # "public" means visible to anyone SIGNED IN: REQUIRE_SIGNIN_VIEW
          # above is what shuts out everyone else, and it is the gate that
          # matters for keeping the forge unreadable to the internet.
          #
          # This was "private", on the reasoning that a player account should
          # not read anything. That turned out to be the wrong default for
          # what this forge is for -- a player who cannot see a repository
          # cannot fork it, and a fork is how a pull request gets made, so the
          # strict default quietly closed the contribution path it was sitting
          # next to. See var.default_repo_visibility.
          #
          # It applies at creation only. No setting here retrofits a
          # repository that already exists, in either direction; that is the
          # one thing the UI owns.
          DEFAULT_PRIVATE = var.default_repo_visibility

          # Push-to-create is off below, so this only matters if it is ever
          # turned on -- in which case a repository conjured by a push should
          # start closed rather than inherit the default above.
          DEFAULT_PUSH_CREATE_PRIVATE = true
          DEFAULT_BRANCH              = "main"
          DISABLE_HTTP_GIT            = false

          # Repositories are the admin's to create. An allowance of zero for
          # everyone else covers the new-repository form, the API and
          # migrations alike.
          #
          # Forks are deliberately exempt: a fork is how an outside
          # contributor opens a pull request, and this is the setting that
          # keeps the limit from swallowing that. It is already the default;
          # it is written out because the whole contribution path rests on it.
          MAX_CREATION_LIMIT               = 0
          ALLOW_FORK_WITHOUT_MAXIMUM_LIMIT = true

          # A push to a URL nobody created must not conjure a repository.
          # Both already default to false; the limit above would be easy to
          # walk around if either were ever switched on.
          ENABLE_PUSH_CREATE_USER = false
          ENABLE_PUSH_CREATE_ORG  = false
        }

        oauth2_client = local.oauth2_client_config

        admin = {
          # An organization of one's own is a documented way around
          # MAX_CREATION_LIMIT, so that door is shut too.
          DISABLE_REGULAR_ORG_CREATION = true
        }

        packages = {
          ENABLED = var.packages_enabled
        }

        storage = var.packages_enabled ? {
          STORAGE_TYPE   = "minio"
          MINIO_ENDPOINT = var.packages_storage_endpoint
          MINIO_BUCKET   = var.packages_storage_bucket
          MINIO_LOCATION = var.region
          MINIO_USE_SSL  = true
        } : {}

        # Redundant beside the global REQUIRE_SIGNIN_VIEW, and written out so
        # this block cannot be read as the exception to it.
        "service.explore" = {
          REQUIRE_SIGNIN_VIEW = true
        }

        actions = {
          # Nothing runs CI here yet: GitHub keeps doing that while the push
          # mirror holds. Switching this on means standing up a runner with a
          # persistent ~/.stack, or every build is a cold GHC build.
          ENABLED = false
        }

        session = {
          COOKIE_SECURE = true
        }

        # Reverse-proxy header authentication is deliberately NOT enabled.
        # Forgejo trusts that header from any peer that can reach it, so it
        # turns one stray route into administrator access -- see
        # docs/self-hosted-forge.md.
        security = {
          REVERSE_PROXY_LIMIT = 1
        }
      }
    }
  }
}

resource "helm_release" "forgejo" {
  name       = "forgejo"
  namespace  = kubernetes_namespace.forge.metadata[0].name
  repository = "oci://code.forgejo.org/forgejo-helm"
  chart      = "forgejo"
  version    = var.chart_version

  # A cold start pulls the image, formats the volume and runs the first
  # migration; the default five minutes is not always enough on a 2vcpu node.
  timeout = 900
  atomic  = true

  # Helm holds a release open until a LoadBalancer Service has an address of
  # its own, so when this returns the load balancer exists -- which is what
  # lets the DNS record below read one in the same apply.
  wait = true

  values = [yamlencode(local.forgejo_values)]
}

# Pointed at the load balancer the Service created, which is why this reads the
# Service back rather than taking an address from a variable.
data "kubernetes_service" "forgejo_http" {
  metadata {
    name      = "forgejo-http"
    namespace = kubernetes_namespace.forge.metadata[0].name
  }

  depends_on = [helm_release.forgejo]
}

locals {
  lb_ip = try(data.kubernetes_service.forgejo_http.status[0].load_balancer[0].ingress[0].ip, "")
}

resource "digitalocean_record" "forge" {
  domain = var.domain
  type   = "A"
  name   = var.subdomain
  value  = local.lb_ip
  ttl    = 300

  # Not gated on `count`, because the address is unknown until apply and
  # Terraform refuses a count it cannot predict. It does not need to be: the
  # release above waits for the load balancer, so the Service has an address by
  # the time it is read. The precondition is what happens if that ever stops
  # being true -- a sentence naming the Service, rather than an empty value
  # posted to the DNS API.
  lifecycle {
    precondition {
      condition     = local.lb_ip != ""
      error_message = "forgejo-http has no load balancer address. Check `kubectl -n forge get svc forgejo-http`, wait for DigitalOcean to assign one, then apply again."
    }
  }
}
