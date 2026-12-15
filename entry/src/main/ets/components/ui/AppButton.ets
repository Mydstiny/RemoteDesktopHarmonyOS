import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentTextOnDark, appUiAccentTextOnSurface, appUiButtonFill } from '../../common/AppUiColorPolicy';
import { liquidPressLight, liquidPressMotion, liquidPressScale, liquidPressShadow, liquidRimColor } from './LiquidPress';

/** What a button does, which sets how loud it looks. One PRIMARY per screen. */
export enum AppButtonKind {
  /** The main action: accent fill. */
  PRIMARY = 0,
  /** An alternative action: neutral fill. */
  SECONDARY = 1,
  /** A light accent action beside a primary, or a selected state. */
  TONAL = 2,
  /** Low emphasis, inline with text. */
  TEXT = 3,
  /** Deletes, disconnects, removes. */
  DANGER = 4
}

export enum AppButtonSize {
  /** 32vp, its touch area still 44vp. For inline and dense rows. */
  SM = 0,
  /** 44vp. The default. */
  MD = 1,
  /** 52vp. The full-width action at the bottom of a sheet. */
  LG = 2
}

/** The colours of a button kind on a palette: [fill, text]. */
export function appButtonColors(kind: AppButtonKind, pal: Palette, accent: string, light: boolean): string[] {
  // Each side falls back to the text colour when the accent would not read on it (a pale accent on light, a navy on dark).
  const accentText: string = light ? appUiAccentTextOnSurface(accent, pal.text) :
    appUiAccentTextOnDark(accent, pal.text);
  switch (kind) {
    case AppButtonKind.PRIMARY:
      return [appUiButtonFill(accent), pal.onPrimary];
    case AppButtonKind.SECONDARY:
      return [pal.surface, pal.text];
    case AppButtonKind.TONAL:
      return [pal.primarySoft, accentText];
    case AppButtonKind.DANGER:
      return [pal.dangerSoft, pal.danger];
    default:
      return ['rgba(0,0,0,0)', accentText];
  }
}

export function appButtonHeight(size: AppButtonSize): number {
  if (size === AppButtonSize.SM) { return AppSize.controlSm; }
  if (size === AppButtonSize.LG) { return AppSize.controlXl; }
  return AppSize.minTouchTarget;
}

/**
 * The app's button. A capsule; a press swells it like a drop of glass, the pointer lightens it, keyboard focus draws an accent ring, and a
 * disabled or loading button ignores taps. Put `.layoutWeight(1)` on it and set `stretch` to share a row.
 */
@Component
export struct AppButton {
  @StorageProp('currentTheme') @Watch('syncTheme') appTheme: string = 'light';
  /** A 设置 → 教程 replay's theme ('light' / 'dark'); '' follows the app. Never written to AppStorage. */
  @Prop @Watch('syncTheme') themeOverride: string = '';
  @State theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop label: string = '';
  @Prop kind: AppButtonKind = AppButtonKind.PRIMARY;
  @Prop buttonSize: AppButtonSize = AppButtonSize.MD;
  /** A sys.symbol resource shown before the label. */
  @Prop symbol: Resource | undefined = undefined;
  @Prop isEnabled: boolean = true;
  /** Shows a spinner in place of the symbol and ignores taps. */
  @Prop loading: boolean = false;
  /** Fill the width it is given. */
  @Prop stretch: boolean = false;
  /** Read by the screen reader instead of the label, when the label alone is ambiguous. */
  @Prop a11yLabel: string = '';
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  onTap: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private colors(): string[] { return appButtonColors(this.kind, this.pal(), this.accent, this.theme === 'light'); }

  private fill(): string {
    if (this.kind === AppButtonKind.TEXT && this.hovered && this.active()) { return this.pal().hoverOverlay; }
    return this.colors()[0];
  }

  /** It has a body that can lift: all kinds but TEXT. */
  private lifts(): boolean { return this.kind !== AppButtonKind.TEXT; }

  private active(): boolean { return this.isEnabled && !this.loading; }

  private fontSize(): number {
    if (this.buttonSize === AppButtonSize.SM) { return AppType.footnote.size; }
    if (this.buttonSize === AppButtonSize.LG) { return AppType.callout.size; }
    return AppType.body.size;
  }

  private sidePadding(): number {
    if (this.buttonSize === AppButtonSize.SM) { return AppSpace.lg; }
    if (this.buttonSize === AppButtonSize.LG) { return AppSpace.xxl; }
    return AppSpace.xl;
  }

  /** SM keeps a 44vp tall touch area around its 32vp body. */
  private touchInset(): number {
    return Math.max(0, (AppSize.minTouchTarget - appButtonHeight(this.buttonSize)) / 2);
  }

  private syncTheme(): void {
    this.theme = this.themeOverride === 'light' || this.themeOverride === 'dark' ? this.themeOverride : this.appTheme;
  }

  aboutToAppear(): void {
    this.syncTheme();
  }

  build() {
    Row({ space: AppSpace.sm }) {
      if (this.loading) {
        LoadingProgress().width(AppSize.iconMd).height(AppSize.iconMd).color(this.colors()[1])
          .accessibilityLevel('no')
      } else if (this.symbol !== undefined) {
        SymbolGlyph(this.symbol as Resource).fontSize(this.buttonSize === AppButtonSize.SM ? AppSize.iconSm : AppSize.iconMd)
          .fontColor([this.colors()[1]]).accessibilityLevel('no')
      }
      if (this.label.length > 0) {
        Text(this.label).fontSize(this.fontSize()).fontWeight(AppWeight.semibold).fontColor(this.colors()[1])
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
      }
    }
    .constraintSize({ minWidth: this.stretch ? '100%' : AppSize.minTouchTarget })
    .height(appButtonHeight(this.buttonSize))
    .padding({ left: this.sidePadding(), right: this.sidePadding() })
    .justifyContent(FlexAlign.Center)
    .borderRadius(appButtonHeight(this.buttonSize) / 2)
    .backgroundColor(this.fill())
    .border({ width: AppStroke.hairline, color: this.lifts() ? liquidRimColor(this.pressed, this.theme !== 'light') : 'rgba(255,255,255,0)' })
    .shadow(liquidPressShadow(this.pressed && this.lifts(), this.theme !== 'light'))
    .brightness(this.hovered && this.lifts() && this.active() && !this.pressed ? 1.06 : liquidPressLight(this.pressed && this.lifts()))
    .scale(liquidPressScale(this.pressed))
    // TEXT has no body to swell, so it also dims.
    .opacity(this.isEnabled ? (this.pressed && (!this.lifts() || AppMotion.reduced()) ? 0.7 : 1) : 0.45)
    .animation(liquidPressMotion())
    .responseRegion({ x: 0, y: -this.touchInset(), width: '100%', height: appButtonHeight(this.buttonSize) + 2 * this.touchInset() })
    .focusable(this.active())
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityText(this.a11yLabel.length > 0 ? this.a11yLabel : this.label)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onHover((isHover: boolean): void => { this.hovered = isHover; })
    .onTouch((event: TouchEvent): void => {
      // Only a press needs the button usable; Up/Cancel always clear it, in case it was disabled mid-press.
      if (event.type === TouchType.Down && this.active()) { this.pressed = true; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
    })
    .onClick((): void => { if (this.active()) { this.onTap(); } })
  }
}
