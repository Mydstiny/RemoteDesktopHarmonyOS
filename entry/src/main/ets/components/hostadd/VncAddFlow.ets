import { LiquidCheck } from '../ui/LiquidCheckbox';

import { common } from '@kit.AbilityKit';
import { forgetVncRsaAesPins, hasVncRsaAesPins } from '../../services/vnc/VncRsaAesKeyPinStore';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
/**
 * VNC host wizard (全新视觉) opened from the host FAB and from VNC settings.
 *
 * The standard wizard uses two user-facing steps: endpoint, then access/control
 * with a non-sensitive summary. Passwords never appear in the summary. The
 * optional username is only used for macOS Screen Sharing account login
 * (Apple Remote Desktop security type 30); without it the native viewer uses
 * VNC password authentication.
 */
import { requestCryptoUnlock } from '../../services/CryptoUnlockCoordinator';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { DataCrypto } from '../../services/DataCrypto';
import {
  VncHostValues,
  VncTransport,
  VncRepeaterMode,
  VncScalingMode,
  VncSecurityPolicy,
  canonicalVncNetworkHost,
  validateVncHost
} from '../../services/VncModelPolicy';
import { VncSettingsService } from '../../services/VncSettingsService';
import { VncGatewayView } from '../../services/VncGatewayService';
import { resolveVncHostDefaults, VncSelectableGateway } from '../../services/VncHostDefaultsPolicy';
import { VncHostService, VncHostView } from '../../services/VncHostService';
import { SecretPresentationStore } from '../../services/SecretPresentationPolicy';
import {
  SecretEditMutationKind,
  secretBindingUnchanged
} from '../../services/SecretEditMutationPolicy';
import {
  VncSecretEditDecision,
  vncSecretEditDecision
} from '../../services/VncSecretEditPolicy';
import { vncGatewayAvailability } from '../../services/VncGatewayProtocolPolicy';
import {
  VNC_HOST_ADD_STEP_COUNT,
  nextVncFlowStep,
  previousVncFlowStep
} from '../../services/VncHostFlowPolicy';
import { VNC_SHEET_MAX_WIDTH } from '../../services/VncSheetLayoutPolicy';
import { HostAddHeader } from './HostAddHeader';
import { HostAddWindowHeight } from './HostAddWindowHeight';
import { resolveHostAddBodyMaxHeight } from '../../services/HostAddSheetLayoutPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider } from '../ui/AppGroup';
import { AppConfirmOptions, AppToastKind, appConfirm, appToast } from '../ui/AppFeedback';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** The VNC host summary in the words of the buttons the user picked, not the stored values. */
function vncSecurityPolicyLabel(policy: string): string {
  if (policy === 'secure_only') { return t('vnc.vncsettingssheet.bf7943', undefined, '仅加密'); }
  if (policy === 'allow_plaintext') { return t('vnc.vncsettingssheet.455470', undefined, '允许明文'); }
  return t('vnc.vncsettingssheet.3e9025', undefined, '可信网络');
}

function vncScalingModeLabel(mode: string): string {
  if (mode === 'integer') { return t('vnc.vncaddflow.58306b', undefined, '整数'); }
  if (mode === 'one_to_one') { return '1:1'; }
  if (mode === 'pan') { return t('vnc.vncaddflow.0e855e', undefined, '平移'); }
  return t('vnc.vncsessiontoolbar.a4fe59', undefined, '适应');
}

interface VncSummaryRowProps {
  label: string;
  value: string;
}

/** The pick-one values in the order their slider shows them. */
const VNC_TRANSPORTS: VncTransport[] = ['direct_tcp', 'ultravnc_repeater'];
const VNC_TRANSPORT_LABELS: string[] = ['TCP 直连', 'Repeater'];
/** The line under the transport slider, for the chosen option (the old cards' subtitles). */
const VNC_TRANSPORT_CAPTIONS: string[] = ['服务器地址 + 端口', 'Gateway + target ID'];
const VNC_SECURITY_POLICIES: VncSecurityPolicy[] = ['secure_only', 'trusted_network', 'allow_plaintext'];
const VNC_SECURITY_POLICY_LABELS: string[] = ['仅加密', '可信网络', '允许明文'];
const VNC_SCALING_MODES: VncScalingMode[] = ['fit', 'integer', 'one_to_one', 'pan'];
const VNC_SCALING_MODE_LABELS: string[] = ['适应', '整数', '1:1', '平移'];
/** How far a step slides in from the side it comes from. */
const VNC_STEP_SHIFT: number = 24;
/** Width of the label column in the summary. */
const VNC_REVIEW_LABEL_WIDTH: number = 92;
/** Bottom inset of the pinned action bar (as VncSheetScaffold had it). */
const VNC_FOOTER_SAFE_PADDING: number = AppSpace.lg + AppSpace.sm;


/** Plain fields from an imported host file. Credentials are never part of it. */
export interface VncAddPrefill { label: string; address: string; port: number; username: string; }

@Component
export struct VncAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageLink('remoteDesktopBgFlag') @Watch('onBackgroundStateChange')
  appInBackground: boolean = false;
  @Prop gateways: VncGatewayView[] = [];
  @Prop initialHost: VncHostView | null = null;
  /** A new host pre-filled from an imported file; never an edit. */
  @Prop prefill: VncAddPrefill | null = null;
  @Prop editingId: string = '';
  @Prop fitContent: boolean = false;
  onBackToProtocols: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened. */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onOpenSettings: () => void = (): void => {};
  onSave: (values: VncHostValues, password: string, connectNow: boolean,
    plainStorageConfirmed: boolean, passwordMutation: SecretEditMutationKind) => void =
    (_values: VncHostValues, _password: string, _connectNow: boolean,
      _plainStorageConfirmed: boolean, _passwordMutation: SecretEditMutationKind): void => {};

  @State step: number = 0;
  /** Which way the last step change went, so the new step slides in from that side. */
  @State private stepForward: boolean = true;
  @State private hoverGatewayId: string = '';
  @State private pressGatewayId: string = '';
  @State @Watch('reportDirty') transport: VncTransport = 'direct_tcp';
  /** The 虚拟组网 line picked under the address (spec 8); HostListPage writes it once the record has its id. */
  @State repeaterMode: VncRepeaterMode = 'mode12';
  @State @Watch('reportDirty') label: string = '';
  @State @Watch('reportDirty') directAddress: string = '';
  @State @Watch('reportDirty') repeaterTargetId: string = '';
  @State @Watch('reportDirty') portText: string = '5900';
  @State @Watch('reportDirty') username: string = '';
  @State password: string = '';
  @State passwordConfigured: boolean = false;
  @State @Watch('reportDirty') passwordChanged: boolean = false;
  private passwordFromStoredProjection: boolean = false;
  private passwordProjectionBinding: string[] = [];
  private passwordProjectionInvalidated: boolean = false;
  @State @Watch('reportDirty') rememberPassword: boolean = true;
  @State @Watch('reportDirty') gatewayId: string = '';
  @State @Watch('reportDirty') tls: boolean = true;
  @State @Watch('reportDirty') viewOnly: boolean = false;
  @State @Watch('reportDirty') displayOverrideEnabled: boolean = false;
  @State @Watch('reportDirty') scalingMode: VncScalingMode = 'fit';
  @State @Watch('reportDirty') clipboardEnabled: boolean = false;
  @State @Watch('reportDirty') securityPolicy: VncSecurityPolicy = 'secure_only';
  @State errorText: string = '';
  /** A save the page could not complete: its reason shows in the form as well as in the toast. */
  @Prop @Watch('onSaveError') saveError: string = '';
  @Prop @Watch('onSaveError') saveErrorRevision: number = 0;
  private readonly settings: VncSettingsService = VncSettingsService.getInstance();
  private readonly hosts: VncHostService = VncHostService.getInstance();
  private readonly secretPresentation: SecretPresentationStore = SecretPresentationStore.getInstance();
  private cryptoStateUnsubscribe: (() => void) | null = null;
  /** Pinned layout (host-add sheet): the window height and the measured header and action bar bound the middle. */
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  @State private footerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();
  private secretPresentationUnsubscribe: (() => void) | null = null;
  /** This host has a pinned RSA-AES server key on this device (RealVNC / TigerVNC). */
  @State private rsaAesPinned: boolean = false;

  private onSaveError(): void {
    if (this.saveError !== '') { this.errorText = this.saveError; }
  }

  /** The fields as the flow opened; a difference is unsaved input (the page asks before throwing it away). */
  private draftBaseline: string = '';
  private draftDirty: boolean = false;

  private reportDirty(): void {
    if (this.draftBaseline === '') { return; }
    const dirty: boolean = this.draftSnapshot() !== this.draftBaseline;
    if (dirty !== this.draftDirty) {
      this.draftDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  /**
   * The typed password counts through passwordChanged: a remembered one restored later is not an edit.
   * A new host counts typed fields only, so a slider or switch tapped on its own (transport, gateway, security,
   * scaling, clipboard, Mac options…) loses nothing worth a question; an edit of a saved host counts every choice.
   */
  private draftSnapshot(): string {
    if (this.initialHost === null) {
      return JSON.stringify([this.label, this.directAddress, this.repeaterTargetId, this.portText, this.username,
        this.passwordChanged]);
    }
    return JSON.stringify([this.transport, this.label, this.directAddress, this.repeaterTargetId, this.portText,
      this.username, this.passwordChanged, this.rememberPassword, this.gatewayId, this.tls, this.viewOnly,
      this.displayOverrideEnabled, this.scalingMode, this.clipboardEnabled, this.securityPolicy]);
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  aboutToAppear(): void {
    if (this.initialHost !== null) {
      this.rsaAesPinned = hasVncRsaAesPins(getContext(this) as common.Context, this.initialHost.userId,
        this.initialHost.id);
    }
    if (this.fitContent) {
      this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
    }
    if (this.cryptoStateUnsubscribe === null) {
      this.cryptoStateUnsubscribe = DataCrypto.getInstance().onStateChange(
        (ready: boolean, _configured: boolean): void => {
          this.onCryptoStateChange(ready);
        });
    }
    if (this.secretPresentationUnsubscribe === null) {
      this.secretPresentationUnsubscribe = this.secretPresentation.onChange((): void => {
        if (this.passwordFromStoredProjection) { this.restoreStoredPasswordProjection(); }
      });
    }
    const defaults = this.settings.get();
    const selectableGateways: VncSelectableGateway[] = this.gateways.map(
      (gateway: VncGatewayView): VncSelectableGateway => ({
        id: gateway.id, userId: gateway.userId, transport: gateway.transport,
        repeaterMode: gateway.repeaterMode, enabled: gateway.enabled
      }));
    const scopeUserId: string = this.gateways.length > 0 ? this.gateways[0].userId : '';
    const resolved = resolveVncHostDefaults(defaults, scopeUserId, selectableGateways);
    this.transport = resolved.transport;
    this.gatewayId = resolved.gatewayId;
    this.portText = resolved.port.toString();
    this.repeaterMode = resolved.repeaterMode;
    this.viewOnly = defaults.viewOnly;
    this.displayOverrideEnabled = false;
    this.scalingMode = defaults.scalingMode;
    this.clipboardEnabled = defaults.clipboardEnabled;
    this.securityPolicy = defaults.securityPolicy;
    this.tls = defaults.securityPolicy === 'secure_only';
    this.passwordConfigured = false;
    this.passwordChanged = false;
    this.passwordFromStoredProjection = false;
    this.passwordProjectionBinding = [];
    this.passwordProjectionInvalidated = false;
    this.password = '';
    // A new host remembers the entered password by default (as RustDesk does); editing keeps its choice below.
    this.rememberPassword = true;
    if (this.transport === 'ultravnc_repeater') {
      const gateway: VncGatewayView | undefined = this.selectedGateway();
      if (gateway !== undefined) {
        this.portText = gateway.port.toString();
        if (this.repeaterTargetId.trim() === '' && gateway.targetId.trim() !== '') {
          this.repeaterTargetId = gateway.targetId;
        }
      }
    }
    const host: VncHostView | null = this.initialHost;
    if (host !== null) {
      this.label = host.label;
      this.transport = host.transport;
      if (host.transport === 'direct_tcp') { this.directAddress = host.host; }
      else { this.repeaterTargetId = host.host; }
      this.portText = host.port.toString();
      this.username = host.username;
      this.rememberPassword = host.rememberPassword;
      this.passwordConfigured = host.passwordConfigured;
      if (!this.appInBackground && !this.passwordHidden()) {
        this.password = this.hosts.passwordFor(host.id);
        this.passwordFromStoredProjection = this.password.length > 0;
      }
      this.passwordProjectionBinding = this.vncBindingParts(host);
      this.gatewayId = host.gatewayId;
      this.repeaterMode = host.repeaterMode;
      this.viewOnly = host.viewOnly;
      this.displayOverrideEnabled = host.displayOverrideEnabled;
      this.scalingMode = host.scalingMode;
      this.clipboardEnabled = host.clipboardEnabled;
      this.securityPolicy = host.securityPolicy;
      this.tls = host.tls;
      const gateway: VncGatewayView | undefined = this.selectedGateway();
      if (host.transport === 'ultravnc_repeater' && gateway !== undefined) {
        this.portText = gateway.port.toString();
      }
    }
    const prefill: VncAddPrefill | null = host === null ? this.prefill : null;
    if (prefill !== null) {
      this.label = prefill.label;
      this.directAddress = prefill.address;
      if (prefill.port > 0) { this.portText = prefill.port.toString(); }
      this.username = prefill.username;
    }
    this.draftBaseline = this.draftSnapshot();
  }

  aboutToDisappear(): void {
    this.windowHeight.stop();
    if (this.cryptoStateUnsubscribe !== null) {
      this.cryptoStateUnsubscribe();
      this.cryptoStateUnsubscribe = null;
    }
    if (this.secretPresentationUnsubscribe !== null) {
      this.secretPresentationUnsubscribe();
      this.secretPresentationUnsubscribe = null;
    }
  }

  private selectedGateway(): VncGatewayView | undefined {
    return this.gateways.find((gateway: VncGatewayView): boolean => gateway.id === this.gatewayId);
  }

  private endpointAddress(): string {
    return this.transport === 'direct_tcp' ? this.directAddress : this.repeaterTargetId;
  }

  private redactedValue(value: string): string {
    const normalized: string = value.trim();
    if (normalized.length <= 4) { return normalized === '' ? t('vnc.vncaddflow.287a1d', undefined, '未填写', this.i18nRevision) : '•••'; }
    return normalized.substring(0, 2) + '…' + normalized.substring(normalized.length - 2);
  }

  private passwordHidden(): boolean {
    const crypto: DataCrypto = DataCrypto.getInstance();
    return this.secretPresentation.isHidden('vnc_host_password',
      crypto.isSetupComplete() && !crypto.isReady());
  }

  private onBackgroundStateChange(): void {
    if (!this.passwordFromStoredProjection) { return; }
    if (this.appInBackground) {
      this.password = '';
      return;
    }
    this.restoreStoredPasswordProjection();
  }

  private onCryptoStateChange(ready: boolean): void {
    if (!this.passwordFromStoredProjection) { return; }
    if (!ready) {
      this.password = '';
      return;
    }
    this.restoreStoredPasswordProjection();
  }

  private vncBindingParts(host: VncHostView): string[] {
    return [host.id, host.userId, host.transport, host.host.trim(), host.port.toString(),
      host.gatewayId.trim(), host.repeaterMode, host.tls ? 'tls' : 'plain', host.securityPolicy];
  }

  private editorVncBindingParts(): string[] {
    const ownerId: string = this.passwordProjectionBinding.length > 1 ?
      this.passwordProjectionBinding[1] : '';
    const hostId: string = this.initialHost === null ? '' : this.initialHost.id;
    return [hostId, ownerId, this.transport, this.endpointAddress().trim(),
      Number(this.portText).toString(), this.transport === 'direct_tcp' ? '' : this.gatewayId.trim(),
      this.repeaterMode, this.tls ? 'tls' : 'plain', this.securityPolicy];
  }

  private invalidatePasswordProjection(): void {
    this.password = '';
    this.passwordConfigured = false;
    this.passwordFromStoredProjection = false;
    this.passwordProjectionInvalidated = true;
    this.errorText = t('vnc.vncaddflow.2ff8c3', undefined, '这台 VNC 主机的认证信息已变化', this.i18nRevision) +
      t('vnc.vncaddflow.a050a1', undefined, '；为避免误用密码，请关闭后重新打开编辑面板', this.i18nRevision);
  }

  private restoreStoredPasswordProjection(): void {
    if (this.appInBackground) {
      this.password = '';
      return;
    }
    const initial: VncHostView | null = this.initialHost;
    const host: VncHostView | null = initial === null ? null : this.hosts.find(initial.id);
    if (host === null ||
      !secretBindingUnchanged(this.passwordProjectionBinding, this.vncBindingParts(host)) ||
      !secretBindingUnchanged(this.passwordProjectionBinding, this.editorVncBindingParts())) {
      this.invalidatePasswordProjection();
      return;
    }
    this.password = this.passwordHidden() ? '' : this.hosts.passwordFor(host.id);
  }

  private passwordDecision(values: VncHostValues,
    connectNow: boolean): VncSecretEditDecision {
    const existing: string = this.initialHost === null ? '' :
      this.hosts.passwordFor(this.initialHost.id);
    return vncSecretEditDecision(existing, this.password, this.passwordChanged,
      this.rememberPassword, connectNow, this.initialHost, values);
  }

  private gatewaySelectable(gateway: VncGatewayView): boolean {
    return gateway.enabled && gateway.transport === 'ultravnc_repeater' &&
      gateway.repeaterMode === 'mode12' &&
      vncGatewayAvailability(gateway.transport, gateway.tls, gateway.tokenConfigured,
        gateway.repeaterMode).enabled;
  }

  private selectTransport(value: VncTransport): void {
    this.transport = value;
    this.errorText = '';
    if (value === 'direct_tcp') {
      this.gatewayId = '';
      return;
    }
    const firstAvailable: VncGatewayView | undefined = this.gateways.find(
      (gateway: VncGatewayView): boolean => this.gatewaySelectable(gateway));
    if (this.gatewayId === '' && firstAvailable !== undefined) {
      this.gatewayId = firstAvailable.id;
    }
    const gateway: VncGatewayView | undefined = this.selectedGateway();
    if (gateway !== undefined) {
      this.portText = gateway.port.toString();
      if (this.repeaterTargetId.trim() === '' && gateway.targetId.trim() !== '') {
        this.repeaterTargetId = gateway.targetId;
      }
    }
  }

  private selectGateway(gateway: VncGatewayView): void {
    if (!this.gatewaySelectable(gateway)) {
      this.errorText = t('vnc.vncaddflow.affa6d', undefined, '只能选择已启用且支持 mode12 的 VNC 网关', this.i18nRevision);
      return;
    }
    this.gatewayId = gateway.id;
    if (this.repeaterTargetId.trim() === '' && gateway.targetId.trim() !== '') {
      this.repeaterTargetId = gateway.targetId;
    }
    this.portText = gateway.port.toString();
    this.errorText = '';
  }

  private stepTitle(): string {
    if (this.step === 0) { return t('vnc.vncaddflow.d24946', undefined, '连接方式与基础信息', this.i18nRevision); }
    return this.editingId.trim() === '' ? t('vnc.vncaddflow.6155bc', undefined, '访问、操控与确认', this.i18nRevision) : t('vnc.vncaddflow.770dbb', undefined, '访问、操控与确认更新', this.i18nRevision);
  }

  private stepDetail(): string {
    if (this.step === 0) { return t('vnc.vncaddflow.530764', undefined, '先选择直连，或已保存的 VNC 网关', this.i18nRevision); }
    return t('vnc.vncaddflow.e75de5', undefined, '密码、TLS、控制与显示在一处确认；摘要不会显示密码', this.i18nRevision);
  }

  private endpointValid(): boolean {
    if (this.label.trim() === '') { this.errorText = t('vnc.vncaddflow.b23347', undefined, '请填写 VNC 主机名称', this.i18nRevision); return false; }
    if (this.endpointAddress().trim() === '') {
      this.errorText = this.transport === 'direct_tcp' ? t('vnc.vncaddflow.9ac298', undefined, '请填写服务器地址', this.i18nRevision) : t('vnc.vncaddflow.5f1804', undefined, '请填写 Repeater 目标 ID', this.i18nRevision);
      return false;
    }
    const port: number = Number(this.portText);
    if (!Number.isFinite(port) || port < 1 || port > 65535) {
      this.errorText = t('vnc.vncaddflow.8fce1d', undefined, 'VNC 端口必须在 1-65535 之间', this.i18nRevision);
      return false;
    }
    if (this.transport === 'ultravnc_repeater') {
      const gateway: VncGatewayView | undefined = this.selectedGateway();
      if (gateway === undefined || !this.gatewaySelectable(gateway)) {
        this.errorText = t('vnc.vncaddflow.87b192', undefined, '请选择一个已启用的 VNC 中继', this.i18nRevision);
        return false;
      }
      if (gateway.repeaterMode !== 'mode12') {
        this.errorText = t('vnc.vncaddflow.d3ee0a', undefined, '这个中继的模式暂不支持：目前只支持 UltraVNC 中继的 mode12', this.i18nRevision);
        return false;
      }
    }
    this.errorText = '';
    return true;
  }

  private buildValues(): VncHostValues | null {
    const initialHost: VncHostView | null = this.initialHost;
    const values: VncHostValues = {
      label: this.label.trim(),
      host: this.endpointAddress().trim(),
      port: Number(this.portText),
      username: this.username.trim(),
      gatewayId: this.transport === 'direct_tcp' ? '' : this.gatewayId.trim(),
      transport: this.transport,
      repeaterMode: this.repeaterMode,
      rememberPassword: this.rememberPassword,
      viewOnly: this.viewOnly,
      displayOverrideEnabled: this.displayOverrideEnabled,
      scalingMode: this.scalingMode,
      clipboardEnabled: this.clipboardEnabled,
      securityPolicy: this.securityPolicy,
      tls: this.tls,
      locked: initialHost === null ? false : initialHost.locked,
      lockType: initialHost === null ? 0 : initialHost.lockType,
      // The editor keeps the record's stored mode.
      connectionMode: initialHost !== null && initialHost.connectionMode === 'apple_hp' ? 'apple_hp' : 'standard',
      appleHevc444: initialHost !== null && initialHost.appleHevc444 === true,
      appleAudioMuted: initialHost !== null && initialHost.appleAudioMuted === true,
      appleFixedResolution: initialHost !== null && initialHost.appleFixedResolution === true
    };
    const errors: string[] = validateVncHost(values);
    if (errors.length > 0) { this.errorText = errors[0]; return null; }
    if (values.transport === 'direct_tcp') {
      values.host = canonicalVncNetworkHost(values.host, values.port);
    }
    // 仅加密 without TLS is allowed: the connection then accepts only RSA-AES with a trusted server key.
    return values;
  }

  private stepCount(): number { return VNC_HOST_ADD_STEP_COUNT; }

  private next(): void {
    this.errorText = '';
    if (this.step === 0 && !this.endpointValid()) { return; }
    this.changeStep(nextVncFlowStep(this.step, this.stepCount()), true);
  }

  /** Slides the next step in from the side it comes from (a plain cross-fade under reduced motion). */
  private changeStep(target: number, forward: boolean): void {
    if (target === this.step) { return; }
    this.stepForward = forward;
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), (): void => { this.step = target; });
  }

  private stepTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    const shift: number = this.stepForward ? VNC_STEP_SHIFT : -VNC_STEP_SHIFT;
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: shift })),
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -shift })));
  }

  private back(): void {
    this.errorText = '';
    if (this.step > 0) {
      this.changeStep(previousVncFlowStep(this.step, this.stepCount()), false);
    } else {
      this.onBackToProtocols();
    }
  }

  private dispatchSave(values: VncHostValues, password: string,
    connectNow: boolean, plainStorageConfirmed: boolean,
    passwordMutation: SecretEditMutationKind): void {
    if (this.securityPolicy === 'allow_plaintext') {
      const plaintext: AppConfirmOptions = {
        title: t('vnc.vncaddflow.7ac1d7', undefined, '确认允许 VNC 明文连接', this.i18nRevision),
        message: t('vnc.vncaddflow.da38ed', undefined, '该策略会允许不加密的 VNC 连接。请确认当前网络可信，并了解密码和屏幕内容可能被窃听。', this.i18nRevision),
        cancelLabel: t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision), confirmLabel: t('vnc.vncsettingssheet.706df2', undefined, '确认保存', this.i18nRevision), destructive: true
      };
      appConfirm(plaintext).then((confirmed: boolean): void => {
        if (confirmed) {
          this.onSave(values, password, connectNow, plainStorageConfirmed, passwordMutation);
        }
      });
      return;
    }
    this.onSave(values, password, connectNow, plainStorageConfirmed, passwordMutation);
  }

  private save(connectNow: boolean): void {
    if (this.passwordProjectionInvalidated) {
      this.errorText = t('vnc.vncaddflow.2ff8c3', undefined, '这台 VNC 主机的认证信息已变化', this.i18nRevision) +
        t('vnc.vncaddflow.af561a', undefined, '；请关闭后重新打开编辑面板再保存或连接', this.i18nRevision);
      return;
    }
    const values: VncHostValues | null = this.buildValues();
    if (values === null) { return; }
    const decision: VncSecretEditDecision = this.passwordDecision(values, connectNow);
    const password: string = decision.submissionValue;
    if (password.length > 0 && this.rememberPassword) {
      const crypto: DataCrypto = DataCrypto.getInstance();
      if (crypto.isSetupComplete() && !crypto.isReady()) {
        this.errorText = t('vnc.vncaddflow.5cb212', undefined, '应用加密已锁定；请先解锁，或关闭「记住密码」后保存', this.i18nRevision);
        void requestCryptoUnlock(this.getUIContext(), getContext(this) as common.Context, t('vnc.vncaddflow.e0422a', undefined, '解锁后可继续此操作。', this.i18nRevision));
        return;
      }
      if (!crypto.isSetupComplete()) {
        const unencrypted: AppConfirmOptions = {
          title: t('vnc.vncaddflow.045ce9', undefined, '确认保存未加密密码', this.i18nRevision),
          message: t('vnc.vncaddflow.cbd62d', undefined, '应用加密未启用。打开「记住密码」会把 VNC 密码以未加密形式保存到 VNC 数据中；也可以关闭此选项，仅在连接时临时输入。', this.i18nRevision),
          cancelLabel: t('vnc.vncaddflow.546ecc', undefined, '关闭记住密码', this.i18nRevision), confirmLabel: t('vnc.vncsettingssheet.706df2', undefined, '确认保存', this.i18nRevision), destructive: true
        };
        appConfirm(unencrypted).then((confirmed: boolean): void => {
          if (confirmed) {
            this.dispatchSave(values, password, connectNow, true,
              decision.storageMutation);
          }
        });
        return;
      }
    }
    this.dispatchSave(values, password, connectNow, false,
      decision.storageMutation);
  }

  private rememberPasswordDetail(): string {
    if (!this.rememberPassword) { return t('vnc.vncaddflow.f8bad2', undefined, '关闭后不保存密码；连接时可以临时输入', this.i18nRevision); }
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (crypto.isReady()) { return t('vnc.vncaddflow.4af3b5', undefined, '由应用加密保护，单独保存', this.i18nRevision); }
    if (crypto.isSetupComplete()) { return t('vnc.vncaddflow.63866d', undefined, '应用加密已锁定，解锁后才能保存；仍可临时连接', this.i18nRevision); }
    return t('vnc.vncaddflow.37bbf7', undefined, '应用加密未启用，保存前会单独确认未加密风险', this.i18nRevision);
  }

  private securityStorageHint(): string {
    if (this.password.length === 0 && this.passwordConfigured) {
      return this.rememberPassword
        ? (this.passwordHidden()
          ? t('vnc.vncaddflow.8bf413', undefined, '已保存密码（不回显）；留空会继续保留，输入新密码才会替换', this.i18nRevision)
          : t('vnc.vncaddflow.1e3e83', undefined, '已保存密码；不修改会保留，输入新密码会替换', this.i18nRevision))
        : t('vnc.vncaddflow.4d6d65', undefined, '已保存密码；关闭「记住密码」并保存会删除它', this.i18nRevision);
    }
    if (this.password.length === 0) { return t('vnc.vncaddflow.ff87b5', undefined, '未填写密码；连接时可按需输入', this.i18nRevision); }
    return this.rememberPassword ? t('vnc.vncaddflow.686651', undefined, '密码将按上方选项保存；不会出现在确认摘要', this.i18nRevision) :
      t('vnc.vncaddflow.f9bdef', undefined, '密码仅用于本次保存并连接；关闭后不会保留', this.i18nRevision);
  }


  private isNew(): boolean { return this.editingId.trim() === ''; }

  private flowTitle(): string {
    return this.isNew() ? t('vnc.vncaddflow.92251c', undefined, '添加 VNC 主机', this.i18nRevision) : t('vnc.vncaddflow.d7e869', undefined, '编辑 VNC 主机', this.i18nRevision);
  }

  /** Step 1's back returns to the protocol list (an edit opened elsewhere just leaves); later ones go one step back. */
  private backLabel(): string {
    if (this.step > 0) { return t('vnc.vncaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision); }
    return this.isNew() ? t('vnc.vncaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision);
  }

  private savedPasswordHelper(): string {
    return this.passwordConfigured && this.password.length === 0 && this.passwordHidden() ?
      t('vnc.vncaddflow.cf6d22', undefined, '已保存的密码不会显示。留空保存可保留现有密码；输入新密码会替换现有密码。', this.i18nRevision) : '';
  }

  private passwordPlaceholder(): string {
    return this.passwordConfigured && this.passwordHidden() ? t('vnc.vncaddflow.993fca', undefined, '已保存密码（不回显；留空保留）', this.i18nRevision) : t('vnc.vncaddflow.44622f', undefined, '留空表示连接时输入', this.i18nRevision);
  }

  private typePassword(value: string): void {
    this.password = value;
    this.passwordChanged = true;
    this.passwordFromStoredProjection = false;
  }

  private toggleScalingOverride(value: boolean): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.quick), (): void => { this.displayOverrideEnabled = value; });
  }

  @Builder private sectionTitle(title: string) {
    Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.semibold)
      .fontFamily(AppConfig.fontFamily).fontColor(this.pal().text).width('100%')
  }

  @Builder private caption(text: string) {
    Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
      .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
  }

  @Builder private fieldLabel(text: string) {
    Text(text).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
      .width('100%').accessibilityLevel('no')
  }

  /** Pick-one transport: a capsule slider, and the chosen option's explanation under it. */
  @Builder private transportChoice() {
    Column({ space: AppSpace.sm }) {
      this.fieldLabel(t('vnc.vncaddflow.999365', undefined, '连接方式', this.i18nRevision))
      SlidingSegment({ labels: VNC_TRANSPORT_LABELS.map((label: string): string => tr(label, this.i18nRevision)), selected: Math.max(0, VNC_TRANSPORTS.indexOf(this.transport)),
        tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('vnc.vncaddflow.999365', undefined, '连接方式', this.i18nRevision),
        onSelect: (index: number): void => { this.selectTransport(VNC_TRANSPORTS[index]); } })
      // Inline, not this.caption(): a by-value builder argument would keep the first option's line.
      Text(tr(VNC_TRANSPORT_CAPTIONS[Math.max(0, VNC_TRANSPORTS.indexOf(this.transport))], this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
        .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
    }.width('100%')
  }

  @Builder private securityPolicyChoice() {
    Column({ space: AppSpace.sm }) {
      this.fieldLabel(t('vnc.vncaddflow.7fb276', undefined, '安全策略', this.i18nRevision))
      SlidingSegment({ labels: VNC_SECURITY_POLICY_LABELS.map((label: string): string => tr(label, this.i18nRevision)),
        selected: Math.max(0, VNC_SECURITY_POLICIES.indexOf(this.securityPolicy)),
        tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('vnc.vncaddflow.7fb276', undefined, '安全策略', this.i18nRevision),
        onSelect: (index: number): void => { this.securityPolicy = VNC_SECURITY_POLICIES[index]; this.errorText = ''; } })
      if (this.securityPolicy === 'secure_only' && !this.tls) {
        Text(t('vnc.vncaddflow.f1a143', undefined, '未开启 TLS 时只接受 RSA-AES 加密（RealVNC、TigerVNC），首次连接需核对并信任服务器公钥；不加密的 VNC 密码认证会被拒绝。', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
          .transition(AppMotion.fadeTransition())
      }
      if (this.securityPolicy === 'allow_plaintext') {
        // The plaintext choice keeps its danger cue (it was a red button), now as a warning line under the slider.
        Row({ space: AppSpace.xs }) {
          SymbolGlyph($r('sys.symbol.exclamationmark_triangle')).fontSize(AppSize.iconXs)
            .fontColor([this.pal().danger]).accessibilityLevel('no')
          Text(t('vnc.vncaddflow.4f63f3', undefined, '该策略会允许不加密的 VNC 连接', this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().danger).layoutWeight(1)
        }.width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs }).alignItems(VerticalAlign.Top)
        .transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  @Builder private gatewayRow(gateway: VncGatewayView) {
    Row({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xxs }) {
        Text(gateway.label).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
        Text(gateway.host + ':' + gateway.port.toString() +
          (this.gatewaySelectable(gateway) ? ' · mode12' : t('vnc.vncaddflow.e87c6c', undefined, ' · 当前客户端不可用', this.i18nRevision)))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.gatewaySelectable(gateway) ? this.pal().text3 : this.pal().danger).width('100%')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      LiquidCheck({ on: this.gatewayId === gateway.id, round: true, color: appUiButtonFill(this.accentColor), passive: true })
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .backgroundColor(this.pressGatewayId === gateway.id ? this.pal().pressedOverlay :
      (this.hoverGatewayId === gateway.id ? this.pal().hoverOverlay : 'rgba(0,0,0,0)'))
    .opacity(this.gatewaySelectable(gateway) ? 1 : 0.65)
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(-AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(gateway.label + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + gateway.host + ':' + gateway.port.toString() +
      (this.gatewaySelectable(gateway) ? '' : t('vnc.vncaddflow.d4d61f', undefined, '，当前客户端不可用', this.i18nRevision)))
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.gatewayId === gateway.id)
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverGatewayId = gateway.id; }
      else if (this.hoverGatewayId === gateway.id) { this.hoverGatewayId = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressGatewayId = gateway.id; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressGatewayId = ''; }
    })
    .onClick((): void => { this.selectGateway(gateway); })
  }

  /** Saved gateways are a dynamic list, so they stay rows (radio semantics), not a slider. */
  @Builder private gatewayChoices() {
    if (this.gateways.length === 0) {
      AppBanner({ kind: AppBannerKind.WARNING, message: t('vnc.vncaddflow.29d95e', undefined, '还没有 VNC 网关，请先到「中继服务器」页添加。', this.i18nRevision),
        actionLabel: t('vnc.vncaddflow.00c166', undefined, '去添加 VNC 网关', this.i18nRevision), onAction: (): void => { this.onOpenSettings(); } })
    } else {
      AppGroup({ title: t('vnc.vncaddflow.1063a1', undefined, '选择 VNC 网关', this.i18nRevision) }) {
        ForEach(this.gateways, (gateway: VncGatewayView, index: number) => {
          if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
          this.gatewayRow(gateway)
        }, (gateway: VncGatewayView): string => gateway.id + ':' + gateway.updatedAt.toString() +
          (this.gatewayId === gateway.id ? ':on' : ''))
      }
    }
  }

  private forgetRsaAesPins(): void {
    const host: VncHostView | null = this.initialHost;
    if (host === null) { return; }
    const ask: AppConfirmOptions = {
      title: t('vnc.vncaddflow.060312', undefined, '忘记服务器公钥？', this.i18nRevision),
      message: t('vnc.vncaddflow.459f7d', undefined, '下次连接「', this.i18nRevision) + host.label + t('vnc.vncaddflow.2dd7b6', undefined, '」时会重新显示服务器的 RSA 公钥指纹，确认后才发送密码。', this.i18nRevision),
      cancelLabel: t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision), confirmLabel: t('vnc.vnccertificatetrustmanagersh.c1e9b4', undefined, '忘记', this.i18nRevision), destructive: true
    };
    appConfirm(ask).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      const cleared: boolean = forgetVncRsaAesPins(getContext(this) as common.Context, host.userId, host.id);
      if (cleared) {
        this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.rsaAesPinned = false; });
      }
      appToast(cleared ? t('vnc.vncaddflow.c35ab9', undefined, '已忘记，下次连接会重新核对公钥', this.i18nRevision) : t('vnc.vncaddflow.60798d', undefined, '忘记失败，请重试', this.i18nRevision),
        cleared ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    });
  }

  @Builder private rememberPasswordRow() {
    AppSettingsSwitchRow({ title: t('vnc.vncaddflow.c3ce92', undefined, '记住密码', this.i18nRevision), detail: this.rememberPasswordDetail(), isOn: this.rememberPassword,
      onChange: (value: boolean): void => { this.rememberPassword = value; } })
  }

  @Builder private endpointStep() {
    Column({ space: AppSpace.lg }) {
      this.transportChoice()
      AppFormField({ label: t('vnc.vncaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.label, placeholder: t('vnc.vncaddflow.5b428f', undefined, '例如：办公室 VNC', this.i18nRevision),
        onChange: (value: string): void => { this.label = value; } })
      AppFormField({ label: this.transport === 'direct_tcp' ? t('vnc.vncaddflow.2eb291', undefined, '服务器地址', this.i18nRevision) : 'Repeater target ID',
        value: this.endpointAddress(),
        placeholder: this.transport === 'direct_tcp' ? t('vnc.vncaddflow.a4dc93', undefined, 'IP 地址或域名', this.i18nRevision) : t('vnc.vncaddflow.3e7bb5', undefined, '例如：office-01', this.i18nRevision),
        onChange: (value: string): void => {
          if (this.transport === 'direct_tcp') { this.directAddress = value; }
          else { this.repeaterTargetId = value; }
        } })
      if (this.transport === 'direct_tcp') {
        Column({ space: AppSpace.lg }) {
          AppFormField({ label: t('vnc.vncaddflow.6cbb73', undefined, '端口', this.i18nRevision), value: this.portText, placeholder: '5900', inputType: InputType.Number,
            onChange: (value: string): void => { this.portText = value; } })
        }.width('100%').transition(AppMotion.fadeTransition())
      } else {
        Column({ space: AppSpace.lg }) {
          Row({ space: AppSpace.md }) {
            Column({ space: AppSpace.xxs }) {
              Text(t('vnc.vncaddflow.0bcda1', undefined, '网关端口', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
                .fontColor(this.pal().text2).width('100%')
              Text(this.selectedGateway() === undefined ? t('vnc.vncaddflow.bdf6ed', undefined, '请先选择网关', this.i18nRevision) :
                (this.selectedGateway() as VncGatewayView).host + ':' +
                (this.selectedGateway() as VncGatewayView).port.toString() + t('vnc.vncaddflow.b9c665', undefined, '（在「中继服务器」页修改）', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
                .width('100%')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
              .accessibilityLevel('no')
          }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
          .accessibilityGroup(true)
          this.gatewayChoices()
          this.caption(t('vnc.vncaddflow.38dec0', undefined, 'mode12 是查看端配对方式；mode2 由服务端监听，本应用不提供。', this.i18nRevision))
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  @Builder private securityStep() {
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('vnc.vncaddflow.d0d5b3', undefined, '用户名（可选，Mac 或 RealVNC 系统账户登录）', this.i18nRevision), value: this.username,
        placeholder: t('vnc.vncaddflow.4b9712', undefined, '留空则使用 VNC 密码认证', this.i18nRevision),
        onChange: (value: string): void => { this.username = value; } })
      AppFormField({ label: this.username.trim() !== '' ? t('vnc.vncaddflow.06db9b', undefined, '账户密码或 VNC 密码（可选）', this.i18nRevision) : t('vnc.vncaddflow.89f35d', undefined, 'VNC 密码（可选）', this.i18nRevision),
        value: this.password, placeholder: this.passwordPlaceholder(), helper: this.savedPasswordHelper(),
        secure: true, onChange: (value: string): void => { this.typePassword(value); } })
      AppGroup() {
        this.rememberPasswordRow()
        AppGroupDivider({ pal: this.pal() })
        AppSettingsSwitchRow({ title: 'TLS', isOn: this.tls,
          onChange: (value: boolean): void => { this.tls = value; } })
      }
      this.securityPolicyChoice()
      this.caption(t('vnc.vncaddflow.479f34', undefined, '密码单独加密保存，只用于这台 VNC 主机。填写用户名时，密码为该账户的登录密码；', this.i18nRevision) +
        t('vnc.vncaddflow.2e3f9f', undefined, '未填写时，请使用 Mac「屏幕共享」或 VNC Server 中设置的 VNC 密码。RealVNC 等支持 RSA-AES 的服务器会自动加密，', this.i18nRevision) +
        t('vnc.vncaddflow.0ab79f', undefined, '首次连接会请你核对服务器公钥。', this.i18nRevision))
      if (this.initialHost !== null && this.rsaAesPinned) {
        AppGroup() {
          Row({ space: AppSpace.lg }) {
            Column({ space: AppSpace.xxs }) {
              Text(t('vnc.vncaddflow.1f08b4', undefined, '已信任的服务器公钥', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
                .fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
              Text(t('vnc.vncaddflow.f7066f', undefined, '重装或重置 VNC Server 后，可以忘记旧公钥；下次连接会重新让你核对', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
                .width('100%')
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            AppButton({ label: t('vnc.vncaddflow.7a59f8', undefined, '忘记公钥', this.i18nRevision), kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.forgetRsaAesPins(); } })
          }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
          .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
        }
      }
    }.width('100%')
  }

  @Builder private scalingOverrideRow() {
    AppSettingsSwitchRow({ title: t('vnc.vncaddflow.16f419', undefined, '此主机单独设置缩放', this.i18nRevision),
      detail: (this.displayOverrideEnabled ? t('vnc.vncaddflow.f72668', undefined, '覆盖 VNC 全局显示设置', this.i18nRevision) : t('vnc.vncaddflow.55d1d6', undefined, '跟随 VNC 全局显示设置', this.i18nRevision)),
      isOn: this.displayOverrideEnabled,
      onChange: (value: boolean): void => { this.toggleScalingOverride(value); } })
  }

  /** The scaling slider fades in once the host has its own scaling. */
  @Builder private scalingModeChoice() {
    if (this.displayOverrideEnabled) {
      Column({ space: AppSpace.sm }) {
        this.fieldLabel(t('vnc.vncaddflow.052948', undefined, '缩放模式', this.i18nRevision))
        SlidingSegment({ labels: VNC_SCALING_MODE_LABELS.map((label: string): string => tr(label, this.i18nRevision)),
          selected: Math.max(0, VNC_SCALING_MODES.indexOf(this.scalingMode)),
          tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('vnc.vncaddflow.052948', undefined, '缩放模式', this.i18nRevision),
          onSelect: (index: number): void => { this.scalingMode = VNC_SCALING_MODES[index]; } })
      }.width('100%').transition(AppMotion.fadeTransition())
    }
  }

  @Builder private viewOnlyRow() {
    AppSettingsSwitchRow({ title: t('vnc.vncaddflow.a254ce', undefined, '只读模式', this.i18nRevision),
      detail: this.viewOnly ? t('vnc.vncaddflow.a5d8f7', undefined, '当前禁止远端键盘和鼠标输入', this.i18nRevision) : t('vnc.vncaddflow.b6e68b', undefined, '当前允许远端键盘和鼠标输入', this.i18nRevision), isOn: this.viewOnly,
      onChange: (value: boolean): void => { this.viewOnly = value; } })
  }

  @Builder private displayStep() {
    Column({ space: AppSpace.lg }) {
      AppGroup() {
        this.viewOnlyRow()
        AppGroupDivider({ pal: this.pal() })
        this.scalingOverrideRow()
        AppGroupDivider({ pal: this.pal() })
        AppSettingsSwitchRow({ title: t('vnc.vncsettingssheet.3ab743', undefined, '文本剪贴板', this.i18nRevision), detail: t('vnc.vncaddflow.8944ab', undefined, '默认关闭，需服务器支持 RFB 剪贴板能力', this.i18nRevision),
          isOn: this.clipboardEnabled, onChange: (value: boolean): void => { this.clipboardEnabled = value; } })
      }
      this.scalingModeChoice()
    }.width('100%')
  }

  // A single object literal keeps state-backed values reactive in @Builder.
  // Multiple primitive arguments freeze the first security/control summary.
  @Builder private reviewRow(params: VncSummaryRowProps) {
    Row({ space: AppSpace.md }) {
      Text(params.label).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text3).width(VNC_REVIEW_LABEL_WIDTH)
      Text(params.value).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text)
        .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').alignItems(VerticalAlign.Top)
    .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.sm, bottom: AppSpace.sm })
    .accessibilityGroup(true)
  }

  @Builder private reviewStep() {
    AppGroup({ footer: this.securityStorageHint() }) {
      Column() {
        this.reviewRow({ label: t('vnc.vncaddflow.999365', undefined, '连接方式', this.i18nRevision), value:
          this.transport === 'direct_tcp' ? t('vnc.vncdiagnosticshud.a1f653', undefined, 'TCP 直连', this.i18nRevision) : t('vnc.vncaddflow.87653c', undefined, 'UltraVNC 中继', this.i18nRevision) })
        this.reviewRow({ label: t('vnc.vncaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.label.trim() })
        if (this.transport === 'direct_tcp') {
          this.reviewRow({ label: t('vnc.vncaddflow.30d94c', undefined, '服务器', this.i18nRevision), value: this.redactedValue(this.endpointAddress()) })
          this.reviewRow({ label: t('vnc.vncaddflow.6cbb73', undefined, '端口', this.i18nRevision), value: this.portText })
        } else {
          this.reviewRow({ label: t('vnc.vncaddflow.86ab11', undefined, '网关', this.i18nRevision), value: this.selectedGateway() === undefined ? t('vnc.vncaddflow.53e2db', undefined, '未选择', this.i18nRevision) :
            (this.selectedGateway() as VncGatewayView).label })
          this.reviewRow({ label: t('vnc.vncaddflow.d66031', undefined, '网关地址', this.i18nRevision), value: this.selectedGateway() === undefined ? t('vnc.vncaddflow.53e2db', undefined, '未选择', this.i18nRevision) :
            this.redactedValue((this.selectedGateway() as VncGatewayView).host) + ':' + this.portText })
          this.reviewRow({ label: t('vnc.vncaddflow.7c727b', undefined, '目标 ID', this.i18nRevision), value: this.redactedValue(this.endpointAddress()) })
        }
        if (this.username.trim() !== '') {
          this.reviewRow({ label: t('vnc.vncaddflow.e92e8f', undefined, '登录方式', this.i18nRevision), value: t('vnc.vncaddflow.bb08e4', undefined, 'Mac 账户 · ', this.i18nRevision) + this.redactedValue(this.username.trim()) })
        }
        {
          this.reviewRow({ label: t('vnc.vncaddflow.8e662a', undefined, '安全', this.i18nRevision), value: (this.tls ? t('vnc.vncaddflow.9421c0', undefined, 'TLS 加密', this.i18nRevision) : this.securityPolicy === 'secure_only' ?
            t('vnc.vncaddflow.1d3c2e', undefined, '需 RSA-AES 加密', this.i18nRevision) : t('vnc.vncaddflow.c326e9', undefined, '不加密', this.i18nRevision)) + t('vnc.vncaddflow.ead958', undefined, ' · 策略：', this.i18nRevision) + vncSecurityPolicyLabel(this.securityPolicy) })
          this.reviewRow({ label: t('vnc.vncaddflow.1b2c73', undefined, '交互', this.i18nRevision), value: (this.viewOnly ? t('vnc.vncsessiontoolbar.ffc1d0', undefined, '只读', this.i18nRevision) : t('vnc.vncaddflow.458078', undefined, '可控制', this.i18nRevision)) + ' · ' +
            (this.displayOverrideEnabled ? vncScalingModeLabel(this.scalingMode) : t('vnc.vncaddflow.246e68', undefined, '跟随全局显示', this.i18nRevision)) +
            (this.clipboardEnabled ? t('vnc.vncaddflow.1c291c', undefined, ' · 剪贴板', this.i18nRevision) : t('vnc.vncaddflow.daa803', undefined, ' · 无剪贴板', this.i18nRevision)) })
        }
      }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
    }
  }

  /** The last step: access (standard flow), display and the summary, each a titled section. */
  @Builder private finalStep() {
    Column({ space: AppSpace.sectionGap }) {
      this.sectionTitle(t('vnc.vncaddflow.fa7dc7', undefined, '认证与安全', this.i18nRevision))
      this.securityStep()
      this.sectionTitle(t('vnc.vncaddflow.5b2a91', undefined, '显示与交互', this.i18nRevision))
      this.displayStep()
      this.sectionTitle(t('vnc.vncaddflow.d43e26', undefined, '连接摘要', this.i18nRevision))
      this.reviewStep()
    }.width('100%')
  }

  /** The step's main action is a full-width primary button; going back and saving without connecting sit beside it. */
  @Builder private actionBar() {
    Column({ space: AppSpace.md }) {
      // The error sits with the buttons, so it is in view while the middle scrolls.
      if (this.errorText !== '') {
        Column() {
          AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
        }.width('100%').margin({ bottom: AppSpace.xs }).transition(AppMotion.fadeTransition())
      }
      if (this.step < this.stepCount() - 1) {
        Row({ space: AppSpace.md }) {
          AppButton({ label: this.step === 0 ? (this.isNew() ? t('vnc.vncaddflow.1dc375', undefined, '返回协议', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision)) : t('vnc.vncaddflow.75ef12', undefined, '上一步', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.back(); } }).layoutWeight(1)
          AppButton({ label: t('vnc.vncaddflow.ea0ef2', undefined, '下一步', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.next(); } }).layoutWeight(2)
        }.width('100%')
      } else {
        AppButton({ label: this.isNew() ? t('vnc.vncaddflow.47f418', undefined, '保存并连接', this.i18nRevision) : t('vnc.vncaddflow.a1d432', undefined, '更新并连接', this.i18nRevision), kind: AppButtonKind.PRIMARY,
          buttonSize: AppButtonSize.LG, stretch: true, onTap: (): void => { this.save(true); } }).width('100%')
        Row({ space: AppSpace.md }) {
          AppButton({ label: t('vnc.vncaddflow.75ef12', undefined, '上一步', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
            onTap: (): void => { this.back(); } }).layoutWeight(1)
          AppButton({ label: this.isNew() ? t('vnc.vncsettingssheet.fadf24', undefined, '保存', this.i18nRevision) : t('vnc.vncaddflow.d9db02', undefined, '更新', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
            onTap: (): void => { this.save(false); } }).layoutWeight(1)
        }.width('100%')
      }
    }.width('100%')
  }

  @Builder private flowBody() {
    Column({ space: AppSpace.lg }) {
      Text(this.stepDetail()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().text2).width('100%')
      // The steps share one slot, so the outgoing step slides out over the incoming one.
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.step === 0) {
          Column() {
            this.endpointStep()
          }.width('100%').transition(this.stepTransition())
        } else {
          Column() {
            this.finalStep()
          }.width('100%').transition(this.stepTransition())
        }
      }.width('100%')
    }.width('100%')
  }

  /** Header and action bar sit outside the scroll; the middle takes what the window leaves (a short step fits). */
  private bodyMaxHeight(): number {
    return resolveHostAddBodyMaxHeight(this.windowHeightVp, this.headerHeightVp + this.footerHeightVp);
  }

  build() {
    Column() {
      Column() {
        HostAddHeader({ title: this.flowTitle(), step: this.step + 1, steps: this.stepCount(),
          stepName: this.stepTitle(), backLabel: this.backLabel(),
          onBack: (): void => { this.back(); }, onClose: (): void => { this.onClose(); } })
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.xl })
      .onAreaChange((_old: Area, area: Area): void => { this.headerHeightVp = Number(area.height); })
      if (this.fitContent) {
        // The host-add sheet sizes to its content (FIT_CONTENT): a short step fits; a tall one scrolls in the middle
        // within the window's share, so the header and the action bar stay put. No layoutWeight here: in a
        // FIT_CONTENT sheet it would collapse the body. bindSheet still lifts the whole tree above the keyboard.
        Scroll() {
          Column() {
            this.flowBody()
          }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
        }
        .width('100%').align(Alignment.Top)
        .constraintSize({ maxHeight: this.bodyMaxHeight() })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        Column() {
          this.actionBar()
        }.width('100%')
        .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.xl, bottom: AppSpace.xl })
        .onAreaChange((_old: Area, area: Area): void => { this.footerHeightVp = Number(area.height); })
      } else {
        // VNC settings hosts it in a bounded sheet: the body scrolls, the action bar stays reachable.
        Scroll() {
          Column() {
            this.flowBody()
          }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xl })
        }
        .layoutWeight(1).width('100%').align(Alignment.Top)
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
        Column() {
          Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider)
          Column() {
            this.actionBar()
          }.width('100%')
          .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.lg, bottom: AppSpace.md })
        }
        .width('100%').safeAreaPadding({ bottom: VNC_FOOTER_SAFE_PADDING }).backgroundColor(this.pal().card)
      }
    }
    .width('100%')
    .height(this.fitContent ? 'auto' : '100%')
    .constraintSize({ maxWidth: VNC_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
  }
}
