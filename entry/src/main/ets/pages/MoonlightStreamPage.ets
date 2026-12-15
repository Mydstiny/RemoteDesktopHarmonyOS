import { HarmonySystemKeyCapture } from '../services/HarmonySystemKeyCapture';
import { mapArkUiMouseButtonToMoonlight } from '../services/RemoteNumpadPolicy';
import { remotePointerPassesFloatingPanels, RemoteSessionInputOwner, withRemoteInputDialog } from '../services/RemoteSessionInputOwner';
import { RemoteKeyboardAvoidModeLease, RemoteKeyboardAvoidModePort, RemoteKeyboardAvoidModeCallbacks } from '../services/RemoteKeyboardAvoidModeLease';
import { MoonlightNativeStreamSnapshot } from '../services/MoonlightHostService';
import { inputMethod } from '@kit.IMEKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { RemoteImeFocusBarrier, stopRemoteImeSession } from '../services/RemoteImeFocusBarrier';
import { recordRemoteInputEvent } from '../services/RemoteInputDiagnosticEvents';
import { RemoteHardwareKeyLease } from '../services/RemoteHardwareKeyLease';
import { DEBUG } from 'BuildProfile';
import { SessionTouchShield, SessionTouchShieldTracker } from '../services/SessionTouchShield';
import { diagnosticMoonlightRuntimeFacts } from '../services/DiagnosticRuntimeSnapshotPolicy';
import { recordVideoOrientation } from '../services/VideoOrientationCapture';
import {
  recordDiagnosticWindowObservation
} from '../services/DiagnosticCaptureRuntime';
import { DiagnosticWindowOrientation } from '../services/DiagnosticCapturePolicy';
import { display, KeyboardAvoidMode, promptAction, window } from '@kit.ArkUI';
import { SessionRail, SessionRailItem, sessionRailItemsFit } from '../components/session/SessionRail';
import { SessionTitleBar } from '../components/session/SessionTitleBar';
import { SessionChromeController } from '../services/SessionChromeController';
import {
  SessionBarAction, SessionChromeForm, sessionChromeFormWithMode, sessionChromeTopInset
} from '../services/SessionChromePolicy';
import { SessionChromeModePanel } from '../components/session/SessionChromeModePanel';
import { SESSION_EDGE_HANDLE_WIDTH, SessionEdgeHandle } from '../components/session/SessionEdgeHandle';
import {
  SESSION_CORNER_SNOOZE_BUTTON_WIDTH, SessionCornerButtonsPane, afterSessionCornerSnooze
} from '../components/session/SessionCornerButtonsPane';
import { SessionChromeCornerButtons } from '../services/SessionChromeCornerButtons';
import {
  SESSION_PC_HANDLE_KEY, SESSION_PC_PICKER_SHORTCUT_KEY, SESSION_RAIL_DRAGGED_SIDE_KEY, SESSION_RAIL_SIDE_KEY,
  SESSION_TOOLBAR_BUTTONS_KEY, arrangeSessionToolbarItems, normalizeSessionPcHandle, normalizeSessionPickerShortcut,
  normalizeSessionRailSide, sessionPickerChord, sessionPickerKeyCode, sessionRailEdge, sessionRailEdgeAfterDrag
} from '../services/SessionToolbarSettings';
import { SessionToolbarSettingsStore } from '../services/SessionToolbarSettingsStore';
import {
  SESSION_CHROME_PICKER_CLOSE_KEY_CODE, SessionWindowChromeMode,
  sessionChromeButtonsBackdrop, defaultSessionWindowChromeMode,
  resolveSessionWindowChromeMode, sessionChromeFormForMode, sessionChromeModeAfterPin
} from '../services/SessionWindowChromeMode';
import {
  SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY, SESSION_WINDOW_CORNER_BUTTONS_STORAGE_KEY, SessionWindowChromeModeStore,
  SessionWindowChromeScope
} from '../services/SessionWindowChromeModeStore';
import { SessionMenuCard, SessionMenuChoice } from '../components/session/SessionMenuCard';
import { SessionTabsCard } from '../components/session/SessionTabsCard';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { wifiManager } from '@kit.ConnectivityKit';
import { connection } from '@kit.NetworkKit';
import { KeyCode, inputDevice, pointer } from '@kit.InputKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiAccentInk } from '../common/AppUiColorPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppToastKind, appToast } from '../components/ui/AppFeedback';
import {
  SessionGlassTone, sessionBarFromHandleTransition, sessionEdgeHandleTransition, sessionGlass
} from '../common/SessionGlass';
import { guideDeviceFor, GuideDevice } from '../services/GuideContentRegistry';
import {
  SessionContextualGuide,
  sessionContextualGuide,
  shouldRetrySessionContextualGuide,
  shouldShowSessionContextualGuide
} from '../services/SessionContextualGuidePolicy';
import { GuideVisibilityService } from '../services/GuideVisibilityService';
import {
  REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY,
  REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY,
  RemoteSessionQuickExitRestoreState,
  protectRemoteSessionControlBarVisibility,
  resolveRemoteSessionQuickExitRestore,
  shouldConsumeRemoteSessionBack,
  shouldDismissRemoteSessionControlSheet
} from '../services/RemoteSessionTopBarPolicy';
import { MoonlightConnectStageOverlay } from '../components/moonlight/MoonlightConnectStageOverlay';
import { MoonlightDiagnosticsHud } from '../components/moonlight/MoonlightDiagnosticsHud';
import { MoonlightControlCenter, MoonlightControlMode } from '../components/moonlight/MoonlightControlCenter';
import { logMoonlightControllerCapabilities, moonlightPadInputDeviceIds } from '../services/MoonlightControllerProbe';
import { RemoteTextInputSession, RemoteTextOwner, RemoteTextTarget, RemoteInputRect,
  RemoteKeyboardAutoOpenPolicy, RemoteKeyboardInputIntent, RemoteKeyboardPlacement,
  REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY, REMOTE_KEYBOARD_INPUT_INTENT_KEY,
  REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY, REMOTE_KEYBOARD_PLACEMENT_KEY, REMOTE_KEYBOARD_GAP_KEY,
  remoteVirtualKeyboardIntent, sameRemoteTextOwner } from '../services/RemoteTextInputPolicy';
import { remoteKeyboardOcclusionForSurface, resolveRemoteKeyboardAvoidance } from '../services/RemoteKeyboardAvoidancePolicy';
import { remoteKeyboardBaseSurfaceTransform, remoteInputRectOnSurface, remoteImeAnchorOnSurface,
  remoteKeyboardTransformPresented } from '../services/RemoteKeyboardViewportPolicy';
import {
  MoonlightControllerOverlay,
  MoonlightControllerSemanticEvent
} from '../components/moonlight/MoonlightControllerOverlay';
import { MoonlightKeyboardTypeCard } from '../components/moonlight/MoonlightKeyboardTypeCard';
import { MoonlightSessionToolbar } from '../components/moonlight/MoonlightSessionToolbar';
import { MoonlightPadPanel, moonlightPadTitle } from '../components/moonlight/MoonlightPadPanel';
import {
  MoonlightPad, MoonlightPadRumble, applyMoonlightPadSettings, connectedMoonlightPads, loadMoonlightPadSettings,
  moonlightPadMotor, saveMoonlightPadSettings
} from '../services/MoonlightPads';
import { MoonlightPadSettings, defaultMoonlightPadSettings } from '../services/MoonlightControllerBrandPolicy';
import { RemoteCursorOverlay, RemoteCursorOverlayState } from '../components/RemoteCursorOverlay';
import { normalizeRemoteCursorStyle } from '../services/RemoteCursorStylePolicy';
import { RemoteModifierPanel } from '../components/RemoteModifierPanel';
import {
  decodeRemoteCustomShortcuts,
  encodeRemoteCustomShortcuts,
  RemoteCustomShortcut,
  RemoteCustomShortcutUpdate,
  removeRemoteCustomShortcut,
  upsertRemoteCustomShortcut
} from '../services/RemoteCustomShortcutPolicy';
import { RemoteShortcutPlatform } from '../services/RemoteKeyboardSettingsPolicy';
import {
  decodeHarmonyShortcutBlockingPreferences,
  harmonyShortcutCaptureEligible,
  harmonyShortcutCaptureKeyCodes,
  harmonyShortcutBlockingEnabled,
  harmonyShortcutDeviceClass,
  HARMONY_SHORTCUT_BLOCKING_STORAGE_KEY,
  HARMONY_VOLUME_KEY_FORWARD_DEFAULT,
  HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY,
  harmonyNativeKeyCaptureConfigured,
  harmonyVolumeOrMediaKeyCode
} from '../services/HarmonyShortcutBlockingPolicy';
import { LocalVolumeKeyBridge, requestLocalVolumeKey } from '../components/LocalVolumeKeyBridge';
import {
  HarmonyCapturedSystemKeyEvent,
  HarmonyShortcutCaptureService
} from '../services/HarmonyShortcutCaptureService';
import {
  remoteInputWindowActiveAfterEvent,
  remoteInputWindowFocusKnownAfterEvent,
  remoteInputWindowListenerIsCurrent
} from '../services/RemoteInputGuardPolicy';
import {
  MoonlightEffectiveSettings,
  MoonlightInputControlMode,
  MoonlightKeyboardTarget,
  MoonlightResolutionMode,
  MoonlightSettings,
  defaultMoonlightSettings,
  moonlightInputControlMode
} from '../model/MoonlightModels';
import { AccountScopeToken, AccountSessionLease } from '../services/AccountScopePolicy';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { CloudStore } from '../services/CloudStore';
import {
  MoonlightSessionCoordinator,
  MoonlightSessionStartRequest
} from '../services/MoonlightSessionCoordinator';
import {
  MoonlightSessionErrorCode,
  MoonlightSessionPhase,
  MoonlightSessionStateSnapshot
} from '../services/MoonlightSessionState';
import {
  MoonlightRouteIdentity,
  MoonlightToolbarLayout,
  MoonlightToolbarAction,
  MoonlightAdaptiveInputSource,
  MoonlightDiagnosticsSnapshot,
  MoonlightResolvedControlMode,
  MOONLIGHT_DISAPPEAR_BACKGROUND_SIGNAL_WAIT_MS,
  MOONLIGHT_PRESENTATION_STALL_MS,
  MoonlightConnectSheetExitPlan,
  moonlightConnectSheetExitPlan,
  moonlightCanResizeRendererInPlace,
  moonlightControlCenterLayout,
  moonlightAdaptiveControlModeForSource,
  moonlightInitialAdaptiveControlMode,
  moonlightPhysicalKeyboardCaptureEnabled,
  moonlightRemoteInputSurfaceWidth,
  moonlightRequestsOrientation,
  moonlightResolvedControlMode,
  moonlightRouteIdentity,
  MoonlightCatalogItem,
  moonlightSystemKeyReserved,
  moonlightToolbarLayout,
  moonlightUsesEntryAbilityImmersiveBars,
  shouldDeferMoonlightDisappear
} from '../services/MoonlightUiPolicy';
import {
  clampTouchpadEffectiveGain,
  resetTouchpadPointerCurveState,
  TouchpadPointerCurveState,
  touchpadPointerCurve
} from '../services/TouchpadPointerCurvePolicy';
import {
  DEFAULT_TOUCHPAD_GESTURE_SCHEME,
  TOUCH_TAP_MAX_TRAVEL_VP,
  TouchpadGestureScheme,
  TouchpadHoldRelease,
  isMultiFingerTap,
  isTouchpadEdgeScrollStart,
  isTouchpadTap,
  isTouchpadTapDragPress,
  normalizeTouchpadGestureScheme,
  normalizeTouchpadSpeed,
  threeFingerScrollEngaged,
  touchpadHoldDelayMs,
  touchpadHoldDue,
  touchpadHoldRelease,
  touchpadTapDragShouldStart
} from '../services/TouchGestureTimingPolicy';
import { playTouchHaptic } from '../services/TouchHaptics';
import {
  ScrollMomentumState,
  ScrollVelocityTracker,
  SCROLL_MOMENTUM_FRAME_MS,
  advanceScrollMomentum,
  idleScrollMomentum,
  resetScrollVelocityTracker,
  startScrollMomentum,
  trackScrollVelocity
} from '../services/RemoteScrollMomentumPolicy';
import {
  applyRemoteWheelDirection, MOONLIGHT_HIGH_RES_WHEEL_DETENT, MOONLIGHT_MAC_TOUCHPAD_WHEEL_GAIN,
  MOONLIGHT_TOUCHPAD_WHEEL_GAIN
} from '../services/RemoteWheelPolicy';
import {
  accumulateRemoteScroll,
  filterTouchpadAxes,
  TouchpadAxes,
  axisEventCarriesWheelDetent,
  mouseWheelUnits,
  RemoteScrollState,
  RemoteScrollStep,
  resetRemoteScrollState
} from '../services/RemoteScrollPolicy';
import { normalizeRemoteWheelSpeed } from '../services/RemoteWheelPreferencePolicy';
import {
  MOONLIGHT_PORTRAIT_DISPLAY_ENABLED_KEY,
  REMOTE_PORTRAIT_DISPLAY_REVISION_KEY,
  RemotePortraitDisplayMode,
  RemotePortraitDisplayPreferences,
  remotePortraitDisplayActive,
  remotePortraitDisplayActionVisible
} from '../services/RemotePortraitDisplayPreferencePolicy';
import { RemotePortraitDisplayStore } from '../services/RemotePortraitDisplayStore';
import { hostSessionOverrides } from '../services/hostsession/HostSessionOverrideRuntime';
import { HostSessionOverrideStore } from '../services/hostsession/HostSessionOverrideStore';
import { HostSessionDeviceScope, HostSessionResolution, HostSessionValue } from '../services/hostsession/HostSessionSettingPolicy';
import {
  HS_CUSTOM_SHORTCUTS,
  HS_TOUCHPAD_GESTURE,
  HS_WINDOW_CHROME,
  MOONLIGHT_HS_BITRATE,
  MOONLIGHT_HS_CONTROL_MODE,
  MOONLIGHT_HS_DESKTOP_FLIP,
  MOONLIGHT_HS_DIAGNOSTICS,
  MOONLIGHT_HS_FPS,
  MOONLIGHT_HS_KEYBOARD_TARGET,
  MOONLIGHT_HS_PINCH_ZOOM,
  MOONLIGHT_HS_PORTRAIT_MODE,
  MOONLIGHT_HS_RESOLUTION,
  MOONLIGHT_HS_REVERSE_WHEEL,
  MOONLIGHT_HS_TOUCHPAD_SPEED,
  MOONLIGHT_HS_WHEEL_SPEED
} from '../services/hostsession/HostSessionSettingCatalog';
import { currentHostSessionDeviceScope } from '../services/hostsession/RdpHostSessionLookup';
import { encodeMoonlightResolution } from '../services/hostsession/MoonlightHostSessionLayer';
import { moonlightHostScopeNeedsReconnect } from '../services/hostsession/MoonlightHostScopePanelPolicy';
import { moonlightHostScopeApplicable, moonlightHostScopeEntries } from '../components/hostsession/MoonlightHostScopeEntries';
import { HostScopeSummaryEntry, HostScopeSummarySheet } from '../components/hostsession/HostScopeSummarySheet';
import {
  REMOTE_PORTRAIT_SIDEBAR_HEIGHT_MODE_KEY,
  RemotePortraitSidebarHeightMode,
  remotePortraitSidebarHeightPx,
  normalizeRemotePortraitSidebarHeightMode
} from '../services/RemotePortraitSidebarPolicy';
import {
  baseCanvasTransform,
  canvasTransformCanPan,
  canvasTransformDiffersFromBaseline,
  CanvasTransform,
  CanvasViewport,
  panCanvasTransform,
  pinchCanvasTransform,
  rebaseCanvasTransform
} from '../services/RemoteCanvasTransformPolicy';
import {
  effectiveMoonlightDesktopFlipMode,
  mirrorMoonlightDesktopInput,
  MoonlightDesktopFlipMode,
  MoonlightDesktopFlipPan,
  MoonlightDesktopRelativeInput,
  MoonlightDesktopFlipState,
  moonlightDesktopFlipState,
  normalizeMoonlightDesktopFlipMode,
  projectMoonlightDesktopRelativeInput,
  reprojectMoonlightDesktopFlipPan
} from '../services/MoonlightDesktopFlipPolicy';
import { MoonlightDesktopFlipStore } from '../services/MoonlightDesktopFlipStore';
import {
  advanceCanvasTwoFingerMove,
  beginCanvasTwoFingerCandidate,
  CanvasTwoFingerState,
  claimCanvasTwoFingerPinch,
  idleCanvasTwoFingerState,
  shouldApplyCanvasTwoFingerPan,
  shouldPreserveCanvasTwoFingerRightClick,
  shouldSendCanvasTwoFingerScroll
} from '../services/RemoteCanvasGesturePolicy';
import {
  CanvasLocalPointerFollowResult,
  CanvasPhysicalPointerFollowResult,
  followCanvasForLocalPointer,
  followCanvasForPhysicalPointer
} from '../services/RemoteCanvasPointerFollowPolicy';
import rdpnapi from 'librdpnapi.so';
import {
  REMOTE_FRAME_MOTION_DEFAULT_ENABLED, REMOTE_FRAME_MOTION_ENABLED_KEY, RemoteFrameMotionOrigin,
  remoteFrameMotionHoldsFirstFrame, remoteFrameMotionRandomOrigin
} from '../services/RemoteFrameMotionPolicy';
import {
  MoonlightHostService,
  MoonlightHostContext,
  MoonlightHostServiceResult,
  MoonlightNativeLaunchConfiguration,
  MoonlightNativeRequestKey
} from '../services/MoonlightHostService';
import {
  moonlightInstallationId,
  moonlightOwnerScopeFingerprint
} from '../services/MoonlightRuntimeSupport';
import {
  decodeMoonlightEffectiveSettings,
  encodeMoonlightEffectiveSettings,
  moonlightCodecFallbackSettings
} from '../services/MoonlightSettingsPolicy';
import {
  RemoteSessionBackgroundTaskService,
  RemoteSessionBgInfo
} from '../services/RemoteSessionBackgroundTaskService';
import {
  RemoteSessionLiveViewService,
  LiveViewConnectionInfo
} from '../services/RemoteSessionLiveViewService';
import { LiveViewMode } from '../services/LiveViewTypes';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import {
  RemoteSessionPipService,
  RemoteSessionPipRestoreTarget,
  RemoteSessionPipSurface
} from '../services/RemoteSessionPipService';
import {
  RemoteSessionPipContentSize,
  resolveRemoteSessionPipContentSize,
  shouldPrepareRemoteSessionPip
} from '../services/RemoteSessionPipLifecyclePolicy';
import {
  RemoteSessionServiceLease,
  cloneRemoteSessionServiceLease,
  remoteSessionServiceLeaseEquals
} from '../services/RemoteSessionServiceLeasePolicy';
import {
  MoonlightNetworkBinding,
  moonlightNetIdIsValid,
  moonlightNetworkCallbackSessionId,
  moonlightNetworkAvailableMatchesDefault,
  moonlightNetworkLostMatches,
  shouldResumeMoonlightInputAfterNetworkAvailable
} from '../services/MoonlightNetworkHandlePolicy';
import {
  MoonlightHostLocalView,
  MoonlightLocalViewService
} from '../services/MoonlightLocalViewService';
import {
  MoonlightReconnectDecision,
  MoonlightReconnectWindow,
  createMoonlightReconnectWindow,
  moonlightReconnectAfterFailure,
  moonlightReconnectAttemptTimeoutMs,
  moonlightReconnectDecision,
  moonlightReconnectWindowIsCurrent
} from '../services/MoonlightReconnectPolicy';
import {
  MoonlightRuntimeOwnerTokenAllocator,
  moonlightLaunchConfiguration,
  moonlightNetworkSafeBitrateKbps,
  moonlightScaledDefaultBitrateKbps,
  moonlightRuntimeContext,
  moonlightSelectedHostAddress,
  moonlightWifiReceiveLinkSpeedMbps
} from '../services/MoonlightRuntimeContextFactory';
import { RemoteSessionWindowCoordinator } from '../services/RemoteSessionWindowCoordinator';
import {
  MoonlightSessionRecoveryRuntime
} from '../services/MoonlightSessionRecoveryRuntime';
import {
  MoonlightSessionRecoveryTerminalAction
} from '../services/MoonlightSessionRecoveryPolicy';
import {
  REMOTE_IME_PREVIEW_ENABLED,
  RemoteImeSelectionAction,
  createRemoteImeShadow,
  resolveRemoteImeDelete,
  resolveRemoteImeSelection,
  shouldAcceptRemoteImeTextChange,
  shouldRecenterRemoteImeShadow
} from '../services/RemoteImeSessionPolicy';
import {
  RemoteImeCommand,
  RemoteImeCommandKind,
  RemoteImeCommandQueue
} from '../services/RemoteImeCommandQueue';
import {
  MoonlightImeKeyStroke,
  moonlightImeAsciiKeyStroke
} from '../services/MoonlightImeTextInputPolicy';
import {
  MoonlightHardwareDecoderCapability,
  moonlightDecoderCapability,
  probeMoonlightHardwareDecoderCapabilities
} from '../services/MoonlightVideoCapabilityService';
import { normalizeRendererViewportToSurface } from
  '../services/RemoteSurfaceTransformPolicy';
import { shouldAcceptRendererViewportSnapshot } from
  '../services/RemoteRendererViewportPolicy';
import {
  mapPhysicalKeyForRemoteLayout,
  RemoteKeyboardLayout,
  remoteKeyboardLayoutDescription,
  shouldChoosePhysicalKeyboardLayout,
  mapPhysicalKeyForRemote
} from '../services/RemotePhysicalKeyboardPolicy';
import { isAmbiguousSystemKeyCode, isHarmonySystemKeyEvent, keyCodeForLog, LocalFullscreenKeyGate } from '../services/HarmonySystemKeyPolicy';
import { LocalKeyboardKindService } from '../services/LocalKeyboardKindService';
import {
  shouldHideSystemPointerForEmbeddedRemoteCursor,
  shouldWakeEmbeddedMacRemoteCursor
} from '../services/RemotePointerModePolicy';
import { t } from '../services/i18n/I18nService';

const MOONLIGHT_KEYCODE_DPAD_LEFT = 2014;
const MOONLIGHT_KEYCODE_DPAD_RIGHT = 2015;
const MOONLIGHT_KEYCODE_ENTER = 2054;
const MOONLIGHT_KEYCODE_DEL = 2055;
const MOONLIGHT_KEYCODE_FORWARD_DEL = 2071;
const MOONLIGHT_KEYCODE_SHIFT_LEFT = 2047;
const MOONLIGHT_IME_SELECTION_ACK_TIMEOUT_MS = 600;
const MOONLIGHT_IME_COMMAND_RETRY_MS = 50;
const MOONLIGHT_DIAGNOSTICS_POLL_MS = 250;
// With the HUD closed the sampler only feeds stall detection; sampling it at
// 1 Hz keeps the synchronous NAPI snapshot off the UI thread's hot path.
const MOONLIGHT_CONTROLLER_MENU_HOLD_MS: number = 1500;
const MOONLIGHT_SURFACE_LEAVE_DELAY_MS: number = 120;

/** 12:05, or 1:02:05 past an hour. */
function moonlightDurationLabel(totalSeconds: number): string {
  const two = (value: number): string => value.toString().padStart(2, '0');
  const hours: number = Math.floor(totalSeconds / 3600);
  const rest: string = two(Math.floor(totalSeconds / 60) % 60) + ':' + two(totalSeconds % 60);
  return hours > 0 ? hours.toString() + ':' + rest : rest;
}

const MOONLIGHT_DIAGNOSTICS_IDLE_POLL_MS = 1000;
const MOONLIGHT_DIAGNOSTICS_NEW_SAMPLE_WEIGHT = 0.65;
// Keep virtual-trackpad travel stable across phone and Pad sizes. The scale is
// derived from the whole reference-plane area below, so X/Y always retain the
// same gain instead of feeling different when the viewport aspect ratio does.
const MOONLIGHT_TRACKPAD_REFERENCE_WIDTH = 1280;
const MOONLIGHT_TRACKPAD_REFERENCE_HEIGHT = 720;
const MOONLIGHT_TRACKPAD_MAX_LOCAL_STEP_RATIO = 0.75;
const MOONLIGHT_TRACKPAD_MAX_LOCAL_STEP_VP = 420;
// ArkUI can report touch motion faster than the streamed desktop can present
// it. Dispatch at most once per 60 Hz presentation interval and preserve the
// complete accumulated delta. This avoids starving decoder presentation with
// synchronous NAPI calls while keeping pointer/button ordering deterministic.
const MOONLIGHT_TRACKPAD_WIRE_INTERVAL_MS = 16;
const MOONLIGHT_RENDERER_VIEWPORT_CACHE_MS = 250;
const MOONLIGHT_MAC_CURSOR_WAKE_MIN_INTERVAL_MS = 250;

const EMPTY_MOONLIGHT_DIAGNOSTICS: MoonlightDiagnosticsSnapshot = {
  available: false, transportReady: false, videoReady: false, audioReady: false,
  inputReady: false, fps: -1, latencyMs: -1, bitrateKbps: -1,
  configuredBitrateKbps: -1, packetLossPercent: -1, codec: '', width: 0, height: 0,
  targetFps: -1, acceptedVideoFrames: 0, droppedVideoFrames: 0,
  decoderQueueDepth: -1,
  decodeP50Us: -1, decodeP95Us: -1, renderP50Us: -1, renderP95Us: -1,
  codecLatencyMs: -1, codecLatencyMaxMs: -1, surfaceUpdateFailures: 0,
  surfaceCoalescedNotifications: 0, acceptedAudioPackets: 0,
  rejectedAudioPackets: 0, audioBytes: 0, audioUnderruns: -1,
  inputAccepted: 0, inputDrops: -1, presentedFrames: 0, videoBytes: 0,
  ingressAgeMs: -1, presentationAgeMs: -1, stalled: false
};

class MoonlightStreamXComponentController extends XComponentController {
  onSurface: (surfaceId: string) => void = (_surfaceId: string): void => {};
  onSurfaceDetached: (surfaceId: string) => void = (_surfaceId: string): void => {};
  onSurfaceCreated(surfaceId: string): void { this.onSurface(surfaceId); }
  onSurfaceDestroyed(surfaceId: string): void { this.onSurfaceDetached(surfaceId); }
}

type MoonlightSessionSheetMode = 'none' | 'control' | 'controller' | 'stop' | 'hostScope' | 'resolution';
type MoonlightPointerAction = 'relative' | 'absolute' | 'absoluteButton' | 'button' | 'scroll';
type MoonlightTouchPhase = 'down' | 'move' | 'up' | 'cancel';
type MoonlightInputLifecycleReason = 'overlay_opened' | 'control_mode_changed' |
  'display_rotated' | 'focus_lost' | 'pip_entered' | 'backgrounded' |
  'surface_detached' | 'reconnect_started';

interface MoonlightPointerInputRequest {
  launchKey: MoonlightNativeRequestKey;
  action: MoonlightPointerAction;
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

interface MoonlightPhysicalPointerGeometry {
  contentLeft: number;
  contentTop: number;
  contentWidth: number;
  contentHeight: number;
  referenceWidth: number;
  referenceHeight: number;
  signature: string;
}

interface MoonlightTouchPoint {
  x: number;
  y: number;
}

/** Monotonic milliseconds for the remote text input session's timing. */
function remoteTextNow(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
}

@Entry
@Component
struct MoonlightStreamPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') @Watch('onGlassThemeChange') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  private onGlassThemeChange(): void { this.sessionChrome.applyTheme(); }
  @Provide('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageLink('virtualMouseStyleMoonlight') @Watch('onVirtualMouseStyleChanged')
  virtualMouseStyle: string = 'arrow';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') isPadDevice: boolean = false;
  @StorageLink(HARMONY_SHORTCUT_BLOCKING_STORAGE_KEY)
  @Watch('onHarmonyShortcutBlockingChange')
  harmonyShortcutBlockingEncoded: string = '';
  /** Volume and media keys go to the remote (off: they keep controlling this device). */
  @StorageLink(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY)
  @Watch('onHarmonyShortcutBlockingChange')
  harmonyVolumeKeyForward: boolean = HARMONY_VOLUME_KEY_FORWARD_DEFAULT;
  private localFullscreenKey: LocalFullscreenKeyGate = new LocalFullscreenKeyGate();
  @StorageProp('liveViewEnabled') liveViewEnabled: boolean = true;
  @StorageProp('liveViewMode') liveViewMode: number = 1;
  /** 滚轮, 手势缩放 and 触控板单指手势: per host (host-follow, M7), filled by applyMoonlightHostSettings. */
  @State moonlightReverseWheel: boolean = false;
  /** Per-axis carried scroll fractions (RemoteScrollPolicy). */
  private moonlightScrollStateV: RemoteScrollState = resetRemoteScrollState();
  private moonlightScrollStateH: RemoteScrollState = resetRemoteScrollState();
  /** Percent; the default is 设置 › 显示与交互 › 远程滚轮 › Moonlight 速度. */
  @State moonlightWheelSpeed: number = 100;
  /**
   * 会话设置跟随主机 (plan 2026-12-09 §9.11): these take this host's value when the page starts
   * (applyMoonlightHostSettings); a change here is kept for this host (setMoonlightHostSetting), never the default.
   */
  @State moonlightTouchpadSpeed: number = 1.0;
  @State moonlightHostScopeOverridden: string[] = [];
  /** The summary also lists a window chrome choice, which is never counted. */
  @State moonlightHostScopeExtra: boolean = false;
  @State touchpadGestureSchemeValue: string = DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  @State @Watch('onMoonlightPinchZoomSettingChange')
  moonlightPinchZoomEnabled: boolean = false;
  @StorageLink(MOONLIGHT_PORTRAIT_DISPLAY_ENABLED_KEY)
  moonlightPortraitDisplayEnabled: boolean = false;
  @State moonlightPortraitDisplayMode: string = 'default';
  @StorageLink(REMOTE_PORTRAIT_SIDEBAR_HEIGHT_MODE_KEY)
  remotePortraitSidebarHeightMode: RemotePortraitSidebarHeightMode = 'auto';
  @StorageProp(REMOTE_KEYBOARD_AUTO_OPEN_POLICY_KEY) @Watch('onMoonlightKeyboardBehaviorChanged')
  remoteKeyboardAutoPolicy: RemoteKeyboardAutoOpenPolicy = 'off';
  @StorageProp(REMOTE_KEYBOARD_INPUT_INTENT_KEY) @Watch('onMoonlightKeyboardBehaviorChanged')
  remoteKeyboardInputIntent: RemoteKeyboardInputIntent = 'automatic';
  @StorageProp(REMOTE_KEYBOARD_AVOIDANCE_ENABLED_KEY) @Watch('onMoonlightKeyboardBehaviorChanged')
  remoteKeyboardAvoidanceEnabled: boolean = true;
  @StorageProp(REMOTE_KEYBOARD_PLACEMENT_KEY) @Watch('onMoonlightKeyboardBehaviorChanged')
  remoteKeyboardPlacement: RemoteKeyboardPlacement = 'nearKeyboard';
  @StorageProp(REMOTE_KEYBOARD_GAP_KEY) @Watch('onMoonlightKeyboardBehaviorChanged')
  remoteKeyboardGapVp: number = 16;
  @StorageLink(REMOTE_PORTRAIT_DISPLAY_REVISION_KEY) @Watch('onMoonlightPortraitDisplayPreferenceChange')
  moonlightPortraitDisplayRevision: number = 0;
  @StorageLink(REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY)
  @Watch('onMoonlightSessionControlBarVisibilityChanged')
  sessionControlBarHiddenMoonlight: boolean = false;
  @StorageLink(REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY)
  @Watch('onMoonlightQuickExitDisabledChanged')
  remoteSessionQuickExitDisabled: boolean = false;
  @StorageLink('remoteDesktopBgFlag') @Watch('onRemoteDesktopBgFlagChange')
  appBackgroundSignal: boolean = false;
  @LocalStorageLink('sessionWindowBackground') @Watch('onSessionWindowBackgroundChange')
  sessionWindowBackground: boolean = false;
  @State appInBackground: boolean = false;
  @State hostId: string = '';
  @State appId: string = '';
  @State streamHostLabel: string = '';
  @State streamAppLabel: string = '';
  @State phase: MoonlightSessionPhase = 'failed';
  @State errorCode: MoonlightSessionErrorCode = 'internal';
  @State degradationReasons: string[] = [];
  @State elapsedMs: number = 0;
  /** How long the picture has been up, refreshed only while 控制中心 shows it; elapsedMs stops at the first frame. */
  @State streamSeconds: number = 0;
  private streamStartedAtMs: number = 0;
  @State @Watch('onFirstFrameSeenChange') firstFrameSeen: boolean = false;
  /** 画面过渡动画: the renderer that stays black until the first streamed picture, then reveals it. */
  private frameRevealHeldHandle: number = -1;
  private frameRevealWanted: boolean = false;
  @State inputReady: boolean = false;
  @State controllerReady: boolean = false;
  @State physicalControllerPathReady: boolean = false;
  @State audioReady: boolean = false;
  @State showConnectStage: boolean = true;
  @State @Watch('onHarmonyShortcutInputOwnerChange') showSessionSheet: boolean = false;
  /** The Pad and phone rail: put away or out, and the two small cards its buttons open. */
  @State private railCollapsed: boolean = false;
  // PC: the session bar in place of the window's title bar, mirrored from the controller.
  @State private chromeCustomTitle: boolean = false;
  @State private chromeFullscreen: boolean = false;
  @State private chromeShown: boolean = false;
  @State private chromePinned: boolean = false;
  @State private chromeButtonsInset: number = 0;
  @State private chromeMode: SessionWindowChromeMode = defaultSessionWindowChromeMode();
  @State private chromeHandleWake: number = 0;
  @State private chromeModeHostOwn: boolean = false;
  /** 窗口与会话栏: from the bar's 更多 menu, or Ctrl+Alt+B. */
  @State private chromePickerOpen: boolean = false;
  private chromePickerKeyHeld: boolean = false;
  /** 仅系统三键: the system's buttons are out of the top-right corner. */
  @State private chromeCornerShown: boolean = false;
  @State private chromeCornerButtonsWidth: number = 140;
  private chromeCorner: SessionChromeCornerButtons = new SessionChromeCornerButtons((): void => {
    this.chromeCornerShown = this.chromeCorner.shown;
    if (this.chromeCornerShown) {
      setTimeout((): void => {
        const width: number = RemoteSessionWindowCoordinator.getInstance().titleButtonsWidth(this.sessionWindowId);
        if (width > 0) { this.chromeCornerButtonsWidth = width; }
      }, 120);
    }
  });
  @StorageProp(SESSION_WINDOW_CORNER_BUTTONS_STORAGE_KEY) @Watch('syncSessionChromeCorner')
  sessionChromeCornerSetting: string = '';
  /** 会话工具栏 settings this page reads live. */
  @StorageProp(SESSION_RAIL_SIDE_KEY) sessionRailSideSetting: string = 'right';
  @StorageProp(SESSION_RAIL_DRAGGED_SIDE_KEY) sessionRailDraggedSide: string = '';
  @StorageProp(SESSION_TOOLBAR_BUTTONS_KEY) sessionToolbarButtons: string = '';
  @StorageProp(SESSION_PC_HANDLE_KEY) sessionPcHandleSetting: string = 'dim';
  @StorageProp(SESSION_PC_PICKER_SHORTCUT_KEY) sessionPickerShortcutSetting: string = 'ctrlAltB';
  @StorageProp(SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY) @Watch('onSessionChromeDefaultChange')
  sessionChromeDefaultEncoded: string = '';
  private sessionChrome: SessionChromeController = new SessionChromeController((): void => {
    this.chromeCustomTitle = this.sessionChrome.customTitle;
    this.chromeMode = this.sessionChrome.mode;
    this.chromeHandleWake = this.sessionChrome.handleWake;
    if (!this.sessionChrome.customTitle) { this.chromePickerOpen = false; }
    this.syncSessionChromeCorner();
    this.chromeFullscreen = this.sessionChrome.fullscreen;
    this.chromeShown = this.sessionChrome.shown;
    this.chromePinned = this.sessionChrome.pinned;
    this.chromeButtonsInset = this.sessionChrome.buttonsInset;
  }, (): boolean => this.showSessionSheet && (this.sheetMode === 'control' || this.sheetMode === 'resolution' || this.sheetMode === 'controller'));
  @State private railKeyboardMenuOpen: boolean = false;
  @State private railControlTabsOpen: boolean = false;
  @State sheetMode: MoonlightSessionSheetMode = 'none';
  @State pendingSheetMode: MoonlightSessionSheetMode = 'none';
  @State controlMode: MoonlightControlMode = 'adaptive';
  /** Bumped when a control-mode change is not made (键鼠 without a layout picked): the control center's slider goes back. */
  @State controlModeRefusals: number = 0;
  @State adaptiveControlMode: MoonlightResolvedControlMode = 'trackpad';
  @State @Watch('onHarmonyShortcutInputOwnerChange') showController: boolean = false;
  @State controllerEditing: boolean = false;
  @State @Watch('onHarmonyShortcutInputOwnerChange') showModifierPanel: boolean = false;
  @State @Watch('onHarmonyShortcutInputOwnerChange') showShortcutPanel: boolean = false;
  @State modifierPanelX: number = 8;
  @State modifierPanelY: number = 62;
  @State shortcutPanelX: number = 8;
  @State shortcutPanelY: number = 62;
  @State modifierPanelWidth: number = 320;
  @State modifierPanelHeight: number = 430;
  @State shortcutPanelWidth: number = 320;
  @State shortcutPanelHeight: number = 430;
  @State remoteCustomShortcuts: Array<RemoteCustomShortcut> = [];
  @State @Watch('onHarmonyShortcutInputOwnerChange') keyboardOpen: boolean = false;
  @State keyboardText: string = '';
  @State diagnosticsVisible: boolean = false;
  @State diagnosticsExpanded: boolean = false;
  @State private moonlightDesktopFlipMode: MoonlightDesktopFlipMode = 'reset';
  @State diagnosticsX: number = 18;
  @State diagnosticsY: number = 18;
  @State diagnosticsSnapshot: MoonlightDiagnosticsSnapshot = EMPTY_MOONLIGHT_DIAGNOSTICS;
  // ArkUI reliably observes this primitive even on platform revisions where
  // an interface-typed @Prop object can retain its first rendered value.
  // Advancing it with every native sample keeps every HUD metric live without
  // requiring a collapse/expand reconstruction.
  @State diagnosticsSampleEpoch: number = 0;
  @State ctrlLatch: string = 'off';
  @State altLatch: string = 'off';
  @State shiftLatch: string = 'off';
  @State winLatch: string = 'off';
  @State fnLayer: boolean = false;
  @State inputFlushCount: number = 0;
  @State surfaceRecovering: boolean = false;
  @State pipPrepared: boolean = false;
  @State terminationBusy: boolean = false;
  @State trackpadCursorOverlayState: RemoteCursorOverlayState =
    new RemoteCursorOverlayState();
  private sessionViewVisibilityGeneration: number = 0;
  private sessionCoordinator: MoonlightSessionCoordinator =
    MoonlightSessionCoordinator.getInstance();
  // getUniqueId() returns -1 until the component node exists. Capture the
  // @Entry page ID from lifecycle/runtime code instead of a field initializer
  // so PiP can restore this exact stream route.
  private pipRestorePageId: number = -1;
  private readonly hostService: MoonlightHostService = new MoonlightHostService();
  private readonly localViewService: MoonlightLocalViewService =
    new MoonlightLocalViewService(CloudStore.getInstance());
  private readonly recoveryRuntime: MoonlightSessionRecoveryRuntime =
    MoonlightSessionRecoveryRuntime.getInstance();
  private readonly desktopFlipStore: MoonlightDesktopFlipStore =
    new MoonlightDesktopFlipStore();
  private readonly harmonyShortcutCapture: HarmonyShortcutCaptureService =
    HarmonyShortcutCaptureService.getInstance();
  private readonly harmonyShortcutCaptureOwner: string =
    this.harmonyShortcutCapture.createOwner('moonlight');
  private harmonyShortcutWindow: window.Window | null = null;
  private harmonyShortcutWindowStatusCallback:
    ((status: window.WindowStatusType) => void) | null = null;
  private harmonyShortcutWindowEventCallback:
    ((event: window.WindowEventType) => void) | null = null;
  private harmonyShortcutWindowListenerGeneration: number = 0;
  private harmonyShortcutWindowMinimized: boolean = true;
  private harmonyShortcutWindowActive: boolean = false;
  private harmonyShortcutWindowFocusKnown: boolean = false;
  private accountScopeUnsubscribe: (() => void) | null = null;
  private snapshotUnsubscribe: (() => void) | null = null;
  private pageActive: boolean = false;
  private sessionViewVisible: boolean = false;
  private presentationRepairAttempts: number = 0;
  private presentationRepairTimer: number = -1;
  private sessionGeneration: number = 0;
  private appliedTouchModeSessionGeneration: number = 0;
  private sessionStartedAtMs: number = 0;
  /** 虚拟组网 (backend W12): this page's hold on the host's route; resume, reconnect and quit go through it. */
  private elapsedTimer: number = -1;
  private sheetReopenGeneration: number = 0;
  private sheetReopenTimer: number = -1;
  private readonly xcId: string = 'MoonlightStreamSurface';
  private readonly xComponentController: MoonlightStreamXComponentController =
    new MoonlightStreamXComponentController();
  private readonly keyboardController: TextAreaController = new TextAreaController();
  private readonly keyboardCommandQueue: RemoteImeCommandQueue = new RemoteImeCommandQueue();
  private keyboardImeGeneration: number = 0;
  private keyboardImeActive: boolean = false;
  private keyboardImeEditingObserved: boolean = false;
  private keyboardSyncedCaret: number = 0;
  private keyboardExpectedStart: number = -1;
  private keyboardExpectedEnd: number = -1;
  private keyboardProgrammaticSelection: boolean = false;
  private keyboardInitialSelectionPending: boolean = false;
  private keyboardSelectionAckTimer: number = -1;
  private keyboardCommandPumpTimer: number = -1;
  private virtualKeyboardFocusTimer: number = -1;
  private keyboardAutoOpenTimer: number = -1;
  private remoteTextInput: RemoteTextInputSession = new RemoteTextInputSession();
  private remoteTextClickSequence: number = 0;
  private keyboardWindowRect: RemoteInputRect = { x: 0, y: 0, width: 0, height: 0 };
  private keyboardAvoidAreaCallback: ((data: window.AvoidAreaOptions) => void) | null = null;
  // Fullscreen PC windows overlay a hover title/dock strip at the top edge; the
  // session top bar must start below it (same rule RDP/VNC use).
  @State moonlightSystemTopVp: number = 0;
  @State private keyboardCanvasOffsetY: number = 0;
  private keyboardAvoidanceInitial: boolean = true;
  private keyboardFocusBarrier: RemoteImeFocusBarrier = new RemoteImeFocusBarrier();
  // Candidate (preview) text the IME is composing in the helper; 0 when nothing is pending.
  private keyboardPreviewUnits: number = 0;
  private keyboardHardwareKeys: RemoteHardwareKeyLease = new RemoteHardwareKeyLease();
  private keyboardRetiredKeyOwner: string = '';
  private textHelperDesktopBinding: string = '';
  private textHelperEditable: boolean = true;
  private textHelperInputOwner: RemoteTextOwner | null = null;
  private textHelperHadExactFocus: boolean = false;
  private textHelperKnownNonEditable: boolean = false;

  @State private keyboardEditorEpoch: number = 1;
  private keyboardCanvasTransformPending: boolean = false;
  private keyboardAvoidModeBeforeRemoteOpen: KeyboardAvoidMode | null = null;
  private keyboardAvoidModeOverrideApplied: boolean = false;
  private keyboardAvoidModeLeaseOwner: number = RemoteKeyboardAvoidModeLease.owner();
  private keyboardAvoidModeLeaseWindow: string = '';
  private physicalKeyboardFocusTimer: number = -1;
  private physicalKeyboardProxyFocused: boolean = false;
  private customShortcutSequence: number = 0;
  private diagnosticsTimer: number = -1;
  private controllerMenuComboUsed: boolean = false;
  private controllerCapabilitiesLogged: boolean = false;
  private padInputDeviceIds: Array<number> = [];
  private lookedUpInputDeviceIds: Array<number> = [];
  @State private pads: MoonlightPad[] = [];
  @State private padSettings: MoonlightPadSettings = defaultMoonlightPadSettings();
  private padRumble: MoonlightPadRumble = new MoonlightPadRumble();
  private padsGeneration: number = 0;
  private onPadChange: (() => void) | null = null;
  private guideReleaseTimer: number = -1;
  private padMenuKeysHeld: Array<number> = [];
  private padMenuHoldTimer: number = -1;
  private diagnosticsPreviousSampleMs: number = 0;
  private diagnosticsPreviousPresentedFrames: number = 0;
  private diagnosticsPreviousVideoBytes: number = 0;
  private diagnosticsLastPresentedProgressSampleMs: number = 0;
  private diagnosticsLastIngressProgressSampleMs: number = 0;
  private diagnosticsSmoothedFps: number = -1;
  private diagnosticsSmoothedBitrateKbps: number = -1;
  private diagnosticsLatestSnapshot: MoonlightDiagnosticsSnapshot =
    EMPTY_MOONLIGHT_DIAGNOSTICS;
  private pendingDisappearDecisionTimer: number = -1;
  private disappearDecisionGeneration: number = 0;
  private routeExitAfterSheetDisappear: boolean = false;
  private launchKey: MoonlightNativeRequestKey = { requestId: 0, generation: 0, ownerToken: 0 };
  private serverUuid: string = '';
  private numericAppId: number = 0;
  private hostAddress: string = '';
  private surfaceId: string = '';
  private pageSurfaceId: string = '';
  private pipSurfaceId: string = '';
  private surfaceWidthPx: number = 1920;
  private surfaceHeightPx: number = 1080;
  @State private surfaceWidthVp: number = 1;
  @State private surfaceHeightVp: number = 1;
  @State orientationApplied: boolean = false;
  private orientationRequestGeneration: number = 0;
  private moonlightSystemBarRequestId: number = 0;
  private moonlightSystemBarsHidden: boolean = false;
  private moonlightSystemBarUpdate: Promise<void> = Promise.resolve();
  private moonlightSystemPointerVisible: boolean | null = null;
  private moonlightSurfaceLeaveTimer: number = -1;
  private moonlightRemoteSurfaceHovered: boolean = false;
  private moonlightToolbarLocalPointerHovered: boolean = false;
  private moonlightMacCursorWakePending: boolean = false;
  private moonlightMacCursorLastWakeAttemptAtMs: number = 0;
  @State private physicalKeyboardLayout: RemoteKeyboardLayout = RemoteKeyboardLayout.WINDOWS;
  @State private physicalKeyboardLayoutConfirmed: boolean = false;
  private physicalKeyboardLayoutPromptVisible: boolean = false;
  @State private keyboardTypeCardVisible: boolean = false;
  private keyboardTypeChoice: ((layout: RemoteKeyboardLayout) => void) | null = null;
  private keyboardTypeDismissed: (() => void) | null = null;
  private surfaceLayoutReady: boolean = false;
  private rendererSurfaceWidthPx: number = 0;
  private rendererSurfaceHeightPx: number = 0;
  private streamWidth: number = 1920;
  private streamHeight: number = 1080;
  private requestedBitrateKbps: number = 20000;
  private configuredBitrateKbps: number = 20000;
  private wifiReceiveLinkSpeedMbps: number = 0;
  private effectiveSettingsEncoded: string = '';
  private effectiveSettings: MoonlightSettings = defaultMoonlightSettings();
  private routeOwnerScopeFingerprint: string = '';
  private routeAccountGeneration: number = 0;
  private routeInstallationId: string = '';
  private routeStoreInstanceId: number = 0;
  private recoverySessionId: string = '';
  private resetRemoteInputBeforeAdmission: boolean = false;
  private recoveryBound: boolean = false;
  private routeOwnerValidated: boolean = false;
  private launchOwnerDisposed: boolean = false;
  private geometryGeneration: number = 1;
  private physicalPointerGeometryCache: MoonlightPhysicalPointerGeometry | null = null;
  private physicalPointerGeometryHandle: number = -1;
  private physicalPointerGeometryReadAtMs: number = 0;
  private physicalPointerGeometrySignature: string = '';
  private moonlightRendererCanvasTransformPendingVersion: number = 0;
  private physicalMouseObservedEvents: number = 0;
  private hitMapGeneration: number = 1;
  private trackpadVisualTouches: Map<number, MoonlightTouchPoint> =
    new Map<number, MoonlightTouchPoint>();
  private trackpadCursorX: number = 0;
  private trackpadCursorY: number = 0;
  private trackpadCursorInitialized: boolean = false;
  private trackpadCursorRevision: number = 0;
  private trackpadGestureStartedAtMs: number = 0;
  private trackpadGestureMaximumTravel: number = 0;
  private trackpadPeakContactCount: number = 0;
  private trackpadGestureMoved: boolean = false;
  private trackpadDragActive: boolean = false;
  /** Tap-then-drag: when/where the last one-finger tap lifted, and whether this press may turn into a drag. */
  private trackpadLastTapUpMs: number = 0;
  private trackpadLastTapLocalX: number = 0;
  private trackpadLastTapLocalY: number = 0;
  private trackpadStartLocalX: number = 0;
  private trackpadStartLocalY: number = 0;
  private trackpadTapDragArmed: boolean = false;
  /** Single-finger hold & scroll state (mirrors RemoteDesktop.ets touchpad schemes). */
  private trackpadHoldTimer: number = -1;
  private trackpadHoldArmed: boolean = false;
  private trackpadHoldScrolling: boolean = false;
  private trackpadEdgeScrolling: boolean = false;
  private trackpadGestureDone: boolean = false;
  /** Three fingers: where they landed, and whether they have moved far enough to scroll (a still tap middle-clicks). */
  private trackpadThreeStartX: number = 0;
  private trackpadThreeStartY: number = 0;
  private trackpadThreeScrollActive: boolean = false;
  /** Release velocity of this gesture's scroll, and the momentum it started. */
  private trackpadScrollVelocity: ScrollVelocityTracker = resetScrollVelocityTracker();
  private trackpadScrolledThisGesture: boolean = false;
  private trackpadScrollMomentum: ScrollMomentumState = idleScrollMomentum();
  private trackpadScrollMomentumTimer: number = -1;
  private trackpadScrollMomentumLastMs: number = 0;
  private trackpadScrollCentroidX: number = 0;
  private trackpadScrollCentroidY: number = 0;
  private trackpadScrollCentroidValid: boolean = false;
  private trackpadCurveState: TouchpadPointerCurveState =
    resetTouchpadPointerCurveState();
  private trackpadLocalAcceptedEvents: number = 0;
  private trackpadLocalRejectedEvents: number = 0;
  private trackpadPendingDeltaX: number = 0;
  private trackpadPendingDeltaY: number = 0;
  private trackpadPointerFlushTimer: number = -1;
  private trackpadLastPointerDispatchMs: number = 0;
  private moonlightCanvasTransform: CanvasTransform =
    { scale: 1, panX: 0, panY: 0, rotation: 0 };
  private moonlightCanvasViewportSnapshot: CanvasViewport | null = null;
  private moonlightCanvasTransformInitialized: boolean = false;
  @State private moonlightCanvasTransformModified: boolean = false;
  private moonlightVisualFlipX: boolean = false;
  private moonlightVisualFlipY: boolean = false;
  private moonlightControlFlipX: boolean = false;
  private moonlightControlFlipY: boolean = false;
  private moonlightTwoFingerState: CanvasTwoFingerState = idleCanvasTwoFingerState();
  private moonlightTwoFingerSequence: number = 0;
  private moonlightTwoFingerSuppressedUntilRelease: boolean = false;
  private moonlightCanvasPinchActive: boolean = false;
  private moonlightCanvasPinchLastScale: number = 1;
  private moonlightCanvasPinchLastCenterX: number = 0;
  private moonlightCanvasPinchLastCenterY: number = 0;
  private moonlightPhysicalPointerFollowArmed: boolean = false;
  private moonlightPhysicalPointerFollowTimer: number = -1;
  private moonlightPhysicalPointerFollowX: number = 0;
  private moonlightPhysicalPointerFollowY: number = 0;
  private moonlightPhysicalMouseButtonDown: boolean = false;
  private moonlightPhysicalMouseButtonsDown: Array<number> = [];
  private inputSuspended: boolean = false;
  private inputSuspensionAppliedOwnerToken: number = 0;
  private rendererHandle: number = -1;
  private streamStartAttempted: boolean = false;
  private surfacePollTimer: number = -1;
  private surfaceRecoveryTimer: number = -1;
  private surfaceRecoveryGeneration: number = 0;
  private sessionReserved: boolean = false;
  private routeTerminated: boolean = false;
  private modifierPanelUserPositioned: boolean = false;
  private shortcutPanelUserPositioned: boolean = false;
  private nativeSurfaceAttached: boolean = false;
  private reservedOwnerScopeId: string = '';
  private reservedAccountGeneration: number = 0;
  private nativeRuntimeAvailable: boolean = false;
  private nativeHostControlReady: boolean = false;
  private nativeStreamingTransportReady: boolean = false;
  private surfaceSuspended: boolean = false;
  private nativeSessionId: number = -1;
  private sessionWindowId: string = '';
  private audioPausedForBackground: boolean = false;
  private backgroundTaskStarted: boolean = false;
  private backgroundTaskGeneration: number = 0;
  /** The member of the stream a reconnect replaced; kept until the new stream holds its own task. */
  private retiredBackgroundSessionId: number = -1;
  /**
   * The native session the streaming snapshot already asked for a task. Snapshots arrive often; a
   * refused or suspended task is the coordinator's to retry (foreground return), not every snapshot's.
   */
  private snapshotTaskSessionId: number = -1;
  private liveViewStarted: boolean = false;
  private pipPrepareInFlight: boolean = false;
  private pipTransferInProgress: boolean = false;
  @State private renderPreservedInPip: boolean = false;
  private pipLifecycleGeneration: number = 0;
  private foregroundRestoreInProgress: boolean = false;
  private pipRestoreTimer: number = -1;
  private pipRestoreAttempt: number = 0;
  private networkConnection: connection.NetConnection | null = null;
  private networkMonitorRegistered: boolean = false;
  private networkAvailable: boolean = true;
  private networkBinding: MoonlightNetworkBinding = {
    ownerToken: 0, nativeSessionId: -1, activeNetId: 0, unavailable: false
  };
  private presentationLease: RemoteSessionServiceLease | null = null;
  private presentationTeardown: Promise<boolean> = Promise.resolve(true);
  private presentationReleaseGeneration: number = 0;
  private presentationReleaseRetryTimer: number = -1;
  private presentationReleaseActive: boolean = false;
  private contextualGuideRetryTimer: number = -1;
  private reconnectWindow: MoonlightReconnectWindow | null = null;
  // A user-requested quality restart must reconnect even when automatic
  // reconnect is switched off in settings.
  private qualityRestartReconnect: boolean = false;
  /** Settings for the one automatic codec step down (AV1 -> HEVC -> H.264); '' when none is armed. */
  private codecFallbackEncoded: string = '';
  private reconnectTimer: number = -1;
  private reconnectGeneration: number = 0;
  private reconnectInFlight: boolean = false;
  private reconnectRuntimeLaunched: boolean = false;
  private requestedTerminalAction: MoonlightSessionRecoveryTerminalAction = 'none';
  private terminalRouteExitTimer: number = -1;
  private readonly networkAvailableCallback: Callback<connection.NetHandle> =
    (handle: connection.NetHandle): void => { this.onMoonlightNetworkAvailable(handle); };
  private readonly networkLostCallback: Callback<connection.NetHandle> =
    (handle: connection.NetHandle): void => { this.onMoonlightNetworkLost(handle); };
  private readonly networkUnavailableCallback: Callback<void> =
    (): void => { this.onMoonlightNetworkUnavailable(); };

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  /**
   * The connection stage is drawn by the page itself, above everything but the session bar. A panel that is up when
   * it begins goes away, so nothing can be operated over a picture that is not there.
   */
  private syncConnectStage(): void {
    if (!this.connectStageGateActive() || this.routeTerminated || !this.showSessionSheet) { return; }
    this.pendingSheetMode = 'none';
    this.sheetReopenGeneration += 1;
    this.cancelSheetReopen();
    this.showSessionSheet = false;
  }

  private connectStageGateActive(): boolean {
    return this.pageActive && this.showConnectStage;
  }

  private setConnectStageVisible(visible: boolean): void {
    this.showConnectStage = visible;
    this.syncConnectStage();
  }

  private setSurfaceRecovering(recovering: boolean): void {
    this.surfaceRecovering = recovering;
    this.publishTrackpadCursor();
  }

  private clearMoonlightContextualGuideRetry(): void {
    if (this.contextualGuideRetryTimer >= 0) {
      clearTimeout(this.contextualGuideRetryTimer);
      this.contextualGuideRetryTimer = -1;
    }
  }

  private moonlightContextualGuideSessionIdentity(): string {
    if (this.hostId.trim().length === 0 || this.appId.trim().length === 0 ||
      !Number.isSafeInteger(this.launchKey.requestId) || this.launchKey.requestId <= 0 ||
      !Number.isSafeInteger(this.launchKey.generation) || this.launchKey.generation <= 0 ||
      !Number.isSafeInteger(this.launchKey.ownerToken) || this.launchKey.ownerToken <= 0) {
      return '';
    }
    return 'moonlight|' + this.hostId.trim() + '|' + this.appId.trim() + '|' +
      this.launchKey.requestId.toString() + '|' + this.launchKey.generation.toString() + '|' +
      this.launchKey.ownerToken.toString();
  }

  private scheduleMoonlightContextualGuide(delayMs: number = 240): void {
    if (this.contextualGuideRetryTimer >= 0 || !this.pageActive || this.routeTerminated) { return; }
    this.contextualGuideRetryTimer = setTimeout((): void => {
      this.contextualGuideRetryTimer = -1;
      this.maybeShowMoonlightContextualGuide();
      const guide: SessionContextualGuide = sessionContextualGuide('moonlight',
        guideDeviceFor(this.isDesktopDevice, this.isPadDevice, this.breakpoint));
      const guideVisibility: GuideVisibilityService = GuideVisibilityService.getInstance();
      const alreadyShown: boolean = guideVisibility.wasShown(
        getContext(this) as common.Context, guide.storageKey);
      const shownInRuntimeSession: boolean = guideVisibility.wasShownInRuntimeSession(
        guide.storageKey, this.moonlightContextualGuideSessionIdentity());
      const ready: boolean = this.pageActive && !this.routeTerminated &&
        this.phase === 'streaming' && this.firstFrameSeen;
      if (shouldRetrySessionContextualGuide(
        ready, alreadyShown, guideVisibility.isAlwaysVisible(),
        shownInRuntimeSession) && !this.appInBackground) {
        // Keep only one retry alive while a transient Sheet, keyboard or
        // recovery overlay owns the visible session.
        this.scheduleMoonlightContextualGuide(800);
      }
    }, delayMs);
  }

  private maybeShowMoonlightContextualGuide(): void {
    const device: GuideDevice = guideDeviceFor(
      this.isDesktopDevice, this.isPadDevice, this.breakpoint);
    const guide: SessionContextualGuide = sessionContextualGuide('moonlight', device);
    const guideVisibility: GuideVisibilityService = GuideVisibilityService.getInstance();
    const sessionIdentity: string = this.moonlightContextualGuideSessionIdentity();
    const alreadyShown: boolean = guideVisibility.wasShown(
      getContext(this) as common.Context, guide.storageKey);
    const shownInRuntimeSession: boolean = guideVisibility.wasShownInRuntimeSession(
      guide.storageKey, sessionIdentity);
    const blockingOverlayVisible: boolean = this.showSessionSheet || this.showModifierPanel ||
      this.showShortcutPanel || this.showController || this.keyboardOpen || this.surfaceRecovering;
    if (!shouldShowSessionContextualGuide(
      this.pageActive && !this.appInBackground && !this.routeTerminated &&
        this.phase === 'streaming' && this.firstFrameSeen, alreadyShown,
      blockingOverlayVisible, guideVisibility.isAlwaysVisible(),
      shownInRuntimeSession)) {
      return;
    }
    try {
      this.getUIContext().getPromptAction().showToast({
        message: guide.message,
        duration: guide.durationMs
      });
      guideVisibility.markShownInRuntimeSession(guide.storageKey, sessionIdentity);
      guideVisibility.markShown(getContext(this) as common.Context, guide.storageKey);
    } catch (_) {}
  }

  private toolbarLayout(): MoonlightToolbarLayout {
    return moonlightToolbarLayout(this.isDesktopDevice, this.breakpoint, this.isPadDevice);
  }

  private trackpadInputSurfaceWidth(): number {
    // The overlay rail's transparent parent already passes unused hit regions
    // through to this surface. Keep the full viewport live so the collapsed
    // rail cannot leave a right-edge pointer/input dead strip.
    return moonlightRemoteInputSurfaceWidth(this.surfaceWidthVp);
  }

  private railItems(): Array<SessionRailItem> {
    const keyboardUp: boolean = this.keyboardOpen || this.keyboardImeActive || this.showModifierPanel ||
      this.showShortcutPanel;
    const items: Array<SessionRailItem> = [
      { id: 'panel', label: t('moonlight.moonlightstreampage.35cad0', undefined, '面板', this.i18nRevision), symbol: $r('sys.symbol.slider_horizontal_2'), danger: false,
        dotColor: this.firstFrameSeen ? '#30A46C' : '#E5A000' },
      { id: 'keyboard', label: t('moonlight.moonlightstreampage.e2766f', undefined, '键盘', this.i18nRevision), symbol: $r('sys.symbol.keyboard'), danger: false,
        dotColor: keyboardUp ? this.accentColor : '' },
      { id: 'control', label: this.toolbarControlModeLabel(), symbol: $r('sys.symbol.arrow_up_left'),
        danger: false, dotColor: '' },
      { id: 'controller', label: t('moonlight.moonlightstreampage.c1f191', undefined, '手柄', this.i18nRevision), symbol: $r('sys.symbol.gamecontroller_fill'), danger: false, dotColor: '' },
      { id: 'resolution', label: t('moonlight.moonlightcontrolcenter.cde9b5', undefined, '分辨率', this.i18nRevision), symbol: $r('sys.symbol.display'), danger: false, dotColor: '' }
    ];
    items.push({
      id: 'disconnect',
      label: this.terminationBusy ? t('moonlight.moonlightsessiontoolbar.abf8ad', undefined, '退出中', this.i18nRevision) : t('moonlight.moonlightsessiontoolbar.feecb1', undefined, '退出', this.i18nRevision),
      symbol: $r('sys.symbol.xmark_circle_fill'),
      danger: true,
      dotColor: ''
    });
    const arranged: Array<SessionRailItem> =
      arrangeSessionToolbarItems<SessionRailItem>('moonlight', 'rail', items, this.sessionToolbarButtons);
    return arranged;
  }

  /** The edge the phone/Pad rail is on, as 会话工具栏 says. */
  private sessionRailEdgeNow(): string {
    return sessionRailEdge(normalizeSessionRailSide(this.sessionRailSideSetting), this.sessionRailDraggedSide);
  }

  /** 跟随拖动: a rail dragged far enough across goes to the other edge, and stays there next time. */
  private onSessionRailDrag(offsetX: number): void {
    const edge: string = this.sessionRailEdgeNow();
    const next: string = sessionRailEdgeAfterDrag(normalizeSessionRailSide(this.sessionRailSideSetting), edge, offsetX);
    if (next !== edge) {
      SessionToolbarSettingsStore.getInstance().write(getContext(this) as common.Context,
        SESSION_RAIL_DRAGGED_SIDE_KEY, next);
    }
  }

  private runRailItem(id: string): void {
    this.railKeyboardMenuOpen = false;
    this.railControlTabsOpen = false;
    if (id === 'panel') {
      this.toolbarAction('more');
    } else if (id === 'keyboard') {
      this.railKeyboardMenuOpen = true;
    } else if (id === 'control') {
      this.railControlTabsOpen = true;
    } else if (id === 'controller') {
      this.toolbarAction('controller');
    } else if (id === 'resolution') {
      this.toolbarAction('resolution');
    } else if (id === 'disconnect') {
      this.toolbarAction('disconnect');
    }
  }

  private railKeyboardChoices(): Array<SessionMenuChoice> {
    const choices: Array<SessionMenuChoice> = [
      { id: 'system', title: t('moonlight.moonlightstreampage.c35a3f', undefined, '系统键盘'), detail: t('moonlight.moonlightstreampage.22f4ee', undefined, '输入法，适合打字和中文'), symbol: $r('sys.symbol.keyboard'),
        separated: false },
      { id: 'modifiers', title: t('moonlight.moonlightuipolicy.e86638', undefined, '组合键'), detail: t('moonlight.moonlightstreampage.a666f8', undefined, 'Ctrl+C、Alt+Tab、Win 等，一点即发'), symbol: $r('sys.symbol.bolt_fill'),
        separated: false }
    ];
    if (this.keyboardOpen || this.keyboardImeActive || this.showModifierPanel || this.showShortcutPanel) {
      choices.push({ id: 'close', title: t('moonlight.moonlightstreampage.0478ff', undefined, '收起键盘', this.i18nRevision), detail: t('moonlight.moonlightstreampage.c755b1', undefined, '关掉已打开的键盘和组合键', this.i18nRevision),
        symbol: $r('sys.symbol.chevron_down'), separated: true });
    }
    return choices;
  }

  private chooseRailKeyboard(id: string): void {
    this.railKeyboardMenuOpen = false;
    if (id === 'close') {
      this.closeMoonlightModifierSurfaces('rail-menu-close');
      if (this.keyboardOpen || this.keyboardImeActive) { this.dismissMoonlightKeyboard(); }
      return;
    }
    if (!this.inputReady) {
      appToast(t('moonlight.moonlightstreampage.cd91e6', undefined, '键盘输入通道尚未就绪', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (id === 'system') {
      this.closeMoonlightModifierSurfaces('rail-menu-system');
      if (!(this.keyboardOpen || this.keyboardImeActive)) { this.openMoonlightKeyboard(); }
    } else if (!(this.showModifierPanel || this.showShortcutPanel)) {
      this.toolbarAction('modifiers');
    }
  }

  private railControlTabIndex(): number {
    return this.controlMode === 'keyboardMouse' ? 1 : (this.controlMode === 'trackpad' ? 2 : 0);
  }

  private railControlDetail(): string {
    if (this.controlMode === 'keyboardMouse') { return t('moonlight.moonlightstreampage.00ca3f', undefined, '用外接键盘和鼠标操作，按键直接发到主机', this.i18nRevision); }
    if (this.controlMode === 'trackpad') { return t('moonlight.moonlightstreampage.2c73fe', undefined, '手指移动指针，轻点即点击，适合精确操作', this.i18nRevision); }
    return t('moonlight.moonlightstreampage.d264bc', undefined, '触屏时直接点，接上鼠标后自动改用鼠标', this.i18nRevision);
  }

  private chooseRailControl(index: number): void {
    const mode: MoonlightInputControlMode = index === 1 ? 'keyboardMouse' : (index === 2 ? 'trackpad' : 'adaptive');
    // Tapping 键鼠 again asks for the remote keyboard type again, as in the control center.
    if (mode !== this.controlMode || mode === 'keyboardMouse') { this.applyMoonlightControlMode(mode); }
  }

  private toolbarControlModeLabel(): string {
    if (this.controlMode === 'keyboardMouse') { return t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision); }
    if (this.controlMode === 'trackpad') { return t('moonlight.moonlightsessiontoolbar.d19ab1', undefined, '触控板', this.i18nRevision); }
    return t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision);
  }

  private applyConfiguredKeyboardTarget(target: MoonlightKeyboardTarget | undefined): void {
    this.physicalKeyboardLayout = target === 'macos' ?
      RemoteKeyboardLayout.MACOS : RemoteKeyboardLayout.WINDOWS;
    this.moonlightMacCursorWakePending =
      this.physicalKeyboardLayout === RemoteKeyboardLayout.MACOS;
    // The durable setting is only the default highlighted/fallback mapping.
    // A host can change operating systems while the Moonlight record remains
    // the same, so every new key/mouse session must explicitly confirm it,
    // unless this host keeps its own choice (applyMoonlightHostKeyboardTarget).
    this.physicalKeyboardLayoutConfirmed = false;
    this.physicalKeyboardLayoutPromptVisible = false;
  }

  private moonlightModalOwnsInput(): boolean {
    const flags: Array<string> = [];
    if (this.showSessionSheet) { flags.push('showSessionSheet'); }
    if (this.showController) { flags.push('showController'); }
    if (this.showModifierPanel) { flags.push('showModifierPanel'); }
    if (this.showShortcutPanel) { flags.push('showShortcutPanel'); }
    if (this.physicalKeyboardLayoutPromptVisible) { flags.push('physicalKeyboardLayoutPromptVisible'); }
    if (this.connectStageGateActive()) { flags.push('connectStage'); }
    this.sessionInputOwner.setFlags(flags);
    return this.sessionInputOwner.blocked();
  }

  /** The key panels float beside the picture: a latched Ctrl combines with a click or the wheel. */
  private moonlightModalBlocksPointer(): boolean {
    if (!this.moonlightModalOwnsInput()) { return false; }
    const panels: Array<string> = [];
    if (this.showModifierPanel) { panels.push('modifierPanelVisible'); }
    if (this.showShortcutPanel) { panels.push('shortcutPanelVisible'); }
    if (this.showSessionSheet || this.showController || this.physicalKeyboardLayoutPromptVisible) { panels.push('modal'); }
    return !remotePointerPassesFloatingPanels(panels, this.sessionInputOwner.overlaysActive(), 'mouse');
  }

  private moonlightPointerInteractionBlocked(): boolean {
    return this.appInBackground || this.routeTerminated || this.inputSuspended ||
      this.moonlightModalOwnsInput() || this.keyboardOpen;
  }

  private shouldHideMoonlightSystemPointer(): boolean {
    return shouldHideSystemPointerForEmbeddedRemoteCursor(
      this.firstFrameSeen && this.inputReady,
      this.resolvedMoonlightControlMode() === 'keyboardMouse',
      this.moonlightRemoteSurfaceHovered,
      this.moonlightPointerInteractionBlocked(),
      this.moonlightToolbarLocalPointerHovered);
  }

  private setMoonlightSystemPointerVisible(visible: boolean, reason: string,
    force: boolean = false): void {
    if (!force && this.moonlightSystemPointerVisible === visible) { return; }
    try {
      pointer.setPointerVisibleSync(visible);
      this.moonlightSystemPointerVisible = visible;
      hilog.info(0x0014, 'MoonlightStreamUi',
        'system pointer visible=' + (visible ? '1' : '0') + ' reason=' + reason);
    } catch (error) {
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'system pointer visibility failed reason=' + reason +
        ' error=' + JSON.stringify(error));
    }
  }

  private syncMoonlightSystemPointer(reason: string, force: boolean = false): void {
    this.setMoonlightSystemPointerVisible(
      !this.shouldHideMoonlightSystemPointer(), reason, force);
  }

  private restoreMoonlightSystemPointer(reason: string): void {
    this.setMoonlightSystemPointerVisible(true, reason, true);
  }

  private handleMoonlightRemoteSurfaceHover = (hovered: boolean): void => {
    if (!hovered) {
      this.clearMoonlightPhysicalPointerFollow(true);
      // The input plane can report a leave while the mouse is still on the picture; the next mouse move cancels this.
      // A real leave must show the pointer again: hiding it applies to every window of the app.
      if (this.moonlightSurfaceLeaveTimer >= 0) { return; }
      this.moonlightSurfaceLeaveTimer = setTimeout((): void => {
        this.moonlightSurfaceLeaveTimer = -1;
        this.releaseMoonlightSurfacePointer('surface-leave');
      }, MOONLIGHT_SURFACE_LEAVE_DELAY_MS);
      return;
    }
    this.cancelMoonlightSurfaceLeave();
    const changed: boolean = !this.moonlightRemoteSurfaceHovered;
    this.moonlightRemoteSurfaceHovered = true;
    this.moonlightToolbarLocalPointerHovered = false;
    // The local pointer goes away here, so make sure a Mac that hid its own cursor (someone typed there) shows it.
    if (changed && this.physicalKeyboardLayout === RemoteKeyboardLayout.MACOS) { this.moonlightMacCursorWakePending = true; }
    this.syncMoonlightSystemPointer('surface-hover', changed);
  };

  private cancelMoonlightSurfaceLeave(): void {
    if (this.moonlightSurfaceLeaveTimer < 0) { return; }
    clearTimeout(this.moonlightSurfaceLeaveTimer);
    this.moonlightSurfaceLeaveTimer = -1;
  }

  private releaseMoonlightSurfacePointer(reason: string): void {
    this.cancelMoonlightSurfaceLeave();
    this.moonlightRemoteSurfaceHovered = false;
    this.syncMoonlightSystemPointer(reason, true);
  }

  private handleMoonlightToolbarPointerRegion = (
    inside: boolean, expanded: boolean
  ): void => {
    this.moonlightToolbarLocalPointerHovered = inside && expanded;
    if (inside && !expanded && !(this.isDesktopDevice || this.sessionWindowId.length > 0)) {
      // The collapsed handle is part of the remote-cursor experience on touch
      // devices. On PC the handle is a real click target: show the system
      // pointer over it so it does not look unclickable.
      this.moonlightRemoteSurfaceHovered = true;
    }
    if (inside && (this.isDesktopDevice || this.sessionWindowId.length > 0)) {
      this.moonlightToolbarLocalPointerHovered = true;
    }
    this.syncMoonlightSystemPointer(
      expanded ? 'expanded-toolbar-hover' : 'collapsed-toolbar-hover', true);
  };

  private resolvedMoonlightControlMode(): MoonlightResolvedControlMode {
    return moonlightResolvedControlMode(this.controlMode, this.adaptiveControlMode);
  }

  private observeMoonlightAdaptiveInput(source: MoonlightAdaptiveInputSource): void {
    if (this.controlMode !== 'adaptive') { return; }
    const next: MoonlightResolvedControlMode = moonlightAdaptiveControlModeForSource(
      this.controlMode, this.adaptiveControlMode, source);
    if (next === this.adaptiveControlMode) { return; }
    this.cancelActiveMoonlightTouches();
    this.adaptiveControlMode = next;
    this.setNativeTouchMode(next);
    this.publishTrackpadCursor();
    this.syncMoonlightSystemPointer('adaptive-input-' + source);
    if (next === 'keyboardMouse') {
      this.scheduleMoonlightPhysicalKeyboardFocus('adaptive-' + source);
    }
  }

  /** `keep`: the user chose it, so it is kept for this host. */
  private commitMoonlightControlMode(mode: MoonlightInputControlMode,
    keep: boolean = true): void {
    if (mode === this.controlMode) {
      this.syncMoonlightSystemPointer('control-mode-unchanged');
      return;
    }
    this.cancelActiveMoonlightTouches();
    this.controlMode = mode;
    if (mode === 'adaptive') {
      this.adaptiveControlMode = moonlightInitialAdaptiveControlMode(
        this.isPadDevice, this.isDesktopDevice, this.sessionWindowId);
    }
    this.setNativeTouchMode(this.resolvedMoonlightControlMode());
    this.clampAndPublishTrackpadCursor();
    if (keep) { this.setMoonlightHostSetting(MOONLIGHT_HS_CONTROL_MODE, mode); }
    this.physicalKeyboardProxyFocused = false;
    this.scheduleMoonlightPhysicalKeyboardFocus('control-mode-change');
    this.syncMoonlightSystemPointer('control-mode-change', true);
  }

  private applyMoonlightControlMode(mode: MoonlightInputControlMode): void {
    if (mode === 'keyboardMouse') {
      this.promptPhysicalKeyboardLayout((layout: RemoteKeyboardLayout): void => {
        this.physicalKeyboardLayout = layout;
        this.physicalKeyboardLayoutConfirmed = true;
        this.commitMoonlightControlMode(mode);
      }, (): void => {
        // No layout picked: the mode stays, so the control center's slider goes back to it.
        this.controlModeRefusals += 1;
      });
      return;
    }
    this.commitMoonlightControlMode(mode);
  }

  private nextMoonlightControlMode(): MoonlightInputControlMode {
    if (this.controlMode === 'adaptive') { return 'keyboardMouse'; }
    if (this.controlMode === 'keyboardMouse') { return 'trackpad'; }
    return 'adaptive';
  }

  private clampMoonlightPanelX(x: number, width: number): number {
    const maximum: number = Math.max(8, this.surfaceWidthVp - Math.max(1, width) - 8);
    return Math.min(maximum, Math.max(8, x));
  }

  private clampMoonlightPanelY(y: number, height: number): number {
    const maximum: number = Math.max(8, this.surfaceHeightVp - Math.max(1, height) - 8);
    return Math.min(maximum, Math.max(8, y));
  }

  private placeMoonlightModifierPanel(shortcut: boolean): void {
    if (shortcut) {
      if (!this.shortcutPanelUserPositioned) {
        this.shortcutPanelX = this.clampMoonlightPanelX(
          this.surfaceWidthVp - this.shortcutPanelWidth - 8, this.shortcutPanelWidth);
        this.shortcutPanelY = this.clampMoonlightPanelY(62, this.shortcutPanelHeight);
      }
      return;
    }
    if (!this.modifierPanelUserPositioned) {
      this.modifierPanelX = this.clampMoonlightPanelX(
        this.surfaceWidthVp - this.modifierPanelWidth - 8, this.modifierPanelWidth);
      this.modifierPanelY = this.clampMoonlightPanelY(62, this.modifierPanelHeight);
    }
  }

  private reflowMoonlightModifierPanels(): void {
    if (this.modifierPanelUserPositioned) {
      this.modifierPanelX = this.clampMoonlightPanelX(
        this.modifierPanelX, this.modifierPanelWidth);
      this.modifierPanelY = this.clampMoonlightPanelY(
        this.modifierPanelY, this.modifierPanelHeight);
    } else {
      this.placeMoonlightModifierPanel(false);
    }
    if (this.shortcutPanelUserPositioned) {
      this.shortcutPanelX = this.clampMoonlightPanelX(
        this.shortcutPanelX, this.shortcutPanelWidth);
      this.shortcutPanelY = this.clampMoonlightPanelY(
        this.shortcutPanelY, this.shortcutPanelHeight);
    } else {
      this.placeMoonlightModifierPanel(true);
    }
  }

  private moveMoonlightModifierPanel(x: number, y: number, shortcut: boolean): void {
    if (shortcut) {
      this.shortcutPanelX = this.clampMoonlightPanelX(x, this.shortcutPanelWidth);
      this.shortcutPanelY = this.clampMoonlightPanelY(y, this.shortcutPanelHeight);
      this.shortcutPanelUserPositioned = true;
      return;
    }
    this.modifierPanelX = this.clampMoonlightPanelX(x, this.modifierPanelWidth);
    this.modifierPanelY = this.clampMoonlightPanelY(y, this.modifierPanelHeight);
    this.modifierPanelUserPositioned = true;
  }

  private updateMoonlightModifierPanelSize(width: number, height: number,
    shortcut: boolean): void {
    if (shortcut) {
      this.shortcutPanelWidth = width;
      this.shortcutPanelHeight = height;
    } else {
      this.modifierPanelWidth = width;
      this.modifierPanelHeight = height;
    }
    this.reflowMoonlightModifierPanels();
  }

  private toggleIndependentWindowFullscreen(): void {
    if (this.sessionWindowId.length === 0) { return; }
    void RemoteSessionWindowCoordinator.getInstance().toggleFullscreen(
      this.sessionWindowId).then((changed: boolean): void => {
      if (!changed) {
        appToast(t('moonlight.moonlightstreampage.9ab7b2', undefined, '窗口全屏切换暂不可用', this.i18nRevision), AppToastKind.ERROR);
      }
    }).catch((_err: Error): void => {
      appToast(t('moonlight.moonlightstreampage.179ffc', undefined, '窗口全屏切换失败', this.i18nRevision), AppToastKind.ERROR);
    });
  }

  private setMoonlightTouchpadSpeed(speed: number): void {
    const next: number = normalizeTouchpadSpeed(speed);
    this.moonlightTouchpadSpeed = next;
    this.setMoonlightHostSetting(MOONLIGHT_HS_TOUCHPAD_SPEED, next);
  }

  // ---------- 会话设置跟随主机 (Moonlight, plan 2026-12-09 M6) ----------

  private hostSessionStore(): HostSessionOverrideStore {
    return hostSessionOverrides(getContext(this) as common.UIAbilityContext);
  }

  private hostSessionDeviceScope(): HostSessionDeviceScope { return currentHostSessionDeviceScope(); }

  /**
   * What this host uses for everything the running page can change. The launch snapshot already holds most of it, but
   * a page that takes over a running stream may carry an older one.
   */
  private applyMoonlightHostSettings(): void {
    const values: Map<string, HostSessionResolution> =
      this.hostSessionStore().resolveAll('moonlight', this.hostId, this.hostSessionDeviceScope());
    this.controlMode = moonlightInputControlMode(
      this.moonlightHostText(values, MOONLIGHT_HS_CONTROL_MODE, this.controlMode));
    this.moonlightTouchpadSpeed = this.moonlightHostSpeed(values);
    this.moonlightPortraitDisplayMode =
      this.moonlightHostText(values, MOONLIGHT_HS_PORTRAIT_MODE, 'default') === 'portrait' ? 'portrait' : 'default';
    this.diagnosticsVisible = values.get(MOONLIGHT_HS_DIAGNOSTICS)?.value === true;
    this.takeMoonlightHostInput(values);
    this.applyMoonlightHostKeyboardTarget(values);
    this.refreshMoonlightHostScope();
  }

  /** 滚轮, 手势缩放, 触控板单指手势 and 自定义组合键 as this host uses them. */
  private takeMoonlightHostInput(values: Map<string, HostSessionResolution>): void {
    this.moonlightReverseWheel = values.get(MOONLIGHT_HS_REVERSE_WHEEL)?.value === true;
    const speed: HostSessionValue | undefined = values.get(MOONLIGHT_HS_WHEEL_SPEED)?.value;
    this.moonlightWheelSpeed = normalizeRemoteWheelSpeed(typeof speed === 'number' ? speed as number : 100);
    this.moonlightPinchZoomEnabled = values.get(MOONLIGHT_HS_PINCH_ZOOM)?.value === true;
    this.touchpadGestureSchemeValue =
      normalizeTouchpadGestureScheme(this.moonlightHostText(values, HS_TOUCHPAD_GESTURE, 'hold-drag'));
    this.remoteCustomShortcuts = decodeRemoteCustomShortcuts(this.moonlightHostText(values, HS_CUSTOM_SHORTCUTS, ''));
  }

  private moonlightHostText(values: Map<string, HostSessionResolution>, key: string, fallback: string): string {
    const value: HostSessionValue | undefined = values.get(key)?.value;
    return typeof value === 'string' ? value as string : fallback;
  }

  private moonlightHostSpeed(values: Map<string, HostSessionResolution>): number {
    const value: HostSessionValue | undefined = values.get(MOONLIGHT_HS_TOUCHPAD_SPEED)?.value;
    return normalizeTouchpadSpeed(typeof value === 'number' ? value as number : 1);
  }

  /** The remote keyboard type; one this host keeps for itself is not asked again when a session starts. */
  private applyMoonlightHostKeyboardTarget(values: Map<string, HostSessionResolution>): void {
    const resolution: HostSessionResolution | undefined = values.get(MOONLIGHT_HS_KEYBOARD_TARGET);
    const target: string = this.moonlightHostText(values, MOONLIGHT_HS_KEYBOARD_TARGET, 'ask');
    this.applyConfiguredKeyboardTarget(target as MoonlightKeyboardTarget);
    if (resolution !== undefined && resolution.overridden && target !== 'ask') { this.physicalKeyboardLayoutConfirmed = true; }
  }

  /** The user picked the remote keyboard type: kept for this host. */
  private keepMoonlightKeyboardLayout(layout: RemoteKeyboardLayout): void {
    this.setMoonlightHostSetting(MOONLIGHT_HS_KEYBOARD_TARGET, layout === RemoteKeyboardLayout.MACOS ? 'macos' : 'windows');
  }

  /** Keeps one value for this host; the caller has already applied it to the running stream (or says when it will). */
  private setMoonlightHostSetting(key: string, value: HostSessionValue): boolean {
    const saved: boolean = this.hostSessionStore().set('moonlight', this.hostId, key, this.hostSessionDeviceScope(), value);
    if (!saved) {
      hilog.warn(0x0014, 'MoonlightStreamUi', 'host setting not saved key=%{public}s', key);
      appToast(t('rdp.hostscope.save_failed', undefined, '没能保存到这台主机，只在这次连接中生效', this.i18nRevision), AppToastKind.ERROR);
    }
    this.refreshMoonlightHostScope();
    return saved;
  }

  private refreshMoonlightHostScope(): void {
    const store: HostSessionOverrideStore = this.hostSessionStore();
    this.moonlightHostScopeExtra = store.summaryOnlyKeys('moonlight', this.hostId, this.hostSessionDeviceScope()).length > 0;
    this.moonlightHostScopeOverridden = store.overriddenKeys('moonlight', this.hostId, this.hostSessionDeviceScope());
  }

  /** After a reset or 应用到所有主机: do what changing these live does. The stream's own picture waits for the next start. */
  private reloadMoonlightHostKeys(keys: string[]): void {
    const values: Map<string, HostSessionResolution> =
      this.hostSessionStore().resolveAll('moonlight', this.hostId, this.hostSessionDeviceScope());
    const has = (key: string): boolean => keys.indexOf(key) >= 0;
    if (has(MOONLIGHT_HS_CONTROL_MODE)) {
      this.commitMoonlightControlMode(moonlightInputControlMode(
        this.moonlightHostText(values, MOONLIGHT_HS_CONTROL_MODE, this.controlMode)), false);
    }
    if (has(MOONLIGHT_HS_KEYBOARD_TARGET)) {
      const target: string = this.moonlightHostText(values, MOONLIGHT_HS_KEYBOARD_TARGET, 'ask');
      if (target !== 'ask') {
        // A running session keeps a confirmed type; 待选择 is asked again when the next one starts.
        this.flushInput('keyboard-target-host-scope');
        this.physicalKeyboardLayout = target === 'macos' ? RemoteKeyboardLayout.MACOS : RemoteKeyboardLayout.WINDOWS;
        this.moonlightMacCursorWakePending = target === 'macos';
        this.syncMoonlightSystemPointer('keyboard-target-host-scope', true);
      }
    }
    if (has(MOONLIGHT_HS_TOUCHPAD_SPEED)) { this.moonlightTouchpadSpeed = this.moonlightHostSpeed(values); }
    this.takeMoonlightHostInput(values);
    if (has(HS_WINDOW_CHROME) && this.isDesktopDevice) {
      this.loadSessionChromeMode();
      this.applySessionChromeMode(this.chromeMode, this.chromeModeHostOwn);
    }
    if (has(MOONLIGHT_HS_DIAGNOSTICS)) { this.showDiagnosticsHud(values.get(MOONLIGHT_HS_DIAGNOSTICS)?.value === true); }
    if (has(MOONLIGHT_HS_PORTRAIT_MODE)) {
      const mode: string = this.moonlightHostText(values, MOONLIGHT_HS_PORTRAIT_MODE, 'default');
      if (mode !== this.moonlightPortraitDisplayMode) {
        this.moonlightPortraitDisplayMode = mode;
        this.onMoonlightPortraitDisplayPreferenceChange();
      }
    }
    if (has(MOONLIGHT_HS_DESKTOP_FLIP)) {
      this.cancelActiveMoonlightTouches();
      this.clearMoonlightPhysicalPointerFollow(true);
      this.adoptMoonlightDesktopFlipMode(effectiveMoonlightDesktopFlipMode(
        this.desktopFlipStore.load(getContext(this) as common.Context, this.routeOwnerScopeFingerprint, this.hostId),
        this.isDesktopDevice, this.sessionWindowId), 'host-scope', true);
    }
    this.refreshMoonlightHostScope();
  }

  /** 恢复跟随全局 for these items of this host. */
  private followGlobalMoonlightSettings(keys: string[]): void {
    if (keys.length === 0) { return; }
    const store: HostSessionOverrideStore = this.hostSessionStore();
    let ok: boolean = true;
    keys.forEach((key: string): void => {
      if (!store.resetKey('moonlight', this.hostId, key, this.hostSessionDeviceScope())) { ok = false; }
    });
    this.reloadMoonlightHostKeys(keys);
    appToast(ok ? (moonlightHostScopeNeedsReconnect(keys) ?
      t('rdp.hostscope.followed_global_next', undefined, '已恢复跟随全局设置，下次连接生效', this.i18nRevision) :
      t('rdp.hostscope.followed_global', undefined, '已恢复跟随全局设置', this.i18nRevision)) :
      t('rdp.hostscope.follow_failed', undefined, '有设置没能恢复跟随全局，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  /** 应用到所有主机: this host's value becomes the default; this host follows it again (§8). */
  private applyMoonlightSettingsToAllHosts(keys: string[]): void {
    const store: HostSessionOverrideStore = this.hostSessionStore();
    const applicable: string[] = moonlightHostScopeApplicable(store, keys);
    if (applicable.length === 0) { return; }
    let ok: boolean = true;
    applicable.forEach((key: string): void => {
      if (!store.applyToAll('moonlight', this.hostId, key, this.hostSessionDeviceScope())) { ok = false; }
    });
    this.reloadMoonlightHostKeys(applicable);
    appToast(ok ? t('rdp.hostscope.applied_all', undefined, '已设为所有主机的默认设置；单独设置过的主机不受影响', this.i18nRevision) :
      t('rdp.hostscope.apply_failed', undefined, '有设置没能应用到所有主机，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  private moonlightHostScopeSummary(): HostScopeSummaryEntry[] {
    return moonlightHostScopeEntries(this.hostSessionStore(), this.hostId, this.hostSessionDeviceScope(),
      this.moonlightHostScopeOverridden, this.i18nRevision);
  }

  @Builder private hostScopeSheet() {
    Column() {
      HostScopeSummarySheet({
        hostName: this.streamHostLabel, entries: this.moonlightHostScopeSummary(),
        dark: this.theme === 'dark', accentColor: this.accentColor,
        onFollowGlobal: (key: string): void => { this.followGlobalMoonlightSettings([key]); },
        onApplyAll: (key: string): void => { this.applyMoonlightSettingsToAllHosts([key]); },
        onFollowGlobalAll: (): void => { this.followGlobalMoonlightSettings(this.moonlightHostScopeOverridden.slice()); }
      })
    }.width('100%').height(this.screenshotSheetHeight())
  }

  private setMoonlightTouchpadGestureScheme(scheme: TouchpadGestureScheme): void {
    const next: TouchpadGestureScheme = normalizeTouchpadGestureScheme(scheme);
    // Tapping the choice already in force is not a choice of this host's own.
    if (next === this.touchpadGestureScheme()) { return; }
    this.touchpadGestureSchemeValue = next;
    this.setMoonlightHostSetting(HS_TOUCHPAD_GESTURE, next);
  }

  private restoreMoonlightControlBarVisibilityPreference(): void {
    try {
      const prefs = preferences.getPreferencesSync(
        getContext(this), { name: 'RemoteDesktopAppPrefs' });
      const storedQuickExitDisabled: boolean = prefs.getSync(
        REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY, false) as boolean;
      const restored: RemoteSessionQuickExitRestoreState =
        resolveRemoteSessionQuickExitRestore({
          rdpHidden: false,
          rustDeskHidden: false,
          vncHidden: false,
          moonlightHidden:
            prefs.getSync(REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY, false) as boolean
        }, true, storedQuickExitDisabled, this.remoteSessionQuickExitDisabled);
      this.remoteSessionQuickExitDisabled = restored.quickExitDisabled;
      this.sessionControlBarHiddenMoonlight = restored.visibility.moonlightHidden;
      if (this.remoteSessionQuickExitDisabled) {
        prefs.putSync(REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY, false);
        prefs.flushSync();
      }
    } catch (error) {
      const fallback: RemoteSessionQuickExitRestoreState =
        resolveRemoteSessionQuickExitRestore({
          rdpHidden: false,
          rustDeskHidden: false,
          vncHidden: false,
          moonlightHidden: false
        }, false, false, this.remoteSessionQuickExitDisabled);
      this.remoteSessionQuickExitDisabled = fallback.quickExitDisabled;
      this.sessionControlBarHiddenMoonlight = fallback.visibility.moonlightHidden;
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'restore control bar visibility fallback to visible/AppStorage: ' + JSON.stringify(error));
    }
    AppStorage.setOrCreate(REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY,
      this.sessionControlBarHiddenMoonlight);
    AppStorage.setOrCreate(REMOTE_SESSION_QUICK_EXIT_DISABLED_KEY,
      this.remoteSessionQuickExitDisabled);
  }

  private sessionChromeForm(): SessionChromeForm {
    return sessionChromeFormWithMode(true, this.chromeCustomTitle, this.sessionWindowId.length > 0,
      this.chromeCustomTitle, sessionChromeFormForMode(this.chromeMode, this.chromeFullscreen));
  }

  private sessionChromeInset(): number { return sessionChromeTopInset(this.sessionChromeForm()); }

  /** The windowed bar spans the window; the fullscreen capsule is narrower and centred. */
  private sessionChromeBarWidth(): number {
    return this.sessionChromeForm() === 'floating' ? Math.min(1180, this.surfaceWidthVp * 0.92) : this.surfaceWidthVp;
  }

  /** Every way a picture can arrive: a first connection, a reconnect, a rebuilt surface. */
  private onFirstFrameSeenChange(): void {
    if (!this.firstFrameSeen) { return; }
    if (this.streamStartedAtMs === 0) { this.streamStartedAtMs = Date.now(); }
    this.enableSessionChrome();
    // The window can still refuse while it settles; until it accepts, the page shows the old toolbar.
    setTimeout((): void => {
      if (this.pageActive && !this.routeTerminated && this.firstFrameSeen) { this.enableSessionChrome(); }
    }, 600);
  }

  /** PC, once the stream is up: the session bar takes the window's title bar. */
  private enableSessionChrome(): void {
    if (this.sessionChrome.customTitle || !this.isDesktopDevice || this.sessionWindowId.length === 0) { return; }
    // The host's chosen mode decides; a hidden control bar in settings only seeds the default.
    this.loadSessionChromeMode();
    this.sessionChrome.enable(this.sessionWindowId, this.chromeMode);
  }

  private sessionChromeScope(): SessionWindowChromeScope {
    return {
      owner: AccountSessionCoordinator.getInstance().currentScope().ownerScopeId || 'device-local',
      hostId: this.hostId,
      protocol: 'moonlight'
    };
  }

  private loadSessionChromeMode(): void {
    const context: common.Context = getContext(this) as common.Context;
    const store: SessionWindowChromeModeStore = SessionWindowChromeModeStore.getInstance();
    const own: SessionWindowChromeMode | null = store.readHost(context, this.sessionChromeScope());
    const hidden: boolean = protectRemoteSessionControlBarVisibility({
      rdpHidden: false, rustDeskHidden: false, vncHidden: false, moonlightHidden: this.sessionControlBarHiddenMoonlight
    }, this.remoteSessionQuickExitDisabled).moonlightHidden;
    this.chromeMode = resolveSessionWindowChromeMode(own, store.readDefault(context), hidden);
    this.chromeModeHostOwn = own !== null;
  }

  private applySessionChromeMode(mode: SessionWindowChromeMode, hostOwn: boolean): void {
    this.chromeMode = mode;
    this.chromeModeHostOwn = hostOwn;
    if (!this.chromeCustomTitle) { return; }
    this.sessionChrome.setMode(mode);
    hilog.info(0x0014, 'MoonlightStreamUi', 'session-chrome mode=%{public}s/%{public}s own=%{public}d',
      mode.windowed, mode.fullscreen, hostOwn ? 1 : 0);
  }

  /** A choice from 窗口与会话栏: kept for this host and applied without reconnecting. */
  private chooseSessionChromeMode(mode: SessionWindowChromeMode): void {
    if (!SessionWindowChromeModeStore.getInstance().writeHost(getContext(this) as common.Context,
      this.sessionChromeScope(), mode)) {
      appToast(t('common.session_window_chrome.save_failed', undefined, '没能保存这台主机的显示方式，本次连接仍会使用',
        this.i18nRevision), AppToastKind.ERROR);
    }
    this.applySessionChromeMode(mode, true);
    this.refreshMoonlightHostScope();
  }

  private followDefaultSessionChromeMode(): void {
    SessionWindowChromeModeStore.getInstance().writeHost(getContext(this) as common.Context,
      this.sessionChromeScope(), null);
    this.loadSessionChromeMode();
    this.applySessionChromeMode(this.chromeMode, false);
    this.refreshMoonlightHostScope();
  }

  private onSessionChromeDefaultChange(): void {
    if (this.chromeModeHostOwn || !this.chromeCustomTitle) { return; }
    this.loadSessionChromeMode();
    this.applySessionChromeMode(this.chromeMode, false);
  }

  /** 仅系统三键 while windowed: the corner brings out the system's buttons, unless the user turned it off. */
  private syncSessionChromeCorner(): void {
    const active: boolean = this.chromeCustomTitle && sessionChromeButtonsBackdrop(this.chromeMode, this.chromeFullscreen) &&
      SessionWindowChromeModeStore.getInstance().readCornerButtonsEnabled(getContext(this) as common.Context);
    this.chromeCorner.configure(this.sessionWindowId, active);
  }

  private toggleSessionChromePicker(): void {
    if (!this.chromeCustomTitle) { return; }
    this.chromePickerOpen = !this.chromePickerOpen;
  }

  private sessionChromeActions(): Array<SessionBarAction> {
    const actions: Array<SessionBarAction> = [
      { id: 'keyboard', label: t('moonlight.moonlightstreampage.e2766f', undefined, '键盘'), symbol: $r('sys.symbol.keyboard'),
        active: this.keyboardOpen || this.keyboardImeActive },
      { id: 'modifiers', label: t('moonlight.moonlightstreampage.31e331', undefined, '快捷键'), symbol: $r('sys.symbol.bolt_fill'),
        active: this.showModifierPanel || this.showShortcutPanel },
      { id: 'controller', label: t('moonlight.moonlightstreampage.c1f191', undefined, '手柄'), symbol: $r('sys.symbol.gamecontroller_fill'),
        active: this.showSessionSheet && this.sheetMode === 'controller' },
      { id: 'resolution', label: t('moonlight.moonlightcontrolcenter.cde9b5', undefined, '分辨率', this.i18nRevision), symbol: $r('sys.symbol.display'),
        active: this.showSessionSheet && this.sheetMode === 'resolution' },
      // The window is wide: what the old toolbar had within reach stays within reach; the rest goes under 更多.
      { id: 'diagnostics', label: t('moonlight.moonlightuipolicy.cb1df6', undefined, '性能'), symbol: $r('sys.symbol.performance'), active: this.diagnosticsVisible }
    ];
    if (this.moonlightCanvasTransformModified) {
      actions.push({ id: 'resetCanvas', label: t('moonlight.moonlightsessiontoolbar.52a5c3', undefined, '复位', this.i18nRevision), symbol: $r('sys.symbol.rectangle_rotate'), active: false });
    }
    if (this.pipAvailable()) {
      actions.push({ id: 'pip', label: t('moonlight.moonlightcontrolcenter.d2a731', undefined, '画中画', this.i18nRevision), symbol: $r('sys.symbol.rectangle_on_rectangle'), active: false });
    }
    const arranged: Array<SessionBarAction> =
      arrangeSessionToolbarItems<SessionBarAction>('moonlight', 'bar', actions, this.sessionToolbarButtons);
    return arranged;
  }

  private runSessionChromeAction(id: string): void {
    if (id === 'pip') {
      void this.moveMoonlightToPip();
    } else {
      this.toolbarAction(id as MoonlightToolbarAction);
    }
  }

  private moonlightSessionControlBarHidden(): boolean {
    // A PC window whose chrome the page holds follows the host's chosen mode instead.
    if (this.chromeCustomTitle) { return false; }
    return protectRemoteSessionControlBarVisibility({
      rdpHidden: false,
      rustDeskHidden: false,
      vncHidden: false,
      moonlightHidden: this.sessionControlBarHiddenMoonlight
    }, this.remoteSessionQuickExitDisabled).moonlightHidden;
  }

  private moonlightSessionActive(): boolean {
    return !this.routeTerminated && (this.sessionReserved || this.nativeSessionId > 0 ||
      (this.phase !== 'failed' && this.phase !== 'disconnected'));
  }

  private moonlightPortraitDisplayPreferences(): RemotePortraitDisplayPreferences {
    const mode: RemotePortraitDisplayMode = this.moonlightPortraitDisplayMode === 'portrait' ?
      'portrait' : 'default';
    return {
      rdp: { enabled: false, mode: 'default' },
      rustdesk: { enabled: false, mode: 'default' },
      vnc: { enabled: false, mode: 'default' },
      moonlight: { enabled: this.moonlightPortraitDisplayEnabled, mode: mode }
    };
  }

  private moonlightPortraitDisplayActionVisible(): boolean {
    return remotePortraitDisplayActionVisible(this.moonlightPortraitDisplayPreferences(),
      'moonlight', this.isDesktopDevice, this.isPadDevice);
  }

  private moonlightPortraitDisplayActive(): boolean {
    // Read in build: the bar's 竖屏显示 switch follows a change at once.
    const revision: number = this.moonlightPortraitDisplayRevision;
    hilog.debug(0x0001, 'MoonlightStream', 'portrait active revision %{public}d', revision);
    return remotePortraitDisplayActive(this.moonlightPortraitDisplayPreferences(),
      'moonlight', this.isDesktopDevice, this.isPadDevice);
  }

  private moonlightToolbarAvailableHeight(): number {
    const available: number = this.surfaceHeightVp;
    if (!this.moonlightPortraitDisplayActive()) { return available; }
    return remotePortraitSidebarHeightPx(
      normalizeRemotePortraitSidebarHeightMode(this.remotePortraitSidebarHeightMode),
      available, available);
  }

  private toggleMoonlightPortraitDisplay(): void {
    if (!this.moonlightPortraitDisplayActionVisible()) { return; }
    const nextMode: RemotePortraitDisplayMode = this.moonlightPortraitDisplayActive() ?
      'default' : 'portrait';
    const saved: boolean = this.setMoonlightHostSetting(MOONLIGHT_HS_PORTRAIT_MODE, nextMode);
    this.moonlightPortraitDisplayMode = nextMode;
    this.onMoonlightPortraitDisplayPreferenceChange();
    if (!saved) { return; }
    appToast(nextMode === 'portrait' ? t('moonlight.moonlightstreampage.adc188', undefined, '竖屏显示已开启', this.i18nRevision) : t('moonlight.moonlightstreampage.202716', undefined, '竖屏显示已关闭，恢复横屏', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private onMoonlightPortraitDisplayPreferenceChange(): void {
    this.cancelActiveMoonlightTouches();
    this.clearMoonlightPhysicalPointerFollow(true);
    if (this.rendererHandle > 0) {
      this.bindMoonlightCanvasTransform(this.rendererSurfaceWidthPx,
        this.rendererSurfaceHeightPx, false);
    }
    if (this.keyboardOpen || this.keyboardImeActive) {
      this.applyMoonlightKeyboardAvoidMode();
    }
    void this.applyMoonlightPortraitOrientationPolicy('preference-change');
  }

  private applyMoonlightPortraitOrientationPolicy(reason: string): void {
    if (!moonlightRequestsOrientation(this.isDesktopDevice, this.isPadDevice, this.sessionWindowId)) {
      // Nothing is requested here, so no completion would open the surface gate in build().
      this.orientationApplied = true;
      return;
    }
    void this.setMoonlightPreferredOrientation(
      this.moonlightPortraitDisplayActive() ? window.Orientation.PORTRAIT :
        window.Orientation.LANDSCAPE,
      this.moonlightPortraitDisplayActive() ? 'MOONLIGHT-PORTRAIT-' + reason :
        'MOONLIGHT-LANDSCAPE-' + reason);
  }

  private onMoonlightQuickExitDisabledChanged(): void {
    if (!this.remoteSessionQuickExitDisabled) { return; }
    this.sessionControlBarHiddenMoonlight = false;
    AppStorage.setOrCreate(REMOTE_SESSION_CONTROL_BAR_HIDDEN_MOONLIGHT_KEY, false);
  }

  private onMoonlightSessionControlBarVisibilityChanged(): void {
    if (shouldDismissRemoteSessionControlSheet(
      this.moonlightSessionControlBarHidden(),
      this.showSessionSheet,
      this.sheetMode)) {
      this.closeSheet();
    }
  }

  private windowPresentationRetired: boolean = false;
  private independentWindowContext: common.UIAbilityContext | null = null;
  private windowPresentationRetiring: boolean = false;
  private windowCloseResolve: (() => void) | null = null;

  private async retireIndependentMoonlightPresentation(): Promise<boolean> {
    if (this.routeTerminated || this.reconnectInFlight || this.terminationBusy) { return false; }
    const record = RemoteSessionWindowCoordinator.getInstance().resolve(this.sessionWindowId);
    if (record === null) { return false; }
    const snapshot = this.sessionCoordinator.snapshotForRoute(this.hostId, this.appId);
    if (snapshot === null) { return false; }
    // Keep the current reconnect budget and launch owner; the original Want may be stale.
    const params = record.request.routeParams;
    params['launchRequestId'] = this.launchKey.requestId;
    params['launchGeneration'] = this.launchKey.generation;
    params['launchOwnerToken'] = this.launchKey.ownerToken;
    params['moonlightRetainedGeneration'] = snapshot.generation;
    this.sessionGeneration = snapshot.generation;
    params['moonlightRetainedStartedAtMs'] = this.sessionStartedAtMs;
    params['moonlightRetainedOwnerDisposed'] = this.launchOwnerDisposed;
    params['moonlightRetainedWaiting'] = this.reconnectWaiting;
    if (this.reconnectWindow !== null) { params['moonlightRetainedReconnect'] = this.reconnectWindow; }
    this.windowPresentationRetiring = true;
    this.sessionViewVisible = false;
    this.sessionInputOwner.invalidate();
    this.pageActive = false;
    this.reconnectGeneration += 1;
    this.clearReconnectTimer();
    this.pipLifecycleGeneration += 1;
    this.clearPipRestoreTimer();
    if (!await this.stopMoonlightBackgroundPresentation() || this.routeTerminated) { return false; }
    // Retire the old background member before replacing its identity. The native
    // transport may fail while PiP is stopping and page subscriptions are fenced.
    await this.stopMoonlightBackgroundTask();
    const retainedId = this.sessionCoordinator.retainedNativeSessionForRoute(this.reservedOwnerScopeId,
      this.reservedAccountGeneration, this.hostId, this.appId, snapshot.generation);
    if (retainedId === -2 || this.routeTerminated) { return false; }
    this.nativeSessionId = retainedId;
    if (this.nativeSessionId > 0) {
      if (!this.suspendMoonlightRendererForBackground('window-owner-transfer')) { return false; }
    } else {
      this.stopSurfacePoll();
      this.clearSurfaceRecoveryTimer();
      this.destroyMoonlightRenderer();
      this.nativeSurfaceAttached = false;
    }
    this.windowPresentationRetired = true;
    // End only this page's callbacks. The successor inherits the native launch owner.
    this.routeTerminated = true;
    this.finalizeMoonlightPageDisappear();
    this.stopRemoteTextHelperWatch();
    return true;
  }

  private adoptIndependentMoonlightSession(params: Record<string, Object>, scope: AccountScopeToken): boolean {
    const generation = params['moonlightRetainedGeneration'] as number;
    const nativeId = this.sessionCoordinator.retainedNativeSessionForRoute(
      scope.ownerScopeId, scope.generation, this.hostId, this.appId, generation);
    if (nativeId === -2) { return false; }
    this.sessionGeneration = generation;
    this.sessionStartedAtMs = params['moonlightRetainedStartedAtMs'] as number;
    this.nativeSessionId = nativeId;
    this.launchOwnerDisposed = params['moonlightRetainedOwnerDisposed'] === true;
    this.reconnectWaiting = params['moonlightRetainedWaiting'] === true;
    const reconnect = params['moonlightRetainedReconnect'];
    if (reconnect !== undefined) {
      this.reconnectWindow = reconnect as MoonlightReconnectWindow;
      this.reconnectGeneration = this.reconnectWindow.generation;
    }
    this.sessionReserved = true;
    this.streamStartAttempted = true;
    this.surfaceSuspended = nativeId > 0;
    this.reservedOwnerScopeId = scope.ownerScopeId;
    this.reservedAccountGeneration = scope.generation;
    this.refreshMoonlightPresentationLease();
    this.bindMoonlightNetworkToCurrentSession();
    return true;
  }

  private async closeIndependentMoonlightPage(): Promise<void> {
    if (this.windowPresentationRetired) {
      const nativeId = this.sessionCoordinator.retainedNativeSessionForRoute(this.reservedOwnerScopeId,
        this.reservedAccountGeneration, this.hostId, this.appId, this.sessionGeneration);
      if (nativeId === -2) { return; }
      this.windowPresentationRetired = false;
      this.routeTerminated = false;
      this.nativeSessionId = nativeId;
    }
    const completed = new Promise<void>((resolve): void => { this.windowCloseResolve = resolve; });
    this.sessionViewVisible = false;
    this.sessionInputOwner.invalidate();
    const backgroundStop = this.stopMoonlightBackgroundTask();
    this.closeMoonlightRoute('independent-window-close');
    this.finalizeMoonlightPageDisappear();
    await backgroundStop;
    if (!this.presentationReleaseActive) { this.windowCloseResolve?.(); this.windowCloseResolve = null; }
    await completed;
  }

  aboutToAppear(): void {
    SessionToolbarSettingsStore.getInstance().ensureLoaded(getContext(this) as common.Context);
    this.sessionViewVisible = true;
    this.presentationRepairAttempts = 0;
    void HarmonySystemKeyCapture.getInstance().refreshInventory();
    this.sessionInputOwner.observe((): void => { this.onHarmonyShortcutInputOwnerChange(); });
    RemotePortraitDisplayStore.getInstance().load(getContext(this) as common.Context);
    this.applyMoonlightPortraitOrientationPolicy('about-to-appear');
    this.restoreMoonlightControlBarVisibilityPreference();
    this.cancelPendingMoonlightDisappearDecision();
    this.refreshMoonlightPipRestorePageId('about-to-appear');
    if (this.pageActive && !this.routeTerminated && this.nativeSessionId > 0) {
      const background: boolean = this.currentMoonlightAbilityBackgroundState();
      hilog.info(0x0014, 'MoonlightStreamUi',
        'aboutToAppear preserved-session nativeSessionId=' + this.nativeSessionId.toString() +
        ' background=' + background.toString());
      if (!background) {
        void this.setMoonlightSystemBarsHidden(true, 'preserved-page-appear');
        this.applyMoonlightAbilityBackground(false);
        this.syncHarmonyShortcutCapture('preserved-page-appear');
        this.scheduleMoonlightPhysicalKeyboardFocus('preserved-page-appear');
        this.syncMoonlightSystemPointer('preserved-page-appear', true);
      }
      return;
    }
    this.streamHostLabel = '';
    this.streamAppLabel = '';
    hilog.info(0x0014, 'MoonlightStreamUi', 'aboutToAppear begin');
    this.pageActive = true;
    this.sheetReopenGeneration += 1;
    const params: Record<string, Object> = RemoteSessionWindowCoordinator.getInstance().paramsForWindowPage(
      'pages/MoonlightStreamPage', this.getUIContext().getRouter().getParams(), this.getUIContext().getSharedLocalStorage());
    const storageWindowId: string =
      (this.getUIContext().getSharedLocalStorage()?.get<string>('sessionWindowId') ?? '').trim();
    const paramWindowId: string = typeof params['sessionWindowId'] === 'string'
      ? (params['sessionWindowId'] as string).trim() : '';
    this.sessionWindowId = storageWindowId.length > 0 ? storageWindowId : paramWindowId;
    this.independentWindowContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.sessionWindowId.length > 0 &&
        !RemoteSessionWindowCoordinator.getInstance().registerPageOwner(this.sessionWindowId, {
          retireForRestore: (): Promise<boolean> => this.retireIndependentMoonlightPresentation(),
          close: (): Promise<void> => this.closeIndependentMoonlightPage()
        })) {
      this.pageActive = false;
      return;
    }
    this.registerHarmonyShortcutWindowListeners();
    void this.setMoonlightSystemBarsHidden(true, 'page-appear');
    this.appInBackground = this.sessionWindowId.length > 0 ?
      this.sessionWindowBackground : this.appBackgroundSignal;
    const route: MoonlightRouteIdentity = moonlightRouteIdentity(params, true);
    this.hostId = route.valid ? route.hostId : '';
    this.appId = route.valid ? route.appId : '';
    this.syncHarmonyShortcutCapture('route-ready');
    hilog.info(0x0014, 'MoonlightStreamUi',
      'aboutToAppear route-valid=' + (route.valid ? '1' : '0'));
    this.launchKey = {
      requestId: params['launchRequestId'] as number,
      generation: params['launchGeneration'] as number,
      ownerToken: params['launchOwnerToken'] as number
    };
    this.launchOwnerDisposed = false;
    this.serverUuid = typeof params['serverUuid'] === 'string' ? params['serverUuid'] as string : '';
    this.numericAppId = typeof params['numericAppId'] === 'number' ? params['numericAppId'] as number : 0;
    this.hostAddress = typeof params['hostAddress'] === 'string' ? params['hostAddress'] as string : '';
    this.effectiveSettingsEncoded = typeof params['moonlightEffectiveSettings'] === 'string' ?
      params['moonlightEffectiveSettings'] as string : '';
    const settingsSnapshot: MoonlightEffectiveSettings | null =
      decodeMoonlightEffectiveSettings(this.effectiveSettingsEncoded);
    if (settingsSnapshot !== null) {
      this.effectiveSettings = settingsSnapshot.effective;
      this.controlMode = moonlightInputControlMode(
        settingsSnapshot.effective.input.controlMode,
        settingsSnapshot.effective.input.touchMode);
    } else {
      this.effectiveSettingsEncoded = '';
      this.effectiveSettings = defaultMoonlightSettings();
      this.controlMode = moonlightInputControlMode(
        this.effectiveSettings.input.controlMode, this.effectiveSettings.input.touchMode);
    }
    this.applyConfiguredKeyboardTarget(this.effectiveSettings.input.keyboardTarget);
    this.adaptiveControlMode = moonlightInitialAdaptiveControlMode(
      this.isPadDevice, this.isDesktopDevice, this.sessionWindowId);
    this.diagnosticsVisible = this.effectiveSettings.diagnostics.showPerformanceHud;
    this.applyMoonlightHostSettings();
    this.diagnosticsExpanded = false;
    this.diagnosticsSnapshot = EMPTY_MOONLIGHT_DIAGNOSTICS;
    this.diagnosticsSampleEpoch = 0;
    this.diagnosticsLatestSnapshot = EMPTY_MOONLIGHT_DIAGNOSTICS;
    this.resetDiagnosticsSampling();
    const routeStreamWidth: number = params['streamWidth'] as number;
    const routeStreamHeight: number = params['streamHeight'] as number;
    this.streamWidth = Number.isSafeInteger(routeStreamWidth) && routeStreamWidth >= 2 &&
      routeStreamWidth <= 32767 ? routeStreamWidth : 1920;
    this.streamHeight = Number.isSafeInteger(routeStreamHeight) && routeStreamHeight >= 2 &&
      routeStreamHeight <= 32767 ? routeStreamHeight : 1080;
    // A bitrate this host keeps for itself is used as chosen, also when it equals the scalable default.
    this.requestedBitrateKbps = this.moonlightHostScopeOverridden.indexOf(MOONLIGHT_HS_BITRATE) >= 0 ?
      this.effectiveSettings.video.bitrateKbps : moonlightScaledDefaultBitrateKbps(
        this.effectiveSettings.video.bitrateKbps, this.streamWidth, this.streamHeight,
        this.effectiveSettings.video.fps);
    this.wifiReceiveLinkSpeedMbps = this.currentWifiReceiveLinkSpeedMbps();
    this.configuredBitrateKbps = moonlightNetworkSafeBitrateKbps(
      this.requestedBitrateKbps, this.wifiReceiveLinkSpeedMbps);
    hilog.info(0x0014, 'MoonlightStreamUi',
      'network bitrate requestedKbps=' + this.requestedBitrateKbps.toString() +
      ' wifiReceiveLinkMbps=' + this.wifiReceiveLinkSpeedMbps.toString() +
      ' effectiveKbps=' + this.configuredBitrateKbps.toString());
    this.routeOwnerScopeFingerprint = typeof params['launchOwnerScopeFingerprint'] === 'string'
      ? params['launchOwnerScopeFingerprint'] as string : '';
    const storedFlipMode: MoonlightDesktopFlipMode = this.desktopFlipStore.load(
      getContext(this) as common.Context, this.routeOwnerScopeFingerprint, this.hostId);
    this.adoptMoonlightDesktopFlipMode(effectiveMoonlightDesktopFlipMode(
      storedFlipMode, this.isDesktopDevice, this.sessionWindowId), 'restore', false);
    this.routeAccountGeneration = params['launchAccountGeneration'] as number;
    this.routeInstallationId = typeof params['launchInstallationId'] === 'string'
      ? params['launchInstallationId'] as string : '';
    this.routeStoreInstanceId = params['launchStoreInstanceId'] as number;
    this.recoverySessionId = typeof params['moonlightRecoverySessionId'] === 'string' ?
      (params['moonlightRecoverySessionId'] as string).trim().toLowerCase() : '';
    this.resetRemoteInputBeforeAdmission =
      params['resetRemoteInputBeforeAdmission'] === true;
    this.recoveryBound = false;
    this.xComponentController.onSurface = (surfaceId: string): void => {
      this.onMoonlightSurface(surfaceId);
    };
    this.xComponentController.onSurfaceDetached = (surfaceId: string): void => {
      this.onMoonlightSurfaceDestroyed(surfaceId);
    };
    this.phase = 'failed';
    this.errorCode = 'internal';
    this.degradationReasons = [];
    this.streamStartedAtMs = 0;
    this.elapsedMs = 0;
    this.firstFrameSeen = false;
    this.inputReady = false;
    this.controllerReady = false;
    this.physicalControllerPathReady = false;
    this.audioReady = false;
    this.appliedTouchModeSessionGeneration = 0;
    this.inputSuspended = false;
    this.inputSuspensionAppliedOwnerToken = 0;
    this.discardPendingTrackpadPointer();
    this.resetTrackpadGesture(false);
    this.trackpadLocalAcceptedEvents = 0;
    this.trackpadLocalRejectedEvents = 0;
    this.physicalMouseObservedEvents = 0;
    this.moonlightRemoteSurfaceHovered = false;
    this.moonlightToolbarLocalPointerHovered = false;
    this.moonlightMacCursorLastWakeAttemptAtMs = 0;
    this.restoreMoonlightSystemPointer('page-appear');
    this.trackpadCursorInitialized = false;
    this.publishTrackpadCursor();
    this.sessionGeneration = 0;
    this.sessionStartedAtMs = 0;
    this.clearElapsedTimer();
    this.clearMoonlightKeyboardAutoOpen();
    this.restoreMoonlightKeyboardAvoidMode();
    this.keyboardOpen = false;
    this.showModifierPanel = false;
    this.showShortcutPanel = false;
    this.resetMoonlightImeSession('page-appear');
    this.phase = 'discovering';
    this.streamStartAttempted = false;
    this.sessionReserved = false;
    this.routeTerminated = false;
    this.routeExitAfterSheetDisappear = false;
    this.orientationApplied = this.isDesktopDevice || this.sessionWindowId.length > 0;
    this.surfaceLayoutReady = false;
    this.rendererSurfaceWidthPx = 0;
    this.rendererSurfaceHeightPx = 0;
    this.nativeSurfaceAttached = false;
    this.surfaceSuspended = false;
    this.setSurfaceRecovering(false);
    this.setConnectStageVisible(true);
    this.pageSurfaceId = '';
    this.pipSurfaceId = '';
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.nativeSessionId = -1;
    this.presentationLease = null;
    this.presentationTeardown = Promise.resolve(true);
    this.presentationReleaseGeneration += 1;
    this.clearPresentationReleaseRetry();
    this.presentationReleaseActive = false;
    this.networkBinding = {
      ownerToken: 0, nativeSessionId: -1, activeNetId: 0, unavailable: false
    };
    this.audioPausedForBackground = false;
    this.backgroundTaskStarted = false;
    this.liveViewStarted = false;
    this.pipPrepared = false;
    this.pipPrepareInFlight = false;
    this.pipTransferInProgress = false;
    this.renderPreservedInPip = false;
    this.foregroundRestoreInProgress = false;
    this.pipRestoreAttempt = 0;
    this.clearPipRestoreTimer();
    this.pipLifecycleGeneration += 1;
    this.reconnectGeneration += 1;
    this.reconnectWindow = null;
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = false;
    this.clearReconnectTimer();
    this.terminationBusy = false;
    this.requestedTerminalAction = 'none';
    this.clearTerminalRouteExitTimer();
    this.reservedOwnerScopeId = '';
    this.reservedAccountGeneration = 0;
    const scope: AccountScopeToken = AccountSessionCoordinator.getInstance().currentScope();
    this.routeOwnerValidated = this.routeOwnerMatches(scope);
    hilog.info(0x0014, 'MoonlightStreamUi',
      'aboutToAppear owner-valid=' + (this.routeOwnerValidated ? '1' : '0'));
    if (!this.routeOwnerValidated) {
      this.phase = 'failed';
      this.errorCode = 'internal';
      this.routeTerminated = true;
    if (this.presentationRepairTimer >= 0) { clearTimeout(this.presentationRepairTimer); this.presentationRepairTimer = -1; }
      this.disposeLaunchOwner();
      return;
    }
    const labels: MoonlightHostLocalView = this.localViewService.loadHost(this.hostId, Date.now());
    if (labels.ok && labels.host !== null && labels.host.id === this.hostId &&
        labels.host.serverUuid === this.serverUuid) {
      this.streamHostLabel = labels.host.displayName;
      this.streamAppLabel = labels.catalogItems.find((item: MoonlightCatalogItem): boolean =>
        item.hostId === this.hostId && item.appId === this.appId)?.title ?? '';
    }
    const recoveryLease: AccountSessionLease | null =
      CloudStore.getInstance().currentAccountLease();
    let recoveryContext: common.UIAbilityContext | null = null;
    try {
      recoveryContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_error) {}
    if ((recoveryLease === null || recoveryContext === null ||
        this.recoveryRuntime.bind(recoveryContext, recoveryLease,
          this.recoverySessionId, this.hostId, this.appId) !== 'ready')) {
      this.phase = 'failed';
      this.errorCode = 'internal';
      this.routeTerminated = true;
      this.disposeLaunchOwner();
      return;
    }
    hilog.info(0x0014, 'MoonlightStreamUi', 'aboutToAppear recovery-ready');
    this.recoveryBound = true;
    this.applyMoonlightPortraitOrientationPolicy('route-ready');
    this.sessionCoordinator.bindScope(scope.ownerScopeId, scope.generation);
    hilog.info(0x0014, 'MoonlightStreamUi', 'aboutToAppear reserving-session');
    // Reserve the new operation generation before subscribing. A cleanly
    // disconnected session for the same host/app remains as typed terminal
    // history until reserve() rotates it. Subscribing first synchronously
    // delivered that old terminal snapshot to the new page, which scheduled a
    // route exit and released the renderer even though reserve() immediately
    // succeeded for the next generation.
    if (params['sessionWindowRestored'] === true) {
      if (!this.adoptIndependentMoonlightSession(params, scope)) {
        this.phase = 'failed'; this.errorCode = 'internal'; this.routeTerminated = true;
        return;
      }
    } else {
      this.reserveMoonlightSession(scope);
    }
    hilog.info(0x0014, 'MoonlightStreamUi',
      'aboutToAppear session-reserved=' + (this.sessionReserved ? '1' : '0'));
    if (this.sessionReserved) {
      this.bindSessionSnapshot(scope);
    }
    this.accountScopeUnsubscribe = AccountSessionCoordinator.getInstance().onChange(
      (next: AccountScopeToken): void => {
        const reservationChanged: boolean = this.sessionReserved &&
          (next.ownerScopeId !== this.reservedOwnerScopeId ||
            next.generation !== this.reservedAccountGeneration);
        const routeOwnerChanged: boolean = !this.routeOwnerMatches(next);
        this.sessionCoordinator.bindScope(next.ownerScopeId, next.generation);
        this.bindSessionSnapshot(next);
        if (reservationChanged || routeOwnerChanged) {
          this.streamHostLabel = '';
          this.streamAppLabel = '';
          this.routeOwnerValidated = false;
          this.closeMoonlightRoute('owner-scope-changed');
        }
      });
    this.registerMoonlightNetworkMonitor();
    hilog.info(0x0014, 'MoonlightStreamUi', 'aboutToAppear complete');
  }

  private currentWifiReceiveLinkSpeedMbps(): number {
    try {
      const linkedInfo: wifiManager.WifiLinkedInfo = wifiManager.getLinkedInfoSync();
      return moonlightWifiReceiveLinkSpeedMbps(
        linkedInfo.linkSpeed, linkedInfo.rxLinkSpeed);
    } catch (_) {
      return 0;
    }
  }

  aboutToDisappear(): void {
    this.sessionChrome.disable();
    if (this.windowPresentationRetired || this.windowPresentationRetiring) { return; }
    this.cancelTrackpadScrollMomentum();
    this.clearTrackpadHoldTimer();
    this.sessionViewVisible = false;
    this.sessionInputOwner.invalidate();
    this.stopRemoteTextHelperWatch();
    const background: boolean = this.currentMoonlightAbilityBackgroundState();
    const sessionActive: boolean = !this.routeTerminated && this.nativeSessionId > 0;
    if (sessionActive) {
      this.cancelPendingMoonlightDisappearDecision();
      hilog.info(0x0014, 'MoonlightStreamUi',
        'aboutToDisappear background preserve nativeSessionId=' + this.nativeSessionId.toString());
      this.applyMoonlightAbilityBackground(true);
      return;
    }
    this.finalizeMoonlightPageDisappear();
  }

  private finalizeMoonlightPageDisappear(): void {
    this.cancelPendingMoonlightDisappearDecision();
    this.pageActive = false;
    this.unwatchMoonlightPads();
    this.unregisterHarmonyShortcutWindowListeners();
    HarmonySystemKeyCapture.getInstance().deactivate(this.harmonyShortcutCaptureOwner);
    this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
    this.clearMoonlightContextualGuideRetry();
    this.pipLifecycleGeneration += 1;
    this.pipPrepareInFlight = false;
    this.pipTransferInProgress = false;
    this.foregroundRestoreInProgress = false;
    this.clearPipRestoreTimer();
    this.reconnectGeneration += 1;
    this.reconnectWindow = null;
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = false;
    this.clearReconnectTimer();
    this.clearTerminalRouteExitTimer();
    this.unregisterMoonlightNetworkMonitor();
    this.sheetReopenGeneration += 1;
    this.cancelSheetReopen();
    this.pendingSheetMode = 'none';
    this.showSessionSheet = false;
    this.routeExitAfterSheetDisappear = false;
    this.showModifierPanel = false;
    this.showShortcutPanel = false;
    this.clearMoonlightVirtualKeyboardFocusSchedule();
    this.clearMoonlightPhysicalKeyboardFocusSchedule();
    this.physicalKeyboardProxyFocused = false;
    this.physicalKeyboardLayoutPromptVisible = false;
    this.cancelMoonlightSurfaceLeave();
    this.moonlightRemoteSurfaceHovered = false;
    this.moonlightToolbarLocalPointerHovered = false;
    this.moonlightMacCursorWakePending = false;
    this.moonlightMacCursorLastWakeAttemptAtMs = 0;
    this.restoreMoonlightSystemPointer('page-disappear');
    void this.setMoonlightSystemBarsHidden(false, 'page-disappear');
    this.closeMoonlightRoute('stream-page-disappear');
    if (!this.isDesktopDevice && this.sessionWindowId.length === 0) {
      void this.setMoonlightPreferredOrientation(
        window.Orientation.UNSPECIFIED, 'MOONLIGHT-UNSPECIFIED');
    }
    if (!this.windowPresentationRetired) { void this.stopMoonlightBackgroundTask(); }
    this.stopDiagnosticsPolling();
    this.clearElapsedTimer();
    if (this.snapshotUnsubscribe !== null) {
      this.snapshotUnsubscribe();
      this.snapshotUnsubscribe = null;
    }
    if (this.accountScopeUnsubscribe !== null) {
      this.accountScopeUnsubscribe();
      this.accountScopeUnsubscribe = null;
    }
  }

  private async setMoonlightPreferredOrientation(
    orientation: window.Orientation, label: string
  ): Promise<void> {
    const requestGeneration: number = ++this.orientationRequestGeneration;
    const startedAt: number = Date.now();
    const requestedName: DiagnosticWindowOrientation =
      this.diagnosticOrientationName(orientation);
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) {
        if (requestGeneration === this.orientationRequestGeneration &&
            orientation !== window.Orientation.UNSPECIFIED) {
          this.orientationApplied = true;
          this.syncConnectStage();
        }
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'setPreferredOrientation skipped label=' + label + ' reason=no-context');
        recordDiagnosticWindowObservation('failed', requestedName, 'unknown', 'failed',
          requestGeneration, this.orientationApplied,
          Math.max(0, Date.now() - startedAt));
        this.scheduleMoonlightOrientationRestoreRetry(orientation, label, requestGeneration);
        return;
      }
      const win: window.Window = await window.getLastWindow(context);
      await win.setPreferredOrientation(orientation);
      if (requestGeneration !== this.orientationRequestGeneration) {
        recordDiagnosticWindowObservation('skipped', requestedName, 'unknown', 'superseded',
          requestGeneration, false, Math.max(0, Date.now() - startedAt));
        return;
      }
      this.orientationApplied = orientation !== window.Orientation.UNSPECIFIED ||
        !moonlightRequestsOrientation(this.isDesktopDevice, this.isPadDevice, this.sessionWindowId);
      this.syncConnectStage();
      if (orientation !== window.Orientation.UNSPECIFIED) {
        void this.setMoonlightSystemBarsHidden(true, 'orientation-' + label);
      }
      hilog.info(0x0014, 'MoonlightStreamUi',
        'setPreferredOrientation label=' + label + ' ok');
      recordDiagnosticWindowObservation('succeeded', requestedName, requestedName,
        'succeeded', requestGeneration, this.orientationApplied,
        Math.max(0, Date.now() - startedAt));
    } catch (error) {
      if (requestGeneration === this.orientationRequestGeneration &&
          orientation !== window.Orientation.UNSPECIFIED) {
        // Orientation control is best effort. Do not permanently withhold the
        // surface on a platform/window that declines the preference request.
        this.orientationApplied = true;
        this.syncConnectStage();
      }
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'setPreferredOrientation label=' + label + ' failed=' + JSON.stringify(error));
      recordDiagnosticWindowObservation('failed', requestedName, 'unknown', 'failed',
        requestGeneration, this.orientationApplied,
        Math.max(0, Date.now() - startedAt));
      this.scheduleMoonlightOrientationRestoreRetry(orientation, label, requestGeneration);
    }
  }

  private scheduleMoonlightOrientationRestoreRetry(orientation: window.Orientation,
    label: string, requestGeneration: number): void {
    if (orientation !== window.Orientation.UNSPECIFIED || label.indexOf('-RETRY') >= 0) {
      return;
    }
    setTimeout((): void => {
      if (this.orientationRequestGeneration === requestGeneration) {
        void this.setMoonlightPreferredOrientation(orientation, label + '-RETRY');
      }
    }, 250);
  }

  private diagnosticOrientationName(orientation: window.Orientation): DiagnosticWindowOrientation {
    if (orientation === window.Orientation.PORTRAIT) { return 'portrait'; }
    if (orientation === window.Orientation.LANDSCAPE) { return 'landscape'; }
    if (orientation === window.Orientation.AUTO_ROTATION) { return 'auto_rotation'; }
    if (orientation === window.Orientation.AUTO_ROTATION_PORTRAIT) {
      return 'auto_rotation_portrait';
    }
    if (orientation === window.Orientation.AUTO_ROTATION_LANDSCAPE) {
      return 'auto_rotation_landscape';
    }
    return 'unspecified';
  }

  /**
   * Phone and Pad Moonlight sessions share the same immersive window contract
   * as RDP, RustDesk and VNC. PC sessions are owned by RemoteSessionAbility's
   * frame controller instead and must not mutate EntryAbility system bars.
   */
  private async setMoonlightSystemBarsHidden(hidden: boolean, reason: string): Promise<void> {
    if (!moonlightUsesEntryAbilityImmersiveBars(
        this.isDesktopDevice, this.sessionWindowId)) { return; }
    const requestId: number = ++this.moonlightSystemBarRequestId;
    const forceApply: boolean = reason === 'foreground-restore' ||
      reason.indexOf('orientation-') === 0;
    const update: Promise<void> = this.moonlightSystemBarUpdate
      .catch((_error: Error): void => {})
      .then(async (): Promise<void> => {
        if (requestId !== this.moonlightSystemBarRequestId ||
            (!forceApply && this.moonlightSystemBarsHidden === hidden)) { return; }
        try {
          const context = this.getUIContext().getHostContext();
          if (!context) { return; }
          const win: window.Window = await window.getLastWindow(context);
          // Keep the ArkUI root behind system insets. Once the bars are hidden
          // the XComponent can use the complete physical display geometry.
          try { await win.setWindowLayoutFullScreen(true); } catch (_layoutError) {}
          let statusApplied: boolean = true;
          let navigationApplied: boolean = true;
          try {
            await win.setSpecificSystemBarEnabled('status', !hidden, false);
          } catch (error) {
            statusApplied = false;
            hilog.warn(0x0014, 'MoonlightStreamUi',
              'system status bar update failed reason=' + reason +
              ' error=' + JSON.stringify(error));
          }
          try {
            await win.setSpecificSystemBarEnabled('navigation', !hidden, false);
          } catch (error) {
            navigationApplied = false;
            hilog.warn(0x0014, 'MoonlightStreamUi',
              'system navigation bar update failed reason=' + reason +
              ' error=' + JSON.stringify(error));
          }
          try {
            await win.setSpecificSystemBarEnabled('navigationIndicator', !hidden, false);
          } catch (_indicatorError) {
            // Some API-23 device families expose only the navigation bar name.
          }
          if (requestId === this.moonlightSystemBarRequestId &&
              statusApplied && navigationApplied) {
            this.moonlightSystemBarsHidden = hidden;
          }
          hilog.info(0x0014, 'MoonlightStreamUi',
            'system bars=' + (hidden ? 'hidden' : 'restored') + ' reason=' + reason);
        } catch (error) {
          hilog.warn(0x0014, 'MoonlightStreamUi',
            'system bar transaction failed reason=' + reason +
            ' error=' + JSON.stringify(error));
        }
      });
    this.moonlightSystemBarUpdate = update;
    await update;
  }

  private routeLeaseValid(): boolean {
    return this.routeOwnerValidated && !this.launchOwnerDisposed &&
      Number.isSafeInteger(this.launchKey.requestId) && this.launchKey.requestId > 0 &&
      Number.isSafeInteger(this.launchKey.generation) && this.launchKey.generation > 0 &&
      Number.isSafeInteger(this.launchKey.ownerToken) && this.launchKey.ownerToken > 0 &&
      /^[0-9a-f]{32}$/.test(this.recoverySessionId) && this.recoveryBound &&
      this.serverUuid.trim() !== '' && Number.isSafeInteger(this.numericAppId) &&
      this.numericAppId > 0 && this.hostAddress.trim() !== '';
  }

  private routeOwnerMatches(scope: AccountScopeToken): boolean {
    if (!/^[0-9a-f]{64}$/.test(this.routeOwnerScopeFingerprint) ||
        !Number.isSafeInteger(this.routeAccountGeneration) || this.routeAccountGeneration <= 0 ||
        this.routeInstallationId.trim() === '' ||
        !Number.isSafeInteger(this.routeStoreInstanceId) || this.routeStoreInstanceId <= 0 ||
        scope.ownerScopeId.trim() === '' ||
        (this.reservedOwnerScopeId !== '' &&
          scope.ownerScopeId !== this.reservedOwnerScopeId)) {
      return false;
    }
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    return lease !== null && CloudStore.getInstance().isLeaseCurrent(lease) &&
      lease.ownerScopeId === scope.ownerScopeId && lease.generation === scope.generation &&
      moonlightOwnerScopeFingerprint(lease.ownerScopeId) === this.routeOwnerScopeFingerprint &&
      lease.generation === this.routeAccountGeneration &&
      moonlightInstallationId(lease.storeIdentity) === this.routeInstallationId &&
      lease.storeInstanceId === this.routeStoreInstanceId;
  }

  private disposeLaunchOwner(): void {
    if (this.launchOwnerDisposed || !Number.isSafeInteger(this.launchKey.ownerToken) ||
        this.launchKey.ownerToken <= 0) { return; }
    this.launchOwnerDisposed = true;
    this.hostService.disposeOwner(this.launchKey.ownerToken);
  }

  private onMoonlightXComponentLoad = (): void => {
    if (!this.sessionReserved || this.routeTerminated) { return; }
    try { rdpnapi.registerNativeXComponent(); } catch (_) {}
    this.pollMoonlightSurface(0);
  }

  private moonlightCanvasViewport(widthPx: number = this.rendererSurfaceWidthPx,
    heightPx: number = this.rendererSurfaceHeightPx): CanvasViewport {
    return {
      surfaceWidth: Math.max(1, widthPx > 0 ? widthPx : this.surfaceWidthPx),
      surfaceHeight: Math.max(1, heightPx > 0 ? heightPx : this.surfaceHeightPx),
      sourceWidth: Math.max(1, this.streamWidth),
      sourceHeight: Math.max(1, this.streamHeight),
      freePanInsetRatio: 0
    };
  }

  private adoptMoonlightDesktopFlipMode(mode: MoonlightDesktopFlipMode,
    reason: string, preserveCanvasFocus: boolean): boolean {
    const previousMode: MoonlightDesktopFlipMode = this.moonlightDesktopFlipMode;
    const previousState: MoonlightDesktopFlipState = moonlightDesktopFlipState(previousMode);
    const previousTransform: CanvasTransform = {
      scale: this.moonlightCanvasTransform.scale,
      panX: this.moonlightCanvasTransform.panX,
      panY: this.moonlightCanvasTransform.panY,
      rotation: this.moonlightCanvasTransform.rotation
    };
    const normalized: MoonlightDesktopFlipMode = normalizeMoonlightDesktopFlipMode(mode);
    const state: MoonlightDesktopFlipState = moonlightDesktopFlipState(normalized);
    const pan: MoonlightDesktopFlipPan = preserveCanvasFocus ?
      reprojectMoonlightDesktopFlipPan(this.moonlightDesktopFlipMode, normalized,
        this.moonlightCanvasTransform.panX, this.moonlightCanvasTransform.panY) :
      { panX: 0, panY: 0 };
    this.moonlightDesktopFlipMode = normalized;
    this.moonlightVisualFlipX = state.visualFlipX;
    this.moonlightVisualFlipY = state.visualFlipY;
    this.moonlightControlFlipX = state.controlFlipX;
    this.moonlightControlFlipY = state.controlFlipY;
    this.moonlightCanvasTransform = {
      scale: this.moonlightCanvasTransform.scale,
      panX: pan.panX,
      panY: pan.panY,
      rotation: 0
    };
    if (this.rendererHandle > 0) {
      if (!this.submitMoonlightCanvasTransform()) {
        this.moonlightDesktopFlipMode = previousMode;
        this.moonlightVisualFlipX = previousState.visualFlipX;
        this.moonlightVisualFlipY = previousState.visualFlipY;
        this.moonlightControlFlipX = previousState.controlFlipX;
        this.moonlightControlFlipY = previousState.controlFlipY;
        this.moonlightCanvasTransform = previousTransform;
        return false;
      }
      this.syncMoonlightSystemPointer('desktop-flip-' + reason, true);
    }
    hilog.info(0x0014, 'MoonlightStreamUi',
      'desktopFlipApplied reason=' + reason + ' mode=' + normalized +
      ' visualX=' + (state.visualFlipX ? '1' : '0') +
      ' visualY=' + (state.visualFlipY ? '1' : '0') +
      ' controlX=' + (state.controlFlipX ? '1' : '0') +
      ' controlY=' + (state.controlFlipY ? '1' : '0') +
      ' renderer=' + this.rendererHandle.toString());
    this.captureMoonlightOrientation(0, reason === 'user' ? (normalized === 'reset' ? 3 : 2) : 1);
    return true;
  }

  private captureMoonlightOrientation(observation: number = 0, source: number = 0): void {
    try {
      const snapshot = rdpnapi.moonlightGetStreamSnapshot({
        requestId: this.launchKey.requestId, generation: this.launchKey.generation,
        ownerToken: this.launchKey.ownerToken
      });
      const recorded: boolean = recordVideoOrientation('moonlight', snapshot.sessionId,
        diagnosticMoonlightRuntimeFacts(snapshot as MoonlightNativeStreamSnapshot), this.moonlightControlFlipX,
        this.moonlightControlFlipY, source, observation,
        this.moonlightVisualFlipX ? 1 : 0, this.moonlightVisualFlipY ? 1 : 0);
      if (observation > 0) {
        appToast(recorded ? t('moonlight.moonlightstreampage.5b404d', undefined, '画面状态已写入抓取日志', this.i18nRevision) : t('moonlight.moonlightstreampage.2c1ee9', undefined, '请先开启 Moonlight 日志抓取', this.i18nRevision), recorded ? AppToastKind.SUCCESS : AppToastKind.ERROR);
      }
    } catch (_err) {}
  }

  private setMoonlightDesktopFlipMode(mode: MoonlightDesktopFlipMode): void {
    if (!this.isDesktopDevice && this.sessionWindowId.length === 0) {
      appToast(t('moonlight.moonlightstreampage.b784ff', undefined, '仅鸿蒙 PC Moonlight 会话支持画面翻转', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const normalized: MoonlightDesktopFlipMode = normalizeMoonlightDesktopFlipMode(mode);
    const previousMode: MoonlightDesktopFlipMode = this.moonlightDesktopFlipMode;
    if (!this.desktopFlipStore.save(getContext(this) as common.Context,
      this.routeOwnerScopeFingerprint, this.hostId, normalized)) {
      appToast(t('moonlight.moonlightstreampage.6c066b', undefined, '本机画面翻转设置保存失败，未应用更改', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.cancelActiveMoonlightTouches();
    this.clearMoonlightPhysicalPointerFollow(true);
    if (!this.adoptMoonlightDesktopFlipMode(normalized, 'user', true)) {
      this.desktopFlipStore.save(getContext(this) as common.Context,
        this.routeOwnerScopeFingerprint, this.hostId, previousMode);
      appToast(t('moonlight.moonlightstreampage.30f181', undefined, '画面翻转提交失败，已保留原设置', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.refreshMoonlightHostScope();
    appToast(normalized === 'reset' ? t('moonlight.moonlightstreampage.023b7e', undefined, '画面与控制层已复位', this.i18nRevision) : t('moonlight.moonlightstreampage.b84a1c', undefined, '翻转设置已保存', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private submitMoonlightCanvasTransform(): boolean {
    if (this.rendererHandle <= 0) { return false; }
    try {
      this.resolveMoonlightKeyboardCanvasOffset();
      const transformVersion: number = rdpnapi.setRendererCanvasTransform(this.rendererHandle,
        this.moonlightCanvasTransform.scale,
        this.moonlightCanvasTransform.panX,
        this.moonlightCanvasTransform.panY + this.keyboardCanvasOffsetY, 0,
        this.moonlightVisualFlipX, this.moonlightVisualFlipY);
      if (!Number.isSafeInteger(transformVersion) || transformVersion <= 0) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'canvas transform rejected renderer=' + this.rendererHandle.toString());
        return false;
      }
      this.geometryGeneration = Math.min(Number.MAX_SAFE_INTEGER,
        this.geometryGeneration + 1);
      this.invalidatePhysicalPointerGeometry();
      this.moonlightRendererCanvasTransformPendingVersion = transformVersion;
      this.updatePhysicalPointerGeometryForCanvasTransform(
        this.moonlightCanvasViewportSnapshot ?? this.moonlightCanvasViewport());
      return true;
    } catch (error) {
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'canvas transform submit failed: ' + JSON.stringify(error));
      return false;
    }
  }

  private bindMoonlightCanvasTransform(widthPx: number, heightPx: number,
    preserve: boolean): void {
    const next: CanvasViewport = this.moonlightCanvasViewport(widthPx, heightPx);
    const previous: CanvasViewport | null = this.moonlightCanvasViewportSnapshot;
    if (this.moonlightCanvasTransformInitialized && previous !== null &&
      (previous.surfaceWidth !== next.surfaceWidth ||
        previous.surfaceHeight !== next.surfaceHeight ||
        previous.sourceWidth !== next.sourceWidth ||
        previous.sourceHeight !== next.sourceHeight)) {
      // Rebase is deterministic only between gesture sequences. Ending the
      // current sequence prevents the next pinch update from combining an old
      // center/scale snapshot with a resized or reparented surface.
      this.cancelActiveMoonlightTouches();
      this.clearMoonlightPhysicalPointerFollow(true);
    }
    if (preserve && this.moonlightCanvasTransformInitialized &&
      this.moonlightCanvasTransformModified &&
      this.moonlightCanvasViewportSnapshot !== null) {
      this.moonlightCanvasTransform = rebaseCanvasTransform(
        this.moonlightCanvasTransform, this.moonlightCanvasViewportSnapshot, next);
    } else {
      this.moonlightCanvasTransform = baseCanvasTransform('fit', 100, next);
      this.moonlightCanvasTransformModified = false;
    }
    this.refreshMoonlightCanvasTransformModified(next);
    this.moonlightCanvasViewportSnapshot = next;
    this.moonlightCanvasTransformInitialized = true;
    this.submitMoonlightCanvasTransform();
  }

  private refreshMoonlightCanvasTransformModified(viewport: CanvasViewport): void {
    this.moonlightCanvasTransformModified = canvasTransformDiffersFromBaseline(
      this.moonlightCanvasTransform, baseCanvasTransform('fit', 100, viewport));
  }

  private onMoonlightPinchZoomSettingChange(): void {
    this.cancelActiveMoonlightTouches();
    this.clearMoonlightPhysicalPointerFollow(true);
    if (!this.moonlightPinchZoomEnabled) {
      this.moonlightCanvasTransformModified = false;
      if (this.rendererHandle > 0) {
        this.bindMoonlightCanvasTransform(
          this.rendererSurfaceWidthPx, this.rendererSurfaceHeightPx, false);
      } else {
        // A reconnect/PIP rebind must not revive a transform that was disabled
        // while the native surface was temporarily unavailable.
        this.moonlightCanvasTransformInitialized = false;
        this.moonlightCanvasViewportSnapshot = null;
      }
    }
  }

  private resetMoonlightCanvasTransformFromMenu(): void {
    this.cancelActiveMoonlightTouches();
    this.clearMoonlightPhysicalPointerFollow(true);
    if (this.rendererHandle > 0) {
      this.bindMoonlightCanvasTransform(
        this.rendererSurfaceWidthPx, this.rendererSurfaceHeightPx, false);
    } else {
      this.moonlightCanvasTransformModified = false;
      this.moonlightCanvasTransformInitialized = false;
      this.moonlightCanvasViewportSnapshot = null;
    }
    appToast(t('moonlight.moonlightstreampage.dc0f18', undefined, 'Moonlight 画面已恢复适应窗口', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private pollMoonlightSurface(attempt: number): void {
    this.stopSurfacePoll();
    const waitingForSurface: boolean = !this.streamStartAttempted || this.surfaceSuspended;
    if (!this.pageActive || !this.sessionReserved || this.routeTerminated ||
        !waitingForSurface || this.appInBackground || attempt >= 80) { return; }
    try {
      const surface: string = this.xComponentController.getXComponentSurfaceId();
      if (surface.trim() !== '') { this.onMoonlightSurface(surface); return; }
    } catch (_) {}
    this.surfacePollTimer = setTimeout((): void => {
      this.surfacePollTimer = -1;
      this.pollMoonlightSurface(attempt + 1);
    }, 50);
  }

  private stopSurfacePoll(): void {
    if (this.surfacePollTimer >= 0) {
      clearTimeout(this.surfacePollTimer);
      this.surfacePollTimer = -1;
    }
  }

  private beginSurfaceFrameRecovery(surfaceId: string): void {
    this.surfaceRecoveryGeneration += 1;
    const generation: number = this.surfaceRecoveryGeneration;
    this.clearSurfaceRecoveryTimer();
    this.confirmSurfaceFrame(generation, surfaceId, 0);
  }

  private confirmSurfaceFrame(generation: number, surfaceId: string, attempt: number): void {
    if (!this.pageActive || this.routeTerminated || this.surfaceSuspended ||
        !this.surfaceRecovering || generation !== this.surfaceRecoveryGeneration ||
        surfaceId !== this.surfaceId) {
      return;
    }
    const confirmed = this.sessionCoordinator.confirmSurfaceFrameForRoute(
      this.hostId, this.appId, surfaceId);
    if (confirmed.accepted) {
      this.presentationRepairAttempts = 0;
      this.resetDiagnosticsSampling();
      this.setSurfaceRecovering(false);
      this.setConnectStageVisible(false);
      this.firstFrameSeen = true;
      this.clampAndPublishTrackpadCursor();
      if (!this.appInBackground) {
        this.setNativeInputSuspended(false, 'surface_detached');
        this.refreshNativeInputReadiness();
        void this.prepareMoonlightPipForForeground();
      }
      return;
    }
    if (confirmed.code !== 'surface_frame_pending' || attempt >= 79) {
      this.phase = 'failed';
      this.errorCode = 'decoder_failed';
      this.recoverMoonlightPresentation(attempt >= 79 ?
        'surface-first-frame-timeout' : 'surface-frame-confirm-failed');
      return;
    }
    this.surfaceRecoveryTimer = setTimeout((): void => {
      this.surfaceRecoveryTimer = -1;
      this.confirmSurfaceFrame(generation, surfaceId, attempt + 1);
    }, 100);
  }

  private clearSurfaceRecoveryTimer(): void {
    if (this.surfaceRecoveryTimer >= 0) {
      clearTimeout(this.surfaceRecoveryTimer);
      this.surfaceRecoveryTimer = -1;
    }
  }

  private onMoonlightSurface(surfaceId: string): void {
    if (surfaceId.trim() !== '') {
      this.pageSurfaceId = surfaceId;
    }
    // The first phone surface is often published with the old portrait size.
    // Starting common-c before the final landscape geometry is observable can
    // negotiate a stale presentation size. Geometry-only changes are resized
    // in place below, but stream admission still waits for the stable layout.
    if (!this.surfaceLayoutReady) { return; }
    if (this.renderPreservedInPip || this.pipTransferInProgress ||
        this.foregroundRestoreInProgress) {
      // The page XComponent can be recreated while the independent PIP
      // free-node owns the native renderer. Keep the page ID for restore but
      // never redirect the process-global native surface away from PIP.
      return;
    }
    if (this.pageActive && !this.routeTerminated && this.reconnectWindow !== null &&
        this.nativeSessionId <= 0 && surfaceId.trim() !== '') {
      this.surfaceId = surfaceId;
      this.surfaceSuspended = false;
      this.setSurfaceRecovering(true);
      this.scheduleReconnectDecision(this.reconnectWindow.generation, 0);
      return;
    }
    const rebinding: boolean = this.streamStartAttempted && this.surfaceSuspended;
    if (!this.pageActive || !this.sessionReserved || this.routeTerminated ||
        (this.streamStartAttempted && !rebinding) || !this.routeLeaseValid() ||
        surfaceId.trim() === '') { return; }
    this.surfaceId = surfaceId;
    try {
      if (!rdpnapi.setXComponentSurfaceId(surfaceId, this.surfaceWidthPx, this.surfaceHeightPx)) {
        this.recoverMoonlightPresentation('surface-bind-failed');
        return;
      }
      this.nativeSurfaceAttached = true;
      this.rendererHandle = rdpnapi.initRenderer(this.xcId, this.surfaceWidthPx, this.surfaceHeightPx);
    } catch (_) {
      this.rendererHandle = -1;
    }
    if (this.rendererHandle <= 0) {
      this.phase = 'failed'; this.errorCode = 'decoder_failed';
      this.recoverMoonlightPresentation('renderer-init-failed');
      return;
    }
    this.rendererSurfaceWidthPx = this.surfaceWidthPx;
    this.rendererSurfaceHeightPx = this.surfaceHeightPx;
    this.bindMoonlightCanvasTransform(this.surfaceWidthPx, this.surfaceHeightPx, rebinding);
    this.holdMoonlightFrameReveal(!rebinding && !this.firstFrameSeen);
    if (rebinding) {
      const rebound = this.sessionCoordinator.rebindSurfaceForRoute(
        this.hostId, this.appId, this.rendererHandle, surfaceId);
      if (!rebound.accepted) {
        this.phase = 'failed'; this.errorCode = 'decoder_failed';
        this.recoverMoonlightPresentation('surface-rebind-failed');
        return;
      }
      this.surfaceSuspended = false;
      this.setSurfaceRecovering(true);
      this.beginSurfaceFrameRecovery(surfaceId);
      return;
    }
    this.streamStartAttempted = true;
    const result = this.sessionCoordinator.start(this.sessionStartRequest(true));
    if (result.code === 'reconnect_reserved') {
      this.nativeSessionId = -1;
      return;
    }
    if (!result.accepted) {
      this.phase = 'failed'; this.errorCode = 'internal';
      if (this.pageActive) {
        appToast(t('moonlight.moonlightstreampage.d990f2', undefined, '串流启动失败（', this.i18nRevision) + result.code + t('common.punct.close_paren', undefined, '）', this.i18nRevision), AppToastKind.ERROR);
      }
      this.closeMoonlightRoute('stream-start-failed');
      return;
    }
    this.nativeSessionId = result.nativeSessionId;
    this.refreshMoonlightPresentationLease();
    this.bindMoonlightNetworkToCurrentSession();
    this.sessionCoordinator.setReconnectEnabledForRoute(
      this.hostId, this.appId, this.effectiveSettings.network.autoReconnect &&
      this.effectiveSettings.network.reconnectBudgetMs > 0);
    this.armCodecFallback();
  }

  /** An automatically chosen AV1/HEVC stream gets one retry on the next codec if the decoder fails before a frame. */
  private armCodecFallback(): void {
    this.codecFallbackEncoded = '';
    const snapshot: MoonlightEffectiveSettings | null = decodeMoonlightEffectiveSettings(this.effectiveSettingsEncoded);
    if (snapshot === null) { return; }
    const fallback: MoonlightEffectiveSettings | null =
      moonlightCodecFallbackSettings(snapshot, probeMoonlightHardwareDecoderCapabilities());
    const encoded: string = fallback === null ? '' : encodeMoonlightEffectiveSettings(fallback);
    if (encoded !== '' && this.sessionCoordinator.armCodecFallbackForRoute(this.hostId, this.appId)) {
      this.codecFallbackEncoded = encoded;
    }
  }

  /** The decoder failed before the first frame: resume once with the next codec. */
  private applyCodecFallbackIfTriggered(): void {
    if (!this.sessionCoordinator.takeCodecFallbackForRoute(this.hostId, this.appId)) { return; }
    const fallback: MoonlightEffectiveSettings | null = decodeMoonlightEffectiveSettings(this.codecFallbackEncoded);
    this.codecFallbackEncoded = '';
    if (fallback === null) { return; }
    this.effectiveSettingsEncoded = encodeMoonlightEffectiveSettings(fallback);
    this.effectiveSettings = fallback.effective;
    this.qualityRestartReconnect = true;
  }

  private resizeActiveMoonlightRenderer(width: number, height: number): void {
    if (this.rendererHandle <= 0 ||
        (this.rendererSurfaceWidthPx === width &&
          this.rendererSurfaceHeightPx === height)) {
      return;
    }
    if (!moonlightCanResizeRendererInPlace(
        this.streamStartAttempted, this.nativeSessionId, this.surfaceSuspended,
        this.renderPreservedInPip || this.pipTransferInProgress ||
          this.foregroundRestoreInProgress)) {
      // Admission-in-flight and detached/PIP surfaces are owned by another
      // lifecycle transition. Their eventual Surface callback performs the
      // generation-bearing renderer replacement.
      return;
    }
    try {
      rdpnapi.resizeRenderer(this.rendererHandle, width, height);
      this.rendererSurfaceWidthPx = width;
      this.rendererSurfaceHeightPx = height;
      this.bindMoonlightCanvasTransform(width, height, true);
    } catch (_) {
      this.recoverMoonlightPresentation('surface-resize-failed');
    }
  }

  private onMoonlightSurfaceAreaChange(newArea: Area): void {
    this.surfaceWidthVp = Math.max(1, newArea.width as number);
    this.surfaceHeightVp = Math.max(1, newArea.height as number);
    this.clampAndPublishTrackpadCursor();
    this.reflowMoonlightModifierPanels();
    const width: number = Math.max(1, Math.round(vp2px(this.surfaceWidthVp)));
    const height: number = Math.max(1, Math.round(vp2px(this.surfaceHeightVp)));
    this.surfaceWidthPx = width;
    this.surfaceHeightPx = height;
    this.geometryGeneration += 1;
    this.invalidatePhysicalPointerGeometry();
    const layoutReady: boolean = width > 1 && height > 1 &&
      (this.isDesktopDevice || this.sessionWindowId.length > 0 ||
        this.surfaceWidthVp > this.surfaceHeightVp);
    const becameReady: boolean = layoutReady && !this.surfaceLayoutReady;
    this.surfaceLayoutReady = layoutReady;
    this.syncConnectStage();
    if (!layoutReady) { return; }
    this.resizeActiveMoonlightRenderer(width, height);
    if (becameReady && (!this.streamStartAttempted || this.surfaceSuspended || this.reconnectWindow !== null)) {
      if (this.pageSurfaceId.trim() !== '') {
        this.onMoonlightSurface(this.pageSurfaceId);
      } else {
        this.pollMoonlightSurface(0);
      }
    }
    if (this.pipPrepared) {
      const size: RemoteSessionPipContentSize = this.moonlightPipSize();
      const presentationLease: RemoteSessionServiceLease | null =
        this.currentMoonlightPresentationLease();
      if (presentationLease !== null) {
        RemoteSessionPipService.getInstance().updateContentSize(
          size.width, size.height, presentationLease);
      }
    }
  }

  private reserveMoonlightSession(scope: AccountScopeToken): void {
    if (!this.pageActive || !this.routeLeaseValid() || this.hostId === '' || this.appId === '') {
      this.phase = 'failed';
      this.errorCode = 'internal';
      return;
    }
    try {
      const capabilities = rdpnapi.moonlightGetBridgeCapabilities();
      this.nativeRuntimeAvailable = capabilities.bridgeCompiled;
      this.nativeHostControlReady = capabilities.hostControlReady;
      this.nativeStreamingTransportReady = capabilities.transportReady;
    } catch (_) {
      this.nativeRuntimeAvailable = false;
      this.nativeHostControlReady = false;
      this.nativeStreamingTransportReady = false;
    }
    this.reservedOwnerScopeId = scope.ownerScopeId;
    this.reservedAccountGeneration = scope.generation;
    const result = this.sessionCoordinator.reserve(this.sessionStartRequest(false));
    this.sessionReserved = result.accepted;
    hilog.info(0x0014, 'MoonlightStreamUi',
      'reserve result=' + result.code +
      ' generation=' + (result.state === null ? 'none' : result.state.generation.toString()));
    if (!result.accepted) {
      this.phase = 'failed';
      this.errorCode = 'internal';
      this.disposeLaunchOwner();
      this.routeTerminated = true;
    }
  }

  private sessionStartRequest(includeSurface: boolean): MoonlightSessionStartRequest {
    const request: MoonlightSessionStartRequest = {
      ownerScopeId: this.reservedOwnerScopeId,
      accountGeneration: this.reservedAccountGeneration,
      hostId: this.hostId,
      appId: this.appId,
      hostAddress: this.hostAddress,
      runtimeAvailable: this.nativeRuntimeAvailable,
      hostControlReady: this.nativeHostControlReady,
      streamingTransportReady: this.nativeStreamingTransportReady,
      hostControlAlreadyLaunched: true,
      launchKey: this.launchKey,
      serverUuid: this.serverUuid,
      numericAppId: this.numericAppId,
      configuredBitrateKbps: this.configuredBitrateKbps,
      effectiveSettingsEncoded: this.effectiveSettingsEncoded,
      resetRemoteInputBeforeAdmission: this.resetRemoteInputBeforeAdmission,
      // HarmonyOS PC AVCodec surfaces publish a producer texture transform
      // that is not present on the released Phone/Pad path. Bind this choice
      // to the exact launch reservation so reconnect/rebind cannot silently
      // switch presentation contracts inside one native generation.
      desktopSurfaceCompatibility:
        this.isDesktopDevice || this.sessionWindowId.length > 0
    };
    if (includeSurface) {
      request.rendererHandle = this.rendererHandle;
      request.surfaceWidth = this.surfaceWidthPx;
      request.surfaceHeight = this.surfaceHeightPx;
      request.surfaceId = this.surfaceId;
    }
    return request;
  }

  private onMoonlightSurfaceDestroyed(surfaceId: string): void {
    if (surfaceId.trim() !== '' && surfaceId === this.pageSurfaceId) {
      this.pageSurfaceId = '';
    }
    if (this.renderPreservedInPip || this.pipTransferInProgress ||
        this.foregroundRestoreInProgress) {
      // The destroyed callback belongs to the page XComponent. PIP owns a
      // different free-node surface and remains the only native renderer.
      return;
    }
    if (this.surfaceId !== '' &&
        surfaceId.trim() !== '' && surfaceId !== this.surfaceId) {
      return;
    }
    // This callback is the authoritative ArkUI window-detach boundary. A
    // terminal route must not skip it: closeMoonlightRoute() deliberately
    // releases the renderer asynchronously after PIP teardown, and that work
    // must never treat an already detached page window as live.
    if (this.routeTerminated) {
      this.destroyDetachedMoonlightSurface();
      return;
    }
    if (this.reconnectWindow !== null && this.nativeSessionId <= 0) {
      this.flushInput('surface-destroyed-during-reconnect');
      this.setNativeInputSuspended(true, 'surface_detached');
      this.surfaceRecoveryGeneration += 1;
      this.clearSurfaceRecoveryTimer();
      this.setSurfaceRecovering(true);
      this.surfaceSuspended = true;
      this.destroyDetachedMoonlightSurface();
      if (!this.appInBackground) { this.pollMoonlightSurface(0); }
      return;
    }
    if (!this.streamStartAttempted || this.nativeSessionId <= 0) {
      this.destroyDetachedMoonlightSurface();
      this.closeMoonlightRoute('surface-destroyed-before-stream');
      return;
    }
    this.flushInput('surface-destroyed');
    this.setNativeInputSuspended(true, 'surface_detached');
    const suspended = this.sessionCoordinator.suspendSurfaceForRoute(this.hostId, this.appId);
    if (!suspended.accepted) {
      this.recoverMoonlightPresentation('surface-suspend-failed');
      return;
    }
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.setSurfaceRecovering(true);
    this.surfaceSuspended = true;
    this.destroyDetachedMoonlightSurface();
    if (!this.appInBackground) { this.pollMoonlightSurface(0); }
  }

  private recoverMoonlightPresentation(reason: string): void {
    if (this.routeTerminated) { return; }
    if (this.nativeSessionId <= 0) { this.closeMoonlightRoute(reason); return; }
    this.flushInput(reason);
    this.setNativeInputSuspended(true, 'surface_detached');
    this.setSurfaceRecovering(true);
    hilog.warn(0x0014, 'MoonlightStreamUi', 'presentation unavailable; transport retained reason=' + reason);
    if (this.presentationRepairAttempts >= 3) { this.setConnectStageVisible(true); return; }
    if (this.presentationRepairTimer >= 0) { return; }
    this.presentationRepairAttempts++;
    const sessionId: number = this.nativeSessionId;
    const generation: number = this.launchKey.generation;
    this.presentationRepairTimer = setTimeout((): void => {
      this.presentationRepairTimer = -1;
      if (this.routeTerminated || this.nativeSessionId !== sessionId || this.launchKey.generation !== generation) { return; }
      if (!this.suspendMoonlightRendererForBackground('presentation-repair')) {
        this.recoverMoonlightPresentation('suspend-retry'); return;
      }
      if (!this.appInBackground && this.sessionViewVisible) { this.pollMoonlightSurface(0); }
    }, this.presentationRepairAttempts * 500);
  }

  private closeMoonlightRoute(reason: string): void {
    if (this.windowPresentationRetired) { return; }
    HarmonySystemKeyCapture.getInstance().deactivate(this.harmonyShortcutCaptureOwner);
    this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
    if (this.routeTerminated) { return; }
    this.clearMoonlightPhysicalPointerFollow(true);
    this.moonlightPhysicalMouseButtonsDown = [];
    this.moonlightPhysicalMouseButtonDown = false;
    if (this.recoveryBound) {
      const action: MoonlightSessionRecoveryTerminalAction =
        this.requestedTerminalAction === 'none' ?
          'disconnect' : this.requestedTerminalAction;
      this.recoveryRuntime.requestTerminal(action, Date.now());
    }
    this.sessionCoordinator.setReconnectEnabledForRoute(this.hostId, this.appId, false);
    this.routeTerminated = true;
    if (this.presentationRepairTimer >= 0) { clearTimeout(this.presentationRepairTimer); this.presentationRepairTimer = -1; }
    this.physicalKeyboardLayoutPromptVisible = false;
    this.restoreMoonlightSystemPointer('route-close-' + reason);
    this.reconnectGeneration += 1;
    this.reconnectWindow = null;
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = false;
    this.clearReconnectTimer();
    this.unregisterMoonlightNetworkMonitor();
    this.stopSurfacePoll();
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.setSurfaceRecovering(false);
    this.surfaceSuspended = false;
    this.flushInput(reason);
    this.clearMoonlightKeyboardAutoOpen();
    this.restoreMoonlightKeyboardAvoidMode();
    this.keyboardOpen = false;
    this.showModifierPanel = false;
    this.showShortcutPanel = false;
    this.resetMoonlightImeSession('route-close');
    if (this.showController) {
      this.setVirtualControllerMode(false, false);
      this.showController = false;
      this.controllerEditing = false;
    }
    this.setNativeInputSuspended(true, 'surface_detached');
    if (this.nativeSessionId > 0 && !this.surfaceSuspended) {
      const detached = this.sessionCoordinator.suspendSurfaceForRoute(
        this.hostId, this.appId);
      this.surfaceSuspended = detached.accepted;
    }
    this.sessionCoordinator.cancelForRoute(this.hostId, this.appId, reason);
    this.disposeLaunchOwner();
    void this.stopMoonlightBackgroundTask();
    this.releaseRendererAfterPresentationTeardown(reason);
    this.stopDiagnosticsPolling();
    this.sessionReserved = false;
    this.streamStartAttempted = true;
    this.surfaceId = '';
    this.pageSurfaceId = '';
    this.pipPrepared = false;
    this.pipPrepareInFlight = false;
    // Keep the presentation ownership flags until the asynchronous PIP
    // teardown completes. They distinguish a late page-XComponent destroy
    // callback from destruction of the process-global PIP surface.
    this.pipLifecycleGeneration += 1;
    this.clearPipRestoreTimer();
    this.nativeSessionId = -1;
    this.inputReady = false;
    this.controllerReady = false;
    this.physicalControllerPathReady = false;
    this.audioReady = false;
    this.inputSuspensionAppliedOwnerToken = 0;
    if (this.pageActive) {
      this.phase = 'failed';
      this.errorCode = reason === 'renderer-init-failed' ? 'decoder_failed' : 'internal';
    }
  }

  private async terminateMoonlightSession(
    action: 'disconnect' | 'quit'
  ): Promise<void> {
    if (action === 'disconnect') {
      this.disconnectMoonlightImmediately('user-disconnect');
      return;
    }
    if (this.terminationBusy) { return; }
    this.terminationBusy = true;
    if (this.routeTerminated) {
      const settled: boolean = await this.sessionCoordinator.stopForLifecycle(
        'terminal-route-exit', 6500);
      this.terminationBusy = false;
      if (settled) {
        const sheetWasVisible: boolean = this.showSessionSheet;
        this.closeSheet();
        this.requestSessionSurfaceClose(sheetWasVisible);
      } else if (this.pageActive) {
        this.setConnectStageVisible(true);
        appToast(t('moonlight.moonlightstreampage.bc500a', undefined, '本地串流仍在安全收尾，请稍后再返回', this.i18nRevision), AppToastKind.INFO);
      }
      return;
    }
    this.flushInput(action === 'quit' ? 'quit_host_app' : 'disconnect_local');
    this.setNativeInputSuspended(true, 'surface_detached');

    let presentationStopped: boolean = false;
    try {
      presentationStopped = await this.stopMoonlightBackgroundPresentation();
    } catch (_error) {
      presentationStopped = false;
    }
    if (!presentationStopped) {
      this.terminationBusy = false;
      if (this.pageActive) {
        appToast(t('moonlight.moonlightstreampage.717192', undefined, '系统画中画仍在安全收尾，请稍后重试', this.i18nRevision), AppToastKind.INFO);
      }
      return;
    }
    this.requestedTerminalAction = action;
    this.recoveryRuntime.requestTerminal(action, Date.now());
    this.sessionCoordinator.setReconnectEnabledForRoute(this.hostId, this.appId, false);

    let stopped: boolean = false;
    let hostQuitConfirmed: boolean = false;
    let hostQuitCode: string = '';
    let hostQuitReceiptRecorded: boolean = false;
    try {
      stopped = await this.sessionCoordinator.stopForLifecycle(
        action === 'quit' ? 'user-quit-host-app' : 'user-disconnect', 6500);
      if (action === 'quit' && stopped) {
        const view: MoonlightHostLocalView =
          this.localViewService.loadHost(this.hostId, Date.now());
        const lease: AccountSessionLease | null = view.lease;
        const ownerToken: number =
          MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
        const context: MoonlightHostContext | null = view.ok && view.host !== null &&
          view.paired && lease !== null && CloudStore.getInstance().isLeaseCurrent(lease) &&
          lease.ownerScopeId === this.reservedOwnerScopeId &&
          lease.generation === this.reservedAccountGeneration &&
          view.host.serverUuid === this.serverUuid && ownerToken > 0 ?
          moonlightRuntimeContext(view.host, lease, ownerToken, ownerToken,
            view.serverCertificateSha256, this.effectiveSettings, 8000) : null;
        if (context !== null) {
          let result: MoonlightHostServiceResult | null = null;
          try {
            result = await this.hostService.quit(
              context, this.numericAppId, true);
          } finally {
            this.hostService.disposeOwner(ownerToken);
          }
          if (result !== null) {
            hostQuitCode = result.code;
            const native = result.nativeResult;
            hostQuitReceiptRecorded = true;
            const markerCleared: boolean =
              this.recoveryRuntime.acceptHostQuitReceipt(
                this.reservedOwnerScopeId, this.reservedAccountGeneration,
                this.hostId, this.appId, {
                  code: result.code,
                  preflightTruth: native === null ?
                    'not_attempted' : native.preflightTruth,
                  actionTruth: native === null ?
                    'not_attempted' : native.actionTruth,
                  postconditionTruth: native === null ?
                    'not_attempted' : native.postconditionTruth,
                  idempotent: native !== null && native.idempotent
                }, Date.now());
            hostQuitConfirmed = markerCleared ||
              (result.ok && native !== null &&
                native.postconditionTruth === 'confirmed');
          }
        }
      }
    } catch (_error) {
      hostQuitCode = action === 'quit' ? 'native_exception' : '';
    } finally {
      if (action === 'quit' && stopped && !hostQuitReceiptRecorded) {
        // Stream teardown is already input-neutral, but the host mutation was
        // never observed. Move the durable marker to explicit uncertainty so
        // the next process performs a read-only serverinfo preflight.
        this.recoveryRuntime.acceptHostQuitReceipt(
          this.reservedOwnerScopeId, this.reservedAccountGeneration,
          this.hostId, this.appId, {
            code: hostQuitCode === '' ? 'outcome_unknown' : hostQuitCode,
            preflightTruth: 'not_attempted', actionTruth: 'not_attempted',
            postconditionTruth: 'unknown', idempotent: false
          }, Date.now());
      }
      if (this.pageActive) {
        if (!stopped) {
          appToast(t('moonlight.moonlightstreampage.86981d', undefined, '本地串流仍在安全收尾，已保留恢复记录', this.i18nRevision), AppToastKind.INFO);
        } else if (action === 'quit' && !hostQuitConfirmed) {
          appToast(t('moonlight.moonlightstreampage.5aba94', undefined, '主机应用退出结果未确认', this.i18nRevision) +
              (hostQuitCode === '' ? '' : t('common.punct.open_paren', undefined, '（', this.i18nRevision) + hostQuitCode + t('common.punct.close_paren', undefined, '）', this.i18nRevision)) +
              t('moonlight.moonlightstreampage.5c9007', undefined, '，已保留恢复记录', this.i18nRevision), AppToastKind.ERROR);
        } else if (action === 'quit') {
          appToast(t('moonlight.moonlightstreampage.b0e77f', undefined, '主机应用已安全结束', this.i18nRevision), AppToastKind.SUCCESS);
        }
      }
      if (!stopped) {
        // Keep the route visible and occupied until the exact native terminal
        // receipt arrives. Leaving now would make the host list actionable
        // while the process-wide media owner is still legitimately draining.
        this.setConnectStageVisible(true);
        this.terminationBusy = false;
        return;
      }
      try {
        const sheetWasVisible: boolean = this.showSessionSheet;
        this.closeMoonlightRoute(action === 'quit' ?
          (hostQuitConfirmed ? 'host-app-quit' : 'host-app-quit-uncertain') :
          'user-disconnect');
        this.closeSheet();
        this.requestSessionSurfaceClose(sheetWasVisible);
      } finally {
        this.terminationBusy = false;
      }
    }
  }

  /**
   * Navigation must respond in the same frame as the toolbar/back gesture.
   * closeMoonlightRoute() requests the typed native terminal transition and
   * keeps the shared protocol registry occupied until its receipt arrives, so
   * the page never needs to remain visible while common-c drains.
   */
  private disconnectMoonlightImmediately(
    reason: string,
    waitForSheetDisappear: boolean = this.showSessionSheet
  ): void {
    if (this.terminationBusy) { return; }
    this.terminationBusy = true;
    try {
      if (!this.routeTerminated) {
        this.requestedTerminalAction = 'disconnect';
        if (this.recoveryBound) { this.recoveryRuntime.requestTerminal('disconnect', Date.now()); }
        this.sessionCoordinator.setReconnectEnabledForRoute(
          this.hostId, this.appId, false);
        this.closeMoonlightRoute(reason);
      }
      this.closeSheet();
    } finally {
      this.terminationBusy = false;
      this.requestSessionSurfaceClose(waitForSheetDisappear);
    }
  }

  private frameMotionEnabled(): boolean {
    try {
      const prefs = preferences.getPreferencesSync(getContext(this), { name: 'RemoteDesktopAppPrefs' });
      return prefs.getSync(REMOTE_FRAME_MOTION_ENABLED_KEY, REMOTE_FRAME_MOTION_DEFAULT_ENABLED) as boolean;
    } catch (_error) {
      return REMOTE_FRAME_MOTION_DEFAULT_ENABLED;
    }
  }

  private holdMoonlightFrameReveal(freshStream: boolean): void {
    this.frameRevealHeldHandle = -1;
    this.frameRevealWanted = false;
    if (this.rendererHandle <= 0 ||
      !remoteFrameMotionHoldsFirstFrame(this.frameMotionEnabled(), freshStream, this.renderPreservedInPip)) {
      return;
    }
    this.frameRevealWanted = true;
    this.tryHoldMoonlightFrameReveal();
  }

  /** The renderer takes the cover only once its session exists, which is after the page made it: tried until then. */
  private tryHoldMoonlightFrameReveal(): void {
    if (!this.frameRevealWanted || this.rendererHandle <= 0) { return; }
    if (rdpnapi.holdRendererFrameReveal(this.rendererHandle)) {
      this.frameRevealWanted = false;
      this.frameRevealHeldHandle = this.rendererHandle;
    }
  }

  private startMoonlightFrameReveal(): void {
    const handle: number = this.frameRevealHeldHandle;
    this.frameRevealHeldHandle = -1;
    if (handle <= 0) {
      return;
    }
    if (handle !== this.rendererHandle) {
      rdpnapi.cancelRendererFrameMotion(handle);
      return;
    }
    const origin: RemoteFrameMotionOrigin = remoteFrameMotionRandomOrigin(Math.random(), Math.random());
    const started: boolean = rdpnapi.startRendererFrameReveal(handle, origin.x, origin.y, true);
    hilog.info(0x0014, 'MoonlightStreamUi', 'frame-motion reveal origin=%{public}s started=%{public}s',
      origin.x.toFixed(2) + ',' + origin.y.toFixed(2), started ? '1' : '0');
  }

  private cancelMoonlightFrameReveal(): void {
    const handle: number = this.frameRevealHeldHandle;
    this.frameRevealHeldHandle = -1;
    if (handle > 0) {
      rdpnapi.cancelRendererFrameMotion(handle);
    }
  }

  private destroyMoonlightRenderer(): void {
    this.frameRevealHeldHandle = -1;
    this.clearMoonlightPhysicalPointerFollow(true);
    const handle: number = this.rendererHandle;
    this.rendererHandle = -1;
    this.rendererSurfaceWidthPx = 0;
    this.rendererSurfaceHeightPx = 0;
    if (handle > 0) {
      try { rdpnapi.destroyRenderer(handle); } catch (_) {}
    }
  }

  private destroyDetachedMoonlightSurface(): void {
    if (this.nativeSurfaceAttached) {
      try { rdpnapi.markXComponentSurfaceDestroyed(); } catch (_) {}
    }
    this.nativeSurfaceAttached = false;
    this.destroyMoonlightRenderer();
    this.surfaceId = '';
  }

  private detachSurfaceAndDestroyMoonlightRenderer(): void {
    // This path releases or transfers a renderer while its ArkUI/FreeNode
    // Surface may still be alive. Do not publish the XComponent-destroyed
    // fence here: GL must be allowed to destroy its EGLSurface/window
    // reference before that same native window can be rebound.
    this.destroyMoonlightRenderer();
    this.nativeSurfaceAttached = false;
  }

  private clearPresentationReleaseRetry(): void {
    if (this.presentationReleaseRetryTimer >= 0) {
      clearTimeout(this.presentationReleaseRetryTimer);
      this.presentationReleaseRetryTimer = -1;
    }
  }

  /**
   * PiPWindow may still own the free-node surface after the route has already
   * been closed. Keep exactly one retry chain and release the native surface /
   * renderer only after WMS reports a terminal controller state.
   */
  private releaseRendererAfterPresentationTeardown(reason: string): void {
    if (this.presentationReleaseActive) { return; }
    this.presentationReleaseActive = true;
    const generation: number = ++this.presentationReleaseGeneration;
    this.clearPresentationReleaseRetry();
    const attempt = (): void => {
      if (generation !== this.presentationReleaseGeneration) { return; }
      const pending: Promise<boolean> = this.stopMoonlightBackgroundPresentation()
        .catch((_error: Error): boolean => false);
      this.presentationTeardown = pending;
      pending.then((stopped: boolean): void => {
        if (generation !== this.presentationReleaseGeneration) { return; }
        if (!stopped) {
          this.presentationReleaseRetryTimer = setTimeout((): void => {
            this.presentationReleaseRetryTimer = -1;
            attempt();
          }, 250);
          return;
        }
        this.clearPresentationReleaseRetry();
        this.detachSurfaceAndDestroyMoonlightRenderer();
        this.pipSurfaceId = '';
        this.pipTransferInProgress = false;
        this.renderPreservedInPip = false;
        this.foregroundRestoreInProgress = false;
        this.presentationLease = null;
        this.presentationReleaseActive = false;
        this.windowCloseResolve?.(); this.windowCloseResolve = null;
        hilog.info(0x0014, 'MoonlightStreamUi',
          'presentation renderer released after terminal PIP reason=' + reason);
      }).catch((_error: Error): void => {
        if (generation !== this.presentationReleaseGeneration) { return; }
        this.presentationReleaseRetryTimer = setTimeout((): void => {
          this.presentationReleaseRetryTimer = -1;
          attempt();
        }, 250);
      });
    };
    attempt();
  }

  private onRemoteDesktopBgFlagChange(): void {
    if (this.sessionWindowId.length > 0) { return; }
    const background: boolean = this.currentMoonlightAbilityBackgroundState();
    if (background) { this.cancelPendingMoonlightDisappearDecision(); }
    this.applyMoonlightAbilityBackground(background);
  }

  private onSessionWindowBackgroundChange(): void {
    if (this.sessionWindowId.length === 0) { return; }
    const background: boolean = this.currentMoonlightAbilityBackgroundState();
    if (background) { this.cancelPendingMoonlightDisappearDecision(); }
    this.applyMoonlightAbilityBackground(background);
  }

  private currentMoonlightAbilityBackgroundState(): boolean {
    return this.sessionWindowId.length > 0 ? this.sessionWindowBackground :
      (AppStorage.get<boolean>('remoteDesktopBgFlag') ?? this.appBackgroundSignal);
  }

  private cancelPendingMoonlightDisappearDecision(): void {
    if (this.pendingDisappearDecisionTimer >= 0) {
      clearTimeout(this.pendingDisappearDecisionTimer);
      this.pendingDisappearDecisionTimer = -1;
    }
    this.disappearDecisionGeneration += 1;
  }


  private applyMoonlightAbilityBackground(isBackground: boolean): void {
    if (!isBackground && !this.sessionViewVisible) { return; }
    const changed: boolean = this.appInBackground !== isBackground;
    if (isBackground && changed) { this.sessionViewVisibilityGeneration++; }
    this.appInBackground = isBackground;
    if (isBackground) {
      HarmonySystemKeyCapture.getInstance().deactivate(this.harmonyShortcutCaptureOwner);
    this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
    } else {
      this.syncHarmonyShortcutCapture('ability-foreground');
    }
    if (isBackground) {
      this.restoreMoonlightSystemPointer('ability-background');
    } else {
      this.syncMoonlightSystemPointer('ability-foreground', true);
    }
    if (!isBackground && this.pageActive && !this.routeTerminated) {
      void this.setMoonlightSystemBarsHidden(true, 'foreground-restore');
      this.scheduleMoonlightPhysicalKeyboardFocus('foreground-restore');
    }
    if (!changed || !this.pageActive || this.routeTerminated) { return; }
    if (isBackground) {
      void this.enterMoonlightBackground();
      return;
    }
    this.scheduleMoonlightContextualGuide();
    void this.restoreMoonlightForeground();
  }

  private moonlightPipSize(): RemoteSessionPipContentSize {
    return resolveRemoteSessionPipContentSize(
      this.streamWidth, this.streamHeight, this.surfaceWidthPx, this.surfaceHeightPx);
  }

  private refreshMoonlightPresentationLease(): RemoteSessionServiceLease | null {
    if (!this.routeLeaseValid() || this.nativeSessionId <= 0 || this.hostId.trim() === '') {
      return null;
    }
    const lease: RemoteSessionServiceLease = {
      protocol: 'moonlight',
      hostId: this.hostId,
      sessionId: this.nativeSessionId,
      generation: this.launchKey.generation,
      ownerToken: this.launchKey.ownerToken
    };
    this.presentationLease = cloneRemoteSessionServiceLease(lease);
    return cloneRemoteSessionServiceLease(lease);
  }

  private currentMoonlightPresentationLease(): RemoteSessionServiceLease | null {
    return this.presentationLease === null ? null :
      cloneRemoteSessionServiceLease(this.presentationLease);
  }

  private presentationLeaseCurrent(lease: RemoteSessionServiceLease): boolean {
    return remoteSessionServiceLeaseEquals(this.presentationLease, lease) && !this.routeTerminated &&
      this.routeLeaseValid();
  }

  private moonlightBackgroundInfo(hasVideo: boolean): RemoteSessionBgInfo {
    const keepAudio: boolean = this.effectiveSettings.audio.enabled && this.audioReady &&
      this.effectiveSettings.background.allowAudioInBackground;
    return {
      hostId: this.hostId,
      sessionId: this.nativeSessionId,
      resumeRemoteSession: true,
      protocolLabel: 'Moonlight',
      // Keep host addresses out of system notifications and media metadata.
      hostAddress: this.hostId,
      hasAudio: keepAudio,
      hasVideo: hasVideo,
      windowId: this.sessionWindowId
    };
  }

  private async enterMoonlightBackground(): Promise<void> {
    if (!this.pageActive || !this.appInBackground || this.routeTerminated ||
        this.nativeSessionId <= 0) { return; }
    void this.startMoonlightBackgroundTask(false);
    const presentationLease: RemoteSessionServiceLease | null =
      this.currentMoonlightPresentationLease();
    if (presentationLease === null) {
      this.flushInput('background-without-presentation');
      this.setNativeInputSuspended(true, 'backgrounded');
      this.suspendMoonlightRendererForBackground('missing-presentation');
      return;
    }
    const lifecycleGeneration: number = ++this.pipLifecycleGeneration;
    this.clearPipRestoreTimer();
    this.pipRestoreAttempt = 0;
    this.foregroundRestoreInProgress = false;
    this.flushInput('ability-background');
    this.clearMoonlightKeyboardAutoOpen();
    this.restoreMoonlightKeyboardAvoidMode();
    this.keyboardOpen = false;
    this.resetMoonlightImeSession('background');
    this.setNativeInputSuspended(true, 'backgrounded');
    if (!this.effectiveSettings.background.allowAudioInBackground && this.audioReady) {
      const paused = this.sessionCoordinator.setAudioPausedForRoute(
        this.hostId, this.appId, true);
      this.audioPausedForBackground = paused.accepted;
    }

    let pipPreserved: boolean = false;
    const pipService: RemoteSessionPipService = RemoteSessionPipService.getInstance();
    const pipEnabled: boolean = this.liveViewEnabled && this.liveViewMode === LiveViewMode.AVSESSION;
    if (pipEnabled && this.firstFrameSeen &&
        pipService.isPreparedOrPreparing(presentationLease)) {
      this.pipTransferInProgress = true;
      try {
        const uiContext = this.getUIContext();
        const context: common.UIAbilityContext =
          uiContext.getHostContext() as common.UIAbilityContext;
        const size: RemoteSessionPipContentSize = this.moonlightPipSize();
        pipPreserved = await pipService.start(
          context, uiContext, size.width, size.height, presentationLease,
          (surface: RemoteSessionPipSurface, operationGeneration: number): Promise<boolean> =>
            this.attachMoonlightRendererToPipSurface(
              surface, operationGeneration, lifecycleGeneration, presentationLease),
          (reason: string): void => {
            this.handleMoonlightPipStopped(reason, presentationLease);
          },
          (surface: RemoteSessionPipSurface): void => {
            this.handleMoonlightPipSurfaceChanged(surface, presentationLease);
          });
      } catch (err) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'PIP auto-start failed: ' + JSON.stringify(err));
        pipPreserved = false;
      }
    }
    if (lifecycleGeneration !== this.pipLifecycleGeneration || !this.appInBackground ||
        this.routeTerminated || !this.presentationLeaseCurrent(presentationLease)) {
      if (remoteSessionServiceLeaseEquals(this.presentationLease, presentationLease)) {
        this.pipTransferInProgress = false;
      }
      await pipService.stop(presentationLease);
      return;
    }
    this.pipTransferInProgress = false;
    this.renderPreservedInPip = pipPreserved;
    if (!pipPreserved) {
      await pipService.stop(presentationLease);
      if (lifecycleGeneration !== this.pipLifecycleGeneration || !this.appInBackground || this.routeTerminated) { return; }
      if (!this.suspendMoonlightRendererForBackground('pip-unavailable')) {
        this.recoverMoonlightPresentation('background-surface-suspend-failed');
      }
    }
    const hasBackgroundVideo: boolean = pipPreserved && this.rendererHandle > 0;
    await this.startMoonlightBackgroundTask(hasBackgroundVideo);
    await this.startMoonlightLiveView(hasBackgroundVideo);
  }

  private suspendMoonlightRendererForBackground(reason: string): boolean {
    if (this.routeTerminated || this.nativeSessionId <= 0) { return false; }
    if (!this.surfaceSuspended) {
      const suspended = this.sessionCoordinator.suspendSurfaceForRoute(this.hostId, this.appId);
      if (!suspended.accepted) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'surface suspend rejected reason=' + reason + ' code=' + suspended.code);
        return false;
      }
    }
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.surfaceSuspended = true;
    this.setSurfaceRecovering(true);
    this.destroyMoonlightRenderer();
    this.nativeSurfaceAttached = false;
    this.surfaceId = '';
    this.pipSurfaceId = '';
    this.renderPreservedInPip = false;
    hilog.info(0x0014, 'MoonlightStreamUi',
      'renderer suspended without disconnect reason=' + reason);
    return true;
  }

  private async attachMoonlightRendererToPipSurface(surface: RemoteSessionPipSurface,
    operationGeneration: number, lifecycleGeneration: number,
    presentationLease: RemoteSessionServiceLease): Promise<boolean> {
    const pipService: RemoteSessionPipService = RemoteSessionPipService.getInstance();
    if (!this.pageActive || !this.appInBackground || this.routeTerminated ||
        lifecycleGeneration !== this.pipLifecycleGeneration ||
        !this.presentationLeaseCurrent(presentationLease) ||
        !pipService.isOperationCurrent(operationGeneration, presentationLease) ||
        this.nativeSessionId <= 0 || this.rendererHandle <= 0 || !this.firstFrameSeen ||
        surface.surfaceId.trim() === '' || surface.surfaceWidth <= 0 || surface.surfaceHeight <= 0) {
      return false;
    }
    this.flushInput('pip-surface-transfer');
    this.setNativeInputSuspended(true, 'pip_entered');
    const suspended = this.sessionCoordinator.suspendSurfaceForRoute(this.hostId, this.appId);
    if (!suspended.accepted) { return false; }
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.surfaceSuspended = true;
    this.setSurfaceRecovering(true);
    this.destroyMoonlightRenderer();
    this.nativeSurfaceAttached = false;

    try {
      if (!rdpnapi.setXComponentSurfaceId(surface.surfaceId, surface.surfaceWidth, surface.surfaceHeight)) { return false; }
      this.nativeSurfaceAttached = true;
      this.rendererHandle = rdpnapi.initRenderer(this.xcId, surface.surfaceWidth, surface.surfaceHeight);
    } catch (_) {
      this.rendererHandle = -1;
    }
    if (this.rendererHandle <= 0 || lifecycleGeneration !== this.pipLifecycleGeneration ||
        !this.presentationLeaseCurrent(presentationLease) ||
        !pipService.isOperationCurrent(operationGeneration, presentationLease)) {
      this.suspendMoonlightRendererForBackground('pip-renderer-init-failed');
      return false;
    }
    this.rendererSurfaceWidthPx = surface.surfaceWidth;
    this.rendererSurfaceHeightPx = surface.surfaceHeight;
    this.bindMoonlightCanvasTransform(surface.surfaceWidth, surface.surfaceHeight, true);
    this.surfaceId = surface.surfaceId;
    this.pipSurfaceId = surface.surfaceId;
    const rebound = this.sessionCoordinator.rebindSurfaceForRoute(
      this.hostId, this.appId, this.rendererHandle, surface.surfaceId);
    if (!rebound.accepted) {
      this.suspendMoonlightRendererForBackground('pip-surface-rebind-failed');
      return false;
    }
    this.surfaceSuspended = false;
    const frameReady: boolean = await this.waitForMoonlightPipFrame(
      surface.surfaceId, operationGeneration, lifecycleGeneration, presentationLease);
    if (!frameReady || !pipService.isOperationCurrent(operationGeneration, presentationLease)) {
      this.suspendMoonlightRendererForBackground('pip-first-frame-timeout');
      return false;
    }
    this.setSurfaceRecovering(false);
    this.firstFrameSeen = true;
    this.renderPreservedInPip = true;
    return true;
  }

  private async waitForMoonlightPipFrame(surfaceId: string,
    operationGeneration: number, lifecycleGeneration: number,
    presentationLease: RemoteSessionServiceLease): Promise<boolean> {
    const pipService: RemoteSessionPipService = RemoteSessionPipService.getInstance();
    for (let attempt: number = 0; attempt < 80; attempt++) {
      if (this.routeTerminated || !this.appInBackground ||
          lifecycleGeneration !== this.pipLifecycleGeneration ||
          !this.presentationLeaseCurrent(presentationLease) ||
          !pipService.isOperationCurrent(operationGeneration, presentationLease) ||
          this.surfaceSuspended || this.surfaceId !== surfaceId) {
        return false;
      }
      const confirmed = this.sessionCoordinator.confirmSurfaceFrameForRoute(
        this.hostId, this.appId, surfaceId);
      if (confirmed.accepted) { return true; }
      if (confirmed.code !== 'surface_frame_pending') { return false; }
      await new Promise<void>((resolve: () => void): void => {
        setTimeout(resolve, 100);
      });
    }
    return false;
  }

  private handleMoonlightPipSurfaceChanged(surface: RemoteSessionPipSurface,
    presentationLease: RemoteSessionServiceLease): void {
    if (!this.presentationLeaseCurrent(presentationLease) ||
        !this.renderPreservedInPip || this.foregroundRestoreInProgress ||
        this.rendererHandle <= 0 || surface.surfaceId !== this.pipSurfaceId ||
        surface.surfaceWidth <= 0 || surface.surfaceHeight <= 0) { return; }
    try {
      if (!rdpnapi.setXComponentSurfaceId(
          surface.surfaceId, surface.surfaceWidth, surface.surfaceHeight)) { return; }
      rdpnapi.resizeRenderer(this.rendererHandle, surface.surfaceWidth, surface.surfaceHeight);
      this.rendererSurfaceWidthPx = surface.surfaceWidth;
      this.rendererSurfaceHeightPx = surface.surfaceHeight;
      this.bindMoonlightCanvasTransform(surface.surfaceWidth, surface.surfaceHeight, true);
    } catch (err) {
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'PIP surface resize failed: ' + JSON.stringify(err));
    }
  }

  private handleMoonlightPipStopped(reason: string,
    presentationLease: RemoteSessionServiceLease): void {
    if (!this.presentationLeaseCurrent(presentationLease)) { return; }
    this.pipPrepared = false;
    if (this.foregroundRestoreInProgress || this.routeTerminated) { return; }
    if (this.renderPreservedInPip || this.pipSurfaceId !== '') {
      this.suspendMoonlightRendererForBackground('pip-stopped-' + reason);
    }
  }

  private async restoreMoonlightForeground(): Promise<void> {
    if (!this.pageActive || this.appInBackground || this.routeTerminated ||
        this.foregroundRestoreInProgress) { return; }
    void this.setMoonlightSystemBarsHidden(true, 'foreground-presentation');
    const lifecycleGeneration: number = ++this.pipLifecycleGeneration;
    this.foregroundRestoreInProgress = true;
    this.pipTransferInProgress = false;
    // Keep the connection task for the whole stream; in front only the audio mode is dropped.
    void this.startMoonlightBackgroundTask(false);
    const pipStopped: boolean = await this.stopMoonlightBackgroundPresentation();
    if (lifecycleGeneration !== this.pipLifecycleGeneration || this.routeTerminated ||
        this.appInBackground) {
      this.foregroundRestoreInProgress = false;
      return;
    }
    if (!pipStopped) {
      this.foregroundRestoreInProgress = false;
      this.scheduleMoonlightPipRestoreRetry();
      return;
    }
    if (this.renderPreservedInPip || this.pipSurfaceId !== '') {
      if (!this.suspendMoonlightRendererForBackground('foreground-pip-release')) {
        this.foregroundRestoreInProgress = false;
        this.recoverMoonlightPresentation('foreground-surface-suspend-failed');
        return;
      }
    }
    this.renderPreservedInPip = false;
    this.pipSurfaceId = '';
    this.foregroundRestoreInProgress = false;
    this.clearPipRestoreTimer();
    this.pipRestoreAttempt = 0;
    if (this.audioPausedForBackground) {
      const resumed = this.sessionCoordinator.setAudioPausedForRoute(
        this.hostId, this.appId, false);
      this.audioPausedForBackground = !resumed.accepted;
      if (!resumed.accepted) {
        hilog.warn(0x0014, 'MoonlightStreamUi', 'audio resume failed; connection retained');
      }
    }
    let candidateSurfaceId: string = this.pageSurfaceId;
    if (candidateSurfaceId.trim() === '') {
      try { candidateSurfaceId = this.xComponentController.getXComponentSurfaceId(); } catch (_) {}
    }
    if (candidateSurfaceId.trim() !== '') {
      this.onMoonlightSurface(candidateSurfaceId);
    } else {
      this.pollMoonlightSurface(0);
    }
    if (!this.surfaceSuspended && !this.surfaceRecovering) {
      this.setNativeInputSuspended(false, 'backgrounded');
      void this.prepareMoonlightPipForForeground();
    }
  }

  private scheduleMoonlightPipRestoreRetry(): void {
    if (this.pipRestoreTimer >= 0 || this.routeTerminated || this.appInBackground) { return; }
    this.pipRestoreAttempt += 1;
    if (this.pipRestoreAttempt > 6) {
      this.setSurfaceRecovering(true);
      appToast(t('moonlight.moonlightstreampage.097282', undefined, '画中画尚未释放，连接已保留；返回画面后可重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.pipRestoreTimer = setTimeout((): void => {
      this.pipRestoreTimer = -1;
      void this.restoreMoonlightForeground();
    }, 250);
  }

  private clearPipRestoreTimer(): void {
    if (this.pipRestoreTimer >= 0) {
      clearTimeout(this.pipRestoreTimer);
      this.pipRestoreTimer = -1;
    }
  }

  /**
   * The task is held for the whole stream and asked for in the foreground: a start first requested
   * from the background can be refused and then the process is frozen with the stream in it.
   */
  private async startMoonlightBackgroundTask(hasVideo: boolean = false, fromSnapshot: boolean = false): Promise<void> {
    if (!this.pageActive || this.routeTerminated || this.nativeSessionId <= 0) {
      return;
    }
    const generation: number = ++this.backgroundTaskGeneration;
    let context: common.UIAbilityContext;
    try {
      context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_) { return; }
    const info: RemoteSessionBgInfo = this.moonlightBackgroundInfo(hasVideo);
    const service: RemoteSessionBackgroundTaskService =
      RemoteSessionBackgroundTaskService.getInstance();
    // The member is registered from here on; a refusal is the coordinator's to retry.
    if (fromSnapshot) { this.snapshotTaskSessionId = info.sessionId; }
    const started: boolean = await service.startSessionTask(context, info);
    if (generation !== this.backgroundTaskGeneration || !this.pageActive || this.routeTerminated) {
      // Close already removes the member synchronously. A late start must not remove a newer registration.
      if (fromSnapshot && this.snapshotTaskSessionId === info.sessionId) { this.snapshotTaskSessionId = -1; }
      return;
    }
    this.backgroundTaskStarted = started;
    const retired: number = this.retiredBackgroundSessionId;
    if (retired > 0 && retired !== info.sessionId) {
      // The reconnected stream now holds its own member: the replaced stream's member can go.
      this.retiredBackgroundSessionId = -1;
      await service.stopSessionTask(context, retired, 'moonlight');
    }
  }

  private async startMoonlightLiveView(hasVideo: boolean): Promise<void> {
    if (!this.pageActive || !this.appInBackground || this.routeTerminated ||
        this.nativeSessionId <= 0) { return; }
    const presentationLease: RemoteSessionServiceLease | null =
      this.currentMoonlightPresentationLease();
    if (presentationLease === null) { return; }
    let context: common.UIAbilityContext;
    try {
      context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_) { return; }
    const info: RemoteSessionBgInfo = this.moonlightBackgroundInfo(hasVideo);
    const liveInfo: LiveViewConnectionInfo = {
      hostId: info.hostId,
      sessionId: info.sessionId,
      protocolLabel: info.protocolLabel,
      hostAddress: info.hostAddress,
      hasAudio: info.hasAudio,
      hasVideo: info.hasVideo,
      connectedAtMs: this.sessionStartedAtMs > 0 ? this.sessionStartedAtMs : Date.now()
    };
    const service: RemoteSessionLiveViewService = RemoteSessionLiveViewService.getInstance();
    const started: boolean = await service.reconcile(context, liveInfo, presentationLease);
    if (!this.presentationLeaseCurrent(presentationLease)) {
      if (started) { await service.stop(context, presentationLease); }
      return;
    }
    this.liveViewStarted = started;
    if (!this.appInBackground || this.routeTerminated) { return; }
    info.mediaSessionActive = service.isMediaSessionActive(presentationLease);
    await RemoteSessionBackgroundTaskService.getInstance().updateAudioPlaybackMode(context, info);
    if (started && info.hasAudio) {
      service.setMuteCommandCallback((mute: boolean): void => {
        if (!this.presentationLeaseCurrent(presentationLease)) { return; }
        const result = this.sessionCoordinator.setAudioPausedForRoute(
          this.hostId, this.appId, mute);
        if (result.accepted) { this.audioPausedForBackground = mute; }
      }, presentationLease);
    }
  }

  private async stopMoonlightBackgroundPresentation(): Promise<boolean> {
    const presentationLease: RemoteSessionServiceLease | null =
      this.currentMoonlightPresentationLease();
    if (presentationLease === null) { return true; }
    let context: common.UIAbilityContext | null = null;
    try {
      context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_) {}
    const liveViewService: RemoteSessionLiveViewService =
      RemoteSessionLiveViewService.getInstance();
    if (this.liveViewStarted || liveViewService.isActive(presentationLease)) {
      if (context !== null) {
        await liveViewService.stop(context, presentationLease);
      } else {
        await liveViewService.stopOwned(presentationLease);
      }
    }
    const stopped: boolean = await RemoteSessionPipService.getInstance().stop(presentationLease);
    if (remoteSessionServiceLeaseEquals(this.presentationLease, presentationLease)) {
      this.liveViewStarted = false;
      if (stopped) { this.pipPrepared = false; }
    }
    return stopped;
  }

  private async stopMoonlightBackgroundTask(): Promise<void> {
    this.backgroundTaskGeneration += 1;
    let context: common.UIAbilityContext;
    try {
      context = this.independentWindowContext ??
        this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_) {
      this.backgroundTaskStarted = false;
      return;
    }
    const retired: number = this.retiredBackgroundSessionId;
    this.retiredBackgroundSessionId = -1;
    if (retired > 0 && retired !== this.nativeSessionId) {
      await RemoteSessionBackgroundTaskService.getInstance().stopSessionTask(context, retired, 'moonlight');
    }
    await RemoteSessionBackgroundTaskService.getInstance().stopSessionTask(context, this.nativeSessionId, 'moonlight');
    this.backgroundTaskStarted = false;
  }

  private async prepareMoonlightPipForForeground(): Promise<void> {
    if (this.pipPrepareInFlight || this.appInBackground || this.routeTerminated) { return; }
    const presentationLease: RemoteSessionServiceLease | null = this.currentMoonlightPresentationLease();
    if (presentationLease === null) { return; }
    const pipService: RemoteSessionPipService = RemoteSessionPipService.getInstance();
    if (this.pipPrepared && pipService.isPrepared(presentationLease)) {
      const preparedSize: RemoteSessionPipContentSize = this.moonlightPipSize();
      pipService.updateContentSize(
        preparedSize.width, preparedSize.height, presentationLease);
      return;
    }
    const sessionActive: boolean = this.pageActive && this.nativeSessionId > 0 &&
      this.phase === 'streaming' && this.firstFrameSeen;
    const canPrepare: boolean = shouldPrepareRemoteSessionPip(
      this.liveViewEnabled, this.liveViewMode, sessionActive,
      this.rendererHandle > 0, this.surfaceId.trim() !== '' && !this.surfaceSuspended);
    if (!canPrepare) {
      this.pipPrepared = false;
      if (!sessionActive || !this.liveViewEnabled || this.liveViewMode !== LiveViewMode.AVSESSION) {
        await pipService.stop(presentationLease);
      }
      return;
    }
    const lifecycleGeneration: number = this.pipLifecycleGeneration;
    this.pipPrepareInFlight = true;
    try {
      const uiContext = this.getUIContext();
      const context: common.UIAbilityContext =
        uiContext.getHostContext() as common.UIAbilityContext;
      const size: RemoteSessionPipContentSize = this.moonlightPipSize();
      const restoreTarget: RemoteSessionPipRestoreTarget | null =
        this.moonlightPipRestoreTarget();
      if (this.sessionWindowId.length === 0 && restoreTarget === null) {
        this.pipPrepared = false;
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'PIP prepare deferred because stream-page restore handle is unavailable');
        return;
      }
      const prepared: boolean = await pipService.prepare(
        context, uiContext, size.width, size.height, presentationLease,
        (reason: string): void => {
          this.handleMoonlightPipStopped(reason, presentationLease);
        },
        (surface: RemoteSessionPipSurface): void => {
          this.handleMoonlightPipSurfaceChanged(surface, presentationLease);
        }, restoreTarget, null);
      if (lifecycleGeneration === this.pipLifecycleGeneration && !this.appInBackground &&
          !this.routeTerminated && this.presentationLeaseCurrent(presentationLease)) {
        this.pipPrepared = prepared;
      } else if (prepared) {
        await pipService.stop(presentationLease);
      }
    } catch (err) {
      if (remoteSessionServiceLeaseEquals(this.presentationLease, presentationLease)) {
        this.pipPrepared = false;
      }
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'PIP foreground prepare failed: ' + JSON.stringify(err));
    } finally {
      this.pipPrepareInFlight = false;
    }
  }

  private async moveMoonlightToPip(): Promise<void> {
    if (!this.pipPrepared && this.pipAvailable() &&
        !this.appInBackground && !this.routeTerminated) {
      await this.prepareMoonlightPipForForeground();
    }
    if (!this.pipAvailable() || !this.pipPrepared ||
        this.appInBackground || this.routeTerminated) {
      appToast(t('moonlight.moonlightstreampage.2135e6', undefined, '当前设备未能准备画中画', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    try {
      const context: common.UIAbilityContext =
        this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.moveAbilityToBackground();
    } catch (err) {
      appToast(t('moonlight.moonlightstreampage.b8d499', undefined, '进入画中画失败', this.i18nRevision), AppToastKind.ERROR);
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'moveAbilityToBackground failed: ' + JSON.stringify(err));
    }
  }

  private registerMoonlightNetworkMonitor(): void {
    if (this.networkMonitorRegistered || this.routeTerminated) { return; }
    this.bindMoonlightNetworkToCurrentSession();
    try {
      const monitor: connection.NetConnection = connection.createNetConnection(undefined, 5000);
      monitor.on('netAvailable', this.networkAvailableCallback);
      monitor.on('netLost', this.networkLostCallback);
      monitor.on('netUnavailable', this.networkUnavailableCallback);
      monitor.register((_error): void => {});
      this.networkConnection = monitor;
      this.networkMonitorRegistered = true;
    } catch (_) {
      this.networkConnection = null;
      this.networkMonitorRegistered = false;
    }
  }

  private unregisterMoonlightNetworkMonitor(): void {
    const monitor: connection.NetConnection | null = this.networkConnection;
    this.networkConnection = null;
    this.networkMonitorRegistered = false;
    this.networkBinding = {
      ownerToken: 0, nativeSessionId: -1, activeNetId: 0, unavailable: false
    };
    if (monitor === null) { return; }
    try { monitor.unregister((_error): void => {}); } catch (_) {}
  }

  private bindMoonlightNetworkToCurrentSession(): void {
    let activeNetId: number = 0;
    try {
      const current: connection.NetHandle = connection.getDefaultNetSync();
      activeNetId = moonlightNetIdIsValid(current.netId) ? current.netId : 0;
      this.networkAvailable = activeNetId > 0;
    } catch (_) {
      // Unknown is not treated as a confirmed outage. Native transport truth
      // still gates reconnect admission.
      this.networkAvailable = true;
    }
    this.networkBinding = {
      ownerToken: this.routeLeaseValid() ? this.launchKey.ownerToken : 0,
      nativeSessionId: this.nativeSessionId,
      activeNetId: activeNetId,
      unavailable: false
    };
  }

  private onMoonlightNetworkAvailable(handle: connection.NetHandle): void {
    if (!this.pageActive || this.routeTerminated) { return; }
    let defaultNetId: number = 0;
    try { defaultNetId = connection.getDefaultNetSync().netId; } catch (_) { return; }
    const callbackSessionId: number = moonlightNetworkCallbackSessionId(
      this.networkBinding, this.nativeSessionId, this.reconnectWindow !== null);
    if (!moonlightNetworkAvailableMatchesDefault(
        handle.netId, defaultNetId,
        this.launchKey.ownerToken, this.networkBinding.ownerToken,
        callbackSessionId, this.networkBinding.nativeSessionId)) { return; }
    const wasUnavailable: boolean = this.networkBinding.unavailable || !this.networkAvailable;
    this.networkBinding = {
      ownerToken: this.launchKey.ownerToken,
      nativeSessionId: callbackSessionId,
      activeNetId: handle.netId,
      unavailable: false
    };
    this.networkAvailable = true;
    if (this.reconnectWaiting && wasUnavailable && this.effectiveSettings.network.autoReconnect) {
      this.retryPreservedMoonlightConnection(); return;
    }
    if (this.reconnectWindow !== null && !this.reconnectInFlight &&
        !this.reconnectRuntimeLaunched) {
      this.scheduleReconnectDecision(this.reconnectWindow.generation, 0);
      return;
    }
    if (shouldResumeMoonlightInputAfterNetworkAvailable(
        wasUnavailable, this.reconnectWindow !== null,
        this.reconnectRuntimeLaunched, this.inputReady,
        this.routeLeaseValid() && !this.appInBackground &&
          !this.surfaceSuspended && !this.surfaceRecovering)) {
      this.setNativeInputSuspended(false, 'reconnect_started');
    }
  }

  private onMoonlightNetworkLost(handle: connection.NetHandle): void {
    const callbackSessionId: number = moonlightNetworkCallbackSessionId(
      this.networkBinding, this.nativeSessionId, this.reconnectWindow !== null);
    if (!moonlightNetworkLostMatches(
        this.networkBinding, handle.netId,
        this.launchKey.ownerToken, callbackSessionId)) { return; }
    this.applyMoonlightNetworkUnavailable(callbackSessionId);
  }

  private onMoonlightNetworkUnavailable(): void {
    try {
      const current: connection.NetHandle = connection.getDefaultNetSync();
      if (moonlightNetIdIsValid(current.netId)) {
        this.onMoonlightNetworkAvailable(current);
        return;
      }
    } catch (_) {
      // The callback itself is confirmed outage evidence when no default
      // network can be queried.
    }
    const callbackSessionId: number = moonlightNetworkCallbackSessionId(
      this.networkBinding, this.nativeSessionId, this.reconnectWindow !== null);
    if (this.networkBinding.ownerToken !== this.launchKey.ownerToken ||
        this.networkBinding.nativeSessionId !== callbackSessionId ||
        callbackSessionId <= 0) { return; }
    this.applyMoonlightNetworkUnavailable(callbackSessionId);
  }

  private applyMoonlightNetworkUnavailable(callbackSessionId: number): void {
    this.networkBinding = {
      ownerToken: this.launchKey.ownerToken,
      nativeSessionId: callbackSessionId,
      activeNetId: 0,
      unavailable: true
    };
    this.networkAvailable = false;
    if (!this.pageActive || this.routeTerminated) { return; }
    this.flushInput('network-lost');
    this.setNativeInputSuspended(true, 'reconnect_started');
  }

  private beginReconnectFromSnapshot(): void {
    if (!this.pageActive || this.routeTerminated) { return; }
    this.applyCodecFallbackIfTriggered();
    if (this.reconnectWindow !== null && !this.reconnectRuntimeLaunched &&
        (this.reconnectInFlight || this.reconnectTimer >= 0)) {
      return;
    }
    this.flushInput('transport-lost');
    this.setNativeInputSuspended(true, 'reconnect_started');
    this.presentationTeardown = this.stopMoonlightBackgroundPresentation()
      .catch((_error: Error): boolean => false);
    // Keep the old member until the reconnected stream holds its own: releasing first would leave a
    // stream reconnecting in the background with no task, and a new request there can be refused.
    if (this.nativeSessionId > 0) { this.retiredBackgroundSessionId = this.nativeSessionId; }
    this.backgroundTaskGeneration += 1;
    this.backgroundTaskStarted = false;
    this.nativeSessionId = -1;
    this.surfaceRecoveryGeneration += 1;
    this.clearSurfaceRecoveryTimer();
    this.setSurfaceRecovering(false);
    this.surfaceSuspended = false;
    this.disposeLaunchOwner();

    if (this.reconnectWindow !== null) {
      if (this.reconnectRuntimeLaunched) {
        this.reconnectWindow = moonlightReconnectAfterFailure(
          this.reconnectWindow, Date.now());
      }
      this.reconnectRuntimeLaunched = false;
      this.reconnectInFlight = false;
      if (!this.reconnectWaiting) { this.scheduleReconnectDecision(this.reconnectWindow.generation, 0); }
      return;
    }

    this.reconnectGeneration += 1;
    const window: MoonlightReconnectWindow = createMoonlightReconnectWindow(
      this.effectiveSettings.network.autoReconnect || this.qualityRestartReconnect,
      this.qualityRestartReconnect ?
        Math.max(30000, this.effectiveSettings.network.reconnectBudgetMs) :
        this.effectiveSettings.network.reconnectBudgetMs,
      Date.now(), this.reconnectGeneration);
    this.reconnectWindow = window;
    this.reconnectRuntimeLaunched = false;
    this.reconnectInFlight = false;
    if (!this.reconnectWaiting) { this.scheduleReconnectDecision(window.generation, 0); }
  }

  private scheduleReconnectDecision(generation: number, delayMs: number): void {
    this.clearReconnectTimer();
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation) ||
        this.routeTerminated) { return; }
    this.reconnectTimer = setTimeout((): void => {
      this.reconnectTimer = -1;
      this.driveReconnect(generation);
    }, Math.max(0, Math.min(120000, delayMs)));
  }

  private scheduleReconnectDeadline(generation: number, delayMs: number): void {
    this.clearReconnectTimer();
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation) ||
        this.routeTerminated) { return; }
    this.reconnectTimer = setTimeout((): void => {
      this.reconnectTimer = -1;
      if (moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation)) {
        this.giveUpReconnect(generation, 'reconnect-budget-exhausted');
      }
    }, Math.max(1, Math.min(120000, delayMs)));
  }

  private clearReconnectTimer(): void {
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private driveReconnect(generation: number): void {
    const window: MoonlightReconnectWindow | null = this.reconnectWindow;
    if (!this.pageActive || this.routeTerminated || this.reconnectWaiting || this.reconnectInFlight ||
        this.reconnectRuntimeLaunched ||
        !moonlightReconnectWindowIsCurrent(window, generation)) {
      return;
    }
    const decision: MoonlightReconnectDecision = moonlightReconnectDecision(
      window as MoonlightReconnectWindow, Date.now(), this.networkAvailable);
    if (decision.action === 'give_up') {
      this.giveUpReconnect(generation, 'reconnect-budget-exhausted');
      return;
    }
    if (decision.action !== 'attempt') {
      this.scheduleReconnectDecision(generation, Math.max(1, decision.delayMs));
      return;
    }
    void this.performReconnectAttempt(generation, decision);
  }

  private async performReconnectAttempt(generation: number,
    decision: MoonlightReconnectDecision): Promise<void> {
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation) ||
        this.reconnectInFlight || this.routeTerminated) { return; }
    let candidateSurfaceId: string = this.surfaceId;
    if (candidateSurfaceId.trim() === '') {
      try { candidateSurfaceId = this.xComponentController.getXComponentSurfaceId(); } catch (_) {}
    }
    if (candidateSurfaceId.trim() === '' || this.appInBackground) {
      this.scheduleReconnectDecision(generation, 200);
      return;
    }
    this.reconnectInFlight = true;
    const presentationStopped: boolean = await this.presentationTeardown;
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation) ||
        this.routeTerminated) {
      this.reconnectInFlight = false;
      return;
    }
    if (!presentationStopped) {
      this.presentationTeardown = this.stopMoonlightBackgroundPresentation()
        .catch((_error: Error): boolean => false);
      this.recordReconnectFailure(generation);
      return;
    }
    const surfaceEpoch: number = this.surfaceRecoveryGeneration;

    const scope: AccountScopeToken = AccountSessionCoordinator.getInstance().currentScope();
    const view: MoonlightHostLocalView = this.localViewService.loadHost(this.hostId, Date.now());
    const lease: AccountSessionLease | null = view.lease;
    if (!this.routeOwnerMatches(scope) || !view.ok || view.host === null || !view.paired ||
        lease === null || !CloudStore.getInstance().isLeaseCurrent(lease) ||
        view.host.serverUuid !== this.serverUuid ||
        lease.ownerScopeId !== this.reservedOwnerScopeId ||
        lease.generation !== this.reservedAccountGeneration) {
      this.giveUpReconnect(generation, 'reconnect-owner-or-trust-changed');
      return;
    }

    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const attemptTimeout: number = moonlightReconnectAttemptTimeoutMs(decision);
    const perOperationTimeout: number = Math.max(100, Math.min(2500,
      Math.floor(attemptTimeout / 2)));
    const context: MoonlightHostContext | null = moonlightRuntimeContext(
      view.host, lease, ownerToken, decision.attemptNumber,
      view.serverCertificateSha256, this.effectiveSettings, perOperationTimeout);
    const nextHostAddress: string = moonlightSelectedHostAddress(
      view.host, this.effectiveSettings);
    if (ownerToken <= 0 || context === null || nextHostAddress === '') {
      this.recordReconnectFailure(generation);
      return;
    }

    this.surfaceId = candidateSurfaceId;
    this.surfaceSuspended = false;
    this.detachSurfaceAndDestroyMoonlightRenderer();
    try {
      if (!rdpnapi.setXComponentSurfaceId(
          candidateSurfaceId, this.surfaceWidthPx, this.surfaceHeightPx)) {
        this.reconnectInFlight = false;
        this.hostService.disposeOwner(ownerToken);
        this.recordReconnectFailure(generation);
        return;
      }
      this.nativeSurfaceAttached = true;
      this.rendererHandle = rdpnapi.initRenderer(
        this.xcId, this.surfaceWidthPx, this.surfaceHeightPx);
    } catch (_) {
      this.rendererHandle = -1;
    }
    if (this.rendererHandle <= 0) {
      this.reconnectInFlight = false;
      this.hostService.disposeOwner(ownerToken);
      this.detachSurfaceAndDestroyMoonlightRenderer();
      this.recordReconnectFailure(generation);
      return;
    }
    this.rendererSurfaceWidthPx = this.surfaceWidthPx;
    this.rendererSurfaceHeightPx = this.surfaceHeightPx;
    this.bindMoonlightCanvasTransform(this.surfaceWidthPx, this.surfaceHeightPx, true);

    let launchConfiguration: MoonlightNativeLaunchConfiguration;
    const decoderCapabilities = probeMoonlightHardwareDecoderCapabilities();
    const decoderCapability = moonlightDecoderCapability(decoderCapabilities,
      this.effectiveSettings.video.codecPreference);
    try {
      const current: display.Display = display.getDefaultDisplaySync();
      launchConfiguration = moonlightLaunchConfiguration(
        this.effectiveSettings, current.width, current.height,
        decoderCapability.maxWidth, decoderCapability.maxHeight);
    } catch (_error) {
      launchConfiguration = moonlightLaunchConfiguration(this.effectiveSettings, 0, 0,
        decoderCapability.maxWidth, decoderCapability.maxHeight);
    }
    let result: MoonlightHostServiceResult = await this.hostService.resume(
      context, this.numericAppId, launchConfiguration);
    if (this.reconnectMayLaunch && result.code === 'action_rejected' && result.nativeResult !== null &&
        result.nativeResult.preflightTruth === 'confirmed' && !result.nativeResult.mutationMayHaveBeenSent) {
      // The host restarted and nothing runs there any more. Only a person asking to reconnect starts it again:
      // automatic attempts must not reopen a game that was closed on the host.
      result = await this.hostService.launch(context, this.numericAppId, launchConfiguration);
    }
    if (!this.pageActive || this.routeTerminated ||
        !moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation) ||
        !CloudStore.getInstance().isLeaseCurrent(lease) ||
        surfaceEpoch !== this.surfaceRecoveryGeneration ||
        candidateSurfaceId !== this.surfaceId || this.surfaceSuspended) {
      this.hostService.disposeOwner(ownerToken);
      this.reconnectInFlight = false;
      this.detachSurfaceAndDestroyMoonlightRenderer();
      return;
    }
    if (!result.ok || result.nativeResult === null) {
      hilog.warn(0x0014, 'MoonlightStreamUi', 'reconnect attempt=%{public}d code=%{public}s',
        decision.attemptNumber, result.code);
      this.hostService.disposeOwner(ownerToken);
      this.reconnectInFlight = false;
      this.detachSurfaceAndDestroyMoonlightRenderer();
      this.recordReconnectFailure(generation);
      return;
    }

    this.launchKey = result.key;
    this.launchOwnerDisposed = false;
    this.inputSuspensionAppliedOwnerToken = 0;
    this.hostAddress = nextHostAddress;
    const restarted = this.sessionCoordinator.restartAfterTransportLoss(
      this.sessionStartRequest(true));
    if (!restarted.accepted) {
      this.disposeLaunchOwner();
      this.reconnectInFlight = false;
      this.detachSurfaceAndDestroyMoonlightRenderer();
      this.recordReconnectFailure(generation);
      return;
    }
    this.nativeSessionId = restarted.nativeSessionId;
    this.refreshMoonlightPresentationLease();
    this.bindMoonlightNetworkToCurrentSession();
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = true;
    this.sessionCoordinator.setReconnectEnabledForRoute(
      this.hostId, this.appId, true);
    const activeWindow: MoonlightReconnectWindow | null = this.reconnectWindow;
    if (moonlightReconnectWindowIsCurrent(activeWindow, generation)) {
      const remainingMs: number = Math.max(1,
        (activeWindow as MoonlightReconnectWindow).deadlineAtMs - Date.now());
      this.scheduleReconnectDeadline(generation, remainingMs);
    }
  }

  private recordReconnectFailure(generation: number): void {
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation)) { return; }
    this.reconnectWindow = moonlightReconnectAfterFailure(
      this.reconnectWindow as MoonlightReconnectWindow, Date.now());
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = false;
    this.scheduleReconnectDecision(generation, 0);
  }

  private finishReconnect(): void {
    this.qualityRestartReconnect = false;
    this.reconnectMayLaunch = false;
    this.reconnectWaiting = false;
    this.reconnectGeneration += 1;
    this.reconnectWindow = null;
    this.reconnectInFlight = false;
    this.reconnectRuntimeLaunched = false;
    this.clearReconnectTimer();
    if (!this.appInBackground && !this.surfaceRecovering && !this.surfaceSuspended) {
      this.setNativeInputSuspended(false, 'reconnect_started');
    }
  }

  @State reconnectWaiting: boolean = false;
  /** The user asked to reconnect, so an app that is no longer running on the host may be started again. */
  private reconnectMayLaunch: boolean = false;

  private giveUpReconnect(generation: number, reason: string): void {
    hilog.warn(0x0014, 'MoonlightStreamUi', 'reconnect gave up reason=%{public}s', reason);
    this.qualityRestartReconnect = false;
    if (!moonlightReconnectWindowIsCurrent(this.reconnectWindow, generation)) { return; }
    if (reason === 'reconnect-owner-or-trust-changed') {
      this.closeMoonlightRoute(reason);
    } else {
      // Exhaustion ends this bounded attempt window, not the user's session
      // intent. Keep route ownership until explicit exit or a security boundary.
      this.clearReconnectTimer(); this.reconnectWaiting = true;
      this.reconnectInFlight = false;
    }
    this.phase = 'failed';
    this.errorCode = 'network_unreachable';
    this.setConnectStageVisible(true);
    if (this.pageActive) {
      appToast(t('moonlight.moonlightstreampage.cd4313', undefined, '连接恢复暂未成功，会话已保留；可重试或主动断开', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private nativeInputAvailable(): boolean {
    return this.inputReady && this.routeLeaseValid() && !this.inputSuspended;
  }

  private refreshNativeInputReadiness(): void {
    if (!this.routeLeaseValid()) {
      this.inputReady = false;
      this.controllerReady = false;
      this.physicalControllerPathReady = false;
      return;
    }
    try {
      const source = rdpnapi.moonlightGetStreamSnapshot({
        requestId: this.launchKey.requestId,
        generation: this.launchKey.generation,
        ownerToken: this.launchKey.ownerToken
      });
      this.inputReady = source.matched && source.inputReady && !source.terminal;
      this.controllerReady = this.inputReady && source.controllerReady;
      this.physicalControllerPathReady = this.inputReady &&
        source.physicalControllerReady;
      if (this.physicalControllerPathReady && !this.controllerCapabilitiesLogged) {
        this.controllerCapabilitiesLogged = true;
        this.watchMoonlightPads();
        logMoonlightControllerCapabilities();
      }
      if (this.inputReady) {
        // A crash-recovery reset is a one-shot admission boundary. A later
        // same-process network reconnect gets a fresh common-c session but
        // does not replay the expensive sweep after the first reset receipt.
        this.resetRemoteInputBeforeAdmission = false;
        this.scheduleMoonlightPhysicalKeyboardFocus('input-ready');
      }
      this.syncMoonlightSystemPointer('input-readiness');
      this.syncHarmonyShortcutCapture('input-readiness');
    } catch (_) {
      this.inputReady = false;
      this.controllerReady = false;
      this.physicalControllerPathReady = false;
      this.syncMoonlightSystemPointer('input-readiness-error');
      this.syncHarmonyShortcutCapture('input-readiness-error');
    }
  }

  private moonlightHardwareKeyOwner(): string {
    return this.nativeSessionId > 0 ? 'moonlight:' + this.nativeSessionId.toString() + ':' + this.sessionGeneration.toString() : '';
  }

  private sendMoonlightKey(code: number, pressed: boolean): boolean {
    const owner: string = this.moonlightHardwareKeyOwner();
    if (owner.length === 0 || (pressed && !this.sessionInputOwner.allowsInput())) { return false; }
    if (pressed && this.keyboardFocusBarrier.stopping()) {
      return this.keyboardFocusBarrier.enqueue(this.sessionInputOwner.guardedAction((): boolean => owner === this.moonlightHardwareKeyOwner() &&
        this.keyboardHardwareKeys.send(owner, code, pressed,
          (wire: number, down: boolean): boolean => this.sendMoonlightKeyNow(wire, down))));
    }
    return this.keyboardHardwareKeys.send(owner, code, pressed,
      (wire: number, down: boolean): boolean => this.sendMoonlightKeyNow(wire, down));
  }

  private neutralizeMoonlightBarrierKeys(): void {
    const owner: string = this.moonlightHardwareKeyOwner();
    const sameOwner: boolean = this.keyboardHardwareKeys.owns(owner);
    this.keyboardHardwareKeys.release(owner,
      (wire: number, down: boolean): boolean => this.sendMoonlightKeyNow(wire, down));
    if (sameOwner) { this.flushInput('ime-barrier-failed'); }
    this.keyboardHardwareKeys.forget();
  }

  private handleRetiredMoonlightEditorKey(event: KeyEvent, epoch: number): boolean {
    if (event.type === KeyType.Up && epoch === this.keyboardEditorEpoch - 1 &&
      this.keyboardRetiredKeyOwner === this.moonlightHardwareKeyOwner()) { this.handleMoonlightKey(event); }
    return true;
  }

  private sendMoonlightKeyNow(keyCode: number, pressed: boolean): boolean {
    if (pressed && this.moonlightModalOwnsInput() && !this.sessionInputOwner.actionAllowed()) { return false; }
    if (!this.nativeInputAvailable() || !Number.isSafeInteger(keyCode) || keyCode < 0) { return false; }
    try {
      const accepted: boolean = rdpnapi.moonlightSendKey({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        keyCode: keyCode,
        pressed: pressed,
        normalizedToUsLayout: true
      });
      return accepted;
    } catch (_) { return false; }
  }

  private sendMoonlightText(text: string): boolean {
    if (this.moonlightModalOwnsInput() && !this.sessionInputOwner.actionAllowed()) { return false; }
    if (!this.nativeInputAvailable() || text.length === 0) { return false; }
    try {
      return rdpnapi.moonlightSendText({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        text: text
      });
    } catch (_) { return false; }
  }

  private sendMoonlightKeyTap(keyCode: number): boolean {
    const pressed: boolean = this.sendMoonlightKey(keyCode, true);
    const released: boolean = this.sendMoonlightKey(keyCode, false);
    return pressed && released;
  }

  private openMoonlightKeyboard(automatic: boolean = false): void {
    // A manual open must not inherit an isolated helper state.
    if (!automatic && !this.keyboardOpen) {
      this.textHelperEditable = !this.textHelperKnownNonEditable;
      if (this.remoteTextInput.snapshot()?.source !== 'hostHelper') { this.textHelperHadExactFocus = false; }
    }
    if (this.keyboardOpen || this.keyboardImeActive) { return; }
    if (!this.inputReady || this.routeTerminated) {
      appToast(t('moonlight.moonlightstreampage.fd5c93', undefined, '键盘输入尚未就绪', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.closeMoonlightModifierSurfaces('open-keyboard');
    this.clearMoonlightKeyboardAutoOpen();
    this.flushInput('open-keyboard');
    this.clearMoonlightPhysicalKeyboardFocusSchedule();
    this.keyboardOpen = true;
    this.keyboardAvoidanceInitial = true;
    this.applyMoonlightKeyboardAvoidMode();
    this.submitMoonlightCanvasTransform();
    this.restoreMoonlightSystemPointer('virtual-keyboard-open');
    this.startMoonlightImeSession();
    this.scheduleMoonlightVirtualKeyboardFocus('keyboard-open');
  }

  private dismissMoonlightKeyboard(): void {
    if (!this.keyboardOpen && !this.keyboardImeActive) { return; }
    this.clearMoonlightKeyboardAutoOpen();
    this.clearMoonlightVirtualKeyboardFocusSchedule();
    this.keyboardOpen = false;
    this.remoteTextInput.suppressKeyboard();
    this.keyboardCanvasOffsetY = 0;
    this.keyboardCanvasTransformPending = true;
    this.submitMoonlightCanvasTransform();
    this.restoreMoonlightKeyboardAvoidMode();
    this.flushInput('close-keyboard');
    this.resetMoonlightImeSession('dismiss');
    try {
      this.keyboardController.stopEditing();
    } catch (error) {
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'virtual keyboard stopEditing failed=' + JSON.stringify(error));
    }
    this.physicalKeyboardProxyFocused = false;
    this.syncMoonlightSystemPointer('virtual-keyboard-dismissed', true);
    this.scheduleMoonlightPhysicalKeyboardFocus('virtual-keyboard-dismissed');
  }

  private clearMoonlightVirtualKeyboardFocusSchedule(): void {
    if (this.virtualKeyboardFocusTimer < 0) { return; }
    clearTimeout(this.virtualKeyboardFocusTimer);
    this.virtualKeyboardFocusTimer = -1;
  }

  private scheduleMoonlightVirtualKeyboardFocus(reason: string): void {
    this.clearMoonlightVirtualKeyboardFocusSchedule();
    const generation: number = this.keyboardImeGeneration;
    this.virtualKeyboardFocusTimer = setTimeout((): void => {
      this.virtualKeyboardFocusTimer = -1;
      if (!this.pageActive || this.appInBackground || this.routeTerminated ||
          !this.inputReady || !this.keyboardOpen || !this.keyboardImeActive ||
          generation !== this.keyboardImeGeneration || this.moonlightModalOwnsInput() || !this.moonlightTextInputWindowActive()) { return; }
      try {
        const focused: boolean = focusControl.requestFocus('MoonlightKeyboardProxy');
        hilog.info(0x0014, 'MoonlightStreamUi',
          'virtual keyboard proxy focus=' + (focused ? '1' : '0') +
          ' reason=' + reason);
      } catch (error) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'virtual keyboard proxy focus failed reason=' + reason +
          ' error=' + JSON.stringify(error));
      }
    }, 0);
  }

  private startMoonlightImeSession(): void {
    if (this.keyboardFocusBarrier.stopping()) { return; }
    const shadow = createRemoteImeShadow();
    this.keyboardImeGeneration += 1;
    this.keyboardCommandQueue.clear();
    this.keyboardText = shadow.text;
    this.keyboardImeActive = true;
    this.keyboardImeEditingObserved = false;
    this.keyboardSyncedCaret = shadow.caret;
    this.keyboardExpectedStart = shadow.caret;
    this.keyboardExpectedEnd = shadow.caret;
    this.keyboardProgrammaticSelection = true;
    this.keyboardInitialSelectionPending = true;
    const generation: number = this.keyboardImeGeneration;
    setTimeout((): void => {
      if (this.keyboardImeActive && generation === this.keyboardImeGeneration) {
        this.setMoonlightImeSelection(shadow.caret);
      }
    }, 0);
  }

  private resetMoonlightImeSession(_reason: string): void {
    if (this.keyboardFocusBarrier.stopping()) { this.neutralizeMoonlightBarrierKeys(); }
    if (!this.keyboardFocusBarrier.replaying()) { this.keyboardFocusBarrier.cancel(); }
    this.keyboardRetiredKeyOwner = this.moonlightHardwareKeyOwner();
    this.keyboardEditorEpoch++;
    this.keyboardPreviewUnits = 0;
    this.clearMoonlightVirtualKeyboardFocusSchedule();
    if (this.keyboardCommandPumpTimer >= 0) {
      clearTimeout(this.keyboardCommandPumpTimer);
      this.keyboardCommandPumpTimer = -1;
    }
    if (this.keyboardSelectionAckTimer >= 0) {
      clearTimeout(this.keyboardSelectionAckTimer);
      this.keyboardSelectionAckTimer = -1;
    }
    this.keyboardImeGeneration += 1;
    this.keyboardImeActive = false;
    this.keyboardImeEditingObserved = false;
    this.keyboardCommandQueue.clear();
    this.keyboardText = '';
    this.keyboardSyncedCaret = 0;
    this.keyboardExpectedStart = -1;
    this.keyboardExpectedEnd = -1;
    this.keyboardProgrammaticSelection = false;
    this.keyboardInitialSelectionPending = false;
  }

  private setMoonlightImeSelection(caret: number): void {
    const safeCaret: number = Math.max(0, Math.min(caret, this.keyboardText.length));
    this.keyboardExpectedStart = safeCaret;
    this.keyboardExpectedEnd = safeCaret;
    this.keyboardProgrammaticSelection = true;
    if (this.keyboardSelectionAckTimer >= 0) {
      clearTimeout(this.keyboardSelectionAckTimer);
    }
    const generation: number = this.keyboardImeGeneration;
    const initialSelection: boolean = this.keyboardInitialSelectionPending;
    this.keyboardSelectionAckTimer = setTimeout((): void => {
      this.keyboardSelectionAckTimer = -1;
      if (this.keyboardImeActive && generation === this.keyboardImeGeneration) {
        this.keyboardProgrammaticSelection = false;
        if (initialSelection) { this.keyboardInitialSelectionPending = false; }
      }
    }, MOONLIGHT_IME_SELECTION_ACK_TIMEOUT_MS);
    try {
      this.keyboardController.setTextSelection(
        safeCaret, safeCaret, { menuPolicy: MenuPolicy.HIDE });
    } catch (_) {}
  }

  private handleMoonlightImeWillInsert(info: InsertValue): boolean {
    if (this.moonlightModalOwnsInput()) { return false; }
    if (!this.textHelperEditable) { return false; }
    this.keyboardImeEditingObserved = true;
    this.keyboardExpectedStart = info.insertOffset + info.insertValue.length;
    this.keyboardExpectedEnd = this.keyboardExpectedStart;
    return this.keyboardImeActive;
  }

  private handleMoonlightImeDidInsert(info: InsertValue): void {
    if (this.moonlightModalOwnsInput()) { return ; }
    if (!this.textHelperEditable) { return; }
    if (!this.keyboardImeActive || info.insertValue.length === 0) { return; }
    this.keyboardSyncedCaret = info.insertOffset + info.insertValue.length;
    this.keyboardCommandQueue.enqueueText(
      info.insertValue, this.keyboardImeGeneration, 'didInsert');
    hilog.debug(0x0014, 'MoonlightStreamUi',
      'ime enqueue kind=text units=' + info.insertValue.length.toString() +
      ' queue=' + this.keyboardCommandQueue.size().toString());
    this.scheduleMoonlightImeCommandPump();
  }

  private handleMoonlightImeWillDelete(info: DeleteValue): boolean {
    if (this.moonlightModalOwnsInput()) { return false; }
    if (!this.textHelperEditable) { return false; }
    this.keyboardImeEditingObserved = true;
    this.keyboardExpectedStart = info.deleteOffset;
    this.keyboardExpectedEnd = info.deleteOffset;
    return this.keyboardImeActive;
  }

  private handleMoonlightImeDidDelete(info: DeleteValue): void {
    if (this.moonlightModalOwnsInput()) { return ; }
    if (!this.textHelperEditable) { return; }
    if (!this.keyboardImeActive) { return; }
    const deletion = resolveRemoteImeDelete(info.direction as number, info.deleteValue.length);
    this.keyboardSyncedCaret = info.deleteOffset;
    if (deletion.backwardCount > 0) {
      this.keyboardCommandQueue.enqueueKeyTaps(
        MOONLIGHT_KEYCODE_DEL, deletion.backwardCount,
        this.keyboardImeGeneration, 'didDelete-backward');
    }
    if (deletion.forwardCount > 0) {
      this.keyboardCommandQueue.enqueueKeyTaps(
        MOONLIGHT_KEYCODE_FORWARD_DEL, deletion.forwardCount,
        this.keyboardImeGeneration, 'didDelete-forward');
    }
    this.scheduleMoonlightImeCommandPump();
  }

  private handleMoonlightImeSelectionChange(start: number, end: number): void {
    if (this.moonlightModalOwnsInput()) { return ; }
    if (!this.textHelperEditable) { return; }
    const result = resolveRemoteImeSelection({
      active: this.keyboardImeActive,
      programmatic: this.keyboardProgrammaticSelection,
      initialSelectionPending: this.keyboardInitialSelectionPending,
      expectedStart: this.keyboardExpectedStart,
      expectedEnd: this.keyboardExpectedEnd,
      syncedCaret: this.keyboardSyncedCaret,
      selectionStart: start,
      selectionEnd: end
    });
    if (result.consumeInitial) {
      this.keyboardInitialSelectionPending = false;
      this.keyboardProgrammaticSelection = false;
      this.keyboardExpectedStart = -1;
      this.keyboardExpectedEnd = -1;
      if (start !== this.keyboardSyncedCaret || end !== this.keyboardSyncedCaret) {
        this.setMoonlightImeSelection(this.keyboardSyncedCaret);
      }
      return;
    }
    if (result.consumeExpected) {
      this.keyboardExpectedStart = -1;
      this.keyboardExpectedEnd = -1;
    }
    if (result.action === RemoteImeSelectionAction.IGNORE_PROGRAMMATIC) {
      this.keyboardExpectedStart = -1;
      this.keyboardExpectedEnd = -1;
      return;
    }
    if (result.action === RemoteImeSelectionAction.MOVE_LEFT ||
        result.action === RemoteImeSelectionAction.MOVE_RIGHT) {
      const keyCode: number = result.action === RemoteImeSelectionAction.MOVE_LEFT ?
        MOONLIGHT_KEYCODE_DPAD_LEFT : MOONLIGHT_KEYCODE_DPAD_RIGHT;
      this.keyboardSyncedCaret = result.nextSyncedCaret;
      this.keyboardCommandQueue.enqueueKeyTaps(
        keyCode, result.count, this.keyboardImeGeneration, 'selection');
      this.scheduleMoonlightImeCommandPump();
    } else if (result.action === RemoteImeSelectionAction.COLLAPSE_LOCAL) {
      this.setMoonlightImeSelection(this.keyboardSyncedCaret);
    }
  }

  private clearMoonlightKeyboardAutoOpen(): void {
    if (this.keyboardAutoOpenTimer >= 0) {
      clearTimeout(this.keyboardAutoOpenTimer);
      this.keyboardAutoOpenTimer = -1;
    }
  }

  private moonlightKeyboardAutoOpenEligible(): boolean {
    return !this.keyboardImeActive && this.remoteTextInput.canAutoOpen({
      policy: this.remoteKeyboardAutoPolicy, virtualInput: this.moonlightVirtualInputActive(),
      connected: !this.routeTerminated && this.nativeSessionId > 0, inputReady: this.nativeInputAvailable(),
      foreground: this.pageActive && this.moonlightTextInputWindowActive() && !this.appInBackground, modalOwnsInput: this.moonlightModalOwnsInput(),
      readOnly: false, keyboardOpen: this.keyboardOpen }, remoteTextNow());
  }

  private scheduleMoonlightKeyboardAutoOpen(reason: string, localX: number = -1, localY: number = -1): void {
    const owner: RemoteTextOwner | null = this.currentMoonlightTextOwner();
    if (owner === null) { return; }
    this.remoteTextInput.setOwner(owner);
    if (reason !== 'verified-focus') {
      {
        if (localX >= 0 && localY >= 0) {
          const geometry = this.readPhysicalPointerGeometry() ?? this.fallbackPhysicalPointerGeometry();
          const point = mirrorMoonlightDesktopInput(localX, localY, geometry.contentLeft, geometry.contentTop,
            geometry.contentWidth, geometry.contentHeight, this.moonlightControlFlipX, this.moonlightControlFlipY);
          const x: number = (point.x - geometry.contentLeft) * owner.frameWidth / geometry.contentWidth;
          const y: number = (point.y - geometry.contentTop) * owner.frameHeight / geometry.contentHeight;
          this.remoteTextInput.recordClick(x, y, ++this.remoteTextClickSequence, remoteTextNow());
        } else { this.remoteTextInput.recordUnlocatedClick(++this.remoteTextClickSequence, remoteTextNow()); }
      }
    }
    if (this.keyboardOpen) { this.keyboardAvoidanceInitial = true; this.submitMoonlightCanvasTransform(); }
    if (!this.moonlightKeyboardAutoOpenEligible()) { return; }
    this.clearMoonlightKeyboardAutoOpen();
    const generation: number = this.sessionGeneration;
    const focusGeneration: number = this.remoteTextInput.generation();
    this.keyboardAutoOpenTimer = setTimeout((): void => {
      this.keyboardAutoOpenTimer = -1;
      const current: RemoteTextOwner | null = this.currentMoonlightTextOwner();
      if (generation !== this.sessionGeneration || current === null || !sameRemoteTextOwner(owner, current) ||
        focusGeneration !== this.remoteTextInput.generation() || !this.moonlightKeyboardAutoOpenEligible()) {
        return;
      }
      hilog.info(0x0014, 'MoonlightStreamUi',
        'remote-keyboard-auto-open reason=' + reason);
      this.openMoonlightKeyboard(true);
    }, 120);
  }

  private moonlightVirtualInputActive(): boolean {
    if (this.remoteKeyboardInputIntent === 'automatic') { return !this.moonlightPhysicalKeyboardCaptureEnabled(); }
    return remoteVirtualKeyboardIntent(this.remoteKeyboardInputIntent, false, false);
  }

  private moonlightTextInputWindowActive(): boolean {
    return this.harmonyShortcutWindowFocusKnown && this.harmonyShortcutWindowActive && !this.harmonyShortcutWindowMinimized;
  }

  private stopRemoteTextHelperWatch(): void {
    this.stopRemoteTextHelper();
  }

  private isolateRemoteTextHelperInput(): void {
    const prior = this.remoteTextInput.snapshot();
    const qualified: boolean = this.textHelperKnownNonEditable || this.textHelperHadExactFocus || (prior !== null && prior.source === 'hostHelper');
    this.remoteTextInput.restartHelperSource();
    this.textHelperHadExactFocus = false;
    this.textHelperInputOwner = null;
    if (!qualified) { return; }
    this.textHelperEditable = false;
    this.keyboardCommandQueue.clear();
    if (this.keyboardImeActive) {
      if (this.pageActive && this.moonlightTextInputWindowActive() && !this.appInBackground && !this.moonlightModalOwnsInput()) {
        void inputMethod.getController().stopInputSession().catch((): void => {});
      }
      this.dismissMoonlightKeyboard();
    }
  }

  private stopRemoteTextHelper(): void {
    this.isolateRemoteTextHelperInput();
    this.textHelperDesktopBinding = ''; this.remoteTextInput.bindDesktop('');
    this.textHelperKnownNonEditable = false;
  }

  private remoteTextHelperInputCurrent(): boolean {
    if (!this.textHelperEditable) { return false; }
    if (!this.textHelperHadExactFocus) { return true; }
    const current: RemoteTextOwner | null = this.currentMoonlightTextOwner();
    if (current !== null && this.textHelperInputOwner !== null &&
      sameRemoteTextOwner(current, this.textHelperInputOwner)) { return true; }
    this.isolateRemoteTextHelperInput();
    return false;
  }

  private currentMoonlightTextOwner(): RemoteTextOwner | null {
    if (this.routeTerminated || this.nativeSessionId <= 0 || this.sessionGeneration <= 0 ||
      this.streamWidth <= 0 || this.streamHeight <= 0) { return null; }
    return { protocol: 'moonlight', sessionId: this.nativeSessionId, generation: this.sessionGeneration,
      geometryEpoch: this.sessionGeneration, displayId: 0, desktopBinding: this.textHelperDesktopBinding,
      frameWidth: this.streamWidth, frameHeight: this.streamHeight };
  }

  private onMoonlightKeyboardBehaviorChanged(): void {
    this.clearMoonlightKeyboardAutoOpen();
    if (this.rendererHandle > 0) { this.submitMoonlightCanvasTransform(); }
  }

  private resolveMoonlightKeyboardCanvasOffset(): void {
    if (this.keyboardFocusBarrier.stopping() || this.trackpadVisualTouches.size > 0 || this.moonlightPhysicalMouseButtonDown) { return; }
    const oldOffset: number = this.keyboardCanvasOffsetY;
    const owner: RemoteTextOwner | null = this.currentMoonlightTextOwner();
    if (!this.keyboardOpen || !this.remoteKeyboardAvoidanceEnabled || !this.moonlightVirtualInputActive() ||
      !this.pageActive || this.appInBackground || owner === null) { this.keyboardCanvasOffsetY = 0; }
    else {
      this.remoteTextInput.setOwner(owner);
      const rect: RemoteInputRect | null = this.remoteTextInput.targetRect();
      if (rect === null) { this.keyboardCanvasOffsetY = 0; }
      else {
        try {
          const info = this.getUIContext().getComponentUtils().getRectangleById('MoonlightRemoteCanvas');
          const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ?? this.moonlightCanvasViewport();
          const base = remoteKeyboardBaseSurfaceTransform(viewport, this.moonlightCanvasTransform,
            owner.frameWidth, owner.frameHeight, this.surfaceWidthVp, this.surfaceHeightVp,
            this.moonlightVisualFlipX, this.moonlightVisualFlipY);
          const target: RemoteInputRect | null = remoteInputRectOnSurface(rect, base);
          if (target !== null) {
            const occlusion = remoteKeyboardOcclusionForSurface(true, this.keyboardWindowRect,
              { x: info.windowOffset.x, y: info.windowOffset.y, width: info.size.width, height: info.size.height });
            const result = resolveRemoteKeyboardAvoidance({ target, occlusion,
              viewport: { x: 0, y: 0, width: viewport.surfaceWidth, height: viewport.surfaceHeight },
              placement: this.remoteKeyboardPlacement, gap: this.getUIContext().vp2px(this.remoteKeyboardGapVp),
              bottomBarHeight: 0, currentX: 0, currentY: this.keyboardCanvasOffsetY, initial: this.keyboardAvoidanceInitial });
            this.keyboardCanvasOffsetY = result.y;
            if (result.active) { this.keyboardAvoidanceInitial = false; }
          }
        } catch (_error) {}
      }
    }
    if (Math.abs(oldOffset - this.keyboardCanvasOffsetY) >= 0.5) { this.keyboardCanvasTransformPending = true; }
  }

  private moonlightImeAnchorX(): number {
    return this.moonlightImeAnchor(true);
  }

  private moonlightImeAnchorY(): number {
    return this.moonlightImeAnchor(false);
  }

  private moonlightImeAnchor(horizontal: boolean): number {
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ?? this.moonlightCanvasViewport();
    const canvas: CanvasTransform = { scale: this.moonlightCanvasTransform.scale,
      panX: this.moonlightCanvasTransform.panX, panY: this.moonlightCanvasTransform.panY + this.keyboardCanvasOffsetY,
      rotation: 0 };
    const transform = remoteKeyboardBaseSurfaceTransform(viewport, canvas, this.streamWidth, this.streamHeight,
      this.surfaceWidthVp, this.surfaceHeightVp, this.moonlightVisualFlipX, this.moonlightVisualFlipY);
    let x: number = 0; let y: number = 0;
    try {
      const utils = this.getUIContext().getComponentUtils();
      const surface = utils.getRectangleById('MoonlightRemoteCanvas');
      const root = utils.getRectangleById('MoonlightStreamPageRoot');
      x = this.getUIContext().px2vp(surface.windowOffset.x - root.windowOffset.x);
      y = this.getUIContext().px2vp(surface.windowOffset.y - root.windowOffset.y);
    } catch (_error) {}
    const point = remoteImeAnchorOnSurface(this.remoteTextInput.targetRect(), transform, x, y);
    return horizontal ? point.x : point.y;
  }

  private drainMoonlightCommittedIme(): boolean {
    // Text for a helper target that is no longer current is dropped; the focus change itself may proceed.
    if (!this.remoteTextHelperInputCurrent()) { this.keyboardCommandQueue.clear(); return true; }
    return this.keyboardCommandQueue.drainBeforeFocusChange(this.keyboardImeGeneration,
      this.nativeInputAvailable(), (command: RemoteImeCommand): boolean => {
        if (command.kind === RemoteImeCommandKind.TEXT) {
          const accepted: boolean = this.sendMoonlightCommittedText(command.text);
          if (!accepted) { this.keyboardCommandQueue.clear(); }
          return accepted;
        }
        while (command.tapCount > 0) {
          if (!this.sendMoonlightKeyTap(command.keyCode)) { this.keyboardCommandQueue.clear(); return false; }
          command.tapCount--;
        }
        return true;
      });
  }

  private prepareMoonlightFocusMutation(pointer: boolean = false): boolean {
    if (this.moonlightModalOwnsInput() && !this.sessionInputOwner.actionAllowed()) { return false; }
    const actionEpoch: number = this.sessionInputOwner.epoch();
    const explicitAction: boolean = this.sessionInputOwner.actionAllowed();
    const drain: () => boolean = this.sessionInputOwner.guardedAction((): boolean => this.drainMoonlightCommittedIme());
    if (this.keyboardFocusBarrier.stopping()) { return pointer; }
    if (this.keyboardOpen || this.keyboardCanvasTransformPending) {
      try {
        const raw = rdpnapi.getRendererViewport(this.rendererHandle);
        if (raw === null || !remoteKeyboardTransformPresented(this.moonlightRendererCanvasTransformPendingVersion,
          raw.transformVersion, raw.presentedTransformVersion)) { return false; }
        this.keyboardCanvasTransformPending = false;
      } catch (_error) { return false; }
    }
    if (this.keyboardImeActive && !this.keyboardFocusBarrier.replaying()) {
      const owner: RemoteTextOwner | null = this.currentMoonlightTextOwner();
      if (owner === null) { return false; }
      this.clearMoonlightKeyboardAutoOpen();
      const generation: number = this.remoteTextInput.generation();
      this.keyboardFocusBarrier.begin((): Promise<boolean> =>
        stopRemoteImeSession((): Promise<boolean> => inputMethod.getController().stopInputSession()),
        (): boolean => {
          const current: RemoteTextOwner | null = this.currentMoonlightTextOwner();
          return current !== null && sameRemoteTextOwner(owner, current) && this.pageActive && !this.appInBackground &&
            this.moonlightTextInputWindowActive() && (!this.moonlightModalOwnsInput() || (explicitAction && this.sessionInputOwner.current(actionEpoch)));
        }, drain, (): void => {
          this.resetMoonlightImeSession('focus-barrier-ready');
          this.remoteTextInput.beginFocusMutation(remoteTextNow());
        }, (success: boolean): void => {
          if (success && this.keyboardOpen && !this.moonlightModalOwnsInput()) {
            this.startMoonlightImeSession(); this.scheduleMoonlightVirtualKeyboardFocus('focus-barrier');
            this.submitMoonlightCanvasTransform();
          } else if (!success) {
            this.neutralizeMoonlightBarrierKeys();
            this.resetTrackpadGesture(false);
            const reason: string = this.keyboardFocusBarrier.failureReason();
            recordRemoteInputEvent('remote_text_focus', 'failed', reason, generation);
            // Only a candidate still being composed blocks the tap; other failures are recorded, not announced.
            if (reason === 'stop-failed') {
              appToast(t('moonlight.moonlightstreampage.c87bfb', undefined, '输入法切换未完成，请确认候选后重试', this.i18nRevision), AppToastKind.ERROR);
            }
          }
        }, (): boolean => {
          if (this.keyboardPreviewUnits > 0) { return false; }
          recordRemoteInputEvent('remote_text_focus', 'skipped', 'stop-bypassed', generation);
          return true;
        });
      return pointer;
    }
    if (!this.drainMoonlightCommittedIme()) { return false; }
    const owner: RemoteTextOwner | null = this.currentMoonlightTextOwner();
    if (owner !== null) { this.remoteTextInput.setOwner(owner); }
    this.remoteTextInput.beginFocusMutation(remoteTextNow());
    return true;
  }

  private applyMoonlightKeyboardAvoidMode(): void {
    try {
      const ui = this.getUIContext();
      const port: RemoteKeyboardAvoidModePort = new RemoteKeyboardAvoidModeCallbacks(
        (): number => ui.getKeyboardAvoidMode(), (mode: number): void => ui.setKeyboardAvoidMode(mode as KeyboardAvoidMode));
      const windowId: number | undefined = ui.getWindowId(); if (windowId === undefined) { return; }
      const nextWindow: string = windowId.toString();
      if (this.keyboardAvoidModeOverrideApplied && this.keyboardAvoidModeLeaseWindow !== nextWindow) {
        RemoteKeyboardAvoidModeLease.release(this.keyboardAvoidModeLeaseWindow, this.keyboardAvoidModeLeaseOwner, KeyboardAvoidMode.NONE);
      }
      this.keyboardAvoidModeLeaseWindow = nextWindow;
      RemoteKeyboardAvoidModeLease.acquire(this.keyboardAvoidModeLeaseWindow, this.keyboardAvoidModeLeaseOwner,
        KeyboardAvoidMode.NONE, port);
      this.keyboardAvoidModeOverrideApplied = true;
    } catch (_error) {}
  }

  private restoreMoonlightKeyboardAvoidMode(): void {
    if (!this.keyboardAvoidModeOverrideApplied) { return; }
    try { RemoteKeyboardAvoidModeLease.release(this.keyboardAvoidModeLeaseWindow,
      this.keyboardAvoidModeLeaseOwner, KeyboardAvoidMode.NONE); } catch (_error) {}
    this.keyboardAvoidModeOverrideApplied = false;
    this.keyboardAvoidModeBeforeRemoteOpen = null;
  }

  private scheduleMoonlightImeCommandPump(delayMs: number = 0): void {
    if (this.keyboardCommandPumpTimer >= 0 || this.keyboardCommandQueue.size() === 0) { return; }
    this.keyboardCommandPumpTimer = setTimeout((): void => {
      this.keyboardCommandPumpTimer = -1;
      this.pumpMoonlightImeCommands();
    }, delayMs);
  }

  private pumpMoonlightImeCommands(): void {
    if (!this.remoteTextHelperInputCurrent()) { this.keyboardCommandQueue.clear(); return; }
    if (this.keyboardFocusBarrier.stopping()) { return; }
    const command: RemoteImeCommand | null = this.keyboardCommandQueue.shift();
    if (command === null) {
      this.recenterMoonlightImeShadow();
      return;
    }
    if (!this.keyboardImeActive || command.generation !== this.keyboardImeGeneration ||
        this.routeTerminated) {
      this.resetMoonlightImeSession('stale-command');
      return;
    }
    if (!this.nativeInputAvailable()) {
      this.keyboardCommandQueue.pushFront(command);
      this.scheduleMoonlightImeCommandPump(MOONLIGHT_IME_COMMAND_RETRY_MS);
      return;
    }
    let accepted: boolean = true;
    if (command.kind === RemoteImeCommandKind.TEXT) {
      accepted = this.sendMoonlightCommittedText(command.text);
      hilog.debug(0x0014, 'MoonlightStreamUi',
        'ime dispatch kind=text units=' + command.text.length.toString() +
        ' accepted=' + accepted.toString() +
        ' queue=' + this.keyboardCommandQueue.size().toString());
    } else {
      const sendCount: number = Math.min(32, command.tapCount);
      for (let index: number = 0; index < sendCount; index++) {
        accepted = this.sendMoonlightKeyTap(command.keyCode) && accepted;
      }
      command.tapCount -= sendCount;
      if (command.tapCount > 0) { this.keyboardCommandQueue.pushFront(command); }
    }
    if (!accepted) {
      this.flushInput('ime-dispatch-failed');
      appToast(t('moonlight.moonlightstreampage.ea977b', undefined, '远端未接收输入，请重新打开键盘', this.i18nRevision), AppToastKind.ERROR);
      this.resetMoonlightImeSession('dispatch-failed');
      this.clearMoonlightKeyboardAutoOpen();
      this.restoreMoonlightKeyboardAvoidMode();
      this.keyboardOpen = false;
      return;
    }
    if (this.keyboardCommandQueue.size() > 0) {
      this.scheduleMoonlightImeCommandPump();
    } else {
      this.recenterMoonlightImeShadow();
    }
  }

  private sendMoonlightImeKeyStroke(stroke: MoonlightImeKeyStroke): boolean {
    let accepted: boolean = true;
    // A Shift held on a physical keyboard already covers the stroke, and stays down after it.
    const shiftHeld: boolean = this.keyboardHardwareKeys.heldModifiers(this.moonlightHardwareKeyOwner())
      .some((code: number): boolean => code === KeyCode.KEYCODE_SHIFT_LEFT || code === KeyCode.KEYCODE_SHIFT_RIGHT);
    const pressShift: boolean = stroke.shift && !shiftHeld;
    if (pressShift) {
      accepted = this.sendMoonlightKey(MOONLIGHT_KEYCODE_SHIFT_LEFT, true) && accepted;
    }
    accepted = this.sendMoonlightKey(stroke.keyCode, true) && accepted;
    accepted = this.sendMoonlightKey(stroke.keyCode, false) && accepted;
    if (pressShift) {
      // Always attempt the release even if a preceding dispatch failed. The
      // native keyboard mapper then remains neutral for the recovery flush.
      accepted = this.sendMoonlightKey(MOONLIGHT_KEYCODE_SHIFT_LEFT, false) && accepted;
    }
    return accepted;
  }

  /** Text is refused while a modifier is down (a Shift held for Chinese punctuation): lift it, send, press it again. */
  private sendMoonlightTextBetweenModifiers(text: string): boolean {
    const held: Array<number> = this.keyboardHardwareKeys.heldModifiers(this.moonlightHardwareKeyOwner());
    for (let index: number = held.length - 1; index >= 0; index--) { this.sendMoonlightKey(held[index], false); }
    const accepted: boolean = this.sendMoonlightText(text);
    for (const code of held) { this.sendMoonlightKey(code, true); }
    return accepted;
  }

  private sendMoonlightCommittedText(text: string): boolean {
    let utf8Fallback: string = '';
    let asciiStrokes: number = 0;
    let utf8Units: number = 0;
    for (let index: number = 0; index < text.length; index++) {
      const character: string = text.charAt(index);
      const stroke: MoonlightImeKeyStroke | null =
        moonlightImeAsciiKeyStroke(character);
      if (stroke === null) {
        utf8Fallback += character;
        utf8Units += 1;
        continue;
      }
      if (utf8Fallback.length > 0) {
        if (!this.sendMoonlightTextBetweenModifiers(utf8Fallback)) { return false; }
        utf8Fallback = '';
      }
      if (!this.sendMoonlightImeKeyStroke(stroke)) { return false; }
      asciiStrokes += 1;
    }
    const accepted: boolean = utf8Fallback.length === 0 ||
      this.sendMoonlightTextBetweenModifiers(utf8Fallback);
    hilog.debug(0x0014, 'MoonlightStreamUi',
      'ime route asciiStrokes=' + asciiStrokes.toString() +
      ' utf8Units=' + utf8Units.toString() +
      ' accepted=' + accepted.toString());
    return accepted;
  }

  private recenterMoonlightImeShadow(): void {
    if (!this.keyboardImeActive || this.keyboardCommandQueue.size() > 0 ||
        !shouldRecenterRemoteImeShadow(this.keyboardSyncedCaret, this.keyboardText.length)) { return; }
    const shadow = createRemoteImeShadow();
    this.keyboardText = shadow.text;
    this.keyboardSyncedCaret = shadow.caret;
    this.setMoonlightImeSelection(shadow.caret);
  }

  private sendMoonlightPointer(request: MoonlightPointerInputRequest): boolean {
    if (this.keyboardFocusBarrier.stopping()) {
      return this.keyboardFocusBarrier.enqueue((): boolean => this.sendMoonlightPointer(request));
    }
    if (!this.nativeInputAvailable()) { return false; }
    try {
      const accepted: boolean = rdpnapi.moonlightSendPointer({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        action: request.action,
        x: request.x,
        y: request.y,
        contentLeft: request.contentLeft,
        contentTop: request.contentTop,
        contentWidth: request.contentWidth,
        contentHeight: request.contentHeight,
        referenceWidth: request.referenceWidth,
        referenceHeight: request.referenceHeight,
        geometryGeneration: request.geometryGeneration,
        button: request.button,
        pressed: request.pressed,
        horizontal: request.horizontal,
        scrollAmount: request.scrollAmount
      });
      return accepted;
    } catch (_) { return false; }
  }

  private commitPhysicalPointerGeometry(
    geometry: MoonlightPhysicalPointerGeometry): MoonlightPhysicalPointerGeometry {
    if (this.physicalPointerGeometrySignature !== '' &&
        this.physicalPointerGeometrySignature !== geometry.signature) {
      this.geometryGeneration = Math.min(Number.MAX_SAFE_INTEGER,
        this.geometryGeneration + 1);
    }
    this.physicalPointerGeometrySignature = geometry.signature;
    return geometry;
  }

  private invalidatePhysicalPointerGeometry(): void {
    this.physicalPointerGeometryCache = null;
    this.physicalPointerGeometryHandle = this.rendererHandle;
    this.physicalPointerGeometryReadAtMs = 0;
    this.moonlightRendererCanvasTransformPendingVersion = 0;
  }

  /**
   * Mirror the renderer's contain + canvas-transform viewport immediately.
   * The native render thread applies a submitted transform asynchronously, so
   * an absolute mouse event in the same ArkUI turn must not reuse its previous
   * viewport snapshot.
   */
  private updatePhysicalPointerGeometryForCanvasTransform(viewport: CanvasViewport): void {
    const sourceWidth: number = Math.max(1, viewport.sourceWidth);
    const sourceHeight: number = Math.max(1, viewport.sourceHeight);
    const surfaceWidth: number = Math.max(1, viewport.surfaceWidth);
    const surfaceHeight: number = Math.max(1, viewport.surfaceHeight);
    const contain: number = Math.min(surfaceWidth / sourceWidth,
      surfaceHeight / sourceHeight);
    const physicalScale: number = contain * Math.max(0.01,
      this.moonlightCanvasTransform.scale);
    const viewportW: number = Math.max(1, Math.round(sourceWidth * physicalScale));
    const viewportH: number = Math.max(1, Math.round(sourceHeight * physicalScale));
    const normalized = normalizeRendererViewportToSurface(
      Math.round((surfaceWidth - viewportW) / 2 + this.moonlightCanvasTransform.panX),
      Math.round((surfaceHeight - viewportH) / 2 + this.moonlightCanvasTransform.panY + this.keyboardCanvasOffsetY),
      viewportW, viewportH, surfaceWidth, surfaceHeight,
      Math.max(1, this.surfaceWidthVp), Math.max(1, this.surfaceHeightVp));
    if (normalized === null) { return; }
    const referenceWidth: number = Math.max(2, Math.min(32767,
      Math.floor(sourceWidth)));
    const referenceHeight: number = Math.max(2, Math.min(32767,
      Math.floor(sourceHeight)));
    const geometry: MoonlightPhysicalPointerGeometry = {
      contentLeft: normalized.viewportX,
      contentTop: normalized.viewportY,
      contentWidth: normalized.viewportW,
      contentHeight: normalized.viewportH,
      referenceWidth,
      referenceHeight,
      signature: 'renderer|' + this.rendererHandle.toString() + '|' +
        normalized.viewportX.toFixed(3) + '|' + normalized.viewportY.toFixed(3) + '|' +
        normalized.viewportW.toFixed(3) + '|' + normalized.viewportH.toFixed(3) + '|' +
        referenceWidth.toString() + '|' + referenceHeight.toString()
    };
    this.physicalPointerGeometryCache = geometry;
    this.physicalPointerGeometryHandle = this.rendererHandle;
    this.physicalPointerGeometryReadAtMs = Date.now();
    this.physicalPointerGeometrySignature = geometry.signature;
  }

  private fallbackPhysicalPointerGeometry(): MoonlightPhysicalPointerGeometry {
    const width: number = Math.max(1, this.surfaceWidthVp);
    const height: number = Math.max(1, this.surfaceHeightVp);
    const referenceWidth: number = Math.max(2, Math.min(32767,
      Math.floor(this.streamWidth)));
    const referenceHeight: number = Math.max(2, Math.min(32767,
      Math.floor(this.streamHeight)));
    return this.commitPhysicalPointerGeometry({
      contentLeft: 0,
      contentTop: 0,
      contentWidth: width,
      contentHeight: height,
      referenceWidth: referenceWidth,
      referenceHeight: referenceHeight,
      signature: 'fallback|' + this.rendererHandle.toString() + '|' +
        width.toFixed(3) + '|' + height.toFixed(3) + '|' +
        referenceWidth.toString() + '|' + referenceHeight.toString()
    });
  }

  private readPhysicalPointerGeometry(): MoonlightPhysicalPointerGeometry | null {
    if (this.rendererHandle <= 0) { return null; }
    const now: number = Date.now();
    if (this.physicalPointerGeometryHandle !== this.rendererHandle) {
      this.invalidatePhysicalPointerGeometry();
    }
    if (now - this.physicalPointerGeometryReadAtMs <
        MOONLIGHT_RENDERER_VIEWPORT_CACHE_MS) {
      return this.physicalPointerGeometryCache;
    }
    this.physicalPointerGeometryReadAtMs = now;
    try {
      const raw = rdpnapi.getRendererViewport(this.rendererHandle);
      if (raw === null || !Number.isFinite(raw.sourceWidth) ||
          !Number.isFinite(raw.sourceHeight) || raw.sourceWidth < 2 ||
          raw.sourceWidth > 32767 || raw.sourceHeight < 2 ||
          raw.sourceHeight > 32767) {
        return this.physicalPointerGeometryCache;
      }
      const nativeTransformVersion: number = Number.isFinite(raw.transformVersion) ?
        raw.transformVersion : 0;
      if (!shouldAcceptRendererViewportSnapshot(
        this.moonlightRendererCanvasTransformPendingVersion, nativeTransformVersion)) {
        // Keep the synchronously mirrored geometry until the render owner has
        // published the exact transform used by this input event.
        return this.physicalPointerGeometryCache;
      }
      const viewport = normalizeRendererViewportToSurface(
        raw.viewportX, raw.viewportY, raw.viewportW, raw.viewportH,
        raw.surfaceWidth, raw.surfaceHeight,
        Math.max(1, this.surfaceWidthVp), Math.max(1, this.surfaceHeightVp));
      if (viewport === null) { return this.physicalPointerGeometryCache; }
      const referenceWidth: number = Math.floor(raw.sourceWidth);
      const referenceHeight: number = Math.floor(raw.sourceHeight);
      const geometry: MoonlightPhysicalPointerGeometry = {
        contentLeft: viewport.viewportX,
        contentTop: viewport.viewportY,
        contentWidth: viewport.viewportW,
        contentHeight: viewport.viewportH,
        referenceWidth: referenceWidth,
        referenceHeight: referenceHeight,
        signature: 'renderer|' + this.rendererHandle.toString() + '|' +
          viewport.viewportX.toFixed(3) + '|' + viewport.viewportY.toFixed(3) + '|' +
          viewport.viewportW.toFixed(3) + '|' + viewport.viewportH.toFixed(3) + '|' +
          referenceWidth.toString() + '|' + referenceHeight.toString()
      };
      this.physicalPointerGeometryCache = this.commitPhysicalPointerGeometry(geometry);
    } catch (_) {
      // The renderer can be between surfaces during PIP/foreground handoff.
    }
    return this.physicalPointerGeometryCache;
  }

  private absolutePointerRequest(action: 'absolute' | 'absoluteButton',
    x: number, y: number, button?: number, pressed?: boolean): MoonlightPointerInputRequest {
    const geometry: MoonlightPhysicalPointerGeometry =
      this.readPhysicalPointerGeometry() ?? this.fallbackPhysicalPointerGeometry();
    const point = mirrorMoonlightDesktopInput(
      x, y, geometry.contentLeft, geometry.contentTop,
      geometry.contentWidth, geometry.contentHeight,
      this.moonlightControlFlipX, this.moonlightControlFlipY);
    const request: MoonlightPointerInputRequest = {
      launchKey: this.launchKey, action: action, x: point.x, y: point.y,
      contentLeft: geometry.contentLeft, contentTop: geometry.contentTop,
      contentWidth: geometry.contentWidth,
      contentHeight: geometry.contentHeight,
      referenceWidth: geometry.referenceWidth,
      referenceHeight: geometry.referenceHeight,
      geometryGeneration: this.geometryGeneration,
      button: button,
      pressed: pressed
    };
    return request;
  }

  private sendAbsolutePointer(x: number, y: number): boolean {
    return this.sendMoonlightPointer(this.absolutePointerRequest('absolute', x, y));
  }

  private sendAbsolutePointerButton(x: number, y: number,
    button: number, pressed: boolean): boolean {
    const request: MoonlightPointerInputRequest = this.absolutePointerRequest(
      'absoluteButton', x, y, button, pressed);
    return this.sendMoonlightPointer(request);
  }

  private recordTrackpadDispatch(accepted: boolean): boolean {
    if (accepted) {
      this.trackpadLocalAcceptedEvents = Math.min(Number.MAX_SAFE_INTEGER,
        this.trackpadLocalAcceptedEvents + 1);
    } else {
      this.trackpadLocalRejectedEvents = Math.min(Number.MAX_SAFE_INTEGER,
        this.trackpadLocalRejectedEvents + 1);
    }
    return accepted;
  }

  private sendRelativePointer(deltaX: number, deltaY: number): boolean {
    if (!Number.isFinite(deltaX) || !Number.isFinite(deltaY)) { return false; }
    return this.recordTrackpadDispatch(this.sendMoonlightPointer({
      launchKey: this.launchKey,
      action: 'relative',
      x: deltaX,
      y: deltaY
    }));
  }

  private clearTrackpadPointerFlushTimer(): void {
    if (this.trackpadPointerFlushTimer >= 0) {
      clearTimeout(this.trackpadPointerFlushTimer);
      this.trackpadPointerFlushTimer = -1;
    }
  }

  private discardPendingTrackpadPointer(): void {
    this.clearTrackpadPointerFlushTimer();
    this.trackpadPendingDeltaX = 0;
    this.trackpadPendingDeltaY = 0;
    this.trackpadLastPointerDispatchMs = 0;
  }

  private flushPendingTrackpadPointer(): boolean {
    this.clearTrackpadPointerFlushTimer();
    const deltaX: number = this.trackpadPendingDeltaX;
    const deltaY: number = this.trackpadPendingDeltaY;
    this.trackpadPendingDeltaX = 0;
    this.trackpadPendingDeltaY = 0;
    if (!Number.isFinite(deltaX) || !Number.isFinite(deltaY)) {
      this.trackpadLastPointerDispatchMs = 0;
      return false;
    }
    if (Math.abs(deltaX) < 0.001 && Math.abs(deltaY) < 0.001) { return true; }
    this.trackpadLastPointerDispatchMs = Date.now();
    return this.sendRelativePointer(deltaX, deltaY);
  }

  private queueTrackpadPointer(deltaX: number, deltaY: number): void {
    if (!Number.isFinite(deltaX) || !Number.isFinite(deltaY)) { return; }
    this.trackpadPendingDeltaX += deltaX;
    this.trackpadPendingDeltaY += deltaY;
    if (this.trackpadPointerFlushTimer >= 0) { return; }
    const elapsedMs: number = this.trackpadLastPointerDispatchMs > 0 ?
      Date.now() - this.trackpadLastPointerDispatchMs : MOONLIGHT_TRACKPAD_WIRE_INTERVAL_MS;
    if (elapsedMs >= MOONLIGHT_TRACKPAD_WIRE_INTERVAL_MS) {
      this.flushPendingTrackpadPointer();
      return;
    }
    const delayMs: number = Math.max(1, MOONLIGHT_TRACKPAD_WIRE_INTERVAL_MS - elapsedMs);
    this.trackpadPointerFlushTimer = setTimeout((): void => {
      this.trackpadPointerFlushTimer = -1;
      if (!this.nativeInputAvailable() || this.inputSuspended || this.routeTerminated) {
        this.trackpadPendingDeltaX = 0;
        this.trackpadPendingDeltaY = 0;
        return;
      }
      this.flushPendingTrackpadPointer();
      // Default real-cursor mode is rendered by Sunshine. The circle mode is
      // the only local overlay that needs a presentation-aligned update.
      if (normalizeRemoteCursorStyle(this.virtualMouseStyle) === 'circle') {
        this.publishTrackpadCursor();
      }
    }, delayMs);
  }

  /**
   * Moonlight carries high-resolution wheel units (120 = one notch). Accumulate them per axis so slow
   * swipes keep their sub-unit travel and a fast swipe is not capped (RemoteScrollPolicy).
   */
  private moonlightScrollUnits(units: number, horizontal: boolean, gesture: boolean): number {
    const state: RemoteScrollState = horizontal ? this.moonlightScrollStateH : this.moonlightScrollStateV;
    // Sunshine on a Mac divides each event by 120 and drops the rest, so only whole notches may be sent to it.
    const whole: boolean = this.moonlightMacHost();
    const step: RemoteScrollStep = accumulateRemoteScroll(units, whole ? 'notches' : 'units', state, Date.now(), gesture);
    if (horizontal) { this.moonlightScrollStateH = step.state; } else { this.moonlightScrollStateV = step.state; }
    // The wire field is a signed 16-bit amount.
    return Math.max(-32768, Math.min(32767, whole ? step.amount * MOONLIGHT_HIGH_RES_WHEEL_DETENT : step.amount));
  }

  private moonlightMacHost(): boolean {
    return this.physicalKeyboardLayout === RemoteKeyboardLayout.MACOS;
  }

  private sendTrackpadScroll(deltaX: number, deltaY: number): boolean {
    this.flushPendingTrackpadPointer();
    // Both axes, as a diagonal swipe means them; a nearly straight one keeps only its own.
    const axes: TouchpadAxes = filterTouchpadAxes(deltaX, deltaY);
    const vertical: boolean = this.sendTrackpadScrollAxis(axes.y, false);
    return this.sendTrackpadScrollAxis(axes.x, true) && vertical;
  }

  private sendTrackpadScrollAxis(raw: number, horizontal: boolean): boolean {
    if (!Number.isFinite(raw) || raw === 0) { return true; }
    const units: number = -raw * (this.moonlightMacHost() ? MOONLIGHT_MAC_TOUCHPAD_WHEEL_GAIN : MOONLIGHT_TOUCHPAD_WHEEL_GAIN) *
      normalizeRemoteWheelSpeed(this.moonlightWheelSpeed) / 100;
    const amount: number = this.moonlightScrollUnits(
      applyRemoteWheelDirection(units, this.moonlightReverseWheel), horizontal, true);
    if (amount === 0) { return true; }
    return this.recordTrackpadDispatch(this.sendMoonlightPointer({
      launchKey: this.launchKey,
      action: 'scroll',
      horizontal: horizontal,
      scrollAmount: amount
    }));
  }

  private sendTrackpadButton(button: number, pressed: boolean): boolean {
    this.flushPendingTrackpadPointer();
    return this.recordTrackpadDispatch(this.sendPointerButton(button, pressed));
  }

  private clickTrackpadButton(button: number): boolean {
    const down: boolean = this.sendTrackpadButton(button, true);
    const up: boolean = this.sendTrackpadButton(button, false);
    return down && up;
  }

  private sendPointerButton(button: number, pressed: boolean): boolean {
    const request: MoonlightPointerInputRequest = {
      launchKey: this.launchKey, action: 'button', button: button, pressed: pressed
    };
    return this.sendMoonlightPointer(request);
  }

  private setNativeInputSuspended(suspended: boolean,
    reason: MoonlightInputLifecycleReason): boolean {
    if (this.inputSuspended === suspended &&
        this.inputSuspensionAppliedOwnerToken === this.launchKey.ownerToken) {
      return true;
    }
    if (!this.inputReady || !this.routeLeaseValid()) {
      this.inputSuspended = suspended;
      this.syncMoonlightSystemPointer('input-suspended-' + reason);
      this.syncHarmonyShortcutCapture('input-suspended-' + reason);
      return false;
    }
    try {
      const accepted: boolean = rdpnapi.moonlightSetInputSuspended({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        reason: reason,
        suspended: suspended
      });
      if (accepted) {
        this.inputSuspended = suspended;
        this.inputSuspensionAppliedOwnerToken = this.launchKey.ownerToken;
      } else if (suspended) {
        this.inputSuspended = true;
      }
      this.syncMoonlightSystemPointer('input-suspended-' + reason);
      this.syncHarmonyShortcutCapture('input-suspended-' + reason);
      return accepted;
    } catch (_) {
      if (suspended) { this.inputSuspended = true; }
      this.syncMoonlightSystemPointer('input-suspended-error-' + reason);
      this.syncHarmonyShortcutCapture('input-suspended-error-' + reason);
      return false;
    }
  }

  private setNativeTouchMode(_mode: MoonlightResolvedControlMode): boolean {
    if (!this.inputReady || !this.routeLeaseValid()) { return false; }
    try {
      return rdpnapi.moonlightSetTouchMode({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        // Product input modes share the pointer lane. Direct-touch remains a
        // low-level compatibility field only, so it cannot bypass the unified
        // keyboard/mouse and virtual-trackpad behavior.
        direct: false
      });
    } catch (_) { return false; }
  }

  private setVirtualControllerMode(enabled: boolean, editing: boolean): boolean {
    if (!this.inputReady || !this.controllerReady || !this.routeLeaseValid()) { return false; }
    try {
      return rdpnapi.moonlightSetVirtualControllerMode({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        enabled: enabled,
        editing: editing
      });
    } catch (_) { return false; }
  }

  private sendVirtualController(event: MoonlightControllerSemanticEvent): boolean {
    if (!this.nativeInputAvailable() || !this.controllerReady ||
      !this.showController || this.controllerEditing) { return false; }
    try {
      return rdpnapi.moonlightSendVirtualController({
        launchKey: {
          requestId: this.launchKey.requestId,
          generation: this.launchKey.generation,
          ownerToken: this.launchKey.ownerToken
        },
        element: event.element,
        phase: event.phase,
        pointerId: event.pointerId,
        primary: event.primary,
        secondary: event.secondary
      });
    } catch (_) { return false; }
  }

  private handleVirtualControllerEvent(event: MoonlightControllerSemanticEvent): void {
    if (this.sendVirtualController(event)) { return; }
    if (event.phase !== 'end' && event.phase !== 'cancel') { return; }
    // Never hide a terminal input failure. Force the native controller lane
    // through its neutral/disconnect boundary; if even that cannot be queued,
    // suspend the entire input owner and keep the overlay visible for retry.
    if (this.setVirtualControllerMode(false, false)) {
      this.controllerEditing = false;
      this.showController = false;
      appToast(t('moonlight.moonlightstreampage.ab3c36', undefined, '手柄输入拥塞，已安全复位', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    this.setNativeInputSuspended(true, 'overlay_opened');
    appToast(t('moonlight.moonlightstreampage.bf9bf2', undefined, '手柄正在安全释放，请稍后重试', this.i18nRevision), AppToastKind.INFO);
  }

  private closeVirtualController(): void {
    this.flushInput('controller_close');
    if (!this.setVirtualControllerMode(false, false)) {
      this.setNativeInputSuspended(true, 'overlay_opened');
      appToast(t('moonlight.moonlightstreampage.bf9bf2', undefined, '手柄正在安全释放，请稍后重试', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    this.controllerEditing = false;
    this.showController = false;
    this.syncMoonlightSystemPointer('virtual-controller-close', true);
  }

  private moonlightTouchPhase(event: TouchEvent): MoonlightTouchPhase {
    if (event.type === TouchType.Down) { return 'down'; }
    if (event.type === TouchType.Up) { return 'up'; }
    if (event.type === TouchType.Cancel) { return 'cancel'; }
    return 'move';
  }

  private trackpadCursorVisible(): boolean {
    return this.resolvedMoonlightControlMode() === 'trackpad' && this.pageActive &&
      !this.routeTerminated && !this.surfaceSuspended &&
      !this.surfaceRecovering && this.firstFrameSeen;
  }

  private clampAndPublishTrackpadCursor(): void {
    const width: number = Math.max(1, this.surfaceWidthVp);
    const height: number = Math.max(1, this.surfaceHeightVp);
    if (!this.trackpadCursorInitialized) {
      this.trackpadCursorX = width / 2;
      this.trackpadCursorY = height / 2;
      this.trackpadCursorInitialized = true;
    }
    this.trackpadCursorX = Math.max(0, Math.min(Math.max(0, width - 26),
      this.trackpadCursorX));
    this.trackpadCursorY = Math.max(0, Math.min(Math.max(0, height - 26),
      this.trackpadCursorY));
    this.publishTrackpadCursor();
  }

  private publishTrackpadCursor(): void {
    const cursor: RemoteCursorOverlayState = this.trackpadCursorOverlayState;
    const visible: boolean = this.trackpadCursorVisible();
    const circleVisible: boolean = visible &&
      normalizeRemoteCursorStyle(this.virtualMouseStyle) === 'circle';
    // In the default real-mouse style, Sunshine's streamed host cursor is the
    // source of truth. Do not invalidate even the isolated ArkUI overlay on
    // every touch sample when there is nothing local to draw.
    if (!circleVisible && cursor.renderMode === 'none' && !cursor.showCircle &&
        !cursor.showArrow) { return; }
    // Sunshine includes the host cursor in Moonlight's video stream. In the
    // default real-mouse mode that streamed cursor is the single source of
    // truth for both appearance and position; a second locally accumulated
    // arrow can never stay aligned with the host OS acceleration and latency.
    // Only the explicitly selected circle style draws a local touch indicator.
    cursor.showCircle = circleVisible;
    cursor.circleX = this.trackpadCursorX;
    cursor.circleY = this.trackpadCursorY;
    cursor.circleOuterSize = 28;
    cursor.circleRingSize = 18;
    cursor.circleDotSize = 3;
    cursor.circleColor = this.trackpadDragActive ? '#FF3B30' : '#00D1FF';
    cursor.circleDrag = this.trackpadDragActive;
    cursor.showArrow = false;
    cursor.arrowInside = false;
    cursor.arrowUsesLocalSymbol = false;
    cursor.arrowPixelMap = null;
    cursor.arrowWidth = 0;
    cursor.arrowHeight = 0;
    cursor.arrowX = 0;
    cursor.arrowY = 0;
    this.trackpadCursorRevision += 1;
    cursor.viewRevision = this.trackpadCursorRevision;
    cursor.renderMode = circleVisible ? 'circle' : 'none';
  }

  private onVirtualMouseStyleChanged(): void {
    this.publishTrackpadCursor();
  }

  private touchpadGestureScheme(): TouchpadGestureScheme {
    return normalizeTouchpadGestureScheme(this.touchpadGestureSchemeValue);
  }

  private clearTrackpadHoldTimer(): void {
    if (this.trackpadHoldTimer >= 0) {
      clearTimeout(this.trackpadHoldTimer);
      this.trackpadHoldTimer = -1;
    }
  }

  private startTrackpadHoldTimer(): void {
    this.clearTrackpadHoldTimer();
    const scheme: TouchpadGestureScheme = this.touchpadGestureScheme();
    this.trackpadHoldTimer = setTimeout((): void => {
      this.trackpadHoldTimer = -1;
      if (this.trackpadVisualTouches.size !== 1 || this.trackpadPeakContactCount >= 2 ||
        this.trackpadDragActive || !this.inputReady || this.trackpadHoldArmed ||
        this.trackpadEdgeScrolling ||
        !touchpadHoldDue(scheme, Date.now() - this.trackpadGestureStartedAtMs, this.trackpadGestureMaximumTravel)) {
        return;
      }
      this.trackpadHoldArmed = true;
      this.trackpadTapDragArmed = false;
      this.trackpadGestureDone = true;
      if (scheme === 'hold-drag') {
        this.flushPendingTrackpadPointer();
        this.trackpadDragActive = this.sendTrackpadButton(1, true);
        this.clampAndPublishTrackpadCursor();
      }
      playTouchHaptic('press');
    }, touchpadHoldDelayMs(scheme));
  }

  private resetTrackpadGesture(releaseDrag: boolean): void {
    this.clearTrackpadHoldTimer();
    if (releaseDrag && this.trackpadDragActive) {
      this.sendTrackpadButton(1, false);
    }
    this.trackpadVisualTouches.clear();
    this.trackpadGestureStartedAtMs = 0;
    this.trackpadGestureMaximumTravel = 0;
    this.trackpadPeakContactCount = 0;
    this.trackpadGestureMoved = false;
    this.trackpadDragActive = false;
    this.trackpadTapDragArmed = false;
    this.trackpadHoldArmed = false;
    this.trackpadHoldScrolling = false;
    this.trackpadEdgeScrolling = false;
    this.trackpadGestureDone = false;
    this.trackpadThreeScrollActive = false;
    this.trackpadScrolledThisGesture = false;
    this.trackpadScrollVelocity = resetScrollVelocityTracker();
    this.trackpadScrollCentroidX = 0;
    this.trackpadScrollCentroidY = 0;
    this.trackpadScrollCentroidValid = false;
    this.trackpadCurveState = resetTouchpadPointerCurveState();
    this.moonlightTwoFingerState = idleCanvasTwoFingerState();
    this.moonlightTwoFingerSuppressedUntilRelease = false;
    this.moonlightCanvasPinchActive = false;
    this.moonlightCanvasPinchLastScale = 1;
  }

  private trackpadReferenceScale(): number {
    const touchWidth: number = Math.max(1, this.trackpadInputSurfaceWidth());
    const touchHeight: number = Math.max(1, this.surfaceHeightVp);
    const referenceArea: number = MOONLIGHT_TRACKPAD_REFERENCE_WIDTH *
      MOONLIGHT_TRACKPAD_REFERENCE_HEIGHT;
    const touchArea: number = touchWidth * touchHeight;
    return Math.max(0.75, Math.min(2.5, Math.sqrt(referenceArea / touchArea)));
  }

  private trackpadStepIsDiscontinuous(deltaX: number, deltaY: number): boolean {
    const distance: number = Math.hypot(deltaX, deltaY);
    const smallestEdge: number = Math.min(
      Math.max(1, this.trackpadInputSurfaceWidth()),
      Math.max(1, this.surfaceHeightVp));
    const maximum: number = Math.min(MOONLIGHT_TRACKPAD_MAX_LOCAL_STEP_VP,
      Math.max(160, smallestEdge * MOONLIGHT_TRACKPAD_MAX_LOCAL_STEP_RATIO));
    return !Number.isFinite(distance) || distance > maximum;
  }

  private trackpadCentroid(): MoonlightTouchPoint | null {
    if (this.trackpadVisualTouches.size < 2) { return null; }
    let x: number = 0;
    let y: number = 0;
    let count: number = 0;
    this.trackpadVisualTouches.forEach((point: MoonlightTouchPoint): void => {
      x += point.x;
      y += point.y;
      count += 1;
    });
    return count > 0 ? { x: x / count, y: y / count } : null;
  }

  private trackpadSpan(): number {
    const points: MoonlightTouchPoint[] = [];
    this.trackpadVisualTouches.forEach((point: MoonlightTouchPoint): void => {
      if (points.length < 2) { points.push(point); }
    });
    if (points.length < 2) { return 0; }
    return Math.hypot(points[1].x - points[0].x, points[1].y - points[0].y);
  }

  private beginMoonlightTwoFingerCandidate(centroid: MoonlightTouchPoint): void {
    if (this.moonlightTwoFingerSuppressedUntilRelease) { return; }
    this.moonlightTwoFingerSequence += 1;
    const canPan: boolean = this.moonlightPinchZoomEnabled &&
      this.moonlightCanvasTransformInitialized &&
      canvasTransformCanPan(this.moonlightCanvasTransform,
        this.moonlightCanvasViewportSnapshot ??
          this.moonlightCanvasViewport());
    this.moonlightTwoFingerState = beginCanvasTwoFingerCandidate(
      this.moonlightTwoFingerSequence, centroid.x, centroid.y, Date.now(),
      this.moonlightPinchZoomEnabled, canPan, this.trackpadSpan());
  }

  private panMoonlightCanvas(deltaX: number, deltaY: number): void {
    if (!this.moonlightPinchZoomEnabled || !this.moonlightCanvasTransformInitialized) { return; }
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ??
      this.moonlightCanvasViewport();
    const pxPerVpX: number = viewport.surfaceWidth / Math.max(1, this.surfaceWidthVp);
    const pxPerVpY: number = viewport.surfaceHeight / Math.max(1, this.surfaceHeightVp);
    this.moonlightCanvasTransform = panCanvasTransform(
      this.moonlightCanvasTransform, viewport,
      deltaX * pxPerVpX, deltaY * pxPerVpY);
    this.refreshMoonlightCanvasTransformModified(viewport);
    this.submitMoonlightCanvasTransform();
  }

  private startMoonlightCanvasPinch(event: GestureEvent): void {
    if (this.moonlightTwoFingerSuppressedUntilRelease ||
      !this.moonlightPinchZoomEnabled || this.rendererHandle <= 0) { return; }
    if (!this.moonlightCanvasTransformInitialized) {
      this.bindMoonlightCanvasTransform(
        this.rendererSurfaceWidthPx, this.rendererSurfaceHeightPx, false);
    }
    if (this.moonlightTwoFingerState.owner === 'idle') {
      this.moonlightTwoFingerSequence += 1;
      this.moonlightTwoFingerState = beginCanvasTwoFingerCandidate(
        this.moonlightTwoFingerSequence, event.pinchCenterX, event.pinchCenterY,
        Date.now(), true,
        canvasTransformCanPan(this.moonlightCanvasTransform,
          this.moonlightCanvasViewportSnapshot ?? this.moonlightCanvasViewport()));
    }
    const claimed: CanvasTwoFingerState =
      claimCanvasTwoFingerPinch(this.moonlightTwoFingerState, false);
    if (claimed.owner !== 'canvas-pinch') { return; }
    this.moonlightTwoFingerState = claimed;
    this.moonlightCanvasPinchActive = true;
    this.moonlightCanvasPinchLastScale = 1;
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ??
      this.moonlightCanvasViewport();
    this.moonlightCanvasPinchLastCenterX =
      event.pinchCenterX * viewport.surfaceWidth / Math.max(1, this.surfaceWidthVp);
    this.moonlightCanvasPinchLastCenterY =
      event.pinchCenterY * viewport.surfaceHeight / Math.max(1, this.surfaceHeightVp);
    this.trackpadGestureMoved = true;
  }

  private updateMoonlightCanvasPinch(event: GestureEvent): void {
    if (!this.moonlightCanvasPinchActive || !this.moonlightPinchZoomEnabled) { return; }
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ??
      this.moonlightCanvasViewport();
    const nextScale: number = Number.isFinite(event.scale) && event.scale > 0 ?
      event.scale : this.moonlightCanvasPinchLastScale;
    const centerX: number =
      event.pinchCenterX * viewport.surfaceWidth / Math.max(1, this.surfaceWidthVp);
    const centerY: number =
      event.pinchCenterY * viewport.surfaceHeight / Math.max(1, this.surfaceHeightVp);
    this.moonlightCanvasTransform = pinchCanvasTransform(
      this.moonlightCanvasTransform, viewport, centerX, centerY,
      nextScale / this.moonlightCanvasPinchLastScale,
      centerX - this.moonlightCanvasPinchLastCenterX,
      centerY - this.moonlightCanvasPinchLastCenterY);
    this.moonlightCanvasPinchLastScale = nextScale;
    this.moonlightCanvasPinchLastCenterX = centerX;
    this.moonlightCanvasPinchLastCenterY = centerY;
    this.refreshMoonlightCanvasTransformModified(viewport);
    this.submitMoonlightCanvasTransform();
  }

  private finishMoonlightCanvasPinch(): void {
    this.moonlightCanvasPinchActive = false;
    this.moonlightCanvasPinchLastScale = 1;
  }

  private applyMoonlightTrackpadPointerFollow(): void {
    if (!this.moonlightCanvasTransformInitialized) { return; }
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ??
      this.moonlightCanvasViewport();
    const result: CanvasLocalPointerFollowResult = followCanvasForLocalPointer({
      enabled: this.moonlightPinchZoomEnabled,
      transform: this.moonlightCanvasTransform,
      viewport,
      surfaceWidthVp: this.surfaceWidthVp,
      surfaceHeightVp: this.surfaceHeightVp,
      localX: this.trackpadCursorX,
      localY: this.trackpadCursorY,
      pxPerVpX: viewport.surfaceWidth / Math.max(1, this.surfaceWidthVp),
      pxPerVpY: viewport.surfaceHeight / Math.max(1, this.surfaceHeightVp)
    });
    if (!result.moved) { return; }
    this.moonlightCanvasTransform = result.transform;
    this.refreshMoonlightCanvasTransformModified(viewport);
    this.trackpadCursorX = result.pointerX;
    this.trackpadCursorY = result.pointerY;
    this.submitMoonlightCanvasTransform();
  }

  /**
   * Phone/Pad virtual trackpad uses the ordinary Moonlight pointer lane.
   * This matches RDP/VNC's proven input route and avoids coupling cursor motion
   * to Sunshine's optional direct-touch negotiation. Direct touch continues
   * to use moonlightSendTouch in `handleMoonlightTouch` below.
   */
  /** A touch scroll sample: sent now, and remembered for the release momentum. */
  private sendTrackpadTouchScroll(dx: number, dy: number): void {
    this.trackpadScrolledThisGesture = true;
    this.trackpadScrollVelocity = trackScrollVelocity(this.trackpadScrollVelocity, dx, dy, Date.now());
    this.sendTrackpadScroll(dx, dy);
  }

  private startTrackpadScrollMomentum(): void {
    const scrolled: boolean = this.trackpadScrolledThisGesture;
    const tracker: ScrollVelocityTracker = this.trackpadScrollVelocity;
    this.trackpadScrolledThisGesture = false;
    this.trackpadScrollVelocity = resetScrollVelocityTracker();
    if (!scrolled) { return; }
    const momentum: ScrollMomentumState = startScrollMomentum(tracker, Date.now());
    if (!momentum.active) { return; }
    this.cancelTrackpadScrollMomentum();
    this.trackpadScrollMomentum = momentum;
    this.trackpadScrollMomentumLastMs = Date.now();
    this.trackpadScrollMomentumTimer = setInterval((): void => {
      if (!this.inputReady) {
        this.cancelTrackpadScrollMomentum();
        return;
      }
      const now: number = Date.now();
      const frame = advanceScrollMomentum(this.trackpadScrollMomentum, now - this.trackpadScrollMomentumLastMs);
      this.trackpadScrollMomentumLastMs = now;
      this.trackpadScrollMomentum = frame.state;
      this.sendTrackpadScroll(frame.dx, frame.dy);
      if (!frame.state.active) {
        this.cancelTrackpadScrollMomentum();
      }
    }, SCROLL_MOMENTUM_FRAME_MS);
  }

  private cancelTrackpadScrollMomentum(): void {
    if (this.trackpadScrollMomentumTimer >= 0) {
      clearInterval(this.trackpadScrollMomentumTimer);
      this.trackpadScrollMomentumTimer = -1;
    }
    this.trackpadScrollMomentum = idleScrollMomentum();
  }

  private handleMoonlightTrackpad(event: TouchEvent,
    phase: MoonlightTouchPhase): void {
    const points = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    if (phase === 'cancel') {
      this.cancelTrackpadScrollMomentum();
      this.discardPendingTrackpadPointer();
      this.resetTrackpadGesture(true);
      this.clampAndPublishTrackpadCursor();
      return;
    }

    if (phase === 'down') {
      if (this.trackpadVisualTouches.size === 0) {
        // A finger landing stops a flicked scroll at once.
        this.cancelTrackpadScrollMomentum();
        this.resetTrackpadGesture(false);
        this.trackpadGestureStartedAtMs = Date.now();
        const firstX: number = points.length > 0 ? points[0].x : 0;
        const firstY: number = points.length > 0 ? points[0].y : 0;
        this.trackpadStartLocalX = firstX;
        this.trackpadStartLocalY = firstY;
        const fromLastTapVp: number = Math.hypot(firstX - this.trackpadLastTapLocalX,
          firstY - this.trackpadLastTapLocalY);
        this.trackpadTapDragArmed = isTouchpadTapDragPress(this.trackpadGestureStartedAtMs,
          this.trackpadLastTapUpMs, fromLastTapVp);
        this.trackpadLastTapUpMs = 0;
        this.trackpadEdgeScrolling = points.length > 0 && isTouchpadEdgeScrollStart(
          this.touchpadGestureScheme(), firstX, this.trackpadInputSurfaceWidth());
        if (this.trackpadEdgeScrolling) {
          this.trackpadTapDragArmed = false;
          this.clearTrackpadHoldTimer();
        } else {
          this.startTrackpadHoldTimer();
        }
      }
      for (let index: number = 0; index < points.length; index++) {
        const id: number = Math.max(1, Math.floor(points[index].id) + 1);
        this.trackpadVisualTouches.set(id,
          { x: points[index].x, y: points[index].y });
      }
      this.trackpadPeakContactCount = Math.max(
        this.trackpadPeakContactCount, this.trackpadVisualTouches.size);
      if (this.trackpadVisualTouches.size >= 2) {
        this.clearTrackpadHoldTimer();
      }
      if (this.trackpadVisualTouches.size > 2) {
        this.finishMoonlightCanvasPinch();
        this.moonlightTwoFingerState = idleCanvasTwoFingerState();
        this.moonlightTwoFingerSuppressedUntilRelease = true;
        this.trackpadScrollCentroidValid = false;
        const landed: MoonlightTouchPoint | null = this.trackpadCentroid();
        if (landed !== null && !this.trackpadThreeScrollActive) {
          this.trackpadThreeStartX = landed.x;
          this.trackpadThreeStartY = landed.y;
        }
        this.clampAndPublishTrackpadCursor();
        return;
      }
      const centroid: MoonlightTouchPoint | null = this.trackpadCentroid();
      if (centroid !== null && this.trackpadVisualTouches.size === 2) {
        if (this.trackpadPeakContactCount === 2 && !this.trackpadDragActive) {
          // The two-finger tap is judged from the second finger's landing, not from the first finger's aiming.
          this.trackpadGestureStartedAtMs = Date.now();
          this.trackpadGestureMaximumTravel = 0;
          this.trackpadGestureMoved = false;
        }
        this.trackpadScrollCentroidX = centroid.x;
        this.trackpadScrollCentroidY = centroid.y;
        this.trackpadScrollCentroidValid = true;
        this.beginMoonlightTwoFingerCandidate(centroid);
      }
      this.clampAndPublishTrackpadCursor();
      return;
    }

    if (phase === 'move') {
      let relativeX: number = 0;
      let relativeY: number = 0;
      const previouslySingle: boolean = this.trackpadVisualTouches.size <= 1;
      for (let index: number = 0; index < points.length; index++) {
        const id: number = Math.max(1, Math.floor(points[index].id) + 1);
        const next: MoonlightTouchPoint = { x: points[index].x, y: points[index].y };
        const previous: MoonlightTouchPoint | undefined = this.trackpadVisualTouches.get(id);
        if (previous !== undefined) {
          const dx: number = next.x - previous.x;
          const dy: number = next.y - previous.y;
          this.trackpadGestureMaximumTravel += Math.hypot(dx, dy);
          if (previouslySingle) {
            relativeX += dx;
            relativeY += dy;
          }
        }
        this.trackpadVisualTouches.set(id, next);
      }
      this.trackpadPeakContactCount = Math.max(
        this.trackpadPeakContactCount, this.trackpadVisualTouches.size);
      if (this.trackpadVisualTouches.size <= 1 && this.trackpadPeakContactCount <= 1) {
        const distance: number = Math.hypot(relativeX, relativeY);
        if (this.trackpadGestureMaximumTravel > TOUCH_TAP_MAX_TRAVEL_VP) {
          this.clearTrackpadHoldTimer();
        }
        if (this.trackpadEdgeScrolling ||
          (this.trackpadHoldArmed && this.touchpadGestureScheme() === 'one-finger')) {
          if (!this.trackpadHoldScrolling && this.trackpadGestureMaximumTravel <= TOUCH_TAP_MAX_TRAVEL_VP) {
            this.clampAndPublishTrackpadCursor();
            return;
          }
          if (!this.trackpadHoldScrolling) {
            this.trackpadHoldScrolling = true;
            this.trackpadGestureDone = true;
            this.clearTrackpadHoldTimer();
          }
          const scrollDx: number = this.trackpadEdgeScrolling ? 0 : relativeX;
          if (Math.hypot(scrollDx, relativeY) >= 0.35) {
            this.trackpadGestureMoved = true;
            this.sendTrackpadTouchScroll(scrollDx, relativeY);
          }
          this.clampAndPublishTrackpadCursor();
          return;
        }
        if (!this.trackpadDragActive && this.trackpadTapDragArmed &&
            touchpadTapDragShouldStart(this.trackpadGestureMaximumTravel)) {
          // Tap, then press and move: drag, as on a laptop touchpad.
          this.trackpadTapDragArmed = false;
          this.clearTrackpadHoldTimer();
          this.flushPendingTrackpadPointer();
          this.trackpadDragActive = this.sendTrackpadButton(1, true);
          if (this.trackpadDragActive) { playTouchHaptic('press'); }
        }
        if ((this.trackpadDragActive || !this.trackpadGestureDone) && distance >= 0.1) {
          this.trackpadGestureMoved = this.trackpadGestureMoved ||
            this.trackpadGestureMaximumTravel > TOUCH_TAP_MAX_TRAVEL_VP;
          if (this.trackpadStepIsDiscontinuous(relativeX, relativeY)) {
            // A surface reparent/orientation change can switch the local
            // coordinate origin between two events. Re-anchor this event so a
            // PIP or foreground transition cannot teleport the host pointer.
            this.trackpadCurveState = resetTouchpadPointerCurveState();
            this.clampAndPublishTrackpadCursor();
            return;
          }
          // Reuse the same bounded, immediate velocity curve as the RDP/VNC/
          // RustDesk virtual trackpad. Moonlight remains relative on the wire;
          // the UI lane coalesces deltas to presentation cadence and the
          // native mapper preserves fractional remainder until an integral
          // host movement is available.
          const curve = touchpadPointerCurve(
            relativeX, relativeY, Date.now(), this.trackpadCurveState);
          this.trackpadCurveState = curve.state;
          const gain: number = this.trackpadReferenceScale() *
            clampTouchpadEffectiveGain(curve.gain, normalizeTouchpadSpeed(this.moonlightTouchpadSpeed));
          const projected: MoonlightDesktopRelativeInput =
            projectMoonlightDesktopRelativeInput(
              relativeX, relativeY, gain,
              this.moonlightControlFlipX, this.moonlightControlFlipY,
              this.moonlightVisualFlipX, this.moonlightVisualFlipY);
          this.trackpadCursorX += projected.visualX;
          this.trackpadCursorY += projected.visualY;
          this.applyMoonlightTrackpadPointerFollow();
          this.queueTrackpadPointer(projected.wireX, projected.wireY);
        }
        this.trackpadScrollCentroidValid = false;
      } else if (this.trackpadVisualTouches.size >= 3) {
        // Three fingers scroll (two fingers zoom and pan the picture when zoom is on); the centroid is re-anchored
        // whenever a finger lands or lifts, so a count change never scrolls.
        const centroid: MoonlightTouchPoint | null = this.trackpadCentroid();
        if (centroid !== null && !this.trackpadThreeScrollActive &&
          threeFingerScrollEngaged(centroid.x - this.trackpadThreeStartX, centroid.y - this.trackpadThreeStartY)) {
          // Moved past the slop: from here three fingers scroll (re-anchored, so the slop is not sent).
          this.trackpadThreeScrollActive = true;
          this.trackpadScrollCentroidValid = false;
        }
        if (centroid !== null && this.trackpadThreeScrollActive && this.trackpadScrollCentroidValid) {
          const dx: number = centroid.x - this.trackpadScrollCentroidX;
          const dy: number = centroid.y - this.trackpadScrollCentroidY;
          if (Math.hypot(dx, dy) >= 0.35) {
            this.trackpadGestureMoved = true;
            this.sendTrackpadTouchScroll(dx, dy);
          }
        }
        if (centroid !== null) {
          this.trackpadScrollCentroidX = centroid.x;
          this.trackpadScrollCentroidY = centroid.y;
          this.trackpadScrollCentroidValid = true;
        }
      } else {
        const centroid: MoonlightTouchPoint | null = this.trackpadCentroid();
        if (centroid !== null && !this.moonlightTwoFingerSuppressedUntilRelease &&
          this.moonlightTwoFingerState.owner === 'idle') {
          this.beginMoonlightTwoFingerCandidate(centroid);
        }
        if (centroid !== null && this.trackpadScrollCentroidValid) {
          const dx: number = centroid.x - this.trackpadScrollCentroidX;
          const dy: number = centroid.y - this.trackpadScrollCentroidY;
          const result = advanceCanvasTwoFingerMove(
            this.moonlightTwoFingerState, centroid.x, centroid.y, Date.now(),
            false, this.trackpadSpan());
          this.moonlightTwoFingerState = result.state;
          if (shouldApplyCanvasTwoFingerPan(this.moonlightTwoFingerState)) {
            this.trackpadGestureMoved = true;
            this.panMoonlightCanvas(result.deltaX, result.deltaY);
          } else if (shouldSendCanvasTwoFingerScroll(this.moonlightTwoFingerState) &&
            Math.hypot(dx, dy) >= 0.35) {
            this.trackpadGestureMoved = this.trackpadGestureMoved ||
              this.trackpadGestureMaximumTravel > 6;
            this.sendTrackpadTouchScroll(dx, dy);
          }
        }
        if (centroid !== null) {
          this.trackpadScrollCentroidX = centroid.x;
          this.trackpadScrollCentroidY = centroid.y;
          this.trackpadScrollCentroidValid = true;
        }
      }
      this.clampAndPublishTrackpadCursor();
      return;
    }

    if (points.length === 0) {
      this.flushPendingTrackpadPointer();
      this.resetTrackpadGesture(true);
      this.clampAndPublishTrackpadCursor();
      return;
    }
    for (let index: number = 0; index < points.length; index++) {
      const id: number = Math.max(1, Math.floor(points[index].id) + 1);
      this.trackpadVisualTouches.delete(id);
    }
    if (this.trackpadVisualTouches.size > 0) {
      const centroid: MoonlightTouchPoint | null = this.trackpadCentroid();
      if (centroid !== null) {
        this.trackpadScrollCentroidX = centroid.x;
        this.trackpadScrollCentroidY = centroid.y;
        this.trackpadScrollCentroidValid = true;
      }
      this.clampAndPublishTrackpadCursor();
      return;
    }
    this.clearTrackpadHoldTimer();
    const durationMs: number = this.trackpadGestureStartedAtMs > 0 ?
      Date.now() - this.trackpadGestureStartedAtMs : Number.MAX_SAFE_INTEGER;
    // One finger: short and nearly still (a slow aiming nudge is no click). Two fingers keep a looser window.
    const tap: boolean = this.trackpadPeakContactCount === 1 ?
      isTouchpadTap(durationMs, this.trackpadGestureMaximumTravel) :
      !this.trackpadGestureMoved && this.trackpadGestureMaximumTravel <= 12 && durationMs <= 380;
    const holdSlid: boolean = this.trackpadHoldScrolling ||
      this.trackpadGestureMaximumTravel > TOUCH_TAP_MAX_TRAVEL_VP;
    const holdRelease: TouchpadHoldRelease = this.trackpadPeakContactCount === 1 ?
      touchpadHoldRelease(this.touchpadGestureScheme(), this.trackpadHoldArmed, holdSlid) : 'none';
    this.flushPendingTrackpadPointer();
    if (this.trackpadDragActive) {
      this.sendTrackpadButton(1, false);
      if (holdRelease === 'right-click') {
        if (this.clickTrackpadButton(3)) { playTouchHaptic('click'); }
      }
    } else if (holdRelease === 'right-click') {
      if (this.clickTrackpadButton(3)) { playTouchHaptic('click'); }
    } else if (!this.trackpadGestureDone && tap && this.trackpadPeakContactCount === 1) {
      const clicked: boolean = this.clickTrackpadButton(1);
      if (clicked) {
        this.trackpadLastTapUpMs = Date.now();
        this.trackpadLastTapLocalX = this.trackpadStartLocalX;
        this.trackpadLastTapLocalY = this.trackpadStartLocalY;
        this.scheduleMoonlightKeyboardAutoOpen('touchpad-left-click');
      }
    } else if (tap && this.trackpadPeakContactCount === 2 &&
      shouldPreserveCanvasTwoFingerRightClick(this.moonlightTwoFingerState)) {
      if (this.clickTrackpadButton(3)) { playTouchHaptic('click'); }
    } else if (this.trackpadPeakContactCount === 3 && !this.trackpadThreeScrollActive &&
      isMultiFingerTap(durationMs, false)) {
      // A still three-finger tap is a middle click.
      if (this.clickTrackpadButton(2)) { playTouchHaptic('click'); }
    }
    this.startTrackpadScrollMomentum();
    this.resetTrackpadGesture(false);
    this.clampAndPublishTrackpadCursor();
  }

  /** Fingers that went down on an overlay registered with the touch shield (the session rail): never the stream's. */
  private readonly overlayTouchShield: SessionTouchShieldTracker = new SessionTouchShieldTracker();

  private handleMoonlightTouch = (event: TouchEvent): void => {
    event.stopPropagation();
    if (this.overlayTouchShield.shields(event)) { return; }
    this.observeMoonlightAdaptiveInput('touch');
    const phase: MoonlightTouchPhase = this.moonlightTouchPhase(event);
    if (phase === 'down' && this.trackpadVisualTouches.size === 0 && !this.prepareMoonlightFocusMutation(true)) { return; }
    if (this.resolvedMoonlightControlMode() === 'trackpad') {
      this.handleMoonlightTrackpad(event, phase);
    }
    if ((phase === 'up' || phase === 'cancel') && this.trackpadVisualTouches.size === 0 && this.keyboardOpen) {
      this.submitMoonlightCanvasTransform();
    }
  }

  private handleMoonlightSurfaceTouch = (event: TouchEvent): void => {
    if (this.overlayTouchShield.shields(event)) { return; }
    if (this.controlMode === 'keyboardMouse') {
      if (!this.moonlightPinchZoomEnabled || event.sourceTool !== SourceTool.Finger) {
        return;
      }
      const phase: MoonlightTouchPhase = this.moonlightTouchPhase(event);
      if (phase === 'down' && this.trackpadVisualTouches.size === 0) {
        // Keyboard/mouse mode deliberately ignores one-finger touch. When the
        // second contact arrives, seed both active contacts so the same shared
        // two-finger policy can provide pure pan without creating a one-finger
        // pointer lane in this mode.
        this.resetTrackpadGesture(false);
        this.trackpadGestureStartedAtMs = Date.now();
        for (let index: number = 0; index < event.touches.length; index++) {
          const id: number = Math.max(1, Math.floor(event.touches[index].id) + 1);
          this.trackpadVisualTouches.set(id,
            { x: event.touches[index].x, y: event.touches[index].y });
        }
        for (let index: number = 0; index < event.changedTouches.length; index++) {
          const id: number = Math.max(1, Math.floor(event.changedTouches[index].id) + 1);
          this.trackpadVisualTouches.set(id,
            { x: event.changedTouches[index].x, y: event.changedTouches[index].y });
        }
        if (this.trackpadVisualTouches.size < 2) {
          this.resetTrackpadGesture(false);
          return;
        }
      }
      if (phase !== 'cancel' && this.trackpadVisualTouches.size < 2 &&
        this.trackpadPeakContactCount < 2) {
        return;
      }
      event.stopPropagation();
      this.handleMoonlightTrackpad(event, phase);
      return;
    }
    this.observeMoonlightAdaptiveInput('touch');
    if (this.resolvedMoonlightControlMode() === 'trackpad') {
      this.handleMoonlightTouch(event);
    }
  }

  private cancelActiveMoonlightTouches(): void {
    this.discardPendingTrackpadPointer();
    this.resetTrackpadGesture(true);
    this.publishTrackpadCursor();
  }

  private moonlightPhysicalKeyboardCaptureEnabled(): boolean {
    if (this.remoteKeyboardInputIntent === 'virtual') { return false; }
    // Pad and PC are explicit physical keyboard/mouse product modes. Preserve
    // the opt-in switch for a phone with an occasionally attached keyboard,
    // but do not leave the primary Pad/PC input path disabled by the old phone
    // default stored in a compatible settings record.
    return moonlightPhysicalKeyboardCaptureEnabled(
      this.effectiveSettings.input.captureKeyboard, this.isPadDevice,
      this.isDesktopDevice, this.sessionWindowId, this.controlMode);
  }

  private harmonyShortcutBlockingActive(): boolean {
    return harmonyShortcutBlockingEnabled(
      decodeHarmonyShortcutBlockingPreferences(this.harmonyShortcutBlockingEncoded),
      harmonyShortcutDeviceClass(this.isDesktopDevice, this.isPadDevice),
      'moonlight');
  }

  private onHarmonyShortcutBlockingChange(): void {
    HarmonySystemKeyCapture.getInstance().resetFailure();
    this.syncHarmonyShortcutCapture('preference-change');
  }

  private localInputWasBlocked: boolean = false;
  private restoreInputAfterLocal: boolean = false;
  private onHarmonyShortcutInputOwnerChange(): void {
    this.sessionInputOwner.invalidate();
    const blocked: boolean = this.moonlightModalOwnsInput();
    if (blocked) {
      if (!this.localInputWasBlocked) {
        this.restoreInputAfterLocal = this.physicalKeyboardProxyFocused || this.keyboardOpen;
        this.resetMoonlightImeSession('local-owner'); this.neutralizeMoonlightBarrierKeys();
        this.flushInput('local-owner');
      }
      this.clearMoonlightPhysicalKeyboardFocusSchedule(); this.clearMoonlightVirtualKeyboardFocusSchedule();
      this.physicalKeyboardProxyFocused = false;
    } else if (this.localInputWasBlocked && this.restoreInputAfterLocal && this.sessionViewVisible && !this.appInBackground) {
      if (this.keyboardOpen) { this.startMoonlightImeSession(); this.scheduleMoonlightVirtualKeyboardFocus('local-owner-released'); }
      else { this.scheduleMoonlightPhysicalKeyboardFocus('local-owner-released'); }
      this.restoreInputAfterLocal = false;
    }
    this.localInputWasBlocked = blocked;
    this.syncHarmonyShortcutCapture('input-owner-change');
  }

  private syncMoonlightSystemTopInset(current: window.Window): void {
    let top: number = 0;
    try {
      const area: window.AvoidArea = current.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      if (area.visible && Number.isFinite(area.topRect.height)) {
        top = Math.max(0, Math.min(96, this.getUIContext().px2vp(area.topRect.height)));
      }
    } catch (_error) {}
    if (this.isDesktopDevice || this.sessionWindowId.length > 0) {
      if (Math.abs(top - this.moonlightSystemTopVp) >= 0.5) { this.moonlightSystemTopVp = top; }
    }
  }

  private registerHarmonyShortcutWindowListeners(): void {
    if (this.harmonyShortcutWindow !== null &&
      this.harmonyShortcutWindowStatusCallback !== null &&
      this.harmonyShortcutWindowEventCallback !== null) { return; }
    this.unregisterHarmonyShortcutWindowListeners();
    const generation: number = ++this.harmonyShortcutWindowListenerGeneration;
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (!context) { return; }
    window.getLastWindow(context).then((current: window.Window): void => {
      if (generation !== this.harmonyShortcutWindowListenerGeneration) { return; }
      this.harmonyShortcutWindow = current;
      const keyboardCallback = (data: window.AvoidAreaOptions): void => {
        if (generation !== this.harmonyShortcutWindowListenerGeneration ||
          (data.type !== window.AvoidAreaType.TYPE_KEYBOARD &&
          data.type !== window.AvoidAreaType.TYPE_SYSTEM)) { return; }
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          this.syncMoonlightSystemTopInset(current);
          return;
        }
        this.keyboardWindowRect = { x: data.area.bottomRect.left, y: data.area.bottomRect.top,
          width: data.area.bottomRect.width, height: data.area.bottomRect.height };
        if (this.keyboardOpen && this.trackpadVisualTouches.size === 0 && !this.moonlightPhysicalMouseButtonDown) {
          this.submitMoonlightCanvasTransform();
        }
      };
      this.syncMoonlightSystemTopInset(current);
      try {
        const area: window.AvoidArea = current.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD);
        this.keyboardWindowRect = { x: area.bottomRect.left, y: area.bottomRect.top,
          width: area.bottomRect.width, height: area.bottomRect.height };
        current.on('avoidAreaChange', keyboardCallback);
        this.keyboardAvoidAreaCallback = keyboardCallback;
      } catch (_error) { this.keyboardAvoidAreaCallback = null; }
      const eventCallback = (event: window.WindowEventType): void => {
        if (!remoteInputWindowListenerIsCurrent(
          generation, this.harmonyShortcutWindowListenerGeneration)) { return; }
        let eventName: string = 'shown';
        if (event === window.WindowEventType.WINDOW_ACTIVE) {
          eventName = 'active';
        } else if (event === window.WindowEventType.WINDOW_INACTIVE) {
          eventName = 'inactive';
        } else if (event === window.WindowEventType.WINDOW_HIDDEN) {
          eventName = 'hidden';
        } else if (event === window.WindowEventType.WINDOW_DESTROYED) {
          eventName = 'destroyed';
        }
        const wasActive: boolean = this.harmonyShortcutWindowActive;
        this.harmonyShortcutWindowActive = remoteInputWindowActiveAfterEvent(
          this.harmonyShortcutWindowActive, eventName);
        this.harmonyShortcutWindowFocusKnown = remoteInputWindowFocusKnownAfterEvent(
          this.harmonyShortcutWindowFocusKnown, eventName);
        if (wasActive && !this.harmonyShortcutWindowActive) {
          this.releaseMoonlightSurfacePointer('window-' + eventName);
          this.releaseMoonlightKeysForWindowChange();
        } else if (!wasActive && this.harmonyShortcutWindowActive) {
          HarmonySystemKeyCapture.getInstance().resetFailure();
          // What was reset meanwhile elsewhere (设置, another window, a sync) shows in the panel's dots.
          this.refreshMoonlightHostScope();
        }
        this.syncHarmonyShortcutCapture('window-event-' + eventName);
        if (!wasActive && this.harmonyShortcutWindowActive) {
          this.physicalKeyboardProxyFocused = false;
          this.scheduleMoonlightPhysicalKeyboardFocus('window-active');
        }
      };
      try {
        current.on('windowEvent', eventCallback);
        this.harmonyShortcutWindowEventCallback = eventCallback;
      } catch (error) {
        this.harmonyShortcutWindowEventCallback = null;
        this.harmonyShortcutWindowActive = false;
        this.harmonyShortcutWindowFocusKnown = false;
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'harmony shortcut window focus unavailable=' + JSON.stringify(error));
      }
      if (this.harmonyShortcutWindowEventCallback !== null) {
        try {
          this.harmonyShortcutWindowActive = current.isFocused();
          this.harmonyShortcutWindowFocusKnown = true;
        } catch (error) {
          this.harmonyShortcutWindowActive = false;
          this.harmonyShortcutWindowFocusKnown = false;
          hilog.warn(0x0014, 'MoonlightStreamUi',
            'harmony shortcut focus snapshot unavailable=' + JSON.stringify(error));
        }
      }
      const statusCallback = (status: window.WindowStatusType): void => {
        if (!remoteInputWindowListenerIsCurrent(
          generation, this.harmonyShortcutWindowListenerGeneration)) { return; }
        this.harmonyShortcutWindowMinimized =
          status === window.WindowStatusType.MINIMIZE;
        this.syncHarmonyShortcutCapture('window-status-change');
      };
      try {
        current.on('windowStatusChange', statusCallback);
        this.harmonyShortcutWindowStatusCallback = statusCallback;
      } catch (error) {
        this.harmonyShortcutWindowStatusCallback = null;
        this.harmonyShortcutWindowMinimized = true;
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'harmony shortcut window status unavailable=' + JSON.stringify(error));
      }
      if (this.harmonyShortcutWindowStatusCallback !== null) {
        try {
          this.harmonyShortcutWindowMinimized =
            current.getWindowStatus() === window.WindowStatusType.MINIMIZE;
        } catch (error) {
          this.harmonyShortcutWindowMinimized = true;
          hilog.warn(0x0014, 'MoonlightStreamUi',
            'harmony shortcut status snapshot unavailable=' + JSON.stringify(error));
        }
      }
      this.syncHarmonyShortcutCapture('window-listeners-ready');
    }).catch((error: Error): void => {
      if (generation !== this.harmonyShortcutWindowListenerGeneration) { return; }
      this.unregisterHarmonyShortcutWindowListeners();
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'harmony shortcut getLastWindow failed=' + error.message);
    });
  }

  /** Another window has the keyboard now: the key-ups go there, so lift what the host still holds. */
  private releaseMoonlightKeysForWindowChange(): void {
    this.clearMoonlightPhysicalKeyboardFocusSchedule();
    this.physicalKeyboardProxyFocused = false;
    this.sessionInputOwner.invalidate();
    if (!this.routeTerminated && this.inputReady) { this.flushInput('window-inactive'); }
  }

  private unregisterHarmonyShortcutWindowListeners(): void {
    this.harmonyShortcutWindowListenerGeneration += 1;
    const current: window.Window | null = this.harmonyShortcutWindow;
    if (current !== null && this.keyboardAvoidAreaCallback !== null) {
      try { current.off('avoidAreaChange', this.keyboardAvoidAreaCallback); } catch (_error) {}
    }
    this.keyboardAvoidAreaCallback = null;
    if (current !== null && this.harmonyShortcutWindowStatusCallback !== null) {
      try {
        current.off('windowStatusChange', this.harmonyShortcutWindowStatusCallback);
      } catch (_error) {}
    }
    if (current !== null && this.harmonyShortcutWindowEventCallback !== null) {
      try {
        current.off('windowEvent', this.harmonyShortcutWindowEventCallback);
      } catch (_error) {}
    }
    this.harmonyShortcutWindow = null;
    this.harmonyShortcutWindowStatusCallback = null;
    this.harmonyShortcutWindowEventCallback = null;
    this.harmonyShortcutWindowMinimized = true;
    this.harmonyShortcutWindowActive = false;
    this.harmonyShortcutWindowFocusKnown = false;
    HarmonySystemKeyCapture.getInstance().deactivate(this.harmonyShortcutCaptureOwner);
    this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
  }

  private nativeSystemKeyEligible(): boolean { return harmonyNativeKeyCaptureConfigured(this.harmonyShortcutBlockingActive()) && this.pageActive && !this.appInBackground && !this.routeTerminated && this.nativeInputAvailable() && !this.keyboardOpen && !this.keyboardImeActive && !this.moonlightModalOwnsInput() && this.moonlightTextInputWindowActive() && this.moonlightPhysicalKeyboardCaptureEnabled() && !this.shouldRequirePhysicalKeyboardLayout(); }

  private syncNativeSystemKeyCapture(): void {
    const capture: HarmonySystemKeyCapture = HarmonySystemKeyCapture.getInstance();
    if (!this.nativeSystemKeyEligible()) { capture.deactivate(this.harmonyShortcutCaptureOwner); return; }
    const windowId: number | undefined = this.getUIContext().getWindowId();
    if (windowId === undefined) { capture.deactivate(this.harmonyShortcutCaptureOwner); return; }
    const session: number = this.nativeSessionId; const generation: number = this.sessionGeneration;
    this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
    capture.activate(this.harmonyShortcutCaptureOwner, this.moonlightHardwareKeyOwner(), windowId,
      (): boolean => this.nativeSystemKeyEligible() && session === this.nativeSessionId && generation === this.sessionGeneration,
      (code: number, down: boolean): boolean => {
        if (session !== this.nativeSessionId || generation !== this.sessionGeneration) { return false; }
        // The interceptor also takes the volume buttons: unless they are sent to the remote, they stay local.
        if (!this.harmonyVolumeKeyForward && harmonyVolumeOrMediaKeyCode(code)) {
          if (down) { requestLocalVolumeKey(this.harmonyShortcutCaptureOwner, code); }
          return true;
        }
        this.observeMoonlightAdaptiveInput('keyboard');
        // The host repeats a held key itself, so a repeat (or a key it does not know) is refused here without
        // being a reason to give the capture up.
        this.sendMoonlightKey(this.mapMoonlightPhysicalKeyCode(code), down);
        return true;
      },
      (code: number): void => {
        // Pressed through ArkUI before the interceptor took over: without this its release would be lost.
        if (session === this.nativeSessionId && generation === this.sessionGeneration &&
          this.sessionInputOwner.allowsPhysical(code, false)) {
          this.sendMoonlightKey(this.mapMoonlightPhysicalKeyCode(code), false);
        }
      });
  }

  private syncHarmonyShortcutCapture(reason: string): void {
    this.syncNativeSystemKeyCapture();
    // This channel carries only volume and media keys: it follows their own setting.
    const enabled: boolean = harmonyShortcutCaptureEligible({
      configured: this.harmonyVolumeKeyForward,
      foreground: this.pageActive && !this.appInBackground,
      windowActive: this.harmonyShortcutWindowFocusKnown &&
        !this.harmonyShortcutWindowMinimized && this.harmonyShortcutWindowActive,
      sessionReady: !this.routeTerminated && this.nativeSessionId > 0 &&
        this.inputReady && this.hostId.trim().length > 0,
      inputAllowed: !this.inputSuspended && this.nativeInputAvailable() &&
        this.moonlightPhysicalKeyboardCaptureEnabled(),
      modalOwnsInput: this.moonlightPointerInteractionBlocked() ||
        this.physicalKeyboardLayoutPromptVisible
    });
    if (!enabled || HarmonySystemKeyCapture.getInstance().activeFor(this.harmonyShortcutCaptureOwner)) {
      this.harmonyShortcutCapture.deactivate(this.harmonyShortcutCaptureOwner);
      return;
    }
    const count: number = this.harmonyShortcutCapture.activate(
      this.harmonyShortcutCaptureOwner,
      (event: HarmonyCapturedSystemKeyEvent): void => {
        this.handleHarmonyCapturedSystemKey(event);
      }, harmonyShortcutCaptureKeyCodes('moonlight', this.physicalKeyboardLayout));
    hilog.info(0x0014, 'MoonlightStreamUi',
      'harmony-shortcut-capture reason=' + reason +
      ' subscriptions=' + count.toString());
  }

  private handleHarmonyCapturedSystemKey(event: HarmonyCapturedSystemKeyEvent): void {
    if (!this.nativeInputAvailable() || !this.moonlightPhysicalKeyboardCaptureEnabled()) {
      return;
    }
    const pressed: boolean = event.cancelled ? false : event.pressed;
    const remoteKeyCode: number = event.keyCode;
    const accepted: boolean = this.sendMoonlightKey(remoteKeyCode, pressed);
    hilog.info(0x0014, 'MoonlightStreamUi',
      'harmony-system-key local=' + event.keyCode.toString() +
      ' remote=' + remoteKeyCode.toString() +
      ' down=' + (pressed ? '1' : '0') +
      ' cancelled=' + (event.cancelled ? '1' : '0') +
      ' device=' + event.deviceId.toString() +
      ' accepted=' + (accepted ? '1' : '0'));
  }

  private moonlightModifierKeyPressed(event: KeyEvent, key: string): boolean {
    try {
      return event.getModifierKeyState !== undefined &&
        event.getModifierKeyState([key]);
    } catch (_) { return false; }
  }

  private moonlightShouldReserveSystemKey(event: KeyEvent): boolean {
    // A key pressed on the host is released there, whatever was pressed since.
    if (event.type === KeyType.Up && this.keyboardHardwareKeys.holds(this.moonlightHardwareKeyOwner(),
      this.mapMoonlightPhysicalKeyCode(event.keyCode, event.deviceId === undefined ? -1 : event.deviceId))) {
      return false;
    }
    if (!this.harmonyVolumeKeyForward && harmonyVolumeOrMediaKeyCode(event.keyCode) &&
      (event.keyCode >= 2000 || isHarmonySystemKeyEvent(event.keyCode, event.keyText))) { return true; }
    // Adaptive mode is allowed to become key/mouse mode from the first
    // hardware key. Forward its system shortcuts too, otherwise a first Win
    // or Alt+Tab event is consumed locally before adaptive input can switch.
    const fullPhysicalKeyboardCapture: boolean = this.controlMode === 'adaptive' ||
      this.resolvedMoonlightControlMode() === 'keyboardMouse';
    return moonlightSystemKeyReserved(event.keyCode,
      this.moonlightModifierKeyPressed(event, 'Alt'),
      this.moonlightModifierKeyPressed(event, 'Ctrl'), event.metaKey === 1,
      fullPhysicalKeyboardCapture ||
        this.effectiveSettings.input.forwardSystemShortcuts ||
        this.harmonyShortcutBlockingActive());
  }

  private clearMoonlightPhysicalKeyboardFocusSchedule(): void {
    if (this.physicalKeyboardFocusTimer < 0) { return; }
    clearTimeout(this.physicalKeyboardFocusTimer);
    this.physicalKeyboardFocusTimer = -1;
  }

  private scheduleMoonlightPhysicalKeyboardFocus(reason: string): void {
    if (this.physicalKeyboardFocusTimer >= 0 || this.physicalKeyboardProxyFocused ||
        !this.pageActive || this.appInBackground || this.routeTerminated ||
        !this.inputReady || this.inputSuspended || this.keyboardOpen ||
        this.moonlightModalOwnsInput() || !this.moonlightTextInputWindowActive() || !this.moonlightPhysicalKeyboardCaptureEnabled()) { return; }
    const ownerEpoch: number = this.sessionInputOwner.epoch();
    const focusGeneration: number = this.sessionGeneration;
    this.physicalKeyboardFocusTimer = setTimeout((): void => {
      this.physicalKeyboardFocusTimer = -1;
      if (!this.sessionInputOwner.current(ownerEpoch) || focusGeneration !== this.sessionGeneration) { return; }
      if (!this.pageActive || this.appInBackground || this.routeTerminated ||
          !this.inputReady || this.inputSuspended || this.keyboardOpen ||
          this.moonlightModalOwnsInput() || !this.moonlightTextInputWindowActive() || !this.moonlightPhysicalKeyboardCaptureEnabled()) { return; }
      try {
        const focused: boolean = focusControl.requestFocus('MoonlightKeyboardProxy');
        hilog.info(0x0014, 'MoonlightStreamUi',
          'physical keyboard proxy focus=' + (focused ? '1' : '0') +
          ' reason=' + reason);
      } catch (error) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'physical keyboard proxy focus failed reason=' + reason +
          ' error=' + JSON.stringify(error));
      }
    }, 40);
  }

  private shouldRequirePhysicalKeyboardLayout(): boolean {
    return !this.physicalKeyboardLayoutConfirmed &&
      this.resolvedMoonlightControlMode() === 'keyboardMouse' &&
      shouldChoosePhysicalKeyboardLayout('moonlight', this.isDesktopDevice, this.breakpoint);
  }

  private promptPhysicalKeyboardLayout(
    onSelected?: (layout: RemoteKeyboardLayout) => void,
    onDismissed?: () => void
  ): void {
    if (this.physicalKeyboardLayoutPromptVisible || !this.pageActive ||
        this.routeTerminated) {
      if (onDismissed !== undefined) { onDismissed(); }
      return;
    }
    this.physicalKeyboardLayoutPromptVisible = true;
    this.syncHarmonyShortcutCapture('keyboard-layout-prompt-open');
    this.clearMoonlightPhysicalKeyboardFocusSchedule();
    this.physicalKeyboardProxyFocused = false;
    this.flushInput('keyboard-layout-prompt');
    this.restoreMoonlightSystemPointer('keyboard-layout-prompt');
    this.keyboardTypeChoice = onSelected ?? null;
    this.keyboardTypeDismissed = onDismissed ?? null;
    this.keyboardTypeCardVisible = true;
  }

  /** `layout` null: the card went away without an answer. */
  private finishKeyboardTypeCard(layout: RemoteKeyboardLayout | null): void {
    if (!this.keyboardTypeCardVisible) { return; }
    const choice = this.keyboardTypeChoice;
    const dismissed = this.keyboardTypeDismissed;
    this.keyboardTypeChoice = null;
    this.keyboardTypeDismissed = null;
    this.keyboardTypeCardVisible = false;
    this.physicalKeyboardLayoutPromptVisible = false;
    this.syncHarmonyShortcutCapture('keyboard-layout-prompt-close');
    if (!this.pageActive || this.routeTerminated) {
      this.restoreMoonlightSystemPointer('keyboard-layout-stale');
      return;
    }
    if (layout === null) {
      this.syncMoonlightSystemPointer('keyboard-layout-dismissed', true);
      this.scheduleMoonlightPhysicalKeyboardFocus('keyboard-layout-dismissed');
      dismissed?.();
      return;
    }
    this.physicalKeyboardLayout = layout;
    this.physicalKeyboardLayoutConfirmed = true;
    this.keepMoonlightKeyboardLayout(layout);
    this.moonlightMacCursorWakePending = layout === RemoteKeyboardLayout.MACOS;
    choice?.(layout);
    hilog.info(0x0014, 'MoonlightStreamUi', 'physical keyboard layout selected=' + layout);
    this.syncMoonlightSystemPointer('keyboard-layout-selected', true);
    this.scheduleMoonlightPhysicalKeyboardFocus('keyboard-layout-selected');
  }

  @Builder private keyboardTypePrompt() {
    Stack() {
      MoonlightKeyboardTypeCard({
        onChoose: (layout: RemoteKeyboardLayout): void => { this.finishKeyboardTypeCard(layout); }
      })
    }.width('100%').height('100%').backgroundColor('rgba(0,0,0,0.30)')
      .hitTestBehavior(HitTestMode.Default).position({ x: 0, y: 0 }).zIndex(510)
      .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
  }

  /** Ctrl/Command follow the local keyboard (Apple or PC) and the host system together. */
  private mapMoonlightPhysicalKeyCode(keyCode: number, deviceId: number = -1): number {
    return mapPhysicalKeyForRemote(this.physicalKeyboardLayout,
      LocalKeyboardKindService.getInstance().kindFor(deviceId), keyCode);
  }

  private moonlightVirtualProxyControlKey(event: KeyEvent): boolean {
    const code: number = event.keyCode;
    if (event.type === KeyType.Up && this.keyboardHardwareKeys.holds(this.moonlightHardwareKeyOwner(),
      this.mapMoonlightPhysicalKeyCode(code))) { return true; }
    return code === KeyCode.KEYCODE_TAB || code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_DEL ||
      code === KeyCode.KEYCODE_ESCAPE || code === KeyCode.KEYCODE_DPAD_UP || code === KeyCode.KEYCODE_DPAD_DOWN ||
      code === KeyCode.KEYCODE_DPAD_LEFT || code === KeyCode.KEYCODE_DPAD_RIGHT ||
      code === KeyCode.KEYCODE_CTRL_LEFT || code === KeyCode.KEYCODE_CTRL_RIGHT ||
      code === KeyCode.KEYCODE_ALT_LEFT || code === KeyCode.KEYCODE_ALT_RIGHT ||
      code === KeyCode.KEYCODE_SHIFT_LEFT || code === KeyCode.KEYCODE_SHIFT_RIGHT ||
      code === KeyCode.KEYCODE_META_LEFT || code === KeyCode.KEYCODE_META_RIGHT ||
      this.moonlightModifierKeyPressed(event, 'Ctrl') || this.moonlightModifierKeyPressed(event, 'Alt') || event.metaKey === 1;
  }

  private handleMoonlightPhysicalKeyPreIme = (event: KeyEvent): boolean => {
    if (HarmonySystemKeyCapture.getInstance().holdsKey(this.harmonyShortcutCaptureOwner, event.keyCode)) { return true; }
    if (this.isMoonlightPadKey(event) || this.keyboardFocusBarrier.stopping() || this.keyboardOpen) { return this.handleMoonlightKey(event); }
    if (!this.moonlightPhysicalKeyboardCaptureEnabled()) { return false; }
    if (this.moonlightShouldReserveSystemKey(event)) {
      return false;
    }
    this.observeMoonlightAdaptiveInput('keyboard');
    const accepted: boolean = this.handleMoonlightKey(event);
    hilog.debug(0x0014, 'MoonlightStreamUi',
      'physical key type=' + event.type.toString() +
      ' code=' + event.keyCode.toString() +
      ' accepted=' + accepted.toString());
    // The physical proxy exists specifically to keep the system IME from
    // consuming ordinary hardware keys before Moonlight sees key-down/up.
    return accepted;
  };

  /** Follows pads from the first moment the host takes input until the page goes. */
  private watchMoonlightPads(): void {
    if (this.onPadChange !== null) { return; }
    this.onPadChange = (): void => { void this.refreshMoonlightPads(); };
    try { inputDevice.on('change', this.onPadChange); } catch (_error) { this.onPadChange = null; }
    void this.refreshMoonlightPads();
  }

  private unwatchMoonlightPads(): void {
    this.padsGeneration += 1;
    this.padRumble.stop();
    if (this.onPadChange === null) { return; }
    try { inputDevice.off('change', this.onPadChange); } catch (_error) { /* already off */ }
    this.onPadChange = null;
  }

  private async refreshMoonlightPads(): Promise<void> {
    this.padsGeneration += 1;
    const generation: number = this.padsGeneration;
    const pads: MoonlightPad[] = await connectedMoonlightPads();
    const ids: Array<number> = await moonlightPadInputDeviceIds();
    if (generation !== this.padsGeneration || !this.pageActive) { return; }
    const before: string = this.pads.length > 0 ? this.pads[0].name : '';
    this.pads = pads;
    this.padInputDeviceIds = ids;
    this.lookedUpInputDeviceIds = [];
    if (pads.length === 0) {
      this.padSettings = defaultMoonlightPadSettings();
      this.padRumble.stop();
      return;
    }
    this.padSettings = loadMoonlightPadSettings(getContext(this) as common.Context, pads[0]);
    applyMoonlightPadSettings(this.padSettings);
    this.padRumble.start(pads[0], this.padSettings);
    if (pads[0].name !== before) {
      appToast(t('moonlight.pad.connected', [{ key: 'name', value: moonlightPadTitle(pads[0], this.i18nRevision) }],
        '已识别手柄：{name}', this.i18nRevision), AppToastKind.SUCCESS);
    }
  }

  private changeMoonlightPadSettings(settings: MoonlightPadSettings): void {
    if (this.pads.length === 0) { return; }
    this.padSettings = settings;
    applyMoonlightPadSettings(settings);
    this.padRumble.start(this.pads[0], settings);
    if (!saveMoonlightPadSettings(getContext(this) as common.Context, this.pads[0], settings)) {
      appToast(t('moonlight.pad.save_failed', undefined, '手柄设置没能保存，只在这次串流中生效', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  /** A key from a pad, whichever of its input devices sent it. An unknown device is looked up for the next key. */
  private isMoonlightPadKey(event: KeyEvent): boolean {
    if (event.keySource === KeySource.JOYSTICK || this.padInputDeviceIds.includes(event.deviceId)) { return true; }
    if (!this.lookedUpInputDeviceIds.includes(event.deviceId)) {
      this.lookedUpInputDeviceIds.push(event.deviceId);
      moonlightPadInputDeviceIds().then((ids: Array<number>): void => { this.padInputDeviceIds = ids; });
    }
    return false;
  }

  /** The Xbox/PS button, which the system gives only as a key. Let go by itself, as the key-up can go to another window. */
  private sendMoonlightGuideButton(pressed: boolean): void {
    if (this.guideReleaseTimer >= 0) {
      if (pressed) { return; }
      clearTimeout(this.guideReleaseTimer);
      this.guideReleaseTimer = -1;
    }
    this.sendMoonlightKeyNow(KeyCode.KEYCODE_BUTTON_MODE, pressed);
    if (pressed) {
      this.guideReleaseTimer = setTimeout((): void => {
        this.guideReleaseTimer = -1;
        this.sendMoonlightKeyNow(KeyCode.KEYCODE_BUTTON_MODE, false);
      }, 3000);
    }
  }

  private handleMoonlightKey = (event: KeyEvent): boolean => {
    // Not intercepted, so it is not a duplicate, unless the interceptor holds this very key.
    if (HarmonySystemKeyCapture.getInstance().holdsKey(this.harmonyShortcutCaptureOwner, event.keyCode)) { return true; }
    if (this.moonlightModalOwnsInput()) { return false; }
    // GameControllerKit already delivers the pad. Its dpad also arrives here as arrow keys, which the host would get twice.
    if (this.physicalControllerPathReady && this.isMoonlightPadKey(event)) {
      if (event.type === KeyType.Down) {
        hilog.info(0x0014, 'MoonlightPad', 'pad key code=%{public}d source=%{public}d device=%{public}d',
          event.keyCode, event.keySource as number, event.deviceId);
      }
      if (event.type === KeyType.Down || event.type === KeyType.Up) {
        this.trackPadMenuKey(event.keyCode, event.type === KeyType.Down);
      }
      if (event.keyCode === KeyCode.KEYCODE_BUTTON_MODE && (event.type === KeyType.Down || event.type === KeyType.Up)) {
        this.sendMoonlightGuideButton(event.type === KeyType.Down);
      }
      try { event.stopPropagation(); } catch (_err) {}
      return true;
    }
    if ((event.type === KeyType.Down || event.type === KeyType.Up) &&
        !this.sessionInputOwner.allowsPhysical(event.keyCode, event.type === KeyType.Down)) { return true; }
    // Esc closes 窗口与会话栏 while it is open.
    if (this.chromePickerOpen && event.keyCode === SESSION_CHROME_PICKER_CLOSE_KEY_CODE) {
      try { event.stopPropagation(); } catch (_err) {}
      if (event.type === KeyType.Down) { this.chromePickerOpen = false; }
      return true;
    }
    // The 窗口与会话栏 shortcut (Ctrl+Alt+B unless 会话工具栏 says otherwise) opens the chooser on this screen; its key
    // never reaches the host, down or up.
    if (this.chromeCustomTitle &&
      event.keyCode === sessionPickerKeyCode(normalizeSessionPickerShortcut(this.sessionPickerShortcutSetting)) &&
      (this.chromePickerKeyHeld ||
      sessionPickerChord(normalizeSessionPickerShortcut(this.sessionPickerShortcutSetting), event.keyCode,
        this.moonlightModifierKeyPressed(event, 'Ctrl'), this.moonlightModifierKeyPressed(event, 'Alt'),
        this.moonlightModifierKeyPressed(event, 'Shift'), event.metaKey === 1)) &&
      !this.keyboardHardwareKeys.holds(this.moonlightHardwareKeyOwner(), event.keyCode)) {
      try { event.stopPropagation(); } catch (_err) {}
      if (event.type === KeyType.Up) {
        this.chromePickerKeyHeld = false;
      } else if (event.type === KeyType.Down && !this.chromePickerKeyHeld) {
        this.chromePickerKeyHeld = true;
        this.toggleSessionChromePicker();
      }
      return true;
    }
    if (this.sessionWindowId.length > 0 && event.keyCode === KeyCode.KEYCODE_F11 &&
      !this.moonlightModifierKeyPressed(event, 'Ctrl') && !this.moonlightModifierKeyPressed(event, 'Alt') &&
      !this.moonlightModifierKeyPressed(event, 'Shift') && event.metaKey !== 1 &&
      !this.keyboardHardwareKeys.holds(this.moonlightHardwareKeyOwner(), KeyCode.KEYCODE_F11)) {
      try { event.stopPropagation(); } catch (_err) {}
      if (event.type === KeyType.Up) { this.localFullscreenKey.released(); }
      else if (event.type === KeyType.Down && this.localFullscreenKey.pressed(Date.now())) {
        this.toggleIndependentWindowFullscreen();
      }
      return true;
    }
    if (this.moonlightShouldReserveSystemKey(event)) {
      return false;
    }
    this.observeMoonlightAdaptiveInput('keyboard');
    if (!this.nativeInputAvailable()) { return false; }
    if (!this.moonlightPhysicalKeyboardCaptureEnabled() && !this.keyboardFocusBarrier.stopping() &&
      !(this.keyboardOpen && this.moonlightVirtualProxyControlKey(event))) { return false; }
    if (this.shouldRequirePhysicalKeyboardLayout()) {
      try { event.stopPropagation(); } catch (_error) {}
      this.promptPhysicalKeyboardLayout();
      return true;
    }
    const pressed: boolean = event.type === KeyType.Down;
    if (!pressed && event.type !== KeyType.Up) { return false; }
    if (pressed && (event.keyCode === KeyCode.KEYCODE_TAB ||
      (this.moonlightModifierKeyPressed(event, 'Alt') && event.keyCode !== KeyCode.KEYCODE_ALT_LEFT &&
        event.keyCode !== KeyCode.KEYCODE_ALT_RIGHT)) && !this.prepareMoonlightFocusMutation() &&
      !this.keyboardFocusBarrier.stopping()) { return true; }
    event.stopPropagation();
    if (isAmbiguousSystemKeyCode(event.keyCode, event.keyText)) { return true; }
    const remoteKeyCode: number = this.mapMoonlightPhysicalKeyCode(event.keyCode,
      event.deviceId === undefined ? -1 : event.deviceId);
    const accepted: boolean = this.sendMoonlightKey(remoteKeyCode, pressed);
    if (pressed && this.physicalKeyboardLayout === RemoteKeyboardLayout.MACOS) {
      this.moonlightMacCursorWakePending = true;
    }
    hilog.debug(0x0014, 'MoonlightStreamUi',
      'physical key mapped local=' + keyCodeForLog(event.keyCode) +
      ' layout=' + this.physicalKeyboardLayout +
      ' down=' + (pressed ? '1' : '0') +
      ' accepted=' + (accepted ? '1' : '0'));
    // Ours either way: the host refuses a repeat of a held key, and the local input method must not type it.
    return true;
  }

  private moonlightPointerButton(raw: number): number {
    return mapArkUiMouseButtonToMoonlight(
      raw,
      MouseButton.Left as number,
      MouseButton.Middle as number,
      MouseButton.Right as number,
      MouseButton.Back as number,
      MouseButton.Forward as number
    );
  }

  private wakeEmbeddedMacRemoteCursorIfNeeded(pointerPress: boolean): void {
    const nowMs: number = Date.now();
    if (!shouldWakeEmbeddedMacRemoteCursor(
      this.physicalKeyboardLayout === RemoteKeyboardLayout.MACOS,
      this.moonlightMacCursorWakePending, pointerPress, nowMs,
      this.moonlightMacCursorLastWakeAttemptAtMs,
      MOONLIGHT_MAC_CURSOR_WAKE_MIN_INTERVAL_MS
    )) { return; }
    this.moonlightMacCursorLastWakeAttemptAtMs = nowMs;
    // common-c uses the same reversible wiggle at connection startup to wake
    // the host display/cursor. The following absolute event restores the exact
    // client coordinate, so the remote pointer never accumulates an offset.
    const forward: boolean = this.sendMoonlightPointer({
      launchKey: this.launchKey, action: 'relative', x: 1, y: 1
    });
    const reverse: boolean = this.sendMoonlightPointer({
      launchKey: this.launchKey, action: 'relative', x: -1, y: -1
    });
    if (forward && reverse) { this.moonlightMacCursorWakePending = false; }
    hilog.info(0x0014, 'MoonlightStreamUi',
      'mac remote cursor wake forward=' + (forward ? '1' : '0') +
      ' reverse=' + (reverse ? '1' : '0') +
      ' source=' + (pointerPress ? 'press' : 'post-keyboard-motion'));
  }

  private clearMoonlightPhysicalPointerFollow(resetArmed: boolean): void {
    if (this.moonlightPhysicalPointerFollowTimer >= 0) {
      clearTimeout(this.moonlightPhysicalPointerFollowTimer);
      this.moonlightPhysicalPointerFollowTimer = -1;
    }
    if (resetArmed) { this.moonlightPhysicalPointerFollowArmed = false; }
  }

  private stepMoonlightPhysicalPointerFollow(localX: number, localY: number): boolean {
    if (!this.nativeInputAvailable() || this.moonlightPhysicalMouseButtonDown ||
      !this.moonlightCanvasTransformInitialized) {
      return false;
    }
    const viewport: CanvasViewport = this.moonlightCanvasViewportSnapshot ??
      this.moonlightCanvasViewport();
    const result: CanvasPhysicalPointerFollowResult = followCanvasForPhysicalPointer({
      enabled: this.moonlightPinchZoomEnabled,
      transform: this.moonlightCanvasTransform,
      viewport,
      surfaceWidthVp: this.surfaceWidthVp,
      surfaceHeightVp: this.surfaceHeightVp,
      localX,
      localY,
      pxPerVpX: viewport.surfaceWidth / Math.max(1, this.surfaceWidthVp),
      pxPerVpY: viewport.surfaceHeight / Math.max(1, this.surfaceHeightVp),
      armed: this.moonlightPhysicalPointerFollowArmed
    });
    this.moonlightPhysicalPointerFollowArmed = result.armed;
    if (!result.moved) { return result.active; }
    this.moonlightCanvasTransform = result.transform;
    this.refreshMoonlightCanvasTransformModified(viewport);
    this.submitMoonlightCanvasTransform();
    return result.active;
  }

  private scheduleMoonlightPhysicalPointerFollow(): void {
    if (this.moonlightPhysicalPointerFollowTimer >= 0) { return; }
    this.moonlightPhysicalPointerFollowTimer = setTimeout((): void => {
      this.moonlightPhysicalPointerFollowTimer = -1;
      const active: boolean = this.stepMoonlightPhysicalPointerFollow(
        this.moonlightPhysicalPointerFollowX, this.moonlightPhysicalPointerFollowY);
      if (!active) { return; }
      this.sendAbsolutePointer(
        this.moonlightPhysicalPointerFollowX, this.moonlightPhysicalPointerFollowY);
      this.scheduleMoonlightPhysicalPointerFollow();
    }, 30);
  }

  private updateMoonlightPhysicalPointerFollow(localX: number, localY: number): void {
    this.moonlightPhysicalPointerFollowX = localX;
    this.moonlightPhysicalPointerFollowY = localY;
    const active: boolean = this.stepMoonlightPhysicalPointerFollow(localX, localY);
    if (active) {
      this.scheduleMoonlightPhysicalPointerFollow();
    } else {
      this.clearMoonlightPhysicalPointerFollow(false);
    }
  }

  private handleMoonlightMouse = (event: MouseEvent): void => {
    // Seen before anything turns the event away: the fullscreen session bar is the way out.
    this.sessionChrome.notePointer(event.y as number);
    this.chromeCorner.notePointer(event.x as number, event.y as number, this.surfaceWidthVp);
    if (this.moonlightModalBlocksPointer()) { return ; }
    // Over the session rail or the AI orb the mouse is local; a release still goes out, so no button sticks.
    if (event.action !== MouseAction.Release && SessionTouchShield.covers(event.windowX, event.windowY)) { return; }
    // Match the proven RDP/VNC path: an event delivered through ArkUI's
    // onMouse boundary is forwardable even when a vendor HID reports an
    // unknown sourceTool. The old allow-list silently discarded both Pad mice
    // observed on the real device before coordinates reached native input.
    this.cancelMoonlightSurfaceLeave();
    this.moonlightRemoteSurfaceHovered = true;
    this.moonlightToolbarLocalPointerHovered = false;
    this.observeMoonlightAdaptiveInput(
      event.sourceTool === SourceTool.TOUCHPAD ? 'touchpad' : 'mouse');
    this.syncMoonlightSystemPointer('physical-mouse-event');
    event.stopPropagation();
    this.physicalMouseObservedEvents = Math.min(Number.MAX_SAFE_INTEGER,
      this.physicalMouseObservedEvents + 1);
    const eventIndex: number = this.physicalMouseObservedEvents;
    const inputAvailable: boolean = this.nativeInputAvailable();
    if (!inputAvailable) {
      if (eventIndex <= 12 || eventIndex % 120 === 0) {
        hilog.warn(0x0014, 'MoonlightStreamUi',
          'physical mouse blocked event=' + eventIndex.toString() +
          ' action=' + (event.action as number).toString() +
          ' sourceTool=' + event.sourceTool.toString() +
          ' inputReady=' + (this.inputReady ? '1' : '0') +
          ' lease=' + (this.routeLeaseValid() ? '1' : '0') +
          ' suspended=' + (this.inputSuspended ? '1' : '0'));
      }
      return;
    }
    let accepted: boolean = false;
    if (event.action === MouseAction.Move || event.action === MouseAction.Hover) {
      this.updateMoonlightPhysicalPointerFollow(event.x as number, event.y as number);
      this.wakeEmbeddedMacRemoteCursorIfNeeded(false);
      accepted = this.sendAbsolutePointer(event.x as number, event.y as number);
      if (eventIndex <= 12 || eventIndex % 120 === 0) {
        hilog.info(0x0014, 'MoonlightStreamUi',
          'physical mouse event=' + eventIndex.toString() +
          ' action=' + (event.action as number).toString() +
          ' sourceTool=' + event.sourceTool.toString() +
          ' local=' + (event.x as number).toString() + ',' +
            (event.y as number).toString() +
          ' accepted=' + (accepted ? '1' : '0'));
      }
      return;
    }
    if (event.action === MouseAction.Press || event.action === MouseAction.Release) {
      const button: number = this.moonlightPointerButton(event.button as number);
      if (event.action === MouseAction.Release && button <= 0) {
        if (this.moonlightPhysicalMouseButtonsDown.length === 0) { return; }
        const held: Array<number> = this.moonlightPhysicalMouseButtonsDown.slice();
        this.moonlightPhysicalMouseButtonsDown = [];
        this.moonlightPhysicalMouseButtonDown = false;
        this.clearMoonlightPhysicalPointerFollow(false);
        for (let i = held.length - 1; i >= 0; i--) {
          this.sendAbsolutePointerButton(event.x as number, event.y as number, held[i], false);
        }
        this.physicalKeyboardProxyFocused = false;
        this.scheduleMoonlightPhysicalKeyboardFocus('physical-mouse-ambiguous-release');
        return;
      }
      if (button <= 0) { return; }
      if (event.action === MouseAction.Press && this.moonlightPhysicalMouseButtonsDown.length === 0 &&
        !this.prepareMoonlightFocusMutation(true)) { return; }
      if (event.action === MouseAction.Press) {
        if (this.moonlightPhysicalMouseButtonsDown.indexOf(button) < 0) {
          this.moonlightPhysicalMouseButtonsDown.push(button);
        }
      } else {
        this.moonlightPhysicalMouseButtonsDown = this.moonlightPhysicalMouseButtonsDown
          .filter((heldBtn: number): boolean => heldBtn !== button);
      }
      this.moonlightPhysicalMouseButtonDown = this.moonlightPhysicalMouseButtonsDown.length > 0;
      this.clearMoonlightPhysicalPointerFollow(false);
      if (event.action === MouseAction.Press) {
        this.wakeEmbeddedMacRemoteCursorIfNeeded(true);
      }
      accepted = this.sendAbsolutePointerButton(event.x as number, event.y as number,
        button, event.action === MouseAction.Press);
      hilog.info(0x0014, 'MoonlightStreamUi',
        'physical mouse button event=' + eventIndex.toString() +
        ' action=' + (event.action as number).toString() +
        ' raw=' + (event.button as number).toString() +
        ' mapped=' + button.toString() +
        ' sourceTool=' + event.sourceTool.toString() +
        ' accepted=' + (accepted ? '1' : '0'));
      if (event.action === MouseAction.Release && !this.moonlightPhysicalMouseButtonDown) {
        this.releaseOnceModifiers();
        this.physicalKeyboardProxyFocused = false;
        this.scheduleMoonlightPhysicalKeyboardFocus('physical-mouse-release');
        if (button === 1 && accepted) {
          this.scheduleMoonlightKeyboardAutoOpen('mouse-left-click', event.x as number, event.y as number);
        }
      }
    }
  }

  private handleMoonlightAxis = (event?: AxisEvent): void => {
    if (this.moonlightModalBlocksPointer()) { return ; }
    if (!event || !this.nativeInputAvailable()) { return; }
    if (SessionTouchShield.covers(event.windowX, event.windowY)) { return; }
    if (event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD) {
      this.moonlightRemoteSurfaceHovered = true;
      this.moonlightToolbarLocalPointerHovered = false;
      this.observeMoonlightAdaptiveInput(
        event.sourceTool === SourceTool.TOUCHPAD ? 'touchpad' : 'mouse');
      this.syncMoonlightSystemPointer('physical-axis-event');
    }
    const vertical: number = event.getVerticalAxisValue();
    const horizontal: number = event.getHorizontalAxisValue();
    const touchpad: boolean = event.sourceTool === SourceTool.TOUCHPAD;
    // A mouse wheel's END/CANCEL closes the gesture; it is not another notch.
    if (!touchpad && !axisEventCarriesWheelDetent(event.action)) { return; }
    if (touchpad) {
      // The same path as a swipe on the glass, with its glide after the fingers lift (an axis value has the other sign).
      if (event.action === AxisAction.BEGIN) {
        this.trackpadScrolledThisGesture = false;
        this.trackpadScrollVelocity = resetScrollVelocityTracker();
      }
      if (vertical !== 0 || horizontal !== 0) {
        this.cancelTrackpadScrollMomentum();
        this.sendTrackpadTouchScroll(-horizontal, -vertical);
      }
      if (event.action === AxisAction.END) { this.startTrackpadScrollMomentum(); }
      return;
    }
    // A mouse sends each axis it moved: a tilt wheel (or a diagonal notch) keeps its horizontal part.
    this.cancelTrackpadScrollMomentum();
    this.sendMoonlightAxisScroll(vertical, false);
    this.sendMoonlightAxisScroll(horizontal, true);
  }

  private sendMoonlightAxisScroll(raw: number, horizontal: boolean): void {
    if (!Number.isFinite(raw) || raw === 0) { return; }
    const speed: number = normalizeRemoteWheelSpeed(this.moonlightWheelSpeed);
    // A mouse notch is one high-resolution detent (vendors report 1, 15 or 120 per notch).
    const amount: number = this.moonlightScrollUnits(
      applyRemoteWheelDirection(mouseWheelUnits(raw, speed), this.moonlightReverseWheel), horizontal, false);
    if (amount === 0) { return; }
    const request: MoonlightPointerInputRequest = {
      launchKey: this.launchKey, action: 'scroll', horizontal: horizontal, scrollAmount: amount
    };
    this.sendMoonlightPointer(request);
  }

  private bindSessionSnapshot(scope: AccountScopeToken): void {
    if (this.snapshotUnsubscribe !== null) {
      this.snapshotUnsubscribe();
      this.snapshotUnsubscribe = null;
    }
    if (this.hostId === '' || this.appId === '') {
      this.applySessionSnapshot(null);
      return;
    }
    this.snapshotUnsubscribe = this.sessionCoordinator.subscribeForRoute(
      scope.ownerScopeId, scope.generation, this.hostId, this.appId,
      (snapshot: MoonlightSessionStateSnapshot | null): void => {
        this.applySessionSnapshot(snapshot);
      });
  }

  private applySessionSnapshot(snapshot: MoonlightSessionStateSnapshot | null): void {
    if (!this.pageActive) { return; }
    if (snapshot === null) {
      // subscribeForRoute emits one synchronous null snapshot while the
      // reserved route is still being materialized. This is an initialization
      // barrier, not a terminal receipt. Keep the authentication/connection
      // gate visible and wait for the typed coordinator snapshot.
      if (this.routeTerminated) { return; }
      this.phase = 'negotiating';
      this.errorCode = 'none';
      this.degradationReasons = [];
      this.elapsedMs = 0;
      this.firstFrameSeen = false;
      this.inputReady = false;
      this.controllerReady = false;
      this.physicalControllerPathReady = false;
      this.audioReady = false;
      this.inputSuspended = false;
      this.sessionGeneration = 0;
      this.appliedTouchModeSessionGeneration = 0;
      this.sessionStartedAtMs = 0;
      this.clearElapsedTimer();
      this.setConnectStageVisible(true);
      this.clearMoonlightPhysicalKeyboardFocusSchedule();
      this.physicalKeyboardProxyFocused = false;
      this.publishTrackpadCursor();
      return;
    }
    if (snapshot.generation !== this.sessionGeneration) {
      this.sessionGeneration = snapshot.generation;
      this.sessionStartedAtMs = Date.now();
      this.elapsedMs = 0;
    }
    const terminal: boolean = snapshot.phase === 'failed' ||
      snapshot.phase === 'disconnected';
    // Dismiss first, then publish the terminal state. ArkUI state updates are
    // observable between assignments on some devices, which was enough to
    // render the former failure controls for a single frame on exit.
    if (terminal) { this.setConnectStageVisible(false); }
    this.phase = snapshot.phase;
    this.errorCode = snapshot.errorCode;
    this.degradationReasons = snapshot.degradationReasons.slice();
    this.firstFrameSeen = snapshot.firstFrameSeen;
    if (terminal) {
      this.cancelMoonlightFrameReveal();
    } else if (snapshot.firstFrameSeen) {
      this.frameRevealWanted = false;
      this.startMoonlightFrameReveal();
    } else {
      this.tryHoldMoonlightFrameReveal();
    }
    this.audioReady = snapshot.audioReady;
    if (snapshot.inputReady) {
      this.refreshNativeInputReadiness();
      if (this.inputReady && this.inputSuspended) {
        this.setNativeInputSuspended(true,
          snapshot.phase === 'reconnecting' ? 'reconnect_started' :
            (this.appInBackground ? 'backgrounded' : 'overlay_opened'));
      }
      if (this.inputReady && this.sessionGeneration > 0 &&
          this.appliedTouchModeSessionGeneration !== this.sessionGeneration &&
          this.setNativeTouchMode(this.resolvedMoonlightControlMode())) {
        this.appliedTouchModeSessionGeneration = this.sessionGeneration;
      }
    }
    else {
      this.inputReady = false;
      this.controllerReady = false;
      this.physicalControllerPathReady = false;
      this.clearMoonlightPhysicalKeyboardFocusSchedule();
      this.physicalKeyboardProxyFocused = false;
    }
    this.syncHarmonyShortcutCapture('session-snapshot');
    if (terminal) {
      hilog.warn(0x0014, 'MoonlightStreamUi',
        'terminal snapshot phase=' + snapshot.phase +
        ' code=' + (snapshot.errorCode || 'none') +
        ' generation=' + snapshot.generation.toString() +
        ' elapsedMs=' + this.elapsedMs.toString());
    }
    // The waiting/authentication Sheet exists only while a connection is in
    // progress. A terminal snapshot returns directly to the catalog; mounting
    // the same Sheet in its failure state caused the visible failure flash on
    // user exit, system Back and PIP restoration.
    if (!terminal) { this.setConnectStageVisible(!snapshot.firstFrameSeen); }
    if (!terminal && snapshot.phase === 'streaming' && this.firstFrameSeen &&
        this.inputReady && !this.showSessionSheet &&
        this.shouldRequirePhysicalKeyboardLayout()) {
      // Match the RDP/RustDesk/VNC session contract: the saved choice supplies
      // a default only; the remote OS mapping is confirmed once per session.
      this.promptPhysicalKeyboardLayout();
    }
    if (terminal && !this.routeTerminated) {
      this.scheduleTerminalRouteExit(snapshot.errorCode, snapshot.firstFrameSeen);
    }
    if (terminal) {
      this.restoreMoonlightSystemPointer('terminal-snapshot');
    } else {
      this.syncMoonlightSystemPointer('session-snapshot');
    }
    this.scheduleMoonlightContextualGuide();
    if (this.sessionStartedAtMs > 0) {
      this.elapsedMs = Math.max(0, Date.now() - this.sessionStartedAtMs);
    }
    if (this.showConnectStage && snapshot.phase !== 'failed' && snapshot.phase !== 'disconnected') {
      this.scheduleElapsedTick();
    } else {
      this.clearElapsedTimer();
    }
    if (this.appInBackground && snapshot.phase === 'streaming') {
      if (!this.effectiveSettings.background.allowAudioInBackground &&
          this.audioReady && !this.audioPausedForBackground) {
        const paused = this.sessionCoordinator.setAudioPausedForRoute(
          this.hostId, this.appId, true);
        this.audioPausedForBackground = paused.accepted;
      }
      void this.startMoonlightBackgroundTask(this.renderPreservedInPip);
      void this.startMoonlightLiveView(this.renderPreservedInPip);
    } else if (snapshot.phase === 'streaming' && this.snapshotTaskSessionId !== this.nativeSessionId &&
        (!this.backgroundTaskStarted || this.retiredBackgroundSessionId > 0)) {
      void this.startMoonlightBackgroundTask(false, true);
    } else if (snapshot.phase === 'failed' || snapshot.phase === 'disconnected') {
      void this.stopMoonlightBackgroundTask();
    }
    if (snapshot.phase === 'reconnecting') {
      this.beginReconnectFromSnapshot();
    } else if (snapshot.phase === 'streaming' && this.reconnectWindow !== null) {
      this.finishReconnect();
    } else if ((snapshot.phase === 'failed' || snapshot.phase === 'disconnected') &&
        this.reconnectWindow !== null) {
      this.reconnectGeneration += 1;
      this.reconnectWindow = null;
      this.reconnectInFlight = false;
      this.reconnectRuntimeLaunched = false;
      this.clearReconnectTimer();
      this.disposeLaunchOwner();
    }
    if (snapshot.phase === 'failed' || snapshot.phase === 'disconnected') {
      this.releaseRendererAfterPresentationTeardown('terminal-session-snapshot');
    }
    if (!this.appInBackground && snapshot.phase === 'streaming' && snapshot.firstFrameSeen &&
        !this.surfaceSuspended && !this.surfaceRecovering) {
      void this.prepareMoonlightPipForForeground();
    }
    // Keep the inexpensive local snapshot sampler alive for the full session.
    // Opening the HUD must reveal a current sample immediately instead of
    // racing the first visibility-triggered timer.
    if (this.diagnosticsSessionActive()) {
      this.startDiagnosticsPolling();
    } else if (snapshot.phase === 'failed' || snapshot.phase === 'disconnected') {
      this.stopDiagnosticsPolling();
    }
    this.publishTrackpadCursor();
  }

  private scheduleElapsedTick(): void {
    if (!this.pageActive || this.elapsedTimer >= 0 || this.sessionStartedAtMs <= 0 ||
      this.firstFrameSeen || this.phase === 'failed' || this.phase === 'disconnected') {
      return;
    }
    this.elapsedTimer = setTimeout((): void => {
      this.elapsedTimer = -1;
      if (!this.pageActive || this.sessionStartedAtMs <= 0) { return; }
      this.elapsedMs = Math.max(0, Date.now() - this.sessionStartedAtMs);
      this.scheduleElapsedTick();
    }, 250);
  }

  private clearElapsedTimer(): void {
    if (this.elapsedTimer >= 0) {
      clearTimeout(this.elapsedTimer);
      this.elapsedTimer = -1;
    }
  }

  private clearTerminalRouteExitTimer(): void {
    if (this.terminalRouteExitTimer >= 0) {
      clearTimeout(this.terminalRouteExitTimer);
      this.terminalRouteExitTimer = -1;
    }
  }

  private scheduleTerminalRouteExit(errorCode: MoonlightSessionErrorCode,
    hadFirstFrame: boolean): void {
    if (this.terminalRouteExitTimer >= 0 || this.routeTerminated || !this.pageActive) { return; }
    appToast(hadFirstFrame ? t('moonlight.moonlightstreampage.716ead', undefined, 'Moonlight 连接已结束，正在返回应用目录', this.i18nRevision) :
        t('moonlight.moonlightstreampage.f1602d', undefined, 'Moonlight 连接失败，已返回应用目录（', this.i18nRevision) + errorCode + t('moonlight.moonlightstreampage.dcd631', undefined, '）', this.i18nRevision), hadFirstFrame ? AppToastKind.INFO : AppToastKind.ERROR);
    this.terminalRouteExitTimer = setTimeout((): void => {
      this.terminalRouteExitTimer = -1;
      if (!this.pageActive || this.routeTerminated) { return; }
      this.disconnectMoonlightImmediately(hadFirstFrame ?
        'remote-session-terminal' : 'initial-connection-terminal');
    }, 0);
  }

  private resetDiagnosticsSampling(): void {
    this.diagnosticsPreviousSampleMs = 0;
    this.diagnosticsPreviousPresentedFrames = 0;
    this.diagnosticsPreviousVideoBytes = 0;
    this.diagnosticsLastPresentedProgressSampleMs = 0;
    this.diagnosticsLastIngressProgressSampleMs = 0;
    this.diagnosticsSmoothedFps = -1;
    this.diagnosticsSmoothedBitrateKbps = -1;
  }

  private smoothDiagnosticsRate(previous: number, current: number,
    decimalPlaces: number): number {
    if (!Number.isFinite(current) || current < 0) { return -1; }
    const blended: number = previous < 0 ? current :
      previous * (1 - MOONLIGHT_DIAGNOSTICS_NEW_SAMPLE_WEIGHT) +
        current * MOONLIGHT_DIAGNOSTICS_NEW_SAMPLE_WEIGHT;
    const scale: number = Math.pow(10, decimalPlaces);
    return Math.round(blended * scale) / scale;
  }

  private diagnosticsSessionActive(): boolean {
    return this.pageActive && !this.routeTerminated && this.routeLeaseValid() &&
      this.phase !== 'failed' && this.phase !== 'disconnected' &&
      this.phase !== 'stopping';
  }

  private startDiagnosticsPolling(): void {
    if (!this.diagnosticsSessionActive() || this.diagnosticsTimer >= 0) { return; }
    this.refreshDiagnosticsSnapshot();
  }

  private stopDiagnosticsPolling(): void {
    this.clearPadMenuHold();
    if (this.diagnosticsTimer >= 0) {
      clearTimeout(this.diagnosticsTimer);
      this.diagnosticsTimer = -1;
    }
    this.resetDiagnosticsSampling();
  }

  private scheduleDiagnosticsPoll(): void {
    if (!this.diagnosticsSessionActive() || this.diagnosticsTimer >= 0) { return; }
    this.diagnosticsTimer = setTimeout((): void => {
      this.diagnosticsTimer = -1;
      this.refreshDiagnosticsSnapshot();
    }, this.diagnosticsVisible ? MOONLIGHT_DIAGNOSTICS_POLL_MS : MOONLIGHT_DIAGNOSTICS_IDLE_POLL_MS);
  }

  private publishDiagnosticsSnapshot(
    snapshot: MoonlightDiagnosticsSnapshot): void {
    this.diagnosticsLatestSnapshot = snapshot;
    if (!this.diagnosticsVisible) { return; }
    this.diagnosticsSnapshot = snapshot;
    this.diagnosticsSampleEpoch = Math.min(Number.MAX_SAFE_INTEGER,
      this.diagnosticsSampleEpoch + 1);
  }

  /** Holding the pad's Start and Select opens 控制中心, so a full-screen session can be left without a keyboard. */
  private syncControllerMenuCombo(heldMs: number): void {
    if (heldMs < MOONLIGHT_CONTROLLER_MENU_HOLD_MS) {
      if (heldMs === 0) {
        this.controllerMenuComboUsed = false;
        if (this.padMenuHoldTimer >= 0) { this.clearPadMenuHold(); }
      }
      return;
    }
    if (!this.controllerMenuComboUsed) { this.openControllerMenu(); }
  }

  private openControllerMenu(): void {
    this.controllerMenuComboUsed = true;
    this.clearPadMenuHold();
    if (!this.moonlightModalOwnsInput()) { this.openSheet('control'); }
  }

  private clearPadMenuHold(): void {
    this.padMenuKeysHeld = [];
    if (this.padMenuHoldTimer >= 0) {
      clearTimeout(this.padMenuHoldTimer);
      this.padMenuHoldTimer = -1;
    }
  }

  /** The snapshot above is polled seconds apart, so the hold is timed from the keys; the poll covers a lost focus. */
  private trackPadMenuKey(keyCode: number, pressed: boolean): void {
    if (keyCode !== KeyCode.KEYCODE_BUTTON_SELECT && keyCode !== KeyCode.KEYCODE_BUTTON_START) { return; }
    if (!pressed) { this.clearPadMenuHoldOf(keyCode); return; }
    if (!this.padMenuKeysHeld.includes(keyCode)) { this.padMenuKeysHeld.push(keyCode); }
    if (this.padMenuKeysHeld.length < 2 || this.padMenuHoldTimer >= 0) { return; }
    this.padMenuHoldTimer = setTimeout((): void => {
      this.padMenuHoldTimer = -1;
      if (this.diagnosticsSessionActive()) { this.openControllerMenu(); }
    }, MOONLIGHT_CONTROLLER_MENU_HOLD_MS);
  }

  private clearPadMenuHoldOf(keyCode: number): void {
    const held: Array<number> = this.padMenuKeysHeld.filter((code: number): boolean => code !== keyCode);
    this.clearPadMenuHold();
    this.padMenuKeysHeld = held;
  }

  private refreshDiagnosticsSnapshot(): void {
    if (!this.diagnosticsSessionActive()) { return; }
    try {
      const source = rdpnapi.moonlightGetStreamSnapshot({
        requestId: this.launchKey.requestId,
        generation: this.launchKey.generation,
        ownerToken: this.launchKey.ownerToken
      });
      this.syncControllerMenuCombo(source.controllerMenuHeldMs ?? 0);
      if (this.showSessionSheet && (this.sheetMode === 'control' || this.sheetMode === 'resolution')) { this.refreshStreamSeconds(); }
      const sampledAtMs: number = source.sampledAtMonotonicMs ?? 0;
      const presentedFrames: number = source.rendererPresentedFrames ?? 0;
      const videoBytes: number = source.acceptedVideoBytes ?? 0;
      let fps: number = -1;
      let bitrateKbps: number = -1;
      const elapsedMs: number = sampledAtMs - this.diagnosticsPreviousSampleMs;
      const hadPreviousSample: boolean = this.diagnosticsPreviousSampleMs > 0;
      const presentationAdvanced: boolean = hadPreviousSample &&
        presentedFrames > this.diagnosticsPreviousPresentedFrames;
      const ingressAdvanced: boolean = hadPreviousSample &&
        videoBytes > this.diagnosticsPreviousVideoBytes;
      if (this.diagnosticsLastPresentedProgressSampleMs <= 0 || presentationAdvanced) {
        this.diagnosticsLastPresentedProgressSampleMs = sampledAtMs;
      }
      if (this.diagnosticsLastIngressProgressSampleMs <= 0 || ingressAdvanced) {
        this.diagnosticsLastIngressProgressSampleMs = sampledAtMs;
      }
      if (hadPreviousSample && elapsedMs > 0 &&
          presentedFrames >= this.diagnosticsPreviousPresentedFrames &&
          videoBytes >= this.diagnosticsPreviousVideoBytes) {
        const sampledFps: number = (presentedFrames - this.diagnosticsPreviousPresentedFrames) *
          1000 / elapsedMs;
        const sampledBitrateKbps: number = (videoBytes - this.diagnosticsPreviousVideoBytes) *
          8 / elapsedMs;
        this.diagnosticsSmoothedFps = this.smoothDiagnosticsRate(
          this.diagnosticsSmoothedFps, sampledFps, 1);
        this.diagnosticsSmoothedBitrateKbps = this.smoothDiagnosticsRate(
          this.diagnosticsSmoothedBitrateKbps, sampledBitrateKbps, 0);
        fps = this.diagnosticsSmoothedFps;
        bitrateKbps = this.diagnosticsSmoothedBitrateKbps;
      }
      const ingressRecentlyActive: boolean = hadPreviousSample &&
        this.diagnosticsLastIngressProgressSampleMs > 0 &&
        sampledAtMs - this.diagnosticsLastIngressProgressSampleMs <= 1500;
      const presentationStalled: boolean = ingressRecentlyActive &&
        presentedFrames === this.diagnosticsPreviousPresentedFrames &&
        sampledAtMs - this.diagnosticsLastPresentedProgressSampleMs >=
          MOONLIGHT_PRESENTATION_STALL_MS;
      const acceptedVideoFrames: number = source.acceptedVideoFrames ?? 0;
      const droppedVideoFrames: number = source.droppedVideoFrames ?? 0;
      const videoFrameTotal: number = acceptedVideoFrames + droppedVideoFrames;
      const packetLossPercent: number = videoFrameTotal > 0 ?
        Math.round(droppedVideoFrames * 10000 / videoFrameTotal) / 100 : -1;
      const presentationAgeMs: number = this.diagnosticsLastPresentedProgressSampleMs > 0 ?
        Math.max(0, sampledAtMs - this.diagnosticsLastPresentedProgressSampleMs) : -1;
      const ingressAgeMs: number = this.diagnosticsLastIngressProgressSampleMs > 0 ?
        Math.max(0, sampledAtMs - this.diagnosticsLastIngressProgressSampleMs) : -1;
      const nextSnapshot: MoonlightDiagnosticsSnapshot = {
        available: source.matched && !source.terminal,
        transportReady: source.transportReady,
        videoReady: source.videoReady,
        audioReady: source.audioReady,
        inputReady: source.inputReady,
        fps: fps,
        latencyMs: source.decoderCodecLatencyMs ?? -1,
        bitrateKbps: bitrateKbps,
        configuredBitrateKbps: source.configuredBitrateKbps ?? this.configuredBitrateKbps,
        packetLossPercent: packetLossPercent,
        codec: source.matched ? this.diagnosticsCodecLabel(source.codec) : '',
        width: source.streamWidth ?? this.streamWidth,
        height: source.streamHeight ?? this.streamHeight,
        targetFps: source.targetFps ?? -1,
        acceptedVideoFrames: acceptedVideoFrames,
        droppedVideoFrames: droppedVideoFrames,
        decoderQueueDepth: source.decoderQueueDepth ?? -1,
        decodeP50Us: -1,
        decodeP95Us: -1,
        renderP50Us: -1,
        renderP95Us: -1,
        codecLatencyMs: source.decoderCodecLatencyMs ?? -1,
        codecLatencyMaxMs: source.decoderCodecLatencyMaxMs ?? -1,
        surfaceUpdateFailures: source.decoderSurfaceUpdateFailures ?? 0,
        surfaceCoalescedNotifications:
          source.decoderSurfaceCoalescedNotifications ?? 0,
        acceptedAudioPackets: source.acceptedAudioPackets ?? 0,
        rejectedAudioPackets: source.rejectedAudioPackets ?? 0,
        audioBytes: source.acceptedAudioBytes ?? 0,
        audioUnderruns: -1,
        inputAccepted: source.acceptedInputEvents ?? this.trackpadLocalAcceptedEvents,
        inputDrops: source.rejectedInputEvents ?? this.trackpadLocalRejectedEvents,
        presentedFrames: presentedFrames,
        videoBytes: videoBytes,
        ingressAgeMs: ingressAgeMs,
        presentationAgeMs: presentationAgeMs,
        stalled: presentationStalled
      };
      this.publishDiagnosticsSnapshot(nextSnapshot);
      this.diagnosticsPreviousSampleMs = sampledAtMs;
      this.diagnosticsPreviousPresentedFrames = presentedFrames;
      this.diagnosticsPreviousVideoBytes = videoBytes;
    } catch (_) {
      this.publishDiagnosticsSnapshot(EMPTY_MOONLIGHT_DIAGNOSTICS);
      this.resetDiagnosticsSampling();
    }
    this.scheduleDiagnosticsPoll();
  }

  private diagnosticsCodecLabel(codec: string | undefined): string {
    if (codec === 'hevc') { return 'H.265 / HEVC · 8-bit 4:2:0'; }
    if (codec === 'av1') { return 'AV1 · 8-bit 4:2:0'; }
    if (codec === 'h264') { return 'H.264 · 8-bit 4:2:0'; }
    return t('moonlight.moonlighthostaddflow.d9c32a', undefined, '未知', this.i18nRevision);
  }

  private toggleDiagnosticsHud(): void {
    this.showDiagnosticsHud(!this.diagnosticsVisible);
    this.setMoonlightHostSetting(MOONLIGHT_HS_DIAGNOSTICS, this.diagnosticsVisible);
  }

  private showDiagnosticsHud(opening: boolean): void {
    if (opening === this.diagnosticsVisible) { return; }
    this.diagnosticsVisible = opening;
    this.diagnosticsExpanded = opening;
    if (opening) {
      this.publishDiagnosticsSnapshot(this.diagnosticsLatestSnapshot);
      this.startDiagnosticsPolling();
    }
  }

  private copySanitizedDiagnostics(): void {
    const snapshot: MoonlightDiagnosticsSnapshot = this.diagnosticsSnapshot;
    const text: string = 'Moonlight diagnostics\n' +
      'available=' + snapshot.available.toString() + '\n' +
      'codec=' + (snapshot.codec || 'unavailable') + '\n' +
      'size=' + snapshot.width.toString() + 'x' + snapshot.height.toString() + '\n' +
      'fps=' + snapshot.fps.toString() + '\n' +
      'bitrateKbps=' + snapshot.bitrateKbps.toString() + '\n' +
      'targetBitrateKbps=' + snapshot.configuredBitrateKbps.toString() + '\n' +
      'acceptedVideoFrames=' + snapshot.acceptedVideoFrames.toString() + '\n' +
      'droppedVideoFrames=' + snapshot.droppedVideoFrames.toString() + '\n' +
      'decoderQueueDepth=' + snapshot.decoderQueueDepth.toString() + '\n' +
      'codecLatencyMs=' + snapshot.codecLatencyMs.toString() + '\n' +
      'codecLatencyMaxMs=' + snapshot.codecLatencyMaxMs.toString() + '\n' +
      'surfaceUpdateFailures=' + snapshot.surfaceUpdateFailures.toString() + '\n' +
      'surfaceCoalesced=' + snapshot.surfaceCoalescedNotifications.toString() + '\n' +
      'inputAccepted=' + snapshot.inputAccepted.toString() + '\n' +
      'inputDrops=' + snapshot.inputDrops.toString() + '\n' +
      'presentedFrames=' + snapshot.presentedFrames.toString() + '\n' +
      'videoBytes=' + snapshot.videoBytes.toString() + '\n' +
      'presentationAgeMs=' + snapshot.presentationAgeMs.toString() + '\n' +
      'ingressAgeMs=' + snapshot.ingressAgeMs.toString() + '\n' +
      'stalled=' + snapshot.stalled.toString();
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setDataSync(data);
      appToast(t('moonlight.moonlightstreampage.0d5ff9', undefined, '已复制脱敏诊断', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (_) {
      appToast(t('moonlight.moonlightstreampage.ecf2b7', undefined, '复制诊断失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private cancelConnection(): void {
    if (this.terminationBusy) { return; }
    const plan: MoonlightConnectSheetExitPlan = moonlightConnectSheetExitPlan(
      'explicit', this.remoteSessionQuickExitDisabled,
      this.moonlightSessionActive(), this.showSessionSheet);
    if (plan.disconnect) {
      this.disconnectMoonlightImmediately(
        'connection-cancelled', plan.waitForDisappear);
    }
  }

  onPageHide(): void {
    this.sessionViewVisibilityGeneration++;
  }

  onBackPress(): boolean {
    if (this.keyboardTypeCardVisible) {
      this.finishKeyboardTypeCard(null);
      return true;
    }
    if (this.terminationBusy) { return true; }
    if (shouldConsumeRemoteSessionBack(
      this.remoteSessionQuickExitDisabled, this.moonlightSessionActive())) {
      appToast(t('moonlight.moonlightstreampage.baefc8', undefined, '远程连接中，请使用断开按钮退出', this.i18nRevision), AppToastKind.INFO);
      return true;
    }
    this.disconnectMoonlightImmediately('system-back');
    return true;
  }

  private closeSessionSurface(): void {
    if (this.sessionWindowId.length > 0) {
      try {
        const context: common.UIAbilityContext =
          this.getUIContext().getHostContext() as common.UIAbilityContext;
        RemoteSessionWindowCoordinator.getInstance().release(this.sessionWindowId);
        void context.terminateSelf();
      } catch (_err) {
        try { this.getUIContext().getRouter().back(); } catch (_routerErr) { /* The page stays. */ }
      }
      return;
    }
    try { this.getUIContext().getRouter().back(); } catch (_routerErr) { /* The page stays. */ }
  }

  /**
   * ArkUI routes Back to the native Sheet while it is dismissing. Calling
   * router.back() in that same callback therefore consumes the navigation and
   * leaves a terminal stream page visible. A page without a Sheet still exits
   * in the current event frame; a Sheet-hosted exit continues from its exact
   * onDisappear receipt.
   */
  private requestSessionSurfaceClose(waitForSheetDisappear: boolean): void {
    if (waitForSheetDisappear && this.sessionWindowId.length === 0) {
      this.routeExitAfterSheetDisappear = true;
      return;
    }
    this.routeExitAfterSheetDisappear = false;
    this.closeSessionSurface();
  }

  private retryPreservedMoonlightConnection(): void {
    if (this.routeTerminated || !this.pageActive) { return; }
    this.reconnectWaiting = false; this.reconnectInFlight = false;
    this.reconnectMayLaunch = true;
    this.phase = 'reconnecting';
    this.errorCode = 'none';
    this.reconnectGeneration++;
    this.reconnectWindow = createMoonlightReconnectWindow(true,
      this.effectiveSettings.network.reconnectBudgetMs, Date.now(), this.reconnectGeneration);
    if (this.reconnectRuntimeLaunched) {
      this.scheduleReconnectDeadline(this.reconnectGeneration, this.effectiveSettings.network.reconnectBudgetMs);
    } else { this.scheduleReconnectDecision(this.reconnectGeneration, 0); }
  }

  private retryConnection(): void {
    if (!this.routeTerminated && this.surfaceRecovering && this.nativeSessionId > 0) {
      this.presentationRepairAttempts = 0;
      this.recoverMoonlightPresentation('user-retry'); return;
    }
    if (!this.routeTerminated && this.reconnectWindow !== null) {
      this.retryPreservedMoonlightConnection(); return;
    }
    appToast(t('moonlight.moonlightstreampage.32b0bb', undefined, '正在返回应用目录，请重新选择应用连接', this.i18nRevision), AppToastKind.INFO);
    this.leaveTerminalConnectSheet('retry-from-catalog');
  }

  private leaveTerminalConnectSheet(reason: string): void {
    const sheetWasVisible: boolean = this.showSessionSheet;
    if (!this.routeTerminated) { this.closeMoonlightRoute(reason); }
    this.closeSheet();
    this.requestSessionSurfaceClose(sheetWasVisible);
  }

  private flushInput(reason: string): void {
    this.discardPendingTrackpadPointer();
    const wasSuspended: boolean = this.inputSuspended;
    if (!wasSuspended) { this.setNativeInputSuspended(true, 'overlay_opened'); }
    this.inputFlushCount += 1;
    // The suspension releases every key on the host: the lease must not go on believing one is held.
    this.keyboardHardwareKeys.forget();
    this.ctrlLatch = 'off'; this.altLatch = 'off'; this.shiftLatch = 'off'; this.winLatch = 'off';
    this.fnLayer = false;
    // Native suspension already performs the remote-neutral release. Only
    // discard the ArkTS gesture ledger here so a Sheet cannot inherit a drag.
    this.resetTrackpadGesture(false);
    this.publishTrackpadCursor();
    if (!wasSuspended) {
      this.setNativeInputSuspended(false, 'overlay_opened');
    }
    hilog.info(0x0014, 'MoonlightStreamUi',
      'input local state cleared reason=' + reason + ' count=' + this.inputFlushCount.toString());
  }

  private pipAvailable(): boolean {
    return this.liveViewEnabled && this.liveViewMode === LiveViewMode.AVSESSION && this.firstFrameSeen &&
      !this.routeTerminated;
  }

  private refreshMoonlightPipRestorePageId(reason: string): number {
    const candidate: number = this.getUniqueId();
    if (Number.isSafeInteger(candidate) && candidate > 0) {
      if (this.pipRestorePageId !== candidate) {
        this.pipRestorePageId = candidate;
        hilog.info(0x0014, 'MoonlightStreamUi',
          'PIP restore handle captured id=' + candidate.toString() +
          ' reason=' + reason);
      }
    }
    return this.pipRestorePageId;
  }

  private moonlightPipRestoreTarget(): RemoteSessionPipRestoreTarget | null {
    if (this.sessionWindowId.length > 0) { return null; }
    const handleId: number = this.refreshMoonlightPipRestorePageId('prepare');
    if (!Number.isSafeInteger(handleId) || handleId <= 0) { return null; }
    return { handleId: handleId };
  }

  private openSheet(mode: MoonlightSessionSheetMode): void {
    if (this.showConnectStage || this.surfaceRecovering) {
      return;
    }
    this.flushInput('open_l5_' + mode);
    this.setNativeInputSuspended(true, 'overlay_opened');
    this.restoreMoonlightSystemPointer('open-sheet-' + mode);
    if (this.showSessionSheet) {
      this.pendingSheetMode = mode;
      this.showSessionSheet = false;
      return;
    }
    this.sheetMode = mode;
    this.refreshStreamSeconds();
    this.showSessionSheet = true;
  }

  private refreshStreamSeconds(): void {
    this.streamSeconds = this.streamStartedAtMs > 0 ?
      Math.max(0, Math.floor((Date.now() - this.streamStartedAtMs) / 1000)) : 0;
  }

  private closeSheet(): void {
    this.pendingSheetMode = 'none';
    this.sheetReopenGeneration += 1;
    this.cancelSheetReopen();
    this.showSessionSheet = false;
  }

  private cancelSheetReopen(): void {
    if (this.sheetReopenTimer >= 0) {
      clearTimeout(this.sheetReopenTimer);
      this.sheetReopenTimer = -1;
    }
  }

  private onSheetDisappear(): void {
    if (this.routeExitAfterSheetDisappear) {
      this.routeExitAfterSheetDisappear = false;
      this.pendingSheetMode = 'none';
      this.closeSessionSurface();
      return;
    }
    if (this.showConnectStage) {
      this.pendingSheetMode = 'none';
      this.cancelSheetReopen();
      this.sheetMode = 'none';
      return;
    }
    if (this.pendingSheetMode !== 'none') {
      const next: MoonlightSessionSheetMode = this.pendingSheetMode;
      this.pendingSheetMode = 'none';
      this.sheetMode = next;
      const generation: number = this.sheetReopenGeneration;
      this.cancelSheetReopen();
      this.sheetReopenTimer = setTimeout((): void => {
        this.sheetReopenTimer = -1;
        if (this.pageActive && generation === this.sheetReopenGeneration) {
          this.showSessionSheet = true;
        }
      }, 0);
      return;
    }
    this.sheetMode = 'none';
    this.setNativeInputSuspended(false, 'overlay_opened');
    this.syncMoonlightSystemPointer('sheet-disappear', true);
    if (this.keyboardOpen && this.keyboardImeActive) {
      // A native Sheet owns focus until its onDisappear receipt. Re-request
      // the virtual keyboard here so opening it from Control Center cannot
      // leave keyboardOpen=true without an actual IME.
      this.scheduleMoonlightVirtualKeyboardFocus('sheet-disappear');
    } else {
      this.scheduleMoonlightPhysicalKeyboardFocus('sheet-disappear');
    }
  }

  /** The sheet scrolls inside, so it needs a height: 560/600 as before, but never taller than the stream view
   * (a phone on its side is under 400vp tall). */
  private screenshotSheetHeight(): number {
    const preferred: number = this.breakpoint === 'sm' ? 560 : 600;
    return Math.min(preferred, Math.max(320, this.surfaceHeightVp - AppSpace.huge - AppSpace.xl));
  }

  private moonlightQualityCaps(): MoonlightHardwareDecoderCapability {
    return moonlightDecoderCapability(probeMoonlightHardwareDecoderCapabilities(),
      this.effectiveSettings.video.codecPreference);
  }

  private moonlightQualityResolutionKey(): string {
    const video = this.effectiveSettings.video;
    if (video.adaptiveResolution === 'host' || video.adaptiveResolution === 'device') {
      return video.adaptiveResolution;
    }
    return video.resolutionMode;
  }

  /**
   * Bitrate, resolution and frame rate are fixed by the RTSP ANNOUNCE, so the
   * change restarts the local stream through the normal resume/reconnect path.
   */
  private applyMoonlightQuality(bitrateKbps: number, resolution: string, fps: number): void {
    if (this.terminationBusy || this.routeTerminated || this.phase !== 'streaming' ||
        this.reconnectWindow !== null) {
      appToast(t('moonlight.moonlightstreampage.d329f2', undefined, '当前状态无法调整画质', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const snapshot: MoonlightEffectiveSettings | null =
      decodeMoonlightEffectiveSettings(this.effectiveSettingsEncoded);
    if (snapshot === null) {
      appToast(t('moonlight.moonlightstreampage.f55424', undefined, '本次会话不支持调整画质', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const custom: RegExpMatchArray | null = resolution.match(/^custom:(\d{3,4})x(\d{3,4})$/);
    const previousKey: string = this.moonlightQualityResolutionKey();
    // A custom size is named with its numbers, so the size already in force is not taken for a change.
    const previousResolution: string = previousKey !== 'custom' ? previousKey :
      'custom:' + this.effectiveSettings.video.customWidth.toString() + 'x' + this.effectiveSettings.video.customHeight.toString();
    const caps: MoonlightHardwareDecoderCapability = this.moonlightQualityCaps();
    const nextFps: number = caps.maxFps > 0 ? Math.min(fps, caps.maxFps) : fps;
    const nextBitrate: number = Math.max(1000, Math.min(200000, bitrateKbps));
    const patch = (target: MoonlightSettings): void => {
      target.video.bitrateKbps = nextBitrate;
      target.video.fps = nextFps;
      if (resolution === previousResolution) { return; }
      if (resolution === 'host' || resolution === 'device') {
        target.video.adaptiveResolution = resolution;
        target.video.resolutionMode = resolution === 'host' ? 'host' : 'custom';
      } else if (custom !== null) {
        target.video.adaptiveResolution = 'off';
        target.video.resolutionMode = 'custom';
        target.video.customWidth = Number(custom[1]);
        target.video.customHeight = Number(custom[2]);
      } else {
        target.video.adaptiveResolution = 'off';
        target.video.resolutionMode = resolution as MoonlightResolutionMode;
      }
    };
    patch(snapshot.effective);
    patch(snapshot.requested);
    const encoded: string = encodeMoonlightEffectiveSettings(snapshot);
    if (encoded === '') {
      appToast(t('moonlight.moonlightstreampage.cbfbe5', undefined, '画质参数无效', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.qualityRestartReconnect = true;
    const restart = this.sessionCoordinator.restartForQualityChangeForRoute(this.hostId, this.appId);
    if (!restart.accepted) {
      this.qualityRestartReconnect = false;
      appToast(t('moonlight.moonlightstreampage.dccbcb', undefined, '无法重启串流（', this.i18nRevision) + restart.code + t('common.punct.close_paren', undefined, '）', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.keepMoonlightQuality(this.effectiveSettings, snapshot, resolution !== previousResolution);
    this.effectiveSettingsEncoded = encoded;
    this.effectiveSettings = snapshot.effective;
    this.requestedBitrateKbps = nextBitrate;
    this.configuredBitrateKbps = moonlightNetworkSafeBitrateKbps(
      nextBitrate, this.wifiReceiveLinkSpeedMbps);
    this.closeSheet();
    appToast(t('moonlight.moonlightstreampage.e8a2ee', undefined, '正在应用画质，约需几秒重连', this.i18nRevision), AppToastKind.INFO);
  }

  /** Keeps for this host only what the user changed in 画质. */
  private keepMoonlightQuality(before: MoonlightSettings, after: MoonlightEffectiveSettings, resolutionChanged: boolean): void {
    if (after.effective.video.bitrateKbps !== before.video.bitrateKbps) {
      this.setMoonlightHostSetting(MOONLIGHT_HS_BITRATE, after.requested.video.bitrateKbps);
    }
    if (after.effective.video.fps !== before.video.fps) {
      this.setMoonlightHostSetting(MOONLIGHT_HS_FPS, after.requested.video.fps);
    }
    if (resolutionChanged) {
      this.setMoonlightHostSetting(MOONLIGHT_HS_RESOLUTION, encodeMoonlightResolution(after.requested));
    }
  }

  private toolbarAction(action: MoonlightToolbarAction): void {
    if (action === 'more') { this.openSheet('control'); return; }
    if (action === 'resolution') { this.openSheet('resolution'); return; }
    if (action === 'resetCanvas') { this.resetMoonlightCanvasTransformFromMenu(); return; }
    if (action === 'portrait') { this.toggleMoonlightPortraitDisplay(); return; }
    if (action === 'disconnect') {
      if (this.terminationBusy) {
        appToast(t('moonlight.moonlightstreampage.5f7fd8', undefined, '正在安全退出并释放连接', this.i18nRevision), AppToastKind.INFO);
        return;
      }
      this.disconnectMoonlightImmediately('toolbar-disconnect');
      return;
    }
    if (action === 'diagnostics') {
      this.toggleDiagnosticsHud();
      appToast(this.diagnosticsVisible ? t('moonlight.moonlightstreampage.9df143', undefined, '性能监控已开启', this.i18nRevision) : t('moonlight.moonlightstreampage.6cbf8b', undefined, '性能监控已关闭', this.i18nRevision), AppToastKind.SUCCESS);
      return;
    }
    if (action === 'controller') {
      this.openSheet('controller');
      return;
    }
    if (action === 'keyboard') {
      if (this.keyboardOpen || this.keyboardImeActive) { this.dismissMoonlightKeyboard(); }
      else { this.openMoonlightKeyboard(); }
      return;
    }
    if (action === 'modifiers') {
      if (this.showModifierPanel || this.showShortcutPanel) {
        this.closeMoonlightModifierSurfaces('toolbar-toggle-close');
        return;
      }
      if (this.keyboardOpen || this.keyboardImeActive) {
        this.dismissMoonlightKeyboard();
      }
      this.flushInput('toggle_modifier_from_toolbar');
      this.placeMoonlightModifierPanel(false);
      this.showModifierPanel = true;
      this.syncMoonlightSystemPointer('modifier-panel-toggle', true);
      return;
    }
    if (action === 'control') {
      const next: MoonlightInputControlMode = this.nextMoonlightControlMode();
      this.applyMoonlightControlMode(next);
      if (next !== 'keyboardMouse') {
        appToast(next === 'adaptive' ? t('moonlight.moonlightstreampage.5f284c', undefined, '自适应模式已启用', this.i18nRevision) : t('moonlight.moonlightstreampage.f00865', undefined, '虚拟触控板已启用', this.i18nRevision), AppToastKind.SUCCESS);
      }
      return;
    }
    if (action === 'display') {
      void this.moveMoonlightToPip();
    }
  }

  private closeMoonlightModifierSurfaces(reason: string): void {
    if (!this.showModifierPanel && !this.showShortcutPanel) { return; }
    this.flushInput('close_modifier_surfaces_' + reason);
    this.showModifierPanel = false;
    this.showShortcutPanel = false;
    this.syncMoonlightSystemPointer('modifier-surfaces-close-' + reason, true);
  }

  private modifierLatched(keyCode: number): boolean {
    return (keyCode === 2072 && this.ctrlLatch !== 'off') || (keyCode === 2045 && this.altLatch !== 'off') ||
      (keyCode === 2047 && this.shiftLatch !== 'off') || (keyCode === 2076 && this.winLatch !== 'off');
  }

  /** A tap: off ↔ once (and locked → off). A long press or a double tap locks. */
  private toggleModifier(mod: string, lock: boolean = false): void {
    let current: string = 'off';
    let keyCode: number = 0;
    if (mod === 'ctrl') { current = this.ctrlLatch; keyCode = 2072; }
    else if (mod === 'alt') { current = this.altLatch; keyCode = 2045; }
    else if (mod === 'shift') { current = this.shiftLatch; keyCode = 2047; }
    else if (mod === 'win') { current = this.winLatch; keyCode = 2076; }
    if (keyCode === 0) { return; }
    const next: string = lock ? 'locked' : (current === 'off' ? 'once' : 'off');
    if (current === 'off') { this.sendMoonlightKey(keyCode, true); }
    else if (next === 'off') { this.sendMoonlightKey(keyCode, false); }
    if (mod === 'ctrl') { this.ctrlLatch = next; }
    else if (mod === 'alt') { this.altLatch = next; }
    else if (mod === 'shift') { this.shiftLatch = next; }
    else { this.winLatch = next; }
  }

  private releaseOnceModifiers(): void {
    if (this.ctrlLatch === 'once') { this.sendMoonlightKey(2072, false); this.ctrlLatch = 'off'; }
    if (this.altLatch === 'once') { this.sendMoonlightKey(2045, false); this.altLatch = 'off'; }
    if (this.shiftLatch === 'once') { this.sendMoonlightKey(2047, false); this.shiftLatch = 'off'; }
    if (this.winLatch === 'once') { this.sendMoonlightKey(2076, false); this.winLatch = 'off'; }
  }

  @Builder private controlCenterSheet() {
    MoonlightControlCenter({
      hostName: this.streamHostLabel || t('moonlight.moonlighthostdetailpage.8e1e19', undefined, 'Moonlight 主机', this.i18nRevision),
      appName: this.streamAppLabel || 'Moonlight',
      durationLabel: moonlightDurationLabel(this.streamSeconds),
      negotiatedSummary: this.firstFrameSeen ?
        this.streamWidth.toString() + '×' + this.streamHeight.toString() : t('moonlight.moonlightstreampage.4085b8', undefined, '正在建立串流', this.i18nRevision),
      controlMode: this.controlMode, controlModeRefusals: this.controlModeRefusals,
      audioAvailable: this.effectiveSettings.audio.enabled && this.audioReady,
      pipAvailable: this.pipAvailable(),
      controllerAvailable: this.controllerReady,
      physicalControllerPathReady: this.physicalControllerPathReady,
      keyboardAvailable: this.inputReady,
      diagnosticsVisible: this.diagnosticsVisible,
      canvasResetAvailable: this.moonlightCanvasTransformModified,
      desktopFlipAvailable: this.isDesktopDevice || this.sessionWindowId.length > 0,
      desktopFlipMode: this.moonlightDesktopFlipMode,
      viewportWidth: this.surfaceWidthVp,
      viewportHeight: this.surfaceHeightVp,
      onClose: (): void => { this.closeSheet(); },
      onOpenKeyboard: (): void => { this.closeSheet(); this.toolbarAction('keyboard'); },
      onOpenModifiers: (): void => {
        this.closeSheet();
        this.toolbarAction('modifiers');
      },
      onOpenController: (): void => { this.openSheet('controller'); },
      onEnterPip: (): void => { this.closeSheet(); void this.moveMoonlightToPip(); },
      qualityBitrateKbps: this.effectiveSettings.video.bitrateKbps,
      qualityOnly: this.sheetMode === 'resolution',
      qualityResolution: this.moonlightQualityResolutionKey(),
      qualityCustomWidth: this.effectiveSettings.video.customWidth,
      qualityCustomHeight: this.effectiveSettings.video.customHeight,
      qualityFps: this.effectiveSettings.video.fps,
      qualityMaxFps: this.moonlightQualityCaps().maxFps,
      qualityMaxWidth: this.moonlightQualityCaps().maxWidth,
      qualityMaxHeight: this.moonlightQualityCaps().maxHeight,
      qualityAvailable: this.phase === 'streaming' && this.firstFrameSeen &&
        this.reconnectWindow === null && !this.terminationBusy,
      onApplyQuality: (bitrateKbps: number, resolution: string, fps: number): void => {
        this.applyMoonlightQuality(bitrateKbps, resolution, fps);
      },
      onToggleDiagnostics: (): void => { this.toggleDiagnosticsHud(); },
      onResetCanvas: (): void => { this.resetMoonlightCanvasTransformFromMenu(); },
      onObserveVideoOrientation: (orientation: number): void => {
        this.captureMoonlightOrientation(orientation);
      },
      onSetDesktopFlipMode: (mode: MoonlightDesktopFlipMode): void => {
        this.setMoonlightDesktopFlipMode(mode);
      },
      onControlMode: (mode: MoonlightControlMode): void => {
        this.applyMoonlightControlMode(mode);
      },
      touchpadSpeed: normalizeTouchpadSpeed(this.moonlightTouchpadSpeed),
      onTouchpadSpeed: (speed: number): void => { this.setMoonlightTouchpadSpeed(speed); },
      pinchZoomEnabled: this.moonlightPinchZoomEnabled,
      onPinchZoom: (on: boolean): void => {
        this.moonlightPinchZoomEnabled = on;
        this.setMoonlightHostSetting(MOONLIGHT_HS_PINCH_ZOOM, on);
      },
      reverseWheel: this.moonlightReverseWheel,
      onReverseWheel: (on: boolean): void => {
        this.moonlightReverseWheel = on;
        this.setMoonlightHostSetting(MOONLIGHT_HS_REVERSE_WHEEL, on);
      },
      wheelSpeed: this.moonlightWheelSpeed,
      onWheelSpeed: (speed: number): void => {
        const value: number = normalizeRemoteWheelSpeed(speed, 'moonlight');
        this.moonlightWheelSpeed = value;
        this.setMoonlightHostSetting(MOONLIGHT_HS_WHEEL_SPEED, value);
      },
      touchpadGestureScheme: this.touchpadGestureScheme(),
      onTouchpadGestureScheme: (scheme: TouchpadGestureScheme): void => {
        this.setMoonlightTouchpadGestureScheme(scheme);
      },
      railExtras: this.toolbarLayout().edgeRail || this.sessionChromeForm() !== 'legacy',
      portraitEnabled: this.moonlightPortraitDisplayActionVisible(),
      portraitActive: this.moonlightPortraitDisplayActive(),
      onTogglePortrait: (): void => { this.toolbarAction('portrait'); },
      onDisconnect: (): void => { this.openSheet('stop'); },
      scopeOverridden: this.moonlightHostScopeOverridden,
      scopeSummaryExtra: this.moonlightHostScopeExtra,
      onScopeApplyAll: (keys: string[]): void => { this.applyMoonlightSettingsToAllHosts(keys); },
      onScopeFollowGlobal: (keys: string[]): void => { this.followGlobalMoonlightSettings(keys); },
      onScopeSummary: (): void => { this.openSheet('hostScope'); }
    })
  }

  private openMoonlightVirtualController(): void {
    this.closeSheet();
    this.flushInput('open_virtual_controller');
    if (this.setVirtualControllerMode(true, false)) {
      this.controllerEditing = false;
      this.showController = true;
      this.restoreMoonlightSystemPointer('virtual-controller-open');
      return;
    }
    appToast(t('moonlight.moonlightstreampage.4025a4', undefined, '虚拟手柄输入尚未就绪', this.i18nRevision), AppToastKind.ERROR);
  }

  @Builder private physicalControllerSheet() {
    MoonlightPadPanel({
      pads: this.pads,
      settings: this.padSettings,
      motor: moonlightPadMotor(this.pads.length > 0 ? this.pads[0] : null),
      controllerReady: this.controllerReady,
      bodyMaxHeight: Math.max(240, this.surfaceHeightVp * 0.84 - 80),
      onChange: (settings: MoonlightPadSettings): void => { this.changeMoonlightPadSettings(settings); },
      onTestVibration: (): void => {
        if (this.pads.length > 0) { this.padRumble.test(this.pads[0], this.padSettings.vibrationStrength); }
      },
      onRefresh: (): void => {
        this.refreshNativeInputReadiness();
        void this.refreshMoonlightPads();
      },
      onOpenVirtualController: (): void => { this.openMoonlightVirtualController(); },
      onClose: (): void => { this.closeSheet(); }
    })
  }

  @Builder private stopSheet() {
    Column() {
      Text(t('moonlight.moonlightstreampage.e7ed1a', undefined, '结束 Moonlight 串流？', this.i18nRevision)).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight)
        .fontWeight(AppWeight.bold).fontColor(this.gt().ink).width('100%')
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).accessibilityLevel('yes')
      Text(t('moonlight.moonlightstreampage.50ddc7', undefined, '可仅断开本地串流，也可在本地输入完全释放后结束主机端应用。', this.i18nRevision))
        .fontSize(AppType.footnote.size).fontColor(this.gt().ink2).width('100%')
        .lineHeight(AppType.footnote.lineHeight + 2).margin({ top: AppSpace.sm })
      // Leaving the host app running is what people mean most of the time, so it is the loud button.
      // While a stop runs, the quit button shows its spinner and the other two are disabled.
      AppButton({
        label: t('moonlight.moonlightstreampage.77f6b5', undefined, '仅断开并保留主机应用', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.MD, stretch: true,
        isEnabled: !this.terminationBusy,
        onTap: (): void => { void this.terminateMoonlightSession('disconnect'); }
      }).width('100%').margin({ top: AppSpace.xxl })
      AppButton({
        label: this.terminationBusy ? t('moonlight.moonlightstreampage.b517f4', undefined, '正在安全结束…', this.i18nRevision) : t('moonlight.moonlightstreampage.c1bb4f', undefined, '结束主机应用并断开', this.i18nRevision), kind: AppButtonKind.DANGER,
        buttonSize: AppButtonSize.MD, stretch: true, loading: this.terminationBusy,
        onTap: (): void => { void this.terminateMoonlightSession('quit'); }
      }).width('100%').margin({ top: AppSpace.md })
      AppButton({
        label: t('moonlight.moonlightconnectstageoverlay.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.MD, stretch: true,
        isEnabled: !this.terminationBusy,
        onTap: (): void => { this.closeSheet(); }
      }).width('100%').margin({ top: AppSpace.xs })
    }.width('100%').padding(AppSpace.xxl)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  // A CENTER sheet defaults to 480vp, narrower than the 560/620vp control
  // center, which clipped buttons and text at its right edge.
  private moonlightSessionSheetWidth(): Dimension {
    if ((this.sheetMode !== 'control' && this.sheetMode !== 'resolution') || this.breakpoint === 'sm') { return 480; }
    const width: string = moonlightControlCenterLayout(this.isDesktopDevice, this.breakpoint,
      this.isPadDevice, this.surfaceWidthVp, this.surfaceHeightVp).width;
    const parsed: number = parseInt(width);
    return width.endsWith('vp') && parsed > 0 ? parsed : Math.max(320, this.surfaceWidthVp - 48);
  }

  /** The session bar drops in from above: the app's quick fade and standard spring; none under reduced motion. */
  /** The capsule grows out of the top-edge handle and shrinks back into it; the windowed bar drops in. */
  private moonlightSessionBarTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return this.sessionChromeForm() === 'floating' ? sessionBarFromHandleTransition() : this.moonlightTitleBarTransition();
  }

  private moonlightTitleBarTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.quick, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ y: -16 }).animation({ curve: AppMotion.springStandard() }));
  }

  /** Every panel of the session is session glass, like the rail and the bar. */
  private sessionGlassSheet(): boolean { return true; }

  @Builder private sessionSheet() {
    if (this.sheetMode === 'control' || this.sheetMode === 'resolution') { this.controlCenterSheet() }
    else if (this.sheetMode === 'controller') { this.physicalControllerSheet() }
    else if (this.sheetMode === 'stop') { this.stopSheet() }
    else if (this.sheetMode === 'hostScope') { this.hostScopeSheet() }
    else { Column().width('100%').height(1) }
  }

  @Builder private connectStage() {
    MoonlightConnectStageOverlay({
      retryable: this.reconnectWaiting,
      phase: this.surfaceRecovering && this.presentationRepairAttempts < 3 ? 'reconnecting' : this.phase,
      elapsedMs: this.elapsedMs,
      errorCode: this.errorCode,
      degradationReasons: this.degradationReasons,
      onCancel: (): void => {
        if (this.pageActive && this.showConnectStage) { this.cancelConnection(); }
      },
      onRetry: (): void => {
        if (this.pageActive && this.showConnectStage) { this.retryConnection(); }
      },
      onOpenDiagnostics: (): void => {
        if (!this.connectStageGateActive()) { return; }
        this.diagnosticsVisible = true;
        this.diagnosticsExpanded = true;
        this.publishDiagnosticsSnapshot(this.diagnosticsLatestSnapshot);
        this.startDiagnosticsPolling();
      },
      onBackToCatalog: (): void => {
        if (this.pageActive && this.showConnectStage) {
          this.leaveTerminalConnectSheet('connect-sheet-back');
        }
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      LocalVolumeKeyBridge({ owner: this.harmonyShortcutCaptureOwner })
      if (this.isDesktopDevice || this.sessionWindowId.length > 0 ||
          this.orientationApplied) {
        Stack() {
          XComponent({ id: this.xcId, type: XComponentType.SURFACE,
            libraryname: 'rdpnapi', controller: this.xComponentController })
            .id('MoonlightRemoteCanvas')
            .width('100%').height('100%').backgroundColor('#000000')
            // Keep the hidden TextArea as the sole keyboard focus owner, just
            // like RDP/VNC. Pointer events remain attached to the Surface.
            .focusable(false).focusOnTouch(false)
            .onLoad(this.onMoonlightXComponentLoad)
            .onTouch(this.handleMoonlightSurfaceTouch)
            .onKeyEvent(this.handleMoonlightKey)
            .onMouse(this.handleMoonlightMouse)
            .onAxisEvent(this.handleMoonlightAxis)
            .onAreaChange((_oldArea: Area, newArea: Area): void => {
              this.onMoonlightSurfaceAreaChange(newArea);
            })

          // A real ArkUI hit surface is required above XComponent for every
          // input mode. Real Pad mice were visible in the system's XComponent
          // hit path but XComponent.onMouse was not invoked. RDP/VNC already
          // solve this by owning pointer hit testing on an independent layer.
          Stack() {
            Text(' ')
              .width('100%').height('100%').fontSize(1)
              .fontColor('rgba(0,0,0,0.001)')
          }
          .id('MoonlightRemoteInputSurface')
          .width(this.trackpadInputSurfaceWidth()).height('100%')
          .position({ x: 0, y: 0 })
          .backgroundColor('rgba(0,0,0,0.001)')
          .hitTestBehavior(HitTestMode.Block)
          .focusable(false).focusOnTouch(false).defaultFocus(false)
          .onTouch(this.handleMoonlightSurfaceTouch)
          .gesture(
            PinchGesture({ fingers: 2, distance: 5 })
              .allowedTypes([SourceTool.Finger])
              .onActionStart((event: GestureEvent): void => {
                this.startMoonlightCanvasPinch(event);
              })
              .onActionUpdate((event: GestureEvent): void => {
                this.updateMoonlightCanvasPinch(event);
              })
              .onActionEnd((_event: GestureEvent): void => {
                this.finishMoonlightCanvasPinch();
              })
              .onActionCancel((): void => {
                this.finishMoonlightCanvasPinch();
              })
          )
          .onKeyEvent(this.handleMoonlightKey)
          .onMouse(this.handleMoonlightMouse)
          .onAxisEvent(this.handleMoonlightAxis)
          .onHover(this.handleMoonlightRemoteSurfaceHover)
          .zIndex(40)
        }.width('100%')
        // The windowed session bar takes the top of the page; the fullscreen one floats over the picture.
        .height(this.sessionChromeInset() > 0 ? 'calc(100% - ' + this.sessionChromeInset().toString() + 'vp)' : '100%')
        .margin({ top: this.sessionChromeInset() })
        .zIndex(0)
      } else {
        Column().width('100%').height('100%').backgroundColor('#000000')
      }

      RemoteCursorOverlay({ cursor: this.trackpadCursorOverlayState })
        .height(this.sessionChromeInset() > 0 ? 'calc(100% - ' + this.sessionChromeInset().toString() + 'vp)' : '100%')
        .margin({ top: this.sessionChromeInset() })
        .zIndex(120)
        .hitTestBehavior(HitTestMode.None)

      if (this.railKeyboardMenuOpen || this.railControlTabsOpen) {
        // Beside the rail. A tap outside closes the card instead of reaching the stream.
        Column() {
          if (this.railKeyboardMenuOpen) {
            SessionMenuCard({
              choices: this.railKeyboardChoices(),
              onChoose: (id: string): void => { this.chooseRailKeyboard(id); }
            })
          } else {
            SessionTabsCard({
              title: t('moonlight.moonlightstreampage.b577f7', undefined, '操控方式', this.i18nRevision),
              tabs: [t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision), t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision), t('moonlight.moonlightsessiontoolbar.d19ab1', undefined, '触控板', this.i18nRevision)],
              selected: this.railControlTabIndex(),
              detail: this.railControlDetail(),
              onSelect: (index: number): void => { this.chooseRailControl(index); }
            })
          }
        }
        .width('100%').height('100%').justifyContent(FlexAlign.Center)
        .alignItems(this.sessionRailEdgeNow() === 'left' ? HorizontalAlign.Start : HorizontalAlign.End)
        .padding(this.sessionRailEdgeNow() === 'left' ? { left: 76 } : { right: 76 })
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY).zIndex(239)
        .onClick((): void => {
          this.railKeyboardMenuOpen = false;
          this.railControlTabsOpen = false;
        })
        .transition(AppMotion.fadeScaleTransition())
      }

      if (this.sessionChromeForm() === 'title' ||
        (this.sessionChromeForm() === 'floating' && (this.chromeShown || this.chromePinned))) {
        Column() {
          SessionTitleBar({
            hostLabel: this.streamAppLabel || this.streamHostLabel || 'Moonlight',
            qualityText: this.firstFrameSeen ? t('moonlight.moonlightstreampage.697c90', undefined, '串流中', this.i18nRevision) : t('moonlight.moonlightstreampage.699ade', undefined, '连接中', this.i18nRevision),
            qualityTone: this.firstFrameSeen ? 'good' : 'warn',
            floating: this.sessionChromeForm() === 'floating',
            inFullscreen: this.chromeFullscreen,
            chromeModeEntry: true,
            onChromeMode: (): void => { this.toggleSessionChromePicker(); },
            buttonsInset: this.chromeButtonsInset,
            barWidth: this.sessionChromeBarWidth(),
            segmentLabels: [],
            segmentIndex: -1,
            actions: this.sessionChromeActions(),
            inspectorOpen: this.showSessionSheet && this.sheetMode === 'control',
            pinned: this.chromePinned,
            onAction: (id: string): void => { this.runSessionChromeAction(id); },
            onQuality: (): void => { this.toolbarAction('more'); },
            onInspector: (): void => { this.toolbarAction('more'); },
            onFullscreen: (): void => { this.toggleIndependentWindowFullscreen(); },
            onPin: (): void => {
              this.sessionChrome.togglePin();
              if (this.chromeFullscreen) {
                // Pinning the fullscreen bar is the host's 常显 choice, kept like any other.
                this.chooseSessionChromeMode(sessionChromeModeAfterPin(this.chromeMode, this.sessionChrome.pinned));
              }
            },
            onMinimize: (): void => { this.sessionChrome.minimize(); },
            onClose: (): void => { this.toolbarAction('disconnect'); },
            onDragWindow: (): void => { this.sessionChrome.startMoving(); },
            onHoverChange: (hovered: boolean): void => {
              this.sessionChrome.setBarHovered(hovered);
              // The local pointer shows while it is on the bar, as it did over the old toolbar.
              this.handleMoonlightToolbarPointerRegion(hovered, true);
            }
          })
        }
        .width(this.sessionChromeBarWidth())
        .position({
          x: (this.surfaceWidthVp - this.sessionChromeBarWidth()) / 2,
          y: this.sessionChromeForm() === 'floating' ? 8 : 0
        })
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        .zIndex(236)
        .transition(this.moonlightSessionBarTransition())
      }

      if (this.sessionChromeForm() === 'floating' && !this.chromeShown && !this.chromePinned &&
        normalizeSessionPcHandle(this.sessionPcHandleSetting) !== 'hidden') {
        // 顶部小白条: where the put-away bar is; bright on arrival and at the edge, an immersive grey at rest.
        SessionEdgeHandle({
          wakeToken: this.chromeHandleWake,
          onHoverChange: (hovered: boolean): void => { if (hovered) { this.sessionChrome.reveal(); } },
          onTap: (): void => { this.sessionChrome.reveal(); }
        })
          .position({ x: Math.max(0, (this.surfaceWidthVp - SESSION_EDGE_HANDLE_WIDTH) / 2), y: 0 })
          .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
          .zIndex(235)
          .transition(AppMotion.reduced() ? TransitionEffect.OPACITY.animation({ duration: 0 }) :
            sessionEdgeHandleTransition())
      }

      if (this.chromeCornerShown) {
        // 仅系统三键: the system's buttons came out of the top-right corner, on glass, with 暂时隐藏 beside them.
        SessionCornerButtonsPane({
          buttonsWidth: this.chromeCornerButtonsWidth,
          onSnooze: (): void => {
            this.chromeCorner.snooze();
            afterSessionCornerSnooze(getContext(this) as common.Context, this.getUIContext(), this.sessionInputOwner);
          },
          onHoverChange: (hovered: boolean): void => { this.chromeCorner.setHovered(hovered); }
        })
          .position({ x: Math.max(0, this.surfaceWidthVp - this.chromeCornerButtonsWidth -
            SESSION_CORNER_SNOOZE_BUTTON_WIDTH), y: 0 })
          .zIndex(234)
          .transition(this.moonlightTitleBarTransition())
      }

      if (this.chromePickerOpen && this.chromeCustomTitle) {
        // 窗口与会话栏: a click beside the panel closes it and does not reach the stream.
        Stack({ alignContent: Alignment.Top }) {
          Column()
            .width('100%').height('100%')
            .onClick((): void => { this.chromePickerOpen = false; })
            .onMouse((event: MouseEvent): void => { event.stopPropagation(); })
          SessionChromeModePanel({
            hostLabel: this.streamAppLabel || this.streamHostLabel || 'Moonlight',
            mode: this.chromeMode,
            hostOwn: this.chromeModeHostOwn,
            defaultMode: SessionWindowChromeModeStore.getInstance().readDefault(getContext(this) as common.Context),
            onChange: (mode: SessionWindowChromeMode): void => { this.chooseSessionChromeMode(mode); },
            onFollowDefault: (): void => { this.followDefaultSessionChromeMode(); },
            onClose: (): void => { this.chromePickerOpen = false; }
          })
            .margin({ top: this.sessionChrome.panelTop() + 12 })
        }
        .width('100%').height('100%')
        .position({ x: 0, y: 0 })
        .zIndex(240)
        .transition(this.moonlightTitleBarTransition())
      }

      if (!this.moonlightSessionControlBarHidden()) {
        if (this.toolbarLayout().edgeRail) {
          Stack({ alignContent: this.sessionRailEdgeNow() === 'left' ? Alignment.Start : Alignment.End }) {
            // The shared glass rail; what the old Moonlight rail carried besides is in the control centre.
            SessionRail({
              items: this.railItems(),
              // A short screen (a folded phone on its side) gets shorter items; only with too little room even
              // for those does it stay the bar.
              collapsed: this.railCollapsed ||
                !sessionRailItemsFit(this.railItems(), this.moonlightToolbarAvailableHeight()),
              side: this.sessionRailEdgeNow(),
              holdOpen: this.railKeyboardMenuOpen || this.railControlTabsOpen || this.showSessionSheet ||
                this.keyboardOpen,
              onDrag: (offsetX: number, _offsetY: number): void => { this.onSessionRailDrag(offsetX); },
              sessionWord: 'Moonlight',
              onItem: (id: string): void => { this.runRailItem(id); },
              onExpand: (): void => { this.railCollapsed = false; },
              onCollapse: (): void => { this.railCollapsed = true; },
              onPointerOver: (inside: boolean): void => {
                this.handleMoonlightToolbarPointerRegion(inside, !this.railCollapsed);
              }
            })
          }
          // Anchor to the actual ArkUI session viewport. Surface geometry can
          // temporarily exclude a fold/safe-area inset during rotation, which
          // previously left a visible gap between the rail and the right edge.
          .width('100%').height('100%')
          .hitTestBehavior(HitTestMode.Transparent)
          .zIndex(220)
        } else if (this.sessionChromeForm() === 'legacy') {
          Stack({ alignContent: Alignment.Top }) {
            MoonlightSessionToolbar({
            audioAvailable: this.effectiveSettings.audio.enabled && this.audioReady,
            controllerAvailable: this.controllerReady,
            pipAvailable: this.pipAvailable(),
            keyboardAvailable: this.inputReady,
            controlModeLabel: this.toolbarControlModeLabel(),
            portraitDisplayEnabled: this.moonlightPortraitDisplayActionVisible(),
            portraitDisplayActive: this.moonlightPortraitDisplayActive(),
                  diagnosticsVisible: this.diagnosticsVisible,
            canvasResetAvailable: this.moonlightCanvasTransformModified,
            terminationBusy: this.terminationBusy,
            keyboardOpen: this.keyboardOpen || this.keyboardImeActive,
            modifiersOpen: this.showModifierPanel || this.showShortcutPanel,
            menuOpen: this.showSessionSheet || this.keyboardOpen || this.keyboardImeActive ||
              this.showModifierPanel || this.showShortcutPanel,
            qualityColor: this.firstFrameSeen ? '#66DD7A' : '#FFCF70',
            qualityLabel: this.firstFrameSeen ? t('moonlight.moonlightstreampage.697c90', undefined, '串流中', this.i18nRevision) : t('moonlight.moonlightstreampage.699ade', undefined, '连接中', this.i18nRevision),
            viewportWidth: this.surfaceWidthVp,
            availableHeight: this.moonlightToolbarAvailableHeight(),
            onAction: (action: MoonlightToolbarAction): void => {
              this.toolbarAction(action);
            },
            onUnavailable: (reason: string): void => {
              appToast(reason, AppToastKind.INFO);
            },
            onPointerRegionChange: (inside: boolean, expanded: boolean): void => {
              this.handleMoonlightToolbarPointerRegion(inside, expanded);
            }
            })
          }
          .width('100%').height(80)
          .position({ x: 0, y: this.moonlightSystemTopVp })
          .hitTestBehavior(HitTestMode.Transparent)
          .zIndex(220)
        }
      }

      if (this.showModifierPanel || this.showShortcutPanel) {
        RemoteModifierPanel({
          visible: this.showModifierPanel, shortcutVisible: this.showShortcutPanel, attachSide: 'right',
          ctrlLatch: this.ctrlLatch, altLatch: this.altLatch, shiftLatch: this.shiftLatch,
          winLatch: this.winLatch, fnLayer: this.fnLayer,
          panelX: this.modifierPanelX, panelY: this.modifierPanelY,
          shortcutX: this.shortcutPanelX, shortcutY: this.shortcutPanelY,
          emphasisColor: '#5B8FF9',
          shortcutPlatformOverride: this.physicalKeyboardLayout ===
            RemoteKeyboardLayout.MACOS ? 'macos' : 'windows',
          onClose: (): void => {
            this.flushInput('close_modifier');
            this.showModifierPanel = false;
            this.syncMoonlightSystemPointer('modifier-panel-close', true);
          },
          onCloseShortcut: (): void => {
            this.flushInput('close_shortcut');
            this.showShortcutPanel = false;
            this.syncMoonlightSystemPointer('shortcut-panel-close', true);
          },
          onToggleModifier: (mod: string): void => { this.toggleModifier(mod); },
          onLockModifier: (mod: string): void => { this.toggleModifier(mod, true); },
          onToggleFnLayer: (): void => { this.fnLayer = !this.fnLayer; },
          onKeyTap: (keyCode: number, _label: string): void => {
            this.sendMoonlightKey(keyCode, true);
            this.sendMoonlightKey(keyCode, false);
            this.releaseOnceModifiers();
          },
          onShortcutTap: (keyCodes: number[], _label: string): void => {
            // A latched modifier is already down on the host and stays down.
            const keys: number[] = keyCodes.filter((code: number): boolean => !this.modifierLatched(code));
            for (let index: number = 0; index < keys.length; index++) {
              this.sendMoonlightKey(keys[index], true);
            }
            for (let index: number = keys.length - 1; index >= 0; index--) {
              this.sendMoonlightKey(keys[index], false);
            }
            this.releaseOnceModifiers();
          },
          onShortcutPlatformChange: (platform: RemoteShortcutPlatform): void => {
            this.flushInput('shortcut-platform-change');
            this.physicalKeyboardLayout = platform === 'macos' ?
              RemoteKeyboardLayout.MACOS : RemoteKeyboardLayout.WINDOWS;
            this.physicalKeyboardLayoutConfirmed = true;
            this.keepMoonlightKeyboardLayout(this.physicalKeyboardLayout);
            this.syncMoonlightSystemPointer('shortcut-platform-change', true);
          },
          onPanelPositionChange: (x: number, y: number): void => {
            this.moveMoonlightModifierPanel(x, y, false);
          },
          onShortcutPositionChange: (x: number, y: number): void => {
            this.moveMoonlightModifierPanel(x, y, true);
          },
          onPanelSizeChange: (width: number, height: number): void => {
            this.updateMoonlightModifierPanelSize(width, height, false);
          },
          onShortcutSizeChange: (width: number, height: number): void => {
            this.updateMoonlightModifierPanelSize(width, height, true);
          }
        }).zIndex(240).hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.showController) {
        MoonlightControllerOverlay({
          inputCapabilityReady: this.inputReady && this.controllerReady,
          editing: this.controllerEditing,
          physicalControllerPathReady: this.physicalControllerPathReady,
          physicalControllerName: '', physicalControllerSlot: -1,
          onSemanticEvent: (event: MoonlightControllerSemanticEvent): void => {
            this.handleVirtualControllerEvent(event);
          },
          onEditToggle: (): void => {
            this.flushInput('controller_edit');
            const nextEditing: boolean = !this.controllerEditing;
            if (this.setVirtualControllerMode(true, nextEditing)) {
              this.controllerEditing = nextEditing;
            }
          },
          onClose: (): void => {
            this.closeVirtualController();
          }
        }).zIndex(240).hitTestBehavior(HitTestMode.Transparent)
      }

      if (this.diagnosticsVisible && !this.routeTerminated) {
        // Below the session bar, which covers the top of the page.
        Stack({ alignContent: Alignment.TopStart }) {
          MoonlightDiagnosticsHud({
            snapshot: this.diagnosticsSnapshot,
            sampleEpoch: this.diagnosticsSampleEpoch,
            expanded: this.diagnosticsExpanded,
            x: this.diagnosticsX,
            y: this.diagnosticsY,
            viewportWidth: this.surfaceWidthVp,
            viewportHeight: this.surfaceHeightVp,
            onToggle: (): void => {
              this.diagnosticsExpanded = !this.diagnosticsExpanded;
              this.startDiagnosticsPolling();
            },
            onPositionChange: (x: number, y: number): void => {
              this.diagnosticsX = x;
              this.diagnosticsY = y;
            },
            onCopySanitized: (): void => { this.copySanitizedDiagnostics(); }
          }).hitTestBehavior(HitTestMode.Transparent)
        }.width('100%').height('100%').padding({ top: this.sessionChromeInset() })
          .zIndex(260).hitTestBehavior(HitTestMode.Transparent)
      }

      ForEach([this.keyboardEditorEpoch], (editorEpoch: number): void => {
      TextArea({ text: this.keyboardText, controller: this.keyboardController })
        .id('MoonlightKeyboardProxy')
        .width(1).height(1).opacity(0.01)
        .fontColor('#00000000').backgroundColor('#00000000').caretColor('#00000000')
        .border({ width: 0 }).position({ x: this.moonlightImeAnchorX(), y: this.moonlightImeAnchorY() })
        .hitTestBehavior(HitTestMode.Transparent)
        .focusable(true).defaultFocus(false).focusOnTouch(false)
        .enableKeyboardOnFocus(this.keyboardOpen)
        .enablePreviewText(REMOTE_IME_PREVIEW_ENABLED)
        .selectionMenuHidden(true).enterKeyType(EnterKeyType.Send)
        .onKeyPreIme((event: KeyEvent): boolean => editorEpoch === this.keyboardEditorEpoch ? this.handleMoonlightPhysicalKeyPreIme(event) : this.handleRetiredMoonlightEditorKey(event, editorEpoch))
        .onFocus((): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          this.physicalKeyboardProxyFocused = !this.keyboardOpen;
        })
        .onBlur((): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          this.physicalKeyboardProxyFocused = false;
          this.scheduleMoonlightPhysicalKeyboardFocus('proxy-blur');
        })
        .onWillInsert((info: InsertValue): boolean => editorEpoch === this.keyboardEditorEpoch && this.handleMoonlightImeWillInsert(info))
        .onDidInsert((info: InsertValue): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; } this.handleMoonlightImeDidInsert(info); })
        .onWillDelete((info: DeleteValue): boolean => editorEpoch === this.keyboardEditorEpoch && this.handleMoonlightImeWillDelete(info))
        .onDidDelete((info: DeleteValue): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; } this.handleMoonlightImeDidDelete(info); })
        .onTextSelectionChange((start: number, end: number): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          this.handleMoonlightImeSelectionChange(start, end);
        })
        .onEditChange((editing: boolean): void => {
          if (this.keyboardFocusBarrier.stopping()) { return; }
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          if (editing) { this.keyboardImeEditingObserved = true; return; }
          if (this.keyboardOpen && this.keyboardImeEditingObserved &&
              !this.keyboardProgrammaticSelection) {
            this.clearMoonlightKeyboardAutoOpen();
            this.keyboardOpen = false;
            this.remoteTextInput.suppressKeyboard();
            this.keyboardCanvasOffsetY = 0;
            this.keyboardCanvasTransformPending = true;
            this.submitMoonlightCanvasTransform();
            this.restoreMoonlightKeyboardAvoidMode();
            this.flushInput('ime-dismissed');
            this.resetMoonlightImeSession('ime-dismissed');
          }
        })
        .onChange((value: string, previewText?: PreviewText): void => {
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          const previewUnits: number = previewText ? previewText.value.length : 0;
          this.keyboardPreviewUnits = previewUnits;
          if (this.textHelperEditable && shouldAcceptRemoteImeTextChange(this.keyboardImeActive, previewUnits)) {
            this.keyboardText = value;
          }
        })
        .onSubmit((_enterKey: EnterKeyType, event: SubmitEvent): void => {
          if (!this.textHelperEditable) { return; }
          if (editorEpoch !== this.keyboardEditorEpoch) { return; }
          event.keepEditableState();
          this.keyboardCommandQueue.enqueueKeyTaps(
            MOONLIGHT_KEYCODE_ENTER, 1, this.keyboardImeGeneration, 'submit');
          this.scheduleMoonlightImeCommandPump();
        })
      }, (editorEpoch: number): string => editorEpoch.toString())

      if (this.connectStageGateActive() && !this.routeTerminated) {
        Stack() { this.connectStage() }
          .width('100%').height('100%').backgroundColor('rgba(0,0,0,0.30)')
          // Default, not Block: Block would keep the card's own buttons from being pressed too.
          .hitTestBehavior(HitTestMode.Default)
          .zIndex(230)
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
      }
      if (this.keyboardTypeCardVisible) {
        this.keyboardTypePrompt()
      }
    }.id('MoonlightStreamPageRoot')
      .width('100%').height('100%').backgroundColor('#000000')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .bindSheet($$this.showSessionSheet, this.sessionSheet(), {
          onWillAppear: (): void => {
            this.sessionInputOwner.appeared('MoonlightStreamPage:Sheet:showSessionSheet');
          },
        height: SheetSize.FIT_CONTENT,
        width: this.moonlightSessionSheetWidth(),
        preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
        dragBar: false, showClose: this.sheetMode === 'hostScope',
        // 控制中心 and 实体手柄 are session glass like the rail; the other sheets keep the app's own surface.
        backgroundColor: this.sessionGlassSheet() ? this.gt().sheetFill : (this.theme === 'dark' ? this.pal().sheetBg :
          this.pal().sheetBg),
        blurStyle: this.sessionGlassSheet() ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE,
        maskColor: 'rgba(0,0,0,0.12)',
        onWillDismiss: (action: DismissSheetAction): void => {
          action.dismiss();
        },
        onDisappear: (): void => {
          this.sessionInputOwner.disappeared('MoonlightStreamPage:Sheet:showSessionSheet');
          this.onSheetDisappear();
        }
      })
  }
}
