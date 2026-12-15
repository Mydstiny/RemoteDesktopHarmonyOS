import { liteProtocolFollows, liteProtocolShown } from '../services/lite/LiteProtocols';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppConfig, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  defaultRemotePortraitDisplayPreferences,
  remotePortraitDisplayModeLabel,
  RemotePortraitDisplayPreferencePresence,
  RemotePortraitDisplayPreferences,
  RemotePortraitDisplayPreferenceUpdate,
  RemotePortraitProtocolPreference,
  RemotePortraitProtocol,
  RemotePortraitDisplayMode
} from '../services/RemotePortraitDisplayPreferencePolicy';
import {
  defaultRdpPortraitOptions,
  normalizeRdpPortraitOptions,
  RdpPortraitFit,
  RdpPortraitOptions,
  RdpPortraitOrientationChoice,
  rdpPortraitOrientationChoice
} from '../services/RdpPortraitDisplayPolicy';
import {
  RemotePortraitSidebarHeightMode,
  remotePortraitSidebarHeightLabel,
  remotePortraitSidebarHeightModes,
  normalizeRemotePortraitSidebarHeightMode
} from '../services/RemotePortraitSidebarPolicy';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** The orientation slider's options, in order. */
const PORTRAIT_MODES: RemotePortraitDisplayMode[] = ['default', 'portrait'];
/** Room for the two-option orientation slider under a protocol row. */
const MODE_SEGMENT_WIDTH: number = 200;
/** RDP adds 跟随旋转 as a third choice. */
const RDP_MODE_SEGMENT_WIDTH: number = 300;
const RDP_ORIENTATION_CHOICES: RdpPortraitOrientationChoice[] = ['default', 'portrait', 'follow'];
const RDP_FITS: RdpPortraitFit[] = ['fill', 'fit'];

function preferenceOf(values: RemotePortraitDisplayPreferences,
  protocol: RemotePortraitProtocol): RemotePortraitProtocolPreference {
  if (protocol === 'rdp') { return values.rdp; }
  if (protocol === 'rustdesk') { return values.rustdesk; }
  if (protocol === 'vnc') { return values.vnc; }
  return values.moonlight;
}

/** Only the changed protocol is written, so a stale copy never reverts the others. */
function touchedFor(protocol: RemotePortraitProtocol | ''): RemotePortraitDisplayPreferencePresence {
  return {
    rdpEnabled: protocol === 'rdp',
    rdpMode: protocol === 'rdp',
    rustdeskEnabled: protocol === 'rustdesk',
    rustdeskMode: protocol === 'rustdesk',
    vncEnabled: protocol === 'vnc',
    vncMode: protocol === 'vnc',
    moonlightEnabled: protocol === 'moonlight',
    moonlightMode: protocol === 'moonlight'
  };
}

@Component
export struct RemotePortraitDisplaySettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialPreferences: RemotePortraitDisplayPreferences =
    defaultRemotePortraitDisplayPreferences();
  @Prop initialSidebarHeightMode: RemotePortraitSidebarHeightMode = 'auto';
  @Prop initialRdpOptions: RdpPortraitOptions = defaultRdpPortraitOptions();
  onClose: () => void = (): void => {};
  onSave: (update: RemotePortraitDisplayPreferenceUpdate,
    heightMode: RemotePortraitSidebarHeightMode) => boolean =
    (_update: RemotePortraitDisplayPreferenceUpdate,
      _heightMode: RemotePortraitSidebarHeightMode): boolean => false;

  @State draft: RemotePortraitDisplayPreferences =
    defaultRemotePortraitDisplayPreferences();
  @State private draftRdpOptions: RdpPortraitOptions = defaultRdpPortraitOptions();
  @State private draftSidebarHeightMode: RemotePortraitSidebarHeightMode = 'auto';
  @State savedTick: number = 0;
  /** Bumped when a save fails, so every switch goes back to the draft even where the draft did not change. */
  @State saveRevision: number = 0;

  aboutToAppear(): void {
    this.draft = JSON.parse(JSON.stringify(this.initialPreferences)) as RemotePortraitDisplayPreferences;
    this.draftSidebarHeightMode = normalizeRemotePortraitSidebarHeightMode(
      this.initialSidebarHeightMode);
    this.draftRdpOptions = { fit: this.initialRdpOptions.fit, followRotation: this.initialRdpOptions.followRotation };
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private preference(protocol: RemotePortraitProtocol): RemotePortraitProtocolPreference {
    return preferenceOf(this.draft, protocol);
  }

  private copy(): RemotePortraitDisplayPreferences {
    return JSON.parse(JSON.stringify(this.draft)) as RemotePortraitDisplayPreferences;
  }

  /** Every change saves at once; if saving fails the controls go back to the saved values. */
  private commit(previous: RemotePortraitDisplayPreferences,
    previousHeightMode: RemotePortraitSidebarHeightMode, protocol: RemotePortraitProtocol | '',
    previousRdpOptions: RdpPortraitOptions = this.draftRdpOptions): void {
    const update: RemotePortraitDisplayPreferenceUpdate = { values: this.draft, touched: touchedFor(protocol) };
    if (protocol === 'rdp') { update.rdpOptions = this.draftRdpOptions; }
    if (!this.onSave(update, this.draftSidebarHeightMode)) {
      this.draft = previous;
      this.draftRdpOptions = previousRdpOptions;
      this.draftSidebarHeightMode = previousHeightMode;
      this.saveRevision++;
      appToast(t('settings.remoteportraitdisplaysetting.dbb3a6', undefined, '竖屏显示没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  private setEnabled(protocol: RemotePortraitProtocol, enabled: boolean): void {
    const previous: RemotePortraitDisplayPreferences = this.copy();
    const next: RemotePortraitDisplayPreferences = this.copy();
    const value: RemotePortraitProtocolPreference = preferenceOf(next, protocol);
    value.enabled = enabled;
    if (!enabled) { value.mode = 'default'; }
    const previousRdpOptions: RdpPortraitOptions = this.draftRdpOptions;
    if (protocol === 'rdp') { this.draftRdpOptions = normalizeRdpPortraitOptions(previousRdpOptions, enabled); }
    this.draft = next;
    this.commit(previous, this.draftSidebarHeightMode, protocol, previousRdpOptions);
  }

  private rdpOrientationChoice(): RdpPortraitOrientationChoice {
    return rdpPortraitOrientationChoice(this.preference('rdp').mode, this.draftRdpOptions.followRotation);
  }

  /** 跟随旋转 leaves the stored mode at the default direction; the window's own shape decides. */
  private setRdpOrientation(choice: RdpPortraitOrientationChoice): void {
    if (!this.preference('rdp').enabled || this.rdpOrientationChoice() === choice) { return; }
    const previous: RemotePortraitDisplayPreferences = this.copy();
    const previousRdpOptions: RdpPortraitOptions = this.draftRdpOptions;
    const next: RemotePortraitDisplayPreferences = this.copy();
    next.rdp.mode = choice === 'portrait' ? 'portrait' : 'default';
    this.draft = next;
    this.draftRdpOptions = { fit: previousRdpOptions.fit, followRotation: choice === 'follow' };
    this.commit(previous, this.draftSidebarHeightMode, 'rdp', previousRdpOptions);
  }

  private setRdpFit(fit: RdpPortraitFit): void {
    if (!this.preference('rdp').enabled || this.draftRdpOptions.fit === fit) { return; }
    const previousRdpOptions: RdpPortraitOptions = this.draftRdpOptions;
    this.draftRdpOptions = { fit, followRotation: previousRdpOptions.followRotation };
    this.commit(this.copy(), this.draftSidebarHeightMode, 'rdp', previousRdpOptions);
  }

  private setMode(protocol: RemotePortraitProtocol, mode: RemotePortraitDisplayMode): void {
    if (!this.preference(protocol).enabled || this.preference(protocol).mode === mode) { return; }
    const previous: RemotePortraitDisplayPreferences = this.copy();
    const next: RemotePortraitDisplayPreferences = this.copy();
    preferenceOf(next, protocol).mode = mode;
    this.draft = next;
    this.commit(previous, this.draftSidebarHeightMode, protocol);
  }

  private setSidebarHeightMode(mode: RemotePortraitSidebarHeightMode): void {
    const normalized: RemotePortraitSidebarHeightMode = normalizeRemotePortraitSidebarHeightMode(mode);
    if (normalized === this.draftSidebarHeightMode) { return; }
    const previousHeightMode: RemotePortraitSidebarHeightMode = this.draftSidebarHeightMode;
    this.draftSidebarHeightMode = normalized;
    this.commit(this.copy(), previousHeightMode, '');
  }

  private sidebarHeightLabels(): string[] {
    return remotePortraitSidebarHeightModes().map((mode: RemotePortraitSidebarHeightMode): string =>
      remotePortraitSidebarHeightLabel(mode));
  }

  private sidebarHeightIndex(): number {
    return Math.max(0, remotePortraitSidebarHeightModes().indexOf(this.draftSidebarHeightMode));
  }

  /** A failed save restores the draft and bumps `saveRevision`, so the pill slides back. */
  @Builder private modeChooser(protocol: RemotePortraitProtocol, title: string) {
    Column() {
      SlidingSegment({ labels: [t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', this.i18nRevision), t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', this.i18nRevision)], selected: this.preference(protocol).mode === 'portrait' ? 1 : 0,
        tone: SlidingSegmentTone.ACCENT, revision: this.saveRevision, a11yPrefix: title,
        onSelect: (index: number): void => { this.setMode(protocol, PORTRAIT_MODES[index]); } })
    }.width(MODE_SEGMENT_WIDTH)
  }

  @Builder private rdpChooser() {
    Column({ space: AppSpace.sm }) {
      Column() {
        SlidingSegment({ labels: [t('settings.remoteportraitdisplaysetting.340213', undefined, '默认方向', this.i18nRevision), t('settings.remoteportraitdisplaysetting.d5cf29', undefined, '竖屏', this.i18nRevision), t('settings.remoteportraitdisplaysetting.rdp_follow', undefined, '跟随旋转', this.i18nRevision)],
          selected: Math.max(0, RDP_ORIENTATION_CHOICES.indexOf(this.rdpOrientationChoice())),
          tone: SlidingSegmentTone.ACCENT, revision: this.saveRevision, a11yPrefix: 'RDP',
          onSelect: (index: number): void => { this.setRdpOrientation(RDP_ORIENTATION_CHOICES[index]); } })
      }.width('100%').constraintSize({ maxWidth: RDP_MODE_SEGMENT_WIDTH })
      if (this.rdpOrientationChoice() === 'follow') {
        Text(t('settings.remoteportraitdisplaysetting.rdp_follow_note', undefined, '转动手机即可切换；系统旋转锁定打开时，用侧栏的「竖屏显示」切换。', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
          .fontFamily(AppConfig.fontFamily)
      }
      Text(t('settings.remoteportraitdisplaysetting.rdp_fit', undefined, '竖屏画面', this.i18nRevision))
        .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).margin({ top: AppSpace.xs })
      Column() {
        SlidingSegment({ labels: [t('settings.remoteportraitdisplaysetting.rdp_fit_fill', undefined, '适应竖屏', this.i18nRevision), t('settings.remoteportraitdisplaysetting.rdp_fit_contain', undefined, '完整缩小', this.i18nRevision)],
          selected: Math.max(0, RDP_FITS.indexOf(this.draftRdpOptions.fit)),
          tone: SlidingSegmentTone.ACCENT, revision: this.saveRevision,
          a11yPrefix: t('settings.remoteportraitdisplaysetting.rdp_fit', undefined, '竖屏画面', this.i18nRevision),
          onSelect: (index: number): void => { this.setRdpFit(RDP_FITS[index]); } })
      }.width(MODE_SEGMENT_WIDTH)
      Text(this.draftRdpOptions.fit === 'fill' ?
        t('settings.remoteportraitdisplaysetting.rdp_fit_fill_note', undefined, 'Windows 改用竖向桌面，画面撑满手机；切换方向时远端窗口会重新排列。', this.i18nRevision) :
        t('settings.remoteportraitdisplaysetting.rdp_fit_contain_note', undefined, '远端桌面保持横向，按比例缩小后完整显示。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        .fontFamily(AppConfig.fontFamily)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private protocolRow(protocol: RemotePortraitProtocol, title: string, detail: string) {
    Column() {
      AppSettingsSwitchRow({ icon: protocolIcon(protocol), title: title, detail: detail,
        isOn: this.preference(protocol).enabled, revision: this.saveRevision, accessibilityLabel: title + t('settings.remoteportraitdisplaysetting.9c7504', undefined, ' 竖屏显示', this.i18nRevision),
        onChange: (value: boolean): void => { this.setEnabled(protocol, value); } })
      if (this.preference(protocol).enabled) {
        // Lined up under the row title (icon width + gap).
        Column({ space: AppSpace.sm }) {
          if (protocol === 'rdp') {
            this.rdpChooser()
          } else {
            this.modeChooser(protocol, title)
            Text(t('settings.remoteportraitdisplaysetting.23ef9f', undefined, '当前：', this.i18nRevision) + remotePortraitDisplayModeLabel(this.preference(protocol).mode))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
        .padding({ left: AppSpace.xl + AppSize.iconLg + AppSpace.lg, right: AppSpace.lg, bottom: AppSpace.lg })
      }
    }.width('100%')
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('settings.search.r20.title', undefined, '竖屏显示', this.i18nRevision), subtitle: t('settings.remoteportraitdisplaysetting.6a3816', undefined, '选择允许手机竖屏显示的远程协议，改动会立即保存', this.i18nRevision), savedTick: this.savedTick,
        horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
      Scroll() {
        Column({ space: AppSpace.sectionGap }) {
          AppNote({ pal: this.pal(), text: t('settings.remoteportraitdisplaysetting.b5e3b2', undefined, '竖屏时会把远端横向画面按比例缩小并完整放入手机屏幕；RDP 可改为竖向桌面撑满屏幕。建议同时打开「双指缩放」，方便查看细节和移动画面。改动会立即保存。', this.i18nRevision) })
          AppGroup() {
            if (liteProtocolShown('rdp')) {
              this.protocolRow('rdp', 'RDP', t('settings.remoteportraitdisplaysetting.662c0c', undefined, '远端桌面竖屏适配与侧栏翻转', this.i18nRevision))
            }
            if (liteProtocolShown('rustdesk')) {
              if (liteProtocolFollows(['rdp', 'rustdesk', 'vnc', 'moonlight'], 'rustdesk')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('rustdesk', 'RustDesk', t('settings.remoteportraitdisplaysetting.813784', undefined, '本机窗口竖屏；不改变被控手机方向', this.i18nRevision))
            }
            if (liteProtocolShown('vnc')) {
              if (liteProtocolFollows(['rdp', 'rustdesk', 'vnc', 'moonlight'], 'vnc')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('vnc', 'VNC', t('settings.remoteportraitdisplaysetting.8bfa30', undefined, 'VNC 画面竖屏适配与侧栏翻转', this.i18nRevision))
            }
            if (liteProtocolShown('moonlight')) {
              if (liteProtocolFollows(['rdp', 'rustdesk', 'vnc', 'moonlight'], 'moonlight')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('moonlight', 'Moonlight', t('settings.remoteportraitdisplaysetting.1566d6', undefined, '串流画面竖屏适配与侧栏翻转', this.i18nRevision))
            }
          }
          Column({ space: AppSpace.md }) {
            Text(t('settings.remoteportraitdisplaysetting.aa1123', undefined, '竖屏侧栏高度', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
              .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).width('100%')
            Text(t('settings.remoteportraitdisplaysetting.4e396b', undefined, '仅在竖屏显示启用时生效；自动保持内容所需高度，其他选项限制侧栏占用的安全区域。', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily).width('100%')
            // Four short labels (自动/紧凑/标准/高) fit one capsule slider even on a narrow phone.
            Column() {
              SlidingSegment({ labels: this.sidebarHeightLabels(), selected: this.sidebarHeightIndex(),
                tone: SlidingSegmentTone.ACCENT, revision: this.saveRevision, a11yPrefix: t('settings.remoteportraitdisplaysetting.aa1123', undefined, '竖屏侧栏高度', this.i18nRevision),
                onSelect: (index: number): void => {
                  this.setSidebarHeightMode(remotePortraitSidebarHeightModes()[index]);
                } })
            }.width('100%').margin({ top: AppSpace.xs })
          }.width('100%').padding(AppSpace.cardPadding)
            .borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
          Text(t('settings.remoteportraitdisplaysetting.520c1d', undefined, 'SSH 使用终端内的「切换横竖屏」，不会出现在这里，也不会新增本侧栏入口。', this.i18nRevision))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
            .fontFamily(AppConfig.fontFamily).width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
  }
}
