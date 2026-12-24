variable "project" {
  description = "Short project code used in resource names."
  type        = string
  default     = "iactest"
}

variable "environment" {
  description = "Deployment environment (dev, prod, ...)."
  type        = string
}

variable "resource_group_name" {
  description = "Existing workload resource group created by the bootstrap (rg-<project>-<environment>)."
  type        = string
}

variable "tags" {
  description = "Extra tags for every resource."
  type        = map(string)
  default     = {}
}
