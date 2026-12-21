# Security Hub activity work

## Investigation and review

- [x] Compare the official release and upstream branch. Preserve pre-existing edits in the original checkout.
- [x] Inspect Security Hub, GuardDuty, alarm actions, existing tests and the declared logging prerequisites.
- [x] Check the AWS provider 5 and 6 schemas and Frankfurt prices. Record traffic assumptions separately from observations.
- [x] Confirm the supported provider range for the new capabilities.

## Implementation and verification

- [x] Add an opt-in grouped input in `modules/security-hub` with validation and negative tests. Verify the disabled configuration has no new resources or deployment package changes.
- [x] Match IAM, sign-in, tampering, network, data and EKS management events. Separate attempts from successful changes. Add positive and negative synthetic fixtures.
- [x] Add expiry, deduplication, failure thresholds, cooldowns, scoped exceptions and replay-safe destination handling.
- [x] Supply safe activity messages to selected existing destinations, daily counts and independent delivery health monitoring.
- [x] Add explicit Kubernetes audit sources and test compressed batches, denied calls, unrelated workloads and repeated records.
- [x] Test isolated regional collection and centralized delivery. Document global events and existing trail prerequisites.
- [x] Manage protection features from the Security Hub wrapper while keeping the existing detector address and verifying legacy settings in mock plans.
- [x] Verify existing and new routing independently. Cover mixed GuardDuty severity settings, existing finding-type policies and per-channel retries.
- [x] Update examples, README, coverage matrix, diagram, cost assumptions and migration guidance for implemented behavior.
- [x] Run formatting, validation, offline Python tests, mocked Terraform tests and a final diff review. Record any unverified integration behavior.

## Verification boundaries

The tests use synthetic events, mocked AWS providers and an in-memory DynamoDB implementation. They cannot establish the customer’s trail coverage, service availability, prices at deployment, plan against existing remote state, detector migration behavior in AWS, delivery to a real subscriber or a successful cross-Region rollout. Validate those in a separately approved rollout. The protection switch should be reviewed against each existing regional detector before enabling new plans.

## Updated module standard

- [x] Resolve grouped GuardDuty settings and legacy aliases without changing the detector address or defaults.
- [x] Group activity settings, document the fields and validate the shared catalog on older Terraform.
- [x] Exercise omitted, mixed, nested and invalid inputs in independent test fixtures.
- [x] Prepare current examples, linked usage and release notes, then check formatting, validation and tests.
- [x] Reproduce and correct retry authorization, distinct grant targets and out-of-order failure counting in the new activity path.

## Local evidence

- Mock plans for the standalone detector matched v3.2.0 for defaults and for explicit flags, publishing frequency and a finding filter. The second candidate also supplied conflicting grouped settings. Both resource changes and output changes matched.
- Security Hub and GuardDuty validation passed on Terraform 1.3.10 and 1.8.5. The new examples validated with Terraform 1.9.8. Under AWS provider 6.75, the three suites passed 50 Security Hub, 10 GuardDuty and 3 alarm actions tests. The same counts passed using provider 5.99 for the wrapper and alarm actions and 5.0 for the standalone detector.
- Synthetic tests reproduced delivery to a reassigned route, merged grants and a missed out-of-order login burst before the fixes. All 221 Python tests passed offline after correction. The 24 activity plans also passed again on both provider lines.
- Formatting, generated tables and pre-commit checks passed locally. TFLint reported an existing unused Region lookup in the standalone module. AWS 6 reports deprecations in the compatibility paths. None of these checks exercised remote state or real notification destinations.
