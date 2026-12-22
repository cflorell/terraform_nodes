# Terraform Nodes

Terraform configuration for a Proxmox-managed homelab.

## Project roots

| Directory | State name | Manages |
| --- | --- | --- |
| `infra/` | `homelab` | Proxmox VMs and LXCs via `bpg/proxmox` |
| `authentik/` | `authentik` | Authentik objects via `goauthentik/authentik` |

`infra/` keeps one `.tf` per logical service or node group. `authentik/`
holds groups, providers, applications, and policy bindings. The roots are
independent: `infra/` provisions machines, while `authentik/` configures a
service that Ansible has already deployed. Separate state and CI jobs keep an
unreachable Authentik from blocking infrastructure plans.

Most containers in `infra/` were created manually and imported, so they have an
empty `template_file_id` and no `user_account` block. `llm.tf`, `secrets.tf`,
`3dprint.tf`, and `podcast.tf` are created by Terraform using
`var.lxc_template_file_id` and root credentials for Ansible. The LXC template must exist on the target node
(`pveam update && pveam download local <template>`). New containers use DHCP,
so reserve their declared MAC address in OPNsense before Ansible connects.

Apply order across layers: `infra/`, then Ansible deploys Authentik, then
`authentik/`. The `authentik/` root needs `var.authentik_url` reachable and an
API token.

Run Terraform from inside the relevant directory:

```bash
cd infra      # or: cd authentik
terraform init -backend-config=backend.hcl
terraform plan
```

## Setup

`terraform.tfvars` and `backend.hcl` are stored encrypted as
`terraform.tfvars.sops` and `backend.hcl.sops` in a private secrets repository,
then linked in and decrypted to gitignored plaintext files. Without the private
repository, seed local files from the examples:

```bash
cp infra/terraform.tfvars.example infra/terraform.tfvars
cp authentik/terraform.tfvars.example authentik/terraform.tfvars
```

With the private repository:

```bash
export HOMELAB_SECRETS_DIR=/path/to/private/secrets
scripts/link-private-files.sh --adopt
scripts/link-private-files.sh --check
scripts/decrypt-private-files.sh
```

Edit secrets through SOPS; plaintext files are derived and overwritten:

```bash
sops edit --input-type binary --output-type binary infra/terraform.tfvars.sops
sops edit --input-type binary --output-type binary infra/backend.hcl.sops
scripts/decrypt-private-files.sh
```

`scripts/check-tfvars-sync.sh` reports a plaintext file that differs from its
`.sops` source. Layout, public-key handling, cloud-image notes, and hook
details are in [docs/operations.md](docs/operations.md).

## Provider TLS

`infra/providers.tf` uses FQDN endpoints (`proxmox<N>.<domain>:8006`) with
`insecure = false`, so Terraform verifies each Proxmox Let's Encrypt
certificate. Certificates and DNS overrides are handled by `ansible_nodes`.
When a host uses a self-signed certificate, set its provider block to
`insecure = true` and optionally point its `*_endpoint` at the IP, then apply.
See `ansible_nodes` PKI documentation for the full procedure.

## Remote state

State is stored in GitLab-managed Terraform state under the same GitLab
project, keyed by state name (`homelab` for `infra/`, `authentik` for
`authentik/`). Migration steps are in
[docs/operations.md](docs/operations.md#remote-state).

## CI

Each project root has its own plan/apply jobs, gated on changes under that
directory. `terraform_plan_*` runs on merge requests; `terraform_apply_*` is
manual on `main`. Formatting, validation, TFLint, and mocked-provider
`terraform test` suites also run. The `authentik` jobs require
`AUTHENTIK_TF_ENABLED=true`.

Details, required GitLab variables, pipeline visibility, and drift detection
are in [docs/ci-testing.md](docs/ci-testing.md).

## Git hooks

```bash
git config core.hooksPath .githooks
```

`pre-commit` blocks private Terraform files and runs
`scripts/check-tfvars-sync.sh`. `pre-push` checks status, private-file links,
sync, tracked runtime files, and formatting of tracked Terraform files. Bypass
one-offs with `SKIP_PRIVATE_LINK_CHECK=1`, `SKIP_TFVARS_SYNC_CHECK=1`, or
`SKIP_TERRAFORM_FMT_CHECK=1`.

## Documentation

- [docs/operations.md](docs/operations.md): private files, SOPS workflow,
  provider TLS, remote state, and hooks.
- [docs/ci-testing.md](docs/ci-testing.md): CI jobs, variables, and drift
  detection.
