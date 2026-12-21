# Security activity coverage

All activity monitoring is off by default. When enabled, `security_activity.configs.categories` limits the rules. See [configuration and rule overrides](activity.md#configure-the-monitor). To enable one of the three high-volume rules, add it to `configs.rules`. Each entry defaults to `enabled = true`. Kubernetes audit rules require existing log groups. See [rules.json](../activity/rules.json) for exact event names, sources and read-only flags.

| Category | Rule ID | Default severity | What the event indicates |
| --- | --- | --- | --- |
| `iam` | `iam_user` | P2 | IAM user creation. |
| `iam` | `access_key` | P2 | New key or explicit `Active` status on an existing key. Deactivation and expiry are ignored. |
| `iam` | `administrator_access` | P1 | Exact AWS-managed `AdministratorAccess` attachment to a user, group, role or permission set. Custom policies with similar permissions are outside this check. |
| `iam` | `iam_policy` | P2 | Managed and inline policies, versions, boundaries and group membership changes. |
| `iam` | `role_trust` | P2 | Updates to a role’s trust policy. |
| `iam` | `boundary_removal` | P2 | Removal of a user, role or permission-set boundary. |
| `iam` | `mfa_removal` | P2 | IAM MFA deactivation or deletion of a virtual MFA device. |
| `iam` | `login_profile` | P2 | Create, update or delete an IAM console profile. |
| `iam` | `identity_center` | P3 | Permission sets, assignments, provisioning and selected membership changes. API acceptance does not guarantee asynchronous provisioning. |
| `iam` | `cross_account_role` | P2 | Explicit opt-in. `AssumeRole` with distinct, known source and target account IDs. The target may record only an account identity. Each managed account evaluates its own CloudTrail copy. |
| `authentication` | `root_login` | P1 | Root `ConsoleLogin`. Enable `include_failures` to route failed root logins here before the failure threshold. |
| `authentication` | `root_activity` | P1 | CloudTrail API events with a Root identity, including reads recorded by the trail. |
| `authentication` | `login_without_mfa` | P2 | Successful IAM user `ConsoleLogin` with explicit `MFAUsed=No`. Federated MFA requires identity provider evidence. |
| `authentication` | `failed_login` | P3 | Console login failure threshold. Identity Center credential challenges use different events and are outside this rule. |
| `authentication` | `access_denied` | P3 | Threshold on recognized top-level access denial codes, including `Client.UnauthorizedOperation`. Some services report errors inside responses. |
| `tampering` | `trail_tampering` | P1 | Trail stop, deletion, selector replacement or configuration update. An update can also strengthen logging. |
| `tampering` | `guardduty_tampering` | P1 | Detector deletion, disabling a detector or protection feature, stopping member monitoring or deleting a malware plan. |
| `tampering` | `hub_tampering` | P1 | Security Hub disablement, disabling standards or individual controls. |
| `tampering` | `config_tampering` | P1 | Stopping or deleting a recorder, or deleting a delivery channel. |
| `tampering` | `alarm_tampering` | P1 | Deleting alarms or disabling alarm actions. |
| `tampering` | `rule_tampering` | P1 | Deleting or disabling EventBridge rules or removing targets. |
| `tampering` | `subscription_removal` | P1 | Authenticated SNS unsubscribe or topic deletion. CloudTrail omits unauthenticated unsubscribe. |
| `tampering` | `log_deletion` | P1 | Deletion of CloudWatch log groups or subscription filters. |
| `network` | `public_ingress` | P2 | Public IPv4 or IPv6 CIDR on ingress authorization or a group rule edit. An edit without direction can be egress. |
| `network` | `public_admin_ports` | P2 | Public CIDR in the same permission as a configured TCP/UDP port range or all protocols. Takes precedence over `public_ingress`. |
| `network` | `waf_removal` | P2 | ACL deletion, disassociation, or a CloudFront update explicitly setting an empty ACL ID. |
| `network` | `waf_change` | P3 | ACL, rule group and IP set updates. Requires review for policy effect. |
| `network` | `public_rds` | P2 | Explicit `publiclyAccessible=true` on supported create, restore or modify calls. Security groups may still block ingress. |
| `network` | `public_eks` | P2 | Explicitly enabling a public API endpoint or adding a world CIDR without explicitly disabling the endpoint. Restricted CIDRs can still apply. |
| `sensitive_data` | `secret_read` | P3 | Explicit opt-in. Secrets Manager value retrieval, including batch requests. Matches ordinary retrievals too. |
| `sensitive_data` | `secret_change` | P2 | Secret deletion or resource policy edits. |
| `sensitive_data` | `kms_disable` | P2 | Disable a key or schedule key deletion. |
| `sensitive_data` | `s3_protection` | P2 | Delete bucket or account public access blocks or explicitly turn off a protection flag. Other controls may still apply. |
| `sensitive_data` | `bucket_policy` | P3 | S3 bucket policy updates and deletion. |
| `sensitive_data` | `snapshot_sharing` | P2 | Add EBS create-volume or RDS instance/cluster restore permissions, excluding revocations. |
| `sensitive_data` | `object_read` | P3 | Explicit opt-in. S3 `GetObject` and `SelectObjectContent` for objects covered by trail data selectors. May generate substantial traffic. |
| `eks` | `eks_access` | P3 | EKS access entries and access policy associations. |
| `eks` | `eks_admin` | P1 | Exact AmazonEKSAdminPolicy or AmazonEKSClusterAdminPolicy association. Scope can be namespace-limited. |
| `eks` | `eks_authentication` | P2 | Changes specifying an EKS authentication mode. |
| `eks` | `aws_auth` | P2 | Kubernetes audit writes to `kube-system/aws-auth`. |
| `eks` | `kubernetes_rbac` | P3 | Kubernetes audit writes to Roles, ClusterRoles, RoleBindings or ClusterRoleBindings. Review the change to determine privilege impact. |

## Interpreting an alert

A match describes an observed request. A successful response alone cannot establish malicious intent, a change from previous state or actual reachability. For example, a role assignment can still be limited by other policies. An event containing multiple changes produces one classification. The highest configured severity wins. Administrative grants and tampering take precedence over routine changes at equal severity. A matching principal exception removes only its named rule from consideration. A broader enabled rule can still apply when a specific rule is disabled.

Most rules ignore failed calls unless `include_failures` is enabled. The two failure thresholds evaluate failures independently of that setting. API outcomes use CloudTrail error fields and console results. Service-specific failures and oversized or omitted parameters can make classification incomplete. Review the original audit record through authorized tools. Keep raw request and response bodies out of notifications.

## Where records come from

- [CloudTrail and EventBridge](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail.html) require an actively logging trail in scope. Both forwarding and receiving rules need the read-only management state for reads. S3 object operations require paid data-event selectors. Restrict selectors to sensitive resources before opting in. Secret and STS reads can be high volume even with narrow API filters.
- [IAM events](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-troubleshooting.html) arrive in `us-east-1` in the commercial AWS partition. [Console sign-ins](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-event-reference-aws-console-sign-in-events.html) can arrive elsewhere, including root logins in `us-east-2` and `us-west-2`. [Denied cross-account assumptions](https://docs.aws.amazon.com/IAM/latest/UserGuide/cloudtrail-integration.html) are absent in the target account.
- [EKS audit export](https://docs.aws.amazon.com/eks/latest/userguide/control-plane-logs.html) must be enabled separately for each cluster. The two Kubernetes rules use [audit records](https://docs.aws.amazon.com/eks/latest/best-practices/auditing-and-logging.html) in the cluster log group and require an available [subscription filter](https://docs.aws.amazon.com/AmazonCloudWatchLogs/latest/APIReference/API_PutSubscriptionFilter.html). The other EKS rules use CloudTrail. Audit writes are evaluated at `ResponseComplete` using the HTTP status code.
- Stopping a trail or disabling a rule can interrupt this monitoring path. Source delivery is best effort. A delivery alarm cannot detect every missing source record.
