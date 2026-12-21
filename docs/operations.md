# Operations

Operational procedures for private files, remote state, provider TLS, and Git
hooks. CI details are in [ci-testing.md](ci-testing.md).

## Private files and SOPS

Terraform reads plaintext `terraform.tfvars` and `backend.hcl`, but neither is
kept in plaintext at rest. Both live in a private repository mirrored to this
project layout and encrypted with SOPS/age as binary files:

```text
secrets/
  terraform_nodes/
    terraform.tfvars.sops            # infra/, legacy flat path
    backend.hcl.sops                 # infra/, legacy flat path
    authentik/terraform.tfvars.sops
    authentik/backend.hcl.sops
```

Sources are looked up at paths matching this repository
(`infra/terraform.tfvars.sops` and so on). The flat paths predate the split and
remain accepted for `infra/`; the scripts prefer the `infra/` layout when
present.

`scripts/decrypt-private-files.sh` requires `sops`/`age` and the age private
key at `~/.config/sops/age/keys.txt` (public half in
`private/secrets/.sops.yaml`). It regenerates the gitignored `terraform.tfvars`
and `backend.hcl` files from their `.sops` counterparts. Never edit the
plaintext directly; it is overwritten.

```bash
sops edit --input-type binary --output-type binary infra/terraform.tfvars.sops
sops edit --input-type binary --output-type binary infra/backend.hcl.sops
scripts/decrypt-private-files.sh
```

Editing plaintext instead of the `.sops` file changes only local plans. CI
decrypts the `.sops` file, so the change appears as a surprise diff on CI
only. `scripts/check-tfvars-sync.sh` decrypts each `.sops` file to a temporary
file, compares it with the plaintext, and reports differing key names without
printing values.

Both scripts run from the repository root and cover every project root; missing
secrets are reported and skipped.

### tfvars details

`terraform.tfvars` holds runtime secrets and private topology values. The
expected variables are in `infra/terraform.tfvars.example`.

`vm_ssh_public_keys` is shared by every VM cloud-init configuration
(`runner.tf` and `kubernetes.tf`) and container user account on creation, so it
should hold every key needing root access from first boot. Terraform ignores
changes to the existing user accounts, so changing this list does not update
or recreate running guests; add keys there through Ansible or manually. Fetch
the runner keys with:

```bash
ssh root@<runner-vm> cat /home/gitlab-runner/.ssh/id_ed25519.pub
ssh root@<kube-control> cat /etc/kubernetes/gitlab-runner-k8s-ssh/id_ed25519.pub
```

The runner and Kubernetes VMs use Debian cloud images with cloud-init.
Terraform enables the QEMU guest agent and exports DHCP addresses for Ansible.
If an image lacks `qemu-guest-agent`, set the matching static IPv4 variables so
Terraform exports Ansible addresses without waiting for the guest agent.

## Provider TLS

`infra/providers.tf` uses `insecure = false` and FQDN endpoints
(`proxmox<N>.<domain>:8006`) to verify each hypervisor's Let's Encrypt
certificate. Certificates are issued and renewed by `ansible_nodes` through
Proxmox-native ACME over Porkbun DNS-01. OPNsense Unbound overrides resolve
the FQDNs locally and for the in-cluster CI job.

For a host with a self-signed certificate, set its provider block to
`insecure = true` and optionally revert its `*_endpoint` in `terraform.tfvars`
to the IP, then run `terraform apply`.

## Remote state

State lives in GitLab-managed Terraform state (project sidebar: Operate →
Terraform states), not in the repository. Both roots use the same GitLab
project and differ by state name, so a second project costs one backend
setting.

### One-time migration from local state

```bash
cd infra
cp backend.hcl.example backend.hcl   # gitignored; project ID, username, PAT (api scope)
terraform init -migrate-state -backend-config=backend.hcl
```

Answer `yes` when Terraform offers to copy the existing state. The local
`terraform.tfstate` symlink is then obsolete; keep it in the private repository
as a backup or delete it after `terraform plan` reports no changes. Adopt
`backend.hcl` into the private repository as `backend.hcl.sops`:

```bash
scripts/link-private-files.sh --adopt
```

### Day-to-day local use

Run `terraform init -backend-config=backend.hcl` once per fresh checkout inside
each project root. `backend.hcl` contains an access token and is handled like
`terraform.tfvars`: linked as `backend.hcl.sops` and decrypted with
`scripts/decrypt-private-files.sh`.

## Git hooks

```bash
git config core.hooksPath .githooks
```

Hooks are versioned but inactive until `core.hooksPath` is configured.

`pre-commit` blocks accidental commits of runtime/private files (`*.tfvars`,
`*.tfvars.sops`, `backend.hcl`, `backend.hcl.sops`, plans, crash logs,
`.terraform/`, helper backups, suspicious symlinks), scans staged content for
literal secret assignments, and runs `scripts/check-tfvars-sync.sh`. `*.tfstate`
is gitignored.

`pre-push` performs these checks:

- Show `git status --short --ignored`.
- Verify each project's `.sops` files are linked from the private repository;
  missing secrets are skipped.
- Run `scripts/check-tfvars-sync.sh`.
- Fail if runtime/private files are tracked.
- Run `terraform fmt -check` over tracked `*.tf`/`*.tfvars` files. A recursive
  check would also flag the gitignored decrypted `terraform.tfvars`.

Set `HOMELAB_SECRETS_DIR` when the private repository is not at
`../private/secrets`. Bypass one-off checks with `SKIP_PRIVATE_LINK_CHECK=1`,
`SKIP_TFVARS_SYNC_CHECK=1`, or `SKIP_TERRAFORM_FMT_CHECK=1`.
