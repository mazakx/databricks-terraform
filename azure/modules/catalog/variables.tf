# ----------------------------------------------------------------------------
# Storage Account variables
# ----------------------------------------------------------------------------
variable "storage_account_name" {
  type        = string
  description = "(Optional) Name of the storage account created, if not provided - a random name will be generated"
  default     = null
}

variable "storage_account_replication_type" {
  type        = string
  description = "(Optional) Replication type for the storage account"
  default     = "GRS"
}

# ----------------------------------------------------------------------------
# Azure variables
# ----------------------------------------------------------------------------
variable "resource_suffix" {
  type        = string
  description = "(Required) Naming resource_suffix for resources"
}

variable "resource_group_name" {
  type        = string
  description = "(Required) Name of the resource group containing the ADB workspace"
}

variable "location" {
  type        = string
  description = "(Required) The location for the spoke deployment"
}

variable "tags" {
  type        = map(string)
  description = "(Optional) Map of tags to attach to resources"
  default     = {}
}

variable "subnet_id" {
  type        = string
  description = "(Required) ID of the subnet to place private endpoints in"
}

variable "dns_zone_ids" {
  type        = map(string)
  description = "(Required) IDs of the private DNS zones to place private endpoint records in"
}

# ----------------------------------------------------------------------------
# Databricks variables
# ----------------------------------------------------------------------------
variable "metastore_id" {
  type        = string
  description = "(Required) The ID of the metastore to associate with the Databricks workspace"
}

variable "catalogs" {
  description = "Container/catalog pairs keyed by a stable identifier; all entries share this module's storage account."
  type = map(object({
    container_name = string
    catalog_name   = string
    isolation_mode = optional(string, "ISOLATED")
  }))

  validation {
    condition = (
      length(var.catalogs) > 0 &&
      length(distinct([for entry in values(var.catalogs) : entry.container_name])) == length(var.catalogs) &&
      length(distinct([for entry in values(var.catalogs) : lower(entry.catalog_name)])) == length(var.catalogs) &&
      alltrue([for entry in values(var.catalogs) :
        can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", entry.container_name)) &&
        !strcontains(entry.container_name, "--") &&
        length(trimspace(entry.catalog_name)) > 0 &&
        contains(["ISOLATED", "OPEN"], entry.isolation_mode)
      ])
    )
    error_message = "Supply nonempty pairs with unique valid container/catalog names and ISOLATED or OPEN isolation."
  }
}

variable "default_catalog_key" {
  description = "Optional catalog key to use as the workspace default. Set in only one module instance per workspace."
  type        = string
  default     = null

  validation {
    condition     = var.default_catalog_key == null ? true : contains(keys(var.catalogs), var.default_catalog_key)
    error_message = "default_catalog_key must identify an entry in catalogs."
  }
}

variable "force_destroy" {
  type        = bool
  description = "(Optional) Run a force destroy on the catalog if it is not empty. ONLY WORKS IF SET WHEN CATALOG IS CREATED"
  default     = false
}

variable "ncc_id" {
  type        = string
  description = "(Required) NCC ID for the workspace"
}

variable "ncc_name" {
  type        = string
  description = "Name of the NCC to use for this workspace"
}
