# CI and testing

## Jobs

Each project root has its own job set, gated on changes under that directory:

- `terraform_fmt`: repo-wide formatting check, shared runners.
- `terraform_validate_infra` / `terraform_validate_authentik`: validation
  without a backend, shared runners.
- `terraform_tflint`: static analysis using `.tflint.hcl`.
- `terraform_test`: plan-only tests under `infra/tests/` and
  `authentik/tests/`. Mock providers replace the Proxmox and Authentik APIs,
  so no credentials or remote state are needed.
- `terraform_plan_infra` / `terraform_plan_authentik`: full plan on merge
  requests, self-hosted runner; resource change counts appear in the MR widget.
- `terraform_apply_infra` / `terraform_apply_authentik`: manual jobs on `main`.
- `notify_pipeline_failure`: on-failure alert to the homelab Alertmanager and
  Signal, skipped when `ALERTMANAGER_URL` is unset.

The `authentik` plan and apply jobs also require the project variable
`AUTHENTIK_TF_ENABLED=true`. They configure a running service, so Authentik
must be reachable at `var.authentik_url` with its secrets in the private
repository.

Plan and apply jobs clone the private secrets repository with the job token,
link `.sops` files with `scripts/link-private-files.sh`, and decrypt them with
`scripts/decrypt-private-files.sh`. Both scripts run from the repository root
and cover every project.

The plan and apply jobs use the pinned official Terraform image. SOPS is
installed by the shared `ci-tools.yml` template from `gitlab-profile` into
`.ci-tools/`, cached between jobs; a `SOPS_VERSION` bump reinstalls only that
binary. Runners therefore do not need Terraform or SOPS installed.

## Required GitLab setup

- **Settings → CI/CD → Variables**: `SOPS_AGE_KEY`, type **Variable**, masked,
  private half of an age keypair with public half in
  `private/secrets/.sops.yaml`. Do not mark it protected, or MR pipelines will
  not receive it. Skip if already set at the `cf_homelab` group level.
- The `secrets` project's **Settings → CI/CD → Job token permissions** must
  allow `terraform_nodes` to access it with the job token.
- Restrict pipeline and job-log visibility to project members (**Settings →
  CI/CD → General pipelines**), because plan output prints resource details.
- Set `ALERTMANAGER_URL` as a group-level variable (for example
  `http://<docker-host>:9093`) to enable pipeline-failure notifications. The
  Alertmanager API is unauthenticated, so keep it on the LAN.

## Drift detection

Two scheduled jobs run a normal plan against live state:

- `terraform_drift_infra` (state `homelab`)
- `terraform_drift_authentik` (state `authentik`, gated on
  `AUTHENTIK_TF_ENABLED`)

Both use `terraform plan -detailed-exitcode` with `-lock=false` and no
`-refresh-only`. A refresh-only plan reports computed provider attribute
differences (for example `ipv6`, `mac_addresses`, `network_interface_names` on
Proxmox resources, or computed group/user links on Authentik resources) as
drift even when a normal plan has nothing to apply. The summary reads
`resource_changes` only and ignores `resource_drift`.

Exit code 2 means a config-managed change is planned. On the default branch
there should be no unapplied commits, so this is drift. The job writes
`drift-summary.txt` with resource addresses, actions, and changed field names
only, then fails the scheduled pipeline. Exit code 1 is a Terraform or
provider error and also fails. The plan file and raw output remain on the
ephemeral runner and are deleted, not uploaded, because plans can contain
sensitive values.
