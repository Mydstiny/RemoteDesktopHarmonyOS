import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import {
  appUiAccentTextOnSurface, appUiButtonFill, appUiLayer, appUiTint
} from '../../common/AppUiColorPolicy';
import { MoonlightAddress } from '../../model/MoonlightModels';
import {
  advanceMoonlightHostAddStep,
  beginMoonlightHostAddDiscovery,
  applyMoonlightHostAddVerification,
  backMoonlightHostAddStep,
  beginMoonlightHostAddOperation,
  cancelMoonlightHostAddDiscovery,
  cancelMoonlightHostAddOperation,
  cloneMoonlightHostAddVerification,
  cloneMoonlightHostAddState,
  committedMoonlightHostAddId,
  completeMoonlightHostAddCatalog,
  completeMoonlightHostAddPairing,
  completeMoonlightHostAddSave,
  completeMoonlightHostAddTrust,
  createMoonlightHostAddState,
  expireMoonlightHostAddPairingPin,
  failMoonlightHostAddTrust,
  moonlightHostAddDraftIsDirty,
  moonlightHostAddDiscoveryIsCurrent,
  moonlightHostAddOperationIsCurrent,
  moonlightHostAddPinDigits,
  moonlightHostAddSaveCanBegin,
  MoonlightHostAddBeginResult,
  MoonlightHostAddCandidate,
  MoonlightHostAddCatalogSummary,
  MoonlightHostAddDiscoveryBeginResult,
  MoonlightHostAddDiscoveryKey,
  MoonlightHostAddOperationKey,
  MoonlightHostAddState,
  MoonlightHostAddTransitionResult,
  MoonlightHostAddVerification,
  parseMoonlightHostAddAddress,
  selectMoonlightHostAddCandidate,
  setMoonlightHostAddDisplayName,
  setMoonlightHostAddPairingPin,
  updateMoonlightHostAddManualAddress
} from '../../services/MoonlightHostAddFlowPolicy';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppFormField } from '../ui/AppFormField';
import { AppToastKind, appConfirm, appToast } from '../ui/AppFeedback';
import { HostAddHeader } from './HostAddHeader';
import { HostAddWindowHeight } from './HostAddWindowHeight';
import { resolveHostAddBodyMaxHeight } from '../../services/HostAddSheetLayoutPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** One countdown tick; the PIN's progress line glides over the same time. */
const PAIRING_TICK_MS: number = 1000;
/** The countdown turns to the warning colour for its last seconds. */
const PAIRING_LOW_SECONDS: number = 10;
/** One breath of the ring around the PIN while the host has not answered. */
const PIN_PULSE_MS: number = 1200;
/** The ring's alpha (two hex digits) at the two ends of a breath. */
const PIN_RING_BRIGHT: string = '8C';
const PIN_RING_DIM: string = '1F';

/** A new step slides in from the side and fades up; the old one goes at once, so the two never stack. */
function hostAddStepTransition(): TransitionEffect {
  if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: AppMotion.standard, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ x: AppSpace.xxxl }).animation({ curve: AppMotion.springStandard() })),
    TransitionEffect.OPACITY.animation({ duration: 0 })
  );
}

export interface MoonlightPairingPreparation {
  ok: boolean;
  pin: string;
  expiresAt: number;
  errorText: string;
}

export interface MoonlightPairingCompletion {
  paired: boolean;
  errorText: string;
  certificateSha256?: string;
}

export interface MoonlightLocalSaveResult {
  localCommitted: boolean;
  hostId: string;
  errorText: string;
  commitState: 'committed' | 'not_committed' | 'partial' | 'uncertain';
}

function unavailablePairingPreparation(): Promise<MoonlightPairingPreparation> {
  const result: MoonlightPairingPreparation = {
    ok: false,
    pin: '',
    expiresAt: 0,
    errorText: t('moonlight.moonlighthostaddflow.eafb79', undefined, 'Moonlight 主机控制能力尚未开放')
  };
  return Promise.resolve(result);
}

function unavailablePairingCompletion(
  _pin: string,
  _key: MoonlightHostAddOperationKey
): Promise<MoonlightPairingCompletion> {
  const result: MoonlightPairingCompletion = {
    paired: false,
    errorText: t('moonlight.moonlighthostaddflow.eafb79', undefined, 'Moonlight 主机控制能力尚未开放')
  };
  return Promise.resolve(result);
}

function unavailableCatalog(): Promise<MoonlightHostAddCatalogSummary> {
  const result: MoonlightHostAddCatalogSummary = {
    appCount: 0,
    titles: [],
    stale: false,
    errorText: t('moonlight.moonlighthostaddflow.6a3606', undefined, '应用目录将在主机控制能力开放后加载')
  };
  return Promise.resolve(result);
}

function unavailableLocalSave(): Promise<MoonlightLocalSaveResult> {
  const result: MoonlightLocalSaveResult = {
    localCommitted: false,
    hostId: '',
    errorText: t('moonlight.moonlighthostaddflow.af9f6a', undefined, '这里暂时不能保存主机'),
    commitState: 'not_committed'
  };
  return Promise.resolve(result);
}

/** By-reference builder argument, so a summary line follows the state it is built from. */
interface InfoRowArgs { label: string; value: string; valueColor: string }

@Component
export struct MoonlightHostAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @Prop ownerToken: number = 0;
  @Prop candidates: MoonlightHostAddCandidate[] = [];
  @Prop discoveryRunning: boolean = false;
  @Prop discoveryResultOwnerToken: number = 0;
  @Prop discoveryResultGeneration: number = 0;
  @Prop initialDiscoveryEnabled: boolean = true;
  onBackToProtocols: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened (the page asks before throwing it away). */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onStartDiscovery: (key: MoonlightHostAddDiscoveryKey) => void =
    (_key: MoonlightHostAddDiscoveryKey): void => {};
  onPauseDiscovery: (key: MoonlightHostAddDiscoveryKey) => void =
    (_key: MoonlightHostAddDiscoveryKey): void => {};
  onCancelOwner: (ownerToken: number) => void = (_ownerToken: number): void => {};
  onVerify: (
    address: MoonlightAddress,
    selectedServerUuid: string,
    candidateAddresses: MoonlightAddress[],
    key: MoonlightHostAddOperationKey
  ) => Promise<MoonlightHostAddVerification | null> = (
    _address: MoonlightAddress,
    _selectedServerUuid: string,
    _candidateAddresses: MoonlightAddress[],
    _key: MoonlightHostAddOperationKey
  ): Promise<MoonlightHostAddVerification | null> => Promise.resolve(null);
  onPreparePairing: (
    key: MoonlightHostAddOperationKey
  ) => Promise<MoonlightPairingPreparation> = (
    _key: MoonlightHostAddOperationKey
  ): Promise<MoonlightPairingPreparation> => unavailablePairingPreparation();
  onAwaitPairing: (
    pin: string,
    key: MoonlightHostAddOperationKey
  ) => Promise<MoonlightPairingCompletion> = unavailablePairingCompletion;
  onCommitTrust: (
    accepted: boolean,
    key: MoonlightHostAddOperationKey
  ) => Promise<boolean> = (
    _accepted: boolean,
    _key: MoonlightHostAddOperationKey
  ): Promise<boolean> => Promise.resolve(false);
  onLoadCatalog: (
    key: MoonlightHostAddOperationKey
  ) => Promise<MoonlightHostAddCatalogSummary> = (
    _key: MoonlightHostAddOperationKey
  ): Promise<MoonlightHostAddCatalogSummary> => unavailableCatalog();
  onSaveLocal: (
    state: MoonlightHostAddState,
    openCatalog: boolean,
    key: MoonlightHostAddOperationKey
  ) => Promise<MoonlightLocalSaveResult> = (
    _state: MoonlightHostAddState,
    _openCatalog: boolean,
    _key: MoonlightHostAddOperationKey
  ): Promise<MoonlightLocalSaveResult> => unavailableLocalSave();
  onOpenExistingHost: (hostId: string, ownerToken: number) => void = (
    _hostId: string, _ownerToken: number
  ): void => {};
  onSaved: (hostId: string, openCatalog: boolean, ownerToken: number) => void = (
    _hostId: string,
    _openCatalog: boolean,
    _ownerToken: number
  ): void => {};
  onDiscardTemporaryState: () => Promise<void> = (): Promise<void> => Promise.resolve();

  @State @Watch('reportDirty') flow: MoonlightHostAddState = createMoonlightHostAddState(0);
  private draftDirty: boolean = false;
  @State showAdvancedPort: boolean = false;
  @State pairingNowMs: number = 0;
  /** When the current PIN was shown, so the progress line knows its full length. */
  @State pairingStartedMs: number = 0;
  @State pinPulse: boolean = false;
  @State hoverCandidate: string = '';
  @State pressCandidate: string = '';
  /** The 保留当前添加进度？ dialog is up (a second back does not open another). */
  private discardAsking: boolean = false;
  private pairingCountdownTimer: number = -1;
  /** Pinned header: the window height and the measured header bound the scrolling steps. */
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();

  aboutToAppear(): void {
    this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
    this.flow = createMoonlightHostAddState(this.ownerToken);
    if (this.initialDiscoveryEnabled) {
      this.startDiscovery();
    } else {
      const next: MoonlightHostAddState = cloneMoonlightHostAddState(this.flow);
      next.mode = 'manual';
      this.flow = next;
    }
  }

  aboutToDisappear(): void {
    this.windowHeight.stop();
    this.pauseDiscovery();
    this.cancelActiveOperation();
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private withError(message: string): void {
    this.cancelActiveOperation();
    const next: MoonlightHostAddState = cloneMoonlightHostAddState(this.flow);
    next.errorText = message;
    this.flow = next;
  }

  private currentDiscoveryKey(): MoonlightHostAddDiscoveryKey {
    const key = new MoonlightHostAddDiscoveryKey();
    key.ownerToken = this.flow.ownerToken;
    key.generation = this.flow.discoveryGeneration;
    return key;
  }

  private discoveryPayloadIsCurrent(): boolean {
    const key: MoonlightHostAddDiscoveryKey = this.currentDiscoveryKey();
    return moonlightHostAddDiscoveryIsCurrent(this.flow, key) &&
      this.discoveryResultOwnerToken === key.ownerToken &&
      this.discoveryResultGeneration === key.generation;
  }

  private visibleCandidates(): MoonlightHostAddCandidate[] {
    return this.discoveryPayloadIsCurrent() ? this.candidates : [];
  }

  private discoveryIsRunning(): boolean {
    return this.discoveryPayloadIsCurrent() && this.discoveryRunning;
  }

  /** The same rule as the in-flow 保留当前添加进度？ question. */
  private reportDirty(): void {
    const dirty: boolean = moonlightHostAddDraftIsDirty(this.flow);
    if (dirty !== this.draftDirty) {
      this.draftDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  private pauseDiscovery(): void {
    if (!this.flow.discoveryActive) { return; }
    const key: MoonlightHostAddDiscoveryKey = this.currentDiscoveryKey();
    this.flow = cancelMoonlightHostAddDiscovery(this.flow);
    this.onPauseDiscovery(key);
  }

  private startDiscovery(): void {
    this.pauseDiscovery();
    const begin: MoonlightHostAddDiscoveryBeginResult =
      beginMoonlightHostAddDiscovery(this.flow);
    this.flow = begin.state;
    this.onStartDiscovery(begin.key);
  }

  private cancelActiveOperation(): void {
    this.stopPairingCountdown();
    if (this.flow.activeOperation !== 'none' && this.flow.ownerToken > 0) {
      this.onCancelOwner(this.flow.ownerToken);
    }
    this.flow = cancelMoonlightHostAddOperation(this.flow);
  }

  private stopPairingCountdown(): void {
    if (this.pairingCountdownTimer !== -1) {
      clearInterval(this.pairingCountdownTimer);
      this.pairingCountdownTimer = -1;
    }
  }

  private startPairingCountdown(): void {
    this.stopPairingCountdown();
    this.pairingNowMs = Date.now();
    this.pairingStartedMs = this.pairingNowMs;
    this.pairingCountdownTimer = setInterval((): void => {
      const nowMs: number = Date.now();
      const previousPin: string = this.flow.pairingPin;
      const next: MoonlightHostAddState =
        expireMoonlightHostAddPairingPin(this.flow, nowMs);
      this.pairingNowMs = nowMs;
      this.flow = next;
      if (previousPin !== '' && next.pairingPin === '') {
        this.stopPairingCountdown();
      }
    }, PAIRING_TICK_MS);
  }

  private pairingSecondsRemaining(): number {
    if (this.flow.pairingPin === '' || this.flow.pairingPinExpiresAt <= this.pairingNowMs) {
      return 0;
    }
    return Math.ceil((this.flow.pairingPinExpiresAt - this.pairingNowMs) / 1000);
  }

  private stepName(): string {
    if (this.flow.step === 1) { return t('moonlight.moonlighthostaddflow.ac3536', undefined, '查找主机', this.i18nRevision); }
    if (this.flow.step === 2) { return t('moonlight.moonlighthostaddflow.92b390', undefined, '验证主机', this.i18nRevision); }
    if (this.flow.step === 3) { return t('moonlight.moonlighthostaddflow.8ca705', undefined, '配对与信任', this.i18nRevision); }
    return t('moonlight.moonlighthostaddflow.33246f', undefined, '完成', this.i18nRevision);
  }

  private requestBack(): void {
    if (this.flow.step > 1) {
      this.cancelActiveOperation();
      this.flow = backMoonlightHostAddStep(this.flow);
      return;
    }
    if (moonlightHostAddDraftIsDirty(this.flow)) {
      void this.confirmDiscard();
      return;
    }
    this.pauseDiscovery();
    this.onBackToProtocols();
  }

  /** Back from step 1 with something entered: ask; only 丢弃草稿 throws it away (继续添加, back, outside keep it). */
  private async confirmDiscard(): Promise<void> {
    if (this.discardAsking) { return; }
    this.discardAsking = true;
    const discard: boolean = await appConfirm({
      title: t('moonlight.moonlighthostaddflow.a16c47', undefined, '保留当前添加进度？', this.i18nRevision),
      message: t('moonlight.moonlighthostaddflow.d7c4f4', undefined, '手动地址、已选主机或临时配对身份尚未完成保存。', this.i18nRevision),
      confirmLabel: t('moonlight.moonlighthostaddflow.4d4e51', undefined, '放弃草稿', this.i18nRevision),
      cancelLabel: t('moonlight.moonlighthostaddflow.edb04d', undefined, '继续添加', this.i18nRevision),
      destructive: true
    });
    this.discardAsking = false;
    if (discard) { await this.discardAndBack(); }
  }

  private async discardAndBack(): Promise<void> {
    this.pauseDiscovery();
    this.cancelActiveOperation();
    try {
      await this.onDiscardTemporaryState();
    } catch (_error) {
      // The native path revokes local trust before attempting remote cleanup.
      // Navigation may continue even when Sunshine cannot confirm /unpair.
    }
    this.onBackToProtocols();
  }

  private selectedCandidate(): MoonlightHostAddCandidate | null {
    const candidates: MoonlightHostAddCandidate[] = this.visibleCandidates();
    for (let index = 0; index < candidates.length; index++) {
      if (candidates[index].serverUuid === this.flow.selectedServerUuid) {
        return candidates[index];
      }
    }
    return null;
  }

  private canVerifyHost(): boolean {
    if (this.flow.activeOperation !== 'none') { return false; }
    if (this.flow.mode === 'automatic') { return this.selectedCandidate() !== null; }
    return parseMoonlightHostAddAddress(
      this.flow.manualAddressText, this.flow.manualPortText).ok;
  }

  private async verifyHost(): Promise<void> {
    let address: MoonlightAddress;
    let serverUuid: string = '';
    let candidateAddresses: MoonlightAddress[] = [];
    if (this.flow.mode === 'automatic') {
      const candidate: MoonlightHostAddCandidate | null = this.selectedCandidate();
      if (candidate === null) { this.withError(t('moonlight.moonlighthostaddflow.4cb4f1', undefined, '请选择一台已发现的主机', this.i18nRevision)); return; }
      address = candidate.address;
      serverUuid = candidate.serverUuid;
      candidateAddresses = candidate.addresses === undefined ?
        [candidate.address] : candidate.addresses;
    } else {
      const parsed = parseMoonlightHostAddAddress(
        this.flow.manualAddressText, this.flow.manualPortText);
      if (!parsed.ok) { this.withError(parsed.errorText); return; }
      address = parsed.address;
      candidateAddresses = [parsed.address];
    }
    this.pauseDiscovery();
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'verify');
    this.flow = begin.state;
    try {
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      const result: MoonlightHostAddVerification | null =
        await this.onVerify(address, serverUuid, candidateAddresses, begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      if (result === null) {
        this.withError(t('moonlight.moonlighthostaddflow.252342', undefined, '无法验证主机，请检查 Sunshine、地址与网络后重试', this.i18nRevision));
        return;
      }
      this.flow = applyMoonlightHostAddVerification(this.flow, begin.key, result);
    } catch (_error) {
      if (moonlightHostAddOperationIsCurrent(this.flow, begin.key)) {
        this.withError(t('moonlight.moonlighthostaddflow.534813', undefined, '无法验证主机，请检查 Sunshine 和网络后重试', this.i18nRevision));
      }
    }
  }

  private continueFromVerification(): void {
    const transition: MoonlightHostAddTransitionResult =
      advanceMoonlightHostAddStep(this.flow);
    this.flow = transition.state;
  }

  private async startPairing(): Promise<void> {
    if (this.flow.activeOperation !== 'none') {
      this.cancelActiveOperation();
    }
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'pair');
    this.flow = begin.state;
    try {
      const preparation: MoonlightPairingPreparation =
        await this.onPreparePairing(begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      if (!preparation.ok) {
        this.withError(preparation.errorText === '' ? t('moonlight.moonlighthostaddflow.d7206d', undefined, '无法生成配对码', this.i18nRevision) : preparation.errorText);
        return;
      }
      this.flow = setMoonlightHostAddPairingPin(
        this.flow, begin.key, preparation.pin, preparation.expiresAt, Date.now());
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key) ||
          this.flow.pairingPin === '') {
        this.withError(t('moonlight.moonlighthostaddflow.beb63f', undefined, '配对码无效，请重新生成', this.i18nRevision));
        return;
      }
      this.startPairingCountdown();
      const completion: MoonlightPairingCompletion =
        await this.onAwaitPairing(preparation.pin, begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      this.stopPairingCountdown();
      if (completion.paired && completion.certificateSha256 !== undefined &&
          /^[0-9a-fA-F]{64}$/.test(completion.certificateSha256) &&
          this.flow.verification !== null) {
        const withFingerprint: MoonlightHostAddState = cloneMoonlightHostAddState(this.flow);
        const pairedVerification: MoonlightHostAddVerification =
          cloneMoonlightHostAddVerification(this.flow.verification);
        pairedVerification.fingerprintSha256 = completion.certificateSha256;
        withFingerprint.verification = pairedVerification;
        this.flow = withFingerprint;
      }
      this.flow = completeMoonlightHostAddPairing(
        this.flow, begin.key, completion.paired, completion.errorText);
    } catch (_error) {
      if (moonlightHostAddOperationIsCurrent(this.flow, begin.key)) {
        this.withError(t('moonlight.moonlighthostaddflow.d85797', undefined, '配对连接已中断，请重新生成配对码', this.i18nRevision));
      }
    }
  }

  private async trustAndContinue(): Promise<void> {
    if (!this.flow.paired) { this.withError(t('moonlight.moonlighthostaddflow.67aabf', undefined, '请先完成主机配对', this.i18nRevision)); return; }
    if (this.flow.trustState === 'changed') {
      this.withError(t('moonlight.moonlighthostaddflow.224371', undefined, '主机证书已变化，请返回并重新验证', this.i18nRevision));
      return;
    }
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'trust');
    this.flow = begin.state;
    try {
      const committed: boolean = await this.onCommitTrust(true, begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      if (!committed) {
        this.flow = failMoonlightHostAddTrust(this.flow, begin.key);
        return;
      }
      this.flow = completeMoonlightHostAddTrust(this.flow, begin.key, true);
      const transition: MoonlightHostAddTransitionResult =
        advanceMoonlightHostAddStep(this.flow);
      this.flow = transition.state;
      if (transition.ok) { await this.loadCatalog(); }
    } catch (_error) {
      if (moonlightHostAddOperationIsCurrent(this.flow, begin.key)) {
        this.withError(t('moonlight.moonlighthostaddflow.e640d5', undefined, '无法保存主机信任，请重试', this.i18nRevision));
      }
    }
  }

  private async rejectTrust(): Promise<void> {
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'trust');
    this.flow = begin.state;
    try {
      await this.onCommitTrust(false, begin.key);
    } catch (_error) {
      // Rejection remains local even if best-effort remote unpair fails.
    }
    if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
    this.flow = completeMoonlightHostAddTrust(this.flow, begin.key, false);
    try {
      await this.onDiscardTemporaryState();
    } catch (_error) {
      // Explicit rejection remains authoritative locally.
    }
  }

  private async loadCatalog(): Promise<void> {
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'catalog');
    this.flow = begin.state;
    try {
      const catalog: MoonlightHostAddCatalogSummary = await this.onLoadCatalog(begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      this.flow = completeMoonlightHostAddCatalog(this.flow, begin.key, catalog);
    } catch (_error) {
      if (moonlightHostAddOperationIsCurrent(this.flow, begin.key)) {
        this.flow = completeMoonlightHostAddCatalog(this.flow, begin.key, {
          appCount: 0,
          titles: [],
          stale: false,
          errorText: t('moonlight.moonlighthostaddflow.4299e6', undefined, '应用目录暂时无法加载，可保存后再刷新', this.i18nRevision)
        });
      }
    }
  }

  private async save(openCatalog: boolean): Promise<void> {
    if (this.flow.activeOperation !== 'none' || this.flow.savedLocally) {
      return;
    }
    if (!moonlightHostAddSaveCanBegin(this.flow)) {
      this.withError(t('moonlight.moonlighthostaddflow.5e5885', undefined, '主机尚未完成配对与信任', this.i18nRevision));
      return;
    }
    const begin: MoonlightHostAddBeginResult =
      beginMoonlightHostAddOperation(this.flow, 'save');
    this.flow = begin.state;
    try {
      const result: MoonlightLocalSaveResult =
        await this.onSaveLocal(cloneMoonlightHostAddState(this.flow), openCatalog, begin.key);
      if (!moonlightHostAddOperationIsCurrent(this.flow, begin.key)) { return; }
      const committedHostId: string = committedMoonlightHostAddId(
        result.localCommitted, result.hostId);
      const handoffEligible: boolean = committedHostId !== '';
      const errorText: string = result.localCommitted && !handoffEligible ?
        t('moonlight.moonlighthostaddflow.450779', undefined, '主机已保存，请刷新主机列表后打开', this.i18nRevision) : result.errorText;
      this.flow = completeMoonlightHostAddSave(
        this.flow, begin.key, result.localCommitted, errorText, result.commitState);
      if (result.localCommitted && result.commitState === 'committed') {
        this.onSaved(
          committedHostId,
          openCatalog && handoffEligible,
          begin.key.ownerToken
        );
      }
    } catch (_error) {
      if (moonlightHostAddOperationIsCurrent(this.flow, begin.key)) {
        this.withError(t('moonlight.moonlighthostaddflow.b41053', undefined, '本地主机保存失败，请重试', this.i18nRevision));
      }
    }
  }

  /** The whole fingerprint in groups of four, so it can be compared with the host character by character. */
  private fingerprintGroups(): string {
    if (this.flow.verification === null) { return '—'; }
    const value: string = this.flow.verification.fingerprintSha256.toUpperCase();
    if (value === '') { return '—'; }
    const groups: string[] = [];
    for (let index = 0; index < value.length; index += 4) {
      groups.push(value.substring(index, Math.min(value.length, index + 4)));
    }
    return groups.join(' ');
  }

  private addressSummary(): string {
    const address: MoonlightAddress = this.flow.selectedAddress;
    if (address.host === '') { return '—'; }
    const scope: string = address.scope === undefined ? '' : address.scope;
    return address.family === 'ipv6' ?
      '[' + address.host + (scope === '' ? '' : '%' + scope) + ']:' + address.port.toString() :
      address.host + ':' + address.port.toString();
  }

  /** The live check under the address: what will be verified, once something is typed. */
  private manualAddressHelper(): string {
    if (this.flow.manualAddressText.trim() === '') { return ''; }
    const parsed = parseMoonlightHostAddAddress(
      this.flow.manualAddressText, this.flow.manualPortText);
    return parsed.ok ? t('moonlight.moonlighthostaddflow.1125ab', undefined, '将验证：', this.i18nRevision) + parsed.canonical : '';
  }

  /** Why the typed address (or port) cannot be verified; empty while nothing is typed. */
  private manualAddressError(): string {
    if (this.flow.manualAddressText.trim() === '') { return ''; }
    const parsed = parseMoonlightHostAddAddress(
      this.flow.manualAddressText, this.flow.manualPortText);
    return parsed.ok ? '' : parsed.errorText;
  }

  // ==================== Pieces ====================

  /** The light accent wash behind the PIN capsule and the slider track. */
  private accentWash(): string {
    return appUiTint(appUiButtonFill(this.accentColor), this.theme === 'light' ? '14' : '24');
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** A small capsule label on a candidate row: 在线 / 已配对 in colour, the unknown states quiet. */
  @Builder private statusTag(label: string, positive: boolean) {
    Text(label).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
      .fontWeight(AppWeight.medium).maxFontScale(AppType.denseMaxFontScale)
      .fontColor(positive ? this.pal().success : this.pal().text2)
      .backgroundColor(positive ? this.pal().successSoft : appUiTint(this.pal().text3, '26'))
      .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
      .borderRadius(AppRadius.full)
  }

  /** A label / value line inside a summary card. */
  @Builder private infoRow($$: InfoRowArgs) {
    Row({ space: AppSpace.md }) {
      Text($$.label).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text3).layoutWeight(1)
      Text($$.value).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontWeight(AppWeight.medium).fontColor($$.valueColor).textAlign(TextAlign.End)
    }.width('100%').constraintSize({ minHeight: AppSize.controlSm })
  }

  // ==================== Step 1: find the host ====================

  private modeCaption(): string {
    if (this.flow.mode === 'automatic') { return t('moonlight.moonlighthostaddflow.23b75c', undefined, '搜索同一局域网主机', this.i18nRevision); }
    return this.initialDiscoveryEnabled ? t('moonlight.moonlighthostaddflow.5912ae', undefined, '使用域名或 IP 地址', this.i18nRevision) : t('moonlight.moonlighthostaddflow.490daf', undefined, '使用域名或 IP 地址 · 自动发现已在网络设置中关闭', this.i18nRevision);
  }

  /** 自动发现 cannot be picked when discovery is off in the network settings. */
  private modeDisabled(): number[] {
    const disabled: number[] = [];
    if (!this.initialDiscoveryEnabled) { disabled.push(0); }
    return disabled;
  }

  private selectMode(automatic: boolean): void {
    if (automatic && !this.initialDiscoveryEnabled) { return; }
    if (!automatic) { this.pauseDiscovery(); }
    const next: MoonlightHostAddState = cloneMoonlightHostAddState(this.flow);
    next.mode = automatic ? 'automatic' : 'manual';
    next.errorText = '';
    this.flow = next;
    if (automatic && !this.flow.discoveryActive) { this.startDiscovery(); }
  }

  private candidateFill(candidate: MoonlightHostAddCandidate): string {
    const base: string = this.flow.selectedServerUuid === candidate.serverUuid ?
      appUiLayer(this.pal().surface, this.accentWash()) : this.pal().surface;
    if (this.pressCandidate === candidate.serverUuid) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hoverCandidate === candidate.serverUuid ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  @Builder private candidateRow(candidate: MoonlightHostAddCandidate) {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xs }) {
        Text(candidate.displayName).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: AppSpace.sm }) {
          this.statusTag(candidate.reachable ? t('moonlight.moonlighthostaddflow.0373ff', undefined, '在线', this.i18nRevision) : t('moonlight.moonlighthostaddflow.95abdc', undefined, '状态未知', this.i18nRevision), candidate.reachable)
          this.statusTag(candidate.paired ? t('moonlight.moonlighthostaddflow.597e51', undefined, '已配对', this.i18nRevision) : t('moonlight.moonlighthostaddflow.f404b3', undefined, '未配对', this.i18nRevision), candidate.paired)
          Text(candidate.address.host).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text3).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }.width('100%')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (this.flow.selectedServerUuid === candidate.serverUuid) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
          .fontSize(AppSize.iconMd).fontColor([appUiButtonFill(this.accentColor)])
          .transition(AppMotion.fadeScaleTransition()).accessibilityLevel('no')
      } else {
        Text(t('moonlight.moonlighthostaddflow.70b208', undefined, '选择', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
          .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text2)).accessibilityLevel('no')
      }
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.candidateFill(candidate))
    .border({
      width: AppStroke.thin,
      color: this.flow.selectedServerUuid === candidate.serverUuid ? appUiButtonFill(this.accentColor) : 'rgba(0,0,0,0)'
    })
    .animation(AppMotion.ease(AppMotion.quick))
    .focusable(true)
    .focusBox(this.focusRing())
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.flow.selectedServerUuid === candidate.serverUuid)
    .accessibilityText(candidate.displayName + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + (candidate.reachable ? t('moonlight.moonlighthostaddflow.0373ff', undefined, '在线', this.i18nRevision) : t('moonlight.moonlighthostaddflow.95abdc', undefined, '状态未知', this.i18nRevision)) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
      candidate.address.host + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + (candidate.paired ? t('moonlight.moonlighthostaddflow.597e51', undefined, '已配对', this.i18nRevision) : t('moonlight.moonlighthostaddflow.f404b3', undefined, '未配对', this.i18nRevision)))
    .onHover((isHover: boolean): void => {
      if (isHover) {
        this.hoverCandidate = candidate.serverUuid;
      } else if (this.hoverCandidate === candidate.serverUuid) {
        this.hoverCandidate = '';
      }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressCandidate = candidate.serverUuid; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressCandidate = ''; }
    })
    .onClick((): void => {
      this.flow = selectMoonlightHostAddCandidate(this.flow, candidate);
    })
    .transition(AppMotion.slideUpTransition(AppSpace.md))
  }

  @Builder private discoveryStep() {
    Text(t('moonlight.moonlighthostaddflow.109af6', undefined, '主机需运行 Sunshine 或兼容 GameStream 服务，并与当前设备位于可访问网络。', this.i18nRevision))
      .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
      .fontColor(this.pal().text2).width('100%').margin({ bottom: AppSpace.lg })
    SlidingSegment({
      labels: [t('moonlight.moonlighthostaddflow.c86f2c', undefined, '自动发现', this.i18nRevision), t('moonlight.moonlighthostaddflow.58dc64', undefined, '手动输入', this.i18nRevision)],
      selected: this.flow.mode === 'automatic' ? 0 : 1,
      tone: SlidingSegmentTone.ACCENT,
      disabled: this.modeDisabled(),
      a11yPrefix: t('moonlight.moonlighthostaddflow.35eb03', undefined, '查找方式', this.i18nRevision),
      onSelect: (index: number): void => { this.selectMode(index === 0); }
    })
    Text(this.modeCaption()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
      .fontColor(this.pal().text3).width('100%')
      .margin({ top: AppSpace.sm, bottom: AppSpace.lg, left: AppSpace.xs })
    if (this.flow.mode === 'automatic') {
      Column() {
        Row({ space: AppSpace.md }) {
          if (this.discoveryIsRunning()) {
            LoadingProgress().width(AppSize.spinnerSm).height(AppSize.spinnerSm)
              .color(appUiButtonFill(this.accentColor)).accessibilityLevel('no')
          } else {
            SymbolGlyph($r('sys.symbol.link')).fontSize(AppSize.iconMd)
              .fontColor([appUiButtonFill(this.accentColor)]).accessibilityLevel('no')
          }
          Text(this.discoveryIsRunning() ?
            t('moonlight.moonlighthostaddflow.2781c6', undefined, '正在发现（已找到 ', this.i18nRevision) + this.visibleCandidates().length.toString() + t('moonlight.moonlighthostaddflow.237cb0', undefined, ' 台）', this.i18nRevision) :
            (this.visibleCandidates().length === 0 ? t('moonlight.moonlighthostaddflow.fe87cd', undefined, '暂未发现主机', this.i18nRevision) :
              t('moonlight.moonlighthostaddflow.91d5ec', undefined, '已发现 ', this.i18nRevision) + this.visibleCandidates().length.toString() + t('moonlight.moonlighthostaddflow.b822ae', undefined, ' 台主机', this.i18nRevision)))
            .fontSize(AppType.footnote.size).fontColor(this.pal().text2).layoutWeight(1)
          AppButton({
            label: this.discoveryIsRunning() ? t('moonlight.moonlighthostaddflow.130448', undefined, '暂停', this.i18nRevision) : t('moonlight.moonlighthostaddflow.7b3a48', undefined, '重新扫描', this.i18nRevision),
            kind: AppButtonKind.TONAL,
            buttonSize: AppButtonSize.SM,
            onTap: (): void => {
              if (this.discoveryIsRunning()) { this.pauseDiscovery(); } else { this.startDiscovery(); }
            }
          })
        }.width('100%').margin({ bottom: AppSpace.md })
        // Keep the sheet intrinsic like RustDesk, but bound the dynamic result
        // region so a crowded LAN or large font never pushes the actions out of
        // the visible sheet. Only the candidate list scrolls.
        Scroll() {
          Column({ space: AppSpace.md }) {
            ForEach(this.visibleCandidates(), (candidate: MoonlightHostAddCandidate) => {
              this.candidateRow(candidate)
            }, (candidate: MoonlightHostAddCandidate): string => candidate.serverUuid)
          }.width('100%')
        }.width('100%')
          .constraintSize({ maxHeight: this.breakpoint === 'sm' ? 260 : 320 })
          .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
      }.width('100%').transition(AppMotion.fadeTransition())
    } else {
      Column({ space: AppSpace.lg }) {
        AppFormField({
          label: t('moonlight.moonlighthostaddflow.c5db6b', undefined, '主机地址', this.i18nRevision),
          value: this.flow.manualAddressText,
          placeholder: t('moonlight.moonlighthostaddflow.609403', undefined, '例如：gaming-pc.local 或 192.168.1.10', this.i18nRevision),
          helper: this.manualAddressHelper(),
          error: this.manualAddressError(),
          enterKey: EnterKeyType.Go,
          onChange: (value: string): void => {
            this.flow = updateMoonlightHostAddManualAddress(this.flow, value, this.flow.manualPortText);
          },
          onSubmit: (): void => { if (this.canVerifyHost()) { void this.verifyHost(); } }
        })
        Row() {
          Text(t('moonlight.moonlighthostaddflow.512324', undefined, '自定义端口', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2).layoutWeight(1)
          AppButton({
            label: this.showAdvancedPort ? t('moonlight.moonlighthostaddflow.5d5815', undefined, '收起', this.i18nRevision) : t('moonlight.moonlighthostaddflow.b0e248', undefined, '展开', this.i18nRevision),
            kind: AppButtonKind.TEXT,
            buttonSize: AppButtonSize.SM,
            a11yLabel: (this.showAdvancedPort ? t('moonlight.moonlighthostaddflow.5d5815', undefined, '收起', this.i18nRevision) : t('moonlight.moonlighthostaddflow.b0e248', undefined, '展开', this.i18nRevision)) + t('moonlight.moonlighthostaddflow.512324', undefined, '自定义端口', this.i18nRevision),
            onTap: (): void => {
              this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), (): void => {
                this.showAdvancedPort = !this.showAdvancedPort;
              });
            }
          })
        }.width('100%')
        if (this.showAdvancedPort) {
          Column() {
            AppFormField({
              label: t('moonlight.moonlighthostaddflow.77bb43', undefined, '主机控制端口', this.i18nRevision),
              value: this.flow.manualPortText,
              placeholder: '47989',
              inputType: InputType.Number,
              maxLength: 5,
              onChange: (value: string): void => {
                this.flow = updateMoonlightHostAddManualAddress(this.flow, this.flow.manualAddressText, value);
              }
            })
          }.width('100%').transition(AppMotion.slideUpTransition(AppSpace.md))
        }
      }.width('100%').margin({ bottom: AppSpace.lg }).transition(AppMotion.fadeTransition())
    }
    Column({ space: AppSpace.lg }) {
      if (this.flow.mode === 'automatic' && this.visibleCandidates().length === 0 &&
          !this.discoveryIsRunning()) {
        AppButton({
          label: t('moonlight.moonlighthostaddflow.e0df6e', undefined, '改用手动输入', this.i18nRevision),
          kind: AppButtonKind.TONAL,
          stretch: true,
          onTap: (): void => {
            this.pauseDiscovery();
            const next: MoonlightHostAddState = cloneMoonlightHostAddState(this.flow);
            next.mode = 'manual';
            this.flow = next;
          }
        })
      }
      // Keep the verification gate in this state-owning builder. Passing the
      // computed boolean through a builder parameter freezes its initial value on
      // ArkUI V1, so discovery selection and manual-address edits could not
      // enable the button even though the flow state had changed.
      AppButton({
        label: this.flow.activeOperation === 'verify' ? t('moonlight.moonlighthostaddflow.36a20a', undefined, '正在验证…', this.i18nRevision) : t('moonlight.moonlighthostaddflow.92b390', undefined, '验证主机', this.i18nRevision),
        kind: AppButtonKind.PRIMARY,
        buttonSize: AppButtonSize.LG,
        stretch: true,
        loading: this.flow.activeOperation === 'verify',
        isEnabled: this.canVerifyHost() || this.flow.activeOperation === 'verify',
        onTap: (): void => { void this.verifyHost(); }
      })
    }.width('100%').margin({ top: AppSpace.xs })
  }

  // ==================== Step 2: verify ====================

  @Builder private verificationStep() {
    if (this.flow.verification !== null) {
      Column({ space: AppSpace.lg }) {
        AppBanner({
          kind: AppBannerKind.SUCCESS,
          title: this.flow.verification.hostType === 'sunshine' ? t('moonlight.moonlighthostaddflow.7abc09', undefined, '已找到 Sunshine', this.i18nRevision) : t('moonlight.moonlighthostaddflow.60ad72', undefined, '已找到兼容 GameStream 主机', this.i18nRevision),
          message: this.flow.verification.serverName + ' · ' + this.addressSummary()
        })
        Column({ space: AppSpace.xs }) {
          this.infoRow({ label: t('moonlight.moonlighthostaddflow.1cc9b8', undefined, '服务器版本', this.i18nRevision), value: this.flow.verification.version === '' ? t('moonlight.moonlighthostaddflow.d9c32a', undefined, '未知', this.i18nRevision) : this.flow.verification.version, valueColor: this.pal().text })
          this.infoRow({ label: t('moonlight.moonlighthostaddflow.b0c5ed', undefined, '配对状态', this.i18nRevision), value: this.flow.verification.paired ? t('moonlight.moonlighthostaddflow.597e51', undefined, '已配对', this.i18nRevision) : t('moonlight.moonlighthostaddflow.a78e74', undefined, '需要配对', this.i18nRevision), valueColor: this.pal().text })
          this.infoRow({ label: t('moonlight.moonlighthostaddflow.4fc745', undefined, '媒体网络', this.i18nRevision), value: this.flow.verification.udpVerified ? t('moonlight.moonlighthostaddflow.b2a8bb', undefined, '已验证', this.i18nRevision) : t('moonlight.moonlighthostaddflow.1bed52', undefined, '启动前仍需检查', this.i18nRevision), valueColor: this.flow.verification.udpVerified ? this.pal().success : this.pal().warning })
        }.width('100%').padding({ left: AppSpace.cardPadding, right: AppSpace.cardPadding,
          top: AppSpace.md, bottom: AppSpace.md })
        .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
        AppFormField({
          label: t('moonlight.moonlighthostaddflow.75ae6a', undefined, '显示名称', this.i18nRevision),
          value: this.flow.displayName,
          placeholder: t('moonlight.moonlighthostaddflow.f225fc', undefined, '例如：客厅游戏电脑', this.i18nRevision),
          onChange: (value: string): void => {
            this.flow = setMoonlightHostAddDisplayName(this.flow, value);
          }
        })
        if (this.flow.verification.duplicateHostId !== '') {
          AppBanner({
            kind: AppBannerKind.WARNING,
            message: t('moonlight.moonlighthostaddflow.623e19', undefined, '这台主机已经保存在当前账号的本地数据中，不会创建重复记录。', this.i18nRevision)
          })
          AppButton({
            label: t('moonlight.moonlighthostaddflow.8d7e7a', undefined, '查看已有主机', this.i18nRevision),
            kind: AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            onTap: (): void => {
              if (this.flow.verification !== null) {
                this.onOpenExistingHost(this.flow.verification.duplicateHostId, this.flow.ownerToken);
              }
            }
          })
        } else {
          AppButton({
            label: this.flow.verification.paired ? t('moonlight.moonlighthostaddflow.a7de0b', undefined, '检查信任', this.i18nRevision) : t('moonlight.moonlighthostaddflow.14567c', undefined, '继续配对', this.i18nRevision),
            kind: AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            onTap: (): void => { this.continueFromVerification(); }
          })
        }
      }.width('100%')
    } else {
      AppBanner({ kind: AppBannerKind.INFO, title: t('moonlight.moonlighthostaddflow.5038ab', undefined, '尚未验证主机', this.i18nRevision), message: t('moonlight.moonlighthostaddflow.7420ab', undefined, '返回上一步重新选择地址', this.i18nRevision) })
    }
  }

  // ==================== Step 3: pair and trust ====================

  private pairingLowTime(): boolean {
    return this.pairingSecondsRemaining() <= PAIRING_LOW_SECONDS;
  }

  /** How much of the PIN's lifetime is left, 0…1, for the capsule progress line. */
  private pairingFraction(): number {
    const total: number = this.flow.pairingPinExpiresAt - this.pairingStartedMs;
    if (total <= 0 || this.flow.pairingPin === '') { return 0; }
    return Math.max(0, Math.min(1, (this.flow.pairingPinExpiresAt - this.pairingNowMs) / total));
  }

  @Builder private pinCard() {
    Column({ space: AppSpace.md }) {
      Text(t('moonlight.moonlighthostaddflow.82c6be', undefined, '请在主机端输入此 PIN', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
        .fontWeight(AppWeight.semibold).fontColor(this.pal().text).width('100%').textAlign(TextAlign.Center)
      Text(this.flow.verification === null ? '' : this.flow.verification.serverName)
        .fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%').textAlign(TextAlign.Center)
      Row({ space: AppSpace.lg }) {
        ForEach(moonlightHostAddPinDigits(this.flow), (digit: string, index: number) => {
          Text(digit).fontSize(AppType.display.size).lineHeight(AppType.display.lineHeight)
            .fontWeight(AppWeight.bold).fontFamily('monospace').maxFontScale(AppType.denseMaxFontScale)
            .fontColor(this.pal().text).textAlign(TextAlign.Center).constraintSize({ minWidth: AppSize.iconXl })
            .accessibilityText(index === 0 ? t('moonlight.moonlighthostaddflow.5084bb', undefined, '4 位主机配对码已生成', this.i18nRevision) : '')
        }, (_digit: string, index: number): string => index.toString())
      }
      .padding({ left: AppSpace.huge, right: AppSpace.huge, top: AppSpace.lg, bottom: AppSpace.lg })
      .backgroundColor(this.accentWash()).borderRadius(AppRadius.full)
      // The ring breathes while the host has not answered yet, unless the system asks for reduced motion.
      .border({
        width: AppStroke.focus,
        color: appUiTint(appUiButtonFill(this.accentColor), this.pinPulse ? PIN_RING_DIM : PIN_RING_BRIGHT)
      })
      .onAppear((): void => {
        if (!AppMotion.loopAllowed()) { return; }
        this.getUIContext().animateTo({ duration: PIN_PULSE_MS, curve: Curve.EaseInOut, iterations: -1,
          playMode: PlayMode.Alternate }, (): void => { this.pinPulse = true; });
      })
      .onDisAppear((): void => { this.pinPulse = false; })
      .margin({ top: AppSpace.xs })
      .transition(AppMotion.fadeScaleTransition())
      Column({ space: AppSpace.sm }) {
        Stack({ alignContent: Alignment.Start }) {
          Column().width((this.pairingFraction() * 100).toString() + '%').height(AppSpace.xs)
            .borderRadius(AppRadius.full)
            .backgroundColor(this.pairingLowTime() ? this.pal().warning : appUiButtonFill(this.accentColor))
            .animation(AppMotion.ease(PAIRING_TICK_MS, Curve.Linear))
        }.width('60%').height(AppSpace.xs).borderRadius(AppRadius.full).backgroundColor(this.pal().surface)
        .accessibilityLevel('no')
        Text(t('moonlight.moonlighthostaddflow.4ce94c', undefined, '剩余 ', this.i18nRevision) + this.pairingSecondsRemaining().toString() + t('moonlight.moonlighthostaddflow.d9ad50', undefined, ' 秒', this.i18nRevision))
          .fontSize(AppType.caption.size).fontWeight(this.pairingLowTime() ? AppWeight.semibold : AppWeight.regular)
          .fontColor(this.pairingLowTime() ? this.pal().warning : this.pal().text2)
          .width('100%').textAlign(TextAlign.Center)
        Text(t('moonlight.moonlighthostaddflow.bddcb4', undefined, '配对码不会复制到剪贴板；离开或取消后立即清除。', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).width('100%').textAlign(TextAlign.Center)
      }.width('100%').alignItems(HorizontalAlign.Center)
      // 配对码朗读入口暂不开放，PIN 仅在当前 BindSheet 中显示。
    }.width('100%').alignItems(HorizontalAlign.Center)
  }

  @Builder private pairingStep() {
    if (!this.flow.paired) {
      if (this.flow.pairingPin !== '') {
        Column({ space: AppSpace.xl }) {
          this.pinCard()
          Row({ space: AppSpace.lg }) {
            AppButton({
              label: t('moonlight.moonlighthostaddflow.704344', undefined, '取消配对', this.i18nRevision),
              kind: AppButtonKind.DANGER,
              buttonSize: AppButtonSize.LG,
              stretch: true,
              onTap: (): void => {
                this.cancelActiveOperation();
                void this.onDiscardTemporaryState();
              }
            }).layoutWeight(1)
            AppButton({
              label: t('moonlight.moonlighthostaddflow.2e1905', undefined, '重新生成', this.i18nRevision),
              kind: AppButtonKind.PRIMARY,
              buttonSize: AppButtonSize.LG,
              stretch: true,
              onTap: (): void => { void this.startPairing(); }
            }).layoutWeight(1)
          }.width('100%')
        }.width('100%').transition(AppMotion.fadeTransition())
      } else if (this.flow.activeOperation === 'pair' && this.flow.pairingPinExpired) {
        Column({ space: AppSpace.xl }) {
          AppBanner({
            kind: AppBannerKind.WARNING,
            title: t('moonlight.moonlighthostaddflow.1773f0', undefined, '配对码已到期', this.i18nRevision),
            message: t('moonlight.moonlighthostaddflow.a91150', undefined, '如果主机已接受配对码，这里会自动继续；否则稍后可以重新生成', this.i18nRevision)
          })
          AppButton({
            label: t('moonlight.moonlighthostaddflow.704344', undefined, '取消配对', this.i18nRevision),
            kind: AppButtonKind.DANGER,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            onTap: (): void => {
              this.cancelActiveOperation();
              void this.onDiscardTemporaryState();
            }
          })
        }.width('100%').transition(AppMotion.fadeTransition())
      } else {
        Column({ space: AppSpace.xl }) {
          AppBanner({
            kind: AppBannerKind.INFO,
            title: t('moonlight.moonlighthostaddflow.c66dc7', undefined, '需要与主机配对', this.i18nRevision),
            message: t('moonlight.moonlighthostaddflow.14fcef', undefined, '配对码将在本机生成，请在 Sunshine 主机端输入', this.i18nRevision)
          })
          AppButton({
            label: this.flow.activeOperation === 'pair' ? t('moonlight.moonlighthostaddflow.a69f6a', undefined, '正在等待主机确认…', this.i18nRevision) : t('moonlight.moonlighthostaddflow.651329', undefined, '生成配对码', this.i18nRevision),
            kind: AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            loading: this.flow.activeOperation === 'pair',
            isEnabled: this.flow.activeOperation === 'none' || this.flow.activeOperation === 'pair',
            onTap: (): void => { void this.startPairing(); }
          })
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    } else if (this.flow.trustState === 'changed') {
      AppBanner({
        kind: AppBannerKind.ERROR,
        title: t('moonlight.moonlighthostaddflow.b94bcc', undefined, '主机证书已变化', this.i18nRevision),
        message: t('moonlight.moonlighthostaddflow.c0ff45', undefined, '为保护配对身份，当前流程不能覆盖旧证书。请返回重新验证或稍后从主机详情重新配对。', this.i18nRevision)
      })
    } else if (this.flow.trustState === 'trusted') {
      Column({ space: AppSpace.xl }) {
        AppBanner({ kind: AppBannerKind.SUCCESS, title: t('moonlight.moonlighthostaddflow.a05b38', undefined, '身份已验证', this.i18nRevision), message: t('moonlight.moonlighthostaddflow.10e8db', undefined, '主机证书与本次配对一致', this.i18nRevision) })
        AppButton({
          label: t('moonlight.moonlighthostaddflow.1fc1af', undefined, '继续', this.i18nRevision),
          kind: AppButtonKind.PRIMARY,
          buttonSize: AppButtonSize.LG,
          stretch: true,
          onTap: (): void => {
            const transition: MoonlightHostAddTransitionResult = advanceMoonlightHostAddStep(this.flow);
            this.flow = transition.state;
            if (transition.ok) { void this.loadCatalog(); }
          }
        })
      }.width('100%').transition(AppMotion.fadeTransition())
    } else {
      Column({ space: AppSpace.lg }) {
        AppBanner({ kind: AppBannerKind.INFO, title: t('moonlight.moonlighthostaddflow.f50f8e', undefined, '确认主机身份', this.i18nRevision), message: t('moonlight.moonlighthostaddflow.1502e3', undefined, '该指纹将用于识别这台主机', this.i18nRevision) })
        Column({ space: AppSpace.sm }) {
          Text(this.flow.verification === null ? t('moonlight.moonlighthostaddflow.fce106', undefined, '未知主机', this.i18nRevision) : this.flow.verification.serverName)
            .fontSize(AppType.body.size).fontWeight(AppWeight.semibold).fontColor(this.pal().text)
          Text('SHA-256').fontSize(AppType.caption.size).fontColor(this.pal().text3)
          Text(this.fingerprintGroups()).fontSize(AppType.footnote.size).lineHeight(AppType.callout.lineHeight)
            .fontFamily('monospace').fontColor(this.pal().text2).width('100%')
            .accessibilityText(t('moonlight.moonlighthostaddflow.50f2e8', undefined, 'SHA-256 指纹 ', this.i18nRevision) + this.fingerprintGroups())
        }.alignItems(HorizontalAlign.Start).width('100%').padding(AppSpace.cardPadding)
        .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
        Row({ space: AppSpace.lg }) {
          AppButton({
            label: t('moonlight.moonlighthostaddflow.9d4415', undefined, '拒绝并取消配对', this.i18nRevision),
            kind: AppButtonKind.DANGER,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            onTap: (): void => { void this.rejectTrust(); }
          }).layoutWeight(1)
          AppButton({
            label: this.flow.activeOperation === 'trust' ? t('moonlight.moonlighthostaddflow.9ca32f', undefined, '正在保存…', this.i18nRevision) : t('moonlight.moonlighthostaddflow.c1f769', undefined, '信任并继续', this.i18nRevision),
            kind: AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG,
            stretch: true,
            loading: this.flow.activeOperation === 'trust',
            isEnabled: this.flow.activeOperation === 'none' || this.flow.activeOperation === 'trust',
            onTap: (): void => { void this.trustAndContinue(); }
          }).layoutWeight(1)
        }.width('100%')
      }.width('100%').transition(AppMotion.fadeTransition())
    }
  }

  // ==================== Step 4: done ====================

  @Builder private completionStep() {
    Column({ space: AppSpace.lg }) {
      AppBanner({ kind: AppBannerKind.SUCCESS, title: t('moonlight.moonlighthostaddflow.f5183b', undefined, '主机已准备好', this.i18nRevision), message: t('moonlight.moonlighthostaddflow.f87b61', undefined, '保存范围：仅当前账号的本地数据', this.i18nRevision) })
      Column({ space: AppSpace.xs }) {
        this.infoRow({ label: t('moonlight.moonlighthostaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.flow.displayName, valueColor: this.pal().text })
        this.infoRow({ label: t('moonlight.moonlighthostaddflow.33c804', undefined, '主机类型', this.i18nRevision), value: this.flow.verification !== null && this.flow.verification.hostType === 'sunshine' ?
          'Sunshine' : t('moonlight.moonlighthostaddflow.236479', undefined, '兼容 GameStream', this.i18nRevision), valueColor: this.pal().text })
        this.infoRow({ label: t('moonlight.moonlighthostaddflow.00546e', undefined, '首选地址', this.i18nRevision), value: this.addressSummary(), valueColor: this.pal().text })
        this.infoRow({ label: t('moonlight.moonlighthostaddflow.8ca705', undefined, '配对与信任', this.i18nRevision), value: t('moonlight.moonlighthostaddflow.e99b48', undefined, '已完成', this.i18nRevision), valueColor: this.pal().success })
      }.width('100%').padding({ left: AppSpace.cardPadding, right: AppSpace.cardPadding,
        top: AppSpace.md, bottom: AppSpace.md })
      .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
      if (this.flow.activeOperation === 'catalog') {
        Row({ space: AppSpace.md }) {
          LoadingProgress().width(AppSize.spinnerSm).height(AppSize.spinnerSm)
            .color(appUiButtonFill(this.accentColor)).accessibilityLevel('no')
          Text(t('moonlight.moonlighthostaddflow.6ecfa9', undefined, '正在读取应用目录…', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
        }.width('100%').transition(AppMotion.fadeTransition())
      } else if (this.flow.catalog !== null) {
        Column({ space: AppSpace.sm }) {
          if (this.flow.catalog.errorText !== '') {
            AppBanner({ kind: AppBannerKind.WARNING, message: this.flow.catalog.errorText })
          } else {
            Text(t('moonlight.moonlighthostaddflow.c7d79e', undefined, '已找到 ', this.i18nRevision) + this.flow.catalog.appCount.toString() + t('moonlight.moonlighthostaddflow.b4d210', undefined, ' 个应用', this.i18nRevision))
              .fontSize(AppType.footnote.size).fontColor(this.pal().text2).width('100%')
          }
          ForEach(this.flow.catalog.titles.slice(0, 3), (title: string, index: number) => {
            Row({ space: AppSpace.md }) {
              SymbolGlyph($r('sys.symbol.gamecontroller_fill')).fontSize(AppSize.iconMd)
                .fontColor([appUiButtonFill(this.accentColor)]).accessibilityLevel('no')
              Text(title).fontSize(AppType.body.size).fontColor(this.pal().text).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').height(AppSize.controlMd).padding({ left: AppSpace.lg, right: AppSpace.lg })
            .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
            .transition(TransitionEffect.OPACITY.animation({
              duration: AppMotion.duration(AppMotion.standard),
              curve: AppMotion.easeEnter,
              delay: AppMotion.staggerDelay(index)
            }).combine(TransitionEffect.translate({ y: AppSpace.md }).animation({
              curve: AppMotion.springStandard(),
              delay: AppMotion.staggerDelay(index)
            })))
          }, (title: string): string => title)
        }.width('100%').transition(AppMotion.fadeTransition())
      }
      Text(t('moonlight.moonlighthostaddflow.8cdddc', undefined, '不会上传到云端；目录加载失败也不会丢失已完成的配对。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().text3).width('100%')
      if (this.flow.saveRecoveryRequired) {
        AppBanner({ kind: AppBannerKind.WARNING, message: t('moonlight.moonlighthostaddflow.3c6711', undefined, '请先刷新主机列表确认是否已保存，现在不会重复保存。', this.i18nRevision) })
      }
      Row({ space: AppSpace.lg }) {
        AppButton({
          label: this.flow.activeOperation === 'save' ? t('moonlight.moonlighthostaddflow.9ca32f', undefined, '正在保存…', this.i18nRevision) : t('moonlight.moonlighthostaddflow.fadf24', undefined, '保存', this.i18nRevision),
          kind: AppButtonKind.TONAL,
          buttonSize: AppButtonSize.LG,
          stretch: true,
          isEnabled: this.flow.activeOperation === 'none' && !this.flow.saveRecoveryRequired,
          onTap: (): void => { void this.save(false); }
        }).layoutWeight(1)
        AppButton({
          label: this.flow.activeOperation === 'save' ? t('moonlight.moonlighthostaddflow.9ca32f', undefined, '正在保存…', this.i18nRevision) : t('moonlight.moonlighthostaddflow.713e6d', undefined, '保存并打开应用目录', this.i18nRevision),
          kind: AppButtonKind.PRIMARY,
          buttonSize: AppButtonSize.LG,
          stretch: true,
          loading: this.flow.activeOperation === 'save',
          isEnabled: (this.flow.activeOperation === 'none' || this.flow.activeOperation === 'save') &&
            !this.flow.saveRecoveryRequired,
          onTap: (): void => { void this.save(true); }
        }).layoutWeight(1)
      }.width('100%')
    }.width('100%')
  }

  /** The header sits outside the scroll; the steps take what the window leaves (a short step fits). */
  private bodyMaxHeight(): number {
    return resolveHostAddBodyMaxHeight(this.windowHeightVp,
      this.headerHeightVp + AppSpace.sheetPadding + AppSpace.xxl);
  }

  build() {
    Column() {
      Column() {
        HostAddHeader({
          title: t('moonlight.moonlighthostaddflow.df8f40', undefined, '添加 Moonlight 主机', this.i18nRevision),
          step: this.flow.step,
          steps: 4,
          stepName: this.stepName(),
          backLabel: this.flow.step === 1 ? t('moonlight.moonlighthostaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('moonlight.moonlighthostaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision),
          onBack: (): void => { this.requestBack(); },
          onClose: (): void => { this.onClose(); }
        })
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
      .onAreaChange((_old: Area, area: Area): void => { this.headerHeightVp = Number(area.height); })
      // Each step keeps its buttons next to what they act on (pairing, PIN, catalog); a tall step scrolls under the
      // pinned header instead of carrying it away.
      Scroll() {
        Column() {
          if (this.flow.step === 1) {
            Column() { this.discoveryStep() }.width('100%').transition(hostAddStepTransition())
          } else if (this.flow.step === 2) {
            Column() { this.verificationStep() }.width('100%').transition(hostAddStepTransition())
          } else if (this.flow.step === 3) {
            Column() { this.pairingStep() }.width('100%').transition(hostAddStepTransition())
          } else {
            Column() { this.completionStep() }.width('100%').transition(hostAddStepTransition())
          }
          if (this.flow.errorText !== '') {
            Column() {
              AppBanner({ kind: AppBannerKind.ERROR, message: this.flow.errorText })
            }.width('100%').margin({ top: AppSpace.lg }).transition(AppMotion.slideUpTransition(AppSpace.md))
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
      }
      .width('100%').align(Alignment.Top)
      .constraintSize({ maxHeight: this.bodyMaxHeight() })
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }.width('100%')
    // The same inset as the other add flows, so switching protocol does not shift the header and fields.
    .padding({ top: AppSpace.sheetPadding, bottom: AppSpace.xxl })
    .backgroundColor(this.pal().sheetBg)
  }
}
