# ---------------------------------------------------------------------------
# Access for people through Entra ID groups
#
# People get Azure access through group membership, never direct role
# assignments. Groups are either created here or, when `existing_object_id` is
# set, taken from elsewhere (for example groups synced from on-premises AD or
# owned by an identity team). Joining or leaving a group then grants or removes
# access with no Terraform change.
# ---------------------------------------------------------------------------

locals {
  groups_to_create = {
    for key, g in var.access_groups : key => g if g.existing_object_id == null
  }

  access_group_object_ids = merge(
    { for key, g in azuread_group.access : key => g.object_id },
    { for key, g in var.access_groups : key => g.existing_object_id if g.existing_object_id != null },
  )
}

resource "azuread_group" "access" {
  for_each = local.groups_to_create

  display_name     = "grp-${var.project}-${each.key}"
  description      = each.value.description != "" ? each.value.description : "${each.value.role} on rg-${var.project}-${each.value.environment}"
  security_enabled = true
  owners           = [data.azuread_client_config.current.object_id]
  members          = each.value.members
}

resource "azurerm_role_assignment" "access" {
  for_each = var.access_groups

  scope                = azurerm_resource_group.workload[each.value.environment].id
  role_definition_name = each.value.role
  principal_id         = local.access_group_object_ids[each.key]
  principal_type       = "Group"
}
