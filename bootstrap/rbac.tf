# ---------------------------------------------------------------------------
# RBAC for pipeline identities
# ---------------------------------------------------------------------------

locals {
  state_container_scope = {
    for env in local.envs :
    env => "${azurerm_storage_account.tfstate.id}/blobServices/default/containers/${azurerm_storage_container.tfstate[env].name}"
  }
}

# --- Deploy identities: change their own environment only -------------------

resource "azurerm_role_assignment" "deploy_workload" {
  for_each = local.envs

  scope                = azurerm_resource_group.workload[each.key].id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "deploy_state" {
  for_each = local.envs

  scope                = local.state_container_scope[each.key]
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.deploy[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# --- Plan identity: read everything, change nothing --------------------------
#
# Built-in "Reader" is not enough for `terraform plan`: the azurerm provider
# calls a few POST "list" actions while refreshing resources (storage account
# keys, App Service settings, Container Apps secrets). This custom role is Reader plus those actions.
resource "azurerm_role_definition" "terraform_plan" {
  name        = "${var.project}-terraform-plan"
  scope       = "/subscriptions/${var.subscription_id}"
  description = "Read-only access plus the list actions azurerm needs to refresh state during terraform plan."

  permissions {
    actions = [
      "*/read",
      "Microsoft.Storage/storageAccounts/listKeys/action",
      "Microsoft.Web/sites/config/list/action",
      "Microsoft.Web/sites/slots/config/list/action",
      "Microsoft.App/containerApps/listSecrets/action",
      "Microsoft.App/jobs/listSecrets/action",
      "Microsoft.OperationalInsights/workspaces/sharedKeys/action",
    ]
    not_actions = []
  }

  assignable_scopes = [for rg in azurerm_resource_group.workload : rg.id]
}

resource "azurerm_role_assignment" "plan_workload" {
  for_each = local.envs

  scope              = azurerm_resource_group.workload[each.key].id
  role_definition_id = azurerm_role_definition.terraform_plan.role_definition_resource_id
  principal_id       = azurerm_user_assigned_identity.plan.principal_id
  principal_type     = "ServicePrincipal"
}

# `terraform plan` takes a blob lease to lock state, so it needs write access to
# the container even though it never changes the state itself.
resource "azurerm_role_assignment" "plan_state" {
  for_each = local.envs

  scope                = local.state_container_scope[each.key]
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.plan.principal_id
  principal_type       = "ServicePrincipal"
}
