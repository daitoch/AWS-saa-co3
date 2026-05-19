locals {
  domain_name = "az.dronos.ai"
}


module "fe_storage_account" {
  source = "../../modules/Az-StorageAccount"

  location       = local.location
  location_short = local.location_short
  client_name    = "staticsite"
  environment    = var.environment
  stack          = local.stack

  resource_group_name = module.rg_fd.resource_group_name[0]

  account_replication_type = "ZRS"
  min_tls_version          = "TLS1_2"

  # network_rules_enabled = false
  storage_blob_data_protection = {
    change_feed_enabled                       = true
    versioning_enabled                        = true
    delete_retention_policy_in_days           = 42
    container_delete_retention_policy_in_days = 42
    container_point_in_time_restore           = true
  }
  # Disabled by default
  storage_blob_cors_rules = [{
    allowed_headers    = ["*"]
    allowed_methods    = ["GET", "HEAD"]
    allowed_origins    = [local.domain_name]
    exposed_headers    = ["*"]
    max_age_in_seconds = 3600
  }]

  static_website_config = {
    index_document     = "index.html"
    error_404_document = "index.html"
  }

}


module "st_private_dns_zone" {
  source = "../../modules/Az-PrivateDnsZone"

  environment         = local.environment
  stack               = local.stack
  resource_group_name = module.resourcegroup_vnet_spoke.resource_group_name[0]

  private_dns_zone_name      = "privatelink.web.core.windows.net"
  private_dns_zone_vnets_ids = [module.hubvirtualnetwork.vnet_id, module.spoke_virtual_network.vnet_id]

  depends_on = [
    module.resourcegroup_vnet_spoke
  ]
}

# module "st_private_endpoint" {
#   source = "../../modules/AZ-PrivateEndpoint"

#   location       = local.location
#   location_short = local.location_short
#   client_name    = "festatic"
#   environment    = var.environment
#   stack          = local.stack

#   resource_group_name = module.resourcegroup_vnet_spoke.resource_group_name[0]

#   name_suffix = "st"

#   subnet_id                              = try(module.spoke_virtual_network.subnet_ids["subnet--dronos--spoke--sea--${local.environment}--plink"].id, "")
#   custom_private_service_connection_name = replace(module.fe_storage_account.storage_account_name, "st", "stpsc")
#   custom_private_dns_zone_group_name     = replace(module.fe_storage_account.storage_account_name, "st", "stpsc")
#   private_dns_zones_ids                  = [module.st_private_dns_zone.private_dns_zone_id]
#   target_resource                        = module.fe_storage_account.storage_account_id
#   is_manual_connection                   = false
#   subresource_name                       = "web"


#   depends_on = [
#     module.resourcegroup_vnet_spoke,
#     module.kv_private_dns_zones,
#     module.key_vault
#   ]

#   tags = local.tags
# }

# resource "azurerm_key_vault_certificate" "cert" {
#   name = "dronos-fe-site-cert"
#   # key_vault_id = module.key_vault.id
#   key_vault_id = "/subscriptions/8e3d729f-fee3-4fe0-96d1-5a4734f97352/resourceGroups/dronos--prod--vnet--spoke/providers/Microsoft.KeyVault/vaults/kv-dronos-app-sea-prod"

#   certificate {
#     # contents = filebase64("${path.module}/server.pfx")
#     contents = filebase64("/home/saifkhan/Documents/projects/DEVOPS/Dronos-Azure-Terraform/environments/prod/server.pfx")
#     password = ""
#   }
# }

module "fe_cdn_frontdoor" {
  source              = "../../modules/Az-Frontdoor"
  client_name         = "app"
  environment         = var.environment
  stack               = local.stack
  resource_group_name = module.rg_fd.resource_group_name[0]
  sku_name            = "Premium_AzureFrontDoor"

  endpoints = [
    {
      name = "endpoint-fe"
    },
  ]

  origin_groups = [
    {
      name                     = "${local.environment}-az"
      session_affinity_enabled = true
      health_probe = {
        path                = "/"
        protocol            = "Https"
        request_type        = "GET"
        interval_in_seconds = 100
      }
      load_balancing = {
        sample_size                 = 4
        successful_samples_required = 3
      }
    },
    {
      name                     = "${local.environment}-web"
      session_affinity_enabled = false
      health_probe = {
        path                = "/"
        protocol            = "Https"
        request_type        = "GET"
        interval_in_seconds = 100
      }
      load_balancing = {
        sample_size                 = 4
        successful_samples_required = 3
      }
    },
  ]

  origins = [
    {
      name                           = "${local.environment}-az"
      origin_group_name              = "${local.environment}-az"
      certificate_name_check_enabled = true
      origin_host_header             = module.fe_storage_account.storage_account_host_name
      host_name                      = module.fe_storage_account.storage_account_host_name
      enabled                        = true
      http_port                      = 80
      https_port                     = 443
      priority                       = 1
      weight                         = 1000
      private_link = {
        private_link_target_id = module.fe_storage_account.storage_account_id
        target_type            = "web" ## VERY VERY VERY IMPORTANT
        request_message        = "Request access for Azure Front Door Private Link origin"
        location               = "eastasia"
      }
    },
    {
      name                           = "${local.environment}-web"
      origin_group_name              = "${local.environment}-web"
      certificate_name_check_enabled = true
      origin_host_header             = local.domain_name
      host_name                      = local.domain_name
      enabled                        = true
      http_port                      = 80
      https_port                     = 443
      priority                       = 1
      weight                         = 1000
      private_link = {
        private_link_target_id = module.fe_storage_account.storage_account_id
        target_type            = "web" ## VERY VERY VERY IMPORTANT
        request_message        = "access for Azure Front Door Private Link origin"
        location               = "eastasia"
      }
    },
  ]

  custom_domains = [
    {
      name      = "az-dronos-ai"
      host_name = local.domain_name
    }
  ]

  routes = [
    {
      name                = "${local.environment}--fe--route"
      endpoint_name       = "endpoint-fe"
      origin_group_name   = "${local.environment}-az"
      origins_names       = ["${local.environment}-az"]
      forwarding_protocol = "HttpsOnly"
      patterns_to_match   = ["/*"]
      supported_protocols = ["Http", "Https"]
      # custom_domains_names = ["az-dronos-ai"]
    },
  ]

  # extra_tags = local.tags2
}







# # CDN Profile Resource
# resource "azurerm_cdn_profile" "cert" {
#   name                = var.profiles_arm_front_name
#   location            = "Global"
#   resource_group_name = "cert-resource-group" # Change to your resource group
#   sku                 = "Premium_AzureFrontDoor"
# }

# # AFD Endpoint
# resource "azurerm_cdn_frontdoor_endpoint" "tryless" {
#   name                = "tryless"
#   profile_name        = azurerm_cdn_profile.cert.name
#   resource_group_name = "cert-resource-group"
#   enabled             = true
# }

# # Origin Group
# resource "azurerm_cdn_origin_group" "default_origin_group" {
#   name                = "default-origin-group"
#   profile_name        = azurerm_cdn_profile.cert.name
#   resource_group_name = "cert-resource-group"

#   load_balancing_settings {
#     sample_size                    = 4
#     successful_samples_required     = 3
#     additional_latency_milliseconds = 50
#   }

#   health_probe_settings {
#     probe_path            = "/"
#     probe_request_type    = "HEAD"
#     probe_protocol        = "Http"
#     probe_interval_seconds = 100
#   }

#   session_affinity_state = "Enabled"
# }

# # Origin within the Origin Group
# resource "azurerm_cdn_origin" "default_origin" {
#   name                 = "default-origin"
#   profile_name         = azurerm_cdn_profile.cert.name
#   origin_group_name    = azurerm_cdn_origin_group.default_origin_group.name
#   resource_group_name  = "cert-resource-group"

#   host_name            = "stendpoint-fesitesea.z23.web.core.windows.net"
#   http_port            = 80
#   https_port           = 443
#   origin_host_header   = "stendpoint-fesitesea.z23.web.core.windows.net"
#   priority             = 1
#   weight               = 1000
#   enabled              = true
#   enforce_certificate_name_check = true

#   shared_private_link_resource {
#     private_link_id      = var.storageAccounts_stendpoint-fesitesea_externalid
#     group_id             = "web"
#     private_link_location = "eastasia"
#     request_message      = "sdkjfnekjkfbnns"
#   }
# }

# # Route for the AFD Endpoint
# resource "azurerm_cdn_frontdoor_route" "default_route" {
#   name                 = "default-route"
#   profile_name         = azurerm_cdn_profile.cert.name
#   resource_group_name  = "cert-resource-group"
#   endpoint_name        = azurerm_cdn_frontdoor_endpoint.tryless.name
#   enabled              = true

#   origin_group {
#     id = azurerm_cdn_origin_group.default_origin_group.id
#   }

#   patterns_to_match       = ["/*"]
#   forwarding_protocol     = "MatchRequest"
#   link_to_default_domain  = true
#   https_redirect          = true
#   supported_protocols     = ["Http", "Https"]
#   grpc_state              = "Disabled"
# }
