#############################################
# Gouvernance des accès (Unity Catalog)
#
# Modèle de droits du lab :
#  - Vous (utilisateur courant)   : tous les droits sur le catalogue
#  - Groupe data engineers (opt.) : lecture/écriture sur bronze & silver
#  - Tous les utilisateurs        : lecture seule sur gold
#
# ATTENTION : databricks_grants est "autoritaire" : il REMPLACE tous les
# droits existants sur l'objet par ceux déclarés ici. Tout droit ajouté
# à la main dans l'interface sera supprimé au prochain apply (c'est voulu :
# le code est la source de vérité).
#############################################

data "databricks_current_user" "me" {}

locals {
  has_de_group = var.data_engineers_group != ""
}

# --- Catalogue ---------------------------------------------------------

resource "databricks_grants" "catalog" {
  catalog = databricks_catalog.lab.name

  grant {
    principal  = data.databricks_current_user.me.user_name
    privileges = ["ALL_PRIVILEGES"]
  }

  # "account users" = groupe intégré contenant tous les utilisateurs du compte.
  grant {
    principal  = "account users"
    privileges = ["USE_CATALOG"]
  }

  dynamic "grant" {
    for_each = local.has_de_group ? [1] : []
    content {
      principal  = var.data_engineers_group
      privileges = ["USE_CATALOG"]
    }
  }
}

# --- Schémas bronze & silver : écriture pour les data engineers ----------

resource "databricks_grants" "engineering_schemas" {
  for_each = local.has_de_group ? toset(["bronze", "silver"]) : toset([])

  schema = "${databricks_catalog.lab.name}.${databricks_schema.medallion[each.value].name}"

  grant {
    principal  = var.data_engineers_group
    privileges = ["USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE", "READ_VOLUME", "WRITE_VOLUME"]
  }
}

# --- Schéma gold : lecture seule pour tout le monde ----------------------

resource "databricks_grants" "gold" {
  schema = "${databricks_catalog.lab.name}.${databricks_schema.medallion["gold"].name}"

  grant {
    principal  = "account users"
    privileges = ["USE_SCHEMA", "SELECT"]
  }

  dynamic "grant" {
    for_each = local.has_de_group ? [1] : []
    content {
      principal  = var.data_engineers_group
      privileges = ["USE_SCHEMA", "SELECT", "MODIFY", "CREATE_TABLE"]
    }
  }
}

# --- External location : seul le propriétaire (vous) peut l'utiliser ---
# Les autres passent obligatoirement par le catalogue : aucun accès
# direct aux fichiers du Data Lake.
