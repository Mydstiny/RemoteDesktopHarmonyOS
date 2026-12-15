import { describe, it, expect } from '@ohos/hypium';
import {
  HOST_AUTH_POPUP_SCHEMA_VERSION,
  HostAuthPopupRecord,
  canRdpBypassCertificatePreflightForHost,
  canRustDeskBypassAuthPopup,
  canSshUseHeadlessPreflight,
  canVncBypassPlaintextConfirm,
  canVncBypassTrustedTlsProbeSheet,
  canonicalHostAuthPopupId,
  createHostAuthPopupRecord,
  defaultHostAuthPopupRecord,
  evaluateRdpAuthPopupEligibility,
  evaluateRustDeskAuthPopupEligibility,
  evaluateSshAuthPopupEligibility,
  evaluateVncAuthPopupEligibility,
  hostAuthPopupStorageKey,
  isHostAuthPopupRecordEffective,
  parseHostAuthPopupRecord,
  serializeHostAuthPopupRecord
} from '../main/ets/services/HostAuthPopupPolicy';

export default function hostAuthPopupPolicyTest(): void {
  describe('HostAuthPopupPolicy', (): void => {
    it('canonicalizes_vnc_prefix_and_scopes_owner_keys', 0, (): void => {
      expect(canonicalHostAuthPopupId('vnc', 'vnc:abc-1')).assertEqual('abc-1');
      expect(canonicalHostAuthPopupId('vnc', 'abc-1')).assertEqual('abc-1');
      expect(canonicalHostAuthPopupId('rustdesk', 'rd-1')).assertEqual('rd-1');
      expect(hostAuthPopupStorageKey('', 'vnc', 'vnc:abc-1')).assertEqual('v1|device-local|vnc:abc-1');
      expect(hostAuthPopupStorageKey('owner-a', 'rdp', 'h1')).assertEqual('v1|owner-a|rdp:h1');
      expect(hostAuthPopupStorageKey('owner-a', 'ssh', '   ')).assertEqual('');
    });

    it('parses_valid_records_and_fails_closed_on_corrupt_or_oversized_payloads', 0, (): void => {
      const rec: HostAuthPopupRecord = createHostAuthPopupRecord(true, 'fp-123', 1700000000000, 1700000001000);
      const encoded: string = serializeHostAuthPopupRecord(rec);
      const parsed: HostAuthPopupRecord = parseHostAuthPopupRecord(encoded);
      expect(parsed.version).assertEqual(HOST_AUTH_POPUP_SCHEMA_VERSION);
      expect(parsed.suppressPopup).assertTrue();
      expect(parsed.routeBindingFingerprint).assertEqual('fp-123');
      expect(parsed.acknowledgedRiskAtMs).assertEqual(1700000000000);

      expect(parseHostAuthPopupRecord('').suppressPopup).assertFalse();
      expect(parseHostAuthPopupRecord('{bad json').suppressPopup).assertFalse();
      expect(parseHostAuthPopupRecord('{"version":2,"suppressPopup":true}').suppressPopup).assertFalse();
      expect(parseHostAuthPopupRecord('{"version":1,"suppressPopup":"yes"}').suppressPopup).assertFalse();
      expect(parseHostAuthPopupRecord('x'.repeat(600)).suppressPopup).assertFalse();
    });

    it('enforces_rustdesk_bypass_preconditions_and_draft_protection', 0, (): void => {
      const optedOut: HostAuthPopupRecord = createHostAuthPopupRecord(true);
      const defaultRec: HostAuthPopupRecord = defaultHostAuthPopupRecord();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: false, authMode: 'password',
        passwordPresent: true, passwordConfigured: true, hasPendingDraft: false, record: optedOut
      })).assertTrue();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: false, authMode: 'password',
        passwordPresent: true, passwordConfigured: true, hasPendingDraft: true, record: optedOut
      })).assertFalse();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: false, authMode: 'password',
        passwordPresent: false, passwordConfigured: true, hasPendingDraft: false, record: optedOut
      })).assertFalse();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: false, authMode: 'request_approval',
        passwordPresent: false, passwordConfigured: false, hasPendingDraft: false, record: optedOut
      })).assertTrue();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: true, authMode: 'request_approval',
        passwordPresent: false, passwordConfigured: false, hasPendingDraft: false, record: optedOut
      })).assertFalse();

      expect(canRustDeskBypassAuthPopup({
        protocol: 'rustdesk', directEnabled: false, authMode: 'password',
        passwordPresent: true, passwordConfigured: true, hasPendingDraft: false, record: defaultRec
      })).assertFalse();
    });

    it('enforces_ssh_and_vnc_tls_and_vnc_plaintext_redlines', 0, (): void => {
      const optedOut: HostAuthPopupRecord = createHostAuthPopupRecord(true);
      expect(canSshUseHeadlessPreflight({ protocol: 'ssh', record: optedOut })).assertTrue();
      expect(canSshUseHeadlessPreflight({ protocol: 'rdp', record: optedOut })).assertFalse();

      expect(canVncBypassTrustedTlsProbeSheet(true, true, optedOut)).assertTrue();
      expect(canVncBypassTrustedTlsProbeSheet(true, false, optedOut)).assertFalse();
      expect(canVncBypassTrustedTlsProbeSheet(false, true, optedOut)).assertFalse();

      const plainAck: HostAuthPopupRecord = createHostAuthPopupRecord(true, 'ep-hash-1', 1700000000000);
      expect(canVncBypassPlaintextConfirm({
        tlsRequired: false, securityPolicy: 'trusted_network', isAppleHp: false,
        endpointBindingFingerprint: 'ep-hash-1', record: plainAck
      })).assertTrue();
      // secure_only never allows plaintext bypass
      expect(canVncBypassPlaintextConfirm({
        tlsRequired: false, securityPolicy: 'secure_only', isAppleHp: false,
        endpointBindingFingerprint: 'ep-hash-1', record: plainAck
      })).assertFalse();
      // Changed endpoint fingerprint invalidates bypass
      expect(canVncBypassPlaintextConfirm({
        tlsRequired: false, securityPolicy: 'allow_plaintext', isAppleHp: false,
        endpointBindingFingerprint: 'ep-hash-2', record: plainAck
      })).assertFalse();
      // Missing risk acknowledgement fails closed
      expect(canVncBypassPlaintextConfirm({
        tlsRequired: false, securityPolicy: 'allow_plaintext', isAppleHp: false,
        endpointBindingFingerprint: 'ep-hash-1', record: createHostAuthPopupRecord(true, 'ep-hash-1', 0)
      })).assertFalse();
      // Apple HP never uses plaintext bypass
      expect(canVncBypassPlaintextConfirm({
        tlsRequired: false, securityPolicy: 'allow_plaintext', isAppleHp: true,
        endpointBindingFingerprint: 'ep-hash-1', record: plainAck
      })).assertFalse();
    });

    it('restricts_rdp_per_host_skip_to_direct_routes_with_route_binding', 0, (): void => {
      const rdpRec: HostAuthPopupRecord = createHostAuthPopupRecord(true, 'rdp-route-v2|direct');
      expect(canRdpBypassCertificatePreflightForHost({
        globalSkipEnabled: false, endpointMode: 'direct_rdp',
        routeIdentity: 'rdp-route-v2|direct', record: rdpRec
      })).assertTrue();
      expect(canRdpBypassCertificatePreflightForHost({
        globalSkipEnabled: false, endpointMode: 'direct_rdp',
        routeIdentity: 'rdp-route-v2|other', record: rdpRec
      })).assertFalse();
      expect(canRdpBypassCertificatePreflightForHost({
        globalSkipEnabled: true, endpointMode: 'microsoft_rd_gateway',
        routeIdentity: 'rdp-route-v2|direct', record: rdpRec
      })).assertFalse();
      expect(isHostAuthPopupRecordEffective(rdpRec, 'rdp-route-v2|direct', false)).assertTrue();
    });

    it('evaluates_ui_eligibility_accurately_across_protocols', 0, (): void => {
      expect(evaluateRustDeskAuthPopupEligibility(false, 'password', false).readyNow).assertFalse();
      expect(evaluateRustDeskAuthPopupEligibility(false, 'request_approval', false).readyNow).assertTrue();
      expect(evaluateSshAuthPopupEligibility(false).reasonCode).assertEqual('ssh_untrusted_first_connect');
      expect(evaluateVncAuthPopupEligibility(true, false, 'trusted_network', false).configurable).assertFalse();
      expect(evaluateVncAuthPopupEligibility(false, false, 'secure_only', false).configurable).assertFalse();
      expect(evaluateVncAuthPopupEligibility(false, false, 'trusted_network', false).requiresRiskConfirm).assertTrue();
      expect(evaluateRdpAuthPopupEligibility('microsoft_rd_gateway', false).configurable).assertFalse();
      expect(evaluateRdpAuthPopupEligibility('direct_rdp', true).reasonCode).assertEqual('rdp_global_skip_on');
    });
  });
}
