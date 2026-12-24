terraform {
  required_version = ">= 1.9.0"

  required_providers {
    alicloud = {
      source  = "aliyun/alicloud"
      version = "~> 2.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }

  # Starts on local state, because the state bucket does not exist yet. Use one
  # workspace per environment: terraform workspace new dev
}

# Credentials come from the operator's shell, for example `aliyun configure` or
# ALIBABA_CLOUD_ACCESS_KEY_ID / _SECRET / _SECURITY_TOKEN.
provider "alicloud" {
  region = var.region
}
