#include "test_runner.h"
#include "ssh/ssh_auth_policy.h"

RDP_TEST_CASE(ssh_auth_method_list_matches_exact_tokens) {
    RDP_ASSERT(sshAuthMethodAdvertised("publickey,password,keyboard-interactive",
                                      "password"));
    RDP_ASSERT(sshAuthMethodAdvertised("publickey, password", "password"));
    RDP_ASSERT(!sshAuthMethodAdvertised("publickey,password", "pass"));
    RDP_ASSERT(!sshAuthMethodAdvertised("publickey", "keyboard-interactive"));
}

RDP_TEST_CASE(ssh_password_fallback_requires_advertised_keyboard_interactive) {
    RDP_ASSERT(sshPasswordFallbackAllowsKeyboardInteractive(
        "publickey,keyboard-interactive", -18));
    RDP_ASSERT(!sshPasswordFallbackAllowsKeyboardInteractive(
        "publickey,password", -18));
    RDP_ASSERT(!sshPasswordFallbackAllowsKeyboardInteractive(
        "publickey,keyboard-interactive", 0));
}

RDP_TEST_CASE(ssh_password_fallback_preserves_interactive_outcome) {
    RDP_ASSERT(sshPasswordFallbackFinalResult(-33, -35) == -35);
    RDP_ASSERT(sshPasswordFallbackFinalResult(-31, -32) == -32);
    RDP_ASSERT(sshPasswordFallbackFinalResult(-31, -34) == -34);
    RDP_ASSERT(sshPasswordFallbackFinalResult(-33, 0) == 0);
}

RDP_TEST_CASE(ssh_password_auth_respects_advertised_methods) {
    RDP_ASSERT(sshPasswordAuthShouldAttempt(""));
    RDP_ASSERT(sshPasswordAuthShouldAttempt("publickey,password"));
    RDP_ASSERT(!sshPasswordAuthShouldAttempt("publickey,keyboard-interactive"));
    RDP_ASSERT(!sshPasswordAuthShouldAttempt("publickey"));
}

RDP_TEST_CASE(ssh_keyboard_interactive_password_fallback_requires_hidden_prompt) {
    RDP_ASSERT(sshKeyboardInteractivePromptCanUsePassword(false));
    RDP_ASSERT(!sshKeyboardInteractivePromptCanUsePassword(true));
}

RDP_TEST_CASE(ssh_keyboard_interactive_password_fallback_is_single_use) {
    RDP_ASSERT(sshKeyboardInteractivePasswordFallbackCanAutofill(1, false, false, "Password: "));
    RDP_ASSERT(!sshKeyboardInteractivePasswordFallbackCanAutofill(1, true, false, "Password: "));
    RDP_ASSERT(!sshKeyboardInteractivePasswordFallbackCanAutofill(2, false, false, "Password: "));
    RDP_ASSERT(!sshKeyboardInteractivePasswordFallbackCanAutofill(1, false, true, "Password: "));
}

RDP_TEST_CASE(ssh_keyboard_interactive_password_is_not_sent_to_a_verification_code_question) {
    for (const char* text : {"Password: ", "(user@host) Password:", "Enter your LDAP password:", "密码：", "Passwort:"}) {
        RDP_ASSERT(sshKeyboardInteractivePasswordFallbackCanAutofill(1, false, false, text));
    }
    for (const char* text : {"Verification code: ", "One-time password (OATH) for `user': ", "Passcode or option (1-3): ",
                             "Password & verification code: ", "动态密码：", "请输入验证码", "New password:", "", "Response:",
                             "Einmalpasswort:", "短信密码："}) {
        RDP_ASSERT(!sshKeyboardInteractivePasswordFallbackCanAutofill(1, false, false, text));
    }
    RDP_ASSERT(!sshKeyboardInteractivePasswordFallbackCanAutofill(
        1, false, false, "Password:", "Enter the one-time code"));
}

RDP_TEST_CASE(ssh_accepted_key_that_needs_a_second_factor_is_recognised) {
    RDP_ASSERT(sshPublicKeyPartiallyAccepted("publickey", "keyboard-interactive"));
    RDP_ASSERT(sshPublicKeyPartiallyAccepted("publickey,password", "password"));
    RDP_ASSERT(!sshPublicKeyPartiallyAccepted("publickey,password", "publickey,password"));
    RDP_ASSERT(!sshPublicKeyPartiallyAccepted("password", "password"));
    RDP_ASSERT(!sshPublicKeyPartiallyAccepted("publickey", ""));
}

RDP_TEST_CASE(ssh_mesh_jump_route_stops_on_changed_target_key) {
    // Over a virtual network through a jump host: the hops may prompt, a changed target key stops.
    RDP_ASSERT(!sshHostKeyMayPrompt(true, true, -1));
    RDP_ASSERT(sshHostKeyMayPrompt(true, true, 0));
    RDP_ASSERT(sshHostKeyMayPrompt(true, false, -1));
    RDP_ASSERT(!sshHostKeyMayPrompt(false, false, 0));
}
