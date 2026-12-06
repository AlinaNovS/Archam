output "cluster_name" {
  value = digitalocean_kubernetes_cluster.forge.name
}

output "kubeconfig_path" {
  description = "Use it with KUBECONFIG=terraform/forgejo/kubeconfig kubectl ..."
  value       = local_sensitive_file.kubeconfig.filename
}

output "load_balancer_ip" {
  value = local.lb_ip
}

output "dns_record" {
  value = "${local.fqdn} -> ${local.lb_ip}"
}

output "url" {
  value = "https://${local.fqdn}/"
}

output "next_steps" {
  value = "See docs/self-hosted-forge.md: sign in as the admin, create the repository, push the mirror. OIDC sign-in is terraform's on both sides -- set oidc_client_secret here to match the app's OIDC_CLIENTS entry, after the app has been applied and restarted."
}
