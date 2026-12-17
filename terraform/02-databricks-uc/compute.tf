#############################################
# Cluster policy : impose les règles d'exploitation à tout cluster
# créé avec elle (coût maîtrisé, mode Unity Catalog, tags).
#############################################

data "databricks_spark_version" "lts" {
  long_term_support = true
}

data "databricks_node_type" "smallest" {
  local_disk = true
  min_cores  = 4
}

locals {
  node_type_id = var.node_type_id != "" ? var.node_type_id : data.databricks_node_type.smallest.id
}

resource "databricks_cluster_policy" "lab" {
  name = "policy-${var.catalog_name}-single-node"

  definition = jsonencode({
    # Arrêt automatique obligatoire, 60 minutes maximum
    "autotermination_minutes" = {
      type         = "range"
      maxValue     = 60
      defaultValue = var.autotermination_minutes
    }
    # Mode d'accès compatible Unity Catalog
    "data_security_mode" = {
      type  = "fixed"
      value = "SINGLE_USER"
    }
    # Un seul nœud : pas de workers
    "num_workers" = {
      type   = "fixed"
      value  = 0
      hidden = true
    }
    "spark_conf.spark.databricks.cluster.profile" = {
      type   = "fixed"
      value  = "singleNode"
      hidden = true
    }
    # Seul le type de VM choisi est autorisé
    "node_type_id" = {
      type   = "allowlist"
      values = [local.node_type_id]
    }
    # Tag de refacturation imposé
    "custom_tags.cost_center" = {
      type  = "fixed"
      value = "lab-dataops"
    }
  })
}

#############################################
# Cluster interactif mono-nœud, conforme à la policy.
#############################################

resource "databricks_cluster" "lab" {
  cluster_name            = "cl-${var.catalog_name}"
  spark_version           = data.databricks_spark_version.lts.id
  node_type_id            = local.node_type_id
  policy_id               = databricks_cluster_policy.lab.id
  autotermination_minutes = var.autotermination_minutes
  num_workers             = 0

  data_security_mode = "SINGLE_USER"
  single_user_name   = data.databricks_current_user.me.user_name

  spark_conf = {
    "spark.databricks.cluster.profile" = "singleNode"
    "spark.master"                     = "local[*]"
  }

  custom_tags = {
    "ResourceClass" = "SingleNode"
    "cost_center"   = "lab-dataops"
  }

  # Ne pas laisser Terraform attendre le démarrage complet du cluster
  # à chaque apply.
  no_wait = true
}
