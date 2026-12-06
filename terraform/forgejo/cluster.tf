locals {
  name = var.project_name
  fqdn = "${var.subdomain}.${var.domain}"

  k8s_version = var.k8s_version != "" ? var.k8s_version : data.digitalocean_kubernetes_versions.available.latest_version

  common_tags = [
    "project:${var.project_name}",
    "managed-by:terraform",
  ]
}

resource "digitalocean_vpc" "forge" {
  name     = "${local.name}-vpc"
  region   = var.region
  ip_range = "10.30.0.0/16"
}

# DigitalOcean retires a patch slug within weeks of publishing the next one, so
# a version written into this config is a time bomb: `1.35.5-do.2` was current
# when the module was written and the API now rejects it outright. Ask what is
# on offer instead, and let var.k8s_version override only when a specific slug
# is wanted.
data "digitalocean_kubernetes_versions" "available" {}

resource "digitalocean_kubernetes_cluster" "forge" {
  name     = "${local.name}-doks"
  region   = var.region
  version  = local.k8s_version
  vpc_uuid = digitalocean_vpc.forge.id

  auto_upgrade  = true
  surge_upgrade = true

  maintenance_policy {
    start_time = "06:00"
    day        = "sunday"
  }

  node_pool {
    name       = "${local.name}-pool"
    size       = var.node_size
    node_count = var.node_count
    auto_scale = false

    tags = local.common_tags
    labels = {
      role = "forge"
    }
  }

  tags = local.common_tags

  lifecycle {
    # Same trap as the app cluster: `version` forces replacement, DO's
    # auto-upgrade moves it on its own within weeks, and without this the
    # config sits permanently armed to destroy and recreate the cluster the
    # repository lives on. var.k8s_version is the creation version only.
    ignore_changes = [version]
  }
}

resource "local_sensitive_file" "kubeconfig" {
  content         = digitalocean_kubernetes_cluster.forge.kube_config[0].raw_config
  filename        = "${path.module}/kubeconfig"
  file_permission = "0600"
}
