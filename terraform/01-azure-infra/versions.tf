terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # State distant dans Azure Storage, verrouillé automatiquement par un
  # "lease" sur le blob pendant chaque plan/apply.
  # Configuration partielle : les valeurs sont dans backend.hcl, généré par
  # scripts/bootstrap-tfstate.sh -> terraform init -backend-config=backend.hcl
  backend "azurerm" {}
}

provider "azurerm" {
  features {
    resource_group {
      # Permet un "terraform destroy" propre même si Databricks a créé
      # des ressources annexes dans le groupe de ressources.
      prevent_deletion_if_contains_resources = false
    }
  }

  # Authentification : Azure CLI (az login). L'ID d'abonnement est
  # obligatoire depuis azurerm 4.x.
  subscription_id = var.subscription_id
}
