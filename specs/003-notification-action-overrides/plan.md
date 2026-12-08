# Implementation Plan: Alarm notification action overrides

**Branch**: `003-notification-action-overrides` | **Date**: 2026-12-08 | **Spec**: [spec.md](spec.md)

## Summary

Add one optional `notification_actions` object with `alarm`, `ok` and `insufficient_data` ARN lists. Preserve the SNS-name fallback and all existing enable conditions. Do not relocate resources or broaden unrelated interfaces.

## Technical Context

Existing module: `modules/alerts`, Terraform >= 1.3, AWS >= 4.59, upstream `terraform-aws-modules/cloudwatch/aws` 5.7.2 metric-alarm wrapper. Action locals currently derive one topic ARN; missing telemetry reuses the alarm local. Existing tests are legacy usage configurations; native tests will be additive. Native mocking needs Terraform >= 1.7; CI already uses 1.9.8. This test-only requirement does not change the consumer Terraform floor.

## Constitution Check

Apply the installed constitution repository's `terraform-module-developer` standards; no new cross-repository governance is introduced. Preserve established versions.tf and inline locals layout. Every new grouped field receives an inline comment. Existing wrapper stays in place; a new upstream-module search or scratch template is not applicable to this extension. Modern capability: supported action lists already exist in the minimum provider and pinned upstream. No breaking/default change or broad pass-through is proposed. Gate passes before implementation and after design.

CloudBrowser module lookup by repository URL returned no matching records on 2026-12-08. Catalog ownership and version facts remain a gap; do not create records or claim a released version from a plan.

## Design and file changes

- `variables.tf`: optional grouped action lists, default `{}`, nullable false; nullable fields fall back independently.
- `main.tf`: retain a shared default topic ARN list; resolve each action list with explicit null checks, preserving `[]`; wire all existing insufficient-data branches to its independent local.
- `tests/notification-actions.tftest.hcl`: mocked plans for legacy, null, empty, independent overrides, and enable-flag precedence.
- `tests/assert-notification-plans.py`: inspect actual planned CloudWatch resource action arrays from native test JSON, so tests cover resource wiring rather than only locals.
- `examples/notification-actions/{0-setup,1-example}.tf`: independent generic example.
- `README.md` and tests README: contract, commands and generated inputs; regenerate module input documentation.
- Existing CI validation workflow: run the bounded native suite and plan verifier for alerts only. No new workflow or release publisher.

No outputs, existing resource addresses, upstream versions, enable semantics, provider floors or release configuration change. Existing legacy test layout is recorded, not migrated. Native tests provide focused coverage rather than a repository-wide compliance claim.

## Validation and rollback

Run fmt, init/validate, mocked native tests, actual plan assertions and example validation using Terraform 1.9.8 with AWS 5.x. The declared AWS floor 4.59 cannot initialize because the existing upstream requires >= 5.81; test at that effective floor and record this pre-existing mismatch without silently changing the provider contract. Review the complete public diff and metadata for secrets and customer data before push. Revert source and consumer pins to roll back; no live changes are part of this PR. A module release is a prerequisite for downstream adoption.

## Speckit evidence

Specify -> clarify (no unresolved requirement) -> setup-plan.sh -> research/contracts/quickstart -> tasks -> prerequisite gate -> implement. Bootstrap scripts/templates are local tooling, excluded from commits. `spec.md`, `plan.md`, `tasks.md` travel with this change.
