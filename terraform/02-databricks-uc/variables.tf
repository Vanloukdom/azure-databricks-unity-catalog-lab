#############################################
# Emplacement du state de la couche 01
# (renseigné automatiquement dans tfstate.auto.tfvars)
#############################################

variable "tfstate_resource_group_name" {
  description = "Groupe de ressources du stockage du state Terraform."
  type        = string
  default     = "rg-tfstate"
}

variable "tfstate_storage_account_name" {
  description = "Compte de stockage qui contient le state Terraform."
  type        = string
}

variable "tfstate_container_name" {
  description = "Conteneur du state Terraform."
  type        = string
  default     = "tfstate"
}

#############################################
# Unity Catalog et calcul
#############################################

variable "catalog_name" {
  description = "Nom du catalogue Unity Catalog créé pour le lab."
  type        = string
  default     = "lab_dataops"
}

variable "schemas" {
  description = "Schémas de l'architecture médaillon."
  type        = list(string)
  default     = ["bronze", "silver", "gold"]
}

variable "data_engineers_group" {
  description = <<-EOT
    Nom d'un groupe Databricks de niveau COMPTE (account-level) qui recevra
    les droits d'écriture sur bronze/silver. Laisser vide si vous n'en avez pas.
    Attention : un groupe local au workspace ne peut pas recevoir de droits Unity Catalog.
  EOT
  type        = string
  default     = ""
}

variable "node_type_id" {
  description = "Type de VM du cluster. Vide = plus petit type 4 cœurs avec disque local proposé par Azure."
  type        = string
  default     = ""
}

variable "autotermination_minutes" {
  description = "Arrêt automatique du cluster après inactivité (garde-fou financier)."
  type        = number
  default     = 15
}

variable "job_timezone" {
  type    = string
  default = "Europe/Paris"
}
