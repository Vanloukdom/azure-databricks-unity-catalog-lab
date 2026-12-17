#############################################
# Workspace Azure Databricks
# SKU "premium" obligatoire pour Unity Catalog et les logs de diagnostic.
#############################################

resource "azurerm_databricks_workspace" "this" {
  name                        = "dbw-${local.base_name}"
  resource_group_name         = azurerm_resource_group.this.name
  location                    = azurerm_resource_group.this.location
  sku                         = "premium"
  managed_resource_group_name = "rg-${local.base_name}-dbw-managed"

  tags = local.tags
}

#############################################
# Access Connector for Azure Databricks
# = identité managée qu'Unity Catalog utilisera pour lire/écrire
#   dans le Data Lake, sans clé ni secret.
#############################################

resource "azurerm_databricks_access_connector" "unity_catalog" {
  name                = "dbac-${local.base_name}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location

  identity {
    type = "SystemAssigned"
  }

  tags = local.tags
}

# Moindre privilège : l'identité du connecteur reçoit uniquement
# "Storage Blob Data Contributor" sur le compte du Data Lake.
resource "azurerm_role_assignment" "access_connector_datalake" {
  scope                = azurerm_storage_account.datalake.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_databricks_access_connector.unity_catalog.identity[0].principal_id
}
