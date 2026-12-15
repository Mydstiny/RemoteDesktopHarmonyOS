import { ColorMetrics, display, LengthMetrics, window } from '@kit.ArkUI';
/** Protocol entry for the modern add-host wizard. */
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import {
  ProtocolIconKey,
  protocolIcon,
  protocolIconDescriptor
} from '../../services/ProtocolIconPolicy';
import {
  dispatchSelectedHostProtocol,
  HostProtocolPickerOptionState,
  resolveHostProtocolPickerIconTint,
  resolveHostProtocolPickerOption,
  resolveMoonlightPickerIconMode
} from '../../services/HostProtocolPickerPolicy';
import { AppSheetHeader } from '../AppSheetHeader';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

@Component
export struct HostProtocolPicker {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  // The add-shell entry and the runtime protocol capability are separate
  // gates. The entry can be reviewed before pairing/streaming is released.
  @Prop moonlightFabEntryAvailable: boolean = false;
  @Prop moonlightProtocolAvailable: boolean = false;
  /** Pro 工作区与布局 is visible on this device: offered as the last option. */
  /** Mac high performance (D-034) is offered only where the build opens it and Pro covers it. */
  /** Types left out in 精简设置: listed under 「更多类型」; picking one brings it back. */
  @Prop hiddenTypes: string[] = [];
  @State private moreShown: boolean = false;
  onSelect: (protocol: string) => void = (_protocol: string): void => {};
  onClose: () => void = (): void => {};
  @State moonlightIconFailed: boolean = false;
  @State private hoverKey: string = '';
  @State private pressKey: string = '';
  /** Flips once the sheet is on screen, so the rows fade in one after another. */
  @State private appeared: boolean = false;
  @State private windowHeightVp: number = 0;

  aboutToAppear(): void {
    // On a PC the app is a window smaller than the screen: bound the list by the window, or the whole sheet scrolls
    // (header included) instead of the list.
    try {
      window.getLastWindow(this.getUIContext().getHostContext()).then((win: window.Window): void => {
        const height: number = this.getUIContext().px2vp(win.getWindowProperties().windowRect.height);
        if (Number.isFinite(height) && height > 0) { this.windowHeightVp = height; }
      }).catch((): void => {});
    } catch (_error) {
      // The screen-based bound below stays.
    }
  }

  /** On the list now: kept, or every type once 「更多类型」 is open. */
  private offered(type: string): boolean { return this.moreShown || this.hiddenTypes.indexOf(type) < 0; }

  /** The option list scrolls once it would push the sheet past ~85% of the window (header excluded). */
  private listMaxHeight(): number {
    if (this.windowHeightVp > 0) { return Math.max(240, Math.round(this.windowHeightVp * 0.85) - 110); }
    try {
      const screen: display.Display = display.getDefaultDisplaySync();
      return Math.max(240, Math.round(screen.height / Math.max(1, screen.densityPixels) * 0.85) - 110);
    } catch (_error) {
      return 520;
    }
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private iconTint(state: HostProtocolPickerOptionState): string {
    return resolveHostProtocolPickerIconTint(state.enabled,
      appUiAccentTextOnSurface(this.accentColor, this.pal().text), this.pal().text3);
  }

  private optionSymbol(protocol: string): Resource {
    if (protocol === 'moonlight') { return protocolIconDescriptor('moonlight').fallback; }
    return protocolIcon(protocol as ProtocolIconKey);
  }

  /** The row fill: surface, with the hover or press overlay laid over it on an option that can be chosen. */
  private rowFill(protocol: string, enabled: boolean): string {
    const base: string = this.pal().surface;
    if (!enabled) { return base; }
    if (this.pressKey === protocol) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoverKey === protocol) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  private rowA11y(title: string, subtitle: string, state: HostProtocolPickerOptionState): string {
    return title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + subtitle + (state.statusLabel !== '' ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + state.statusLabel : '');
  }

  @Builder private statusTag(label: string) {
    Text(label).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
      .maxFontScale(AppType.denseMaxFontScale)
      .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xxs, bottom: AppSpace.xxs })
      .borderRadius(AppRadius.full).backgroundColor(this.pal().card)
      .accessibilityLevel('no')
  }

  @Builder private protocolOption(protocol: string, title: string, subtitle: string,
    state: HostProtocolPickerOptionState, index: number) {
    Row({ space: AppSpace.lg }) {
      Stack() {
        if (protocol === 'moonlight' &&
          resolveMoonlightPickerIconMode(this.moonlightIconFailed) === 'brand') {
          Image(protocolIconDescriptor('moonlight').resource)
            .width(AppSize.iconLg).height(AppSize.iconLg)
            .fillColor(this.iconTint(state))
            .accessibilityLevel('no')
            .onError((): void => { this.moonlightIconFailed = true; })
        } else {
          SymbolGlyph(this.optionSymbol(protocol)).fontSize(AppSize.iconLg)
            .fontColor([this.iconTint(state)]).accessibilityLevel('no')
        }
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg)
      .backgroundColor(state.enabled ? this.pal().primarySoft : this.pal().card)
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Row({ space: AppSpace.sm }) {
        if (state.statusLabel !== '') { this.statusTag(state.statusLabel) }
        if (state.enabled) {
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconMd).fontColor([this.pal().text3])
            .accessibilityLevel('no')
        }
      }.alignItems(VerticalAlign.Center)
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight + AppSpace.md })
    .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.xl).backgroundColor(this.rowFill(protocol, state.enabled))
    .margin({ bottom: AppSpace.md })
    .scale(this.pressKey === protocol && state.enabled ? { x: 0.98, y: 0.98 } : { x: 1, y: 1 })
    .animation(AppMotion.ease(AppMotion.instant))
    .opacity(this.appeared ? state.opacity : 0)
    .translate({ y: this.appeared ? 0 : AppSpace.md })
    .animation({ duration: AppMotion.duration(AppMotion.standard), curve: AppMotion.easeEnter,
      delay: AppMotion.staggerDelay(index) })
    .focusable(state.enabled)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(this.rowA11y(title, subtitle, state))
    .accessibilityDescription(state.enabled ? '' : t('nav_hosts.hostprotocolpicker.4dddd9', undefined, '暂不可用', this.i18nRevision))
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverKey = protocol; } else if (this.hoverKey === protocol) { this.hoverKey = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && state.enabled) { this.pressKey = protocol; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressKey = ''; }
    })
    .onClick((): void => {
      dispatchSelectedHostProtocol(state, this.onSelect);
    })
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('nav_hosts.hostprotocolpicker.93b0cd', undefined, '添加远程主机', this.i18nRevision), subtitle: t('nav_hosts.hostprotocolpicker.1451fc', undefined, '选择要连接的协议', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.onClose(); } })
        .margin({ bottom: AppSpace.md })
      Scroll() {
        Column() {
      if (this.offered('rdp')) {
      this.protocolOption('rdp', 'RDP', t('nav_hosts.hostprotocolpicker.b9c8d3', undefined, '连接 Windows 远程桌面', this.i18nRevision),
        resolveHostProtocolPickerOption('rdp', true), 0)
      }
      if (this.offered('rustdesk')) {
      this.protocolOption('rustdesk', 'RustDesk', t('nav_hosts.hostprotocolpicker.ec10e4', undefined, '中继、直连与局域网发现', this.i18nRevision),
        resolveHostProtocolPickerOption('rustdesk', true), 1)
      }
      if (this.offered('ssh')) {
      this.protocolOption('ssh', 'SSH', t('nav_hosts.hostprotocolpicker.5da24d', undefined, '密码或密钥登录服务器', this.i18nRevision),
        resolveHostProtocolPickerOption('ssh', true), 2)
      }
      if (this.offered('vnc')) {
      this.protocolOption('vnc', 'VNC', t('nav_hosts.hostprotocolpicker.d86a92', undefined, '跨平台屏幕控制、直连与 UltraVNC Repeater', this.i18nRevision),
        resolveHostProtocolPickerOption('vnc', true), 3)
      }
      if (this.offered('moonlight')) {
      this.protocolOption('moonlight', 'Moonlight', t('nav_hosts.hostprotocolpicker.9b43c7', undefined, '低延迟游戏与桌面串流', this.i18nRevision),
        resolveHostProtocolPickerOption('moonlight',
          this.moonlightProtocolAvailable, this.moonlightFabEntryAvailable), 4)
      }
      if (this.hiddenTypes.length > 0 && !this.moreShown) {
        Row({ space: AppSpace.xs }) {
          Text(t('lite.more_types', [{ key: 'count', value: this.hiddenTypes.length.toString() }], '更多类型（{count}）', this.i18nRevision))
            .fontSize(AppType.body.size).fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
          SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm)
            .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text)]).accessibilityLevel('no')
        }
        .width('100%').height(AppSize.minTouchTarget).justifyContent(FlexAlign.Center)
        .focusable(true).accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick((): void => { this.getUIContext().animateTo(AppMotion.spring(), (): void => { this.moreShown = true; }); })
      }
      Row({ space: AppSpace.md }) {
        SymbolGlyph($r('sys.symbol.info_circle')).fontSize(AppSize.iconSm)
          .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)])
          .margin({ top: AppSpace.xxs }).accessibilityLevel('no')
        Text(t('nav_hosts.hostprotocolpicker.e96930', undefined, '连接前需先在目标设备启用对应服务；完整准备步骤见「设置 → 教程 → 连接前准备」', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).lineHeight(AppType.caption.lineHeight)
          .layoutWeight(1)
      }
      .width('100%').alignItems(VerticalAlign.Top)
      .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.xxs })
        }.width('100%')
      }.width('100%').constraintSize({ maxHeight: this.listMaxHeight() }).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false }).align(Alignment.Top)
    }.width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md, bottom: AppSpace.lg })
    .backgroundColor(this.pal().sheetBg)
    .onAppear((): void => { this.appeared = true; })
  }
}
