targetScope = 'subscription'

// The main bicep module to provision Azure resources.
// For a more complete walkthrough to understand how this file works with azd,
// see https://learn.microsoft.com/en-us/azure/developer/azure-developer-cli/make-azd-compatible?pivots=azd-create

@minLength(1)
@maxLength(24)
@description('Name of the the environment which is used to generate a short unique hash used in all resources.')
param environmentName string

@minLength(1)
@description('Primary location for all resources')
param location string

@description('Location for Azure AI Search. Leave empty to use the primary location.')
param aiSearchLocation string = ''

// Optional parameters to override the default azd resource naming conventions.
// Add the following to main.bicepparam to provide values:
// param resourceGroupName = readEnvironmentVariable('AZURE_RESOURCE_GROUP', 'myGroupName')
//
@description('Name of the resource group to create.')
param resourceGroupName string = ''

// Should an Azure Bastion be created?
@description('Should an Azure Bastion be created?')
param createBastionHost bool = false

@description('Location for the Azure Static Web App. Must be one of the supported regions. Defaults to the primary location if not specified.')
@allowed([
  ''
  'centralus'
  'eastasia'
  'eastus2'
  'westeurope'
  'westus2'
])
param staticWebAppLocation string = ''

@description('Optional custom domain for the Azure Static Web App. Leave empty to disable custom domain binding.')
param staticWebAppCustomDomain string = ''

@description('Id of the user or app to assign application roles.')
param principalId string = ''

@description('Type of the principal referenced by principalId.')
@allowed([
  'User'
  'ServicePrincipal'
])
param principalIdType string = 'User'

@description('Container image to deploy for the backend API Container App.')
param apiContainerImage string = 'ghcr.io/plagueho/libris-maleficarum-api:latest'

@secure()
@description('Optional access code for protecting the API in single-user mode. When empty, no access code protection is applied.')
param accessCode string = ''

var abbrs = loadJsonContent('./abbreviations.json')
var modelDeployments = loadJsonContent('./model-deployments.json')

// tags that should be applied to all resources.
var tags = {
  // Tag all resources with the environment name.
  'azd-env-name': environmentName
}

// Generate a unique token to be used in naming resources.
// Remove linter suppression after using.
#disable-next-line no-unused-vars
var resourceToken = toLower(uniqueString(subscription().id, environmentName, location))

var effectiveResourceGroupName = !empty(resourceGroupName) ? resourceGroupName : '${abbrs.resourcesResourceGroups}${environmentName}'
var effectiveStaticWebAppLocation = !empty(staticWebAppLocation) ? staticWebAppLocation : location
var effectiveAiSearchLocation = !empty(aiSearchLocation) ? aiSearchLocation : location
var effectiveStaticWebAppCustomDomain = toLower(trim(staticWebAppCustomDomain))
var deploymentId = uniqueString(subscription().id, environmentName, location)
var logAnalyticsName = '${abbrs.operationalInsightsWorkspaces}${environmentName}'
var sendTologAnalyticsCustomSettingName = 'send-to-${logAnalyticsName}'
var applicationInsightsName = '${abbrs.insightsComponents}${environmentName}'
var workbookDisplayName = '${abbrs.insightsWorkbooks}${environmentName}-search-index-worker'
var virtualNetworkName = '${abbrs.networkVirtualNetworks}${environmentName}'
var storageAccounName = take(toLower(replace('${abbrs.storageStorageAccounts}${environmentName}', '-', '')), 24)
var keyVaultName = take(toLower(replace('${abbrs.keyVaultVaults}${environmentName}', '-', '')), 24)
var cosmosDbAccountName = toLower(replace('${abbrs.cosmosDBAccounts}${environmentName}', '-', ''))
var aiSearchName = '${abbrs.aiSearchSearchServices}${environmentName}'
var aiFoundryName = '${abbrs.aiFoundryAccounts}${environmentName}'
var aiFoundryCustomSubDomainName = toLower(replace(environmentName, '-', ''))
var staticSiteName = toLower(replace('${abbrs.webStaticSites}${environmentName}', '-', ''))
var bastionHostName = '${abbrs.networkBastionHosts}${environmentName}'
var containerAppsEnvironmentName = '${abbrs.appManagedEnvironments}${environmentName}'
var containerAppName = take('${abbrs.appContainerApps}${environmentName}-api', 32)

var subnets = [  {
    // Container Apps subnet for backend API services (requires /23 minimum)
    name: 'container-apps'
    addressPrefix: '10.0.0.0/23'
    networkSecurityGroupResourceId: containerAppsNsg.outputs.resourceId
    delegation: 'Microsoft.App/environments'
  }
  {
    // Backend subnet for private endpoints to data services
    name: 'backend'
    addressPrefix: '10.0.2.0/24'
    networkSecurityGroupResourceId: backendNsg.outputs.resourceId
    privateEndpointNetworkPolicies: 'Enabled'
    privateLinkServiceNetworkPolicies: 'Enabled'
  }
  {
    // Gateway subnet for application gateways and load balancers
    name: 'gateway'
    addressPrefix: '10.0.3.0/24'
    networkSecurityGroupResourceId: gatewayNsg.outputs.resourceId
  }
  {
    // Shared subnet for private endpoints to shared services
    name: 'shared'
    addressPrefix: '10.0.4.0/24'
    networkSecurityGroupResourceId: sharedNsg.outputs.resourceId
    privateEndpointNetworkPolicies: 'Enabled'
    privateLinkServiceNetworkPolicies: 'Enabled'
  }
  {
    // Bastion Gateway Subnet (required name for Azure Bastion)
    name: 'AzureBastionSubnet'
    addressPrefix: '10.0.255.0/27'
  }
]

// Organize resources in a resource group using Azure Verified Module (AVM)
module resourceGroup 'br/public:avm/res/resources/resource-group:0.4.4' = {
  name: 'resource-group-deployment-${deploymentId}'
  params: {
    name: effectiveResourceGroupName
    location: location
    tags: tags
  }
}

// Create the Log Analytics workspace using Azure Verified Module (AVM)
module logAnalyticsWorkspace 'br/public:avm/res/operational-insights/workspace:0.16.2' = {
  name: 'logAnalytics-workspace-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: logAnalyticsName
    location: location
    tags: tags
  }
}

// Create the Application Insights resource using Azure Verified Module (AVM)
module applicationInsights 'br/public:avm/res/insights/component:0.8.0' = {
  name: 'application-insights-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: applicationInsightsName
    location: location
    tags: tags
    workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
  }
}

// Create the Virtual Network and subnets using Azure Verified Modules (AVM)
module virtualNetwork 'br/public:avm/res/network/virtual-network:0.11.0' = {
  name: 'virtual-network-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: virtualNetworkName
    location: location
    tags: tags
    addressPrefixes: [
      '10.0.0.0/16'
    ]
    subnets: subnets
  }
}

// Create the Private DNS Zone for the Key Vault to be used by Private Link using Azure Verified Module (AVM)
module keyVaultPrivateDnsZone 'br/public:avm/res/network/private-dns-zone:0.8.1' = {
  name: 'keyvault-private-dns-zone-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'privatelink.vaultcore.azure.net'
    location: 'global'
    tags: tags
    virtualNetworkLinks: [
      {
        virtualNetworkResourceId: virtualNetwork.outputs.resourceId
      }
    ]
  }
}

// Create a Key Vault with private endpoint in the shared subnet using Azure Verified Module (AVM)
module keyVault 'br/public:avm/res/key-vault/vault:0.15.0' = {
  name: 'keyvault-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: keyVaultName
    location: location
    tags: tags
    diagnosticSettings: [
      {
        workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
      }
    ]
    enablePurgeProtection: false
    enableRbacAuthorization: true
    networkAcls: {
      bypass: 'AzureServices'
      defaultAction: 'Deny'
    }
    privateEndpoints: [
      {
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [
            {
              privateDnsZoneResourceId: keyVaultPrivateDnsZone.outputs.resourceId
            }
          ]
        }
        service: 'vault'
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[3] // shared subnet
      }
    ]
  }
}

// Create a Static Web App for the application using Azure Verified Module (AVM)
module staticSite 'br/public:avm/res/web/static-site:0.9.6' = {
  name: 'static-site-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: staticSiteName
    location: effectiveStaticWebAppLocation
    allowConfigFileUpdates: true
    enterpriseGradeCdnStatus: 'Disabled'
    sku: 'Standard'
    stagingEnvironmentPolicy: 'Enabled'
    customDomains: !empty(effectiveStaticWebAppCustomDomain)
      ? [
          {
            name: effectiveStaticWebAppCustomDomain
            validationMethod: 'cname-delegation'
          }
        ]
      : []
    tags: tags
  }
}

// Create Azure Container Apps Environment in the frontend subnet using Azure Verified Module (AVM)
module containerAppsEnvironment 'br/public:avm/res/app/managed-environment:0.17.1' = {
  name: 'container-apps-environment-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: containerAppsEnvironmentName
    location: location
    tags: tags
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsWorkspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
    }
    infrastructureSubnetResourceId: virtualNetwork.outputs.subnetResourceIds[0] // container-apps subnet
    // internal: false means the environment remains publicly accessible (external ingress)
    internal: false
    // Allow public network access so the frontend SWA and external clients can reach the container app APIs
    publicNetworkAccess: 'Enabled'
    zoneRedundant: false
  }
}

// --------- ASPIRE DASHBOARD ---------
module aspireDashboard 'aspire-dashboard.bicep' = {
  name: 'aspire-dashboard-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [containerAppsEnvironment]
  params: {
    containerAppsEnvironmentName: containerAppsEnvironmentName
  }
}

// --------- BACKEND API CONTAINER APP ---------
// Deploy the backend API as a Container App using Azure Verified Module (AVM)
module containerApp 'br/public:avm/res/app/container-app:0.23.1' = {
  name: 'container-app-api-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [
    resourceGroup
  ]
  params: {
    name: containerAppName
    environmentResourceId: containerAppsEnvironment.outputs.resourceId
    location: location
    tags: union(tags, {
      'azd-service-name': 'api'
    })
    managedIdentities: {
      systemAssigned: true
    }
    containers: [
      {
        name: 'api'
        image: apiContainerImage
        resources: {
          // AVM pattern: use json() for fractional CPU until native float support is available in Bicep.
          cpu: json('0.5')
          memory: '1Gi'
        }
        env: [
          {
            name: 'APPLICATIONINSIGHTS_CONNECTION_STRING'
            value: applicationInsights.outputs.connectionString
          }
          {
            name: 'AZURE_AI_FOUNDRY_ENDPOINT'
            value: aiFoundryAccount.outputs.endpoint
          }
          {
            name: 'ConnectionStrings__ai-foundry'
            value: 'Endpoint=${aiFoundryAccount.outputs.endpoint}'
          }
          {
            name: 'ConnectionStrings__cosmos'
            value: 'AccountEndpoint=${cosmosDbAccount.outputs.endpoint}'
          }
          ...(!empty(accessCode) ? [
            {
              name: 'ACCESS_CODE'
              value: accessCode
            }
          ] : [])
          {
            name: 'CORS__AllowedOrigins'
            value: empty(effectiveStaticWebAppCustomDomain)
              ? 'https://${staticSite.outputs.defaultHostname}'
              : 'https://${staticSite.outputs.defaultHostname},https://${effectiveStaticWebAppCustomDomain}'
          }
        ]
      }
    ]
    ingressExternal: true
    ingressTargetPort: 8080
    ingressTransport: 'auto'
    scaleSettings: {
      minReplicas: 0
      maxReplicas: 3
    }
  }
}

// Create Private DNS Zone for the Storage Account blob service to be used by Private Link using Azure Verified Module (AVM)
module storageBlobPrivateDnsZone 'br/public:avm/res/network/private-dns-zone:0.8.1' = {
  name: 'storage-blobservice-private-dns-zone-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'privatelink.blob.${environment().suffixes.storage}'
    location: 'global'
    tags: tags
    virtualNetworkLinks: [
      {
        virtualNetworkResourceId: virtualNetwork.outputs.resourceId
      }
    ]
  }
}

// Create a Storage Account with private endpoint in the backend subnet using Azure Verified Module (AVM)
module storageAccount 'br/public:avm/res/storage/storage-account:0.33.4' = {
  name: 'storage-account-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: storageAccounName
    allowBlobPublicAccess: false
    blobServices: {
      automaticSnapshotPolicyEnabled: false
      containerDeleteRetentionPolicyEnabled: false
      deleteRetentionPolicyEnabled: false
      lastAccessTimeTrackingPolicyEnabled: true
    }
    diagnosticSettings: [
      {
        metricCategories: [
          {
            category: 'AllMetrics'
          }
        ]
        name: sendTologAnalyticsCustomSettingName
        workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
      }
    ]
    enableHierarchicalNamespace: false
    enableNfsV3: false
    enableSftp: false
    largeFileSharesState: 'Enabled'
    location: location
    managedIdentities: {
      systemAssigned: true
    }
    privateEndpoints: [
      {
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [
            {
              privateDnsZoneResourceId: storageBlobPrivateDnsZone.outputs.resourceId
            }
          ]
        }
        service: 'blob'
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[1] // backend subnet
        tags: tags
      }
    ]
    sasExpirationPeriod: '180.00:00:00'
    skuName: 'Standard_LRS'
    tags: tags
  }
}

// Create Private DNS Zone for the Cosmos DB account to be used by Private Link using Azure Verified Module (AVM)
module cosmosDbPrivateDnsZone 'br/public:avm/res/network/private-dns-zone:0.8.1' = {
  name: 'cosmosdb-private-dns-zone-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'privatelink.documents.azure.com'
    location: 'global'
    tags: tags
    virtualNetworkLinks: [
      {
        virtualNetworkResourceId: virtualNetwork.outputs.resourceId
      }
    ]
  }
}

// Create a Cosmos DB account with private endpoint in the backend subnet using Azure Verified Module (AVM)
module cosmosDbAccount 'br/public:avm/res/document-db/database-account:0.21.2' = {
  name: 'cosmos-db-account-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: cosmosDbAccountName
    location: location
    tags: tags
    failoverLocations: [
      {
        failoverPriority: 0
        isZoneRedundant: false
        locationName: location
      }
    ]
    enableAutomaticFailover: false
    capacityMode: 'Serverless'
    databaseAccountOfferType: 'Standard'
    diagnosticSettings: [
      {
        workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
      }
    ]
    disableKeyBasedMetadataWriteAccess: true
    disableLocalAuthentication: true
    minimumTlsVersion: 'Tls12'
    networkRestrictions: {
      networkAclBypass: 'None'
      publicNetworkAccess: 'Disabled'
    }
    privateEndpoints: [
      {
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [
            {
              privateDnsZoneResourceId: cosmosDbPrivateDnsZone.outputs.resourceId
            }
          ]
        }
        service: 'Sql'
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[1] // backend subnet
      }
    ]
    backupStorageRedundancy: 'Local'
    sqlDatabases: [
      {
        // EF Core creates application containers at runtime.
        // The 'leases' container (partition key: /id, 400 RU/s) is required by
        // the Cosmos DB Change Feed Processor for search index sync.
        // It is created automatically by the SearchIndexSyncService on first run.
        name: 'no-containers-specified'
      }
    ]
  }
}

// Create Private DNS Zone for Azure AI Search to be used by Private Link using Azure Verified Module (AVM)
module aiSearchPrivateDnsZone 'br/public:avm/res/network/private-dns-zone:0.8.1' = {
  name: 'ai-search-private-dns-zone'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'privatelink.search.windows.net'
    location: 'global'
    tags: tags
    virtualNetworkLinks: [
      {
        virtualNetworkResourceId: virtualNetwork.outputs.resourceId
      }
    ]
  }
}

// Create Azure AI Search service with private endpoint in the shared subnet using Azure Verified Module (AVM)
module aiSearchService 'br/public:avm/res/search/search-service:0.13.1' = {
  name: 'ai-search-service-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: aiSearchName
    location: effectiveAiSearchLocation
    sku: 'basic'
    semanticSearch: 'standard'
    disableLocalAuth: true
    managedIdentities: {
      systemAssigned: true
    }
    diagnosticSettings: [
      {
        metricCategories: [
          {
            category: 'AllMetrics'
          }
        ]
        logCategoriesAndGroups: [
          {
            categoryGroup: 'allLogs'
          }
        ]
        name: sendTologAnalyticsCustomSettingName
        workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
      }
    ]
    privateEndpoints: [
      {
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [            {
              privateDnsZoneResourceId: aiSearchPrivateDnsZone.outputs.resourceId
            }
          ]
        }
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[3] // shared subnet
        tags: tags
      }
    ]
    publicNetworkAccess: 'Disabled'
    tags: tags
  }
}

// Create Private DNS Zone for Azure AI Services to be used by Private Link using Azure Verified Module (AVM)
module aiServicesPrivateDnsZone 'br/public:avm/res/network/private-dns-zone:0.8.1' = {
  name: 'ai-services-private-dns-zone'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'privatelink.cognitiveservices.azure.com'
    location: 'global'
    tags: tags
    virtualNetworkLinks: [
      {
        virtualNetworkResourceId: virtualNetwork.outputs.resourceId
      }
    ]
  }
}

// Create Azure AI Foundry instance with private endpoint in the shared subnet.
// Uses local cognitive-services module to support Foundry features such as RAI policies.
module aiFoundryAccount './cognitive-services/accounts/main.bicep' = {
  name: 'ai-foundry-account-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    kind: 'AIServices'
    name: aiFoundryName
    location: location
    customSubDomainName: aiFoundryCustomSubDomainName
    disableLocalAuth: true
    managedIdentities: {
      systemAssigned: true
    }
    sku: 'S0'
    diagnosticSettings: [
      {
        workspaceResourceId: logAnalyticsWorkspace.outputs.resourceId
      }
    ]
    privateEndpoints: [
      {
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [            {
              privateDnsZoneResourceId: aiServicesPrivateDnsZone.outputs.resourceId
            }
          ]
        }
        subnetResourceId: virtualNetwork.outputs.subnetResourceIds[3] // shared subnet
        tags: tags
      }
    ]
    publicNetworkAccess: 'Disabled'
    raiPolicies: [
      {
        name: 'LibrisMaleficarumContentPolicy'
        basePolicyName: 'Microsoft.Default'
        mode: 'Blocking'
        contentFilters: [
          {
            name: 'Hate'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Prompt'
          }
          {
            name: 'Sexual'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Prompt'
          }
          {
            name: 'Violence'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Prompt'
          }
          {
            name: 'SelfHarm'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Prompt'
          }
          {
            name: 'Hate'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Completion'
          }
          {
            name: 'Sexual'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Completion'
          }
          {
            name: 'Violence'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Completion'
          }
          {
            name: 'SelfHarm'
            enabled: true
            blocking: true
            severityThreshold: 'Medium'
            source: 'Completion'
          }
        ]
      }
    ]
    deployments: modelDeployments
  }
}

// Optional: Create an Azure Bastion host in the virtual network using Azure Verified Module (AVM)
module bastionHost 'br/public:avm/res/network/bastion-host:0.8.2' = if (createBastionHost) {
  name: 'bastion-host-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: bastionHostName
    location: location
    virtualNetworkResourceId: virtualNetwork.outputs.resourceId
    skuName: 'Developer'
    tags: tags
  }
}

// Create Network Security Groups for each subnet using Azure Verified Modules (AVM)

// Container Apps NSG for backend API services
module containerAppsNsg 'br/public:avm/res/network/network-security-group:0.5.4' = {
  name: 'container-apps-nsg-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: '${abbrs.networkNetworkSecurityGroups}container-apps-${environmentName}'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowHttpsInbound'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1000
          direction: 'Inbound'
        }
      }
      {
        name: 'AllowHttpInbound'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '80'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1001
          direction: 'Inbound'
        }
      }
      {
        name: 'AllowContainerAppsManagement'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '5671'
          sourceAddressPrefix: 'AzureContainerApps'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1002
          direction: 'Inbound'
        }
      }
      {
        name: 'AllowContainerAppsHealth'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '9000'
          sourceAddressPrefix: 'AzureLoadBalancer'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1003
          direction: 'Inbound'
        }
      }
    ]
  }
}

// Backend NSG for backend services and databases
module backendNsg 'br/public:avm/res/network/network-security-group:0.5.4' = {
  name: 'backend-nsg-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: '${abbrs.networkNetworkSecurityGroups}backend-${environmentName}'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowVnetInbound'
        properties: {
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          destinationAddressPrefix: 'VirtualNetwork'
          access: 'Allow'
          priority: 1000
          direction: 'Inbound'
        }
      }
      {
        name: 'DenyInternetInbound'
        properties: {
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
          access: 'Deny'
          priority: 4000
          direction: 'Inbound'
        }
      }
    ]
  }
}

// Gateway NSG for application gateways and load balancers
module gatewayNsg 'br/public:avm/res/network/network-security-group:0.5.4' = {
  name: 'gateway-nsg-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: '${abbrs.networkNetworkSecurityGroups}gateway-${environmentName}'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowGatewayManagerInbound'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '65200-65535'
          sourceAddressPrefix: 'GatewayManager'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1000
          direction: 'Inbound'
        }
      }
      {
        name: 'AllowHttpsInbound'
        properties: {
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
          access: 'Allow'
          priority: 1001
          direction: 'Inbound'
        }
      }
    ]
  }
}

// Shared NSG for shared services
module sharedNsg 'br/public:avm/res/network/network-security-group:0.5.4' = {
  name: 'shared-nsg-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: '${abbrs.networkNetworkSecurityGroups}shared-${environmentName}'
    location: location
    tags: tags
    securityRules: [
      {
        name: 'AllowVnetInbound'
        properties: {
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'VirtualNetwork'
          destinationAddressPrefix: 'VirtualNetwork'
          access: 'Allow'
          priority: 1000
          direction: 'Inbound'
        }
      }
      {
        name: 'DenyInternetInbound'
        properties: {
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
          access: 'Deny'
          priority: 4000
          direction: 'Inbound'
        }
      }
    ]
  }
}

// ---------- CONTAINER APP ROLE ASSIGNMENTS ----------
// Assign Cognitive Services OpenAI User role to the Container App's managed identity
var containerAppFoundryRoleAssignments = [
  {
    roleDefinitionIdOrName: 'Cognitive Services OpenAI User'
    principalType: 'ServicePrincipal'
    principalId: containerApp.outputs.?systemAssignedMIPrincipalId ?? ''
  }
]

module containerAppFoundryRoles './core/security/role_foundry.bicep' = {
  name: 'container-app-foundry-roles-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  params: {
    foundryName: aiFoundryName
    roleAssignments: containerAppFoundryRoleAssignments
  }
}

// Assign Cosmos DB Built-in Data Contributor role to the Container App's managed identity
// for data plane access. The built-in role GUID is 00000000-0000-0000-0000-000000000002.
module containerAppCosmosDbRoles './core/security/role_cosmosdb.bicep' = {
  name: 'container-app-cosmos-roles-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  params: {
    cosmosDbAccountName: cosmosDbAccountName
    sqlRoleAssignments: [
      {
        principalId: containerApp.outputs.?systemAssignedMIPrincipalId ?? ''
        roleDefinitionId: '00000000-0000-0000-0000-000000000002'
      }
    ]
  }
}

// ---------- AI SEARCH ROLE ASSIGNMENTS ----------
// Role assignments for AI Search service to allow Foundry and developer access
var aiSearchRoleAssignmentsArray = [
  // Foundry service managed identity needs access to AI Search
  ...(!empty(aiFoundryAccount.outputs.?systemAssignedMIPrincipalId) ? [
    {
      roleDefinitionIdOrName: 'Search Index Data Contributor'
      principalType: 'ServicePrincipal'
      principalId: aiFoundryAccount.outputs.?systemAssignedMIPrincipalId ?? ''
    }
    {
      roleDefinitionIdOrName: 'Search Index Data Reader'
      principalType: 'ServicePrincipal'
      principalId: aiFoundryAccount.outputs.?systemAssignedMIPrincipalId ?? ''
    }
    {
      roleDefinitionIdOrName: 'Search Service Contributor'
      principalType: 'ServicePrincipal'
      principalId: aiFoundryAccount.outputs.?systemAssignedMIPrincipalId ?? ''
    }
  ] : [])
  // Developer role assignments
  ...(!empty(principalId) ? [
    {
      roleDefinitionIdOrName: 'Search Service Contributor'
      principalType: principalIdType
      principalId: principalId
    }
    {
      roleDefinitionIdOrName: 'Search Index Data Contributor'
      principalType: principalIdType
      principalId: principalId
    }
  ] : [])
]

module aiSearchRoleAssignments './core/security/role_aisearch.bicep' = {
  name: 'ai-search-role-assignments-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [
    resourceGroup
    aiSearchService
  ]
  params: {
    azureAiSearchName: aiSearchName
    roleAssignments: aiSearchRoleAssignmentsArray
  }
}

// ---------- FOUNDRY ROLE ASSIGNMENTS ----------
// Role assignments for Foundry to allow AI Search and developer access
var foundryRoleAssignmentsArray = [
  // AI Search managed identity needs access to Foundry for vectorization
  ...(!empty(aiSearchService.outputs.?systemAssignedMIPrincipalId) ? [
    {
      roleDefinitionIdOrName: 'Cognitive Services Contributor'
      principalType: 'ServicePrincipal'
      principalId: aiSearchService.outputs.?systemAssignedMIPrincipalId ?? ''
    }
    {
      roleDefinitionIdOrName: 'Cognitive Services OpenAI Contributor'
      principalType: 'ServicePrincipal'
      principalId: aiSearchService.outputs.?systemAssignedMIPrincipalId ?? ''
    }
  ] : [])
  // Developer role assignments
  ...(!empty(principalId) ? [
    {
      roleDefinitionIdOrName: 'Contributor'
      principalType: principalIdType
      principalId: principalId
    }
    {
      roleDefinitionIdOrName: 'Cognitive Services OpenAI Contributor'
      principalType: principalIdType
      principalId: principalId
    }
  ] : [])
]

module foundryRoleAssignments './core/security/role_foundry.bicep' = {
  name: 'foundry-role-assignments-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [
    resourceGroup
    aiFoundryAccount
  ]
  params: {
    foundryName: aiFoundryName
    roleAssignments: foundryRoleAssignmentsArray
  }
}

// ---------- COSMOS DB ROLE ASSIGNMENTS ----------
// Assigns Cosmos DB Built-in Data Contributor (data-plane RBAC) to the deploying principal
// for local development access. Uses a separate module to avoid redeploying the Cosmos DB account.
// The built-in Data Contributor role GUID is 00000000-0000-0000-0000-000000000002.
module principalCosmosDbRoles './core/security/role_cosmosdb.bicep' = if (!empty(principalId)) {
  name: 'principal-cosmos-db-roles-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [
    resourceGroup
    cosmosDbAccount
  ]
  params: {
    cosmosDbAccountName: cosmosDbAccountName
    sqlRoleAssignments: [
      {
        principalId: principalId
        roleDefinitionId: '00000000-0000-0000-0000-000000000002'
      }
    ]
  }
}

// Alert rule for dead-letter indexing failures (FR-005)
// Fires when the indexing failure count exceeds 5 in a 5-minute window.
module indexingFailureAlert 'br/public:avm/res/insights/metric-alert:0.4.1' = {
  name: 'indexing-failure-alert-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup]
  params: {
    name: 'search-indexing-failure-alert-${environmentName}'
    location: 'global'
    tags: tags
    severity: 2
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    criteria: {
      'odata.type': 'Microsoft.Azure.Monitor.SingleResourceMultipleMetricCriteria'
      allof: [
        {
          name: 'IndexingFailureCount'
          metricName: 'DocumentsProcessedCount'
          metricNamespace: 'microsoft.search/searchservices'
          operator: 'GreaterThan'
          threshold: 5
          timeAggregation: 'Total'
          criterionType: 'StaticThresholdCriterion'
        }
      ]
    }
    scopes: [
      aiSearchService.outputs.resourceId
    ]
  }
}

// Alert when worker liveness indicates stopped or unhealthy state.
module searchWorkerLivenessAlert 'br/public:avm/res/insights/scheduled-query-rule:0.6.1' = {
  name: 'search-worker-liveness-alert-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup, applicationInsights]
  params: {
    name: 'search-worker-liveness-alert-${environmentName}'
    location: location
    tags: tags
    severity: 1
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    criterias: {
      allOf: [
        {
          query: '''customMetrics
| where name == 'search.worker.alive'
| summarize AggregatedValue = min(todouble(coalesce(valueSum, value))) by bin(timestamp, 5m)'''
          operator: 'LessThan'
          threshold: 1
          timeAggregation: 'Minimum'
          metricMeasureColumn: 'AggregatedValue'
        }
      ]
    }
    scopes: [
      logAnalyticsWorkspace.outputs.resourceId
    ]
  }
}

// Alert when any batch-level failures are recorded.
module searchBatchFailureAlert 'br/public:avm/res/insights/scheduled-query-rule:0.6.1' = {
  name: 'search-batch-failure-alert-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup, applicationInsights]
  params: {
    name: 'search-batch-failure-alert-${environmentName}'
    location: location
    tags: tags
    severity: 2
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    criterias: {
      allOf: [
        {
          query: '''customMetrics
| where name == 'search.batch.failures'
| summarize AggregatedValue = sum(todouble(coalesce(valueSum, value))) by bin(timestamp, 5m)'''
          operator: 'GreaterThan'
          threshold: 0
          timeAggregation: 'Total'
          metricMeasureColumn: 'AggregatedValue'
        }
      ]
    }
    scopes: [
      logAnalyticsWorkspace.outputs.resourceId
    ]
  }
}

// Alert when embedding latency remains above threshold.
module searchEmbeddingLatencyAlert 'br/public:avm/res/insights/scheduled-query-rule:0.6.1' = {
  name: 'search-embedding-latency-alert-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup, applicationInsights]
  params: {
    name: 'search-embedding-latency-alert-${environmentName}'
    location: location
    tags: tags
    severity: 2
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    criterias: {
      allOf: [
        {
          query: '''customMetrics
| where name == 'search.embedding.latency.ms'
| summarize AggregatedValue = avg(todouble(coalesce(valueSum, value))) by bin(timestamp, 5m)'''
          operator: 'GreaterThan'
          threshold: 2000
          timeAggregation: 'Average'
          metricMeasureColumn: 'AggregatedValue'
        }
      ]
    }
    scopes: [
      logAnalyticsWorkspace.outputs.resourceId
    ]
  }
}

// Alert when batch processing latency remains above threshold.
module searchBatchLatencyAlert 'br/public:avm/res/insights/scheduled-query-rule:0.6.1' = {
  name: 'search-batch-latency-alert-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [resourceGroup, applicationInsights]
  params: {
    name: 'search-batch-latency-alert-${environmentName}'
    location: location
    tags: tags
    severity: 3
    evaluationFrequency: 'PT5M'
    windowSize: 'PT5M'
    criterias: {
      allOf: [
        {
          query: '''customMetrics
| where name == 'search.batch.latency.ms'
| summarize AggregatedValue = avg(todouble(coalesce(valueSum, value))) by bin(timestamp, 5m)'''
          operator: 'GreaterThan'
          threshold: 5000
          timeAggregation: 'Average'
          metricMeasureColumn: 'AggregatedValue'
        }
      ]
    }
    scopes: [
      logAnalyticsWorkspace.outputs.resourceId
    ]
  }
}

module searchIndexWorkerWorkbook './core/monitoring/workbook.bicep' = {
  name: 'search-index-worker-workbook-deployment-${deploymentId}'
  scope: az.resourceGroup(effectiveResourceGroupName)
  dependsOn: [
    resourceGroup
  ]
  params: {
    displayName: workbookDisplayName
    location: location
    sourceId: applicationInsights.outputs.resourceId
    tags: tags
  }
}

@description('The Azure region where resources are deployed.')
output AZURE_LOCATION string = location

@description('The name of the resource group.')
output AZURE_RESOURCE_GROUP string = resourceGroup.outputs.name

@description('The Azure Active Directory tenant ID.')
output AZURE_TENANT_ID string = tenant().tenantId

@description('The URI of the deployed static web app.')
output STATIC_WEB_APP_URI string = staticSite.outputs.defaultHostname

@description('The resource ID of the Container Apps Environment.')
output CONTAINER_APPS_ENVIRONMENT_ID string = containerAppsEnvironment.outputs.resourceId

@description('The name of the Container Apps Environment.')
output CONTAINER_APPS_ENVIRONMENT_NAME string = containerAppsEnvironment.outputs.name

@description('The default domain of the Container Apps Environment.')
output CONTAINER_APPS_ENVIRONMENT_DEFAULT_DOMAIN string = containerAppsEnvironment.outputs.defaultDomain

@description('The name of the backend API Container App.')
output AZURE_CONTAINER_APP_NAME string = containerApp.outputs.name

@description('The FQDN of the backend API Container App.')
output AZURE_CONTAINER_APP_FQDN string = containerApp.outputs.fqdn

@description('The resource ID of the Search Index Worker monitoring workbook.')
output WORKBOOK_RESOURCE_ID string = searchIndexWorkerWorkbook.outputs.resourceId
