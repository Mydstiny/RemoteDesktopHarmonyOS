import { describe, it, expect } from '@ohos/hypium';
import { VncSessionCredentialHandoff } from '../main/ets/services/VncSessionCredentialHandoff';
import { VncRsaAesRetryCredential, vncRsaAesRetryCredentialFor } from '../main/ets/services/vnc/VncRsaAesTrustPolicy';

export default function vncSessionCredentialHandoffTest(): void {
  describe('VncSessionCredentialHandoff', (): void => {
    it('hands_off_a_password_once_and_keeps_users_isolated', 0, (): void => {
      const handoff = VncSessionCredentialHandoff.getInstance();
      handoff.clear('test-user-a', 'test-host');
      handoff.clear('test-user-b', 'test-host');
      handoff.put('test-user-a', 'test-host', 'one-time-password');
      expect(handoff.take('test-user-b', 'test-host')).assertEqual('');
      expect(handoff.take('test-user-a', 'test-host')).assertEqual('one-time-password');
      expect(handoff.take('test-user-a', 'test-host')).assertEqual('');
    });

    it('preserves_an_explicit_no_password_decision', 0, (): void => {
      const handoff = VncSessionCredentialHandoff.getInstance();
      handoff.clear('test-user', 'empty-host');
      expect(handoff.put('test-user', 'empty-host', '')).assertTrue();
      expect(handoff.has('test-user', 'empty-host')).assertTrue();
      const decision = handoff.takeDecision('test-user', 'empty-host');
      expect(decision === null).assertFalse();
      expect(decision?.password).assertEqual('');
      expect(handoff.has('test-user', 'empty-host')).assertFalse();
    });

    it('binds_a_settings_credential_once_to_endpoint_and_account_scope', 0, (): void => {
      const handoff = VncSessionCredentialHandoff.getInstance();
      const endpointA: string =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const endpointB: string =
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      handoff.clear('test-user', 'bound-host');
      expect(handoff.put('test-user', 'bound-host', 'one-shot')).assertTrue();
      expect(handoff.bind('test-user', 'bound-host', endpointA, 'test-user', 7)).assertTrue();
      expect(handoff.takeDecision(
        'test-user', 'bound-host', endpointA, 'test-user', 7)?.password).assertEqual('one-shot');

      expect(handoff.put(
        'test-user', 'bound-host', 'must-not-rebind', endpointA, 'test-user', 7)).assertTrue();
      expect(handoff.bind('test-user', 'bound-host', endpointB, 'test-user', 7)).assertFalse();
      expect(handoff.takeDecision(
        'test-user', 'bound-host', endpointA, 'test-user', 7)).assertNull();
    });

    it('carries_a_typed_password_across_an_rsa_aes_trust_retry_only_for_the_same_binding', 0, (): void => {
      const handoff = VncSessionCredentialHandoff.getInstance();
      const endpointA: string =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const endpointB: string =
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      // A saved password, a Mac 高性能 host or a missing binding hold nothing.
      expect(vncRsaAesRetryCredentialFor(false, false, 'test-user', 'ra2-host', 'typed', endpointA, 'test-user', 7))
        .assertNull();
      expect(vncRsaAesRetryCredentialFor(true, true, 'test-user', 'ra2-host', 'typed', endpointA, 'test-user', 7))
        .assertNull();
      expect(vncRsaAesRetryCredentialFor(true, false, 'test-user', 'ra2-host', 'typed', endpointA, 'test-user', 0))
        .assertNull();
      const held: VncRsaAesRetryCredential | null =
        vncRsaAesRetryCredentialFor(true, false, ' test-user ', 'ra2-host', 'typed', endpointA, 'test-user', 7);
      expect(held === null).assertFalse();
      if (held === null) { return; }
      // Same endpoint and account generation: the host list's preflight finds it bound and skips the prompt.
      handoff.clear('test-user', 'ra2-host');
      expect(handoff.put(held.userId, held.hostId, held.password, held.endpointBindingFingerprint,
        held.accountOwnerScopeId, held.accountGeneration)).assertTrue();
      expect(handoff.bind('test-user', 'ra2-host', endpointA, 'test-user', 7)).assertTrue();
      expect(handoff.takeDecision('test-user', 'ra2-host', endpointA, 'test-user', 7)?.password)
        .assertEqual('typed');
      // The address or the account generation changed meanwhile: the password is dropped and the user is asked.
      expect(handoff.put(held.userId, held.hostId, held.password, held.endpointBindingFingerprint,
        held.accountOwnerScopeId, held.accountGeneration)).assertTrue();
      expect(handoff.bind('test-user', 'ra2-host', endpointB, 'test-user', 7)).assertFalse();
      expect(handoff.has('test-user', 'ra2-host')).assertFalse();
      expect(handoff.put(held.userId, held.hostId, held.password, held.endpointBindingFingerprint,
        held.accountOwnerScopeId, held.accountGeneration)).assertTrue();
      expect(handoff.bind('test-user', 'ra2-host', endpointA, 'test-user', 8)).assertFalse();
      expect(handoff.has('test-user', 'ra2-host')).assertFalse();
      // The old page's teardown keeps only the retry's credential and drops every other pending one.
      expect(handoff.put('test-user', 'other-host', 'other')).assertTrue();
      expect(handoff.put(held.userId, held.hostId, held.password, held.endpointBindingFingerprint,
        held.accountOwnerScopeId, held.accountGeneration)).assertTrue();
      handoff.clearAllExcept('test-user', 'ra2-host');
      expect(handoff.has('test-user', 'other-host')).assertFalse();
      expect(handoff.has('test-user', 'ra2-host')).assertTrue();
      handoff.clear('test-user', 'ra2-host');
    });
  });
}
