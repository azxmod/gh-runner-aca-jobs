# Networking

By default the Container Apps environment uses Azure-managed networking. Runners get outbound internet access
but can't reach private resources.

To reach private resources (VNets, private endpoints, on-prem over VPN/ExpressRoute), which is often the main reason
for self-hosting, inject the environment into **an existing subnet**:

```bash
INFRASTRUCTURE_SUBNET_ID="/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.Network/virtualNetworks/<vnet>/subnets/<subnet>"
INTERNAL_ONLY="false"   # runners have no ingress anyway; "true" also avoids a public environment IP
```

## Subnet requirements (workload-profiles environment)

- Minimum size **/27**. Size it for your peak concurrency; each job execution uses an IP.
- **Delegated** to `Microsoft.App/environments`.
- Not used by other resources.
- The deploying identity needs `Microsoft.Network/virtualNetworks/subnets/join/action` on the subnet, for example via Network Contributor.

```bash
az network vnet subnet update -g <vnet-rg> --vnet-name <vnet> -n <subnet> \
  --delegations Microsoft.App/environments
```

## Outbound traffic the runners need

If you route egress through a firewall or NVA (UDR), allow at least the following:

| Destination | Why |
|---|---|
| `github.com`, `api.github.com`, `*.actions.githubusercontent.com`, `codeload.github.com`, `ghcr.io`, `*.blob.core.windows.net`, `objects.githubusercontent.com`, `pkg.actions.githubusercontent.com`, `results-receiver.actions.githubusercontent.com` | Runner registration, job assignment, logs, artifacts, caches. See [GitHub's list](https://docs.github.com/actions/hosting-your-own-runners/managing-self-hosted-runners/about-self-hosted-runners#communication-between-self-hosted-runners-and-github) |
| `<acr>.azurecr.io`, `<acr>.<region>.data.azurecr.io` | Image pull |
| `<vault>.vault.azure.net` | Secret references |
| `login.microsoftonline.com`, `management.azure.com` | Managed identity |
| `mcr.microsoft.com` and Container Apps service tags | Platform |

GHES: replace the GitHub hosts with your server's hostname.

## Private registry and Key Vault

If the ACR or Key Vault have public access disabled:
- give them private endpoints in (or peered to) the VNet;
- link the `privatelink.azurecr.io` and `privatelink.vaultcore.azure.net` DNS zones to the VNet.

ACR private endpoints require the **Premium** SKU: `scripts/create-acr.sh --sku Premium`.
