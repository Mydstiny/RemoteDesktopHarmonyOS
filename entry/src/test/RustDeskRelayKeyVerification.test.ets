import { describe, it, expect } from '@ohos/hypium';
import {
  RustDeskRelayConnectionKey,
  rustDeskRelayKeyForConnection,
  resolveRustDeskRelayKey
} from '../main/ets/services/RustDeskRelayKeyPolicy';
import {
  rustDeskRelayKeyProbePeerId,
  rustDeskRelayKeyVerdict,
  rustDeskRelayKeyVerdictMessage
} from '../main/ets/services/RustDeskRelayKeyVerificationPolicy';
import {
  rustDeskAddressBookModeFor,
  rustDeskAddressBookTitle,
  rustDeskDefaultAddressBookApi,
  rustDeskProfileForAddressBookMode
} from '../main/ets/services/RustDeskControlPlanePolicy';

const PUBLIC_KEY: string = 'OeVuKk5nlHiXp+APNn0Y3pC1Iwpwn44JGqrQCsWqmBw=';

export default function rustDeskRelayKeyVerificationTest(): void {
  describe('RustDeskRelayKeyVerification', (): void => {
    it('connection_key_sends_the_canonical_public_key_for_legacy_pasted_text', 0, (): void => {
      // Rows saved before save-time normalisation still hold what was pasted;
      // hbbs compares licence_key verbatim, so the raw text is a key mismatch.
      const pasted: RustDeskRelayConnectionKey =
        rustDeskRelayKeyForConnection(PUBLIC_KEY + '\n', 'auto');
      expect(pasted.key).assertEqual(PUBLIC_KEY);
      expect(pasted.ffiMode).assertEqual(1);
      expect(pasted.empty).assertFalse();
      const wrapped: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection(
        ' key = "OeVuKk5nlHiXp-APNn0Y3pC1Iwpwn44JGqrQCsWqmBw" ', 'server_public_key');
      expect(wrapped.key).assertEqual(PUBLIC_KEY);
    });

    it('connection_key_reports_an_empty_key', 0, (): void => {
      const empty: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection('  ', 'auto');
      expect(empty.key).assertEqual('');
      expect(empty.empty).assertTrue();
      expect(empty.locked).assertFalse();
    });

    it('auto_shared_key_drops_copied_edge_whitespace_but_explicit_shared_keeps_it', 0, (): void => {
      const auto: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection(' tenant-key:42 \n', 'auto');
      expect(auto.ffiMode).assertEqual(2);
      expect(auto.key).assertEqual('tenant-key:42');
      expect(resolveRustDeskRelayKey(' tenant-key:42 \n', 'auto', false).value).assertEqual('tenant-key:42');
      const explicit: RustDeskRelayConnectionKey =
        rustDeskRelayKeyForConnection(' =tenant=\n', 'shared_access_key');
      expect(explicit.ffiMode).assertEqual(2);
      expect(explicit.key).assertEqual(' =tenant=\n');
    });

    it('connection_key_keeps_locked_legacy_ciphertext_for_the_native_error', 0, (): void => {
      const locked: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection('1:encrypted', 'auto');
      expect(locked.key).assertEqual('1:encrypted');
      expect(locked.ffiMode).assertEqual(1);
      expect(locked.locked).assertTrue();
    });

    it('verdict_reads_only_structured_key_answers', 0, (): void => {
      expect(rustDeskRelayKeyVerdict(2, 1)).assertEqual('accepted');
      expect(rustDeskRelayKeyVerdict(1, 0)).assertEqual('accepted');
      expect(rustDeskRelayKeyVerdict(0, 7)).assertEqual('rejected');
      expect(rustDeskRelayKeyVerdict(0, 8)).assertEqual('license_overuse');
      expect(rustDeskRelayKeyVerdict(0, 2)).assertEqual('unreachable');
      expect(rustDeskRelayKeyVerdict(0, 4)).assertEqual('unreachable');
      expect(rustDeskRelayKeyVerdict(0, 3)).assertEqual('unverified');
      expect(rustDeskRelayKeyVerdict(0, 5)).assertEqual('unverified');
      // An untokened check refused at once: a panel that only accepts logged-in connections.
      expect(rustDeskRelayKeyVerdict(0, 9)).assertEqual('login_required');
    });

    it('verdict_messages_point_at_the_public_key_file', 0, (): void => {
      expect(rustDeskRelayKeyVerdictMessage('rejected', true)).assertContain('id_ed25519.pub');
      expect(rustDeskRelayKeyVerdictMessage('rejected', false)).assertContain('不一致');
      expect(rustDeskRelayKeyVerdictMessage('accepted', false)).assertContain('已通过');
      expect(rustDeskRelayKeyVerdictMessage('login_required', false)).assertContain('Server Pro');
      expect(rustDeskRelayKeyVerdictMessage('login_required', false, true)).assertContain('登录 Server Pro 账号');
    });

    it('probe_peer_id_is_never_a_numeric_rustdesk_id', 0, (): void => {
      const id: string = rustDeskRelayKeyProbePeerId('3F2a-91-zz');
      expect(id).assertEqual('rdkeycheck-3f2a91');
      expect(rustDeskRelayKeyProbePeerId('')).assertEqual('rdkeycheck-0');
    });

    it('address_book_mode_follows_profile_and_backfilled_api', 0, (): void => {
      expect(rustDeskAddressBookModeFor('oss_key_only', '')).assertEqual('none');
      expect(rustDeskAddressBookModeFor('oss_key_only', 'http://ab.example.com:21114')).assertEqual('sync');
      expect(rustDeskAddressBookModeFor('third_party_api_only', '')).assertEqual('sync');
      expect(rustDeskAddressBookModeFor('third_party_control_plane', '')).assertEqual('sync');
      expect(rustDeskAddressBookModeFor('official_server_pro_token', '')).assertEqual('server_pro');
      expect(rustDeskAddressBookTitle('official_server_pro_token')).assertEqual('Server Pro');
      expect(rustDeskAddressBookTitle('third_party_api_only')).assertEqual('地址簿');
    });

    it('address_book_choice_maps_to_a_profile_without_projecting_tokens', 0, (): void => {
      expect(rustDeskProfileForAddressBookMode('none', 'auto', 'third_party_api_only'))
        .assertEqual('oss_key_only');
      expect(rustDeskProfileForAddressBookMode('none', 'shared_access_key', 'oss_key_only'))
        .assertEqual('oss_shared_access_key');
      expect(rustDeskProfileForAddressBookMode('sync', 'auto', 'oss_key_only'))
        .assertEqual('third_party_api_only');
      expect(rustDeskProfileForAddressBookMode('sync', 'auto', 'third_party_control_plane'))
        .assertEqual('third_party_control_plane');
      expect(rustDeskProfileForAddressBookMode('server_pro', 'auto', 'oss_key_only'))
        .assertEqual('official_server_pro_token');
    });

    it('default_address_book_api_uses_port_21114_on_the_id_host', 0, (): void => {
      expect(rustDeskDefaultAddressBookApi('hbbs.example.com')).assertEqual('http://hbbs.example.com:21114');
      expect(rustDeskDefaultAddressBookApi('2001:db8::1')).assertEqual('http://[2001:db8::1]:21114');
      expect(rustDeskDefaultAddressBookApi(' ')).assertEqual('');
    });
  });
}
