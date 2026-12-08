# Research

The pinned upstream metric-alarm module forwards lists directly to aws_cloudwatch_metric_alarm. Explicit null checks are required because coalescelist would discard an intentional empty list. All current missing-telemetry branches must use an independent local; fallback must derive from sns_topic, not an overridden ALARM list. Existing enable flags retain precedence wherever they already apply. The narrow object interface introduces only the three requested transition destinations.

Source: modules/alerts/main.tf, variables.tf, versions.tf; upstream terraform-aws-modules/cloudwatch/aws 5.7.2 modules/metric-alarm. AWS minimum 4.59 already supports these action-list arguments. No new deprecation or replacement is needed.
