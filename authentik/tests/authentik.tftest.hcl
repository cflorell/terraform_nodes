# Plan-only tests for the Authentik configuration root. Mock providers replace
# the live Authentik API, so these run in CI without a token, network access,
# or the remote state backend.

mock_provider "authentik" {
  override_during = plan

  # Group membership converts user IDs with tonumber(), so the mock ID must be
  # numeric even though real Authentik IDs are numeric strings.
  mock_resource "authentik_user" {
    defaults = {
      id = "1"
    }
  }

  mock_resource "authentik_group" {
    defaults = {
      id   = "group-id"
      uuid = "00000000-0000-0000-0000-000000000001"
    }
  }

  mock_resource "authentik_provider_oauth2" {
    defaults = {
      id = 1
    }
  }

  mock_resource "authentik_application" {
    defaults = {
      uuid = "00000000-0000-0000-0000-000000000002"
    }
  }

  mock_data "authentik_flow" {
    defaults = {
      id = "mock-flow"
    }
  }

  mock_data "authentik_certificate_key_pair" {
    defaults = {
      id = "mock-certificate"
    }
  }

  mock_data "authentik_outpost" {
    defaults = {
      id = "mock-outpost"
    }
  }

  mock_data "authentik_stage" {
    defaults = {
      id = "mock-stage"
    }
  }

  mock_data "authentik_property_mapping_provider_scope" {
    defaults = {
      ids = [
        "goauthentik.io/providers/oauth2/scope-openid",
        "goauthentik.io/providers/oauth2/scope-email",
        "goauthentik.io/providers/oauth2/scope-profile",
      ]
    }
  }
}

variables {
  authentik_url             = "https://auth.example.com"
  authentik_token           = "test-only"
  porkbun_domain            = "example.com"
  immich_oidc_client_id     = "immich"
  immich_oidc_client_secret = "test-only"
  homelab_users = {
    alice = {
      name  = "Alice Example"
      email = "alice@example.com"
    }
    bob = {
      name  = "Bob Example"
      email = "bob@example.com"
    }
  }
  immich_family_users = {
    family = {
      name  = "Family Example"
      email = "family@example.com"
    }
  }
}

run "users_are_active_and_have_email_addresses" {
  command = plan

  assert {
    condition = alltrue([
      for user in authentik_user.homelab :
      user.is_active && can(regex("@", user.email))
    ])
    error_message = "Every homelab user must be active and have a valid email address."
  }

  assert {
    condition = alltrue([
      for user in authentik_user.immich_family :
      user.is_active && can(regex("@", user.email))
    ])
    error_message = "Every shared Immich user must be active and have a valid email address."
  }
}

run "group_membership_matches_declared_users" {
  command = plan

  assert {
    condition = (
      authentik_group.homelab_users.name == "homelab-users" &&
      length(authentik_group.homelab_users.users) == length(var.homelab_users)
    )
    error_message = "homelab-users must contain exactly the users declared in homelab_users."
  }

  assert {
    condition = (
      authentik_group.immich_family.name == "immich-family" &&
      length(authentik_group.immich_family.users) == length(var.immich_family_users)
    )
    error_message = "immich-family must contain exactly the users declared in immich_family_users."
  }
}

run "immich_oidc_provider_supports_web_and_mobile_clients" {
  command = plan

  assert {
    condition = (
      authentik_provider_oauth2.immich.client_type == "confidential" &&
      contains(authentik_provider_oauth2.immich.grant_types, "authorization_code") &&
      contains(authentik_provider_oauth2.immich.grant_types, "refresh_token")
    )
    error_message = "The Immich OIDC provider must remain confidential and support authorization code plus refresh token grants."
  }

  assert {
    condition = (
      length(authentik_provider_oauth2.immich.allowed_redirect_uris) == 4 &&
      anytrue([
        for redirect in authentik_provider_oauth2.immich.allowed_redirect_uris :
        redirect.url == "app.immich:///oauth-callback"
      ])
    )
    error_message = "The Immich OIDC provider must keep the web, settings, mobile redirect, and app scheme redirect URIs."
  }
}

run "immich_allows_both_access_groups" {
  command = plan

  assert {
    condition = (
      authentik_application.immich.policy_engine_mode == "any" &&
      authentik_application.immich.slug == "immich" &&
      authentik_application.immich.protocol_provider == tonumber(authentik_provider_oauth2.immich.id)
    )
    error_message = "The Immich application must use the OIDC provider and treat group bindings as alternatives."
  }

  assert {
    condition = (
      authentik_policy_binding.immich_group.group == authentik_group.homelab_users.id &&
      authentik_policy_binding.immich_family.group == authentik_group.immich_family.id
    )
    error_message = "The Immich application must bind both homelab-users and immich-family."
  }
}
