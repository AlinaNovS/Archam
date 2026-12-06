# Deliberately a root module of its own, with its own state file.
#
# The repository is where the deploy comes from, so it must not share a
# lifecycle with the thing it deploys. `terraform/` can be planned, applied and
# -- as scripts/app-shutdown.sh exists to do -- destroyed without this being in
# the blast radius, and the same in reverse. It also keeps the production
# cluster's two pinned 8GB nodes, its HPA and its PDB out of a fight with a
# forge that wants its own disk and its own load balancer.

terraform {
  required_version = ">= 1.6.0"

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.43"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.33"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.16"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

provider "digitalocean" {
  token             = var.do_token
  spaces_access_id  = var.spaces_access_id
  spaces_secret_key = var.spaces_secret_key
}

provider "kubernetes" {
  host  = digitalocean_kubernetes_cluster.forge.endpoint
  token = digitalocean_kubernetes_cluster.forge.kube_config[0].token
  cluster_ca_certificate = base64decode(
    digitalocean_kubernetes_cluster.forge.kube_config[0].cluster_ca_certificate
  )
}

provider "helm" {
  kubernetes {
    host  = digitalocean_kubernetes_cluster.forge.endpoint
    token = digitalocean_kubernetes_cluster.forge.kube_config[0].token
    cluster_ca_certificate = base64decode(
      digitalocean_kubernetes_cluster.forge.kube_config[0].cluster_ca_certificate
    )
  }
}
