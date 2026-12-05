variable "address_space" {
  description = "VNet address space."
  type        = string
}

data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

locals {
  name = "${var.project}-${var.environment}"
  tags = merge(data.azurerm_resource_group.this.tags, var.tags, {
    environment = var.environment
    deployment  = "network"
  })

  # Carve /24 subnets out of the VNet range.
  subnets = {
    app               = cidrsubnet(var.address_space, 8, 1)
    private-endpoints = cidrsubnet(var.address_space, 8, 2)
  }
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  address_space       = [var.address_space]
  tags                = local.tags
}

resource "azurerm_network_security_group" "app" {
  name                = "nsg-${local.name}-app"
  resource_group_name = data.azurerm_resource_group.this.name
  location            = data.azurerm_resource_group.this.location
  tags                = local.tags

  security_rule {
    name                       = "allow-https-inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "Internet"
    destination_address_prefix = "VirtualNetwork"
  }
}

resource "azurerm_subnet" "this" {
  for_each = local.subnets

  name                 = "snet-${each.key}"
  resource_group_name  = data.azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [each.value]

  private_endpoint_network_policies = each.key == "private-endpoints" ? "Enabled" : "Disabled"
}

resource "azurerm_subnet_network_security_group_association" "app" {
  subnet_id                 = azurerm_subnet.this["app"].id
  network_security_group_id = azurerm_network_security_group.app.id
}

output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "subnet_ids" {
  value = { for k, s in azurerm_subnet.this : k => s.id }
}
