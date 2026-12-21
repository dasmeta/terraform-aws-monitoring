"""Stateless classification. Never copy raw request or response bodies into alerts."""

import json
import re
from datetime import datetime, timezone
from ipaddress import ip_network
from pathlib import Path


RULES = json.loads(Path(__file__).with_name("rules.json").read_text())
ACTIONS = {
    action for spec in RULES.values() if spec["pattern"]
    for action in spec["pattern"]["detail"].get("eventName", [])
}
PRIORITY = (
    "administrator_access", "eks_admin",
    *(rule for rule, spec in RULES.items() if spec["category"] == "tampering"),
    "root_login", "root_activity", "public_admin_ports", "failed_login", "access_denied",
)
ORDER = PRIORITY + tuple(rule for rule in RULES if rule not in PRIORITY)
SEVERITIES = ("P1", "P2", "P3", "INFO")


def _matches(pattern, value):
    """Only exact, nested and prefix operators are used in rules.json."""
    if isinstance(pattern, dict):
        return isinstance(value, dict) and all(
            key in value and _matches(expected, value[key]) for key, expected in pattern.items()
        )
    return any(
        (isinstance(value, str) and value.startswith(item["prefix"]))
        if isinstance(item, dict) else item == value
        for item in pattern
    )


def _mapping(value):
    return value if isinstance(value, dict) else {}


def _items(value):
    if isinstance(value, dict) and "items" in value:
        value = value["items"]
    return value if isinstance(value, list) else [value]


def _public(cidr):
    try:
        return isinstance(cidr, str) and ip_network(cidr, strict=False).prefixlen == 0
    except ValueError:
        return False


def _public_permissions(params):
    # The CIDR and port must belong to the same permission in a batch.
    for field in ("ipPermissions", "securityGroupRuleSet", "securityGroupRules"):
        if field in params:
            entries = _items(params[field])
            break
    else:
        entries = [params]
    for item in entries:
        permission = _mapping(_mapping(item).get("securityGroupRule", item))
        if permission.get("isEgress") is True or _mapping(item).get("isEgress") is True:
            continue
        ranges = [permission]
        for key in ("ipRanges", "ipv6Ranges"):
            ranges.extend(_mapping(entry) for entry in _items(permission.get(key)))
        if any(_public(entry.get(key)) for entry in ranges for key in ("cidrIp", "cidrIpv4", "cidrIpv6")):
            yield permission


def _sensitive(permission, ports):
    protocol = str(permission.get("ipProtocol", "")).lower()
    if protocol == "-1":
        return bool(ports)
    if protocol not in ("tcp", "udp", "6", "17"):
        return False
    try:
        return any(int(permission["fromPort"]) <= port <= int(permission["toPort"]) for port in ports)
    except (TypeError, KeyError, ValueError):
        return False


def _protection_disabled(node):
    if isinstance(node, list):
        return any(_protection_disabled(item) for item in node)
    if not isinstance(node, dict):
        return False
    return (node.get("enable") is False or node.get("status") == "DISABLED"
            or any(_protection_disabled(value) for value in node.values()))


def _specific(rule, detail, params, config):
    """Confirm semantics that a rule matching only a service and action cannot establish."""
    name = detail["eventName"]
    if rule == "administrator_access":
        key = "managedPolicyArn" if name == "AttachManagedPolicyToPermissionSet" else "policyArn"
        return re.fullmatch(r"arn:aws[a-z0-9-]*:iam::aws:policy/AdministratorAccess", str(params.get(key)))
    if rule == "access_key" and name == "UpdateAccessKey":
        return params.get("status") == "Active"
    if rule == "cross_account_role":
        caller = _mapping(detail.get("userIdentity")).get("accountId")
        role = re.fullmatch(r"arn:aws[a-z0-9-]*:iam::(\d{12}):role/.+", str(params.get("roleArn")))
        return role and re.fullmatch(r"\d{12}", str(caller)) and caller != role.group(1)
    if rule == "guardduty_tampering" and name == "UpdateDetector":
        return _protection_disabled(params)
    if rule == "hub_tampering" and name == "UpdateStandardsControl":
        return params.get("controlStatus") == "DISABLED"
    if rule == "rule_tampering" and name == "PutRule":
        return params.get("state") == "DISABLED"
    if rule in ("public_ingress", "public_admin_ports"):
        ports = config.get("sensitive_ports", [22, 3389, 5985, 5986])
        return any(rule == "public_ingress" or _sensitive(item, ports) for item in _public_permissions(params))
    if rule == "public_rds":
        return params.get("publiclyAccessible") is True
    if rule == "public_eks":
        vpc = _mapping(params.get("resourcesVpcConfig"))
        return (vpc.get("endpointPublicAccess") is True
                or (vpc.get("endpointPublicAccess") is not False
                    and any(_public(cidr) for cidr in _items(vpc.get("publicAccessCidrs")))))
    if rule == "waf_removal" and name == "UpdateDistribution":
        return _mapping(params.get("distributionConfig")).get("webACLId") == ""
    if rule == "s3_protection" and name.startswith("Put"):
        flags = params.get("PublicAccessBlockConfiguration", params.get("publicAccessBlockConfiguration"))
        return any(key.lower() in ("blockpublicacls", "ignorepublicacls", "blockpublicpolicy",
                                   "restrictpublicbuckets") and str(value).lower() == "false"
                   for key, value in _mapping(flags).items())
    if rule == "snapshot_sharing":
        if name == "ModifySnapshotAttribute":
            added = _mapping(params.get("createVolumePermission")).get("add")
            return bool(added and any(_items(added))) or (
                params.get("attribute") == "createVolumePermission" and params.get("operationType") == "add")
        return params.get("attributeName") == "restore" and bool(params.get("valuesToAdd"))
    if rule == "eks_admin":
        return re.fullmatch(r"arn:aws[a-z0-9-]*:eks::aws:cluster-access-policy/AmazonEKS(Cluster)?AdminPolicy",
                            str(params.get("policyArn")))
    if rule == "eks_authentication":
        return bool(_mapping(params.get("accessConfig")).get("authenticationMode"))
    return True


def _actor(detail):
    identity = _mapping(detail.get("userIdentity"))
    issuer = _mapping(_mapping(identity.get("sessionContext")).get("sessionIssuer"))
    principal = issuer.get("arn") or identity.get("arn")
    if principal:
        return principal
    if identity.get("type") == "AWSService" and identity.get("invokedBy"):
        return identity["invokedBy"]
    principal_id = identity.get("principalId")
    missing = (None, "", "UNKNOWN", "unknown", "HIDDEN_DUE_TO_SECURITY_REASONS")
    if principal_id not in missing:
        return principal_id
    if detail.get("eventName") == "ConsoleLogin" and identity.get("userName") not in missing:
        return "login:" + str(identity["userName"])
    return detail.get("sourceIPAddress") or identity.get("accountId") or "unknown"


def _result(rule, config, action, outcome, actor, resource, identifier, timestamp):
    spec = RULES[rule]
    override = config.get("rules", {}).get(rule, {})
    if (spec["category"] not in config.get("categories", [spec["category"]])
            or not override.get("enabled", not spec.get("opt_in"))
            or (outcome == "failure" and rule not in ("failed_login", "access_denied")
                and not override.get("include_failures"))):
        return None
    if any(entry["rule"] == rule and entry["principal"] == actor for entry in config.get("exceptions", [])):
        return None
    if not identifier or not isinstance(identifier, str) or not isinstance(timestamp, str):
        return None
    try:
        date = datetime.fromisoformat(timestamp.replace("Z", "+00:00"))
        if not date.tzinfo:
            return None
        seconds = int(date.astimezone(timezone.utc).timestamp())
    except (ValueError, OverflowError):
        return None
    return {
        "rule": rule, "category": spec["category"], "severity": override.get("severity") or spec["severity"],
        "action": action, "outcome": outcome, "actor": str(actor), "resource": str(resource),
        "id": identifier, "timestamp": seconds,
    }


def _audit(event, config):
    verb = event.get("verb")
    if event.get("stage") != "ResponseComplete" or verb not in ("create", "update", "patch", "delete", "deletecollection"):
        return None
    obj = _mapping(event.get("objectRef"))
    kind = obj.get("resource")
    name = obj.get("name") or _mapping(_mapping(event.get("requestObject")).get("metadata")).get("name", "")
    if kind == "configmaps" and obj.get("namespace") == "kube-system" and name == "aws-auth":
        rule = "aws_auth"
    elif kind in ("roles", "clusterroles", "rolebindings", "clusterrolebindings") and (
        obj.get("apiGroup", "rbac.authorization.k8s.io") == "rbac.authorization.k8s.io"
    ):
        rule = "kubernetes_rbac"
    else:
        return None
    code = _mapping(event.get("responseStatus")).get("code")
    if not isinstance(code, int):
        return None
    return _result(rule, config, f"{verb}:{kind}", "success" if 200 <= code < 300 else "failure",
                   _mapping(event.get("user")).get("username", "unknown"),
                   f"{obj.get('namespace', '')}/{kind}/{name}", event.get("auditID"),
                   event.get("stageTimestamp") or event.get("requestReceivedTimestamp"))


def detect(event, config):
    """Return at most one enabled detection per CloudTrail or Kubernetes event."""
    if not isinstance(event, dict):
        return None
    if "auditID" in event:
        return _audit(event, config)
    detail = _mapping(event.get("detail"))
    name = detail.get("eventName")
    if not isinstance(name, str) or not name or not detail.get("eventSource"):
        return None
    params = _mapping(detail.get("requestParameters"))
    response = _mapping(detail.get("responseElements"))
    failed = any(record.get("errorCode") or record.get("errorMessage") for record in (detail, response))
    if failed or response.get("ConsoleLogin") == "Failure":
        outcome = "failure"
    elif name == "ConsoleLogin" and response.get("ConsoleLogin") != "Success":
        outcome = "unknown"
    else:
        outcome = "success"
    # A policy or cluster alone does not identify the recipient of a grant.
    # Only the fingerprint of this fixed set of identifiers leaves the handler.
    identifiers = {key: params[key] for key in (
        "roleArn", "roleName", "userName", "groupId", "groupName", "bucketName", "clusterName",
        "principalArn", "principalId", "targetId", "logGroupName", "rule", "name", "secretId",
        "keyId", "detectorId", "policyArn", "managedPolicyArn", "permissionSetArn",
        "dBInstanceIdentifier", "snapshotId", "subscriptionArn",
    ) if isinstance(params.get(key), str)}
    resource = json.dumps(identifiers, sort_keys=True) if identifiers else detail["eventSource"]

    # Filter each match independently. An exception for one rule cannot hide a
    # second signal from the same call. ORDER breaks ties at equal severity.
    actor = _actor(detail)
    best = None
    for rule in ORDER:
        pattern = RULES[rule]["pattern"]
        if not pattern or not _matches(pattern, event) or not _specific(rule, detail, params, config):
            continue
        action = name if name in ACTIONS else ("DeniedOperation" if rule == "access_denied" else "RootActivity")
        result = _result(rule, config, action, outcome, actor, resource,
                         detail.get("eventID") or event.get("id"), detail.get("eventTime") or event.get("time"))
        if result and (best is None or SEVERITIES.index(result["severity"]) < SEVERITIES.index(best["severity"])):
            best = result
            if best["severity"] == "P1":
                break
    return best
