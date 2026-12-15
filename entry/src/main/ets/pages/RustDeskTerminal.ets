import { AppWindowSwitchService } from '../services/AppWindowSwitchService';
/**
 * RustDeskTerminal — the native RustDesk terminal page (N-3, N-4, N-5).
 *
 * A shell on the controlled device over RustDesk's own terminal channel, with no sshd needed. The connection exists
 * only over an encrypted channel whose device identity the ID server vouched for and that matches the first recorded
 * one (plan 4.7); that decision is made natively before any credential is sent. This page only shows the result:
 * the progress, the questions (RustDesk password, 2FA, approval), the Windows account when the device asks for it, the
 * rejection and identity pages, and the xterm surface.
 *
 * It is a separate page and a separate input/output pipeline (RustDeskTerminalSession, RustDeskTerminalModel); the SSH
 * terminal is not touched. It reuses only the xterm renderer (SshXtermSurface) and the SSH key/IME encoders.
 *
 * Not in the first version (not shown at all): SFTP, port forwarding, key install, broadcast, command snippets,
 * session logs, AI, workspaces, continuation, tabs, persistent sessions. Nothing the shell prints or the person types
 * is written to a log, a transcript or a diagnostic.
 */
import { DEBUG } from 'BuildProfile';
import { RUSTDESK_CHANNEL_RELEASE_OPEN } from '../services/ReleaseFeatureSwitches';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ColorMetrics, LengthMetrics, router, window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { isHarmonySystemKeyEvent } from '../services/HarmonySystemKeyPolicy';
import { SshXtermSurface, XtermOutputBuffer } from '../components/SshXtermSurface';
import { VirtualKeyBar } from '../components/VirtualKeyBar';
import { LockGateResult, showLockGate, lockGateErrorMessage } from '../components/LockGate';
import { Palette, AppTheme, AppMotion, themePalette } from '../common/Theme';
import { appUiButtonFill, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation } from '../common/AppTokens';
import { AppToastKind, appChoose, appConfirm, appToast } from '../components/ui/AppFeedback';
import { AppButton, AppButtonKind } from '../components/ui/AppButton';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { AccountSessionLease } from '../services/AccountScopePolicy';
import { CloudStore } from '../services/CloudStore';
import { RemoteSessionTransitionGate } from '../services/RemoteSessionTransitionGate';
import { requestCryptoUnlock } from '../services/CryptoUnlockCoordinator';
import { ExtensionLoader } from '../services/ExtensionLoader';
import { HostSyncService } from '../services/HostSyncService';
import { ensureSystemPasteboardReadAccess } from '../services/ClipboardBridgeService';
import { ClipboardReadAccessDecision } from '../services/ClipboardSyncPolicy';
import { RemoteHost } from '../model/RemoteHost';
import {
  RemoteSessionWindowRecord,
  RemoteSessionWindowCoordinator, RemoteSessionWindowPageOwner
} from '../services/RemoteSessionWindowCoordinator';
import { remoteSessionWindowIdFromParams } from '../services/RemoteSessionWindowPolicy';
import { SshTerminalCaretSnapshot } from '../services/SshTerminalCaretPolicy';
import {
  SshEncodedKey,
  consumeSshImeDidDelete,
  consumeSshImeDidInsert,
  createSshImeCallbackState,
  encodeSoftDelete,
  encodeTextInput,
  inspectSshImeChange,
  normalizeSshKeyCode,
  recordSshImeWillDelete,
  recordSshImeWillInsert,
  resetSshImeShadow,
  sshImeShouldCommitDirectAscii,
  sshImeInsertIsLineBreak,
  sshTerminalEnterIsDuplicate,
  sshImeShouldResetEditorAfterDelete,
  SshImeCallbackState,
  sshClipboardShortcut,
  SshClipboardShortcut,
  SshClipboardShortcutKey
} from '../services/SshTerminalInputPolicy';
import { SshSettingsService } from '../services/SshSettingsService';
import { SshTerminalAppearance, normalizeSshTerminalLineSpacing } from '../services/SshSettingsPolicy';
import { SshTerminalProfileStore } from '../services/ssh/profile/SshTerminalProfileStore';
import {
  SshTerminalResolvedProfile,
  defaultSshTerminalResolvedProfile
} from '../services/ssh/profile/SshTerminalProfilePolicy';
import { RustDeskTerminalBackgroundTaskService } from '../services/rustdeskterminal/RustDeskTerminalBackgroundTaskService';
import { RustDeskTerminalBackgroundAction, decideRustDeskTerminalBackgroundAction } from '../services/rustdeskterminal/RustDeskTerminalBackgroundPolicy';
import {
  SshTerminalSearchOptions,
  SshTerminalSearchResult,
  createSshTerminalSearchRequest,
  defaultSshTerminalSearchOptions,
  encodeSshTerminalSearchRequest,
  sshTerminalSearchResultLabel,
  validateSshTerminalSearchQuery
} from '../services/ssh/search/SshTerminalSearchPolicy';
import { RustDeskTunnelHostService, RustDeskTunnelLinkService } from '../services/rustdesktunnel/RustDeskTunnelHostService';
import { RustDeskTunnelLinkedDevice, rustDeskTunnelDeviceRouteKey } from '../services/rustdesktunnel/RustDeskTunnelHostPolicy';
import { RustDeskTunnelSecrets } from '../services/rustdesktunnel/RustDeskTunnelSecretSource';
import { requestRustDeskSshFromSession } from '../services/rustdesktunnel/RustDeskTunnelSessionEntry';
import { RustDeskTerminalHandoff } from '../services/rustdeskterminal/RustDeskTerminalHandoff';
import {
  RUSTDESK_TERMINAL_LAUNCH_PARAM, RustDeskTerminalLaunchService, RustDeskTerminalLaunchTarget,
  captureRustDeskTerminalTarget, rustDeskTerminalLaunchId
} from '../services/rustdeskterminal/RustDeskTerminalLaunch';
import { RustDeskTerminalIdentityService } from '../services/rustdeskterminal/RustDeskTerminalIdentityService';
import {
  RUSTDESK_TERMINAL_AUTH_APPROVAL,
  RUSTDESK_TERMINAL_AUTH_TWO_FACTOR,
  RUSTDESK_TERMINAL_BADGE_EXPLANATION,
  RUSTDESK_TERMINAL_FIRST_USE_BODY,
  RUSTDESK_TERMINAL_FIRST_USE_TITLE,
  RUSTDESK_TERMINAL_OS_ACCOUNT_NOTE,
  RustDeskTerminalAction,
  RustDeskTerminalDeviceKey,
  RustDeskTerminalErrorView,
  RustDeskTerminalOsAccount,
  RustDeskTerminalPinInput,
  RustDeskTerminalPromptView,
  RustDeskTerminalRefusalReason,
  buildRustDeskTerminalOpenConfig,
  rustDeskTerminalApprovalSecondsLeft,
  rustDeskTerminalBadge,
  rustDeskTerminalDeviceKey,
  rustDeskTerminalDisplayBanner,
  rustDeskTerminalDisplayPhase,
  rustDeskTerminalErrorNameOf,
  rustDeskTerminalErrorView,
  rustDeskTerminalFingerprint,
  rustDeskTerminalOffered,
  rustDeskTerminalOsAccountValid,
  rustDeskTerminalPinInput,
  rustDeskTerminalPrejudge,
  rustDeskTerminalPromptAnswer,
  rustDeskTerminalPromptView,
  rustDeskTerminalProgressTitle,
  rustDeskTerminalRejection
} from '../services/rustdeskterminal/RustDeskTerminalPolicy';
import {
  RustDeskTerminalKeyMode,
  RustDeskTerminalModifierLocks,
  RustDeskTerminalPendingPrompt,
  RustDeskTerminalState,
  RustDeskTerminalWriteResult,
  rustDeskTerminalEncodeHardwareKey,
  rustDeskTerminalFullScreenProgram,
  rustDeskTerminalKeyBarSequence,
  rustDeskTerminalKeyModeOf,
  rustDeskTerminalShouldShowFirstUseHint,
  sendRustDeskTerminalPaste
} from '../services/rustdeskterminal/RustDeskTerminalModel';
import { RustDeskTerminalPinRead } from '../services/rustdeskterminal/RustDeskTerminalPinStore';
import { RustDeskTerminalListener, RustDeskTerminalSession } from '../services/rustdeskterminal/RustDeskTerminalSession';
import { RustDeskTerminalSessionHost } from '../services/rustdeskterminal/RustDeskTerminalSessionHost';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tr } from '../services/i18n/I18nService';

const DOMAIN: number = 0x0001;
const TAG: string = 'RustDeskTerminalPage';
/** The surface normally reports ready within a second; this bounds the wait so a broken web view cannot hang the connect. */
const SURFACE_READY_WAIT_MS: number = 3000;

// The terminal is always dark, whatever the app theme (as the SSH terminal is): its bars, banners and full-page
// states use these fixed colours. The dialogs over it follow the theme palette.
/** The dim behind the terminal's own dialogs: fixed, like the page, so it does not follow the app theme. */
const TERM_SCRIM: string = 'rgba(0,0,0,0.55)';
const TERM_PAGE_BG: string = '#0D0F14';
const TERM_BAR_BG: string = '#161A23';
const TERM_INK: string = '#E8EBF5';
const TERM_INK2: string = '#B4BACB';
const TERM_INK3: string = '#8A92A8';
const TERM_WHITE: string = '#FFFFFF';
const TERM_BANNER_BG: string = '#2A2D3A';
const TERM_KEY_BG: string = '#3A4050';
const TERM_KEY_SOFT: string = 'rgba(255,255,255,0.16)';
const TERM_FIELD_BG: string = '#242A38';
const TERM_FIELD_HINT: string = '#7F889E';
const TERM_PANEL_BG: string = '#252936';
const TERM_OK_INK: string = '#7BE09B';
const TERM_OK_BG: string = '#143A24';
const TERM_OK_BG_LIT: string = '#1B4A2E';
const TERM_WARN_INK: string = '#FFD27A';
const TERM_ENDED_INK: string = '#F0B050';
const TERM_WARN_BG: string = '#3A2A10';
const TERM_ALERT_INK: string = '#FF7A80';
/** Hover and press on the dark bars: white overlays, since the bars do not follow the theme. */
const TERM_HOVER: string = 'rgba(255,255,255,0.08)';
const TERM_PRESSED: string = 'rgba(255,255,255,0.14)';
/** The search field keeps its 36vp height (no control size within 2vp). */
const TERM_SEARCH_HEIGHT: number = 36;

interface RustDeskTerminalHandoffSource {
  lease: AccountSessionLease;
  hostId: string;
  deviceRouteKey: string;
}

@Entry
@Component
struct RustDeskTerminal {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  /** The ability went to the background (Home, lock): a live terminal is kept by a background member (plan 4.6). */
  @StorageProp('remoteDesktopBgFlag') @Watch('onAbilityBackgroundChange') appBackgroundSignal: boolean = false;
  @LocalStorageLink('sessionWindowBackground') @Watch('onAbilityBackgroundChange') sessionWindowBackground: boolean = false;

  // ---- what the page shows (copies of the session state; replaced on every change so ArkUI notices) ----
  @State phase: string = 'preparing';
  @State step: string = 'device';
  @State prompt: RustDeskTerminalPendingPrompt | null = null;
  @State errorView: RustDeskTerminalErrorView | null = null;
  @State bannerHeadline: string = '';
  @State bannerDetail: string = '';
  @State notice: string = '';
  /** The identity could not be recorded although the shell runs; shown until the terminal ends (N3). */
  @State pinNotice: string = '';
  /** When the 'approval' step began, for its countdown (0 outside it). */
  @State approvalSince: number = 0;
  @State encrypted: boolean = false;
  @State verified: boolean = false;
  @State identityKey: string = '';
  @State recordedKey: string = '';
  @State deviceLabel: string = '';

  // ---- dialogs ----
  @State promptText: string = '';
  @State promptNow: number = 0;
  @State showOsDialog: boolean = false;
  @State osUser: string = '';
  @State osPassword: string = '';
  /** The 关闭终端？ confirmation is up: a second back press does not stack another. */
  private closeConfirmOpen: boolean = false;
  /** The top-bar control under the pointer and the one being pressed ('back', 'menu'). */
  @State chromeHover: string = '';
  @State chromePress: string = '';
  /** The menu row a finger is on. */
  @State menuPress: string = '';
  @State showBadgeInfo: boolean = false;
  @State showGuide: boolean = false;
  @State showMenu: boolean = false;

  // ---- terminal ----
  @State outputSequence: number = 0;
  @State shellGeneration: number = 1;
  @State termCols: number = 80;
  @State termRows: number = 24;
  @State fontSizePx: number = 14;
  @State viewW: number = 0;
  @State viewH: number = 0;
  @State copiedText: string = '';
  @State kbInput: string = '';
  @State focusRequest: number = 0;
  @State copyAllRequest: number = 0;
  @State ctrlActive: boolean = false;
  @State altActive: boolean = false;
  @State shiftActive: boolean = false;
  @State selectMode: boolean = false;
  @State hasSelection: boolean = false;
  @State copyRequest: number = 0;
  @State profile: SshTerminalResolvedProfile = defaultSshTerminalResolvedProfile();
  @State searchVisible: boolean = false;
  @State searchQuery: string = '';
  @State searchPayload: string = '';
  @State searchLabel: string = '';
  @State searchClearRequest: number = 0;
  @State fatalKeyboard: boolean = false;

  private readonly kbCtrl: TextInputController = new TextInputController();
  private outputBuffer: XtermOutputBuffer = new XtermOutputBuffer((): void => { this.onOutputOverflow(); });
  private session: RustDeskTerminalSession | null = null;
  /** RDK-04: this page as a view of RustDeskTerminalSessionHost. */
  private readonly hostViewer: number = RustDeskTerminalSessionHost.getInstance().newViewer();
  private pageShown: boolean = true;
  private hostId: string = '';
  private terminalLaunch: RustDeskTerminalLaunchTarget | null = null;
  private terminalHostLockPassed: boolean = false;
  private sessionWindowId: string = '';
  private terminalWindowRecord: RemoteSessionWindowRecord | null = null;
  private terminalWindowOwner: RemoteSessionWindowPageOwner | null = null;
  private pageActive: boolean = false;
  private terminalHandoffAccount: AccountSessionLease | null = null;
  private terminalHandoffBarrier: () => boolean = (): boolean => false;
  @State private terminalHandoffVisibility: number = 0;
  private surfaceReady: boolean = false;
  private connectPending: boolean = false;
  private connectGeneration: number = 0;
  private connectCount: number = 0;
  private firstUseHintShown: boolean = false;
  private readyTimer: number = -1;
  private promptTimer: number = -1;
  private searchSequence: number = 0;
  private keyMode: RustDeskTerminalKeyMode = new RustDeskTerminalKeyMode();
  private backgroundTracked: number = 0;
  private profileStore: SshTerminalProfileStore = new SshTerminalProfileStore();
  private imeState: SshImeCallbackState = createSshImeCallbackState();
  private imeDirectInsertRejected: boolean = false;
  private lastImeEnterAt: number = 0;
  private lastImeEnterSource: string = '';
  private pendingOsAccount: RustDeskTerminalOsAccount | null = null;
  /** The page ended the terminal because it fell behind the output; later native events must not undo that (N4). */
  private pageOverflowEnded: boolean = false;
  /** The size the open was made with; a resize during the connect is sent once the shell runs (N5). */
  private openedRows: number = 0;
  private openedCols: number = 0;
  private deviceKey: RustDeskTerminalDeviceKey | null = null;
  private lastDevice: RustDeskTunnelLinkedDevice | null = null;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private topSafeHeightVp(): number {
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  private narrow(): boolean { return this.breakpoint === 'sm'; }

  // ===========================================================================
  // Lifecycle
  // ===========================================================================

  aboutToAppear(): void {
    this.pageActive = true;
    this.terminalHandoffVisibility++;
    this.terminalHandoffAccount = CloudStore.getInstance().currentAccountLease();
    this.terminalHandoffBarrier = RustDeskTerminalHandoff.getInstance().captureBarrier();
    const pageContext = this.getUIContext();
    const params: Record<string, Object> = RemoteSessionWindowCoordinator.getInstance().paramsForWindowPage(
      'pages/RustDeskTerminal', pageContext.getRouter().getParams(), pageContext.getSharedLocalStorage());
    this.hostId = typeof params['hostId'] === 'string' ? (params['hostId'] as string).trim() : '';
    if (!this.bindIndependentWindow(params)) { this.rejectTerminalLaunch(); return; }
    const launchClaim = this.terminalWindowRecord !== null ? this.terminalWindowRecord.rustDeskTerminalLaunch ?? null :
      RustDeskTerminalLaunchService.getInstance().take(rustDeskTerminalLaunchId(params), this.hostId);
    const requiresClaim: boolean = this.terminalWindowRecord !== null ||
      params[RUSTDESK_TERMINAL_LAUNCH_PARAM] !== undefined || params['authenticated'] === true;
    this.terminalLaunch = requiresClaim ? launchClaim : captureRustDeskTerminalTarget(this.hostId);
    const host: RemoteHost | null = this.terminalLaunch?.currentHost() ?? null;
    if (host === null || this.terminalLaunch === null || this.terminalLaunch.hostId !== this.hostId) {
      this.rejectTerminalLaunch(); return;
    }
    this.terminalHostLockPassed = launchClaim !== null;
    this.loadTerminalHostAppearance(host);
    // A locked host shows a kept shell only after its lock gate passed (D19); otherwise the usual open asks first.
    if ((!host.locked || this.terminalHostLockPassed) && this.attachHostedTerminal()) { return; }
    this.readyTimer = setTimeout((): void => {
      this.readyTimer = -1;
      this.surfaceReady = true;
      this.startIfPending();
    }, SURFACE_READY_WAIT_MS);
    void this.prepareAndConnect();
  }

  private loadTerminalHostAppearance(host: RemoteHost | null): void {
    this.deviceLabel = host === null ? '' : host.label;
    this.loadAppearance();
  }

  aboutToDisappear(): void {
    this.pageActive = false;
    this.stopBackgroundMember();
    this.terminalHandoffAccount = null;
    this.terminalHandoffVisibility++;
    this.connectGeneration++;
    this.connectPending = false;
    if (this.readyTimer >= 0) { clearTimeout(this.readyTimer); this.readyTimer = -1; }
    this.stopPromptTimer();
    this.clearSecretsInMemory();
    this.detachOrCloseHostedTerminal();
  }

  /**
   * RDK-04: the page went away without closing. A running shell stays with RustDeskTerminalSessionHost (its output is
   * kept) and the next page for this host attaches to it; anything not running is closed as before.
   */
  private detachOrCloseHostedTerminal(): void {
    const session: RustDeskTerminalSession | null = this.session;
    if (session === null) { return; }
    const terminalHost: RustDeskTerminalSessionHost = RustDeskTerminalSessionHost.getInstance();
    if (terminalHost.hosted(this.hostId) === session && session.isLive() && session.state().phase === 'running' &&
      !this.pageOverflowEnded) {
      terminalHost.detach(this.hostId);
      return;
    }
    if (terminalHost.hosted(this.hostId) === session) { terminalHost.close(this.hostId); }
    else { session.close(); }
  }

  /** RDK-04: a shell this host kept after its page went away: show it again with its whole kept output. */
  private attachHostedTerminal(): boolean {
    const kept = RustDeskTerminalSessionHost.getInstance().hosted(this.hostId);
    // Only a shell no other page shows is taken over.
    if (kept === null || !kept.isLive() || RustDeskTerminalSessionHost.getInstance().attached(this.hostId)) {
      return false;
    }
    const generation: number = ++this.connectGeneration;
    const hosted = RustDeskTerminalSessionHost.getInstance().attach(this.hostId, {
      onState: (state: RustDeskTerminalState): void => { this.applyState(state, generation); },
      onOutput: (text: string): void => { this.deliverOutput(text, generation); }
    }, this.hostViewer, (): boolean => this.reopenFromHost());
    if (hosted === null) { return false; }
    this.session = hosted as RustDeskTerminalSession;
    this.surfaceReady = true;
    return true;
  }

  /** The host's retry for this page: a new shell through the usual gates. */
  private reopenFromHost(): boolean {
    if (!this.pageActive) { return false; }
    this.connectPending = true;
    void this.prepareAndConnect();
    return true;
  }

  onPageShow(): void {
    this.pageShown = true;
  }

  onPageHide(): void {
    this.pageShown = false;
    this.terminalHandoffVisibility++;
  }

  onBackPress(): boolean {
    this.requestLeave();
    return true;
  }

  /** PC: this page is the content of an independent session window. Closing the window closes the terminal. */
  private bindIndependentWindow(params: Record<string, Object>): boolean {
    const id: string = remoteSessionWindowIdFromParams(params);
    if (id.length === 0) { return params['sessionWindowId'] === undefined; }
    const windows = RemoteSessionWindowCoordinator.getInstance();
    const record: RemoteSessionWindowRecord | null = windows.resolve(id);
    if (record === null || record.state === 'closing' || record.request.target !== 'rustdesk_terminal' ||
      record.request.hostId !== this.hostId) { return false; }
    this.sessionWindowId = id;
    this.terminalWindowRecord = record;
    const owner: RemoteSessionWindowPageOwner = {
      retireForRestore: (): Promise<boolean> => Promise.resolve(this.retainTerminalWindow(record)),
      close: (): Promise<void> => {
        this.closeSession();
        return Promise.resolve();
      }
    };
    if (!windows.registerPageOwner(id, owner)) { return false; }
    this.terminalWindowOwner = owner;
    return true;
  }

  private retainTerminalWindow(record: RemoteSessionWindowRecord): boolean {
    const session = this.session;
    if (record !== this.terminalWindowRecord || record.state === 'closing' ||
      record.pageOwner !== this.terminalWindowOwner) { return false; }
    if (session !== null && session.isLive() && session.state().phase === 'running' &&
      session.connectionTarget()?.ownerCurrent() === true) {
      // RDK-04: the running shell stays with RustDeskTerminalSessionHost when this page goes away (aboutToDisappear);
      // the window's next page attaches to it.
      this.connectGeneration++;
      this.connectPending = false;
    } else {
      this.closeSession();
    }
    return true;
  }

  private closeSession(): void {
    this.connectPending = false;
    this.connectGeneration++;
    if (this.readyTimer >= 0) { clearTimeout(this.readyTimer); this.readyTimer = -1; }
    this.clearSecretsInMemory();
    this.stopBackgroundMember();
    if (this.session !== null) { this.session.close(); }
    // RDK-04: a closed shell is not kept; this page still receives its last events.
    RustDeskTerminalSessionHost.getInstance().forget(this.hostId, this.session);
  }

  // ===========================================================================
  // Connect
  // ===========================================================================

  private startIfPending(): void {
    if (this.connectPending && this.surfaceReady && this.pageActive) {
      this.connectPending = false;
      void this.connect();
    }
  }

  private terminalLaunchHost(generation: number): RemoteHost | null {
    if (generation !== this.connectGeneration || !this.pageActive || !this.pageShown) {
      return null;
    }
    const record: RemoteSessionWindowRecord | null = this.terminalWindowRecord;
    if (record !== null && (record.state === 'closing' ||
      RemoteSessionWindowCoordinator.getInstance().resolve(record.id) !== record ||
      record.pageOwner !== this.terminalWindowOwner || record.pageOwnerRetired)) { return null; }
    const target: RustDeskTerminalLaunchTarget | null = this.terminalLaunch;
    return target !== null && target.hostId === this.hostId ? target.currentHost() : null;
  }

  private rejectTerminalLaunch(): void {
    this.connectPending = false;
    this.showError(rustDeskTerminalErrorView('cancelled', '', 0, false));
  }

  /** Everything before the network: the gates the page can check, the lock gate, the unlock, the pin. */
  private async prepareAndConnect(): Promise<void> {
    const generation: number = ++this.connectGeneration;
    this.connectPending = false;
    this.phase = 'preparing';
    this.errorView = null;
    if (!rustDeskTerminalOffered(DEBUG || RUSTDESK_CHANNEL_RELEASE_OPEN, ExtensionLoader.getInstance().rustDeskChannelCapabilities().effectiveMask)) {
      this.showError(rustDeskTerminalErrorView('channel_unavailable', '', 0, false));
      return;
    }
    const target = this.terminalLaunch;
    const host = this.terminalLaunchHost(generation);
    if (host === null || target === null) { this.rejectTerminalLaunch(); return; }
    // D19: the host list already passed the lock gate; a page opened any other way asks itself.
    if (host.locked && !this.terminalHostLockPassed) {
      const gate: LockGateResult = await showLockGate(host.label, 'biometric');
      if (generation !== this.connectGeneration || !this.pageActive) { return; }
      if (this.terminalLaunchHost(generation) === null) { this.rejectTerminalLaunch(); return; }
      if (!gate.ok) {
        const message: string = lockGateErrorMessage(gate);
        if (message !== '') { appToast(message, AppToastKind.ERROR); }
        this.leave();
        return;
      }
      this.terminalHostLockPassed = true;
      // RDK-04: the gate passed; a shell kept for this host is shown instead of opening another.
      if (this.attachHostedTerminal()) { return; }
    }
    const device: RustDeskTunnelLinkedDevice | null = new RustDeskTunnelLinkService().resolve(target.lease.ownerScopeId, host.id);
    if (device === null) {
      this.showError(rustDeskTerminalErrorView('peer_unavailable', '', 0, false));
      return;
    }
    this.lastDevice = device;
    const refusal: RustDeskTerminalRefusalReason | null = rustDeskTerminalPrejudge(device);
    if (refusal !== null) {
      // No network, no credential: the page's own check spares the wait; the native layer would refuse as well.
      this.showError(rustDeskTerminalRejection(refusal));
      return;
    }
    // C4: a locked master password is unlocked with the one-step prompt before the saved RustDesk password is needed.
    if (RustDeskTunnelHostService.getInstance().secretAccess() === 'locked' &&
      (host.password.length > 0 || host.passwordConfigured)) {
      await requestCryptoUnlock(this.getUIContext(), getContext(this) as common.Context, t('rustdesk.rustdeskterminal.9bb5fc', undefined, '解锁后使用已保存的 RustDesk 密码', this.i18nRevision));
      if (generation !== this.connectGeneration || !this.pageActive) { return; }
      if (this.terminalLaunchHost(generation) === null) { this.rejectTerminalLaunch(); return; }
    }
    this.connectPending = true;
    this.startIfPending();
  }

  /** The open itself. The pin is read right before, so what the native layer compares is what is recorded now. */
  private async connect(): Promise<void> {
    const generation: number = this.connectGeneration;
    const target = this.terminalLaunch;
    const host = this.terminalLaunchHost(generation);
    if (host === null || target === null || (host.locked && !this.terminalHostLockPassed)) {
      this.rejectTerminalLaunch(); return;
    }
    const links = new RustDeskTunnelLinkService();
    const device = links.resolve(target.lease.ownerScopeId, host.id);
    const key: RustDeskTerminalDeviceKey | null = device === null ? null : rustDeskTerminalDeviceKey(device);
    if (device === null || key === null || this.terminalLaunchHost(generation) === null) {
      this.rejectTerminalLaunch(); return;
    }
    const refusal: RustDeskTerminalRefusalReason | null = rustDeskTerminalPrejudge(device);
    if (refusal !== null) { this.showError(rustDeskTerminalRejection(refusal)); return; }
    const secrets: RustDeskTunnelSecrets | null = links.linkedSecrets(target.lease.ownerScopeId, host.id);
    if (secrets === null) {
      // The relay key cannot be read now (locked or in conflict): say so, do not connect with a blank key.
      this.showError(rustDeskTerminalErrorView('secrets_unreadable', '', 0, false));
      return;
    }
    if (this.terminalLaunchHost(generation) === null) {
      secrets.password = ''; secrets.serverKey = ''; secrets.token = '';
      this.rejectTerminalLaunch(); return;
    }
    const pin: RustDeskTerminalPinRead = CloudStore.getInstance().readRustDeskTerminalPin(key.source, key.peerId);
    const pinInput: RustDeskTerminalPinInput = rustDeskTerminalPinInput(pin.status, pin.key);
    this.recordedKey = pin.status === 'pinned' ? pin.key : '';
    this.lastDevice = device;
    this.deviceKey = key;

    // The first shell uses the document the surface already loaded; a new shell gets a clean one.
    if (this.connectCount > 0) {
      this.outputBuffer = new XtermOutputBuffer((): void => { this.onOutputOverflow(); });
      this.shellGeneration = this.shellGeneration + 1;
    }
    this.connectCount++;
    this.keyMode = new RustDeskTerminalKeyMode();
    this.selectMode = false;
    this.hasSelection = false;
    this.bannerHeadline = '';
    this.bannerDetail = '';
    this.notice = '';
    this.pinNotice = '';
    this.approvalSince = 0;
    this.pageOverflowEnded = false;
    this.openedRows = this.termRows;
    this.openedCols = this.termCols;
    this.encrypted = false;
    this.verified = false;
    this.identityKey = '';
    this.prompt = null;
    const listener: RustDeskTerminalListener = {
      onState: (state: RustDeskTerminalState): void => { this.applyState(state, generation); },
      onOutput: (text: string): void => { this.deliverOutput(text, generation); }
    };
    const account: RustDeskTerminalOsAccount | null = this.pendingOsAccount;
    this.pendingOsAccount = null;
    const config = buildRustDeskTerminalOpenConfig(device, secrets, pinInput, this.termRows, this.termCols, true, account);
    try {
      if (this.terminalLaunchHost(generation) === null) { this.rejectTerminalLaunch(); return; }
      const session: RustDeskTerminalSession = new RustDeskTerminalSession(listener, key.source, key.peerId, pinInput.state,
        rustDeskTunnelDeviceRouteKey(device), target);
      this.session = session;
      this.phase = 'connecting';
      this.step = 'device';
      // RDK-04: the host owns the terminal; this page is its view (a refused scope leaves it page-owned as before).
      RustDeskTerminalSessionHost.getInstance().adopt(this.hostId,
        { ownerScopeId: target.lease.ownerScopeId, generation: target.lease.generation }, session, listener,
        this.hostViewer, (): boolean => this.reopenFromHost());
      session.open(config);
    } finally {
      secrets.password = ''; secrets.serverKey = ''; secrets.token = '';
      config.password = ''; config.serverKey = ''; config.token = ''; config.osUser = ''; config.osPassword = '';
      if (account !== null) { account.username = ''; account.password = ''; }
      this.clearSecretsInMemory();
    }
  }

  private clearSecretsInMemory(): void {
    this.promptText = '';
    this.osPassword = '';
    this.pendingOsAccount = null;
  }

  private applyState(state: RustDeskTerminalState, generation: number): void {
    if (generation !== this.connectGeneration || !this.pageActive) { return; }
    const wasRunning: boolean = this.phase === 'running';
    if (this.pageOverflowEnded) {
      // N4: the page ended this terminal itself; the native `ended` that follows is a plain close with no banner of its
      // own, and no later event may bring the page back to a live phase.
      this.phase = rustDeskTerminalDisplayPhase(true, state.phase);
      const shown = rustDeskTerminalDisplayBanner(true, state.banner);
      this.bannerHeadline = shown === null ? '' : shown.headline;
      this.bannerDetail = shown === null ? '' : shown.detail;
      this.prompt = null;
      this.stopPromptTimer();
      this.stopBackgroundMember();
      return;
    }
    this.phase = rustDeskTerminalDisplayPhase(this.pageOverflowEnded, state.phase);
    this.step = state.step;
    this.prompt = state.prompt === null ? null : state.prompt;
    this.errorView = state.error;
    this.encrypted = state.encrypted;
    this.verified = state.verified;
    this.identityKey = state.identityKey;
    this.notice = state.notice;
    this.pinNotice = state.pinNotice;
    if (state.phase === 'failed' && state.error !== null && state.error.kind === 'identity_changed' && this.recordedKey === '') {
      // A first-use record found a different key already on record: show that record next to what this connection saw.
      const key: RustDeskTerminalDeviceKey | null = this.deviceKey;
      if (key !== null && this.terminalLaunch?.ownerCurrent() === true) {
        const pin: RustDeskTerminalPinRead = CloudStore.getInstance().readRustDeskTerminalPin(key.source, key.peerId);
        this.recordedKey = pin.status === 'pinned' ? pin.key : '';
      }
    }
    this.bannerHeadline = state.banner === null ? '' : state.banner.headline;
    this.bannerDetail = state.banner === null ? '' : state.banner.detail;
    // The approval wait starts when the request went out (progress step), not when the question was asked (N1).
    if (state.phase === 'connecting' && state.step === 'approval') {
      if (this.approvalSince === 0) { this.approvalSince = Date.now(); }
    } else {
      this.approvalSince = 0;
    }
    if (state.prompt !== null || this.approvalSince > 0) { this.startPromptTimer(); } else { this.stopPromptTimer(); }
    if (state.phase !== 'running') { this.stopBackgroundMember(); }
    if (state.phase === 'running') {
      this.requestFocus();
      this.onAbilityBackgroundChange();
      // A resize that arrived while connecting was dropped by the session; the shell gets the current size once (N5).
      if (!wasRunning && this.session !== null && (this.termRows !== this.openedRows || this.termCols !== this.openedCols)) {
        this.openedRows = this.termRows;
        this.openedCols = this.termCols;
        this.session.resize(this.termRows, this.termCols);
      }
      // The first terminal on a device (its identity was just recorded) says whose shell this is, once.
      if (rustDeskTerminalShouldShowFirstUseHint(state, this.firstUseHintShown)) {
        this.firstUseHintShown = true;
        void appChoose(RUSTDESK_TERMINAL_FIRST_USE_TITLE, RUSTDESK_TERMINAL_FIRST_USE_BODY,
          [{ label: t('rustdesk.rustdeskterminal.cb63c6', undefined, '知道了', this.i18nRevision), primary: true }]);
      }
    }
    if (state.phase === 'failed' && state.error !== null && state.error.kind === 'os_account') {
      // The device asked for (or rejected) a Windows account: ask for it now, once, without a detour.
      this.showOsDialog = true;
    }
  }

  private deliverOutput(text: string, generation: number): void {
    if (generation !== this.connectGeneration || !this.pageActive) { return; }
    if (!this.outputBuffer.enqueue(text)) { return; }
    this.outputSequence = this.outputSequence + 1;
  }

  /** The renderer fell behind: end the terminal rather than lose output (plan 4.8, RN13). */
  private onOutputOverflow(): void {
    this.pageOverflowEnded = true;
    this.bannerHeadline = t('rustdesk.rustdeskterminal.8b1d92', undefined, '终端输出过快', this.i18nRevision);
    this.bannerDetail = t('rustdesk.rustdeskterminal.aa18f9', undefined, ' · 为避免丢失内容，连接已终止', this.i18nRevision);
    this.phase = 'ended';
    if (this.session !== null) { this.session.close(); }
  }

  private showError(view: RustDeskTerminalErrorView): void {
    // A Windows account typed for this attempt must not outlive an attempt that ended before it was used (N6).
    this.clearSecretsInMemory();
    this.errorView = view;
    this.phase = 'failed';
    this.prompt = null;
  }

  // ===========================================================================
  // Actions
  // ===========================================================================

  private requestLeave(): void {
    if (this.phase === 'running') {
      void this.confirmClose();
      return;
    }
    this.leave();
  }

  /** 关闭终端？: only 关闭 leaves; 取消, back and a tap outside keep the terminal. */
  private async confirmClose(): Promise<void> {
    if (this.closeConfirmOpen) { return; }
    this.closeConfirmOpen = true;
    const confirmed: boolean = await appConfirm({
      title: t('rustdesk.rustdeskterminal.51b74e', undefined, '关闭终端？', this.i18nRevision),
      message: t('rustdesk.rustdeskterminal.fb5e40', undefined, '关闭后这个 shell 和其中运行的程序会结束。', this.i18nRevision),
      confirmLabel: t('rustdesk.shared.6c14bd', undefined, '关闭', this.i18nRevision),
      destructive: true,
      // The terminal can run in its own PC window: ask there, not in whichever window has focus.
      uiContext: this.getUIContext()
    });
    this.closeConfirmOpen = false;
    if (confirmed) { this.leave(); }
  }

  private leave(): void {
    this.clearSecretsInMemory();
    this.closeSession();
    this.pageActive = false;
    void router.back();
  }

  private captureTerminalHandoff(generation: number, visibility: number): RustDeskTerminalHandoffSource | null {
    const lease = this.terminalHandoffAccount;
    if (lease === null || !this.pageActive || !this.pageShown || this.inBackground() ||
      this.connectGeneration !== generation ||
      visibility !== this.terminalHandoffVisibility || !this.terminalHandoffBarrier() ||
      !CloudStore.getInstance().isLeaseCurrent(lease) || !RemoteSessionTransitionGate.getInstance().newSessionAllowed()) {
      return null;
    }
    if (this.sessionWindowId !== '' && !AppWindowSwitchService.getInstance().isSessionWindowFocused(this.sessionWindowId)) {
      return null;
    }
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    if (scope.ownerScopeId.trim() !== lease.ownerScopeId || scope.generation !== lease.generation) { return null; }
    const host = HostSyncService.getInstance().getHost(this.hostId);
    if (host === undefined || host.protocol !== 'rustdesk' || host.userId !== lease.ownerScopeId) { return null; }
    const deviceRouteKey = this.lastDevice === null ? this.session?.deviceRouteKey() ?? '' :
      rustDeskTunnelDeviceRouteKey(this.lastDevice);
    const device = RustDeskTunnelHostService.getInstance().linkedDeviceForHost(this.hostId);
    if (deviceRouteKey === '' || rustDeskTunnelDeviceRouteKey(device) !== deviceRouteKey) { return null; }
    return { lease: lease, hostId: this.hostId, deviceRouteKey: deviceRouteKey };
  }

  private handoffTo(intent: 'terminal' | 'identity', generation: number, visibility: number): void {
    const source = this.captureTerminalHandoff(generation, visibility);
    if (source !== null && RustDeskTerminalHandoff.getInstance().put(source.lease.ownerScopeId,
      source.lease.generation, source.hostId, intent, source.deviceRouteKey)) {
      this.leave();
    }
  }

  private async onAction(action: RustDeskTerminalAction, generation: number, visibility: number): Promise<void> {
    if (action === 'back') {
      this.leave();
    } else if (action === 'retry' || action === 'new_shell' || action === 'enter_password') {
      if (RustDeskTerminalSessionHost.getInstance().retry(this.hostId)) { return; }
      this.connectPending = true;
      await this.prepareAndConnect();
    } else if (action === 'use_ssh') {
      const source = this.captureTerminalHandoff(generation, visibility);
      if (source !== null && requestRustDeskSshFromSession(source.hostId, source.lease, source.deviceRouteKey)) { this.leave(); }
    } else if (action === 'learn_more') {
      this.showGuide = true;
    } else if (action === 'manage_trust') {
      this.handoffTo('identity', generation, visibility);
    } else if (action === 'unlock') {
      await requestCryptoUnlock(this.getUIContext(), getContext(this) as common.Context, t('rustdesk.rustdeskterminal.dec031', undefined, '解锁后读取设备身份记录', this.i18nRevision));
      this.connectPending = true;
      await this.prepareAndConnect();
    } else if (action === 'enter_os_account') {
      this.showOsDialog = true;
    }
  }

  private submitPrompt(): void {
    const session: RustDeskTerminalSession | null = this.session;
    if (session === null || this.prompt === null) { return; }
    const typed: string = this.promptText;
    if (rustDeskTerminalPromptAnswer(this.prompt.kind, typed) === null) { return; }
    session.submitPrompt(typed);
    this.promptText = '';
  }

  private cancelPrompt(): void {
    this.promptText = '';
    this.prompt = null;
    this.closeSession();
    this.leave();
  }

  private submitOsAccount(): void {
    if (!rustDeskTerminalOsAccountValid(this.osUser, this.osPassword)) { return; }
    const account: RustDeskTerminalOsAccount = new RustDeskTerminalOsAccount();
    account.username = this.osUser;
    account.password = this.osPassword;
    // Used for this one connection and then forgotten; never stored, never logged.
    this.pendingOsAccount = account;
    this.osUser = '';
    this.osPassword = '';
    this.showOsDialog = false;
    this.connectPending = true;
    void this.prepareAndConnect();
  }

  private cancelOsAccount(): void {
    this.osUser = '';
    this.osPassword = '';
    this.showOsDialog = false;
  }

  private startPromptTimer(): void {
    if (this.promptTimer >= 0) { return; }
    this.promptNow = Date.now();
    this.promptTimer = setInterval((): void => { this.promptNow = Date.now(); }, 500);
  }

  private stopPromptTimer(): void {
    if (this.promptTimer >= 0) { clearInterval(this.promptTimer); this.promptTimer = -1; }
  }

  // ===========================================================================
  // Input
  // ===========================================================================

  private requestFocus(): void {
    this.focusRequest = this.focusRequest + 1;
    setTimeout((): void => {
      try { focusControl.requestFocus('rdTermInput'); } catch (_error) { /* the surface takes the tap itself */ }
    }, 16);
  }

  /** Typed text and key bar sequences, with the locked modifiers applied. Never logged. */
  private sendTyped(text: string): void {
    if (text.length === 0 || this.session === null) { return; }
    // The key bar's Ctrl/Alt/Shift stay locked until tapped again, as in the SSH terminal.
    this.sendRaw(encodeTextInput(text, { ctrl: this.ctrlActive, alt: this.altActive, shift: this.shiftActive }));
  }

  private sendRaw(data: string): void {
    const session: RustDeskTerminalSession | null = this.session;
    if (session === null || data.length === 0) { return; }
    const result: RustDeskTerminalWriteResult = session.write(data);
    if (result.code === 0) { return; }
    const name: string = rustDeskTerminalErrorNameOf(result.code);
    if (name === 'terminal_input_overflow') {
      appToast(t('rustdesk.rustdeskterminal.8a868d', undefined, '输入过多，稍等一下再输入', this.i18nRevision));
    }
  }

  private resetKeyboardBuffer(committedValue: string = ''): void {
    resetSshImeShadow(this.imeState, committedValue);
    this.kbInput = '';
    try { this.kbCtrl.caretPosition(0); } catch (_e) { /* ignore */ }
  }

  /** One Enter from the IME: onSubmit and a line-break insertion may both fire. */
  private sendImeEnter(source: string): void {
    const now: number = Date.now();
    const duplicate: boolean = sshTerminalEnterIsDuplicate(
      this.lastImeEnterSource, this.lastImeEnterAt, source, now);
    this.lastImeEnterSource = source;
    this.lastImeEnterAt = now;
    if (duplicate) { return; }
    this.sendRaw('\r');
    this.resetKeyboardBuffer();
  }

  private handleWillInsert(info: InsertValue): boolean {
    if (sshImeInsertIsLineBreak(info.insertValue)) {
      this.imeDirectInsertRejected = true;
      this.sendImeEnter('insert');
      return false;
    }
    this.imeDirectInsertRejected = sshImeShouldCommitDirectAscii(info.insertValue);
    if (this.imeDirectInsertRejected) {
      resetSshImeShadow(this.imeState, info.insertValue);
      this.sendTyped(info.insertValue);
      return false;
    }
    return recordSshImeWillInsert(this.imeState, info.insertValue);
  }

  private handleDidInsert(info: InsertValue): void {
    if (this.imeDirectInsertRejected) {
      this.imeDirectInsertRejected = false;
      return;
    }
    const committed: string = consumeSshImeDidInsert(this.imeState, info.insertValue);
    if (committed.length > 0) { this.sendTyped(committed); }
    this.resetKeyboardBuffer(committed);
  }

  private handleWillDelete(info: DeleteValue): boolean {
    this.imeDirectInsertRejected = false;
    return recordSshImeWillDelete(this.imeState, info.deleteValue);
  }

  private handleDidDelete(info: DeleteValue): void {
    const shouldReset: boolean = sshImeShouldResetEditorAfterDelete(info.deleteValue, this.kbInput);
    const deleted: string | null = consumeSshImeDidDelete(this.imeState, info.deleteValue);
    if (deleted !== null) { this.sendRaw(encodeSoftDelete(deleted)); }
    if (shouldReset) { this.resetKeyboardBuffer(); }
  }

  private handleChange(value: string, previewText?: PreviewText): void {
    const previewUnits: number = previewText ? previewText.value.length : 0;
    const decision = inspectSshImeChange(this.imeState, value, previewUnits);
    if (decision.updateShadow) { this.kbInput = value; }
    if (decision.sendRemote) {
      if (decision.remoteDelete.length > 0) { this.sendRaw(encodeSoftDelete(decision.remoteDelete)); }
      if (decision.remoteInsert.length > 0) { this.sendTyped(decision.remoteInsert); }
    }
    if (decision.resetLocal) { this.resetKeyboardBuffer(value); }
  }

  private keyModifier(event: KeyEvent, name: string): boolean {
    try {
      return event.getModifierKeyState ? event.getModifierKeyState([name]) : false;
    } catch (_err) {
      return false;
    }
  }

  /** Hardware keyboard: the same encoder as the SSH terminal. Nothing about the key is logged. */
  private handleKeyEvent(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down || this.phase !== 'running') { return false; }
    // Judged before normalization, which reads volume up as a 9 and mute as the right arrow.
    if (isHarmonySystemKeyEvent(event.keyCode, event.keyText)) { return false; }
    const code: number = normalizeSshKeyCode(event.keyCode);
    const ctrl: boolean = this.keyModifier(event, 'Ctrl');
    const meta: boolean = this.keyModifier(event, 'Meta');
    const alt: boolean = this.keyModifier(event, 'Alt');
    const shift: boolean = this.keyModifier(event, 'Shift');
    const clipboard: SshClipboardShortcut = sshClipboardShortcut({
      key: this.clipboardShortcutKey(code), ctrl: ctrl, shift: shift, meta: meta, alt: alt,
      hasSelection: this.hasSelection, rawMode: rustDeskTerminalFullScreenProgram(this.keyMode)
    });
    if (clipboard !== '') {
      try { event.stopPropagation(); } catch (_err) { /* best effort */ }
      if (clipboard === 'copy') { this.copyRequest = this.copyRequest + 1; } else { void this.pasteFromClipboard(); }
      return true;
    }
    const locks: RustDeskTerminalModifierLocks = new RustDeskTerminalModifierLocks();
    locks.ctrl = this.ctrlActive;
    locks.alt = this.altActive;
    locks.shift = this.shiftActive;
    locks.altGraph = this.keyModifier(event, 'AltGraph');
    const encoded: SshEncodedKey = rustDeskTerminalEncodeHardwareKey(code, event.keyText, event.unicode, ctrl, alt, shift,
      event.isCapsLockOn === true, this.keyMode, locks);
    if (!encoded.consume) { return false; }
    try { event.stopPropagation(); } catch (_err) { /* best effort */ }
    // A Win/Command chord is not text for the shell.
    if (!meta) { this.sendRaw(encoded.sequence); }
    return true;
  }

  private async pasteFromClipboard(): Promise<void> {
    let text: string = '';
    try {
      const access: ClipboardReadAccessDecision =
        await ensureSystemPasteboardReadAccess(getContext(this) as common.UIAbilityContext);
      if (!access.granted) {
        appToast(access.userMessage.length > 0 ? access.userMessage : t('rustdesk.rustdeskterminal.77df73', undefined, '未获得读取剪贴板的权限', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      const board: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      if (board.hasDataSync()) { text = (await board.getData()).getPrimaryText() ?? ''; }
    } catch (_err) {
      appToast(t('rustdesk.rustdeskterminal.e42fab', undefined, '暂时无法读取剪贴板', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (text.length === 0) {
      appToast(t('rustdesk.rustdeskterminal.fee800', undefined, '剪贴板里没有文字', this.i18nRevision));
      return;
    }
    this.submitPaste(text);
  }

  /** A paste is one write (bracketed when the program asked for it); the library bounds it at 256 KiB. */
  private submitPaste(content: string): void {
    const session: RustDeskTerminalSession | null = this.session;
    if (session === null || content.length === 0) { return; }
    // N2: refused whole above the limit (the end marker can never be cut off), and a failed write repairs the marker.
    const outcome = sendRustDeskTerminalPaste((data: string): RustDeskTerminalWriteResult => session.write(data),
      content, this.keyMode.bracketedPaste);
    if (outcome.tooLarge) {
      appToast(t('rustdesk.rustdeskterminal.1f09b6', undefined, '内容太大，没有粘贴（上限 256 KB）', this.i18nRevision), AppToastKind.ERROR);
    } else if (!outcome.sent) {
      appToast(t('rustdesk.rustdeskterminal.a7c382', undefined, '粘贴没有完成，请稍后再试', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private clipboardShortcutKey(code: number): SshClipboardShortcutKey {
    if (code === KeyCode.KEYCODE_C) { return 'C'; }
    if (code === KeyCode.KEYCODE_V) { return 'V'; }
    if (code === KeyCode.KEYCODE_INSERT) { return 'INSERT'; }
    return '';
  }

  // ===========================================================================
  // Search and appearance
  // ===========================================================================

  private requestSearch(direction: 'next' | 'previous'): void {
    const options: SshTerminalSearchOptions = defaultSshTerminalSearchOptions();
    if (!validateSshTerminalSearchQuery(this.searchQuery, options).valid) {
      this.searchPayload = '';
      this.searchClearRequest = this.searchClearRequest + 1;
      return;
    }
    const request = createSshTerminalSearchRequest(++this.searchSequence, this.searchQuery, direction, options);
    this.searchPayload = request === null ? '' : encodeSshTerminalSearchRequest(request);
  }

  private closeSearch(): void {
    this.searchVisible = false;
    this.searchPayload = '';
    this.searchLabel = '';
    this.searchClearRequest = this.searchClearRequest + 1;
    if (this.phase === 'running') { this.requestFocus(); }
  }

  /** After the input method: Escape there cancels a composition first. */
  private handleSearchKey(event: KeyEvent): boolean {
    if (event.keyCode !== KeyCode.KEYCODE_ESCAPE) { return false; }
    if (event.type === KeyType.Down) { this.closeSearch(); }
    return true;
  }

  /**
   * Colors, cursor, scrollback and font come from the person's global SSH terminal profile (the same store and
   * resolution as the SSH terminal; this page never writes it). Nothing here is specific to RustDesk.
   */
  private loadAppearance(): void {
    try {
      const context: common.Context = getContext(this) as common.Context;
      const appearance: SshTerminalAppearance = SshSettingsService.getInstance().init(context);
      if (this.profileStore.init(context, appearance)) {
        this.profile = this.profileStore.resolve('');
        this.fontSizePx = this.profile.fontSize;
      } else {
        const fallback: SshTerminalResolvedProfile = defaultSshTerminalResolvedProfile();
        fallback.fontSize = appearance.fontSize;
        fallback.lineSpacing = appearance.lineSpacing;
        this.profile = fallback;
        this.fontSizePx = appearance.fontSize;
      }
    } catch (_error) {
      this.profile = defaultSshTerminalResolvedProfile();
    }
  }

  // ===========================================================================
  // Background continuity (plan 4.6): a running terminal is a member rdterm:<id>
  // ===========================================================================

  private inBackground(): boolean {
    return this.sessionWindowId.length > 0 ? this.sessionWindowBackground : this.appBackgroundSignal;
  }

  private onAbilityBackgroundChange(): void {
    if (this.inBackground()) { this.terminalHandoffVisibility++; }
    const session: RustDeskTerminalSession | null = this.session;
    const live: boolean = session !== null && session.isLive() && this.phase === 'running';
    const action: RustDeskTerminalBackgroundAction = decideRustDeskTerminalBackgroundAction(
      this.inBackground(), !this.pageActive, live, this.backgroundTracked > 0);
    if (action === 'none' || session === null) { return; }
    if (action === 'stop') {
      this.stopBackgroundMember();
      return;
    }
    const id: number = session.nativeSessionId();
    if (id <= 0 || this.backgroundTracked === id) { return; }
    let context: common.UIAbilityContext;
    try {
      context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_error) {
      return;
    }
    this.backgroundTracked = id;
    void RustDeskTerminalBackgroundTaskService.getInstance().start(context, id).then((started: boolean): void => {
      if (!started) { hilog.warn(DOMAIN, TAG, 'background member rejected; the terminal stays connected while it can'); }
    });
  }

  /** Release the member this page started (foreground, end of the session, page teardown). */
  private stopBackgroundMember(): void {
    const id: number = this.backgroundTracked;
    if (id <= 0) { return; }
    this.backgroundTracked = 0;
    void RustDeskTerminalBackgroundTaskService.getInstance().stopSession(id);
  }

  // ===========================================================================
  // Layout
  // ===========================================================================

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.TopBar()
        if (this.bannerHeadline !== '') { this.EndBanner() }
        if (this.pinNotice !== '' && this.phase === 'running') { this.PinNoticeBanner() }
        if (this.notice !== '' && this.phase === 'running') { this.NoticeBanner() }
        if (this.searchVisible) { this.SearchBar() }
        if (this.selectMode && this.phase === 'running') { this.SelectionBar() }
        Stack({ alignContent: Alignment.TopStart }) {
          this.Surface()
          this.InputAnchor()
          if ((this.phase === 'preparing' || this.phase === 'connecting') && this.prompt === null && !this.showOsDialog) {
            this.ProgressOverlay()
          }
          if (this.phase === 'failed' && this.errorView !== null) { this.ErrorOverlay(this.errorView) }
        }
        .layoutWeight(1).width('100%')
        .onAreaChange((_old: Area, area: Area): void => {
          this.viewW = Number(area.width);
          this.viewH = Number(area.height);
        })
        if (this.phase === 'running') { this.KeyBar() }
      }
      .width('100%')
      .height('100%')

      if (this.prompt !== null) { this.PromptOverlay(this.prompt) }
      if (this.showOsDialog) { this.OsOverlay() }
      if (this.showBadgeInfo) { this.BadgeOverlay() }
      if (this.showGuide) { this.GuideOverlay() }
      if (this.showMenu) { this.MenuOverlay(this.connectGeneration, this.terminalHandoffVisibility) }
    }
    .width('100%').height('100%').backgroundColor(TERM_PAGE_BG)
  }

  /** A dark bar's own button fill: a white overlay under the pointer, a stronger one while pressed. */
  private chromeFill(id: string): string {
    if (this.chromePress === id) { return TERM_PRESSED; }
    return this.chromeHover === id ? TERM_HOVER : 'rgba(0,0,0,0)';
  }

  private setChromeHover(id: string, hovered: boolean): void {
    if (hovered) { this.chromeHover = id; } else if (this.chromeHover === id) { this.chromeHover = ''; }
  }

  private setChromePress(id: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.chromePress = id; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.chromePress = ''; }
  }

  /** The touch area of a control shorter than 44vp, reaching above and below it. */
  private slackRegion(height: number): Rectangle {
    const slack: number = Math.max(0, (AppSize.minTouchTarget - height) / 2);
    return { x: 0, y: -slack, width: '100%', height: height + slack * 2 };
  }

  @Builder
  TopBar() {
    Row() {
      Row({ space: AppSpace.xs }) {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(AppSize.iconMd).fontColor([TERM_INK]).accessibilityLevel('no')
      }
      .justifyContent(FlexAlign.Center)
      .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget)
      .borderRadius(AppRadius.full)
      .backgroundColor(this.chromeFill('back'))
      .scale({ x: this.chromePress === 'back' ? 0.92 : 1, y: this.chromePress === 'back' ? 0.92 : 1 })
      .animation(AppMotion.ease(AppMotion.instant))
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityText(t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回', this.i18nRevision))
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onHover((hovered: boolean): void => { this.setChromeHover('back', hovered); })
      .onTouch((event: TouchEvent): void => { this.setChromePress('back', event); })
      .onClick((): void => { this.requestLeave(); })
      Text((this.deviceLabel === '' ? 'RustDesk' : this.deviceLabel) + t('rustdesk.rustdeskterminal.04c5b8', undefined, ' · 终端', this.i18nRevision))
        .fontSize(AppType.callout.size).fontWeight(AppWeight.medium).fontColor(TERM_INK).fontFamily(this.font())
        .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxFontScale(AppType.denseMaxFontScale)
      if (rustDeskTerminalBadge(this.encrypted, this.verified, this.narrow()) !== '' && this.phase === 'running') {
        Text(rustDeskTerminalBadge(this.encrypted, this.verified, this.narrow()))
          .fontSize(AppType.caption.size).fontColor(TERM_OK_INK).borderRadius(AppRadius.full)
          .backgroundColor(this.chromePress === 'badge' || this.chromeHover === 'badge' ? TERM_OK_BG_LIT : TERM_OK_BG)
          .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
          .margin({ right: AppSpace.sm }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
          .responseRegion(this.slackRegion(AppType.caption.lineHeight + AppSpace.xxs * 2))
          .accessibilityText(rustDeskTerminalBadge(this.encrypted, this.verified, this.narrow()))
          .accessibilityRole(AccessibilityRoleType.BUTTON)
          .onHover((hovered: boolean): void => { this.setChromeHover('badge', hovered); })
          .onTouch((event: TouchEvent): void => { this.setChromePress('badge', event); })
          .onClick((): void => { this.showBadgeInfo = true; })
      } else if (this.phase === 'ended') {
        Text(t('rustdesk.rustdeskterminal.203913', undefined, '已结束', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(TERM_ENDED_INK).backgroundColor(TERM_WARN_BG)
          .borderRadius(AppRadius.full)
          .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
          .margin({ right: AppSpace.sm }).maxFontScale(AppType.denseMaxFontScale)
      }
      if (this.phase === 'running') {
        Stack() {
          SymbolGlyph($r('sys.symbol.dot_grid_2x2')).fontSize(AppSize.iconMd).fontColor([TERM_INK])
            .accessibilityLevel('no')
        }
        .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).borderRadius(AppRadius.full)
        .backgroundColor(this.chromeFill('menu'))
        .scale({ x: this.chromePress === 'menu' ? 0.92 : 1, y: this.chromePress === 'menu' ? 0.92 : 1 })
        .animation(AppMotion.ease(AppMotion.instant))
        .focusable(true)
        .focusBox({
          margin: LengthMetrics.vp(AppStroke.focus),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .accessibilityText(t('rustdesk.rustdeskrelaypage.77836d', undefined, '更多操作', this.i18nRevision))
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((hovered: boolean): void => { this.setChromeHover('menu', hovered); })
        .onTouch((event: TouchEvent): void => { this.setChromePress('menu', event); })
        .onClick((): void => { this.showMenu = true; })
      }
    }
    .width('100%')
    .padding({ top: this.topSafeHeightVp() + AppSpace.xxs, left: AppSpace.xs, right: AppSpace.xs, bottom: AppSpace.xxs })
    .backgroundColor(TERM_BAR_BG)
  }

  @Builder
  EndBanner() {
    Row({ space: AppSpace.md }) {
      Text() {
        Span(this.bannerHeadline).fontWeight(AppWeight.bold).fontColor(TERM_WHITE)
        Span(this.bannerDetail).fontColor(TERM_INK)
      }.fontSize(AppType.caption.size).layoutWeight(1)
      Button(t('rustdesk.rustdeskterminal.359d6c', undefined, '新建 shell', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.caption.size).fontWeight(AppWeight.semibold)
        .backgroundColor(appUiButtonFill(this.accentColor))
        .fontColor(appUiOnAccentText(this.accentColor)).borderRadius(AppRadius.sm)
        .responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { void this.onAction('new_shell', this.connectGeneration, this.terminalHandoffVisibility); })
    }
    .width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(TERM_BANNER_BG)
    .transition(AppMotion.fadeTransition())
  }

  /** The identity could not be recorded (N3): its own line, no "got it" button, there until the terminal ends. */
  @Builder
  PinNoticeBanner() {
    Row() {
      Text() {
        Span(t('rustdesk.rustdeskterminal.d2e23b', undefined, '设备身份：', this.i18nRevision)).fontWeight(AppWeight.bold).fontColor(TERM_WARN_INK)
        Span(this.pinNotice).fontColor(TERM_INK)
      }.fontSize(AppType.caption.size).layoutWeight(1).maxLines(3)
    }
    .width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(TERM_WARN_BG)
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  NoticeBanner() {
    Row({ space: AppSpace.md }) {
      Text() {
        Span(t('rustdesk.rustdeskterminal.57f4e3', undefined, '对端提示：', this.i18nRevision)).fontWeight(AppWeight.bold).fontColor(TERM_WHITE)
        Span(this.notice).fontColor(TERM_INK)
      }.fontSize(AppType.caption.size).layoutWeight(1).maxLines(2)
      Button(t('rustdesk.rustdeskterminal.cb63c6', undefined, '知道了', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.caption.size).backgroundColor(TERM_KEY_BG)
        .fontColor(TERM_WHITE).borderRadius(AppRadius.sm)
        .responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.notice = ''; })
    }
    .width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(TERM_BANNER_BG)
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  SearchBar() {
    Row({ space: AppSpace.sm }) {
      TextInput({ placeholder: t('rustdesk.rustdeskterminal.f04090', undefined, '搜索', this.i18nRevision), text: this.searchQuery }).layoutWeight(1).height(TERM_SEARCH_HEIGHT)
        .fontSize(AppType.footnote.size)
        .backgroundColor(TERM_FIELD_BG).fontColor(TERM_INK).placeholderColor(TERM_FIELD_HINT)
        .accessibilityDescription(t('rustdesk.rustdeskterminal.54f3e8', undefined, '搜索终端内容', this.i18nRevision))
        .onChange((value: string): void => { this.searchQuery = value; this.requestSearch('next'); })
        .onKeyEvent((event: KeyEvent): boolean => { return this.handleSearchKey(event); })
        .onSubmit((_key: EnterKeyType, event: SubmitEvent): void => {
          this.requestSearch('next');
          event.keepEditableState();
        })
      Text(this.searchLabel).fontSize(AppType.caption.size).fontColor(TERM_INK2).maxFontScale(AppType.denseMaxFontScale)
      Button(t('rustdesk.rustdeskterminal.b967ce', undefined, '上', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.caption.size).backgroundColor(TERM_KEY_BG)
        .fontColor(TERM_WHITE).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.requestSearch('previous'); })
      Button(t('rustdesk.rustdeskterminal.a6caf2', undefined, '下', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.caption.size).backgroundColor(TERM_KEY_BG)
        .fontColor(TERM_WHITE).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.requestSearch('next'); })
      Button(t('rustdesk.shared.6c14bd', undefined, '关闭', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.caption.size).backgroundColor(TERM_KEY_BG)
        .fontColor(TERM_WHITE).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.closeSearch(); })
    }
    .width('100%').padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
    .backgroundColor(TERM_BAR_BG)
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  Surface() {
    SshXtermSurface({
      coreKey: 'rdterm-' + this.hostId,
      renderRevision: this.shellGeneration,
      active: true,
      cols: this.termCols,
      rows: this.termRows,
      fontSize: this.fontSizePx,
      viewportWidth: this.viewW,
      viewportHeight: this.viewH,
      outputBuffer: this.outputBuffer,
      outputSequence: this.outputSequence,
      focusRequest: this.focusRequest,
      copyAllRequest: this.copyAllRequest,
      onCopyFinished: (copied: boolean): void => {
        appToast(copied ? t('rustdesk.rustdeskterminal.e381a5', undefined, '已复制', this.i18nRevision) : t('rustdesk.rustdeskterminal.2241b3', undefined, '没有可复制的内容', this.i18nRevision), copied ? AppToastKind.SUCCESS : AppToastKind.INFO);
      },
      searchRequest: this.searchPayload,
      searchClearRequest: this.searchClearRequest,
      copiedText: this.copiedText,
      onData: (data: string, _surface: string): void => {
        // Terminal replies (device attributes, cursor reports) and anything the page itself reports; no latch.
        this.sendRaw(data);
      },
      onResize: (cols: number, rows: number, _surface: string): void => {
        if (cols > 0 && rows > 0) {
          this.termCols = cols;
          this.termRows = rows;
          if (this.session !== null) {
            this.session.resize(rows, cols);
          }
        }
      },
      onReady: (_surface: string): void => {
        this.surfaceReady = true;
        if (this.readyTimer >= 0) { clearTimeout(this.readyTimer); this.readyTimer = -1; }
        this.startIfPending();
      },
      onTerminalFocus: (focused: boolean, _surface: string): void => {
        if (focused && this.phase === 'running') { this.requestFocus(); }
      },
      onTerminalCaret: (_snapshot: SshTerminalCaretSnapshot, _surface: string): void => {},
      onTerminalMode: (mouse: boolean, appCursor: boolean, appKeypad: boolean, alt: boolean,
        bracketedPaste: boolean, _surface: string): void => {
        this.keyMode = rustDeskTerminalKeyModeOf(mouse, appCursor, appKeypad, alt, bracketedPaste);
      },
      onSelectionPresence: (has: boolean): void => { this.hasSelection = has; },
      selectMode: this.selectMode,
      copyRequest: this.copyRequest,
      profileEnabled: true,
      profileForegroundColor: this.profile.foregroundColor,
      profileBackgroundColor: this.profile.backgroundColor,
      profilePalette: this.profile.palette,
      profileFontFamily: 'monospace',
      profileFontWeight: this.profile.fontWeight,
      profileCursorStyle: this.profile.cursorStyle,
      profileCursorBlink: this.profile.cursorBlink,
      profileScrollback: this.profile.scrollback,
      profileBellStyle: this.profile.bellStyle,
      profileCopyOnSelect: this.profile.copyOnSelect,
      lineSpacing: normalizeSshTerminalLineSpacing(this.profile.lineSpacing),
      onSearchResult: (result: SshTerminalSearchResult, _surface: string): void => {
        this.searchLabel = sshTerminalSearchResultLabel(result);
      }
    })
      .width('100%').height('100%')
  }

  /** The hidden ArkUI editor that owns text input (the same arrangement as the SSH terminal). */
  @Builder
  InputAnchor() {
    TextInput({ text: this.kbInput, controller: this.kbCtrl })
      .id('rdTermInput')
      .type(InputType.USER_NAME)
      .enableAutoFill(false)
      .fontSize(14).fontColor('#00000000').fontFamily('monospace')
      .backgroundColor('#00000000').caretColor('#00000000').border({ width: 0 })
      .width(1).height(1).opacity(0.01)
      .position({ x: 0, y: 0 })
      .hitTestBehavior(HitTestMode.Transparent)
      .defaultFocus(false)
      .focusable(this.phase === 'running')
      .enablePreviewText(false)
      .autoCapitalizationMode(AutoCapitalizationMode.NONE)
      .enterKeyType(EnterKeyType.Send)
      .copyOption(CopyOptions.None)
      .selectionMenuHidden(true)
      .onWillInsert((info: InsertValue): boolean => { return this.phase === 'running' ? this.handleWillInsert(info) : false; })
      .onDidInsert((info: InsertValue): void => { if (this.phase === 'running') { this.handleDidInsert(info); } })
      .onWillDelete((info: DeleteValue): boolean => { return this.phase === 'running' ? this.handleWillDelete(info) : false; })
      .onDidDelete((info: DeleteValue): void => { if (this.phase === 'running') { this.handleDidDelete(info); } })
      .onChange((value: string, previewText?: PreviewText): void => {
        if (this.phase === 'running') { this.handleChange(value, previewText); }
      })
      .onSubmit((_enterKey: EnterKeyType, event: SubmitEvent): void => {
        if (this.phase === 'running') { this.sendImeEnter('submit'); }
        event.keepEditableState();
      })
      .onPaste((content: string): void => { if (this.phase === 'running') { this.submitPaste(content); } })
      .onKeyPreIme((event: KeyEvent): boolean => { return this.handleKeyEvent(event); })
      .onKeyEvent((event: KeyEvent): boolean => { return this.handleKeyEvent(event); })
  }

  @Builder
  ProgressOverlay() {
    Column() {
      Text(rustDeskTerminalProgressTitle(this.step === 'identity' ? 'identity' : (this.step === 'open' ? 'open' :
        (this.step === 'approval' ? 'approval' : 'device'))))
        .fontSize(AppType.callout.size).fontColor(TERM_INK).fontFamily(this.font()).margin({ bottom: AppSpace.lg })
      if (this.step === 'approval') {
        // The request is out: the device's user has to click "accept" on the controlled machine.
        Text(this.approvalCountdown()).fontSize(34).fontColor(TERM_INK).margin({ bottom: AppSpace.sm })
          .fontFamily('monospace').maxFontScale(AppType.denseMaxFontScale)
        Text(t('rustdesk.rustdeskterminal.3b561a', undefined, '请在被控端点击「接受」。超时或被拒绝后连接结束。', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(TERM_INK3)
          .textAlign(TextAlign.Center).padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
          .margin({ bottom: AppSpace.lg })
      }
      LoadingProgress().width(28).height(28).color(appUiButtonFill(this.accentColor)).margin({ bottom: AppSpace.xl })
      Button(t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision)).height(AppSize.controlMd).fontSize(AppType.body.size).backgroundColor(TERM_KEY_BG)
        .fontColor(TERM_WHITE).borderRadius(AppRadius.lg).padding({ left: AppSpace.xxxl, right: AppSpace.xxxl })
        .responseRegion(this.slackRegion(AppSize.controlMd))
        .onClick((): void => { this.leave(); })
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(TERM_PAGE_BG)
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  ErrorOverlay(view: RustDeskTerminalErrorView) {
    Column() {
      Text(view.icon).fontSize(AppType.display.size).margin({ bottom: AppSpace.md }).accessibilityLevel('no')
      Text(view.title).fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(TERM_INK)
        .fontFamily(this.font()).textAlign(TextAlign.Center).margin({ bottom: AppSpace.sm })
      Text(view.message).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(TERM_INK2)
        .fontFamily(this.font()).textAlign(TextAlign.Center).margin({ bottom: AppSpace.lg })
      if (view.kind === 'identity_changed') {
        if (this.recordedKey !== '') {
          Text(t('rustdesk.rustdeskterminal.96d555', undefined, '已记录的指纹', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(TERM_INK3).alignSelf(ItemAlign.Start)
            .margin({ bottom: AppSpace.xs })
          Text(rustDeskTerminalFingerprint(this.recordedKey)).fontSize(AppType.caption.size).fontColor(TERM_INK)
            .fontFamily('monospace').width('100%').padding(AppSpace.md).backgroundColor(TERM_PANEL_BG)
            .borderRadius(AppRadius.md).margin({ bottom: AppSpace.md })
        }
        if (this.identityKey !== '') {
          Text(t('rustdesk.rustdeskterminal.5c850b', undefined, '这次看到的指纹', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(TERM_INK3).alignSelf(ItemAlign.Start)
            .margin({ bottom: AppSpace.xs })
          Text(rustDeskTerminalFingerprint(this.identityKey)).fontSize(AppType.caption.size).fontColor(TERM_ALERT_INK)
            .fontFamily('monospace').width('100%').padding(AppSpace.md).backgroundColor(TERM_PANEL_BG)
            .borderRadius(AppRadius.md).margin({ bottom: AppSpace.md })
        }
      }
      this.ActionButton(view.primary, true, this.connectGeneration, this.terminalHandoffVisibility)
      if (view.secondary !== '') { this.ActionButton(view.secondary, false, this.connectGeneration, this.terminalHandoffVisibility) }
      if (view.tertiary !== '') { this.ActionButton(view.tertiary, false, this.connectGeneration, this.terminalHandoffVisibility) }
    }
    .width('100%').height('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl }).justifyContent(FlexAlign.Center)
    .backgroundColor(TERM_PAGE_BG)
    .transition(AppMotion.fadeTransition())
  }

  private actionLabel(action: RustDeskTerminalAction | ''): string {
    if (action === 'back') { return t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回', this.i18nRevision); }
    if (action === 'retry') { return t('rustdesk.rustdeskterminal.e2d53a', undefined, '重试', this.i18nRevision); }
    if (action === 'new_shell') { return t('rustdesk.rustdeskterminal.359d6c', undefined, '新建 shell', this.i18nRevision); }
    if (action === 'use_ssh') { return t('rustdesk.rustdeskterminal.0db41d', undefined, '改用 SSH 连接', this.i18nRevision); }
    if (action === 'learn_more') { return t('rustdesk.rustdeskterminal.bfe3c1', undefined, '了解如何配置', this.i18nRevision); }
    if (action === 'manage_trust') { return t('rustdesk.rustdeskterminal.e0b4d9', undefined, '管理信任', this.i18nRevision); }
    if (action === 'enter_password') { return t('rustdesk.rustdeskterminal.741376', undefined, '重新输入', this.i18nRevision); }
    if (action === 'enter_os_account') { return t('rustdesk.rustdeskterminal.950ea8', undefined, '输入账户', this.i18nRevision); }
    if (action === 'unlock') { return t('rustdesk.rustdesktunnelsecretrow.eb7cf7', undefined, '解锁', this.i18nRevision); }
    return '';
  }

  @Builder
  ActionButton(action: RustDeskTerminalAction | '', primary: boolean, generation: number, visibility: number) {
    Button(this.actionLabel(action)).width('100%').height(AppSize.minTouchTarget).fontSize(AppType.body.size)
      .fontWeight(primary ? AppWeight.semibold : AppWeight.regular).margin({ bottom: AppSpace.md })
      .backgroundColor(primary ? appUiButtonFill(this.accentColor) : TERM_PANEL_BG)
      .fontColor(primary ? appUiOnAccentText(this.accentColor) : TERM_INK).borderRadius(AppRadius.lg)
      .onClick((): void => { if (action !== '') { void this.onAction(action, generation, visibility); } })
  }

  /** The SSH terminal's own key bar (Esc Tab Ctrl Alt Shift Home End, arrows, PgUp PgDn, Enter), unchanged. */
  @Builder
  KeyBar() {
    Column() {
      VirtualKeyBar({
        ctrlActive: $ctrlActive,
        altActive: $altActive,
        shiftActive: $shiftActive,
        onKey: (seq: string): void => { this.sendTyped(rustDeskTerminalKeyBarSequence(seq, this.keyMode)); },
        onModifierLock: (modifier: string): void => { this.setModifier(modifier, true); },
        onModifierUnlock: (modifier: string): void => { this.setModifier(modifier, false); },
        onModifierTap: (): void => { setTimeout((): void => { this.requestFocus(); }, 30); }
      })
    }
    .width('100%').height(VirtualKeyBar.TOTAL_H)
  }

  private setModifier(modifier: string, active: boolean): void {
    if (modifier === 'ctrl') { this.ctrlActive = active; }
    else if (modifier === 'alt') { this.altActive = active; }
    else if (modifier === 'shift') { this.shiftActive = active; }
  }

  /** Touch selection: a drag marks text instead of scrolling; copy, copy everything, cancel. */
  @Builder
  SelectionBar() {
    Row({ space: AppSpace.md }) {
      Text(t('rustdesk.rustdeskterminal.3601c5', undefined, '拖动选择，轻点选词', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(TERM_WHITE).layoutWeight(1).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Button(t('rustdesk.rustdeskterminal.4edd1d', undefined, '复制', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.footnote.size).backgroundColor(appUiButtonFill(this.accentColor))
        .fontColor(appUiOnAccentText(this.accentColor)).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.copyRequest = this.copyRequest + 1; })
      Button(t('rustdesk.rustdeskterminal.3e44b2', undefined, '全选', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.footnote.size).backgroundColor(TERM_KEY_SOFT)
        .fontColor(TERM_WHITE).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.copyAllRequest = this.copyAllRequest + 1; })
      Button(t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision)).height(AppSize.controlSm).fontSize(AppType.footnote.size).backgroundColor(TERM_KEY_SOFT)
        .fontColor(TERM_WHITE).responseRegion(this.slackRegion(AppSize.controlSm))
        .onClick((): void => { this.selectMode = false; })
    }
    .width('100%').padding({ left: AppSpace.lg, right: AppSpace.md, top: AppSpace.sm, bottom: AppSpace.sm })
    .backgroundColor(TERM_BAR_BG)
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  Scrim(onTap: () => void) {
    Column().width('100%').height('100%').backgroundColor(TERM_SCRIM).onClick(onTap)
  }

  /** The card every dialog over the terminal sits on. */
  private dialogShadow(): ShadowOptions {
    return appElevation(AppElevationLevel.HIGH, this.theme !== 'light');
  }

  @Builder
  PromptOverlay(prompt: RustDeskTerminalPendingPrompt) {
    Stack() {
      this.Scrim((): void => {})
      Column() {
        Text(rustDeskTerminalPromptView(prompt.kind, prompt.attemptsRemaining).title).fontSize(AppType.headline.size)
          .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(this.font())
        Text(rustDeskTerminalPromptView(prompt.kind, prompt.attemptsRemaining).subtitle).fontSize(AppType.caption.size)
          .fontColor(this.pal().text3).fontFamily(this.font()).margin({ top: AppSpace.xxs, bottom: AppSpace.lg })
        if (prompt.kind === RUSTDESK_TERMINAL_AUTH_APPROVAL) {
          // The login waits for this tap before it sends any request (N1); the countdown that follows belongs to the
          // 'approval' step, after the request is out.
          Text(t('rustdesk.rustdeskterminal.3ade7e', undefined, '不会保存任何密码；超时或被拒绝后连接结束，不会自动再次请求', this.i18nRevision)).fontSize(AppType.caption.size)
            .fontColor(this.pal().text3).margin({ bottom: AppSpace.lg })
        } else {
          TextInput({ placeholder: prompt.kind === RUSTDESK_TERMINAL_AUTH_TWO_FACTOR ? t('rustdesk.rustdeskterminal.3e3d59', undefined, '验证码', this.i18nRevision) : t('rustdesk.rustdeskterminal.5b02c6', undefined, '输入对方设备的访问密码', this.i18nRevision),
            text: this.promptText })
            .type(prompt.kind === RUSTDESK_TERMINAL_AUTH_TWO_FACTOR ? InputType.Number : InputType.Password)
            .enableAutoFill(false).height(AppSize.minTouchTarget).fontSize(AppType.callout.size)
            .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
            .onChange((value: string): void => { this.promptText = value; })
            .onSubmit((): void => { this.submitPrompt(); })
          if (prompt.attemptsRemaining > 0 && prompt.attemptsRemaining < 3) {
            Text(t('rustdesk.rustdeskterminal.369009', undefined, '还可以试 ', this.i18nRevision) + prompt.attemptsRemaining.toString() + t('rustdesk.rustdeskterminal.793578', undefined, ' 次', this.i18nRevision)).fontSize(AppType.caption.size)
              .fontColor(this.pal().danger).margin({ top: AppSpace.sm })
          }
        }
        // Drawn as AppButton's SECONDARY and PRIMARY (native buttons: the source tests read this row).
        Row({ space: AppSpace.md }) {
          Button(t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision)).layoutWeight(1).height(AppSize.minTouchTarget).fontSize(AppType.body.size)
            .fontWeight(AppWeight.semibold).backgroundColor(this.pal().surface)
            .fontColor(this.pal().text).borderRadius(AppRadius.md).onClick((): void => { this.cancelPrompt(); })
          Button(prompt.kind === RUSTDESK_TERMINAL_AUTH_APPROVAL ?
            rustDeskTerminalPromptView(prompt.kind, prompt.attemptsRemaining).primary : t('rustdesk.rustdeskterminal.f526c8', undefined, '确定', this.i18nRevision))
            .layoutWeight(1).height(AppSize.minTouchTarget).fontSize(AppType.body.size).fontWeight(AppWeight.semibold)
            .backgroundColor(appUiButtonFill(this.accentColor))
            .fontColor(appUiOnAccentText(this.accentColor)).borderRadius(AppRadius.md).onClick((): void => { this.submitPrompt(); })
        }.margin({ top: AppSpace.lg })
      }
      .width('86%').constraintSize({ maxWidth: 400 }).padding(AppSpace.sheetPadding).borderRadius(AppRadius.xxl)
      .backgroundColor(this.pal().sheetBg).shadow(this.dialogShadow())
    }
    .width('100%').height('100%')
    .transition(AppMotion.fadeTransition())
  }

  private approvalCountdown(): string {
    const left: number = rustDeskTerminalApprovalSecondsLeft(this.approvalSince, this.promptNow);
    const minutes: number = Math.floor(left / 60);
    const seconds: number = left % 60;
    return minutes.toString() + ':' + (seconds < 10 ? '0' : '') + seconds.toString();
  }

  @Builder
  OsOverlay() {
    Stack() {
      this.Scrim((): void => {})
      Column() {
        Text(t('rustdesk.rustdeskterminal.0a6d33', undefined, '需要 Windows 账户', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
        Text(t('rustdesk.rustdeskterminal.3726b8', undefined, '对方还没有用户登录', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .margin({ top: AppSpace.xxs, bottom: AppSpace.md })
        Text(tr(RUSTDESK_TERMINAL_OS_ACCOUNT_NOTE, this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .margin({ bottom: AppSpace.md })
        TextInput({ placeholder: t('rustdesk.rustdeskterminal.96c30c', undefined, 'Windows 本地账户', this.i18nRevision), text: this.osUser })
          .enableAutoFill(false).height(AppSize.minTouchTarget).fontSize(AppType.callout.size)
          .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
          .onChange((value: string): void => { this.osUser = value; }).margin({ bottom: AppSpace.md })
        TextInput({ placeholder: t('rustdesk.rustdeskterminal.ffa1bb', undefined, '只用于这一次连接，不保存', this.i18nRevision), text: this.osPassword })
          .type(InputType.Password).enableAutoFill(false).height(AppSize.minTouchTarget).fontSize(AppType.callout.size)
          .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
          .onChange((value: string): void => { this.osPassword = value; })
        Row({ space: AppSpace.md }) {
          AppButton({
            label: t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
            onTap: (): void => { this.cancelOsAccount(); }
          }).layoutWeight(1)
          AppButton({
            label: t('rustdesk.rustdesktunnelconfigsheet.7328de', undefined, '连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
            isEnabled: rustDeskTerminalOsAccountValid(this.osUser, this.osPassword),
            onTap: (): void => { this.submitOsAccount(); }
          }).layoutWeight(1)
        }.margin({ top: AppSpace.lg })
      }
      .width('86%').constraintSize({ maxWidth: 400 }).padding(AppSpace.sheetPadding).borderRadius(AppRadius.xxl)
      .backgroundColor(this.pal().sheetBg).shadow(this.dialogShadow())
    }
    .width('100%').height('100%')
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  BadgeOverlay() {
    Stack() {
      this.Scrim((): void => { this.showBadgeInfo = false; })
      Column() {
        Text(t('rustdesk.rustdeskterminal.230edb', undefined, '设备身份已验证', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
        Text(tr(RUSTDESK_TERMINAL_BADGE_EXPLANATION, this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
          .margin({ top: AppSpace.md, bottom: AppSpace.md })
        Text(rustDeskTerminalFingerprint(this.identityKey)).fontSize(AppType.caption.size).fontFamily('monospace')
          .fontColor(this.pal().text).width('100%').padding(AppSpace.md).backgroundColor(this.pal().surface)
          .borderRadius(AppRadius.md)
        Text(t('rustdesk.rustdeskterminal.7c8719', undefined, '对端公钥指纹', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .margin({ top: AppSpace.xs, bottom: AppSpace.lg })
        AppButton({
          label: t('rustdesk.rustdeskterminal.cb63c6', undefined, '知道了', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
          onTap: (): void => { this.showBadgeInfo = false; }
        })
      }
      .width('86%').constraintSize({ maxWidth: 400 }).padding(AppSpace.sheetPadding).borderRadius(AppRadius.xxl)
      .backgroundColor(this.pal().sheetBg).shadow(this.dialogShadow())
    }
    .width('100%').height('100%')
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  GuideOverlay() {
    Stack() {
      this.Scrim((): void => { this.showGuide = false; })
      Column() {
        Text(t('rustdesk.rustdeskterminal.47d006', undefined, '让终端可用', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
        Text(t('rustdesk.rustdeskterminal.83cb45', undefined, '终端只在「通过 ID 服务器连接，并且服务器为这台设备签名」的连接上运行。', this.i18nRevision)).fontSize(AppType.footnote.size)
          .lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
          .margin({ top: AppSpace.md, bottom: AppSpace.md })
        Text(t('rustdesk.rustdeskterminal.dec078', undefined, '你可以：在主机里取消「直连」，改用 ID 服务器；把服务器密钥换成服务器的公钥（不是共享访问密钥）；自建服务器请确认 hbbs 与被控端用的是同一对密钥。', this.i18nRevision))
          .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
          .margin({ bottom: AppSpace.md })
        Text(t('rustdesk.rustdeskterminal.c362bc', undefined, '不想改配置？用「SSH 连接」：它自带 SSH 加密和主机指纹校验，但被控端需要运行 sshd。', this.i18nRevision))
          .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
          .margin({ bottom: AppSpace.lg })
        AppButton({
          label: t('rustdesk.rustdeskterminal.cb63c6', undefined, '知道了', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
          onTap: (): void => { this.showGuide = false; }
        })
      }
      .width('86%').constraintSize({ maxWidth: 420 }).padding(AppSpace.sheetPadding).borderRadius(AppRadius.xxl)
      .backgroundColor(this.pal().sheetBg).shadow(this.dialogShadow())
    }
    .width('100%').height('100%')
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  MenuOverlay(generation: number, visibility: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.Scrim((): void => { this.showMenu = false; })
      Column() {
        this.MenuRow(t('rustdesk.rustdeskterminal.f04090', undefined, '搜索', this.i18nRevision), false, (): void => { this.searchVisible = true; })
        this.MenuRow(t('rustdesk.rustdeskterminal.de7fb7', undefined, '粘贴', this.i18nRevision), false, (): void => { void this.pasteFromClipboard(); })
        this.MenuRow(this.selectMode ? t('rustdesk.rustdeskterminal.5fb0e0', undefined, '结束选择', this.i18nRevision) : t('rustdesk.rustdeskterminal.d28131', undefined, '选择文本', this.i18nRevision), false, (): void => { this.selectMode = !this.selectMode; })
        this.MenuRow(t('rustdesk.rustdeskterminal.49379e', undefined, '复制选区', this.i18nRevision), false, (): void => { this.copyRequest = this.copyRequest + 1; })
        this.MenuRow(t('rustdesk.rustdeskterminal.c2e7c0', undefined, '复制屏幕内容', this.i18nRevision), false, (): void => { this.copyAllRequest = this.copyAllRequest + 1; })
        Divider().color(this.pal().divider).strokeWidth(AppStroke.hairline)
          .margin({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.xxs, bottom: AppSpace.xxs })
        this.MenuRow(t('rustdesk.rustdeskterminal.3a1765', undefined, '字号 +', this.i18nRevision), false, (): void => { this.fontSizePx = Math.min(28, this.fontSizePx + 1); })
        this.MenuRow(t('rustdesk.rustdeskterminal.a0db7d', undefined, '字号 -', this.i18nRevision), false, (): void => { this.fontSizePx = Math.max(9, this.fontSizePx - 1); })
        Divider().color(this.pal().divider).strokeWidth(AppStroke.hairline)
          .margin({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.xxs, bottom: AppSpace.xxs })
        this.MenuRow(t('rustdesk.rustdeskterminal.403fbe', undefined, '终端设备身份', this.i18nRevision), false, (): void => {
          this.handoffTo('identity', generation, visibility);
        })
        this.MenuRow(t('rustdesk.rustdeskterminal.cfc537', undefined, '关闭终端', this.i18nRevision), true, (): void => { void this.confirmClose(); })
      }
      .width(200).padding({ top: AppSpace.xs, bottom: AppSpace.xs }).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().sheetBg).shadow(appElevation(AppElevationLevel.MID, this.theme !== 'light'))
      .clip(true)
      .margin({ top: this.topSafeHeightVp() + AppSize.minTouchTarget + AppSpace.xs, right: AppSpace.md })
    }
    .width('100%').height('100%')
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  MenuRow(label: string, danger: boolean, action: () => void) {
    Text(label).fontSize(AppType.body.size).fontColor(danger ? this.pal().danger : this.pal().text)
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg })
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .backgroundColor(this.menuPress === label ? this.pal().pressedOverlay : 'rgba(0,0,0,0)')
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.menuPress = label; }
        if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.menuPress = ''; }
      })
      .onClick((): void => { this.showMenu = false; this.menuPress = ''; action(); })
  }
}
