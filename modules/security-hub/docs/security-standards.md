# CIS v5 subscription transition

The default standards are AWS Foundational Security Best Practices v1.0.0 and CIS AWS Foundations Benchmark v5.0.0. For deployments that previously used the CIS v1.2.0 default, Terraform can remove the old subscription when it applies the current defaults. To preserve coverage, first explicitly configure both CIS versions:

```hcl
enabled_standards = [
  "aws-foundational-security-best-practices/v/1.0.0",
  "cis-aws-foundations-benchmark/v/1.2.0",
  "cis-aws-foundations-benchmark/v/5.0.0",
]
```

Apply this override, wait until CIS v5.0.0 is `READY` and findings are available, then remove v1.2.0 from the override and apply again. New deployments use v5.0.0 and do not auto-enable v1.2.0.
