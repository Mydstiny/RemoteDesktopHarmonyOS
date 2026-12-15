/**
 * VNC Gateway / UltraVNC Repeater wizard.
 *
 * This flow is intentionally independent from RustDeskRelayPage's RustDesk
 * form. The page owns the Sheet lifecycle, while this component only returns
 * a typed VNC gateway payload and an optional write-only token.
 */
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentTextOnSurface } from '../../common/AppUiColorPolicy';
import { DataCrypto } from '../../services/DataCrypto';
import {
  VncGatewayValues, VncTransport, VncRepeaterMode,
  canonicalVncNetworkHost, validateVncGateway
} from '../../services/VncModelPolicy';
import { parseEndpointPortText } from '../../services/EndpointAddressPolicy';
import { VncGatewayView } from '../../services/VncGatewayService';
import { VncGatewayAvailability, vncGatewayAvailability } from '../../services/VncGatewayProtocolPolicy';
import {
  VNC_GATEWAY_ADD_STEP_COUNT,
  isVncGatewayTransportSelectable,
  nextVncFlowStep,
  previousVncFlowStep
} from '../../services/VncHostFlowPolicy';
import { VNC_SHEET_MAX_WIDTH } from '../../services/VncSheetLayoutPolicy';
import { protocolIcon } from '../../services/ProtocolIconPolicy';
import { HostAddHeader } from '../hostadd/HostAddHeader';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider } from '../ui/AppGroup';
import { AppConfirmOptions, appConfirm } from '../ui/AppFeedback';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** How far a step slides in from the side it comes from. */
const GATEWAY_STEP_SHIFT: number = 24;
/** Width of the label column in the summary. */
const GATEWAY_REVIEW_LABEL_WIDTH: number = 92;
/** Bottom inset of the pinned action bar (as VncSheetScaffold had it). */
const GATEWAY_FOOTER_SAFE_PADDING: number = AppSpace.lg + AppSpace.sm;

@Component
export struct VncGatewayAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialGateway: VncGatewayView | null = null;
  @Prop editingId: string = '';
  /** The relay sheet sizes to its content (FIT_CONTENT), like the VNC host-add sheet: no inner scroll viewport. */
  @Prop fitContent: boolean = false;
  /** Opened from 添加中继服务器's picker: the first step's back returns there, as the host-add flows do. */
  @Prop canReturnToProtocols: boolean = false;
  onBackToProtocols: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** Whether anything differs from how the flow opened (the page asks before throwing it away). */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onSave: (values: VncGatewayValues, id: string, accessToken: string,
    plainStorageConfirmed: boolean) => void =
    (_values: VncGatewayValues, _id: string, _accessToken: string,
      _plainStorageConfirmed: boolean): void => {};

  @State step: number = 0;
  /** Which way the last step change went, so the new step slides in from that side. */
  @State private stepForward: boolean = true;
  @State @Watch('reportDirty') label: string = '';
  @State @Watch('reportDirty') host: string = '';
  @State @Watch('reportDirty') portText: string = '5901';
  @State @Watch('reportDirty') path: string = '/vnc';
  @State @Watch('reportDirty') targetId: string = '';
  @State @Watch('reportDirty') transport: VncTransport = 'ultravnc_repeater';
  @State @Watch('reportDirty') repeaterMode: VncRepeaterMode = 'mode12';
  @State @Watch('reportDirty') tls: boolean = false;
  @State @Watch('reportDirty') gatewayEnabled: boolean = true;
  @State @Watch('reportDirty') accessToken: string = '';
  @State existingTokenConfigured: boolean = false;
  @State errorText: string = '';

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  /** The fields as the flow opened; a difference is unsaved input. */
  private draftBaseline: string = '';
  private draftDirty: boolean = false;

  aboutToAppear(): void {
    const gateway: VncGatewayView | null = this.initialGateway;
    if (gateway !== null) {
      this.label = gateway.label;
      this.host = gateway.host;
      this.portText = gateway.port.toString();
      this.path = gateway.path;
      this.targetId = gateway.targetId;
      this.transport = gateway.transport;
      this.repeaterMode = gateway.repeaterMode;
      this.tls = gateway.tls;
      this.gatewayEnabled = gateway.enabled;
      this.existingTokenConfigured = gateway.tokenConfigured;
    }
    this.draftBaseline = this.draftSnapshot();
  }

  private draftSnapshot(): string {
    return JSON.stringify([this.label, this.host, this.portText, this.path, this.targetId, this.transport,
      this.repeaterMode, this.tls, this.gatewayEnabled, this.accessToken]);
  }

  private reportDirty(): void {
    if (this.draftBaseline === '') { return; }
    const dirty: boolean = this.draftSnapshot() !== this.draftBaseline;
    if (dirty !== this.draftDirty) {
      this.draftDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  private isEditing(): boolean {
    return this.editingId.trim() !== '';
  }

  private stepTitle(): string {
    if (this.step === 0) { return t('vnc.vncgatewayaddflow.009c26', undefined, '地址与协议', this.i18nRevision); }
    return this.isEditing() ? t('vnc.vncgatewayaddflow.5c536d', undefined, '安全与确认更新', this.i18nRevision) : t('vnc.vncgatewayaddflow.282981', undefined, '安全与确认', this.i18nRevision);
  }

  private stepDetail(): string {
    if (this.step === 0) { return t('vnc.vncgatewayaddflow.2f453c', undefined, '选择 VNC 中继类型并填写服务器地址', this.i18nRevision); }
    return t('vnc.vncgatewayaddflow.f78897', undefined, '确认 TLS 和启用状态，核对摘要', this.i18nRevision);
  }

  private portValue(): number {
    return parseEndpointPortText(this.portText);
  }

  private redactedTargetId(value: string): string {
    const normalized: string = value.trim();
    if (normalized.length <= 4) { return normalized === '' ? t('vnc.vncaddflow.287a1d', undefined, '未填写', this.i18nRevision) : '•••'; }
    return normalized.substring(0, 2) + '…' + normalized.substring(normalized.length - 2);
  }

  private endpointValid(): boolean {
    if (!isVncGatewayTransportSelectable(this.transport)) {
      this.errorText = t('vnc.vncgatewayaddflow.23079e', undefined, '这种旧网关类型暂不支持连接；目前只能添加 UltraVNC Repeater（mode12）', this.i18nRevision);
      return false;
    }
    const errors: string[] = validateVncGateway(this.values());
    if (errors.length > 0) { this.errorText = errors[0]; return false; }
    if (this.transport === 'ultravnc_repeater' && this.targetId.trim() === '') {
      this.errorText = t('vnc.vncgatewayaddflow.243160', undefined, 'UltraVNC Repeater mode12 必须填写目标 ID', this.i18nRevision); return false;
    }
    if (this.transport === 'ultravnc_repeater' && this.repeaterMode !== 'mode12') {
      this.errorText = t('vnc.vncgatewayaddflow.f22362', undefined, '目前只支持 UltraVNC Repeater（mode12）', this.i18nRevision); return false;
    }
    this.errorText = '';
    return true;
  }

  private values(): VncGatewayValues {
    const port: number = this.portValue();
    return {
      label: this.label.trim(), transport: this.transport,
      host: canonicalVncNetworkHost(this.host, port),
      port, path: this.path.trim(), repeaterMode: this.repeaterMode,
      targetId: this.targetId.trim(), tls: this.tls, enabled: this.gatewayEnabled
    };
  }

  private availability(): VncGatewayAvailability {
    return vncGatewayAvailability(this.transport, this.tls,
      this.existingTokenConfigured || this.accessToken.length > 0, this.repeaterMode);
  }

  private next(): void {
    this.errorText = '';
    if (this.step === 0 && !this.endpointValid()) { return; }
    this.changeStep(nextVncFlowStep(this.step, VNC_GATEWAY_ADD_STEP_COUNT), true);
  }

  /** Slides the next step in from the side it comes from (a plain cross-fade under reduced motion). */
  private changeStep(target: number, forward: boolean): void {
    if (target === this.step) { return; }
    this.stepForward = forward;
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), (): void => { this.step = target; });
  }

  private stepTransition(): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    const shift: number = this.stepForward ? GATEWAY_STEP_SHIFT : -GATEWAY_STEP_SHIFT;
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: shift })),
      TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -shift })));
  }

  private back(): void {
    this.errorText = '';
    if (this.step > 0) {
      this.changeStep(previousVncFlowStep(this.step, VNC_GATEWAY_ADD_STEP_COUNT), false);
    } else if (this.canReturnToProtocols) {
      this.onBackToProtocols();
    } else {
      this.onClose();
    }
  }

  private save(): void {
    if (!this.endpointValid()) { this.changeStep(0, false); return; }
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (this.accessToken.length > 0 && crypto.isSetupComplete() && !crypto.isReady()) {
      this.errorText = t('vnc.vncgatewayaddflow.bd3bdf', undefined, '应用加密已锁定；请先解锁后保存网关令牌，或留空保留现有令牌', this.i18nRevision);
      return;
    }
    if (this.accessToken.length > 0 && !crypto.isSetupComplete()) {
      const ask: AppConfirmOptions = {
        title: t('vnc.vncgatewayaddflow.6ee9a6', undefined, '确认保存未加密令牌', this.i18nRevision),
        message: t('vnc.vncgatewayaddflow.8b5ade', undefined, '应用加密未启用。网关令牌将以未加密形式保存到 VNC 数据中；也可以留空，仅保存地址。', this.i18nRevision),
        cancelLabel: t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision), confirmLabel: t('vnc.vncsettingssheet.706df2', undefined, '确认保存', this.i18nRevision), destructive: true
      };
      appConfirm(ask).then((confirmed: boolean): void => {
        if (confirmed) { this.onSave(this.values(), this.editingId, this.accessToken, true); }
      });
      return;
    }
    this.onSave(this.values(), this.editingId, this.accessToken, false);
  }

  /** Step 1's back returns to the picker when it opened from there, otherwise it leaves the flow. */
  private backLabel(): string {
    if (this.step > 0) { return t('vnc.vncaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision); }
    return this.canReturnToProtocols ? t('vnc.vncaddflow.963978', undefined, '返回协议选择', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision);
  }

  @Builder private caption(text: string) {
    Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
      .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
  }

  @Builder private sectionTitle(title: string) {
    Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.semibold)
      .fontColor(this.pal().text).width('100%')
  }

  @Builder private endpointStep() {
    Column({ space: AppSpace.lg }) {
      // The only gateway type there is: shown as a fact (no fill, no chevron), not as an option to pick.
      Row({ space: AppSpace.lg }) {
        SymbolGlyph(protocolIcon('vnc_gateway')).fontSize(AppSize.iconMd)
          .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).accessibilityLevel('no')
        Column({ space: AppSpace.xxs }) {
          Text('UltraVNC Repeater').fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
            .fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
          Text(t('vnc.vncgatewayaddflow.7d385f', undefined, '目前唯一可用的 VNC 网关类型 · mode12', this.i18nRevision)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text('VNC').fontSize(AppType.micro.size).lineHeight(AppType.micro.lineHeight).fontWeight(AppWeight.semibold)
          .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text2))
          .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
          .borderRadius(AppRadius.full).backgroundColor(this.pal().primarySoft)
      }.width('100%').padding(AppSpace.lg).borderRadius(AppRadius.lg)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .accessibilityGroup(true)
      AppFormField({ label: t('vnc.vncaddflow.1be7ae', undefined, '名称', this.i18nRevision), value: this.label, placeholder: t('vnc.vncgatewayaddflow.fabc9f', undefined, '例如：办公室 VNC Repeater', this.i18nRevision),
        onChange: (value: string): void => { this.label = value; } })
      AppFormField({ label: t('vnc.vncaddflow.2eb291', undefined, '服务器地址', this.i18nRevision), value: this.host, placeholder: 'relay.example.com',
        onChange: (value: string): void => { this.host = value; } })
      AppFormField({ label: t('vnc.vncgatewayaddflow.d533cb', undefined, '服务器端口', this.i18nRevision), value: this.portText, placeholder: '5901', inputType: InputType.Number,
        onChange: (value: string): void => { this.portText = value; } })
      if (this.transport === 'ultravnc_repeater') {
        AppFormField({ label: t('vnc.vncaddflow.7c727b', undefined, '目标 ID', this.i18nRevision), value: this.targetId, placeholder: t('vnc.vncaddflow.3e7bb5', undefined, '例如：office-01', this.i18nRevision),
          onChange: (value: string): void => { this.targetId = value; } })
        this.caption(t('vnc.vncgatewayaddflow.510957', undefined, '仅支持查看端模式 mode12。mode2 由服务端监听，本应用不提供。', this.i18nRevision))
      }
    }.width('100%')
  }

  @Builder private securityStep() {
    Column({ space: AppSpace.lg }) {
      AppGroup() {
        AppSettingsSwitchRow({ title: 'TLS', isOn: this.tls,
          onChange: (value: boolean): void => { this.tls = value; } })
        AppGroupDivider({ pal: this.pal() })
        AppSettingsSwitchRow({ title: t('vnc.vncgatewayaddflow.e41f1e', undefined, '启用网关', this.i18nRevision), isOn: this.gatewayEnabled,
          onChange: (value: boolean): void => { this.gatewayEnabled = value; } })
      }
      this.caption(t('vnc.vncgatewayaddflow.0feaaa', undefined, 'mode12 不使用网关令牌。旧记录中的令牌不会显示，也不会被本次更新清空。', this.i18nRevision))
      AppBanner({ kind: this.availability().enabled ? AppBannerKind.SUCCESS : AppBannerKind.ERROR,
        title: t('vnc.vncgatewayaddflow.045859', undefined, '当前状态', this.i18nRevision), message: this.availability().enabled ? t('vnc.vncgatewayaddflow.1aeccc', undefined, '当前客户端可以使用', this.i18nRevision) : this.availability().message })
    }.width('100%')
  }

  @Builder private reviewRow(label: string, value: string) {
    Row({ space: AppSpace.md }) {
      Text(label).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
        .fontColor(this.pal().text3).width(GATEWAY_REVIEW_LABEL_WIDTH)
      Text(value).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.pal().text)
        .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').alignItems(VerticalAlign.Top)
    .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.sm, bottom: AppSpace.sm })
    .accessibilityGroup(true)
  }

  @Builder private reviewStep() {
    Column({ space: AppSpace.md }) {
      AppGroup() {
        Column() {
          this.reviewRow(t('vnc.vncgatewayaddflow.e4e46c', undefined, '类型', this.i18nRevision), this.transport === 'ultravnc_repeater' ? 'VNC Gateway · Repeater' : 'VNC Gateway')
          this.reviewRow(t('vnc.vncaddflow.1be7ae', undefined, '名称', this.i18nRevision), this.label.trim())
          this.reviewRow(t('vnc.vncgatewayaddflow.2a1cad', undefined, '地址', this.i18nRevision), this.host.trim() + ':' + this.portValue().toString())
          if (this.transport === 'ultravnc_repeater') {
            this.reviewRow(t('vnc.vncaddflow.7c727b', undefined, '目标 ID', this.i18nRevision), this.redactedTargetId(this.targetId) + ' · mode12')
          }
          this.reviewRow(t('vnc.vncaddflow.8e662a', undefined, '安全', this.i18nRevision), (this.tls ? 'TLS' : t('vnc.vncgatewayaddflow.f69a12', undefined, '明文', this.i18nRevision)) + ' · ' +
            (this.gatewayEnabled && this.availability().enabled ? t('vnc.vncgatewayaddflow.25d284', undefined, '已启用', this.i18nRevision) : t('vnc.vncgatewayaddflow.6c7dcb', undefined, '已停用', this.i18nRevision)))
          this.reviewRow(t('vnc.vncgatewayaddflow.3b8115', undefined, '令牌', this.i18nRevision), t('vnc.vncgatewayaddflow.f431aa', undefined, 'mode12 不使用', this.i18nRevision))
        }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
      }
      Text(this.availability().enabled ? t('vnc.vncgatewayaddflow.3ff497', undefined, '保存后可被 VNC 主机添加流程选择。', this.i18nRevision) : this.availability().message)
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.availability().enabled ? this.pal().text3 : this.pal().danger)
        .width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
    }.width('100%')
  }

  @Builder private actionBar() {
    Row({ space: AppSpace.md }) {
      AppButton({ label: this.step === 0 ? (this.canReturnToProtocols ? t('vnc.vncaddflow.1dc375', undefined, '返回协议', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision)) : t('vnc.vncaddflow.75ef12', undefined, '上一步', this.i18nRevision),
        kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
        onTap: (): void => { this.back(); } }).layoutWeight(1)
      if (this.step < VNC_GATEWAY_ADD_STEP_COUNT - 1) {
        AppButton({ label: t('vnc.vncaddflow.ea0ef2', undefined, '下一步', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.next(); } }).layoutWeight(2)
      } else {
        AppButton({ label: this.isEditing() ? t('vnc.vncaddflow.d9db02', undefined, '更新', this.i18nRevision) : t('vnc.vncsettingssheet.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.PRIMARY,
          buttonSize: AppButtonSize.LG, stretch: true, onTap: (): void => { this.save(); } }).layoutWeight(2)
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
          Column({ space: AppSpace.sectionGap }) {
            this.securityStep()
            this.sectionTitle(t('vnc.vncgatewayaddflow.459dca', undefined, '网关摘要', this.i18nRevision))
            this.reviewStep()
          }.width('100%').transition(this.stepTransition())
        }
      }.width('100%')
      if (this.errorText !== '') {
        Column() {
          AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
        }.width('100%').transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  build() {
    Column() {
      Column() {
        HostAddHeader({ title: this.isEditing() ? t('vnc.vncgatewayaddflow.22fbda', undefined, '编辑 VNC 网关', this.i18nRevision) : t('vnc.vncgatewayaddflow.323258', undefined, '添加 VNC 网关', this.i18nRevision),
          step: this.step + 1, steps: VNC_GATEWAY_ADD_STEP_COUNT, stepName: this.stepTitle(),
          backLabel: this.backLabel(),
          onBack: (): void => { this.back(); }, onClose: (): void => { this.onClose(); } })
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.xl })
      if (this.fitContent) {
        // The relay sheet sizes to its content: body and action bar share one tree (no inner scroll viewport).
        Column({ space: AppSpace.xl }) {
          this.flowBody()
          this.actionBar()
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xl })
      } else {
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
        .width('100%').safeAreaPadding({ bottom: GATEWAY_FOOTER_SAFE_PADDING }).backgroundColor(this.pal().card)
      }
    }
    .width('100%')
    .height(this.fitContent ? 'auto' : '100%')
    .constraintSize({ maxWidth: VNC_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
  }
}
