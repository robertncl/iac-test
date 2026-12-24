# Customer web app on App Service. It is stateless, so it can run in both clouds at once.

variable "sku_name" {
  description = "App Service plan SKU (B1 or larger, because the app is always on)."
  type        = string
  default     = "B1"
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

# Web app hostnames are globally unique, so add a stable random suffix.
resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  name     = "${var.project}-${var.environment}"
  registry = "${one(data.azurerm_resources.registry.resources).name}.azurecr.io"
  # The pipeline publishes the image under this version before it runs terraform apply.
  image_name = "quote-portal:${trimspace(file("${path.module}/../../apps/quote-portal/VERSION"))}"
  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "quote-portal"
  })
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}-portal"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_application_insights" "this" {
  name                = "appi-${local.name}-portal"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  workspace_id        = azurerm_log_analytics_workspace.this.id
  application_type    = "web"
  tags                = local.tags
}

resource "azurerm_service_plan" "this" {
  name                = "asp-${local.name}-portal"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  os_type             = "Linux"
  sku_name            = var.sku_name
  tags                = local.tags
}

resource "azurerm_linux_web_app" "this" {
  name                = "app-${local.name}-portal-${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  service_plan_id     = azurerm_service_plan.this.id

  https_only                                     = true
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.app.id]
  }

  site_config {
    always_on                                     = true
    ftps_state                                    = "Disabled"
    minimum_tls_version                           = "1.2"
    http2_enabled                                 = true
    health_check_path                             = "/healthz"
    health_check_eviction_time_in_min             = 5
    container_registry_use_managed_identity       = true
    container_registry_managed_identity_client_id = data.azurerm_user_assigned_identity.app.client_id

    application_stack {
      docker_registry_url = "https://${local.registry}"
      docker_image_name   = local.image_name
    }
  }

  app_settings = {
    APPLICATIONINSIGHTS_CONNECTION_STRING = azurerm_application_insights.this.connection_string
    ENVIRONMENT                           = "${var.environment}, Azure"
    WEBSITES_PORT                         = "8080"
    WEBSITES_ENABLE_APP_SERVICE_STORAGE   = "false"
  }

  tags = local.tags
}

output "hostname" {
  description = "Set as azure_hostname in deployments/global-traffic."
  value       = azurerm_linux_web_app.this.default_hostname
}
