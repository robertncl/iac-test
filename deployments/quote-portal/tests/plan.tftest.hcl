# Runs without cloud access: terraform init -backend=false && terraform test
mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      location = "eastus"
      tags     = {}
    }
  }
  mock_data "azurerm_resources" {
    defaults = {
      resources = [{ name = "criactestdev123456", id = "x", type = "x", location = "x", resource_group_name = "x", tags = {} }]
    }
  }
  mock_data "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/app"
      client_id    = "00000000-0000-0000-0000-000000000001"
      principal_id = "00000000-0000-0000-0000-000000000002"
      tenant_id    = "00000000-0000-0000-0000-000000000003"
    }
  }
}

variables {
  environment         = "dev"
  resource_group_name = "rg-iactest-dev"
}

run "pulls_image_with_managed_identity" {
  command = plan

  assert {
    condition     = azurerm_linux_web_app.this.site_config[0].application_stack[0].docker_registry_url == "https://criactestdev123456.azurecr.io"
    error_message = "The app must use the environment's own registry."
  }
  assert {
    condition     = can(regex("^quote-portal:[0-9.]+$", azurerm_linux_web_app.this.site_config[0].application_stack[0].docker_image_name))
    error_message = "The image must be pinned to the app's VERSION."
  }
}
