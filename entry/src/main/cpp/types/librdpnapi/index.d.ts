export interface SessionTrafficSnapshot {
  available: boolean; sessionId: number; generation: string; scope: string; sampleMs: number;
  rxHigh: number; rxLow: number; txHigh: number; txLow: number;
}
export function getSessionTrafficStats(sessionId: number): SessionTrafficSnapshot;

export interface SystemKeyCaptureEvent {
  keyCode: number; action: number; windowId: number; displayId: number;
  eventId: number; actionTime: number; token: number; overflow: number;
}
export interface SystemKeyCaptureResult { status: number; token: number; }
export function startSystemKeyCapture(callback: (event: SystemKeyCaptureEvent) => void): SystemKeyCaptureResult;
export function stopSystemKeyCapture(token: number): number;
export interface SystemLockKeyStateResult {
  capsLockKnown: boolean;
  capsLock: boolean;
  numLockKnown: boolean;
  numLock: boolean;
  scrollLockKnown: boolean;
  scrollLock: boolean;
}
export function querySystemLockKeys(): SystemLockKeyStateResult;

import { NativeVideoDiagnosticEvidence } from '../../../ets/types/VideoDiagnosticEvidence';

export type MoonlightNativeOperation =
  'pair' | 'catalog' | 'asset' | 'launch' | 'resume' | 'quit' | 'unpair' |
  'delete_identity' | 'serverinfo';
export type MoonlightNativeCode =
  'ok' | 'invalid_argument' | 'busy' | 'runtime_proof_required' | 'unavailable' |
  'unpaired' | 'app_not_found' | 'invalid_catalog' | 'resume_required' |
  'host_busy' | 'confirmation_required' | 'action_rejected' | 'outcome_unknown' |
  'cancelled' | 'stale' | 'deadline_exceeded' | 'transport_failure' |
  'protocol_failure' | 'repair_required' | 'shutting_down' | 'codec_unavailable';
export type MoonlightNativeTruth =
  'not_attempted' | 'confirmed' | 'failed' | 'unknown';
export type MoonlightNativeTerminalStage = 'complete' | 'failed' | 'cancelled';

export interface NativeSessionOwnerIdentity {
  sessionId: number;
  generation: number;
  ownerToken: number;
  protocolSessionId?: string;
}

export interface NativeDisconnectReceipt {
  accepted: boolean;
  requestId: number;
  terminalState: number;
}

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
  workspaceWithoutSurface?: boolean;
  videoCodec?: 'h264' | 'hevc' | 'av1';
  resolutionPolicy?: 'exact' | 'hostCapability';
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
  workspaceWithoutSurface?: boolean;
  streamEncryption: 'auto' | 'required' | 'compatible';
}

export interface MoonlightNativeStreamStartResult {
  accepted: boolean;
  code: string;
  sessionId: number;
  generation: number;
  ownerToken: number;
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
  /** How long the pad's Start and Select have been held together; 0 when they are not. */
  controllerMenuHeldMs?: number;
  inputMayBeStuck: boolean;
  presentationFrameReady: boolean;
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
  acceptedInputEvents?: number;
  rejectedInputEvents?: number;
  decoderQueueDepth?: number;
  decoderInputDroppedFrames?: number;
  decoderWaitKeyframeDrops?: number;
  decoderInputTruncated?: number;
  decoderRenderOutputFailures?: number;
  decoderSurfaceUpdateFailures?: number;
  decoderSurfaceCoalescedNotifications?: number;
  decoderCodecLatencyMs?: number;
  decoderCodecLatencyMaxMs?: number;
  decoderLowLatencyEnabled?: boolean;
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
  streamWidth?: number;
  streamHeight?: number;
  targetFps?: number;
  configuredBitrateKbps?: number;
  codec?: 'h264' | 'hevc' | 'av1';
}

export interface MoonlightSurfaceRebindRequest {
  launchKey: MoonlightNativeRequestKey;
  rendererHandle: number;
}

export interface MoonlightAudioLifecycleRequest {
  launchKey: MoonlightNativeRequestKey;
  paused: boolean;
}

export interface MoonlightKeyInputRequest {
  launchKey: MoonlightNativeRequestKey;
  keyCode: number;
  pressed: boolean;
  normalizedToUsLayout: boolean;
}

export interface MoonlightTextInputRequest {
  launchKey: MoonlightNativeRequestKey;
  text: string;
}

export interface MoonlightPointerInputRequest {
  launchKey: MoonlightNativeRequestKey;
  action: 'relative' | 'absolute' | 'absoluteButton' | 'button' | 'scroll';
  x?: number;
  y?: number;
  contentLeft?: number;
  contentTop?: number;
  contentWidth?: number;
  contentHeight?: number;
  referenceWidth?: number;
  referenceHeight?: number;
  geometryGeneration?: number;
  button?: number;
  pressed?: boolean;
  horizontal?: boolean;
  scrollAmount?: number;
}

export interface MoonlightTouchInputRequest {
  launchKey: MoonlightNativeRequestKey;
  contactId: number;
  phase: 'down' | 'move' | 'up' | 'cancel';
  pointX: number;
  pointY: number;
  pressure: number;
  contactAreaMajor: number;
  contactAreaMinor: number;
  rotation: number;
  contentLeft: number;
  contentTop: number;
  contentWidth: number;
  contentHeight: number;
  referenceWidth: number;
  referenceHeight: number;
  geometryGeneration: number;
  hitMapGeneration: number;
}

export interface MoonlightInputLifecycleRequest {
  launchKey: MoonlightNativeRequestKey;
  reason: 'overlay_opened' | 'control_mode_changed' | 'display_rotated' |
    'focus_lost' | 'pip_entered' | 'backgrounded' | 'surface_detached' |
    'reconnect_started';
  suspended: boolean;
}

export interface MoonlightTouchModeRequest {
  launchKey: MoonlightNativeRequestKey;
  direct: boolean;
}

export type MoonlightVirtualControllerElement =
  'faceA' | 'faceB' | 'faceX' | 'faceY' | 'dpad' | 'leftStick' |
  'rightStick' | 'leftTrigger' | 'rightTrigger' | 'leftShoulder' |
  'rightShoulder' | 'leftStickClick' | 'rightStickClick' | 'menu' |
  'back' | 'special';

export interface MoonlightVirtualControllerModeRequest {
  launchKey: MoonlightNativeRequestKey;
  enabled: boolean;
  editing: boolean;
}

export interface MoonlightVirtualControllerRequest {
  launchKey: MoonlightNativeRequestKey;
  element: MoonlightVirtualControllerElement;
  phase: 'begin' | 'change' | 'end' | 'cancel';
  pointerId: number;
  primary: number;
  secondary: number;
}

export interface MoonlightNativeRequest {
  operation: MoonlightNativeOperation;
  key: MoonlightNativeRequestKey;
  ownerScopeFingerprint: string;
  installationId?: string;
  hostId?: string;
  serverUuid?: string;
  pinnedCertificateSha256?: string;
  endpoint?: MoonlightNativeEndpoint;
  timeoutMs?: number;
  appId?: number;
  catalogGeneration?: number;
  expectedCurrentAppId?: number;
  userConfirmedTermination?: boolean;
  allowLegacySha1?: boolean;
  pin?: ArrayBuffer | Uint8Array;
  launchConfiguration?: MoonlightNativeLaunchConfiguration;
}

export interface MoonlightNativeApp {
  id: number;
  title: string;
  hdrSupported?: boolean;
}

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

export function moonlightGetBridgeCapabilities(): MoonlightBridgeCapabilities;
export function moonlightAvailableWorkspaceSlots(): number;
export function moonlightRequestAsync(request: MoonlightNativeRequest):
  Promise<MoonlightNativeResult> & MoonlightNativeRequestKey;
export function moonlightCancelRequest(key: MoonlightNativeRequestKey): boolean;
export function moonlightCancelOwner(ownerToken: number): number;
export function moonlightPollEvents(ownerToken: number, afterSequence?: number,
  limit?: number): MoonlightNativeEvent[];
export function moonlightStartStream(request: MoonlightNativeStreamStartRequest):
  MoonlightNativeStreamStartResult;
export function moonlightAdoptWorkspaceStream(key: MoonlightNativeRequestKey): boolean;
export function moonlightGetStreamSnapshot(key: MoonlightNativeRequestKey):
  MoonlightNativeStreamSnapshot;
export function moonlightStopStream(key: MoonlightNativeRequestKey): boolean;
export function moonlightSuspendSurface(key: MoonlightNativeRequestKey): boolean;
export function moonlightReclaimDetachedWorkspaceMedia(): void;
export function moonlightUpdateWorkspacePresentationClaim(request: {
  launchKey: MoonlightNativeRequestKey;
  generation: number;
  claimed: boolean;
}): boolean;
export function moonlightRebindSurface(request: MoonlightSurfaceRebindRequest): boolean;
export function moonlightSetAudioPaused(request: MoonlightAudioLifecycleRequest): boolean;
export function moonlightSendKey(request: MoonlightKeyInputRequest): boolean;
export function moonlightSendText(request: MoonlightTextInputRequest): boolean;
export function moonlightSendPointer(request: MoonlightPointerInputRequest): boolean;
export function moonlightSendTouch(request: MoonlightTouchInputRequest): boolean;
export function moonlightSetInputSuspended(request: MoonlightInputLifecycleRequest): boolean;
/** The connected pad's user settings; `type` 0 follows the pad, 1 Xbox, 2 PlayStation, 3 Nintendo. */
export interface MoonlightControllerSettings {
  type: number;
  swapFaceAB: boolean;
  swapFaceXY: boolean;
  stickDeadzone: number;
  triggerDeadzone: number;
}
/** What the pad reports now, before those settings, and the vibration the host last asked for (0-65535). */
export interface MoonlightControllerReading {
  connected: boolean;
  buttons: number;
  leftX: number;
  leftY: number;
  rightX: number;
  rightY: number;
  leftTrigger: number;
  rightTrigger: number;
  lowRumble: number;
  highRumble: number;
  leftTriggerRumble: number;
  rightTriggerRumble: number;
}
export function moonlightConfigureController(settings: MoonlightControllerSettings): void;
export function moonlightReadController(): MoonlightControllerReading;
export function moonlightSetTouchMode(request: MoonlightTouchModeRequest): boolean;
export function moonlightSetVirtualControllerMode(
  request: MoonlightVirtualControllerModeRequest): boolean;
export function moonlightSendVirtualController(
  request: MoonlightVirtualControllerRequest): boolean;

export const VERSION: SessionVersionInfo;

  export function listProtocols(): ProtocolInfo[];

  export function connect(config: SessionConfig, workspaceWithoutSurface?: boolean): number;
  /** The native Promise carries the reserved session identity before it settles. */
  export function connectSshAsync(config: SessionConfig, foreground?: boolean): Promise<number> & {
    sessionId: number;
    generation: number;
  };
  export function getPendingSshConnectId(): number;
  export function getPendingSshConnectIds(): number[];
  export function disconnect(sessionId: number, rendererHandle?: number,
    decoderHandle?: number, audioHandle?: number): number;
  export function beginDisconnect(sessionId: number, rendererHandle: number,
    decoderHandle: number, audioHandle: number): number;
  export function getSessionOwnerIdentity(sessionId: number): NativeSessionOwnerIdentity | null;
  export function beginDisconnectWithReceipt(sessionId: number, generation: number,
    ownerToken: number, rendererHandle: number, decoderHandle: number,
    audioHandle: number): NativeDisconnectReceipt;
  export function disconnectAll(rendererHandle?: number, decoderHandle?: number,
    audioHandle?: number): number;
  export function getDisconnectState(requestId: number): number;
  export function getPublishedSessionDisconnectRequest(sessionId: number): number;

  export function sendKey(sessionId: number, scancode: number, pressed: boolean): void;

  /** RDP toggle-key state: SCROLL 1, NUM 2, CAPS 4, KANA 8. */

  export function sendLockState(sessionId: number, flags: number): boolean;
  export function sendKeySequence(sessionId: number, keyCodes: number[]): boolean;
  export function sendKeyEvents(sessionId: number, keyCodes: number[], pressed: boolean[]): boolean;
  export function sendMouse(sessionId: number, x: number, y: number, button: number, pressed: boolean): void;
  export function sendMouseWheel(sessionId: number, x: number, y: number, delta: number): void;
  export function sendRustDeskTouchpadWheel(sessionId: number, x: number, y: number): boolean;
  /** Smooth wheel in WHEEL_DELTA units (120 = one notch; positive scrolls up). */
  export function sendMouseWheelUnits(sessionId: number, x: number, y: number, units: number): boolean;
  /** Horizontal scroll, positive scrolls right: WHEEL_DELTA units for RDP, RFB clicks for VNC. */
  export function sendMouseHorizontalWheel(sessionId: number, x: number, y: number, amount: number): boolean;
  /** Combined 2D smooth wheel with gesture phase (HarmonyOS Link). */
  export function sendMouseWheelEx(sessionId: number, x: number, y: number, dx: number, dy: number, phase: number): boolean;
  /** Direct touch forwarding (HarmonyOS Link). */
  export function sendTouch(sessionId: number, id: number, action: number, x: number, y: number, pressure: number): boolean;
  /** Each record is [pointerId, action, x, y, pressure], with up to 32 records. */
  export function sendTouchesBatch(sessionId: number, packedInt32: Int32Array): boolean;
  /** RustDesk MOUSE_TYPE_TRACKPAD scroll: units (Windows peer) or pixels (macOS peer). */
  export function sendRustDeskTrackpadScroll(sessionId: number, x: number, y: number): boolean;
  export function setRustDeskImageQuality(sessionId: number, quality: number): boolean;
  export function setRustDeskCustomFps(sessionId: number, fps: number): boolean;
  export function sendRustDeskCtrlAltDel(sessionId: number): boolean;
  export function getRustDeskWindowsSessions(sessionId: number): string;
  export function selectRustDeskWindowsSession(sessionId: number, sid: number): boolean;
  export function toggleRustDeskPrivacyMode(sessionId: number, on: boolean, impl?: number): boolean;
  export function toggleRustDeskVirtualDisplay(sessionId: number, display: number, on: boolean): boolean;
  export function setRustDeskStreamOptions(sessionId: number, codec: number, audioEnabled: boolean): boolean;
  /** 语音对讲: request (true) or hang up (false). */
  export function rustDeskVoiceCall(sessionId: number, connect: boolean): boolean;
  /** 0 idle, 1 requesting, 2 active, 3 rejected, 4 ended by peer, 5 failed. */
  export function getRustDeskVoiceCallState(sessionId: number): number;
  /** Peer-initiated voice call: its request timestamp (ms), 0 when none. Unanswered: refused after 30 s (5 s unseen). */
  export function getRustDeskIncomingVoiceCall(sessionId: number): number;
  export function answerRustDeskVoiceCall(sessionId: number, accept: boolean, reqTimestamp: number): boolean;
  /** Misc.chat_message to the peer (non-blank, at most 4096 UTF-8 bytes). */
  export function sendRustDeskChatMessage(sessionId: number, text: string): boolean;
  /** Oldest chat text from the peer; '' when none. */
  export function takeRustDeskChatMessage(sessionId: number): string;
  /** Needs the peer's explicitly granted restart permission. */
  export function restartRustDeskRemote(sessionId: number): boolean;
  /** Needs the peer's explicitly granted block-input permission. */
  export function toggleRustDeskBlockInput(sessionId: number, on: boolean): boolean;
  /** Microphone uplink (RDP audin, RustDesk voice call): mute stops the platform capture for that session. */
  export interface SessionMicState { open: boolean; capturing: boolean; muted: boolean; failed: boolean; }
  export function setSessionMicMuted(sessionId: number, muted: boolean, onlyConfigured?: boolean): boolean;
  export function getSessionMicState(sessionId: number): SessionMicState;
  export function forgetSessionMic(sessionId: number): void;
  export function sendText(sessionId: number, text: string): void;
  export function sendTextAccepted(sessionId: number, text: string): boolean;
  export function enqueueSshTerminalInput(sessionId: number, text: string,
    expectedGeneration?: number, control?: boolean, ordered?: boolean,
    orderedEnd?: boolean): SshTerminalInputEnqueueResult;
  export function sendFile(sessionId: number, remotePath: string, data: ArrayBuffer): number;
  export function writeRemoteFileChunk(sessionId: number, remotePath: string, data: ArrayBuffer, offset: number, truncate: boolean): number;
  export function writeRemoteFileChunkAsync(sessionId: number, remotePath: string, data: ArrayBuffer,
    offset: number, truncate: boolean, expectedGeneration?: number): Promise<SftpWriteAsyncResult>;
  export function setSshFileChannelPreference(sessionId: number, preference: number): boolean;
  export function getSshFileChannelAsync(sessionId: number,
    expectedGeneration?: number): Promise<SshFileChannelAsyncResult>;
  export function statRemotePathAsync(sessionId: number, remotePath: string,
    expectedGeneration?: number): Promise<SftpStatAsyncResult>;
  export function setRemotePermissionsAsync(sessionId: number, remotePath: string, mode: number,
    expectedGeneration: number): Promise<SftpMutationAsyncResult>;
  export function readRemoteSymlinkAsync(sessionId: number, remotePath: string,
    expectedGeneration: number): Promise<SftpSymlinkAsyncResult>;
  export function openSftpTransferStreamAsync(sessionId: number, remotePath: string, upload: boolean,
    size: number, offset: number, expectedGeneration?: number, verifiedTransportGeneration?: number,
    verifiedPartialMtime?: number): Promise<RemoteStreamOpenAsyncResult>;
  export function openRemoteStreamAsync(sessionId: number, remotePath: string, upload: boolean,
    size: number, expectedGeneration?: number): Promise<RemoteStreamOpenAsyncResult>;
  export function writeRemoteStreamAsync(sessionId: number, streamId: number, data: ArrayBuffer,
    expectedGeneration?: number): Promise<SftpWriteAsyncResult>;
  export function readRemoteStreamAsync(sessionId: number, streamId: number, maxLen: number,
    expectedGeneration?: number): Promise<SftpReadAsyncResult>;
  export function closeRemoteStreamAsync(sessionId: number, streamId: number, commit: boolean,
    expectedGeneration?: number): Promise<SftpMutationAsyncResult>;
  export function listRemoteDir(sessionId: number, remotePath: string): SftpFileEntry[];
  export function listRemoteDirAsync(sessionId: number, remotePath: string,
    expectedGeneration?: number): Promise<SftpListAsyncResult>;
  export function readRemoteFile(sessionId: number, remotePath: string): ArrayBuffer;
  export function readRemoteFileChunk(sessionId: number, remotePath: string, offset: number, maxLen: number): ArrayBuffer;
  export function readRemoteFileChunkAsync(sessionId: number, remotePath: string, offset: number,
    maxLen: number, expectedGeneration?: number): Promise<SftpReadAsyncResult>;
  export function removeRemoteFile(sessionId: number, remotePath: string): number;
  export function removeRemoteFileAsync(sessionId: number, remotePath: string,
    expectedGeneration?: number): Promise<SftpMutationAsyncResult>;
  export function removeRemoteDir(sessionId: number, remotePath: string): number;
  export function removeRemoteDirAsync(sessionId: number, remotePath: string,
    expectedGeneration?: number): Promise<SftpMutationAsyncResult>;
  export function makeRemoteDir(sessionId: number, remotePath: string): number;
  export function makeRemoteDirAsync(sessionId: number, remotePath: string,
    expectedGeneration?: number): Promise<SftpMutationAsyncResult>;
  export function renameRemotePath(sessionId: number, oldPath: string, newPath: string): number;
  export function renameRemotePathAsync(sessionId: number, oldPath: string,
    newPath: string, atomic?: boolean, expectedGeneration?: number): Promise<SftpMutationAsyncResult>;
  export function sendClipboard(sessionId: number, data: ArrayBuffer): boolean;
  export function setSessionClipboardFiles(sessionId: number, paths: string[]): boolean;
  export function getSessionClipboardText(sessionId: number): string;
  export function isSessionClipboardReady(sessionId: number): boolean;
  export function setSessionClipboardEnabled(sessionId: number, enabled: boolean): boolean;
  /** Returns a fresh positive safe-integer token, or 0. Automatic claims never replace a live owner. */
  export function claimSessionClipboardAuthority(sessionId: number, nativeGeneration: number,
    replaceExisting?: boolean): number;
  export function ownsSessionClipboardAuthority(sessionId: number, nativeGeneration: number, token: number): boolean;
  export function revokeSessionClipboardAuthority(sessionId: number, nativeGeneration: number, token: number): boolean;
  /** Final synchronous write only; Promise/async callbacks are not supported. */
  export function withSessionClipboardAuthority(sessionId: number, nativeGeneration: number,
    token: number, commit: () => boolean): boolean;

  export function getConnectionState(sessionId: number): number;
  export function getSshAuthPrompt(sessionId: number, sessionGeneration: number): SshAuthPromptRequest | null;
  export function respondSshAuthPrompt(response: SshAuthPromptResponse): boolean;
  export function cancelSshAuthPrompt(sessionId: number, sessionGeneration: number,
    requestId: number): boolean;
  export function getSshSessionSnapshot(sessionId: number,
    sessionGeneration: number): SshSessionSnapshot;
  export function setSshLifecycleListener(listener: ((updates: SshLifecycleNotice[]) => void) | null): boolean;
  export function getSshSessionEvents(sessionId: number, channelId: string,
    sessionGeneration: number, afterSequence?: number): SshSessionEventsResult;
  export function configureSshForwarding(sessionId: number, sessionGeneration: number,
    config: SshForwardingConfig): number;
  export function removeSshForwarding(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function startSshForwarding(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function markSshForwardingListening(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function failSshForwarding(sessionId: number, sessionGeneration: number,
    id: string, error: number): number;
  export function stopSshForwarding(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function completeSshForwardingStop(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function acquireSshForwardingConnection(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function releaseSshForwardingConnection(sessionId: number, sessionGeneration: number,
    id: string): number;
  export function getSshForwardingSnapshots(sessionId: number,
    sessionGeneration: number): SshForwardingSnapshotsResult;
  export function getRemoteCursorSnapshot(sessionId: number, includePixels?: boolean): RemoteCursorSnapshot;
  export function getRemoteCursorSnapshotPixelsAsync(sessionId: number): Promise<RemoteCursorSnapshot>;
  export function getConnectionLastMessage(sessionId: number): string;
  export function submitRustDesk2FA(sessionId: number, code: string): boolean;
  export function getRustDeskLastError(): string;
  export function probeRdpCertificate(host: string, port: number, serverName: string,
    identity?: RdpProbeIdentity): RdpCertificateInfo;
  export function probeRdpCertificateAsync(host: string, port: number, serverName: string,
    identity?: RdpProbeIdentity, groupId?: number): Promise<RdpCertificateInfo>;
  export function beginRdpCertificateProbeGroup(): number;
  export function cancelRdpCertificateProbeGroup(groupId: number): boolean;
  export function probeRdpCertificateRouteAsync(
    request: RdpPreflightRequest): Promise<RdpPreflightResult>;
  export function cancelAllRdpPreflightProbes(): number;
  export function getPendingRdpPreflightProbeCount(): number;
  export function beginRdpPreflightScopeTransition(): number;
  export function endRdpPreflightScopeTransition(): boolean;
  export function probeRustDeskPresenceAsync(host: string, port: number, serverKey: string,
    peerId: string, token: string, direct: boolean, keyMode: number,
    timeoutMs?: number): RustDeskPresenceProbePromise;
  export function cancelRustDeskPresenceProbe(requestId: number): boolean;
  // RustDesk shared connection layer (tunnel/terminal): what this build offers and what the library can serve.
  // Opens no connection. See RustDeskChannelCapabilities.
  export function getRustDeskChannelCapabilities(): RustDeskChannelCapabilities;
  // RustDesk native terminal (N-2). Opens the session and returns its id (> 0), or a negative channel code
  // (-2 channel_unavailable in a build that does not offer the terminal). Everything else arrives through `onEvent`.
  export function rustDeskTerminalOpen(config: RustDeskTerminalOpenConfig,
    onEvent: (event: RustDeskTerminalEvent) => void): number;
  export function rustDeskTerminalSubmitAuth(sessionId: number, challengeId: number, kind: number,
    value: string): boolean;
  /** 0, or a negative channel code. The text is sent as UTF-8, never compressed. */
  export function rustDeskTerminalWrite(sessionId: number, text: string): number;
  export function rustDeskTerminalResize(sessionId: number, rows: number, cols: number): number;
  /** Asynchronous: the session's `ended` (or `failed`) event is the confirmation. */
  export function rustDeskTerminalClose(sessionId: number): boolean;
  export function rustDeskTerminalExists(sessionId: number): boolean;
  export function rustDeskTerminalCloseAll(): number;
  export function probeVncCertificateAsync(host: string, port: number,
    serverName: string, timeoutMs?: number): VncCertificateProbePromise;
  export function cancelVncCertificateProbe(requestId: number): boolean;
  export function probeVncGatewayDeepAsync(host: string, port: number, transport: string,
    repeaterMode: string, target: string, tls: boolean, expectedFingerprint: string,
    timeoutMs: number, ownerType: string, ownerId: string, userId: string,
    storeIdentityFingerprint: string, endpointBindingFingerprint: string,
    accountGeneration: number, enabled: boolean): VncGatewayDeepHealthPromise;
  export function cancelVncGatewayDeep(requestId: number): boolean;
  /** Whether this build lets the user turn reliable RDP-UDP on (Debug, or a release configured for it). */
  export function rdpUdpBuildAllowed(): boolean;
  /** Whether this build honours the per-host RDP graphics mode (Debug, or a release configured for it). */
  export function rdpGraphicsModeBuildAllowed(): boolean;
  export function getRdpLastRejectedCertificate(sessionId: number): RdpCertificateInfo | null;
  export function getRdpRenderStats(sessionId: number): RdpRenderStats;
  export function acknowledgeRdpInputGeometry(sessionId: number, epoch: number,
    width: number, height: number): boolean;
  export function synchronizeRdpRendererGeometry(sessionId: number): boolean;
  export function getRdpRemoteMonitorRects(sessionId: number): RdpRemoteMonitorRect[];
  export function requestRdpDisplayLayout(sessionId: number,
    request: RdpDisplayLayoutRequest): RdpDisplayLayoutResult;
  export function cancelRdpDisplayLayout(sessionId: number): boolean;
  /** Mac 高性能: the view's drawing area in device pixels; the Mac's virtual display follows it. */
  export function requestVncViewSize(sessionId: number, widthPx: number, heightPx: number,
    retina: boolean): VncViewSizeResult;
  export function getSessionDiagnostics(sessionId: number): RustDeskDiagnosticsSnapshot;
  export function getRustDeskDiagnostics(sessionId: number): RustDeskDiagnosticsSnapshot;
  export function replayPendingRustDeskFrame(sessionId: number): boolean;
  export function getRustDeskDisplayCapabilities(sessionId: number): RustDeskDisplayCapabilities;
  export function getVncDisplayCapabilities(sessionId: number): VncDisplayCapabilities;
  export function switchVncDisplay(sessionId: number, monitor: number): boolean;
  export function attachRustDeskMultiCanvasPreview(sessionId: number, display: number,
    surfaceId: string, surfaceWidth: number, surfaceHeight: number, sourceWidth: number,
    sourceHeight: number, codec: number, visualFlipX?: boolean,
    visualFlipY?: boolean, keepOtherPreviews?: boolean): RustDeskMultiCanvasPreviewSnapshot;
  export function setRustDeskMultiCanvasPreviewTransform(sessionId: number, display: number,
    visualFlipX: boolean, visualFlipY: boolean): boolean;
  export function detachRustDeskMultiCanvasPreview(sessionId: number, display: number): boolean;
  export function getRustDeskMultiCanvasPreview(sessionId: number,
    display: number): RustDeskMultiCanvasPreviewSnapshot;
  export function beginRustDeskDisplaySwitch(sessionId: number,
    display: number): RustDeskDisplaySwitchRequest;
  export function switchRustDeskDisplay(sessionId: number, display: number): boolean;
  export function changeRustDeskDisplayResolution(sessionId: number, display: number,
    width: number, height: number): boolean;
  export function sendRustDeskTouchScale(sessionId: number, scale: number): boolean;
  export function rustDeskPhoneControl(sessionId: number, generation: number, ownerToken: number, operation: number, x: number, y: number, streamEpoch: number): number;
  export function sendRustDeskTouchPan(sessionId: number, phase: number, x: number, y: number): boolean;
  export function getLocalResourceStats(includePro?: boolean): LocalResourceStats;
  export function getSessionTransferStatus(sessionId: number): SessionTransferStatus;
  export function getSessionClipboardSnapshot(sessionId: number): SessionClipboardSnapshot;
  export function sendSessionFileFromFd(sessionId: number, generation: number, remotePath: string, fd: number, conflictPolicy: number): number;
  export function getSessionFileTransfer(sessionId: number, generation: number, transferId: number): SessionTransferStatus;
  export function cancelSessionFileTransfer(sessionId: number, generation: number, transferId: number): boolean;
  export function releaseSessionFileTransfer(sessionId: number, generation: number, transferId: number): boolean;
  export function publishSessionClipboard(sessionId: number, generation: number, data: ArrayBuffer): ClipboardPublicationResult;
  export function getSessionClipboardPublicationState(sessionId: number, generation: number, publicationId: number): number;
  export function setRdpBackgroundVideoPrewarm(sessionId: number, enabled: boolean, intervalMs: number): boolean;
  export function presentRdpCachedFrame(sessionId: number): boolean;

  export function readData(sessionId: number): string;
  export function getSshTerminalDiagnostics(sessionId: number): SshTerminalDiagnosticsSnapshot;
  export interface SshCommandResult {
    errorCode: number;
    exitCode: number;
    signaled: boolean;
    signal: string;
    stdout: ArrayBuffer;
    stderr: ArrayBuffer;
  }
  export function execSshCommand(sessionId: number, command: string,
    timeoutMs?: number): SshCommandResult;
  export function execSshCommandAsync(sessionId: number, command: string,
    timeoutMs?: number): Promise<SshCommandResult>;
  export function execSshSubsystem(sessionId: number, subsystem: string,
    timeoutMs?: number): SshCommandResult;
  export function execSshSubsystemAsync(sessionId: number, subsystem: string,
    timeoutMs?: number): Promise<SshCommandResult>;
  export function sendSshSignal(sessionId: number, signal: string): number;
  export function sendSshEof(sessionId: number): number;
  export function resizePty(sessionId: number, cols: number, rows: number): void;
  export function measureSshLatency(sessionId: number): number;
  export function measureSshLatencyAsync(sessionId: number): Promise<number>;
  /** BGW-13: active TCP liveness (1 alive, 0 unknown, -1 half-open, -2 dead, -3 unsupported); budget 200-2000 ms. */
  export function probeSessionLivenessAsync(sessionId: number, budgetMs: number, retireHalfOpen: boolean): Promise<number>;
  export function setOnDataCallback(sessionId: number, cb: ((data: ArrayBuffer) => void) | null): void;
  /** Stop or resume reading the shell while the page catches up; the server is slowed down, nothing is dropped. */
  export function setSshOutputPaused(sessionId: number, paused: boolean): void;
  export function detachSshSession(sessionId: number): boolean;
  export function isolateDetachedSshSession(sessionId: number, generation: number, ownerToken: number): boolean;
  export function resumeSshSession(sessionId: number): boolean;
  export function setHelperSocketPath(socketPath: string, binPath: string): void;

  // SSH 密钥工具 (函数声明)
  export function generateSshKeyPair(keyType: string, bits: number, comment: string, passphrase: string): GeneratedSshKeyPair;
  export function inspectSshPrivateKey(privateKeyPem: string, passphrase: string): SshPrivateKeyInfo;
  export function changeSshPrivateKeyPassphrase(privateKeyPem: string, oldPassphrase: string, newPassphrase: string): string;
  export function generateSshKeyPairAsync(keyType: string, bits: number, comment: string, passphrase: string): Promise<GeneratedSshKeyPair>;
  export function inspectSshPrivateKeyAsync(privateKeyPem: string, passphrase: string): Promise<SshPrivateKeyInfo>;
  export function changeSshPrivateKeyPassphraseAsync(privateKeyPem: string, oldPassphrase: string, newPassphrase: string): Promise<string>;
  export function validatePublicKeyForAuthorizedKeys(publicKeyOpenSsh: string): boolean;
  export function probeSshHostKeyOperationAsync(config: SessionConfig, operationId: number,
    timeoutMs: number): Promise<SshHostKeyInfo> & { operationId: number };
  export function testSshKeyAuthOperationAsync(config: SessionConfig, operationId: number,
    timeoutMs: number): Promise<SshAuthTestResult> & { operationId: number };
  export function installSshPublicKeyOperationAsync(config: SessionConfig, publicKey: string,
    operationId: number, timeoutMs: number): Promise<SshPublicKeyInstallResult> & { operationId: number };
  /** Wake-on-LAN sent by a saved SSH host inside the target LAN (authenticated, trusted host key only). */
  export function sendWakeOnLanRelayOperationAsync(config: SessionConfig, mac: string, commandTemplate: string,
    operationId: number, timeoutMs: number): Promise<SshWakeRelayResult> & { operationId: number };
  export function cancelSshOperation(operationId: number): boolean;

  // ownerSessionId: > 0 the page's live session; < 0 a session not live yet (pending renderer).
  export function initRenderer(xcId: string, width: number, height: number, ownerSessionId?: number): number;
  export function destroyRenderer(handle: number): void;
  export function renderFrame(handle: number, textureId: number): void;
  export function renderRawBGRA(handle: number, data: ArrayBuffer, width: number, height: number, stride: number): void;
  export function resizeRenderer(handle: number, width: number, height: number): void;
  /** Reads a picture of a session no page shows; 0 when a page shows it or it is gone. Destroy it like any renderer. */
  export function createSessionPictureRenderer(sessionId: number): number;
  /** 截屏 (Pro): the next presented remote frame at its own size (≤4096 long edge), RGBA top row first. */
  export interface RendererFrameCapture {
    width: number;
    height: number;
    pixels: ArrayBuffer;
  }
  export function captureRendererFrame(handle: number, timeoutMs?: number, maxEdge?: number): Promise<RendererFrameCapture>;
  export function setRendererCanvasTransform(handle: number, scale: number, panX: number, panY: number,
    rotationQuarterTurns?: number, flipX?: boolean, flipY?: boolean): number;
  /** Picture transitions drawn over the presented frame; display only, input geometry is unchanged. */
  export function holdRendererFrameReveal(handle: number): boolean;
  export function startRendererFrameReveal(handle: number, originX: number, originY: number, depth: boolean): boolean;
  export function armRendererResolutionReveal(handle: number, originX: number, originY: number): boolean;
  export function cancelRendererFrameMotion(handle: number): boolean;
  export function testRender(handle: number): void;
  export function registerNativeXComponent(): boolean;
  export function setXComponentSurfaceId(surfaceId: string, width: number, height: number): boolean;
  export function markXComponentSurfaceDestroyed(): void;
  export function markRendererSurfaceDestroyed(handle: number): void;
  // The process XComponent surface belongs to one picture page at a time (process-wide, every window).
  export function claimProcessSurface(pageToken: number): boolean;
  export function releaseProcessSurface(pageToken: number): void;
  export function requestFrameRefresh(sessionId?: number): void;
  export function setWorkspaceVncScreenActive(active: boolean): void;
  export function setWorkspaceVncFrameDemand(sessionId: number, generation: number, ownerToken: number,
    enabled: boolean): boolean;
  export function getRendererViewport(handle: number): RendererViewport | null;
  export function bindRendererToSession(rendererHandle: number, sessionId: number): boolean;
  // Live RDP, RustDesk and VNC sessions in this process (every window).
  export function getLivePictureSessionCount(): number;

  export function initDecoder(width: number, height: number, codecType: number,
    rendererHandle?: number, desktopSurfaceCompatibility?: boolean, ownerSessionId?: number,
    rustDeskBootstrap?: boolean): number;
  export function destroyDecoder(handle: number): void;
  export function decodeFrame(handle: number, data: ArrayBuffer, size: number, timestamp: number): number;
  export function getTextureId(handle: number): number;
  export function testDecoderH264(handle: number): number;
  export function bindVideoPipeline(decoderHandle: number, rendererHandle: number): boolean;
  export function detachVideoPipeline(decoderHandle: number): boolean;
  export function requestDecoderRecovery(decoderHandle: number): boolean;
  export function rebindActiveVideoPipeline(sessionId?: number): boolean;
  export interface HardwareVideoDecoderCapability {
    available: boolean;
    name: string;
    minWidth: number;
    maxWidth: number;
    minHeight: number;
    maxHeight: number;
    minFps: number;
    maxFps: number;
    widthAlignment: number;
    heightAlignment: number;
    lowLatency: boolean;
  }
  export interface HardwareVideoDecoderCapabilities {
    h264: HardwareVideoDecoderCapability;
    hevc: HardwareVideoDecoderCapability;
    av1: HardwareVideoDecoderCapability;
  }
  export function getHardwareVideoDecoderCapabilities(): HardwareVideoDecoderCapabilities;
  /**
   * Decode a known four-colour H.264 (0) / H.265 (1) picture through this
   * device's hardware decoder → NativeImage → GPU path in the background and
   * keep how it lands on screen; once per codec and mode per process.
   */
  export function ensureVideoOrientationSelfTest(codec: number, desktop: boolean): void;
  export interface LocalHostNameResolution {
    addresses: string[];
    /** 'mdns' | 'llmnr' | 'netbios' | '' */
    method: string;
  }
  /** Resolve a computer name or "<name>.local" on the local network (mDNS, LLMNR, NetBIOS). */
  export function resolveLocalHostName(name: string, timeoutMs: number): Promise<LocalHostNameResolution>;

  export function initAudioPlayer(sampleRate?: number, channels?: number, sessionId?: number): number;
  export function destroyAudioPlayer(handle: number): void;
  export function setAudioMute(handle: number, mute: boolean): void;
  export function setActiveAudioMute(mute: boolean, sessionId?: number): void;
  export function setActiveAudioVolume(volume: number, sessionId?: number): boolean;
  export function getActiveAudioVolume(sessionId?: number): number;
  export function isAudioPlaybackActive(sessionId?: number): boolean;
  // Only the focused window's picture session plays sound while several are live; 0 lets every session play.
  export function setAudioFocusSession(sessionId: number): void;
  export function clearAudioFocusSession(sessionId: number): void;
  export function setSessionAudioFocusRequired(sessionId: number, generation: number,
    ownerToken: number, required: boolean): number;
  export function isVideoPlaybackActive(sessionId?: number): boolean;



  export function terminalCoreCreate(cols: number, rows: number): number;
  export function terminalCoreDestroy(handle: number): void;
  export function terminalCoreWrite(handle: number, data: string): void;
  export function terminalCoreWriteBytes(handle: number, data: ArrayBuffer): void;
  export function terminalCoreResize(handle: number, cols: number, rows: number): void;
  export function terminalCoreScrollView(handle: number, deltaLines: number): void;
  export function terminalCoreScrollToBottom(handle: number): void;
  export function terminalCoreSnapshot(handle: number): TerminalCoreSnapshot;
  export function terminalCoreDirtySnapshot(handle: number): TerminalCoreSnapshot;

interface SessionVersionInfo {
  moduleName: string;
  version: string;
  apiVersion: number;
  buildType: string;
  appVersion: string;
  gitShortSha: string;
  buildTimeUtc: string;
  rustDeskFfiAbiVersion: number;
  rustDeskProtocolFixture: string;
}

interface ProtocolInfo {
  name: string;
  displayName: string;
  port: number;
  version: string;
}

export interface RendererViewport {
  transformVersion: number;
  /** EGL swap succeeded for this exact geometry/version; zero while pending. */
  presentedTransformVersion: number;
  /** Texture dimensions and viewport scale for the last successful draw at this geometry. */
  outputWidth?: number;
  outputHeight?: number;
  outputScalePercent?: number;
  /** Software-decoded frame size before local scaling. */
  decodedWidth?: number;
  decodedHeight?: number;
  sourceWidth: number;
  sourceHeight: number;
  surfaceWidth: number;
  surfaceHeight: number;
  viewportX: number;
  viewportY: number;
  viewportW: number;
  viewportH: number;
}


export interface RdpCertificateInfo {
  ok: boolean;
  host: string;
  port: number;
  serverName: string;
  commonName: string;
  subject: string;
  issuer: string;
  fingerprintSha256: string;
  notBeforeMs: number;
  notAfterMs: number;
  flags: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
  errorCode: number;
  errorMessage: string;
  preflightStatus: RdpPreflightStatus;
  riskFlags: string[];
  /** TLS version the probe negotiated, e.g. "TLSv1"; empty without a handshake. */
  tlsProtocol?: string;
  /** Numeric address the probe reached (runtime only). */
  connectedAddress?: string;
  /** Why the default TLS handshake failed: OpenSSL reason code (0 none), alert received (-1 none), SSL error kind. */
  tlsFailureReason?: number;
  tlsFailureAlert?: number;
  tlsFailureSslError?: number;
  /** RdpTlsProbePolicy flags: 1 peer ended the handshake, 2 timeout, 4 legacy retried, 8 legacy ok,
   *  16 only ciphers this client cannot offer, 32 no secure renegotiation. */
  tlsEvidenceFlags?: number;
  tlsLegacyFailureReason?: number;
  tlsLegacyFailureAlert?: number;
}

/**
 * The identity the real connection will use, so the probe sends the same
 * mstshash cookie (the normalized user name; never a password).
 */
export interface RdpProbeIdentity {
  username: string;
  domain: string;
  identityMode: number;
}

export type RdpPreflightStatus = 'completed' | 'inconclusive' | 'unavailable' | 'transportFailed';

export type RdpEndpointMode = 'direct_rdp' | 'transparent_tcp_rdp' |
  'microsoft_rd_gateway' | 'vendor_https_bastion' | 'azure_bastion' | 'unknown_gateway';
export type RdpGatewayTransport = 'auto' | 'http' | 'rpc' | 'websocket' | 'no-websockets';

export interface RdpPreflightRoute {
  endpointMode?: RdpEndpointMode;
  targetHost: string;
  targetPort?: number;
  targetServerName?: string;
  gatewayHost?: string;
  gatewayPort?: number;
  gatewayServerName?: string;
  gatewayTransport?: RdpGatewayTransport;
}

export interface RdpPreflightRequest {
  route: RdpPreflightRoute;
  username?: string;
  password?: string;
  domain?: string;
  /** RDP-20: probe the RD Gateway with its own account (default: the account above). */
  gatewaySeparateCredentials?: boolean;
  gatewayUsername?: string;
  gatewayPassword?: string;
  gatewayDomain?: string;
  targetRestrictedAdmin?: boolean;
  /** Existing per-host and route permission for the Gateway TLS profile. */
  allowLegacyTls?: boolean;
  expectedTargetFingerprintSha256?: string;
  expectedGatewayFingerprintSha256?: string;
  targetAllowUntrustedRoot?: boolean;
  targetAllowHostMismatch?: boolean;
  targetAllowTimeAnomaly?: boolean;
  gatewayAllowUntrustedRoot?: boolean;
  gatewayAllowHostMismatch?: boolean;
  gatewayAllowTimeAnomaly?: boolean;
  generation?: number;
  requestId?: string;
}

export interface RdpCertificateRecord {
  present: boolean;
  rootTrusted: boolean;
  hostMismatch: boolean;
  flags: number;
  host: string;
  port: number;
  stage: 'gateway' | 'target' | string;
  serverName: string;
  commonName: string;
  subject: string;
  issuer: string;
  fingerprintSha256: string;
  notBeforeMs: number;
  notAfterMs: number;
  riskFlags: string[];
}

export interface RdpPreflightResult {
  ok: boolean;
  preflightStatus: RdpPreflightStatus;
  riskFlags: string[];
  gatewayRiskFlags: string[];
  targetRiskFlags: string[];
  endpointMode: RdpEndpointMode | string;
  routeIdentity: string;
  generation: number;
  requestId: string;
  stage: 'endpoint' | 'gateway' | 'tunnel' | 'negotiation' | 'target' | string;
  errorCode: string;
  errorMessage: string;
  /** Requested Gateway policy; does not prove the wire transport. */
  gatewayTransportRequested: string;
  /** Final transport branch, or 'unknown' when no observation exists. */
  gatewayTransportNegotiated: string;
  /** @deprecated Compatibility alias for gatewayTransportRequested. */
  gatewayTransportSelected: string;
  requiresGatewayAuth: boolean;
  requiresUserDecision: boolean;
  /** Runtime-only numeric transport override from direct RDP DNS fallback. */
  transportHost?: string;
  gatewayCertificate: RdpCertificateRecord;
  targetCertificate: RdpCertificateRecord;
}

export interface RustDeskPresenceResult {
  state: number;
  latencyMs: number;
  errorCode: number;
}

export interface RustDeskPresenceProbePromise extends Promise<RustDeskPresenceResult> {
  requestId: number;
}

/**
 * Result of getRustDeskChannelCapabilities. The masks use bit 0 = port-forward tunnel, bit 1 = terminal.
 * offeredMask is what this build allows (0 in a release build), implementedMask what the native library can
 * serve, effectiveMask their intersection: the only value a screen may act on. Until the tunnel and terminal
 * consumers exist in the library (RustDesk SSH/terminal work packages T and N) effectiveMask is 0 in every build.
 */
export interface RustDeskChannelCapabilities {
  abiVersion: number;
  offeredMask: number;
  implementedMask: number;
  effectiveMask: number;
  maxPerDevice: number;
  maxTotal: number;
}

/** The parameters of rustDeskTerminalOpen. Secrets are used for the one open and cleared natively afterwards. */
export interface RustDeskTerminalOpenConfig {
  serverHost: string;
  serverPort: number;
  relayHost?: string;
  relayPort?: number;
  serverKey?: string;
  token?: string;
  peerId?: string;
  password?: string;
  direct?: boolean;
  sharedAccessKey?: boolean;
  requestApproval?: boolean;
  allowInteractive?: boolean;
  rows: number;
  cols: number;
  /** 0 first use, 1 expected (pinKey set), 2 the record could not be read. */
  pinState: number;
  /** The recorded identity key, 64 hex digits, when pinState is 1. */
  pinKey?: string;
  osUser?: string;
  osPassword?: string;
}

/**
 * One event of a native terminal session. `type`: progress (stage), auth (challengeId, kind, attemptsRemaining,
 * expiresInMs), security (encrypted, verified, identityPk), opened, failed (code, name, detail, retryAfterSeconds),
 * output (data), notice (text), ended (endKind 1 shell exited / 2 closed / 3 failed, value, overflow).
 * Exactly one of failed or ended is the last event.
 */
export interface RustDeskTerminalEvent {
  type: string;
  stage?: number;
  challengeId?: number;
  kind?: number;
  attemptsRemaining?: number;
  expiresInMs?: number;
  encrypted?: boolean;
  verified?: boolean;
  identityPk?: string;
  code?: number;
  name?: string;
  detail?: string;
  retryAfterSeconds?: number;
  data?: ArrayBuffer;
  text?: string;
  endKind?: number;
  value?: number;
  overflow?: boolean;
}

export interface VncCertificateInfo {
  ok: boolean;
  host: string;
  port: number;
  serverName: string;
  fingerprintSha256: string;
  commonName: string;
  subject: string;
  issuer: string;
  notBeforeMs: number;
  notAfterMs: number;
  rootTrusted: boolean;
  hostMismatch: boolean;
  tlsVersion: string;
  cipherCategory: string;
  errorCode: number;
  errorMessageCategory: string;
  errorMessage: string;
}

export interface VncCertificateProbePromise extends Promise<VncCertificateInfo> {
  requestId: number;
}

export interface RdpUdpStats {
  buildSupported: boolean;
  experimentalAllowed: boolean;
  policyRequested: boolean;
  routeEligible: boolean;
  serverOffered: boolean;
  failedAfterReady: boolean;
  tunnelState: number;
  fallbackReason: number;
  udpVersion: number;
  channelMigrations: number;
  wireBytesSent: number;
  wireBytesReceived: number;
  channelBytesSent: number;
  channelBytesReceived: number;
  /** Classes that moved to the tunnel: 1 graphics, 2 audio, 4 other, 8 bridged static channel. */
  channelMask: number;
  /** Milliseconds since the last valid UDP datagram; 0 unless the tunnel is ready. */
  silenceMs: number;
}

export interface RdpRenderStats {
  udp?: RdpUdpStats;
  paintCount: number;
  renderedPaintCount: number;
  firstPaintMs: number;
  lastPaintMs: number;
  lastRemoteUpdateAgeMs: number;
  eventLoopAgeMs: number;
  eventLoopBlockMaxUs: number;
  lastInputPostAgeMs: number;
  eventLoopTicks: number;
  networkCheckCount: number;
  networkCheckFailures: number;
  inputPostFailures: number;
  lastRenderResult: number;
  skippedPaintCount: number;
  slowRenderCount: number;
  minRenderIntervalUs: number;
  lastRenderCostUs: number;
  lastRenderBytes: number;
  pumpSubmitted: number;
  pumpRendered: number;
  pumpReplaced: number;
  pumpRejected: number;
  invalidEvents: number;
  invalidPixels: number;
  copiedBytes: number;
  presentationRejected: number;
  surfaceDetachedRejections: number;
  generationRejections: number;
  presentationWindowSamples: number;
  callbackP50Us: number;
  callbackP95Us: number;
  callbackMaxUs: number;
  copyP50Us: number;
  copyP95Us: number;
  copyMaxUs: number;
  queueP50Us: number;
  queueP95Us: number;
  queueMaxUs: number;
  uploadP50Us: number;
  uploadP95Us: number;
  uploadMaxUs: number;
  drawP50Us: number;
  drawP95Us: number;
  drawMaxUs: number;
  swapP50Us: number;
  swapP95Us: number;
  swapMaxUs: number;
  workerP50Us: number;
  workerP95Us: number;
  workerMaxUs: number;
  glUploadGateDecision: number;
  glUploadEvaluatedSamples: number;
  glUploadSwapP95Us: number;
  glUploadSharePermille: number;
  desktopWidth: number;
  desktopHeight: number;
  graphicsEpoch: number;
  desktopResizeCount: number;
  desktopResizeFailures: number;
  desktopResizeInProgress: boolean;
  gfxChannelConnected: boolean;
  displayControlReady: boolean;
  touchInputReady?: boolean;
  displayControlDisabled: boolean;
  displayRequestedWidth: number;
  displayRequestedHeight: number;
  displayEffectiveWidth: number;
  displayEffectiveHeight: number;
  displayScaleFactor: number;
  displayRequestCount: number;
  displayChannelRequestCount: number;
  displayFailureCount: number;
  displayLayoutPending: boolean;
  displayLayoutInFlight: boolean;
  displayLastResult: string;
  inputGeometryReady: boolean;
  inputGeometryAcknowledgedEpoch: number;
  inputGeometryFenceDrops: number;
  inputQueueDepth: number;
  inputQueueMax: number;
  inputTextUnits: number;
  inputDroppedMouseMoves: number;
  inputNonDisposableOverflow: number;
  graphicsMode: string;
  /** Absent on native builds that predate graphics evidence. */
  gfxEvidence?: RdpGfxEvidenceStats;
  /** Client H.264 capability checks. The actual wire codec is reported in gfxEvidence. */
  h264Avc420Enabled?: boolean;
  h264Avc444Enabled?: boolean;
  h264DirectTextureEnabled?: boolean;
  h264PerformanceEvidenceAvailable?: boolean;
  h264PerformanceGainPermille?: number;
  h264RequiredPerformanceGainPermille?: number;
  h264Avc420Reason?: string;
  h264Avc444Reason?: string;
  h264DirectTextureReason?: string;
}

/**
 * Observed RDP graphics negotiation. `requested*`/`h264Advertised` describe
 * what the client offered; `capsConfirmed*` and `wireCodec` are what the
 * server actually confirmed and sent. `wireCodec` is 'none' until the first
 * RDPGFX surface command arrives.
 */
export interface RdpGfxEvidenceStats {
  requestedApplied: boolean;
  /** The graphics mode choice this build honoured: 'auto', 'classic' or 'compat'. */
  userGraphicsMode: string;
  compiledGfx: boolean;
  compiledH264: boolean;
  h264PathSafe: boolean;
  supportGraphicsPipeline: boolean;
  remoteFxCodec: boolean;
  h264Advertised: boolean;
  fallbackConsumed: boolean;
  fallbackReason: string;
  capsAdvertisedCount: number;
  capsAdvertisedMaxVersion: string;
  capsAdvertisedAvc: boolean;
  capsConfirmed: boolean;
  capsConfirmedVersion: string;
  capsConfirmedFlags: number;
  capsConfirmedAvc: boolean;
  surfaceCommands: number;
  surfaceCommandBytes: number;
  avcSurfaceCommands: number;
  unknownCodecCommands: number;
  /** Bit n: RDPGFX codec id n seen; bit 16: classic RemoteFX seen through SurfaceBits. */
  wireCodecMask: number;
  /** Codec with the most commands across RDPGFX and classic RemoteFX; 'none' before any. */
  wireCodec: string;
  /** SurfaceBits commands carrying a codec other than classic RemoteFX (NSCodec, raw bitmap). */
  surfaceBitsOtherCommands: number;
  /**
   * One row per observed codec: commands, payload bytes, time spent in FreeRDP's
   * decoder and failures. Classic RemoteFX (SurfaceBits, not RDPGFX) is the
   * 'classic_remotefx' row; 'progressive_v2' rows count frames FreeRDP never draws.
   */
  codecs: RdpWireCodecStats[];
}

export interface RdpWireCodecStats {
  codec: string;
  commands: number;
  bytes: number;
  decodeUs: number;
  decodeMaxUs: number;
  failures: number;
}

export interface RdpRemoteMonitorRect {
  left: number;
  top: number;
  right: number;
  bottom: number;
  primary: boolean;
}

export interface RdpDisplayLayoutRequest {
  width: number;
  height: number;
  physicalWidthMm: number;
  physicalHeightMm: number;
  orientation: number;
  desktopScaleFactor: number;
  deviceScaleFactor: number;
}

export interface RdpDisplayLayoutResult {
  accepted: boolean;
  code: string;
  message: string;
}

export interface VncViewSizeResult {
  accepted: boolean;
  code: string;
}

export interface RustDeskDiagnosticsSnapshot {
  supported: boolean;
  sessionActive: boolean;
  protocolSnapshotAvailable: boolean;
  videoSeen: boolean;
  receivedRateAvailable: boolean;
  presentedRateAvailable: boolean;
  decodeRateAvailable: boolean;
  remoteInputPermissionKnown: boolean;
  remoteInputAllowed: boolean;
  remoteClipboardPermissionKnown: boolean;
  remoteClipboardAllowed: boolean;
  remoteFilePermissionKnown: boolean;
  remoteFileAllowed: boolean;
  sessionId: number;
  latencyMs: number;
  targetBitrateKbps: number;
  requestedImageQuality: number;
  effectiveImageQuality: number;
  sentImageQuality: number;
  qualityProfile: number;
  qualityFps: number;
  qualityRequestedGeneration: number;
  qualityAppliedGeneration: number;
  qualityUpdateStatus: number;
  /** RustDesk peer extras (PeerInfo.platform_additions) and the last privacy-mode answer. */
  /** true only when peerInstalledState === 1 (kept for older readers; false also means "unknown"). */
  peerInstalled?: boolean;
  /** platform_additions.is_installed: 0 unknown (key absent, e.g. macOS peers), 1 installed, 2 not installed. */
  peerInstalledState?: number;
  /** PeerInfo.sas_enabled: 0 unknown, 1 the peer runs as SYSTEM, 2 it does not (lock screen unreachable). */
  peerSasState?: number;
  /** 0 whole notches, 1 WHEEL_DELTA units (Windows peer), 2 pixels (macOS peer). */
  peerScrollWire?: number;
  /** Virtual display driver on a Windows peer: 0 none, 1 rustdesk_idd, 2 amyuni_idd. */
  virtualDisplayImpl?: number;
  /** rustdesk_idd: bit n set = virtual display n (1..4) plugged in. */
  rustdeskVirtualDisplayMask?: number;
  amyuniVirtualDisplayCount?: number;
  privacySupported?: boolean;
  /** BackNotification.PrivacyModeState (0 unknown, 4 on, 8 off, 3 unsupported, 5 denied …) and its counter. */
  privacyState?: number;
  privacyGeneration?: number;
  /** Listed privacy implementations: bit n-1 for code n (1 mag, 2 exclude-from-capture, 3 virtual display, 4 macOS). */
  privacyImplMask?: number;
  /** The implementation code of the last answer and why it failed (0 none … 15 other; see RustDeskLiveOptionsPolicy). */
  privacyAnswerImpl?: number;
  privacyDetailsCode?: number;
  videoMessages: number;
  receivedFrames: number;
  keyframes: number;
  receivedBytes: number;
  audioFrames: number;
  cadenceGaps: number;
  maxCadenceGapMs: number;
  testDelayCount: number;
  receivedFps: number;
  displayFps: number;
  decodeFps: number;
  bitrateKbps: number;
  codec: number;
  width: number;
  height: number;
  connectionPath: string;
  peerPlatform?: string;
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
  lastFrameAtMs: number;
  lastFrameAgeMs: number;
  lastPresentedAtMs: number;
  lastPresentedFrameAgeMs: number;
  decodeOk: number;
  decodeErrors: number;
  decodeP50Us: number;
  decodeP95Us: number;
  decodeMaxUs: number;
  presentedFrames: number;
  presentationRejected: number;
  lastDirtyX: number;
  lastDirtyY: number;
  lastDirtyWidth: number;
  lastDirtyHeight: number;
  requestedColorDepth: string;
  effectiveColorDepth: number;
  inputEventsSent: number;
  inputEventsDropped: number;
  presentationWindowSamples: number;
  presentationWindowMs: number;
  renderP50Us: number;
  renderP95Us: number;
  renderMaxUs: number;
  queueDepth: number;
  queueMax: number;
  droppedFrames: number;
  /** VNC decoder snapshots and queue admission; dequeue is not presentation proof. */
  vncServerMessages?: number;
  vncFramebufferUpdates?: number;
  vncFramebufferRequests?: number;
  vncDeferredRequests?: number;
  vncServerTimeouts?: number;
  vncRequestReissues?: number;
  vncSecurityTypesOffered?: string;
  vncSecurityType?: number;
  vncSourceEncoding?: number;
  vncPhase?: string;
  vncRfbMinor?: number;
  vncAppleRfb?: boolean;
  vncFirstPixelOverdue?: boolean;
  vncFirstFrameSamples?: number;
  vncFirstFrameLitSamples?: number;
  vncFlowAdvertised?: boolean;
  vncFlowMode?: number;
  vncFlowPeerContinuous?: boolean;
  vncFlowFenceConfirmed?: boolean;
  vncRawQueueAvailable?: boolean;
  vncRawQueueSubmitted?: number;
  vncRawQueueDequeued?: number;
  vncRawQueueSuperseded?: number;
  vncRawQueueRejected?: number;
  vncRawQueueCopiedBytes?: number;
  vncRawQueuePendingBytes?: number;
  vncRawQueueInFlightBytes?: number;
  vncRawQueuePeakOwnedBytes?: number;
  decoderBackend: string;
}

export interface RustDeskDisplayResolution {
  width: number;
  height: number;
}

export interface RustDeskDisplayInfo {
  display: number;
  x: number;
  y: number;
  width: number;
  height: number;
  originalWidth: number;
  originalHeight: number;
  scaleMilli: number;
  online: boolean;
  cursorEmbedded: boolean;
  name: string;
  resolutions: RustDeskDisplayResolution[];
}

export interface VncDisplayCapabilities {
  peerResizeSupported?: boolean;
  supported: boolean;
  mode: 'serverSelection' | 'unsupported';
  monitorCount: number;
  currentMonitor: number;
  pendingMonitor: number;
  switchGeneration: number;
  inputBlocked: boolean;
  lastResult: string;
}

export interface RustDeskDisplayCapabilities {
  supported: boolean;
  currentDisplay: number;
  switchGeneration: number;
  readySwitchGeneration: number;
  pendingDisplay: number;
  confirmedDisplay: number;
  inputBlocked: boolean;
  multiCanvasPreviewSupported: boolean;
  multiCanvasPreviewMaxDisplays: number;
  multiCanvasPreviewActive: boolean;
  multiCanvasPreviewDisplay: number;
  width: number;
  height: number;
  originalWidth: number;
  originalHeight: number;
  scaleMilli: number;
  geometryEpoch: number;
  peerVersion?: string;
  peerPlatform?: string;
  hasDisplayIndex?: boolean;
  hasPermission?: boolean;
  hasVirtualDisplay?: boolean;
  resolutions: RustDeskDisplayResolution[];
  displays: RustDeskDisplayInfo[];
}

export interface RustDeskDisplaySwitchRequest {
  accepted: boolean;
  generation: number;
}

export interface RustDeskMultiCanvasPreviewSnapshot {
  supported: boolean;
  active: boolean;
  display: number;
  status: string;
  reason: string;
  decoderBackend: string;
  sourceWidth: number;
  sourceHeight: number;
  codec: number;
  lastDecodeResult: number;
  receivedFrames: number;
  acceptedFrames: number;
  droppedFrames: number;
  presentedFrames: number;
  queueDepth: number;
  inputDroppedFrames: number;
}

export interface LocalResourceStats {
  supported: boolean;
  cpuAvailable: boolean;
  cpuPercent: number;
  memoryBytes: number;
  memoryAvailable: boolean;
  gpuAvailable: boolean;
  gpuPercent: number;
  sampledAtMs: number;
}

export interface RemoteCursorSnapshot {
  sessionId: number;
  protocol: string;
  generation: number;
  shapeId: string;
  shapeSource: string;
  x: number;
  y: number;
  width: number;
  height: number;
  hotX: number;
  hotY: number;
  systemStyle?: number;
  /** True only for the RustDesk controller-side bootstrap arrow. */
  fallbackShape: boolean;
  protocolShapeAvailable: boolean;
  legacyVncCursorBootstrap: boolean;
  positionAvailable: boolean;
  visible: boolean;
  shapeRevision: number;
  positionRevision: number;
  visibilityRevision: number;
  rgba: ArrayBuffer;
}

export interface SessionRdpClipboardFileEntry {
  index: number;
  relativeName: string;
  directory: boolean;
  sizeKnown: boolean;
  size: number;
}
export interface SessionRdpClipboardContent {
  textUtf8?: string;
  png?: ArrayBuffer;
  htmlUtf8?: string;
  rtfBytes?: ArrayBuffer;
  rgbaStraight?: ArrayBuffer;
  width?: number;
  height?: number;
}
export interface SessionRdpClipboardFormats { sequence: number; formats: number[]; }
export interface SessionRdpClipboardFormatResult {
  requestId: number;
  sequence: number;
  format: number;
  state: string;
  diagnosticCode: string;
  content: SessionRdpClipboardContent;
}
export const publishSessionRdpClipboardContent: (sessionId: number, generation: number, content: SessionRdpClipboardContent) => ClipboardPublicationResult;
export const getSessionRdpClipboardFormats: (sessionId: number, generation: number) => SessionRdpClipboardFormats;
export const requestSessionRdpClipboardFormat: (sessionId: number, generation: number, sequence: number, format: number) => number;
export const getSessionRdpClipboardFormatResult: (sessionId: number, generation: number, requestId: number) => SessionRdpClipboardFormatResult;
export const releaseSessionRdpClipboardFormat: (sessionId: number, generation: number, requestId: number) => boolean;

export interface SessionRdpClipboardFiles {
  sequence: number;
  state: string;
  streamSupported: boolean;
  lockSupported: boolean;
  totalKnown: boolean;
  totalBytes: number;
  diagnosticCode: string;
  entries: SessionRdpClipboardFileEntry[];
}
export interface SessionRdpClipboardArtifact {
  index: number;
  relativeName: string;
  directory: boolean;
  size: number;
}
export interface SessionRdpClipboardReceive {
  taskId: number;
  sequence: number;
  phase: string;
  transferredBytes: number;
  totalBytes: number;
  totalKnown: boolean;
  diagnosticCode: string;
  artifacts: SessionRdpClipboardArtifact[];
}
export const getSessionRdpClipboardFiles: (sessionId: number, generation: number) => SessionRdpClipboardFiles;
export const requestSessionRdpClipboardFiles: (sessionId: number, generation: number, sequence: number) => boolean;
export const startSessionRdpClipboardReceive: (sessionId: number, generation: number, sequence: number, selectedIndices: number[], directoryFd: number) => number;
export const getSessionRdpClipboardReceive: (sessionId: number, generation: number, id: number) => SessionRdpClipboardReceive;
export const cancelSessionRdpClipboardReceive: (sessionId: number, generation: number, id: number) => boolean;
export const releaseSessionRdpClipboardReceive: (sessionId: number, generation: number, id: number) => boolean;
export const publishSessionClipboardFiles: (sessionId: number, generation: number, paths: string[]) => ClipboardPublicationResult;

export interface SessionRdpReceivedFileFact {
  relativePath: string;
  writeGeneration: number;
  writtenBytes: number;
  activeHandles: number;
  remoteClosed: boolean;
  uncertain: boolean;
}
/** How far the remote has read the files offered on its clipboard (requestedBytes may pass a file's end). */
export interface SessionRdpFileOfferProgress {
  generation: number;
  requestedBytes: number;
  requests: number;
  lastRequestAgoMs: number;
}
export interface SessionRdpDrive {
  phase: string;
  generation: number;
  evidenceComplete: boolean;
  diagnosticCode: string;
  entries: SessionRdpReceivedFileFact[];
}
export const getSessionRdpDrive: (sessionId: number, generation: number) => SessionRdpDrive;
export const getSessionRdpFileOfferProgress: (sessionId: number, generation: number) => SessionRdpFileOfferProgress;
export const disableSessionRdpDrive: (sessionId: number, generation: number) => boolean;
export const disableSessionRdpDriveAsync: (sessionId: number, generation: number) => Promise<boolean>;
/** Hot mount 共享文件夹 (or replace the mounted folder/name) while the RDP session is connected. */
export const enableSessionRdpDrive: (sessionId: number, generation: number, path: string, name: string) => boolean;
/** RDP-20: main folder plus further folders, `extras` = [name, path, name, path, ...] (at most 3 pairs). */
export const enableSessionRdpDrives: (sessionId: number, generation: number, path: string, name: string,
  extras: string[]) => boolean;

/** Only accepts a directory FD already opened through the authorized local provider. */
export const openExclusiveTransferDirectory: (parentFd: number, leaf: string) => number;
export const openExclusiveTransferFile: (rootFd: number, relativePath: string) => number;
export const ensureTransferExportDirectory: (rootFd: number, relativePath: string) => boolean;

export interface RustDeskClipboardSnapshot {
  revision: number; state: number; capable: boolean; enabled: boolean; entryCount: number; diagnosticCode: number;
}
export interface RustDeskClipboardEntry {
  index: number; name: string; isDirectory: boolean; size: number; modifiedTime: number;
}
export interface RustDeskClipboardSource { name: string; fd: number; isDirectory: boolean; }
export interface RustDeskClipboardPublication {
  publicationId: number; state: number; diagnosticCode: number; requestedBytes: number; drained: boolean;
}
export const configureSessionRustDeskFileClipboard: (sid: number, generation: number, enabled: boolean) => boolean;
export const getSessionRustDeskFileClipboard: (sid: number, generation: number) => RustDeskClipboardSnapshot;
export const getSessionRustDeskClipboardEntries: (sid: number, generation: number, revision: number) => RustDeskClipboardEntry[];
export const publishSessionRustDeskClipboardFiles: (sid: number, generation: number, sources: RustDeskClipboardSource[]) => number;
export const getSessionRustDeskClipboardPublication: (sid: number, generation: number, id: number) => RustDeskClipboardPublication;
export const revokeSessionRustDeskClipboardPublication: (sid: number, generation: number, id: number) => boolean;
export const receiveSessionRustDeskClipboardFile: (sid: number, generation: number, revision: number, index: number, fd: number) => number;

export interface SessionTransferAuthentication {
  transferId: number;
  challengeId: number;
  kind: number;
  state: number;
  expiresInMs: number;
  attemptsRemaining: number;
  diagnosticCode: number;
}
export interface SessionTransferResult {
  operationKind: number;
  sourceMetadataAvailable: boolean;
  sourceSize: number;
  sourceModifiedTime: number;
  remoteOperationAcknowledged: boolean;
}
export const createSessionRemoteDirectory: (sessionId: number, generation: number, path: string) => number;
export const getSessionTransferAuthentication: (sessionId: number, generation: number, transferId: number) => SessionTransferAuthentication;
export const submitSessionTransferAuthentication: (sessionId: number, generation: number, transferId: number, challengeId: number, kind: number, secret: string) => boolean;
export const getSessionTransferResult: (sessionId: number, generation: number, transferId: number) => SessionTransferResult;

export interface SessionRemoteFileEntry {
  name: string;
  type: number;
  size: number;
  modifiedTime: number;
}
export interface SessionRemoteDirectory {
  path: string;
  entries: SessionRemoteFileEntry[];
}
export const requestSessionRemoteDirectory: (sessionId: number, generation: number, path: string) => number;
/** A folder listing, optionally with hidden entries; read with getSessionRemoteDirectory. */
export const requestSessionRemoteListing: (sessionId: number, generation: number, path: string,
  includeHidden: boolean) => number;
/** Every file below a folder (names relative to it, '/' separated); read with getSessionRemoteDirectory. */
export const requestSessionRemoteTree: (sessionId: number, generation: number, path: string,
  includeHidden: boolean) => number;
/** Removes a file, or a folder with everything in it. */
export const removeSessionRemotePath: (sessionId: number, generation: number, path: string,
  directory: boolean) => number;
/** Renames a file or folder within its folder. */
export const renameSessionRemotePath: (sessionId: number, generation: number, path: string,
  newName: string) => number;
export const getSessionRemoteDirectory: (sessionId: number, generation: number, transferId: number) => SessionRemoteDirectory;
export const downloadSessionFileToFd: (sessionId: number, generation: number, path: string, fd: number, size: number, modifiedTime: number) => number;
/** RDK-03: keep RustDesk file resume records in root/scope; an empty scope removes all of them. */
export const configureRustDeskFileResume: (root: string, scope: string) => boolean;

export interface SessionTransferPermissions {
  available: boolean;
  knownMask: number;
  enabledMask: number;
}
export const getSessionTransferPermissions: (sessionId: number, generation: number) => SessionTransferPermissions;

export interface ClipboardPublicationResult {
  publicationId: number;
  state: number;
}

export interface SessionClipboardSnapshot {
  sequence: number;
  kind: string;
  text: string;
  ready: boolean;
}

export interface SessionTransferStatus {
  rdpDriveMounted: boolean;
  rustdeskTransferState: number;
  transferId: number;
  transferredBytes: number;
  totalBytes: number;
  diagnosticCode: string;
}

export interface SessionConfig {
  vncImageQualityPreset?: string;
  vncPreferredEncoding?: string;
  vncColorDepth?: string;
  vncFrameRateLimit?: number;
  /** Requested 0..9; used only by an available Tight/JPEG decoder. */
  vncJpegQuality?: number;
  vncJpegEnabled?: boolean;
  protocol: string;
  host: string;
  port: number;
  username: string;
  password: string;
  width: number;
  height: number;
  customHostname: string;
  gatewayHost: string;
  gatewayPort: number;
  rdpEndpointMode?: RdpEndpointMode;
  rdpGatewayTransport?: RdpGatewayTransport;
  /** Experimental, device-local opt-in. Native Release always uses TCP. */
  rdpTransportPolicy?: 'tcp' | 'auto';
  /**
   * Graphics mode for this RDP host: 'auto' (negotiated default), 'classic' (RDPGFX off, classic RemoteFX on)
   * or 'compat' (RDPGFX and RemoteFX off). Unknown values are rejected. Release builds treat anything but
   * 'auto' as 'auto'; `gfxEvidence.userGraphicsMode` reports the value actually honoured.
   */
  rdpGraphicsMode?: 'auto' | 'classic' | 'compat';
  rdpGatewayServerName?: string;
  /** RDP-20: the RD Gateway signs in with its own account instead of the host's (default false). */
  rdpGatewaySeparateCredentials?: boolean;
  rdpGatewayUsername?: string;
  rdpGatewayPassword?: string;
  rdpGatewayDomain?: string;
  domain: string;
  codec: string;
  multiMonitor: boolean;
  monitorCount: number;
  colorDepth: number;
  /** RDP TLS/NLA identity; legacy customHostname remains a migration fallback. */
  targetServerName?: string;
  /** RDP /client-hostname:, never used as a transport or certificate identity. */
  clientHostname?: string;
  rdpDesktopScaleFactor?: number;
  rdpDeviceScaleFactor?: number;
  rdpDesktopPhysicalWidthMm?: number;
  rdpDesktopPhysicalHeightMm?: number;
  rdpDesktopOrientation?: number;
  rdpAuthIdentityMode?: number; // 0=MicrosoftAccount\email, 1=domain MicrosoftAccount, 2=bare email, 3=.\AzureAD\email, 4=domain AzureAD
  rdpAuthMode?: 'password' | 'blank_password' | 'restricted_admin';
  rdpRestrictedAdminSecretSource?: 'ntlm_hash';
  // Transient only. Never persist this value in RemoteHost or a cloud payload.
  rdpRestrictedAdminHash?: string;
  authMethod: string;
  privateKeyPem: string;
  privateKeyPassphrase: string;
  keyboardInteractiveResponses?: string[];
  /** Optional LANG sent as an SSH channel environment request before PTY/shell startup. */
  sshLocale?: string;
  sshProxyType?: 'direct' | 'http_connect' | 'socks5' | 'frp_tcp' | 'frp_visitor' |
    'frp_stcp' | 'frp_sudp' | 'frp_xtcp' | 'ssh_jump' | 'rustdesk_port_forward' | 'legacy_gateway';
  sshProxyHost?: string;
  sshProxyPort?: number;
  sshProxyUsername?: string;
  sshProxyPassword?: string;
  /** rustdesk_port_forward only: the rendezvous server key (public key, or shared access key) and Server Pro token. Transient. */
  sshRustDeskServerKey?: string;
  sshRustDeskToken?: string;
  sshProxyAuthMethod?: 'password' | 'publickey' | 'kbd-interactive';
  sshProxyPrivateKeyPem?: string;
  sshProxyPrivateKeyPassphrase?: string;
  sshProxyKeyboardInteractiveResponses?: string[];
  sshRoute?: SshRoute;
  sshJumpHopHandoffs?: SshJumpHopHandoff[];
  expectedHostKeyRawBase64?: string;
  expectedHostKeyFingerprintSha256?: string;
  sshHostKeyPromptEnabled?: boolean;
  sshTargetHostKeyStrict?: boolean;
  sshTrustHostId?: string;
  /** Per-host 「兼容老旧设备」: also offer SHA-1 key exchange, ssh-rsa/ssh-dss host keys and hmac-sha1. */
  sshLegacyAlgorithms?: boolean;
  /** Per-host zlib@openssh.com compression. */
  sshCompression?: boolean;
  /** Per-host built-in SSH agent forwarding of this host's key (interactive sessions only). */
  sshAgentForwarding?: boolean;
  sshHostKeyRouteIdentity?: string;
  sshJumpHostKeyRawBase64?: string;
  sshJumpHostKeyFingerprintSha256?: string;
  expectedRdpCertificateFingerprintSha256?: string;
  expectedRdpGatewayCertificateFingerprintSha256?: string;
  rdpAllowUntrustedRoot?: boolean;
  rdpAllowHostMismatch?: boolean;
  rdpCertificateAllowUnpinnedOnce?: boolean;
  /** Skip independent preflight; live callback accepts an unpinned peer only via strict PKI validation. */
  rdpVerifyCertificateOnConnect?: boolean;
  rdpAllowStandardSecurityOnce?: boolean;
  /** The user agreed to legacy TLS (1.0/1.1, security level 0) for this host. */
  rdpAllowLegacyTls?: boolean;
  /** Explicit direct TLS compatibility mode. Default false; never enables Standard RDP Security. */
  rdpTlsWithoutNla?: boolean;
  rdpCertificateAllowTimeAnomalyOnce?: boolean;
  rdpGatewayAllowUntrustedRoot?: boolean;
  rdpGatewayAllowHostMismatch?: boolean;
  rdpGatewayCertificateAllowUnpinnedOnce?: boolean;
  rdpGatewayCertificateAllowTimeAnomalyOnce?: boolean;
  // RustDesk 扩展字段
  rdImageQuality?: number;   // 0=fast, 1=balanced, 2=quality
  rdFps?: number;            // 0=tier default, 1..120 cap (quality tier stays 30)
  rdDirectIp?: boolean;      // 直连IP模式
  rdExplicitPhone?: boolean; // session-only verified manual target choice
  rdConnectionStrategy?: 'force_relay' | 'direct_ip' | 'auto';
  rdDirectPort?: number;     // 直连端口
  rdLanDiscovery?: boolean;  // LAN发现
  rdPrivacyMode?: boolean;   // 隐私模式
  rdAudioEnabled?: boolean;   // 远端音频
  micEnabled?: boolean;       // RDP/RustDesk: 本机麦克风发往远端（须已有麦克风权限）
  rdClipboardEnabled?: boolean; // RDP 剪贴板重定向
  rdDriveName?: string;       // RDP Windows 侧共享盘名称
  rdDrivePath?: string;       // RDP 本地重定向盘路径
  /** RDP-20: further shared folders, [name, path, name, path, ...] (at most 3 pairs). */
  rdDriveExtras?: string[];
  rdPasswordMode?: number;   // 0=一次性, 1=永久
  rdAuthMode?: number;       // 0=设备密码, 1=请求被控端点击批准
  rdPasswordLength?: number; // 临时密码长度 (6/8/10)
  rdRelayId?: string;        // 中继配置ID
  rdAccountId?: string;      // API账户ID
  rdServerKey?: string;      // Rendezvous 公钥或共享准入 Key
  rdServerKeyMode?: number;  // 0=legacy/auto, 1=server public key, 2=shared access key
  // Configured hbbr fallback port. hbbs-provided relay_server:port remains authoritative.
  rdRelayPort?: number;
  // Optional explicit hbbr host override. Empty uses the hbbs advertisement.
  rdRelayHost?: string;
  // Server Pro control-plane token; transient only, never persist in RemoteHost/cloud.
  rdAccessToken?: string;
}

export type SshRouteType = 'direct' | 'http_connect' | 'socks5' | 'frp_tcp' |
  'ssh_jump' | 'frp_visitor' | 'frp_stcp' | 'frp_sudp' | 'frp_xtcp' | 'rustdesk_port_forward';

export interface SshJumpHop {
  host: string;
  port: number;
  username: string;
  authMethod: 'password' | 'publickey' | 'kbd-interactive';
  expectedHostKeyRawBase64?: string;
  expectedHostKeyFingerprintSha256?: string;
  connectTimeoutMs: number;
}

/** Secrets are supplied only in the one-shot SSH session handoff. */
export interface SshJumpHopHandoff {
  password?: string;
  privateKeyPem?: string;
  privateKeyPassphrase?: string;
  keyboardInteractiveResponses?: string[];
}

export interface SshRoute {
  schemaVersion: number;
  type: SshRouteType;
  endpointHost: string;
  endpointPort: number;
  hops: SshJumpHop[];
  controlId?: string;
  connectTimeoutMs: number;
  /** Present exactly when type is 'rustdesk_port_forward'. */
  rustdesk?: SshRustDeskRoute;
}

/**
 * Where an SSH-over-RustDesk tunnel goes. Non-secret metadata only. endpointHost/host of the connection are the
 * placeholder 'rustdesk-tunnel.invalid'; the real target is targetHost:targetPort here and nowhere else.
 */
export interface SshRustDeskRoute {
  peerId: string;
  direct: boolean;
  serverHost: string;
  serverPort: number;
  relayHost?: string;
  relayPort?: number;
  /** 0 auto, 1 server public key, 2 shared access key. */
  serverKeyMode: number;
  targetHost: string;
  targetPort: number;
  /** The caller can show questions (device password, 2FA code, approval, plain-channel notice). */
  allowInteractive: boolean;
  /** The user already accepted sending credentials over an unencrypted channel. */
  allowUnverifiedLogin: boolean;
  /** Log in by asking the device's user to accept; no password is sent. */
  requestApproval: boolean;
}

export interface SftpFileEntry {
  name: string;
  path: string;
  isDirectory: boolean;
  isSymbolicLink: boolean;
  isSpecialFile: boolean;
  size: number;
  mode: number;
  uid: number;
  gid: number;
  atime: number;
  mtime: number;
}

export interface SftpStatAsyncResult {
  entry: SftpFileEntry | null;
  errorCode: number;
  transportLost?: boolean;
  transportGeneration?: number;
}
export interface SftpSymlinkAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  target: string;
}

export interface SftpListAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  fileChannel?: number;
  truncated?: boolean;
  entries: SftpFileEntry[];
}

export interface SftpReadAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  fileChannel?: number;
  data: ArrayBuffer;
}

export interface SftpWriteAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  fileChannel?: number;
  bytesWritten: number;
  durability?: 'durable' | 'unsupported' | 'failed';
}

/** 0=unknown 1=sftp 2=scp 3=shell(cat) 4=none — see ssh_file_fallback.h */
export interface SshFileChannelAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  fileChannel: number;
}

export interface RemoteStreamOpenAsyncResult {
  errorCode: number;
  transportLost?: boolean;
  fileChannel?: number;
  streamId: number;
  /** SCP downloads report the remote size; shell streams report -1. */
  remoteSize: number;
}

export interface SftpMutationAsyncResult {
  fsyncDegraded?: boolean;
  errorCode: number;
  transportLost?: boolean;
  fileChannel?: number;
  atomic?: boolean;
}

export interface SshForwardingConfig {
  schemaVersion?: number;
  id: string;
  mode: number; // 0=local, 1=remote, 2=dynamic
  bindHost?: string;
  bindPort: number;
  targetHost?: string;
  targetPort?: number;
  maxConnections?: number;
  enabled?: boolean;
  allowPublicBind?: boolean;
  minBindPort?: number;
  maxBindPort?: number;
  maxBytes?: number;
  expiresAtMs?: number;
}

export interface SshAuthPrompt {
  text: string;
  echo: boolean;
}

export interface SshAuthPromptRequest {
  schemaVersion: number;
  requestId: number;
  sessionId: number;
  generation: number;
  targetHost: string;
  hop: string;
  round: number;
  name: string;
  instruction: string;
  prompts: SshAuthPrompt[];
  expiresAtMs: number;
  kind: 'keyboard_interactive' | 'host_key' | 'rustdesk_password' | 'rustdesk_2fa' | 'rustdesk_approval' |
    'rustdesk_security_notice';
  trustHostId: string;
  routeIdentity: string;
  endpointHost: string;
  endpointPort: number;
  hostKeyHopIndex: number;
  hostKeyAlgorithm: string;
  hostKeyFingerprintSha256: string;
  /** Internal persistence payload; never display or log this raw key blob. */
  hostKeyRawBase64: string;
  expectedHostKeyFingerprintSha256: string;
  hostKeyChanged: boolean;
  /** rustdesk_* questions: wrong answers left before the device login fails (0 otherwise). */
  attemptsRemaining?: number;
}

export interface SshAuthPromptResponse {
  schemaVersion?: number;
  requestId: number;
  sessionId: number;
  generation: number;
  responses: string[];
  cancelled?: boolean;
}

export interface SshSessionSnapshot {
  schemaVersion: number;
  errorCode: number;
  sessionId: number;
  generation: number;
  channelId: string;
  state: number;
  stateName: string;
  eventSequence: number;
  host: string;
  port: number;
  backgroundLimited: boolean;
  lastEventType: string;
  /** SSH over RustDesk: 0 not a tunnel / unknown, 1 unencrypted, 2 encrypted, 3 encrypted + device identity verified. */
  rustdeskChannelSecurity?: number;
}

export interface SshEventEnvelope {
  schemaVersion: number;
  sessionId: number;
  generation: number;
  channelId: string;
  taskId: string;
  requestId: string;
  sequence: number;
  timestampMs: number;
  priority: number;
  type: string;
  payloadJson?: string;
}

export interface SshLifecycleNotice {
  sessionId: number;
  generation: number;
}

export interface SshSessionEventsResult {
  schemaVersion: number;
  errorCode: number;
  sessionId: number;
  channelId: string;
  generation: number;
  afterSequence: number;
  events: SshEventEnvelope[];
}

export interface SshForwardingSnapshot {
  schemaVersion: number;
  id: string;
  mode: number;
  bindHost: string;
  bindPort: number;
  targetHost: string;
  targetPort: number;
  maxConnections: number;
  enabled: boolean;
  allowPublicBind: boolean;
  state: number; // 0=stopped, 1=starting, 2=listening, 3=stopping, 4=failed
  sessionGeneration: number;
  activeConnections: number;
  lastError: number;
  minBindPort: number;
  maxBindPort: number;
  maxBytes: number;
  ownerSessionId: number;
  ownerChannelId: string;
  ownerGeneration: number;
  transferredBytes: number;
  expiresAtMs: number;
  actualBindHost: string;
  actualBindPort: number;
  actualBindFamily: number; // 0=unknown, 2=IPv4, 10=IPv6 on OHOS/POSIX
}

export interface SshForwardingProfile {
  schemaVersion: number;
  id: string;
  mode: number;
  bindHost: string;
  bindPort: number;
  targetHost: string;
  targetPort: number;
  maxConnections: number;
  enabled: boolean;
  allowPublicBind: boolean;
  minBindPort?: number;
  maxBindPort?: number;
  maxBytes?: number;
  expiresAtMs?: number;
}

export interface SshForwardingRuntime {
  schemaVersion: number;
  id: string;
  state: number;
  sessionId: number;
  channelId: string;
  generation: number;
  activeConnections: number;
  transferredBytes: number;
  lastError: number;
}

export interface SshForwardingSnapshotsResult {
  errorCode: number;
  sessionId: number;
  sessionGeneration: number;
  snapshots: SshForwardingSnapshot[];
}

export interface SshTerminalDiagnosticsSnapshot {
  supported: boolean;
  sessionActive: boolean;
  schemaVersion: number;
  sessionId: number;
  sessionGeneration: number;
  channelId: string;
  inputEvents: number;
  inputBytes: number;
  nativeEnqueueEvents: number;
  writeAttempts: number;
  writeCompleteEvents: number;
  writeBytes: number;
  writeEagain: number;
  remoteReadEvents: number;
  remoteReadBytes: number;
  callbackAcceptedEvents: number;
  callbackAcceptedBytes: number;
  callbackQueueFull: number;
  callbackDeliveryErrors: number;
  callbackClosed: number;
  inputDuplicate: number;
  inputLoss: number;
  inputReorder: number;
  ownerStallEvents: number;
  coverageMask: number;
  coverageComplete: boolean;
  inputQueueDepth: number;
  inputQueueBytes: number;
  inputQueueMaxDepth: number;
  inputQueueMaxBytes: number;
  lastInputSequence: number;
  lastInputCapturedAtNs: number;
  lastNativeEnqueueAtNs: number;
  lastWriteAttemptAtNs: number;
  lastWriteCompleteAtNs: number;
  lastRemoteReadAtNs: number;
  maxInputToWriteAttemptNs: number;
  maxInputToWriteCompleteNs: number;
}

export interface SshTerminalInputEnqueueResult {
  accepted: boolean;
  status: 'accepted' | 'queueFull' | 'sessionClosed' | 'staleGeneration' | 'invalid';
  sequence: number;
  generation: number;
  queueDepth: number;
  queueBytes: number;
}

export enum ConnectionState {
  DISCONNECTED = 0,
  CONNECTING = 1,
  CONNECTED = 2,
  RECONNECTING = 3,
  ERROR = 4
}

export enum MouseButton {
  LEFT = 0,
  MIDDLE = 1,
  RIGHT = 2,
  BACK = 4,
  FORWARD = 5
}

export interface TerminalCoreCell {
  ch: string;
  fg: number;
  bg: number;
  bold: boolean;
  italic: boolean;
  underline: boolean;
  inverse: boolean;
  wide: boolean;
  wideContinuation: boolean;
}

export interface TerminalCoreSnapshot {
  cols: number;
  rows: number;
  cursorX: number;
  cursorY: number;
  cursorVisible: boolean;
  bracketedPaste: boolean;
  mouseTracking: number;
  sgrMouse: boolean;
  applicationCursorKeys: boolean;
  applicationKeypad: boolean;
  autoWrap: boolean;
  viewTop: number;
  screenTop: number;
  isAtBottom: boolean;
  dirtyRows: number[];
  cells: TerminalCoreCell[];
}

export interface TerminalCoreMode {
  bracketedPaste: boolean;
  mouseTracking: number;
  sgrMouse: boolean;
  applicationCursorKeys: boolean;
  applicationKeypad: boolean;
  autoWrap: boolean;
}

// SSH 密钥工具 (top-level 类型导出, 供 ArkTS import)
export interface GeneratedSshKeyPair {
  ok: boolean;
  privateKeyPem: string;
  publicKeyOpenSsh: string;
  fingerprintSha256: string;
  keyType: string;
  keyBits: number;
  error: string;
}

export interface SshPrivateKeyInfo {
  ok: boolean;
  keyType: string;
  publicKeyOpenSsh: string;
  fingerprintSha256: string;
  encrypted: boolean;
  error: string;
}

export interface SshWakeRelayResult {
  ok: boolean;
  /** Tool that sent the packet on the relay (wakeonlan, python3, etherwake, ...). */
  tool: string;
  code: number;
  message: string;
}

export interface SshPublicKeyInstallResult {
  ok: boolean;
  alreadyInstalled: boolean;
  verified: boolean;
  code: number;
  message: string;
}

export interface SshAuthTestResult {
  ok: boolean;
  code: number;
  message: string;
}

export interface SshProxyConfig {
  type?: string;
  host?: string;
  port?: number;
  username?: string;
  password?: string;
  privateKeyPem?: string;
  privateKeyPassphrase?: string;
  authMethod?: 'password' | 'publickey' | 'kbd-interactive';
  keyboardInteractiveResponses?: string[];
  expectedHostKeyRawBase64?: string;
  expectedHostKeyFingerprintSha256?: string;
}

export interface SshHostKeyInfo {
  ok: boolean;
  host: string;
  port: number;
  algorithm: string;
  fingerprintSha256: string;
  rawBase64: string;
  serverBanner: string;
  errorCode: number;
  errorMessage: string;
}

/** Debug-only fixed synthetic media fixtures; Release resolves a disabled stub. */
export function runVncMediaProbe(): Promise<string>;
export function runVncSoftwareProbe(): Promise<string>;
export function runOwnedPlanarProbe(): Promise<string>;
export function runPlanarGlColorProbe(): Promise<string>;
export function runVncPlatformSamplesProbe(): Promise<string>;

/** A page turning behind a wave (精简设置): see cpp/render/page_sweep.h. Sizes in vp unless they say px; colours are 4 x r, g, b. Returns the sweep's id, 0 when nothing can play. */
export function pageSweepStart(surfaceId: string, bufferWidthPx: number, bufferHeightPx: number, width: number, height: number,
  sourceX: number, sourceY: number, sourceWidth: number, sourceHeight: number, gatherMs: number, colors: number[],
  oldPage: ArrayBuffer, oldWidthPx: number, oldHeightPx: number, eraseSource: boolean): number;
/** A width and height of 0: the page under it is the same one. */
export function pageSweepReveal(sweep: number, newPage: ArrayBuffer, widthPx: number, heightPx: number): boolean;
/** -1 failed, 0 starting, 1 covering, 2 running, 3 cleared, 4 done. */
export function pageSweepState(sweep: number): number;
export function pageSweepStop(sweep: number): void;
/** Readies the GPU ahead of a sweep that may come, and lets go of it when none did. */
export function pageSweepWarm(): void;
export function pageSweepCool(): void;
/** A glass control (kind 0 a slider, 1 a switch, 2 a checkbox, 3 tabs) on a surface: see cpp/render/glass_control.h for what `params` are. 0 when it cannot be drawn. */
export function glassCreate(surfaceId: string, kind: number, widthPx: number, heightPx: number, params: number[]): number;
export function glassSet(id: number, params: number[]): void;
/** The labels of tabs, over the whole of their canvas. */
export function glassLabels(id: number, rgba: ArrayBuffer, widthPx: number, heightPx: number): void;
export function glassDrawn(id: number): boolean;
/** Gets ready to draw glass controls, off this thread. */
export function glassWarm(): void;
export function glassDestroy(id: number): void;
