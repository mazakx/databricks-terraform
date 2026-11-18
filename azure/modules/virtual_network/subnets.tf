# Create workspace subnets
resource "azurerm_subnet" "workspace_subnets" {
  for_each = local.workspace_subnets

  name                 = "${module.naming.subnet.name}-${each.key}"
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name

  address_prefixes = [module.subnet_addrs.network_cidr_blocks[each.key]]

  delegation {
    name = "databricks-container-subnet-delegation"

    service_delegation {
      name = "Microsoft.Databricks/workspaces"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
        "Microsoft.Network/virtualNetworks/subnets/prepareNetworkPolicies/action",
        "Microsoft.Network/virtualNetworks/subnets/unprepareNetworkPolicies/action",
      ]
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "workspace_subnets" {
  for_each = azurerm_subnet.workspace_subnets

  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.this.id
}

# Associate the route table with the host subnet
# Firewall setup
# resource "azurerm_subnet_route_table_association" "workspace_subnets" {
#   for_each = azurerm_subnet.workspace_subnets

#   subnet_id      = each.value.id
#   route_table_id = var.route_table_id
# }




# Route table associations are optional because NAT Gateway provides
# outbound internet connectivity without requiring user-defined routes.
# Unlike Azure Firewall, NAT Gateway is associated directly with subnets
# and cannot provide outbound connectivity across peered VNets.
#
# If a route table ID is provided, associate it with the workspace subnets.
# Otherwise, create no route table associations.
resource "azurerm_subnet_route_table_association" "workspace_subnets" {
  for_each = var.route_table_id != null ? azurerm_subnet.workspace_subnets : {}

  subnet_id      = each.value.id
  route_table_id = var.route_table_id
}

# Add the host CIDR only when workspace subnets are created, IP-group
# membership is requested, and an IP-group ID is supplied. The create check
# prevents referencing a missing host subnet; a null ID skips membership for NAT.
resource "azurerm_ip_group_cidr" "workspace_subnet_host" {
  count = (
    var.workspace_subnets.create &&
    var.workspace_subnets.add_to_ip_group &&
    var.ipgroup_id != null
  ) ? 1 : 0

  ip_group_id = var.ipgroup_id
  cidr        = azurerm_subnet.workspace_subnets["host"].address_prefixes[0]
}

# Apply the same guards to container CIDR membership: require workspace subnet
# creation, membership opt-in, and a supplied IP-group ID. This avoids referencing
# a missing container subnet and skips membership when the ID is null for NAT.
resource "azurerm_ip_group_cidr" "workspace_subnet_container" {
  count = (
    var.workspace_subnets.create &&
    var.workspace_subnets.add_to_ip_group &&
    var.ipgroup_id != null
  ) ? 1 : 0

  ip_group_id = var.ipgroup_id
  cidr        = azurerm_subnet.workspace_subnets["container"].address_prefixes[0]
}

# Create the privatelink subnet
resource "azurerm_subnet" "privatelink" {
  name                 = "${module.naming.subnet.name}-pl"
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name

  address_prefixes = [module.subnet_addrs.network_cidr_blocks["privatelink"]]
}

# Create any extra subnets
resource "azurerm_subnet" "extra" {
  for_each = var.extra_subnets

  name                 = each.value.name
  resource_group_name  = azurerm_virtual_network.this.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [module.subnet_addrs.network_cidr_blocks[each.value.name]]
}
