"""Write the report to local disk, Azure Blob Storage or Alibaba Cloud OSS.

No storage keys are used: Azure signs in with the app's managed identity, and
Alibaba Cloud uses the temporary credentials of the function's RAM role.
"""

import os
from pathlib import Path

LOCAL, AZURE, OSS = "local", "azure", "oss"


def write(name: str, data: bytes, oss_credentials: tuple[str, str, str] | None = None) -> str:
    """Save data under name, replacing an earlier run of the same day. Returns the location."""
    backend = os.environ.get("STORAGE_BACKEND", LOCAL)
    if backend == LOCAL:
        path = Path(os.environ.get("OUTPUT_DIR", "out")) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return str(path)
    if backend == AZURE:
        return _write_azure(name, data)
    if backend == OSS:
        return _write_oss(name, data, oss_credentials)
    raise ValueError(f"Unknown STORAGE_BACKEND: {backend}")


def _write_azure(name: str, data: bytes) -> str:
    from azure.identity import ManagedIdentityCredential
    from azure.storage.blob import BlobClient, ContentSettings

    blob = BlobClient(
        account_url=os.environ["AZURE_STORAGE_ACCOUNT_URL"],
        container_name=os.environ["STORAGE_CONTAINER"],
        blob_name=name,
        credential=ManagedIdentityCredential(client_id=os.environ["AZURE_CLIENT_ID"]),
    )
    blob.upload_blob(data, overwrite=True, content_settings=ContentSettings(content_type="application/json"))
    return blob.url


def _write_oss(name: str, data: bytes, credentials: tuple[str, str, str] | None) -> str:
    import alibabacloud_oss_v2 as oss

    key_id, key_secret, token = credentials or (
        os.environ["ALIBABA_CLOUD_ACCESS_KEY_ID"],
        os.environ["ALIBABA_CLOUD_ACCESS_KEY_SECRET"],
        os.environ["ALIBABA_CLOUD_SECURITY_TOKEN"],
    )
    config = oss.config.load_default()
    config.credentials_provider = oss.credentials.StaticCredentialsProvider(key_id, key_secret, token)
    config.region = os.environ["OSS_REGION"]
    config.use_internal_endpoint = os.environ.get("OSS_INTERNAL", "true") == "true"
    bucket = os.environ["OSS_BUCKET"]
    oss.Client(config).put_object(
        oss.PutObjectRequest(bucket=bucket, key=name, body=data, content_type="application/json")
    )
    return f"oss://{bucket}/{name}"
