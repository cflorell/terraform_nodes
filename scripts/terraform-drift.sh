#!/usr/bin/env bash
# Read-only drift check for one Terraform project root.
#
# Runs a normal plan with -detailed-exitcode:
#   0 = no changes, 1 = Terraform/provider error, 2 = changes are planned.
# On the default branch there should be no unapplied commits, so a planned
# change means drift.
#
# A refresh-only plan is deliberately NOT used. It reports differences in
# computed provider attributes (for example ipv6, mac_addresses and
# network_interface_names on proxmox resources, or computed group/user links
# on authentik resources) as drift even when a normal plan has nothing to
# apply. The summary therefore reads only resource_changes and ignores
# resource_drift. The plan file is deleted; only resource addresses, actions,
# and changed field names are kept in drift-summary.txt, because the project
# is public and plans can contain sensitive values.
#
# CI supplies TF_HTTP_* for the remote backend. For a local run, initialize the
# backend once with `terraform init -backend-config=backend.hcl` first.
set -euo pipefail

project_dir="${1:-}"
if [[ -z "$project_dir" ]]; then
  echo "Usage: $0 <project-dir>" >&2
  exit 2
fi
if [[ ! -d "$project_dir" ]]; then
  echo "No such project root: $project_dir" >&2
  exit 2
fi

cd "$project_dir"

summary="drift-summary.txt"
plan_file="drift.tfplan"
plan_log="drift-plan.log"
json_file="drift-plan.json"

cleanup() {
  rm -f -- "$plan_file" "$json_file" "$plan_log"
}
trap cleanup EXIT

echo "Running plan in $(pwd)..." | tee "$summary"

terraform init

set +e
terraform plan \
  -detailed-exitcode \
  -lock=false \
  -var-file=terraform.tfvars \
  -out="$plan_file" \
  -no-color >"$plan_log" 2>&1
rc=$?
set -e

if [[ "$rc" -eq 0 ]]; then
  echo "No drift detected: the plan has no config-managed changes." | tee -a "$summary"
  exit 0
fi

if [[ "$rc" -ne 2 ]]; then
  echo "terraform plan failed (exit $rc); see the job log for the error." | tee -a "$summary"
  tail -40 "$plan_log"
  exit "$rc"
fi

terraform show -json "$plan_file" >"$json_file"

# Print only addresses, actions, and changed field names. Values are
# deliberately omitted.
jq -r '
  [
    (.resource_changes // [])[]
    | select(((.change.actions // []) | length) > 0)
    | select((.change.actions | sort) != ["no-op"])
    | select((.change.actions | sort) != ["read"])
    | . as $r
    | ($r.change.before // {}) as $before
    | ($r.change.after // {}) as $after
    | ($r.change.after_unknown // {}) as $unknown
    | {
        address: $r.address,
        actions: ($r.change.actions // []),
        fields: (
          (($before | keys) + ($after | keys) | unique)
          | map(select(
              (($unknown[.] // false) | not)
              and (($before[.] != $after[.]))
            ))
        )
      }
  ]
  | if length == 0 then
      "terraform reported changes but no config-managed resource changes were found."
    else
      "Planned changes:",
      (.[] | "  \(.address) [\(.actions | join(", "))]"
        + (if (.fields | length) > 0 then " fields: \(.fields | join(", "))" else "" end))
    end
' "$json_file" | tee -a "$summary"

echo "RESULT: DRIFT DETECTED in $project_dir" | tee -a "$summary"
exit 1
