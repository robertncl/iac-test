variable "environment" {
  description = "Environment this account hosts (dev, prod, ...). Use a separate Alibaba Cloud account for each."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]{2,4}$", var.environment)) && terraform.workspace == var.environment
    error_message = "environment must be 2-4 lowercase letters or digits and match the Terraform workspace (terraform workspace select <environment>)."
  }
}

variable "region" {
  description = "Region for all resources. Regions in mainland China also need an ICP filing to serve websites."
  type        = string
  default     = "ap-southeast-1"
}

variable "project" {
  description = "Short project code used in resource names (lowercase letters and digits only)."
  type        = string
  default     = "iactest"

  validation {
    condition     = can(regex("^[a-z0-9]{2,10}$", var.project))
    error_message = "project must be 2-10 lowercase letters or digits."
  }
}

variable "github_repository" {
  description = "GitHub repository allowed to sign in, in the form <owner>/<repo>."
  type        = string
}

variable "github_default_branch" {
  description = "Branch whose workflow runs may use the read-only plan role outside of pull requests."
  type        = string
  default     = "master"
}
