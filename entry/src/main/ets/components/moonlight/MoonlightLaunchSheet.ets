import { AppMotion, AppTheme, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppIconButton, AppIconTone } from '../ui/AppIconButton';
import {
  MoonlightLaunchPreflightResult,
  moonlightLaunchPreflight
} from '../../services/MoonlightUiPolicy';
import { MoonlightBrandIcon } from './MoonlightBrandIcon';
import { appUiAccentInk } from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

interface MoonlightLaunchSummaryRow {
  label: string;
  value: string;
  warning: boolean;
}

@Component
export struct MoonlightLaunchSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @Prop hostName: string = '';
  @Prop appName: string = '';
  @Prop resolutionLabel: string = t('moonlight.moonlightcontrolcenter.3e20d2', undefined, '跟随主机');
  @Prop fps: number = 60;
  @Prop codecLabel: string = t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动');
  @Prop audioLabel: string = t('moonlight.moonlightlaunchsheet.107bd7', undefined, '立体声');
  @Prop inputLabel: string = t('moonlight.moonlightlaunchsheet.3f2ef3', undefined, '直接触控');
  @Prop routeValid: boolean = false;
  @Prop hostAvailable: boolean = false;
  @Prop certificateChanged: boolean = false;
  @Prop identityAvailable: boolean = false;
  @Prop appAvailable: boolean = false;
  @Prop meteredNetwork: boolean = false;
  @Prop meteredAllowed: boolean = false;
  @Prop meteredStateUnknown: boolean = false;
  @Prop meteredApprovalAvailable: boolean = false;
  @Prop hostBusy: boolean = false;
  @Prop activeSession: boolean = false;
  @Prop runtimeAvailable: boolean = false;
  @Prop adjustmentCount: number = 0;
  @Prop launching: boolean = false;
  @Prop launchFeedback: string = '';
  onCancel: () => void = (): void => {};
  onStart: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  onRetry: () => void = (): void => {};
  onAllowMetered: () => void = (): void => {};

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private result(): MoonlightLaunchPreflightResult {
    return moonlightLaunchPreflight({
      routeValid: this.routeValid,
      hostAvailable: this.hostAvailable,
      certificateChanged: this.certificateChanged,
      identityAvailable: this.identityAvailable,
      appAvailable: this.appAvailable,
      meteredNetwork: this.meteredNetwork,
      meteredAllowed: this.meteredAllowed,
      hostBusy: this.hostBusy,
      activeSession: this.activeSession,
      runtimeAvailable: this.runtimeAvailable,
      adjustmentCount: this.adjustmentCount
    });
  }

  // One object parameter, so the row follows its values when the launch settings change (V1 by-value builder params go stale).
  @Builder private tile($$: MoonlightLaunchSummaryRow) {
    Column({ space: AppSpace.xxs }) {
      Text($$.label).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
      Text($$.value).fontSize(AppType.callout.size).fontWeight(AppWeight.semibold)
        .fontColor($$.warning ? this.pal().warning : this.pal().text).fontFamily(AppTheme.fontFamily)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%').alignItems(HorizontalAlign.Start)
    .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg })
    .backgroundColor(this.pal().surface).borderRadius(AppRadius.xl)
    .accessibilityGroup(true)
  }

  build() {
    Column() {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          MoonlightBrandIcon({ iconSize: AppSize.iconLg + AppSpace.xs, tint: appUiAccentInk(this.accentColor, this.pal().text) })
        }.width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.xl - 2)
          .backgroundColor(this.pal().surface)
        Column() {
          Text(t('moonlight.moonlightlaunchsheet.fa47c2', undefined, '确认开始串流', this.i18nRevision)).fontSize(AppType.title3.size).fontWeight(AppWeight.bold)
            .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
          Text((this.appName || t('moonlight.moonlightlaunchsheet.496e1f', undefined, '未选择应用', this.i18nRevision)) + ' · ' + (this.hostName || t('moonlight.moonlighthostaddflow.fce106', undefined, '未知主机', this.i18nRevision)))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: AppSpace.xs })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg })
        AppIconButton({
          symbol: $r('sys.symbol.xmark'), label: t('moonlight.moonlightlaunchsheet.8f935f', undefined, '取消启动', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.controlMd, iconSize: AppSize.iconSm,
          onTap: (): void => { this.onCancel(); }
        })
      }.width('100%')

      // What is about to start, as four tiles; anything that needs a decision follows as its own line.
      GridRow({ columns: 2, gutter: { x: AppSpace.md, y: AppSpace.md } }) {
        GridCol({ span: 1 }) { this.tile({ label: t('moonlight.moonlightdiagnosticshud.bfffd0', undefined, '画面', this.i18nRevision), value: this.resolutionLabel + ' · ' + this.fps.toString() + ' FPS', warning: false }) }
        GridCol({ span: 1 }) { this.tile({ label: t('moonlight.moonlightdiagnosticshud.c94faa', undefined, '编码', this.i18nRevision), value: this.codecLabel, warning: false }) }
        GridCol({ span: 1 }) { this.tile({ label: t('moonlight.moonlightcontrolcenter.461189', undefined, '音频', this.i18nRevision), value: this.audioLabel, warning: false }) }
        GridCol({ span: 1 }) { this.tile({ label: t('moonlight.moonlightcontrolcenter.223826', undefined, '控制', this.i18nRevision), value: this.inputLabel, warning: false }) }
        if (this.meteredNetwork) {
          GridCol({ span: 2 }) { this.tile({ label: t('moonlight.moonlightdiagnosticshud.0cbda6', undefined, '网络', this.i18nRevision), value: this.meteredStateUnknown ? t('moonlight.moonlightlaunchsheet.28c384', undefined, '无法确认是否计费', this.i18nRevision) : t('moonlight.moonlightlaunchsheet.bd8f65', undefined, '当前为计费网络', this.i18nRevision),
            warning: !this.meteredAllowed }) }
        }
      }.width('100%').margin({ top: AppSpace.xxl })

      if (!this.result().allowed || this.adjustmentCount > 0) {
        Row({ space: AppSpace.md }) {
          SymbolGlyph(this.result().allowed ? $r('sys.symbol.info_circle') :
            $r('sys.symbol.exclamationmark_triangle_fill'))
            .fontSize(AppSize.iconMd).fontColor([this.result().allowed ? this.pal().text3 : this.pal().warning])
            .accessibilityLevel('no')
          Text(this.result().allowed ? this.result().detail : this.result().title + ' · ' + this.result().detail)
            .fontSize(AppType.footnote.size).fontColor(this.result().allowed ? this.pal().text3 : this.pal().text)
            .fontFamily(AppTheme.fontFamily).lineHeight(AppType.footnote.lineHeight).layoutWeight(1)
        }.width('100%').margin({ top: AppSpace.lg }).padding({ left: AppSpace.xs, right: AppSpace.xs })
          .accessibilityGroup(true)
      }

      if (this.launching || this.launchFeedback !== '') {
        Row() {
          if (this.launching) {
            LoadingProgress().width(AppSize.spinnerSm).height(AppSize.spinnerSm)
              .color(appUiAccentInk(this.accentColor, this.pal().text)).accessibilityLevel('no')
          } else {
            SymbolGlyph($r('sys.symbol.exclamationmark_circle_fill'))
              .fontSize(AppSize.iconMd - 2).fontColor([this.pal().warning]).accessibilityLevel('no')
          }
          Text(this.launching ? t('moonlight.moonlightlaunchsheet.5693d0', undefined, '正在请求 Sunshine 启动应用，请稍候…', this.i18nRevision) : this.launchFeedback)
            .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
            .lineHeight(AppType.caption.lineHeight + 1).layoutWeight(1).margin({ left: AppSpace.md + 2 })
        }.width('100%').padding(AppSpace.lg).margin({ top: AppSpace.md + 2 })
          .backgroundColor(this.pal().surface).borderRadius(AppRadius.lg)
          .transition(AppMotion.fadeTransition())
      }

      Column({ space: AppSpace.md }) {
        if (this.result().blocker === 'metered_denied' && this.meteredApprovalAvailable) {
          AppButton({
            label: t('moonlight.moonlightlaunchsheet.b88093', undefined, '允许本次', this.i18nRevision), kind: AppButtonKind.TONAL, stretch: true,
            onTap: (): void => { this.onAllowMetered(); }
          })
        }
        // 开始串流 is the one loud button; what else can be done sits beside it.
        Row({ space: AppSpace.md }) {
          AppButton({
            label: t('moonlight.moonlightlaunchsheet.0f0bbc', undefined, '串流设置', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true, isEnabled: !this.launching,
            onTap: (): void => { this.onOpenSettings(); }
          }).layoutWeight(2)
          if (this.result().canRetry) {
            AppButton({
              label: t('moonlight.moonlightlaunchsheet.4fab98', undefined, '重新检查', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
              onTap: (): void => { this.onRetry(); }
            }).layoutWeight(2)
          }
          AppButton({
            label: this.launching ? t('moonlight.moonlightlaunchsheet.4fe381', undefined, '正在启动…', this.i18nRevision) : t('moonlight.moonlightlaunchsheet.cfa95c', undefined, '开始串流', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG,
            stretch: true, isEnabled: this.result().allowed && !this.launching, loading: this.launching,
            onTap: (): void => {
              if (this.result().allowed && !this.launching) { this.onStart(); }
            }
          }).layoutWeight(3)
        }.width('100%')
      }.width('100%').margin({ top: AppSpace.xxl })
    }
    .width('100%')
    .padding({ left: AppSpace.xxl + 2, right: AppSpace.xxl + 2, top: AppSpace.xxl + 2, bottom: AppSpace.xl + 2 })
    .backgroundColor(this.pal().sheetBg)
    .borderRadius({ topLeft: AppRadius.xxxl, topRight: AppRadius.xxxl, bottomLeft: 0, bottomRight: 0 })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }
}
