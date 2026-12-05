output "tenant_id" {
  value = var.tenant_id
}

output "subscription_id" {
  value = var.subscription_id
}

output "state_resource_group_name" {
  value = azurerm_resource_group.platform.name
}

output "state_storage_account_name" {
  value = azurerm_storage_account.tfstate.name
}

output "workload_resource_groups" {
  value = { for env, rg in azurerm_resource_group.workload : env => rg.name }
}

output "plan_identity_client_id" {
  value = azurerm_user_assigned_identity.plan.client_id
}

output "deploy_identity_client_ids" {
  value = { for env, id in azurerm_user_assigned_identity.deploy : env => id.client_id }
}

output "access_group_object_ids" {
  value = local.access_group_object_ids
}

# Paste into a shell where the GitHub CLI is logged in to set every variable
# the pipeline needs. Client and tenant IDs are identifiers, not secrets, so
# they are stored as GitHub variables rather than secrets.
output "github_setup_commands" {
  value = join("\n", concat(
    [
      "# Repository-level variables",
      "gh variable set AZURE_TENANT_ID         --repo ${var.github_repository} --body '${var.tenant_id}'",
      "gh variable set AZURE_SUBSCRIPTION_ID   --repo ${var.github_repository} --body '${var.subscription_id}'",
      "gh variable set AZURE_PLAN_CLIENT_ID    --repo ${var.github_repository} --body '${azurerm_user_assigned_identity.plan.client_id}'",
      "gh variable set TFSTATE_RESOURCE_GROUP  --repo ${var.github_repository} --body '${azurerm_resource_group.platform.name}'",
      "gh variable set TFSTATE_STORAGE_ACCOUNT --repo ${var.github_repository} --body '${azurerm_storage_account.tfstate.name}'",
      "",
      "# Environment-level variables (create the environments first, see docs/azure-permissions-setup.md)",
    ],
    [
      for env, id in azurerm_user_assigned_identity.deploy :
      "gh variable set AZURE_CLIENT_ID --repo ${var.github_repository} --env ${env} --body '${id.client_id}'"
    ],
  ))
}
