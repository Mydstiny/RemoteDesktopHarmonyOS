import { MoonlightSessionErrorCode, MoonlightSessionPhase } from '../../services/MoonlightSessionState';
import {
  MoonlightConnectStagePresentation,
  moonlightConnectStagePresentation
} from '../../services/MoonlightUiPolicy';
import { MoonlightBrandIcon } from './MoonlightBrandIcon';
import { AppMotion } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppButton, AppButtonKind } from '../ui/AppButton';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

const CARD_MAX_WIDTH: number = 420;

/**
 * What the stream page shows while there is no picture: connecting, reconnecting, or a kept session whose reconnecting
 * ran out. A card of session glass the page itself draws over the stream. It was a native Sheet once; a Sheet asked to
 * close while it was still opening stayed up as an empty black panel, and later refused to open again.
 */
@Component
export struct MoonlightConnectStageOverlay {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop phase: MoonlightSessionPhase = 'negotiating';
  @Prop elapsedMs: number = 0;
  @Prop errorCode: MoonlightSessionErrorCode = 'none';
  @Prop degradationReasons: string[] = [];
  /** The session was kept after reconnecting failed: offer to try again. */
  @Prop retryable: boolean = false;
  @State private detailsExpanded: boolean = false;
  onCancel: () => void = (): void => {};
  onRetry: () => void = (): void => {};
  onOpenDiagnostics: () => void = (): void => {};
  onBackToCatalog: () => void = (): void => {};

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  private presentation(): MoonlightConnectStagePresentation {
    return moonlightConnectStagePresentation(this.phase, this.elapsedMs, false, this.errorCode);
  }

  /** A quick connection shows no card at all; a reconnect says so at once. */
  private cardVisible(): boolean {
    const presentation: MoonlightConnectStagePresentation = this.presentation();
    return presentation.terminal ? this.retryable : (presentation.visible || this.phase === 'reconnecting');
  }

  @Builder private details() {
    Column({ space: AppSpace.xs }) {
      Text(t('moonlight.moonlightconnectstageoverlay.c3bb2b', undefined, '阶段：', this.i18nRevision) + this.phase)
        .fontSize(AppType.caption.size).fontColor(this.gt().ink).fontFamily('monospace')
      Text(t('moonlight.moonlightconnectstageoverlay.43a2e1', undefined, '错误：', this.i18nRevision) + this.errorCode)
        .fontSize(AppType.caption.size).fontColor(this.gt().ink2).fontFamily('monospace')
      Text(t('moonlight.moonlightconnectstageoverlay.9551d7', undefined, '技术信息已脱敏，不包含地址、PIN、证书或会话密钥。', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.gt().soft).margin({ top: AppSpace.xs })
    }.alignItems(HorizontalAlign.Start).width('100%').padding(AppSpace.lg).margin({ top: AppSpace.xl })
      .backgroundColor(this.gt().card).borderRadius(AppRadius.lg)
      .transition(AppMotion.fadeTransition())
  }

  @Builder private buttons() {
    Row({ space: AppSpace.md }) {
      if (this.presentation().terminal) {
        AppButton({ label: t('moonlight.moonlightconnectstageoverlay.leave', undefined, '退出会话', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, stretch: true, onTap: (): void => { this.onBackToCatalog(); } }).layoutWeight(1)
        AppButton({ label: t('moonlight.moonlightconnectstageoverlay.reconnect', undefined, '重新连接', this.i18nRevision),
          kind: AppButtonKind.PRIMARY, stretch: true, onTap: (): void => { this.onRetry(); } }).layoutWeight(1)
      } else {
        AppButton({ label: t('moonlight.moonlightconnectstageoverlay.4d0b46', undefined, '取消', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, stretch: true, onTap: (): void => { this.onCancel(); } }).layoutWeight(1)
        if (this.presentation().showDiagnostics) {
          AppButton({ label: t('moonlight.moonlightconnectstageoverlay.afddb5', undefined, '网络诊断', this.i18nRevision),
            kind: AppButtonKind.TONAL, stretch: true, onTap: (): void => { this.onOpenDiagnostics(); } }).layoutWeight(1)
        }
        AppButton({
          label: this.detailsExpanded ? t('moonlight.moonlightconnectstageoverlay.a86af7', undefined, '收起详情', this.i18nRevision) :
            t('moonlight.moonlightconnectstageoverlay.9eb33f', undefined, '技术详情', this.i18nRevision),
          kind: AppButtonKind.TEXT, stretch: true,
          onTap: (): void => {
            this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
              this.detailsExpanded = !this.detailsExpanded;
            });
          }
        }).layoutWeight(1)
      }
    }.width('100%').margin({ top: AppSpace.xxl })
  }

  build() {
    Stack() {
      if (this.cardVisible()) {
        Column() {
          Row({ space: AppSpace.lg }) {
            Stack() {
              MoonlightBrandIcon({ iconSize: AppSize.iconLg + AppSpace.xs, tint: this.gt().ink })
            }.width(AppSize.controlXl).height(AppSize.controlXl).borderRadius(AppRadius.xl)
              .backgroundColor(this.gt().key)
            Column({ space: AppSpace.xxs }) {
              Text(this.presentation().title).fontSize(AppType.headline.size).fontWeight(AppWeight.bold)
                .fontColor(this.gt().ink)
              Text(this.presentation().detail).fontSize(AppType.footnote.size).fontColor(this.gt().ink2)
                .lineHeight(AppType.footnote.lineHeight + 2)
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            if (!this.presentation().terminal) {
              LoadingProgress().width(AppSize.iconXl).height(AppSize.iconXl).color(this.gt().ink2)
                .accessibilityLevel('no')
            }
          }.width('100%').alignItems(VerticalAlign.Center).accessibilityGroup(true)

          if (this.presentation().showElapsed && !this.presentation().terminal) {
            Row() {
              Text(t('moonlight.moonlightconnectstageoverlay.09404b', undefined, '已等待 ', this.i18nRevision) +
                Math.ceil(this.elapsedMs / 1000).toString() +
                t('moonlight.moonlighthostaddflow.d9ad50', undefined, ' 秒', this.i18nRevision))
                .fontSize(AppType.caption.size).fontColor(this.gt().soft)
              Blank().layoutWeight(1)
              if (this.degradationReasons.length > 0) {
                Text(this.degradationReasons.length.toString() +
                  t('moonlight.moonlightconnectstageoverlay.18d5c8', undefined, ' 项能力降级', this.i18nRevision))
                  .fontSize(AppType.caption.size).fontColor(this.gt().warn)
              }
            }.width('100%').margin({ top: AppSpace.lg })
          }
          if (this.detailsExpanded) { this.details() }
          this.buttons()
        }
        .width('88%').constraintSize({ maxWidth: CARD_MAX_WIDTH })
        .padding(AppSpace.xxl).borderRadius(AppRadius.xxxl)
        .backgroundEffect(this.gt().effect).linearGradient(this.gt().sheen)
        .border(this.gt().rim).shadow(this.gt().shadow)
        .transition(TransitionEffect.OPACITY.animation({ duration: 180, curve: Curve.EaseOut })
          .combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }).animation({ duration: 220, curve: Curve.EaseOut })))
      }
    }.width('100%').height('100%')
  }
}
