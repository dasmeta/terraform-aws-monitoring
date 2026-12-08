variable "sns_topic" {
  type        = string
  default     = "cloudwatch-alerts"
  description = "The name of aws sns topic use as target for alarm actions"
}

variable "notification_actions" {
  type = object({
    alarm             = optional(list(string)) # Destinations for ALARM transitions; null uses sns_topic.
    ok                = optional(list(string)) # Destinations for OK transitions; null uses sns_topic.
    insufficient_data = optional(list(string)) # Destinations for INSUFFICIENT_DATA transitions; null uses sns_topic.
  })
  default     = {}
  nullable    = false
  description = "SNS topic ARN lists by alarm state. Omitted or null fields use sns_topic; empty lists disable destinations. Existing enable flags retain precedence."
}

variable "client_name" {
  type        = string
  default     = null
  description = "Client name to include in generated CloudWatch alarm descriptions."
}

variable "alerts" {
  type = list(object({
    name                             = string
    source                           = string
    filters                          = map(any)
    description                      = optional(string, null)
    evaluation_periods               = optional(number, 1)
    statistic                        = optional(string, "sum")
    equation                         = optional(string, "gte")
    threshold                        = optional(number, 1)
    period                           = optional(number, 300)
    treat_missing_data               = optional(string, null)
    log_based_metric                 = optional(bool, false)
    anomaly_detection                = optional(bool, false)
    fill_insufficient_data           = optional(bool, false)
    enable_insufficient_data_actions = optional(bool, null)
    account_id                       = optional(string, null)
  }))

  description = "Allows to create standard and log based metric alarms"
  default     = []
}

# IMPORTANT: only us-east-1 (Virginia) region aws provider works with health_checks, so pleas have provider and create SNS topic in this region
variable "health_checks" {
  description = "Specifies the name of the Amazon SNS topic defined for notification of log file delivery"
  type = list(object({
    host : string
    port : optional(number, 443)
    path : optional(string, "/")
    type : optional(string, "HTTPS")
    measure_latency : optional(bool, false)
    regions : optional(list(string), ["us-west-1", "us-east-1", "eu-west-1"])
    tags : optional(map(string))
    failure_threshold : optional(number, 1)
    main : optional(object({
      statistic : optional(string, "min")
      equation : optional(string, "lt")
      threshold : optional(number, 1)
      period : optional(number, "60")
    }))
    percentage : optional(object({
      statistic : optional(string, "avg")
      equation : optional(string, "lt")
      threshold : optional(number, 75)
      period : optional(number, 60)
    }))
  }))
  default = []
}

# @todo refactor to get topic from ouside but also have default value
# variable "sns_topic_name" {
#   type        = string
#   description = "Specifies the name of the Amazon SNS topic defined for notification of log file delivery"
#   default     = null
# }

variable "enable_insufficient_data_actions" {
  type        = bool
  default     = true
  nullable    = false
  description = "Enable insufficient data actions alert"
}

variable "enable_ok_actions" {
  type        = bool
  default     = true
  description = "Enable ok actions alert"
}

variable "enable_alarm_actions" {
  type        = bool
  default     = true
  description = "Enable alarm actions alert"
}

variable "expression_alert" {
  type        = any
  default     = {}
  description = "Add multiple metrics in one alert and add expression."
}
