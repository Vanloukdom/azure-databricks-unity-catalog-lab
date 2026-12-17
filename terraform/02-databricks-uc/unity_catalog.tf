#############################################
# 1. Storage credential
#    Fait le lien entre Unity Catalog et l'identité managée de
#    l'Access Connector (créé à l'étape 01).
#############################################

resource "databricks_storage_credential" "datalake" {
  name    = "sc-${var.catalog_name}"
  comment = "Identité managée de l'Access Connector - géré par Terraform"

  azure_managed_identity {
    access_connector_id = local.infra.access_connector_id
  }
}

#############################################
# 2. External location
#    Déclare le chemin ADLS Gen2 que Unity Catalog a le droit d'utiliser
#    avec ce credential. Databricks vérifie l'accès à la création.
#############################################

resource "databricks_external_location" "datalake" {
  name            = "el-${var.catalog_name}"
  url             = local.infra.abfss_root_url
  credential_name = databricks_storage_credential.datalake.name
  comment         = "Racine du Data Lake du lab - géré par Terraform"
}

#############################################
# 3. Catalogue + schémas (architecture médaillon)
#    storage_root : les tables managées du catalogue sont stockées
#    dans NOTRE Data Lake, et non dans le stockage par défaut du metastore.
#############################################

resource "databricks_catalog" "lab" {
  name          = var.catalog_name
  storage_root  = "${local.infra.abfss_root_url}${var.catalog_name}"
  comment       = "Catalogue du lab DataOps Azure - géré par Terraform"
  force_destroy = true

  properties = {
    purpose = "lab"
  }

  depends_on = [databricks_external_location.datalake]
}

resource "databricks_schema" "medallion" {
  for_each = toset(var.schemas)

  catalog_name  = databricks_catalog.lab.name
  name          = each.value
  comment       = "Couche ${each.value} - géré par Terraform"
  force_destroy = true
}

#############################################
# 4. Volume : zone de dépôt de fichiers bruts (CSV, JSON...)
#    gouvernée par Unity Catalog.
#############################################

resource "databricks_volume" "landing" {
  name         = "landing"
  catalog_name = databricks_catalog.lab.name
  schema_name  = databricks_schema.medallion["bronze"].name
  volume_type  = "MANAGED"
  comment      = "Fichiers bruts déposés avant ingestion"
}
