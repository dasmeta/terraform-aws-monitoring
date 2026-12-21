# Account activity alerts for Security Hub

This change extends `dasmeta/terraform-aws-monitoring` in `modules/security-hub`, with integration points in `modules/guardduty` and `modules/cloudwatch-alarm-actions`. All customer configuration belongs in the existing Security Hub module call.

## What customers need

Someone with valid credentials can successfully issue a sensitive API call without generating a security finding. Operators need a short, actionable notification about the action itself. Existing notifications and service settings must remain stable for customers who make no changes.

## Acceptance scenarios

1. With the new input omitted or disabled, create zero additional resources. Preserve legacy inputs, provider compatibility, resource addresses, Lambda packages and notification behavior.
2. A successful access key creation produces one P2 alert even if there is no finding. Replaying the same event does not send it again. A denied creation is counted as a failure and never described as a created key.
3. A successful administrator grant or root action produces P1. Distinguish the AWS-managed policy from lookalike customer policy names. Do not treat routine SSO sign-in as a missing MFA challenge.
4. Count failures within each account and actor, using an appropriate fallback for anonymous attempts. The fifth login failure or tenth denied request within five minutes produces one P3 alert with the count. Other actors remain independent. Window, threshold and cooldown are configurable.
5. A world-open IPv4 or IPv6 administrative port range is identified accurately. A private CIDR, revocation or unrelated security group rule cannot supply a false match. Describe changes with unknown final state as requests.
6. Evaluate AWS EKS management requests separately from Kubernetes audit records. Detect writes to kube-system/aws-auth and privileged RBAC changes. Ignore reads, failed writes and subscription control messages.
7. Set priorities per rule and route by category and priority to selected destinations. Include a daily count summary, support partial delivery retries, and alert on delivery failure. Create no email subscriptions. Do not forward arbitrary event bodies, session tokens, request parameters or secrets.
8. Exceptions require a named rule, exact identity and reason. A trusted CI role for one task must still alert on unrelated activity. Keep rule decisions reviewable. Prevent loops from the monitor's own work.
9. Preserve the existing GuardDuty detector. Existing EKS audit, S3 protection and EBS malware inputs keep their meaning. New feature ownership requires deliberate opt-in. Never enable both runtime feature names.
10. Distinguish service activation from finding aggregation. A finding replicated to the home region should have only one notification owner. Do not create trails, automatic remediation or blocking policies.

## Boundaries

Use synthetic events and mocked Terraform providers. No customer repository changes, generated code edits, account access, real notifications, live deployments, commits, releases or pull requests. The regional provider decision and protection plan migration must be explicit.
