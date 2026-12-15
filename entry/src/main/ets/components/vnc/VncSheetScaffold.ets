import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentInk } from '../../common/AppUiColorPolicy';
import { AppIconButton, AppIconTone } from '../ui/AppIconButton';
import { protocolIcon } from '../../services/ProtocolIconPolicy';
import {
  resolveVncSheetLayout,
  VNC_SHEET_DENSITY_ACTION_ONLY,
  VNC_SHEET_DENSITY_REGULAR,
  VNC_SHEET_MAX_WIDTH
} from '../../services/VncSheetLayoutPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

@Component
export struct VncSheetScaffold {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop stepText: string = '';
  @Prop leadingBack: boolean = false;
  /** With leadingBack: a close button at the end as well (an add flow can then be left from any step). */
  @Prop trailingClose: boolean = false;
  @Prop showFooter: boolean = true;
  @Prop fitContent: boolean = false;
  @Prop bottomSafePadding: number = AppSpace.lg + AppSpace.sm;
  @State measuredHeight: number = 0;
  onLeadingAction: () => void = (): void => {};
  onTrailingClose: () => void = (): void => {};

  @Builder
  defaultContent() {
  }

  @BuilderParam contentBuilder: () => void = this.defaultContent;
  @BuilderParam footerBuilder: () => void = this.defaultContent;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private density(): number {
    if (!this.showFooter || !Number.isFinite(this.measuredHeight) || this.measuredHeight <= 0) {
      return VNC_SHEET_DENSITY_REGULAR;
    }
    return resolveVncSheetLayout(this.measuredHeight, 0, this.bottomSafePadding).density;
  }

  private compactHeight(): boolean {
    return this.density() !== VNC_SHEET_DENSITY_REGULAR;
  }

  private actionOnlyHeight(): boolean {
    return this.density() === VNC_SHEET_DENSITY_ACTION_ONLY;
  }

  @Builder
  private header() {
    Row() {
      if (this.leadingBack) {
        AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: t('vnc.vncsheetscaffold.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.onLeadingAction(); } })
      } else {
        SymbolGlyph(protocolIcon('vnc'))
          .fontSize(this.compactHeight() ? AppSize.iconMd : AppSize.iconLg).fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
          .accessibilityLevel('no')
      }
      Column() {
        Text(this.title).fontSize(this.compactHeight() ? AppType.callout.size : AppType.headline.size)
          .fontWeight(AppWeight.bold).fontColor(this.pal().text)
        if (this.stepText !== '') {
          Text(this.stepText).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text2).margin({ top: AppSpace.xxs })
        } else if (this.subtitle !== '' && !this.compactHeight()) {
          Text(this.subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text2).margin({ top: AppSpace.xs })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        .margin({ left: this.compactHeight() ? AppSpace.md : AppSpace.lg })
      if (!this.leadingBack) {
        AppIconButton({ symbol: $r('sys.symbol.xmark'), label: t('vnc.vncsheetscaffold.6c14bd', undefined, '关闭', this.i18nRevision) + ' ' + this.title, tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.onLeadingAction(); } })
      } else if (this.trailingClose) {
        AppIconButton({ symbol: $r('sys.symbol.xmark'), label: t('vnc.vncsheetscaffold.6c14bd', undefined, '关闭', this.i18nRevision) + ' ' + this.title, tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.onTrailingClose(); } })
      }
    }.width('100%').padding({
      left: AppSpace.sheetPadding,
      right: AppSpace.sheetPadding,
      top: this.compactHeight() ? AppSpace.md : AppSpace.xl,
      bottom: this.compactHeight() ? AppSpace.sm : AppSpace.lg
    })
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  private body(inlineFooter: boolean) {
    Column() {
      if (this.subtitle !== '' && (this.stepText !== '' || this.compactHeight())) {
        Text(this.subtitle).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .lineHeight(AppType.caption.lineHeight).width('100%')
          .margin({ bottom: this.compactHeight() ? AppSpace.md : AppSpace.lg })
      }
      this.contentBuilder()
      if (inlineFooter && this.showFooter) {
        this.footerBuilder()
      }
    }.width('100%').padding({
      left: AppSpace.sheetPadding,
      right: AppSpace.sheetPadding,
      bottom: this.compactHeight() ? AppSpace.md : AppSpace.xl
    })
  }

  @Builder
  private boundedFooter() {
    Column() {
      Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider)
      Row() {
        this.footerBuilder()
      }.width('100%').padding({
        left: AppSpace.sheetPadding,
        right: AppSpace.sheetPadding,
        top: this.compactHeight() ? AppSpace.sm : AppSpace.lg,
        bottom: this.compactHeight() ? AppSpace.xs : AppSpace.md
      })
    }
    .width('100%')
    .safeAreaPadding({ bottom: this.bottomSafePadding })
    .backgroundColor(this.pal().card)
  }

  build() {
    Column() {
      if (!this.actionOnlyHeight()) {
        this.header()
      }
      if (this.fitContent) {
        // VNC host-add sheets share one intrinsic content tree with their
        // action row so bindSheet can translate and scroll it above the IME.
        this.body(true)
      } else {
        // Settings, trust and Gateway callers retain a bounded body and
        // reachable footer inside their LARGE/fixed-height sheet host.
        Scroll() {
          this.body(false)
        }
        // A short body starts under the header instead of floating in the middle of the sheet.
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        if (this.showFooter) {
          this.boundedFooter()
        }
      }
    }
    .width('100%')
    .height(this.fitContent ? 'auto' : '100%')
    .constraintSize({ maxWidth: VNC_SHEET_MAX_WIDTH })
    .backgroundColor(this.pal().sheetBg)
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = next.height as number;
      if (Number.isFinite(height) && height > 0 && Math.abs(height - this.measuredHeight) >= 0.5) {
        this.measuredHeight = height;
      }
    })
  }
}
