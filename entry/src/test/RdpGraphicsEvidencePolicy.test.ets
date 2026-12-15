import { describe, expect, it } from '@ohos/hypium';
import { RdpGfxEvidenceStats, RdpRenderStats, RdpWireCodecStats } from '../main/ets/types/rdpnapi';
import { EMPTY_RDP_RENDER_STATS } from '../main/ets/components/RdpDiagnosticsHud';
import {
  DiagnosticRdpGraphicsFacts,
  copyDiagnosticRdpGraphicsFacts,
  diagnosticRdpGraphicsFactsAreValid,
  parseDiagnosticRdpGraphicsFacts,
  rdpGraphicsFactsFromRenderStats,
  rdpDecodeLabel,
  rdpGraphicsPresentationLabel,
  rdpH264StatusLabel,
  rdpProgressiveV2Label,
  rdpWireCodecBadge,
  rdpWireCodecLabel,
  rdpWireCodecMixLabel
} from '../main/ets/services/RdpGraphicsEvidencePolicy';

function gfxEvidence(): RdpGfxEvidenceStats {
  return {
    requestedApplied: true, compiledGfx: true, compiledH264: true, h264PathSafe: false,
    supportGraphicsPipeline: true, remoteFxCodec: true, h264Advertised: false,
    fallbackConsumed: false, fallbackReason: '', capsAdvertisedCount: 6,
    capsAdvertisedMaxVersion: '10.7', capsAdvertisedAvc: false, capsConfirmed: false,
    capsConfirmedVersion: 'unknown', capsConfirmedFlags: 0, capsConfirmedAvc: false,
    surfaceCommands: 0, surfaceCommandBytes: 0, avcSurfaceCommands: 0,
    unknownCodecCommands: 0, wireCodecMask: 0, wireCodec: 'none',
    surfaceBitsOtherCommands: 0, codecs: [], userGraphicsMode: 'auto'
  };
}

function codecRow(codec: string, commands: number, bytes: number, decodeUs: number,
  decodeMaxUs: number, failures: number): RdpWireCodecStats {
  return { codec: codec, commands: commands, bytes: bytes, decodeUs: decodeUs, decodeMaxUs: decodeMaxUs,
    failures: failures };
}

function stats(gfx: RdpGfxEvidenceStats | undefined, mode: string,
  channelConnected: boolean): RdpRenderStats {
  const result: RdpRenderStats = JSON.parse(JSON.stringify(EMPTY_RDP_RENDER_STATS)) as RdpRenderStats;
  result.graphicsMode = mode;
  result.gfxChannelConnected = channelConnected;
  result.copiedBytes = 8294400;
  result.gfxEvidence = gfx;
  return result;
}

export default function rdpGraphicsEvidencePolicyTest(): void {
  describe('RdpGraphicsEvidencePolicy', () => {
    it('keeps missing native evidence distinct from an observed codec', 0, () => {
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(undefined, 'unknown', false));
      expect(facts.evidenceLevel).assertEqual('missing');
      expect(facts.wireCodec).assertEqual('none');
      expect(facts.h264Status).assertEqual('unknown');
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
    });

    it('labels a requested GFX mode without wire evidence as configured, not observed', 0, () => {
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfxEvidence(), 'gfx', false));
      expect(facts.evidenceLevel).assertEqual('configured');
      expect(facts.requestedMode).assertEqual('gfx');
      expect(facts.presentation).assertEqual('gdi_bgra');
      expect(facts.h264Status).assertEqual('gated_off');
      expect(facts.copiedBytes).assertEqual(8294400);
      expect(facts.wireBytes).assertEqual(0);
      expect(rdpGraphicsPresentationLabel(facts)).assertEqual('GFX 未连接（GDI 呈现）');
      expect(rdpWireCodecLabel(facts)).assertEqual('无 GFX / 经典 RemoteFX 帧（位图更新）');
    });

    it('reports the observed RemoteFX wire codec and server-disabled AVC', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.capsConfirmed = true;
      gfx.capsConfirmedVersion = '10.7';
      gfx.capsConfirmedAvc = false;
      gfx.surfaceCommands = 120;
      gfx.surfaceCommandBytes = 640000;
      gfx.wireCodec = 'remotefx';
      gfx.wireCodecMask = 1 << 3;
      gfx.h264Advertised = true;
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gfx-h264', true));
      expect(facts.evidenceLevel).assertEqual('observed_native');
      expect(facts.presentation).assertEqual('gfx_gdi_consumer');
      expect(facts.wireCodec).assertEqual('remotefx');
      expect(facts.wireBytes).assertEqual(640000);
      expect(facts.h264Status).assertEqual('server_disabled');
      expect(rdpH264StatusLabel(facts)).assertEqual('服务端确认不使用');
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
    });

    it('claims H.264 only after AVC surface commands are observed', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.h264Advertised = true;
      gfx.capsConfirmed = true;
      gfx.capsConfirmedVersion = '10.7';
      gfx.capsConfirmedAvc = true;
      const allowed: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gfx-h264', true));
      expect(allowed.h264Status).assertEqual('allowed_not_used');
      gfx.surfaceCommands = 10;
      gfx.avcSurfaceCommands = 9;
      gfx.wireCodec = 'avc420';
      const used: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gfx-h264', true));
      expect(used.h264Status).assertEqual('in_use');
      expect(rdpWireCodecLabel(used)).assertEqual('H.264 AVC420');
    });

    it('closes unknown native strings and records the scoped fallback reason', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.fallbackConsumed = true;
      gfx.fallbackReason = 'resize-failed';
      gfx.capsAdvertisedMaxVersion = '99.9';
      gfx.surfaceCommands = 3;
      gfx.wireCodec = 'some-new-codec';
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gdi', false));
      expect(facts.fallbackReason).assertEqual('resize-failed');
      expect(facts.capsAdvertisedMaxVersion).assertEqual('unknown');
      expect(facts.wireCodec).assertEqual('unknown');
      expect(rdpGraphicsPresentationLabel(facts)).assertEqual('GFX 未连接（本次回退 GDI）');
      gfx.fallbackReason = 'host=10.0.0.1';
      expect(rdpGraphicsFactsFromRenderStats(stats(gfx, 'gdi', false)).fallbackReason)
        .assertEqual('unknown');
    });

    it('keeps frames with only out-of-catalog codec ids as unknown evidence', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.surfaceCommands = 5;
      gfx.unknownCodecCommands = 5;
      gfx.wireCodec = 'none';
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gfx', true));
      expect(facts.wireCodec).assertEqual('unknown');
      expect(facts.evidenceLevel).assertEqual('observed_native');
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
    });

    it('round-trips through the strict parser and rejects inconsistent or extra fields', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.capsConfirmed = true;
      gfx.capsConfirmedVersion = '10.7';
      gfx.surfaceCommands = 4;
      gfx.wireCodec = 'planar';
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(gfx, 'gfx', true));
      const parsed: DiagnosticRdpGraphicsFacts | null =
        parseDiagnosticRdpGraphicsFacts(JSON.parse(JSON.stringify(facts)) as Object);
      expect(parsed !== null).assertTrue();
      expect(JSON.stringify(parsed)).assertEqual(JSON.stringify(copyDiagnosticRdpGraphicsFacts(facts)));

      const extra: Record<string, Object> = JSON.parse(JSON.stringify(facts)) as Record<string, Object>;
      extra['host'] = '10.0.0.1';
      expect(parseDiagnosticRdpGraphicsFacts(extra as Object) === null).assertTrue();

      const forged: DiagnosticRdpGraphicsFacts = copyDiagnosticRdpGraphicsFacts(facts);
      forged.h264Status = 'in_use';
      expect(diagnosticRdpGraphicsFactsAreValid(forged)).assertFalse();
      const codecWithoutFrames: DiagnosticRdpGraphicsFacts = copyDiagnosticRdpGraphicsFacts(facts);
      codecWithoutFrames.surfaceCommands = 0;
      codecWithoutFrames.avcSurfaceCommands = 0;
      expect(diagnosticRdpGraphicsFactsAreValid(codecWithoutFrames)).assertFalse();
    });

    it('keeps a minority Progressive codec visible next to a dominant ClearCodec', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.capsConfirmed = true;
      gfx.capsConfirmedVersion = '10.7';
      gfx.surfaceCommands = 100;
      gfx.surfaceCommandBytes = 90000;
      gfx.wireCodec = 'clearcodec';
      gfx.wireCodecMask = (1 << 8) | (1 << 9) | (1 << 10);
      gfx.codecs = [codecRow('clearcodec', 70, 30000, 6500, 400, 0), codecRow('progressive', 25, 55000, 50000, 9000, 1),
        codecRow('planar', 5, 5000, 500, 200, 0)];
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gfx', true));
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
      expect(facts.wireCodec).assertEqual('clearcodec');
      expect(facts.codecs.length).assertEqual(3);
      expect(facts.decodeUs).assertEqual(57000);
      expect(facts.decodeMaxUs).assertEqual(9000);
      expect(facts.decodeFailures).assertEqual(1);
      expect(rdpWireCodecMixLabel(facts)).assertEqual('ClearCodec 70% · Progressive（RemoteFX 自适应） 25% · Planar 5%');
      expect(rdpDecodeLabel(facts)).assertEqual('平均 0.57 ms · 最大 9.00 ms · 失败 1');
      expect(rdpProgressiveV2Label(facts)).assertEqual('');
      const parsed: DiagnosticRdpGraphicsFacts | null =
        parseDiagnosticRdpGraphicsFacts(JSON.parse(JSON.stringify(facts)) as Object);
      expect(parsed !== null).assertTrue();
      expect(JSON.stringify(parsed)).assertEqual(JSON.stringify(facts));
    });

    it('labels classic RemoteFX through SurfaceBits instead of GDI bitmap', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.supportGraphicsPipeline = false;
      gfx.wireCodec = 'classic_remotefx';
      gfx.wireCodecMask = 0x10000;
      gfx.codecs = [codecRow('classic_remotefx', 40, 120000, 80000, 4000, 2)];
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gdi', false));
      expect(facts.evidenceLevel).assertEqual('observed_native');
      expect(facts.surfaceCommands).assertEqual(0);
      expect(facts.classicRemoteFxCommands).assertEqual(40);
      expect(facts.wireCodec).assertEqual('classic_remotefx');
      expect(facts.wireBytes).assertEqual(120000);
      expect(facts.wireCodecMask).assertEqual(0x10000);
      expect(facts.decodeFailures).assertEqual(2);
      expect(rdpWireCodecLabel(facts)).assertEqual('经典 RemoteFX（SurfaceBits）');
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
      // Without a classic row the same stats must not claim classic RemoteFX.
      gfx.codecs = [];
      const noRow: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gdi', false));
      expect(noRow.wireCodec).assertEqual('none');
      expect(rdpWireCodecLabel(noRow)).assertEqual('无 GFX / 经典 RemoteFX 帧（位图更新）');
      expect(diagnosticRdpGraphicsFactsAreValid(noRow)).assertTrue();
    });

    it('surfaces Progressive V2 instead of leaving silently missing frames', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.surfaceCommands = 12;
      gfx.surfaceCommandBytes = 9000;
      gfx.wireCodec = 'progressive_v2';
      gfx.wireCodecMask = 1 << 13;
      gfx.codecs = [codecRow('progressive_v2', 12, 9000, 12, 2, 0)];
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gfx', true));
      expect(facts.progressiveV2Commands).assertEqual(12);
      expect(rdpProgressiveV2Label(facts)).assertEqual('12 条，本应用不支持，对应画面不会显示');
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
      const forged: DiagnosticRdpGraphicsFacts = copyDiagnosticRdpGraphicsFacts(facts);
      forged.progressiveV2Commands = 0;
      expect(diagnosticRdpGraphicsFactsAreValid(forged)).assertFalse();
    });

    it('treats hostile or torn per-codec rows as untrusted and never exports invalid facts', 0, () => {
      const gfx: RdpGfxEvidenceStats = gfxEvidence();
      gfx.surfaceCommands = 10;
      gfx.wireCodec = 'planar';
      gfx.codecs = [codecRow('planar', 999, 5, 1, 1, 0), codecRow('host=10.0.0.1', 1, 1, 1, 1, 0)];
      const torn: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gfx', true));
      expect(diagnosticRdpGraphicsFactsAreValid(torn)).assertTrue();
      expect(torn.codecs.length).assertEqual(0);
      gfx.surfaceCommands = 1000;
      gfx.codecs = [codecRow('planar', 3, 5, 10, 99, 9), codecRow('planar', 1, 1, 1, 1, 0),
        codecRow('host=10.0.0.1', 1, 1, 1, 1, 0), codecRow('clearcodec', 0, 1, 1, 1, 0)];
      const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gfx', true));
      expect(diagnosticRdpGraphicsFactsAreValid(facts)).assertTrue();
      expect(facts.codecs.length).assertEqual(2);
      expect(facts.codecs[0].decodeMaxUs).assertEqual(10);
      expect(facts.codecs[0].failures).assertEqual(3);
      expect(facts.codecs[1].codec).assertEqual('unknown');
      const extra: Record<string, Object> = JSON.parse(JSON.stringify(facts)) as Record<string, Object>;
      const rows: Record<string, Object>[] = extra['codecs'] as Record<string, Object>[];
      rows[0]['host'] = '10.0.0.1';
      expect(parseDiagnosticRdpGraphicsFacts(extra as Object) === null).assertTrue();
    });

    it('never calls three different RemoteFX wire formats by one name', 0, () => {
      const labels: string[] = [];
      const codecs: string[] = ['remotefx', 'progressive', 'progressive_v2', 'classic_remotefx'];
      for (let index: number = 0; index < codecs.length; index++) {
        const gfx: RdpGfxEvidenceStats = gfxEvidence();
        gfx.surfaceCommands = 1;
        gfx.wireCodec = codecs[index];
        gfx.codecs = [codecRow(codecs[index], 1, 1, 1, 1, 0)];
        if (codecs[index] === 'classic_remotefx') { gfx.surfaceCommands = 0; gfx.wireCodecMask = 0x10000; }
        const facts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(gfx, 'gfx', true));
        expect(facts.wireCodec).assertEqual(codecs[index]);
        labels.push(rdpWireCodecLabel(facts));
        expect(rdpWireCodecBadge(facts).length > 0).assertTrue();
      }
      expect(labels.indexOf('RemoteFX 视频（GFX）')).assertEqual(0);
      expect(labels[1]).assertEqual('Progressive（RemoteFX 自适应）');
      expect(labels[2]).assertEqual('Progressive v2（本应用不支持）');
      expect(labels[3]).assertEqual('经典 RemoteFX（SurfaceBits）');
      expect(new Set<string>(labels).size).assertEqual(4);
    });

    it('reports_the_honoured_user_graphics_mode_and_keeps_it_consistent_with_the_requested_mode', 0, () => {
      const classic: RdpGfxEvidenceStats = gfxEvidence();
      classic.userGraphicsMode = 'classic';
      classic.supportGraphicsPipeline = false;
      const classicFacts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(
        stats(classic, 'classic-remotefx', false));
      expect(classicFacts.userGraphicsMode).assertEqual('classic');
      expect(classicFacts.requestedMode).assertEqual('classic-remotefx');
      expect(diagnosticRdpGraphicsFactsAreValid(classicFacts)).assertTrue();
      expect(rdpGraphicsPresentationLabel(classicFacts)).assertEqual('GFX 已关闭（图形模式：经典 RemoteFX）');

      const compat: RdpGfxEvidenceStats = gfxEvidence();
      compat.userGraphicsMode = 'compat';
      const compatFacts: DiagnosticRdpGraphicsFacts = rdpGraphicsFactsFromRenderStats(stats(compat, 'gdi', false));
      expect(compatFacts.userGraphicsMode).assertEqual('compat');
      expect(rdpGraphicsPresentationLabel(compatFacts)).assertEqual('GFX 已关闭（图形模式：兼容）');
      expect(diagnosticRdpGraphicsFactsAreValid(compatFacts)).assertTrue();

      // An unknown native value is auto, and a mode that contradicts the requested mode is not valid evidence.
      compat.userGraphicsMode = 'turbo';
      expect(rdpGraphicsFactsFromRenderStats(stats(compat, 'gdi', false)).userGraphicsMode).assertEqual('auto');
      const forged: DiagnosticRdpGraphicsFacts = copyDiagnosticRdpGraphicsFacts(classicFacts);
      forged.requestedMode = 'gfx';
      expect(diagnosticRdpGraphicsFactsAreValid(forged)).assertFalse();
      const forgedCompat: DiagnosticRdpGraphicsFacts = copyDiagnosticRdpGraphicsFacts(compatFacts);
      forgedCompat.requestedMode = 'gfx-h264';
      expect(diagnosticRdpGraphicsFactsAreValid(forgedCompat)).assertFalse();
      const parsed: DiagnosticRdpGraphicsFacts | null =
        parseDiagnosticRdpGraphicsFacts(JSON.parse(JSON.stringify(classicFacts)) as Object);
      expect(parsed !== null).assertTrue();
    });
  });
}
