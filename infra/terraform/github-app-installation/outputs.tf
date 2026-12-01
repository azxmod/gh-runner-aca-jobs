output "selected_repositories" {
  description = "Repositories the installation can access."
  value       = github_app_installation_repositories.runner_app.selected_repositories
}
