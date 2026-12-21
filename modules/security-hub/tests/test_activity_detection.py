"""Exercise the same pattern catalog Terraform ships, without AWS or credentials."""

import json
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / "activity"))
from detection import RULES, detect


TIME = "2026-01-01T00:00:00Z"


def event(service, name, params=None, **fields):
    return {
        "source": "aws." + service,
        "detail-type": "AWS Console Signin via CloudTrail" if service == "signin" else "AWS API Call via CloudTrail",
        "detail": {"eventID": "sample", "eventName": name, "eventSource": service + ".amazonaws.com",
                   "eventTime": TIME, "requestParameters": params or {},
                   "userIdentity": {"type": "IAMUser", "accountId": "111111111111"}, **fields},
    }


def enabled(rule, **settings):
    return {"rules": {rule: {"enabled": True, **settings}}}


class ActivityDetectionTests(unittest.TestCase):
    def test_catalog(self):
        for name, spec in RULES.items():
            with self.subTest(name=name):
                if spec["pattern"] is None:
                    self.assertIn(name, ("aws_auth", "kubernetes_rbac"))
                    continue
                self.assertLess(len(json.dumps(spec["pattern"])), 2048)
                self.assertTrue(spec["pattern"]["source"])
                self.assertIn(spec["severity"], ("P1", "P2", "P3", "INFO"))

    def test_access_key(self):
        create = event("iam", "CreateAccessKey", responseElements={"accessKey": {"secretAccessKey": "leak"}})
        result = detect(create, enabled("access_key", severity="INFO"))
        self.assertEqual(result["severity"], "INFO")
        self.assertNotIn("leak", json.dumps(result))
        self.assertIsNone(detect(create, {"categories": ["network"]}))
        self.assertIsNone(detect(create, enabled("access_key", enabled=False)))
        for status in ("Active", "Inactive", "Expired", None):
            self.assertEqual(bool(detect(event("iam", "UpdateAccessKey", {"status": status}), {})), status == "Active")
        self.assertIsNone(detect({**create, "source": "custom"}, {}))

    def test_admin_and_root_precedence(self):
        policy = "arn:aws:iam::aws:policy/AdministratorAccess"
        attach = event("iam", "AttachRolePolicy", {"policyArn": policy})
        self.assertEqual(detect(attach, {})["rule"], "administrator_access")
        attach["detail"]["requestParameters"]["policyArn"] = policy + "Other"
        self.assertEqual(detect(attach, {})["rule"], "iam_policy")
        attach["detail"]["userIdentity"]["type"] = "Root"
        self.assertEqual(detect(attach, {})["rule"], "root_activity")
        sso = event("sso", "AttachManagedPolicyToPermissionSet", {"managedPolicyArn": policy})
        self.assertEqual(detect(sso, {})["rule"], "administrator_access")

    def test_exception_on_one_rule_preserves_other_matches(self):
        role = "arn:aws:iam::111111111111:role/example"
        grant = event("iam", "AttachRolePolicy", {"policyArn": "arn:aws:iam::aws:policy/AdministratorAccess"},
                      userIdentity={"type": "AssumedRole", "sessionContext": {"sessionIssuer": {"arn": role}}})
        config = {"exceptions": [{"rule": "administrator_access", "principal": role}]}
        self.assertEqual(detect(grant, config)["rule"], "iam_policy")
        config["exceptions"].append({"rule": "iam_policy", "principal": role})
        self.assertIsNone(detect(grant, config))
        grant["detail"]["userIdentity"]["sessionContext"]["sessionIssuer"]["arn"] = role + "-other"
        self.assertEqual(detect(grant, config)["rule"], "administrator_access")

    def test_highest_configured_severity_wins_and_priority_breaks_ties(self):
        grant = event("iam", "AttachRolePolicy", {"policyArn": "arn:aws:iam::aws:policy/AdministratorAccess"},
                      userIdentity={"type": "Root", "arn": "arn:aws:iam::111111111111:root"})
        self.assertEqual(detect(grant, {})["rule"], "administrator_access")
        config = enabled("administrator_access", severity="INFO")
        self.assertEqual(detect(grant, config)["rule"], "root_activity")
        config["rules"]["root_activity"] = {"severity": "P3"}
        self.assertEqual(detect(grant, config)["rule"], "iam_policy")
        config["rules"]["administrator_access"] = {"severity": "P2"}
        self.assertEqual(detect(grant, config)["rule"], "administrator_access")

    def test_missing_login_result_is_not_success(self):
        root = event("signin", "ConsoleLogin", userIdentity={"type": "Root"})
        self.assertEqual(detect(root, {})["outcome"], "unknown")

    def test_failures(self):
        failed = event("iam", "CreateUser", errorCode="NoSuchEntity")
        self.assertIsNone(detect(failed, {}))
        self.assertEqual(detect(failed, enabled("iam_user", include_failures=True))["outcome"], "failure")
        self.assertIsNone(detect(event("iam", "CreateUser", responseElements={"errorMessage": "failed"}), {}))
        for code in ("AccessDenied", "AccessDeniedException", "Client.UnauthorizedOperation"):
            denied = event("ec2", "UntrustedAction", errorCode=code)
            result = detect(denied, {})
            self.assertEqual(result["rule"], "access_denied")
            self.assertNotIn("UntrustedAction", json.dumps(result))

    def test_console(self):
        login = event("signin", "ConsoleLogin", additionalEventData={"MFAUsed": "No"},
                      responseElements={"ConsoleLogin": "Success"})
        self.assertEqual(detect(login, {})["rule"], "login_without_mfa")
        login["detail"]["userIdentity"]["type"] = "AssumedRole"
        self.assertIsNone(detect(login, {}))
        login["detail"]["userIdentity"]["type"] = "Root"
        self.assertEqual(detect(login, {})["rule"], "root_login")
        login["detail"]["responseElements"]["ConsoleLogin"] = "Failure"
        self.assertEqual(detect(login, {})["rule"], "failed_login")

    def test_principal_selection(self):
        principal = "arn:aws:iam::111111111111:role/example"
        create = event("iam", "CreateUser", userIdentity={
            "type": "AssumedRole", "arn": "arn:aws:sts::111111111111:assumed-role/example/build",
            "sessionContext": {"sessionIssuer": {"arn": principal}},
        })
        self.assertEqual(detect(create, {})["actor"], principal)
        service = event("iam", "CreateUser", userIdentity={
            "type": "AWSService", "invokedBy": "config.amazonaws.com", "principalId": "identifier",
        })
        self.assertEqual(detect(service, {})["actor"], "config.amazonaws.com")
        login = event("signin", "ConsoleLogin", sourceIPAddress="192.0.2.1",
                      responseElements={"ConsoleLogin": "Failure"}, userIdentity={
                          "userName": "HIDDEN_DUE_TO_SECURITY_REASONS", "principalId": "unknown",
                      })
        self.assertEqual(detect(login, {})["actor"], "192.0.2.1")
        login["detail"]["userIdentity"].pop("principalId")
        self.assertEqual(detect(login, {})["actor"], "192.0.2.1")

    def test_opt_in(self):
        for service, name, rule in (("s3", "GetObject", "object_read"),
                                    ("secretsmanager", "GetSecretValue", "secret_read"),
                                    ("sts", "AssumeRole", "cross_account_role")):
            payload = event(service, name, {"roleArn": "arn:aws:iam::222222222222:role/example"})
            self.assertIsNone(detect(payload, {}))
            self.assertEqual(detect(payload, enabled(rule))["rule"], rule)
        payload["detail"]["userIdentity"]["accountId"] = "222222222222"
        self.assertIsNone(detect(payload, enabled(rule)))

    def test_public_ingress_port_is_bound_to_its_range(self):
        public = {"ipProtocol": "tcp", "fromPort": 80, "toPort": 443,
                  "ipRanges": {"items": [{"cidrIp": "0.0.0.0/0"}]}}
        private = {"ipProtocol": "tcp", "fromPort": 20, "toPort": 25,
                   "ipRanges": {"items": [{"cidrIp": "10.0.0.0/8"}]}}
        payload = event("ec2", "AuthorizeSecurityGroupIngress", {"ipPermissions": {"items": [public, private]}})
        self.assertEqual(detect(payload, {})["rule"], "public_ingress")
        self.assertEqual(detect(payload, {"sensitive_ports": [443]})["rule"], "public_admin_ports")
        public.pop("ipRanges")
        self.assertIsNone(detect(payload, {}))
        public.update(ipProtocol="-1", ipv6Ranges={"items": [{"cidrIpv6": "::/0"}]})
        self.assertEqual(detect(payload, {})["rule"], "public_admin_ports")

    def test_security_changes(self):
        for service, name, yes, no, rule in (
            ("securityhub", "UpdateStandardsControl", {"controlStatus": "DISABLED"}, {}, "hub_tampering"),
            ("guardduty", "UpdateDetector", {"features": [{"status": "DISABLED"}]}, {"enable": True}, "guardduty_tampering"),
            ("events", "PutRule", {"state": "DISABLED"}, {"state": "ENABLED"}, "rule_tampering"),
            ("rds", "ModifyDBInstance", {"publiclyAccessible": True}, {"publiclyAccessible": False}, "public_rds"),
            ("eks", "UpdateClusterConfig", {"resourcesVpcConfig": {"publicAccessCidrs": ["::/0"]}}, {}, "public_eks"),
            ("eks", "UpdateClusterConfig", {"accessConfig": {"authenticationMode": "API"}}, {}, "eks_authentication"),
            ("s3", "PutBucketPublicAccessBlock", {"PublicAccessBlockConfiguration": {"BlockPublicAcls": False}},
             {"PublicAccessBlockConfiguration": {"BlockPublicAcls": True}}, "s3_protection"),
            ("rds", "ModifyDBSnapshotAttribute", {"attributeName": "restore", "valuesToAdd": ["all"]},
             {"attributeName": "restore", "valuesToRemove": ["all"]}, "snapshot_sharing"),
            ("ec2", "ModifySnapshotAttribute", {"createVolumePermission": {"add": {"items": [{"group": "all"}]}}},
             {"createVolumePermission": {"remove": {"items": [{"group": "all"}]}}}, "snapshot_sharing"),
        ):
            with self.subTest(name=name):
                self.assertEqual(detect(event(service, name, yes), {})["rule"], rule)
                self.assertIsNone(detect(event(service, name, no), {}))

    def test_audit(self):
        audit = {"stage": "ResponseComplete", "verb": "patch", "auditID": "x", "stageTimestamp": TIME,
                 "objectRef": {"name": "aws-auth", "namespace": "kube-system", "resource": "configmaps"},
                 "requestObject": [{"value": "sensitive"}], "responseStatus": {"code": 200}}
        result = detect(audit, {})
        self.assertEqual(result["rule"], "aws_auth")
        self.assertNotIn("sensitive", json.dumps(result))
        for patch in ({"stage": "RequestReceived"}, {"verb": "get"}, {"responseStatus": {"code": 403}}):
            self.assertIsNone(detect({**audit, **patch}, {}))
        audit["objectRef"]["namespace"] = "default"
        self.assertIsNone(detect(audit, {}))
        audit["objectRef"]["resource"] = "clusterrolebindings"
        self.assertEqual(detect(audit, {})["rule"], "kubernetes_rbac")
        actor = "arn:aws:iam::111111111111:role/approved"
        audit["user"] = {"username": actor}
        self.assertIsNone(detect(audit, {"exceptions": [{"rule": "kubernetes_rbac", "principal": actor}]}))
