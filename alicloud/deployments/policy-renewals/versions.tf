terraform {
  required_version = ">= 1.9.0"

  required_providers {
    alicloud = {
      source  = "aliyun/alicloud"
      version = "~> 2.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial backend configuration. The pipeline supplies the rest with -backend-config:
  #   bucket              = <project>-tfstate-<environment>-<account ID>
  #   key                 = policy-renewals.tfstate
  #   region              = <region>
  #   tablestore_endpoint = https://tf<project><environment>.<region>.ots.aliyuncs.com
  backend "oss" {
    prefix           = "deployments"
    tablestore_table = "terraform_locks"
    encrypt          = true
  }
}

# Credentials are the short-lived ALIBABA_CLOUD_* variables set by the pipeline.
provider "alicloud" {
  region = var.region
}
