environment         = "prod"
resource_group_name = "rg-iactest-prod" # created by bootstrap/

# PLACEHOLDER: set the host names from each deployment's "hostname" output.
# An app is published once a host name is set.
apps = {
  quote-portal = {
    mode        = "failover" # or "load-balance", which splits traffic by azure_weight
    health_path = "/healthz"
    # azure_weight      = 80
    # azure_hostname    = "app-iactest-prod-portal-xxxxxx.azurewebsites.net"
    # alicloud_hostname = "xxxxxxxx.ap-southeast-1.fcapp.run"
    clouds = ["azure", "alicloud"] # order of preference, used by failover
  }

  claims-api = {
    mode        = "failover" # the only option, because it is stateful
    stateful    = true
    health_path = "/readyz"
    # azure_hostname    = "ca-iactest-prod-claims.xxxxxx.eastus.azurecontainerapps.io"
    # alicloud_hostname = "xxxxxxxx.ap-southeast-1.fcapp.run"
    clouds = ["azure", "alicloud"]
  }
}
