variable "sku_name" {
  description = "App Service plan SKU."
  type        = string
  default     = "B1"
}

variable "node_version" {
  description = "Node.js runtime version for the web app."
  type        = string
  default     = "20-lts"
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

# Web app hostnames are globally unique, so add a stable random suffix.
resource "random_string" "suffix" {
  length  = 6
  upper   = false
  special = false
}

locals {
  name = "${var.project}-${var.environment}"
  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "web-app"
  })
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.name}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

resource "azurerm_application_insights" "this" {
  name                = "appi-${local.name}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  workspace_id        = azurerm_log_analytics_workspace.this.id
  application_type    = "web"
  tags                = local.tags
}

resource "azurerm_service_plan" "this" {
  name                = "asp-${local.name}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  os_type             = "Linux"
  sku_name            = var.sku_name
  tags                = local.tags
}

resource "azurerm_linux_web_app" "this" {
  name                = "app-${local.name}-${random_string.suffix.result}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  service_plan_id     = azurerm_service_plan.this.id

  https_only                                     = true
  ftp_publish_basic_authentication_enabled       = false
  webdeploy_publish_basic_authentication_enabled = false

  # System-assigned identity so the app can call other Azure services without secrets.
  identity {
    type = "SystemAssigned"
  }

  site_config {
    always_on           = var.sku_name != "F1" && var.sku_name != "D1"
    ftps_state          = "Disabled"
    minimum_tls_version = "1.2"
    http2_enabled       = true

    application_stack {
      node_version = var.node_version
    }
  }

  app_settings = {
    APPLICATIONINSIGHTS_CONNECTION_STRING = azurerm_application_insights.this.connection_string
    ENVIRONMENT                           = var.environment
  }

  tags = local.tags
}

output "web_app_name" {
  value = azurerm_linux_web_app.this.name
}

output "web_app_url" {
  value = "https://${azurerm_linux_web_app.this.default_hostname}"
}

output "web_app_principal_id" {
  value = azurerm_linux_web_app.this.identity[0].principal_id
}
