import { common } from '@kit.AbilityKit';
import { VncTrustEndpoint, VncTrustService, VncTrustView } from '../services/VncTrustService';
import { VncGatewayService } from '../services/VncGatewayService';
import { VncHostService } from '../services/VncHostService';
import { buildVncTrustDirectory, VncTrustDirectoryItem } from '../services/VncTrustEndpointDirectory';
import { showLockGate, lockGateErrorMessage } from './LockGate';
import { AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { VNC_SHEET_MAX_WIDTH } from '../services/VncSheetLayoutPolicy';
import { AppSheetHeader } from './AppSheetHeader';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppBanner, AppBannerKind } from './ui/AppBanner';
import { AppConfirmOptions, AppToastKind, appConfirm, appToast } from './ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** The monospace face for fingerprints. */
const FINGERPRINT_FONT: string = 'monospace';

/**
 * The sole mutable VNC TLS trust surface. Callers provide navigation for a
 * re-check because only the connection page owns a concrete endpoint.
 */
@Component
export struct VncCertificateTrustManagerSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  onClose: () => void = (): void => {};
  onRecheck: (trust: VncTrustView, hostId: string) => void =
    (_trust: VncTrustView, _hostId: string): void => {};
  pendingEndpoint: VncTrustEndpoint | null = null;
  pendingFingerprintSha256: string = '';
  onConfirmed: () => void = (): void => {};
  canConfirmPending: () => boolean = (): boolean => true;

  @State trustItems: VncTrustDirectoryItem[] = [];
  @State revision: number = 0;
  @State busyId: string = '';
  @State errorText: string = '';
  @State expandedIds: string[] = [];

  private readonly trustService: VncTrustService = VncTrustService.getInstance();
  private readonly hostService: VncHostService = VncHostService.getInstance();
  private readonly gatewayService: VncGatewayService = VncGatewayService.getInstance();
  private trustUnsubscribe: (() => void) | null = null;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  aboutToAppear(): void {
    const context = getContext(this) as common.Context;
    this.trustService.init(context);
    this.hostService.init(context);
    this.gatewayService.init(context);
    this.trustUnsubscribe = this.trustService.onChange((): void => { this.load(); });
    this.load();
  }

  aboutToDisappear(): void {
    if (this.trustUnsubscribe !== null) {
      this.trustUnsubscribe();
      this.trustUnsubscribe = null;
    }
  }

  private load(): void {
    this.trustItems = buildVncTrustDirectory(this.trustService.list(),
      this.hostService.list(), this.gatewayService.list());
    this.revision += 1;
  }

  private redactedFingerprint(value: string): string {
    const normalized: string = value.trim().toLowerCase();
    if (normalized.length !== 64) { return t('vnc.vnccertificatetrustmanagersh.a2838a', undefined, '未知指纹', this.i18nRevision); }
    return normalized.substring(0, 8) + '…' + normalized.substring(normalized.length - 8);
  }

  private formatTimestamp(value: number): string {
    if (!Number.isFinite(value) || value <= 0) { return t('vnc.vnccertificatetrustmanagersh.d9c32a', undefined, '未知', this.i18nRevision); }
    const date: Date = new Date(value);
    const pad = (part: number): string => part < 10 ? '0' + part.toString() : part.toString();
    return date.getFullYear().toString() + '-' + pad(date.getMonth() + 1) + '-' +
      pad(date.getDate()) + ' ' + pad(date.getHours()) + ':' + pad(date.getMinutes());
  }

  private ownerLabel(trust: VncTrustView): string {
    return trust.ownerType === 'gateway' ? 'VNC Gateway' : t('vnc.vnccertificatetrustmanagersh.210c40', undefined, 'VNC 主机', this.i18nRevision);
  }

  private statusLabel(trust: VncTrustView): string {
    if (trust.confirmed) { return t('vnc.vnccertificatetrustmanagersh.c6133b', undefined, '本设备已确认', this.i18nRevision); }
    if (trust.cloudCandidate) { return t('vnc.vnccertificatetrustmanagersh.d9cc00', undefined, '来自云端 · 待本机确认', this.i18nRevision); }
    return t('vnc.vnccertificatetrustmanagersh.8f0d4b', undefined, '待本设备确认', this.i18nRevision);
  }

  private endpointStatusLabel(item: VncTrustDirectoryItem): string {
    if (item.status === 'orphaned') { return t('vnc.vnccertificatetrustmanagersh.eab57a', undefined, '所属的主机或网关已删除', this.i18nRevision); }
    if (item.status === 'target_missing') { return t('vnc.vnccertificatetrustmanagersh.75c68a', undefined, '网关还在，但没有对应的目标电脑', this.i18nRevision); }
    if (item.status === 'changed') { return t('vnc.vnccertificatetrustmanagersh.4db24a', undefined, '地址已变化', this.i18nRevision); }
    if (item.status === 'ambiguous') { return t('vnc.vnccertificatetrustmanagersh.7b000f', undefined, '对应多台目标电脑 · 请从主机重新检查', this.i18nRevision); }
    return t('vnc.vnccertificatetrustmanagersh.39b57e', undefined, '地址未变化', this.i18nRevision);
  }

  private transportLabel(value: string): string {
    if (value === 'ultravnc_repeater') { return 'UltraVNC Repeater'; }
    if (value === 'direct_tcp') { return 'Direct TCP'; }
    if (value === 'websocket_gateway') { return 'WebSocket Gateway'; }
    return value === '' ? t('vnc.vnccertificatetrustmanagersh.f7c8ff', undefined, '未知连接方式', this.i18nRevision) : value;
  }

  private canRecheck(item: VncTrustDirectoryItem): boolean {
    return item.status === 'current' && item.selectedHostId !== '';
  }

  private isExpanded(id: string): boolean { return this.expandedIds.indexOf(id) >= 0; }

  private toggleDetails(id: string): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
      if (this.isExpanded(id)) {
        this.expandedIds = this.expandedIds.filter((value: string): boolean => value !== id);
      } else {
        this.expandedIds = this.expandedIds.concat([id]);
      }
    });
  }

  /** Confirmed on this device: success; anything still waiting for this device: warning. */
  private statusColor(trust: VncTrustView): string {
    return trust.confirmed ? this.pal().success : this.pal().warning;
  }

  private statusFill(trust: VncTrustView): string {
    return trust.confirmed ? this.pal().successSoft : this.pal().warningSoft;
  }

  private statusSymbol(trust: VncTrustView): Resource {
    return trust.confirmed ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.exclamationmark_circle');
  }

  private async forgetTrust(trust: VncTrustView): Promise<void> {
    if (this.busyId !== '') { return; }
    const ask: AppConfirmOptions = {
      title: t('vnc.vnccertificatetrustmanagersh.227422', undefined, '忘记这条证书信任？', this.i18nRevision),
      message: t('vnc.vnccertificatetrustmanagersh.4ec564', undefined, '下次连接时需要重新确认这张证书。', this.i18nRevision),
      cancelLabel: t('vnc.vnccertificatetrustmanagersh.4d0b46', undefined, '取消', this.i18nRevision), confirmLabel: t('vnc.vnccertificatetrustmanagersh.c1e9b4', undefined, '忘记', this.i18nRevision), destructive: true
    };
    if (!await appConfirm(ask)) { return; }
    const gate = await showLockGate(t('vnc.vnccertificatetrustmanagersh.3b3dbd', undefined, '删除 VNC TLS 信任记录', this.i18nRevision), 'biometric');
    if (!gate.ok) {
      const message: string = lockGateErrorMessage(gate);
      if (message !== '') { appToast(message, AppToastKind.ERROR); }
      return;
    }
    this.busyId = trust.id;
    this.errorText = '';
    const removed: boolean = this.trustService.remove(trust.id);
    this.busyId = '';
    if (!removed) {
      this.errorText = t('vnc.vnccertificatetrustmanagersh.8a4680', undefined, '删除未完成，当前账号或本地信任状态可能已变化', this.i18nRevision);
      return;
    }
    appToast(t('vnc.vnccertificatetrustmanagersh.54c5dd', undefined, 'VNC TLS 信任已删除', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private async confirmPendingTrust(): Promise<void> {
    if (this.pendingEndpoint === null || this.pendingFingerprintSha256.trim() === '') { return; }
    const gate = await showLockGate(t('vnc.vnccertificatetrustmanagersh.047248', undefined, '确认 VNC TLS 证书', this.i18nRevision), 'biometric');
    if (!gate.ok) {
      const message: string = lockGateErrorMessage(gate);
      if (message !== '') { appToast(message, AppToastKind.ERROR); }
      return;
    }
    if (!this.canConfirmPending()) {
      this.errorText = t('vnc.vnccertificatetrustmanagersh.ff07f7', undefined, '当前地址、账号或存储已变化，请重新检查证书', this.i18nRevision);
      return;
    }
    const result = this.trustService.saveForEndpoint(
      this.pendingEndpoint, this.pendingFingerprintSha256, null);
    if (!result.ok) {
      this.errorText = result.message || t('vnc.vnccertificatetrustmanagersh.53bf1f', undefined, '证书确认未完成', this.i18nRevision);
      return;
    }
    appToast(t('vnc.vnccertificatetrustmanagersh.d3d371', undefined, 'VNC TLS 证书已确认', this.i18nRevision), AppToastKind.SUCCESS);
    this.onConfirmed();
  }

  @Builder private detailLine(text: string, mono: boolean) {
    if (mono) {
      Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontFamily(FINGERPRINT_FONT)
        .fontColor(this.pal().text2).width('100%').wordBreak(WordBreak.BREAK_ALL)
    } else {
      Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().text2).width('100%')
    }
  }

  @Builder private trustCard(item: VncTrustDirectoryItem) {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.md }) {
        Column({ space: AppSpace.xxs }) {
          Text(this.ownerLabel(item.trust)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
            .fontWeight(AppWeight.medium).fontColor(this.pal().text).width('100%')
          Text(item.ownerLabel !== '' ? item.ownerLabel : item.trust.ownerId)
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        // The trust state as a badge: icon and colour, so it is not carried by colour alone.
        Row({ space: AppSpace.xs }) {
          SymbolGlyph(this.statusSymbol(item.trust)).fontSize(AppSize.iconXs)
            .fontColor([this.statusColor(item.trust)]).accessibilityLevel('no')
          Text(this.statusLabel(item.trust)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontWeight(AppWeight.medium).fontColor(this.statusColor(item.trust)).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
        .borderRadius(AppRadius.full).backgroundColor(this.statusFill(item.trust))
        .constraintSize({ maxWidth: '55%' })
        .accessibilityGroup(true).accessibilityText(t('vnc.vnccertificatetrustmanagersh.99c388', undefined, '信任状态：', this.i18nRevision) + this.statusLabel(item.trust))
      }.width('100%').alignItems(VerticalAlign.Top)

      Text(this.redactedFingerprint(item.trust.fingerprintSha256)).fontSize(AppType.caption.size)
        .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2).fontFamily(FINGERPRINT_FONT).width('100%')
        .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.sm, bottom: AppSpace.sm })
        .borderRadius(AppRadius.sm).backgroundColor(this.pal().surface)
        .accessibilityText(t('vnc.vnccertificatetrustmanagersh.077c32', undefined, '证书指纹 ', this.i18nRevision) + this.redactedFingerprint(item.trust.fingerprintSha256))

      Column({ space: AppSpace.xs }) {
        Row({ space: AppSpace.xs }) {
          SymbolGlyph(item.status === 'current' ? $r('sys.symbol.checkmark_circle') :
            $r('sys.symbol.exclamationmark_circle')).fontSize(AppSize.iconXs)
            .fontColor([item.status === 'current' ? this.pal().success : this.pal().danger]).accessibilityLevel('no')
          Text(this.endpointStatusLabel(item) + ' · ' + this.transportLabel(item.transport))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(item.status === 'current' ? this.pal().success : this.pal().danger).layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top)
        Text(t('vnc.vnccertificatetrustmanagersh.aae085', undefined, '确认时间 ', this.i18nRevision) + this.formatTimestamp(item.trust.confirmedAt)).fontSize(AppType.caption.size)
          .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3).width('100%')
        if (item.trust.notAfterMs > 0) {
          Text(t('vnc.vnccertificatetrustmanagersh.9dd0d5', undefined, '有效期至 ', this.i18nRevision) + this.formatTimestamp(item.trust.notAfterMs)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).width('100%')
            .fontColor(item.trust.notAfterMs < Date.now() ? this.pal().danger : this.pal().text3)
        }
        if (!item.trust.rootTrusted || item.trust.hostMismatch) {
          Row({ space: AppSpace.xs }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle')).fontSize(AppSize.iconXs)
              .fontColor([this.pal().danger]).accessibilityLevel('no')
            Text((!item.trust.rootTrusted ? t('vnc.vnccertificatetrustmanagersh.250c19', undefined, '根信任未验证', this.i18nRevision) : '') +
              (!item.trust.rootTrusted && item.trust.hostMismatch ? ' · ' : '') +
              (item.trust.hostMismatch ? t('vnc.vnccertificatetrustmanagersh.2213fc', undefined, '名称不匹配', this.i18nRevision) : ''))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
              .fontColor(this.pal().danger).layoutWeight(1)
          }.width('100%')
        }
      }.width('100%').alignItems(HorizontalAlign.Start)

      Row({ space: AppSpace.md }) {
        AppButton({ label: this.isExpanded(item.trust.id) ? t('vnc.vnccertificatetrustmanagersh.a86af7', undefined, '收起详情', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.faea8c', undefined, '查看详情', this.i18nRevision), kind: AppButtonKind.TONAL,
          buttonSize: AppButtonSize.SM, onTap: (): void => { this.toggleDetails(item.trust.id); } })
        AppButton({ label: t('vnc.vnccertificatetrustmanagersh.4fab98', undefined, '重新检查', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM,
          isEnabled: this.busyId === '' && this.canRecheck(item),
          onTap: (): void => { this.onRecheck(item.trust, item.selectedHostId); } })
        Blank()
        AppButton({ label: this.busyId === item.trust.id ? t('vnc.vnccertificatetrustmanagersh.ba46be', undefined, '正在删除…', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.c1e9b4', undefined, '忘记', this.i18nRevision), kind: AppButtonKind.DANGER,
          buttonSize: AppButtonSize.SM, isEnabled: this.busyId === '', loading: this.busyId === item.trust.id,
          a11yLabel: t('vnc.cert.forget_trust_a11y', [{ key: 'owner', value: this.ownerLabel(item.trust) }], '忘记{owner}的证书信任', this.i18nRevision),
          onTap: (): void => { void this.forgetTrust(item.trust); } })
      }.width('100%')

      if (this.isExpanded(item.trust.id)) {
        // CN and issuer live here (the card stays short); the details fade in under the buttons.
        Column({ space: AppSpace.xs }) {
          this.detailLine('SHA-256 ' + item.trust.fingerprintSha256, true)
          this.detailLine('Subject: ' + (item.trust.subject === '' ? t('vnc.vnccertificatetrustmanagersh.d9c32a', undefined, '未知', this.i18nRevision) : item.trust.subject), false)
          this.detailLine('Issuer: ' + (item.trust.issuer === '' ? t('vnc.vnccertificatetrustmanagersh.d9c32a', undefined, '未知', this.i18nRevision) : item.trust.issuer), false)
          this.detailLine(t('vnc.vnccertificatetrustmanagersh.8859cb', undefined, '证书信息 · CN：', this.i18nRevision) + (item.trust.commonName === '' ? t('vnc.vnccertificatetrustmanagersh.d9c32a', undefined, '未知', this.i18nRevision) : item.trust.commonName) +
            t('vnc.vnccertificatetrustmanagersh.a8dafb', undefined, ' · 根信任：', this.i18nRevision) + (item.trust.rootTrusted ? t('vnc.vnccertificatetrustmanagersh.30160a', undefined, '是', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.8bf5c1', undefined, '否', this.i18nRevision)) +
            t('vnc.vnccertificatetrustmanagersh.947165', undefined, ' · 名称匹配：', this.i18nRevision) + (item.trust.hostMismatch ? t('vnc.vnccertificatetrustmanagersh.8bf5c1', undefined, '否', this.i18nRevision) : t('vnc.vnccertificatetrustmanagersh.30160a', undefined, '是', this.i18nRevision)), false)
          this.detailLine(t('vnc.vnccertificatetrustmanagersh.42ad5b', undefined, '地址绑定 ', this.i18nRevision) + this.redactedFingerprint(item.trust.endpointBindingFingerprint), true)
        }.width('100%').padding(AppSpace.md).backgroundColor(this.pal().surface).borderRadius(AppRadius.sm)
        .transition(AppMotion.fadeTransition())
      }
    }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
      .clip(true)
  }

  @Builder private body() {
    Column({ space: AppSpace.lg }) {
      Text(t('vnc.vnccertificatetrustmanagersh.7240d1', undefined, '云同步记录不会自动取得本机信任；每次地址、账号或设备变化都需要重新确认。', this.i18nRevision))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text3)
        .width('100%')
      if (this.pendingEndpoint !== null && this.pendingFingerprintSha256 !== '') {
        Column({ space: AppSpace.md }) {
          Row({ space: AppSpace.sm }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_circle')).fontSize(AppSize.iconMd)
              .fontColor([this.pal().warning]).accessibilityLevel('no')
            Text(t('vnc.vnccertificatetrustmanagersh.dc5dd1', undefined, '当前网关需要本机确认证书', this.i18nRevision)).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
              .fontWeight(AppWeight.semibold).fontColor(this.pal().text).layoutWeight(1)
          }.width('100%')
          Text('SHA-256 ' + this.pendingFingerprintSha256).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontFamily(FINGERPRINT_FONT).fontColor(this.pal().text2)
            .width('100%').wordBreak(WordBreak.BREAK_ALL)
          AppButton({ label: t('vnc.vnccertificatetrustmanagersh.e3f28b', undefined, '确认此证书', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.MD,
            onTap: (): void => { void this.confirmPendingTrust(); } })
        }.width('100%').alignItems(HorizontalAlign.Start).padding(AppSpace.lg).borderRadius(AppRadius.lg)
        .backgroundColor(this.pal().warningSoft)
      }
      if (this.errorText !== '') {
        Column() {
          AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
        }.width('100%').transition(AppMotion.fadeTransition())
      }
      if (this.trustItems.length === 0) {
        Column({ space: AppSpace.sm }) {
          SymbolGlyph($r('sys.symbol.lock_shield_fill')).fontSize(AppSize.iconXl).fontColor([this.pal().text3])
            .accessibilityLevel('no')
          Text(t('vnc.vnccertificatetrustmanagersh.827375', undefined, '暂无 VNC TLS 信任记录', this.i18nRevision)).fontSize(AppType.callout.size).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).margin({ top: AppSpace.xs })
          Text(t('vnc.vnccertificatetrustmanagersh.1fa294', undefined, '首次连接启用 TLS 的 VNC 主机或网关并选择信任后，会在这里显示。', this.i18nRevision))
            .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text3)
            .textAlign(TextAlign.Center)
        }.width('100%').padding({ top: AppSpace.huge, bottom: AppSpace.huge })
      } else {
        ForEach(this.trustItems, (item: VncTrustDirectoryItem) => {
          Column() {
            this.trustCard(item)
          }.width('100%').transition(AppMotion.fadeTransition())
        }, (item: VncTrustDirectoryItem): string => item.trust.id + ':' + this.revision.toString())
      }
    }.width('100%')
  }

  build() {
    Column() {
      AppSheetHeader({
        title: t('vnc.vnccertificatetrustmanagersh.642747', undefined, 'VNC TLS 证书信任', this.i18nRevision),
        subtitle: t('vnc.vnccertificatetrustmanagersh.ea7016', undefined, '每条信任只对确认时的地址有效，地址变了需要重新确认', this.i18nRevision),
        horizontalPadding: AppSpace.sheetPadding,
        onClose: (): void => { this.onClose(); }
      })
      Scroll() {
        Column() {
          this.body()
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xl })
      }
      .layoutWeight(1).width('100%').align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }
    .width('100%').height('100%')
    .constraintSize({ maxWidth: VNC_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
  }
}
