import { expect } from '@ohos/hypium';
import { auditedDescribe as describe, auditedIt as it } from '../main/ets/services/FocusedTestRegistrationAudit';
import {
  buildRustDeskProLoginRequest,
  buildRustDeskProMinimalLoginRequest,
  buildRustDeskProVerificationRequest,
  normalizeRustDeskProVerificationCode,
  parseRustDeskProVerificationResponse,
  normalizeRustDeskProServerUrl,
  parseRustDeskProAddressBookResponse,
  parseRustDeskProLoginResponse,
  parseRustDeskProAddressBookPage,
  parseRustDeskProPersonalAddressBookResponse,
  parseRustDeskProSharedAddressBookProfiles,
  rustDeskProApiRouteId,
  RustDeskProApiError,
  RustDeskProLoginChallenge,
  parseRustDeskProOidcProviders, parseRustDeskProOidcAuthorization, parseRustDeskProOidcQuery,
  RustDeskProOidcAuthorization
} from '../main/ets/services/RustDeskProApiPolicy';
import { jsonRecord } from './helpers/RecordTestUtils';

function apiRecord(raw: string): Record<string, Object> {
  return JSON.parse(raw) as Record<string, Object>;
}

export default function rustDeskProApiPolicyTest() {
  describe('RustDeskProApiPolicy', () => {
    it('parses_both_official_oidc_provider_formats', 0, () => {
      const oldOptions: Object = JSON.parse('["account", "oidc/company"]') as Object;
      expect(parseRustDeskProOidcProviders(oldOptions, 200)[0].name).assertEqual('company');
      const newOptions: Object = JSON.parse('["common-oidc/[{\\"name\\":\\"company\\"}]"]') as Object;
      expect(parseRustDeskProOidcProviders(newOptions, 200)[0].name).assertEqual('company');
      expect(parseRustDeskProOidcProviders(apiRecord('{}'), 404).length).assertEqual(0);
    });

    it('rejects_unsafe_oidc_links_and_accepts_authorization_queries', 0, () => {
      const safe = parseRustDeskProOidcAuthorization(apiRecord('{"code":"pending","url":"https://idp.example/authorize?client_id=client"}'), 200);
      expect(safe.code).assertEqual('pending');
      const urls: string[] = ['javascript:alert(1)', 'file:///etc/passwd', 'https://user:pass@idp.example/authorize'];
      for (const url of urls) {
        let code: string = '';
        const payload: RustDeskProOidcAuthorization = { code: 'pending', url };
        try { parseRustDeskProOidcAuthorization(payload, 200); }
        catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
        expect(code).assertEqual('invalid_response');
      }
    });

    it('separates_pending_oidc_from_rejection_and_success', 0, () => {
      expect(parseRustDeskProOidcQuery(apiRecord('{"error":"No authed oidc is found"}'), 200) === null).assertTrue();
      const result = parseRustDeskProOidcQuery(apiRecord('{"type":"access_token","access_token":"fixture"}'), 200);
      expect(result === null ? '' : result.accessToken).assertEqual('fixture');
      let code: string = '';
      try { parseRustDeskProOidcQuery(apiRecord('{"error":"denied"}'), 200); }
      catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(code).assertEqual('oidc_rejected');
    });

    it('keeps_the_sso_device_identity_for_additional_verification', 0, () => {
      let deviceId: string = '';
      let uuid: string = '';
      try {
        parseRustDeskProOidcQuery(apiRecord('{"type":"email_check","tfa_type":"tfa_check","secret":"fixture","user":{"name":"company-user"}}'),
          200, 'oidc-device', 'oidc-uuid');
      } catch (err) {
        if (err instanceof RustDeskProApiError && err.challenge !== undefined) {
          deviceId = err.challenge.deviceId;
          uuid = err.challenge.deviceUuid;
        }
      }
      expect(deviceId).assertEqual('oidc-device');
      expect(uuid).assertEqual('oidc-uuid');
    });
    it('normalizes_server_url_without_changing_scheme', 0, () => {
      expect(normalizeRustDeskProServerUrl('https://pro.example/api/')).assertEqual('https://pro.example');
      expect(normalizeRustDeskProServerUrl('http://10.0.0.2:21114///')).assertEqual('http://10.0.0.2:21114');
    });

    it('builds_client_compatible_login_body', 0, () => {
      const body = buildRustDeskProLoginRequest('alice', 'secret', 'rdh-device', 'uuid', '1.0.7');
      expect(body.type).assertEqual('account');
      expect(body.id).assertEqual('rdh-device');
      expect(body.deviceInfo.os).assertEqual('HarmonyOS');
    });

    it('builds_official_minimal_login_fallback_body', 0, () => {
      const body = buildRustDeskProMinimalLoginRequest(' alice ', 'secret');
      expect(body.username).assertEqual('alice');
      expect(body.password).assertEqual('secret');
      expect(jsonRecord(body)['type']).assertEqual(undefined);
      expect(jsonRecord(body)['deviceInfo']).assertEqual(undefined);
    });
    it('still_rejects_success_without_access_token', 0, () => {
      let code = '';

      try { parseRustDeskProLoginResponse({ 'user': { 'name': 'alice' } as Record<string, Object> } as Record<string, Object>, 200); }
      catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(code).assertEqual('invalid_response');
    });
    it('parses_successful_login_with_name_fallbacks', 0, () => {
      const full = parseRustDeskProLoginResponse({
        'access_token': 'token-value',
        'user': { 'id': 'u-1', 'name': 'alice', 'display_name': 'Alice' } as Record<string, Object>
      } as Record<string, Object>, 200);
      expect(full.accessToken).assertEqual('token-value');
      expect(full.userId).assertEqual('u-1');
      expect(full.username).assertEqual('alice');
      expect(full.displayName).assertEqual('Alice');
      expect(full.requiresTwoFactor).assertFalse();
      const minimal = parseRustDeskProLoginResponse({
        'access_token': 'token-value',
        'user': { 'name': 'bob' } as Record<string, Object>
      } as Record<string, Object>, 200);
      expect(minimal.userId).assertEqual('bob');
      expect(minimal.displayName).assertEqual('bob');
    });

    it('classifies_login_rejections', 0, () => {
      let rejected: RustDeskProApiError | null = null;
      try { parseRustDeskProLoginResponse({ 'error': 'remote_rejected' } as Record<string, Object>, 400); }
      catch (err) { rejected = err instanceof RustDeskProApiError ? err : null; }
      expect(rejected !== null && rejected.code === 'http_error').assertTrue();
      expect(rejected !== null && rejected.message.indexOf('HTTP 400') >= 0).assertTrue();
      let challenge: string = '';
      try { parseRustDeskProLoginResponse({ 'type': 'email_check' } as Record<string, Object>, 200); }
      catch (err) { challenge = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(challenge).assertEqual('verification_required');
      let denied: string = '';
      try { parseRustDeskProLoginResponse({ 'error': 'wrong password' } as Record<string, Object>, 200); }
      catch (err) { denied = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(denied).assertEqual('auth_error');
    });

    it('parses_legacy_address_book_data_string', 0, () => {
      const result = parseRustDeskProAddressBookResponse({
        'updated_at': 42,
        'data': JSON.stringify({ peers: [{ 'id': '123', 'alias': 'Office', 'hostname': 'pc-1' } as Record<string, Object>], tags: ['work'] })
      } as Record<string, Object>, 200);
      expect(result.updatedAt).assertEqual(42);
      expect(result.peers.length).assertEqual(1);
      expect(result.peers[0].id).assertEqual('123');
      expect(result.peers[0].alias).assertEqual('Office');
      expect(result.tags[0]).assertEqual('work');
    });

    it('maps_expired_token_to_stable_error_code', 0, () => {
      let code = '';
      try { parseRustDeskProAddressBookResponse({} as Record<string, Object>, 401); }
      catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(code).assertEqual('token_expired');
    });

    it('distinguishes_permissions_rate_limits_and_service_failures', 0, () => {
      const statuses: number[] = [403, 429, 503];
      const codes: string[] = ['permission_denied', 'rate_limited', 'service_unavailable'];
      for (let i = 0; i < statuses.length; i++) {
        let code: string = '';
        try { parseRustDeskProAddressBookResponse(apiRecord('{}'), statuses[i]); }
        catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
        expect(code).assertEqual(codes[i]);
      }
    });

    it('rejects_unknown_address_book_shapes_instead_of_clearing_devices', 0, () => {
      const payloads: string[] = ['{}', '{"data":"not-json"}', '{"data":{"message":"ok"}}'];
      for (const raw of payloads) {
        let code: string = '';
        try { parseRustDeskProAddressBookResponse(apiRecord(raw), 200); }
        catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
        expect(code).assertEqual('invalid_response');
      }
    });

    it('tolerates_third_party_panel_rows_as_1_2_0_did', 0, () => {
      const book = parseRustDeskProAddressBookResponse(apiRecord(
        '{"data":[{"id":123456789},{"id":"a1"},{"id":"a1"},{"id":""},{"alias":"no id"}]}'), 200);
      expect(book.peers.length).assertEqual(2);
      expect(book.peers[0].id).assertEqual('123456789');
      expect(book.skippedPeers).assertEqual(3);
      const page = parseRustDeskProAddressBookPage(apiRecord('{"total":"2","data":[{"id":"x"},{"id":"y"}]}'), 200);
      expect(page.total).assertEqual(2);
      const empty = parseRustDeskProAddressBookPage(apiRecord('{"total":0,"data":null}'), 200);
      expect(empty.addressBook.peers.length).assertEqual(0);
    });

    it('canonicalizes_api_authority_but_preserves_case_sensitive_paths', 0, () => {
      expect(normalizeRustDeskProServerUrl('HTTPS://API.EXAMPLE:443/Team/api/')).assertEqual('https://api.example/Team');
      expect(normalizeRustDeskProServerUrl('http://[2001:db8::1]:21114/api')).assertEqual('http://[2001:db8::1]:21114');
      const urls: string[] = ['https://user:pass@api.example', 'https://api.example?a=b',
        'https://api.example/#login', 'wss://api.example/ws/id', 'https://api.example:99999'];
      for (const url of urls) {
        let code: string = '';
        try { normalizeRustDeskProServerUrl(url); }
        catch (err) { code = err instanceof RustDeskProApiError ? err.code : ''; }
        expect(code).assertEqual('invalid_url');
      }
    });

    it('never_exposes_server_error_body_or_address_book_guid', 0, () => {
      let message = '';
      try {
        parseRustDeskProLoginResponse({
          'error': 'token=secret-value account=private-user'
        } as Record<string, Object>, 500);
      } catch (err) {
        message = err instanceof Error ? err.message : '';
      }
      expect(message.indexOf('secret-value')).assertEqual(-1);
      expect(message.indexOf('private-user')).assertEqual(-1);
      const routeId: string = rustDeskProApiRouteId(
        '/api/ab/peers?current=1&pageSize=100&ab=private-guid');
      expect(routeId).assertEqual('address_book_peers');
      expect(routeId.indexOf('private-guid')).assertEqual(-1);
    });

    it('falls_back_on_404_400_405_and_rejects_other_http_errors', 0, () => {
      // Older compatible servers lack the modern endpoints (8acb5b64a): 404,
      // 400 and 405 fall back to the legacy address book instead of failing.
      const statuses: number[] = [404, 400, 405];
      for (let i = 0; i < statuses.length; i++) {
        expect(parseRustDeskProPersonalAddressBookResponse(
          { 'error': 'endpoint_not_found' } as Record<string, Object>, statuses[i])).assertEqual('');
        expect(parseRustDeskProSharedAddressBookProfiles(
          { 'code': 'route_not_found' } as Record<string, Object>, statuses[i]).length).assertEqual(0);
      }
      let personal500: string = '';
      try { parseRustDeskProPersonalAddressBookResponse(
        { 'error': 'internal' } as Record<string, Object>, 500); }
      catch (err) { personal500 = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(personal500).assertEqual('service_unavailable');
      let shared502: string = '';
      try { parseRustDeskProSharedAddressBookProfiles(
        { 'message': 'bad gateway' } as Record<string, Object>, 502); }
      catch (err) { shared502 = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(shared502).assertEqual('service_unavailable');
      let expired: string = '';
      try { parseRustDeskProSharedAddressBookProfiles({} as Record<string, Object>, 401); }
      catch (err) { expired = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(expired).assertEqual('token_expired');
    });

    it('parses_modern_personal_address_book_page', 0, () => {
      expect(parseRustDeskProPersonalAddressBookResponse({ 'guid': 'ab-1' } as Record<string, Object>, 200)).assertEqual('ab-1');
      const page = parseRustDeskProAddressBookPage({ 'total': 1, 'data': [
        { 'id': '123', 'alias': 'Office', 'hostname': 'pc-1', 'platform': 'Windows' } as Record<string, Object>
      ] } as Record<string, Object>, 200);
      expect(page.total).assertEqual(1);
      expect(page.addressBook.peers.length).assertEqual(1);
      expect(page.addressBook.peers[0].platform).assertEqual('Windows');
    });

    it('parses_shared_address_book_profiles', 0, () => {
      const profiles = parseRustDeskProSharedAddressBookProfiles({
        'total': 1,
        'data': [{ 'guid': 'shared-1', 'name': 'Team' } as Record<string, Object>]
      } as Record<string, Object>, 200);
      expect(profiles.length).assertEqual(1);
      expect(profiles[0]).assertEqual('shared-1');
    });

    it('parses_official_email_and_tfa_challenges', 0, () => {
      let email: RustDeskProLoginChallenge | undefined = undefined;
      try {
        parseRustDeskProLoginResponse({
          'type': 'email_check', 'secret': 's-1',
          'user': { 'name': 'alice', 'email': 'a@example.com' } as Record<string, Object>
        } as Record<string, Object>, 200, 'typed', 'rdh-1', 'uuid-1');
      } catch (err) { email = err instanceof RustDeskProApiError ? err.challenge : undefined; }
      expect(email !== undefined && email.kind === 'email').assertTrue();
      expect(email !== undefined && email.secret === 's-1' && email.username === 'alice').assertTrue();
      expect(email !== undefined && email.deviceId === 'rdh-1' && email.deviceUuid === 'uuid-1').assertTrue();
      let tfa: RustDeskProLoginChallenge | undefined = undefined;
      try {
        parseRustDeskProLoginResponse({ 'type': 'email_check', 'tfa_type': 'tfa_check', 'secret': 's-2' } as
          Record<string, Object>, 200, ' bob ', 'rdh-2', 'uuid-2');
      } catch (err) { tfa = err instanceof RustDeskProApiError ? err.challenge : undefined; }
      expect(tfa !== undefined && tfa.kind === 'tfa' && tfa.username === 'bob').assertTrue();
      let unknownCode: string = '';
      try {
        parseRustDeskProLoginResponse({ 'type': 'email_check', 'tfa_type': 'sms' } as Record<string, Object>, 200);
      } catch (err) { unknownCode = err instanceof RustDeskProApiError ? err.code : ''; }
      expect(unknownCode).assertEqual('invalid_response');
    });

    it('builds_official_verification_body_without_password', 0, () => {
      const challenge: RustDeskProLoginChallenge = {
        kind: 'tfa', secret: 's-2', username: 'bob', email: '', deviceId: 'rdh-2', deviceUuid: 'uuid-2'
      };
      const tfaBody = jsonRecord(buildRustDeskProVerificationRequest(challenge, '123456', '1.2.1'));
      expect(tfaBody['type']).assertEqual('email_code');
      expect(tfaBody['verificationCode']).assertEqual('123456');
      expect(tfaBody['tfaCode']).assertEqual('123456');
      expect(tfaBody['secret']).assertEqual('s-2');
      expect(tfaBody['id']).assertEqual('rdh-2');
      expect(tfaBody['password']).assertEqual(undefined);
      challenge.kind = 'email';
      const emailBody = jsonRecord(buildRustDeskProVerificationRequest(challenge, 'AB12CD', '1.2.1'));
      expect(emailBody['verificationCode']).assertEqual('AB12CD');
      expect(emailBody['tfaCode']).assertEqual(undefined);
    });

    it('normalizes_verification_codes', 0, () => {
      expect(normalizeRustDeskProVerificationCode('tfa', ' 123 456 ')).assertEqual('123456');
      expect(normalizeRustDeskProVerificationCode('tfa', '12a456')).assertEqual('');
      expect(normalizeRustDeskProVerificationCode('tfa', '12345')).assertEqual('');
      expect(normalizeRustDeskProVerificationCode('email', ' Ab12 ')).assertEqual('Ab12');
      expect(normalizeRustDeskProVerificationCode('email', '   ')).assertEqual('');
    });

    it('keeps_challenge_when_verification_is_rejected', 0, () => {
      const challenge: RustDeskProLoginChallenge = {
        kind: 'email', secret: 's-1', username: 'alice', email: '', deviceId: 'rdh-1', deviceUuid: 'uuid-1'
      };
      let rejected: RustDeskProApiError | null = null;
      try { parseRustDeskProVerificationResponse({ 'error': 'Wrong code' } as Record<string, Object>, 400, challenge); }
      catch (err) { rejected = err instanceof RustDeskProApiError ? err : null; }
      expect(rejected !== null && rejected.code === 'verification_rejected').assertTrue();
      expect(rejected !== null && rejected.challenge === challenge).assertTrue();
      const ok = parseRustDeskProVerificationResponse({
        'type': 'access_token', 'access_token': 'tok', 'user': { 'name': 'alice' } as Record<string, Object>
      } as Record<string, Object>, 200, challenge);
      expect(ok.accessToken).assertEqual('tok');
    });
  });
}
