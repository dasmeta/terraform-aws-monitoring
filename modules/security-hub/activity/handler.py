"""CloudTrail and EKS activity processing. Never persist the input envelope."""

import base64
import gzip
import hashlib
import json
import os
import re
import time
from datetime import datetime, timedelta, timezone

import boto3
from boto3.dynamodb.types import TypeDeserializer, TypeSerializer
from botocore.exceptions import ClientError

from detection import detect


DELIVERED = 9999999999


def fingerprint(*parts):
    return hashlib.sha256(json.dumps(parts, separators=(",", ":")).encode()).hexdigest()


def encode(row):
    codec = TypeSerializer()
    return {key: codec.serialize(value) for key, value in row.items()}


def decode(row):
    codec = TypeDeserializer()
    return {key: codec.deserialize(value) for key, value in row.items()}


def day(timestamp):
    return datetime.fromtimestamp(timestamp, timezone.utc).date().isoformat()


def selected(route, category):
    return not route["categories"] or category in route["categories"]


def advance(state, item, config, now):
    """Sliding event-time window, independent processing-time cooldown per group."""
    threshold = {"failed_login": config["failed_login_threshold"],
                 "access_denied": config["access_denied_threshold"]}.get(item["rule"], 1)
    window = 60 * config["evaluation_window_minutes"]
    timestamp = item["timestamp"]
    recent = [int(t) for t in state.get("recent", [])] + [timestamp]
    # Keep one extra window so a late arrival can complete an earlier burst.
    # Bound the stored list even during a sustained burst under cooldown.
    cutoff = max(recent) - 2 * window
    recent = sorted(t for t in recent if t > cutoff)[-2 * threshold:]
    notify = now >= state.get("next_alert", 0) and any(
        start <= timestamp <= end and end - start < window
        for start, end in zip(recent, recent[threshold - 1:])
    )
    return {
        "recent": [] if notify else recent,
        "next_alert": now + 60 * config["cooldown_minutes"] if notify else state.get("next_alert", 0),
    }, threshold if notify else 0


class Monitor:
    def __init__(self, config, table, db, sns):
        self.config, self.table, self.db, self.sns = config, table, db, sns

    def read(self, pk):
        result = self.db.get_item(TableName=self.table, Key=encode({"pk": pk, "sk": "state"}),
                                  ConsistentRead=True)
        return decode(result.get("Item", {}))

    def record(self, item, scope, now):
        # One atomic decision for retries, overlapping event patterns and concurrency.
        # Bind unfinished deliveries to the original topics, even if route names are reused.
        event_id = fingerprint(scope, item["id"])
        receipt_key = "event#" + event_id
        failure = item["rule"] in ("access_denied", "failed_login")
        group = fingerprint(scope, item["rule"], item["actor"], item["outcome"],
                            "" if failure else item["action"], "" if failure else item["resource"])
        state_key = "group#" + group
        for attempt in range(6):
            previous = self.read(receipt_key)
            if previous:
                return previous
            state = self.read(state_key)
            updated, hits = advance(state, item, self.config, now)
            revision = int(state.get("revision", 0))
            updated.update(pk=state_key, sk="state", revision=revision + 1, expires_at=now + 172800)
            routes = {
                name: fingerprint(self.config["topics"][name])
                for name, route in self.config["routes"].items()
                if hits and selected(route, item["category"]) and item["severity"] in route["severities"]
            }
            receipt = {"pk": receipt_key, "sk": "state", "routes": routes, "expires_at": now + 604800}
            if routes:
                receipt["category"] = item["category"]
                # Use opaque references for actors and resources. They may contain arbitrary
                # usernames, key identifiers, email addresses, object paths or tenant names.
                stamp = datetime.fromtimestamp(item["timestamp"], timezone.utc).isoformat()
                text = (f'{item["severity"]} | {item["rule"]} | {item["action"]} | {item["outcome"]}\n'
                        f'{scope[0]} | {scope[1]} | {stamp} | occurrences {hits}\n'
                        f'Actor {fingerprint(item["actor"])[:12]} | resource {fingerprint(item["resource"])[:12]}')
                if re.fullmatch(r"[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}", item["id"]):
                    text += f' | Event ID {item["id"]}'
                receipt["message"] = {"action": item["action"], "alias": event_id,
                                      "text": text, "severity": item["severity"]}
            operations = [
                {"Put": {"TableName": self.table, "Item": encode(receipt),
                         "ConditionExpression": "attribute_not_exists(pk)"}},
                {"Put": {"TableName": self.table, "Item": encode(updated),
                         "ConditionExpression": "attribute_not_exists(pk) OR revision = :prev",
                         "ExpressionAttributeValues": encode({":prev": revision})}},
            ]
            # Only low-cardinality counts enter the daily summary. Use the receive date
            # so that a late event never changes a previously published UTC day.
            if any(route["digest"] and selected(route, item["category"])
                   for route in self.config["routes"].values()):
                sort = "|".join(item[k] for k in ("category", "severity", "rule", "outcome"))
                operations.append({"Update": {
                    "TableName": self.table, "Key": encode({"pk": "day#" + day(now), "sk": sort}),
                    "UpdateExpression": "SET expires_at = :ttl ADD hits :one",
                    "ExpressionAttributeValues": encode({":ttl": now + 604800, ":one": 1}),
                }})
            try:
                self.db.transact_write_items(TransactItems=operations)
                return receipt
            except ClientError as error:
                if error.response["Error"]["Code"] != "TransactionCanceledException" or attempt == 5:
                    raise
                time.sleep(0.025 * (2 ** attempt))

    def publish(self, pk, destination, message, now):
        # A short lease prevents concurrent retry fan-out. Success is SNS acceptance,
        # not guaranteed receipt. A crash between SNS and DynamoDB may replay a message.
        field = "sent_" + fingerprint(destination)
        params = {"TableName": self.table, "Key": encode({"pk": pk, "sk": "state"}),
                  "ExpressionAttributeNames": {"#dest": field}}
        lease = now + 110
        try:
            self.db.update_item(**params, UpdateExpression="SET #dest = :lease, expires_at = :ttl",
                                ConditionExpression="attribute_not_exists(#dest) OR #dest <= :now",
                                ExpressionAttributeValues=encode({":lease": lease, ":now": now, ":ttl": now + 604800}))
        except ClientError as error:
            if error.response["Error"]["Code"] != "ConditionalCheckFailedException":
                raise
            if self.read(pk).get(field) == DELIVERED:
                return
            raise RuntimeError("Activity notification delivery already in progress") from None
        body = message["text"]
        if destination == "slack":
            body = json.dumps({"text": body})
        elif destination == "opsgenie":
            body = json.dumps(message)
        try:
            self.sns.publish(TopicArn=self.config["topics"][destination],
                             Subject="AWS security activity", Message=body)
        except Exception:
            self.db.update_item(**params, UpdateExpression="REMOVE #dest", ConditionExpression="#dest = :lease",
                                ExpressionAttributeValues=encode({":lease": lease}))
            raise RuntimeError("SNS rejected an activity notification") from None
        self.db.update_item(**params, UpdateExpression="SET #dest = :sent", ConditionExpression="#dest = :lease",
                            ExpressionAttributeValues=encode({":sent": DELIVERED, ":lease": lease}))

    def deliver(self, pk, messages, now):
        failed = False
        for destination, message in messages.items():
            if destination not in self.config["topics"]:
                continue
            try:
                self.publish(pk, destination, message, now)
            except Exception:
                # An unavailable destination must not block healthy channels.
                failed = True
        if failed:
            raise RuntimeError("Activity delivery incomplete. Retry pending destinations.")

    def digest(self, scheduled, now):
        yesterday = (datetime.fromisoformat(scheduled.replace("Z", "+00:00")).astimezone(timezone.utc)
                     - timedelta(days=1)).date().isoformat()
        pk = "day#" + yesterday
        request = {"TableName": self.table, "KeyConditionExpression": "pk = :pk",
                   "ExpressionAttributeValues": encode({":pk": pk}), "ConsistentRead": True}
        counts = []
        while True:
            result = self.db.query(**request)
            for row in result["Items"]:
                entry = decode(row)
                counts.append((*entry["sk"].split("|"), int(entry["hits"])))
            if not result.get("LastEvaluatedKey"):
                break
            request["ExclusiveStartKey"] = result["LastEvaluatedKey"]
        messages = {}
        for name, route in self.config["routes"].items():
            if not route["digest"]:
                continue
            visible = sorted((row for row in counts if selected(route, row[0]) and
                              row[1] in route.get("digest_severities", [row[1]])), key=lambda row: -row[-1])
            if not visible:
                continue
            lines = [f'{self.config["account"]} | Activity {yesterday} UTC | {sum(x[-1] for x in visible)} events']
            lines.extend(f"{level} {rule} {outcome} x{n}" for _, level, rule, outcome, n in visible[:15])
            if len(visible) > 15:
                lines.append(f"{len(visible)-15} additional groups")
            messages[name] = {
                "action": "DailySummary", "text": "\n".join(lines), "severity": "INFO",
                "alias": fingerprint(self.config["account"], self.config["region"], yesterday, name),
            }
        self.deliver("digest#" + yesterday, messages, now)

    def process(self, event, scope, now):
        item = detect(event, self.config)
        if not item:
            return
        # A failed operation by this Lambda must not feed its own denial detector.
        if item["rule"] == "access_denied" and item["actor"] == self.config.get("router_role"):
            return
        receipt = self.record(item, scope, now)
        pending = {}
        blocked = False
        for name, topic in receipt["routes"].items():
            if receipt.get("sent_" + fingerprint(name)) == DELIVERED:
                continue
            route = self.config["routes"].get(name)
            if (not route or fingerprint(self.config["topics"].get(name)) != topic
                    or not selected(route, receipt["category"])
                    or receipt["message"]["severity"] not in route["severities"]):
                blocked = True
                continue
            pending[name] = receipt["message"]
        self.deliver(receipt["pk"], pending, now)
        if blocked:
            raise RuntimeError("Pending activity delivery blocked by changed routing policy")

    def handle(self, event, now):
        config = self.config
        if "awslogs" in event:
            batch = json.loads(gzip.decompress(base64.b64decode(event["awslogs"]["data"])))
            if (batch.get("messageType") != "DATA_MESSAGE" or batch.get("owner") != config["account"]
                    or batch.get("logGroup") not in config["eks_audit_log_groups"]
                    or not batch.get("logStream", "").startswith("kube-apiserver-audit")):
                return
            # CloudWatch Logs retries whole batches. Process independent entries first,
            # then fail the invocation so receipts can resume unfinished deliveries.
            scope = [config["account"], config["region"], batch["logGroup"]]
            failures = 0
            for entry in batch["logEvents"]:
                try:
                    audit = json.loads(entry["message"])
                    self.process(audit, scope, now)
                except Exception:
                    failures += 1
            if failures:
                raise RuntimeError(f"Could not process {failures} EKS audit record(s)")
            return
        if event.get("account") != config["account"] or event.get("region") not in config["regions"]:
            return
        if event.get("source") == "aws.events" and event.get("detail-type") == "Scheduled Event":
            self.digest(event["time"], now)
            return
        if str(event.get("source", "")).startswith("aws.") and "auditID" not in event:
            self.process(event, [config["account"], event["region"]], now)


def lambda_handler(event, context):
    config = json.loads(gzip.decompress(base64.b64decode(os.environ["ACTIVITY_CONFIG"])))
    # The upstream Lambda module creates a pathless execution role with the function name.
    config["router_role"] = f'arn:{context.invoked_function_arn.split(":")[1]}:iam::{config["account"]}:role/{config["name"]}'
    Monitor(config, os.environ["ACTIVITY_TABLE"], boto3.client("dynamodb"), boto3.client("sns")).handle(
        event, int(time.time()))
