variable "project" {
  description = "Short project code used in resource names."
  type        = string
  default     = "iactest"
}

variable "environment" {
  description = "Deployment environment (dev, prod, ...)."
  type        = string
}

variable "region" {
  description = "Alibaba Cloud region. Must match the bootstrap."
  type        = string
  default     = "ap-southeast-1"
}

variable "tags" {
  description = "Extra tags for every resource that supports them."
  type        = map(string)
  default     = {}
}
