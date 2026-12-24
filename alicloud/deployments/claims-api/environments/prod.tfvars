environment = "prod"
region      = "ap-southeast-1" # must match the bootstrap

vpc_cidr = "10.130.0.0/16" # PLACEHOLDER: align with your IP plan

# PLACEHOLDER: pick a class that is sold in your region. To list them:
#   aliyun rds DescribeAvailableClasses --RegionId ap-southeast-1 --ZoneId <zone> --Engine PostgreSQL \
#     --EngineVersion 17.0 --InstanceChargeType Postpaid --DBInstanceStorageType cloud_essd --Category HighAvailability
db_category            = "HighAvailability"
db_instance_type       = "pg.n2.2c.2m"
db_deletion_protection = true

# Exactly one cloud is primary. To change this, follow docs/multi-cloud-dr.md.
role = "standby"
# peer_url = "https://PLACEHOLDER.azurecontainerapps.io" # Azure claims-api hostname. Turns on the sync.
