#############################################
# Conventions de nommage
#############################################

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

locals {
  base_name = "${var.project}-${var.environment}"
  suffix    = random_string.suffix.result

  # Un compte de stockage : 3-24 caractères, minuscules/chiffres, unique dans Azure.
  storage_account_name = substr("st${var.project}${var.environment}${local.suffix}", 0, 24)

  tags = merge(var.tags, {
    project     = var.project
    environment = var.environment
  })
}

#############################################
# Groupe de ressources
#############################################

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.base_name}"
  location = var.location
  tags     = local.tags
}
