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

run "scheduled_by_default" {
  command = plan

  assert {
    condition     = length(azurerm_container_app_job.this.schedule_trigger_config) == 1 && length(azurerm_container_app_job.this.manual_trigger_config) == 0
    error_message = "Azure runs the batch by default."
  }
  assert {
    condition     = !azurerm_storage_account.reports.shared_access_key_enabled
    error_message = "Storage keys must stay off."
  }
}

run "manual_when_disabled" {
  command = plan
  variables {
    schedule_enabled = false
  }

  assert {
    condition     = length(azurerm_container_app_job.this.schedule_trigger_config) == 0 && length(azurerm_container_app_job.this.manual_trigger_config) == 1
    error_message = "A disabled schedule must leave only manual runs."
  }
}
