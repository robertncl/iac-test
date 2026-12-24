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
  address_space       = "10.20.0.0/22"
  api_key             = "test-key-test-key-test-key"
}

run "primary_has_no_sync_job" {
  command = plan

  assert {
    condition     = length(azurerm_container_app_job.sync) == 0
    error_message = "The primary must never pull changes."
  }
  assert {
    condition     = !azurerm_postgresql_flexible_server.this.public_network_access_enabled && !azurerm_postgresql_flexible_server.this.authentication[0].password_auth_enabled
    error_message = "The database must stay private and password-free."
  }
}

run "standby_syncs_from_peer" {
  command = plan
  variables {
    role     = "standby"
    peer_url = "https://claims.example.com"
  }

  assert {
    condition     = length(azurerm_container_app_job.sync) == 1
    error_message = "A standby must have the sync job."
  }
}

run "standby_needs_peer" {
  command = plan
  variables {
    role = "standby"
  }
  expect_failures = [var.peer_url]
}

run "rejects_short_api_key" {
  command = plan
  variables {
    api_key = "short"
  }
  expect_failures = [var.api_key]
}
