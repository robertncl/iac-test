output "account_id" {
  value = local.account_id
}

output "registry" {
  description = "Public registry host that the pipeline pushes images to."
  value       = alicloud_cr_repo.apps["claims-api"].domain_list[0].public
}

# Account IDs and host names are identifiers, not secrets. They are repository
# variables, because pull-request plans run outside a GitHub environment.
output "github_setup_commands" {
  value = join("\n", [
    "gh variable set ALICLOUD_ACCOUNT_ID_${upper(var.environment)} --repo ${var.github_repository} --body '${local.account_id}'",
    "gh variable set ALICLOUD_REGISTRY_${upper(var.environment)} --repo ${var.github_repository} --body '${alicloud_cr_repo.apps["claims-api"].domain_list[0].public}'",
    "gh variable set ALICLOUD_REGION --repo ${var.github_repository} --body '${var.region}'",
    "gh variable set ALICLOUD_ENABLED --repo ${var.github_repository} --body 'true'",
  ])
}
