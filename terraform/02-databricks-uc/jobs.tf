#############################################
# Déploiement du notebook + job planifié (pipeline médaillon)
#############################################

resource "databricks_notebook" "pipeline" {
  path   = "${data.databricks_current_user.me.home}/lab-dataops/pipeline_nyctaxi"
  source = "${path.module}/../../notebooks/pipeline_nyctaxi.py"
}

resource "databricks_job" "pipeline" {
  name        = "job-${var.catalog_name}-pipeline-nyctaxi"
  description = "Pipeline bronze -> silver -> gold sur le jeu NYC Taxi - géré par Terraform"

  max_concurrent_runs = 1
  timeout_seconds     = 3600

  task {
    task_key            = "pipeline_medaillon"
    existing_cluster_id = databricks_cluster.lab.id

    notebook_task {
      notebook_path = databricks_notebook.pipeline.path
      base_parameters = {
        catalog = databricks_catalog.lab.name
      }
    }

    max_retries = 1
  }

  # Planifié chaque jour à 6h, mais EN PAUSE par défaut pour éviter les coûts.
  schedule {
    quartz_cron_expression = "0 0 6 * * ?"
    timezone_id            = var.job_timezone
    pause_status           = "PAUSED"
  }

  email_notifications {
    on_failure = [data.databricks_current_user.me.user_name]
  }

  depends_on = [databricks_grants.catalog, databricks_grants.gold]
}
