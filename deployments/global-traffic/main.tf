# Public entry point for both clouds: Azure Front Door.
#
# Each app gets its own Front Door address and an origin group with two origins:
#   failover      The first cloud in "clouds" takes all traffic. The next takes over when it fails its health checks.
#   load-balance  Both clouds take traffic, split by azure_weight. Only for apps that keep no data.

variable "apps" {
  description = "Apps to publish. An app is skipped until a cloud in its clouds list has a host name, so this can be applied before the apps exist."
  type = map(object({
    mode              = optional(string, "failover")
    stateful          = optional(bool, false)
    health_path       = string
    azure_hostname    = optional(string)
    alicloud_hostname = optional(string)
    # In order of preference. Leave a cloud out to stop sending it traffic.
    clouds       = optional(list(string), ["azure", "alicloud"])
    azure_weight = optional(number, 80) # percent, used by load-balance
  }))

  validation {
    condition     = alltrue([for a in var.apps : contains(["failover", "load-balance"], a.mode)])
    error_message = "mode must be failover or load-balance."
  }

  validation {
    condition = alltrue([
      for a in var.apps : length(a.clouds) > 0 && length(distinct(a.clouds)) == length(a.clouds)
      && length(setsubtract(a.clouds, ["azure", "alicloud"])) == 0
    ])
    error_message = "clouds must list azure, alicloud or both, once each."
  }

  validation {
    condition     = alltrue([for a in var.apps : !(a.stateful && a.mode == "load-balance")])
    error_message = "A stateful app cannot use load-balance: only the primary cloud accepts writes."
  }

  validation {
    condition     = alltrue([for a in var.apps : a.azure_weight >= 1 && a.azure_weight <= 99])
    error_message = "azure_weight must be from 1 to 99."
  }

  validation {
    condition     = alltrue([for a in var.apps : !can(regex("[:/]", "${a.azure_hostname != null ? a.azure_hostname : ""}${a.alicloud_hostname != null ? a.alicloud_hostname : ""}"))])
    error_message = "Use host names only, without https:// or a path."
  }
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

locals {
  name = "${var.project}-${var.environment}"

  origins = merge([
    for name, app in var.apps : {
      for cloud, host in { azure = app.azure_hostname, alicloud = app.alicloud_hostname } :
      "${name}-${cloud}" => {
        app      = name
        host     = host
        priority = app.mode == "load-balance" ? 1 : index(app.clouds, cloud) + 1
        weight   = cloud == "azure" ? app.azure_weight : 100 - app.azure_weight
      } if host != null && contains(app.clouds, cloud)
    }
  ]...)

  apps = { for name, app in var.apps : name => app if contains([for o in local.origins : o.app], name) }

  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "global-traffic"
  })
}

resource "azurerm_cdn_frontdoor_profile" "this" {
  count = length(local.apps) > 0 ? 1 : 0

  name                     = "afd-${local.name}"
  resource_group_name      = data.azurerm_resource_group.this.name
  sku_name                 = "Standard_AzureFrontDoor"
  response_timeout_seconds = 30
  tags                     = local.tags
}

resource "azurerm_cdn_frontdoor_endpoint" "app" {
  for_each = local.apps

  name                     = "${local.name}-${each.key}"
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this[0].id
  tags                     = local.tags
}

resource "azurerm_cdn_frontdoor_origin_group" "app" {
  for_each = local.apps

  name                     = each.key
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this[0].id
  session_affinity_enabled = false

  health_probe {
    protocol            = "Https"
    request_type        = "GET"
    path                = each.value.health_path
    interval_in_seconds = 30
  }

  load_balancing {
    sample_size                 = 4
    successful_samples_required = 3
    # Front Door prefers the fastest origin. A wide band lets the weights decide instead.
    additional_latency_in_milliseconds = each.value.mode == "load-balance" ? 1000 : 50
  }
}

resource "azurerm_cdn_frontdoor_origin" "app" {
  for_each = local.origins

  name                           = each.key
  cdn_frontdoor_origin_group_id  = azurerm_cdn_frontdoor_origin_group.app[each.value.app].id
  enabled                        = true
  host_name                      = each.value.host
  origin_host_header             = each.value.host
  certificate_name_check_enabled = true
  priority                       = each.value.priority
  weight                         = each.value.weight
}

resource "azurerm_cdn_frontdoor_rule_set" "this" {
  count = length(local.apps) > 0 ? 1 : 0

  name                     = "apps"
  cdn_frontdoor_profile_id = azurerm_cdn_frontdoor_profile.this[0].id
}

# Function Compute adds "Content-Disposition: attachment" on its default domain,
# which would make browsers download the portal instead of showing it.
resource "azurerm_cdn_frontdoor_rule" "inline" {
  count = length(local.apps) > 0 ? 1 : 0

  name                      = "ShowInline"
  cdn_frontdoor_rule_set_id = azurerm_cdn_frontdoor_rule_set.this[0].id
  order                     = 1

  actions {
    response_header_action {
      header_action = "Delete"
      header_name   = "Content-Disposition"
    }
  }

  depends_on = [azurerm_cdn_frontdoor_origin_group.app, azurerm_cdn_frontdoor_origin.app]
}

resource "azurerm_cdn_frontdoor_route" "app" {
  for_each = local.apps

  name                          = each.key
  cdn_frontdoor_endpoint_id     = azurerm_cdn_frontdoor_endpoint.app[each.key].id
  cdn_frontdoor_origin_group_id = azurerm_cdn_frontdoor_origin_group.app[each.key].id
  cdn_frontdoor_origin_ids      = [for key, o in local.origins : azurerm_cdn_frontdoor_origin.app[key].id if o.app == each.key]
  cdn_frontdoor_rule_set_ids    = [azurerm_cdn_frontdoor_rule_set.this[0].id]
  patterns_to_match             = ["/*"]
  supported_protocols           = ["Http", "Https"]
  https_redirect_enabled        = true
  forwarding_protocol           = "HttpsOnly"
}

output "urls" {
  description = "Public address of each app."
  value       = { for name, e in azurerm_cdn_frontdoor_endpoint.app : name => "https://${e.host_name}" }
}
