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
          # Private by default, which is the only setting that keeps a
          # repository from every signed-in account once players can sign in.
          # "Public" here would still be hidden from anonymous visitors by
          # REQUIRE_SIGNIN_VIEW above -- it is the player accounts this
          # guards against, not the public.
          DEFAULT_PRIVATE             = "private"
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
