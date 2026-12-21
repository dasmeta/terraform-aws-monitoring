locals {
  # Resolve released inputs once so both ownership modes use the same settings.
  # A legacy false or empty map is an explicit selection, not a missing value.
  guardduty = merge(var.guardduty.configs, {
    finding_publishing_frequency = var.guardduty.finding_publishing_frequency != null ? var.guardduty.finding_publishing_frequency : var.guardduty.configs.finding_publishing_frequency
    enable_s3_protection         = var.guardduty.enable_s3_protection != null ? var.guardduty.enable_s3_protection : var.guardduty.configs.enable_s3_protection
    enable_kubernetes_protection = var.guardduty.enable_kubernetes_protection != null ? var.guardduty.enable_kubernetes_protection : var.guardduty.configs.enable_kubernetes_protection
    enable_malware_protection    = var.guardduty.enable_malware_protection != null ? var.guardduty.enable_malware_protection : var.guardduty.configs.enable_malware_protection
    filters                      = var.guardduty.filters != null ? var.guardduty.filters : var.guardduty.configs.filters
    }, var.guardduty.extra_configs, {
    runtime_agent_management = merge(var.guardduty.configs.runtime_agent_management, try(var.guardduty.extra_configs.runtime_agent_management, {}))
  })

  # The first three settings have always been managed by this module. Preserve
  # their exact values during migration, including explicitly disabled features.
  guardduty_detector_features = {
    S3_DATA_EVENTS         = local.guardduty.enable_s3_protection
    EKS_AUDIT_LOGS         = local.guardduty.enable_kubernetes_protection
    EBS_MALWARE_PROTECTION = local.guardduty.enable_malware_protection
    RUNTIME_MONITORING     = local.guardduty.enable_runtime_monitoring
    RDS_LOGIN_EVENTS       = local.guardduty.enable_rds_protection
    LAMBDA_NETWORK_LOGS    = local.guardduty.enable_lambda_protection
  }

  # Keep a deterministic list for providers that treat this block as ordered.
  guardduty_runtime_agents = [
    { name = "EKS_ADDON_MANAGEMENT", enabled = local.guardduty.runtime_agent_management.eks },
    { name = "EC2_AGENT_MANAGEMENT", enabled = local.guardduty.runtime_agent_management.ec2 },
    { name = "ECS_FARGATE_AGENT_MANAGEMENT", enabled = local.guardduty.runtime_agent_management.ecs_fargate },
  ]
}

resource "aws_guardduty_detector_feature" "this" {
  for_each = {
    for name, enabled in local.guardduty_detector_features : name => enabled
    if var.guardduty.enabled && local.guardduty.manage_detector_features && enabled != null
  }

  detector_id = module.guardduty[0].detector_id
  name        = each.key
  status      = each.value ? "ENABLED" : "DISABLED"

  dynamic "additional_configuration" {
    for_each = [for agent in local.guardduty_runtime_agents : agent if each.key == "RUNTIME_MONITORING" && agent.enabled != null]
    content {
      name   = additional_configuration.value.name
      status = additional_configuration.value.enabled ? "ENABLED" : "DISABLED"
    }
  }
}

# S3 malware scanning is a bucket-level plan. Create it after the detector so
# that scans can produce GuardDuty findings as soon as the plan becomes active.
resource "aws_guardduty_malware_protection_plan" "s3" {
  for_each = var.guardduty.enabled ? local.guardduty.s3_malware_protection : {}

  role = each.value.role_arn
  tags = var.tags

  protected_resource {
    s3_bucket {
      bucket_name = each.key
      # Explicit empty scope clears previously selected prefixes. Null is computed.
      object_prefixes = each.value.object_prefixes
    }
  }

  lifecycle {
    precondition {
      condition     = try(split(":", each.value.role_arn)[4] == data.aws_caller_identity.current.account_id, false)
      error_message = "The S3 malware protection role must belong to the detector account."
    }
  }

  depends_on = [module.guardduty]
}
