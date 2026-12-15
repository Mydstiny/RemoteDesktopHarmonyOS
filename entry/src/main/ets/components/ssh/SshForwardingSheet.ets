import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { RemoteSessionInputOwner, withRemoteInputDialog } from '../../services/RemoteSessionInputOwner';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppButtonKind, appButtonColors } from '../ui/AppButton';
import {
  formatEndpointFieldsHostPort,
  formatListenerHostPort
} from '../../services/EndpointAddressPolicy';
import {
  resolveSshForwardingEditorSheetLayout,
  SshForwardingMode,
  SshForwardingProfile,
  SshForwardingSheetLayout,
  SshForwardingStartPolicy
} from '../../services/SshForwardingPolicy';
import {
  SshForwardingDraft,
  SshForwardingDraftResult,
  buildSshForwardingProfile,
  defaultSshForwardingDraft,
  makeSshForwardingProfileId,
  sshForwardingDraftFromProfile,
  sshForwardingModeLabel
} from '../../services/SshForwardingEditorPolicy';
import {
  SshForwardingRuntimeRecord,
  SshForwardingRuntimeState
} from '../../services/SshForwardingRuntimeStore';
import { SshModalCoordinator, SshModalDecision } from '../../services/SshModalCoordinator';
import {
  appUiButtonFill, appUiLayer, appUiOnAccentText, appUiSwitchOnColor, appUiTint
} from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { liquidSwitch } from '../ui/LiquidSwitch';

/** One object, so ArkUI passes it by reference and a field follows the rule that is selected. */
interface ForwardingFieldArgs {
  id: string;
  title: string;
  value: string;
  hint: string;
  disabled: boolean;
  change: (value: string) => void;
}

@Component
export struct SshForwardingSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @Prop @Watch('onProfilesChanged') profiles: SshForwardingProfile[] = [];
  @Prop runtimes: SshForwardingRuntimeRecord[] = [];
  @Prop connected: boolean = false;
  @Prop hostLabel: string = '';
  @Prop statusMessage: string = '';
  @Prop viewportWidthVp: number = 0;
  @Prop viewportHeightVp: number = 0;
  @Prop phone: boolean = true;
  onClose: () => void = (): void => {};
  onSave: (profile: SshForwardingProfile) => void = (_profile: SshForwardingProfile): void => {};
  onStart: (profileId: string) => void = (_profileId: string): void => {};
  onStop: (profileId: string) => void = (_profileId: string): void => {};
  onRemove: (profileId: string) => void = (_profileId: string): void => {};
  onRefresh: () => void = (): void => {};

  @State selectedProfileId: string = '';
  @State draft: SshForwardingDraft = defaultSshForwardingDraft('local', 'ssh-forward-new');
  @State editorMessage: string = '';
  @State dirty: boolean = false;
  @State showRuleEditorSheet: boolean = false;
  @State ruleEditorMountToken: number = 0;
  @State ruleEditorCreating: boolean = true;
  private idNonce: number = 0;
  private ruleEditorCoordinator: SshModalCoordinator = new SshModalCoordinator();
  private pendingEditorProfileId: string = '';
  private restoreProfileId: string = '';
  private restoreDraft: SshForwardingDraft = defaultSshForwardingDraft('local', 'ssh-forward-restore');
  private restoreDirty: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private ruleEditorSheetLayout(): SshForwardingSheetLayout {
    return resolveSshForwardingEditorSheetLayout(
      this.viewportWidthVp, this.viewportHeightVp, this.phone);
  }

  private ruleEditorSheetWidth(): Dimension {
    const layout: SshForwardingSheetLayout = this.ruleEditorSheetLayout();
    return layout.bottomAnchored ? '100%' : layout.widthVp;
  }

  private newId(): string {
    this.idNonce++;
    return makeSshForwardingProfileId(Date.now(), this.idNonce);
  }

  private cloneDraft(value: SshForwardingDraft): SshForwardingDraft {
    return {
      id: value.id, mode: value.mode, bindHost: value.bindHost,
      bindPortText: value.bindPortText, targetHost: value.targetHost,
      targetPortText: value.targetPortText, maxConnectionsText: value.maxConnectionsText,
      maxBytesText: value.maxBytesText, enabled: value.enabled,
      startPolicy: value.startPolicy, allowPublicBind: value.allowPublicBind
    };
  }

  private mutateDraft(update: (draft: SshForwardingDraft) => void): void {
    const next: SshForwardingDraft = this.cloneDraft(this.draft);
    update(next);
    this.draft = next;
    this.dirty = true;
    this.editorMessage = '';
  }

  private selectProfile(profile: SshForwardingProfile): void {
    this.selectedProfileId = profile.id;
    this.draft = sshForwardingDraftFromProfile(profile);
    this.dirty = false;
    this.editorMessage = '';
  }

  private createProfile(mode: SshForwardingMode = 'local'): void {
    this.selectedProfileId = '';
    this.draft = defaultSshForwardingDraft(mode, this.newId());
    this.dirty = true;
    this.editorMessage = '';
  }

  private mountRuleEditor(decision: SshModalDecision): void {
    this.restoreProfileId = this.selectedProfileId;
    this.restoreDraft = this.cloneDraft(this.draft);
    this.restoreDirty = this.dirty;
    const profile: SshForwardingProfile | undefined = this.profiles.find(
      (item: SshForwardingProfile): boolean => item.id === this.pendingEditorProfileId);
    if (profile === undefined) {
      this.ruleEditorCreating = true;
      this.createProfile('local');
    } else {
      this.ruleEditorCreating = false;
      this.selectProfile(profile);
    }
    this.ruleEditorMountToken = decision.token;
    this.showRuleEditorSheet = true;
  }

  private openNewRuleEditor(): void {
    this.pendingEditorProfileId = '';
    const decision: SshModalDecision = this.ruleEditorCoordinator.requestOpen();
    if (decision.mount) { this.mountRuleEditor(decision); }
  }

  private openProfileRuleEditor(profile: SshForwardingProfile): void {
    if (this.runtimeActive(this.runtimeFor(profile.id))) {
      this.editorMessage = t('ssh.sshforwardingsheet.b8d41a', undefined, '运行中的规则需要先停止，再编辑。', this.i18nRevision);
      return;
    }
    this.pendingEditorProfileId = profile.id;
    const decision: SshModalDecision = this.ruleEditorCoordinator.requestOpen();
    if (decision.mount) { this.mountRuleEditor(decision); }
  }

  private restoreRuleEditorSelection(): void {
    this.selectedProfileId = this.restoreProfileId;
    this.draft = this.cloneDraft(this.restoreDraft);
    this.dirty = this.restoreDirty;
    this.editorMessage = '';
  }

  private closeNewRuleEditor(restore: boolean): void {
    const decision: SshModalDecision = this.ruleEditorCoordinator.requestClose();
    if (!decision.dismiss) { return; }
    if (restore) { this.restoreRuleEditorSelection(); }
    this.showRuleEditorSheet = false;
  }

  private onRuleEditorAppear(token: number): void {
    this.ruleEditorCoordinator.noteAppeared(token);
  }

  private onRuleEditorDisappear(token: number): void {
    const decision: SshModalDecision = this.ruleEditorCoordinator.noteDisappeared(token);
    if (decision.mount) { this.mountRuleEditor(decision); }
  }

  private onProfilesChanged(): void {
    if (this.profiles.length === 0) {
      if (!this.showRuleEditorSheet) {
        this.selectedProfileId = '';
        this.dirty = false;
        this.editorMessage = '';
      }
      return;
    }
    const selected: SshForwardingProfile | undefined = this.profiles.find(
      (profile: SshForwardingProfile): boolean => profile.id === this.selectedProfileId);
    if (selected !== undefined && !this.dirty) {
      this.draft = sshForwardingDraftFromProfile(selected);
    } else if (this.selectedProfileId.length > 0 && selected === undefined) {
      this.selectProfile(this.profiles[0]);
    }
  }

  private runtimeFor(profileId: string): SshForwardingRuntimeRecord | null {
    const runtime: SshForwardingRuntimeRecord | undefined = this.runtimes.find(
      (item: SshForwardingRuntimeRecord): boolean => item.profileId === profileId);
    return runtime === undefined ? null : runtime;
  }

  private runtimeActive(runtime: SshForwardingRuntimeRecord | null): boolean {
    return runtime !== null && (runtime.state === 'starting' || runtime.state === 'listening' ||
      runtime.state === 'stopping');
  }

  private selectedRuntime(): SshForwardingRuntimeRecord | null {
    return this.runtimeFor(this.selectedProfileId);
  }

  private selectedProfile(): SshForwardingProfile | null {
    const selected: SshForwardingProfile | undefined = this.profiles.find(
      (profile: SshForwardingProfile): boolean => profile.id === this.selectedProfileId);
    return selected === undefined ? null : selected;
  }

  private selectMode(mode: SshForwardingMode): void {
    if (this.runtimeActive(this.selectedRuntime())) { return; }
    this.mutateDraft((draft: SshForwardingDraft): void => {
      draft.mode = mode;
      if (mode === 'dynamic') {
        draft.targetHost = '';
        draft.targetPortText = '';
      } else {
        if (draft.targetHost.trim().length === 0) { draft.targetHost = '127.0.0.1'; }
        if (draft.targetPortText.trim().length === 0) { draft.targetPortText = '22'; }
      }
    });
  }

  private saveDraft(closeRuleEditor: boolean = false): void {
    if (this.runtimeActive(this.selectedRuntime())) {
      this.editorMessage = t('ssh.sshforwardingsheet.1117e5', undefined, '运行中的规则需要先停止，再修改或保存。', this.i18nRevision);
      return;
    }
    const result: SshForwardingDraftResult = buildSshForwardingProfile(this.draft);
    if (!result.valid) {
      this.editorMessage = result.message;
      return;
    }
    this.selectedProfileId = result.profile.id;
    this.dirty = false;
    this.editorMessage = '';
    this.onSave(result.profile);
    if (closeRuleEditor) { this.closeNewRuleEditor(false); }
  }

  private stateLabel(state: SshForwardingRuntimeState): string {
    if (state === 'configured') { return t('ssh.sshforwardingsheet.dc7cd2', undefined, '已配置', this.i18nRevision); }
    if (state === 'starting') { return t('ssh.sshforwardingsheet.7e0798', undefined, '启动中', this.i18nRevision); }
    if (state === 'listening') { return t('ssh.sshforwardingsheet.5af555', undefined, '监听中', this.i18nRevision); }
    if (state === 'stopping') { return t('ssh.sshforwardingsheet.434eb8', undefined, '停止中', this.i18nRevision); }
    if (state === 'failed') { return t('ssh.sshforwardingsheet.3e3c80', undefined, '失败', this.i18nRevision); }
    if (state === 'stale' || state === 'needsRebind') { return t('ssh.sshforwardingsheet.1dc1b8', undefined, '等待恢复', this.i18nRevision); }
    return t('ssh.sshforwardingsheet.75dddf', undefined, '已停止', this.i18nRevision);
  }

  private stateColor(state: SshForwardingRuntimeState): string {
    if (state === 'listening') { return this.pal().success; }
    if (state === 'failed' || state === 'stale') { return this.pal().danger; }
    if (state === 'starting' || state === 'stopping' || state === 'needsRebind') {
      return this.pal().editColor;
    }
    return this.pal().text3;
  }

  private formatBytes(value: number): string {
    if (value >= 1024 * 1024 * 1024) { return (value / (1024 * 1024 * 1024)).toFixed(1) + ' GB'; }
    if (value >= 1024 * 1024) { return (value / (1024 * 1024)).toFixed(1) + ' MB'; }
    if (value >= 1024) { return (value / 1024).toFixed(1) + ' KB'; }
    return Math.max(0, Math.floor(value)).toString() + ' B';
  }

  private profileSummary(profile: SshForwardingProfile): string {
    const bind: string = formatListenerHostPort(profile.bindHost, profile.bindPort);
    if (profile.mode === 'dynamic') { return bind + ' · SOCKS5'; }
    return bind + ' → ' + formatEndpointFieldsHostPort(profile.targetHost, profile.targetPort);
  }

  /** The sheet is as tall as its content; only what the window cannot hold scrolls. */
  private bodyMaxVp(): number {
    const viewport: number = this.viewportHeightVp > 0 ? this.viewportHeightVp : 720;
    return Math.max(160, Math.min(620, viewport - 150));
  }

  @Builder private field(args: ForwardingFieldArgs) {
    Column({ space: AppSpace.sm }) {
      Text(args.title).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      TextInput({ text: args.value, placeholder: args.hint })
        .id(args.id)
        .width('100%').height(AppSize.minTouchTarget).fontSize(AppType.body.size).fontColor(this.pal().text)
        .placeholderColor(this.pal().text3).backgroundColor(this.pal().surface)
        .borderRadius(AppRadius.md).padding({ left: AppSpace.lg, right: AppSpace.lg }).enabled(!args.disabled)
        // Desktop sheets do not implicitly grant touch focus to TextInput on
        // API 23/26. Keep every forwarding field keyboard-focusable so a
        // pointer click cannot fall through to the terminal surface.
        .focusable(!args.disabled).focusOnTouch(!args.disabled).enableKeyboardOnFocus(!args.disabled)
        .focusBox({
          margin: LengthMetrics.vp(AppStroke.thin),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .accessibilityDescription(args.title)
        .opacity(args.disabled ? 0.58 : 1)
        .onClick((): void => {
          if (args.disabled) { return; }
          const focusId: string = args.id;
          setTimeout((): void => {
            try { focusControl.requestFocus(focusId); } catch (_err) {}
          }, 32);
        })
        // Selecting another rule also writes the text: only a real edit marks the draft as changed.
        .onChange((value: string): void => { if (value !== args.value) { args.change(value); } })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  private modeIndex(): number {
    if (this.draft.mode === 'remote') { return 1; }
    if (this.draft.mode === 'dynamic') { return 2; }
    return 0;
  }

  private modeAt(index: number): SshForwardingMode {
    if (index === 1) { return 'remote'; }
    if (index === 2) { return 'dynamic'; }
    return 'local';
  }

  /** The other modes cannot be picked while the selected rule runs; the chosen one stays readable. */
  private disabledModes(): number[] {
    if (!this.runtimeActive(this.selectedRuntime())) { return []; }
    return [0, 1, 2].filter((index: number): boolean => index !== this.modeIndex());
  }

  @Builder private switchRow(title: string, detail: string, detailDanger: boolean) {
    Column({ space: AppSpace.xxs }) {
      Text(title).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text)
      if (detail.length > 0) {
        Text(detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(detailDanger ? this.pal().danger : this.pal().text2)
      }
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }

  @Builder private profileList() {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.md }) {
        Text(t('ssh.sshforwardingsheet.ae8852', undefined, '转发规则', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .layoutWeight(1)
        SshForwardingButton({ label: t('ssh.sshforwardingsheet.0cda8d', undefined, '新建', this.i18nRevision), kind: AppButtonKind.TONAL, small: true, symbol: $r('sys.symbol.plus'),
          a11yLabel: t('ssh.sshforwardingsheet.83c7e7', undefined, '新建转发规则', this.i18nRevision), onTap: (): void => { this.openNewRuleEditor(); } })
      }.width('100%')
      if (this.profiles.length === 0) {
        Column({ space: AppSpace.sm }) {
          Text(t('ssh.sshforwardingsheet.0404a1', undefined, '还没有转发规则', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
          Text(t('ssh.sshforwardingsheet.16d656', undefined, '点「新建」添加规则', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
        }.width('100%').padding(AppSpace.xl).backgroundColor(this.pal().surface).borderRadius(AppRadius.lg)
      } else {
        ForEach(this.profiles, (profile: SshForwardingProfile): void => {
          SshForwardingProfileRow({
            title: sshForwardingModeLabel(profile.mode) + ' · ' + profile.bindPort.toString(),
            summary: this.profileSummary(profile),
            dotColor: this.stateColor(this.runtimeFor(profile.id)?.state ?? 'stopped'),
            selected: this.selectedProfileId === profile.id,
            onTap: (): void => { this.selectProfile(profile); }
          })
        }, (profile: SshForwardingProfile): string => 'ssh-forward-profile-' + profile.id + ':' +
          sshForwardingModeLabel(profile.mode) + ':' + this.profileSummary(profile) + ':' +
          (this.runtimeFor(profile.id)?.state ?? 'stopped') + (this.selectedProfileId === profile.id ? ':on' : ''))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private runtimeCard() {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.sm }) {
        Text(t('ssh.sshforwardingsheet.2a4080', undefined, '运行状态', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .layoutWeight(1)
        Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppSpace.xs)
          .backgroundColor(this.stateColor(this.selectedRuntime()?.state ?? 'stopped'))
          .animation(AppMotion.ease(AppMotion.quick))
        Text(this.selectedRuntime() === null ? t('ssh.sshforwardingsheet.5464ac', undefined, '未启动', this.i18nRevision) : this.stateLabel(this.selectedRuntime()!.state))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2)
      }.width('100%')
      if (this.selectedRuntime() !== null) {
        Text(t('ssh.sshforwardingsheet.b79161', undefined, '监听 ', this.i18nRevision) + formatListenerHostPort(this.selectedRuntime()!.actualBindHost,
          this.selectedRuntime()!.actualBindPort, 'runtime'))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).width('100%')
        Row() {
          Text(t('ssh.sshforwardingsheet.be8aec', undefined, '连接 ', this.i18nRevision) + this.selectedRuntime()!.activeConnections.toString()).fontSize(AppType.caption.size)
            .fontColor(this.pal().text3).layoutWeight(1)
          Text(t('ssh.sshforwardingsheet.ba6956', undefined, '流量 ', this.i18nRevision) + this.formatBytes(this.selectedRuntime()!.transferredBytes)).fontSize(AppType.caption.size)
            .fontColor(this.pal().text3)
        }.width('100%')
        if (this.selectedRuntime()!.lastError !== 0) {
          Text(t('ssh.sshforwardingsheet.c125d0', undefined, '错误码 ', this.i18nRevision) + this.selectedRuntime()!.lastError.toString()).fontSize(AppType.caption.size)
            .fontColor(this.pal().danger).width('100%')
        }
      } else {
        Text(t('ssh.sshforwardingsheet.e3ac06', undefined, '运行中的转发只属于当前 SSH 会话，重新连接后按启动策略恢复。', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
          .width('100%')
      }
    }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)
      .alignItems(HorizontalAlign.Start)
  }

  /** Every refusal SshTerminal reports opens with this word, in either language. */
  private statusFailed(): boolean {
    return this.statusMessage.startsWith('失败') || this.statusMessage.startsWith('Failed');
  }

  @Builder private messages() {
    if (this.editorMessage.length > 0) {
      Text(this.editorMessage).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().danger).width('100%')
    }
    if (this.statusMessage.length > 0) {
      Text(this.statusMessage).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.statusFailed() ? this.pal().danger : this.pal().text2)
        .width('100%')
    }
  }

  @Builder private editor(creating: boolean = false) {
    Scroll() {
      Column({ space: AppSpace.lg }) {
        SlidingSegment({
          labels: ['Local', 'Remote', 'Dynamic'],
          selected: this.modeIndex(),
          disabled: this.disabledModes(),
          tone: SlidingSegmentTone.ACCENT, itemHeight: 38,
          a11yPrefix: t('ssh.sshforwardingsheet.50d166', undefined, '转发模式：', this.i18nRevision).replace(/[：:]\s*$/, ''),
          onSelect: (index: number): void => { this.selectMode(this.modeAt(index)); },
          // A tap on the chosen mode reaches the owner too: it marks the draft edited.
          onReselect: (index: number): void => { this.selectMode(this.modeAt(index)); }
        })

        Text(this.draft.mode === 'local'
          ? t('ssh.sshforwardingsheet.42fef6', undefined, '设备本地监听，经当前 SSH 主机连接目标地址。', this.i18nRevision)
          : (this.draft.mode === 'remote'
            ? t('ssh.sshforwardingsheet.01713c', undefined, 'SSH 主机远端监听，连接回设备可访问的目标地址。', this.i18nRevision)
            : t('ssh.sshforwardingsheet.297a6e', undefined, '设备本地提供 SOCKS5 CONNECT 代理，经当前 SSH 会话出站。', this.i18nRevision)))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
          .width('100%')

        Row({ space: AppSpace.lg }) {
          Column() {
            this.field({ id: 'sshForwardingBindHost', title: t('ssh.sshforwardingsheet.4fc129', undefined, '监听地址', this.i18nRevision),
                value: this.draft.bindHost, hint: '127.0.0.1', disabled: this.runtimeActive(this.selectedRuntime()),
                change: (value: string): void => {
                  this.mutateDraft((draft: SshForwardingDraft): void => { draft.bindHost = value; });
                } })
          }.layoutWeight(2)
          Column() {
            this.field({ id: 'sshForwardingBindPort', title: t('ssh.sshforwardingsheet.7e95f4', undefined, '监听端口', this.i18nRevision),
                value: this.draft.bindPortText, hint: this.draft.mode === 'dynamic' ? '1080' : '8022', disabled: this.runtimeActive(this.selectedRuntime()),
                change: (value: string): void => {
                  this.mutateDraft((draft: SshForwardingDraft): void => { draft.bindPortText = value; });
                } })
          }.layoutWeight(1)
        }.width('100%')

        if (this.draft.mode !== 'dynamic') {
          Row({ space: AppSpace.lg }) {
            Column() {
              this.field({ id: 'sshForwardingTargetHost', title: t('ssh.sshforwardingsheet.a339fe', undefined, '目标地址', this.i18nRevision),
                  value: this.draft.targetHost, hint: '127.0.0.1', disabled: this.runtimeActive(this.selectedRuntime()),
                  change: (value: string): void => {
                    this.mutateDraft((draft: SshForwardingDraft): void => { draft.targetHost = value; });
                  } })
            }.layoutWeight(2)
            Column() {
              this.field({ id: 'sshForwardingTargetPort', title: t('ssh.sshforwardingsheet.5eed08', undefined, '目标端口', this.i18nRevision),
                  value: this.draft.targetPortText, hint: '22', disabled: this.runtimeActive(this.selectedRuntime()),
                  change: (value: string): void => {
                    this.mutateDraft((draft: SshForwardingDraft): void => { draft.targetPortText = value; });
                  } })
            }.layoutWeight(1)
          }.width('100%')
        }

        Row({ space: AppSpace.lg }) {
          Column() {
            this.field({ id: 'sshForwardingMaxConnections', title: t('ssh.sshforwardingsheet.6827f6', undefined, '最大连接数', this.i18nRevision),
                value: this.draft.maxConnectionsText, hint: '16', disabled: this.runtimeActive(this.selectedRuntime()),
                change: (value: string): void => {
                  this.mutateDraft((draft: SshForwardingDraft): void => { draft.maxConnectionsText = value; });
                } })
          }.layoutWeight(1)
          Column() {
            this.field({ id: 'sshForwardingMaxBytes', title: t('ssh.sshforwardingsheet.379dc3', undefined, '流量上限（字节）', this.i18nRevision),
                value: this.draft.maxBytesText, hint: t('ssh.sshforwardingsheet.8b11fb', undefined, '留空表示不限', this.i18nRevision), disabled: this.runtimeActive(this.selectedRuntime()),
                change: (value: string): void => {
                  this.mutateDraft((draft: SshForwardingDraft): void => { draft.maxBytesText = value; });
                } })
          }.layoutWeight(2)
        }.width('100%')

        Row({ space: AppSpace.lg }) {
          this.switchRow(t('ssh.sshforwardingsheet.843986', undefined, '连接后自动启动', this.i18nRevision), t('ssh.sshforwardingsheet.a2fad3', undefined, '每次重新连接后自动恢复监听', this.i18nRevision), false)
          Toggle({ type: ToggleType.Switch,
            isOn: this.draft.startPolicy === 'onSessionReady' })
            .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text), true))
            .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text)).enabled(!this.runtimeActive(this.selectedRuntime()))
            .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
            .opacity(this.runtimeActive(this.selectedRuntime()) ? 0.45 : 1)
            .accessibilityText(t('ssh.sshforwardingsheet.843986', undefined, '连接后自动启动', this.i18nRevision))
            .onChange((enabled: boolean): void => {
              this.mutateDraft((draft: SshForwardingDraft): void => {
                draft.startPolicy = enabled ? 'onSessionReady' : 'manual';
              });
            })
        }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })

        Row({ space: AppSpace.lg }) {
          this.switchRow(t('ssh.sshforwardingsheet.ee3b36', undefined, '允许其他设备访问', this.i18nRevision), t('ssh.sshforwardingsheet.56919a', undefined, '可能向局域网或公网暴露端口，保存时会再次确认。', this.i18nRevision), true)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.allowPublicBind })
            .contentModifier(liquidSwitch(this.pal().danger, true))
            .selectedColor(this.pal().danger).enabled(!this.runtimeActive(this.selectedRuntime()))
            .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
            .opacity(this.runtimeActive(this.selectedRuntime()) ? 0.45 : 1)
            .accessibilityText(t('ssh.sshforwardingsheet.ee3b36', undefined, '允许其他设备访问', this.i18nRevision))
            .onChange((enabled: boolean): void => {
              this.mutateDraft((draft: SshForwardingDraft): void => { draft.allowPublicBind = enabled; });
            })
        }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })

        Row({ space: AppSpace.lg }) {
          this.switchRow(t('ssh.sshforwardingsheet.5b9fa6', undefined, '规则已启用', this.i18nRevision), '', false)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.enabled })
            .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text), true))
            .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text)).enabled(!this.runtimeActive(this.selectedRuntime()))
            .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
            .opacity(this.runtimeActive(this.selectedRuntime()) ? 0.45 : 1)
            .accessibilityText(t('ssh.sshforwardingsheet.5b9fa6', undefined, '规则已启用', this.i18nRevision))
            .onChange((enabled: boolean): void => {
              this.mutateDraft((draft: SshForwardingDraft): void => { draft.enabled = enabled; });
            })
        }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget + AppSpace.xs })

        this.messages()

        if (!creating) { this.runtimeCard() }

        if (creating) {
          Row({ space: AppSpace.md }) {
            SshForwardingButton({ label: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.closeNewRuleEditor(true); } }).layoutWeight(1)
            SshForwardingButton({ label: this.ruleEditorCreating ? t('ssh.sshforwardingsheet.6f99bc', undefined, '创建规则', this.i18nRevision) : t('ssh.sshkeymanagersheet.60b4ae', undefined, '保存修改', this.i18nRevision), kind: AppButtonKind.PRIMARY,
              stretch: true, onTap: (): void => { this.saveDraft(true); } }).layoutWeight(1)
          }.width('100%')
        } else {
          Row({ space: AppSpace.md }) {
            SshForwardingButton({ label: t('ssh.sshaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
              isEnabled: !this.runtimeActive(this.selectedRuntime()),
              onTap: (): void => { this.saveDraft(); } }).layoutWeight(1)
            if (this.runtimeActive(this.selectedRuntime())) {
              SshForwardingButton({ label: t('ssh.sshforwardingsheet.a17f70', undefined, '停止', this.i18nRevision), kind: AppButtonKind.DANGER, stretch: true,
                onTap: (): void => { this.onStop(this.selectedProfileId); } }).layoutWeight(1)
            } else {
              SshForwardingButton({ label: t('ssh.sshforwardingsheet.ebd26d', undefined, '启动', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
                isEnabled: this.connected && this.selectedProfile() !== null && !this.dirty && this.draft.enabled,
                onTap: (): void => { this.onStart(this.selectedProfileId); } }).layoutWeight(1)
            }
            SshForwardingButton({ label: t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision), kind: AppButtonKind.DANGER,
              isEnabled: this.selectedProfile() !== null,
              onTap: (): void => { this.onRemove(this.selectedProfileId); } })
          }.width('100%')
        }
      }.width('100%').padding({ bottom: AppSpace.xxl }).alignItems(HorizontalAlign.Start)
    }.width('100%').constraintSize({ maxHeight: this.bodyMaxVp() }).scrollBar(BarState.Auto).align(Alignment.Top)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
  }

  @Builder private emptyEditor() {
    Column({ space: AppSpace.lg }) {
      SymbolGlyph($r('sys.symbol.arrow_left_arrow_right')).fontSize(AppSize.iconXl).fontColor([this.pal().text3])
        .accessibilityLevel('no')
      Text(this.profiles.length === 0 ? t('ssh.sshforwardingsheet.0404a1', undefined, '还没有转发规则', this.i18nRevision) : t('ssh.sshforwardingsheet.f5a1f1', undefined, '选择或新建转发规则', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text)
      Text(this.profiles.length === 0
        ? t('ssh.sshforwardingsheet.914caf', undefined, '新建 Local、Remote 或 Dynamic 规则后，可在这里查看状态并启动。', this.i18nRevision)
        : t('ssh.sshforwardingsheet.1b176b', undefined, '在左侧选择规则编辑，或点「新建」添加', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .textAlign(TextAlign.Center).constraintSize({ maxWidth: 360 })
      SshForwardingButton({ label: t('ssh.sshforwardingsheet.eae3b2', undefined, '新建规则', this.i18nRevision), kind: AppButtonKind.PRIMARY, symbol: $r('sys.symbol.plus'),
        a11yLabel: t('ssh.sshforwardingsheet.83c7e7', undefined, '新建转发规则', this.i18nRevision), onTap: (): void => { this.openNewRuleEditor(); } })
    }.width('100%').justifyContent(FlexAlign.Center).padding({ top: AppSpace.xxl, bottom: AppSpace.xxl })
  }

  @Builder private detailRow($$: ForwardingDetailRowArgs) {
    Row({ space: AppSpace.md }) {
      Text($$.label).fontSize(AppType.caption.size).fontColor(this.pal().text3).layoutWeight(1)
      Text($$.value).fontSize(AppType.caption.size).fontColor(this.pal().text)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%')
  }

  @Builder private overviewPanel() {
    if (this.selectedProfile() === null) {
      this.emptyEditor()
    } else {
      Column({ space: AppSpace.lg }) {
        Row({ space: AppSpace.md }) {
          Column({ space: AppSpace.xs }) {
            Text(sshForwardingModeLabel(this.selectedProfile()!.mode) + t('ssh.sshforwardingsheet.c12ef4', undefined, ' 转发', this.i18nRevision))
              .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
              .fontColor(this.pal().text)
            Text(this.profileSummary(this.selectedProfile()!))
              .fontSize(AppType.caption.size).fontColor(this.pal().text2).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          SshForwardingButton({ label: t('ssh.sshforwardingsheet.a7f814', undefined, '编辑', this.i18nRevision), kind: AppButtonKind.TONAL, small: true,
            isEnabled: !this.runtimeActive(this.selectedRuntime()),
            onTap: (): void => { this.openProfileRuleEditor(this.selectedProfile()!); } })
        }.width('100%')

        Column({ space: AppSpace.md }) {
          // One object argument, so the values follow the selection (a by-value builder argument would not).
          this.detailRow({ label: t('ssh.sshforwardingsheet.4fc129', undefined, '监听地址', this.i18nRevision), value: formatListenerHostPort(this.selectedProfile()!.bindHost,
            this.selectedProfile()!.bindPort) })
          this.detailRow({ label: t('ssh.sshforwardingsheet.941f08', undefined, '目标', this.i18nRevision), value: this.selectedProfile()!.mode === 'dynamic' ? 'SOCKS5 CONNECT' :
            formatEndpointFieldsHostPort(this.selectedProfile()!.targetHost, this.selectedProfile()!.targetPort) })
          this.detailRow({ label: t('ssh.sshforwardingsheet.26190d', undefined, '启动策略', this.i18nRevision),
            value: this.selectedProfile()!.startPolicy === 'onSessionReady' ? t('ssh.sshforwardingsheet.843986', undefined, '连接后自动启动', this.i18nRevision) : t('ssh.sshforwardingsheet.ecbb2f', undefined, '手动启动', this.i18nRevision) })
        }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg).backgroundColor(this.pal().surface)

        this.runtimeCard()

        this.messages()

        Row({ space: AppSpace.md }) {
          if (this.runtimeActive(this.selectedRuntime())) {
            SshForwardingButton({ label: t('ssh.sshforwardingsheet.a17f70', undefined, '停止', this.i18nRevision), kind: AppButtonKind.DANGER, stretch: true,
              onTap: (): void => { this.onStop(this.selectedProfileId); } }).layoutWeight(1)
          } else {
            SshForwardingButton({ label: t('ssh.sshforwardingsheet.ebd26d', undefined, '启动', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
              isEnabled: this.connected && this.selectedProfile()!.enabled,
              onTap: (): void => { this.onStart(this.selectedProfileId); } }).layoutWeight(1)
          }
          SshForwardingButton({ label: t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision), kind: AppButtonKind.DANGER,
            onTap: (): void => { this.onRemove(this.selectedProfileId); } })
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }

  @Builder private sheetTitle($$: ForwardingSheetTitleArgs) {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Text($$.title).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight)
          .fontWeight(AppWeight.semibold).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text($$.subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SshForwardingButton({ symbol: $r('sys.symbol.xmark'), kind: AppButtonKind.SECONDARY, round: true,
        a11yLabel: $$.closeLabel, onTap: $$.close })
    }.width('100%').constraintSize({ minHeight: AppSize.sheetHeaderMinHeight - AppSpace.md })
  }

  @Builder private NewRuleEditorContent(token: number) {
    Column() {
      this.sheetTitle({ title: this.ruleEditorCreating ? t('ssh.sshforwardingsheet.93a095', undefined, '添加转发规则', this.i18nRevision) : t('ssh.sshforwardingsheet.0504ff', undefined, '编辑转发规则', this.i18nRevision),
        subtitle: t('ssh.sshforwardingsheet.0744b2', undefined, '选择 Local、Remote 或 Dynamic，并确认监听范围。', this.i18nRevision), closeLabel: t('ssh.sshforwardingsheet.ad0e60', undefined, '关闭新建规则', this.i18nRevision),
        close: (): void => { this.closeNewRuleEditor(true); } })
      Divider().color(this.pal().divider).strokeWidth(AppStroke.hairline).margin({ bottom: AppSpace.lg })
      this.editor(true)
    }.width('100%')
      .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.lg, bottom: AppSpace.xl })
      .backgroundColor(this.pal().sheetBg)
      .onAppear((): void => { this.onRuleEditorAppear(token); })
  }

  aboutToAppear(): void {
    if (this.profiles.length > 0) {
      this.selectProfile(this.profiles[0]);
    } else {
      this.selectedProfileId = '';
      this.dirty = false;
      this.editorMessage = '';
    }
    this.onRefresh();
  }

  aboutToDisappear(): void {
    this.ruleEditorCoordinator.invalidate();
    this.showRuleEditorSheet = false;
  }

  build() {
    Column() {
      this.sheetTitle({ title: t('ssh.sshforwardingsheet.0e3a30', undefined, 'SSH 端口转发', this.i18nRevision), subtitle: (this.hostLabel.length > 0 ? this.hostLabel + ' · ' : '') +
        (this.connected ? t('ssh.sshforwardingsheet.8e7165', undefined, '会话已连接', this.i18nRevision) : t('ssh.sshforwardingsheet.06c3c6', undefined, '等待 SSH 会话', this.i18nRevision)), closeLabel: t('ssh.sshforwardingsheet.d3f0ad', undefined, '关闭端口转发', this.i18nRevision),
        close: (): void => { this.onClose(); } })

      Divider().color(this.pal().divider).strokeWidth(AppStroke.hairline).margin({ bottom: AppSpace.lg })

      if (this.profiles.length === 0) {
        this.emptyEditor()
      } else if (this.breakpoint === 'sm') {
        Scroll() {
          Row({ space: AppSpace.md }) {
            SshForwardingButton({ label: t('ssh.sshforwardingsheet.0cda8d', undefined, '新建', this.i18nRevision), kind: AppButtonKind.TONAL, symbol: $r('sys.symbol.plus'),
              a11yLabel: t('ssh.sshforwardingsheet.83c7e7', undefined, '新建转发规则', this.i18nRevision), onTap: (): void => { this.openNewRuleEditor(); } })
            ForEach(this.profiles, (profile: SshForwardingProfile): void => {
              SshForwardingButton({
                label: sshForwardingModeLabel(profile.mode) + ' ' + profile.bindPort.toString(),
                kind: this.selectedProfileId === profile.id ? AppButtonKind.PRIMARY : AppButtonKind.SECONDARY,
                selected: this.selectedProfileId === profile.id,
                onTap: (): void => { this.selectProfile(profile); }
              })
            }, (profile: SshForwardingProfile): string => 'ssh-forward-mobile-' + profile.id +
              (this.selectedProfileId === profile.id ? ':on' : ''))
          }.width('100%')
        }.width('100%').height(AppSize.controlXl).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        Scroll() { this.overviewPanel() }.width('100%').margin({ top: AppSpace.md })
          .constraintSize({ maxHeight: this.bodyMaxVp() }).scrollBar(BarState.Auto).align(Alignment.Top)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      } else {
        Row({ space: AppSpace.xl }) {
          Scroll() {
            this.profileList()
          }.width(270).constraintSize({ maxHeight: this.bodyMaxVp() }).scrollBar(BarState.Auto).align(Alignment.Top)
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .padding({ right: AppSpace.xs })
          Scroll() { this.overviewPanel() }.layoutWeight(1).constraintSize({ maxHeight: this.bodyMaxVp() })
            .scrollBar(BarState.Auto).align(Alignment.Top).padding({ left: AppSpace.xl })
            .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
            .border({ width: { left: AppStroke.hairline }, color: this.pal().divider })
        }.width('100%').alignItems(VerticalAlign.Top)
      }
    }.width('100%')
      .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.lg, bottom: AppSpace.xl })
      .backgroundColor(this.pal().sheetBg)
      .bindSheet($$this.showRuleEditorSheet,
        this.NewRuleEditorContent(this.ruleEditorMountToken), {
          onWillAppear: (): void => { this.sessionInputOwner.appeared('SshForwardingSheet:Sheet:showRuleEditorSheet'); },
        height: SheetSize.FIT_CONTENT,
        preferType: this.ruleEditorSheetLayout().bottomAnchored
          ? SheetType.BOTTOM : SheetType.CENTER,
        width: this.ruleEditorSheetWidth(),
        dragBar: this.ruleEditorSheetLayout().bottomAnchored,
        backgroundColor: this.pal().sheetBg,
        blurStyle: BlurStyle.NONE,
        showClose: false,
        maskColor: this.pal().scrim,
        onWillDismiss: (action: DismissSheetAction): void => {
          this.ruleEditorCoordinator.requestClose();
          this.restoreRuleEditorSelection();
          this.showRuleEditorSheet = false;
          action.dismiss();
        },
        onDisappear: (): void => { this.sessionInputOwner.disappeared('SshForwardingSheet:Sheet:showRuleEditorSheet');
          this.onRuleEditorDisappear(this.ruleEditorMountToken);
        }
      })
  }
}

interface ForwardingDetailRowArgs {
  label: string;
  value: string;
}

interface ForwardingSheetTitleArgs {
  title: string;
  subtitle: string;
  closeLabel: string;
  close: () => void;
}

/**
 * AppButton's look plus the shapes this sheet needs: `small` is a 32vp body inside a 44vp touch area, `round` draws an icon-only 44vp circle (the close control).
 */
@Component
struct SshForwardingButton {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop label: string = '';
  @Prop kind: AppButtonKind = AppButtonKind.SECONDARY;
  @Prop symbol: Resource | undefined = undefined;
  @Prop isEnabled: boolean = true;
  @Prop stretch: boolean = false;
  @Prop round: boolean = false;
  /** 32vp body inside a 44vp touch area, for buttons inside a row header. */
  @Prop small: boolean = false;
  @Prop selected: boolean = false;
  @Prop a11yLabel: string = '';
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private colors(): string[] { return appButtonColors(this.kind, this.pal(), this.accent, this.theme !== 'dark'); }

  private fill(): string {
    const base: string = this.colors()[0];
    if (!this.isEnabled) { return base; }
    if (this.pressed) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  private sidePadding(): number {
    if (this.round) { return 0; }
    return this.small ? AppSpace.lg : AppSpace.xl;
  }

  private bodyHeight(): number { return this.small ? AppSize.controlSm : AppSize.minTouchTarget; }

  private touchInset(): number { return Math.max(0, (AppSize.minTouchTarget - this.bodyHeight()) / 2); }

  build() {
    Row({ space: AppSpace.sm }) {
      if (this.symbol !== undefined) {
        SymbolGlyph(this.symbol as Resource).fontSize(this.small ? AppSize.iconSm : AppSize.iconMd)
          .fontColor([this.colors()[1]]).accessibilityLevel('no')
      }
      if (this.label.length > 0) {
        Text(this.label).fontSize(this.small ? AppType.footnote.size : AppType.body.size)
          .fontWeight(AppWeight.semibold).fontColor(this.colors()[1])
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
      }
    }
    .constraintSize({ minWidth: this.stretch ? '100%' : this.bodyHeight() })
    .height(this.bodyHeight())
    .padding({ left: this.sidePadding(), right: this.sidePadding() })
    .justifyContent(FlexAlign.Center)
    .borderRadius(this.round ? this.bodyHeight() / 2 : AppRadius.md)
    .backgroundColor(this.fill())
    .scale({ x: this.pressed ? 0.97 : 1, y: this.pressed ? 0.97 : 1 })
    .opacity(this.isEnabled ? 1 : 0.45)
    .animation(AppMotion.ease(AppMotion.instant))
    .responseRegion({ x: 0, y: -this.touchInset(), width: '100%', height: this.bodyHeight() + 2 * this.touchInset() })
    .focusable(this.isEnabled)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(this.a11yLabel.length > 0 ? this.a11yLabel : this.label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(this.selected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && this.isEnabled) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { if (this.isEnabled) { this.onTap(); } })
  }
}

/** One rule in the side list (Pad/PC): state dot, mode and port, summary; selectable with pointer, touch or keys. */
@Component
struct SshForwardingProfileRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop title: string = '';
  @Prop summary: string = '';
  @Prop dotColor: string = '';
  @Prop selected: boolean = false;
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private fill(): string {
    const base: string = this.selected ? this.pal().surface : 'rgba(0,0,0,0)';
    if (this.pressed) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  build() {
    Row({ space: AppSpace.md }) {
      Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppSpace.xs).backgroundColor(this.dotColor)
        .animation(AppMotion.ease(AppMotion.quick))
      Column({ space: AppSpace.xxs }) {
        Text(this.title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.summary).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').height(AppSize.settingsRowMinHeight).padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.fill())
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(this.summary + (this.selected ? t('ssh.sshforwardingsheet.2a9fe8', undefined, '，已选中', this.i18nRevision) : ''))
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.selected)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { this.onTap(); })
  }
}
