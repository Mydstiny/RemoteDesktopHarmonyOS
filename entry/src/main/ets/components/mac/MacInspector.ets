import { VncSessionToolbarActions } from '../VncSessionToolbar';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import {
  DEFAULT_TOUCHPAD_GESTURE_SCHEME,
  TouchpadGestureScheme,
  normalizeTouchpadGestureScheme,
  touchpadGestureSchemeLabel,
  touchpadGestureSchemeSummary
} from '../../services/TouchGestureTimingPolicy';
import { t, i18nRead, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { HostScopeDot } from '../hostsession/HostScopeDot';
import { HostScopeGroupHeader } from '../hostsession/HostScopeGroupHeader';
import { sessionGlassPalette } from '../../common/SessionGlass';
import { hostSessionCanApplyToAll } from '../../services/hostsession/HostSessionSettingPolicy';
import {
  HS_KEYBOARD_INTENT,
  HS_SCREEN_AVOIDANCE,
  HS_TOUCHPAD_GESTURE,
  HostSessionSettingCatalog,
  VNC_HS_COLOR_DEPTH,
  VNC_HS_CONTROL_MODE,
  VNC_HS_DIAGNOSTICS,
  VNC_HS_DISPLAY_SCALE,
  VNC_HS_ENCODING,
  VNC_HS_FRAME_RATE,
  VNC_HS_JPEG_ENABLED,
  VNC_HS_JPEG_QUALITY,
  VNC_HS_LOCAL_CURSOR,
  VNC_HS_MONITOR,
  VNC_HS_PINCH_ZOOM,
  VNC_HS_PORTRAIT_MODE,
  VNC_HS_QUALITY_PRESET
} from '../../services/hostsession/HostSessionSettingCatalog';
import { HostSessionSettingItem, HostSessionValue } from '../../services/hostsession/HostSessionSettingPolicy';
import {
  LayerHostScopeSection,
  VNC_COLOR_DEPTH_VALUES,
  VNC_ENCODING_VALUES,
  VNC_FRAME_RATE_VALUES,
  VNC_JPEG_QUALITY_STEPS,
  VNC_LOCAL_CURSOR_VALUES,
  VNC_QUALITY_PRESET_VALUES,
  layerHostScopeSectionOverridden,
  vncColorDepthText,
  vncEncodingText,
  vncFrameRateText,
  vncJpegQualityStepIndex,
  vncLocalCursorText,
  vncQualityPresetText
} from '../../services/hostsession/VncHostScopePanelPolicy';
import { liquidSwitch } from '../ui/LiquidSwitch';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';

/** One 画质 row: a title, its choices and the host-follow item it changes (passed by reference so it refreshes). */
interface InspectorSegmentParams {
  title: string;
  labels: string[];
  selected: number;
  scopeKey: string;
  onSelect: (index: number) => void;
}


// Ink and surfaces on the light frosted glass the session rail is made of.

/**
 * The session panel: everything about the running session on one sheet beside the picture, which stays visible and
 * undimmed so a change shows at once.
 */
@Component
export struct MacInspector {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop hostLabel: string = '';
  /** A few words on the link ('稳定 · 60 帧', '已连接'), and its tone: good, warn, bad or quiet. */
  @Prop statusText: string = '';
  @Prop statusTone: string = 'quiet';
  @Prop clipboardShared: boolean = false;
  @Prop viewOnly: boolean = false;
  @Prop controlModeLabel: string = '';
  @Prop touchpadMode: boolean = false;
  @Prop touchpadGestureScheme: TouchpadGestureScheme = DEFAULT_TOUCHPAD_GESTURE_SCHEME;
  @Prop diagnosticsShown: boolean = false;
  @Prop screenshotVisible: boolean = false;
  @Prop maxPanelHeight: number = 600;
  /** Bottom sheet across the page (phone, portrait Pad) instead of a 340 vp panel at the side. */
  @Prop sheet: boolean = false;
  /** Touch devices choose a keyboard from the rail's menu; a PC with its own keyboard only needs the shortcuts. */
  @Prop touchKeyboard: boolean = false;
  @Prop keyboardIntentLabel: string = '';
  @Prop screenAvoidance: boolean = false;
  /** Empty while the Mac's display follows the view: there is nothing to scale then. */
  @Prop displayScaleLabel: string = '';
  @Prop displayCount: number = 0;
  @Prop displayLabel: string = '';
  @Prop portraitEnabled: boolean = false;
  @Prop portraitActive: boolean = false;
  @Prop canvasResetAvailable: boolean = false;
  // ---- 会话设置跟随主机 (plan 2026-12-09 M5) ----
  /** Items this host changed on its own (VNC_HS_*). */
  @Prop scopeOverridden: string[] = [];
  /** Something is only listed in the summary: its row shows although nothing is counted. */
  @Prop scopeSummaryExtra: boolean = false;
  /** 画质 of the VNC session. */
  @Prop qualityPreset: string = 'balanced';
  @Prop preferredEncoding: string = 'auto';
  @Prop colorDepth: string = 'auto';
  @Prop frameRateLimit: number = 30;
  @Prop jpegEnabled: boolean = false;
  @Prop jpegQuality: number = 6;
  @Prop localCursorMode: string = 'auto';
  onQuality: (key: string, value: HostSessionValue) => void = (_key: string, _value: HostSessionValue): void => {};
  onScopeApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onScopeFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  onScopeSummary: () => void = (): void => {};
  /** The session's existing actions, for the rows that only forward to them. */
  sessionActions: VncSessionToolbarActions | null = null;
  /** 手势缩放与平移 of this host. */
  @Prop pinchZoomEnabled: boolean = false;
  onPinchZoom: (on: boolean) => void = (_on: boolean): void => {};
  onCycleControlMode: () => void = (): void => {};
  onTouchpadGestureScheme: (scheme: TouchpadGestureScheme) => void = (_scheme: TouchpadGestureScheme): void => {};
  onOpenKeyboardMenu: () => void = (): void => {};
  onOpenWheel: () => void = (): void => {};
  onOpenShortcuts: () => void = (): void => {};
  onToggleDiagnostics: () => void = (): void => {};
  onScreenshot: () => void = (): void => {};
  onDisconnect: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private toneColor(): string {
    return this.statusTone === 'good' ? '#30A46C' : (this.statusTone === 'warn' ? '#E5A000' :
      (this.statusTone === 'bad' ? '#E5484D' : '#8B93A7'));
  }

  @Styles
  cardStyle() {
    .width('100%')
    .borderRadius(14)
    .backgroundColor(this.gt().card)
    .padding({ left: 12, right: 12 })
  }

  @Builder
  section(title: string) {
    Text(title).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.gt().ink3).width('100%')
      .padding({ left: 12 }).margin({ top: 16, bottom: 6 })
  }

  private sectionOwn(section: LayerHostScopeSection): string[] {
    return layerHostScopeSectionOverridden('vnc', section, this.scopeOverridden);
  }

  private sectionCanApplyAll(section: LayerHostScopeSection): boolean {
    return this.sectionOwn(section).some((key: string): boolean => this.itemCanApplyAll(key));
  }

  private itemCanApplyAll(key: string): boolean {
    const item: HostSessionSettingItem | null = HostSessionSettingCatalog.getInstance().lookup('vnc', key);
    return item !== null && hostSessionCanApplyToAll(item);
  }

  private isOwn(key: string): boolean {
    return key !== '' && this.scopeOverridden.indexOf(key) >= 0;
  }

  /** A card title with the 「本机单独 N 项」 capsule of its items. */
  @Builder
  scopeSection(title: string, section: LayerHostScopeSection) {
    Row() {
      Text(title).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.gt().ink3).layoutWeight(1)
      HostScopeGroupHeader({
        title: '',
        count: this.sectionOwn(section).length,
        canApplyAll: this.sectionCanApplyAll(section),
        dark: this.glassTheme === 'dark',
        accentColor: this.accentColor,
        menuOwnerId: 'MacInspector:' + section,
        onApplyAll: (): void => { this.onScopeApplyAll(this.sectionOwn(section)); },
        onFollowGlobal: (): void => { this.onScopeFollowGlobal(this.sectionOwn(section)); },
        onOpenSummary: (): void => { this.onScopeSummary(); }
      })
    }.width('100%').padding({ left: 12, right: 4 }).margin({ top: 12, bottom: 4 }).alignItems(VerticalAlign.Center)
    .constraintSize({ minHeight: 24 })
  }

  /** The dot of one host-follow item; reads the state itself, so it follows a reset at once. */
  @Builder
  ownDot(key: string) {
    if (key !== '') {
      HostScopeDot({
        visible: this.isOwn(key),
        canApplyAll: this.itemCanApplyAll(key),
        dark: this.glassTheme === 'dark',
        accentColor: this.accentColor,
        menuOwnerId: 'MacInspector:' + key,
        onApplyAll: (): void => { this.onScopeApplyAll([key]); },
        onFollowGlobal: (): void => { this.onScopeFollowGlobal([key]); }
      })
    }
  }

  /** 「这台主机的单独设置 · N」: every item this host changed, on one sheet. */
  @Builder
  scopeSummaryRow() {
    if (this.scopeOverridden.length > 0 || this.scopeSummaryExtra) {
      Row() {
        Text(t('common.host_scope.summary.title', undefined, '这台主机的单独设置', this.i18nRevision)).fontSize(13)
          .fontColor(sessionGlassPalette(this.accentColor, this.glassTheme === 'dark').primary).layoutWeight(1)
        Text(this.scopeOverridden.length > 0 ? this.scopeOverridden.length.toString() : '').fontSize(13)
          .fontColor(sessionGlassPalette(this.accentColor, this.glassTheme === 'dark').primary)
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).margin({ left: 4 })
          .fontColor([sessionGlassPalette(this.accentColor, this.glassTheme === 'dark').primary])
      }
      .width('100%').height(44).padding({ left: 12, right: 12 }).margin({ top: 10 })
      .borderRadius(14).backgroundColor(sessionGlassPalette(this.accentColor, this.glassTheme === 'dark').primarySoft)
      .alignItems(VerticalAlign.Center)
      .onClick((): void => { this.onScopeSummary(); })
    }
  }

  /** One 画质 row of choices; takes one object so a changed choice redraws it. */
  @Builder
  qualityRow($$: InspectorSegmentParams) {
    Column({ space: 6 }) {
      Row() {
        Text($$.title).fontSize(14).fontColor(this.gt().ink)
        this.ownDot($$.scopeKey)
      }.width('100%').alignItems(VerticalAlign.Center)
      SlidingSegment({
        glassTheme: this.gt().dark ? 'dark' : 'light',
        labels: $$.labels,
        selected: $$.selected,
        tone: SlidingSegmentTone.NEUTRAL,
        itemHeight: 30,
        trackColor: this.gt().track,
        pillColor: this.gt().chipOn,
        inkColor: this.gt().ink,
        ink2Color: this.gt().ink2,
        a11yPrefix: $$.title,
        onSelect: (index: number): void => { $$.onSelect(index); }
      })
    }.width('100%').padding({ top: 10, bottom: 10 })
  }

  @Builder
  qualityCard() {
    Column() {
      {
        this.qualityRow({
          title: t('vnc.vncsettingssheet.7448a3', undefined, '画质预设', this.i18nRevision),
          labels: VNC_QUALITY_PRESET_VALUES.map((value: string): string => vncQualityPresetText(value, this.i18nRevision)),
          selected: Math.max(0, VNC_QUALITY_PRESET_VALUES.indexOf(this.qualityPreset)),
          scopeKey: VNC_HS_QUALITY_PRESET,
          onSelect: (index: number): void => { this.onQuality(VNC_HS_QUALITY_PRESET, VNC_QUALITY_PRESET_VALUES[index]); }
        })
        this.line()
        this.qualityRow({
          title: t('vnc.vncsettingssheet.9a39a9', undefined, '编码偏好', this.i18nRevision),
          labels: VNC_ENCODING_VALUES.map((value: string): string => vncEncodingText(value, this.i18nRevision)),
          selected: Math.max(0, VNC_ENCODING_VALUES.indexOf(this.preferredEncoding)),
          scopeKey: VNC_HS_ENCODING,
          onSelect: (index: number): void => { this.onQuality(VNC_HS_ENCODING, VNC_ENCODING_VALUES[index]); }
        })
        if (this.preferredEncoding === 'tight') {
          this.line()
          this.scopedSwitchRow(t('vnc.vncsettingssheet.17f0ed', undefined, 'JPEG 有损压缩', this.i18nRevision), '',
            VNC_HS_JPEG_ENABLED)
          if (this.jpegEnabled) {
            this.qualityRow({
              title: t('vnc.vncsettingssheet.9c87fc', undefined, 'JPEG 质量请求', this.i18nRevision),
              labels: [t('vnc.hostscope.jpeg_low', undefined, '低', this.i18nRevision),
                t('vnc.hostscope.jpeg_medium', undefined, '中', this.i18nRevision),
                t('vnc.hostscope.jpeg_high', undefined, '高', this.i18nRevision)],
              selected: vncJpegQualityStepIndex(this.jpegQuality),
              scopeKey: VNC_HS_JPEG_QUALITY,
              onSelect: (index: number): void => { this.onQuality(VNC_HS_JPEG_QUALITY, VNC_JPEG_QUALITY_STEPS[index]); }
            })
          }
        }
        this.line()
        this.qualityRow({
          title: t('vnc.vncsettingssheet.f79e99', undefined, '色深', this.i18nRevision),
          labels: VNC_COLOR_DEPTH_VALUES.map((value: string): string => vncColorDepthText(value, this.i18nRevision)),
          selected: Math.max(0, VNC_COLOR_DEPTH_VALUES.indexOf(this.colorDepth)),
          scopeKey: VNC_HS_COLOR_DEPTH,
          onSelect: (index: number): void => { this.onQuality(VNC_HS_COLOR_DEPTH, VNC_COLOR_DEPTH_VALUES[index]); }
        })
        this.line()
        this.qualityRow({
          title: t('vnc.vncdiagnosticshud.dc812f', undefined, '帧率上限', this.i18nRevision),
          labels: VNC_FRAME_RATE_VALUES.map((value: number): string => vncFrameRateText(value, this.i18nRevision)),
          selected: Math.max(0, VNC_FRAME_RATE_VALUES.indexOf(this.frameRateLimit)),
          scopeKey: VNC_HS_FRAME_RATE,
          onSelect: (index: number): void => { this.onQuality(VNC_HS_FRAME_RATE, VNC_FRAME_RATE_VALUES[index]); }
        })
        this.line()
        this.qualityRow({
          title: t('vnc.vncsettingssheet.c7e8f4', undefined, '本地光标', this.i18nRevision),
          labels: VNC_LOCAL_CURSOR_VALUES.map((value: string): string => vncLocalCursorText(value, this.i18nRevision)),
          selected: Math.max(0, VNC_LOCAL_CURSOR_VALUES.indexOf(this.localCursorMode)),
          scopeKey: VNC_HS_LOCAL_CURSOR,
          onSelect: (index: number): void => { this.onQuality(VNC_HS_LOCAL_CURSOR, VNC_LOCAL_CURSOR_VALUES[index]); }
        })
      }
      {
        Text(t('vnc.hostscope.quality_note', undefined, '画质预设、编码、色深、帧率和 JPEG 在下次连接时生效。', this.i18nRevision))
          .fontSize(11).fontColor(this.gt().ink2).lineHeight(15).width('100%').margin({ bottom: 10 })
      }
    }.cardStyle()
  }

  /** The state of a switch row that keeps a host-follow item. */
  private scopedSwitchOn(key: string): boolean {
    if (key === VNC_HS_DIAGNOSTICS) { return this.diagnosticsShown; }
    if (key === VNC_HS_JPEG_ENABLED) { return this.jpegEnabled; }
    if (key === VNC_HS_PORTRAIT_MODE) { return this.portraitActive; }
    if (key === HS_SCREEN_AVOIDANCE) { return this.screenAvoidance; }
    if (key === VNC_HS_PINCH_ZOOM) { return this.pinchZoomEnabled; }
    return false;
  }

  private onScopedSwitch(key: string, value: boolean): void {
    if (key === VNC_HS_DIAGNOSTICS) { this.onToggleDiagnostics(); }
    else if (key === VNC_HS_JPEG_ENABLED) { this.onQuality(VNC_HS_JPEG_ENABLED, value); }
    else if (key === VNC_HS_PORTRAIT_MODE) { this.sessionActions?.onTogglePortraitDisplay(); }
    else if (key === HS_SCREEN_AVOIDANCE) { this.sessionActions?.onToggleScreenAvoidance(); }
    else if (key === VNC_HS_PINCH_ZOOM) { this.onPinchZoom(value); }
  }

  /** A switch row of a host-follow item: the state, the dot and the switch are read here, so they refresh. */
  @Builder
  scopedSwitchRow(title: string, detail: string, key: string) {
    Row() {
      Column() {
        Row() {
          Text(title).fontSize(14).fontColor(this.gt().ink)
          this.ownDot(key)
        }.alignItems(VerticalAlign.Center)
        if (detail !== '') {
          Text(detail).fontSize(11).fontColor(this.gt().ink2).lineHeight(15).margin({ top: 2 })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.scopedSwitchOn(key) })
        .contentModifier(liquidSwitch(this.accentColor))
        .selectedColor(this.accentColor).margin({ left: 8 })
        .onChange((value: boolean): void => { if (value !== this.scopedSwitchOn(key)) { this.onScopedSwitch(key, value); } })
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ top: 6, bottom: 6 }).alignItems(VerticalAlign.Center)
  }

  /** A row that opens or cycles a host-follow item. */
  @Builder
  scopedLinkRow(title: string, key: string, action: () => void) {
    Row() {
      Row() {
        Text(title).fontSize(14).fontColor(this.gt().ink)
        this.ownDot(key)
      }.layoutWeight(1).alignItems(VerticalAlign.Center)
      Text(this.scopedLinkValue(key)).fontSize(13).fontColor(this.gt().ink2).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 170 })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).fontColor([this.gt().ink3]).margin({ left: 4 })
    }.width('100%').height(46).alignItems(VerticalAlign.Center)
    .onClick((): void => { action(); })
  }

  private scopedLinkValue(key: string): string {
    if (key === VNC_HS_DISPLAY_SCALE) { return this.displayScaleLabel; }
    if (key === VNC_HS_MONITOR) { return this.displayLabel; }
    if (key === VNC_HS_CONTROL_MODE) { return this.controlModeLabel; }
    if (key === HS_KEYBOARD_INTENT) { return this.keyboardIntentLabel; }
    return '';
  }

  @Builder
  line() {
    Divider().color(this.gt().hairline).strokeWidth(1)
  }

  @Builder
  switchRow(title: string, detail: string, on: boolean, change: (value: boolean) => void) {
    Row() {
      Column() {
        Text(title).fontSize(14).fontColor(this.gt().ink)
        if (detail !== '') {
          Text(detail).fontSize(11).fontColor(this.gt().ink2).lineHeight(15).margin({ top: 2 })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: on })
        .contentModifier(liquidSwitch(this.accentColor))
        .selectedColor(this.accentColor).margin({ left: 8 })
        .onChange((value: boolean): void => { change(value); })
    }.width('100%').constraintSize({ minHeight: 46 }).padding({ top: 6, bottom: 6 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  linkRow(title: string, value: string, action: () => void) {
    Row() {
      Text(title).fontSize(14).fontColor(this.gt().ink).layoutWeight(1)
      Text(value).fontSize(13).fontColor(this.gt().ink2).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 170 })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(12).fontColor([this.gt().ink3]).margin({ left: 4 })
    }.width('100%').height(46).alignItems(VerticalAlign.Center)
    .onClick((): void => { action(); })
  }

  @Builder
  statRow(title: string, value: string, color: string) {
    Row() {
      Text(title).fontSize(13).fontColor(this.gt().ink2).width(52)
      Text(value).fontSize(13).fontColor(color).layoutWeight(1).textAlign(TextAlign.End)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.width('100%').height(38).alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      // Who this is and how the link is doing.
      Row() {
        Column() {
          Text(this.hostLabel !== '' ? this.hostLabel : t('common.macinspector.836ffe', undefined, '会话', this.i18nRevision)).fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.gt().ink)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Circle().width(7).height(7).fill(this.toneColor())
            Text(this.statusText).fontSize(12).fontColor(this.gt().ink2).margin({ left: 6 })
          }.margin({ top: 3 }).alignItems(VerticalAlign.Center)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2])
        }
        .width(30).height(30).borderRadius(15).backgroundColor(this.gt().track)
        .accessibilityText(t('common.macinspector.735da9', undefined, '关闭面板', this.i18nRevision))
        .onClick((): void => { this.onClose(); })
      }.width('100%').padding({ left: 12, right: 4 }).alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          this.scopeSummaryRow()
          if (this.displayScaleLabel !== '' || this.displayCount > 1 || this.portraitEnabled ||
            this.canvasResetAvailable) {
            this.scopeSection(t('common.macinspector.71b677', undefined, '显示', this.i18nRevision), 'display')
            Column() {
              if (this.displayScaleLabel !== '') {
                this.scopedLinkRow(t('common.macinspector.b33939', undefined, '显示缩放', this.i18nRevision), VNC_HS_DISPLAY_SCALE, (): void => { this.sessionActions?.onCycleDisplayScale(); })
              }
              if (this.displayCount > 1) {
                this.line()
                this.scopedLinkRow(t('common.macinspector.43b338', undefined, '显示器', this.i18nRevision), VNC_HS_MONITOR, (): void => {
                  this.onClose();
                  this.sessionActions?.onOpenDisplays();
                })
              }
              if (this.portraitEnabled) {
                this.line()
                this.scopedSwitchRow(t('common.remotesessiontopbar.3837a3', undefined, '竖屏显示', this.i18nRevision), '', VNC_HS_PORTRAIT_MODE)
              }
              if (this.canvasResetAvailable) {
                this.line()
                this.linkRow(t('common.remotesessiontopbar.4baa1a', undefined, '复位画面', this.i18nRevision), t('common.macinspector.6981d5', undefined, '回到适应屏幕', this.i18nRevision), (): void => { this.sessionActions?.onResetCanvas(); })
              }
            }.cardStyle()
          }

          this.scopeSection(t('rdp.hostscope.group.quality', undefined, '画质', this.i18nRevision), 'quality')
          this.qualityCard()

          if (!this.viewOnly) {
            this.scopeSection(t('common.macinspector.e88504', undefined, '输入', this.i18nRevision), 'input')
            Column() {
              this.scopedLinkRow(t('common.macinspector.b577f7', undefined, '操控方式', this.i18nRevision), VNC_HS_CONTROL_MODE, (): void => { this.onCycleControlMode(); })
              if (this.touchpadMode) {
                this.line()
                Column({ space: 6 }) {
                  Row() {
                    Text(t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision))
                      .fontSize(13).fontColor(this.gt().ink2)
                    this.ownDot(HS_TOUCHPAD_GESTURE)
                  }.width('100%').alignItems(VerticalAlign.Center)
                  SlidingSegment({
                    glassTheme: this.gt().dark ? 'dark' : 'light',
                    labels: [
                      touchpadGestureSchemeLabel('hold-drag', this.i18nRevision),
                      touchpadGestureSchemeLabel('one-finger', this.i18nRevision)
                    ],
                    selected: normalizeTouchpadGestureScheme(this.touchpadGestureScheme) === 'one-finger' ? 1 : 0,
                    tone: SlidingSegmentTone.NEUTRAL,
                    itemHeight: 32,
                    trackColor: this.gt().track,
                    pillColor: this.gt().chipOn,
                    inkColor: this.gt().ink,
                    ink2Color: this.gt().ink2,
                    a11yPrefix: t('nav_hosts.hostlistpage.20f797', undefined, '触控板单指手势', this.i18nRevision),
                    onSelect: (index: number): void => {
                      this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
                    },
                    onReselect: (index: number): void => {
                      this.onTouchpadGestureScheme(index === 1 ? 'one-finger' : 'hold-drag');
                    }
                  })
                  Text(touchpadGestureSchemeSummary(normalizeTouchpadGestureScheme(this.touchpadGestureScheme), this.i18nRevision))
                    .fontSize(11).fontColor(this.gt().ink2).lineHeight(15).width('100%')
                }.width('100%').padding({ top: 10, bottom: 10 })
              }
              this.line()
              if (this.touchKeyboard) {
                this.linkRow(t('common.remotesessiontopbar.e2766f', undefined, '键盘', this.i18nRevision), t('common.macinspector.652aa5', undefined, '系统键盘 · PC 键盘 · 组合键', this.i18nRevision),
                  (): void => { this.onOpenKeyboardMenu(); })
                this.line()
                this.scopedLinkRow(t('common.macinspector.a2655a', undefined, '按键来源', this.i18nRevision), HS_KEYBOARD_INTENT,
                  (): void => { this.sessionActions?.onCycleKeyboardIntent(); })
                this.line()
                this.scopedSwitchRow(t('common.macinspector.9244ed', undefined, '屏幕避让', this.i18nRevision),
                  t('common.macinspector.954ef2', undefined, '键盘弹出时上移画面，输入位置不被挡住', this.i18nRevision), HS_SCREEN_AVOIDANCE)
              } else {
                this.linkRow(t('common.macinspector.e86638', undefined, '组合键', this.i18nRevision), t('common.macinspector.2b57c6', undefined, 'Ctrl Alt Win 与常用快捷键', this.i18nRevision),
                  (): void => { this.onOpenShortcuts(); })
              }
              this.line()
              this.linkRow(t('common.macinspector.06de74', undefined, '滚轮', this.i18nRevision), t('common.macinspector.d8c64a', undefined, '方向与速度', this.i18nRevision), (): void => { this.onOpenWheel(); })
              this.line()
              this.scopedSwitchRow(t('rdp.rdpcontrolcenter.91ad80', undefined, '手势缩放与平移', this.i18nRevision),
                t('rdp.rdpcontrolcenter.19355a', undefined, '双指张合缩放；放大后双指移动画面，滚动用三指', this.i18nRevision), VNC_HS_PINCH_ZOOM)
            }.cardStyle()
          }

          this.section(t('common.action.connect', undefined, '连接', this.i18nRevision))
          Column() {
            this.scopedSwitchRow(t('common.macinspector.6a6ef5', undefined, '性能浮层', this.i18nRevision),
              t('common.macinspector.103aa4', undefined, '在画面一角持续显示连接数据', this.i18nRevision), VNC_HS_DIAGNOSTICS)
          }.cardStyle()

          if (this.screenshotVisible) {
            this.section(t('common.macinspector.a72ef1', undefined, '工具', this.i18nRevision))
            Column() {
              this.linkRow(t('common.remotesessiontopbar.9bed17', undefined, '截屏', this.i18nRevision), t('common.macinspector.b4dcc0', undefined, '保存当前画面', this.i18nRevision), (): void => { this.onScreenshot(); })
            }.cardStyle()
          }

          Button(t('common.macinspector.eb7246', undefined, '断开连接', this.i18nRevision)).width('100%').height(44).fontSize(14).fontWeight(FontWeight.Medium).borderRadius(14)
            .margin({ top: 18, bottom: 4 })
            .backgroundColor(this.gt().card).fontColor(this.gt().danger)
            .onClick((): void => { this.onDisconnect(); })
        }.width('100%')
      }
      .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
      .constraintSize({ maxHeight: Math.max(160, this.maxPanelHeight - 70) }).fadingEdge(true, sessionEdgeFade())
    }
    .width(this.sheet ? '100%' : 348).padding({ left: 10, right: 10, top: 14, bottom: 12 })
    .borderRadius(this.sheet ? { topLeft: 24, topRight: 24, bottomLeft: 0, bottomRight: 0 } : 24)
    // The same light frosted glass as the rail.
    .backgroundEffect(this.gt().effect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().shadow)
    .onClick((): void => { /* taps inside stay in the panel */ })
  }
}
