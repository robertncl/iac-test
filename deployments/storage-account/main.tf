variable "replication_type" {
  description = "Storage replication (LRS, ZRS, GRS, ...)."
  type        = string
  default     = "LRS"
}

variable "containers" {
  description = "Private blob containers to create."
  type        = list(string)
  default     = ["data"]
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

# Storage account names are globally unique, so add a stable random suffix.
resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "storage-account"
  })
}

resource "azurerm_storage_account" "this" {
  name                = substr("st${var.project}${var.environment}${random_string.suffix.result}", 0, 24)
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = var.replication_type

  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 7
    }
  }

  tags = local.tags
}

resource "azurerm_storage_container" "this" {
  for_each = toset(var.containers)

  name                  = each.key
  storage_account_id    = azurerm_storage_account.this.id
  container_access_type = "private"
}

output "storage_account_name" {
  value = azurerm_storage_account.this.name
}

output "primary_blob_endpoint" {
  value = azurerm_storage_account.this.primary_blob_endpoint
}
