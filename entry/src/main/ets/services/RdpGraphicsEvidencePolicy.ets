import { RdpGfxEvidenceStats, RdpRenderStats, RdpWireCodecStats } from '../types/rdpnapi';
import { t } from './i18n/I18nService';

/**
 * RDP graphics evidence keeps four facts apart that older diagnostics merged
 * into one `backend=gdi` label:
 *  - requestedMode: what the client was willing to advertise before connect;
 *  - capsConfirmed*: the one RDPGFX capability set the server confirmed;
 *  - wireCodec: the codec id actually carried by surface commands;
 *  - presentation: how the local renderer consumed the decoded frame.
 * Byte counters are labelled by source: wireBytes are codec payload bytes
 * (RDPGFX surface commands plus classic RemoteFX SurfaceBits), copiedBytes are
 * local BGRA presentation copies.
 * Classic RemoteFX (MS-RDPRFX) is not an RDPGFX codec: it arrives through
 * SurfaceBits and has its own `classic_remotefx` name and `codecs` row.
 */
export type RdpRequestedGraphicsMode = 'unknown' | 'gdi' | 'gfx' | 'gfx-h264' | 'classic-remotefx';
/** The per-host graphics mode this build honoured ('auto' whenever the build does not honour the choice). */
export type RdpUserGraphicsMode = 'auto' | 'classic' | 'compat';
export type RdpGraphicsPresentation = 'unknown' | 'gdi_bgra' | 'gfx_gdi_consumer';
export type RdpGfxWireCodec =
  'none' | 'uncompressed' | 'av1' | 'remotefx' | 'clearcodec' | 'progressive' |
  'planar' | 'avc420' | 'alpha' | 'progressive_v2' | 'avc444' | 'avc444v2' |
  'classic_remotefx' | 'unknown';
export type RdpGfxCapsVersion =
  'unknown' | '8.0' | '8.1' | '10.0' | '10.1' | '10.2' | '10.3' | '10.4' | '10.5' |
  '10.6' | '10.6-err' | '10.7' | '11.1' | '11.2' | '11.3' | 'freerdp-1';
export type RdpGfxFallbackReason =
  'none' | 'gfx-gdi-missing' | 'gfx-gdi-mode' | 'gfx-owner-missing' |
  'gfx-channel-conflict' | 'gfx-init-failed' | 'resize-rejected' | 'resize-failed' | 'unknown';
export type RdpGraphicsEvidenceLevel = 'missing' | 'configured' | 'observed_native';
/** Closed H.264 status: never derived from the requested mode alone. */
export type RdpH264Status =
  'unknown' | 'gated_off' | 'advertised_unconfirmed' | 'server_disabled' |
  'allowed_not_used' | 'in_use';

/** Per-codec evidence: payload bytes, time inside FreeRDP's decoder and failures. */
export interface DiagnosticRdpCodecStat {
  codec: RdpGfxWireCodec;
  commands: number;
  bytes: number;
  decodeUs: number;
  decodeMaxUs: number;
  failures: number;
}

export interface DiagnosticRdpGraphicsFacts {
  evidenceVersion: number;
  evidenceLevel: RdpGraphicsEvidenceLevel;
  requestedMode: RdpRequestedGraphicsMode;
  /** The user's per-host choice behind requestedMode; 'auto' unless the experiment is on. */
  userGraphicsMode: RdpUserGraphicsMode;
  presentation: RdpGraphicsPresentation;
  gfxChannelConnected: boolean;
  supportGraphicsPipeline: boolean;
  remoteFxCodec: boolean;
  h264Advertised: boolean;
  h264Compiled: boolean;
  h264PathSafe: boolean;
  fallbackConsumed: boolean;
  fallbackReason: RdpGfxFallbackReason;
  capsAdvertisedCount: number;
  capsAdvertisedMaxVersion: RdpGfxCapsVersion;
  capsConfirmed: boolean;
  capsConfirmedVersion: RdpGfxCapsVersion;
  capsConfirmedAvc: boolean;
  wireCodec: RdpGfxWireCodec;
  wireCodecMask: number;
  surfaceCommands: number;
  avcSurfaceCommands: number;
  wireBytes: number;
  copiedBytes: number;
  h264Status: RdpH264Status;
  /** Classic RemoteFX SurfaceBits commands; `surfaceCommands` counts RDPGFX only. */
  classicRemoteFxCommands: number;
  /** SurfaceBits commands with any other codec (NSCodec, raw bitmap). */
  surfaceBitsOtherCommands: number;
  /** Progressive V2 commands: FreeRDP reports success but never draws them. */
  progressiveV2Commands: number;
  /** Totals over `codecs`. */
  decodeUs: number;
  decodeMaxUs: number;
  decodeFailures: number;
  codecs: DiagnosticRdpCodecStat[];
}

// v2: per-codec rows, classic RemoteFX and Progressive V2 counters, userGraphicsMode,
// wireBytes now covers classic RemoteFX payload as well.
export const RDP_GRAPHICS_EVIDENCE_VERSION: number = 2;
export const RDP_GRAPHICS_MASK_CLASSIC_REMOTEFX: number = 0x10000;
const RDP_GRAPHICS_MASK_ALL: number = 0x1FFFF;
const RDP_MAX_CODEC_ROWS: number = 14;

const REQUESTED_MODES: RdpRequestedGraphicsMode[] = ['unknown', 'gdi', 'gfx', 'gfx-h264', 'classic-remotefx'];
const USER_GRAPHICS_MODES: RdpUserGraphicsMode[] = ['auto', 'classic', 'compat'];
const PRESENTATIONS: RdpGraphicsPresentation[] = ['unknown', 'gdi_bgra', 'gfx_gdi_consumer'];
const WIRE_CODECS: RdpGfxWireCodec[] = [
  'none', 'uncompressed', 'av1', 'remotefx', 'clearcodec', 'progressive', 'planar',
  'avc420', 'alpha', 'progressive_v2', 'avc444', 'avc444v2', 'classic_remotefx', 'unknown'
];
const CAPS_VERSIONS: RdpGfxCapsVersion[] = [
  'unknown', '8.0', '8.1', '10.0', '10.1', '10.2', '10.3', '10.4', '10.5',
  '10.6', '10.6-err', '10.7', '11.1', '11.2', '11.3', 'freerdp-1'
];
const FALLBACK_REASONS: RdpGfxFallbackReason[] = [
  'none', 'gfx-gdi-missing', 'gfx-gdi-mode', 'gfx-owner-missing',
  'gfx-channel-conflict', 'gfx-init-failed', 'resize-rejected', 'resize-failed', 'unknown'
];
const EVIDENCE_LEVELS: RdpGraphicsEvidenceLevel[] = ['missing', 'configured', 'observed_native'];
const H264_STATUSES: RdpH264Status[] = [
  'unknown', 'gated_off', 'advertised_unconfirmed', 'server_disabled',
  'allowed_not_used', 'in_use'
];

function counter(value: number | undefined): number {
  return value !== undefined && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

function closed<T>(value: string | undefined, allowed: T[], fallback: T): T {
  if (value === undefined) { return fallback; }
  return allowed.indexOf(value as T) >= 0 ? value as T : fallback;
}

export function emptyDiagnosticRdpGraphicsFacts(): DiagnosticRdpGraphicsFacts {
  return {
    evidenceVersion: RDP_GRAPHICS_EVIDENCE_VERSION, evidenceLevel: 'missing',
    requestedMode: 'unknown', userGraphicsMode: 'auto', presentation: 'unknown', gfxChannelConnected: false,
    supportGraphicsPipeline: false, remoteFxCodec: false, h264Advertised: false,
    h264Compiled: false, h264PathSafe: false, fallbackConsumed: false,
    fallbackReason: 'none', capsAdvertisedCount: 0, capsAdvertisedMaxVersion: 'unknown',
    capsConfirmed: false, capsConfirmedVersion: 'unknown', capsConfirmedAvc: false,
    wireCodec: 'none', wireCodecMask: 0, surfaceCommands: 0, avcSurfaceCommands: 0,
    wireBytes: 0, copiedBytes: 0, h264Status: 'unknown',
    classicRemoteFxCommands: 0, surfaceBitsOtherCommands: 0, progressiveV2Commands: 0,
    decodeUs: 0, decodeMaxUs: 0, decodeFailures: 0, codecs: []
  };
}

function copyCodecStat(stat: DiagnosticRdpCodecStat): DiagnosticRdpCodecStat {
  return { codec: stat.codec, commands: stat.commands, bytes: stat.bytes, decodeUs: stat.decodeUs,
    decodeMaxUs: stat.decodeMaxUs, failures: stat.failures };
}

/** Native rows are untrusted input: closed names, one row per name, sane counters. */
function codecRowsFromNative(rows: RdpWireCodecStats[] | undefined): DiagnosticRdpCodecStat[] {
  const result: DiagnosticRdpCodecStat[] = [];
  if (rows === undefined || !Array.isArray(rows)) { return result; }
  for (let index: number = 0; index < rows.length && result.length < RDP_MAX_CODEC_ROWS; index++) {
    const row: RdpWireCodecStats = rows[index];
    const codec: RdpGfxWireCodec = closed<RdpGfxWireCodec>(row.codec, WIRE_CODECS, 'unknown');
    if (codec === 'none') { continue; }
    const commands: number = counter(row.commands);
    if (commands === 0) { continue; }
    const duplicate: boolean = result.some((item: DiagnosticRdpCodecStat): boolean => item.codec === codec);
    if (duplicate) { continue; }
    const decodeUs: number = counter(row.decodeUs);
    result.push({ codec: codec, commands: commands, bytes: counter(row.bytes), decodeUs: decodeUs,
      decodeMaxUs: Math.min(counter(row.decodeMaxUs), decodeUs), failures: Math.min(counter(row.failures), commands) });
  }
  return result;
}

function rowFor(facts: DiagnosticRdpGraphicsFacts, codec: RdpGfxWireCodec): DiagnosticRdpCodecStat | undefined {
  for (let index: number = 0; index < facts.codecs.length; index++) {
    if (facts.codecs[index].codec === codec) { return facts.codecs[index]; }
  }
  return undefined;
}

export function rdpH264Status(facts: DiagnosticRdpGraphicsFacts): RdpH264Status {
  if (facts.evidenceLevel === 'missing') { return 'unknown'; }
  if (facts.avcSurfaceCommands > 0) { return 'in_use'; }
  if (!facts.h264Advertised) { return 'gated_off'; }
  if (!facts.capsConfirmed) { return 'advertised_unconfirmed'; }
  return facts.capsConfirmedAvc ? 'allowed_not_used' : 'server_disabled';
}

/** Maps native render stats into exportable, address-free graphics facts. */
export function rdpGraphicsFactsFromRenderStats(stats: RdpRenderStats): DiagnosticRdpGraphicsFacts {
  const facts: DiagnosticRdpGraphicsFacts = emptyDiagnosticRdpGraphicsFacts();
  const gfx: RdpGfxEvidenceStats | undefined = stats.gfxEvidence;
  facts.requestedMode = closed<RdpRequestedGraphicsMode>(stats.graphicsMode, REQUESTED_MODES, 'unknown');
  facts.gfxChannelConnected = stats.gfxChannelConnected === true;
  facts.copiedBytes = counter(stats.copiedBytes);
  if (gfx !== undefined) {
    facts.userGraphicsMode = closed<RdpUserGraphicsMode>(gfx.userGraphicsMode, USER_GRAPHICS_MODES, 'auto');
    facts.supportGraphicsPipeline = gfx.supportGraphicsPipeline === true;
    facts.remoteFxCodec = gfx.remoteFxCodec === true;
    facts.h264Advertised = gfx.h264Advertised === true;
    facts.h264Compiled = gfx.compiledH264 === true;
    facts.h264PathSafe = gfx.h264PathSafe === true;
    facts.fallbackConsumed = gfx.fallbackConsumed === true;
    facts.fallbackReason = facts.fallbackConsumed ?
      closed<RdpGfxFallbackReason>(gfx.fallbackReason, FALLBACK_REASONS, 'unknown') : 'none';
    facts.capsAdvertisedCount = counter(gfx.capsAdvertisedCount);
    facts.capsAdvertisedMaxVersion =
      closed<RdpGfxCapsVersion>(gfx.capsAdvertisedMaxVersion, CAPS_VERSIONS, 'unknown');
    facts.capsConfirmed = gfx.capsConfirmed === true;
    facts.capsConfirmedVersion = facts.capsConfirmed ?
      closed<RdpGfxCapsVersion>(gfx.capsConfirmedVersion, CAPS_VERSIONS, 'unknown') : 'unknown';
    facts.capsConfirmedAvc = facts.capsConfirmed && gfx.capsConfirmedAvc === true;
    facts.surfaceCommands = counter(gfx.surfaceCommands);
    facts.avcSurfaceCommands = Math.min(counter(gfx.avcSurfaceCommands), facts.surfaceCommands);
    facts.codecs = codecRowsFromNative(gfx.codecs);
    facts.surfaceBitsOtherCommands = counter(gfx.surfaceBitsOtherCommands);
    let classicBytes: number = 0;
    for (let index: number = 0; index < facts.codecs.length; index++) {
      const row: DiagnosticRdpCodecStat = facts.codecs[index];
      facts.decodeUs += row.decodeUs;
      facts.decodeFailures += row.failures;
      facts.decodeMaxUs = Math.max(facts.decodeMaxUs, row.decodeMaxUs);
      if (row.codec === 'classic_remotefx') {
        facts.classicRemoteFxCommands = row.commands;
        classicBytes = row.bytes;
      } else if (row.codec === 'progressive_v2') {
        facts.progressiveV2Commands = row.commands;
      }
    }
    if (!codecRowsAreConsistent(facts)) {
      // A torn or hostile native snapshot must not poison the whole capture.
      facts.codecs = [];
      facts.decodeUs = 0;
      facts.decodeMaxUs = 0;
      facts.decodeFailures = 0;
      facts.classicRemoteFxCommands = 0;
      facts.progressiveV2Commands = 0;
      classicBytes = 0;
    }
    // RDPGFX payload plus classic RemoteFX SurfaceBits payload.
    facts.wireBytes = counter(gfx.surfaceCommandBytes) + classicBytes;
    facts.wireCodecMask = counter(gfx.wireCodecMask) & RDP_GRAPHICS_MASK_ALL;
    if (facts.classicRemoteFxCommands > 0) {
      facts.wireCodecMask = facts.wireCodecMask | RDP_GRAPHICS_MASK_CLASSIC_REMOTEFX;
    } else {
      facts.wireCodecMask = facts.wireCodecMask & 0xFFFF;
    }
    // Commands carrying only out-of-catalog codec ids still prove GFX frames
    // arrived; they map to 'unknown', never to 'none'. Classic RemoteFX is
    // evidence of its own and is only named when its row is present.
    let wireCodec: RdpGfxWireCodec = closed<RdpGfxWireCodec>(gfx.wireCodec, WIRE_CODECS, 'unknown');
    if (wireCodec === 'classic_remotefx' && facts.classicRemoteFxCommands === 0) { wireCodec = 'unknown'; }
    if (facts.surfaceCommands === 0 && facts.classicRemoteFxCommands > 0) { wireCodec = 'classic_remotefx'; }
    const anyFrames: boolean = facts.surfaceCommands > 0 || facts.classicRemoteFxCommands > 0;
    facts.wireCodec = anyFrames ? (wireCodec === 'none' ? 'unknown' : wireCodec) : 'none';
    if (facts.capsConfirmed || anyFrames) {
      facts.evidenceLevel = 'observed_native';
    } else if (gfx.requestedApplied === true) {
      facts.evidenceLevel = 'configured';
    }
  }
  if (facts.gfxChannelConnected) {
    facts.presentation = 'gfx_gdi_consumer';
  } else if (facts.evidenceLevel !== 'missing' || facts.requestedMode !== 'unknown') {
    facts.presentation = 'gdi_bgra';
  }
  facts.h264Status = rdpH264Status(facts);
  return facts;
}

export function diagnosticRdpGraphicsFactsAreValid(facts: DiagnosticRdpGraphicsFacts): boolean {
  if (facts.evidenceVersion !== RDP_GRAPHICS_EVIDENCE_VERSION ||
    EVIDENCE_LEVELS.indexOf(facts.evidenceLevel) < 0 ||
    REQUESTED_MODES.indexOf(facts.requestedMode) < 0 ||
    USER_GRAPHICS_MODES.indexOf(facts.userGraphicsMode) < 0 ||
    PRESENTATIONS.indexOf(facts.presentation) < 0 ||
    FALLBACK_REASONS.indexOf(facts.fallbackReason) < 0 ||
    CAPS_VERSIONS.indexOf(facts.capsAdvertisedMaxVersion) < 0 ||
    CAPS_VERSIONS.indexOf(facts.capsConfirmedVersion) < 0 ||
    WIRE_CODECS.indexOf(facts.wireCodec) < 0 ||
    H264_STATUSES.indexOf(facts.h264Status) < 0) { return false; }
  const booleans: boolean[] = [facts.gfxChannelConnected, facts.supportGraphicsPipeline,
    facts.remoteFxCodec, facts.h264Advertised, facts.h264Compiled, facts.h264PathSafe,
    facts.fallbackConsumed, facts.capsConfirmed, facts.capsConfirmedAvc];
  for (let index: number = 0; index < booleans.length; index++) {
    if (typeof booleans[index] !== 'boolean') { return false; }
  }
  const numbers: number[] = [facts.capsAdvertisedCount, facts.wireCodecMask,
    facts.surfaceCommands, facts.avcSurfaceCommands, facts.wireBytes, facts.copiedBytes,
    facts.classicRemoteFxCommands, facts.surfaceBitsOtherCommands, facts.progressiveV2Commands,
    facts.decodeUs, facts.decodeMaxUs, facts.decodeFailures];
  for (let index: number = 0; index < numbers.length; index++) {
    if (!Number.isSafeInteger(numbers[index]) || numbers[index] < 0) { return false; }
  }
  if (facts.wireCodecMask > RDP_GRAPHICS_MASK_ALL || facts.avcSurfaceCommands > facts.surfaceCommands ||
    facts.progressiveV2Commands > facts.surfaceCommands) {
    return false;
  }
  // A codec name is evidence only when surface commands (RDPGFX or classic
  // RemoteFX SurfaceBits) were observed.
  const anyFrames: boolean = facts.surfaceCommands > 0 || facts.classicRemoteFxCommands > 0;
  if (anyFrames !== (facts.wireCodec !== 'none')) { return false; }
  if ((facts.wireCodec === 'classic_remotefx') && facts.classicRemoteFxCommands === 0) { return false; }
  if (facts.surfaceCommands === 0 && facts.classicRemoteFxCommands > 0 &&
    facts.wireCodec !== 'classic_remotefx') { return false; }
  if ((facts.classicRemoteFxCommands > 0) !== ((facts.wireCodecMask & RDP_GRAPHICS_MASK_CLASSIC_REMOTEFX) !== 0)) {
    return false;
  }
  if (!codecRowsAreConsistent(facts)) { return false; }
  // The explicit choice decides the requested mode; a known mode must agree with it.
  if (facts.requestedMode !== 'unknown' && ((facts.userGraphicsMode === 'classic') !==
    (facts.requestedMode === 'classic-remotefx') || (facts.userGraphicsMode === 'compat' && facts.requestedMode !== 'gdi'))) {
    return false;
  }
  if (!facts.capsConfirmed && (facts.capsConfirmedAvc || facts.capsConfirmedVersion !== 'unknown')) {
    return false;
  }
  if (!facts.fallbackConsumed && facts.fallbackReason !== 'none') { return false; }
  if (facts.evidenceLevel !== 'observed_native' &&
    (facts.capsConfirmed || anyFrames)) { return false; }
  return facts.h264Status === rdpH264Status(facts);
}

function codecRowsAreConsistent(facts: DiagnosticRdpGraphicsFacts): boolean {
  if (!Array.isArray(facts.codecs) || facts.codecs.length > RDP_MAX_CODEC_ROWS) { return false; }
  let decodeUs: number = 0;
  let decodeFailures: number = 0;
  let decodeMaxUs: number = 0;
  let gfxCommands: number = 0;
  for (let index: number = 0; index < facts.codecs.length; index++) {
    const row: DiagnosticRdpCodecStat = facts.codecs[index];
    if (WIRE_CODECS.indexOf(row.codec) < 0 || row.codec === 'none') { return false; }
    for (let other: number = 0; other < index; other++) {
      if (facts.codecs[other].codec === row.codec) { return false; }
    }
    const values: number[] = [row.commands, row.bytes, row.decodeUs, row.decodeMaxUs, row.failures];
    for (let field: number = 0; field < values.length; field++) {
      if (!Number.isSafeInteger(values[field]) || values[field] < 0) { return false; }
    }
    if (row.commands === 0 || row.failures > row.commands || row.decodeMaxUs > row.decodeUs) { return false; }
    decodeUs += row.decodeUs;
    decodeFailures += row.failures;
    decodeMaxUs = Math.max(decodeMaxUs, row.decodeMaxUs);
    if (row.codec !== 'classic_remotefx') { gfxCommands += row.commands; }
  }
  if (gfxCommands > facts.surfaceCommands) { return false; }
  const classic: DiagnosticRdpCodecStat | undefined = rowFor(facts, 'classic_remotefx');
  if ((classic === undefined ? 0 : classic.commands) !== facts.classicRemoteFxCommands) { return false; }
  const v2: DiagnosticRdpCodecStat | undefined = rowFor(facts, 'progressive_v2');
  if ((v2 === undefined ? 0 : v2.commands) !== facts.progressiveV2Commands) { return false; }
  return decodeUs === facts.decodeUs && decodeFailures === facts.decodeFailures &&
    decodeMaxUs === facts.decodeMaxUs;
}

export function copyDiagnosticRdpGraphicsFacts(
  facts: DiagnosticRdpGraphicsFacts): DiagnosticRdpGraphicsFacts {
  return {
    evidenceVersion: facts.evidenceVersion, evidenceLevel: facts.evidenceLevel,
    requestedMode: facts.requestedMode, userGraphicsMode: facts.userGraphicsMode, presentation: facts.presentation,
    gfxChannelConnected: facts.gfxChannelConnected,
    supportGraphicsPipeline: facts.supportGraphicsPipeline,
    remoteFxCodec: facts.remoteFxCodec, h264Advertised: facts.h264Advertised,
    h264Compiled: facts.h264Compiled, h264PathSafe: facts.h264PathSafe,
    fallbackConsumed: facts.fallbackConsumed, fallbackReason: facts.fallbackReason,
    capsAdvertisedCount: facts.capsAdvertisedCount,
    capsAdvertisedMaxVersion: facts.capsAdvertisedMaxVersion,
    capsConfirmed: facts.capsConfirmed, capsConfirmedVersion: facts.capsConfirmedVersion,
    capsConfirmedAvc: facts.capsConfirmedAvc, wireCodec: facts.wireCodec,
    wireCodecMask: facts.wireCodecMask, surfaceCommands: facts.surfaceCommands,
    avcSurfaceCommands: facts.avcSurfaceCommands, wireBytes: facts.wireBytes,
    copiedBytes: facts.copiedBytes, h264Status: facts.h264Status,
    classicRemoteFxCommands: facts.classicRemoteFxCommands,
    surfaceBitsOtherCommands: facts.surfaceBitsOtherCommands,
    progressiveV2Commands: facts.progressiveV2Commands, decodeUs: facts.decodeUs,
    decodeMaxUs: facts.decodeMaxUs, decodeFailures: facts.decodeFailures,
    codecs: facts.codecs.map(copyCodecStat)
  };
}

const FACT_KEYS: string[] = [
  'evidenceVersion', 'evidenceLevel', 'requestedMode', 'userGraphicsMode', 'presentation',
  'gfxChannelConnected', 'supportGraphicsPipeline', 'remoteFxCodec', 'h264Advertised',
  'h264Compiled', 'h264PathSafe', 'fallbackConsumed', 'fallbackReason',
  'capsAdvertisedCount', 'capsAdvertisedMaxVersion', 'capsConfirmed',
  'capsConfirmedVersion', 'capsConfirmedAvc', 'wireCodec', 'wireCodecMask',
  'surfaceCommands', 'avcSurfaceCommands', 'wireBytes', 'copiedBytes', 'h264Status',
  'classicRemoteFxCommands', 'surfaceBitsOtherCommands', 'progressiveV2Commands',
  'decodeUs', 'decodeMaxUs', 'decodeFailures', 'codecs'
];
const CODEC_STAT_KEYS: string[] = ['bytes', 'codec', 'commands', 'decodeMaxUs', 'decodeUs', 'failures'];

function parseCodecStats(value: Object): DiagnosticRdpCodecStat[] | null {
  if (!Array.isArray(value)) { return null; }
  const rows: Object[] = value as Object[];
  if (rows.length > RDP_MAX_CODEC_ROWS) { return null; }
  const result: DiagnosticRdpCodecStat[] = [];
  for (let index: number = 0; index < rows.length; index++) {
    const item: Object = rows[index];
    if (typeof item !== 'object' || item === null || Array.isArray(item)) { return null; }
    const row: Record<string, Object> = item as Record<string, Object>;
    const keys: string[] = Object.keys(row).sort();
    if (keys.length !== CODEC_STAT_KEYS.length) { return null; }
    for (let key: number = 0; key < keys.length; key++) {
      if (keys[key] !== CODEC_STAT_KEYS[key]) { return null; }
    }
    result.push({
      codec: row['codec'] as RdpGfxWireCodec, commands: row['commands'] as number,
      bytes: row['bytes'] as number, decodeUs: row['decodeUs'] as number,
      decodeMaxUs: row['decodeMaxUs'] as number, failures: row['failures'] as number
    });
  }
  return result;
}

/** Strict JSONL parser; unknown keys or out-of-catalog values are rejected. */
export function parseDiagnosticRdpGraphicsFacts(value: Object): DiagnosticRdpGraphicsFacts | null {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) { return null; }
  const source: Record<string, Object> = value as Record<string, Object>;
  const keys: string[] = Object.keys(source).sort();
  const expected: string[] = FACT_KEYS.slice().sort();
  if (keys.length !== expected.length) { return null; }
  for (let index: number = 0; index < keys.length; index++) {
    if (keys[index] !== expected[index]) { return null; }
  }
  const codecs: DiagnosticRdpCodecStat[] | null = parseCodecStats(source['codecs']);
  if (codecs === null) { return null; }
  const facts: DiagnosticRdpGraphicsFacts = {
    evidenceVersion: source['evidenceVersion'] as number,
    evidenceLevel: source['evidenceLevel'] as RdpGraphicsEvidenceLevel,
    requestedMode: source['requestedMode'] as RdpRequestedGraphicsMode,
    userGraphicsMode: source['userGraphicsMode'] as RdpUserGraphicsMode,
    presentation: source['presentation'] as RdpGraphicsPresentation,
    gfxChannelConnected: source['gfxChannelConnected'] as boolean,
    supportGraphicsPipeline: source['supportGraphicsPipeline'] as boolean,
    remoteFxCodec: source['remoteFxCodec'] as boolean,
    h264Advertised: source['h264Advertised'] as boolean,
    h264Compiled: source['h264Compiled'] as boolean,
    h264PathSafe: source['h264PathSafe'] as boolean,
    fallbackConsumed: source['fallbackConsumed'] as boolean,
    fallbackReason: source['fallbackReason'] as RdpGfxFallbackReason,
    capsAdvertisedCount: source['capsAdvertisedCount'] as number,
    capsAdvertisedMaxVersion: source['capsAdvertisedMaxVersion'] as RdpGfxCapsVersion,
    capsConfirmed: source['capsConfirmed'] as boolean,
    capsConfirmedVersion: source['capsConfirmedVersion'] as RdpGfxCapsVersion,
    capsConfirmedAvc: source['capsConfirmedAvc'] as boolean,
    wireCodec: source['wireCodec'] as RdpGfxWireCodec,
    wireCodecMask: source['wireCodecMask'] as number,
    surfaceCommands: source['surfaceCommands'] as number,
    avcSurfaceCommands: source['avcSurfaceCommands'] as number,
    wireBytes: source['wireBytes'] as number,
    copiedBytes: source['copiedBytes'] as number,
    h264Status: source['h264Status'] as RdpH264Status,
    classicRemoteFxCommands: source['classicRemoteFxCommands'] as number,
    surfaceBitsOtherCommands: source['surfaceBitsOtherCommands'] as number,
    progressiveV2Commands: source['progressiveV2Commands'] as number,
    decodeUs: source['decodeUs'] as number, decodeMaxUs: source['decodeMaxUs'] as number,
    decodeFailures: source['decodeFailures'] as number, codecs: codecs
  };
  return diagnosticRdpGraphicsFactsAreValid(facts) ? facts : null;
}

function rdpCodecName(codec: RdpGfxWireCodec): string {
  switch (codec) {
    // "RemoteFX" alone is ambiguous: the GFX CAVIDEO codec, the Progressive
    // codec of "RemoteFX Adaptive Graphics" and classic MS-RDPRFX are three
    // different wire formats, so each keeps its own label.
    case 'remotefx': return t('rdp.rdpgraphicsevidencepolicy.872359', undefined, 'RemoteFX 视频（GFX）');
    case 'progressive': return t('rdp.rdpgraphicsevidencepolicy.dbf113', undefined, 'Progressive（RemoteFX 自适应）');
    case 'progressive_v2': return t('rdp.rdpgraphicsevidencepolicy.eab7f5', undefined, 'Progressive v2（本应用不支持）');
    case 'classic_remotefx': return t('rdp.rdpgraphicsevidencepolicy.93cc06', undefined, '经典 RemoteFX（SurfaceBits）');
    case 'avc420': return 'H.264 AVC420';
    case 'avc444': return 'H.264 AVC444';
    case 'avc444v2': return 'H.264 AVC444v2';
    case 'planar': return 'Planar';
    case 'clearcodec': return 'ClearCodec';
    case 'uncompressed': return t('rdp.rdpgraphicsevidencepolicy.ffb1b8', undefined, '未压缩');
    case 'alpha': return 'Alpha';
    case 'av1': return 'AV1';
    default: return t('rdp.rdpgraphicsevidencepolicy.9925de', undefined, '未知编码');
  }
}

/** Short HUD labels; they never claim H.264 from the requested mode alone. */
export function rdpWireCodecLabel(facts: DiagnosticRdpGraphicsFacts): string {
  if (facts.wireCodec === 'none') {
    return facts.gfxChannelConnected ? t('rdp.rdpgraphicsevidencepolicy.8a353f', undefined, '等待首个 GFX 帧') : t('rdp.rdpgraphicsevidencepolicy.9e9f10', undefined, '无 GFX / 经典 RemoteFX 帧（位图更新）');
  }
  return rdpCodecName(facts.wireCodec);
}

/** Short form for the HUD badge, where the full label would not fit. */
export function rdpWireCodecBadge(facts: DiagnosticRdpGraphicsFacts): string {
  switch (facts.wireCodec) {
    case 'remotefx': return t('rdp.rdpgraphicsevidencepolicy.7998f9', undefined, 'RFX 视频');
    case 'progressive': return 'Progressive';
    case 'progressive_v2': return 'Progressive v2';
    case 'classic_remotefx': return t('rdp.rdpgraphicsevidencepolicy.05bc61', undefined, '经典 RFX');
    default: return rdpWireCodecLabel(facts);
  }
}

/**
 * Every observed codec with its share of commands, largest first (at most
 * three are named). The dominant codec alone can hide a minority codec such
 * as Progressive behind ClearCodec in mixed mode.
 */
export function rdpWireCodecMixLabel(facts: DiagnosticRdpGraphicsFacts): string {
  if (facts.codecs.length === 0) { return rdpWireCodecLabel(facts); }
  let total: number = 0;
  for (let index: number = 0; index < facts.codecs.length; index++) { total += facts.codecs[index].commands; }
  const rows: DiagnosticRdpCodecStat[] = facts.codecs.slice().sort(
    (a: DiagnosticRdpCodecStat, b: DiagnosticRdpCodecStat): number => b.commands - a.commands);
  const parts: string[] = [];
  for (let index: number = 0; index < rows.length && index < 3; index++) {
    parts.push(rdpCodecName(rows[index].codec) + ' ' + Math.round(rows[index].commands * 100 / total).toString() + '%');
  }
  return parts.join(' · ') + (rows.length > 3 ? t('rdp.rdpgraphicsevidencepolicy.6c251f', undefined, ' · 另 ') + (rows.length - 3).toString() + t('rdp.rdpgraphicsevidencepolicy.f38636', undefined, ' 种') : '');
}

function milliseconds(us: number): string {
  return (us / 1000).toFixed(2) + ' ms';
}

/** Time spent inside FreeRDP's decoders (not network or presentation time). */
export function rdpDecodeLabel(facts: DiagnosticRdpGraphicsFacts): string {
  let commands: number = 0;
  for (let index: number = 0; index < facts.codecs.length; index++) { commands += facts.codecs[index].commands; }
  if (commands === 0) { return t('rdp.rdpgraphicsevidencepolicy.af807e', undefined, '未上报'); }
  return t('rdp.rdpgraphicsevidencepolicy.8ca772', undefined, '平均 ') + milliseconds(facts.decodeUs / commands) + t('rdp.rdpgraphicsevidencepolicy.7e83da', undefined, ' · 最大 ') + milliseconds(facts.decodeMaxUs) +
    t('rdp.rdpgraphicsevidencepolicy.d2847a', undefined, ' · 失败 ') + facts.decodeFailures.toString();
}

/** Empty when the server never sent Progressive V2. */
export function rdpProgressiveV2Label(facts: DiagnosticRdpGraphicsFacts): string {
  if (facts.progressiveV2Commands === 0) { return ''; }
  return facts.progressiveV2Commands.toString() + t('rdp.rdpgraphicsevidencepolicy.e503a1', undefined, ' 条，本应用不支持，对应画面不会显示');
}

export function rdpGraphicsPresentationLabel(facts: DiagnosticRdpGraphicsFacts): string {
  if (facts.presentation === 'gfx_gdi_consumer') { return t('rdp.rdpgraphicsevidencepolicy.b1e306', undefined, 'GFX 已连接'); }
  if (facts.presentation === 'gdi_bgra' && facts.userGraphicsMode !== 'auto') {
    return facts.userGraphicsMode === 'classic' ? t('rdp.rdpgraphicsevidencepolicy.69d813', undefined, 'GFX 已关闭（图形模式：经典 RemoteFX）') :
      t('rdp.rdpgraphicsevidencepolicy.16742a', undefined, 'GFX 已关闭（图形模式：兼容）');
  }
  if (facts.presentation === 'gdi_bgra') {
    return facts.fallbackConsumed ? t('rdp.rdpgraphicsevidencepolicy.f5d09b', undefined, 'GFX 未连接（本次回退 GDI）') : t('rdp.rdpgraphicsevidencepolicy.243bf4', undefined, 'GFX 未连接（GDI 呈现）');
  }
  return t('rdp.rdpgraphicsevidencepolicy.af807e', undefined, '未上报');
}

export function rdpH264P95GainLabel(stats: RdpRenderStats): string {
  const threshold: number | undefined = stats.h264RequiredPerformanceGainPermille;
  if (threshold === undefined || !Number.isSafeInteger(threshold) || threshold <= 0 || threshold > 1000) {
    return '-';
  }
  const gain: number | undefined = stats.h264PerformanceGainPermille;
  const measured: string = stats.h264PerformanceEvidenceAvailable === true && gain !== undefined &&
    Number.isSafeInteger(gain) && gain >= 0 && gain <= 1000 ? (gain / 10).toString() + '%' : '-';
  return measured + ' / ≥' + (threshold / 10).toString() + '%';
}

export function rdpH264StatusLabel(facts: DiagnosticRdpGraphicsFacts): string {
  switch (facts.h264Status) {
    case 'in_use': return t('rdp.rdpgraphicsevidencepolicy.8350fb', undefined, '正在使用');
    case 'gated_off': return t('rdp.rdpgraphicsevidencepolicy.3ff9fa', undefined, '客户端未启用');
    case 'advertised_unconfirmed': return t('rdp.rdpgraphicsevidencepolicy.f4f21e', undefined, '已通告，等待服务端确认');
    case 'server_disabled': return t('rdp.rdpgraphicsevidencepolicy.05320a', undefined, '服务端确认不使用');
    case 'allowed_not_used': return t('rdp.rdpgraphicsevidencepolicy.f211f8', undefined, '服务端允许，尚未使用');
    default: return t('rdp.rdpgraphicsevidencepolicy.af807e', undefined, '未上报');
  }
}

export function rdpGfxCapsLabel(facts: DiagnosticRdpGraphicsFacts): string {
  const advertised: string = facts.capsAdvertisedCount > 0 ?
    facts.capsAdvertisedCount.toString() + t('rdp.rdpgraphicsevidencepolicy.d1862a', undefined, ' 组/最高 ') + facts.capsAdvertisedMaxVersion : t('rdp.rdpgraphicsevidencepolicy.d78aee', undefined, '未通告');
  const confirmed: string = facts.capsConfirmed ? facts.capsConfirmedVersion : t('rdp.rdpgraphicsevidencepolicy.0642fa', undefined, '未确认');
  return advertised + ' → ' + confirmed;
}

/**
 * Fields whose change is a negotiation transition worth an event: evidence
 * level, presentation, confirmed caps, wire codec, H.264 status and fallback.
 * Counters are deliberately excluded so steady streaming records nothing.
 */
export function rdpGraphicsTransitionSignature(facts: DiagnosticRdpGraphicsFacts): string {
  return [facts.evidenceLevel, facts.requestedMode, facts.presentation, facts.capsConfirmedVersion,
    facts.wireCodec, facts.wireCodecMask, facts.h264Status, facts.fallbackReason,
    facts.userGraphicsMode, facts.progressiveV2Commands > 0, facts.decodeFailures > 0].join('|');
}

/** Event code: 1 configured only, 2 caps confirmed, 3 wire codec observed, 4 H.264 in use. */
export function rdpGraphicsTransitionCode(facts: DiagnosticRdpGraphicsFacts): number {
  if (facts.h264Status === 'in_use') { return 4; }
  if (facts.wireCodec !== 'none') { return 3; }
  if (facts.capsConfirmed) { return 2; }
  return facts.evidenceLevel === 'missing' ? 0 : 1;
}
