#############################################
# Azure Data Lake Storage Gen2
# = compte de stockage avec espace de noms hiérarchique (HNS)
#############################################

resource "azurerm_storage_account" "datalake" {
  name                     = local.storage_account_name
  resource_group_name      = azurerm_resource_group.this.name
  location                 = azurerm_resource_group.this.location
  account_kind             = "StorageV2"
  account_tier             = "Standard"
  account_replication_type = "LRS"

  # C'est ce paramètre qui transforme un compte Blob en Data Lake Gen2.
  is_hns_enabled = true

  # Durcissement de base
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  tags = local.tags
}

# Conteneur unique qui servira de racine au catalogue Unity Catalog.
# Avec azurerm 4.x, storage_account_id passe par l'API Azure Resource Manager :
# pas besoin d'accès "data plane" pour le créer.
resource "azurerm_storage_container" "unity_catalog" {
  name                  = "unity-catalog"
  storage_account_id    = azurerm_storage_account.datalake.id
  container_access_type = "private"
}
