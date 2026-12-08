"""Verify actual CloudWatch resource actions in terraform test -verbose -json output."""
import json
import sys

PREFIX = "arn:aws:sns:eu-central-1:123456789012:"
DEFAULT = [PREFIX + "cloudwatch-alerts"]
SUPPORT = PREFIX + "example-support"
INCIDENT = PREFIX + "example-incidents"
RECOVERY = PREFIX + "example-recovery"
TELEMETRY = PREFIX + "example-telemetry"
RUNS = {
    "legacy_defaults", "null_fields", "independent_overrides", "partial_override",
    "empty_lists", "disabled_actions", "per_alert_missing_override", "null_object",
    "custom_fallback", "per_alert_missing_disabled",
}
seen = set()
summary = None
checks = 0
for line in sys.stdin:
    event = json.loads(line)
    if event.get("type") == "diagnostic":
        diagnostic = event["diagnostic"]
        if diagnostic["severity"] == "error":
            sys.exit(diagnostic["summary"] + ": " + diagnostic["detail"])
    if event.get("type") == "test_summary":
        summary = event["test_summary"]
    if event.get("type") != "test_plan":
        continue
    run = event["@testrun"]
    if run not in RUNS or run in seen:
        sys.exit("Unexpected or duplicate plan: " + run)
    seen.add(run)
    alarms = [r for r in event["test_plan"]["resource_changes"]
              if r["type"] == "aws_cloudwatch_metric_alarm"]
    if len(alarms) != 6:
        sys.exit(f"{run}: expected six alarms, found {len(alarms)}")
    for resource in alarms:
        values = resource["change"]["after"]
        name = values["alarm_name"]
        health = name.startswith("example.com:")
        standard_or_expression = name in {"example-standard", "example-expression"}
        supports_ok = health or standard_or_expression
        alarm = DEFAULT
        ok = DEFAULT if supports_ok else []
        missing = DEFAULT
        if run == "independent_overrides":
            alarm = [SUPPORT, INCIDENT]
            ok = [RECOVERY] if supports_ok else []
            missing = [TELEMETRY]
        elif run == "partial_override":
            alarm = [INCIDENT]
        elif run == "empty_lists":
            alarm, ok, missing = [], [], []
        elif run == "disabled_actions":
            # Preserve existing flag semantics for anomaly, log and health alarms.
            alarm = [] if standard_or_expression else [INCIDENT]
            ok = [INCIDENT] if health else []
            missing = [TELEMETRY] if health else []
        elif run == "per_alert_missing_override":
            missing = [] if name == "example-expression" else [TELEMETRY]
        elif run == "per_alert_missing_disabled":
            missing = DEFAULT if health or name == "example-expression" else []
        elif run == "custom_fallback":
            alarm = [PREFIX + "example-custom-support"]
            ok = alarm if supports_ok else []
            missing = alarm
        for attribute, expected in [("alarm_actions", alarm), ("ok_actions", ok),
                                    ("insufficient_data_actions", missing)]:
            actual = values.get(attribute) or []
            if set(actual) != set(expected):
                sys.exit(f"{run}/{name}/{attribute}: expected {expected}, got {actual}")
            checks += 1
if seen != RUNS or not summary or summary.get("status") != "pass" or summary.get("passed") != len(RUNS):
    sys.exit(f"Incomplete or failed test stream: plans={sorted(seen)}, summary={summary}")
print(f"Verified {checks} action arrays across {len(seen)} mocked plans.")
