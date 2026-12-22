locals {
  resource_group_name = var.create_workspace_resource_group ? azurerm_resource_group.spoke[0].name : var.existing_resource_group_name
}

resource "azurerm_resource_group" "spoke" {
  count = var.create_workspace_resource_group ? 1 : 0

  location = var.location
  name     = "rg-${var.resource_suffix}"
  tags     = var.tags
}

module "spoke_network" {
  source = "./modules/virtual_network"
  count  = var.workspace_vnet != null ? 1 : 0

  # Azure Parameters
  resource_suffix     = var.resource_suffix
  tags                = var.tags
  resource_group_name = local.resource_group_name
  location            = var.location

  # Networking Parameters
  vnet_cidr = var.workspace_vnet.cidr
  # NAT egress does not require a firewall route table or IP group.
  route_table_id           = null
  ipgroup_id               = null
  virtual_network_peerings = var.create_hub ? { hub = { remote_virtual_network_id = module.hub[0].vnet_id } } : { hub = { remote_virtual_network_id = var.existing_hub_vnet.vnet_id } }
  encryption_enabled       = var.workspace_vnet.encryption_enabled || try(var.workspace_security_compliance.compliance_security_profile_enabled, false) == true
  private_dns_zone_names = {
    backend = local.private_dns_zone_names.backend
    dfs     = local.private_dns_zone_names.dfs
    blob    = local.private_dns_zone_names.blob
  }
  workspace_subnets = {
    new_bits = var.workspace_vnet.new_bits
    # NAT does not use the firewall IP group, so skip subnet CIDR memberships.
    add_to_ip_group = false
  }
}

module "spoke_workspace" {
  source = "./modules/workspace"

  # Azure/Network parameters
  location                     = var.location
  resource_suffix              = var.resource_suffix
  resource_group_name          = local.resource_group_name
  tags                         = var.tags
  enhanced_security_compliance = var.workspace_security_compliance
  name_overrides               = var.workspace_name_overrides
  network_configuration        = var.create_workspace_vnet ? module.spoke_network[0].network_configuration : var.existing_workspace_vnet.network_configuration
  dns_zone_ids                 = var.create_workspace_vnet ? module.spoke_network[0].dns_zone_ids : var.existing_workspace_vnet.dns_zone_ids

  # KMS parameters
  is_kms_enabled          = var.cmk_enabled
  managed_disk_key_id     = local.cmk_managed_disk_key_id
  managed_services_key_id = local.cmk_managed_services_key_id
  key_vault_id            = local.cmk_keyvault_id

  # Account parameters
  ncc_id                   = var.create_hub ? module.hub[0].ncc_id : var.existing_ncc_id
  ncc_name                 = var.create_hub ? module.hub[0].ncc_name : var.existing_ncc_name
  network_policy_id        = var.create_hub ? module.hub[0].network_policy_id : (var.create_spoke_network_policy ? databricks_account_network_policy.spoke[0].network_policy_id : var.existing_network_policy_id)
  metastore_id             = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  provisioner_principal_id = data.azurerm_client_config.current.object_id
}

# Runs against the workspace-scoped provider (host = workspace_url, which carries the correct .usgov
# segment on Evergreen) rather than provider_config { workspace_id }, whose SDK-side host derivation
# hardcodes .databricks.azure.us and fails DNS resolution in Azure US Gov.
resource "databricks_disable_legacy_access_setting" "spoke" {
  provider = databricks.spoke_workspace

  disable_legacy_access {
    value = true
  }

  depends_on = [module.spoke_workspace]
}


module "spoke_catalog" {
  source   = "./modules/catalog"
  for_each = var.catalog_storage_accounts

  providers = {
    databricks.workspace = databricks.spoke_workspace
  }

  catalogs             = each.value.catalogs
  default_catalog_key  = each.value.default_catalog_key
  storage_account_name = each.value.storage_account_name

  # Azure/Network parameters
  dns_zone_ids        = module.spoke_workspace.dns_zone_ids
  location            = var.location
  resource_group_name = module.spoke_workspace.resource_group_name
  resource_suffix     = "${module.spoke_workspace.resource_suffix}${each.key}"
  subnet_id           = module.spoke_workspace.subnet_ids.privatelink
  tags                = module.spoke_workspace.tags

  # Account parameters
  metastore_id = var.create_hub ? module.hub[0].metastore_id : var.databricks_metastore_id
  ncc_id       = module.spoke_workspace.ncc_id
  ncc_name     = module.spoke_workspace.ncc_name

  force_destroy = var.catalog_force_destroy
}
# ---------------
# Firewall rules
# ---------------
# Creates firewall rules for spoke workspaces when using a BYO hub with an existing firewall.
# This is only used when create_hub = false and create_spoke_firewall_rules = true.

# resource "azurerm_ip_group" "spoke" {
#   count = var.create_spoke_firewall_rules ? 1 : 0

#   name                = "${var.resource_suffix}-adb-subnets"
#   resource_group_name = local.resource_group_name
#   location            = var.location
#   tags                = var.tags

#   lifecycle {
#     ignore_changes = [cidrs]
#   }
# }

# Regional service tags for the spoke network rules (same pattern as modules/hub/firewall.tf)
# data "azurerm_network_service_tags" "spoke" {
#   for_each = var.create_spoke_firewall_rules ? toset(["Sql", "Storage", "EventHub"]) : toset([])

#   location        = var.location
#   service         = each.key
#   location_filter = var.location
# }

# locals {
#   # Service tags scoped to the deployment region (same pattern as modules/hub/locals.tf)
#   spoke_fw_service_tags = { for service, tag in data.azurerm_network_service_tags.spoke : lower(service) => tag.name }
#
#   # Application rules (same pattern as modules/hub/firewall.tf)
#   spoke_fw_application_rules = var.create_spoke_firewall_rules ? [
#     for rule in [
#       {
#         name              = "IPinfo"
#         source_ip_groups  = [azurerm_ip_group.spoke[0].id]
#         destination_fqdns = ["*.ipinfo.io", "ipinfo.io"]
#         protocols = toset([
#           { port = "443", type = "Https" },
#           { port = "8080", type = "Http" },
#           { port = "80", type = "Http" }
#         ])
#       },
#       {
#         name              = "ganglia"
#         source_ip_groups  = [azurerm_ip_group.spoke[0].id]
#         destination_fqdns = ["cdnjs.cloudflare.com"]
#         protocols = toset([
#           { port = "443", type = "Https" }
#         ])
#       },
#       length(var.allowed_fqdns) > 0 ? {
#         name              = "public-repos"
#         source_ip_groups  = [azurerm_ip_group.spoke[0].id]
#         destination_fqdns = var.allowed_fqdns
#         protocols = toset([
#           { port = "443", type = "Https" }
#         ])
#       } : null
#     ] : rule if rule != null
#   ] : []
# }

# resource "azurerm_firewall_policy_rule_collection_group" "spoke" {
#   count = var.create_spoke_firewall_rules ? 1 : 0

#   name               = "${var.resource_suffix}-databricks-spoke"
#   firewall_policy_id = var.existing_firewall_policy_id
#   priority           = 300

#   network_rule_collection {
#     name     = "${var.resource_suffix}-databricks-network-rc"
#     priority = 100
#     action   = "Allow"

#     rule {
#       name                  = "adb-storage"
#       protocols             = ["TCP", "UDP"]
#       source_ip_groups      = [azurerm_ip_group.spoke[0].id]
#       destination_addresses = [lookup(local.spoke_fw_service_tags, "storage", "Storage")]
#       destination_ports     = ["443"]
#     }

#     rule {
#       name                  = "adb-sql"
#       protocols             = ["TCP"]
#       source_ip_groups      = [azurerm_ip_group.spoke[0].id]
#       destination_addresses = [lookup(local.spoke_fw_service_tags, "sql", "Sql")]
#       destination_ports     = ["3306"]
#     }

#     rule {
#       name                  = "adb-eventhub"
#       protocols             = ["TCP"]
#       source_ip_groups      = [azurerm_ip_group.spoke[0].id]
#       destination_addresses = [lookup(local.spoke_fw_service_tags, "eventhub", "EventHub")]
#       destination_ports     = ["9093"]
#     }
#   }

#   application_rule_collection {
#     name     = "${var.resource_suffix}-databricks-app-rc"
#     priority = 101
#     action   = "Allow"

#     dynamic "rule" {
#       for_each = local.spoke_fw_application_rules
#       content {
#         name              = rule.value.name
#         source_ip_groups  = rule.value.source_ip_groups
#         destination_fqdns = rule.value.destination_fqdns
#         dynamic "protocols" {
#           for_each = rule.value.protocols
#           content {
#             port = protocols.value.port
#             type = protocols.value.type
#           }
#         }
#       }
#     }
#   }
# }

# ---------------
# Network Policy
# ---------------
# Creates a network policy for spoke serverless compute when using a BYO hub.
# This is only used when create_hub = false and create_spoke_network_policy = true.

locals {
  spoke_np_allowed_domains = [for dest in var.allowed_fqdns : dest if !startswith(dest, "*.")]
  spoke_np_allowed_destinations = [
    for dest in local.spoke_np_allowed_domains :
    {
      destination               = dest
      internet_destination_type = "DNS_NAME"
    }
  ]
}

resource "databricks_account_network_policy" "spoke" {
  count = var.create_spoke_network_policy ? 1 : 0

  network_policy_id = "np-${var.resource_suffix}-restrictive"
  account_id        = var.databricks_account_id
  egress = {
    network_access = {
      restriction_mode              = "RESTRICTED_ACCESS"
      allowed_internet_destinations = local.spoke_np_allowed_destinations
      policy_enforcement = {
        enforcement_mode = "ENFORCED"
      }
    }
  }
}

# NAT egress is created only for the SRA-managed spoke network. Existing
# workspace networks retain their externally managed outbound configuration.
resource "azurerm_public_ip" "spoke_nat" {
  count = var.create_workspace_vnet && var.workspace_vnet != null ? 1 : 0

  name                = "pip-${var.resource_suffix}-nat"
  resource_group_name = local.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_nat_gateway" "spoke" {
  count = var.create_workspace_vnet && var.workspace_vnet != null ? 1 : 0

  name                = "nat-${var.resource_suffix}"
  resource_group_name = local.resource_group_name
  location            = var.location
  sku_name            = "Standard"
  tags                = var.tags
}

resource "azurerm_nat_gateway_public_ip_association" "spoke" {
  count = var.create_workspace_vnet && var.workspace_vnet != null ? 1 : 0

  nat_gateway_id       = azurerm_nat_gateway.spoke[0].id
  public_ip_address_id = azurerm_public_ip.spoke_nat[0].id
}

# Both Databricks compute subnets share the same outbound public IP.
# Private endpoint subnets do not need a NAT association.
resource "azurerm_subnet_nat_gateway_association" "spoke" {
  for_each = var.create_workspace_vnet && var.workspace_vnet != null ? toset(["host", "container"]) : toset([])

  subnet_id      = module.spoke_network[0].subnet_ids[each.key]
  nat_gateway_id = azurerm_nat_gateway.spoke[0].id
}

# Classic compute runs in the regular spoke workspace, separate from the
# serverless-only browser-authentication workspace in the hub.
data "databricks_spark_version" "spoke_classic_lts" {
  provider = databricks.spoke_workspace
  count    = var.classic_compute.enabled && var.classic_compute.spark_version == null ? 1 : 0

  long_term_support = true
  latest            = true

  # Defer the workspace API lookup until creation and admin setup are complete.
  depends_on = [module.spoke_workspace]
}

data "databricks_node_type" "spoke_classic_small" {
  provider = databricks.spoke_workspace
  count    = var.classic_compute.enabled && var.classic_compute.node_type_id == null ? 1 : 0

  category      = "General Purpose"
  min_cores     = 4
  min_memory_gb = 16

  # The workspace provider's host is unavailable during a fresh deployment plan.
  depends_on = [module.spoke_workspace]
}

resource "databricks_cluster" "spoke_classic" {
  provider = databricks.spoke_workspace
  count    = var.classic_compute.enabled ? 1 : 0

  cluster_name = "${var.resource_suffix}-classic-dev"
  spark_version = (
    var.classic_compute.spark_version != null ? var.classic_compute.spark_version :
    data.databricks_spark_version.spoke_classic_lts[0].id
  )
  node_type_id = (
    var.classic_compute.node_type_id != null ? var.classic_compute.node_type_id :
    data.databricks_node_type.spoke_classic_small[0].id
  )
  num_workers             = var.classic_compute.num_workers
  data_security_mode      = "USER_ISOLATION"
  runtime_engine          = "STANDARD"
  autotermination_minutes = var.classic_compute.autotermination_minutes
  custom_tags             = var.tags

  # Start compute after workspace configuration and managed outbound connectivity
  # are ready. Existing workspace networks must supply their own egress.
  depends_on = [
    module.spoke_workspace,
    azurerm_nat_gateway_public_ip_association.spoke,
    azurerm_subnet_nat_gateway_association.spoke,
  ]
}
