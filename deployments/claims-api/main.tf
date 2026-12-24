# Claims API on Container Apps with a private PostgreSQL server.
# Azure is the primary. The standby is alicloud/deployments/claims-api.
# To change roles, follow docs/multi-cloud-dr.md.

variable "address_space" {
  description = "VNet address space, /22 or larger."
  type        = string
}

variable "role" {
  description = "primary (reads and writes) or standby (read-only, pulls changes from peer_url)."
  type        = string
  default     = "primary"

  validation {
    condition     = contains(["primary", "standby"], var.role)
    error_message = "role must be primary or standby."
  }
}

variable "peer_url" {
  description = "Base URL of the claims API in the other cloud. Needed only when role is standby."
  type        = string
  default     = null

  validation {
    condition     = var.role == "primary" || can(regex("^https://", var.peer_url))
    error_message = "A standby needs peer_url, starting with https://."
  }
}

variable "api_key" {
  description = "Key that clients and the standby send in X-API-Key. Must be the same in both clouds."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.api_key) >= 24
    error_message = "api_key must be at least 24 characters. The pipeline reads it from the CLAIMS_API_KEY secret."
  }
}

variable "db_sku_name" {
  description = "PostgreSQL Flexible Server SKU."
  type        = string
  default     = "B_Standard_B1ms"
}

variable "min_replicas" {
  description = "Minimum running copies of the API."
  type        = number
  default     = 1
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

# PostgreSQL server names are globally unique, so add a stable random suffix.
resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  name     = "${var.project}-${var.environment}"
  registry = "${one(data.azurerm_resources.registry.resources).name}.azurecr.io"
  # The pipeline publishes the image under this version before it runs terraform apply.
  image_name = "claims-api:${trimspace(file("${path.module}/../../apps/claims-api/VERSION"))}"
  image      = "${local.registry}/${local.image_name}"

  env = {
    ROLE            = var.role
    PEER_URL        = coalesce(var.peer_url, "none")
    DB_AUTH         = "entra"
    DB_HOST         = azurerm_postgresql_flexible_server.this.fqdn
    DB_NAME         = azurerm_postgresql_flexible_server_database.claims.name
    DB_USER         = azurerm_postgresql_flexible_server_active_directory_administrator.app.principal_name
    AZURE_CLIENT_ID = data.azurerm_user_assigned_identity.app.client_id
  }

  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "claims-api"
  })
}

# --- Network ----------------------------------------------------------------

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}-claims"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  address_space       = [var.address_space]
  tags                = local.tags
}

resource "azurerm_subnet" "apps" {
  name                 = "snet-apps"
  resource_group_name  = data.azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [cidrsubnet(var.address_space, 1, 0)]

  delegation {
    name = "container-apps"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "database" {
  name                 = "snet-database"
  resource_group_name  = data.azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [cidrsubnet(var.address_space, 1, 1)]

  delegation {
    name = "postgresql"
    service_delegation {
      name    = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_private_dns_zone" "database" {
  name                = "${local.name}-claims.private.postgres.database.azure.com"
  resource_group_name = data.azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "database" {
  name                  = "claims"
  resource_group_name   = data.azurerm_resource_group.this.name
  private_dns_zone_name = azurerm_private_dns_zone.database.name
  virtual_network_id    = azurerm_virtual_network.this.id
  tags                  = local.tags
}

# --- Database (no public access, Entra ID sign-in only) -----------------------

resource "azurerm_postgresql_flexible_server" "this" {
  name                = "psql-${local.name}-claims-${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location

  version                       = "17"
  sku_name                      = var.db_sku_name
  storage_mb                    = 32768
  backup_retention_days         = 14
  delegated_subnet_id           = azurerm_subnet.database.id
  private_dns_zone_id           = azurerm_private_dns_zone.database.id
  public_network_access_enabled = false

  authentication {
    active_directory_auth_enabled = true
    password_auth_enabled         = false
    tenant_id                     = data.azurerm_user_assigned_identity.app.tenant_id
  }

  tags = local.tags

  lifecycle {
    ignore_changes = [zone] # Azure picks the zone
  }

  depends_on = [azurerm_private_dns_zone_virtual_network_link.database]
}

resource "azurerm_postgresql_flexible_server_database" "claims" {
  name      = "claims"
  server_id = azurerm_postgresql_flexible_server.this.id
}

# The app identity is the server admin so that it can create its own table.
resource "azurerm_postgresql_flexible_server_active_directory_administrator" "app" {
  server_name         = azurerm_postgresql_flexible_server.this.name
  resource_group_name = data.azurerm_resource_group.this.name
  tenant_id           = data.azurerm_user_assigned_identity.app.tenant_id
  object_id           = data.azurerm_user_assigned_identity.app.principal_id
  principal_name      = data.azurerm_user_assigned_identity.app.name
  principal_type      = "ServicePrincipal"
}

# --- API ----------------------------------------------------------------------

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}-claims"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_container_app_environment" "this" {
  name                       = "cae-${local.name}-claims"
  resource_group_name        = data.azurerm_resource_group.this.name
  location                   = data.azurerm_resource_group.this.location
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  infrastructure_subnet_id   = azurerm_subnet.apps.id

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }

  tags = local.tags

  lifecycle {
    ignore_changes = [infrastructure_resource_group_name] # named by Azure
  }
}

resource "azurerm_container_app" "api" {
  name                         = "ca-${local.name}-claims"
  resource_group_name          = data.azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"

  registry {
    server   = local.registry
    identity = data.azurerm_user_assigned_identity.app.id
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.app.id]
  }

  secret {
    name  = "api-key"
    value = var.api_key
  }

  ingress {
    external_enabled = true
    target_port      = 8080

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = 5

    http_scale_rule {
      name                = "http"
      concurrent_requests = "50"
    }

    container {
      name   = "api"
      image  = local.image
      cpu    = 0.25
      memory = "0.5Gi"

      dynamic "env" {
        for_each = local.env
        content {
          name  = env.key
          value = env.value
        }
      }

      env {
        name        = "API_KEY"
        secret_name = "api-key"
      }

      liveness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/healthz"
      }

      readiness_probe {
        transport = "HTTP"
        port      = 8080
        path      = "/readyz"
        timeout   = 10
      }
    }
  }

  tags = local.tags
}

# Exists only while Azure is the standby, to catch up before failing back.
resource "azurerm_container_app_job" "sync" {
  count = var.role == "standby" ? 1 : 0

  name                         = "caj-${local.name}-claims-sync"
  resource_group_name          = data.azurerm_resource_group.this.name
  location                     = data.azurerm_resource_group.this.location
  container_app_environment_id = azurerm_container_app_environment.this.id
  workload_profile_name        = "Consumption"
  replica_timeout_in_seconds   = 300
  replica_retry_limit          = 0

  schedule_trigger_config {
    cron_expression = "* * * * *"
  }

  registry {
    server   = local.registry
    identity = data.azurerm_user_assigned_identity.app.id
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.app.id]
  }

  secret {
    name  = "api-key"
    value = var.api_key
  }

  template {
    container {
      name    = "sync"
      image   = local.image
      command = ["python", "-m", "claims_api.sync"]
      cpu     = 0.25
      memory  = "0.5Gi"

      dynamic "env" {
        for_each = local.env
        content {
          name  = env.key
          value = env.value
        }
      }

      env {
        name        = "API_KEY"
        secret_name = "api-key"
      }
    }
  }

  tags = local.tags
}

output "hostname" {
  description = "Set as azure_hostname in deployments/global-traffic, and as peer_url in alicloud/deployments/claims-api."
  value       = azurerm_container_app.api.ingress[0].fqdn
}

output "role" {
  value = var.role
}
