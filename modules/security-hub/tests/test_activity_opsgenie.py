"""Offline tests of the SNS-to-Opsgenie activity adapter."""

import json
import os
import pathlib
import sys
import unittest
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "functions"))
sys.path.insert(0, str(ROOT / "activity"))
import opsgenie


TOPIC = "arn:aws:sns:eu-central-1:111122223333:example-activity-opsgenie"


def event(**changes):
    message = {"text": "Access key created", "action": "CreateAccessKey",
               "severity": "P2", "alias": "a" * 64, **changes}
    return {"Records": [{"Sns": {"TopicArn": TOPIC, "Message": json.dumps(message)}}]}


class ActivityOpsgenieTests(unittest.TestCase):
    def setUp(self):
        environment = patch.dict(os.environ, {"ACTIVITY_TOPIC_ARN": TOPIC, "OPSGENIE_ALERT_PREFIX": "Example",
                                              "OPSGENIE_API_KEY": "example-private-key"})
        environment.start()
        self.addCleanup(environment.stop)
        request = patch.object(opsgenie, "_request", return_value={"requestId": "request-1"})
        self.request = request.start()
        self.addCleanup(request.stop)
        wait = patch.object(opsgenie, "_wait_for_request")
        self.wait = wait.start()
        self.addCleanup(wait.stop)

    def test_priority_and_confirmation_with_stable_alias_on_retry(self):
        for severity, priority in (("P1", "P1"), ("P2", "P2"), ("P3", "P3"), ("INFO", "P5")):
            with self.subTest(severity=severity):
                activity = event(severity=severity)
                opsgenie.lambda_handler(activity, None)
                method, path, alert = self.request.call_args.args
                self.assertEqual((method, path), ("POST", "/v2/alerts"))
                self.assertEqual(alert["priority"], priority)
                self.assertEqual(alert["description"], "Access key created")
                self.assertIn("CreateAccessKey", alert["message"])
                self.assertNotIn("example-private-key", json.dumps(alert))
                self.assertEqual(alert["alias"], "security-activity-" + "a" * 64)
                self.wait.assert_called_with("request-1")
                opsgenie.lambda_handler(activity, None)
                self.assertEqual(self.request.call_args.args[2], alert)

    def test_wrong_topic_and_unexpected_payload_are_not_forwarded(self):
        wrong_topic = event()
        wrong_topic["Records"][0]["Sns"]["TopicArn"] += "-other"
        for invalid in (wrong_topic, event(alias="not-a-hash"), event(severity="P0"),
                        event(action="event\nheader"), event(text=[]),
                        event(requestParameters={"value": "sensitive"})):
            with self.assertRaises(ValueError) as caught:
                opsgenie.lambda_handler(invalid, None)
            self.assertNotIn("sensitive", str(caught.exception))
        self.request.assert_not_called()
        self.wait.assert_not_called()

    def test_rejected_or_unconfirmed_delivery_raises_without_response_text(self):
        self.request.return_value = {}
        with self.assertRaises(RuntimeError):
            opsgenie.lambda_handler(event(), None)
        self.wait.assert_not_called()
        self.request.return_value = {"requestId": "request-2"}
        self.wait.side_effect = RuntimeError("private external response")
        with self.assertRaises(RuntimeError) as caught:
            opsgenie.lambda_handler(event(), None)
        self.assertNotIn("private external response", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
