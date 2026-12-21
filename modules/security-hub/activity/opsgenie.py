"""Deliver sanitized account activity to Opsgenie independently of ASFF findings."""

import json
import os
import re

from opsgenie_notifier import _request, _wait_for_request


PRIORITIES = {"P1": "P1", "P2": "P2", "P3": "P3", "INFO": "P5"}


def _alert(message):
    # The router renders safe text. Never forward arbitrary SNS or CloudTrail fields.
    if (not isinstance(message, dict) or set(message) != {"action", "text", "alias", "severity"}
            or not all(isinstance(value, str) for value in message.values())
            or not re.fullmatch(r"[0-9a-f]{64}", message["alias"])
            or not re.fullmatch(r"[A-Za-z0-9_.:-]{1,128}", message["action"])
            or message["severity"] not in PRIORITIES
            or not message["text"].strip() or len(message["text"]) > 15000):
        raise ValueError("Invalid security activity notification")
    prefix = os.environ.get("OPSGENIE_ALERT_PREFIX", "Security Hub")
    severity = message["severity"]
    return {
        "message": f"{prefix} | AWS activity | {severity} | {message['action']}"[:130],
        "description": message["text"],
        "alias": "security-activity-" + message["alias"],
        "source": "AWS security activity",
        "priority": PRIORITIES[severity],
    }


def lambda_handler(event, context):
    for record in event["Records"]:
        sns = record["Sns"]
        if sns.get("TopicArn") != os.environ["ACTIVITY_TOPIC_ARN"]:
            raise ValueError("Unexpected security activity topic")
        alert = _alert(json.loads(sns["Message"]))
        try:
            result = _request("POST", "/v2/alerts", alert)
            request_id = result.get("requestId")
            if not request_id:
                raise RuntimeError("No Opsgenie request ID")
            _wait_for_request(request_id)
        except Exception:
            # Preserve Lambda retry and DLQ behavior without logging external response text.
            raise RuntimeError("Opsgenie activity delivery was not confirmed") from None
