terraform {
  required_version = ">= 1.6.0"

  required_providers {
    databricks = {
      source  = "databricks/databricks"
      version = "~> 1.60"
    }
  }

  # Même stockage que la couche 01, avec une clé différente.
  # terraform init -backend-config=backend.hcl
  backend "azurerm" {}
}

#############################################
# Lecture des sorties de la couche 01 depuis le state distant.
# Les variables tfstate_* sont fournies par tfstate.auto.tfvars
# (généré par scripts/bootstrap-tfstate.sh).
#############################################

data "terraform_remote_state" "infra" {
  backend = "azurerm"

  config = {
    resource_group_name  = var.tfstate_resource_group_name
    storage_account_name = var.tfstate_storage_account_name
    container_name       = var.tfstate_container_name
    key                  = "01-azure-infra.tfstate"
    use_azuread_auth     = true
  }
}

locals {
  infra = data.terraform_remote_state.infra.outputs
}

#############################################
# Provider Databricks au niveau du workspace.
# Authentification via Azure CLI (az login) : aucun token PAT à stocker.
#############################################

provider "databricks" {
  host                        = "https://${local.infra.databricks_workspace_url}"
  azure_workspace_resource_id = local.infra.databricks_workspace_id
  auth_type                   = "azure-cli"
}
