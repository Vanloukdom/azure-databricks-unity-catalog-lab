output "workspace_url" {
  value = "https://${local.infra.databricks_workspace_url}"
}

output "catalog" {
  value = databricks_catalog.lab.name
}

output "schemas" {
  value = [for s in databricks_schema.medallion : "${s.catalog_name}.${s.name}"]
}

output "cluster_id" {
  value = databricks_cluster.lab.id
}

output "job_id" {
  value = databricks_job.pipeline.id
}

output "job_url" {
  value = databricks_job.pipeline.url
}

output "notebook_path" {
  value = databricks_notebook.pipeline.path
}
