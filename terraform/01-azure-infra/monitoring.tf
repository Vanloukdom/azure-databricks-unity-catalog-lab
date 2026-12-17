#############################################
# Supervision : Log Analytics + logs de diagnostic Databricks
#############################################

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-${local.base_name}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "PerGB2018"
  retention_in_days   = var.log_retention_days

  tags = local.tags
}

# On récupère dynamiquement toutes les catégories de logs proposées par
# le workspace Databricks (jobs, clusters, unityCatalog, notebook...).
# Avantage : pas de liste codée en dur qui deviendrait obsolète.
data "azurerm_monitor_diagnostic_categories" "databricks" {
  resource_id = azurerm_databricks_workspace.this.id
}

resource "azurerm_monitor_diagnostic_setting" "databricks" {
  name                       = "diag-to-log-analytics"
  target_resource_id         = azurerm_databricks_workspace.this.id
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id

  dynamic "enabled_log" {
    for_each = data.azurerm_monitor_diagnostic_categories.databricks.log_category_types
    content {
      category = enabled_log.value
    }
  }
}

#############################################
# Garde-fou financier : budget mensuel sur le groupe de ressources
# (créé seulement si une adresse e-mail est fournie)
#############################################

resource "azurerm_consumption_budget_resource_group" "this" {
  count = var.budget_alert_email == "" ? 0 : 1

  name              = "budget-${local.base_name}"
  resource_group_id = azurerm_resource_group.this.id
  amount            = var.budget_amount
  time_grain        = "Monthly"

  time_period {
    # Premier jour du mois courant (exigé par Azure).
    start_date = formatdate("YYYY-MM-01'T'00:00:00Z", timestamp())
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    contact_emails = [var.budget_alert_email]
  }

  notification {
    enabled        = true
    threshold      = 90
    operator       = "GreaterThan"
    contact_emails = [var.budget_alert_email]
  }

  lifecycle {
    # timestamp() change à chaque plan : on ignore pour éviter un diff permanent.
    ignore_changes = [time_period]
  }
}
