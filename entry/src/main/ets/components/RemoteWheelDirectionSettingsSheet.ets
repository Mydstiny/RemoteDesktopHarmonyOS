import { liquidSlider } from './ui/LiquidSlider';
import { liteProtocolFollows, liteProtocolShown } from '../services/lite/LiteProtocols';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import {
  appUiAccentTextOnSurface,
  appUiButtonFill,
  appUiLayer,
  appUiOnAccentText,
  appUiSwitchOnColor
} from '../common/AppUiColorPolicy';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  REMOTE_WHEEL_SPEED_DEFAULT,
  RemoteWheelPreferencePresence,
  RemoteWheelPreferenceUpdate,
  RemoteWheelPreferences,
  RemoteWheelProtocol,
  RemoteWheelSpeeds,
  normalizeRemoteWheelSpeed,
  remoteWheelProtocolSummary,
  remoteWheelSpeed,
  remoteWheelSpeedLabel,
  withRemoteWheelSpeed
} from '../services/RemoteWheelPreferencePolicy';
import {
  REMOTE_SCROLL_ACCELERATION_DEFAULT,
  REMOTE_SCROLL_ACCELERATION_MAX,
  REMOTE_SCROLL_ACCELERATION_MIN,
  REMOTE_SCROLL_CURVE_DEFAULT,
  RemoteScrollCurve,
  normalizeRemoteScrollAcceleration,
  normalizeRemoteScrollCurve,
  remoteScrollCurveDescription,
  remoteScrollCurveLabel
} from '../services/RemoteScrollCurvePolicy';
import { RemoteWheelSpeedControl } from './RemoteWheelSpeedControl';
import { AppButton, AppButtonKind } from './ui/AppButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const ALL_PROTOCOLS: RemoteWheelProtocol[] = ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'];
const SPEED_PRESETS: number[] = [50, 100, 150, 200];
const SCROLL_CURVES: RemoteScrollCurve[] = ['linear', 'smooth', 'accelerated'];

function protocolTitle(protocol: RemoteWheelProtocol): string {
  if (protocol === 'rdp') { return 'RDP'; }
  if (protocol === 'rustdesk') { return 'RustDesk'; }
  if (protocol === 'ssh') { return t('settings.section.ssh', undefined, 'SSH 终端'); }
  if (protocol === 'vnc') { return 'VNC'; }
  return 'Moonlight';
}

function protocolInputs(protocol: RemoteWheelProtocol): string {
  if (protocol === 'rustdesk') { return t('settings.remotewheeldirectionsettings.ec10c5', undefined, '实体鼠标、二维触控板和虚拟触控板'); }
  if (protocol === 'ssh') { return t('settings.remotewheeldirectionsettings.74e517', undefined, '滚动缓冲、全屏终端应用和鼠标跟踪'); }
  if (protocol === 'moonlight') { return t('settings.remotewheeldirectionsettings.8a807a', undefined, '串流中的实体滚轮和虚拟触控板'); }
  return t('settings.remotewheeldirectionsettings.2fd6c0', undefined, '实体鼠标、实体触控板和虚拟触控板');
}

/** What the speed means for each protocol (VNC servers differ the most). */
function speedNote(protocol: RemoteWheelProtocol): string {
  if (protocol === 'vnc') {
    return t('settings.remotewheeldirectionsettings.5c388a', undefined, 'VNC 服务器每格滚动的距离差别很大：Windows 上嫌快就调低；macOS 自带的屏幕共享、UltraVNC 滚得少，可以调到 400%–2000%。');
  }
  if (protocol === 'ssh') {
    return t('settings.remotewheeldirectionsettings.e101cb', undefined, '终端滚动缓冲每次滚动的行数；开启了鼠标的终端应用（如 tmux、vim）按应用自己的设置滚动，SFTP 文件列表不受影响。');
  }
  if (protocol === 'moonlight') { return t('settings.remotewheeldirectionsettings.32f106', undefined, '串流游戏或桌面里每格滚动的距离。'); }
  return t('settings.remotewheeldirectionsettings.d120a3', undefined, '每格滚轮、每次双指或三指滑动在远端滚动的距离。');
}

/**
 * 设置 › 显示与交互 › 远程滚轮: pick a protocol first, then set its wheel direction and speed. Every change saves at
 * once (and syncs with the account like the other remote settings); a failed save puts the control back.
 */
@Component
export struct RemoteWheelDirectionSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialRdp: boolean = false;
  @Prop initialRustDesk: boolean = false;
  @Prop initialSsh: boolean = false;
  @Prop initialVnc: boolean = false;
  @Prop initialMoonlight: boolean = false;
  @Prop initialSpeeds: RemoteWheelSpeeds = { rdp: 100, rustdesk: 100, ssh: 100, vnc: 100, moonlight: 100 };
  /** Open straight on one protocol's page ('' : the protocol list). */
  @Prop initialProtocol: string = '';
  onClose: () => void = (): void => {};
  onSave: (update: RemoteWheelPreferenceUpdate) => boolean =
    (_update: RemoteWheelPreferenceUpdate): boolean => false;
  onSaveSpeed: (protocol: RemoteWheelProtocol, speed: number) => boolean =
    (_protocol: RemoteWheelProtocol, _speed: number): boolean => false;
  @Prop initialCurve: string = REMOTE_SCROLL_CURVE_DEFAULT;
  @Prop initialAcceleration: number = REMOTE_SCROLL_ACCELERATION_DEFAULT;
  onSaveCurve: (curve: RemoteScrollCurve, acceleration: number) => boolean =
    (_curve: RemoteScrollCurve, _acceleration: number): boolean => false;

  @State draftRdp: boolean = false;
  @State draftRustDesk: boolean = false;
  @State draftSsh: boolean = false;
  @State draftVnc: boolean = false;
  @State draftMoonlight: boolean = false;
  /** The saved speeds (what a failed save goes back to). */
  @State speeds: RemoteWheelSpeeds = { rdp: 100, rustdesk: 100, ssh: 100, vnc: 100, moonlight: 100 };
  /** What is being typed into the speed box ('' while it is not being edited). */
  @State speedDraft: string = '';
  @State speedEditing: boolean = false;
  @State curve: RemoteScrollCurve = REMOTE_SCROLL_CURVE_DEFAULT;
  @State acceleration: number = REMOTE_SCROLL_ACCELERATION_DEFAULT;
  /** The strength under the finger while its slider moves (-1: none). */
  @State dragAcceleration: number = -1;
  /** The protocol whose page is open ('' : the list). */
  @State selected: string = '';
  @State savedTick: number = 0;
  /** Bumped when a direction save fails, so the switches go back to the draft even where it did not change. */
  @State saveRevision: number = 0;
  /** Which tappable cell the pointer is over / a finger is on ('' : none). */
  @State private hoverKey: string = '';
  @State private pressedKey: string = '';

  aboutToAppear(): void {
    this.draftRdp = this.initialRdp;
    this.draftRustDesk = this.initialRustDesk;
    this.draftSsh = this.initialSsh;
    this.draftVnc = this.initialVnc;
    this.draftMoonlight = this.initialMoonlight;
    this.speeds = {
      rdp: normalizeRemoteWheelSpeed(this.initialSpeeds.rdp, 'rdp'),
      rustdesk: normalizeRemoteWheelSpeed(this.initialSpeeds.rustdesk, 'rustdesk'),
      ssh: normalizeRemoteWheelSpeed(this.initialSpeeds.ssh, 'ssh'),
      vnc: normalizeRemoteWheelSpeed(this.initialSpeeds.vnc, 'vnc'),
      moonlight: normalizeRemoteWheelSpeed(this.initialSpeeds.moonlight, 'moonlight')
    };
    this.curve = normalizeRemoteScrollCurve(this.initialCurve);
    this.acceleration = normalizeRemoteScrollAcceleration(this.initialAcceleration);
    if (ALL_PROTOCOLS.indexOf(this.initialProtocol as RemoteWheelProtocol) >= 0) { this.selected = this.initialProtocol; }
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private draft(): RemoteWheelPreferences {
    return {
      rdp: this.draftRdp,
      rustdesk: this.draftRustDesk,
      ssh: this.draftSsh,
      vnc: this.draftVnc,
      moonlight: this.draftMoonlight
    };
  }

  private value(protocol: RemoteWheelProtocol): boolean {
    if (protocol === 'rdp') { return this.draftRdp; }
    if (protocol === 'rustdesk') { return this.draftRustDesk; }
    if (protocol === 'ssh') { return this.draftSsh; }
    if (protocol === 'vnc') { return this.draftVnc; }
    return this.draftMoonlight;
  }

  private setValue(protocol: RemoteWheelProtocol, reversed: boolean): void {
    if (protocol === 'rdp') { this.draftRdp = reversed; }
    else if (protocol === 'rustdesk') { this.draftRustDesk = reversed; }
    else if (protocol === 'ssh') { this.draftSsh = reversed; }
    else if (protocol === 'vnc') { this.draftVnc = reversed; }
    else { this.draftMoonlight = reversed; }
  }

  private restore(values: RemoteWheelPreferences): void {
    this.draftRdp = values.rdp;
    this.draftRustDesk = values.rustdesk;
    this.draftSsh = values.ssh;
    this.draftVnc = values.vnc;
    this.draftMoonlight = values.moonlight;
  }

  private speed(protocol: RemoteWheelProtocol): number { return remoteWheelSpeed(this.speeds, protocol); }

  /** What the page shows: the slider's value while it moves, else the saved speed. */
  /** Every direction change saves at once; if saving fails the switches go back to the saved values. */
  private commit(protocols: RemoteWheelProtocol[], reversed: boolean): boolean {
    const previous: RemoteWheelPreferences = this.draft();
    for (let i = 0; i < protocols.length; i++) { this.setValue(protocols[i], reversed); }
    const touched: RemoteWheelPreferencePresence = {
      rdp: protocols.indexOf('rdp') >= 0,
      rustdesk: protocols.indexOf('rustdesk') >= 0,
      ssh: protocols.indexOf('ssh') >= 0,
      vnc: protocols.indexOf('vnc') >= 0,
      moonlight: protocols.indexOf('moonlight') >= 0
    };
    if (!this.onSave({ values: this.draft(), touched: touched })) {
      this.restore(previous);
      this.saveRevision++;
      appToast(t('settings.remotewheeldirectionsettings.ab341e', undefined, '滚轮方向没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return false;
    }
    this.savedTick++;
    return true;
  }

  /** A speed saves at once too; a failed save leaves the previous speed shown. */
  private commitSpeed(protocol: RemoteWheelProtocol, value: number): boolean {
    // Compared with the saved speed, never with the slider's live value (that is only shown while dragging).
    const next: number = normalizeRemoteWheelSpeed(value, protocol);
    if (next === this.speed(protocol)) { return true; }
    const previous: RemoteWheelSpeeds = this.speeds;
    this.speeds = withRemoteWheelSpeed(this.speeds, protocol, next);
    if (!this.onSaveSpeed(protocol, next)) {
      this.speeds = previous;
      appToast(t('settings.remotewheeldirectionsettings.0cfdff', undefined, '滚轮速度没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return false;
    }
    this.savedTick++;
    return true;
  }

  /** The curve applies to RDP, RustDesk and VNC together; a failed save leaves the previous one shown. */
  private commitCurve(curve: RemoteScrollCurve, acceleration: number): void {
    if (curve === this.curve && acceleration === this.acceleration) { return; }
    if (!this.onSaveCurve(curve, acceleration)) {
      appToast(t('settings.remotewheeldirectionsettings.835ffa', undefined, '滚动曲线没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.curve = curve;
    this.acceleration = acceleration;
    this.savedTick++;
  }

  private commitTypedSpeed(protocol: RemoteWheelProtocol): void {
    const typed: number = Number.parseInt(this.speedDraft, 10);
    this.speedEditing = false;
    // Empty or unreadable input goes back to the saved speed.
    if (Number.isFinite(typed)) { this.commitSpeed(protocol, typed); }
  }

  /** One cell of a pick-one row (curve, speed preset): accent fill when chosen, hover, press and focus otherwise. */
  @Builder private optionCell(key: string, label: string, chosen: boolean, a11y: string, action: () => void) {
    Text(label).fontSize(AppType.footnote.size).fontWeight(chosen ? AppWeight.semibold : AppWeight.regular)
      .fontFamily(AppConfig.fontFamily).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .maxFontScale(AppType.denseMaxFontScale)
      .layoutWeight(1).height(AppSize.minTouchTarget).textAlign(TextAlign.Center).borderRadius(AppRadius.md)
      .fontColor(chosen ? appUiOnAccentText(this.accentColor) : this.pal().text)
      .backgroundColor(this.cellFill(key, chosen ? appUiButtonFill(this.accentColor) : this.pal().surface))
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityText(a11y)
      .accessibilityRole(AccessibilityRoleType.RADIO)
      .accessibilityChecked(chosen)
      .onHover((isHover: boolean): void => { this.hoverOn(key, isHover); })
      .onTouch((event: TouchEvent): void => { this.pressOn(key, event); })
      .onClick(action)
  }

  @Builder private curveSection() {
    Column({ space: AppSpace.md }) {
      Text(t('settings.remotewheeldirectionsettings.876019', undefined, '滚动曲线', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%')
      Row({ space: AppSpace.md }) {
        // The key carries the choice, so a cell redraws when the curve changes (builder arguments are copies).
        ForEach(SCROLL_CURVES, (curve: RemoteScrollCurve): void => {
          this.optionCell('curve-' + curve, remoteScrollCurveLabel(curve), this.curve === curve,
            t('settings.remotewheeldirectionsettings.5573fe', undefined, '滚动曲线 ', this.i18nRevision) + remoteScrollCurveLabel(curve) + (this.curve === curve ? t('settings.remotesessionwheelpanel.2a9fe8', undefined, '，已选中', this.i18nRevision) : ''),
            (): void => { this.commitCurve(curve, this.acceleration); })
        }, (curve: RemoteScrollCurve): string => curve + (this.curve === curve ? '-on' : '-off'))
      }.width('100%')
      Text(remoteScrollCurveDescription(this.curve)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
        .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
      if (this.curve === 'accelerated') {
        Row() {
          Text(t('settings.remotewheeldirectionsettings.271928', undefined, '加速强度', this.i18nRevision)).fontSize(AppType.footnote.size).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
            .layoutWeight(1)
          Text((this.dragAcceleration >= 0 ? this.dragAcceleration : this.acceleration).toString() + '%')
            .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
            .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text)).fontFamily(AppConfig.fontFamily)
        }.width('100%')
        Slider({ value: this.dragAcceleration >= 0 ? this.dragAcceleration : this.acceleration,
          min: REMOTE_SCROLL_ACCELERATION_MIN, max: REMOTE_SCROLL_ACCELERATION_MAX, step: 1, style: SliderStyle.OutSet })
          .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text))).accessibilityText(t('settings.remotewheeldirectionsettings.271928', undefined, '加速强度', this.i18nRevision))
          .onChange((value: number, mode: SliderChangeMode): void => {
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              this.dragAcceleration = -1;
              this.commitCurve(this.curve, normalizeRemoteScrollAcceleration(value));
            } else {
              this.dragAcceleration = normalizeRemoteScrollAcceleration(value);
            }
          })
      }
      Text(t('settings.remotewheeldirectionsettings.9459c4', undefined, '作用于 RDP、RustDesk、VNC 的鼠标滚轮、实体触控板和虚拟触控板。', this.i18nRevision)).fontSize(AppType.caption.size)
        .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3).fontFamily(AppConfig.fontFamily).width('100%')
    }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl)
    .backgroundColor(this.pal().card).border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  private resetProtocol(protocol: RemoteWheelProtocol): void {
    const directionOk: boolean = !this.value(protocol) || this.commit([protocol], false);
    if (directionOk) { this.commitSpeed(protocol, REMOTE_WHEEL_SPEED_DEFAULT); }
  }

  private open(protocol: string): void {
    this.hoverKey = '';
    this.pressedKey = '';
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springPanel()), (): void => { this.selected = protocol; });
  }

  /** The list slides out to the left and a protocol page comes in from the right (a fade only under reduce motion). */
  private slideTransition(fromRight: boolean): TransitionEffect {
    if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
    return TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: fromRight ? AppSpace.huge : -AppSpace.huge }));
  }

  private hoverOn(key: string, isHover: boolean): void {
    if (isHover) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
  }

  private pressOn(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedKey = key; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressedKey = ''; }
  }

  /** A tappable cell's fill: the press or hover overlay laid over its resting fill. */
  private cellFill(key: string, base: string): string {
    if (this.pressedKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoverKey === key) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  private presetLabel(preset: number): string {
    return preset === 50 ? t('settings.remotewheeldirectionsettings.815494', undefined, '慢 50%', this.i18nRevision) : preset === 100 ? t('settings.remotewheeldirectionsettings.c8d09c', undefined, '默认', this.i18nRevision) : preset === 150 ? t('settings.remotewheeldirectionsettings.5f1fef', undefined, '快 150%', this.i18nRevision) : t('settings.remotewheeldirectionsettings.b7d9c7', undefined, '很快 200%', this.i18nRevision);
  }

  private title(): string {
    return this.selected === '' ? t('settings.search.r18.title', undefined, '远程滚轮', this.i18nRevision) : protocolTitle(this.selected as RemoteWheelProtocol) + t('settings.remotewheeldirectionsettings.b86b8c', undefined, ' 滚轮', this.i18nRevision);
  }

  private subtitle(): string {
    return this.selected === '' ? t('settings.remotewheeldirectionsettings.f6c2b1', undefined, '先选择协议，再调整滚轮方向和速度，改动会立即保存', this.i18nRevision) : t('settings.remotewheeldirectionsettings.505425', undefined, '方向和速度只作用于这个协议，改动会立即保存', this.i18nRevision);
  }

  @Builder private protocolRow(protocol: RemoteWheelProtocol) {
    Row({ space: AppSpace.lg }) {
      SymbolGlyph(protocolIcon(protocol)).fontSize(AppSize.iconMd).fontColor([this.pal().text2])
        .width(AppSize.iconLg).accessibilityLevel('no')
      Column({ space: AppSpace.xxs }) {
        Text(protocolTitle(protocol)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily)
        Text(remoteWheelProtocolSummary(this.value(protocol), this.speed(protocol)))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .accessibilityLevel('no')
    }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
      .backgroundColor(this.cellFill('row-' + protocol, 'rgba(0,0,0,0)'))
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(-AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityGroup(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(protocolTitle(protocol) + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + remoteWheelProtocolSummary(this.value(protocol), this.speed(protocol)) +
        t('settings.remotewheeldirectionsettings.db875f', undefined, '，点按调整', this.i18nRevision))
      .onHover((isHover: boolean): void => { this.hoverOn('row-' + protocol, isHover); })
      .onTouch((event: TouchEvent): void => { this.pressOn('row-' + protocol, event); })
      .onClick((): void => { this.open(protocol); })
  }

  @Builder private listPage() {
    Column({ space: AppSpace.sectionGap }) {
      AppNote({ pal: this.pal(), text: t('settings.remotewheeldirectionsettings.68bbe0', undefined, '每个协议的滚轮方向和速度分开设置，切换一个协议不会改变其他协议。速度 100% 是该协议调好的默认值。', this.i18nRevision) })
      AppGroup() {
        if (liteProtocolShown('rdp')) {
          this.protocolRow('rdp')
        }
        if (liteProtocolShown('rustdesk')) {
          if (liteProtocolFollows(ALL_PROTOCOLS, 'rustdesk')) { AppGroupDivider({ pal: this.pal() }) }
          this.protocolRow('rustdesk')
        }
        if (liteProtocolShown('ssh')) {
          if (liteProtocolFollows(ALL_PROTOCOLS, 'ssh')) { AppGroupDivider({ pal: this.pal() }) }
          this.protocolRow('ssh')
        }
        if (liteProtocolShown('vnc')) {
          if (liteProtocolFollows(ALL_PROTOCOLS, 'vnc')) { AppGroupDivider({ pal: this.pal() }) }
          this.protocolRow('vnc')
        }
        if (liteProtocolShown('moonlight')) {
          if (liteProtocolFollows(ALL_PROTOCOLS, 'moonlight')) { AppGroupDivider({ pal: this.pal() }) }
          this.protocolRow('moonlight')
        }
      }
      this.curveSection()
      Row({ space: AppSpace.md }) {
        AppButton({ label: t('settings.remotewheeldirectionsettings.bc1455', undefined, '方向全部正常', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
          onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), false); } }).layoutWeight(1)
        AppButton({ label: t('settings.remotewheeldirectionsettings.dccbf5', undefined, '方向全部反转', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
          onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), true); } }).layoutWeight(1)
      }.width('100%')
    }.width('100%').transition(this.slideTransition(false))
  }

  @Builder private detailPage(protocol: RemoteWheelProtocol) {
    Column({ space: AppSpace.lg }) {
      Row({ space: AppSpace.xs }) {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(AppSize.iconSm).fontColor([this.pal().text2])
          .accessibilityLevel('no')
        Text(t('settings.remotewheeldirectionsettings.fa939b', undefined, '全部协议', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily)
      }.height(AppSize.minTouchTarget).padding({ left: AppSpace.sm, right: AppSpace.lg }).borderRadius(AppRadius.md)
      .backgroundColor(this.cellFill('back', 'rgba(0,0,0,0)'))
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityGroup(true)
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(t('settings.remotewheeldirectionsettings.6a0136', undefined, '返回全部协议', this.i18nRevision))
      .onHover((isHover: boolean): void => { this.hoverOn('back', isHover); })
      .onTouch((event: TouchEvent): void => { this.pressOn('back', event); })
      .onClick((): void => { this.open(''); })

      AppGroup() {
        AppSettingsSwitchRow({ title: t('settings.remotesessionwheelpanel.cb4e5a', undefined, '反转滚轮方向', this.i18nRevision), detail: protocolInputs(protocol), isOn: this.value(protocol),
          revision: this.saveRevision, accessibilityLabel: t('settings.remotesessionwheelpanel.d84d74', undefined, '反转 ', this.i18nRevision) + protocolTitle(protocol) + t('settings.remotesessionwheelpanel.0e1459', undefined, ' 滚轮方向', this.i18nRevision),
          onChange: (reversed: boolean): void => { this.commit([protocol], reversed); } })
      }

      Column({ space: AppSpace.md }) {
        Row({ space: AppSpace.xs }) {
          Text(t('settings.remotesessionwheelpanel.8c423b', undefined, '滚轮速度', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).layoutWeight(1)
          TextInput({ text: this.speedEditing ? this.speedDraft : this.speed(protocol).toString() })
            .type(InputType.Number).width(76).height(AppSize.controlMd).maxLength(4).textAlign(TextAlign.End)
            .fontSize(AppType.callout.size).fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
            .backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
            .accessibilityDescription(protocolTitle(protocol) + t('settings.remotewheeldirectionsettings.b617bf', undefined, ' 滚轮速度，输入百分比', this.i18nRevision))
            .onChange((value: string): void => { if (this.speedEditing) { this.speedDraft = value; } })
            .onEditChange((editing: boolean): void => {
              if (editing) {
                this.speedDraft = this.speed(protocol).toString();
                this.speedEditing = true;
              } else if (this.speedEditing) {
                this.commitTypedSpeed(protocol);
              }
            })
            .onSubmit((): void => { this.commitTypedSpeed(protocol); })
          Text('%').fontSize(AppType.callout.size).fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
            .accessibilityLevel('no')
        }.width('100%')
        RemoteWheelSpeedControl({
          speed: this.speed(protocol),
          protocol: protocol,
          accent: appUiButtonFill(this.accentColor),
          textColor: this.pal().text,
          mutedColor: this.pal().text3,
          buttonColor: this.pal().surface,
          onCommit: (speed: number): void => { this.commitSpeed(protocol, speed); }
        })
        Row({ space: AppSpace.md }) {
          ForEach(SPEED_PRESETS, (preset: number): void => {
            this.optionCell('preset-' + preset.toString(), this.presetLabel(preset), this.speed(protocol) === preset,
              t('settings.remotesessionwheelpanel.bb40cf', undefined, '滚轮速度 ', this.i18nRevision) + preset.toString() + '%' + (this.speed(protocol) === preset ? t('settings.remotesessionwheelpanel.2a9fe8', undefined, '，已选中', this.i18nRevision) : ''),
              (): void => { this.commitSpeed(protocol, preset); })
          }, (preset: number): string => protocol + '-' + preset.toString() + '-' +
            (this.speed(protocol) === preset ? 'on' : 'off'))
        }.width('100%')
        Text(speedNote(protocol)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
      }.width('100%').padding(AppSpace.cardPadding).borderRadius(AppRadius.xl)
        .backgroundColor(this.pal().card).border({ width: AppStroke.hairline, color: this.pal().cardBorder })

      AppButton({ label: t('settings.remotewheeldirectionsettings.d9b30e', undefined, '恢复默认（方向正常、速度 100%）', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
        onTap: (): void => { this.resetProtocol(protocol); } })
    }.width('100%').alignItems(HorizontalAlign.Start).transition(this.slideTransition(true))
  }

  build() {
    Column() {
      AppSheetHeader({ title: this.title(), subtitle: this.subtitle(), savedTick: this.savedTick,
        horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
      Scroll() {
        // A Stack, so the outgoing and incoming pages overlap while they slide instead of stacking up.
        Stack({ alignContent: Alignment.Top }) {
          if (this.selected === '') {
            this.listPage()
          } else {
            this.detailPage(this.selected as RemoteWheelProtocol)
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
  }
}
