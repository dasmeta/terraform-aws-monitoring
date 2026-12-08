# Quickstart

From `modules/alerts`, use Terraform >= 1.7 for mocked tests:

```sh
terraform init -backend=false -input=false
terraform validate
set -o pipefail
terraform test -filter=tests/notification-actions.tftest.hcl -verbose -json | python3 tests/assert-notification-plans.py
```

The example is under `modules/alerts/examples/notification-actions`; initialize and validate it independently. Mocked tests create no AWS resources.
