# Remote state in an Azure Storage account (partial configuration).
# Supply the settings at init time:  terraform init -backend-config=backend.hcl
# (copy backend.hcl.example). For a quick local try-out without remote state, create
# a git-ignored backend_override.tf containing:  terraform { backend "local" {} }
terraform {
  backend "azurerm" {}
}
