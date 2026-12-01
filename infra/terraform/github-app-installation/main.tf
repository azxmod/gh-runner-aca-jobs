# OPTIONAL: manage which repositories an EXISTING GitHub App installation can access.
#
# The integrations/github provider cannot create a GitHub App (there is no resource
# for it) - create and install the App with scripts/create-github-app.sh first.
#
# Authentication: the provider reads GITHUB_TOKEN (or `gh auth token`). The token
# must belong to an org owner / admin allowed to change the installation's
# repository selection. Do not use the runner App's own credentials for this.

provider "github" {
  owner    = var.github_owner
  base_url = var.github_base_url
}

# Authoritative: repositories not listed here are removed from the installation.
resource "github_app_installation_repositories" "runner_app" {
  installation_id       = var.github_app_installation_id
  selected_repositories = var.repositories
}
