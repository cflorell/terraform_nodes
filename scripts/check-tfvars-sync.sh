#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  scripts/check-tfvars-sync.sh

Verifies that every decrypted plaintext Terraform variable/backend file
(terraform.tfvars, backend.hcl) matches its SOPS/age-encrypted counterpart
(terraform.tfvars.sops, backend.hcl.sops) for each project root (infra/,
authentik/).

Local runs read the plaintext files, but CI regenerates them from the .sops
files before planning. A hand edit to a plaintext file therefore never reaches
CI, and CI plans the change back to the encrypted values. This check catches
that divergence before it leaves the machine.

Values are never printed: only the names of the differing top-level keys are
reported. Missing .sops files (not linked) are skipped.

Exit status 1 on any divergence, missing plaintext file, or decrypt failure.
Run from the repository root, like the other private-file scripts.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd -- "$script_dir/.." && pwd -P)"
cd "$repo_root"

sops_files=(
  "infra/terraform.tfvars.sops"
  "infra/backend.hcl.sops"
  "authentik/terraform.tfvars.sops"
  "authentik/backend.hcl.sops"
)

if ! command -v sops >/dev/null 2>&1; then
  echo "ERROR: sops is not installed or not on PATH; cannot verify the plaintext" >&2
  echo "       Terraform files against their encrypted counterparts." >&2
  exit 1
fi

# Prints the top-level assignment names whose first line differs between the
# expected (decrypted) file and the actual (plaintext) file, plus names present
# in only one of them. Values stay local and are never written out.
report_differing_keys() {
  local expected="$1"
  local actual="$2"
  local -A expected_values=()
  local line key value

  while IFS= read -r line; do
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      expected_values["${BASH_REMATCH[1]}"]="${BASH_REMATCH[2]}"
    fi
  done <"$expected"

  while IFS= read -r line; do
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      value="${BASH_REMATCH[2]}"
      if [[ ! -v "expected_values[$key]" || "${expected_values[$key]}" != "$value" ]]; then
        printf '  %s\n' "$key"
      fi
      unset "expected_values[$key]"
    fi
  done <"$actual"

  for key in "${!expected_values[@]}"; do
    printf '  %s\n' "$key"
  done
}

tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "$tmp_dir"' EXIT
chmod 700 -- "$tmp_dir"

found=0
diverged=0

for sops_file in "${sops_files[@]}"; do
  if [[ ! -e "$sops_file" ]]; then
    echo "Skipping (not linked): $sops_file" >&2
    continue
  fi

  found=$((found + 1))
  plain_file="${sops_file%.sops}"
  decrypted="$tmp_dir/$(basename -- "$plain_file")"

  if ! sops decrypt --input-type binary --output-type binary -- "$sops_file" >"$decrypted" 2>"$tmp_dir/sops.err"; then
    echo "ERROR: could not decrypt $sops_file" >&2
    sed 's/^/       /' "$tmp_dir/sops.err" >&2
    diverged=1
    continue
  fi

  if [[ ! -f "$plain_file" ]]; then
    echo "ERROR: $plain_file is missing; it is generated from $sops_file." >&2
    echo "       Run scripts/decrypt-private-files.sh" >&2
    diverged=1
    continue
  fi

  if cmp -s -- "$decrypted" "$plain_file"; then
    echo "OK $plain_file matches $sops_file" >&2
    continue
  fi

  diverged=1
  echo "ERROR: $plain_file differs from $sops_file" >&2
  keys="$(report_differing_keys "$decrypted" "$plain_file" | sort -u)"
  if [[ -n "$keys" ]]; then
    echo "       Differing keys (values not shown):" >&2
    echo "$keys" >&2
  else
    echo "       Differing values (changes are not on a top-level assignment line)." >&2
  fi
  echo "       CI decrypts $sops_file, so plaintext-only edits never reach CI and" >&2
  echo "       its plan will try to revert them. Fold the intended values into the" >&2
  echo "       encrypted file, then re-decrypt:" >&2
  echo "         sops edit --input-type binary --output-type binary $sops_file" >&2
  echo "         scripts/decrypt-private-files.sh" >&2
done

if ((found == 0)); then
  echo "ERROR: no *.sops files found. Run scripts/link-private-files.sh first." >&2
  exit 1
fi

exit "$diverged"
