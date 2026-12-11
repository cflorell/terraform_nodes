tflint {
  required_version = ">= 0.66.0"
}

# The Terraform ruleset ships with TFLint. Keep the plugin block explicit so
# the version is pinned and Renovate can bump it alongside the release.
plugin "terraform" {
  enabled = true
  version = "0.17.0"
  source  = "github.com/terraform-linters/tflint-ruleset-terraform"
  preset  = "recommended"
}
