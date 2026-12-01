output "storage_account_id" {
  description = "ID of the Azure Storage Account for these catalogs"
  value       = azurerm_storage_account.data_storage_account.id
}

output "external_location_ids" {
  description = "External location IDs keyed by pair identifier"
  value       = { for key, location in databricks_external_location.external_location : key => location.id }
}

output "access_connector_mi_id" {
  description = "Managed identity ID of the access connector"
  value       = local.access_connector_mi_id
}

output "catalog_names" {
  description = "Catalog names keyed by pair identifier"
  value       = { for key, catalog in databricks_catalog.catalog : key => catalog.name }
}
