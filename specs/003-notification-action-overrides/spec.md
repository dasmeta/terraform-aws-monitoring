# Feature Specification: Alarm notification action overrides

**Feature Branch**: `003-notification-action-overrides`
**Created**: 2026-12-08
**Status**: Ready for implementation
**Input**: Extend the shared DasMeta modules before downstream adoption.

## User Scenarios & Testing

### User Story 1 - Route selected notifications (Priority: P1)

An operator can express different notification needs without replacing the shared module or disrupting existing consumers.

**Why this priority**: Prevent lost notifications and unintended incident closure.

**Independent Test**: Mocked native Terraform plans verify the resulting routing configuration without contacting AWS.

**Acceptance Scenarios**:

1. **Given** no action overrides, **when** upgraded, **then** existing destinations and enable flags keep their behavior.
2. **Given** separate destinations for failure, recovery and missing telemetry, **when** configured, **then** each transition uses only its selected destinations.
3. **Given** an explicit empty list, **when** configured, **then** that transition has no destinations.

### Edge Cases

Omitted fields, explicit null values, empty collections and disabled notifications must retain distinct documented behavior. No production endpoint or credentials are required for tests.

## Requirements

### Functional Requirements

- **FR-001**: Expose optional per-state destination lists as one grouped input; omitted or null fields use the existing SNS topic. Explicit empty lists disable that state's destinations. Preserve every existing enable condition, resource address and other alarm setting. Do not add per-alert routing or change unrelated flag behavior.
- **FR-002**: Provide an independent runnable example and directly discoverable native tests.
- **FR-003**: Document upgrade behavior, compatibility bounds and validation commands.

### Key Entities

- Notification destination: an SNS topic ARN selected by alarm transition.
- Subscription filter: optional JSON object plus message-body or message-attribute scope.

## Success Criteria

### Measurable Outcomes

- **SC-001**: All legacy, explicit, null and empty routing acceptance cases pass.
- **SC-002**: Validation and tests run without AWS credentials or live writes.
- **SC-003**: A reviewer can determine default and upgrade behavior from the example and documentation.

## Assumptions

Existing resources are retained in place. Scope excludes provider-wide modernization, secret provisioning, live adoption and release automation redesign. Shared module releases precede downstream version pins.
