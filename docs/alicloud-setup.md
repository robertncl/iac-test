# Alibaba Cloud setup

One-time steps for the DR side. The pipeline signs in with OIDC, so no access keys are stored in GitHub.

> **Status:** nothing here has been applied to a real account yet. Replace values marked `PLACEHOLDER` first.

Use **a separate Alibaba Cloud account for each environment**. The deploy role has full access to the services it uses in its account, so the account is what keeps dev away from prod.

## 1. Prepare the account

As an administrator, in the console:

1. Activate Function Compute, OSS, Tablestore, Log Service, ApsaraDB RDS and Container Registry.
2. In Container Registry, create a **Personal Edition** instance in your region and set its password. It is free and has no SLA. For production, use Enterprise Edition and the `alicloud_cr_ee_*` resources. The provider has marked the Personal Edition resources as deprecated.

The default region is `ap-southeast-1` (Singapore). Websites in mainland China regions also need an ICP filing.

## 2. Run the bootstrap (once per environment)

```bash
cd alicloud/bootstrap
cp terraform.tfvars.example dev.tfvars     # git-ignored
aliyun configure                           # or export ALIBABA_CLOUD_* variables
terraform init
terraform workspace new dev                # must match "environment"
terraform apply -var-file=dev.tfvars
terraform output -raw github_setup_commands | bash
```

It creates the state bucket and lock table, the OIDC provider, the `iactest-plan`, `iactest-deploy` and `iactest-app` roles, and the image repositories. The bootstrap state stays on your machine in `terraform.tfstate.d/`: back it up.

If the project code is not `iactest`, also change `PROJECT` in `.github/workflows/_terraform-alicloud.yml`.

## 3. GitHub settings

`github_setup_commands` sets these repository variables: `ALICLOUD_ENABLED`, `ALICLOUD_REGION`, and per environment `ALICLOUD_ACCOUNT_ID_<ENV>` and `ALICLOUD_REGISTRY_<ENV>`. The `deploy-alicloud` workflow is skipped until `ALICLOUD_ENABLED` is `true`.

The one secret is the claims API key. Set it per environment. Both clouds use it:

```bash
openssl rand -hex 32 | gh secret set CLAIMS_API_KEY --env dev
```

## 4. Fill in the deployments

In `alicloud/deployments/claims-api/environments/<env>.tfvars`, check `vpc_cidr` and choose a `db_instance_type` that is sold in your region (the file shows the command). Then follow the [first-time order](multi-cloud-dr.md#first-time-order).

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `AuthenticationFail.OIDCToken` or a fingerprint error at sign-in | GitHub changed its certificate authority. Apply the bootstrap again. |
| `NoPermission` when creating a function | The deploy role can only pass the `iactest-app` role. Check `app_role` in the deployment. |
| `one(...)` or an index error on `alicloud_cr_repos` | The image repository is missing. Apply the bootstrap in this region. |
| Browsers download the portal instead of showing it | You opened the `fcapp.run` address. Function Compute forces downloads there. Use the Front Door address, which removes that header. |
