environment         = "dev"
resource_group_name = "rg-iactest-dev" # created by bootstrap/

address_space = "10.20.0.0/22" # PLACEHOLDER: align with your IP plan
db_sku_name   = "B_Standard_B1ms"
min_replicas  = 1

# Exactly one cloud is primary. To change this, follow docs/multi-cloud-dr.md.
role = "primary"
# peer_url = "https://PLACEHOLDER.fcapp.run" # needed only when role = "standby"
