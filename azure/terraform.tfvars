databricks_account_id   = "85ec6d5b-490a-49d5-8ccf-dc1df6aa87cf"
location                = "uksouth" #https://github.com/claranet/terraform-azurerm-regions/blob/master/REGIONS.md
resource_suffix         = "sra"
subscription_id         = "4945e910-4d67-4cbc-ba52-41fa71b525c7"
hub_resource_suffix     = "srahub"
hub_vnet_cidr           = "10.100.0.0/16"
workspace_vnet          = { cidr = "10.101.0.0/16" }
catalog_force_destroy   = true
metastore_force_destroy = true
sat_force_destroy       = true

# Use a VM family with sufficient UK South quota for the driver and worker.
classic_compute = {
  node_type_id = "Standard_D4ds_v6"
}
