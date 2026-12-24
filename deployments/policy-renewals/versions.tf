terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial backend configuration. The pipeline supplies the rest with -backend-config:
  #   resource_group_name  = $TFSTATE_RESOURCE_GROUP
  #   storage_account_name = $TFSTATE_STORAGE_ACCOUNT
  #   container_name       = tfstate-<environment>
  #   key                  = policy-renewals.tfstate
  # Authentication is OIDC (ARM_USE_OIDC=true) against Entra ID, with no storage keys.
  backend "azurerm" {
    use_azuread_auth = true
  }
}

provider "azurerm" {
  features {
    storage {
      # Shared keys are off, so manage storage through the Azure control plane only.
      data_plane_available = false
    }
  }

  # Pipeline identities only have rights on their resource group, so they cannot
  # register resource providers. Providers are registered once during setup
  # (see docs/azure-permissions-setup.md).
  resource_provider_registrations = "none"
}
