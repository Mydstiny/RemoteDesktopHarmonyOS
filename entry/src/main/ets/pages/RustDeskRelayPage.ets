/**
 * RustDeskRelayPage.ets — RustDesk 中继服务器管理页面 v2
 *
 * v2 改进:
 * - 卡片与首页主机卡同一套外观：圆角方块图标、appElevation、悬停/按压叠色、键盘焦点环、44vp 操作热区
 * - 顶部概览条: 中继/在线/异常/账户统计
 * - PC端 ⋯ popup 菜单替代4个文字按钮 (对齐 SshKeyCard)
 * - 移动端 swipeAction 右滑测试+编辑, 左滑删除 (对齐 KeyVaultPage)
 * - 空状态引导式设计
 * - 展开/折叠动画 + 服务器信息区
 * - 账户行样式对齐 TotpCodeCard
 * - FAB + bindSheet 添加/编辑流程保持不变
 */
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import {
  appUiAccentInk,
  appUiButtonFill,
  appUiLayer,
  appUiOnAccentText
} from '../common/AppUiColorPolicy';
import {
  AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation
} from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppBanner, AppBannerKind } from '../components/ui/AppBanner';
import { AppToastKind, appConfirm, appToast } from '../components/ui/AppFeedback';
import { AppSheetHeader } from '../components/AppSheetHeader';
import { AppSettingsSwitchRow } from '../components/AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../components/SlidingSegment';
import {
  RelayProbeDetail,
  RelayProbeSummary,
  VncGatewayCheckState,
  relayDeleteMessage,
  relayProbeToast,
  relaySaveStageLabel,
  relayEndpointSignature,
  summarizeRustDeskRelayProbe,
  summarizeRustDeskAdvertisedRelayProbe,
  vncGatewayCheckMessage,
  vncGatewayDeleteMessage
} from '../services/RelayDirectoryPolicy';
import { VncHostService } from '../services/VncHostService';
import { socket, webSocket } from '@kit.NetworkKit';
import { parseRustDeskTransportEndpoint, rustDeskIsWebSocket, rustDeskTransportLabel } from '../services/RustDeskTransportEndpointPolicy';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { RustDeskRelayConfig } from '../model/RustDeskRelayConfig';
import { RustDeskProAccountState } from '../model/RustDeskProModels';
import { CloudStore } from '../services/CloudStore';
import {
  RustDeskConnectionContext,
  resolveRustDeskConnectionContext
} from '../services/RustDeskConnectionContextPolicy';
import { HostSyncService } from '../services/HostSyncService';
import { RustDeskProSyncService } from '../services/RustDeskProSyncService';
import {
  normalizeRustDeskProVerificationCode,
  rustDeskProVerificationCodeHint,
  rustDeskProSyncWarning,
  RustDeskProApiError,
  RustDeskProLoginChallenge,
  RustDeskProOidcProvider
} from '../services/RustDeskProApiPolicy';
import {
  rustDeskRelayHealthAddress, rustDeskRelayHealthFamilies,
  rustDeskRelayHealthPort, snapshotSelectedRelay
} from '../services/RustDeskRelayHealthPolicy';
import { Palette, AppMotion, AppTheme, themePalette } from '../common/Theme';
import { ResourceFabPicker } from '../components/resourceadd/ResourceFabPicker';
import { RustDeskRelayImportService, RustDeskRelayImportResult } from '../services/RustDeskRelayImportService';
import {
  RustDeskRelayConnectionKey,
  RustDeskRelayKeyMode,
  RustDeskRelayKeyResolution,
  resolveRustDeskRelayKey,
  rustDeskRelayKeyForConnection
} from '../services/RustDeskRelayKeyPolicy';
import {
  RustDeskRelayKeyVerdict,
  RUSTDESK_RELAY_KEY_PROBE_TIMEOUT_MS,
  rustDeskRelayKeyProbePeerId,
  rustDeskRelayKeyVerdict,
  rustDeskRelayKeyVerdictMessage
} from '../services/RustDeskRelayKeyVerificationPolicy';
import { RustDeskHostEndpoint, resolveRustDeskHostEndpoint } from '../services/RustDeskHostConfigPolicy';
import { RustDeskPresenceResult } from '../types/rdpnapi';
import { util } from '@kit.ArkTS';
import {
  RustDeskAddressBookMode,
  RustDeskControlPlaneProfile,
  RUSTDESK_CONTROL_PLANE_DEFAULT,
  rustDeskAddressBookModeFor,
  rustDeskAddressBookTitle,
  rustDeskControlPlaneProfileDescription,
  rustDeskControlPlaneProfileLabel,
  rustDeskDefaultAddressBookApi,
  rustDeskProfileForAddressBookMode
} from '../services/RustDeskControlPlanePolicy';
import { RustDeskRelayConfigPasteSheet } from '../components/resourceadd/modern/RustDeskRelayConfigPasteSheet';
import { VncGatewayAddFlow } from '../components/resourceadd/VncGatewayAddFlow';
import { VncCertificateTrustManagerSheet } from '../components/VncCertificateTrustManagerSheet';
import { VncGatewayService, VncGatewayView } from '../services/VncGatewayService';
import { VncGatewayValues } from '../services/VncModelPolicy';
import { VncHostValues } from '../services/VncModelPolicy';
import { vncGatewayAvailability } from '../services/VncGatewayProtocolPolicy';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { ExtensionLoader } from '../services/ExtensionLoader';
import {
  VncTrustEndpoint,
  VncTrustView,
  VncTrustService,
  vncStoreIdentityFingerprint
} from '../services/VncTrustService';
import {
  resolveVncTlsEndpoint,
  vncTlsGatewayInput,
  vncTlsHostInput,
  VncTlsEndpointResolution
} from '../services/VncTlsEndpointPolicy';
import {
  classifyVncGatewayHealth,
  VncGatewayHealthResult
} from '../services/VncGatewayHealthPolicy';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  RustDeskRelayCloudSyncOutcome,
  RustDeskRelayCloudSyncState,
  rustDeskRelayCloudSyncMessage,
  rustDeskRelayIdFingerprint,
  RustDeskRelaySaveRecovery,
  RustDeskRelaySaveResult
} from '../services/RustDeskRelaySavePolicy';
import {
  RustDeskRelaySetupCoordinator,
  RustDeskRelaySetupDraft
} from '../services/RustDeskRelaySetupCoordinator';
import { DataMutationStage } from '../services/DataMutationResult';
import { rustDeskRelayDirectoryBottomClearance } from '../services/RustDeskRelayLayoutPolicy';
import { KeyboardStableBox } from '../components/ui/KeyboardStableBox';
import {
  resolveHostAddSheetContentMode,
  resolveHostAddSheetKeyboardAvoidMode
} from '../services/HostAddSheetLayoutPolicy';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tp } from '../services/i18n/I18nService';

class TcpTestResult {
  ok: boolean = false;
  lat: number = 0;
}

/** A short hash for list keys (djb2). */
function relayContentHash(text: string): string {
  let hash: number = 5381;
  for (let i = 0; i < text.length; i++) {
    hash = ((hash << 5) + hash + text.charCodeAt(i)) | 0;
  }
  return (hash >>> 0).toString(36);
}

/** One key check, valid only while the relay still has the endpoint and key it tested. */
interface RelayKeyCheck {
  verdict: RustDeskRelayKeyVerdict;
  signature: string;
}

interface ProSyncToastResult {
  message: string;
  capabilityReady: boolean;
}

interface VncDeepCheckBinding {
  gatewayId: string;
  ownerId: string;
  userId: string;
  storeIdentityFingerprint: string;
  endpointBindingFingerprint: string;
  accountGeneration: number;
  tlsRequired: boolean;
  enabled: boolean;
  repeaterTarget: string;
}


interface RelayFormFieldArgs {
  enabled?: boolean
  label: string;
  hint: string;
  value: string;
  onChange: (v: string) => void;
  password?: boolean;
  numeric?: boolean;
}

interface RelayStatItem {
  label: string;
  value: string;
  color: string;
}

interface RelayIconTileArgs {
  icon: Resource;
  color: string;
  size: number;
}

interface RelaySelectionBarArgs {
  selected: boolean;
}
@Component
export struct RustDeskRelayPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  /** The AI entry, the same on every tab: shown while the account may use the assistant; a tap asks the host page
   * (which owns the AI island) to open it. */
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @Prop @Watch('onAddTrigger') addTrigger: number = 0;
  @Prop @Watch('onRustDeskAddTrigger') rustDeskAddTrigger: number = 0;
  @Prop @Watch('onVncAddTrigger') vncAddTrigger: number = 0;
  @Prop hideTabBar: boolean = false;
  @Prop returnToHostAdd: boolean = false;
  /** > 0: the page is drawn under a parent's title bar of this height (below the top safe area), which replaces
   * its own title. */
  @Prop embeddedHeaderBody: number = 0;
  onReturnToHostAdd: (relayId: string) => void =
    (_relayId: string): void => {};
  /** PC detail 绑定主机 · 查看: the host page shows the hosts that use this relay. */
  onShowRelayHosts: (relayId: string) => void = (_relayId: string): void => {};
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @State relays: RustDeskRelayConfig[] = [];
  @State vncGateways: VncGatewayView[] = [];
  @State expandedRelayIds: string[] = [];
  @State showSheet: boolean = false;
  @State sheetContent: number = 1;  // 1/3/4=RustDesk, 5=protocol picker, 10=VNC Gateway
  @State savedRelayId: string = '';
  @State relayKind: string = 'oss';
  @State editingRelayId: string = '';
  // PC: selected relay object for detail panel (reference change = guaranteed re-render)
  @State selectedPcRelay: RustDeskRelayConfig | null = null;
  @State selectedPcVncGateway: VncGatewayView | null = null;
  // PC popup menu
  @State menuVisibleRelayId: string = '';
  // Relay form
  @State formIdServer: string = '';
  @State formIdPortText: string = '21116';
  @State formRelayServer: string = '';
  @State formRelayPortText: string = '21117';
  @State formApiServer: string = '';
  @State formKey: string = '';
  @State formKeyMode: RustDeskRelayKeyMode = 'auto';
  @State formControlPlaneProfile: RustDeskControlPlaneProfile = RUSTDESK_CONTROL_PLANE_DEFAULT;
  @State showRelayAdvanced: boolean = false;
  // Key verification against hbbs after a save: '' until it ran.
  @State relayKeyChecking: boolean = false;
  @State relayKeyVerdict: string = '';
  @State relayKeyVerdictMessage: string = '';
  @State formTestResult: string = '';
  @State importingRelayConfig: boolean = false;
  @State relaySaving: boolean = false;
  @State relaySaveError: string = '';
  @State relaySaveRecovery: RustDeskRelaySaveRecovery = 'none';
  @State relaySaveDiagnostic: string = '';
  @State relaySaveStage: DataMutationStage = 'idle';
  @State relayCloudSyncState:
    RustDeskRelayCloudSyncState = 'not_configured';
  @State relayCloudFailureKind: string = '';
  @State relayDraftId: string = '';
  @State relaySaveRevision: number = 0;
  // Server Pro account form and local-only account state
  @State proAccounts: RustDeskProAccountState[] = [];
  @State proRelayId: string = '';
  @State proAccountId: string = '';
  @State proCreateNewAccount: boolean = false;
  @State formProServer: string = '';
  @State formProUser: string = '';
  @State formProPwd: string = '';
  /** Second login step (official email_check / tfa_check); memory-only, dropped with the sheet. */
  @State proChallenge: RustDeskProLoginChallenge | null = null;
  @State formProCode: string = '';
  @State formProError: string = '';
  @State proBusy: boolean = false;
  /** Relays being tested; every test entry of a relay is disabled while it is in here. */
  @State testingRelayIds: string[] = [];
  /** The gateway whose certificate a deep check asked to confirm (shown as 确认证书 on its card). */
  @State pendingTrustGatewayId: string = '';
  /** From the sheet's appear to its disappear, closing animation included: no other sheet content may open then. */
  private relaySheetMounted: boolean = false;
  /** Per-endpoint results of this session's tests (the stored record keeps the overall status only). */
  @State relayProbeRevision: number = 0;
  private relayProbeDetails: Map<string, RelayProbeDetail> = new Map<string, RelayProbeDetail>();
  private relayKeyChecks: Map<string, RelayKeyCheck> = new Map<string, RelayKeyCheck>();
  // Bumped whenever the form a running key check belongs to goes away.
  private relayKeyCheckToken: number = 0;
  /** Whether the last key check of a relay carried its account, and why not when it did not. */
  private relayKeyTokenSent: Map<string, boolean> = new Map<string, boolean>();
  private relayKeyAccountReason: Map<string, string> = new Map<string, string>();
  // The API address typed before choosing 不使用, restored when switching back.
  private apiServerBeforeNone: string = '';
  @State proSyncingIds: string[] = [];
  /** Pro login worked for the address book but not for connections: said in the sheet, which stays open. */
  @State formProNotice: string = '';
  @State proOidcProviders: RustDeskProOidcProvider[] = [];
  @State proOidcApiServer: string = '';
  @State proOidcWaiting: boolean = false;
  @State relayCloudRetrying: boolean = false;
  @State formTestOk: boolean = false;
  /** The window's height, for scroll areas in sheets. */
  @State pageViewportHeight: number = 0;
  /** The card or list row under the pointer / finger ('' for none), for its hover and press look. */
  @State hoveredCardKey: string = '';
  @State pressedCardKey: string = '';
  /** The relay form field that has keyboard focus (its label), for its accent outline. */
  @State focusedRelayField: string = '';
  /** Runs once the sheet has closed (a test or a recheck that must not start under a closing sheet). */
  private afterSheetDismiss: (() => void) | null = null;
  @State relaySheetClosing: boolean = false;
  /** The relay form and the Pro sign-in as opened: a difference is input closing would throw away. */
  private relayFormBaseline: string = '';
  private proFormBaseline: string = '';
  private proLoginAttempt: number = 0;
  /** Unsaved input reported by the paste sheet and the VNC gateway flow. */
  private pasteConfigDirty: boolean = false;
  private vncGatewayDirty: boolean = false;
  /** Counts sheet dismissals: a 放弃 question answered after its sheet went away does nothing. */
  private relaySheetDismissCount: number = 0;
  @State relayViewRevision: number = 0;
  @State proViewRevision: number = 0;
  @State vncViewRevision: number = 0;
  @State editingVncGateway: VncGatewayView | null = null;
  /** The add flow was reached through 添加中继服务器's picker, so its back returns there (as host-add flows do). */
  @State vncGatewayFromPicker: boolean = false;
  @State relayFormFromPicker: boolean = false;
  @State testingVncGatewayId: string = '';
  @State testingVncGatewayRequestId: number = 0;
  @State vncTestResultId: string = '';
  /** The last VNC Gateway check: its state, its message in words and its code (shown small, for support). */
  @State vncTestState: VncGatewayCheckState = '';
  @State vncTestResult: string = '';
  @State vncTestCode: string = '';
  private pendingHostAddReturnRelayId: string = '';
  private srv: HostSyncService = HostSyncService.getInstance();
  private proSync: RustDeskProSyncService = RustDeskProSyncService.getInstance();
  private vncGatewayService: VncGatewayService = VncGatewayService.getInstance();
  private vncTrustService: VncTrustService = VncTrustService.getInstance();
  private extensionLoader: ExtensionLoader = ExtensionLoader.getInstance();
  private relayImporter: RustDeskRelayImportService = new RustDeskRelayImportService();
  private relaySetup: RustDeskRelaySetupCoordinator =
    RustDeskRelaySetupCoordinator.getInstance();
  private dataUnsubscribe: (() => void) | null = null;
  private proDataUnsubscribe: (() => void) | null = null;
  private vncDataUnsubscribe: (() => void) | null = null;
  private vncDeepBinding: VncDeepCheckBinding | null = null;
  private pendingVncTrustEndpoint: VncTrustEndpoint | null = null;
  private pendingVncTrustFingerprint: string = '';
  private pendingVncTrustBinding: VncDeepCheckBinding | null = null;
  private vncDeepAttemptGeneration: number = 0;
  private pageActive: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }
  private font(): string { return AppTheme.fontFamily; }
  private topSafeH(): number { return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH; }
  private titleBarH(): number { return this.topSafeH() + 66; }
  private titleOffsetY(): number { return 8; }
  private contentTopSpacer(): number {
    return this.embeddedHeaderBody > 0 ? this.topSafeH() + this.embeddedHeaderBody + 12 : this.titleBarH() + 14;
  }

  aboutToAppear(): void {
    this.pageActive = true;
    const context = getContext(this) as common.Context;
    this.vncGatewayService.init(context);
    this.vncTrustService.init(context);
    this.proSync.init(getContext(this) as common.Context);
    this.registerDataRefreshListener();
    this.load();
    this.loadProAccounts();
    this.srv.whenReady().then((): void => {
      if (this.pageActive) { this.load(); }
    });
  }
  onPageShow(): void { this.load(); }
  aboutToDisappear(): void {
    this.pageActive = false;
    this.vncDeepAttemptGeneration += 1;
    if (this.testingVncGatewayRequestId > 0) {
      this.extensionLoader.cancelVncGatewayDeep(this.testingVncGatewayRequestId);
      this.testingVncGatewayRequestId = 0;
    }
    this.testingVncGatewayId = '';
    this.vncDeepBinding = null;
    this.vncTestResultId = '';
    this.vncTestState = '';
    this.vncTestResult = '';
    this.vncTestCode = '';
    this.pendingVncTrustEndpoint = null;
    this.pendingVncTrustFingerprint = '';
    this.pendingVncTrustBinding = null;
    if (this.dataUnsubscribe) {
      this.dataUnsubscribe();
      this.dataUnsubscribe = null;
    }
    if (this.proDataUnsubscribe) {
      this.proDataUnsubscribe();
      this.proDataUnsubscribe = null;
    }
    if (this.vncDataUnsubscribe) {
      this.vncDataUnsubscribe();
      this.vncDataUnsubscribe = null;
    }
  }
  private registerDataRefreshListener(): void {
    if (!this.dataUnsubscribe) {
      this.dataUnsubscribe = this.srv.onDataChange((): void => {
        this.load();
        this.loadProAccounts();
      });
    }
    if (!this.proDataUnsubscribe) {
      this.proDataUnsubscribe = this.proSync.onDataChange((): void => {
        if (this.pageActive) { this.loadProAccounts(); }
      });
    }
    if (!this.vncDataUnsubscribe) {
      this.vncDataUnsubscribe = this.vncGatewayService.onChange((): void => {
        this.invalidateVncDeepCheck();
        if (this.pageActive) { this.loadVncGateways(); }
      });
    }
  }
  private load(): void {
    const selectedRelayId = this.selectedPcRelay ? this.selectedPcRelay.id : '';
    const nextRelays = this.srv.getAllRelays().map((relay: RustDeskRelayConfig): RustDeskRelayConfig =>
      RustDeskRelayConfig.fromJSON(relay.toJSON()));
    this.relays = nextRelays;
    this.relayViewRevision += 1;
    if (selectedRelayId !== '') {
      this.selectedPcRelay = snapshotSelectedRelay(nextRelays, selectedRelayId);
    }
    this.loadVncGateways();
  }

  private loadVncGateways(): void {
    const selectedGatewayId: string = this.selectedPcVncGateway ? this.selectedPcVncGateway.id : '';
    this.vncGateways = this.vncGatewayService.list().map((gateway: VncGatewayView): VncGatewayView => ({
      id: gateway.id, userId: gateway.userId, label: gateway.label, transport: gateway.transport,
      host: gateway.host, port: gateway.port, path: gateway.path, repeaterMode: gateway.repeaterMode,
      targetId: gateway.targetId, tls: gateway.tls, enabled: gateway.enabled,
      createdAt: gateway.createdAt, updatedAt: gateway.updatedAt, syncVersion: gateway.syncVersion,
      tokenConfigured: gateway.tokenConfigured
    }));
    this.vncViewRevision += 1;
    if (selectedGatewayId !== '') {
      const next: VncGatewayView | undefined = this.vncGateways.find(
        (gateway: VncGatewayView): boolean => gateway.id === selectedGatewayId);
      this.selectedPcVncGateway = next === undefined ? null : next;
    }
  }
  private loadProAccounts(): void {
    this.proAccounts = this.proSync.getAccounts();
    this.proViewRevision += 1;
  }
  onAddTrigger(): void {
    if (this.addTrigger > 0) { this.openAddRelaySheet(); }
  }

  onRustDeskAddTrigger(): void {
    if (this.rustDeskAddTrigger > 0) { this.openRustDeskRelaySheet(); }
  }

  onVncAddTrigger(): void {
    if (this.vncAddTrigger > 0) { this.openVncGatewaySheet(); }
  }

  // ==================== Stats ====================

  private onlineCount(): number {
    let c = 0;
    this.relays.forEach((r: RustDeskRelayConfig) => { if (r.healthStatus === 'online') { c++; } });
    return c;
  }
  private errorCount(): number {
    let c = 0;
    this.relays.forEach((r: RustDeskRelayConfig) => { if (r.healthStatus === 'offline' || r.healthStatus === 'error') { c++; } });
    return c;
  }
  private totalAccountCount(): number {
    let c = 0;
    this.relays.forEach((r: RustDeskRelayConfig) => { c += this.accountCountForRelay(r.id); });
    return c;
  }
  private totalHostCount(): number {
    let c = 0;
    this.relays.forEach((r: RustDeskRelayConfig) => { c += this.hostCountForRelay(r.id); });
    return c;
  }
  private totalRelayCount(): number {
    return this.relays.length + this.vncGateways.length;
  }

  // ==================== Expand / Collapse ====================

  private isRelayExpanded(id: string): boolean { return this.expandedRelayIds.includes(id); }
  private toggleRelayExpanded(id: string): void {
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), () => {
      if (this.isRelayExpanded(id)) {
        this.expandedRelayIds = this.expandedRelayIds.filter((relayId: string): boolean => relayId !== id);
      } else {
        const ids: string[] = this.expandedRelayIds.slice();
        ids.push(id);
        this.expandedRelayIds = ids;
      }
    });
  }

  // ==================== Status helpers ====================

  private relayStatusColor(relay: RustDeskRelayConfig): string {
    if (this.isRelayTesting(relay.id)) { return this.pal().text3; }
    if (relay.healthStatus === 'online') { return this.pal().success; }
    if (relay.healthStatus === 'offline' || relay.healthStatus === 'error') { return this.pal().danger; }
    return this.pal().text3;
  }

  private isRelayTesting(id: string): boolean { return this.testingRelayIds.indexOf(id) >= 0; }

  private setRelayTesting(id: string, testing: boolean): void {
    const next: string[] = this.testingRelayIds.filter((item: string): boolean => item !== id);
    if (testing) { next.push(id); }
    this.testingRelayIds = next;
  }

  /** This session's per-endpoint result of a relay, while it is still the record's latest result. */
  private relayProbeDetail(relay: RustDeskRelayConfig, _revision: number): RelayProbeDetail | undefined {
    const detail: RelayProbeDetail | undefined = this.relayProbeDetails.get(relay.id);
    return detail !== undefined && detail.checkedAt === relay.healthCheckedAt ? detail : undefined;
  }

  private relayStatusLabel(relay: RustDeskRelayConfig): string {
    if (this.isRelayTesting(relay.id)) { return t('rustdesk.rustdeskrelaypage.769ff6', undefined, '正在检测…', this.i18nRevision); }
    if (relay.healthStatus === 'online') {
      return relay.healthLatency > 0 ? t('rustdesk.rustdeskrelaypage.f998db', undefined, '在线 · ', this.i18nRevision) + relay.healthLatency + 'ms' : t('rustdesk.rustdeskrelaypage.0373ff', undefined, '在线', this.i18nRevision);
    }
    if (relay.healthStatus === 'offline') { return t('rustdesk.rustdeskrelaypage.211357', undefined, '离线', this.i18nRevision); }
    if (relay.healthStatus === 'error') { return t('rustdesk.rustdeskrelaypage.b3b53a', undefined, '部分不可达', this.i18nRevision); }
    return t('rustdesk.rustdeskrelaypage.90b749', undefined, '未检测', this.i18nRevision);
  }

  private relayKindForProfile(profile: RustDeskControlPlaneProfile): string {
    if (profile === 'official_server_pro_token') { return 'pro'; }
    if (profile === 'third_party_control_plane' ||
      profile === 'third_party_api_only') { return 'advanced'; }
    return 'oss';
  }

  private relayCheckedAtLabel(relay: RustDeskRelayConfig): string {
    if (relay.healthCheckedAt <= 0) { return ''; }
    const diff: number = Date.now() - relay.healthCheckedAt;
    if (diff < 60000) { return t('rustdesk.rustdeskrelaypage.9e6366', undefined, '刚刚', this.i18nRevision); }
    if (diff < 3600000) { return Math.floor(diff / 60000) + t('rustdesk.rustdeskrelaypage.7c7355', undefined, '分钟前', this.i18nRevision); }
    if (diff < 86400000) { return Math.floor(diff / 3600000) + t('rustdesk.rustdeskrelaypage.7814a2', undefined, '小时前', this.i18nRevision); }
    return Math.floor(diff / 86400000) + t('rustdesk.rustdeskrelaypage.d85226', undefined, '天前', this.i18nRevision);
  }

  private vncGatewayStatusLabel(gateway: VncGatewayView): string {
    if (!gateway.enabled) { return t('rustdesk.rustdeskrelaypage.6c7dcb', undefined, '已停用', this.i18nRevision); }
    if (this.testingVncGatewayId === gateway.id) { return t('rustdesk.rustdeskrelaypage.769ff6', undefined, '正在检测…', this.i18nRevision); }
    const availability = vncGatewayAvailability(gateway.transport, gateway.tls,
      gateway.tokenConfigured, gateway.repeaterMode);
    if (!availability.enabled) { return t('rustdesk.rustdeskdiagnosticshud.beff4a', undefined, '不可用', this.i18nRevision); }
    if (this.vncTestResultId === gateway.id && this.vncTestState === 'ok') { return this.vncTestResult; }
    if (this.vncTestResultId === gateway.id && this.vncTestState === 'failed') { return this.vncTestResult; }
    if (this.vncTestResultId === gateway.id && this.vncTestState === 'cancelled') { return t('rustdesk.rustdeskrelaypage.6cbede', undefined, '检查已取消', this.i18nRevision); }
    return t('rustdesk.rustdeskrelaypage.ed25a0', undefined, '未检测 · 协议未验证', this.i18nRevision);
  }

  private vncGatewayStatusColor(gateway: VncGatewayView): string {
    if (!gateway.enabled) { return this.pal().text3; }
    const availability = vncGatewayAvailability(gateway.transport, gateway.tls,
      gateway.tokenConfigured, gateway.repeaterMode);
    if (!availability.enabled) { return this.pal().danger; }
    if (this.vncTestResultId === gateway.id && this.vncTestState === 'ok') { return this.pal().success; }
    if (this.vncTestResultId === gateway.id && this.vncTestState === 'failed') { return this.pal().danger; }
    return this.pal().text3;
  }

  /** Sets the shown VNC Gateway check result: the message in words, the code kept for support. */
  private setVncCheck(gatewayId: string, state: VncGatewayCheckState, message: string, code: string = ''): void {
    this.vncTestResultId = gatewayId;
    this.vncTestState = state;
    this.vncTestResult = state === 'running' || state === 'cancelled' ? message : vncGatewayCheckMessage(code, message);
    this.vncTestCode = state === 'failed' ? code : '';
  }

  /** The certificate of this gateway's last check is waiting to be confirmed. */
  private gatewayAwaitsCertificate(gateway: VncGatewayView): boolean {
    return this.pendingTrustGatewayId === gateway.id;
  }

  private clearPendingTrust(): void {
    this.pendingVncTrustEndpoint = null;
    this.pendingVncTrustFingerprint = '';
    this.pendingVncTrustBinding = null;
    this.pendingTrustGatewayId = '';
  }

  private gatewayHostCount(gatewayId: string): number {
    try {
      return VncHostService.getInstance().list().filter((host): boolean => host.gatewayId === gatewayId).length;
    } catch (_error) {
      return 0;
    }
  }

  /** Why a test result was not written: the address changed meanwhile, or the record could not be saved. */
  private unsavedProbeMessage(id: string, tested: string): string {
    const current: RustDeskRelayConfig | undefined =
      this.srv.getAllRelays().find((item: RustDeskRelayConfig): boolean => item.id === id);
    if (current === undefined) { return t('rustdesk.rustdeskrelaypage.8777de', undefined, '这个中继已被删除', this.i18nRevision); }
    return relayEndpointSignature(current.idServer, current.idServerPort, current.relayServer, current.relayPort) !== tested ?
      t('rustdesk.rustdeskrelaypage.fcbdf4', undefined, '中继地址刚刚改过，请重新测试', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.68ccc6', undefined, '测试结果没有保存，请重试', this.i18nRevision);
  }

  /** List keys: a card is rebuilt only when what it shows changed, not on every reload. */
  private relayCardKey(relay: RustDeskRelayConfig): string {
    return relay.id + ':' + relayContentHash(JSON.stringify(relay.toJSON())) + ':' +
      this.hostCountForRelay(relay.id).toString();
  }

  private gatewayCardKey(gateway: VncGatewayView): string {
    return gateway.id + ':' + relayContentHash(gateway.label + '|' + gateway.host + '|' + gateway.port.toString() +
      '|' + gateway.path + '|' + gateway.targetId + '|' + gateway.tls.toString() + '|' + gateway.enabled.toString() +
      '|' + gateway.tokenConfigured.toString() + '|' + gateway.updatedAt.toString());
  }

  private copyDiagnostic(text: string): void {
    try {
      pasteboard.getSystemPasteboard().setDataSync(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      appToast(t('rustdesk.rustdeskrelaypage.b56895', undefined, '诊断信息已复制', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (_error) {
      appToast(t('rustdesk.rustdeskrelaypage.f2c6b5', undefined, '复制失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  /** Sheet bodies scroll inside the window, so the buttons below them stay reachable (landscape, keyboard). */
  private sheetScrollMaxHeight(): number {
    const viewport: number = this.pageViewportHeight > 0 ? this.pageViewportHeight : 720;
    return Math.max(220, Math.round(viewport * 0.86) - 190);
  }

  private gatewayAvailability(gateway: VncGatewayView) {
    return vncGatewayAvailability(gateway.transport, gateway.tls,
      gateway.tokenConfigured, gateway.repeaterMode);
  }

  private redactedVncTarget(value: string): string {
    const normalized: string = value.trim();
    if (normalized.length <= 4) { return normalized === '' ? t('rustdesk.rustdeskrelaypage.287a1d', undefined, '未填写', this.i18nRevision) : '•••'; }
    return normalized.substring(0, 2) + '…' + normalized.substring(normalized.length - 2);
  }

  private hostCountForRelay(relayId: string): number {
    let count = 0;
    this.srv.getAllHosts().forEach((h) => {
      if (h.rustdeskRelayId === relayId) { count++; }
    });
    return count;
  }

  private hostCountForAccount(relayId: string, accountId: string): number {
    let count = 0;
    this.srv.getAllHosts().forEach((h) => {
      if (h.rustdeskRelayId === relayId && h.rustdeskAccountId === accountId) { count++; }
    });
    return count;
  }

  private accountCountForRelay(relayId: string): number {
    return this.proAccountsForRelay(relayId).length;
  }

  // ==================== Sheet openers ====================

  private openAddRelaySheet(): void {
    if (this.relaySheetClosing) { return; }
    this.resetRelayForm();
    this.relayKind = 'oss';
    // Keep the released RustDesk entry contract while exposing VNC as a
    // separate add action. The directory itself has no protocol filter.
    this.sheetContent = 5;
    this.showSheet = true;
  }

  private openRustDeskRelaySheet(): void {
    if (this.relaySheetClosing) { return; }
    this.resetRelayForm();
    this.relayFormFromPicker = false;
    this.relayKind = 'oss';
    this.sheetContent = 1;
    this.showSheet = true;
  }

  private openVncGatewaySheet(fromPicker: boolean = false): void {
    if (this.relaySheetClosing) { return; }
    this.vncGatewayDirty = false;
    this.editingVncGateway = null;
    this.vncGatewayFromPicker = fromPicker;
    this.sheetContent = 10;
    this.showSheet = true;
  }

  private closeSheet(): void {
    if (!this.showSheet) { return; }
    this.proLoginAttempt++;
    this.proOidcWaiting = false;
    this.relaySheetClosing = true;
    this.showSheet = false;
  }

  private finishSheetDismiss(): void {
    const returnToHostAdd: boolean =
      this.returnToHostAdd;
    const returnRelayId: string =
      this.pendingHostAddReturnRelayId;
    this.pendingHostAddReturnRelayId = '';
    this.relaySheetClosing = false;
    this.relaySheetDismissCount++;
    this.sheetContent = 1;
    this.pasteConfigDirty = false;
    this.vncGatewayDirty = false;
    this.resetRelayForm();
    this.proRelayId = '';
    this.proAccountId = '';
    this.proCreateNewAccount = false;
    this.formProServer = '';
    this.formProUser = '';
    this.formProPwd = '';
    this.proChallenge = null;
    this.formProCode = '';
    this.formProError = '';
    this.proBusy = false;
    this.savedRelayId = '';
    this.editingVncGateway = null;
    this.vncGatewayFromPicker = false;
    this.relayFormFromPicker = false;
    this.formProNotice = '';
    this.proOidcProviders = [];
    this.proOidcWaiting = false;
    this.relayCloudRetrying = false;
    // A deep check that is running keeps running, and the last result stays shown: only the sheet resets.
    this.load();
    this.loadProAccounts();
    if (returnToHostAdd) {
      this.onReturnToHostAdd(returnRelayId);
    }
    const next: (() => void) | null = this.afterSheetDismiss;
    this.afterSheetDismiss = null;
    if (next !== null) { next(); }
  }

  private openEditRelaySheet(relay: RustDeskRelayConfig): void {
    if (this.relaySheetClosing) { return; }
    this.menuVisibleRelayId = '';
    this.relayFormFromPicker = false;
    this.editingRelayId = relay.id;
    this.relayDraftId = relay.id;
    this.formIdServer = relay.idServer;
    this.formIdPortText = relay.idServerPort.toString();
    this.formRelayServer = relay.relayServer;
    this.formRelayPortText = relay.relayPort.toString();
    this.formApiServer = relay.apiServer;
    this.formKey = relay.key;
    this.formKeyMode = resolveRustDeskRelayKey(relay.key, relay.keyMode, false).mode;
    this.formControlPlaneProfile = relay.controlPlaneProfile;
    this.relayKind = this.relayKindForProfile(relay.controlPlaneProfile);
    this.relayFormBaseline = this.relayFormSnapshot();
    // Advanced opens only when the relay actually uses something in it.
    this.showRelayAdvanced = relay.idServerPort !== 21116 || relay.relayServer.trim() !== '' ||
      relay.keyMode === 'shared_access_key' || relay.controlPlaneProfile === 'third_party_control_plane';
    this.cancelRelayKeyCheck();
    this.apiServerBeforeNone = '';
    this.formTestResult = '';
    this.relaySaveError = '';
    this.relaySaveRecovery = 'none';
    this.relaySaveDiagnostic = '';
    this.relaySaving = false;
    this.relaySaveStage = 'idle';
    this.relayCloudSyncState = 'not_configured';
    this.relayCloudFailureKind = '';
    this.sheetContent = 1;
    this.showSheet = true;
  }

  private openEditVncGatewaySheet(gateway: VncGatewayView): void {
    if (this.relaySheetClosing) { return; }
    this.vncGatewayDirty = false;
    this.editingVncGateway = gateway;
    this.vncGatewayFromPicker = false;
    this.sheetContent = 10;
    this.showSheet = true;
  }


  private proAccountsForRelay(relayId: string): RustDeskProAccountState[] {
    return this.proAccounts.filter((account: RustDeskProAccountState): boolean => account.relayId === relayId);
  }

  private preferredProAccountForRelay(relayId: string): RustDeskProAccountState | undefined {
    const accounts = this.proAccountsForRelay(relayId);
    if (accounts.length === 0) { return undefined; }
    let preferred = accounts[0];
    for (let i = 1; i < accounts.length; i++) {
      const candidate = accounts[i];
      if (candidate.lastLoginAt > preferred.lastLoginAt ||
        (candidate.lastLoginAt === preferred.lastLoginAt && candidate.lastSyncAt > preferred.lastSyncAt)) {
        preferred = candidate;
      }
    }
    return preferred;
  }

  private proSheetRelay(): RustDeskRelayConfig | undefined {
    return this.relays.find((item: RustDeskRelayConfig): boolean => item.id === this.proRelayId);
  }

  private proSheetIsServerPro(): boolean {
    const relay: RustDeskRelayConfig | undefined = this.proSheetRelay();
    return relay !== undefined && relay.controlPlaneProfile === 'official_server_pro_token';
  }

  private proSheetTitle(): string {
    return this.proSheetIsServerPro() ? ' Server Pro ' : t('rustdesk.rustdeskrelaypage.b53b0d', undefined, '地址簿', this.i18nRevision);
  }

  private proSheetDescription(): string {
    if (this.proSheetIsServerPro()) {
      return t('rustdesk.rustdeskrelaypage.ed99b8', undefined, '使用 Server Pro 网页控制台的账号：同步地址簿，连接时附带账号令牌。', this.i18nRevision);
    }
    return t('rustdesk.rustdeskrelaypage.7d8b7a', undefined, '支持 Server Pro 与 rustdesk-api 等兼容服务：只同步设备列表，连接仍使用中继 Key。', this.i18nRevision);
  }

  private proSheetAccount(): RustDeskProAccountState | undefined {
    if (this.proAccountId === '' || this.proCreateNewAccount) { return undefined; }
    return this.proAccounts.find((item: RustDeskProAccountState): boolean => item.id === this.proAccountId);
  }

  private proAgoLabel(at: number): string {
    const diff: number = Date.now() - at;
    if (diff < 60000) { return t('rustdesk.rustdeskrelaypage.9e6366', undefined, '刚刚', this.i18nRevision); }
    if (diff < 3600000) { return Math.floor(diff / 60000) + t('rustdesk.rustdeskrelaypage.7230a5', undefined, ' 分钟前', this.i18nRevision); }
    if (diff < 86400000) { return Math.floor(diff / 3600000) + t('rustdesk.rustdeskrelaypage.53119a', undefined, ' 小时前', this.i18nRevision); }
    return Math.floor(diff / 86400000) + t('rustdesk.rustdeskrelaypage.73a4bf', undefined, ' 天前', this.i18nRevision);
  }

  private proAccountServerLabel(account: RustDeskProAccountState): string {
    return account.serverUrl.replace(/^https?:\/\//i, '').replace(/\/+$/, '');
  }

  private proAccountSyncLabel(account: RustDeskProAccountState): string {
    if (this.proSyncingIds.indexOf(account.id) >= 0) { return t('rustdesk.rustdeskrelaypage.6a3d67', undefined, '正在同步设备…', this.i18nRevision); }
    const devices: string = this.hostCountForAccount(account.relayId, account.id).toString() + t('rustdesk.rustdeskrelaypage.a6fc1e', undefined, ' 台设备', this.i18nRevision);
    if (account.lastSyncAt <= 0) { return t('rustdesk.rustdeskrelaypage.d318c6', undefined, '尚未同步 · ', this.i18nRevision) + devices; }
    return t('rustdesk.rustdeskrelaypage.862d6c', undefined, '上次同步 ', this.i18nRevision) + this.proAgoLabel(account.lastSyncAt) + ' · ' + devices;
  }

  /** The relay card's address-book heading: Server Pro only when the relay is one. */
  private addressBookHeading(relay: RustDeskRelayConfig): string {
    return relay.controlPlaneProfile === 'official_server_pro_token' ? t('rustdesk.rustdeskrelaypage.4c9bf2', undefined, 'Server Pro 地址簿', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.b53b0d', undefined, '地址簿', this.i18nRevision);
  }

  private proStatusLabel(account: RustDeskProAccountState): string {
    if (account.loginStatus === 'logged_in') { return t('rustdesk.rustdeskrelaypage.00e69b', undefined, '已登录', this.i18nRevision); }
    if (account.loginStatus === 'expired') { return t('rustdesk.rustdeskrelaypage.16833e', undefined, '登录已失效', this.i18nRevision); }
    return t('rustdesk.rustdeskrelaypage.e8041a', undefined, '未登录', this.i18nRevision);
  }

  private proStatusColor(account: RustDeskProAccountState): string {
    if (account.loginStatus === 'logged_in') { return this.pal().success; }
    if (account.loginStatus === 'expired') { return this.pal().danger; }
    return this.pal().text3;
  }

  private openProAccountSheet(relay: RustDeskRelayConfig, account?: RustDeskProAccountState): void {
    if (this.relaySheetClosing) { return; }
    this.proLoginAttempt++;
    this.formProNotice = '';
    this.proOidcProviders = [];
    this.proOidcWaiting = false;
    // A relay normally has one Pro identity.  The compact header used to
    // open a fresh account every time, leaving the first endpoint/token in
    // the credential store and making later syncs look stale.  Reuse the
    // existing account when the caller did not provide one explicitly.
    const storedAccount = account ?? this.preferredProAccountForRelay(relay.id);
    this.proRelayId = relay.id;
    this.proAccountId = storedAccount ? storedAccount.id : '';
    this.proCreateNewAccount = false;
    this.formProServer = storedAccount ? storedAccount.serverUrl :
      (relay.apiServer.trim() !== '' ? relay.apiServer : rustDeskDefaultAddressBookApi(relay.idServer));
    this.formProUser = storedAccount ? storedAccount.username : '';
    this.formProPwd = '';
    this.proChallenge = null;
    this.formProCode = '';
    this.formProError = '';
    this.proBusy = false;
    this.proFormBaseline = this.proFormSnapshot();
    this.sheetContent = 3;
    this.showSheet = true;
  }

  private openNewProAccountSheet(relay: RustDeskRelayConfig): void {
    if (this.relaySheetClosing) { return; }
    this.proLoginAttempt++;
    this.formProNotice = '';
    this.proOidcProviders = [];
    this.proOidcWaiting = false;
    this.proRelayId = relay.id;
    this.proAccountId = '';
    this.proCreateNewAccount = true;
    this.formProServer = relay.apiServer.trim() !== '' ? relay.apiServer :
      rustDeskDefaultAddressBookApi(relay.idServer);
    this.formProUser = '';
    this.formProPwd = '';
    this.proChallenge = null;
    this.formProCode = '';
    this.formProError = '';
    this.proBusy = false;
    this.proFormBaseline = this.proFormSnapshot();
    this.sheetContent = 3;
    this.showSheet = true;
  }

  private proSyncToastResult(
    accountId: string,
    count: number,
    loginFlow: boolean
  ): ProSyncToastResult {
    const status = this.proSync.getConnectionCapabilityStatus(accountId);
    const account = this.proSync.getAccount(accountId);
    if (account !== undefined && account.loginStatus === 'logged_in' && account.lastSyncError !== '') {
      return { capabilityReady: false, message: rustDeskProSyncWarning(account.lastSyncError) };
    }
    if (status !== undefined && status.tokenProjected) {
      return {
        capabilityReady: true,
        message: loginFlow
          ? (count > 0
            ? t('rustdesk.rustdeskrelaypage.f7cd4d', undefined, '已登录并同步 ', this.i18nRevision) + tp('rustdesk.synced_device_count_usable', count, undefined, '{count} 台设备，连接时可以使用这个账号', this.i18nRevision)
            : t('rustdesk.rustdeskrelaypage.e6b0e1', undefined, '已登录，地址簿为空；连接时可以使用这个账号', this.i18nRevision))
          : (count > 0
            ? t('rustdesk.rustdeskrelaypage.4a3c56', undefined, '已同步 ', this.i18nRevision) + count.toString() + t('rustdesk.rustdeskrelaypage.a6fc1e', undefined, ' 台设备', this.i18nRevision)
            : t('rustdesk.rustdeskrelaypage.d28a04', undefined, '同步完成', this.i18nRevision))
      };
    }
    if (status !== undefined && !status.requiresAccount) {
      // Address-book-only: syncing the device list is the whole job, and the
      // connection deliberately keeps using the relay Key alone.
      return {
        capabilityReady: true,
        message: loginFlow
          ? (count > 0 ? t('rustdesk.rustdeskrelaypage.f7cd4d', undefined, '已登录并同步 ', this.i18nRevision) + count.toString() + t('rustdesk.rustdeskrelaypage.a6fc1e', undefined, ' 台设备', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.991b05', undefined, '已登录，地址簿暂时为空', this.i18nRevision))
          : (count > 0 ? t('rustdesk.rustdeskrelaypage.4a3c56', undefined, '已同步 ', this.i18nRevision) + count.toString() + t('rustdesk.rustdeskrelaypage.a6fc1e', undefined, ' 台设备', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.6fc5f1', undefined, '同步完成，没有新设备', this.i18nRevision))
      };
    }
    // The account did not check out against this relay: connections still go
    // ahead with the Key alone (no token), which third-party panels and resold
    // sub-panels accept; only a server that insists on a login will refuse.
    return {
      capabilityReady: false,
      message: (count > 0 ? t('rustdesk.rustdeskrelaypage.f7cd4d', undefined, '已登录并同步 ', this.i18nRevision) + tp('rustdesk.synced_device_count', count, undefined, '{count} 台设备。', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.b146d2', undefined, '已登录，地址簿已同步。', this.i18nRevision)) +
        t('rustdesk.rustdeskrelaypage.6568a3', undefined, '本次尚未满足携带账号的条件。请核对中继 Key、API 地址及绑定的账号；如果服务器要求登录，请完成这些配置后重试。', this.i18nRevision)
    };
  }

  // ==================== Relay CRUD ====================

  private resetRelayForm(): void {
    this.apiServerBeforeNone = '';
    this.editingRelayId = ''; this.formIdServer = ''; this.formIdPortText = '21116';
    this.formRelayServer = ''; this.formRelayPortText = '21117';
    this.formApiServer = ''; this.formKey = ''; this.formKeyMode = 'auto';
    this.formControlPlaneProfile = RUSTDESK_CONTROL_PLANE_DEFAULT; this.formTestResult = ''; this.formTestOk = false;
    this.showRelayAdvanced = false;
    this.relayDraftId = this.relaySetup.nextDraftId();
    this.relaySaving = false; this.relaySaveError = ''; this.relaySaveRecovery = 'none';
    this.relaySaveDiagnostic = ''; this.relaySaveStage = 'idle';
    this.relayCloudSyncState = 'not_configured';
    this.relayCloudFailureKind = '';
    this.cancelRelayKeyCheck();
    this.relayFormBaseline = this.relayFormSnapshot();
  }

  /** Clears a shown verdict (the form changed); a check still running is not affected. */
  private clearRelayKeyVerdict(): void {
    this.relayKeyVerdict = '';
    this.relayKeyVerdictMessage = '';
  }

  /** Forgets a running check: its late answer belongs to a form that is gone. */
  private cancelRelayKeyCheck(): void {
    this.relayKeyCheckToken++;
    this.relayKeyChecking = false;
    this.clearRelayKeyVerdict();
  }

  private relayFormSnapshot(): string {
    return JSON.stringify([this.formIdServer, this.formIdPortText, this.formRelayServer, this.formRelayPortText,
      this.formApiServer, this.formKey, this.formKeyMode, this.formControlPlaneProfile]);
  }

  /** Live feedback under the Key field: what will be sent, before the server is asked. */
  private formKeyStatus(): string {
    if (this.formKeyMode === 'shared_access_key') {
      return this.formKey.length === 0 ? t('rustdesk.rustdeskrelaypage.530b52', undefined, '共享密钥不能为空', this.i18nRevision) :
        t('rustdesk.rustdeskrelaypage.9225ac', undefined, '共享密钥模式：按原样发送，不验证服务器身份。只有服务器启动参数 -k 是自定义文本时才需要它。', this.i18nRevision);
    }
    const resolved: RustDeskRelayKeyResolution = resolveRustDeskRelayKey(this.formKey, this.formKeyMode, false);
    if (!resolved.ok) { return resolved.error; }
    if (resolved.detection === 'empty') {
      return t('rustdesk.rustdeskrelaypage.5f1c55', undefined, '还没有填写 Key。自建 RustDesk 服务器默认要求 Key，留空会被拒绝；服务器 id_ed25519.pub 文件里的内容就是 Key。', this.i18nRevision);
    }
    if (resolved.detection === 'server_secret_key') {
      return t('rustdesk.rustdeskrelaypage.7f48d7', undefined, '已识别为服务器密钥材料，会自动换算成公钥发送。', this.i18nRevision);
    }
    if (resolved.detection === 'shared_access_key') {
      return t('rustdesk.rustdeskrelaypage.1bc972', undefined, '不是公钥格式，将作为共享密钥（-k）发送，并且不验证服务器身份。若这不是你想要的，请重新复制 id_ed25519.pub 的内容。', this.i18nRevision);
    }
    return t('rustdesk.rustdeskrelaypage.247e3a', undefined, '已识别为服务器公钥。保存时会向服务器验证。', this.i18nRevision);
  }

  /** 'ok' | 'warn' | 'error': the colour of formKeyStatus(). */
  private formKeyStatusTone(): string {
    if (this.formKeyMode === 'shared_access_key') { return this.formKey.length === 0 ? 'error' : 'warn'; }
    const resolved: RustDeskRelayKeyResolution = resolveRustDeskRelayKey(this.formKey, this.formKeyMode, false);
    if (!resolved.ok) { return 'error'; }
    if (resolved.detection === 'empty' || resolved.detection === 'shared_access_key') { return 'warn'; }
    return 'ok';
  }

  private toneColor(tone: string): string {
    if (tone === 'ok') { return this.pal().success; }
    if (tone === 'error') { return this.pal().danger; }
    return this.pal().warning;
  }

  private formAddressBookMode(): RustDeskAddressBookMode {
    return rustDeskAddressBookModeFor(this.formControlPlaneProfile, this.formApiServer);
  }

  private selectAddressBookMode(mode: RustDeskAddressBookMode): void {
    this.formControlPlaneProfile = rustDeskProfileForAddressBookMode(mode, this.formKeyMode,
      this.formControlPlaneProfile);
    this.relayKind = this.relayKindForProfile(this.formControlPlaneProfile);
    if (mode === 'none') {
      if (this.formApiServer.trim() !== '') { this.apiServerBeforeNone = this.formApiServer; }
      this.formApiServer = '';
    } else if (this.formApiServer.trim() === '') {
      // A signed-in account is bound to its API origin: bring back what was
      // there before 不使用 rather than a guessed default. Otherwise both
      // Server Pro and the open-source address-book servers default to port
      // 21114 on the same host; shown in the field, so it is editable.
      this.formApiServer = this.apiServerBeforeNone !== '' ? this.apiServerBeforeNone :
        rustDeskDefaultAddressBookApi(this.formIdServer);
    }
  }

  private addressBookModeDescription(mode: RustDeskAddressBookMode): string {
    if (mode === 'sync') {
      return t('rustdesk.rustdeskrelaypage.9b87a4', undefined, '只同步设备列表，连接时不带账号，只用上面的 Key。适合不要求登录就能连接的服务器；如果连接时提示需要登录，请改选「Server Pro」。', this.i18nRevision);
    }
    if (mode === 'server_pro') {
      return t('rustdesk.rustdeskrelaypage.9a7318', undefined, '登录后同步设备列表，连接时也会带上账号。服务器要求「登录后才能连接」时选这个，包括官方 Server Pro 和卖家搭建的面板（只给了 ID 服务器、API 地址和 Key 的，大多属于这种）。', this.i18nRevision);
    }
    if (this.editingRelayId !== '' && this.proAccountsForRelay(this.editingRelayId).length > 0) {
      return t('rustdesk.rustdeskrelaypage.113566', undefined, '只用 ID 服务器和 Key 连接。这个中继已有地址簿账号：账号不会被删除，再次同步时会重新启用地址簿；要彻底停用，请在中继卡片上删除账号。', this.i18nRevision);
    }
    return t('rustdesk.rustdeskrelaypage.f6368d', undefined, '只用 ID 服务器和 Key 连接，不登录任何账号。以后需要同步设备列表时，可在中继卡片上登录地址簿。', this.i18nRevision);
  }

  private relayKeyCheckSignature(relay: RustDeskRelayConfig): string {
    return relayContentHash([relay.idServer, relay.idServerPort.toString(), relay.key, relay.keyMode].join('|'));
  }

  /** The last key check of this relay in this session, while its endpoint and key are unchanged. */
  private relayKeyCheckFor(relay: RustDeskRelayConfig, _revision: number): RustDeskRelayKeyVerdict | undefined {
    const check: RelayKeyCheck | undefined = this.relayKeyChecks.get(relay.id);
    if (check === undefined || check.signature !== this.relayKeyCheckSignature(relay)) { return undefined; }
    return check.verdict;
  }

  /**
   * Ask hbbs whether it accepts this relay's Key: a route request for a
   * random unregistered ID is refused with LICENSE_MISMATCH before the ID is
   * even looked up when the Key is wrong. No real device is contacted.
   */
  /**
   * The account a real connection on this relay would carry, through the same gate as a connection: a relay
   * that requires a login is then tested as a logged-in client instead of always looking refused.
   */
  private relayAccountContext(relay: RustDeskRelayConfig): RustDeskConnectionContext {
    const candidates: RustDeskProAccountState[] = this.proSync.getAccounts()
      .filter((item: RustDeskProAccountState): boolean =>
        item.relayId === relay.id && item.loginStatus === 'logged_in' && item.accessToken.trim() !== '');
    const account: RustDeskProAccountState | undefined = candidates.length >= 1 ? candidates[0] : undefined;
    return resolveRustDeskConnectionContext({
      direct: false,
      relayId: relay.id,
      profile: relay.controlPlaneProfile,
      keyMode: relay.keyMode,
      accountId: account === undefined ? '' : account.id,
      accountRelayId: account === undefined ? '' : account.relayId,
      accountPresent: account !== undefined,
      accountLoginStatus: account === undefined ? 'none' : account.loginStatus,
      accessToken: account === undefined ? '' : account.accessToken,
      accessTokenFingerprint: account === undefined ? '' : account.accessTokenFingerprint,
      tokenGeneration: account === undefined ? 0 : account.tokenGeneration,
      ownerScopeId: CloudStore.getInstance().currentScope().ownerScopeId,
      accountApiServer: account === undefined ? '' : account.serverUrl,
      configuredApiServer: relay.apiServer,
      idServer: relay.idServer,
      idServerPort: relay.idServerPort,
      relayServer: relay.relayServer,
      relayPort: relay.relayPort,
      serverKeyMode: relay.keyMode,
      serverKey: relay.key,
      capabilityProof: account === undefined ? undefined : account.controlPlaneCapabilityProof
    });
  }

  private async verifyRelayKey(relay: RustDeskRelayConfig): Promise<RustDeskRelayKeyVerdict> {
    const endpoint: RustDeskHostEndpoint = resolveRustDeskHostEndpoint(relay, '', false, '', 0);
    const key: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection(relay.key, relay.keyMode);
    const signature: string = this.relayKeyCheckSignature(relay);
    let verdict: RustDeskRelayKeyVerdict = 'unverified';
    const accountContext: RustDeskConnectionContext = this.relayAccountContext(relay);
    const token: string = accountContext.accessToken;
    this.relayKeyTokenSent.set(relay.id, token !== '');
    this.relayKeyAccountReason.set(relay.id, token === '' ? accountContext.message : '');
    // Locked DataCrypto text is not a key: hbbs would call it a mismatch.
    if (endpoint.host.trim() !== '' && endpoint.port > 0 && !key.locked) {
      try {
        const result: RustDeskPresenceResult = await this.extensionLoader.probeRustDeskPresenceAsync(
          endpoint.host, endpoint.port, key.key, rustDeskRelayKeyProbePeerId(util.generateRandomUUID(false)),
          token, false, key.ffiMode, RUSTDESK_RELAY_KEY_PROBE_TIMEOUT_MS);
        verdict = rustDeskRelayKeyVerdict(result.state, result.errorCode);
        hilog.info(0x0001, 'RustDeskRelay', 'key check relayId=' + rustDeskRelayIdFingerprint(relay.id) +
          ' verdict=' + verdict + ' code=' + result.errorCode.toString() +
          ' key=' + (key.empty ? 'empty' : (key.ffiMode === 2 ? 'shared' : 'public')) +
          ' account=' + accountContext.code + ' token=' + (token !== '' ? 'sent' : 'withheld'));
      } catch (_err) {
        verdict = 'unverified';
      }
    }
    this.relayKeyChecks.set(relay.id, { verdict: verdict, signature: signature });
    this.relayProbeRevision++;
    return verdict;
  }

  private proFormSnapshot(): string {
    return JSON.stringify([this.formProServer, this.formProUser, this.formProPwd, this.formProCode,
      this.proChallenge !== null]);
  }

  /** What closing the sheet now would throw away ('' when nothing): typed input that is not saved yet. */
  private relaySheetUnsavedLabel(): string {
    // The relay form keeps what was typed while the paste sheet, the picker or the VNC flow is on screen.
    const relayFormTyped: boolean = (this.sheetContent === 1 || this.sheetContent === 5 || this.sheetContent === 9 ||
      this.sheetContent === 10) && !this.relaySaving && this.relayFormSnapshot() !== this.relayFormBaseline;
    if (this.sheetContent === 9 && this.pasteConfigDirty) { return relayFormTyped ? t('rustdesk.rustdeskrelaypage.0ebdf6', undefined, '中继配置和粘贴内容', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.dd8321', undefined, '粘贴内容', this.i18nRevision); }
    if (this.sheetContent === 10 && this.vncGatewayDirty) { return relayFormTyped ? t('rustdesk.rustdeskrelaypage.0a8a0e', undefined, '中继配置', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.a1a25b', undefined, 'VNC 中继配置', this.i18nRevision); }
    if (relayFormTyped) { return t('rustdesk.rustdeskrelaypage.0a8a0e', undefined, '中继配置', this.i18nRevision); }
    if (this.sheetContent === 3 && !this.proBusy && this.proFormSnapshot() !== this.proFormBaseline) { return t('rustdesk.rustdeskrelaypage.ee6942', undefined, '登录信息', this.i18nRevision); }
    return '';
  }

  /** Asks before throwing away unsaved input; `proceed` runs when nothing is lost or the user agrees. */
  private confirmDiscardRelaySheet(proceed: () => void): void {
    const label: string = this.relaySheetUnsavedLabel();
    if (label === '') { proceed(); return; }
    const dismissCount: number = this.relaySheetDismissCount;
    void appConfirm({
      title: t('rustdesk.rustdeskrelaypage.0b9052', undefined, '放弃未保存的', this.i18nRevision) + label + t('common.punct.question', undefined, '？'),
      message: t('rustdesk.rustdeskrelaypage.09f458', undefined, '填写的内容还没有保存，放弃后不会保留。', this.i18nRevision),
      cancelLabel: t('rustdesk.rustdeskrelayconfigpasteshee.3a481b', undefined, '继续编辑', this.i18nRevision), confirmLabel: t('rustdesk.rustdeskrelayconfigpasteshee.b8a81b', undefined, '放弃', this.i18nRevision), destructive: true
    }).then((discard: boolean): void => {
      if (!discard) { return; }
      // The sheet closed some other way meanwhile: nothing left to close.
      if (this.relaySheetDismissCount !== dismissCount || !this.showSheet) { return; }
      this.relayFormBaseline = this.relayFormSnapshot();
      this.proFormBaseline = this.proFormSnapshot();
      this.pasteConfigDirty = false;
      this.vncGatewayDirty = false;
      proceed();
    });
  }

  /** 取消 / ✕: the same question as a swipe-down when something typed would be lost. */
  private closeSheetByUser(): void {
    this.confirmDiscardRelaySheet((): void => { this.closeSheet(); });
  }

  private relayPortFromText(value: string, defaultPort: number): number {
    const normalized: string = value.trim();
    if (normalized === '') { return defaultPort; }
    const port: number = Number(normalized);
    return Number.isInteger(port) ? port : 0;
  }

  private async doSaveRelay(): Promise<void> {
    if (this.relaySaving || this.relayKeyChecking) { return; }
    this.relaySaveError = '';
    this.relaySaveRecovery = 'none';
    this.clearRelayKeyVerdict();
    if (this.formAddressBookMode() !== 'none' && this.formApiServer.trim() === '') {
      this.relaySaveError = t('rustdesk.rustdeskrelaypage.fb58ea', undefined, '请填写地址簿 API 地址，或在「地址簿」中选择「不使用」。', this.i18nRevision);
      return;
    }
    const isNew: boolean = this.editingRelayId === '';
    const draft = new RustDeskRelaySetupDraft();
    draft.operation = isNew ? 'create' : 'update';
    draft.editingRelayId =
      isNew ? '' : this.editingRelayId;
    draft.relayId = isNew ? this.relayDraftId : this.editingRelayId;
    draft.idServer = this.formIdServer;
    draft.idServerPort = this.relayPortFromText(this.formIdPortText, 21116);
    draft.relayServer = this.formRelayServer;
    draft.relayPort = this.relayPortFromText(this.formRelayPortText, 21117);
    draft.apiServer = this.formApiServer;
    draft.key = this.formKey;
    draft.keyMode = this.formKeyMode;
    draft.controlPlaneProfile = this.formControlPlaneProfile;
    this.relaySaveRevision++;
    const attemptId: string = 'relay-save-' + Date.now().toString(36) + '-' +
      this.relaySaveRevision.toString(36);
    const existing: RustDeskRelayConfig | null = isNew ? null :
      (this.relays.find((x: RustDeskRelayConfig): boolean =>
        x.id === this.editingRelayId) ?? null);
    this.relaySaving = true;
    this.relaySaveStage = 'validating';
    const result: RustDeskRelaySaveResult =
      await this.relaySetup.saveAsync(
        draft, existing, attemptId,
        (stage: DataMutationStage): void => {
          this.relaySaveStage = stage;
        },
        (state: RustDeskRelayCloudSyncState,
          failureKind: string): void => {
          this.relayCloudSyncState = state;
          this.relayCloudFailureKind =
            state === 'failed' ? failureKind : '';
          this.relaySaveDiagnostic =
            'attempt=' + attemptId +
            ' stage=completed code=ok committed=true cloud=' +
            state +
            (failureKind === ''
              ? '' : ' cloud_failure=' + failureKind);
        });
    this.relaySaving = false;
    this.relayDraftId = draft.relayId;
    this.relaySaveDiagnostic = result.diagnosticSummary();
    if (!result.ok) {
      this.relaySaveError = result.message;
      this.relaySaveRecovery = result.recovery;
      if (result.localCommitted) {
        this.load();
        // Stored on this device already: closing loses nothing typed.
        this.relayFormBaseline = this.relayFormSnapshot();
      }
      return;
    }
    this.relaySaveStage = 'completed';
    this.relayCloudSyncState = result.cloudSyncState;
    this.relayCloudFailureKind =
      result.cloudSyncFailureKind;
    this.load();
    this.savedRelayId = result.relayId;
    // Stored on this device already: closing loses nothing typed.
    this.editingRelayId = result.relayId;
    this.relayFormBaseline = this.relayFormSnapshot();
    if (this.returnToHostAdd) {
      // Set now: however the sheet closes from here, the host form gets the saved relay.
      this.pendingHostAddReturnRelayId = result.relayId;
    }
    const savedRelay: RustDeskRelayConfig | undefined = this.srv.getAllRelays()
      .find((item: RustDeskRelayConfig): boolean => item.id === result.relayId);
    if (savedRelay !== undefined) {
      // A wrong Key only surfaced as 中继鉴权失败 at the first connection.
      // Ask hbbs now, while the user still has the form in front of them.
      const token: number = ++this.relayKeyCheckToken;
      const savedSnapshot: string = this.relayFormSnapshot();
      this.relayKeyChecking = true;
      const verdict: RustDeskRelayKeyVerdict = await this.verifyRelayKey(savedRelay);
      // The sheet closed or was reset meanwhile: the answer has no form to go to.
      if (token !== this.relayKeyCheckToken || !this.showSheet) { return; }
      this.relayKeyChecking = false;
      // Edited while the check ran: the answer is about values no longer on
      // screen; the next save checks the new ones.
      if (this.relayFormSnapshot() !== savedSnapshot) { return; }
      this.relayKeyVerdict = verdict;
      this.relayKeyVerdictMessage = rustDeskRelayKeyVerdictMessage(verdict,
        rustDeskRelayKeyForConnection(savedRelay.key, savedRelay.keyMode).empty,
        savedRelay.controlPlaneProfile === 'official_server_pro_token',
        this.relayKeyTokenSent.get(savedRelay.id) === true, this.relayKeyAccountReason.get(savedRelay.id) ?? '');
      if (verdict === 'rejected') {
        // Saved, but every connection would fail: stay on the form with the reason.
        this.showRelayAdvanced = this.showRelayAdvanced || this.formKeyMode !== 'auto';
        return;
      }
    }
    this.finishRelaySaveFlow();
  }

  /** After a save (or 仍然完成 on a rejected key): back to the host form, or the saved summary. */
  private finishRelaySaveFlow(): void {
    if (this.returnToHostAdd) {
      this.pendingHostAddReturnRelayId = this.savedRelayId;
      this.closeSheet();
      return;
    }
    this.sheetContent = 4;
  }

  private async retryRelayCloudSync(): Promise<void> {
    if (this.relayCloudRetrying) { return; }
    this.relayCloudRetrying = true;
    this.relayCloudSyncState = 'pending';
    this.relayCloudFailureKind = '';
    try {
      const outcome: RustDeskRelayCloudSyncOutcome =
        await this.srv.retryRelayCloudSync();
      this.relayCloudSyncState = outcome.state;
      this.relayCloudFailureKind = outcome.failureKind;
      this.relaySaveDiagnostic =
        this.relaySaveDiagnostic.replace(/ cloud_failure=[^ ]+/g, '')
          .replace(/cloud=[^ ]+/, 'cloud=' + outcome.state) +
        (outcome.failureKind === ''
          ? '' : ' cloud_failure=' + outcome.failureKind);
    } catch (_error) {
      this.relayCloudSyncState = 'failed';
    } finally {
      this.relayCloudRetrying = false;
    }
  }

  private applyRelayImport(result: RustDeskRelayImportResult): void {
    this.formIdServer = result.idServer; this.formIdPortText = result.idServerPort.toString();
    this.formRelayServer = result.relayServer; this.formRelayPortText = result.relayPort.toString();
    this.formApiServer = result.apiServer; this.formKey = result.key;
    // Imported official exports should stay in the compatibility-first mode;
    // the description below still shows the detected shape before save.
    this.formKeyMode = 'auto';
    // An exported API address means the user syncs an address book there;
    // keep an explicit Server Pro choice made before the import.
    if (result.apiServer !== '' && this.formControlPlaneProfile !== 'official_server_pro_token') {
      this.formControlPlaneProfile = rustDeskProfileForAddressBookMode('sync', this.formKeyMode,
        this.formControlPlaneProfile);
    }
    this.cancelRelayKeyCheck();
    this.apiServerBeforeNone = '';
    this.showRelayAdvanced = result.idServerPort !== 21116 || result.relayPort !== 21117 ||
      (result.relayServer !== '' && result.relayServer !== result.idServer);
  }

  private importAndSavePastedRelay(result: RustDeskRelayImportResult): string {
    this.applyRelayImport(result);
    this.pasteConfigDirty = false;
    this.sheetContent = 1;
    this.formTestOk = true;
    this.formTestResult = t('rustdesk.rustdeskrelaypage.cfce4f', undefined, '已填入粘贴的配置，请确认后保存', this.i18nRevision);
    appToast(t('rustdesk.rustdeskrelaypage.131466', undefined, '已填入配置，请确认后保存', this.i18nRevision), AppToastKind.SUCCESS);
    return '';
  }

  private async importRelayConfig(): Promise<void> {
    if (this.importingRelayConfig) { return; }
    this.importingRelayConfig = true;
    const result: RustDeskRelayImportResult | null = await this.relayImporter.pickAndParse();
    this.importingRelayConfig = false;
    if (result === null) { return; }
    if (!result.ok) {
      appToast(result.error, AppToastKind.ERROR);
      return;
    }
    this.applyRelayImport(result);
    this.formTestOk = true;
    this.formTestResult = t('rustdesk.rustdeskrelaypage.b3099a', undefined, '已导入 ', this.i18nRevision) + result.fileName + t('rustdesk.rustdeskrelaypage.468c53', undefined, '，请确认后保存', this.i18nRevision);
  }

  private async webSocketTest(url: string): Promise<TcpTestResult> {
    const start = Date.now();
    const client = webSocket.createWebSocket();
    return await new Promise<TcpTestResult>((resolve: (value: TcpTestResult) => void): void => {
      let finished = false;
      let timer: number = -1;
      const finish = (ok: boolean): void => {
        if (finished) { return; }
        finished = true;
        if (timer >= 0) { clearTimeout(timer); }
        const result = new TcpTestResult();
        result.ok = ok;
        result.lat = ok ? Date.now() - start : 0;
        void client.close().catch((): void => {});
        resolve(result);
      };
      client.on('open', (): void => { finish(true); });
      client.on('error', (): void => { finish(false); });
      client.on('close', (): void => { finish(false); });
      timer = setTimeout((): void => { finish(false); }, 5000);
      void client.connect(url).catch((): void => { finish(false); });
    });
  }

  // TCP probes socket reachability; WS/WSS also requires a successful upgrade.
  private async tcpTest(host: string, port: number): Promise<TcpTestResult> {
    if (rustDeskIsWebSocket(host)) {
      const endpoint = parseRustDeskTransportEndpoint(host, port);
      if (endpoint.ok) { return await this.webSocketTest(endpoint.webSocketUrl); }
      return new TcpTestResult();
    }
    const result: TcpTestResult = new TcpTestResult();
    const families: number[] = rustDeskRelayHealthFamilies(host);
    const address: string = rustDeskRelayHealthAddress(host);
    for (let index = 0; index < families.length; index++) {
      let tcp: socket.TCPSocket | null = null;
      // Latency covers only the attempt that connected, not an earlier family's timeout.
      const start = Date.now();
      try {
        tcp = socket.constructTCPSocketInstance();
        const addr: socket.NetAddress = {
          address: address, port: port, family: families[index]
        };
        await tcp.connect({ address: addr, timeout: 5000 });
        result.ok = true;
        result.lat = Date.now() - start;
        return result;
      } catch (_e) {
        // A hostname may have only one family or may have a black-holed
        // first family. Continue to the next resolver family before marking
        // the relay offline.
      } finally {
        try { tcp?.close(); } catch (_e2) { /* ignore */ }
      }
    }
    result.ok = false;
    result.lat = 0;
    return result;
  }

  private async doTestRelay(relay: RustDeskRelayConfig): Promise<void> {
    const id: string = relay.id;
    if (this.isRelayTesting(id)) { return; }
    this.setRelayTesting(id, true);
    const relayProbeHost: string = relay.relayServer.trim() === '' ? relay.idServer : relay.relayServer;
    const relayProbePort: number = rustDeskRelayHealthPort(relay.relayServer, relay.relayPort);
    const tested: string = relayEndpointSignature(relay.idServer, relay.idServerPort, relayProbeHost, relayProbePort);
    const relayId: string = rustDeskRelayIdFingerprint(id);
    // Blank Relay: hbbs names the relay per connection, so there is nothing of ours to probe.
    const relayAdvertised: boolean = relay.relayServer.trim() === '';
    hilog.info(0x0001, 'RustDeskRelay', 'health test start relayId=' + relayId +
      ' relayEndpoint=' + (relayAdvertised ? 'advertised' : 'configured'));
    try {
      // The key check runs alongside: reachable servers still refuse a wrong Key.
      const keyCheck: Promise<RustDeskRelayKeyVerdict> = this.verifyRelayKey(relay);
      // Both endpoints: the ID server finds the peer, the relay carries the session; either one down breaks it.
      const idTest: Promise<TcpTestResult> = this.tcpTest(relay.idServer, relay.idServerPort);
      const results: TcpTestResult[] = await Promise.all([
        idTest,
        relayAdvertised ? idTest : this.tcpTest(relayProbeHost, relayProbePort)
      ]);
      const keyVerdict: RustDeskRelayKeyVerdict = await keyCheck;
      const summary: RelayProbeSummary = relayAdvertised ?
        summarizeRustDeskAdvertisedRelayProbe(results[0].ok, results[0].lat) :
        summarizeRustDeskRelayProbe(results[0].ok, results[0].lat, results[1].ok, results[1].lat);
      const checkedAt: number = Date.now();
      // Only the health fields are written, into the record as it is now, and only while it still has the
      // endpoints that were tested: an edit saved meanwhile is kept, and its new address is not marked.
      const saved: boolean = this.srv.updateRelayHealth(id, summary.status, summary.latency, checkedAt, tested);
      hilog.info(0x0001, 'RustDeskRelay', 'health test result relayId=' + relayId +
        ' status=' + summary.status + ' latency=' + summary.latency.toString() + ' saved=' + saved.toString());
      if (saved) {
        this.relayProbeDetails.set(id, {
          idReachable: results[0].ok, idLatency: results[0].lat,
          relayReachable: results[1].ok, relayLatency: results[1].lat, checkedAt: checkedAt
        });
        this.relayProbeRevision++;
      }
      if (this.pageActive) {
        this.load();
        const keyEmpty: boolean = rustDeskRelayKeyForConnection(relay.key, relay.keyMode).empty;
        // A login demand matters only while the relay would connect without an account.
        const keyProblem: boolean = keyVerdict === 'rejected' || keyVerdict === 'license_overuse' ||
          keyVerdict === 'server_refused' ||
          (keyVerdict === 'login_required' && relay.controlPlaneProfile !== 'official_server_pro_token');
        const webSocketRoute: boolean = rustDeskIsWebSocket(relay.idServer) || rustDeskIsWebSocket(relay.relayServer);
        const endpointMessage: string = saved ? (webSocketRoute ?
          (summary.status === 'online' ? t('rustdesk.rustdeskrelaypage.bdfc35', undefined, '已通过入口检查；远端在线、账号权限和会话仍以实际连接为准', this.i18nRevision) :
            t('rustdesk.rustdeskrelaypage.76ae5c', undefined, '入口检查未通过：请核对 ID 与中继的完整 WS/WSS 地址、代理升级配置、网络与证书；WSS 需有效可信证书', this.i18nRevision)) :
          relayProbeToast(summary)) : this.unsavedProbeMessage(id, tested);
        appToast(keyProblem ? rustDeskRelayKeyVerdictMessage(keyVerdict, keyEmpty,
            relay.controlPlaneProfile === 'official_server_pro_token',
            this.relayKeyTokenSent.get(relay.id) === true, this.relayKeyAccountReason.get(relay.id) ?? '') :
            (keyVerdict === 'accepted' && summary.status === 'online' ? endpointMessage + t('rustdesk.rustdeskrelaypage.9f766d', undefined, ' · Key 已验证', this.i18nRevision) : endpointMessage),
          keyProblem || !saved || summary.status !== 'online' ? AppToastKind.ERROR : AppToastKind.SUCCESS,
          keyProblem ? 4000 : 0);
      }
    } finally {
      this.setRelayTesting(id, false);
    }
  }

  // ==================== VNC Gateway owner ====================

  private saveVncGateway(values: VncGatewayValues, id: string, accessToken: string,
    plainStorageConfirmed: boolean = false): void {
    if (!this.vncGatewayService.isReady()) {
      appToast(t('rustdesk.rustdeskrelaypage.49f363', undefined, 'VNC 数据还在准备，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const result = this.vncGatewayService.save(values, id, accessToken, plainStorageConfirmed);
    if (!result.ok) {
      appToast(result.message || t('rustdesk.rustdeskrelaypage.88036a', undefined, 'VNC 网关保存失败', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.loadVncGateways();
    appToast(id === '' ? t('rustdesk.rustdeskrelaypage.b82e8b', undefined, 'VNC 网关已保存', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.aa9f84', undefined, 'VNC 网关已更新', this.i18nRevision), AppToastKind.SUCCESS);
    this.closeSheet();
  }

  private doDeleteVncGateway(gateway: VncGatewayView): void {
    void appConfirm({
      title: t('rustdesk.rustdeskrelaypage.0324ac', undefined, '删除 VNC 网关', this.i18nRevision),
      message: vncGatewayDeleteMessage(gateway.label, this.gatewayHostCount(gateway.id)),
      confirmLabel: t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      if (!this.vncGatewayService.remove(gateway.id)) {
        appToast(t('rustdesk.rustdeskrelaypage.c12ad8', undefined, 'VNC 网关没有删除，请重试', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      this.vncGateways = this.vncGateways.filter((item: VncGatewayView): boolean => item.id !== gateway.id);
      if (this.selectedPcVncGateway && this.selectedPcVncGateway.id === gateway.id) {
        this.selectedPcVncGateway = null;
      }
      this.vncViewRevision += 1;
      appToast(t('rustdesk.rustdeskrelaypage.040cf6', undefined, '已删除 VNC 网关', this.i18nRevision), AppToastKind.SUCCESS);
    });
  }

  private async doTestVncGateway(gateway: VncGatewayView): Promise<void> {
    const availability = vncGatewayAvailability(gateway.transport, gateway.tls,
      gateway.tokenConfigured, gateway.repeaterMode);
    if (!availability.enabled) {
      this.setVncCheck(gateway.id, 'failed', availability.message);
      return;
    }
    this.testingVncGatewayId = gateway.id;
    this.setVncCheck(gateway.id, 'running', t('rustdesk.rustdeskrelaypage.7919af', undefined, '正在检测端口…', this.i18nRevision));
    const result = await this.tcpTest(gateway.host, gateway.port);
    if (result.ok) {
      const health: VncGatewayHealthResult = classifyVncGatewayHealth({
        transport: gateway.transport,
        enabled: gateway.enabled,
        repeaterMode: gateway.repeaterMode,
        target: gateway.targetId,
        tcpReachable: true,
        tlsRequired: gateway.tls,
        certificateConfirmed: false,
        pinMatched: false,
        repeaterBannerOk: false,
        targetPaired: false,
        rfbBannerReady: false,
        deepCheckAttempted: false,
        errorCode: ''
      });
      this.setVncCheck(gateway.id, 'ok', t('rustdesk.rustdeskrelaypage.3e3437', undefined, '端口可达 · ', this.i18nRevision) + result.lat.toString() + t('rustdesk.rustdeskrelaypage.747f7b', undefined, 'ms（尚未验证 VNC 协议，可做深度检查）', this.i18nRevision));
    } else {
      const health: VncGatewayHealthResult = classifyVncGatewayHealth({
        transport: gateway.transport,
        enabled: gateway.enabled,
        repeaterMode: gateway.repeaterMode,
        target: gateway.targetId,
        tcpReachable: false,
        tlsRequired: gateway.tls,
        certificateConfirmed: false,
        pinMatched: false,
        repeaterBannerOk: false,
        targetPaired: false,
        rfbBannerReady: false,
        deepCheckAttempted: false,
        errorCode: 'E-VNC-GATEWAY-TCP'
      });
      this.setVncCheck(gateway.id, 'failed', health.message, health.code);
    }
    this.testingVncGatewayId = '';
  }

  /** Resolve the exact gateway endpoint used by trust and native deep checks. */
  private resolveVncGatewayEndpoint(gateway: VncGatewayView): VncTlsEndpointResolution {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const store: string = vncStoreIdentityFingerprint(scope.storeIdentity);
    const hostValues: VncHostValues = {
      label: gateway.label,
      host: gateway.host,
      port: gateway.port,
      username: '',
      gatewayId: gateway.id,
      transport: 'ultravnc_repeater',
      repeaterMode: 'mode12',
      rememberPassword: false,
      viewOnly: false,
      displayOverrideEnabled: false,
      scalingMode: 'fit',
      clipboardEnabled: false,
      securityPolicy: gateway.tls ? 'secure_only' : 'trusted_network',
      tls: gateway.tls,
      locked: false,
      lockType: 0
    };
    return resolveVncTlsEndpoint(
      vncTlsHostInput(gateway.id, scope.ownerScopeId, hostValues, gateway.targetId, store),
      vncTlsGatewayInput(gateway.id, scope.ownerScopeId, gateway, store));
  }

  private sameVncDeepBinding(left: VncDeepCheckBinding | null,
    right: VncDeepCheckBinding | null): boolean {
    if (left === null || right === null) { return false; }
    return left.gatewayId === right.gatewayId && left.ownerId === right.ownerId &&
      left.userId === right.userId && left.storeIdentityFingerprint === right.storeIdentityFingerprint &&
      left.endpointBindingFingerprint === right.endpointBindingFingerprint &&
      left.accountGeneration === right.accountGeneration && left.tlsRequired === right.tlsRequired &&
      left.enabled === right.enabled && left.repeaterTarget === right.repeaterTarget;
  }

  private deepBindingStillCurrent(binding: VncDeepCheckBinding): boolean {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    if (scope.ownerScopeId !== binding.userId || scope.generation !== binding.accountGeneration) {
      return false;
    }
    const store = vncStoreIdentityFingerprint(scope.storeIdentity);
    if (store !== binding.storeIdentityFingerprint) { return false; }
    const gateway = this.vncGatewayService.find(binding.gatewayId);
    if (gateway === null || gateway.userId !== binding.userId || gateway.enabled !== binding.enabled ||
      gateway.tls !== binding.tlsRequired || gateway.targetId !== binding.repeaterTarget) { return false; }
    const endpoint = this.resolveVncGatewayEndpoint(gateway);
    return endpoint.ok && endpoint.endpointBindingFingerprint === binding.endpointBindingFingerprint;
  }

  private invalidateVncDeepCheck(): void {
    const binding = this.vncDeepBinding === null ? this.pendingVncTrustBinding : this.vncDeepBinding;
    if (binding === null || this.deepBindingStillCurrent(binding)) { return; }
    this.vncDeepAttemptGeneration += 1;
    if (this.testingVncGatewayRequestId > 0) {
      this.extensionLoader.cancelVncGatewayDeep(this.testingVncGatewayRequestId);
    }
    this.testingVncGatewayRequestId = 0;
    this.testingVncGatewayId = '';
    this.vncDeepBinding = null;
    this.clearPendingTrust();
    this.setVncCheck(binding.gatewayId, 'failed', '', 'E-VNC-GATEWAY-BINDING');
  }

  private async doDeepTestVncGateway(gateway: VncGatewayView): Promise<void> {
    // A new check replaces whatever certificate an earlier one was waiting for, even if it stops early.
    this.clearPendingTrust();
    const availability = vncGatewayAvailability(gateway.transport, gateway.tls,
      gateway.tokenConfigured, gateway.repeaterMode);
    if (!availability.enabled) {
      this.setVncCheck(gateway.id, 'failed', availability.message);
      return;
    }
    const endpoint = this.resolveVncGatewayEndpoint(gateway);
    if (!endpoint.ok || endpoint.trustOwner === null) {
      this.setVncCheck(gateway.id, 'failed', '', endpoint.errorCode || 'E-VNC-ENDPOINT-INVALID');
      return;
    }
    const trustEndpoint: VncTrustEndpoint = {
      ownerType: endpoint.trustOwner.ownerType,
      ownerId: endpoint.trustOwner.ownerId,
      userId: endpoint.trustOwner.userId,
      storeIdentityFingerprint: endpoint.trustOwner.storeIdentityFingerprint,
      endpointBindingFingerprint: endpoint.trustOwner.endpointBindingFingerprint,
      localOnly: endpoint.trustOwner.localOnly
    };
    const expectedFingerprint: string = gateway.tls
      ? this.vncTrustService.trustedFingerprintForEndpoint(trustEndpoint) : '';
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const binding: VncDeepCheckBinding = {
      gatewayId: gateway.id,
      ownerId: endpoint.trustOwner.ownerId,
      userId: endpoint.trustOwner.userId,
      storeIdentityFingerprint: endpoint.trustOwner.storeIdentityFingerprint,
      endpointBindingFingerprint: endpoint.trustOwner.endpointBindingFingerprint,
      accountGeneration: scope.generation,
      tlsRequired: endpoint.tlsRequired,
      enabled: gateway.enabled,
      repeaterTarget: endpoint.repeaterTarget
    };
    if (!this.deepBindingStillCurrent(binding)) {
      this.setVncCheck(gateway.id, 'failed', '', 'E-VNC-GATEWAY-BINDING');
      return;
    }
    this.clearPendingTrust();
    this.vncDeepBinding = binding;
    const attemptGeneration: number = ++this.vncDeepAttemptGeneration;
    this.testingVncGatewayId = gateway.id;
    this.setVncCheck(gateway.id, 'running', t('rustdesk.rustdeskrelaypage.7f3d45', undefined, '正在检查 VNC 连接…', this.i18nRevision));
    let requestId: number = 0;
    try {
      const probe = this.extensionLoader.probeVncGatewayDeepAsync(
        endpoint.connectHost, endpoint.connectPort, endpoint.transport,
        gateway.repeaterMode, endpoint.repeaterTarget, endpoint.tlsRequired,
        expectedFingerprint, 10000, endpoint.trustOwner.ownerType, endpoint.trustOwner.ownerId,
        endpoint.trustOwner.userId, endpoint.trustOwner.storeIdentityFingerprint,
        endpoint.trustOwner.endpointBindingFingerprint, scope.generation, gateway.enabled);
      requestId = probe.requestId;
      this.testingVncGatewayRequestId = requestId;
      const result = await probe;
      if (!this.pageActive || this.vncDeepAttemptGeneration !== attemptGeneration ||
        this.testingVncGatewayRequestId !== requestId || this.vncTestResultId !== gateway.id ||
        !this.sameVncDeepBinding(this.vncDeepBinding, binding) ||
        !this.deepBindingStillCurrent(binding) || result.ownerId !== binding.ownerId ||
        result.userId !== binding.userId || result.storeIdentityFingerprint !== binding.storeIdentityFingerprint ||
        result.endpointBindingFingerprint !== binding.endpointBindingFingerprint ||
        result.accountGeneration !== binding.accountGeneration) {
        // Still this check, but its binding changed: say so instead of leaving 正在检查… up.
        if (this.pageActive && this.vncDeepAttemptGeneration === attemptGeneration &&
          this.testingVncGatewayRequestId === requestId && this.vncTestResultId === gateway.id) {
          this.setVncCheck(gateway.id, 'failed', '', 'E-VNC-GATEWAY-BINDING');
        }
        return;
      }
      if (result.code === 'E-VNC-CERT-TRUST-REQUIRED' || result.code === 'E-VNC-CERT-CHANGED') {
        this.pendingVncTrustEndpoint = trustEndpoint;
        this.pendingVncTrustFingerprint = result.certificateFingerprintSha256;
        this.pendingVncTrustBinding = binding;
        this.pendingTrustGatewayId = result.certificateFingerprintSha256 === '' ? '' : gateway.id;
        this.setVncCheck(gateway.id, 'failed', result.certificateFingerprintSha256 === '' ?
          t('rustdesk.rustdeskrelaypage.876100', undefined, '需要确认证书，但没有取到证书指纹，请重新检查', this.i18nRevision) : '', result.code);
        // Opens by itself only when no other sheet is up; otherwise 确认证书 on the card opens it later.
        if (result.certificateFingerprintSha256 !== '' && !this.showSheet && !this.relaySheetClosing &&
          !this.relaySheetMounted) {
          this.sheetContent = 11;
          this.showSheet = true;
        }
        return;
      }
      if (result.protocolReady) {
        this.setVncCheck(gateway.id, 'ok', result.message === '' ? t('rustdesk.rustdeskrelaypage.2897a4', undefined, 'VNC 连接已验证', this.i18nRevision) : result.message);
      } else {
        this.setVncCheck(gateway.id, 'failed', result.message, result.code);
      }
    } catch (_error) {
      if (this.pageActive && this.vncDeepAttemptGeneration === attemptGeneration &&
        this.testingVncGatewayRequestId === requestId && this.vncTestResultId === gateway.id) {
        this.setVncCheck(gateway.id, 'failed', '', 'E-VNC-GATEWAY-DEEP');
      }
    } finally {
      if (this.vncDeepAttemptGeneration === attemptGeneration &&
        this.testingVncGatewayRequestId === requestId &&
        this.vncTestResultId === gateway.id && this.sameVncDeepBinding(this.vncDeepBinding, binding)) {
        this.testingVncGatewayRequestId = 0;
        this.testingVncGatewayId = '';
        this.vncDeepBinding = null;
      }
    }
  }

  /** Cancels the deep check of this gateway only (the cancel button sits on its card). */
  private cancelDeepTestVncGateway(gatewayId: string): void {
    if (this.testingVncGatewayRequestId <= 0 || this.testingVncGatewayId !== gatewayId) { return; }
    const requestId: number = this.testingVncGatewayRequestId;
    this.vncDeepAttemptGeneration += 1;
    this.extensionLoader.cancelVncGatewayDeep(requestId);
    this.testingVncGatewayRequestId = 0;
    this.testingVncGatewayId = '';
    this.vncDeepBinding = null;
    this.setVncCheck(gatewayId, 'cancelled', t('rustdesk.rustdeskrelaypage.05e7b5', undefined, '已取消深度检查', this.i18nRevision));
  }

  private canConfirmPendingVncTrust(): boolean {
    const binding = this.pendingVncTrustBinding;
    const pending = this.pendingVncTrustEndpoint;
    if (binding === null || pending === null || this.pendingVncTrustFingerprint === '') { return false; }
    if (!this.deepBindingStillCurrent(binding)) {
      this.clearPendingTrust();
      this.setVncCheck(binding.gatewayId, 'failed', '', 'E-VNC-GATEWAY-BINDING');
      return false;
    }
    const gateway = this.vncGatewayService.find(binding.gatewayId);
    if (gateway === null) { return false; }
    const endpoint = this.resolveVncGatewayEndpoint(gateway);
    const owner = endpoint.trustOwner;
    if (!endpoint.ok || owner === null || owner.endpointBindingFingerprint !== binding.endpointBindingFingerprint ||
      owner.storeIdentityFingerprint !== pending.storeIdentityFingerprint || owner.userId !== pending.userId ||
      owner.ownerId !== pending.ownerId || owner.ownerType !== pending.ownerType) {
      this.clearPendingTrust();
      this.setVncCheck(binding.gatewayId, 'failed', '', 'E-VNC-GATEWAY-BINDING');
      return false;
    }
    this.pendingVncTrustEndpoint = {
      ownerType: owner.ownerType,
      ownerId: owner.ownerId,
      userId: owner.userId,
      storeIdentityFingerprint: owner.storeIdentityFingerprint,
      endpointBindingFingerprint: owner.endpointBindingFingerprint,
      localOnly: owner.localOnly
    };
    return true;
  }

  /** 确认证书 on a gateway whose last check asked for it. */
  private openPendingVncCertificateTrust(): void {
    if (this.relaySheetClosing) { return; }
    if (this.pendingVncTrustEndpoint === null || this.pendingVncTrustFingerprint === '') {
      appToast(t('rustdesk.rustdeskrelaypage.240229', undefined, '没有待确认的证书，请先重新做一次深度检查', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    this.sheetContent = 11;
    this.showSheet = true;
  }

  /** The trust sheet's 重新检查 on a gateway's row: close it, then run the deep check again on that gateway. */
  private recheckGatewayAfterTrust(trust: VncTrustView): void {
    if (trust.ownerType !== 'gateway') {
      // A host's certificate is checked when that host connects.
      appToast(t('rustdesk.rustdeskrelaypage.d81972', undefined, '主机的证书会在连接这台主机时重新检查', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const gatewayId: string = trust.ownerId;
    this.afterSheetDismiss = (): void => {
      const gateway: VncGatewayView | undefined =
        this.vncGateways.find((item: VncGatewayView): boolean => item.id === gatewayId);
      if (gateway !== undefined && this.pageActive) { void this.doDeepTestVncGateway(gateway); }
    };
    this.closeSheet();
  }

  private doDeleteRelay(id: string): void {
    const relay: RustDeskRelayConfig | undefined = this.relays.find((item: RustDeskRelayConfig): boolean => item.id === id);
    void appConfirm({
      title: t('rustdesk.rustdeskrelaypage.a19685', undefined, '删除中继服务器', this.i18nRevision) + (relay === undefined ? '' : '“' + relay.displayName() + t('common.punct.quote_close', undefined, '」')) + t('common.punct.question', undefined, '？'),
      message: relayDeleteMessage(this.hostCountForRelay(id), this.accountCountForRelay(id)),
      confirmLabel: t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      if (!this.srv.removeRelay(id)) {
        appToast(t('rustdesk.rustdeskrelaypage.593723', undefined, '中继服务器没有删除，请重试', this.i18nRevision), AppToastKind.ERROR);
        return;
      }
      this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), () => {
        this.expandedRelayIds = this.expandedRelayIds.filter((relayId: string): boolean => relayId !== id);
        this.relays = this.relays.filter((item: RustDeskRelayConfig): boolean => item.id !== id);
      });
      if (this.selectedPcRelay !== null && this.selectedPcRelay.id === id) { this.selectedPcRelay = null; }
      appToast(t('rustdesk.rustdeskrelaypage.150a21', undefined, '已删除中继服务器', this.i18nRevision), AppToastKind.SUCCESS);
    });
  }

  private async loadProOidcProviders(): Promise<void> {
    if (this.proBusy) { return; }
    const serverUrl: string = this.formProServer.trim();
    if (serverUrl === '') { this.formProError = t('rustdesk.rustdeskrelaypage.cd5498', undefined, '请先填写地址簿 API 地址', this.i18nRevision); return; }
    const attempt: number = ++this.proLoginAttempt;
    this.proBusy = true;
    this.proOidcProviders = [];
    this.formProError = '';
    try {
      const providers = await this.proSync.getOidcProviders(serverUrl);
      if (attempt !== this.proLoginAttempt || !this.showSheet || this.sheetContent !== 3 ||
        serverUrl !== this.formProServer.trim()) { return; }
      this.proOidcApiServer = serverUrl;
      this.proOidcProviders = providers;
      if (providers.length === 0) { this.formProError = t('rustdesk.rustdeskrelaypage.4fdddc', undefined, '这个 API 没有提供兼容的网页登录方式，请使用账号密码，或向管理员确认 API 地址', this.i18nRevision); }
    } catch (err) {
      if (attempt === this.proLoginAttempt && this.showSheet && this.sheetContent === 3) {
        this.formProError = err instanceof Error ? err.message : t('rustdesk.rustdeskrelaypage.ccb256', undefined, '无法读取网页登录方式，请稍后重试', this.i18nRevision);
      }
    } finally {
      if (attempt === this.proLoginAttempt) { this.proBusy = false; }
    }
  }

  private cancelProOidc(): void {
    this.proLoginAttempt++;
    this.proBusy = false;
    this.proOidcWaiting = false;
    this.formProError = t('rustdesk.rustdeskrelaypage.39d674', undefined, '已取消等待网页授权，迟到的授权结果不会保存。', this.i18nRevision);
  }

  private async doProLogin(oidcProvider: string = ''): Promise<void> {
    if (this.proBusy) { return; }
    const serverUrl = this.formProServer.trim();
    const username = this.formProUser.trim();
    const password = this.formProPwd;
    const challenge: RustDeskProLoginChallenge | null = this.proChallenge;
    let verificationCode: string = '';
    if (challenge !== null) {
      verificationCode = normalizeRustDeskProVerificationCode(challenge.kind, this.formProCode);
      if (verificationCode === '') {
        this.formProError = challenge.kind === 'tfa' ? t('rustdesk.rustdeskrelaypage.b869e7', undefined, '请输入身份验证器中的 6 位数字验证码', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.ee4931', undefined, '请输入邮件中的验证码', this.i18nRevision);
        return;
      }
    } else if (this.proRelayId === '' || serverUrl === '' ||
      (oidcProvider === '' && (username === '' || password === ''))) {
      this.formProError = t('rustdesk.rustdeskrelaypage.ed4897', undefined, '服务器地址、用户名和密码不能为空', this.i18nRevision);
      return;
    }
    this.proBusy = true;
    this.proOidcWaiting = oidcProvider !== '';
    this.formProError = '';
    this.formProServer = serverUrl;
    this.formProUser = username;
    const attempt: number = ++this.proLoginAttempt;
    const relayId: string = this.proRelayId;
    const snapshot: string = this.proFormSnapshot();
    const isCurrent = (): boolean => this.pageActive && this.showSheet && this.sheetContent === 3 &&
      attempt === this.proLoginAttempt && this.proRelayId === relayId && this.proFormSnapshot() === snapshot;
    const existing = this.proCreateNewAccount ? undefined : this.preferredProAccountForRelay(this.proRelayId);
    const accountId = this.proAccountId !== ''
      ? this.proAccountId
      : (existing ? existing.id : 'rdpro_' + Date.now().toString(36));
    try {
      const result = await this.proSync.loginAndSync({
        id: accountId,
        relayId,
        serverUrl,
        username,
        password,
        challenge: challenge ?? undefined,
        verificationCode,
        isCurrent,
        oidcProvider: oidcProvider === '' ? undefined : oidcProvider,
        openAuthorization: async (url: string): Promise<void> => {
          if (!isCurrent()) { throw new Error(t('rustdesk.rustdeskrelaypage.4985a1', undefined, '网页登录已取消', this.i18nRevision)); }
          const context = getContext(this) as common.UIAbilityContext;
          try {
            await context.startAbility({ action: 'ohos.want.action.viewData', uri: url,
              entities: ['entity.system.browsable'] });
          } catch (_err) { throw new Error(t('rustdesk.rustdeskrelaypage.5c5212', undefined, '无法打开系统浏览器，请检查浏览器是否可用后重试', this.i18nRevision)); }
        }
      });
      if (!isCurrent()) { return; }
      this.loadProAccounts();
      this.proAccountId = accountId;
      this.formProPwd = '';
      this.proChallenge = null;
      this.formProCode = '';
      // Signed in: nothing typed is left to lose.
      this.proFormBaseline = this.proFormSnapshot();
      const count = result.addedIds.length + result.updatedIds.length;
      const toast = this.proSyncToastResult(accountId, count, true);
      if (result.syncWarning !== undefined || !toast.capabilityReady) {
        // Readable, and still there to read: the sheet stays open with the reason and a 完成 button.
        this.formProError = '';
        this.formProNotice = result.syncWarning ?? toast.message;
        return;
      }
      appToast(toast.message, AppToastKind.SUCCESS);
      this.closeSheet();
    } catch (err) {
      if (!isCurrent()) { return; }
      const nextChallenge: RustDeskProLoginChallenge | undefined =
        err instanceof RustDeskProApiError ? err.challenge : undefined;
      if (nextChallenge !== undefined) {
        // Password accepted, the server wants a code: switch the sheet to the code step.
        const firstStep: boolean = this.proChallenge === null;
        this.proChallenge = nextChallenge;
        this.formProPwd = '';
        if (firstStep) { this.formProCode = ''; }
        this.formProError = firstStep ? '' : (err as RustDeskProApiError).message;
      } else {
        this.formProError = err instanceof Error ? err.message : t('rustdesk.rustdeskrelaypage.aeb6c8', undefined, '登录失败', this.i18nRevision);
      }
    } finally {
      if (attempt === this.proLoginAttempt) { this.proBusy = false; this.proOidcWaiting = false; }
    }
  }

  /** Leaves the code step; the password has to be entered again for a new challenge. */
  private cancelProVerification(): void {
    this.proChallenge = null;
    this.formProCode = '';
    this.formProPwd = '';
    this.formProError = '';
  }

  private proVerificationDescription(challenge: RustDeskProLoginChallenge): string {
    if (challenge.kind === 'tfa') {
      return t('rustdesk.rustdeskrelaypage.fe3b44', undefined, '这个账号开启了两步验证。请打开身份验证器（如 Google Authenticator），输入「', this.i18nRevision) +
        challenge.username + t('rustdesk.rustdeskrelaypage.a2234e', undefined, '」当前显示的验证码。', this.i18nRevision);
    }
    return challenge.email !== ''
      ? t('rustdesk.rustdeskrelaypage.b874c6', undefined, '服务器已向 ', this.i18nRevision) + challenge.email + t('rustdesk.rustdeskrelaypage.22ff11', undefined, ' 发送验证码，请输入邮件中的验证码。', this.i18nRevision)
      : t('rustdesk.rustdeskrelaypage.30bd01', undefined, '服务器已向账号绑定的邮箱发送验证码，请输入邮件中的验证码。', this.i18nRevision);
  }

  private async doProSync(accountId: string): Promise<void> {
    if (this.proSyncingIds.indexOf(accountId) >= 0) { return; }
    this.proSyncingIds = this.proSyncingIds.concat([accountId]);
    try {
      const result = await this.proSync.sync(accountId);
      this.loadProAccounts();
      const count = result.addedIds.length + result.updatedIds.length;
      const toast = this.proSyncToastResult(accountId, count, false);
      if (this.showSheet && this.sheetContent === 3 && this.proAccountId === accountId) {
        this.formProNotice = toast.message;
        this.formProError = '';
      }
      appToast(toast.message, toast.capabilityReady ? AppToastKind.SUCCESS : AppToastKind.INFO,
        toast.capabilityReady ? 0 : 3600);
    } catch (err) {
      this.formProError = err instanceof Error ? err.message : t('rustdesk.rustdeskrelaypage.a8f14c', undefined, '同步失败', this.i18nRevision);
      this.loadProAccounts();
      appToast(this.formProError, AppToastKind.ERROR);
    } finally {
      this.proSyncingIds = this.proSyncingIds.filter((id: string): boolean => id !== accountId);
    }
  }

  private doProLogout(accountId: string): void {
    void appConfirm({
      title: t('rustdesk.rustdeskrelaypage.877744', undefined, '删除这个地址簿账号？', this.i18nRevision),
      message: t('rustdesk.rustdeskrelaypage.bba248', undefined, '会先在服务器上退出登录，再从本机删除这个账号；通过它同步的主机会保留。', this.i18nRevision),
      confirmLabel: t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision), destructive: true
    }).then((confirmed: boolean): void => {
      if (confirmed) { void this.removeProAccount(accountId); }
    });
  }

  /** Logs out on the server when it can be reached (offline it is skipped there), then removes the account here. */
  private async removeProAccount(accountId: string): Promise<void> {
    if (this.proBusy) { return; }
    this.proBusy = true;
    this.formProError = '';
    try {
      await this.proSync.logout(accountId);
      this.loadProAccounts();
      appToast(t('rustdesk.rustdeskrelaypage.9161cc', undefined, '已删除地址簿账号', this.i18nRevision), AppToastKind.SUCCESS);
      this.closeSheet();
    } catch (err) {
      this.formProError = t('rustdesk.rustdeskrelaypage.93efd9', undefined, '没有删除：', this.i18nRevision) + (err instanceof Error && err.message !== '' ? err.message : t('rustdesk.rustdeskrelaypage.f74140', undefined, '请重试', this.i18nRevision));
    } finally {
      this.proBusy = false;
    }
  }

  // ==================== Layout helpers ====================

  private cardColumns(): number {
    if (this.breakpoint === 'xl') { return this.isDesktopDevice ? 1 : 3; }
    if (this.breakpoint === 'lg') { return 3; }
    if (this.breakpoint === 'md') { return 2; }
    return 1;
  }
  private cardGap(): number { return AppSpace.lg; }
  private gridColumnsTemplate(): string {
    const columns: number = this.cardColumns();
    if (columns >= 4) { return '1fr 1fr 1fr 1fr'; }
    if (columns === 3) { return '1fr 1fr 1fr'; }
    if (columns === 2) { return '1fr 1fr'; }
    return '1fr';
  }
  private contentSidePadding(): number {
    if (this.breakpoint === 'xl') { return AppSpace.xxxl; }
    if (this.breakpoint === 'lg') { return AppSpace.xxl; }
    return AppSpace.xl;
  }

  private isPC(): boolean {
    return this.isDesktopDevice && this.breakpoint === 'xl';
  }

  private relaySheetHeight(): SheetSize { return SheetSize.FIT_CONTENT; }

  /** The VNC Gateway flow follows the VNC host-add sheet: the same keyboard and content contract. */
  private relaySheetKeyboardAvoidMode(): SheetKeyboardAvoidMode {
    return resolveHostAddSheetKeyboardAvoidMode(this.sheetContent === 10 ? 'vnc' : '', this.breakpoint) === 'resize'
      ? SheetKeyboardAvoidMode.RESIZE_ONLY
      : SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL;
  }

  // ==================== Card look (hover, press, focus, elevation) ====================

  private onCardHover(key: string, hovering: boolean): void {
    if (hovering) {
      this.hoveredCardKey = key;
    } else if (this.hoveredCardKey === key) {
      this.hoveredCardKey = '';
    }
  }

  private onCardTouch(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedCardKey = key; }
    if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.pressedCardKey === key) {
      this.pressedCardKey = '';
    }
  }

  /** A card's fill with the hover / press overlay laid over it, so a selected row keeps its colour. */
  private cardFill(key: string, base: string): string {
    if (this.pressedCardKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hoveredCardKey === key ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  /** A pressed card gives a little. */
  private cardScale(key: string): number {
    return this.pressedCardKey === key ? 0.98 : 1;
  }

  /** Cards rest low; the one under the pointer lifts a level (as the home host cards). */
  private cardShadow(key: string): ShadowOptions {
    return appElevation(this.hoveredCardKey === key ? AppElevationLevel.MID : AppElevationLevel.LOW,
      this.theme === 'dark');
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** The rounded-square tile behind a card's icon: the home host cards' shape. */
  private iconTileSize(): number {
    return this.breakpoint === 'sm' ? AppSize.controlMd : AppSize.minTouchTarget;
  }

  /** Type badges only say something when RustDesk relays and VNC Gateways share the list. */
  private showTypeBadges(): boolean {
    return this.relays.length > 0 && this.vncGateways.length > 0;
  }

  /** Cards come in from below and leave sideways; the timing follows the animateTo that adds or removes them. */
  private listItemTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY; }
    return TransitionEffect.asymmetric(
      TransitionEffect.translate({ y: 18 }).combine(TransitionEffect.OPACITY),
      TransitionEffect.translate({ x: -160, y: -AppSpace.md })
        .combine(TransitionEffect.scale({ x: 0.82, y: 0.82 }))
        .combine(TransitionEffect.OPACITY)
    );
  }

  /** An expanding section: fades in while it settles down from just above. */
  private expandTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.standard))
      .combine(TransitionEffect.translate({ y: -AppSpace.md }).animation(AppMotion.spring(AppMotion.springStandard())));
  }

  private toggleRelayMenu(relayId: string): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.quick), (): void => {
      this.menuVisibleRelayId = (this.menuVisibleRelayId === relayId) ? '' : relayId;
    });
  }

  private relaySaveRecoveryHint(): string {
    if (this.relaySaveRecovery === 'unlock') { return t('rustdesk.rustdeskrelaypage.16b675', undefined, '请先在「数据安全」中解锁；返回后草稿仍会保留。', this.i18nRevision); }
    if (this.relaySaveRecovery === 'wait_for_restore') { return t('rustdesk.rustdeskrelaypage.36f690', undefined, '等数据恢复完成后再重试，无需重新填写。', this.i18nRevision); }
    if (this.relaySaveRecovery === 'review_account') { return t('rustdesk.rustdeskrelaypage.a7d069', undefined, '该记录属于另一账号；请切回原账号，或关闭后重新添加。', this.i18nRevision); }
    return '';
  }

  private relayKeyVerdictBanner(verdict: string): AppBannerKind {
    if (verdict === 'accepted') { return AppBannerKind.SUCCESS; }
    if (verdict === 'rejected' || verdict === 'license_overuse') { return AppBannerKind.ERROR; }
    return AppBannerKind.WARNING;
  }

  private addressBookModeIndex(): number {
    const mode: RustDeskAddressBookMode = this.formAddressBookMode();
    if (mode === 'sync') { return 1; }
    if (mode === 'server_pro') { return 2; }
    return 0;
  }

  private addressBookModeAt(index: number): RustDeskAddressBookMode {
    if (index === 1) { return 'sync'; }
    if (index === 2) { return 'server_pro'; }
    return 'none';
  }

  private keyModeIndex(): number {
    if (this.formKeyMode === 'server_public_key') { return 1; }
    if (this.formKeyMode === 'shared_access_key') { return 2; }
    return 0;
  }

  private keyModeAt(index: number): RustDeskRelayKeyMode {
    if (index === 1) { return 'server_public_key'; }
    if (index === 2) { return 'shared_access_key'; }
    return 'auto';
  }

  // ==================== Build ====================

  build() {
    Stack() {
      if (this.isPC()) {
        // PC: fixed-height layout — left list + right detail each scroll independently
        Column() {
          Column().height(this.contentTopSpacer())
          if (this.totalRelayCount() > 0) {
            this.statsBar()
          }
          if (this.totalRelayCount() === 0) {
            Column() {
              this.emptyState()
            }.width('100%').layoutWeight(1).alignItems(HorizontalAlign.Start)
          } else {
            this.pcLayout()
          }
        }
        .width('100%').height('100%')
        .padding({ left: this.contentSidePadding(), right: this.contentSidePadding() })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      } else {
        // Mobile/tablet: scrollable content
        Scroll() {
          Column() {
            Column().height(this.contentTopSpacer())
            if (this.totalRelayCount() > 0) {
              this.statsBar()
            }
            if (this.totalRelayCount() === 0) {
              Column() {
                this.emptyState()
              }.width('100%').alignItems(HorizontalAlign.Start)
            } else {
              if (this.breakpoint === 'sm') {
                this.mobileList()
              } else {
                this.tabletGrid()
              }
            }
            if (this.breakpoint !== 'sm') {
              Column().height(rustDeskRelayDirectoryBottomClearance(this.breakpoint))
            }
          }.width('100%').padding({ left: this.contentSidePadding(), right: this.contentSidePadding() })
        }
        .width('100%').height('100%').align(Alignment.TopStart)
        .scrollBar(this.breakpoint === 'sm' ? BarState.Off : BarState.Auto).edgeEffect(EdgeEffect.Spring)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }
    }
    .width('100%').height('100%')
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = next.height as number;
      if (Number.isFinite(height) && height > 0 && Math.abs(height - this.pageViewportHeight) >= 1) {
        this.pageViewportHeight = height;
      }
    })
    .overlay(this.TitleBarOverlay(), { align: Alignment.Top })
    .bindSheet($$this.showSheet, this.relaySheetBuilderKeyboardStable(), {
      height: this.relaySheetHeight(),
      preferType: this.breakpoint === 'sm' ? SheetType.BOTTOM : SheetType.CENTER,
      dragBar: false,
      keyboardAvoidMode: this.relaySheetKeyboardAvoidMode(),
      backgroundColor: this.pal().sheetBg, blurStyle: BlurStyle.NONE, showClose: false,
      onWillDismiss: (action: DismissSheetAction): void => {
        // closeSheet() (a save, or a close already confirmed) also arrives here: it goes straight through.
        if (this.relaySheetClosing || this.relaySheetUnsavedLabel() === '') {
          this.relaySheetClosing = true;
          action.dismiss();
          return;
        }
        this.confirmDiscardRelaySheet((): void => { this.relaySheetClosing = true; action.dismiss(); });
      },
      onWillSpringBackWhenDismiss: (action: SpringBackAction): void => {
        // Stay up while the question is asked; otherwise no bounce before the one exit animation.
        if (!this.relaySheetClosing && this.relaySheetUnsavedLabel() !== '') { action.springBack(); }
      },
      onAppear: () => { this.relaySheetMounted = true; },
      onDisappear: () => { this.relaySheetMounted = false; this.finishSheetDismiss(); }
    })
  }

  // ==================== Stats Bar ====================

  private statItems(): RelayStatItem[] {
    return [
      { label: t('rustdesk.rustdeskrelaypage.f7ee5d', undefined, '中继', this.i18nRevision), value: this.totalRelayCount().toString(), color: this.pal().text },
      { label: t('rustdesk.rustdeskrelaypage.0373ff', undefined, '在线', this.i18nRevision), value: this.onlineCount().toString(), color: this.pal().success },
      { label: t('rustdesk.rustdeskrelaypage.5caf27', undefined, '异常', this.i18nRevision), value: this.errorCount().toString(), color: this.pal().danger },
      { label: t('rustdesk.rustdeskrelaypage.c3d92b', undefined, '账号', this.i18nRevision), value: this.totalAccountCount().toString(), color: this.pal().text },
      { label: t('rustdesk.rustdeskrelaypage.2e8a0c', undefined, '主机', this.i18nRevision), value: this.totalHostCount().toString(), color: this.pal().text }
    ];
  }

  @Builder statsBar() {
    Scroll() {
      Row({ space: AppSpace.md }) {
        // Rendered from data: a @Builder given plain values does not refresh when the counts change.
        ForEach(this.statItems(), (item: RelayStatItem): void => {
          this._statChip(item.label, item.value, item.color)
        }, (item: RelayStatItem): string => item.label + ':' + item.value + ':' + item.color)
      }
    }
    .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    .width('100%').padding({ bottom: AppSpace.lg }).align(Alignment.Start)
  }

  @Builder _statChip(label: string, value: string, color: string) {
    Row({ space: AppSpace.xs }) {
      Text(label).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text3).fontFamily(this.font())
      Text(value).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.bold).fontColor(color).fontFamily(this.font())
    }
    .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.pal().surface)
    .accessibilityGroup(true).accessibilityText(label + ' ' + value)
  }

  // ==================== Empty State ====================

  @Builder emptyState() {
    Column() {
      SymbolGlyph(protocolIcon('rustdesk_relay'))
        .fontSize(48)
        .fontColor([this.pal().text3]).accessibilityLevel('no')
      Text(t('rustdesk.rustdeskrelaypage.7643d5', undefined, '还没有中继服务器', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.semibold)
        .fontColor(this.pal().text).fontFamily(this.font())
        .margin({ top: AppSpace.xl })
      Text(t('rustdesk.rustdeskrelaypage.1de05f', undefined, '点「+」添加 RustDesk 中继或 VNC 网关', this.i18nRevision))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text3).fontFamily(this.font())
        .textAlign(TextAlign.Center).margin({ top: AppSpace.sm })
    }
    .width('100%').constraintSize({ minHeight: 420 })
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
  }

  // ==================== Mobile List (swipeAction) ====================

  @Builder mobileList() {
    List() {
      ForEach(this.relays, (relay: RustDeskRelayConfig) => {
        ListItem() {
          this.relayCardContent(relay, false)
        }
        .swipeAction({
          start: {
            builder: () => { this.rightSwipeActions(relay) },
            actionAreaDistance: 100
          },
          end: {
            builder: () => { this.leftSwipeActions(relay) },
            actionAreaDistance: 112
          },
          edgeEffect: SwipeEdgeEffect.Spring
        })
        .transition(this.listItemTransition())
      }, (relay: RustDeskRelayConfig): string => this.relayCardKey(relay))
      ForEach(this.vncGateways, (gateway: VncGatewayView) => {
        ListItem() {
          this.vncGatewayCardContent(gateway)
        }
        .transition(this.listItemTransition())
      }, (gateway: VncGatewayView): string => this.gatewayCardKey(gateway))
      ListItem() {
        Column().height(rustDeskRelayDirectoryBottomClearance(this.breakpoint))
      }
    }
    .width('100%')
    .listDirection(Axis.Vertical)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .divider({ strokeWidth: this.cardGap(), color: Color.Transparent })
  }

  // Right swipe: test + edit (same pattern as KeyVaultPage editLockRow)
  @Builder rightSwipeActions(relay: RustDeskRelayConfig) {
    Row({ space: AppSpace.xs }) {
      Button() {
        SymbolGlyph($r('sys.symbol.bolt_fill')).fontSize(AppSize.iconSm).fontColor([appUiOnAccentText(this.accentColor)])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(appUiButtonFill(this.accentColor))
      .enabled(!this.isRelayTesting(relay.id)).opacity(this.isRelayTesting(relay.id) ? 0.5 : 1)
      .accessibilityText(this.isRelayTesting(relay.id) ? t('rustdesk.rustdeskrelaypage.769ff6', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision))
      .onClick(() => { void this.doTestRelay(relay); })

      Button() {
        SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(AppSize.iconSm).fontColor([Color.White])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().editColor)
      .accessibilityText(t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision))
      .onClick(() => { this.openEditRelaySheet(relay); })
    }
    .height('100%').alignItems(VerticalAlign.Center)
    .padding({ left: AppSpace.xs, right: AppSpace.xs })
  }

  // Left swipe: test + delete
  @Builder leftSwipeActions(relay: RustDeskRelayConfig) {
    Row({ space: AppSpace.xs }) {
      Button() {
        SymbolGlyph($r('sys.symbol.bolt_fill')).fontSize(AppSize.iconSm).fontColor([appUiOnAccentText(this.accentColor)])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(appUiButtonFill(this.accentColor))
      .enabled(!this.isRelayTesting(relay.id)).opacity(this.isRelayTesting(relay.id) ? 0.5 : 1)
      .accessibilityText(this.isRelayTesting(relay.id) ? t('rustdesk.rustdeskrelaypage.769ff6', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision))
      .onClick(() => { void this.doTestRelay(relay); })
      Button() {
        SymbolGlyph($r('sys.symbol.ohos_trash')).fontSize(AppSize.iconSm).fontColor([Color.White])
      }
      .width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().danger)
      .accessibilityText(t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision))
      .onClick(() => { this.doDeleteRelay(relay.id); })
    }
    .height('100%').alignItems(VerticalAlign.Center)
    .padding({ left: AppSpace.xs, right: AppSpace.xs })
  }

  // ==================== Tablet Grid ====================

  @Builder tabletGrid() {
    Grid() {
      ForEach(this.relays, (relay: RustDeskRelayConfig) => {
        GridItem() {
          this.relayCardContent(relay, true)
        }
        .transition(this.listItemTransition())
      }, (relay: RustDeskRelayConfig): string => this.relayCardKey(relay))
      ForEach(this.vncGateways, (gateway: VncGatewayView) => {
        GridItem() {
          this.vncGatewayCardContent(gateway)
        }
        .transition(this.listItemTransition())
      }, (gateway: VncGatewayView): string => this.gatewayCardKey(gateway))
    }
    .columnsTemplate(this.gridColumnsTemplate())
    .columnsGap(this.cardGap())
    .rowsGap(this.cardGap())
    .width('100%')
    .align(Alignment.TopStart)
  }

  // ==================== PC Layout (左侧列表 + 右侧详情) ====================

  @Builder pcLayout() {
    Row() {
      // Left: relay list
      Column() {
        List() {
          ForEach(this.relays, (relay: RustDeskRelayConfig) => {
            ListItem() {
              this.pcListItem(relay)
            }
          }, (relay: RustDeskRelayConfig): string => this.relayCardKey(relay))
          ForEach(this.vncGateways, (gateway: VncGatewayView) => {
            ListItem() {
              this.pcVncGatewayListItem(gateway)
            }
          }, (gateway: VncGatewayView): string => this.gatewayCardKey(gateway))
        }
        .width('100%').layoutWeight(1)
        .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
        .divider({ strokeWidth: AppSpace.xs, color: Color.Transparent })
      }
      .width(300).padding({ right: AppSpace.lg })

      // Right: detail panel — card with explicit height constraint
      Column() {
        if (this.selectedPcRelay !== null) {
          ForEach([(this.selectedPcRelay as RustDeskRelayConfig).id], (id: string) => {
            Column() {
              this.pcDetailPanelContent()
            }
            .width('100%').height('100%')
            .borderRadius(AppRadius.xxl).backgroundColor(this.pal().card).backgroundBlurStyle(BlurStyle.Regular)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
            .shadow(appElevation(AppElevationLevel.MID, this.theme === 'dark'))
            .transition(AppMotion.fadeScaleTransition())
          }, (id: string): string => id)
        } else if (this.selectedPcVncGateway !== null) {
          ForEach([(this.selectedPcVncGateway as VncGatewayView).id], (id: string) => {
            Column() {
              this.vncGatewayDetailPanelContent()
            }
            .width('100%').height('100%')
            .borderRadius(AppRadius.xxl).backgroundColor(this.pal().card).backgroundBlurStyle(BlurStyle.Regular)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
            .shadow(appElevation(AppElevationLevel.MID, this.theme === 'dark'))
            .transition(AppMotion.fadeScaleTransition())
          }, (id: string): string => id)
        } else {
          Column() {
            SymbolGlyph(protocolIcon('rustdesk_relay'))
              .fontSize(36).fontColor([this.pal().text3]).accessibilityLevel('no')
            Text(t('rustdesk.rustdeskrelaypage.69cb0b', undefined, '选择一个服务器', this.i18nRevision)).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
              .fontColor(this.pal().text2).fontFamily(this.font()).margin({ top: AppSpace.md })
            Text(t('rustdesk.rustdeskrelaypage.59d927', undefined, '查看详细信息', this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .fontColor(this.pal().text3).fontFamily(this.font()).margin({ top: AppSpace.xxs })
          }.width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
        }
      }.layoutWeight(1).height('100%')
    }.width('100%').layoutWeight(1).constraintSize({ minHeight: 420 })
  }

  /** The left edge of a selected PC list row: an accent bar, so the choice does not rest on the fill alone. */
  @Builder pcSelectionBar(args: RelaySelectionBarArgs) {
    Column()
      .width(3).height(AppSize.iconLg).borderRadius(AppRadius.full)
      .backgroundColor(args.selected ? appUiButtonFill(this.accentColor) : 'rgba(0,0,0,0)')
      .margin({ right: AppSpace.sm })
  }

  /** One object argument, so the tile follows a status colour that changes while the card stays. */
  @Builder relayIconTile(args: RelayIconTileArgs) {
    Column() {
      SymbolGlyph(args.icon)
        .fontSize(args.size >= AppSize.minTouchTarget ? AppSize.iconLg : AppSize.iconMd)
        .fontColor([args.color])
    }
    .width(args.size).height(args.size)
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.pal().surface)
    .justifyContent(FlexAlign.Center)
    .accessibilityLevel('no')
  }

  @Builder pcListItem(relay: RustDeskRelayConfig) {
    Row() {
      this.pcSelectionBar({ selected: this.selectedPcRelay !== null &&
        (this.selectedPcRelay as RustDeskRelayConfig).id === relay.id })
      this.relayIconTile({ icon: protocolIcon('rustdesk_relay'), color: this.relayStatusColor(relay),
        size: AppSize.controlMd })
      Column({ space: AppSpace.xxs }) {
        Row() {
          if (this.showTypeBadges()) { this.relayTypeBadge(t('rustdesk.rustdeskdiagnosticshud.fa5cd5', undefined, 'RustDesk 中继', this.i18nRevision)) }
          Text(relay.displayName()).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
            .maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.semibold)
            .fontColor(this.pal().text).fontFamily(this.font())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        }.width('100%')
        Row() {
          Column().width(AppSpace.sm).height(AppSpace.sm).borderRadius(AppRadius.full)
            .backgroundColor(this.relayStatusColor(relay))
          Text(this.relayStatusLabel(relay)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .maxFontScale(AppType.denseMaxFontScale).fontColor(this.relayStatusColor(relay))
            .fontFamily(this.font()).margin({ left: AppSpace.xs })
          Text(' · ' + this.hostCountForRelay(relay.id) + t('rustdesk.rustdeskrelaypage.dda4f8', undefined, '台主机', this.i18nRevision)).fontSize(AppType.caption.size)
            .maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text3).fontFamily(this.font())
          Text(' · ' + this.accountCountForRelay(relay.id) + t('rustdesk.rustdeskrelaypage.c3d92b', undefined, '账号', this.i18nRevision)).fontSize(AppType.caption.size)
            .maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text3).fontFamily(this.font())
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
      // ⋯ menu
      Column() {
        AppIconButton({ symbol: $r('sys.symbol.dot_grid_2x2'), label: t('rustdesk.rustdeskrelaypage.77836d', undefined, '更多操作', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
          onTap: (): void => { this.toggleRelayMenu(relay.id); } })
      }
      .bindPopup(this.menuVisibleRelayId === relay.id, {
        builder: this.pcMenuBuilder(relay),
        placement: Placement.BottomRight,
        enableArrow: true,
        popupColor: this.pal().card,
        width: this.pcMenuWidth(),
        onStateChange: (e: Object) => {
          const ev: Record<string, boolean> = e as Record<string, boolean>;
          if (!ev['isVisible']) { this.menuVisibleRelayId = ''; }
        }
      })
    }
    .width('100%').padding({ left: AppSpace.xs, right: AppSpace.sm, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.cardFill('pc-relay:' + relay.id,
      this.selectedPcRelay !== null && (this.selectedPcRelay as RustDeskRelayConfig).id === relay.id ?
        this.pal().surface : 'rgba(0,0,0,0)'))
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(relay.displayName() + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.relayStatusLabel(relay))
    .accessibilitySelected(this.selectedPcRelay !== null &&
      (this.selectedPcRelay as RustDeskRelayConfig).id === relay.id)
    .onHover((hovering: boolean): void => { this.onCardHover('pc-relay:' + relay.id, hovering); })
    .onTouch((event: TouchEvent): void => { this.onCardTouch('pc-relay:' + relay.id, event); })
    .onClick(() => {
      this.selectedPcRelay = relay;
      this.selectedPcVncGateway = null;
    })
  }

  @Builder pcVncGatewayListItem(gateway: VncGatewayView) {
    Row() {
      this.pcSelectionBar({ selected: this.selectedPcVncGateway !== null &&
        this.selectedPcVncGateway.id === gateway.id })
      this.relayIconTile({ icon: protocolIcon('vnc_gateway'), color: this.vncGatewayStatusColor(gateway),
        size: AppSize.controlMd })
      Column({ space: AppSpace.xxs }) {
        Row() {
          if (this.showTypeBadges()) { this.relayTypeBadge('VNC Gateway') }
          Text(gateway.label).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
            .maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.semibold).fontColor(this.pal().text)
            .fontFamily(this.font()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        }.width('100%')
        Text(this.vncGatewayStatusLabel(gateway)).fontSize(AppType.caption.size)
          .lineHeight(AppType.caption.lineHeight).maxFontScale(AppType.denseMaxFontScale)
          .fontColor(this.vncGatewayStatusColor(gateway)).fontFamily(this.font())
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
      AppIconButton({ symbol: $r('sys.symbol.square_and_pencil'), label: t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
        onTap: (): void => { this.openEditVncGatewaySheet(gateway); } })
    }
    .width('100%').padding({ left: AppSpace.xs, right: AppSpace.sm, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.cardFill('pc-gateway:' + gateway.id,
      this.selectedPcVncGateway !== null && this.selectedPcVncGateway.id === gateway.id ?
        this.pal().surface : 'rgba(0,0,0,0)'))
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(gateway.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.vncGatewayStatusLabel(gateway))
    .accessibilitySelected(this.selectedPcVncGateway !== null && this.selectedPcVncGateway.id === gateway.id)
    .onHover((hovering: boolean): void => { this.onCardHover('pc-gateway:' + gateway.id, hovering); })
    .onTouch((event: TouchEvent): void => { this.onCardTouch('pc-gateway:' + gateway.id, event); })
    .onClick((): void => {
      this.selectedPcVncGateway = gateway;
      this.selectedPcRelay = null;
    })
  }

  private pcMenuWidth(): number {
    const labels: string[] = [t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision), t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision), t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision)];
    let longestTextVp: number = 0;
    const uiContext = this.getUIContext();
    labels.forEach((label: string): void => {
      const measuredPx: number = uiContext.getMeasureUtils().measureText({
        textContent: label,
        fontSize: AppType.footnote.size
      });
      longestTextVp = Math.max(longestTextVp, uiContext.px2vp(measuredPx));
    });
    // Popup shell padding + button padding + 16vp icon + 8vp text gap.
    return Math.ceil(longestTextVp + 56);
  }

  @Builder pcMenuBuilder(relay: RustDeskRelayConfig) {
    Column() {
      Button() {
        Row({ space: AppSpace.md }) {
          SymbolGlyph($r('sys.symbol.bolt_fill')).fontSize(AppSize.iconSm).fontColor([this.pal().text])
          Text(this.isRelayTesting(relay.id) ? t('rustdesk.rustdeskrelaypage.f2f55d', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision)).fontSize(AppType.footnote.size)
            .fontColor(this.pal().text)
        }.width('100%')
      }
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget }).backgroundColor(Color.Transparent)
      .borderRadius(AppRadius.sm).padding({ left: AppSpace.md, right: AppSpace.md })
      .enabled(!this.isRelayTesting(relay.id))
      .onClick(() => { this.menuVisibleRelayId = ''; void this.doTestRelay(relay); })

      Divider().strokeWidth(AppStroke.hairline).color(this.pal().cardBorder).width('100%')

      Button() {
        Row({ space: AppSpace.md }) {
          SymbolGlyph($r('sys.symbol.square_and_pencil')).fontSize(AppSize.iconSm).fontColor([this.pal().text])
          Text(t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text)
        }.width('100%')
      }
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget }).backgroundColor(Color.Transparent)
      .borderRadius(AppRadius.sm).padding({ left: AppSpace.md, right: AppSpace.md })
      .onClick(() => { this.menuVisibleRelayId = ''; this.openEditRelaySheet(relay); })

      Divider().strokeWidth(AppStroke.hairline).color(this.pal().cardBorder).width('100%')

      Button() {
        Row({ space: AppSpace.md }) {
          SymbolGlyph($r('sys.symbol.ohos_trash')).fontSize(AppSize.iconSm).fontColor([this.pal().danger])
          Text(t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().danger)
        }.width('100%')
      }
      .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget }).backgroundColor(Color.Transparent)
      .borderRadius(AppRadius.sm).padding({ left: AppSpace.md, right: AppSpace.md })
      .onClick(() => { this.menuVisibleRelayId = ''; this.doDeleteRelay(relay.id); })
    }
    .width('100%').padding(AppSpace.xs).borderRadius(AppRadius.lg)
  }

  /** A VNC Gateway check's result: colour by state, the code small below for support, 确认证书 when asked. */
  @Builder vncCheckResultView(gateway: VncGatewayView, size: number) {
    Column({ space: AppSpace.xs }) {
      Text(this.vncTestResult).fontSize(size >= 12 ? AppType.footnote.size : AppType.caption.size)
        .lineHeight(size >= 12 ? AppType.footnote.lineHeight : AppType.caption.lineHeight)
        .fontColor(this.vncTestState === 'ok' ? this.pal().success :
          (this.vncTestState === 'failed' ? this.pal().danger : this.pal().text2))
        .width('100%')
      if (this.vncTestCode !== '') {
        Text(t('rustdesk.rustdeskrelaypage.9a7b38', undefined, '代码 ', this.i18nRevision) + this.vncTestCode).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .width('100%').copyOption(CopyOptions.InApp)
      }
      if (this.gatewayAwaitsCertificate(gateway)) {
        Column() {
          AppButton({ label: t('rustdesk.rustdeskrelaypage.30c449', undefined, '确认证书', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM,
            onTap: (): void => { this.openPendingVncCertificateTrust(); } })
        }.margin({ top: AppSpace.xs })
      }
    }.alignItems(HorizontalAlign.Start).width('100%')
    .padding(size >= 12 ? AppSpace.lg : 0).borderRadius(AppRadius.md)
    .backgroundColor(size >= 12 ? this.pal().surface : Color.Transparent)
  }

  @Builder _pcSectionTitle(title: string) {
    Text(title).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
      .fontColor(this.pal().text3).fontFamily(this.font()).fontWeight(AppWeight.medium)
      .width('100%').margin({ bottom: AppSpace.md })
  }

  @Builder _pcDivider() {
    Row().width('100%').height(AppStroke.hairline).backgroundColor(this.pal().divider)
      .margin({ top: AppSpace.xs, bottom: AppSpace.xs })
  }

  @Builder vncGatewayDetailPanelContent() {
    if (this.selectedPcVncGateway !== null) {
      Scroll() {
      Column() {
        Row() {
          Column() {
            Row({ space: AppSpace.md }) {
              SymbolGlyph(protocolIcon('vnc_gateway')).fontSize(AppSize.iconLg)
                .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
              Text('VNC Gateway').fontSize(AppType.caption.size)
                .fontColor(appUiAccentInk(this.accentColor, this.pal().text)).fontFamily(this.font())
            }
            Text((this.selectedPcVncGateway as VncGatewayView).label)
              .fontSize(AppType.title1.size).lineHeight(AppType.title1.lineHeight).fontWeight(AppWeight.bold)
              .fontColor(this.pal().text).fontFamily(this.font())
              .margin({ top: AppSpace.md }).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.vncGatewayStatusLabel(this.selectedPcVncGateway as VncGatewayView))
              .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
              .fontColor(this.vncGatewayStatusColor(this.selectedPcVncGateway as VncGatewayView))
              .fontFamily(this.font()).margin({ top: AppSpace.xs })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Row({ space: AppSpace.md }) {
            AppButton({ label: this.testingVncGatewayId === (this.selectedPcVncGateway as VncGatewayView).id ?
              t('rustdesk.rustdeskrelaypage.f2f55d', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.ee7037', undefined, '测试 TCP', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.SM,
              isEnabled: this.testingVncGatewayId === '',
              onTap: (): void => { void this.doTestVncGateway(this.selectedPcVncGateway as VncGatewayView); } })
            AppButton({ label: this.testingVncGatewayId === (this.selectedPcVncGateway as VncGatewayView).id &&
              this.testingVncGatewayRequestId > 0 ? t('rustdesk.rustdeskrelaypage.b83947', undefined, '取消检查', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.8be526', undefined, '深度检查', this.i18nRevision),
              kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM,
              isEnabled: this.testingVncGatewayId === '' ||
                (this.testingVncGatewayId === (this.selectedPcVncGateway as VncGatewayView).id &&
                this.testingVncGatewayRequestId > 0),
              onTap: (): void => {
                const gateway: VncGatewayView = this.selectedPcVncGateway as VncGatewayView;
                if (this.testingVncGatewayRequestId > 0 && this.testingVncGatewayId === gateway.id) {
                  this.cancelDeepTestVncGateway(gateway.id);
                } else {
                  void this.doDeepTestVncGateway(gateway);
                }
              } })
            AppButton({ label: t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.openEditVncGatewaySheet(this.selectedPcVncGateway as VncGatewayView); } })
          }
        }.width('100%').padding({ bottom: AppSpace.xl })
        .border({ width: { bottom: AppStroke.hairline }, color: this.pal().divider })
        .margin({ bottom: AppSpace.xl })
        this._pcSectionTitle(t('rustdesk.rustdeskrelaypage.30d94c', undefined, '服务器', this.i18nRevision))
        Column() {
          this._pcEndpointRow(t('rustdesk.rustdeskrelaypage.2a1cad', undefined, '地址', this.i18nRevision), (this.selectedPcVncGateway as VncGatewayView).host,
            (this.selectedPcVncGateway as VncGatewayView).port)
          if ((this.selectedPcVncGateway as VncGatewayView).path !== '') {
            this._pcDivider()
            this._pcEndpointRow(t('rustdesk.rustdeskdiagnosticshud.9132e0', undefined, '路径', this.i18nRevision), (this.selectedPcVncGateway as VncGatewayView).path, 0)
          }
          if ((this.selectedPcVncGateway as VncGatewayView).targetId !== '') {
            this._pcDivider()
            this._pcEndpointRow(t('rustdesk.rustdeskrelaypage.941f08', undefined, '目标', this.i18nRevision), this.redactedVncTarget((this.selectedPcVncGateway as VncGatewayView).targetId), 0)
          }
          this._pcDivider()
          this._pcEndpointRow(t('rustdesk.rustdeskrelaypage.8e662a', undefined, '安全', this.i18nRevision), (this.selectedPcVncGateway as VncGatewayView).tls ? 'TLS' : t('rustdesk.rustdeskrelaypage.f69a12', undefined, '明文', this.i18nRevision), 0)
        }.width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface).padding(AppSpace.lg)
        .margin({ bottom: AppSpace.lg })
        this._pcSectionTitle(t('rustdesk.rustdeskrelaypage.5d74a0', undefined, '健康诊断', this.i18nRevision))
        if (this.vncTestResultId === (this.selectedPcVncGateway as VncGatewayView).id && this.vncTestResult !== '') {
          this.vncCheckResultView(this.selectedPcVncGateway as VncGatewayView, 12)
        } else {
          Text(vncGatewayAvailability((this.selectedPcVncGateway as VncGatewayView).transport,
            (this.selectedPcVncGateway as VncGatewayView).tls,
            (this.selectedPcVncGateway as VncGatewayView).tokenConfigured,
            (this.selectedPcVncGateway as VncGatewayView).repeaterMode).message ||
            t('rustdesk.rustdeskrelaypage.008e9f', undefined, '还没有检查网关；TCP 测试通过不代表 VNC 可以连接', this.i18nRevision))
            .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text3)
            .width('100%').padding(AppSpace.lg)
            .borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
        }
        Blank().height(AppSpace.xxxl)
        AppButton({ label: t('rustdesk.rustdeskrelaypage.8257bc', undefined, '删除此 VNC 网关', this.i18nRevision), kind: AppButtonKind.DANGER, stretch: true,
          onTap: (): void => { this.doDeleteVncGateway(this.selectedPcVncGateway as VncGatewayView); } })
      }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxl, bottom: AppSpace.xxl })
      }.width('100%').height('100%').scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
    }
  }

  // PC detail panel — horizontal landscape layout with two columns
  @Builder pcDetailPanelContent() {
    Scroll() {
    Column() {
        if (this.selectedPcRelay !== null) {
          // ===== Header bar: name + status + actions =====
          Row() {
            Column() {
              Text(t('rustdesk.rustdeskdiagnosticshud.fa5cd5', undefined, 'RustDesk 中继', this.i18nRevision)).fontSize(AppType.caption.size)
                .fontColor(appUiAccentInk(this.accentColor, this.pal().text)).fontFamily(this.font())
              Text((this.selectedPcRelay as RustDeskRelayConfig).displayName())
                .fontSize(AppType.title1.size).lineHeight(AppType.title1.lineHeight).fontWeight(AppWeight.bold)
                .fontColor(this.pal().text).fontFamily(this.font())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: AppSpace.xs })
              Row() {
                Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppRadius.full)
                  .backgroundColor(this.relayStatusColor(this.selectedPcRelay as RustDeskRelayConfig))
                Text(this.relayStatusLabel(this.selectedPcRelay as RustDeskRelayConfig))
                  .fontSize(AppType.body.size).fontColor(this.relayStatusColor(this.selectedPcRelay as RustDeskRelayConfig))
                  .fontFamily(this.font()).margin({ left: AppSpace.sm })
                if ((this.selectedPcRelay as RustDeskRelayConfig).healthCheckedAt > 0) {
                  Text(' · ' + this.relayCheckedAtLabel(this.selectedPcRelay as RustDeskRelayConfig))
                    .fontSize(AppType.footnote.size).fontColor(this.pal().text3).fontFamily(this.font())
                }
              }.margin({ top: AppSpace.xs })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            Row({ space: AppSpace.md }) {
              AppButton({ label: this.isRelayTesting((this.selectedPcRelay as RustDeskRelayConfig).id) ? t('rustdesk.rustdeskrelaypage.f2f55d', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision),
                kind: AppButtonKind.PRIMARY,
                loading: this.isRelayTesting((this.selectedPcRelay as RustDeskRelayConfig).id),
                onTap: (): void => { void this.doTestRelay(this.selectedPcRelay as RustDeskRelayConfig); } })
              AppButton({ label: t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision), kind: AppButtonKind.SECONDARY,
                onTap: (): void => { this.openEditRelaySheet(this.selectedPcRelay as RustDeskRelayConfig); } })
            }
          }.width('100%').padding({ bottom: AppSpace.xl })
          .border({ width: { bottom: AppStroke.hairline }, color: this.pal().divider }).margin({ bottom: AppSpace.xl })

          // ===== Two-column body =====
          Row() {
            // Left column: 服务器 + 健康诊断
            Column() {
              // 服务器信息
              this._pcSectionTitle(t('rustdesk.rustdeskrelaypage.30d94c', undefined, '服务器', this.i18nRevision))
              Column() {
                this._pcEndpointRow('ID', (this.selectedPcRelay as RustDeskRelayConfig).idServer,
                  (this.selectedPcRelay as RustDeskRelayConfig).idServerPort)
                this._pcDivider()
                this._pcEndpointRow('Relay', (this.selectedPcRelay as RustDeskRelayConfig).relayServer,
                  (this.selectedPcRelay as RustDeskRelayConfig).relayPort)
                if ((this.selectedPcRelay as RustDeskRelayConfig).apiServer !== '') {
                  this._pcDivider()
                  this._pcEndpointRow('API', (this.selectedPcRelay as RustDeskRelayConfig).apiServer, 0)
                }
                this._pcDivider()
                Row() {
                  Text(t('rustdesk.rustdeskrelaypage.b53b0d', undefined, '地址簿', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text3).fontFamily(this.font()).constraintSize({ minWidth: 48 }).margin({ right: AppSpace.md })
                  Text(rustDeskControlPlaneProfileLabel(
                    (this.selectedPcRelay as RustDeskRelayConfig).controlPlaneProfile))
                    .fontSize(AppType.body.size).fontColor(this.pal().text2).fontFamily(this.font())
                  Blank()
                }.width('100%').padding({ top: AppSpace.xs, bottom: AppSpace.xxs })
                Text(rustDeskControlPlaneProfileDescription(
                  (this.selectedPcRelay as RustDeskRelayConfig).controlPlaneProfile))
                  .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
                  .fontColor(this.pal().text3).fontFamily(this.font())
                  .width('100%').margin({ bottom: AppSpace.xs })
                this._pcDivider()
                Row() {
                  Text(t('rustdesk.rustdeskrelaypage.0d1965', undefined, '密钥', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text3).fontFamily(this.font()).constraintSize({ minWidth: 48 }).margin({ right: AppSpace.md })
                  Text(this.relayKeySummary(this.selectedPcRelay as RustDeskRelayConfig, this.relayProbeRevision))
                    .fontSize(AppType.body.size).fontColor(this.relayKeyNeedsAttention(this.selectedPcRelay as RustDeskRelayConfig,
                      this.relayProbeRevision) ? this.pal().warning : this.pal().text2)
                    .fontFamily(this.font()).layoutWeight(1)
                  Blank()
                }.width('100%').padding({ top: AppSpace.xs, bottom: AppSpace.xs })
              }
              .width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface).padding(AppSpace.lg)
              .margin({ bottom: AppSpace.lg })

              // 健康诊断
              this._pcSectionTitle(t('rustdesk.rustdeskrelaypage.5d74a0', undefined, '健康诊断', this.i18nRevision))
              this._pcHealthCard(t('rustdesk.rustdeskrelaypage.f27c88', undefined, 'ID 服务器', this.i18nRevision),
                rustDeskTransportLabel((this.selectedPcRelay as RustDeskRelayConfig).idServer, (this.selectedPcRelay as RustDeskRelayConfig).idServerPort),
                this.endpointHealth(this.selectedPcRelay as RustDeskRelayConfig, true))
              Blank().height(AppSpace.md)
              this._pcHealthCard(t('rustdesk.rustdeskrelaypage.3ce790', undefined, '中继服务器', this.i18nRevision),
                (this.selectedPcRelay as RustDeskRelayConfig).relayServer.trim() === '' ? t('rustdesk.rustdeskrelaypage.b1eba4', undefined, '由 ID 服务器自动分配', this.i18nRevision) :
                  rustDeskTransportLabel((this.selectedPcRelay as RustDeskRelayConfig).relayServer, (this.selectedPcRelay as RustDeskRelayConfig).relayPort),
                this.endpointHealth(this.selectedPcRelay as RustDeskRelayConfig, false))
              if ((this.selectedPcRelay as RustDeskRelayConfig).apiServer !== '') {
                Blank().height(AppSpace.md)
                this._pcHealthCard(t('rustdesk.rustdeskrelaypage.31e901', undefined, '地址簿 API', this.i18nRevision), (this.selectedPcRelay as RustDeskRelayConfig).apiServer,
                  this.apiHealth(this.selectedPcRelay as RustDeskRelayConfig))
              }
            }.width('50%').padding({ right: AppSpace.md }).alignItems(HorizontalAlign.Start)

            // Right column: 账户 + 绑定主机 — top-aligned
            Column() {
              this.proAccountSection(this.selectedPcRelay as RustDeskRelayConfig)

              // 绑定主机
              this._pcSectionTitle(t('rustdesk.rustdeskrelaypage.29a07e', undefined, '绑定主机', this.i18nRevision))
              Column() {
                Row() {
                  SymbolGlyph($r('sys.symbol.desktop_fill')).fontSize(AppSize.iconMd).fontColor([this.pal().text3])
                  Text(tp('rustdesk.relay_bound_host_count', this.hostCountForRelay((this.selectedPcRelay as RustDeskRelayConfig).id), undefined, '{count} 台主机已绑定', this.i18nRevision))
                    .fontSize(AppType.body.size).fontColor(this.pal().text).fontFamily(this.font())
                    .margin({ left: AppSpace.md })
                  Blank()
                  if (this.hostCountForRelay((this.selectedPcRelay as RustDeskRelayConfig).id) > 0) {
                    AppButton({ label: t('rustdesk.rustdeskrelaypage.eab977', undefined, '查看主机', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM,
                      onTap: (): void => { this.onShowRelayHosts((this.selectedPcRelay as RustDeskRelayConfig).id); } })
                  }
                }.width('100%').padding({ left: AppSpace.md, right: AppSpace.xs, top: AppSpace.xs, bottom: AppSpace.xs })
              }
              .width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface).padding(AppSpace.md)
            }.width('50%').padding({ left: AppSpace.md })
          }.width('100%').alignItems(VerticalAlign.Top)

          Blank().height(AppSpace.huge)
        }
      }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.xxl, bottom: AppSpace.xxl })
    }.width('100%').height('100%').scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
  }

  /** Card subtitle: how the relay is used, plus a Key warning when one is known. */
  private relayCardSubtitle(relay: RustDeskRelayConfig, revision: number): string {
    const mode: RustDeskAddressBookMode = rustDeskAddressBookModeFor(relay.controlPlaneProfile, relay.apiServer);
    const usage: string = mode === 'server_pro' ? 'Server Pro' : (mode === 'sync' ? t('rustdesk.rustdeskrelaypage.f9126f', undefined, '地址簿同步', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.278582', undefined, '仅中继', this.i18nRevision));
    const verdict: RustDeskRelayKeyVerdict | undefined = this.relayKeyCheckFor(relay, revision);
    if (verdict === 'rejected') { return usage + t('rustdesk.rustdeskrelaypage.7f23df', undefined, ' · Key 被服务器拒绝', this.i18nRevision); }
    if (verdict === 'license_overuse') { return usage + t('rustdesk.rustdeskrelaypage.4aa264', undefined, ' · 授权设备数已满', this.i18nRevision); }
    if (verdict === 'login_required') {
      return usage + (mode === 'server_pro' ? t('rustdesk.rustdeskrelaypage.ead202', undefined, ' · 连接需要登录', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.91c563', undefined, ' · 服务器要求登录，请改选 Server Pro', this.i18nRevision));
    }
    if (rustDeskRelayKeyForConnection(relay.key, relay.keyMode).empty) { return usage + t('rustdesk.rustdeskrelaypage.c4274f', undefined, ' · 未填写 Key', this.i18nRevision); }
    if (verdict === 'accepted') { return usage + t('rustdesk.rustdeskrelaypage.9f766d', undefined, ' · Key 已验证', this.i18nRevision); }
    return usage;
  }

  private relayKeyNeedsAttention(relay: RustDeskRelayConfig, revision: number): boolean {
    const verdict: RustDeskRelayKeyVerdict | undefined = this.relayKeyCheckFor(relay, revision);
    if (verdict === 'accepted') { return false; }
    if (verdict === 'login_required') { return relay.controlPlaneProfile !== 'official_server_pro_token'; }
    return verdict === 'rejected' || verdict === 'license_overuse' ||
      rustDeskRelayKeyForConnection(relay.key, relay.keyMode).empty;
  }

  private relayKeySummary(relay: RustDeskRelayConfig, revision: number): string {
    const key: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection(relay.key, relay.keyMode);
    const kind: string = key.empty ? t('rustdesk.rustdeskrelaypage.287a1d', undefined, '未填写', this.i18nRevision) : (key.ffiMode === 2 ? t('rustdesk.rustdeskrelaypage.cb4b89', undefined, '共享密钥', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.ce3490', undefined, '服务器公钥', this.i18nRevision));
    const verdict: RustDeskRelayKeyVerdict | undefined = this.relayKeyCheckFor(relay, revision);
    if (verdict === undefined) { return kind + t('rustdesk.rustdeskrelaypage.0c2c9e', undefined, ' · 点「测试连接」验证', this.i18nRevision); }
    if (verdict === 'accepted') { return kind + t('rustdesk.rustdeskrelaypage.3ac399', undefined, ' · 已通过验证', this.i18nRevision); }
    if (verdict === 'rejected') { return kind + t('rustdesk.rustdeskrelaypage.2ca81a', undefined, ' · 被服务器拒绝', this.i18nRevision); }
    if (verdict === 'license_overuse') { return kind + t('rustdesk.rustdeskrelaypage.4aa264', undefined, ' · 授权设备数已满', this.i18nRevision); }
    if (verdict === 'login_required') { return kind + t('rustdesk.rustdeskrelaypage.800755', undefined, ' · 服务器要求登录后才能连接', this.i18nRevision); }
    return kind + t('rustdesk.rustdeskrelaypage.dc38f0', undefined, ' · 暂未验证', this.i18nRevision);
  }

  /** ID or relay endpoint: this session's own result when tested here, else what the overall status implies. */
  private endpointHealth(relay: RustDeskRelayConfig, idEndpoint: boolean): string {
    // Nothing to probe: hbbs assigns the relay per connection.
    if (!idEndpoint && relay.relayServer.trim() === '') { return 'advertised'; }
    if (this.isRelayTesting(relay.id)) { return 'testing'; }
    const detail: RelayProbeDetail | undefined = this.relayProbeDetail(relay, this.relayProbeRevision);
    if (detail !== undefined) {
      return (idEndpoint ? detail.idReachable : detail.relayReachable) ? 'online' : 'offline';
    }
    if (relay.healthStatus === 'online') { return 'online'; }
    if (relay.healthStatus === 'offline') { return 'offline'; }
    if (relay.healthStatus === 'error') { return 'partial'; }
    return 'unknown';
  }

  /** The address book API is not probed: its state is whether a Pro account of this relay is signed in. */
  private apiHealth(relay: RustDeskRelayConfig): string {
    const accounts: RustDeskProAccountState[] = this.proAccountsForRelay(relay.id);
    if (accounts.length === 0) { return 'api_none'; }
    return accounts.some((account: RustDeskProAccountState): boolean => account.loginStatus === 'logged_in') ?
      'api_ok' : 'api_signed_out';
  }

  @Builder _pcEndpointRow(label: string, host: string, port: number) {
    Row() {
      Text(label).fontSize(AppType.body.size).fontColor(this.pal().text3).fontFamily(this.font()).width(48)
      Text(host).fontSize(AppType.body.size).fontColor(this.pal().text).fontFamily(this.font())
        .textOverflow({ overflow: TextOverflow.Ellipsis }).maxLines(1).layoutWeight(1)
      if (port > 0) {
        Text(':' + port.toString()).fontSize(AppType.footnote.size).fontColor(this.pal().text3).fontFamily(this.font())
          .margin({ left: AppSpace.xs })
      }
    }.width('100%').padding({ top: AppSpace.xxs, bottom: AppSpace.xxs })
  }

  @Builder _pcHealthCard(label: string, endpoint: string, status: string) {
    Column() {
      Row() {
        Text(label).fontSize(AppType.footnote.size).fontColor(this.pal().text3).fontFamily(this.font())
        Blank()
        if (status === 'online' || status === 'api_ok') {
          Row({ space: AppSpace.xs }) {
            SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconSm).fontColor([this.pal().success])
            Text(status === 'api_ok' ? t('rustdesk.rustdeskrelaypage.00e69b', undefined, '已登录', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.3705c6', undefined, '可达', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().success)
          }
        } else if (status === 'offline' || status === 'error') {
          Row({ space: AppSpace.xs }) {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconSm).fontColor([this.pal().danger])
            Text(t('rustdesk.rustdeskrelaypage.358801', undefined, '不可达', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().danger)
          }
        } else {
          Text(status === 'advertised' ? t('rustdesk.rustdeskrelaypage.b5828a', undefined, '连接时确定', this.i18nRevision) : status === 'testing' ? t('rustdesk.rustdeskrelaypage.f2f55d', undefined, '正在检测…', this.i18nRevision) : status === 'partial' ? t('rustdesk.rustdeskrelaypage.c6836f', undefined, '部分不可达，请重新测试', this.i18nRevision) :
            status === 'api_none' ? t('rustdesk.rustdeskrelaypage.7841b1', undefined, '未登录地址簿', this.i18nRevision) : status === 'api_signed_out' ? t('rustdesk.rustdeskrelaypage.3ca253', undefined, '登录已失效', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.90b749', undefined, '未检测', this.i18nRevision))
            .fontSize(AppType.caption.size)
            .fontColor(status === 'partial' || status === 'api_signed_out' ? this.pal().danger : this.pal().text3)
            .fontFamily(this.font())
        }
      }.width('100%')
      Text(endpoint).fontSize(AppType.footnote.size).fontColor(this.pal().text2).fontFamily(this.font())
        .textOverflow({ overflow: TextOverflow.Ellipsis }).maxLines(1).margin({ top: AppSpace.xs })
    }
    .width('100%').padding(AppSpace.lg).borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
  }

  @Builder vncGatewayCardContent(gateway: VncGatewayView) {
    Column() {
      Row() {
        this.relayIconTile({ icon: protocolIcon('vnc_gateway'), color: this.vncGatewayStatusColor(gateway),
          size: this.iconTileSize() })
        Column({ space: AppSpace.xxs }) {
          Row() {
            if (this.showTypeBadges()) { this.relayTypeBadge('VNC Gateway') }
            Text(gateway.label)
              .fontSize(this.breakpoint === 'sm' ? AppType.callout.size : AppType.headline.size)
              .lineHeight(this.breakpoint === 'sm' ? AppType.callout.lineHeight : AppType.headline.lineHeight)
              .maxFontScale(AppType.denseMaxFontScale)
              .fontWeight(AppWeight.semibold).fontColor(this.pal().text).fontFamily(this.font())
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          }.width('100%')
          Text(this.vncGatewayStatusLabel(gateway)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).maxFontScale(AppType.denseMaxFontScale)
            .fontColor(this.vncGatewayStatusColor(gateway)).fontFamily(this.font())
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        .margin({ left: this.breakpoint === 'sm' ? AppSpace.md : AppSpace.lg })
        AppIconButton({ symbol: $r('sys.symbol.square_and_pencil'), label: t('rustdesk.rustdeskrelaypage.a7f814', undefined, '编辑', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
          onTap: (): void => { this.openEditVncGatewaySheet(gateway); } })
      }.width('100%')
      Column() {
        this._cardInfoRow(t('rustdesk.rustdeskrelaypage.2a1cad', undefined, '地址', this.i18nRevision), gateway.host + ':' + gateway.port.toString())
        if (gateway.path !== '') { this._cardInfoRow(t('rustdesk.rustdeskdiagnosticshud.9132e0', undefined, '路径', this.i18nRevision), gateway.path) }
        if (gateway.targetId !== '') {
          this._cardInfoRow(t('rustdesk.rustdeskrelaypage.941f08', undefined, '目标', this.i18nRevision), this.redactedVncTarget(gateway.targetId) + ' · ' + gateway.repeaterMode)
        }
        this._cardInfoRow(t('rustdesk.rustdeskrelaypage.8e662a', undefined, '安全', this.i18nRevision), (gateway.tls ? 'TLS' : t('rustdesk.rustdeskrelaypage.f69a12', undefined, '明文', this.i18nRevision)) +
          (gateway.tokenConfigured ? t('rustdesk.rustdeskrelaypage.bdb65d', undefined, ' · 令牌已配置', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.673f78', undefined, ' · 无令牌', this.i18nRevision)))
        if (!this.gatewayAvailability(gateway).enabled) {
          Text(this.gatewayAvailability(gateway).message).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().danger)
            .width('100%').margin({ top: AppSpace.xs })
        }
        if (this.vncTestResultId === gateway.id && this.vncTestResult !== '') {
          Column() { this.vncCheckResultView(gateway, 10) }.width('100%').margin({ top: AppSpace.xs })
        }
      }.width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
        .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.sm, bottom: AppSpace.sm })
        .margin({ top: AppSpace.md })
      Row({ space: AppSpace.sm }) {
        AppButton({ label: this.testingVncGatewayId === gateway.id ? t('rustdesk.rustdeskrelaypage.f2f55d', undefined, '正在检测…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.ee7037', undefined, '测试 TCP', this.i18nRevision),
          kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, stretch: true,
          isEnabled: this.testingVncGatewayId === '',
          onTap: (): void => { void this.doTestVncGateway(gateway); } })
          .layoutWeight(1)
        AppButton({ label: this.testingVncGatewayId === gateway.id && this.testingVncGatewayRequestId > 0
          ? t('rustdesk.rustdeskrelaypage.b83947', undefined, '取消检查', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.8be526', undefined, '深度检查', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, stretch: true,
          isEnabled: this.testingVncGatewayId === '' ||
            (this.testingVncGatewayId === gateway.id && this.testingVncGatewayRequestId > 0),
          onTap: (): void => {
            if (this.testingVncGatewayRequestId > 0 && this.testingVncGatewayId === gateway.id) {
              this.cancelDeepTestVncGateway(gateway.id);
            } else {
              void this.doDeepTestVncGateway(gateway);
            }
          } })
          .layoutWeight(1)
        AppButton({ label: t('rustdesk.shared.3755f5', undefined, '删除', this.i18nRevision), kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM, stretch: true,
          onTap: (): void => { this.doDeleteVncGateway(gateway); } })
          .layoutWeight(1)
      }.width('100%').margin({ top: AppSpace.md })
    }
    .width('100%')
    .padding(AppSpace.lg).borderRadius(AppRadius.xl)
    .backgroundColor(this.cardFill('gateway:' + gateway.id, this.pal().card)).backgroundBlurStyle(BlurStyle.Regular)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
    .shadow(this.cardShadow('gateway:' + gateway.id))
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .onHover((hovering: boolean): void => { this.onCardHover('gateway:' + gateway.id, hovering); })
  }

  // ==================== Relay Card Content (shared by mobile & tablet) ====================

  @Builder relayTypeBadge(label: string) {
    Text(label).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
      .maxFontScale(AppType.denseMaxFontScale)
      .fontColor(appUiAccentInk(this.accentColor, this.pal().text)).fontFamily(this.font())
      .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
      .borderRadius(AppRadius.sm).backgroundColor(this.pal().surface).margin({ right: AppSpace.sm })
  }

  @Builder relayProtocolChoiceSheet() {
    ResourceFabPicker({
      kind: 'gateway',
      onSelect: (option: string): void => {
        if (option === 'rustdesk') {
          this.relayKind = 'oss';
          this.formControlPlaneProfile = RUSTDESK_CONTROL_PLANE_DEFAULT;
          this.relayFormFromPicker = true;
          this.sheetContent = 1;
        }
        if (option === 'vnc') { this.openVncGatewaySheet(true); }
      },
      onClose: (): void => { this.closeSheet(); }
    })
  }

  /** The card's test action: a spinner in its place while the relay is being tested. */
  @Builder relayTestButton(relay: RustDeskRelayConfig) {
    if (this.isRelayTesting(relay.id)) {
      Column() {
        LoadingProgress().width(AppSize.spinnerSm).height(AppSize.spinnerSm)
          .color(appUiAccentInk(this.accentColor, this.pal().text))
      }
      .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).justifyContent(FlexAlign.Center)
      .accessibilityText(t('rustdesk.rustdeskrelaypage.769ff6', undefined, '正在检测…', this.i18nRevision))
    } else {
      AppIconButton({ symbol: $r('sys.symbol.bolt_fill'), label: t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
        onTap: (): void => { void this.doTestRelay(relay); } })
    }
  }

  @Builder relayCardContent(relay: RustDeskRelayConfig, enableTap: boolean) {
    Column() {
      // Card header.  Keep the health action and overflow menu outside the
      // expand hit target so a tap expands while a horizontal swipe can still
      // be handled continuously by ListItem.swipeAction.
      Row() {
        this.relayIconTile({ icon: protocolIcon('rustdesk_relay'),
          color: appUiAccentInk(this.accentColor, this.pal().text), size: this.iconTileSize() })
        // The title/status/chevron region is the expand hit target.  A click
        // is delivered only after a tap; ListItem.swipeAction keeps ownership
        // of horizontal drags, so swipe-to-reveal remains continuous.
        Row() {
          Column({ space: AppSpace.xxs }) {
            Row() {
              if (this.showTypeBadges()) { this.relayTypeBadge(t('rustdesk.rustdeskdiagnosticshud.fa5cd5', undefined, 'RustDesk 中继', this.i18nRevision)) }
              Text(relay.displayName())
                .fontSize(this.breakpoint === 'sm' ? AppType.callout.size : AppType.headline.size)
                .lineHeight(this.breakpoint === 'sm' ? AppType.callout.lineHeight : AppType.headline.lineHeight)
                .maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.semibold)
                .fontColor(this.pal().text).fontFamily(this.font())
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
            }.width('100%')
            Row() {
              Column().width(AppSpace.sm).height(AppSpace.sm).borderRadius(AppRadius.full)
                .backgroundColor(this.relayStatusColor(relay)).flexShrink(0)
              Text() {
                Span(this.relayStatusLabel(relay))
                  .fontColor(this.relayStatusColor(relay))
                Span(' · ' + tp('rustdesk.relay.card_hosts', this.hostCountForRelay(relay.id), undefined, '{count} 台', this.i18nRevision) +
                  ' · ' + tp('rustdesk.relay.card_accounts', this.accountCountForRelay(relay.id), undefined, '{count} 个账号', this.i18nRevision))
                  .fontColor(this.pal().text3)
              }
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .maxFontScale(AppType.denseMaxFontScale).fontFamily(this.font())
              .margin({ left: AppSpace.xs }).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').alignItems(VerticalAlign.Center)
            Text(this.relayCardSubtitle(relay, this.relayProbeRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .maxFontScale(AppType.denseMaxFontScale)
              .fontColor(this.relayKeyNeedsAttention(relay, this.relayProbeRevision) ? this.pal().warning : this.pal().text3)
              .fontFamily(this.font()).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)

          if (!this.isPC()) {
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(this.breakpoint === 'sm' ? AppSize.iconSm : AppSize.iconMd).fontColor([this.pal().text3])
              .rotate({ angle: this.isRelayExpanded(relay.id) ? 90 : 0 })
              .animation(AppMotion.spring(AppMotion.springSnappy()))
              .margin({ left: AppSpace.md, right: AppSpace.xs })
          }
        }
        .layoutWeight(1)
        .margin({ left: this.breakpoint === 'sm' ? AppSpace.md : AppSpace.lg })
        .focusable(true).focusBox(this.focusRing())
        .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityText(relay.displayName() + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.relayStatusLabel(relay) +
          (this.isRelayExpanded(relay.id) ? t('rustdesk.shared.6d1b7f', undefined, '，已展开', this.i18nRevision) : t('rustdesk.shared.f62b97', undefined, '，已收起', this.i18nRevision)))
        .onTouch((event: TouchEvent): void => { this.onCardTouch('relay:' + relay.id, event); })
        .onClick(() => {
          if (enableTap || !this.isPC()) { this.toggleRelayExpanded(relay.id); }
        })

        // Controls outside the expand hit target.
        if (!this.isPC() && this.breakpoint === 'sm') {
          this.relayTestButton(relay)
        }
        Column() {
          AppIconButton({ symbol: $r('sys.symbol.dot_grid_2x2'), label: t('rustdesk.rustdeskrelaypage.77836d', undefined, '更多操作', this.i18nRevision), tone: AppIconTone.SURFACE,
            diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
            onTap: (): void => { this.toggleRelayMenu(relay.id); } })
        }
        .bindPopup(this.menuVisibleRelayId === relay.id, {
          builder: this.pcMenuBuilder(relay),
          placement: Placement.BottomRight,
          enableArrow: true,
          popupColor: this.pal().card,
          width: this.pcMenuWidth(),
          onStateChange: (e: Object) => {
            const ev: Record<string, boolean> = e as Record<string, boolean>;
            if (!ev['isVisible']) { this.menuVisibleRelayId = ''; }
          }
        })
        .margin({ left: AppSpace.xs })
      }
      .width('100%')

      // Expanded: server info
      if (this.isRelayExpanded(relay.id)) {
        Column() {
          // Server endpoints
          Column() {
            this._cardInfoRow('ID', rustDeskTransportLabel(relay.idServer, relay.idServerPort))
            // Read directly: a @Builder given a plain value does not refresh when a key check lands.
            Row() {
              Text('Key').fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font()).width(40)
              Text(this.relayKeySummary(relay, this.relayProbeRevision)).fontSize(AppType.caption.size)
                .fontColor(this.relayKeyNeedsAttention(relay, this.relayProbeRevision) ? this.pal().warning : this.pal().text2)
                .fontFamily(this.font())
                .textOverflow({ overflow: TextOverflow.Ellipsis }).maxLines(1).layoutWeight(1)
            }.width('100%').padding({ top: AppSpace.xxs, bottom: AppSpace.xxs })
            this._cardInfoRow('Relay', relay.relayServer.trim() === '' ? t('rustdesk.rustdeskrelaypage.a2b8ef', undefined, '由 ID 服务器自动分配', this.i18nRevision) :
              rustDeskTransportLabel(relay.relayServer, relay.relayPort))
            if (relay.apiServer !== '') {
              this._cardInfoRow('API', relay.apiServer)
            }
          }
          .width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
          .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.sm, bottom: AppSpace.sm })
          .margin({ top: AppSpace.md })

          // Account directory: keep manual credentials and Server Pro in one
          // clearly grouped surface so they read as different sources, not
          // two competing login cards.
          this.compactAccountDirectory(relay)
        }
        .transition(this.expandTransition())
      }
    }
    .width('100%')
    .padding(AppSpace.lg)
    .borderRadius(AppRadius.xl)
    .backgroundColor(this.cardFill('relay:' + relay.id, this.pal().card))
    .backgroundBlurStyle(BlurStyle.Regular)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
    .shadow(this.cardShadow('relay:' + relay.id))
    .scale({ x: this.cardScale('relay:' + relay.id), y: this.cardScale('relay:' + relay.id) })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .onHover((hovering: boolean): void => { this.onCardHover('relay:' + relay.id, hovering); })
  }

  @Builder _cardInfoRow(label: string, value: string) {
    Row() {
      Text(label).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font()).width(40)
      Text(value).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
        .textOverflow({ overflow: TextOverflow.Ellipsis }).maxLines(1).layoutWeight(1)
    }.width('100%').padding({ top: AppSpace.xxs, bottom: AppSpace.xxs })
  }

  /** One signed-in (or signed-out) account of a relay: who, its state, 同步 and 管理. */
  @Builder proAccountRow(relay: RustDeskRelayConfig, account: RustDeskProAccountState, fill: string) {
    Row() {
      SymbolGlyph($r('sys.symbol.person_crop_circle_fill')).fontSize(AppSize.iconSm)
        .fontColor([this.proStatusColor(account)]).accessibilityLevel('no')
      Column({ space: AppSpace.xxs }) {
        Text(account.displayName.length > 0 ? account.displayName : account.username)
          .fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(this.font())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.proStatusLabel(account) + ' · ' + account.serverUrl)
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
      if (account.loginStatus === 'logged_in') {
        AppButton({ label: this.proSyncingIds.indexOf(account.id) >= 0 ? t('rustdesk.rustdeskrelaypage.915d37', undefined, '正在同步…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.e88ab5', undefined, '同步', this.i18nRevision),
          kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
          isEnabled: !(this.proSyncingIds.indexOf(account.id) >= 0),
          onTap: (): void => { void this.doProSync(account.id); } })
      }
      AppButton({ label: t('rustdesk.rustdeskrelaypage.4989b5', undefined, '管理', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
        onTap: (): void => { this.openProAccountSheet(relay, account); } })
    }
    .width('100%').padding({ left: AppSpace.md, right: AppSpace.xxs, top: AppSpace.xxs, bottom: AppSpace.xxs })
    .borderRadius(AppRadius.sm).backgroundColor(fill)
  }

  @Builder compactAccountDirectory(relay: RustDeskRelayConfig) {
    Column({ space: AppSpace.xs }) {
      Row() {
        Text(t('rustdesk.rustdeskrelaypage.a4cc49', undefined, '账号与地址簿', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text3).fontFamily(this.font())
          .fontWeight(AppWeight.medium)
        Blank()
        Text(tp('rustdesk.relay_account_count', this.proAccountsForRelay(relay.id).length, undefined, '{count} 个账号', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
        AppButton({ label: t('rustdesk.rustdeskrelaypage.91365d', undefined, '新增账号', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
          onTap: (): void => { this.openNewProAccountSheet(relay); } })
      }.width('100%')

      Row() {
        SymbolGlyph($r('sys.symbol.person_crop_circle_fill')).fontSize(AppSize.iconSm)
          .fontColor([appUiAccentInk(this.accentColor, this.pal().text)]).accessibilityLevel('no')
        Column({ space: AppSpace.xxs }) {
          Text(this.addressBookHeading(relay)).fontSize(AppType.footnote.size).fontColor(this.pal().text)
            .fontFamily(this.font())
          Text(this.proAccountsForRelay(relay.id).length > 0 ? t('rustdesk.rustdeskrelaypage.6be93b', undefined, '同步设备列表并显示设备平台', this.i18nRevision) :
            t('rustdesk.rustdeskrelaypage.f2d718', undefined, '支持 Server Pro 和 rustdesk-api 等兼容服务', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
        AppButton({ label: this.proAccountsForRelay(relay.id).length > 0 ? t('rustdesk.rustdeskrelaypage.4989b5', undefined, '管理', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.21f1e8', undefined, '登录', this.i18nRevision),
          kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
          onTap: (): void => { this.openProAccountSheet(relay); } })
      }.width('100%').padding({ left: AppSpace.md, right: AppSpace.xxs, top: AppSpace.xxs, bottom: AppSpace.xxs })
        .borderRadius(AppRadius.sm).backgroundColor(this.pal().card)

      if (this.proAccountsForRelay(relay.id).length === 0) {
        Text(t('rustdesk.rustdeskrelaypage.5b0f24', undefined, '尚未登录地址簿', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
          .width('100%').textAlign(TextAlign.Center).padding({ top: AppSpace.md, bottom: AppSpace.xxs })
      }
      ForEach(this.proAccountsForRelay(relay.id), (account: RustDeskProAccountState) => {
        this.proAccountRow(relay, account, this.pal().surface)
      }, (account: RustDeskProAccountState): string =>
        account.id + ':' + this.proViewRevision.toString())
    }
    .width('100%').borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
    .padding(AppSpace.md).margin({ top: AppSpace.lg, bottom: AppSpace.xs })
  }

  @Builder proAccountSection(relay: RustDeskRelayConfig) {
    Column({ space: AppSpace.xs }) {
      Row() {
        Row({ space: AppSpace.sm }) {
          SymbolGlyph($r('sys.symbol.person_crop_circle_fill')).fontSize(AppSize.iconSm)
            .fontColor([appUiAccentInk(this.accentColor, this.pal().text)]).accessibilityLevel('no')
          Text(this.addressBookHeading(relay)).fontSize(AppType.footnote.size).fontColor(this.pal().text3)
            .fontFamily(this.font())
        }
        Blank()
        AppButton({ label: t('rustdesk.rustdeskrelaypage.91365d', undefined, '新增账号', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
          onTap: (): void => { this.openNewProAccountSheet(relay); } })
      }.width('100%')
      if (this.proAccountsForRelay(relay.id).length === 0) {
        Text(t('rustdesk.rustdeskrelaypage.5b0f24', undefined, '尚未登录地址簿', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
          .width('100%').textAlign(TextAlign.Center).padding({ top: AppSpace.md, bottom: AppSpace.md })
      }
      ForEach(this.proAccountsForRelay(relay.id), (account: RustDeskProAccountState) => {
        this.proAccountRow(relay, account, this.pal().card)
      }, (account: RustDeskProAccountState): string =>
        account.id + ':' + this.proViewRevision.toString())
    }
    .width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface).padding(AppSpace.md)
    .margin({ bottom: AppSpace.lg })
  }

  // ==================== Title Bar ====================

  @Builder TitleBarOverlay() {
    Stack() {
      if (this.embeddedHeaderBody <= 0) {
      Column() {
        Row().width('100%').height(this.topSafeH() + this.titleOffsetY())
        Row() {
          Text(t('rustdesk.rustdeskrelaypage.3ce790', undefined, '中继服务器', this.i18nRevision)).fontSize(AppType.title1.size).lineHeight(AppType.title1.lineHeight)
            .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(this.font())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Blank()
        }.width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, bottom: AppSpace.md })
      }.width('100%').backgroundColor(Color.Transparent)
      }
    }.width('100%').height(this.titleBarH()).hitTestBehavior(HitTestMode.Transparent)
  }

  // ==================== Sheets ====================

  @Builder relayEditSheet() {
    Column() {
      Row({ space: AppSpace.sm }) {
        // Reached through 添加中继服务器's picker: back returns there, as the host-add flows do.
        if (this.relayFormFromPicker && this.editingRelayId === '') {
          AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: t('rustdesk.rustdeskrelaypage.1dc375', undefined, '返回协议', this.i18nRevision), tone: AppIconTone.SURFACE,
            isEnabled: !this.relaySaving,
            onTap: (): void => { this.relayFormFromPicker = false; this.sheetContent = 5; } })
        }
        AppSheetHeader({ title: this.editingRelayId !== '' ? t('rustdesk.rustdeskrelaypage.e6cc93', undefined, '编辑 RustDesk 中继', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.79e807', undefined, '添加 RustDesk 中继', this.i18nRevision),
          subtitle: t('rustdesk.rustdeskrelaypage.3a59ab', undefined, '填写服务器地址和 Key 即可连接；地址簿同步是可选项。', this.i18nRevision), horizontalPadding: 0,
          // 取消 is off while saving; so is ✕.
          closeEnabled: !this.relaySaving,
          onClose: (): void => { if (!this.relaySaving) { this.closeSheetByUser(); } } })
          .layoutWeight(1)
      }.width('100%').margin({ bottom: AppSpace.md })
      Scroll() {
        Column() {
          Row({ space: AppSpace.md }) {
            AppButton({ label: t('rustdesk.rustdeskrelaypage.8c5377', undefined, '粘贴配置', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, stretch: true,
              isEnabled: !this.importingRelayConfig && !this.relayKeyChecking,
              onTap: (): void => { this.pasteConfigDirty = false; this.sheetContent = 9; } })
              .layoutWeight(1)
            AppButton({ label: t('rustdesk.rustdeskrelaypage.58333d', undefined, '从文件导入', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, stretch: true,
              isEnabled: !this.importingRelayConfig && !this.relayKeyChecking,
              loading: this.importingRelayConfig,
              onTap: (): void => { void this.importRelayConfig(); } })
              .layoutWeight(1)
          }.width('100%').margin({ bottom: AppSpace.xl })

          this._sectionTitle(t('rustdesk.rustdeskrelaypage.30d94c', undefined, '服务器', this.i18nRevision))
          this._f({ label: t('rustdesk.rustdeskrelaypage.4c1d7d', undefined, 'ID 服务器地址', this.i18nRevision), hint: t('rustdesk.rustdeskrelaypage.76a84a', undefined, 'hbbs.example.com 或 IP', this.i18nRevision), value: this.formIdServer,
            onChange: (v: string): void => { this.formIdServer = v; } })
          this._f({ label: this.formKeyMode === 'shared_access_key' ? t('rustdesk.rustdeskrelaypage.4ecf01', undefined, '共享密钥（-k）', this.i18nRevision) : 'Key',
            hint: this.formKeyMode === 'shared_access_key' ? t('rustdesk.rustdeskrelaypage.33645f', undefined, '与服务器启动参数 -k 的值完全一致', this.i18nRevision) :
              t('rustdesk.rustdeskrelaypage.f03b49', undefined, '粘贴服务器 id_ed25519.pub 中的公钥', this.i18nRevision),
            value: this.formKey, onChange: (v: string) => { this.formKey = v; this.clearRelayKeyVerdict(); },
            password: this.formKeyMode === 'shared_access_key' })
          Text(this.formKeyStatus())
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.toneColor(this.formKeyStatusTone())).fontFamily(this.font())
            .width('100%').margin({ top: -AppSpace.sm, bottom: AppSpace.md })
          if (this.relayKeyChecking || this.relayKeyVerdict !== '') {
            Row({ space: AppSpace.sm }) {
              if (this.relayKeyChecking) {
                LoadingProgress().width(AppSize.iconSm).height(AppSize.iconSm)
                  .color(appUiAccentInk(this.accentColor, this.pal().text))
              } else {
                SymbolGlyph(this.relayKeyVerdict === 'accepted' ? $r('sys.symbol.checkmark_circle_fill') :
                  $r('sys.symbol.exclamationmark_circle_fill'))
                  .fontSize(AppSize.iconSm).fontColor([this.relayKeyVerdictColor(this.relayKeyVerdict)])
              }
              Text(this.relayKeyChecking ? t('rustdesk.rustdeskrelaypage.d6157a', undefined, '已保存，正在向服务器验证 Key…', this.i18nRevision) : this.relayKeyVerdictMessage)
                .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
                .fontColor(this.relayKeyChecking ? this.pal().text2 : this.relayKeyVerdictColor(this.relayKeyVerdict))
                .fontFamily(this.font()).layoutWeight(1)
            }.width('100%').padding(AppSpace.md).borderRadius(AppRadius.sm).alignItems(VerticalAlign.Top)
            .backgroundColor(this.pal().surface)
            .margin({ bottom: AppSpace.md })
            .transition(AppMotion.fadeTransition())
          }

          this._sectionTitle(t('rustdesk.rustdeskrelaypage.fce3e4', undefined, '地址簿（可选）', this.i18nRevision))
          Column() {
            SlidingSegment({ labels: [t('rustdesk.rustdeskrelaypage.c3f69f', undefined, '不使用', this.i18nRevision), t('rustdesk.rustdeskrelaypage.40933f', undefined, '同步地址簿', this.i18nRevision), 'Server Pro'], selected: this.addressBookModeIndex(),
              tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('rustdesk.rustdeskrelaypage.c8cf2a', undefined, '地址簿：', this.i18nRevision),
              onSelect: (index: number): void => { this.selectAddressBookMode(this.addressBookModeAt(index)); } })
          }.width('100%').margin({ bottom: AppSpace.sm })
          Text(this.addressBookModeDescription(this.formAddressBookMode()))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text3).fontFamily(this.font())
            .width('100%').margin({ bottom: AppSpace.md })
          if (this.formAddressBookMode() !== 'none') {
            this._f({ label: t('rustdesk.rustdeskrelaypage.7ea31b', undefined, '地址簿 API 地址', this.i18nRevision), hint: 'http://hbbs.example.com:21114', value: this.formApiServer,
              onChange: (v: string): void => { this.formApiServer = v; } })
            Text(t('rustdesk.rustdeskrelaypage.030d6e', undefined, '保存后点击「登录地址簿」，用账号密码登录并同步设备列表。', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .fontColor(this.pal().text3).fontFamily(this.font())
              .width('100%').margin({ top: -AppSpace.sm, bottom: AppSpace.md })
          }

          Row({ space: AppSpace.xs }) {
            Text(this.showRelayAdvanced ? t('rustdesk.rustdeskrelaypage.3d70d5', undefined, '收起高级设置', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.cbcacd', undefined, '高级设置（端口、中继、Key 类型）', this.i18nRevision))
              .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
              .fontColor(appUiAccentInk(this.accentColor, this.pal().text)).fontFamily(this.font())
            SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconXs)
              .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
              .rotate({ angle: this.showRelayAdvanced ? 180 : 0 })
              .animation(AppMotion.spring(AppMotion.springSnappy()))
          }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
          .focusable(true).focusBox(this.focusRing())
          .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText(this.showRelayAdvanced ? t('rustdesk.rustdeskrelaypage.3d70d5', undefined, '收起高级设置', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.766376', undefined, '高级设置，端口、中继、Key 类型', this.i18nRevision))
          .onClick((): void => {
            this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), (): void => {
              this.showRelayAdvanced = !this.showRelayAdvanced;
            });
          })

          if (this.showRelayAdvanced) {
            Column() {
              this._f({ label: t('rustdesk.rustdeskrelaypage.026224', undefined, 'ID 服务器端口', this.i18nRevision), hint: '21116', value: this.formIdPortText, onChange: (v: string): void => { this.formIdPortText = v; } })
              this._f({ label: t('rustdesk.rustdeskrelaypage.740bc4', undefined, '中继地址（留空由 ID 服务器自动分配）', this.i18nRevision), hint: 'hbbr.example.com', value: this.formRelayServer, onChange: (v: string): void => { this.formRelayServer = v; } })
              this._f({ label: t('rustdesk.rustdeskrelaypage.bf97b1', undefined, '中继端口', this.i18nRevision), hint: '21117', value: this.formRelayPortText, onChange: (v: string): void => { this.formRelayPortText = v; } })
              Text(t('rustdesk.rustdeskrelaypage.016622', undefined, '支持 TCP 和完整 ws://、wss:// 入口（保留路径，URL 端口优先）。WS/WSS 的 ID 与中继入口通常不同，请分别向服务商核对；HTTPS 网页/API 地址不能代替中继入口。WSS 需要有效可信证书。', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
                .fontFamily(this.font()).width('100%').margin({ bottom: AppSpace.lg })

              this._sectionTitle(t('rustdesk.rustdeskrelaypage.0cb003', undefined, 'Key 类型', this.i18nRevision))
              Column() {
                SlidingSegment({ labels: [t('rustdesk.rustdeskrelaypage.34f7dc', undefined, '自动识别', this.i18nRevision), t('rustdesk.rustdeskrelaypage.ce3490', undefined, '服务器公钥', this.i18nRevision), t('rustdesk.rustdeskrelaypage.972b55', undefined, '共享密钥 -k', this.i18nRevision)], selected: this.keyModeIndex(),
                  tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('rustdesk.rustdeskrelaypage.755925', undefined, 'Key 类型：', this.i18nRevision),
                  onSelect: (index: number): void => { this.selectKeyMode(this.keyModeAt(index)); } })
              }.width('100%').margin({ bottom: AppSpace.sm })
              Text(t('rustdesk.rustdeskrelaypage.5c82ad', undefined, '一般保持「自动识别」。只有服务商明确说明 -k 是自定义文本时才选共享密钥。', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
                .fontFamily(this.font()).width('100%').margin({ bottom: AppSpace.lg })

              if (this.formAddressBookMode() === 'sync') {
                Column() {
                  AppSettingsSwitchRow({ title: t('rustdesk.rustdeskrelaypage.d78ee7', undefined, '连接时附带账号令牌', this.i18nRevision),
                    detail: t('rustdesk.rustdeskrelaypage.bc3890', undefined, '仅当第三方服务要求「登录后才能连接」时开启；账号、地址或 Key 与登录时不一致就不会发送。', this.i18nRevision),
                    isOn: this.formControlPlaneProfile === 'third_party_control_plane',
                    onChange: (on: boolean): void => {
                      this.formControlPlaneProfile = on ? 'third_party_control_plane' : 'third_party_api_only';
                      this.relayKind = 'advanced';
                    } })
                }.width('100%').borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
                .margin({ bottom: AppSpace.sm })
              }
            }.width('100%').padding({ top: AppSpace.xs })
            .transition(this.expandTransition())
          }

          if (this.formTestResult !== '') {
            Column() {
              AppBanner({ kind: this.formTestOk ? AppBannerKind.SUCCESS : AppBannerKind.ERROR,
                message: this.formTestResult })
            }.width('100%').margin({ top: AppSpace.md })
          }
          if (this.relaySaveError !== '') {
            Column() {
              AppBanner({ kind: AppBannerKind.ERROR, title: this.relaySaveError,
                message: this.relaySaveRecoveryHint(),
                actionLabel: this.relaySaveDiagnostic !== '' ? t('rustdesk.rustdeskrelaypage.cd93d4', undefined, '复制诊断信息', this.i18nRevision) : '',
                onAction: (): void => { this.copyDiagnostic(this.relaySaveDiagnostic); } })
            }.width('100%').margin({ top: AppSpace.sm })
          }
          if (this.relaySaving) {
            Text(relaySaveStageLabel(this.relaySaveStage))
              .fontSize(AppType.caption.size).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
              .fontFamily(this.font()).width('100%')
              .margin({ top: AppSpace.md })
          }
          Column().height(AppSpace.xl)
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.sheetScrollMaxHeight() })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)

      Row({ space: AppSpace.md }) {
        if (this.relayKeyVerdict === 'rejected' && this.relayFormSnapshot() === this.relayFormBaseline) {
          // Already saved: the user may keep it (e.g. the server Key is about to change).
          AppButton({ label: t('rustdesk.rustdeskrelaypage.dc6d10', undefined, '仍然完成', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
            isEnabled: !this.relaySaving && !this.relayKeyChecking,
            onTap: (): void => { this.finishRelaySaveFlow(); } })
            .layoutWeight(1)
        } else {
          AppButton({ label: t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
            isEnabled: !this.relaySaving,
            onTap: (): void => { this.closeSheetByUser(); } })
            .layoutWeight(1)
        }
        AppButton({ label: this.relaySaving ? t('rustdesk.rustdeskrelaypage.6644f0', undefined, '正在保存…', this.i18nRevision) : (this.relayKeyChecking ? t('rustdesk.rustdeskrelaypage.97c6a5', undefined, '正在验证…', this.i18nRevision) :
          (this.relaySaveError === '' ? (this.relayKeyVerdict === 'rejected' ? t('rustdesk.rustdeskrelaypage.c59574', undefined, '重新保存并验证', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.170704', undefined, '保存并验证', this.i18nRevision)) : t('rustdesk.rustdeskrelaypage.c47e26', undefined, '重试保存', this.i18nRevision))),
          kind: AppButtonKind.PRIMARY, stretch: true,
          loading: this.relaySaving || this.relayKeyChecking,
          onTap: (): void => { this.doSaveRelay(); } })
          .layoutWeight(1)
      }.width('100%').margin({ top: AppSpace.md })
    }.width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md,
      bottom: this.breakpoint === 'sm' ? AppSpace.xxxl : AppSpace.huge })
    .backgroundColor(this.pal().sheetBg)
  }

  @Builder _sectionTitle(title: string) {
    Text(title).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
      .fontWeight(AppWeight.semibold).fontColor(this.pal().text2).fontFamily(this.font())
      .width('100%').margin({ bottom: AppSpace.md })
  }

  private selectKeyMode(mode: RustDeskRelayKeyMode): void {
    this.formKeyMode = mode;
    this.clearRelayKeyVerdict();
    // The open-source profile follows the key type; address-book profiles do not depend on it.
    if (this.formControlPlaneProfile === 'oss_key_only' || this.formControlPlaneProfile === 'oss_shared_access_key') {
      this.formControlPlaneProfile = mode === 'shared_access_key' ? 'oss_shared_access_key' : 'oss_key_only';
    }
  }

  private relayKeyVerdictColor(verdict: string): string {
    if (verdict === 'accepted') { return this.pal().success; }
    if (verdict === 'rejected' || verdict === 'license_overuse') { return this.pal().danger; }
    return this.pal().warning;
  }

  @Builder relaySavedSheet() {
    Column() {
      Scroll() {
      Column() {
      SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(42).fontColor([this.pal().success])
        .accessibilityLevel('no')
        .transition(AppMotion.fadeScaleTransition())
      Text(t('rustdesk.rustdeskrelaypage.dec247', undefined, '中继已保存', this.i18nRevision)).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight)
        .fontWeight(AppWeight.bold).fontColor(this.pal().text)
        .fontFamily(this.font()).margin({ top: AppSpace.lg })
      Text(this.savedRelayHasAddressBook() ? (this.savedRelayAddressBookTitle() === 'Server Pro' ?
        t('rustdesk.rustdeskrelaypage.acd000', undefined, '下一步：登录面板账号，再添加或选择远端设备。能否连接还取决于服务器授权、网络和远端设备状态。', this.i18nRevision) :
        t('rustdesk.rustdeskrelaypage.76d40f', undefined, '下一步：登录地址簿，同步设备列表；同步失败也可以手动添加远端 ID。', this.i18nRevision)) : t('rustdesk.rustdeskrelaypage.39cd74', undefined, '配置已保存。添加 RustDesk 主机时可选择这个中继；实际连接仍需验证服务器和远端设备。', this.i18nRevision))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text3).fontFamily(this.font()).textAlign(TextAlign.Center)
        .margin({ top: AppSpace.md, bottom: AppSpace.xl })
      if (this.relayKeyVerdict !== '') {
        Column() {
          AppBanner({ kind: this.relayKeyVerdictBanner(this.relayKeyVerdict), message: this.relayKeyVerdictMessage })
        }.width('100%').margin({ bottom: AppSpace.md })
      }
      Column() {
        Text(rustDeskRelayCloudSyncMessage(
          this.relayCloudSyncState))
          .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
          .fontColor(this.relayCloudSyncState === 'failed'
            ? this.pal().danger
            : (this.relayCloudSyncState === 'completed'
              ? this.pal().success : this.pal().text2))
          .fontFamily(this.font()).width('100%')
        if (this.relayCloudSyncState === 'failed' ||
          this.relayCloudSyncState === 'pending') {
          Column() {
            AppButton({ label: this.relayCloudRetrying ? t('rustdesk.rustdeskrelaypage.46fbe1', undefined, '正在重试…', this.i18nRevision) : (this.relayCloudSyncState === 'pending'
              ? t('rustdesk.rustdeskrelaypage.2895f0', undefined, '再次请求云端上传', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.124f29', undefined, '重试云端上传', this.i18nRevision)), kind: AppButtonKind.TONAL, stretch: true,
              loading: this.relayCloudRetrying,
              onTap: (): void => {
                void this.retryRelayCloudSync();
              } })
          }.width('100%').margin({ top: AppSpace.md })
        }
        if (this.relayCloudSyncState === 'failed' && this.relaySaveDiagnostic !== '') {
          Column() {
            AppButton({ label: t('rustdesk.rustdeskrelaypage.cd93d4', undefined, '复制诊断信息', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.copyDiagnostic(this.relaySaveDiagnostic); } })
          }.margin({ top: AppSpace.sm })
        }
      }.width('100%').padding(AppSpace.md).borderRadius(AppRadius.md).alignItems(HorizontalAlign.Start)
        .backgroundColor(this.pal().surface)
        .margin({ bottom: AppSpace.lg })
      }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.sheetScrollMaxHeight() })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
      if (this.savedRelayHasAddressBook()) {
        Column() {
          AppButton({ label: this.savedRelayAddressBookTitle() === 'Server Pro' ? t('rustdesk.rustdeskrelaypage.a728dd', undefined, '登录面板账号（连接需要）', this.i18nRevision) :
            t('rustdesk.rustdeskrelaypage.21f1e8', undefined, '登录', this.i18nRevision) + this.savedRelayAddressBookTitle(), kind: AppButtonKind.PRIMARY, stretch: true,
            onTap: (): void => {
              const relay: RustDeskRelayConfig | undefined = this.srv.getAllRelays().find(
                (item: RustDeskRelayConfig): boolean => item.id === this.savedRelayId);
              if (relay !== undefined) { this.openProAccountSheet(relay); }
            } })
        }.width('100%').margin({ bottom: AppSpace.md })
      }
      Row({ space: AppSpace.md }) {
        AppButton({ label: t('rustdesk.rustdeskrelaypage.10b7d8', undefined, '测试连接', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
          onTap: (): void => {
            const relay: RustDeskRelayConfig | undefined = this.srv.getAllRelays().find(
              (item: RustDeskRelayConfig): boolean => item.id === this.savedRelayId);
            if (relay === undefined) { return; }
            // Starts once the sheet is gone; the card shows 检测中 and a toast gives the result.
            this.afterSheetDismiss = (): void => { void this.doTestRelay(relay); };
            this.closeSheet();
          } })
          .layoutWeight(1)
        AppButton({ label: this.savedRelayHasAddressBook() ? t('rustdesk.rustdeskrelaypage.52b7c8', undefined, '稍后再说', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.33246f', undefined, '完成', this.i18nRevision),
          kind: this.savedRelayHasAddressBook() ? AppButtonKind.SECONDARY : AppButtonKind.PRIMARY, stretch: true,
          onTap: (): void => { this.closeSheet(); } })
          .layoutWeight(1)
      }.width('100%')
    }.width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.huge, bottom: AppSpace.huge })
    .backgroundColor(this.pal().sheetBg)
  }

  /** Relays with an address-book API (Server Pro or a compatible server) have an account to sign in to. */
  private savedRelayHasAddressBook(): boolean {
    const relay: RustDeskRelayConfig | undefined = this.relays.find(
      (item: RustDeskRelayConfig): boolean => item.id === this.savedRelayId);
    if (relay === undefined) { return false; }
    return rustDeskAddressBookModeFor(relay.controlPlaneProfile, relay.apiServer) !== 'none';
  }

  private savedRelayAddressBookTitle(): string {
    const relay: RustDeskRelayConfig | undefined = this.relays.find(
      (item: RustDeskRelayConfig): boolean => item.id === this.savedRelayId);
    return relay === undefined ? t('rustdesk.rustdeskrelaypage.b53b0d', undefined, '地址簿', this.i18nRevision) : rustDeskAddressBookTitle(relay.controlPlaneProfile);
  }

  /** The signed-in account at a glance: who, which server, last sync and devices, with a one-tap sync. */
  @Builder proAccountStatusCard(account: RustDeskProAccountState) {
    Column() {
      Row() {
        Text((account.displayName || account.username || '?').substring(0, 1).toUpperCase())
          .fontSize(AppType.callout.size).fontWeight(AppWeight.bold).fontColor(appUiOnAccentText(this.accentColor))
          .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full)
          .textAlign(TextAlign.Center).backgroundColor(appUiButtonFill(this.accentColor))
          .accessibilityLevel('no')
        Column({ space: AppSpace.xxs }) {
          Text(account.displayName || account.username)
            .fontSize(AppType.callout.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .fontFamily(this.font()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.proAccountServerLabel(account))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg })
        Row({ space: AppSpace.sm }) {
          Circle().width(AppSpace.md).height(AppSpace.md).fill(this.proStatusColor(account))
          Text(this.proStatusLabel(account)).fontSize(AppType.caption.size).fontColor(this.proStatusColor(account))
            .fontFamily(this.font())
        }.margin({ left: AppSpace.md })
      }.width('100%')
      Row() {
        Text(this.proAccountSyncLabel(account))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font()).layoutWeight(1)
        if (account.loginStatus === 'logged_in') {
          AppButton({ label: this.proSyncingIds.indexOf(account.id) >= 0 ? t('rustdesk.rustdeskrelaypage.04816d', undefined, '正在同步…', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.098d06', undefined, '立即同步', this.i18nRevision),
            kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.SM,
            isEnabled: !this.proBusy,
            loading: this.proSyncingIds.indexOf(account.id) >= 0,
            onTap: (): void => { void this.doProSync(account.id); } })
        }
      }.width('100%').margin({ top: AppSpace.lg })
      if (account.loginStatus === 'logged_in' && account.lastSyncError !== '') {
        Text(rustDeskProSyncWarning(account.lastSyncError))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().danger).fontFamily(this.font())
          .width('100%').margin({ top: AppSpace.md })
      }
    }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
    .margin({ bottom: AppSpace.xl })
  }

  @Builder proAccountEditSheet() {
    Column() {
      AppSheetHeader({ title: this.proCreateNewAccount ? t('rustdesk.rustdeskrelaypage.94191c', undefined, '添加', this.i18nRevision) + this.proSheetTitle() + t('rustdesk.rustdeskrelaypage.c3d92b', undefined, '账号', this.i18nRevision) :
        (this.proAccountId === '' ? t('rustdesk.rustdeskrelaypage.21f1e8', undefined, '登录', this.i18nRevision) + this.proSheetTitle() : t('rustdesk.rustdeskrelaypage.4989b5', undefined, '管理', this.i18nRevision) + this.proSheetTitle() + t('rustdesk.rustdeskrelaypage.c3d92b', undefined, '账号', this.i18nRevision)),
        horizontalPadding: 0,
        // ✕ is drawn disabled and does nothing while a sign-in or a sync is running, as before.
        closeEnabled: !this.proBusy,
        onClose: (): void => { if (!this.proBusy) { this.closeSheetByUser(); } } })
      Scroll() {
        Column() {
          if (this.proSheetAccount() !== undefined && this.proChallenge === null) {
            this.proAccountStatusCard(this.proSheetAccount() as RustDeskProAccountState)
            Text((this.proSheetAccount() as RustDeskProAccountState).loginStatus === 'logged_in' ? t('rustdesk.rustdeskrelaypage.1c2037', undefined, '切换账号或重新登录', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.3f9d01', undefined, '重新登录', this.i18nRevision))
              .fontSize(AppType.callout.size).fontWeight(AppWeight.semibold).fontColor(this.pal().text)
              .fontFamily(this.font()).width('100%').margin({ top: AppSpace.xs, bottom: AppSpace.lg })
          } else {
            Text(this.proSheetDescription())
              .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
              .fontColor(this.pal().text2).fontFamily(this.font())
              .width('100%').margin({ bottom: AppSpace.lg })
          }
          if (this.proOidcWaiting) {
            Column() {
              AppBanner({ kind: AppBannerKind.INFO,
                message: t('rustdesk.rustdeskrelaypage.e63efa', undefined, '请在系统浏览器中完成账号授权，然后返回本应用。最多等待 3 分钟，也可以取消等待。', this.i18nRevision) })
            }.width('100%').margin({ bottom: AppSpace.lg })
          }
          if (this.proChallenge !== null) {
            Text(this.proVerificationDescription(this.proChallenge))
              .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
              .fontColor(this.pal().text).fontFamily(this.font())
              .width('100%').padding(AppSpace.md).borderRadius(AppRadius.sm).backgroundColor(this.pal().surface)
              .margin({ bottom: AppSpace.lg })
            this._f({ label: this.proChallenge.kind === 'tfa' ? t('rustdesk.rustdeskrelaypage.a3ed81', undefined, '身份验证器验证码', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.0a2d3e', undefined, '邮箱验证码', this.i18nRevision),
              hint: rustDeskProVerificationCodeHint(this.proChallenge.kind), value: this.formProCode, enabled: !this.proBusy,
              onChange: (v: string) => { this.formProCode = v; }, numeric: this.proChallenge.kind === 'tfa' })
          } else {
            this._f({ label: t('rustdesk.rustdeskrelaypage.7ea31b', undefined, '地址簿 API 地址', this.i18nRevision), hint: 'http://hbbs.example.com:21114', value: this.formProServer, enabled: !this.proBusy, onChange: (v: string) => { this.formProServer = v; } })
            this._f({ label: t('rustdesk.rustdeskrelaypage.a1aaf3', undefined, '用户名', this.i18nRevision), hint: t('rustdesk.rustdeskrelaypage.1118fd', undefined, '地址簿服务的登录账号', this.i18nRevision), value: this.formProUser, enabled: !this.proBusy, onChange: (v: string) => { this.formProUser = v; } })
            this._f({ label: t('rustdesk.rustdesktunnelconfigsheet.c839a8', undefined, '密码', this.i18nRevision), hint: t('rustdesk.rustdeskrelaypage.a8a6b6', undefined, '仅用于本次登录，不保存', this.i18nRevision), value: this.formProPwd, enabled: !this.proBusy, onChange: (v: string) => { this.formProPwd = v; }, password: true })
          }
          if (this.formProError !== '') {
            Column() {
              AppBanner({ kind: AppBannerKind.ERROR, message: this.formProError })
            }.width('100%').margin({ bottom: AppSpace.md })
          }
          if (this.formProNotice !== '') {
            Column() {
              AppBanner({ kind: AppBannerKind.WARNING, message: this.formProNotice })
            }.width('100%').margin({ bottom: AppSpace.md })
          }
          if (this.proChallenge === null && this.formProNotice === '') {
            Column({ space: AppSpace.sm }) {
              AppButton({ label: t('rustdesk.rustdeskrelaypage.a5e1b0', undefined, '使用 SSO 网页登录', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
                isEnabled: !this.proBusy, onTap: (): void => { void this.loadProOidcProviders(); } })
              if (this.proOidcApiServer === this.formProServer.trim()) {
                ForEach(this.proOidcProviders, (provider: RustDeskProOidcProvider): void => {
                  AppButton({ label: t('rustdesk.rustdeskrelaypage.d4921c', undefined, '使用 ', this.i18nRevision) + provider.name + t('rustdesk.rustdeskrelaypage.d2cd03', undefined, ' 网页登录', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
                    isEnabled: !this.proBusy, onTap: (): void => { void this.doProLogin(provider.name); } })
                }, (provider: RustDeskProOidcProvider): string => provider.name)
              }
            }.width('100%').margin({ top: AppSpace.xs })
          }
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.sheetScrollMaxHeight() })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
      Column({ space: AppSpace.sm }) {
        if (this.proOidcWaiting) {
          AppButton({ label: t('rustdesk.rustdeskrelaypage.621b77', undefined, '取消网页授权', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
            onTap: (): void => { this.cancelProOidc(); } })
        }
        if (this.formProNotice !== '') {
          if (this.proAccountId !== '') {
            AppButton({ label: t('rustdesk.rustdeskrelaypage.586f38', undefined, '重试同步设备', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
              isEnabled: !(this.proSyncingIds.indexOf(this.proAccountId) >= 0),
              onTap: (): void => { void this.doProSync(this.proAccountId); } })
          }
          AppButton({ label: t('rustdesk.rustdeskrelaypage.33246f', undefined, '完成', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
            onTap: (): void => { this.closeSheet(); } })
        } else {
          AppButton({ label: this.proBusy ? t('rustdesk.rustdeskrelaypage.1cac8a', undefined, '正在处理…', this.i18nRevision) : (this.proChallenge !== null ? t('rustdesk.rustdeskrelaypage.ae0974', undefined, '验证并同步设备', this.i18nRevision) :
            (this.proSheetAccount() !== undefined ? t('rustdesk.rustdeskrelaypage.256b48', undefined, '重新登录并同步', this.i18nRevision) : t('rustdesk.rustdeskrelaypage.b17fa0', undefined, '登录并同步设备', this.i18nRevision))),
            kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            loading: this.proBusy,
            onTap: (): void => { this.doProLogin(); } })
          if (this.proChallenge !== null) {
            AppButton({ label: t('rustdesk.rustdeskrelaypage.285e78', undefined, '返回重新输入密码', this.i18nRevision), kind: AppButtonKind.TEXT, stretch: true,
              isEnabled: !this.proBusy,
              onTap: (): void => { this.cancelProVerification(); } })
          }
        }
        if (this.proAccountId !== '') {
          AppButton({ label: t('rustdesk.rustdeskrelaypage.13511c', undefined, '删除此账号', this.i18nRevision), kind: AppButtonKind.DANGER, stretch: true,
            isEnabled: !this.proBusy,
            onTap: (): void => { this.doProLogout(this.proAccountId); } })
        }
      }.width('100%').margin({ top: AppSpace.lg })
      Row({ space: AppSpace.xs }) {
        SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(AppSize.iconXs).fontColor([this.pal().text3])
          .accessibilityLevel('no')
        Text(t('rustdesk.rustdeskrelaypage.2f9f83', undefined, '登录凭证只保存在本机，不参与华为云同步', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .fontFamily(this.font())
      }.justifyContent(FlexAlign.Center).width('100%').margin({ top: AppSpace.lg })
      Blank().height(AppSpace.xxxl)
    }.width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md, bottom: AppSpace.huge })
    .backgroundColor(this.pal().sheetBg)
  }

  @Builder relaySheetBuilderKeyboardStable() {

    KeyboardStableBox() { this.relaySheetBuilder() }

  }


  @Builder relaySheetBuilder() {
    if (this.sheetContent === 1) {
      this.relayEditSheet()
    } else if (this.sheetContent === 3) {
      this.proAccountEditSheet()
    } else if (this.sheetContent === 4) {
      this.relaySavedSheet()
    } else if (this.sheetContent === 5) {
      this.relayProtocolChoiceSheet()
    } else if (this.sheetContent === 10) {
      VncGatewayAddFlow({
        initialGateway: this.editingVncGateway,
        editingId: this.editingVncGateway === null ? '' : this.editingVncGateway.id,
        fitContent: resolveHostAddSheetContentMode('vnc', this.breakpoint) === 'fitContent',
        canReturnToProtocols: this.vncGatewayFromPicker && this.editingVncGateway === null,
        // Back to the picker drops what was typed: the same question as closing.
        onBackToProtocols: (): void => {
          this.confirmDiscardRelaySheet((): void => {
            this.vncGatewayFromPicker = false; this.vncGatewayDirty = false; this.sheetContent = 5;
          });
        },
        onClose: (): void => { this.closeSheetByUser(); },
        onDirtyChange: (dirty: boolean): void => { this.vncGatewayDirty = dirty; },
        onSave: (values: VncGatewayValues, id: string, accessToken: string,
          plainStorageConfirmed: boolean): void => {
          this.saveVncGateway(values, id, accessToken, plainStorageConfirmed);
        }
      })
    } else if (this.sheetContent === 11) {
      VncCertificateTrustManagerSheet({
        pendingEndpoint: this.pendingVncTrustEndpoint,
        pendingFingerprintSha256: this.pendingVncTrustFingerprint,
        canConfirmPending: (): boolean => this.canConfirmPendingVncTrust(),
        onClose: (): void => { this.closeSheet(); },
        onConfirmed: (): void => {
          const gatewayId: string = this.pendingTrustGatewayId;
          this.clearPendingTrust();
          if (gatewayId !== '') { this.setVncCheck(gatewayId, '', t('rustdesk.rustdeskrelaypage.318573', undefined, '证书已确认，可以重新做深度检查', this.i18nRevision)); }
          this.closeSheet();
        },
        onRecheck: (trust: VncTrustView, _hostId: string): void => { this.recheckGatewayAfterTrust(trust); }
      })
    } else if (this.sheetContent === 9) {
      RustDeskRelayConfigPasteSheet({
        onCancel: (): void => { this.pasteConfigDirty = false; this.sheetContent = 1; },
        onClose: (): void => { this.closeSheetByUser(); },
        onDirtyChange: (dirty: boolean): void => { this.pasteConfigDirty = dirty; },
        onImported: (result: RustDeskRelayImportResult): string => this.importAndSavePastedRelay(result)
      })
    }
  }

  /**
   * One object argument: a @Builder refreshes it when the value changes in code (a pasted config fills the form).
   * Kept as its own input (not AppFormField) for the switches it turns off: no autofill or password-save offer, no
   * preview text and no auto-capitalisation, which addresses, keys and the one-time Pro password must not get.
   */
  @Builder _f(args: RelayFormFieldArgs) {
    Column({ space: AppSpace.sm }) {
      Text(args.label).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontWeight(AppWeight.medium).fontColor(this.pal().text2).fontFamily(this.font())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%').textAlign(TextAlign.Start).accessibilityLevel('no')
      TextInput({ placeholder: args.hint, text: args.value })
        .height(AppSize.minTouchTarget).width('100%')
        .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
        .border({ width: AppStroke.thin,
          color: this.focusedRelayField === args.label ? appUiButtonFill(this.accentColor) : 'rgba(0,0,0,0)' })
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).fontFamily(this.font())
        .fontSize(AppType.body.size).caretColor(appUiButtonFill(this.accentColor))
        .type(args.password === true ? InputType.Password : (args.numeric === true ? InputType.Number : InputType.Normal))
        .enableAutoFill(false).enablePreviewText(false).autoCapitalizationMode(AutoCapitalizationMode.NONE)
        .padding({ left: AppSpace.lg, right: AppSpace.lg })
        .enabled(args.enabled !== false).opacity(args.enabled !== false ? 1 : 0.5)
        // A description, not accessibilityText: the reader still announces what is typed.
        .accessibilityDescription(args.label)
        .onFocus((): void => { this.focusedRelayField = args.label; })
        .onBlur((): void => { if (this.focusedRelayField === args.label) { this.focusedRelayField = ''; } })
        .onChange(args.onChange)
    }.width('100%').margin({ bottom: AppSpace.lg })
  }
}
