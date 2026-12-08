# Validation evidence

- Terraform 1.9.8, matching existing CI.
- Native tests with AWS 6.75.0: 10 passed; 180 actual resource action arrays verified. Existing aws_region.name deprecation warnings only.
- Attempted AWS 4.59.0: initialization fails because the unchanged upstream 5.7.2 requires AWS >= 5.81.0. This is a pre-existing effective-provider-bound mismatch, not introduced here.
- AWS 5.81.0: validate passed; 10 mocked native plans passed; 180 action arrays verified.
- No live AWS resources were read or written by these tests.

- AWS 5.100.0: validate passed; 10 mocked plans and 180 resource action arrays passed.
- Independent notification-actions example: init/validate passed with the latest selected provider (existing deprecation warnings only).
- TFLint with the existing CI command passed.
- Generated documentation now uses the existing pre-commit marker, removing the duplicate generated table block.
- Changed-file pre-commit checks include format, YAML, credential/private-key detection and hardcoded-secret scanning; all passed before push.
- Pre-push review: no required findings. Existing declared/effective AWS provider-floor mismatch remains documented and outside this extension.

The repository commit hook runs pre-commit against every file and regenerated unrelated legacy documentation. Those unrelated changes were reverted. The terraform_docs hook passed on all changed Terraform paths; only its redundant all-files commit invocation was skipped. Other full-tree commit hooks, secret scanners and conventional-commit validation passed. PR: https://github.com/dasmeta/terraform-aws-monitoring/pull/118. CI status is pending; no merge or release claimed.
