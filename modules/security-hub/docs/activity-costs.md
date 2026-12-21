# Incremental monthly costs in Frankfurt

The activity monitor costs an estimated **$1.51 to $2.21 per month** in one Region under the scenarios below. Adding runtime monitoring and automatic S3 malware scanning brings that range to **$13.12 to $930.30** when both protections are new. Keeping the new options disabled adds $0.

These are estimates in USD using public AWS prices for `eu-central-1` checked on 18 December 2026. No live account usage was measured. Existing Security Hub CSPM, Config, Inspector, Macie, GuardDuty, CloudTrail, EKS log export, finding delivery and chat infrastructure remain in the baseline. Price only the additional usage attributable to this change. Except for the automatic S3 scan allowance, calculations assume shared free allowances are exhausted and exclude trials, commitments, tax and negotiated discounts. Totals use unrounded values.

## Activity monitoring in one Region

Assume a 30-day month, an existing management event trail and failure topic, the default six activity categories, one Slack webhook and one Teams webhook. Both routes receive all immediate alerts and a daily digest. Assume one qualifying event per router invocation and one immediate alert per 100 events after thresholds and cooldowns. These volumes illustrate cost sensitivity. Distinct privileged actions may notify much more often. A day without eligible activity produces no digest message.

| Monthly usage or incremental cost | Low | Medium | High |
| --- | ---: | ---: | ---: |
| Events reaching the router after EventBridge filtering | 1,000 | 10,000 | 100,000 |
| Immediate alerts per channel | 10 | 100 | 1,000 |
| Daily summaries per channel | 30 | 30 | 30 |
| SNS publishes and downstream Lambda invocations, each | 80 | 260 | 2,060 |
| Total Lambda invocations including 30 digest jobs | 1,110 | 10,290 | 102,090 |
| EventBridge local AWS management events | $0 | $0 | $0 |
| CloudTrail existing management trail | $0 | $0 | $0 |
| Lambda requests and runtime | $0.00156 | $0.01476 | $0.14674 |
| DynamoDB on-demand requests | $0.00501 | $0.04920 | $0.49115 |
| DynamoDB storage allowance in the estimate | $0.00010 | $0.00093 | $0.00919 |
| CloudWatch Logs ingestion and retention | $0.00071 | $0.00656 | $0.06509 |
| 15 standard CloudWatch alarms | $1.50 | $1.50 | $1.50 |
| SNS publish requests | $0.00004 | $0.00013 | $0.00103 |
| **Activity subtotal** | **$1.51** | **$1.57** | **$2.21** |

### How to reproduce the estimate

Let `E` be qualifying events and `P = 2 × (0.01 × E + 30)` be successful SNS publishes. The following assumptions use the [activity router](../activity/handler.py), [EventBridge rules](../activity.tf), [routes](../activity-delivery.tf) and [failure alarms](../activity-health.tf).

- **Alarms.** The [rule catalog](../activity/rules.json) produces eight default EventBridge groups. Authentication has two groups, IAM and permissions have one each, and tampering, network, sensitive data and EKS each have one. Add one scheduled digest rule. Nine rule delivery alarms, one queue depth alarm, three Lambda error alarms and two SNS delivery alarms cost $0.10 each per month at [CloudWatch rates](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonCloudWatch/current/eu-central-1/index.json).
- **Compute and notifications.** Allow 300 ms per call, 256 MiB for the router's `E + 30` invocations and 128 MiB for each of the `P` chat invocations. [Lambda](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AWSLambda/current/eu-central-1/index.json) costs $0.20 per million requests plus $0.0000166667 per GB-second. [Standard SNS](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonSNS/current/eu-central-1/index.json) costs $0.50 per million publishes up to 64 KB each with no separate Lambda notification fee.
- **Database requests.** Each qualifying event reads a receipt and a group with strong consistency. The receipt, group and daily counter use three [transactional writes](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/read-write-operations.html) at two units each. Each publish uses two regular writes for the delivery lease and confirmation. Budget `6E + 2P` write units at $0.7625 per million and `2E + 30` read units at $0.1525 per million. This assumes items up to 1 KB and one strongly consistent query of up to 4 KB per daily summary.
- **Storage and logs.** Allow 1 KB per receipt for seven days and 1 KB per group for two days, conservatively assuming a distinct group per event. Allow 4 KB per day for daily counters and digest state for seven days. [DynamoDB](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonDynamoDB/current/eu-central-1/index.json) standard storage beyond the free allowance costs $0.306 per GB-month. Expiry cleanup can lag. Budget 1 KB of standard logs per invocation at $0.63 per GB ingested and $0.0324 per GB-month retained for seven days. Estimates approximate one million KB per GB and ignore log compression.

### Changes that affect the bill

- Adding Opsgenie creates one topic alarm and one function alarm, **$0.20 per month**. At one second per call and 128 MiB, allow about $4.95 per million routed alerts for SNS, Lambda, logs and two delivery writes. Actual API confirmation time varies. Additional Slack or Teams webhooks add $0.10 each for a Lambda alarm plus invocation and log costs. A caller-supplied SNS topic adds a publish and two delivery writes per message plus the cost of its subscribers. Existing topic subscriptions control final fan-out.
- Turning off digests on every route removes the scheduled rule alarm, the 30 scheduled invocations and queries, the digest messages and two write units per recorded event. Each extra EventBridge group costs $0.10 per month in alarms. The opt-in cross-account role and secret-read rules each add a group. Estimate candidate events before enabling them. Filters inside Lambda reduce writes and messages but still incur invocation costs. Overlapping matches and retries can increase invocations even when a receipt prevents duplicate alerts.
- [CloudTrail](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AWSCloudTrail/current/eu-central-1/index.json) costs $20 per million additional copies of management events and $1 per million selected data events, plus storage and delivery. The module creates no trail. Enabling S3 object reads can add substantial data-event and processing costs. Optional EKS subscriptions use existing audit log groups. New control plane exports incur log charges on all exported bytes, even when very few records match. Batched log deliveries can change the ratio of Lambda invocations to events.
- The model assumes no retries, failed delivery queue traffic, custom KMS costs, additional data transfer, third-party licenses or new base infrastructure. Larger DynamoDB items, competing updates and failed transactions increase request units.

## Three Regions with centralized delivery

The home Region runs the router, one daily digest and the two chat routes. Each additional Region forwards matching events in the same account and adds eight rule alarms and one queue alarm. This gives **33 alarms** across three Regions. Use Frankfurt rates in all three for comparison. Replace them with actual local rates when the Regions are selected.

| Monthly usage or incremental cost | Low | Medium | High |
| --- | ---: | ---: | ---: |
| Events per Region | 1,000 | 10,000 | 100,000 |
| Events processed centrally | 3,000 | 30,000 | 300,000 |
| SNS publishes across both channels | 120 | 660 | 6,060 |
| 33 alarms | $3.30 | $3.30 | $3.30 |
| EventBridge forwarding allowance | $0.002 | $0.020 | $0.200 |
| Central Lambda, DynamoDB, logs and SNS | $0.02167 | $0.21416 | $2.13902 |
| **Three-Region activity subtotal** | **$3.32** | **$3.53** | **$5.64** |

Budget one [cross-Region event](https://aws.amazon.com/eventbridge/faqs/) per remote match at $1 per million 64 KB chunks. [EventBridge](https://aws.amazon.com/eventbridge/pricing/) can also incur inter-Region transfer charges. This assumes one matching group per event. Kubernetes audit subscriptions require local processing and are excluded here. Additional Security Hub evaluations, regional GuardDuty detectors and logging require separate estimates. Finding aggregation alone does not enable these services.

## GuardDuty protection plans

Only add a row when the account starts paying for that use. [New detectors](https://docs.aws.amazon.com/guardduty/latest/ug/guardduty-pricing.html) can enable S3 data analysis, EKS audit, EBS scans, RDS and Lambda automatically. Transferring ownership of an already enabled plan to Terraform does not itself increase usage. Verify the actual regional baseline before budgeting.

| Monthly usage and incremental charges at [Frankfurt rates](https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonGuardDuty/current/eu-central-1/index.json) | Low | Medium | High |
| --- | ---: | ---: | ---: |
| Runtime across EKS, EC2 and ECS Fargate, vCPU-months | 4 | 32 | 256 |
| Runtime at $1.92 per vCPU-month | $7.68 | $61.44 | $491.52 |
| Automatic S3 malware scans, GB and uploads | 10 / 10k | 100 / 100k | 1,000 / 1M |
| S3 malware scanning | $3.93 | $43.26 | $436.56 |
| **Runtime and S3 malware only** | **$11.61** | **$104.70** | **$928.08** |
| RDS login analysis at $1.23 per vCPU-month | 2 × $1.23 = $2.46 | 8 × $1.23 = $9.84 | 64 × $1.23 = $78.72 |
| Lambda network analysis at $1.15 per GB | 1 GB = $1.15 | 10 GB = $11.50 | 100 GB = $115.00 |
| S3 activity at $1.04 per million events | 1M = $1.04 | 10M = $10.40 | 100M = $104.00 |
| EKS audit at $2.25 per million analyzed events | 1M = $2.25 | 10M = $22.50 | 100M = $225.00 |
| EC2 malware at $0.04 per EBS GB scanned | 0 GB = $0 | 100 GB = $4 | 1,000 GB = $40 |
| [Extended Threat Detection](https://docs.aws.amazon.com/guardduty/latest/ug/guardduty-extended-threat-detection.html) | $0 | $0 | $0 |
| **All listed optional plans if newly billable** | **$18.51** | **$162.94** | **$1,490.80** |
| New detector, management events and billable flow/DNS GB | 1M / 10 | 10M / 100 | 100M / 500 |
| **Foundational analysis for a new Region** | **$16.10** | **$161.00** | **$1,035.00** |

Foundational usage covers the whole Region, including events outside the activity rules. It costs $4.60 per million management events plus $1.15 per GB of billable flow and DNS data in the first tier. The same [AWS billing rules](https://aws.amazon.com/guardduty/pricing/) exclude applicable VPC flow analysis on EC2 and EKS instances with active runtime agents. Use remaining billable GB and avoid counting the same workload twice.

Automatic S3 malware scans include the first 1 GB and 1,000 requests per month. Additional scans cost $0.129 per GB and $0.308 per 1,000 requests. Budget separately for S3 requests, encryption and EBS snapshots used during EC2 scans. RDS serverless login analysis costs $0.31 per ACU-month. Additional RDS data activity, where enabled separately or by AWS defaults, adds $3.69 per supported vCPU-month or $0.93 per ACU-month and is outside these totals. Higher volume tiers can reduce unit rates.

### Combined budget examples

| Incremental monthly spend | Low | Medium | High |
| --- | ---: | ---: | ---: |
| One Region, activity plus new runtime and S3 malware | $13.12 | $106.27 | $930.30 |
| One Region, activity plus all listed optional plans on an existing detector | $20.02 | $164.51 | $1,493.02 |
| One Region, activity plus a new detector and all listed plans | $36.12 | $325.51 | $2,528.02 |
| Three Regions, centralized activity, existing foundational coverage at home, two new detectors and all listed optional plans new in all three Regions | $91.06 | $814.36 | $6,548.05 |

Each row describes an alternative baseline. The last row assumes identical GuardDuty usage in each Region and excludes any new Security Hub, Config or logging deployment.
