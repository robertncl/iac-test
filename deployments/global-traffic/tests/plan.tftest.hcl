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
  apps = {
    quote-portal = {
      health_path       = "/healthz"
      azure_hostname    = "portal.azure.example"
      alicloud_hostname = "portal.ali.example"
    }
    claims-api = {
      stateful       = true
      health_path    = "/readyz"
      azure_hostname = "claims.azure.example"
    }
  }
}

run "failover_prefers_azure" {
  command = plan

  assert {
    condition     = azurerm_cdn_frontdoor_origin.app["quote-portal-azure"].priority == 1 && azurerm_cdn_frontdoor_origin.app["quote-portal-alicloud"].priority == 2
    error_message = "Azure must be priority 1 and Alibaba Cloud priority 2."
  }
  assert {
    condition     = length(azurerm_cdn_frontdoor_origin.app) == 3
    error_message = "An app without an Alibaba Cloud host gets one origin."
  }
}

run "load_balance_splits_by_weight" {
  command = plan
  variables {
    apps = {
      quote-portal = {
        mode              = "load-balance"
        azure_weight      = 70
        health_path       = "/healthz"
        azure_hostname    = "portal.azure.example"
        alicloud_hostname = "portal.ali.example"
      }
    }
  }

  assert {
    condition     = alltrue([for o in azurerm_cdn_frontdoor_origin.app : o.priority == 1])
    error_message = "Both clouds must have the same priority."
  }
  assert {
    condition     = azurerm_cdn_frontdoor_origin.app["quote-portal-azure"].weight == 70 && azurerm_cdn_frontdoor_origin.app["quote-portal-alicloud"].weight == 30
    error_message = "Weights must follow azure_weight."
  }
}

run "cloud_can_be_taken_out_of_rotation" {
  command = plan
  variables {
    apps = {
      claims-api = {
        stateful          = true
        health_path       = "/readyz"
        azure_hostname    = "claims.azure.example"
        alicloud_hostname = "claims.ali.example"
        clouds            = ["alicloud"]
      }
    }
  }

  assert {
    condition     = length(azurerm_cdn_frontdoor_origin.app) == 1 && azurerm_cdn_frontdoor_origin.app["claims-api-alicloud"].priority == 1
    error_message = "A recovered Azure must not get traffic while it is left out of clouds."
  }
}

run "stateful_app_cannot_load_balance" {
  command = plan
  variables {
    apps = {
      claims-api = { mode = "load-balance", stateful = true, health_path = "/readyz" }
    }
  }
  expect_failures = [var.apps]
}

run "nothing_until_hostnames_are_set" {
  command = plan
  variables {
    apps = {
      quote-portal = { health_path = "/healthz" }
    }
  }

  assert {
    condition     = length(azurerm_cdn_frontdoor_profile.this) == 0
    error_message = "No Front Door is needed before an app has a host name."
  }
}
