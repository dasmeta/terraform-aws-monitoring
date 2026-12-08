<!-- BEGIN_TF_DOCS -->
## Requirements

No requirements.

## Providers

No providers.

## Modules

No modules.

## Resources

No resources.

## Inputs

No inputs.

## Outputs

No outputs.
<!-- END_TF_DOCS -->


## Notification destination contract

`notification-actions.tftest.hcl` runs mocked plans for all alarm types, including
legacy defaults, nulls, explicit destinations, empty lists and enable precedence.
`assert-notification-plans.py` checks the actual planned CloudWatch resource
arrays. Run the piped command documented in the module README with Terraform
>= 1.7 after `terraform init -backend=false -input=false`. No credentials or AWS
resources are required.
