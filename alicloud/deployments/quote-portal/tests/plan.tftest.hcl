# Runs without cloud access: terraform init -backend=false && terraform test
mock_provider "alicloud" {
  mock_data "alicloud_account" {
    defaults = { id = "1234567890" }
  }
  mock_data "alicloud_cr_repos" {
    defaults = {
      repos = [{
        name        = "app", namespace = "iactest-dev", repo_type = "PRIVATE", summary = "x", tags = []
        domain_list = [{ internal = "internal.example", public = "public.example", vpc = "vpc.example" }]
      }]
    }
  }
  mock_data "alicloud_fc_zones" {
    defaults = { zones = [{ id = "ap-southeast-1a" }] }
  }
  mock_data "alicloud_db_zones" {
    defaults = { zones = [{ id = "ap-southeast-1b", multi_zone_ids = [] }] }
  }
}

variables {
  environment = "dev"
}

run "uses_pinned_private_image" {
  command = plan

  assert {
    condition     = can(regex("^vpc.example/iactest-dev/quote-portal:[0-9.]+$", alicloud_fcv3_function.this.custom_container_config[0].image))
    error_message = "The image must come from the environment's registry, pinned to VERSION."
  }
}
