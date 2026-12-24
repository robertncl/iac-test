# Daily renewal batch as a Container Apps Job. Reports go to blob storage.

variable "schedule_enabled" {
  description = "Run on the schedule. Only one cloud may have this on, or notices are produced twice."
  type        = bool
  default     = true
}

variable "cron_expression" {
  description = "Schedule in UTC, five fields."
  type        = string
  default     = "0 2 * * *"
}

variable "renewal_window_days" {
  description = "Create notices for policies that renew within this many days."
  type        = number
  default     = 30
}

variable "replication_type" {
  description = "Storage redundancy: LRS, ZRS or GRS."
  type        = string
  default     = "LRS"
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

# Registry and runtime identity created by bootstrap/apps.tf.
data "azurerm_resources" "registry" {
  resource_group_name = var.resource_group_name
  type                = "Microsoft.ContainerRegistry/registries"
}

data "azurerm_user_assigned_identity" "app" {
  name                = "id-${var.project}-app-${var.environment}"
  resource_group_name = var.resource_group_name
}

# Storage account names are globally unique, so add a stable random suffix.
resource "random_string" "suffix" {
  length  = 4
  upper   = false
  special = false
}

locals {
  name     = "${var.project}-${var.environment}"
  registry = "${one(data.azurerm_resources.registry.resources).name}.azurecr.io"
  # The pipeline publishes the image under this version before it runs terraform apply.
  image_name = "policy-renewals:${trimspace(file("${path.module}/../../apps/policy-renewals/VERSION"))}"
  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "policy-renewals"
  })
}

resource "azurerm_storage_account" "reports" {
  name                = "st${var.project}${var.environment}rn${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = var.replication_type

  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  shared_access_key_enabled       = false
  default_to_oauth_authentication = true
  allow_nested_items_to_be_public = false

  blob_properties {
    versioning_enabled = true

    delete_retention_policy {
      days = 14
    }
  }

  tags = local.tags
}

resource "azurerm_storage_container" "reports" {
  name                  = "reports"
  storage_account_id    = azurerm_storage_account.reports.id
  container_access_type = "private"
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}-renewals"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_container_app_environment" "this" {
  name                       = "cae-${local.name}-renewals"
  resource_group_name        = data.azurerm_resource_group.this.name
  location                   = data.azurerm_resource_group.this.location
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  tags                       = local.tags
}

resource "azurerm_container_app_job" "this" {
  name                         = "caj-${local.name}-renewals"
  resource_group_name          = data.azurerm_resource_group.this.name
  location                     = data.azurerm_resource_group.this.location
  container_app_environment_id = azurerm_container_app_environment.this.id
  replica_timeout_in_seconds   = 600
  replica_retry_limit          = 2 # safe: a rerun replaces the same day's report

  dynamic "schedule_trigger_config" {
    for_each = var.schedule_enabled ? [1] : []
    content {
      cron_expression = var.cron_expression
    }
  }

  dynamic "manual_trigger_config" {
    for_each = var.schedule_enabled ? [] : [1]
    content {}
  }

  registry {
    server   = local.registry
    identity = data.azurerm_user_assigned_identity.app.id
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.app.id]
  }

  template {
    container {
      name   = "renewals"
      image  = "${local.registry}/${local.image_name}"
      cpu    = 0.25
      memory = "0.5Gi"

      dynamic "env" {
        for_each = {
          STORAGE_BACKEND           = "azure"
          AZURE_STORAGE_ACCOUNT_URL = "https://${azurerm_storage_account.reports.name}.blob.core.windows.net"
          STORAGE_CONTAINER         = azurerm_storage_container.reports.name
          RENEWAL_WINDOW_DAYS       = tostring(var.renewal_window_days)
          AZURE_CLIENT_ID           = data.azurerm_user_assigned_identity.app.client_id
        }
        content {
          name  = env.key
          value = env.value
        }
      }
    }
  }

  tags = local.tags
}

output "job_name" {
  value = azurerm_container_app_job.this.name
}

output "reports_container" {
  value = "https://${azurerm_storage_account.reports.name}.blob.core.windows.net/${azurerm_storage_container.reports.name}"
}
