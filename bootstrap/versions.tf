terraform {
  required_version = ">= 1.9.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.0"
    }
  }

  # The bootstrap starts on LOCAL state because the state storage account does
  # not exist yet. After the first successful apply, uncomment this block, fill
  # in the values from `terraform output`, and run:
  #   terraform init -migrate-state
  #
  # backend "azurerm" {
  #   resource_group_name  = "rg-iactest-platform"     # PLACEHOLDER
  #   storage_account_name = "stiactesttfstate001"     # PLACEHOLDER
  #   container_name       = "tfstate-bootstrap"
  #   key                  = "bootstrap.tfstate"
  #   use_azuread_auth     = true
  # }
}

provider "azurerm" {
  features {}

  tenant_id       = var.tenant_id
  subscription_id = var.subscription_id

  # Shared keys are disabled on the state account, so data-plane calls use Entra ID.
  storage_use_azuread = true
}

provider "azuread" {
  tenant_id = var.tenant_id
}
