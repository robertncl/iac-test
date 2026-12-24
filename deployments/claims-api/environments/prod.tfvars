environment         = "prod"
resource_group_name = "rg-iactest-prod" # created by bootstrap/

address_space = "10.30.0.0/22" # PLACEHOLDER: align with your IP plan
db_sku_name   = "GP_Standard_D2ds_v5"
min_replicas  = 2

# Exactly one cloud is primary. To change this, follow docs/multi-cloud-dr.md.
role = "primary"
# peer_url = "https://PLACEHOLDER.fcapp.run" # needed only when role = "standby"
