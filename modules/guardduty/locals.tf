locals {
  # Legacy values win over grouped settings, including false and empty filter maps.
  # Only scalar overrides are accepted, so the final merge preserves every nested field.
  detector = merge(var.detector.configs, {
    finding_publishing_frequency = var.finding_publishing_frequency != null ? var.finding_publishing_frequency : var.detector.configs.finding_publishing_frequency
    enable_s3_protection         = var.enable_s3_protection != null ? var.enable_s3_protection : var.detector.configs.enable_s3_protection
    enable_kubernetes_protection = var.enable_kubernetes_protection != null ? var.enable_kubernetes_protection : var.detector.configs.enable_kubernetes_protection
    enable_malware_protection    = var.enable_malware_protection != null ? var.enable_malware_protection : var.detector.configs.enable_malware_protection
    filters                      = var.filters != null ? var.filters : var.detector.configs.filters
  }, var.detector.extra_configs)
}
