import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { appUiButtonFill } from '../common/AppUiColorPolicy';
import { AppSheetHeader } from './AppSheetHeader';
import { AppBanner, AppBannerKind } from './ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppChoiceRow } from './ui/AppChoiceRow';
import { AppFormField } from './ui/AppFormField';
import { AppGroup, AppGroupDivider } from './ui/AppGroup';
import { SshAuthPrompt, SshAuthPromptRequest } from '../types/rdpnapi';
import { SshConnectionPreflight, SshCredentialChoice, SshCredentialKeyOption,
  SshPreflightInteraction } from '../services/ssh/auth/SshConnectionPreflight';
import { SshPreflightSessionController } from '../services/ssh/auth/SshPreflightSessionController';
import { SshAuthenticatedHandoff } from '../services/ssh/auth/SshAuthenticatedHandoff';
import { isRustDeskTunnelHostId, rustDeskTunnelDisplayTarget } from '../services/rustdesktunnel/RustDeskTunnelRoutePolicy';
import { RustDeskTunnelHostService } from '../services/rustdesktunnel/RustDeskTunnelHostService';
import {
  RUSTDESK_TUNNEL_STEPS,
  RustDeskTunnelPromptView,
  RustDeskTunnelStep,
  rustDeskTunnelPromptResponses,
  rustDeskTunnelPromptView,
  rustDeskTunnelStepOfPrompt,
  rustDeskTunnelStepTitle
} from '../services/rustdesktunnel/RustDeskTunnelPresentationPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct SshConnectionPreflightSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop hostId: string = '';
  @Prop hostLabel: string = '';
  @Prop theme: string = 'dark';
  @Prop accent: string = '#007DFF';
  @Prop viewportHeight: number = 720;
  @State keyboardHeightVp: number = 0;
  private hostWindow: window.Window | null = null;
  private keyboardListener: (height: number) => void = (height: number): void => {
    this.keyboardHeightVp = this.getUIContext().px2vp(height);
  };
  isActive: () => boolean = (): boolean => true;
  externalController: SshPreflightSessionController | null = null;
  onAuthenticated: (token: string) => void = (_token: string): void => {};
  onCancel: () => void = (): void => {};
  @State request: SshAuthPromptRequest | null = null;
  @State values: string[] = [];
  @State secretTitle: string = '';
  @State secretLabel: string = '';
  @State secretValue: string = '';
  @State error: string = '';
  @State credentialLabel: string = '';
  @State credentialKeys: SshCredentialKeyOption[] = [];
  @State credentialKeyId: string = '';
  @State credentialPassword: string = '';
  private credentialResolver: ((choice: SshCredentialChoice) => void) | null = null;
  @State replaceArmed: boolean = false;
  // SSH over RustDesk: the clock of the approval countdown.
  @State nowMs: number = Date.now();
  private clock: number = -1;
  private mounted: boolean = false;
  private completed: boolean = false;
  private secretResolver: ((value: string) => void) | null = null;
  private connection: SshConnectionPreflight | null = null;
  private syncedPromptId: number = -1;
  private syncedSecretKey: string = '';
  private syncedCredentialKey: string = '';

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private syncFromExternalController(): void {
    const controller: SshPreflightSessionController | null = this.externalController;
    if (!this.mounted || controller === null) { return; }
    this.error = controller.error;
    const nextSecretKey: string = controller.secretTitle + '|' + controller.secretLabel;
    if (nextSecretKey !== this.syncedSecretKey) {
      this.syncedSecretKey = nextSecretKey;
      this.secretTitle = controller.secretTitle;
      this.secretLabel = controller.secretLabel;
      this.secretValue = '';
    }
    const nextCredKey: string = controller.credentialLabel + '|' + controller.credentialKeys.length.toString();
    if (nextCredKey !== this.syncedCredentialKey) {
      this.syncedCredentialKey = nextCredKey;
      this.credentialLabel = controller.credentialLabel;
      this.credentialKeys = controller.credentialKeys;
      this.credentialKeyId = '';
      this.credentialPassword = '';
    }
    const nextRequest: SshAuthPromptRequest | null = controller.request;
    const nextPromptId: number = nextRequest === null ? -1 : nextRequest.requestId;
    if (nextPromptId !== this.syncedPromptId) {
      this.syncedPromptId = nextPromptId;
      this.request = nextRequest;
      this.values = nextRequest === null ? [] : nextRequest.prompts.map((): string => '');
      this.replaceArmed = false;
    } else if (nextRequest === null && this.request !== null) {
      this.request = null;
      this.values = [];
      this.replaceArmed = false;
    }
  }

  aboutToAppear(): void {
    this.mounted = true;
    void window.getLastWindow(getContext(this)).then((hostWindow: window.Window): void => {
      if (!this.mounted) { return; }
      this.hostWindow = hostWindow;
      hostWindow.on('keyboardHeightChange', this.keyboardListener);
      this.keyboardListener(hostWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD).bottomRect.height);
    }).catch((): void => {});
    if (isRustDeskTunnelHostId(this.hostId)) {
      this.clock = setInterval((): void => { this.nowMs = Date.now(); }, 1000);
    }
    if (this.externalController !== null) {
      this.externalController.attachUi((): void => { this.syncFromExternalController(); });
      return;
    }
    const interaction: SshPreflightInteraction = {
      active: (): boolean => this.mounted && this.isActive(),
      secret: (title: string, label: string): Promise<string> => {
        this.secretTitle = title; this.secretLabel = label; this.secretValue = '';
        return new Promise<string>((resolve): void => { this.secretResolver = resolve; });
      },
      credential: (label: string, keys: SshCredentialKeyOption[]): Promise<SshCredentialChoice> => {
        this.credentialLabel = label; this.credentialKeys = keys;
        this.credentialKeyId = ''; this.credentialPassword = '';
        return new Promise<SshCredentialChoice>((resolve): void => { this.credentialResolver = resolve; });
      },
      prompt: (request: SshAuthPromptRequest | null): void => {
        this.request = request;
        this.values = request === null ? [] : request.prompts.map((): string => '');
        this.replaceArmed = false;
      },
      cancelled: (): void => { this.resolveSecret(''); this.resolveCredential('', ''); }
    };
    this.connection = new SshConnectionPreflight(interaction);
    void this.start();
  }

  private async start(): Promise<void> {
    try {
      const token: string = await this.connection!.connect(this.hostId, getContext(this) as common.Context);
      if (!this.mounted || !this.isActive()) {
        SshAuthenticatedHandoff.getInstance().discard(token);
        return;
      }
      this.completed = true;
      this.onAuthenticated(token);
    } catch (err) {
      if (this.mounted) { this.error = err instanceof Error ? err.message : t('ssh.sshconnectionpreflightsheet.129a56', undefined, 'SSH 鉴权失败，请重试', this.i18nRevision); }
    }
  }

  aboutToDisappear(): void {
    this.mounted = false;
    if (this.clock !== -1) { clearInterval(this.clock); this.clock = -1; }
    try { this.hostWindow?.off('keyboardHeightChange', this.keyboardListener); } catch (_err) { }
    this.hostWindow = null;
    if (this.externalController !== null) {
      this.externalController.detachUi();
      if (!this.externalController.isSettled()) {
        this.externalController.cancel();
      }
    } else {
      this.connection?.cancel();
    }
    this.resolveSecret('');
    this.resolveCredential('', '');
    this.request = null;
    this.values = [];
  }

  private resolveSecret(value: string): void {
    const resolve = this.secretResolver;
    this.secretResolver = null;
    this.secretTitle = ''; this.secretLabel = ''; this.secretValue = '';
    if (resolve !== null) { resolve(value); }
  }

  private resolveCredential(keyId: string, password: string): void {
    const resolve = this.credentialResolver;
    this.credentialResolver = null;
    this.credentialLabel = ''; this.credentialKeys = []; this.credentialKeyId = ''; this.credentialPassword = '';
    if (resolve !== null) { resolve({ keyId, password }); }
  }

  private credentialReady(): boolean { return this.credentialKeyId.length > 0 || this.credentialPassword.length > 0; }

  /** The device question on screen, when this is an SSH-over-RustDesk connect and the prompt is one of its own. */
  private tunnelPrompt(): RustDeskTunnelPromptView | null {
    if (this.request === null || !isRustDeskTunnelHostId(this.hostId)) { return null; }
    const record = RustDeskTunnelHostService.getInstance().record(this.hostId, true);
    const view: RustDeskTunnelPromptView = rustDeskTunnelPromptView(
      this.request, record === null ? '' : record.lastSecure, this.nowMs);
    return view.known ? view : null;
  }

  /** "经 RustDesk 设备「名称」连接到 127.0.0.1:22": the real target, never the placeholder address. */
  private tunnelRouteLine(): string {
    const service: RustDeskTunnelHostService = RustDeskTunnelHostService.getInstance();
    const profile = service.profile(this.hostId);
    const device = service.linkedDevice(this.hostId);
    if (profile === null || device === null) { return this.hostLabel; }
    return t('ssh.sshconnectionpreflightsheet.fc6204', undefined, '经 RustDesk 设备「', this.i18nRevision) + device.deviceName + t('ssh.sshconnectionpreflightsheet.8cee90', undefined, '」连接到 ', this.i18nRevision) + rustDeskTunnelDisplayTarget(profile.route);
  }

  private tunnelStep(): RustDeskTunnelStep {
    if (this.secretTitle.length > 0) { return 'login'; }
    return rustDeskTunnelStepOfPrompt(this.request);
  }

  private stepState(step: RustDeskTunnelStep): number {
    const at: number = RUSTDESK_TUNNEL_STEPS.indexOf(step);
    const now: number = RUSTDESK_TUNNEL_STEPS.indexOf(this.tunnelStep());
    if (at < now) { return 0; }
    return at === now ? 1 : 2;
  }

  /** Done, current and waiting steps: a check in the success colour, an accent dot, a hollow ring; joined by a line. */
  @Builder tunnelSteps() {
    Row({ space: AppSpace.sm }) {
      ForEach(RUSTDESK_TUNNEL_STEPS, (step: RustDeskTunnelStep, index: number): void => {
        if (index > 0) {
          Column().height(AppStroke.focus).layoutWeight(1).constraintSize({ minWidth: AppSpace.md })
            .borderRadius(AppRadius.full)
            .backgroundColor(this.stepState(step) === 2 ? this.pal().divider : appUiButtonFill(this.accent))
            .animation(AppMotion.ease(AppMotion.standard))
        }
        Row({ space: AppSpace.xs }) {
          if (this.stepState(step) === 0) {
            SymbolGlyph($r('sys.symbol.checkmark_circle')).fontSize(AppSize.iconSm)
              .fontColor([this.pal().success]).accessibilityLevel('no')
              .transition(AppMotion.fadeScaleTransition())
          } else if (this.stepState(step) === 1) {
            Circle().width(AppSpace.md).height(AppSpace.md).fill(appUiButtonFill(this.accent))
              .margin(AppSpace.xs).accessibilityLevel('no')
          } else {
            Circle().width(AppSpace.md).height(AppSpace.md).fill('rgba(0,0,0,0)')
              .stroke(this.pal().text3).strokeWidth(AppStroke.thin).margin(AppSpace.xs).accessibilityLevel('no')
          }
          Text(rustDeskTunnelStepTitle(step)).fontSize(AppType.caption.size)
            .fontWeight(this.stepState(step) === 1 ? AppWeight.semibold : AppWeight.regular)
            .fontColor(this.stepState(step) === 1 ? this.pal().text : this.pal().text3)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .accessibilityGroup(true)
        .accessibilityText(rustDeskTunnelStepTitle(step) + (this.stepState(step) === 0 ? t('ssh.sshconnectionpreflightsheet.53d26e', undefined, '，已完成', this.i18nRevision) :
          (this.stepState(step) === 1 ? t('ssh.sshconnectionpreflightsheet.324f19', undefined, '，进行中', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.563b99', undefined, '，未开始', this.i18nRevision))))
      }, (step: RustDeskTunnelStep): string => step + ':' + this.stepState(step).toString())
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  /** Reads the prompt each render (not a builder argument), so the countdown and attempts stay current. */
  @Builder tunnelPromptBody() {
    Text(this.tunnelPrompt()!.subtitle).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
      .fontColor(this.pal().text2).width('100%')
    if (this.tunnelPrompt()!.field === 'secret' || this.tunnelPrompt()!.field === 'code') {
      if (this.tunnelPrompt()!.attemptsRemaining > 0) {
        Text(t('ssh.sshconnectionpreflightsheet.c01e88', undefined, '还可以输入 ', this.i18nRevision) + this.tunnelPrompt()!.attemptsRemaining.toString() + t('ssh.sshconnectionpreflightsheet.793578', undefined, ' 次', this.i18nRevision)).fontSize(AppType.caption.size)
          .fontColor(this.pal().text3).width('100%')
      }
      AppFormField({ value: this.values.length > 0 ? this.values[0] : '', placeholder: this.tunnelPrompt()!.field === 'code' ? t('ssh.sshconnectionpreflightsheet.3e3d59', undefined, '验证码', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.0fc9bc', undefined, 'RustDesk 访问密码', this.i18nRevision),
        inputType: this.tunnelPrompt()!.field === 'code' ? InputType.Number : InputType.Normal, secure: this.tunnelPrompt()!.field !== 'code',
        enterKey: EnterKeyType.Go,
        onChange: (value: string): void => { this.values = [value]; },
        onSubmit: (): void => { this.submit(); } })
    } else if (this.tunnelPrompt()!.field === 'wait') {
      Row({ space: AppSpace.md }) {
        LoadingProgress().width(AppSize.spinnerMd).height(AppSize.spinnerMd).color(appUiButtonFill(this.accent))
          .accessibilityLevel('no')
        Text(this.tunnelPrompt()!.countdownSeconds > 0 ? t('ssh.sshconnectionpreflightsheet.4ce94c', undefined, '剩余 ', this.i18nRevision) + this.tunnelPrompt()!.countdownSeconds.toString() + t('ssh.sshconnectionpreflightsheet.d9ad50', undefined, ' 秒', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.f9c7f6', undefined, '等待超时', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontColor(this.pal().text2)
      }.width('100%')
    } else if (this.tunnelPrompt()!.field === 'confirm' && this.tunnelPrompt()!.countdownSeconds > 0) {
      Text(t('ssh.sshconnectionpreflightsheet.e2698e', undefined, '还有 ', this.i18nRevision) + this.tunnelPrompt()!.countdownSeconds.toString() + t('ssh.sshconnectionpreflightsheet.34f42c', undefined, ' 秒可以决定', this.i18nRevision)).fontSize(AppType.caption.size)
        .fontColor(this.pal().text3).width('100%')
    }
  }

  private submit(): void {
    const tunnelView: RustDeskTunnelPromptView | null = this.tunnelPrompt();
    if (tunnelView !== null && this.request !== null) {
      const answer: string[] | null = rustDeskTunnelPromptResponses(this.request.kind, this.values.length > 0 ? this.values[0] : '');
      if (answer === null) { return; }
      this.values = answer;
    }
    if (this.externalController !== null) {
      if (this.externalController.hasPendingCredential()) {
        if (this.credentialReady()) {
          const keyId: string = this.credentialKeyId;
          const pwd: string = this.credentialPassword;
          this.credentialKeyId = '';
          this.credentialPassword = '';
          this.externalController.resolveCredential(keyId, pwd);
        }
        return;
      }
      if (this.externalController.hasPendingSecret()) {
        const val: string = this.secretValue;
        this.secretValue = '';
        this.externalController.resolveSecret(val);
        return;
      }
      const extReq: SshAuthPromptRequest | null = this.request;
      if (extReq === null) { return; }
      if (extReq.kind === 'host_key' && extReq.hostKeyChanged && !this.replaceArmed) {
        this.replaceArmed = true;
        return;
      }
      if (!this.externalController.submitPrompt(extReq, this.values.slice())) {
        this.error = t('ssh.sshconnectionpreflightsheet.ece1c4', undefined, '认证请求已失效或信任记录保存失败，请重新连接', this.i18nRevision);
      }
      this.values = [];
      return;
    }
    if (this.credentialResolver !== null) {
      if (this.credentialReady()) { this.resolveCredential(this.credentialKeyId, this.credentialPassword); }
      return;
    }
    if (this.secretResolver !== null) { this.resolveSecret(this.secretValue); return; }
    const request = this.request;
    if (request === null) { return; }
    if (request.kind === 'host_key' && request.hostKeyChanged && !this.replaceArmed) {
      this.replaceArmed = true;
      return;
    }
    if (!this.connection?.submit(request, this.values.slice())) {
      this.error = t('ssh.sshconnectionpreflightsheet.ece1c4', undefined, '认证请求已失效或信任记录保存失败，请重新连接', this.i18nRevision);
    }
    this.values = [];
  }

  @Builder credentialPicker() {
    Text(t('ssh.sshconnectionpreflightsheet.df5a90', undefined, '本设备没有为 ', this.i18nRevision) + this.credentialLabel + t('ssh.sshconnectionpreflightsheet.d8d705', undefined, ' 保存私钥。选择一把本机密钥，或输入密码；只用于本次连接，不会保存。', this.i18nRevision))
      .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2).width('100%')
    if (this.credentialKeys.length > 0) {
      AppGroup() {
        ForEach(this.credentialKeys, (key: SshCredentialKeyOption, index: number): void => {
          if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
          AppChoiceRow({ title: key.label, detail: key.fingerprint, selected: this.credentialKeyId === key.id,
            onTap: (): void => { this.credentialKeyId = key.id; this.credentialPassword = ''; } })
        }, (key: SshCredentialKeyOption): string => key.id + (this.credentialKeyId === key.id ? ':on' : ''))
      }
      Text(t('ssh.sshconnectionpreflightsheet.c3500a', undefined, '或输入密码', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%')
    }
    AppFormField({ value: this.credentialPassword, placeholder: t('ssh.sshconnectionpreflightsheet.390c66', undefined, 'SSH 密码（仅用于本次连接）', this.i18nRevision), secure: true,
      enterKey: EnterKeyType.Go,
      onChange: (value: string): void => {
        this.credentialPassword = value;
        if (value.length > 0) { this.credentialKeyId = ''; }
      },
      onSubmit: (): void => { this.submit(); } })
  }

  private sheetTitle(): string {
    if (this.credentialLabel.length > 0) { return t('ssh.sshconnectionpreflightsheet.c6c0a7', undefined, '选择本次连接的凭据', this.i18nRevision); }
    if (this.secretTitle.length > 0) { return this.secretTitle; }
    if (this.tunnelPrompt() !== null) { return this.tunnelPrompt()!.title; }
    if (this.request?.kind === 'host_key') {
      return isRustDeskTunnelHostId(this.hostId) ? t('ssh.sshconnectionpreflightsheet.2cd5b4', undefined, '确认 SSH 服务器', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.86d9e7', undefined, '确认 SSH 主机指纹', this.i18nRevision);
    }
    return t('ssh.sshconnectionpreflightsheet.677d60', undefined, 'SSH 连接鉴权', this.i18nRevision);
  }

  /** Which body is on screen; a change fades the new one in over the old. */
  private phaseKey(): string {
    if (this.error.length > 0) { return 'error'; }
    if (this.credentialLabel.length > 0) { return 'credential'; }
    if (this.secretTitle.length > 0) { return 'secret:' + this.secretTitle; }
    if (this.request !== null) {
      const view: RustDeskTunnelPromptView | null = this.tunnelPrompt();
      return 'request:' + this.request.kind + ':' + (view === null ? '' : view.field);
    }
    return 'waiting';
  }

  private continueLabel(): string {
    if (this.request?.kind !== 'host_key') { return t('ssh.sshconnectionpreflightsheet.1fc1af', undefined, '继续', this.i18nRevision); }
    return this.request!.hostKeyChanged ? (this.replaceArmed ? t('ssh.sshconnectionpreflightsheet.c71db5', undefined, '确认更换并连接', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.880c12', undefined, '我已核对，继续', this.i18nRevision)) : t('ssh.sshconnectionpreflightsheet.fd2759', undefined, '信任并连接', this.i18nRevision);
  }

  @Builder hostKeyBody() {
    Text(this.request!.hostKeyHopIndex < 0 ? t('ssh.sshconnectionpreflightsheet.d24ba7', undefined, '目标主机', this.i18nRevision) :
      t('ssh.sshconnectionpreflightsheet.70c97b', undefined, '跳板机第 ', this.i18nRevision) + (this.request!.hostKeyHopIndex + 1).toString() + t('ssh.sshconnectionpreflightsheet.d21981', undefined, ' 跳', this.i18nRevision))
      .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
    // A tunnel names the device and the real target, never the placeholder address.
    Text(isRustDeskTunnelHostId(this.hostId) ? this.tunnelRouteLine() :
      this.request!.endpointHost + ':' + this.request!.endpointPort.toString())
      .fontSize(AppType.caption.size).fontColor(this.pal().text2).width('100%')
    AppBanner({ kind: this.request!.hostKeyChanged ? AppBannerKind.ERROR : AppBannerKind.WARNING,
      message: this.request!.hostKeyChanged ? t('ssh.sshconnectionpreflightsheet.51910c', undefined, '服务器指纹已变更，请通过可信渠道核对后再继续。', this.i18nRevision) :
        t('ssh.sshconnectionpreflightsheet.9fdcd7', undefined, '首次连接此主机，请核对指纹。确认信任后才会向该主机发送认证信息。', this.i18nRevision) })
    Column({ space: AppSpace.xs }) {
      Text(this.request!.hostKeyAlgorithm).fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%')
      Text(this.request!.hostKeyFingerprintSha256).fontSize(AppType.footnote.size)
        .lineHeight(AppType.footnote.lineHeight).fontFamily('monospace').fontColor(this.pal().text)
        .wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice).width('100%')
    }
    .width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
    .accessibilityGroup(true)
    .accessibilityText(t('ssh.sshconnectionpreflightsheet.df8143', undefined, '主机指纹 ', this.i18nRevision) + this.request!.hostKeyAlgorithm + ' ' + this.request!.hostKeyFingerprintSha256)
    if (this.request!.hostKeyChanged) {
      Text(t('ssh.sshconnectionpreflightsheet.58df2b', undefined, '原指纹：', this.i18nRevision) + (this.request!.expectedHostKeyFingerprintSha256 || t('ssh.sshconnectionpreflightsheet.563df6', undefined, '仅保存了原始主机密钥', this.i18nRevision)))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).wordBreak(WordBreak.BREAK_ALL)
        .copyOption(CopyOptions.LocalDevice).width('100%')
    }
  }

  @Builder phaseBody() {
    if (this.error.length > 0) {
      AppBanner({ kind: AppBannerKind.ERROR, message: this.error })
    } else if (this.credentialLabel.length > 0) {
      this.credentialPicker()
    } else if (this.secretTitle.length > 0) {
      Text(this.secretLabel).fontSize(AppType.footnote.size).fontColor(this.pal().text2).width('100%')
      AppFormField({ value: this.secretValue, placeholder: t('ssh.sshconnectionpreflightsheet.cf7624', undefined, '仅用于本次连接', this.i18nRevision), secure: true, enterKey: EnterKeyType.Go,
        onChange: (value: string): void => { this.secretValue = value; },
        onSubmit: (): void => { this.submit(); } })
    } else if (this.request !== null) {
      if (this.tunnelPrompt() !== null) {
        this.tunnelPromptBody()
      } else if (this.request!.kind === 'host_key') {
        this.hostKeyBody()
      } else {
        Text(this.request!.hop || this.request!.targetHost).fontSize(AppType.caption.size)
          .fontColor(this.pal().text2).width('100%')
        Text(this.request!.name + '\n' + this.request!.instruction)
          .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text)
          .width('100%')
        Column({ space: AppSpace.md }) {
          ForEach(this.request!.prompts, (prompt: SshAuthPrompt, index: number): void => {
            AppFormField({ label: prompt.text || t('ssh.sshconnectionpreflightsheet.7c2a6f', undefined, '请输入认证信息', this.i18nRevision), value: index < this.values.length ? this.values[index] : '',
              placeholder: prompt.echo ? t('ssh.sshconnectionpreflightsheet.6796d9', undefined, '输入对方要求的内容', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.9d48ea', undefined, '密码或验证码', this.i18nRevision), secure: !prompt.echo,
              onChange: (value: string): void => {
                const values: string[] = this.values.slice(); values[index] = value; this.values = values;
              },
              onSubmit: (): void => { this.submit(); } })
          }, (_prompt: SshAuthPrompt, index: number): string => index.toString())
        }.width('100%')
      }
    } else {
      Row({ space: AppSpace.md }) {
        LoadingProgress().width(AppSize.spinnerMd).height(AppSize.spinnerMd).color(appUiButtonFill(this.accent))
          .accessibilityLevel('no')
        Text(t('ssh.sshconnectionpreflightsheet.721a4f', undefined, '鉴权通过后打开终端', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
      }.width('100%')
    }
  }

  private cancelSession(): void {
    if (this.externalController !== null) {
      this.externalController.cancel();
    } else {
      this.connection?.cancel();
    }
    this.onCancel();
  }

  build() {
    Column() {
      AppSheetHeader({ title: this.sheetTitle(), subtitle: this.hostLabel, horizontalPadding: 0,
        onClose: (): void => { this.cancelSession(); } })
      Scroll() {
        Column({ space: AppSpace.lg }) {
          if (isRustDeskTunnelHostId(this.hostId)) { this.tunnelSteps() }
          Stack({ alignContent: Alignment.Top }) {
            ForEach([this.phaseKey()], (_phase: string): void => {
              Column({ space: AppSpace.lg }) {
                this.phaseBody()
              }.width('100%').transition(AppMotion.fadeTransition())
            }, (phase: string): string => phase)
          }.width('100%')
        }.width('100%')
      }.width('100%').constraintSize({
        maxHeight: Math.max(64, Math.min(420, this.viewportHeight - this.keyboardHeightVp - 160))
      }).scrollBar(BarState.Auto).align(Alignment.Top)
      Row({ space: AppSpace.md }) {
        AppButton({ label: this.error.length > 0 ? t('ssh.sshconnectionpreflightsheet.6c14bd', undefined, '关闭', this.i18nRevision) : t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY,
          buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.cancelSession(); } }).layoutWeight(1)
        if (this.error.length === 0 && (this.request !== null || this.secretTitle.length > 0 ||
          this.credentialLabel.length > 0) && !(this.tunnelPrompt() !== null && this.tunnelPrompt()!.field === 'wait')) {
          // The second tap on a changed fingerprint replaces the trusted key: it turns red before that tap.
          AppButton({ label: this.continueLabel(),
            kind: this.request?.kind === 'host_key' && this.request!.hostKeyChanged && this.replaceArmed ?
              AppButtonKind.DANGER : AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: this.credentialLabel.length === 0 || this.credentialReady(),
            onTap: (): void => { this.submit(); } }).layoutWeight(1)
            .transition(AppMotion.fadeTransition())
        }
      }.width('100%').padding({ top: AppSpace.lg })
    }
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.sheetPadding })
    .width('100%').backgroundColor(this.pal().sheetBg)
  }
}
