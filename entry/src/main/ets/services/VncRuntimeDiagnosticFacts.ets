import { VncFlowFactsSource } from '../types/rdpnapi';

/**
 * What a black VNC canvas needs to tell apart: a silent server, one that answers without pixels, or a first picture
 * that was itself black. Numbers and fixed protocol values only; host names and pixels never reach this shape.
 */
export interface DiagnosticVncFlowFacts {
  phase: string;
  rfbMinor: number;
  appleRfb: boolean;
  securityTypesOffered: string;
  securityType: number;
  sourceEncoding: number;
  serverMessages: number;
  framebufferUpdates: number;
  framebufferRequests: number;
  deferredRequests: number;
  requestReissues: number;
  serverTimeouts: number;
  flowAdvertised: boolean;
  flowMode: number;
  flowPeerContinuous: boolean;
  flowFenceConfirmed: boolean;
  firstPixelOverdue: boolean;
  firstFrameSamples: number;
  firstFrameLitSamples: number;
}

const UNKNOWN: string = 'unknown';
const PHASES: string[] = ['idle', 'tcp_connect', 'tls', 'banner', 'security_types', 'auth', 'security_result',
  'server_init', 'first_update', 'streaming'];
const SECURITY_TYPES: RegExp = /^[0-9]{0,3}(,[0-9]{1,3}){0,7}$/;
const FACT_KEYS: string[] = ['phase', 'rfbMinor', 'appleRfb', 'securityTypesOffered', 'securityType', 'sourceEncoding',
  'serverMessages', 'framebufferUpdates', 'framebufferRequests', 'deferredRequests', 'requestReissues',
  'serverTimeouts', 'flowAdvertised', 'flowMode', 'flowPeerContinuous', 'flowFenceConfirmed', 'firstPixelOverdue',
  'firstFrameSamples', 'firstFrameLitSamples'];

function counter(value: number | undefined): number {
  return value !== undefined && Number.isSafeInteger(value) && value >= 0 ? value : 0;
}

function isCounter(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 0;
}

export function diagnosticVncFlowFacts(source: VncFlowFactsSource): DiagnosticVncFlowFacts {
  const phase: string = source.vncPhase ?? UNKNOWN;
  const offered: string = source.vncSecurityTypesOffered ?? '';
  const encoding: number = source.vncSourceEncoding ?? -1;
  return {
    phase: PHASES.indexOf(phase) >= 0 ? phase : UNKNOWN,
    rfbMinor: counter(source.vncRfbMinor),
    appleRfb: source.vncAppleRfb === true,
    securityTypesOffered: SECURITY_TYPES.test(offered) ? offered : '',
    securityType: counter(source.vncSecurityType),
    sourceEncoding: Number.isSafeInteger(encoding) ? encoding : -1,
    serverMessages: counter(source.vncServerMessages),
    framebufferUpdates: counter(source.vncFramebufferUpdates),
    framebufferRequests: counter(source.vncFramebufferRequests),
    deferredRequests: counter(source.vncDeferredRequests),
    requestReissues: counter(source.vncRequestReissues),
    serverTimeouts: counter(source.vncServerTimeouts),
    flowAdvertised: source.vncFlowAdvertised === true,
    flowMode: counter(source.vncFlowMode),
    flowPeerContinuous: source.vncFlowPeerContinuous === true,
    flowFenceConfirmed: source.vncFlowFenceConfirmed === true,
    firstPixelOverdue: source.vncFirstPixelOverdue === true,
    firstFrameSamples: counter(source.vncFirstFrameSamples),
    firstFrameLitSamples: counter(source.vncFirstFrameLitSamples)
  };
}

export function diagnosticVncFlowFactsAreValid(facts: DiagnosticVncFlowFacts): boolean {
  return (facts.phase === UNKNOWN || PHASES.indexOf(facts.phase) >= 0) &&
    typeof facts.securityTypesOffered === 'string' && SECURITY_TYPES.test(facts.securityTypesOffered) &&
    typeof facts.appleRfb === 'boolean' && typeof facts.flowAdvertised === 'boolean' &&
    typeof facts.flowPeerContinuous === 'boolean' && typeof facts.flowFenceConfirmed === 'boolean' &&
    typeof facts.firstPixelOverdue === 'boolean' && Number.isSafeInteger(facts.sourceEncoding) &&
    isCounter(facts.rfbMinor) && isCounter(facts.securityType) && isCounter(facts.serverMessages) &&
    isCounter(facts.framebufferUpdates) && isCounter(facts.framebufferRequests) &&
    isCounter(facts.deferredRequests) && isCounter(facts.requestReissues) && isCounter(facts.serverTimeouts) &&
    isCounter(facts.flowMode) && isCounter(facts.firstFrameSamples) && isCounter(facts.firstFrameLitSamples);
}

export function copyDiagnosticVncFlowFacts(facts: DiagnosticVncFlowFacts): DiagnosticVncFlowFacts {
  return {
    phase: facts.phase,
    rfbMinor: facts.rfbMinor,
    appleRfb: facts.appleRfb,
    securityTypesOffered: facts.securityTypesOffered,
    securityType: facts.securityType,
    sourceEncoding: facts.sourceEncoding,
    serverMessages: facts.serverMessages,
    framebufferUpdates: facts.framebufferUpdates,
    framebufferRequests: facts.framebufferRequests,
    deferredRequests: facts.deferredRequests,
    requestReissues: facts.requestReissues,
    serverTimeouts: facts.serverTimeouts,
    flowAdvertised: facts.flowAdvertised,
    flowMode: facts.flowMode,
    flowPeerContinuous: facts.flowPeerContinuous,
    flowFenceConfirmed: facts.flowFenceConfirmed,
    firstPixelOverdue: facts.firstPixelOverdue,
    firstFrameSamples: facts.firstFrameSamples,
    firstFrameLitSamples: facts.firstFrameLitSamples
  };
}

export function parseDiagnosticVncFlowFacts(value: Object): DiagnosticVncFlowFacts | null {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) { return null; }
  const source: Record<string, Object> = value as Record<string, Object>;
  const keys: string[] = Object.keys(source).sort();
  const expected: string[] = FACT_KEYS.slice().sort();
  if (keys.length !== expected.length) { return null; }
  for (let index: number = 0; index < keys.length; index++) {
    if (keys[index] !== expected[index]) { return null; }
  }
  const facts: DiagnosticVncFlowFacts = {
    phase: source['phase'] as string,
    rfbMinor: source['rfbMinor'] as number,
    appleRfb: source['appleRfb'] as boolean,
    securityTypesOffered: source['securityTypesOffered'] as string,
    securityType: source['securityType'] as number,
    sourceEncoding: source['sourceEncoding'] as number,
    serverMessages: source['serverMessages'] as number,
    framebufferUpdates: source['framebufferUpdates'] as number,
    framebufferRequests: source['framebufferRequests'] as number,
    deferredRequests: source['deferredRequests'] as number,
    requestReissues: source['requestReissues'] as number,
    serverTimeouts: source['serverTimeouts'] as number,
    flowAdvertised: source['flowAdvertised'] as boolean,
    flowMode: source['flowMode'] as number,
    flowPeerContinuous: source['flowPeerContinuous'] as boolean,
    flowFenceConfirmed: source['flowFenceConfirmed'] as boolean,
    firstPixelOverdue: source['firstPixelOverdue'] as boolean,
    firstFrameSamples: source['firstFrameSamples'] as number,
    firstFrameLitSamples: source['firstFrameLitSamples'] as number
  };
  return diagnosticVncFlowFactsAreValid(facts) ? facts : null;
}
