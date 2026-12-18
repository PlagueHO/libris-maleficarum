# Infrastructure

This document describes the Azure resources deployed by [infra/main.bicep](../infra/main.bicep), the Azure Verified Modules (AVM) used, and the network topology. The parameters for deployment are defined in the [infra/main.bicepparam](../infra/main.bicepparam) file and will be set when deploying via the Azure Developer CLI (azd).

The Libris Maleficarum solution uses a **network-isolated architecture** where all Azure services are deployed with private endpoints and network security groups to ensure secure communication within a Virtual Network.

## Network Architecture

The solution uses a hub-and-spoke network architecture with the following subnets:

| Subnet | Address Space | Purpose | Resources | Delegation |
| ------ | ------------- | ------- | --------- | ---------- |
| container-apps | 10.0.0.0/23 | Container Apps Environment for backend API services (requires /23 minimum) | Container Apps Environment | Microsoft.App/environments |
| backend | 10.0.2.0/24 | Private endpoints for data services | Storage Account, Cosmos DB (Private Endpoints) | None |
| gateway | 10.0.3.0/24 | Application gateways and load balancers | Application Gateway, Load Balancers | None |
| shared | 10.0.4.0/24 | Private endpoints for shared services | Key Vault, AI Search, AI Services (Private Endpoints) | None |
| AzureBastionSubnet | 10.0.255.0/27 | Azure Bastion (optional) | Azure Bastion Host | None |

**Note:** The Static Web App is a fully managed CDN-backed service and does not require a subnet. It hosts the React frontend globally and communicates with backend APIs in the Container Apps Environment.

### Network Security

Each subnet is protected by dedicated Network Security Groups (NSGs) with specific security rules:

- **Container Apps NSG**:
  - Allows HTTP (port 80) and HTTPS (port 443) traffic from the internet for API access
  - Allows Container Apps management traffic (port 5671) from AzureContainerApps service tag
  - Allows health check traffic (port 9000) from Azure Load Balancer
- **Backend NSG**:
  - Allows VNet-to-VNet traffic for internal communication with private endpoints
  - Denies all traffic from the internet (priority 4000)
- **Gateway NSG**:
  - Allows Gateway Manager traffic (ports 65200-65535) for application gateway management
  - Allows HTTPS traffic (port 443) from the internet
- **Shared NSG**:
  - Allows VNet-to-VNet traffic for internal service communication with private endpoints
  - Denies all traffic from the internet (priority 4000)

### Private Endpoints and DNS

All Azure services are deployed with Private Endpoints for secure communication:

- **Key Vault**: Private endpoint in shared subnet
- **Storage Account**: Private endpoint in backend subnet  
- **Cosmos DB**: Private endpoint in backend subnet
- **AI Search**: Private endpoint in shared subnet
- **AI Services**: Private endpoint in shared subnet

Azure AI Search can use `AZURE_AI_SEARCH_LOCATION` independently from the primary deployment location. Continuous Delivery defaults this value to `eastus2`, which prevents a regional Search capacity failure in the primary Foundry region.

For an existing environment, set `AZURE_AI_SEARCH_LOCATION` to the region of its current Search service before rollout. Otherwise, the workflow may try to redeploy that service in `eastus2`; Azure AI Search cannot move in place, so provisioning will fail. To relocate Search intentionally, deploy a replacement service and migrate its indexes. Changing `AZURE_AI_SEARCH_LOCATION` alone does not move the service or its indexes.

Private DNS Zones are automatically linked to the Virtual Network for proper DNS resolution.

## Core Resources

The following resources are always deployed as part of the Libris Maleficarum architecture:

### Infrastructure and Networking

| Resource | Purpose | AVM Reference |
| -------- | ------- | ------------- |
| Resource Group | Container for all resources | [avm/res/resources/resource-group](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/resources/resource-group) |
| Virtual Network | Network isolation with 10.0.0.0/16 address space | [avm/res/network/virtual-network](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/network/virtual-network) |
| Network Security Groups | Security policies for each subnet | [avm/res/network/network-security-group](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/network/network-security-group) |
| Private DNS Zones | DNS resolution for private endpoints | [avm/res/network/private-dns-zone](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/network/private-dns-zone) |

### Monitoring and Observability

| Resource | Purpose | AVM Reference |
| -------- | ------- | ------------- |
| Log Analytics Workspace | Centralized logging and monitoring | [avm/res/operational-insights/workspace](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/operational-insights/workspace) |
| Application Insights | Application performance monitoring | [avm/res/insights/component](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/insights/component) |

### Storage and Data

| Resource | Purpose | AVM Reference |
| -------- | ------- | ------------- |
| Storage Account | Blob storage with private endpoint | [avm/res/storage/storage-account](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/storage/storage-account) |
| Cosmos DB | NoSQL database with private endpoint | [avm/res/document-db/database-account](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/document-db/database-account) |
| Key Vault | Secure secret management with private endpoint | [avm/res/key-vault/vault](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/key-vault/vault) |

### AI Services

| Resource | Purpose | AVM Reference |
| -------- | ------- | ------------- |
| Azure AI Services | Multi-service AI capabilities with private endpoint | [avm/res/cognitive-services/account](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/cognitive-services/account) |
| Azure AI Search | Search and indexing with private endpoint | [avm/res/search/search-service](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/search/search-service) |

### Search telemetry alerts

The Search worker telemetry alerts query the Log Analytics `customMetrics` table through scheduled query rules. This avoids provisioning metric alerts before the application has emitted the custom metric definitions.

### Application Hosting

| Resource | Purpose | AVM Reference |
| -------- | ------- | ------------- |
| Container Apps Environment | Managed environment for containerized applications | [avm/res/app/managed-environment](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/app/managed-environment) |
| Static Web App | Frontend hosting for web applications | [avm/res/web/static-site](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/web/static-site) |

**Note:** Container images for the backend API are stored in [GitHub Container Registry (GHCR)](https://ghcr.io) rather than Azure Container Registry. As an open-source project, GHCR provides free public image hosting with zero additional Azure cost and no infrastructure lifecycle dependencies. Container Apps pulls images directly from `ghcr.io` using anonymous access for public packages.

## Optional Resources

| Resource | When Deployed | Purpose | AVM Reference |
| -------- | ------------- | ------- | ------------- |
| Azure Bastion | `createBastionHost=true` | Secure remote access to VMs | [avm/res/network/bastion-host](https://github.com/Azure/bicep-registry-modules/tree/main/avm/res/network/bastion-host) |

## Deployment Architecture

The Libris Maleficarum solution follows a zero-trust network architecture with the following characteristics:

### Security Features

1. **Network Isolation** – All Azure PaaS services use private endpoints and disable public access
1. **Centralized Logging** – Diagnostic settings forward metrics/logs to Log Analytics
1. **Tagging** – Every resource inherits the `azd-env-name` tag for traceability
1. **Azure Verified Modules** – All resources are deployed using [Azure Verified Modules (AVM)](https://aka.ms/avm)
1. **Zero Trust** – Architecture follows Microsoft's Zero Trust security model and Secure Future Initiative

### Configuration Parameters

The solution supports the following configuration parameters:

| Parameter | Type | Default | Description |
| --------- | ---- | ------- | ----------- |
| `environmentName` | string | *required* | Name used to generate unique resource names. Maximum 24 characters. |
| `location` | string | *required* | Azure region for all resources |
| `resourceGroupName` | string | `''` | Optional custom resource group name |
| `createBastionHost` | bool | `false` | Whether to deploy Azure Bastion for secure access |

## Infrastructure as Code

All Azure resources are provisioned using **Bicep with Azure Verified Modules (AVM)**.

### Azure Verified Modules (AVM) Requirements

1. **Use Latest AVM Versions** – All module references must use the latest stable versions from the [Azure Bicep Registry](https://aka.ms/avm)
1. **Registry References** – Modules are referenced using the format: `br/public:avm/res/{service}/{resource}:{version}`
1. **Version Pinning** – Always pin to specific versions (never use `latest` tag) for reproducible deployments
1. **Security Defaults** – Follow AVM security recommendations (private endpoints, managed identities, etc.)
1. **Naming Conventions** – Use the standardized abbreviations from `infra/abbreviations.json` for resource naming
1. **Tagging Standards** – All resources inherit the `azd-env-name` tag for environment traceability

### Deployment Tools

- **Azure Developer CLI (azd)** – Primary deployment orchestration tool
- **Bicep CLI** – Infrastructure validation and linting
- **Azure CLI** – Supporting operations and resource management

### Module Update Policy

- Review AVM module updates quarterly
- Test module updates in non-production environments before promoting
- Document breaking changes in CHANGELOG.md
- Use `bicep lint` to validate templates before deployment

### Module Upgrade Compatibility

The Cosmos DB module 0.21.2 uses Azure API `2026-04-01-preview`. Set `capacityMode: 'Serverless'` instead of adding `EnableServerless` to `capabilitiesToAdd`. This preserves serverless capacity without changing database names or document schemas. See the [Cosmos DB release notes](https://github.com/Azure/bicep-registry-modules/blob/bb1e5811533edeae9baed0abae7813d9a4f19271/avm/res/document-db/database-account/CHANGELOG.md).

The AI Search module 0.13.1 no longer enables logs when only metrics are selected. Its diagnostic settings explicitly select `allLogs` and `AllMetrics` to preserve both. See the [AI Search release notes](https://github.com/Azure/bicep-registry-modules/blob/bb1e5811533edeae9baed0abae7813d9a4f19271/avm/res/search/search-service/CHANGELOG.md).

Local Bicep builds check compilation only. Before production deployment, review Azure what-if results for resource replacement or deletion. Test the updated modules in a non-production environment.

## Security & Best Practices

1. **Managed Identities** – API key authentication can be disabled. All resources use managed identities to authenticate to other Azure services.
1. **Centralized Logging** – Diagnostic settings forward metrics/logs to Log Analytics.
1. **Tagging** – Every resource inherits the `azd-env-name` tag for traceability.
1. **Azure Verified Modules** – All resources are deployed using [Azure Verified Modules (AVM)](https://aka.ms/avm).
1. **Network Isolation** – When enabled, all PaaS services use private endpoints and disable public access.
1. **Zero Trust** – Network isolation deployment follows Microsoft's Zero Trust security model and Secure Future Initiative.

## Deployment Outputs

The Bicep template provides the following outputs that can be used by applications or other infrastructure components:

| Output | Description | Use Case |
| -------- | ------------- | ------- |
| `AZURE_LOCATION` | Azure region where resources are deployed | Application configuration |
| `AZURE_RESOURCE_GROUP` | Name of the resource group | Resource management |
| `AZURE_TENANT_ID` | Azure AD tenant ID | Authentication configuration |
| `STATIC_WEB_APP_URI` | URI of the deployed static web app | Frontend access |
| `CONTAINER_APPS_ENVIRONMENT_ID` | Resource ID of the Container Apps Environment | Container app deployments |
| `CONTAINER_APPS_ENVIRONMENT_NAME` | Name of the Container Apps Environment | Application configuration |
| `CONTAINER_APPS_ENVIRONMENT_DEFAULT_DOMAIN` | Default domain for container apps | DNS configuration |

## Private DNS Zones

The following private DNS zones are automatically created and linked to the Virtual Network:

| Service | Private DNS Zone | Purpose |
| -------- | ------------- | ------- |
| Key Vault | `privatelink.vaultcore.azure.net` | Key Vault private endpoint resolution |
| Storage Account | `privatelink.blob.core.windows.net` | Blob storage private endpoint resolution |
| Cosmos DB | `privatelink.documents.azure.com` | Cosmos DB private endpoint resolution |
| AI Search | `privatelink.search.windows.net` | AI Search private endpoint resolution |
| AI Services | `privatelink.cognitiveservices.azure.com` | AI Services private endpoint resolution |
