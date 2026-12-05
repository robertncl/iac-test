data "azurerm_client_config" "current" {}

data "azuread_client_config" "current" {}

locals {
  envs = toset(var.environments)

  tags = merge(var.tags, {
    project    = var.project
    managed_by = "terraform-bootstrap"
  })

  # GitHub Actions OIDC token settings for workload identity federation.
  github_oidc_issuer   = "https://token.actions.githubusercontent.com"
  github_oidc_audience = ["api://AzureADTokenExchange"]
}

# Holds shared platform resources: Terraform state and pipeline identities.
resource "azurerm_resource_group" "platform" {
  name     = "rg-${var.project}-platform"
  location = var.location
  tags     = local.tags
}

# One resource group per environment. The sample deployments put their
# resources here, and pipeline identities only get rights on these groups.
resource "azurerm_resource_group" "workload" {
  for_each = local.envs

  name     = "rg-${var.project}-${each.key}"
  location = var.location
  tags     = merge(local.tags, { environment = each.key })
}
