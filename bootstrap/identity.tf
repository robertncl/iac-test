# ---------------------------------------------------------------------------
# Pipeline identities (workload identity federation, so no client secrets)
#
# User-assigned managed identities are used instead of app registrations: they
# need no Entra ID directory permissions to create and they cannot have secrets
# added to them.
#
#   id-<project>-deploy-<env>  Used by apply jobs that run in the GitHub
#                              environment <env>. Contributor on that env's
#                              resource group only.
#   id-<project>-plan          Used by pull-request plans and manual plans on
#                              the default branch. Read-only on workloads.
# ---------------------------------------------------------------------------

resource "azurerm_user_assigned_identity" "deploy" {
  for_each = local.envs

  name                = "id-${var.project}-deploy-${each.key}"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  tags                = merge(local.tags, { environment = each.key, purpose = "terraform-apply" })
}

# Only jobs that declare `environment: <env>` get a token with this subject, so
# GitHub environment protection rules (reviewers, branch rules) gate who can
# deploy to each environment.
resource "azurerm_federated_identity_credential" "deploy" {
  for_each = local.envs

  name                = "github-${replace(var.github_repository, "/", "-")}-env-${each.key}"
  resource_group_name = azurerm_resource_group.platform.name
  parent_id           = azurerm_user_assigned_identity.deploy[each.key].id
  issuer              = local.github_oidc_issuer
  audience            = local.github_oidc_audience
  subject             = "repo:${var.github_repository}:environment:${each.key}"
}

resource "azurerm_user_assigned_identity" "plan" {
  name                = "id-${var.project}-plan"
  resource_group_name = azurerm_resource_group.platform.name
  location            = azurerm_resource_group.platform.location
  tags                = merge(local.tags, { purpose = "terraform-plan" })
}

locals {
  plan_subjects = {
    "pull-request"   = "repo:${var.github_repository}:pull_request"
    "default-branch" = "repo:${var.github_repository}:ref:refs/heads/${var.github_default_branch}"
  }
}

resource "azurerm_federated_identity_credential" "plan" {
  for_each = local.plan_subjects

  name                = "github-${replace(var.github_repository, "/", "-")}-${each.key}"
  resource_group_name = azurerm_resource_group.platform.name
  parent_id           = azurerm_user_assigned_identity.plan.id
  issuer              = local.github_oidc_issuer
  audience            = local.github_oidc_audience
  subject             = each.value
}
