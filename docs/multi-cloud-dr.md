# Two clouds: Azure primary, Alibaba Cloud DR

```mermaid
flowchart LR
  U[Customers] --> FD["Azure Front Door<br/>deployments/global-traffic"]
  subgraph AZ["Azure (primary)"]
    P1[quote-portal<br/>App Service]
    C1[claims-api<br/>Container Apps] --> D1[(PostgreSQL)]
    R1[policy-renewals<br/>daily job] --> B1[(Blob)]
  end
  subgraph ALI["Alibaba Cloud (DR)"]
    P2[quote-portal<br/>Function Compute]
    C2[claims-api, read-only<br/>Function Compute] --> D2[(RDS)]
    R2[policy-renewals<br/>schedule off] --> B2[(OSS)]
    S[claims sync<br/>every minute] --> D2
  end
  FD -->|priority 1| P1 & C1
  FD -.->|priority 2| P2 & C2
  S -->|pulls changes| C1
```

## What each app supports

| App | Failover | Load balancing | Why |
|---|---|---|---|
| `quote-portal` | Automatic | Yes | It keeps no data, so any copy can answer. |
| `claims-api` | Reads automatic, writes after promotion | No | Two databases accepting writes would drift apart. Terraform rejects `load-balance` here. |
| `policy-renewals` | Manual | No | Running in both clouds would send notices twice. |

Expected recovery for claims: up to about 1-2 minutes of the newest writes can be missing from the standby (RPO). Reads move once Front Door marks Azure unhealthy, typically within a few minutes. Writes return when someone completes the promotion below. Measure these in a drill before relying on them.

## Switch the portal to load balancing

In `deployments/global-traffic/environments/<env>.tfvars`:

```hcl
quote-portal = {
  mode         = "load-balance"
  azure_weight = 80 # Alibaba Cloud gets the other 20
  ...
}
```

## First-time order

1. Apply both bootstraps ([Azure](azure-permissions-setup.md), [Alibaba Cloud](alicloud-setup.md)) and set the `CLAIMS_API_KEY` secret.
2. Deploy `quote-portal`, `claims-api` and `policy-renewals` in both clouds.
3. In `alicloud/deployments/claims-api`, set `peer_url` to the Azure claims `hostname` output, with `https://`. This starts the sync.
4. In `deployments/global-traffic`, set the host names from the `hostname` outputs of both clouds, and apply. The public addresses are in the `urls` output.

## Runbook: fail over claims writes and the batch

Reads and the portal have already moved by themselves. Do this only if Azure will be down long enough to justify it, because failing back takes work.

**Rule: never have two primaries. Take a cloud out of traffic or make it a standby before you promote the other.**

1. **Keep Azure out.** Set `clouds = ["alicloud"]` for `claims-api` in `deployments/global-traffic` and apply. Without this, a recovering Azure would take traffic back as a second primary. If Azure's control plane is down, you cannot apply this: see [Front Door is in Azure](#front-door-is-in-azure).
2. **Promote.** Set `role = "primary"` in `alicloud/deployments/claims-api` and apply. The sync stops.
3. **Move the batch.** Set `schedule_enabled = true` in `alicloud/deployments/policy-renewals`, and `false` in `deployments/policy-renewals` as soon as Azure accepts changes. Check that today's run did not already happen in Azure.
4. **Check.** `GET /readyz` on the public address shows `"role": "primary"`.

## Runbook: fail back to Azure

1. Set `role = "standby"` and `peer_url` (the Alibaba Cloud claims address) in `deployments/claims-api`, and apply. Azure starts to catch up.
2. Wait until the sync job's log shows `"applied": 0`.
3. Set `role = "standby"` in `alicloud/deployments/claims-api` and apply. **Writes are unavailable from here until step 5.**
4. Wait for one more Azure sync run that shows `"applied": 0`.
5. Set `role = "primary"` in `deployments/claims-api` and apply. Set `clouds = ["azure", "alicloud"]` in `deployments/global-traffic` and apply.
6. Set `sync_full = true` in `alicloud/deployments/claims-api`, apply, wait for one sync, then set it back to `false`. This copies claims that Azure accepted just before it failed and that never reached Alibaba Cloud. If the same claim changed in both clouds, the newer change wins, so review claims updated around the time of the failure.
7. Swap `schedule_enabled` back in both `policy-renewals` deployments.

## Known limits

### Front Door is in Azure

Front Door covers an outage of an app, a database or an Azure region. It does not cover an outage of Front Door itself or of all of Azure. For that, publish your own domain with DNS hosted outside Azure, and point it at Alibaba Cloud directly. Alibaba Cloud then needs a Function Compute custom domain with a certificate. This is not set up here.

### Other limits

- **Data location:** claims are copied to Singapore by default (`region`). Check your regulator's rules on moving policyholder data across borders before using real data.
- **The origins are public:** both clouds' app addresses can be reached without Front Door. The claims API still needs its key. The portal has no protection beyond that of the platform.
- **One shared API key:** clients must be able to use either cloud with the same key. Real use needs per-client sign-in (OAuth).
- **The sync is an application feature, chosen because it needs no network link between the clouds.** It copies claims only, and does not carry deletions (the API has none). For larger systems, use a VPN with PostgreSQL logical replication or Alibaba Cloud DTS.
- **Secrets in state:** the claims API key (both clouds) and the RDS password (Alibaba Cloud) are in the Terraform state, which is private and encrypted. Azure PostgreSQL uses Entra ID sign-in and has no password.
- **Reports are not copied:** each cloud's renewal reports stay in that cloud.
- **Standby cost:** functions are billed per use, but health probes and the sync keep them partly active. RDS runs all the time.
