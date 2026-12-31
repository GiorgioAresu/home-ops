# Terraform

Three MikroTik stacks live in this folder: `network`, `santu` and `travel-router`.

## Variables

Each stack reads `TF_VAR_<variable_name>` names from the environment as input variables and plain values from a gitignored `credentials.auto.tfvars` file, which Terraform loads automatically from the stack folder. The tracked `credentials.auto.tfvars.example` shows the plain variables.

Secret values stay in 1Password. `network/.env.1pass` and `travel-router/.env.1pass` hold one `TF_VAR_<variable_name>="op://..."` line per secret and point at the 1Password item and field. The files are tracked because an `op://` reference holds no secret value.

`santu` has no `.env.1pass` file. All of its variables, including the MikroTik password and the WireGuard keys, stay in its gitignored `credentials.auto.tfvars`.

### Run a stack

For a stack with `.env.1pass`, `op run` resolves the references in memory for the length of one command and passes the plain variables through. From the repository root:

```shell
just terraform init network
just terraform plan network
just terraform apply network
```

Or directly in the stack folder:

```shell
cd terraform/network
op run --env-file=.env.1pass -- terraform plan
```

For `santu`, the just recipes run `terraform` without `op run`. In the folder, run `terraform plan` directly.

`op run` exits with an error when a reference does not resolve, so a wrong item or field name fails before Terraform runs and never reaches a router.

### Add or change a variable

1. Edit the `variable` block in `vars.tf`.
2. For a secret, add a `TF_VAR_<name>="op://<vault>/<item>/<field>"` line to the stack's `.env.1pass`.
3. For a plain value, add `name = value` to the local `credentials.auto.tfvars` and to the tracked `credentials.auto.tfvars.example`.

`op run` resolves the references in memory, so the resolved values are not written back to `.env.1pass`. Terraform can still persist sensitive values in state and plan files. Protect those files separately.

## State

Only `network` uses the S3 backend on `https://s3.aresu.eu` with the `home-ops/terraform/network.tfstate` key. It reads `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from the environment. `network/.env.1pass` resolves both from 1Password; replace the `<item>` placeholder with the item that holds the Garage S3 key, or export both variables in your shell instead. While the placeholder is unresolved, `op run` fails before Terraform starts. `santu` and `travel-router` use local state. Do not commit state files.
