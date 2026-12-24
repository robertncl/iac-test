# ---------------------------------------------------------------------------
# Shared pieces for the container apps in apps/
#
# These live here, not in deployments/, because they need role assignments and
# the pipeline identities cannot create those.
#
#   cr<project><env><hash>  Container registry. One per environment, so the dev
#                           pipeline can never replace an image that prod runs.
#   id-<project>-app-<env>  Identity the apps run as. It pulls images, writes
#                           blobs and signs in to PostgreSQL without secrets.
# ---------------------------------------------------------------------------

resource "azurerm_container_registry" "apps" {
  for_each = local.envs

  # Registry names are globally unique, so derive a stable suffix from the subscription.
  name                = "cr${var.project}${each.key}${substr(sha1(var.subscription_id), 0, 6)}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = azurerm_resource_group.workload[each.key].location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = merge(local.tags, { environment = each.key })
}

resource "azurerm_user_assigned_identity" "app" {
  for_each = local.envs

  name                = "id-${var.project}-app-${each.key}"
  resource_group_name = azurerm_resource_group.workload[each.key].name
  location            = azurerm_resource_group.workload[each.key].location
  tags                = merge(local.tags, { environment = each.key, purpose = "app-runtime" })
}

resource "azurerm_role_assignment" "app_pull" {
  for_each = local.envs

  scope                = azurerm_container_registry.apps[each.key].id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.app[each.key].principal_id
  principal_type       = "ServicePrincipal"
}

# Covers every storage account in the environment's resource group, because the
# accounts are created later by the pipeline.
resource "azurerm_role_assignment" "app_blobs" {
  for_each = local.envs

  scope                = azurerm_resource_group.workload[each.key].id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.app[each.key].principal_id
  principal_type       = "ServicePrincipal"
}
