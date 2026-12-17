variable "subscription_id" {
  description = "ID de l'abonnement Azure (az account show --query id -o tsv)."
  type        = string
}

variable "project" {
  description = "Préfixe court utilisé dans le nom des ressources (minuscules, sans tiret)."
  type        = string
  default     = "dataops"

  validation {
    condition     = can(regex("^[a-z0-9]{3,10}$", var.project))
    error_message = "project doit contenir 3 à 10 caractères minuscules ou chiffres."
  }
}

variable "environment" {
  description = "Nom de l'environnement (dev, rec, prod...)."
  type        = string
  default     = "dev"
}

variable "location" {
  description = "Région Azure."
  type        = string
  default     = "francecentral"
}

variable "log_retention_days" {
  description = "Durée de rétention des logs dans Log Analytics."
  type        = number
  default     = 30
}

variable "budget_amount" {
  description = "Budget mensuel (dans la devise de l'abonnement) pour le groupe de ressources."
  type        = number
  default     = 30
}

variable "budget_alert_email" {
  description = "Adresse e-mail qui reçoit les alertes de budget. Laisser vide pour ne pas créer de budget."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags ajoutés à toutes les ressources."
  type        = map(string)
  default = {
    owner      = "van"
    managed_by = "terraform"
    purpose    = "lab-dataops"
  }
}
