"""Offline DynamoDB integration tests for the activity Lambda. SNS is a local fake."""

import base64
import gzip
import importlib.util
import json
import os
import pathlib
import sys
import unittest
from datetime import datetime, timezone
from types import SimpleNamespace
from unittest.mock import patch


HAS_MOTO = importlib.util.find_spec("moto") is not None
if HAS_MOTO:
    import boto3
    from moto import mock_aws

    activity = pathlib.Path(__file__).resolve().parents[1] / "activity"
    spec = importlib.util.spec_from_file_location("activity_handler", activity / "handler.py")
    handler = importlib.util.module_from_spec(spec)
    with patch.object(sys, "path", [str(activity), *sys.path]):
        spec.loader.exec_module(handler)


NOW = int(datetime(2026, 1, 1, 12, tzinfo=timezone.utc).timestamp())
ACCOUNT = "111111111111"
REGION = "eu-central-1"
ROLE = f"arn:aws:iam::{ACCOUNT}:role/example"
LOG_GROUP = "/aws/eks/example/cluster"


def stamp(offset=0):
    return datetime.fromtimestamp(NOW + offset, timezone.utc).isoformat()


def api(identifier, name="CreateUser", service="iam", offset=0, role=ROLE, **fields):
    return {
        "account": ACCOUNT, "region": REGION, "source": "aws." + service,
        "detail-type": "AWS API Call via CloudTrail", "id": "envelope-" + identifier,
        "detail": {
            "eventSource": service + ".amazonaws.com", "eventName": name,
            "eventTime": stamp(offset), "eventID": identifier,
            "userIdentity": {"type": "AssumedRole", "sessionContext": {"sessionIssuer": {"arn": role}}},
            **fields,
        },
    }


def login(identifier, offset):
    return {
        **api(identifier, "ConsoleLogin", "signin", offset, responseElements={"ConsoleLogin": "Failure"}),
        "detail-type": "AWS Console Signin via CloudTrail",
    }


def route(levels=("P1", "P2", "P3"), categories=(), digest=False):
    return {"severities": list(levels), "categories": list(categories), "digest": digest}


def compressed(value):
    return base64.b64encode(gzip.compress(json.dumps(value).encode())).decode()


class FakeSNS:
    def __init__(self):
        self.delivered = []
        self.subjects = []
        self.reject = None

    def publish(self, *, TopicArn, Message, Subject):
        destination = TopicArn.rsplit(":", 1)[-1]
        if destination == self.reject:
            raise RuntimeError("private provider response")
        self.subjects.append(Subject)
        self.delivered.append((destination, Message))


@unittest.skipUnless(HAS_MOTO, "Install moto[dynamodb]>=5 and boto3 to run offline activity integration tests")
class ActivityHandlerTests(unittest.TestCase):
    table = "test-activity"

    def setUp(self):
        for guard in (
            patch.dict(os.environ, {"AWS_EC2_METADATA_DISABLED": "true", "AWS_CONFIG_FILE": os.devnull,
                                    "AWS_SHARED_CREDENTIALS_FILE": os.devnull}, clear=True),
            patch("socket.socket.connect", side_effect=AssertionError("No network access in activity tests")),
            mock_aws(config={"core": {"service_whitelist": ["dynamodb"]}}),
        ):
            guard.start()
            self.addCleanup(guard.stop)
        self.db = boto3.client("dynamodb", region_name=REGION)
        self.db.create_table(
            TableName=self.table, BillingMode="PAY_PER_REQUEST",
            KeySchema=[{"AttributeName": "pk", "KeyType": "HASH"}, {"AttributeName": "sk", "KeyType": "RANGE"}],
            AttributeDefinitions=[{"AttributeName": key, "AttributeType": "S"} for key in ("pk", "sk")],
        )
        self.sns = FakeSNS()
        self.config = {
            "account": ACCOUNT, "region": REGION, "regions": [REGION], "name": "test-router",
            "failed_login_threshold": 3, "access_denied_threshold": 2,
            "evaluation_window_minutes": 5, "cooldown_minutes": 15,
            "routes": {"existing": route()}, "exceptions": [], "eks_audit_log_groups": [LOG_GROUP],
            "topics": {k: f"arn:aws:sns:{REGION}:{ACCOUNT}:{k}" for k in ("existing", "slack", "teams", "opsgenie")},
        }
        self.monitor = handler.Monitor(self.config, self.table, self.db, self.sns)

    def rows(self):
        return self.db.scan(TableName=self.table)["Items"]

    def test_lambda_entrypoint_only_injected_clients(self):
        context = SimpleNamespace(invoked_function_arn=f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:test-router")
        clients = {"dynamodb": self.db, "sns": self.sns}
        config = {**self.config, "access_denied_threshold": 1}
        router_role = f"arn:aws:iam::{ACCOUNT}:role/test-router"
        with patch.dict(os.environ, {"ACTIVITY_CONFIG": compressed(config), "ACTIVITY_TABLE": self.table}), \
                patch.object(handler.boto3, "client", side_effect=clients.__getitem__):
            handler.lambda_handler(api("self", "Publish", "sns", role=router_role, errorCode="AccessDenied"), context)
            handler.lambda_handler(api("accepted"), context)
        self.assertEqual(len(self.sns.delivered), 1)
        self.assertIn("iam_user", self.sns.delivered[0][1])

    def test_window_boundary_duplicate_and_burst(self):
        for identifier, offset in (("old", 0), ("second", 300), ("third", 301)):
            self.monitor.handle(login(identifier, offset), NOW + offset)
        self.monitor.handle({**login("second", 300), "id": "duplicate-envelope"}, NOW + 302)
        self.assertEqual(self.sns.delivered, [])
        # Out-of-order arrival within the active window still counts.
        self.monitor.handle(login("fourth", 299), NOW + 303)
        self.assertEqual(len(self.sns.delivered), 1)
        self.assertIn("occurrences 3", self.sns.delivered[0][1])
        for seconds in (304, 305, 306):
            self.monitor.handle(login(str(seconds), seconds), NOW + seconds)
        self.assertEqual(len(self.sns.delivered), 1)
        for seconds in (1203, 1204, 1205):
            self.monitor.handle(login(str(seconds), seconds), NOW + seconds)
        self.assertEqual(len(self.sns.delivered), 2)

    def test_late_login_can_complete_an_earlier_window(self):
        self.config["failed_login_threshold"] = 5
        for received, occurred in enumerate((0, 1, 3, 5, 301, 299)):
            self.monitor.handle(login(str(occurred), occurred), NOW + 302 + received)
        self.assertEqual(len(self.sns.delivered), 1)
        self.assertIn("occurrences 5", self.sns.delivered[0][1])

    def test_late_login_still_respects_window_boundaries(self):
        for received, occurred in enumerate((0, 300, 301, 1)):
            self.monitor.handle(login(str(occurred), occurred), NOW + 302 + received)
        self.assertFalse(self.sns.delivered)

    def test_grant_cooldowns_include_each_recipient(self):
        for index, target in enumerate(("first", "second", "first")):
            calls = [
                ("iam", "AttachGroupPolicy", {"groupName": target, "policyArn": "arn:aws:iam::aws:policy/AdministratorAccess"}),
                ("eks", "AssociateAccessPolicy", {"clusterName": "example", "principalArn": ROLE + target,
                                                 "policyArn": "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"}),
                ("sso", "CreateAccountAssignment", {"permissionSetArn": "set", "principalId": target, "targetId": ACCOUNT}),
                ("sso", "CreateAccountAssignment", {"permissionSetArn": "another-set", "principalId": "principal",
                                                   "targetId": ACCOUNT if target == "first" else "222222222222"}),
            ]
            for case, (service, action, params) in enumerate(calls):
                self.monitor.handle(api(f"grant-{case}-{index}", action, service, requestParameters=params), NOW + index)
        self.assertEqual(len(self.sns.delivered), 8)
        self.assertEqual(sum("P1 |" in msg for _, msg in self.sns.delivered), 4)
        for target in ("first", "second", "222222222222"):
            self.assertNotIn(target, json.dumps([self.rows(), self.sns.delivered]))

    def test_denials_aggregate_per_actor_across_services(self):
        for identifier, name, service, role in (
            ("a", "GetObject", "s3", ROLE), ("b", "GetObject", "s3", ROLE + "2"),
            ("c", "GetSecretValue", "secretsmanager", ROLE),
        ):
            self.monitor.handle(api(identifier, name, service, role=role, errorCode="AccessDenied"), NOW)
        self.assertEqual(len(self.sns.delivered), 1)
        self.assertIn("access_denied", self.sns.delivered[0][1])
        self.assertIn("occurrences 2", self.sns.delivered[0][1])

    def test_exact_exception_and_self_denials(self):
        self.config.update(exceptions=[{"rule": "iam_user", "principal": ROLE}], router_role=ROLE,
                           access_denied_threshold=1)
        self.monitor.handle(api("a"), NOW)
        self.monitor.handle(api("b", "Publish", "sns", errorCode="AccessDenied"), NOW)
        self.assertEqual(self.rows(), [])
        self.monitor.handle(api("c", "CreateAccessKey"), NOW)
        self.monitor.handle(api("d", role=ROLE + "2"), NOW)
        self.monitor.handle(api("e", "Publish", "sns", role=ROLE + "2", errorCode="AccessDenied"), NOW)
        self.assertEqual(len(self.sns.delivered), 3)

    def test_routing_redaction_and_cooldown(self):
        self.config["routes"] = {
            "slack": route(["P2"], ["iam"]), "teams": route(["P2"], ["network"]),
            "opsgenie": route(["P1"]), "existing": route(["P2"]),
        }
        fields = {"requestParameters": {"userName": "private-name", "password": "private-value"},
                  "responseElements": {"accessKey": {"secretAccessKey": "private-response"}}}
        for offset in (0, 899, 900):
            self.monitor.handle(api(str(offset), offset=offset, **fields), NOW + offset)
        self.assertEqual([name for name, _ in self.sns.delivered], ["slack", "existing"] * 2)
        self.assertEqual(self.sns.subjects, ["AWS security activity"] * 4)
        self.assertIn("iam_user", json.loads(self.sns.delivered[0][1])["text"])
        self.monitor.handle(api("stop", "StopLogging", "cloudtrail"), NOW + 901)
        name, raw = self.sns.delivered[-1]
        self.assertEqual(name, "opsgenie")
        self.assertEqual(json.loads(raw)["severity"], "P1")
        for value in ("private-", ROLE):
            self.assertNotIn(value, json.dumps([self.sns.delivered, self.rows()]))

    def test_partial_failure_retries_only_unfinished_destination(self):
        self.config["routes"] = {"slack": route(), "teams": route()}
        self.sns.reject = "slack"
        with self.assertRaises(RuntimeError) as failure:
            self.monitor.handle(api("retry"), NOW)
        self.assertNotIn("private provider response", str(failure.exception))
        self.assertEqual([key for key, _ in self.sns.delivered], ["teams"])
        self.sns.reject = None
        self.monitor.handle(api("retry"), NOW + 1)
        self.monitor.handle(api("retry"), NOW + 2)
        self.assertEqual([key for key, _ in self.sns.delivered], ["teams", "slack"])

    def test_pending_delivery_cannot_follow_a_reassigned_topic(self):
        self.config["routes"] = {"existing": route(), "slack": route()}
        self.sns.reject = "existing"
        event = api("reassign", "CreateAccessKey")
        with self.assertRaises(RuntimeError):
            self.monitor.handle(event, NOW)
        self.sns.reject = None
        original = self.config["topics"]["existing"]
        self.config["topics"]["existing"] = original + "-other"
        with self.assertRaises(RuntimeError):
            self.monitor.handle(event, NOW + 180)
        self.assertEqual([name for name, _ in self.sns.delivered], ["slack"])
        self.config["topics"]["existing"] = original
        self.monitor.handle(event, NOW + 360)
        self.assertEqual([name for name, _ in self.sns.delivered], ["slack", "existing"])
        self.assertNotIn(original, json.dumps(self.rows()))

    def test_pending_delivery_rechecks_original_category_and_priority(self):
        self.sns.reject = "existing"
        event = api("narrowed", "CreateAccessKey")
        with self.assertRaises(RuntimeError):
            self.monitor.handle(event, NOW)
        self.sns.reject = None
        for narrowed in (route(["P2"], ["network"]), route(["P3"], ["iam"])):
            self.config["routes"]["existing"] = narrowed
            with self.assertRaises(RuntimeError):
                self.monitor.handle(event, NOW + 180)
        self.assertEqual(self.sns.delivered, [])

    def test_only_uuid_event_reference_allowed_in_body(self):
        unique = "00000000-aaaa-4000-bbbb-123456789abc"
        self.monitor.handle(api(unique), NOW)
        self.monitor.handle(api("private-event-id", "CreateAccessKey"), NOW)
        self.assertIn(unique, self.sns.delivered[0][1])
        self.assertNotIn("private-event-id", self.sns.delivered[1][1])

    def test_digest_counts_unique_events_including_cooldown(self):
        self.config["routes"] = {
            "existing": route([], ["iam"], digest=True), "teams": route([], ["tampering"], digest=True),
            "slack": {**route([], digest=True), "digest_severities": ["P2"]},
        }
        for identifier in ("a", "a", "b"):
            self.monitor.handle(api(identifier), NOW)
        self.monitor.handle(api("stop", "StopLogging", "cloudtrail"), NOW)
        self.assertFalse(self.sns.delivered)
        schedule = {"source": "aws.events", "detail-type": "Scheduled Event", "account": ACCOUNT,
                    "region": REGION, "time": stamp(86400)}
        self.sns.reject = "existing"
        with self.assertRaises(RuntimeError):
            self.monitor.handle(schedule, NOW + 86400)
        self.assertEqual([key for key, _ in self.sns.delivered], ["teams", "slack"])
        self.sns.reject = None
        self.monitor.handle(schedule, NOW + 86405)
        self.monitor.handle(schedule, NOW + 86410)
        self.assertEqual(len(self.sns.delivered), 3)
        topics = dict(self.sns.delivered)
        self.assertEqual(self.sns.subjects, ["AWS security activity"] * 3)
        self.assertNotIn("trail_tampering", topics["slack"])
        self.assertIn("iam_user success x2", topics["slack"])
        self.assertIn("2026-01-01 UTC", topics["existing"])
        self.assertIn("iam_user success x2", topics["existing"])
        self.assertNotIn("trail_tampering", topics["existing"])
        self.assertIn("trail_tampering success x1", topics["teams"])

    def test_forwarded_and_local_events_have_separate_receipts_and_cooldowns(self):
        self.config["regions"].append("us-east-1")
        local = api("regional")
        remote = {**local, "region": "us-east-1"}
        for event in (local, remote, {**remote, "id": "forward-retry"}, {**remote, "region": "us-west-2"}):
            self.monitor.handle(event, NOW)
        self.assertEqual(len(self.sns.delivered), 2)
        self.assertIn(REGION, self.sns.delivered[0][1])
        self.assertIn("us-east-1", self.sns.delivered[1][1])

    def test_eks_audit_batch_and_origin_guards(self):
        audit = {"auditID": "change", "stage": "ResponseComplete", "stageTimestamp": stamp(), "verb": "patch",
                 "objectRef": {"name": "aws-auth", "namespace": "kube-system", "resource": "configmaps"},
                 "requestObject": {"data": "private-content"}, "responseStatus": {"code": 200}}
        batch = {"messageType": "DATA_MESSAGE", "owner": ACCOUNT, "logGroup": LOG_GROUP,
                 "logStream": "kube-apiserver-audit-123",
                 "logEvents": [{"message": json.dumps(record)} for record in (
                     {**audit, "auditID": "ignored", "verb": "get"}, audit, audit)]}
        for override in ({"owner": "222222222222"}, {"logGroup": "another"}, {"messageType": "CONTROL_MESSAGE"},
                         {"logStream": "kube-controller-manager"}):
            self.monitor.handle({"awslogs": {"data": compressed({**batch, **override})}}, NOW)
        for override in ({"account": "222222222222"}, {"region": "us-west-1"}, {"source": "example.custom"}):
            self.monitor.handle({**api("invalid"), **override}, NOW)
        self.assertEqual(self.rows(), [])
        self.monitor.handle({"awslogs": {"data": compressed(batch)}}, NOW)
        self.assertEqual(len(self.sns.delivered), 1)
        self.assertIn("aws_auth", self.sns.delivered[0][1])
        self.assertNotIn("private-content", json.dumps([self.sns.delivered, self.rows()]))

    def test_audit_retries_only_pending_entries_after_processing_the_whole_batch(self):
        self.config["routes"] = {"slack": route(["P2"]), "teams": route(["P3"])}
        records = [
            {"auditID": "first", "objectRef": {"name": "aws-auth", "namespace": "kube-system",
                                               "resource": "configmaps"}},
            {"auditID": "second", "objectRef": {"name": "test", "resource": "clusterrolebindings",
                                                "apiGroup": "rbac.authorization.k8s.io"}},
        ]
        common = {"stage": "ResponseComplete", "stageTimestamp": stamp(),
                  "verb": "patch", "responseStatus": {"code": 200}}
        event = {"awslogs": {"data": compressed({
            "messageType": "DATA_MESSAGE", "owner": ACCOUNT, "logGroup": LOG_GROUP,
            "logStream": "kube-apiserver-audit-123",
            "logEvents": [{"message": json.dumps({**common, **record})} for record in records],
        })}}
        self.sns.reject = "slack"
        for attempt in range(2):
            with self.assertRaises(RuntimeError) as failure:
                self.monitor.handle(event, NOW + attempt)
            self.assertNotIn("private provider response", str(failure.exception))
            self.assertEqual([name for name, _ in self.sns.delivered], ["teams"])
        self.sns.reject = None
        self.monitor.handle(event, NOW + 2)
        self.monitor.handle(event, NOW + 3)
        self.assertEqual([name for name, _ in self.sns.delivered], ["teams", "slack"])
