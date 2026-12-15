#include "test_runner.h"
#include "rdp/rdp_auth_identity_policy.h"

RDP_TEST_CASE(rdp_auth_identity_defaults_microsoft_email_to_domain_mode) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("user@example.com", "", RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(identity.username == "user@example.com");
    RDP_ASSERT(identity.domain == "MicrosoftAccount");
}

RDP_TEST_CASE(rdp_auth_identity_splits_microsoft_account_prefix_to_domain_mode) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("MicrosoftAccount\\user@example.com", "",
                                 RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(identity.username == "user@example.com");
    RDP_ASSERT(identity.domain == "MicrosoftAccount");
}

RDP_TEST_CASE(rdp_auth_identity_supports_freerdp_azuread_dot_domain_format) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("user@corp.example", "", RDP_AUTH_IDENTITY_AZUREAD_DOT_DOMAIN);
    RDP_ASSERT(identity.username == "AzureAD\\user@corp.example");
    RDP_ASSERT(identity.domain == ".");
}

RDP_TEST_CASE(rdp_auth_identity_supports_azuread_domain_format) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("user@corp.example", "", RDP_AUTH_IDENTITY_AZUREAD_DOMAIN);
    RDP_ASSERT(identity.username == "user@corp.example");
    RDP_ASSERT(identity.domain == "AzureAD");
}

RDP_TEST_CASE(rdp_auth_identity_preserves_explicit_domain_users) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("WORKGROUP\\alice", "", RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(identity.username == "alice");
    RDP_ASSERT(identity.domain == "WORKGROUP");
}

RDP_TEST_CASE(rdp_auth_identity_preserves_explicit_domain_on_second_pass_for_email_username) {
    for (int mode : { RDP_AUTH_IDENTITY_MICROSOFT_PREFIX, RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN,
                      RDP_AUTH_IDENTITY_BARE_EMAIL }) {
        const RdpAuthIdentity dotDomain =
            NormalizeRdpAuthIdentity("user@example.com", ".", mode);
        RDP_ASSERT(dotDomain.username == "user@example.com");
        RDP_ASSERT(dotDomain.domain == ".");
        RDP_ASSERT(dotDomain.modeName == "explicit-domain");

        const RdpAuthIdentity corpDomain =
            NormalizeRdpAuthIdentity("alice@corp.example", "CORP", mode);
        RDP_ASSERT(corpDomain.username == "alice@corp.example");
        RDP_ASSERT(corpDomain.domain == "CORP");
        RDP_ASSERT(corpDomain.modeName == "explicit-domain");
    }
}

RDP_TEST_CASE(rdp_auth_identity_handles_case_insensitive_microsoft_and_azure_prefixes) {
    const RdpAuthIdentity msaDomain =
        NormalizeRdpAuthIdentity(" microsoftaccount\\user@example.com ", "",
                                 RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(msaDomain.username == "user@example.com");
    RDP_ASSERT(msaDomain.domain == "MicrosoftAccount");

    const RdpAuthIdentity msaPrefix =
        NormalizeRdpAuthIdentity("MICROSOFTACCOUNT\\user@example.com", "",
                                 RDP_AUTH_IDENTITY_MICROSOFT_PREFIX);
    RDP_ASSERT(msaPrefix.username == "MicrosoftAccount\\user@example.com");
    RDP_ASSERT(msaPrefix.domain.empty());

    const RdpAuthIdentity msaBare =
        NormalizeRdpAuthIdentity("user@example.com", "microsoftaccount",
                                 RDP_AUTH_IDENTITY_BARE_EMAIL);
    RDP_ASSERT(msaBare.username == "user@example.com");
    RDP_ASSERT(msaBare.domain.empty());

    const RdpAuthIdentity azureExplicit =
        NormalizeRdpAuthIdentity(".\\azuread\\user@corp.example", "",
                                 RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(azureExplicit.username == "AzureAD\\user@corp.example");
    RDP_ASSERT(azureExplicit.domain == ".");

    const RdpAuthIdentity azureDomainSecondPass =
        NormalizeRdpAuthIdentity("user@corp.example", "azuread",
                                 RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(azureDomainSecondPass.username == "user@corp.example");
    RDP_ASSERT(azureDomainSecondPass.domain == "AzureAD");
}

RDP_TEST_CASE(rdp_auth_identity_does_not_treat_leading_at_as_email) {
    const RdpAuthIdentity identity =
        NormalizeRdpAuthIdentity("@localuser", "", RDP_AUTH_IDENTITY_MICROSOFT_DOMAIN);
    RDP_ASSERT(identity.username == "@localuser");
    RDP_ASSERT(identity.domain.empty());
    RDP_ASSERT(identity.modeName == "plain");
}
