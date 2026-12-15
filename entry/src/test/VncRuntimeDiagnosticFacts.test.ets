import { describe, expect, it } from '@ohos/hypium';
import {
  copyDiagnosticVncFlowFacts,
  DiagnosticVncFlowFacts,
  diagnosticVncFlowFacts,
  diagnosticVncFlowFactsAreValid,
  parseDiagnosticVncFlowFacts
} from '../main/ets/services/VncRuntimeDiagnosticFacts';

export default function vncRuntimeDiagnosticFactsTest(): void {
  describe('VncRuntimeDiagnosticFacts', (): void => {
    it('defaults_a_snapshot_without_vnc_fields_to_empty_valid_facts', 0, (): void => {
      const facts: DiagnosticVncFlowFacts = diagnosticVncFlowFacts({});
      expect(diagnosticVncFlowFactsAreValid(facts)).assertTrue();
      expect(facts.phase).assertEqual('unknown');
      expect(facts.sourceEncoding).assertEqual(-1);
      expect(facts.securityTypesOffered).assertEqual('');
    });

    it('drops_unknown_tokens_and_keeps_protocol_numbers', 0, (): void => {
      const facts: DiagnosticVncFlowFacts = diagnosticVncFlowFacts({
        vncPhase: 'desktop-name', vncSecurityTypesOffered: 'host-a', vncServerMessages: -1
      });
      expect(facts.phase).assertEqual('unknown');
      expect(facts.securityTypesOffered).assertEqual('');
      expect(facts.serverMessages).assertEqual(0);
      const offered: DiagnosticVncFlowFacts = diagnosticVncFlowFacts({
        vncPhase: 'streaming', vncSecurityTypesOffered: '1,2,16', vncFirstFrameSamples: 144,
        vncFirstFrameLitSamples: 0, vncRequestReissues: 3, vncSourceEncoding: 16
      });
      expect(offered.phase).assertEqual('streaming');
      expect(offered.securityTypesOffered).assertEqual('1,2,16');
      expect(offered.firstFrameLitSamples).assertEqual(0);
      expect(offered.requestReissues).assertEqual(3);
    });

    it('accepts_every_phase_the_engine_reports', 0, (): void => {
      const phases: string[] = ['idle', 'tcp_connect', 'tls', 'banner', 'security_types', 'auth',
        'security_result', 'server_init', 'first_update', 'streaming'];
      phases.forEach((phase: string): void => {
        const facts: DiagnosticVncFlowFacts = diagnosticVncFlowFacts({ vncPhase: phase, vncSourceEncoding: -260 });
        expect(facts.phase).assertEqual(phase);
        expect(facts.sourceEncoding).assertEqual(-260);
        expect(diagnosticVncFlowFactsAreValid(facts)).assertTrue();
      });
    });

    it('round_trips_only_the_exact_shape', 0, (): void => {
      const facts: DiagnosticVncFlowFacts = diagnosticVncFlowFacts({ vncPhase: 'first_update' });
      const parsed: DiagnosticVncFlowFacts | null =
        parseDiagnosticVncFlowFacts(JSON.parse(JSON.stringify(copyDiagnosticVncFlowFacts(facts))) as Object);
      expect(parsed === null ? '' : parsed.phase).assertEqual('first_update');
      const extra: Record<string, Object> = JSON.parse(JSON.stringify(facts)) as Record<string, Object>;
      extra['hostName'] = 'desk';
      expect(parseDiagnosticVncFlowFacts(extra as Object)).assertNull();
    });
  });
}
