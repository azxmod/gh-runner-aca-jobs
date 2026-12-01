output "environment_id" {
  description = "Resource ID of the Container Apps environment."
  value       = azurerm_container_app_environment.this.id
}

output "job_name" {
  description = "Name of the \"default\" runner job, or of the only job (null when deploy_job = false)."
  value       = try(azurerm_container_app_job.this["default"].name, one(values(azurerm_container_app_job.this)).name, null)
}

output "job_names" {
  description = "Runner key -> Container Apps job name."
  value       = { for k, j in azurerm_container_app_job.this : k => j.name }
}

output "identity_id" {
  description = "Resource ID of the user-assigned managed identity used by the job."
  value       = local.identity_id
}

output "identity_principal_id" {
  description = "Principal (object) ID of the managed identity."
  value       = local.identity_principal_id
}
