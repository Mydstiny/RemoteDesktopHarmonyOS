import { describe, it, expect } from '@ohos/hypium';
import {
  createSshTerminalSearchRequest,
  decodeSshTerminalSearchRequest,
  decodeSshTerminalSearchResult,
  defaultSshTerminalSearchOptions,
  encodeSshTerminalSearchRequest,
  sshTerminalSearchResultLabel,
  SshTerminalSearchOptions,
  validateSshTerminalSearchQuery
} from '../main/ets/services/ssh/search/SshTerminalSearchPolicy';
export default function sshTerminalSearchShortcutPolicyTest(): void {
  describe('SshTerminalSearchShortcutPolicy', (): void => {
    it('validates_empty_long_and_invalid_regex_queries', 0, (): void => {
      const options: SshTerminalSearchOptions = defaultSshTerminalSearchOptions();
      expect(validateSshTerminalSearchQuery('', options).errorCode).assertEqual('empty_query');
      expect(validateSshTerminalSearchQuery('x'.repeat(513), options).errorCode)
        .assertEqual('query_too_long');
      options.regex = true;
      expect(validateSshTerminalSearchQuery('[', options).errorCode).assertEqual('invalid_regex');
      expect(validateSshTerminalSearchQuery('^ok$', options).valid).assertTrue();
    });

    it('encodes_only_valid_search_requests', 0, (): void => {
      const options: SshTerminalSearchOptions = defaultSshTerminalSearchOptions();
      options.caseSensitive = true;
      const request = createSshTerminalSearchRequest(7, 'Error', 'previous', options);
      expect(request !== null).assertTrue();
      expect(encodeSshTerminalSearchRequest(request!).indexOf('Error') > 0).assertTrue();
      expect(createSshTerminalSearchRequest(0, 'x', 'next', options)).assertNull();
    });

    it('decodes_only_whitelisted_search_bridge_requests', 0, (): void => {
      const decoded = decodeSshTerminalSearchRequest(JSON.stringify({
        requestId: 3,
        query: 'fatal',
        direction: 'next',
        options: { 'caseSensitive': false, 'wholeWord': true, 'regex': false } as Record<string, Object>,
        password: 'must-not-cross-bridge'
      }));
      expect(decoded !== null).assertTrue();
      expect(JSON.stringify(decoded).indexOf('password')).assertEqual(-1);
      expect(decodeSshTerminalSearchRequest(JSON.stringify({
        requestId: 3,
        query: 'fatal',
        direction: 'sideways',
        options: { 'caseSensitive': false, 'wholeWord': true, 'regex': false } as Record<string, Object>
      }))).assertNull();
    });

    it('decodes_double_encoded_results_and_rejects_stale_ids', 0, (): void => {
      const raw: string = JSON.stringify(JSON.stringify({
        requestId: 8,
        found: true,
        resultIndex: 1,
        resultCount: 3,
        elapsedMs: 4.24,
        errorCode: ''
      }));
      const result = decodeSshTerminalSearchResult(raw, 8);
      expect(result.found).assertTrue();
      expect(result.resultIndex).assertEqual(1);
      expect(result.elapsedMs).assertEqual(4.2);
      expect(sshTerminalSearchResultLabel(result)).assertEqual('2 / 3');
      expect(decodeSshTerminalSearchResult(raw, 9).errorCode).assertEqual('stale_result');
    });
  });
}
