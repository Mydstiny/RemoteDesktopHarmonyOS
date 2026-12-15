import { liquidSlider } from './ui/LiquidSlider';
import { HarmonySystemKeyCapture } from '../services/HarmonySystemKeyCapture';
import { deviceInfo } from '@kit.BasicServicesKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import {
  appUiAccentTextOnSurface,
  appUiButtonFill,
  appUiLayer,
  appUiOnAccentText,
  appUiSwitchOnColor
} from '../common/AppUiColorPolicy';
import { AppConfig, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppChoiceRow } from './ui/AppChoiceRow';
import { appConfirm, appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider } from './ui/AppGroup';
import { AppIconButton, AppIconTone } from './ui/AppIconButton';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { defaultRemoteKeyboardBehavior, RemoteKeyboardAutoOpenPolicy, RemoteKeyboardInputIntent,
  RemoteKeyboardPlacement } from '../services/RemoteTextInputPolicy';
import {
  normalizeRemoteShortcutPlatform,
  RemoteKeyboardPreferences,
  RemoteShortcutPlatform
} from '../services/RemoteKeyboardSettingsPolicy';
import {
  RemoteKeyboardSettingsService,
  RemoteSystemInputMethodInfo,
  RemoteSystemInputMethodSnapshot
} from '../services/RemoteKeyboardSettingsService';
import {
  VirtualKeyboardSettingsContentLayout,
  VirtualKeyboardSettingsSection,
  virtualKeyboardSettingsContentLayout
} from '../services/SettingsSheetRoutePolicy';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  defaultHarmonyShortcutBlockingPreferences,
  decodeHarmonyShortcutBlockingPreferences,
  encodeHarmonyShortcutBlockingPreferences,
  harmonyShortcutBlockingEnabled,
  harmonyShortcutDeviceClass,
  harmonyShortcutProtocolSelection,
  harmonyShortcutProtocols,
  HarmonyShortcutBlockingPreferences,
  HarmonyShortcutDeviceClass,
  HarmonyShortcutProtocol,
  HARMONY_VOLUME_KEY_FORWARD_DEFAULT,
  HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY
} from '../services/HarmonyShortcutBlockingPolicy';
import { t, tp, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct VirtualKeyboardSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('systemKeyCaptureCapability') systemKeyCapability: string = 'not-probed';
  @StorageProp(HARMONY_VOLUME_KEY_FORWARD_STORAGE_KEY) volumeKeyForward: boolean = HARMONY_VOLUME_KEY_FORWARD_DEFAULT;
  @StorageProp('remoteLocalKeyboardKind') localKeyboardKind: string = 'auto';
  @StorageProp('systemKeyCaptureCode') systemKeyCode: number = 0;
  @StorageProp('systemHotkeyInventoryCount') systemHotkeyCount: number = 0;
  @StorageProp('systemHotkeyInventoryState') systemHotkeyState: string = 'unknown';
  private async copySystemHotkeyReport(): Promise<void> {
    const capture: HarmonySystemKeyCapture = HarmonySystemKeyCapture.getInstance();
    await capture.refreshInventory();
    try {
      const report: string = capture.inventoryReport(deviceInfo.deviceType, deviceInfo.sdkApiVersion, deviceInfo.osFullName);
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, report));
      appToast(t('settings.virtualkeyboardsettingssheet.556c60', undefined, '系统快捷键清单已复制，可用于反馈核对', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (_error) {
      appToast(t('settings.virtualkeyboardsettingssheet.0fcff1', undefined, '暂时无法复制快捷键清单', this.i18nRevision), AppToastKind.ERROR);
    }
  }
  private systemKeyCapabilityText(): string {
    if (this.systemKeyCapability === 'available') { return t('settings.virtualkeyboardsettingssheet.397118', undefined, '已获授权', this.i18nRevision); }
    if (this.systemKeyCapability === 'permission-denied') { return t('settings.virtualkeyboardsettingssheet.06d83e', undefined, '未获授权，部分系统组合仍由鸿蒙处理', this.i18nRevision); }
    if (this.systemKeyCapability === 'unsupported') { return t('settings.virtualkeyboardsettingssheet.e939d4', undefined, '此系统不支持', this.i18nRevision); }
    if (this.systemKeyCapability === 'release-failed') { return t('settings.virtualkeyboardsettingssheet.702810', undefined, '释放失败，请关闭应用后重试', this.i18nRevision); }
    if (this.systemKeyCapability === 'failed') { return t('settings.virtualkeyboardsettingssheet.b16544', undefined, '暂不可用（', this.i18nRevision) + this.systemKeyCode.toString() + t('common.punct.close_paren', undefined, '）', this.i18nRevision); }
    return t('settings.virtualkeyboardsettingssheet.b4d823', undefined, '连接远程会话后检测', this.i18nRevision);
  }

  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentTheme') theme: string = 'light';
  @State private platformMode: string = 'windows';
  @State private simpleKeyboardEnabled: boolean = false;
  @State private functionKeysVisible: boolean = true;
  @State private closeAfterShortcut: boolean = false;
  @State private autoOpenPolicy: RemoteKeyboardAutoOpenPolicy = 'off';
  @State private inputIntent: RemoteKeyboardInputIntent = 'automatic';
  @State private avoidanceEnabled: boolean = true;
  @State private placement: RemoteKeyboardPlacement = 'nearKeyboard';
  @State private gapVp: number = 16;
  @State private systemSnapshot: RemoteSystemInputMethodSnapshot = {
    available: false, currentLabel: '', currentSubtype: '', methods: [], error: ''
  };
  @State private systemLoading: boolean = false;
  @State private viewportWidth: number = 360;
  @State private viewportHeight: number = 640;
  @State private harmonyShortcutBlocking: HarmonyShortcutBlockingPreferences =
    defaultHarmonyShortcutBlockingPreferences();
  @StorageProp('isDesktopDevice') private isDesktopDevice: boolean = false;
  @StorageProp('isPadDevice') private isPadDevice: boolean = false;
  @State private selectedHarmonyShortcutDevice: HarmonyShortcutDeviceClass = 'phone';
  @Prop requestedSection: VirtualKeyboardSettingsSection = 'system';
  /** Bumped when a save fails, so the switches go back to the stored values even where those did not change. */
  @State private switchRevision: number = 0;
  /** Which tappable cell the pointer is over / a finger is on ('' : none). */
  @State private hoverKey: string = '';
  @State private pressedKey: string = '';
  private readonly service: RemoteKeyboardSettingsService =
    RemoteKeyboardSettingsService.getInstance();
  onClose: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private hoverOn(key: string, isHover: boolean): void {
    if (isHover) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
  }

  private pressOn(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedKey = key; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressedKey = ''; }
  }

  /** A tappable cell's fill: the press or hover overlay laid over its resting (or chosen) fill. */
  private cellFill(key: string, base: string): string {
    if (this.pressedKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoverKey === key) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  aboutToAppear(): void {
    const context: common.Context = getContext(this) as common.Context;
    const values: RemoteKeyboardPreferences = this.service.init(context);
    this.platformMode = values.shortcutPlatform;
    this.simpleKeyboardEnabled = values.simpleKeyboardEnabled;
    this.functionKeysVisible = values.functionKeysVisible;
    this.closeAfterShortcut = values.closePanelAfterShortcut;
    const behavior = values.behavior ?? defaultRemoteKeyboardBehavior();
    this.autoOpenPolicy = behavior.autoOpenPolicy;
    this.inputIntent = behavior.inputIntent;
    this.avoidanceEnabled = behavior.avoidanceEnabled;
    this.placement = behavior.placement;
    this.gapVp = behavior.gapVp;
    this.harmonyShortcutBlocking = this.service.loadHarmonyShortcutBlocking(context);
    this.selectedHarmonyShortcutDevice = harmonyShortcutDeviceClass(
      this.isDesktopDevice, this.isPadDevice);
    if (this.requestedSection === 'system') { this.refreshSystemInputMethods(); }
  }

  private pageTitle(): string {
    if (this.requestedSection === 'behavior') { return t('settings.search.r26.title', undefined, '输入行为', this.i18nRevision); }
    if (this.requestedSection === 'shortcuts') { return t('settings.search.r27.title', undefined, '快捷键平台', this.i18nRevision); }
    if (this.requestedSection === 'functions') { return t('settings.search.r28.title', undefined, '功能键与面板', this.i18nRevision); }
    if (this.requestedSection === 'harmonyShortcuts') { return t('settings.search.r29.title', undefined, '屏蔽鸿蒙快捷键', this.i18nRevision); }
    return t('settings.search.r25.title', undefined, '系统输入法', this.i18nRevision);
  }

  private pageSubtitle(): string {
    if (this.requestedSection === 'behavior') {
      return t('settings.virtualkeyboardsettingssheet.3ac117', undefined, '控制连接中 HarmonyOS 软键盘的文本输入方式', this.i18nRevision);
    }
    if (this.requestedSection === 'shortcuts') {
      return t('settings.virtualkeyboardsettingssheet.736fc7', undefined, '设置组合键目录与修饰键的默认显示方式', this.i18nRevision);
    }
    if (this.requestedSection === 'functions') {
      return t('settings.virtualkeyboardsettingssheet.64c314', undefined, '分别管理功能键入口与组合键面板的发送行为', this.i18nRevision);
    }
    if (this.requestedSection === 'harmonyShortcuts') {
      return t('settings.virtualkeyboardsettingssheet.1f1fd2', undefined, '打开后本机屏蔽并发送远端；关闭后由鸿蒙处理', this.i18nRevision);
    }
    return t('settings.virtualkeyboardsettingssheet.e38573', undefined, '查看当前输入法，并进入 HarmonyOS 官方设置', this.i18nRevision);
  }

  private platform(): RemoteShortcutPlatform {
    return normalizeRemoteShortcutPlatform(this.platformMode);
  }

  private savePreferences(): void {
    const values: RemoteKeyboardPreferences = {
      shortcutPlatform: this.platform(),
      simpleKeyboardEnabled: this.simpleKeyboardEnabled,
      functionKeysVisible: this.functionKeysVisible,
      closePanelAfterShortcut: this.closeAfterShortcut,
      behavior: { version: 1, autoOpenPolicy: this.autoOpenPolicy, inputIntent: this.inputIntent,
        avoidanceEnabled: this.avoidanceEnabled, placement: this.placement, gapVp: this.gapVp }
    };
    if (!this.service.savePreferences(values, getContext(this) as common.Context)) {
      const retained = this.service.loadPreferences(getContext(this) as common.Context);
      const behavior = retained.behavior ?? defaultRemoteKeyboardBehavior();
      this.platformMode = retained.shortcutPlatform; this.simpleKeyboardEnabled = retained.simpleKeyboardEnabled;
      this.functionKeysVisible = retained.functionKeysVisible; this.closeAfterShortcut = retained.closePanelAfterShortcut;
      this.autoOpenPolicy = behavior.autoOpenPolicy; this.inputIntent = behavior.inputIntent;
      this.avoidanceEnabled = behavior.avoidanceEnabled; this.placement = behavior.placement; this.gapVp = behavior.gapVp;
      this.switchRevision++;
      appToast(t('settings.virtualkeyboardsettingssheet.64d0a1', undefined, '键盘设置保存失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private selectPlatform(platform: RemoteShortcutPlatform): void {
    this.platformMode = platform;
    this.savePreferences();
  }

  private setHarmonyShortcutBlocking(
    deviceClass: HarmonyShortcutDeviceClass,
    protocol: HarmonyShortcutProtocol,
    enabled: boolean
  ): void {
    const before: string = encodeHarmonyShortcutBlockingPreferences(
      this.harmonyShortcutBlocking);
    const next: HarmonyShortcutBlockingPreferences | null =
      this.service.setHarmonyShortcutBlockingPreference(
        deviceClass, protocol, enabled, getContext(this) as common.Context);
    if (next === null) {
      this.harmonyShortcutBlocking = decodeHarmonyShortcutBlockingPreferences(before);
      this.switchRevision++;
      appToast(t('settings.virtualkeyboardsettingssheet.420df5', undefined, '鸿蒙快捷键屏蔽设置保存失败', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.harmonyShortcutBlocking = next;
  }

  private harmonyShortcutDeviceLabel(deviceClass: HarmonyShortcutDeviceClass): string {
    if (deviceClass === 'phone') { return t('settings.virtualkeyboardsettingssheet.9c01ad', undefined, '手机', this.i18nRevision); }
    if (deviceClass === 'pad') { return 'Pad'; }
    return 'PC';
  }

  private harmonyShortcutDeviceSubtitle(deviceClass: HarmonyShortcutDeviceClass): string {
    const selection = harmonyShortcutProtocolSelection(
      this.harmonyShortcutBlocking, deviceClass);
    let count: number = 0;
    if (selection.rdp) { count++; }
    if (selection.rustdesk) { count++; }
    if (selection.vnc) { count++; }
    if (selection.moonlight) { count++; }
    if (selection.ssh) { count++; }
    return count === 0 ? t('settings.virtualkeyboardsettingssheet.a754e1', undefined, '未屏蔽', this.i18nRevision) : (count === 5 ? t('settings.virtualkeyboardsettingssheet.2d50ac', undefined, '全部协议已屏蔽', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.f0ec85', undefined, '已屏蔽 ', this.i18nRevision) + tp('settings.intercepted_protocol_count', count, undefined, '{count} 个协议', this.i18nRevision));
  }

  private harmonyShortcutDeviceOptions(): HarmonyShortcutDeviceClass[] {
    return ['phone', 'pad', 'pc'];
  }

  private harmonyShortcutProtocolLabel(protocol: HarmonyShortcutProtocol): string {
    if (protocol === 'rdp') { return 'RDP'; }
    if (protocol === 'rustdesk') { return 'RustDesk'; }
    if (protocol === 'ssh') { return 'SSH'; }
    if (protocol === 'vnc') { return 'VNC'; }
    return 'Moonlight';
  }

  private harmonyShortcutProtocolStatus(
    deviceClass: HarmonyShortcutDeviceClass,
    protocol: HarmonyShortcutProtocol
  ): string {
    return harmonyShortcutBlockingEnabled(this.harmonyShortcutBlocking, deviceClass, protocol) ?
      t('settings.virtualkeyboardsettingssheet.374a3e', undefined, '发送到远端', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.be91d0', undefined, '由鸿蒙处理', this.i18nRevision);
  }

  private refreshSystemInputMethods(): void {
    if (this.systemLoading) { return; }
    this.systemLoading = true;
    this.service.readSystemInputMethods().then((snapshot: RemoteSystemInputMethodSnapshot): void => {
      this.systemSnapshot = snapshot;
      this.systemLoading = false;
    }).catch((_error: Error): void => {
      this.systemLoading = false;
      this.systemSnapshot = {
        available: false,
        currentLabel: '',
        currentSubtype: '',
        methods: [],
        error: t('settings.virtualkeyboardsettingssheet.f331a5', undefined, '读取系统输入法失败', this.i18nRevision)
      };
    });
  }

  private openSystemSettings(): void {
    const opened: boolean = this.service.openSystemInputMethodSettings(
      getContext(this) as common.UIAbilityContext);
    if (!opened) {
      appToast(t('settings.virtualkeyboardsettingssheet.ae52ce', undefined, '无法打开系统输入法设置', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private openInputMethodDetail(method: RemoteSystemInputMethodInfo): void {
    const opened: boolean = this.service.openSystemInputMethodDetail(
      getContext(this) as common.UIAbilityContext, method);
    if (!opened) {
      appToast(t('settings.virtualkeyboardsettingssheet.58112c', undefined, '无法打开该输入法详情', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private contentLayout(): VirtualKeyboardSettingsContentLayout {
    return virtualKeyboardSettingsContentLayout(this.viewportWidth, this.viewportHeight);
  }

  @Builder
  private sectionTitle(title: string, subtitle: string) {
    Column({ space: AppSpace.xxs }) {
      Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.semibold)
        .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%')
      Text(subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .fontFamily(AppConfig.fontFamily).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start)
      .margin({ top: this.contentLayout().sectionTopMargin, bottom: AppSpace.md + 2 })
  }

  // The values are getters: a plain value is copied when the builder is called and the row would never follow a
  // change (a failed save, the volume detail line).
  @Builder
  private switchRow(title: string, subtitle: () => string, isOn: () => boolean,
    onChange: (enabled: boolean) => void) {
    AppGroup() {
      AppSettingsSwitchRow({ title: title, detail: subtitle(), isOn: isOn(), revision: this.switchRevision,
        onChange: onChange })
    }
  }

  @Builder
  private infoRow(title: string, value: string) {
    Row({ space: AppSpace.lg }) {
      Text(title).fontSize(AppType.footnote.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
        .layoutWeight(1)
      Text(value).fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
        .maxLines(2).textAlign(TextAlign.End)
    }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget + 4 }).padding({
      left: this.contentLayout().cardPadding,
      right: this.contentLayout().cardPadding,
      top: AppSpace.lg,
      bottom: AppSpace.lg
    })
      .borderRadius(AppRadius.lg).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .accessibilityGroup(true)
  }

  /**
   * One cell of a pick-one or toggle grid (modifiers, key groups, keys, device classes). `selected` is a getter so the
   * cell redraws when the choice changes. Hover, press and keyboard focus show on every cell.
   */
  @Builder
  private pickCell(key: string, label: string, selected: () => boolean, cellHeight: number, weight: number, a11y: string,
    action: () => void) {
    Text(label).height(cellHeight).width('100%').layoutWeight(weight)
      .fontSize(AppType.caption.size).maxFontSize(AppType.caption.size).minFontSize(AppType.micro.size)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).maxFontScale(AppType.denseMaxFontScale)
      .fontWeight(selected() ? AppWeight.semibold : AppWeight.regular).fontFamily(AppConfig.fontFamily)
      .textAlign(TextAlign.Center).borderRadius(AppRadius.sm)
      .fontColor(selected() ? appUiOnAccentText(this.accentColor) : this.pal().text2)
      .backgroundColor(this.cellFill(key, selected() ? appUiButtonFill(this.accentColor) : this.pal().card))
      .border({ width: AppStroke.hairline, color: selected() ? appUiButtonFill(this.accentColor) : this.pal().cardBorder })
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityText(a11y)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilitySelected(selected())
      .onHover((isHover: boolean): void => { this.hoverOn(key, isHover); })
      .onTouch((event: TouchEvent): void => { this.pressOn(key, event); })
      .onClick(action)
  }

  @Builder
  private platformChoice(platform: RemoteShortcutPlatform, label: string, subtitle: string) {
    AppChoiceRow({ title: label, detail: subtitle, selected: this.platform() === platform, carded: true,
      onTap: (): void => { this.selectPlatform(platform); } }).layoutWeight(1)
  }

  @Builder
  private inputMethodRow(method: RemoteSystemInputMethodInfo) {
    Row({ space: AppSpace.md }) {
      Column({ space: AppSpace.xxs }) {
        Row({ space: AppSpace.sm }) {
          Text(method.label).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .fontFamily(AppConfig.fontFamily)
          if (method.current) {
            Text(t('settings.virtualkeyboardsettingssheet.25e74d', undefined, '当前', this.i18nRevision)).fontSize(AppType.micro.size).lineHeight(AppType.micro.lineHeight).fontWeight(AppWeight.semibold)
              .fontColor(appUiOnAccentText(this.accentColor))
              .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
              .borderRadius(AppRadius.xs).backgroundColor(appUiButtonFill(this.accentColor))
          }
          if (!method.enabled) {
            Text(t('settings.virtualkeyboardsettingssheet.8bb38e', undefined, '未启用', this.i18nRevision)).fontSize(AppType.micro.size).lineHeight(AppType.micro.lineHeight).fontColor(this.pal().text2)
              .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
              .borderRadius(AppRadius.xs).backgroundColor(this.pal().surface)
          }
        }
        Text(method.subtypeSummary.length > 0 ? method.subtypeSummary : method.bundleName)
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2).maxLines(2)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .accessibilityLevel('no')
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight }).padding(this.contentLayout().cardPadding)
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.cellFill('ime-' + method.bundleName + ':' + method.inputMethodId, this.pal().card))
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.sm })
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(t('settings.virtualkeyboardsettingssheet.179431', undefined, '打开 ', this.i18nRevision) + method.label + t('settings.virtualkeyboardsettingssheet.f3139b', undefined, ' 输入法详情', this.i18nRevision))
    .onHover((isHover: boolean): void => { this.hoverOn('ime-' + method.bundleName + ':' + method.inputMethodId, isHover); })
    .onTouch((event: TouchEvent): void => { this.pressOn('ime-' + method.bundleName + ':' + method.inputMethodId, event); })
    .onClick((): void => { this.openInputMethodDetail(method); })
  }

  @Builder
  private heroLine(text: string) {
    Text(text).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2).maxLines(2)
  }

  @Builder
  private pageHero(section: VirtualKeyboardSettingsSection, eyebrow: string) {
    Row({ space: AppSpace.lg + 2 }) {
      Row() {
        SymbolGlyph(section === 'harmonyShortcuts' ?
          $r('sys.symbol.lock_shield_fill') : $r('sys.symbol.keyboard'))
          .fontSize(AppSize.iconLg).fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text)])
          .accessibilityLevel('no')
      }.width(this.contentLayout().heroIconSize).height(this.contentLayout().heroIconSize)
        .justifyContent(FlexAlign.Center)
        .borderRadius(AppRadius.lg + 2).backgroundColor(this.pal().primarySoft)
      Column({ space: AppSpace.xs }) {
        Text(eyebrow).fontSize(AppType.body.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
        if (section === 'behavior') {
          this.heroLine(this.simpleKeyboardEnabled ? t('settings.virtualkeyboardsettingssheet.95d797', undefined, '精简键盘已开启', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.a662b6', undefined, '完整键盘已开启', this.i18nRevision))
        } else if (section === 'shortcuts') {
          this.heroLine(this.platform() === 'macos' ? 'macOS · Cmd / Option' : 'Windows · Ctrl / Alt / Win')
        } else if (section === 'functions') {
          this.heroLine((this.functionKeysVisible ? t('settings.virtualkeyboardsettingssheet.f9cc1d', undefined, '完整功能键', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.304588', undefined, '精简功能键', this.i18nRevision)) + ' · ' +
            (this.closeAfterShortcut ? t('settings.virtualkeyboardsettingssheet.8fe2e3', undefined, '发送后关闭', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.0057a6', undefined, '连续发送', this.i18nRevision)))
        } else if (section === 'harmonyShortcuts') {
          this.heroLine(this.harmonyShortcutDeviceLabel(this.selectedHarmonyShortcutDevice) + ' · ' +
            this.harmonyShortcutDeviceSubtitle(this.selectedHarmonyShortcutDevice))
        } else {
          this.heroLine(this.systemLoading ? t('settings.virtualkeyboardsettingssheet.d044ec', undefined, '正在读取系统输入法状态', this.i18nRevision) :
            (this.systemSnapshot.available ? t('settings.remoteportraitdisplaysetting.23ef9f', undefined, '当前：', this.i18nRevision) + this.systemSnapshot.currentLabel : t('settings.virtualkeyboardsettingssheet.410bf3', undefined, '由系统统一管理', this.i18nRevision)))
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').padding(this.contentLayout().heroPadding)
      .borderRadius(AppRadius.xxl).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .accessibilityGroup(true)
  }

  @Builder
  private refreshInputMethodsButton() {
    AppButton({ label: this.systemLoading ? t('settings.virtualkeyboardsettingssheet.70c184', undefined, '正在刷新…', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.7cc7f0', undefined, '刷新状态', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
      loading: this.systemLoading, onTap: (): void => { this.refreshSystemInputMethods(); } })
  }

  @Builder
  private openSystemInputMethodSettingsButton() {
    AppButton({ label: t('settings.virtualkeyboardsettingssheet.84a35e', undefined, '系统输入法设置', this.i18nRevision), stretch: true, onTap: (): void => { this.openSystemSettings(); } })
  }

  @Builder
  private systemInputMethodContent() {
    this.pageHero('system', t('settings.virtualkeyboardsettingssheet.79d6ca', undefined, 'HarmonyOS 官方输入法', this.i18nRevision))
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.c82e7d', undefined, '输入法状态', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.534133', undefined, '应用只读取公开状态，不会绕过系统权限切换输入法。', this.i18nRevision))
    if (this.contentLayout().stackPrimaryActions) {
      Column({ space: AppSpace.md }) {
        this.refreshInputMethodsButton()
        this.openSystemInputMethodSettingsButton()
      }.width('100%').margin({ bottom: AppSpace.md + 2 })
    } else {
      Row({ space: AppSpace.md }) {
        Column() { this.refreshInputMethodsButton() }.layoutWeight(1)
        Column() { this.openSystemInputMethodSettingsButton() }.layoutWeight(2)
      }.width('100%').margin({ bottom: AppSpace.md + 2 })
    }
    if (this.systemSnapshot.available) {
      Column({ space: AppSpace.sm }) {
        this.infoRow(t('settings.virtualkeyboardsettingssheet.c1737b', undefined, '当前输入法', this.i18nRevision), this.systemSnapshot.currentLabel)
        this.infoRow(t('settings.virtualkeyboardsettingssheet.a5e20c', undefined, '语言 / 子类型', this.i18nRevision), this.systemSnapshot.currentSubtype)
      }.width('100%')
      this.sectionTitle(t('settings.virtualkeyboardsettingssheet.eb3ca1', undefined, '已安装输入法', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.378033', undefined, '点按任一输入法可打开对应的系统详情页。', this.i18nRevision))
      ForEach(this.systemSnapshot.methods, (method: RemoteSystemInputMethodInfo): void => {
        this.inputMethodRow(method)
      }, (method: RemoteSystemInputMethodInfo): string =>
        method.bundleName + ':' + method.inputMethodId)
    } else if (!this.systemLoading) {
      this.infoRow(t('settings.virtualkeyboardsettingssheet.54289b', undefined, '系统输入法状态', this.i18nRevision),
        this.systemSnapshot.error.length > 0 ? this.systemSnapshot.error : t('settings.virtualkeyboardsettingssheet.7003d8', undefined, '当前设备未返回可用信息', this.i18nRevision))
    }
  }

  @Builder
  // `selected` is a getter: a plain boolean is copied when the builder is called, and ArkUI then never redraws the
  // choice, so tapping one saved the setting while the check mark and highlight stayed where they were.
  private behaviorChoice(title: string, subtitle: string, selected: () => boolean, action: () => void) {
    AppChoiceRow({ title: title, detail: subtitle, selected: selected(), carded: true, onTap: action })
  }

  @Builder
  private inputBehaviorContent() {
    this.pageHero('behavior', t('settings.virtualkeyboardsettingssheet.0ddbc4', undefined, '连接输入约定', this.i18nRevision))
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.75be1d', undefined, '键盘布局', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.571e90', undefined, '此行为仅影响连接中唤起的 HarmonyOS 软键盘。', this.i18nRevision))
    this.switchRow(t('settings.virtualkeyboardsettingssheet.38f0b9', undefined, '精简键盘模式', this.i18nRevision),
      (): string => t('settings.virtualkeyboardsettingssheet.9837db', undefined, '减少系统软键盘中的非必要扩展区域', this.i18nRevision),
      (): boolean => this.simpleKeyboardEnabled, (enabled: boolean): void => {
        this.simpleKeyboardEnabled = enabled;
        this.savePreferences();
      })
    this.sectionTitle(t('settings.section.virtualKeyboard', undefined, '键盘', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.1ff710', undefined, '与指针方式分开选择；连接中也可在控制模式旁切换。', this.i18nRevision))
    Column({ space: AppSpace.sm }) {
      this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.4afad8', undefined, '自动', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.86a7ca', undefined, '检测到实体键盘时直接转发按键（保持当前触控/触控板方式），无实体键盘时使用软键盘', this.i18nRevision), (): boolean => this.inputIntent === 'automatic', (): void => {
        this.inputIntent = 'automatic'; this.savePreferences();
      })
      this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.ac24fc', undefined, '软键盘', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.1332db', undefined, '始终用软键盘输入，远端输入框可自动弹出键盘', this.i18nRevision), (): boolean => this.inputIntent === 'virtual', (): void => {
        this.inputIntent = 'virtual'; this.savePreferences();
      })
      this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.469554', undefined, '实体键盘', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.ffaa32', undefined, '任何指针方式下都把按键和快捷键直接发到远端，软键盘不自动弹出', this.i18nRevision), (): boolean => this.inputIntent === 'physical', (): void => {
        this.inputIntent = 'physical'; this.savePreferences();
      })
    }.width('100%')
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.ef16d1', undefined, '远端输入框', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.d7c233', undefined, '自动弹起仅在软键盘模式下生效。', this.i18nRevision))
    Column({ space: AppSpace.sm }) {
      this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.5d7d58', undefined, '手动弹起', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.25c726', undefined, '通过连接侧栏打开键盘；SSH 点击终端仍可输入', this.i18nRevision), (): boolean => this.autoOpenPolicy === 'off', (): void => {
        this.autoOpenPolicy = 'off'; this.savePreferences();
      })
      this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.efb568', undefined, '智能弹起', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.fa98cf', undefined, '远端提供输入框信息时自动打开；不支持的连接可手动打开', this.i18nRevision), (): boolean => this.autoOpenPolicy === 'smart', (): void => {
        this.autoOpenPolicy = 'smart'; this.savePreferences();
      })
    }.width('100%')
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.9244ed', undefined, '屏幕避让', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.7533d6', undefined, '键盘弹出时是否移动 RDP、RustDesk、VNC 与 Moonlight 的画面；连接中也可在键盘菜单里切换。SSH 终端始终让光标留在键盘上方。', this.i18nRevision))
    this.switchRow(t('settings.virtualkeyboardsettingssheet.521dc7', undefined, '键盘弹出时上移画面', this.i18nRevision),
      (): string => t('settings.virtualkeyboardsettingssheet.63db90', undefined, '系统键盘让输入位置留在键盘上方，Windows/Mac 键盘按其「画面」设置上移；关闭后画面保持不动', this.i18nRevision),
      (): boolean => this.avoidanceEnabled, (enabled: boolean): void => {
        this.avoidanceEnabled = enabled;
        this.savePreferences();
      })
    if (this.avoidanceEnabled) {
      Column({ space: AppSpace.sm }) {
        this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.eda171', undefined, '贴近键盘上方', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.5cfc8d', undefined, '输入位置与键盘保留少量间距', this.i18nRevision), (): boolean => this.placement === 'nearKeyboard', (): void => {
          this.placement = 'nearKeyboard'; this.savePreferences();
        })
        this.behaviorChoice(t('settings.virtualkeyboardsettingssheet.282653', undefined, '仅保持可见', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.249730', undefined, '只有输入位置被遮挡时才移动', this.i18nRevision), (): boolean => this.placement === 'keepVisible', (): void => {
          this.placement = 'keepVisible'; this.savePreferences();
        })
        this.infoRow(t('settings.virtualkeyboardsettingssheet.107eba', undefined, '键盘上方间距', this.i18nRevision), Math.round(this.gapVp).toString() + ' vp')
        Slider({ value: this.gapVp, min: 8, max: 32, step: 1 })
          .contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
          .accessibilityText(t('settings.virtualkeyboardsettingssheet.107eba', undefined, '键盘上方间距', this.i18nRevision))
          .onChange((value: number, mode: SliderChangeMode): void => {
            this.gapVp = value;
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) { this.savePreferences(); }
          })
      }.width('100%')
    }
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.f2253c', undefined, '文本发送规则', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.0b4ef9', undefined, '这些兼容规则用于避免预编辑文字和远端按键重复。', this.i18nRevision))
    Column({ space: AppSpace.sm }) {
      this.infoRow(t('settings.virtualkeyboardsettingssheet.e4ee04', undefined, '输入类型', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.04a44e', undefined, '普通文本', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.9b1365', undefined, '回车键', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.6a4e15', undefined, '发送 Enter', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.0fa307', undefined, '候选预编辑', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.2fbac7', undefined, '确认候选后发送', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.b48b5b', undefined, '键盘唤起 / 收起', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.6bfdc2', undefined, '连接侧栏始终可手动控制', this.i18nRevision))
    }.width('100%')
  }

  @Builder
  private shortcutPlatformContent() {
    this.pageHero('shortcuts', t('settings.virtualkeyboardsettingssheet.87d31d', undefined, '默认快捷键目录', this.i18nRevision))
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.95cfa3', undefined, '默认平台', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.218ac4', undefined, '设置默认目录；连接中的组合键面板仍可随时切换。', this.i18nRevision))
    if (this.contentLayout().stackPrimaryActions) {
      Column({ space: AppSpace.md }) {
        Row() { this.platformChoice('windows', 'Windows', t('settings.virtualkeyboardsettingssheet.28af09', undefined, '通用键：Ctrl', this.i18nRevision)) }.width('100%')
        Row() { this.platformChoice('macos', 'macOS', t('settings.virtualkeyboardsettingssheet.105d05', undefined, '通用键：Cmd', this.i18nRevision)) }.width('100%')
      }.width('100%')
    } else {
      Row({ space: AppSpace.md + 2 }) {
        this.platformChoice('windows', 'Windows', t('settings.virtualkeyboardsettingssheet.28af09', undefined, '通用键：Ctrl', this.i18nRevision))
        this.platformChoice('macos', 'macOS', t('settings.virtualkeyboardsettingssheet.105d05', undefined, '通用键：Cmd', this.i18nRevision))
      }.width('100%')
    }
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.6ceca9', undefined, '实体键盘类型', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.c29c1f', undefined, '自动识别 Apple 键盘；识别不准时可手动指定。决定 Ctrl 与 Command 是否互换。', this.i18nRevision))
    Column({ space: AppSpace.md }) {
      this.localKeyboardChoice('auto', t('settings.virtualkeyboardsettingssheet.34f7dc', undefined, '自动识别', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.40431a', undefined, 'Apple 键盘按 Mac 键盘处理', this.i18nRevision))
      this.localKeyboardChoice('pc', t('settings.virtualkeyboardsettingssheet.1c8d55', undefined, 'PC 键盘', this.i18nRevision), 'Ctrl / Alt / Win')
      this.localKeyboardChoice('mac', t('settings.virtualkeyboardsettingssheet.f388a7', undefined, 'Mac 键盘', this.i18nRevision), 'Control / Option / Command')
    }.width('100%').margin({ bottom: AppSpace.sm })
    Column({ space: AppSpace.sm }) {
      this.infoRow(t('settings.virtualkeyboardsettingssheet.4a901c', undefined, 'PC 键盘 → macOS', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.00426d', undefined, 'Ctrl 作 Command，Win 作 Control', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.2884da', undefined, 'Mac 键盘 → Windows', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.0d6817', undefined, 'Command 作 Ctrl，Control 作 Win', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.c1f0ca', undefined, '同类键盘与系统', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.11511b', undefined, '所有按键保持原样', this.i18nRevision))
    }.width('100%')
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.131f35', undefined, '映射说明', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.4f3534', undefined, '切换平台只改变快捷键名称与组合目录，不会修改远端系统。', this.i18nRevision))
    Column({ space: AppSpace.sm }) {
      this.infoRow(t('settings.virtualkeyboardsettingssheet.4e9454', undefined, 'Windows 通用组合', this.i18nRevision), 'Ctrl+C / Ctrl+V / Ctrl+Z')
      this.infoRow(t('settings.virtualkeyboardsettingssheet.506c68', undefined, 'macOS 通用组合', this.i18nRevision), 'Cmd+C / Cmd+V / Cmd+Z')
      this.infoRow('macOS Control', t('settings.virtualkeyboardsettingssheet.727d37', undefined, '仅保留调度中心、空间切换等系统键', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.3e873b', undefined, '会话内切换', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.a257ad', undefined, '即时生效，可自由往返', this.i18nRevision))
    }.width('100%')
  }

  @Builder
  private localKeyboardChoice(value: string, title: string, detail: string) {
    AppChoiceRow({ title: title, detail: detail, selected: this.localKeyboardKind === value, carded: true,
      onTap: (): void => {
        if (!this.service.saveLocalKeyboardPreference(value, getContext(this) as common.Context)) {
          appToast(t('settings.virtualkeyboardsettingssheet.11b1f4', undefined, '键盘类型保存失败', this.i18nRevision), AppToastKind.ERROR);
        }
      } })
  }

  @Builder
  private functionPanelContent() {
    this.pageHero('functions', t('settings.virtualkeyboardsettingssheet.957308', undefined, '功能键与面板行为', this.i18nRevision))
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.cec167', undefined, '功能键目录', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.5ed233', undefined, '单独控制扩展功能键是否出现在连接面板。', this.i18nRevision))
    this.switchRow(t('settings.virtualkeyboardsettingssheet.b8f193', undefined, '显示完整功能键页', this.i18nRevision),
      (): string => t('settings.virtualkeyboardsettingssheet.f3591e', undefined, '包含 F1–F24、导航、Delete、锁定键、PrtSc、Pause 和 Menu；方向键始终独立显示', this.i18nRevision),
      (): boolean => this.functionKeysVisible, (enabled: boolean): void => {
        this.functionKeysVisible = enabled;
        this.savePreferences();
      })
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.a2a453', undefined, '面板发送行为', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.d6c25b', undefined, '面板关闭行为与功能键可见性互不影响。', this.i18nRevision))
    this.switchRow(t('settings.virtualkeyboardsettingssheet.6efec4', undefined, '发送后自动关闭面板', this.i18nRevision),
      (): string => t('settings.virtualkeyboardsettingssheet.8da6ba', undefined, '适合一次性快捷键；关闭此项后可连续发送多个组合键', this.i18nRevision),
      (): boolean => this.closeAfterShortcut, (enabled: boolean): void => {
        this.closeAfterShortcut = enabled;
        this.savePreferences();
      })
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.b2ae55', undefined, '触控约定', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.60e018', undefined, '连接中的浮层只拦截自身覆盖区域。', this.i18nRevision))
    Column({ space: AppSpace.sm }) {
      this.infoRow(t('settings.virtualkeyboardsettingssheet.0e6668', undefined, '面板覆盖区域', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.5bcd9e', undefined, '触控不会传到远端', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.05f561', undefined, '面板以外区域', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.42a5b3', undefined, '连接仍可正常触控', this.i18nRevision))
      this.infoRow(t('settings.virtualkeyboardsettingssheet.279953', undefined, '位置调整', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.394485', undefined, '拖动面板标题栏', this.i18nRevision))
    }.width('100%')
  }

  @Builder
  private harmonyShortcutProtocolRow(
    deviceClass: HarmonyShortcutDeviceClass,
    protocol: HarmonyShortcutProtocol
  ) {
    AppSettingsSwitchRow({ icon: protocolIcon(protocol), title: this.harmonyShortcutProtocolLabel(protocol),
      detail: this.harmonyShortcutProtocolStatus(deviceClass, protocol),
      isOn: harmonyShortcutBlockingEnabled(this.harmonyShortcutBlocking, deviceClass, protocol),
      revision: this.switchRevision,
      accessibilityLabel: this.harmonyShortcutDeviceLabel(deviceClass) + ' ' +
        this.harmonyShortcutProtocolLabel(protocol) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.harmonyShortcutProtocolStatus(deviceClass, protocol),
      onChange: (enabled: boolean): void => { this.setHarmonyShortcutBlocking(deviceClass, protocol, enabled); } })
  }

  @Builder
  private harmonyShortcutDeviceChoice(deviceClass: HarmonyShortcutDeviceClass) {
    this.pickCell('device-' + deviceClass, this.harmonyShortcutDeviceLabel(deviceClass),
      (): boolean => this.selectedHarmonyShortcutDevice === deviceClass, AppSize.minTouchTarget, 1,
      this.harmonyShortcutDeviceLabel(deviceClass),
      (): void => { this.selectedHarmonyShortcutDevice = deviceClass; })
  }

  @Builder
  private harmonyShortcutDevicePicker() {
    Row({ space: AppSpace.md }) {
      ForEach(this.harmonyShortcutDeviceOptions(),
        (deviceClass: HarmonyShortcutDeviceClass): void => {
          this.harmonyShortcutDeviceChoice(deviceClass)
        }, (deviceClass: HarmonyShortcutDeviceClass): string => deviceClass)
    }.width('100%')
  }

  @Builder
  private harmonyShortcutDeviceCard() {
    Column() {
      AppGroup() {
        ForEach(harmonyShortcutProtocols(), (protocol: HarmonyShortcutProtocol, index: number): void => {
          if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
          this.harmonyShortcutProtocolRow(this.selectedHarmonyShortcutDevice, protocol)
        }, (protocol: HarmonyShortcutProtocol): string =>
          this.selectedHarmonyShortcutDevice + ':' + protocol)
      }
    }.width('100%').margin({ bottom: AppSpace.md + 2 })
  }

  /** One row of the status card: a label and its value, no card of its own (they used to stack edge to edge). */
  @Builder
  private harmonyShortcutStatusLine(title: string, value: string) {
    Row() {
      Text(title).fontSize(AppType.footnote.size).fontColor(this.pal().text2)
      Blank()
      Text(value).fontSize(AppType.footnote.size).fontColor(this.pal().text).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End)
    }.width('100%').height(AppSize.minTouchTarget).accessibilityGroup(true)
  }

  @Builder
  private harmonyShortcutBlockingContent() {
    this.pageHero('harmonyShortcuts', t('settings.virtualkeyboardsettingssheet.c0dbf5', undefined, '远程会话快捷键', this.i18nRevision))
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.01f2c1', undefined, '设备', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.ca6185', undefined, '每类设备分别设置，默认全部屏蔽。', this.i18nRevision))
    this.harmonyShortcutDevicePicker()
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.b0c431', undefined, '协议', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.d9f8e8', undefined, '开启后，实体键盘的系统快捷键（如 Alt+Tab、Win 键）发送到远端。', this.i18nRevision))
    this.harmonyShortcutDeviceCard()
    this.sectionTitle(t('settings.virtualkeyboardsettingssheet.ea28bd', undefined, '音量键', this.i18nRevision), t('settings.virtualkeyboardsettingssheet.d71115', undefined, '单独设置，默认调节本机音量。', this.i18nRevision))
    this.switchRow(t('settings.virtualkeyboardsettingssheet.e1224c', undefined, '音量键和媒体键发送到远端', this.i18nRevision), (): string => this.volumeKeyForward ?
      t('settings.virtualkeyboardsettingssheet.459dbe', undefined, '会话中调节远端音量、控制远端播放', this.i18nRevision) : t('settings.virtualkeyboardsettingssheet.0015d4', undefined, '关闭时始终调节本机音量', this.i18nRevision), (): boolean => this.volumeKeyForward,
      (enabled: boolean): void => {
        if (!this.service.saveVolumeKeyForward(enabled, getContext(this) as common.Context)) {
          this.switchRevision++;
          appToast(t('settings.virtualkeyboardsettingssheet.11ee37', undefined, '音量键设置保存失败', this.i18nRevision), AppToastKind.ERROR);
        }
      })
    Column() {
      this.harmonyShortcutStatusLine(t('settings.virtualkeyboardsettingssheet.6eeeb5', undefined, '系统权限', this.i18nRevision), this.systemKeyCapabilityText())
      if (this.systemHotkeyState === 'reported') {
        Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider)
        this.harmonyShortcutStatusLine(t('settings.virtualkeyboardsettingssheet.141ed6', undefined, '系统快捷键', this.i18nRevision), this.systemHotkeyCount.toString() + t('settings.virtualkeyboardsettingssheet.12de8e', undefined, ' 项', this.i18nRevision))
      }
      Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider)
      Row() {
        Text(t('settings.virtualkeyboardsettingssheet.264102', undefined, '复制快捷键清单（用于反馈）', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
          .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
      }.width('100%').height(AppSize.minTouchTarget).borderRadius(AppRadius.sm)
        .backgroundColor(this.cellFill('copy-report', 'rgba(0,0,0,0)'))
        .focusable(true)
        .focusBox({
          margin: LengthMetrics.vp(0),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .accessibilityGroup(true)
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((isHover: boolean): void => { this.hoverOn('copy-report', isHover); })
        .onTouch((event: TouchEvent): void => { this.pressOn('copy-report', event); })
        .onClick((): void => { void this.copySystemHotkeyReport(); })
    }.width('100%').padding({ left: this.contentLayout().cardPadding, right: this.contentLayout().cardPadding })
      .margin({ top: AppSpace.md + 2 }).borderRadius(AppRadius.lg).backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
    Text(t('settings.virtualkeyboardsettingssheet.0de944', undefined, '打开本地菜单或输入法时暂停捕获；电源键、SOS 等系统按键无法拦截。', this.i18nRevision))
      .fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight + 2).width('100%')
      .padding({ left: AppSpace.xs, right: AppSpace.xs, top: AppSpace.md + 2, bottom: AppSpace.md })
  }

  @Builder
  private pageContent() {
    if (this.requestedSection === 'behavior') {
      this.inputBehaviorContent()
    } else if (this.requestedSection === 'shortcuts') {
      this.shortcutPlatformContent()
    } else if (this.requestedSection === 'functions') {
      this.functionPanelContent()
    } else if (this.requestedSection === 'harmonyShortcuts') {
      this.harmonyShortcutBlockingContent()
    } else {
      this.systemInputMethodContent()
    }
    Column().height(this.contentLayout().headerBottomPadding + AppSpace.lg + 2)
  }

  build() {
    Column() {
      Row() {
        AppSheetHeader({ title: this.pageTitle(), subtitle: this.pageSubtitle(), horizontalPadding: 0,
          onClose: (): void => { this.onClose(); } })
          .width('100%').constraintSize({ maxWidth: this.contentLayout().maxContentWidth })
          .padding({
            left: this.contentLayout().headerHorizontalPadding,
            right: this.contentLayout().headerHorizontalPadding
          })
      }.width('100%').justifyContent(FlexAlign.Center)

      Scroll() {
        if (this.requestedSection === 'system') {
          Column() {
            this.pageContent()
          }.width('100%')
            .padding({
              left: this.contentLayout().contentHorizontalPadding,
              right: this.contentLayout().contentHorizontalPadding
            })
        } else {
          Row() {
            Column() {
              this.pageContent()
            }.width('100%').constraintSize({ maxWidth: this.contentLayout().maxContentWidth })
              .padding({
                left: this.contentLayout().contentHorizontalPadding,
                right: this.contentLayout().contentHorizontalPadding
              })
          }.width('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Top)
        }
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg)
      .borderRadius(this.contentLayout().cornerRadius)
      .onAreaChange((_old: Area, next: Area): void => {
        const nextWidth: number = next.width as number;
        const nextHeight: number = next.height as number;
        if (Number.isFinite(nextWidth) && nextWidth > 0) { this.viewportWidth = nextWidth; }
        if (Number.isFinite(nextHeight) && nextHeight > 0) { this.viewportHeight = nextHeight; }
      })
  }
}
