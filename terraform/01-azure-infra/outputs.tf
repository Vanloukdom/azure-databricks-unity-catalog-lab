output "resource_group_name" {
  value = azurerm_resource_group.this.name
}

output "databricks_workspace_id" {
  description = "ID Azure du workspace (utilisé par le provider Databricks)."
  value       = azurerm_databricks_workspace.this.id
}

output "databricks_workspace_url" {
  description = "URL du workspace, sans https://"
  value       = azurerm_databricks_workspace.this.workspace_url
}

output "access_connector_id" {
  description = "ID de l'Access Connector utilisé par le storage credential Unity Catalog."
  value       = azurerm_databricks_access_connector.unity_catalog.id
}

output "storage_account_name" {
  value = azurerm_storage_account.datalake.name
}

output "unity_catalog_container" {
  value = azurerm_storage_container.unity_catalog.name
}

output "abfss_root_url" {
  description = "Racine ADLS Gen2 au format abfss://"
  value       = "abfss://${azurerm_storage_container.unity_catalog.name}@${azurerm_storage_account.datalake.name}.dfs.core.windows.net/"
}

output "log_analytics_workspace_name" {
  value = azurerm_log_analytics_workspace.this.name
}
