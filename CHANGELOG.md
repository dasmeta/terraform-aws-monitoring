# Changelog

This repository follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/). Earlier changes are recorded in the [release history](https://github.com/dasmeta/terraform-aws-monitoring/releases).

## [Unreleased]

### Added

- `modules/security-hub` can send [account activity alerts](modules/security-hub/docs/activity.md) from existing CloudTrail and EKS audit sources. Set `security_activity.enabled` and choose destinations in `security_activity.configs`. The `security_activity` output lists the intake rules, failure queue and alarms. ([#119][pr119], [DMVP-11255][ticket11255])
- `modules/security-hub` supports optional [GuardDuty protection plans](modules/guardduty/docs/protection-plans.md) through `guardduty.configs`, including unified runtime monitoring, RDS login analysis, Lambda network monitoring and S3 upload scanning. ([#119][pr119], [DMVP-11255][ticket11255])
- `modules/security-hub` can use the same severity and exposure settings for live and recovered grouped findings with `finding_delivery.realtime.reconcile_policy`. It defaults to false. ([#119][pr119], [DMVP-11255][ticket11255])
- `modules/guardduty` accepts `detector.configs` for the existing detector and filters. Only set `manage_legacy_datasources` to false when another owner manages these protections. ([#119][pr119], [DMVP-11255][ticket11255])
- `modules/cloudwatch-alarm-actions` exposes `teams_lambda_names` so other notification streams can reuse the existing Teams functions. ([#119][pr119], [DMVP-11255][ticket11255])

### Deprecated

- `modules/security-hub` accepts the original `guardduty` fields for publishing frequency, the three protection flags and filters. Use the [same keys under `guardduty.configs`](modules/guardduty/docs/protection-plans.md#existing-inputs). Removal is deferred until a major release, no earlier than 4.0.0. ([#119][pr119], [DMVP-11255][ticket11255])
- `modules/guardduty` keeps the five [standalone inputs](modules/guardduty/docs/protection-plans.md#existing-inputs) as aliases. Use the same keys under `detector.configs`. Removal is deferred until a major release, no earlier than 4.0.0. ([#119][pr119], [DMVP-11255][ticket11255])

[Unreleased]: https://github.com/dasmeta/terraform-aws-monitoring/compare/v3.2.0...HEAD
[pr119]: https://github.com/dasmeta/terraform-aws-monitoring/pull/119
[ticket11255]: https://tutorbot.atlassian.net/browse/DMVP-11255
