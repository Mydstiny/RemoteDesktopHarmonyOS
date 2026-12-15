import { NativeVideoDiagnosticEvidence } from './VideoDiagnosticEvidence';
import rdpnapi from 'librdpnapi.so';
import { MoonlightAppCacheEntry, moonlightAppCacheIdentity } from '../model/MoonlightAppCache';
import {
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from './AccountScopePolicy';
import {
  MoonlightAppCacheCode,
  MoonlightAppCacheResult,
  MoonlightAppCacheService
} from './MoonlightAppCacheService';
import { CloudStore } from './CloudStore';
import { MoonlightHostLocalView } from './MoonlightLocalViewService';
import { moonlightOwnerScopeFingerprint } from './MoonlightRuntimeSupport';
import {
  MoonlightRuntimeOwnerAdmissionPort,
  MoonlightRuntimeOwnerRegistry
} from './MoonlightRuntimeOwnerRegistry';
import {
  DiagnosticNetworkFacts,
  DiagnosticOutcome,
  DiagnosticRuntimeFacts,
  diagnosticNetworkFactsForCandidates,
  emptyDiagnosticNetworkFacts,
  emptyDiagnosticRuntimeFacts
} from './DiagnosticCapturePolicy';
import {
  DiagnosticMoonlightPairFacts,
  moonlightPairFailureText,
  moonlightPairDiagnosticFact
} from './MoonlightPairDiagnosticFacts';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';

export type MoonlightNativeOperation =
  'pair' | 'catalog' | 'asset' | 'launch' | 'resume' | 'quit' | 'unpair' |
  'delete_identity' | 'serverinfo';
export type MoonlightNativeCode =
  'ok' | 'invalid_argument' | 'busy' | 'runtime_proof_required' | 'unavailable' |
  'unpaired' | 'app_not_found' | 'invalid_catalog' | 'resume_required' |
  'host_busy' | 'confirmation_required' | 'action_rejected' | 'outcome_unknown' |
  'cancelled' | 'stale' | 'deadline_exceeded' | 'transport_failure' |
  'protocol_failure' | 'repair_required' | 'shutting_down' | 'codec_unavailable';
export type MoonlightNativeTruth = 'not_attempted' | 'confirmed' | 'failed' | 'unknown';
export type MoonlightNativeTerminalStage = 'complete' | 'failed' | 'cancelled';

export interface MoonlightNativeRequestKey {
  requestId: number;
  generation: number;
  ownerToken: number;
}

export interface MoonlightNativeAddress {
  value: string;
  family: 'unspecified' | 'ipv4' | 'ipv6';
  scope?: string;
}

export interface MoonlightNativeEndpoint {
  serverName: string;
  addresses: MoonlightNativeAddress[];
  httpPort?: number;
  httpsPort?: number;
  pinnedTrustAvailable?: boolean;
  allowHttpPairingCandidate?: boolean;
  /** 虚拟组网 (backend W12): native relays the host's ports through this network on a loopback alias. */
}

export interface MoonlightNativeLaunchConfiguration {
  width?: number;
  height?: number;
  refreshRate?: number;
  additionalStates?: boolean;
  sops?: boolean;
  hdr?: boolean;
  playAudioOnHost?: boolean;
  surroundAudioInfo?: number;
  remoteControllersBitmap?: number;
  gamepadMask?: number;
  persistGamepads?: boolean;
  videoCodec?: 'h264' | 'hevc' | 'av1';
  resolutionPolicy?: 'exact' | 'hostCapability';
}

export interface MoonlightNativeRequest {
  operation: MoonlightNativeOperation;
  key: MoonlightNativeRequestKey;
  ownerScopeFingerprint: string;
  installationId?: string;
  hostId: string;
  serverUuid: string;
  pinnedCertificateSha256?: string;
  endpoint: MoonlightNativeEndpoint;
  timeoutMs?: number;
  appId?: number;
  catalogGeneration?: number;
  expectedCurrentAppId?: number;
  userConfirmedTermination?: boolean;
  allowLegacySha1?: boolean;
  pin?: Uint8Array;
  launchConfiguration?: MoonlightNativeLaunchConfiguration;
}

export interface MoonlightNativeApp {
  id: number;
  title: string;
  hdrSupported?: boolean;
}

export type MoonlightLaunchApproval = (app: MoonlightNativeApp) => Promise<(() => boolean) | null>;
export type MoonlightControlDispatch = (send: () => Promise<MoonlightHostServiceResult>,
  current: () => boolean) => Promise<MoonlightHostServiceResult | null>;

export interface MoonlightNativeDiagnostic {
  stage: string;
  code: string;
  httpStatus: number;
  xmlStatus: number;
  transportAttempts: number;
  byteCount: number;
  appIdFingerprint: number;
}

export interface MoonlightNativeResult {
  operation: MoonlightNativeOperation;
  key: MoonlightNativeRequestKey;
  code: MoonlightNativeCode;
  terminalStage: MoonlightNativeTerminalStage;
  preflightTruth: MoonlightNativeTruth;
  actionTruth: MoonlightNativeTruth;
  postconditionTruth: MoonlightNativeTruth;
  partialAppCount: number;
  observedAtMs: number;
  idempotent: boolean;
  mutationMayHaveBeenSent: boolean;
  supportedVideoCodecMask?: number;
  identityExistingCount: number;
  identityDeletedCount: number;
  identityRemainingCount: number;
  apps: MoonlightNativeApp[];
  asset: ArrayBuffer;
  certificateSha256?: string;
  rtspSessionUrl?: string;
  diagnostics: MoonlightNativeDiagnostic[];
}

export interface MoonlightBridgeCapabilities {
  bridgeCompiled: boolean;
  identityReady: boolean;
  identityDeletionReady: boolean;
  transportReady: boolean;
  trustReady: boolean;
  commitReady: boolean;
  pairingReady: boolean;
  hostControlReady: boolean;
  blocker: string;
}

export interface MoonlightNativeEvent {
  sequence: number;
  monotonicTimestampMs: number;
  operation: MoonlightNativeOperation;
  key: MoonlightNativeRequestKey;
  code: MoonlightNativeCode;
  terminalStage: MoonlightNativeTerminalStage;
}

export interface MoonlightNativeStreamStartResult {
  accepted: boolean;
  code: string;
  sessionId: number;
  generation: number;
  ownerToken: number;
}

export interface MoonlightNativeStreamStartRequest {
  launchKey: MoonlightNativeRequestKey;
  hostId: string;
  serverUuid: string;
  appId: number;
  rendererHandle: number;
  surfaceWidth: number;
  surfaceHeight: number;
  configuredBitrateKbps: number;
  codecPreference: 'h264' | 'hevc' | 'av1';
  hdr: boolean;
  yuv444: boolean;
  latencyMode: 'lowLatency' | 'balanced' | 'smooth';
  audioEnabled: boolean;
  audioChannels: 'stereo' | 'surround51' | 'surround71';
  playAudioOnHost: boolean;
  resetRemoteInputBeforeAdmission: boolean;
  desktopSurfaceCompatibility: boolean;
  streamEncryption: 'auto' | 'required' | 'compatible';
}

export interface MoonlightNativeStreamSnapshot extends NativeVideoDiagnosticEvidence {
  matched: boolean;
  code: string;
  sessionId: number;
  generation: number;
  ownerToken: number;
  transportReady: boolean;
  videoReady: boolean;
  audioReady: boolean;
  inputReady: boolean;
  controllerReady: boolean;
  physicalControllerReady: boolean;
  inputMayBeStuck: boolean;
  presentationFrameReady?: boolean;
  firstFrameReady: boolean;
  terminal: boolean;
  lastSequence: number;
  sampledAtMonotonicMs?: number;
  acceptedVideoFrames?: number;
  droppedVideoFrames?: number;
  acceptedVideoBytes?: number;
  rendererPresentedFrames?: number;
  acceptedAudioPackets?: number;
  rejectedAudioPackets?: number;
  acceptedAudioBytes?: number;
  rejectedInputEvents?: number;
  streamWidth?: number;
  streamHeight?: number;
  targetFps?: number;
  configuredBitrateKbps?: number;
  codec?: 'h264' | 'hevc' | 'av1';
  decoderQueueDepth?: number;
  decoderCodecLatencyMs?: number;
  decoderSurfaceUpdateFailures?: number;
  desktopSurfaceCompatibility?: boolean;
  nativeImagePresentation?: string;
  producerTransform?: string;
  appliedTransform?: string;
  producerTransformSampled?: boolean;
  producerTransformReadResult?: number;
  producerTransformSamples?: number;
  producerTransformChanges?: number;
  producerTransformReadFailures?: number;
  producerTransformClassMask?: number;
  producerTransformMatrix?: number[];
  appliedTextureTransform?: number[];
  rendererTransformValid?: boolean;
  rendererTransformVersion?: number;
  rendererRotationQuarterTurns?: number;
  rendererFlipX?: boolean;
  rendererFlipY?: boolean;
  decoderGeneration?: number;
  rendererGeneration?: number;
}

export interface MoonlightNativePort {
  getCapabilities(): MoonlightBridgeCapabilities;
  requestAsync(request: MoonlightNativeRequest): Promise<MoonlightNativeResult>;
  cancelRequest(key: MoonlightNativeRequestKey): boolean;
  cancelOwner(ownerToken: number): number;
  pollEvents(ownerToken: number, afterSequence: number, limit: number): MoonlightNativeEvent[];
}

export interface MoonlightAccountLeasePort {
  currentAccountLease(): AccountSessionLease | null;
  isLeaseCurrent(lease: AccountSessionLease): boolean;
}

export interface MoonlightHostContext {
  lease: AccountSessionLease;
  ownerScopeFingerprint: string;
  ownerToken: number;
  generation: number;
  /** Durable local record key used only for owner-scoped app-cache rows. */
  localHostId?: string;
  /** Native identity key. This must stay aligned with the pairing identity. */
  hostId: string;
  serverUuid: string;
  installationId?: string;
  pinnedCertificateSha256?: string;
  endpoint: MoonlightNativeEndpoint;
  timeoutMs: number;
}

export type MoonlightHostServiceCode =
  MoonlightNativeCode | 'stale_lease' | 'invalid_context' | 'native_exception' |
  'cache_failed' | 'disposed' | 'lifecycle_closed';

export interface MoonlightHostServiceResult {
  ok: boolean;
  code: MoonlightHostServiceCode;
  nativeCode: MoonlightNativeCode | '';
  key: MoonlightNativeRequestKey;
  stale: boolean;
  cacheCode: MoonlightAppCacheCode | '';
  visibleApps: MoonlightAppCacheEntry[];
  nativeResult: MoonlightNativeResult | null;
}

const MAX_SAFE_INTEGER: number = 9007199254740991;
const APP_CACHE_TTL_MS: number = 24 * 60 * 60 * 1000;
const MAX_STANDARD_OPERATION_TIMEOUT_MS: number = 30000;

function emptyCapabilities(): MoonlightBridgeCapabilities {
  return {
    bridgeCompiled: false,
    identityReady: false,
    identityDeletionReady: false,
    transportReady: false,
    trustReady: false,
    commitReady: false,
    pairingReady: false,
    hostControlReady: false,
    blocker: 'runtime_proof_required'
  };
}

function emptyKey(): MoonlightNativeRequestKey {
  return { requestId: 0, generation: 0, ownerToken: 0 };
}

function keysEqual(left: MoonlightNativeRequestKey,
  right: MoonlightNativeRequestKey): boolean {
  return left.requestId === right.requestId &&
    left.generation === right.generation &&
    left.ownerToken === right.ownerToken;
}

function diagnosticMoonlightHostEvent(operation: MoonlightNativeOperation): string {
  if (operation === 'pair' || operation === 'unpair' || operation === 'delete_identity') {
    return 'moonlight_pair';
  }
  if (operation === 'catalog' || operation === 'asset') { return 'moonlight_catalog'; }
  return 'moonlight_launch';
}

function diagnosticMoonlightHostOutcome(code: MoonlightHostServiceCode): DiagnosticOutcome {
  if (code === 'ok') { return 'succeeded'; }
  if (code === 'cancelled') { return 'cancelled'; }
  if (code === 'deadline_exceeded') { return 'timeout'; }
  if (code === 'stale' || code === 'stale_lease' || code === 'disposed' ||
      code === 'lifecycle_closed') { return 'skipped'; }
  return 'failed';
}

function diagnosticMoonlightHostCode(code: MoonlightHostServiceCode): number {
  switch (code) {
    case 'ok': return 0;
    case 'invalid_argument':
    case 'invalid_context': return 1;
    case 'busy': return 2;
    case 'runtime_proof_required': return 3;
    case 'unavailable': return 4;
    case 'unpaired': return 5;
    case 'app_not_found': return 6;
    case 'invalid_catalog': return 7;
    case 'resume_required': return 8;
    case 'host_busy': return 9;
    case 'confirmation_required': return 10;
    case 'action_rejected': return 11;
    case 'outcome_unknown': return 12;
    case 'cancelled': return 13;
    case 'stale':
    case 'stale_lease': return 14;
    case 'deadline_exceeded': return 15;
    case 'transport_failure': return 16;
    case 'protocol_failure': return 17;
    case 'repair_required': return 18;
    case 'shutting_down': return 19;
    case 'native_exception': return 20;
    case 'cache_failed': return 21;
    case 'disposed': return 22;
    case 'lifecycle_closed': return 23;
    case 'codec_unavailable': return 24;
  }
}

/** Collects the pair stage/error evidence native reports as fixed diagnostic rows. */
export function moonlightPairDiagnosticFacts(
  diagnostics: MoonlightNativeDiagnostic[]): DiagnosticMoonlightPairFacts {
  const row = (stage: string): MoonlightNativeDiagnostic | undefined =>
    diagnostics.find((item: MoonlightNativeDiagnostic): boolean => item.stage === stage);
  const token = (stage: string): string => {
    const found: MoonlightNativeDiagnostic | undefined = row(stage);
    return found === undefined ? '' : found.code;
  };
  // Without a pairing row the serverinfo preflight is what stopped the attempt.
  const pairing: MoonlightNativeDiagnostic | undefined = row('pairing');
  const status: MoonlightNativeDiagnostic | undefined =
    pairing === undefined ? row('serverinfo') : pairing;
  return moonlightPairDiagnosticFact(token('serverinfo'), token('pairing_stage'),
    token('pairing_code'), token('pairing'), token('pairing_transport'), token('pairing_send'),
    token('pairing_port'), token('pairing_cleanup'),
    status === undefined ? 0 : status.httpStatus, status === undefined ? 0 : status.xmlStatus,
    status === undefined ? 0 : status.transportAttempts);
}

export function moonlightPairFailureMessage(result: MoonlightHostServiceResult): string {
  const nativeResult: MoonlightNativeResult | null = result.nativeResult;
  return moonlightPairFailureText(result.code, moonlightPairDiagnosticFacts(
    nativeResult !== null && Array.isArray(nativeResult.diagnostics) ?
      nativeResult.diagnostics : []));
}

function diagnosticMoonlightHostRuntime(
  nativeResult: MoonlightNativeResult): DiagnosticRuntimeFacts | undefined {
  if (nativeResult.operation !== 'pair' || !Array.isArray(nativeResult.diagnostics)) {
    return undefined;
  }
  const runtime: DiagnosticRuntimeFacts = emptyDiagnosticRuntimeFacts();
  runtime.moonlightPair = moonlightPairDiagnosticFacts(nativeResult.diagnostics);
  return runtime;
}

function serviceResult(code: MoonlightHostServiceCode,
  key: MoonlightNativeRequestKey = emptyKey(),
  nativeResult: MoonlightNativeResult | null = null,
  cacheCode: MoonlightAppCacheCode | '' = '',
  visibleApps: MoonlightAppCacheEntry[] = [],
  network: DiagnosticNetworkFacts = emptyDiagnosticNetworkFacts(),
  durationMs: number = 0): MoonlightHostServiceResult {
  if (nativeResult !== null) {
    recordDiagnosticEvent('connection.moonlight',
      diagnosticMoonlightHostEvent(nativeResult.operation),
      diagnosticMoonlightHostOutcome(code), key.requestId, key.generation,
      diagnosticMoonlightHostCode(code), durationMs,
      nativeResult.partialAppCount > 0 ? nativeResult.partialAppCount : 0,
      0, diagnosticMoonlightHostRuntime(nativeResult), network);
  }
  return {
    ok: code === 'ok',
    code: code,
    nativeCode: nativeResult === null ? '' : nativeResult.code,
    key: key,
    stale: code === 'stale' || code === 'stale_lease' || code === 'disposed',
    cacheCode: cacheCode,
    visibleApps: visibleApps,
    nativeResult: nativeResult
  };
}

function diagnosticMoonlightRequestNetwork(
  request: MoonlightNativeRequest): DiagnosticNetworkFacts {
  try {
    const families: string[] = [];
    let scopedIpv6: boolean = false;
    for (let index: number = 0; index < request.endpoint.addresses.length; index++) {
      const address: MoonlightNativeAddress = request.endpoint.addresses[index];
      families.push(address.family);
      if (address.family === 'ipv6' && (address.scope ?? '').trim().length > 0) {
        scopedIpv6 = true;
      }
    }
    return diagnosticNetworkFactsForCandidates(families, scopedIpv6);
  } catch (_err) {
    return emptyDiagnosticNetworkFacts();
  }
}

function safePositiveInteger(value: number): boolean {
  return Number.isSafeInteger(value) && value > 0;
}

function hostContextShapeValid(context: MoonlightHostContext): boolean {
  return context !== undefined && context !== null &&
    /^[0-9a-f]{64}$/.test(context.ownerScopeFingerprint) &&
    safePositiveInteger(context.ownerToken) &&
    safePositiveInteger(context.generation) &&
    context.hostId.trim().length > 0 && context.hostId.length <= 256 &&
    (context.localHostId === undefined ||
      (context.localHostId.trim().length > 0 && context.localHostId.length <= 256)) &&
    context.serverUuid.trim().length > 0 && context.serverUuid.length <= 256 &&
    (context.installationId === undefined ||
      (context.installationId.trim().length > 0 && context.installationId.length <= 256)) &&
    (context.pinnedCertificateSha256 === undefined ||
      /^[0-9a-f]{64}$/.test(context.pinnedCertificateSha256)) &&
    Number.isSafeInteger(context.timeoutMs) && context.timeoutMs >= 100 &&
    context.timeoutMs <= 120000 && context.endpoint !== undefined &&
    context.endpoint !== null;
}

function safeSupportedVideoCodecs(mask: number | undefined): boolean {
  return mask !== undefined && Number.isSafeInteger(mask) &&
    mask >= 0 && mask <= 0x10101 && (mask & ~0x10101) === 0;
}

function nativeResultShapeMatches(result: MoonlightNativeResult,
  request: MoonlightNativeRequest): boolean {
  return result !== undefined && result !== null &&
    result.key !== undefined && result.key !== null &&
    result.operation === request.operation && keysEqual(result.key, request.key) &&
    Number.isSafeInteger(result.partialAppCount) && result.partialAppCount >= 0 &&
    Number.isSafeInteger(result.observedAtMs) && result.observedAtMs >= 0 &&
    (result.code !== 'codec_unavailable' ||
      ((!result.mutationMayHaveBeenSent && result.actionTruth === 'not_attempted') &&
        (request.operation === 'launch' || request.operation === 'resume') &&
        safeSupportedVideoCodecs(result.supportedVideoCodecMask))) &&
    result.identityExistingCount === 0 &&
    result.identityDeletedCount === 0 &&
    result.identityRemainingCount === 0;
}

function completeNativeCatalog(result: MoonlightNativeResult): boolean {
  return result.operation === 'catalog' && result.code === 'ok' && result.terminalStage === 'complete' &&
    result.preflightTruth === 'confirmed' && result.partialAppCount === 0 && Array.isArray(result.apps);
}

class MoonlightNapiPort implements MoonlightNativePort {
  getCapabilities(): MoonlightBridgeCapabilities {
    return rdpnapi.moonlightGetBridgeCapabilities();
  }

  requestAsync(request: MoonlightNativeRequest): Promise<MoonlightNativeResult> {
    return rdpnapi.moonlightRequestAsync(request);
  }

  cancelRequest(key: MoonlightNativeRequestKey): boolean {
    return rdpnapi.moonlightCancelRequest(key);
  }

  cancelOwner(ownerToken: number): number {
    return rdpnapi.moonlightCancelOwner(ownerToken);
  }

  pollEvents(ownerToken: number, afterSequence: number,
    limit: number): MoonlightNativeEvent[] {
    return rdpnapi.moonlightPollEvents(ownerToken, afterSequence, limit);
  }
}

interface PendingRequest {
  key: MoonlightNativeRequestKey;
  lease: AccountSessionLease;
}

export class MoonlightHostService {
  private readonly native: MoonlightNativePort;
  private readonly leases: MoonlightAccountLeasePort;
  private readonly cache: MoonlightAppCacheService;
  private readonly ownerAdmission: MoonlightRuntimeOwnerAdmissionPort | null;
  private readonly pending: Map<string, PendingRequest> = new Map<string, PendingRequest>();
  private readonly disposedOwners: Set<number> = new Set<number>();
  private readonly verifiedCatalogs: WeakMap<MoonlightHostServiceResult, MoonlightHostContext> =
    new WeakMap<MoonlightHostServiceResult, MoonlightHostContext>();
  private nextRequestId: number = 1;
  private staleCompletionCount: number = 0;
  private staleEventCount: number = 0;

  constructor(native: MoonlightNativePort = new MoonlightNapiPort(),
    leases: MoonlightAccountLeasePort = CloudStore.getInstance(),
    cache: MoonlightAppCacheService = new MoonlightAppCacheService(CloudStore.getInstance()),
    ownerAdmission: MoonlightRuntimeOwnerAdmissionPort | null =
      MoonlightRuntimeOwnerRegistry.getInstance()) {
    this.native = native;
    this.leases = leases;
    this.cache = cache;
    this.ownerAdmission = ownerAdmission;
  }

  capabilities(): MoonlightBridgeCapabilities {
    try {
      return this.native.getCapabilities();
    } catch (_) {
      return emptyCapabilities();
    }
  }

  async pair(context: MoonlightHostContext, installationId: string,
    pin: Uint8Array, allowLegacySha1: boolean = false): Promise<MoonlightHostServiceResult> {
    const pinCopy: Uint8Array = new Uint8Array(pin);
    const request: MoonlightNativeRequest = this.baseRequest('pair', context);
    request.installationId = installationId;
    request.allowLegacySha1 = allowLegacySha1;
    request.pin = pinCopy;
    return this.execute(context, request, (): void => { pinCopy.fill(0); });
  }

  async unpair(context: MoonlightHostContext): Promise<MoonlightHostServiceResult> {
    return this.execute(context, this.baseRequest('unpair', context));
  }

  async catalog(context: MoonlightHostContext): Promise<MoonlightHostServiceResult> {
    return this.execute(context, this.baseRequest('catalog', context), undefined, true);
  }

  /** The host add flow can show an authenticated directory before deciding to save the host. */
  async catalogRuntime(context: MoonlightHostContext): Promise<MoonlightHostServiceResult> {
    const acquired = await this.execute(context, this.baseRequest('catalog', context));
    if (acquired.ok && acquired.nativeResult !== null && completeNativeCatalog(acquired.nativeResult) &&
        context.endpoint.pinnedTrustAvailable === true && context.pinnedCertificateSha256 !== undefined &&
        /^[0-9a-f]{64}$/.test(context.pinnedCertificateSha256)) {
      this.verifiedCatalogs.set(acquired, context);
    }
    return acquired;
  }

  /** Publishes the exact directory already obtained by this wizard to the durable host's local cache. */
  persistRuntimeCatalog(acquired: MoonlightHostServiceResult, saved: MoonlightHostLocalView): boolean {
    const source = this.verifiedCatalogs.get(acquired);
    const nativeResult = acquired.nativeResult;
    if (source === undefined || this.disposedOwners.has(source.ownerToken) ||
        nativeResult === null || !completeNativeCatalog(nativeResult) || !keysEqual(nativeResult.key, acquired.key) ||
        nativeResult.key.ownerToken !== source.ownerToken || nativeResult.key.generation !== source.generation ||
        !saved.ok || !saved.paired || saved.host === null || saved.host.serverUuid !== source.serverUuid ||
        saved.serverCertificateSha256 !== source.pinnedCertificateSha256 ||
        !accountSessionLeaseEquals(saved.lease, source.lease) || !this.contextCurrent(source, source.lease)) {
      return false;
    }
    const context: MoonlightHostContext = {
      lease: source.lease, ownerScopeFingerprint: source.ownerScopeFingerprint, ownerToken: source.ownerToken,
      generation: source.generation, hostId: source.hostId, serverUuid: source.serverUuid, localHostId: saved.host.id,
      installationId: source.installationId, pinnedCertificateSha256: source.pinnedCertificateSha256,
      endpoint: source.endpoint, timeoutMs: source.timeoutMs
    };
    if (!this.commitCatalog(context, source.lease, nativeResult, emptyDiagnosticNetworkFacts()).ok) { return false; }
    this.verifiedCatalogs.delete(acquired);
    return true;
  }

  async asset(context: MoonlightHostContext, appId: number,
    catalogGeneration: number): Promise<MoonlightHostServiceResult> {
    const request: MoonlightNativeRequest = this.baseRequest('asset', context);
    request.appId = appId;
    request.catalogGeneration = catalogGeneration;
    return this.execute(context, request);
  }

  async launch(context: MoonlightHostContext, appId: number,
    configuration: MoonlightNativeLaunchConfiguration, isCurrent: () => boolean = (): boolean => true,
    authorizeApp?: MoonlightLaunchApproval, dispatch?: MoonlightControlDispatch): Promise<MoonlightHostServiceResult> {
    return this.launchOrResume('launch', context, appId, configuration, isCurrent, authorizeApp, dispatch);
  }

  async resume(context: MoonlightHostContext, appId: number,
    configuration: MoonlightNativeLaunchConfiguration, isCurrent: () => boolean = (): boolean => true,
    authorizeApp?: MoonlightLaunchApproval, dispatch?: MoonlightControlDispatch): Promise<MoonlightHostServiceResult> {
    return this.launchOrResume('resume', context, appId, configuration, isCurrent, authorizeApp, dispatch);
  }

  async quit(context: MoonlightHostContext, expectedCurrentAppId: number,
    userConfirmedTermination: boolean): Promise<MoonlightHostServiceResult> {
    const request: MoonlightNativeRequest = this.baseRequest('quit', context);
    request.expectedCurrentAppId = expectedCurrentAppId;
    request.userConfirmedTermination = userConfirmedTermination;
    return this.execute(context, request);
  }

  cancel(key: MoonlightNativeRequestKey): boolean {
    if (!safePositiveInteger(key.requestId) || !safePositiveInteger(key.generation) ||
        !safePositiveInteger(key.ownerToken)) {
      return false;
    }
    try {
      return this.native.cancelRequest(key);
    } catch (_) {
      return false;
    }
  }

  disposeOwner(ownerToken: number): number {
    if (!safePositiveInteger(ownerToken)) { return 0; }
    this.disposedOwners.add(ownerToken);
    if (this.ownerAdmission !== null) {
      this.ownerAdmission.retireOwner(ownerToken);
    }
    try {
      return this.native.cancelOwner(ownerToken);
    } catch (_) {
      return 0;
    }
  }

  cancelOwner(ownerToken: number): number {
    if (!safePositiveInteger(ownerToken)) { return 0; }
    try {
      return this.native.cancelOwner(ownerToken);
    } catch (_) {
      return 0;
    }
  }

  pollEvents(context: MoonlightHostContext, afterSequence: number = 0,
    limit: number = 64): MoonlightNativeEvent[] {
    let captured: AccountSessionLease;
    try {
      captured = cloneAccountSessionLease(context.lease);
    } catch (_) {
      return [];
    }
    if (!this.contextCurrent(context, captured) ||
        this.disposedOwners.has(context.ownerToken) ||
        !Number.isSafeInteger(afterSequence) || afterSequence < 0 ||
        !Number.isSafeInteger(limit) || limit < 1 || limit > 128) {
      return [];
    }
    let source: MoonlightNativeEvent[];
    try {
      source = this.native.pollEvents(context.ownerToken, afterSequence, limit);
    } catch (_) {
      return [];
    }
    const accepted: MoonlightNativeEvent[] = [];
    for (let i = 0; i < source.length; i++) {
      const event: MoonlightNativeEvent = source[i];
      if (event.key.ownerToken === context.ownerToken &&
          event.key.generation === context.generation &&
          this.contextCurrent(context, captured) &&
          !this.disposedOwners.has(context.ownerToken)) {
        accepted.push(event);
      } else {
        this.staleEventCount++;
      }
    }
    return accepted;
  }

  staleCompletions(): number { return this.staleCompletionCount; }
  staleEvents(): number { return this.staleEventCount; }

  private async launchOrResume(operation: 'launch' | 'resume',
    context: MoonlightHostContext, appId: number, configuration: MoonlightNativeLaunchConfiguration,
    isCurrent: () => boolean, authorizeApp?: MoonlightLaunchApproval, dispatch?: MoonlightControlDispatch):
    Promise<MoonlightHostServiceResult> {
    if (configuration === undefined || configuration === null) {
      return serviceResult('invalid_context');
    }
    const authorized = (): boolean => {
      try { return isCurrent(); } catch (_error) { return false; }
    };
    if (!authorized()) { return serviceResult('stale'); }
    // Native Host Control deliberately launches only from an authenticated
    // catalog snapshot owned by this exact lifecycle fence. Refresh it here so
    // a valid locally cached catalog remains launchable after process/page
    // recreation and cannot authorize an app removed from the host.
    const readCatalog = (): Promise<MoonlightHostServiceResult> => this.execute(context, this.baseRequest('catalog', context));
    const catalogResult = dispatch === undefined ? await readCatalog() : await dispatch(readCatalog, authorized);
    if (catalogResult === null) { return serviceResult('stale'); }
    if (!catalogResult.ok) { return catalogResult; }
    if (!authorized()) { return serviceResult('stale', catalogResult.key, catalogResult.nativeResult); }
    let grant: (() => boolean) | null = null;
    if (authorizeApp !== undefined) {
      const app = catalogResult.nativeResult?.apps.find((item: MoonlightNativeApp): boolean => item.id === appId);
      if (app === undefined) { return serviceResult('app_not_found', catalogResult.key, catalogResult.nativeResult); }
      grant = await authorizeApp(app);
      if (grant === null) { return serviceResult('stale', catalogResult.key, catalogResult.nativeResult); }
    }
    const send = (): Promise<MoonlightHostServiceResult> => {
      if (!authorized() || (grant !== null && !grant())) {
        return Promise.resolve(serviceResult('stale', catalogResult.key, catalogResult.nativeResult));
      }
      const request: MoonlightNativeRequest = this.baseRequest(operation, context);
      request.appId = appId;
      request.catalogGeneration = context.generation;
      request.launchConfiguration = configuration;
      return this.execute(context, request);
    };
    if (dispatch === undefined) { return await send(); }
    return await dispatch(send, authorized) ?? serviceResult('stale', catalogResult.key, catalogResult.nativeResult);
  }

  private baseRequest(operation: MoonlightNativeOperation,
    context: MoonlightHostContext): MoonlightNativeRequest {
    const request: MoonlightNativeRequest = {
      operation: operation,
      key: {
        requestId: this.allocateRequestId(),
        generation: context.generation,
        ownerToken: context.ownerToken
      },
      ownerScopeFingerprint: context.ownerScopeFingerprint,
      hostId: context.hostId,
      serverUuid: context.serverUuid,
      endpoint: context.endpoint,
      timeoutMs: operation === 'pair' ? context.timeoutMs :
        Math.min(context.timeoutMs, MAX_STANDARD_OPERATION_TIMEOUT_MS)
    };
    if (context.installationId !== undefined) {
      request.installationId = context.installationId;
    }
    if (context.pinnedCertificateSha256 !== undefined) {
      request.pinnedCertificateSha256 = context.pinnedCertificateSha256;
    }
    return request;
  }

  private allocateRequestId(): number {
    for (let attempts = 0; attempts < 1024; attempts++) {
      const candidate: number = this.nextRequestId;
      this.nextRequestId = candidate >= MAX_SAFE_INTEGER ? 1 : candidate + 1;
      let inUse: boolean = false;
      this.pending.forEach((pending: PendingRequest): void => {
        if (pending.key.requestId === candidate) { inUse = true; }
      });
      if (!inUse) { return candidate; }
    }
    return 0;
  }

  private requestIdentity(key: MoonlightNativeRequestKey): string {
    return key.requestId.toString() + ':' + key.generation.toString() + ':' +
      key.ownerToken.toString();
  }

  private contextCurrent(context: MoonlightHostContext,
    captured: AccountSessionLease): boolean {
    try {
      return hostContextShapeValid(context) &&
        context.ownerScopeFingerprint ===
          moonlightOwnerScopeFingerprint(captured.ownerScopeId) &&
        accountSessionLeaseEquals(context.lease, captured) &&
        accountSessionLeaseEquals(this.leases.currentAccountLease(), captured) &&
        this.leases.isLeaseCurrent(captured);
    } catch (_) {
      return false;
    }
  }

  private releaseSafely(release: (() => void) | undefined): void {
    if (release === undefined) { return; }
    try { release(); } catch (_) {}
  }

  private async execute(context: MoonlightHostContext,
    request: MoonlightNativeRequest, release: (() => void) | undefined = undefined,
    commitCatalog: boolean = false): Promise<MoonlightHostServiceResult> {
    let captured: AccountSessionLease;
    try {
      captured = cloneAccountSessionLease(context.lease);
    } catch (_) {
      this.releaseSafely(release);
      return serviceResult('invalid_context', request.key);
    }
    if (!this.contextCurrent(context, captured) || request.key.requestId === 0) {
      this.releaseSafely(release);
      return serviceResult('invalid_context', request.key);
    }
    if (this.disposedOwners.has(context.ownerToken)) {
      this.releaseSafely(release);
      return serviceResult('disposed', request.key);
    }
    if (this.ownerAdmission !== null &&
        !this.ownerAdmission.beginOwnerRequest(context.ownerToken, captured)) {
      this.releaseSafely(release);
      return serviceResult('lifecycle_closed', request.key);
    }
    const diagnosticNetwork: DiagnosticNetworkFacts =
      diagnosticMoonlightRequestNetwork(request);
    const identity: string = this.requestIdentity(request.key);
    this.pending.set(identity, { key: request.key, lease: captured });
    const startedAtMs: number = Date.now();
    let nativePromise: Promise<MoonlightNativeResult>;
    try {
      nativePromise = this.native.requestAsync(request);
    } catch (_) {
      this.pending.delete(identity);
      this.finishOwnerRequest(context.ownerToken, captured);
      this.releaseSafely(release);
      return serviceResult('native_exception', request.key);
    }
    this.releaseSafely(release);

    let nativeResult: MoonlightNativeResult;
    try {
      nativeResult = await nativePromise;
    } catch (_) {
      this.pending.delete(identity);
      this.finishOwnerRequest(context.ownerToken, captured);
      return serviceResult('native_exception', request.key);
    }
    this.pending.delete(identity);
    this.finishOwnerRequest(context.ownerToken, captured);
    if (!nativeResultShapeMatches(nativeResult, request)) {
      return serviceResult('protocol_failure', request.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    if (!this.contextCurrent(context, captured) ||
        this.disposedOwners.has(context.ownerToken)) {
      this.staleCompletionCount++;
      return serviceResult(this.disposedOwners.has(context.ownerToken) ?
        'disposed' : 'stale_lease', request.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    if (commitCatalog && nativeResult.code === 'ok') {
      return this.commitCatalog(context, captured, nativeResult, diagnosticNetwork);
    }
    return serviceResult(nativeResult.code, request.key, nativeResult,
      '', [], diagnosticNetwork, Math.max(0, Date.now() - startedAtMs));
  }

  private finishOwnerRequest(ownerToken: number, lease: AccountSessionLease): void {
    if (this.ownerAdmission === null) { return; }
    this.ownerAdmission.finishOwnerRequest(ownerToken, lease);
  }

  private commitCatalog(context: MoonlightHostContext, captured: AccountSessionLease,
    nativeResult: MoonlightNativeResult,
    diagnosticNetwork: DiagnosticNetworkFacts): MoonlightHostServiceResult {
    if (!completeNativeCatalog(nativeResult)) {
      return serviceResult('invalid_catalog', nativeResult.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    if (context.localHostId === undefined || context.localHostId.trim().length === 0) {
      return serviceResult('invalid_context', nativeResult.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    const cacheHostId: string = context.localHostId.trim();
    const nowMs: number = nativeResult.observedAtMs > 0 ?
      nativeResult.observedAtMs : Date.now();
    const expiresAt: number = Math.min(MAX_SAFE_INTEGER, nowMs + APP_CACHE_TTL_MS);
    const rows: MoonlightAppCacheEntry[] = [];
    const appIds: string[] = [];
    for (let i = 0; i < nativeResult.apps.length; i++) {
      const app: MoonlightNativeApp = nativeResult.apps[i];
      const appId: string = app.id.toString();
      if (!safePositiveInteger(app.id) || app.title.trim().length === 0 ||
          app.title.length > 256 || appIds.indexOf(appId) >= 0) {
        return serviceResult('invalid_catalog', nativeResult.key, nativeResult,
          '', [], diagnosticNetwork);
      }
      appIds.push(appId);
      const row = new MoonlightAppCacheEntry();
      row.id = moonlightAppCacheIdentity(captured.ownerScopeId, cacheHostId, appId);
      row.userId = captured.ownerScopeId;
      row.hostId = cacheHostId;
      row.appId = appId;
      row.title = app.title;
      row.available = true;
      row.sortOrder = i;
      row.lastCatalogAt = nowMs;
      row.expiresAt = expiresAt;
      row.lastAccessedAt = nowMs;
      row.sizeBytes = 0;
      rows.push(row);
    }
    if (!this.contextCurrent(context, captured)) {
      this.staleCompletionCount++;
      return serviceResult('stale_lease', nativeResult.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    let cacheResult: MoonlightAppCacheResult;
    try {
      cacheResult = this.cache.refreshCatalog(captured, cacheHostId, rows, true, nowMs);
    } catch (_) {
      return serviceResult('cache_failed', nativeResult.key, nativeResult,
        '', [], diagnosticNetwork);
    }
    if (!this.contextCurrent(context, captured)) {
      this.staleCompletionCount++;
      return serviceResult('stale_lease', nativeResult.key, nativeResult,
        cacheResult.code, [], diagnosticNetwork);
    }
    if (!cacheResult.ok) {
      return serviceResult(cacheResult.code === 'stale_lease' ?
        'stale_lease' : 'cache_failed', nativeResult.key, nativeResult,
        cacheResult.code, [], diagnosticNetwork);
    }
    return serviceResult('ok', nativeResult.key, nativeResult, cacheResult.code,
      cacheResult.visibleEntries, diagnosticNetwork);
  }
}
