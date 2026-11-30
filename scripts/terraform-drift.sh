#!/usr/bin/env bash
# Read-only drift check for one Terraform project root.
#
# Runs a refresh-only plan with -detailed-exitcode:
#   0 = no drift, 1 = Terraform/provider error, 2 = live resources drifted.
# A refresh-only plan reports changes made outside Terraform (Proxmox UI,
# Authentik UI) without including commits on main that have not been applied
# yet. The plan file is deleted; only resource addresses and actions are kept
# in drift-summary.txt, because the project is public and plans can contain
# sensitive values.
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

echo "Running refresh-only plan in $(pwd)..." | tee "$summary"

terraform init

set +e
terraform plan \
  -refresh-only \
  -detailed-exitcode \
  -lock=false \
  -var-file=terraform.tfvars \
  -out="$plan_file" \
  -no-color >"$plan_log" 2>&1
rc=$?
set -e

if [[ "$rc" -eq 0 ]]; then
  echo "No drift detected: live resources match Terraform state." | tee -a "$summary"
  exit 0
fi

if [[ "$rc" -ne 2 ]]; then
  echo "terraform plan failed (exit $rc); see the job log for the error." | tee -a "$summary"
  tail -40 "$plan_log"
  exit "$rc"
fi

terraform show -json "$plan_file" >"$json_file"

# Print only addresses and action names. Values are deliberately omitted.
jq -r '
  [ ((.resource_drift // [])[]
      | {address: .address, actions: (.change.actions // [])}),
    ((.resource_changes // [])[]
      | select((.change.actions // []) != ["no-op"])
      | {address: .address, actions: (.change.actions // [])})
  ]
  | unique_by(.address)
  | if length == 0 then
      "Drift was reported by terraform but no resource entries were found in the plan JSON."
    else
      "Drifted resources:",
      (.[] | "  \(.address) [\(.actions | join(", "))]")
    end
' "$json_file" | tee -a "$summary"

echo "RESULT: DRIFT DETECTED in $project_dir" | tee -a "$summary"
exit 1
