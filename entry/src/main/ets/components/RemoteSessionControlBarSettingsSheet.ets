/**
 * 会话工具栏: every detail of the session rail (phone and Pad) and the session bar (PC) in one place. 通用 first,
 * then this device's own section open and the other one folded, then the buttons and the hosts with their own choice.
 * Every change saves at once and reaches open sessions live.
 */
import { liteProtocolShown } from '../services/lite/LiteProtocols';
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import {
  SESSION_FULLSCREEN_CHROMES, SESSION_WINDOWED_CHROMES, SessionFullscreenChrome, SessionWindowChromeMode,
  SessionWindowedChrome, defaultSessionWindowChromeMode, sessionFullscreenChromeDetail, sessionFullscreenChromeLabel,
  sessionWindowChromeSummary, sessionWindowedChromeDetail, sessionWindowedChromeLabel
} from '../services/SessionWindowChromeMode';
import {
  SessionToolbarHostRef, SessionWindowChromeHostEntry, SessionWindowChromeModeStore
} from '../services/SessionWindowChromeModeStore';
import {
  SESSION_PC_EDGE_DWELL_KEY, SESSION_PC_HANDLE_KEY, SESSION_PC_PICKER_SHORTCUT_KEY, SESSION_RAIL_AUTO_COLLAPSE_CHOICES,
  SESSION_RAIL_AUTO_COLLAPSE_KEY, SESSION_RAIL_HANDLE_KEY, SESSION_RAIL_SIDE_KEY, SESSION_TOOLBAR_BUTTONS_KEY,
  SESSION_TOOLBAR_LABELS_KEY, SESSION_TOOLBAR_PROTOCOLS, SessionToolbarButtonChoice, SessionToolbarButtonConfig,
  SessionToolbarButtonSpec, SessionToolbarProtocol, encodeSessionToolbarButtonConfig, normalizeSessionEdgeDwell,
  normalizeSessionPcHandle, normalizeSessionPickerShortcut, normalizeSessionRailAutoCollapse, normalizeSessionRailHandle,
  normalizeSessionRailSide, normalizeSessionToolbarLabels, parseSessionToolbarButtonConfig, sessionToolbarButtonHidden,
  sessionToolbarButtonLabel, sessionToolbarButtonPlaces, sessionToolbarChoice, sessionToolbarOrderedCatalog,
  withSessionToolbarChoice
} from '../services/SessionToolbarSettings';
import { SessionToolbarSettingsStore } from '../services/SessionToolbarSettingsStore';
import {
  REMOTE_PORTRAIT_SIDEBAR_HEIGHT_MODE_KEY, RemotePortraitSidebarHeightMode, normalizeRemotePortraitSidebarHeightMode,
  remotePortraitSidebarHeightLabel, remotePortraitSidebarHeightModes
} from '../services/RemotePortraitSidebarPolicy';
import { RemotePortraitDisplayStore } from '../services/RemotePortraitDisplayStore';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  protectRemoteSessionControlBarVisibility,
  RemoteSessionControlBarPreferenceUpdate,
  RemoteSessionControlBarVisibility
} from '../services/RemoteSessionTopBarPolicy';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import { AppButton, AppButtonKind } from './ui/AppButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { i18nParam } from '../services/i18n/I18nTypes';
import { liquidSwitch } from './ui/LiquidSwitch';

type ControlBarProtocol = 'rdp' | 'rustdesk' | 'vnc' | 'moonlight';
const ALL_PROTOCOLS: ControlBarProtocol[] = ['rdp', 'rustdesk', 'vnc', 'moonlight'];
const PROTOCOL_NAMES: string[] = ['RDP', 'RustDesk', 'VNC', 'Moonlight'];
const LABEL_MODES: string[] = ['auto', 'always', 'icons'];
const RAIL_SIDES: string[] = ['right', 'left', 'drag'];
const HANDLE_STYLES: string[] = ['dim', 'bright', 'hidden'];
const RAIL_HANDLES: string[] = ['dim', 'bright', 'hidden'];
const DWELLS: string[] = ['short', 'standard', 'long'];
const SHORTCUTS: string[] = ['ctrlAltB', 'ctrlShiftF11', 'off'];
const BUTTON_ROW_HEIGHT: number = 60;

@Component
export struct RemoteSessionControlBarSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialRdpHidden: boolean = false;
  @Prop initialRustDeskHidden: boolean = false;
  @Prop initialVncHidden: boolean = false;
  @Prop initialMoonlightHidden: boolean = false;
  @Prop @Watch('onQuickExitDisabledChange') quickExitDisabled: boolean = false;
  /** The hosts that can have a choice of their own (RDP, RustDesk, VNC, Moonlight), for names and the picker. */
  @Prop hostRefs: SessionToolbarHostRef[] = [];
  onClose: () => void = (): void => {};
  onSave: (update: RemoteSessionControlBarPreferenceUpdate) => boolean =
    (_update: RemoteSessionControlBarPreferenceUpdate): boolean => false;

  // The values the sessions read live, straight from AppStorage.
  @StorageProp(SESSION_TOOLBAR_LABELS_KEY) labelsMode: string = 'auto';
  @StorageProp(SESSION_RAIL_SIDE_KEY) railSide: string = 'right';
  @StorageProp(SESSION_RAIL_AUTO_COLLAPSE_KEY) railAutoCollapse: number = 0;
  @StorageProp(SESSION_RAIL_HANDLE_KEY) railHandle: string = 'dim';
  @StorageProp(REMOTE_PORTRAIT_SIDEBAR_HEIGHT_MODE_KEY) portraitHeight: string = 'auto';
  @StorageProp(SESSION_PC_EDGE_DWELL_KEY) pcDwell: string = 'standard';
  @StorageProp(SESSION_PC_HANDLE_KEY) pcHandle: string = 'dim';
  @StorageProp(SESSION_PC_PICKER_SHORTCUT_KEY) pickerShortcut: string = 'ctrlAltB';
  @StorageProp(SESSION_TOOLBAR_BUTTONS_KEY) buttonsEncoded: string = '';

  @State draftRdpHidden: boolean = false;
  @State draftRustDeskHidden: boolean = false;
  @State draftVncHidden: boolean = false;
  @State draftMoonlightHidden: boolean = false;
  @State savedTick: number = 0;
  /** Bumped when a change is refused or fails, so every switch goes back to the draft. */
  @State saveRevision: number = 0;
  /** What a PC session window shows at its top for a host without a choice of its own. */
  @State chromeDefault: SessionWindowChromeMode = defaultSessionWindowChromeMode();
  @State private hoverKey: string = '';
  /** 仅系统三键: the system's buttons come out of the top-right corner. */
  @State chromeCornerButtons: boolean = true;
  @State chromeCornerRevision: number = 0;
  /** This device's section is open; the other one is folded until asked for. */
  /** main, or one of the pages a row opens: windowed, buttons, hosts. */
  @State page: string = 'main';
  @State sheetWidth: number = 600;
  @State buttonsProtocol: number = 0;
  @State hostEntries: SessionWindowChromeHostEntry[] = [];
  /** The host whose choice is being edited ('protocol|id'), or ''. */
  @State editingHost: string = '';
  @State pickingHost: boolean = false;

  aboutToAppear(): void {
    SessionToolbarSettingsStore.getInstance().ensureLoaded(this.ctx());
    this.chromeDefault = SessionWindowChromeModeStore.getInstance().readDefault(this.ctx());
    this.chromeCornerButtons = SessionWindowChromeModeStore.getInstance().readCornerButtonsEnabled(this.ctx());
    this.refreshHosts();
    this.restore(protectRemoteSessionControlBarVisibility({
      rdpHidden: this.initialRdpHidden,
      rustDeskHidden: this.initialRustDeskHidden,
      vncHidden: this.initialVncHidden,
      moonlightHidden: this.initialMoonlightHidden
    }, this.quickExitDisabled));
  }

  private isPc(): boolean {
    try { return deviceInfo.deviceType === '2in1'; } catch (_error) { return false; }
  }

  private ctx(): common.Context {
    return this.getUIContext().getHostContext() as common.Context;
  }

  private owner(): string {
    return AccountSessionCoordinator.getInstance().currentScope().ownerScopeId || 'device-local';
  }

  /** 关闭快捷退出 already saved every bar as shown; mirror that here without saving again. */
  private onQuickExitDisabledChange(): void {
    if (!this.quickExitDisabled) { return; }
    this.restore({ rdpHidden: false, rustDeskHidden: false, vncHidden: false, moonlightHidden: false });
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  // ---- 通用 › 显示控制栏 (per protocol) ----

  private draft(): RemoteSessionControlBarVisibility {
    return protectRemoteSessionControlBarVisibility({
      rdpHidden: this.draftRdpHidden,
      rustDeskHidden: this.draftRustDeskHidden,
      vncHidden: this.draftVncHidden,
      moonlightHidden: this.draftMoonlightHidden
    }, this.quickExitDisabled);
  }

  private restore(values: RemoteSessionControlBarVisibility): void {
    this.draftRdpHidden = values.rdpHidden;
    this.draftRustDeskHidden = values.rustDeskHidden;
    this.draftVncHidden = values.vncHidden;
    this.draftMoonlightHidden = values.moonlightHidden;
  }

  private hidden(protocol: ControlBarProtocol): boolean {
    if (protocol === 'rdp') { return this.draftRdpHidden; }
    if (protocol === 'rustdesk') { return this.draftRustDeskHidden; }
    if (protocol === 'vnc') { return this.draftVncHidden; }
    return this.draftMoonlightHidden;
  }

  private setHidden(protocol: ControlBarProtocol, hidden: boolean): void {
    if (protocol === 'rdp') { this.draftRdpHidden = hidden; }
    else if (protocol === 'rustdesk') { this.draftRustDeskHidden = hidden; }
    else if (protocol === 'vnc') { this.draftVncHidden = hidden; }
    else { this.draftMoonlightHidden = hidden; }
  }

  /** Every change saves at once; if saving fails the switches go back to the saved values. */
  private commit(protocols: ControlBarProtocol[], shown: boolean): void {
    if (!shown && this.quickExitDisabled) { this.saveRevision++; return; }
    const previous: RemoteSessionControlBarVisibility = this.draft();
    for (let i = 0; i < protocols.length; i++) { this.setHidden(protocols[i], !shown); }
    const update: RemoteSessionControlBarPreferenceUpdate = {
      values: this.draft(),
      touched: {
        rdpHidden: protocols.indexOf('rdp') >= 0,
        rustDeskHidden: protocols.indexOf('rustdesk') >= 0,
        vncHidden: protocols.indexOf('vnc') >= 0,
        moonlightHidden: protocols.indexOf('moonlight') >= 0
      }
    };
    if (!this.onSave(update)) {
      this.restore(previous);
      this.saveRevision++;
      appToast(t('settings.remotesessioncontrolbarsetti.cfa746', undefined, '会话控制栏设置没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  // ---- Saving the 会话工具栏 values ----

  private save(key: string, value: string | number): void {
    if (!SessionToolbarSettingsStore.getInstance().write(this.ctx(), key, value)) {
      appToast(t('common.session_toolbar.save_failed', undefined, '设置没有保存，请重试', this.i18nRevision),
        AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  private savePortraitHeight(mode: RemotePortraitSidebarHeightMode): void {
    if (!RemotePortraitDisplayStore.getInstance().setSidebarHeightMode(this.ctx(), mode)) {
      appToast(t('common.session_toolbar.save_failed', undefined, '设置没有保存，请重试', this.i18nRevision),
        AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  private commitChromeDefault(mode: SessionWindowChromeMode): void {
    if (mode.windowed === this.chromeDefault.windowed && mode.fullscreen === this.chromeDefault.fullscreen) { return; }
    if (!SessionWindowChromeModeStore.getInstance().writeDefault(this.ctx(), mode)) {
      appToast(t('common.session_window_chrome.default_save_failed', undefined, '默认显示方式没有保存，请重试',
        this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.chromeDefault = mode;
    this.savedTick++;
  }

  private commitCornerButtons(enabled: boolean): void {
    if (!SessionWindowChromeModeStore.getInstance().writeCornerButtonsEnabled(this.ctx(), enabled)) {
      this.chromeCornerRevision++;
      appToast(t('common.session_window_chrome.corner_off_failed', undefined, '没能保存，请重试', this.i18nRevision),
        AppToastKind.ERROR);
      return;
    }
    this.chromeCornerButtons = enabled;
    this.savedTick++;
  }

  // ---- 按钮 ----

  /** The protocols the buttons page offers, as indexes: what 精简设置 keeps, or all of them when it keeps none of these. */
  private buttonProtocols(): number[] {
    const every: number[] = ALL_PROTOCOLS.map((_type: ControlBarProtocol, index: number): number => index);
    const shown: number[] = every.filter((index: number): boolean => liteProtocolShown(ALL_PROTOCOLS[index]));
    return shown.length > 0 ? shown : every;
  }

  private buttonsProtocolId(): SessionToolbarProtocol { return SESSION_TOOLBAR_PROTOCOLS[this.buttonsProtocol]; }

  private buttonsConfig(): SessionToolbarButtonConfig { return parseSessionToolbarButtonConfig(this.buttonsEncoded); }

  private buttonsChoice(): SessionToolbarButtonChoice {
    return sessionToolbarChoice(this.buttonsConfig(), this.buttonsProtocolId());
  }

  private orderedButtons(): SessionToolbarButtonSpec[] {
    return sessionToolbarOrderedCatalog(this.buttonsProtocolId(), this.buttonsChoice());
  }

  private saveButtons(choice: SessionToolbarButtonChoice): void {
    this.save(SESSION_TOOLBAR_BUTTONS_KEY, encodeSessionToolbarButtonConfig(
      withSessionToolbarChoice(this.buttonsConfig(), this.buttonsProtocolId(), choice)));
  }

  private moveButton(from: number, to: number): void {
    const keys: string[] = this.orderedButtons().map((item: SessionToolbarButtonSpec): string => item.key);
    if (from < 0 || from >= keys.length || to < 0 || to >= keys.length || from === to) { return; }
    const moved: string[] = keys.splice(from, 1);
    keys.splice(to, 0, moved[0]);
    this.saveButtons({ order: keys, hidden: this.buttonsChoice().hidden });
  }

  private setButtonShown(key: string, shown: boolean): void {
    const hidden: string[] = this.buttonsChoice().hidden.filter((item: string): boolean => item !== key);
    if (!shown) { hidden.push(key); }
    this.saveButtons({ order: this.buttonsChoice().order, hidden: hidden });
  }

  // ---- 按主机的单独设置 ----

  private refreshHosts(): void {
    this.hostEntries = SessionWindowChromeModeStore.getInstance().listHosts(this.ctx(), this.owner());
  }

  private hostKey(protocol: string, hostId: string): string { return protocol + '|' + hostId; }

  private hostName(entry: SessionWindowChromeHostEntry): string {
    for (let i: number = 0; i < this.hostRefs.length; i++) {
      if (this.hostRefs[i].hostId === entry.hostId && this.hostRefs[i].protocol === entry.protocol) {
        return this.hostRefs[i].label;
      }
    }
    return entry.label.length > 0 ? entry.label : entry.hostId;
  }

  private protocolName(protocol: string): string {
    const index: number = ALL_PROTOCOLS.indexOf(protocol as ControlBarProtocol);
    return index >= 0 ? PROTOCOL_NAMES[index] : protocol;
  }

  private writeHostMode(protocol: string, hostId: string, label: string, mode: SessionWindowChromeMode | null): void {
    if (!SessionWindowChromeModeStore.getInstance().writeHost(this.ctx(),
      { owner: this.owner(), hostId: hostId, protocol: protocol }, mode, label)) {
      appToast(t('common.session_toolbar.save_failed', undefined, '设置没有保存，请重试', this.i18nRevision),
        AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
    this.refreshHosts();
  }

  private pickableHosts(): SessionToolbarHostRef[] {
    return this.hostRefs.filter((ref: SessionToolbarHostRef): boolean => {
      for (let i: number = 0; i < this.hostEntries.length; i++) {
        if (this.hostEntries[i].hostId === ref.hostId && this.hostEntries[i].protocol === ref.protocol) { return false; }
      }
      return true;
    });
  }

  // ---- Short labels for the segmented choices ----

  private autoCollapseLabel(seconds: number): string {
    if (seconds <= 0) { return t('common.session_toolbar.collapse_never', undefined, '从不', this.i18nRevision); }
    return t('common.session_toolbar.collapse_after', [i18nParam('seconds', seconds)], '{seconds} 秒', this.i18nRevision);
  }

  private railHandleLabel(value: string): string {
    if (value === 'bright') { return t('common.session_toolbar.handle_bright', undefined, '常亮', this.i18nRevision); }
    if (value === 'hidden') { return t('common.session_toolbar.handle_hide', undefined, '隐藏', this.i18nRevision); }
    return t('common.session_toolbar.handle_grey', undefined, '变灰', this.i18nRevision);
  }

  private pcHandleLabel(value: string): string {
    if (value === 'bright') { return t('common.session_toolbar.handle_bright', undefined, '常亮', this.i18nRevision); }
    if (value === 'hidden') { return t('common.session_toolbar.pc_handle_hidden', undefined, '不显示', this.i18nRevision); }
    return t('common.session_toolbar.handle_grey', undefined, '变灰', this.i18nRevision);
  }

  private dwellLabel(value: string): string {
    if (value === 'short') { return t('common.session_toolbar.dwell_short_s', undefined, '短', this.i18nRevision); }
    if (value === 'long') { return t('common.session_toolbar.dwell_long_s', undefined, '长', this.i18nRevision); }
    return t('common.session_toolbar.dwell_standard_s', undefined, '标准', this.i18nRevision);
  }

  private shortcutLabel(value: string): string {
    if (value === 'ctrlShiftF11') { return 'Ctrl+Shift+F11'; }
    if (value === 'off') { return t('common.session_toolbar.shortcut_off', undefined, '关闭', this.i18nRevision); }
    return 'Ctrl+Alt+B';
  }

  // ---- Building blocks ----

  @Builder private choiceRow(key: string, label: string, detail: string, chosen: boolean, action: () => void) {
    Row() {
      Column() {
        Text(label).fontSize(AppType.body.size).fontColor(this.pal().text).fontWeight(AppWeight.medium)
          .maxFontScale(AppType.denseMaxFontScale)
        if (detail.length > 0) {
          Text(detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
            .margin({ top: 2 }).maxFontScale(AppType.denseMaxFontScale)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Stack() {
        if (chosen) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconSm).fontColor([this.accentColor])
        }
      }.width(24).height(24)
    }
    .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .backgroundColor(this.hoverKey === key ? this.pal().hoverOverlay : 'rgba(0,0,0,0)')
    .accessibilityGroup(true)
    .accessibilityText(detail.length > 0 ? label + t('common.punct.comma_sep', undefined, '，') + detail : label)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(chosen)
    .onHover((hovered: boolean): void => {
      if (hovered) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
    })
    .onClick(action)
  }

  @Builder private buttonRow(item: SessionToolbarButtonSpec) {
    Row() {
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .margin({ right: AppSpace.md })
      Column() {
        Text(sessionToolbarButtonLabel(item.key)).fontSize(AppType.body.size).fontColor(this.pal().text)
          .fontWeight(AppWeight.medium).maxFontScale(AppType.denseMaxFontScale)
        Text(item.locked ? t('common.session_toolbar.button_locked', undefined, '始终显示', this.i18nRevision) :
          sessionToolbarButtonPlaces(item))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: !sessionToolbarButtonHidden(item, this.buttonsChoice()) })
        .contentModifier(liquidSwitch(this.accentColor))
        .enabled(!item.locked)
        .selectedColor(this.accentColor)
        .accessibilityText(sessionToolbarButtonLabel(item.key))
        .onChange((isOn: boolean): void => { this.setButtonShown(item.key, isOn); })
    }
    .width('100%').height(BUTTON_ROW_HEIGHT)
    .padding({ left: AppSpace.lg, right: AppSpace.lg })
  }

  @Builder private hostEditor(entry: SessionWindowChromeHostEntry) {
    Column() {
      Text(t('common.session_window_chrome.windowed_section', undefined, '窗口化时', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).width('100%')
        .padding({ left: AppSpace.lg, top: AppSpace.sm })
      ForEach(SESSION_WINDOWED_CHROMES, (value: SessionWindowedChrome): void => {
        this.choiceRow('hw-' + value, sessionWindowedChromeLabel(value), '', entry.mode.windowed === value, (): void => {
          this.writeHostMode(entry.protocol, entry.hostId, this.hostName(entry),
            { windowed: value, fullscreen: entry.mode.fullscreen });
        })
      }, (value: SessionWindowedChrome): string => entry.hostId + value + (entry.mode.windowed === value ? '*' : ''))
      Text(t('common.session_window_chrome.fullscreen_section', undefined, '全屏时会话栏', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).width('100%')
        .padding({ left: AppSpace.lg, top: AppSpace.sm })
      ForEach(SESSION_FULLSCREEN_CHROMES, (value: SessionFullscreenChrome): void => {
        this.choiceRow('hf-' + value, sessionFullscreenChromeLabel(value), '', entry.mode.fullscreen === value,
          (): void => {
            this.writeHostMode(entry.protocol, entry.hostId, this.hostName(entry),
              { windowed: entry.mode.windowed, fullscreen: value });
          })
      }, (value: SessionFullscreenChrome): string => entry.hostId + value + (entry.mode.fullscreen === value ? '*' : ''))
      Row() {
        AppButton({ label: t('common.session_toolbar.host_reset', undefined, '恢复默认', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, stretch: true,
          onTap: (): void => {
            this.editingHost = '';
            this.writeHostMode(entry.protocol, entry.hostId, '', null);
          } }).layoutWeight(1)
      }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.md })
    }.width('100%')
  }

  @Builder private hostsSection() {
    AppGroup({ footer: t('common.session_toolbar.hosts_footer', undefined,
      '单独设置只作用于这台电脑上打开的会话窗口，优先于上面的默认。连接中也可以在会话栏「更多 › 窗口与会话栏」或用快捷键修改。',
      this.i18nRevision) }) {
      if (this.hostEntries.length === 0) {
        Text(t('common.session_toolbar.hosts_empty', undefined, '还没有单独设置的主机', this.i18nRevision))
          .fontSize(AppType.body.size).fontColor(this.pal().text3).width('100%')
          .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
      }
      ForEach(this.hostEntries, (entry: SessionWindowChromeHostEntry, index: number): void => {
        if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
        Column() {
          Row() {
            Column() {
              Text(this.hostName(entry)).fontSize(AppType.body.size).fontColor(this.pal().text)
                .fontWeight(AppWeight.medium).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.protocolName(entry.protocol) + ' · ' + sessionWindowChromeSummary(entry.mode))
                .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: 2 })
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
            SymbolGlyph(this.editingHost === this.hostKey(entry.protocol, entry.hostId) ? $r('sys.symbol.chevron_up') :
              $r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm).fontColor([this.pal().text2])
          }
          .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
          .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
          .onClick((): void => {
            const key: string = this.hostKey(entry.protocol, entry.hostId);
            this.editingHost = this.editingHost === key ? '' : key;
          })
          if (this.editingHost === this.hostKey(entry.protocol, entry.hostId)) {
            this.hostEditor(entry)
          }
        }.width('100%')
      }, (entry: SessionWindowChromeHostEntry): string => entry.protocol + entry.hostId + entry.mode.windowed +
        entry.mode.fullscreen + (this.editingHost === this.hostKey(entry.protocol, entry.hostId) ? '*' : '') +
        this.i18nRevision.toString())
    }
    if (this.pickableHosts().length > 0) {
      AppButton({ label: this.pickingHost ?
        t('common.session_toolbar.host_pick_cancel', undefined, '取消', this.i18nRevision) :
        t('common.session_toolbar.host_pick', undefined, '为一台主机单独设置…', this.i18nRevision),
        kind: AppButtonKind.SECONDARY, stretch: true,
        onTap: (): void => { this.pickingHost = !this.pickingHost; } })
    }
    if (this.pickingHost) {
      AppGroup() {
        ForEach(this.pickableHosts(), (ref: SessionToolbarHostRef, index: number): void => {
          if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
          this.choiceRow('pick-' + ref.protocol + ref.hostId, ref.label, this.protocolName(ref.protocol), false,
            (): void => {
              this.pickingHost = false;
              this.writeHostMode(ref.protocol, ref.hostId, ref.label, this.chromeDefault);
              this.editingHost = this.hostKey(ref.protocol, ref.hostId);
            })
        }, (ref: SessionToolbarHostRef): string => ref.protocol + ref.hostId)
      }
    }
  }

  // ---- Compact rows: a name on the left, a segmented choice on the right (stacked when the sheet is narrow) ----

  private wide(): boolean { return this.sheetWidth >= 560; }

  @Builder private segmentRow(title: string, labels: string[], selected: number, onSelect: (index: number) => void) {
    Flex({ direction: this.wide() ? FlexDirection.Row : FlexDirection.Column,
      alignItems: this.wide() ? ItemAlign.Center : ItemAlign.Start, justifyContent: FlexAlign.SpaceBetween }) {
      Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
        .maxFontScale(AppType.denseMaxFontScale).flexShrink(1)
        .margin({ right: this.wide() ? AppSpace.md : 0, bottom: this.wide() ? 0 : AppSpace.sm })
      SlidingSegment({
        labels: labels,
        selected: selected,
        tone: SlidingSegmentTone.NEUTRAL,
        itemHeight: 30,
        a11yPrefix: title,
        onSelect: (index: number): void => { onSelect(index); }
      })
        .width(this.wide() ? Math.min(360, Math.max(200, labels.length * 78)) : '100%')
        .flexShrink(0)
    }
    .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
  }

  @Builder private navRow(key: string, title: string, value: string, action: () => void) {
    Row() {
      Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
        .maxFontScale(AppType.denseMaxFontScale)
      Blank()
      Text(value).fontSize(AppType.footnote.size).fontColor(this.pal().text2).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1).margin({ left: AppSpace.md })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .margin({ left: AppSpace.xs })
    }
    .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .backgroundColor(this.hoverKey === key ? this.pal().hoverOverlay : 'rgba(0,0,0,0)')
    .accessibilityGroup(true)
    .accessibilityText(title + t('common.punct.comma_sep', undefined, '，') + value)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .onHover((hovered: boolean): void => {
      if (hovered) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
    })
    .onClick(action)
  }

  /** One chip per protocol: filled while its control bar shows. */
  @Builder private protocolChip(protocol: ControlBarProtocol, title: string) {
    Row() {
      if (!this.hidden(protocol)) {
        SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconXs).fontColor([this.pal().text])
          .margin({ right: AppSpace.xs })
      }
      Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
        .fontColor(this.hidden(protocol) ? this.pal().text3 : this.pal().text)
    }
    .height(32).padding({ left: AppSpace.md, right: AppSpace.md }).borderRadius(AppRadius.full)
    .backgroundColor(this.hidden(protocol) ? 'rgba(127,127,127,0)' : this.pal().surface)
    .border({ width: 1, color: this.hidden(protocol) ? this.pal().cardBorder : this.pal().text3 })
    .margin({ right: AppSpace.sm, bottom: AppSpace.sm })
    .opacity(this.quickExitDisabled ? 0.6 : 1)
    .accessibilityText(t('settings.remotesessioncontrolbarsetti.5d908b', undefined, '显示 ', this.i18nRevision) + title +
      t('settings.remotesessioncontrolbarsetti.52cbda', undefined, ' 会话控制栏', this.i18nRevision))
    .accessibilityRole(AccessibilityRoleType.CHECKBOX)
    .accessibilityChecked(!this.hidden(protocol))
    .onClick((): void => {
      if (this.quickExitDisabled) { return; }
      // On = shown. The stored preference still records "hidden".
      this.commit([protocol], this.hidden(protocol));
    })
  }

  @Builder private subHeader(title: string) {
    Row() {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(AppSize.iconMd).fontColor([this.pal().text])
      }
      .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).justifyContent(FlexAlign.Center)
      .borderRadius(AppRadius.full)
      .accessibilityText(t('common.session_toolbar.back', undefined, '返回', this.i18nRevision))
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onClick((): void => { this.page = 'main'; })
      Text(title).fontSize(AppType.headline.size).fontWeight(AppWeight.semibold).fontColor(this.pal().text)
        .layoutWeight(1).margin({ left: AppSpace.xs })
    }
    .width('100%').padding({ left: AppSpace.sheetPadding - AppSpace.md, right: AppSpace.sheetPadding,
      top: AppSpace.lg, bottom: AppSpace.sm })
  }

  @Builder private mainPage() {
    Scroll() {
      Column({ space: AppSpace.sectionGap }) {
        if (this.quickExitDisabled) {
          AppNote({ pal: this.pal(), text: t('settings.remotesessioncontrolbarsetti.b80f01', undefined,
            '「关闭快捷退出」已开启。为确保始终存在退出按钮，所有协议的会话控制栏必须显示。', this.i18nRevision) })
        }

        AppGroup() {
          Column() {
            Text(t('common.session_toolbar.show_title', undefined, '显示控制栏', this.i18nRevision))
              .fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
              .margin({ bottom: AppSpace.sm })
            Flex({ wrap: FlexWrap.Wrap }) {
              if (liteProtocolShown('rdp')) { this.protocolChip('rdp', 'RDP') }
              if (liteProtocolShown('rustdesk')) { this.protocolChip('rustdesk', 'RustDesk') }
              if (liteProtocolShown('vnc')) { this.protocolChip('vnc', 'VNC') }
              if (liteProtocolShown('moonlight')) { this.protocolChip('moonlight', 'Moonlight') }
            }
          }
          .alignItems(HorizontalAlign.Start).width('100%')
          .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.xs })
          AppGroupDivider({ pal: this.pal() })
          this.segmentRow(t('common.session_toolbar.labels_title', undefined, '按钮文字', this.i18nRevision),
            [t('common.session_toolbar.labels_auto', undefined, '自动', this.i18nRevision),
              t('common.session_toolbar.labels_text', undefined, '文字', this.i18nRevision),
              t('common.session_toolbar.labels_icon', undefined, '图标', this.i18nRevision)],
            LABEL_MODES.indexOf(normalizeSessionToolbarLabels(this.labelsMode)),
            (index: number): void => { this.save(SESSION_TOOLBAR_LABELS_KEY, LABEL_MODES[index]); })
        }

        AppGroup({ title: t('common.session_toolbar.rail_section', undefined, '手机与平板 · 侧栏', this.i18nRevision),
          footer: this.isPc() ? t('common.session_toolbar.rail_section_other', undefined, '随云同步带到你的手机和平板',
            this.i18nRevision) : '' }) {
          this.segmentRow(t('common.session_toolbar.side_title', undefined, '位置', this.i18nRevision),
            [t('common.session_toolbar.side_right', undefined, '右侧', this.i18nRevision),
              t('common.session_toolbar.side_left', undefined, '左侧', this.i18nRevision),
              t('common.session_toolbar.side_follow', undefined, '跟随', this.i18nRevision)],
            RAIL_SIDES.indexOf(normalizeSessionRailSide(this.railSide)),
            (index: number): void => { this.save(SESSION_RAIL_SIDE_KEY, RAIL_SIDES[index]); })
          AppGroupDivider({ pal: this.pal() })
          this.segmentRow(t('common.session_toolbar.collapse_title', undefined, '自动收起', this.i18nRevision),
            SESSION_RAIL_AUTO_COLLAPSE_CHOICES.map((value: number): string => this.autoCollapseLabel(value)),
            SESSION_RAIL_AUTO_COLLAPSE_CHOICES.indexOf(normalizeSessionRailAutoCollapse(this.railAutoCollapse)),
            (index: number): void => {
              this.save(SESSION_RAIL_AUTO_COLLAPSE_KEY, SESSION_RAIL_AUTO_COLLAPSE_CHOICES[index]);
            })
          AppGroupDivider({ pal: this.pal() })
          this.segmentRow(t('common.session_toolbar.handle_title', undefined, '收起后细条', this.i18nRevision),
            RAIL_HANDLES.map((value: string): string => this.railHandleLabel(value)),
            RAIL_HANDLES.indexOf(normalizeSessionRailHandle(this.railHandle)),
            (index: number): void => { this.save(SESSION_RAIL_HANDLE_KEY, RAIL_HANDLES[index]); })
          AppGroupDivider({ pal: this.pal() })
          this.segmentRow(t('common.session_toolbar.portrait_title', undefined, '竖屏高度', this.i18nRevision),
            remotePortraitSidebarHeightModes().map((value: RemotePortraitSidebarHeightMode): string =>
              remotePortraitSidebarHeightLabel(value)),
            remotePortraitSidebarHeightModes().indexOf(normalizeRemotePortraitSidebarHeightMode(this.portraitHeight)),
            (index: number): void => { this.savePortraitHeight(remotePortraitSidebarHeightModes()[index]); })
        }

        if (this.isPc()) {
          AppGroup({ title: t('common.session_toolbar.pc_section', undefined, '电脑 · 会话窗口', this.i18nRevision) }) {
            this.navRow('nav-windowed', t('common.session_window_chrome.windowed_section', undefined, '窗口化时',
              this.i18nRevision), sessionWindowedChromeLabel(this.chromeDefault.windowed),
              (): void => { this.page = 'windowed'; })
            AppGroupDivider({ pal: this.pal() })
            this.segmentRow(t('common.session_toolbar.fullscreen_title', undefined, '全屏时', this.i18nRevision),
              SESSION_FULLSCREEN_CHROMES.map((value: SessionFullscreenChrome): string =>
                sessionFullscreenChromeLabel(value)),
              SESSION_FULLSCREEN_CHROMES.indexOf(this.chromeDefault.fullscreen),
              (index: number): void => {
                this.commitChromeDefault({ windowed: this.chromeDefault.windowed,
                  fullscreen: SESSION_FULLSCREEN_CHROMES[index] });
              })
            AppGroupDivider({ pal: this.pal() })
            this.segmentRow(t('common.session_toolbar.dwell_title', undefined, '顶边停留', this.i18nRevision),
              DWELLS.map((value: string): string => this.dwellLabel(value)),
              DWELLS.indexOf(normalizeSessionEdgeDwell(this.pcDwell)),
              (index: number): void => { this.save(SESSION_PC_EDGE_DWELL_KEY, DWELLS[index]); })
            AppGroupDivider({ pal: this.pal() })
            this.segmentRow(t('common.session_toolbar.pc_handle_title', undefined, '小白条', this.i18nRevision),
              HANDLE_STYLES.map((value: string): string => this.pcHandleLabel(value)),
              HANDLE_STYLES.indexOf(normalizeSessionPcHandle(this.pcHandle)),
              (index: number): void => { this.save(SESSION_PC_HANDLE_KEY, HANDLE_STYLES[index]); })
            AppGroupDivider({ pal: this.pal() })
            this.segmentRow(t('common.session_toolbar.shortcut_title', undefined, '快捷键', this.i18nRevision),
              SHORTCUTS.map((value: string): string => this.shortcutLabel(value)),
              SHORTCUTS.indexOf(normalizeSessionPickerShortcut(this.pickerShortcut)),
              (index: number): void => { this.save(SESSION_PC_PICKER_SHORTCUT_KEY, SHORTCUTS[index]); })
          }
        }

        AppGroup() {
          this.navRow('nav-buttons', t('common.session_toolbar.buttons_section', undefined, '自定义按钮',
            this.i18nRevision), '', (): void => { this.page = 'buttons'; })
          if (this.isPc()) {
            AppGroupDivider({ pal: this.pal() })
            this.navRow('nav-hosts', t('common.session_toolbar.hosts_section', undefined, '单独设置的主机',
              this.i18nRevision), this.hostEntries.length.toString(), (): void => { this.page = 'hosts'; })
          }
        }
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
    }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
  }

  @Builder private windowedPage() {
    Scroll() {
      Column({ space: AppSpace.sectionGap }) {
        AppGroup({ footer: t('common.session_window_chrome.settings_footer', undefined,
          '只用于电脑上单独打开的会话窗口。没单独设置的主机用这里的默认；上面关掉了控制栏的协议，默认用「系统标题栏，无会话栏」。',
          this.i18nRevision) }) {
          ForEach(SESSION_WINDOWED_CHROMES, (value: SessionWindowedChrome, index: number): void => {
            if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
            this.choiceRow('w-' + value, sessionWindowedChromeLabel(value), sessionWindowedChromeDetail(value),
              this.chromeDefault.windowed === value, (): void => {
                this.commitChromeDefault({ windowed: value, fullscreen: this.chromeDefault.fullscreen });
              })
          }, (value: SessionWindowedChrome): string => value + (this.chromeDefault.windowed === value ? '*' : '') +
            this.i18nRevision.toString())
        }
        AppGroup({
          footer: t('common.session_window_chrome.corner_setting_footer', undefined,
            '用于「仅系统三键，画面铺满」：鼠标在窗口右上角停一下，最小化、最大化和关闭浮出。关掉后不再浮出。',
            this.i18nRevision)
        }) {
          AppSettingsSwitchRow({
            title: t('common.session_window_chrome.corner_setting', undefined, '右上角停留时显示三键', this.i18nRevision),
            isOn: this.chromeCornerButtons, revision: this.chromeCornerRevision,
            onChange: (enabled: boolean): void => { this.commitCornerButtons(enabled); }
          })
        }
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
    }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
  }

  /** The buttons page is one list, so the wheel and the drag both belong to it. */
  @Builder private buttonsPage() {
    Column() {
      SlidingSegment({
        labels: this.buttonProtocols().map((index: number): string => PROTOCOL_NAMES[index]),
        selected: Math.max(0, this.buttonProtocols().indexOf(this.buttonsProtocol)),
        tone: SlidingSegmentTone.NEUTRAL,
        onSelect: (index: number): void => { this.buttonsProtocol = this.buttonProtocols()[index]; }
      }).width('100%').margin({ bottom: AppSpace.md })
      List() {
        ForEach(this.orderedButtons(), (item: SessionToolbarButtonSpec): void => {
          ListItem() {
            this.buttonRow(item)
          }
        }, (item: SessionToolbarButtonSpec): string => this.buttonsProtocolId() + item.key +
          (sessionToolbarButtonHidden(item, this.buttonsChoice()) ? '-' : '+') + this.i18nRevision.toString())
          .onMove((from: number, to: number): void => { this.moveButton(from, to); })
        ListItem() {
          Column({ space: AppSpace.md }) {
            Text(t('common.session_toolbar.buttons_footer', undefined,
              '长按一行拖动可调整顺序，关掉的按钮不再出现在侧栏和会话栏上。「面板」和「断开」始终显示。', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
              .width('100%')
            AppButton({ label: t('common.session_toolbar.buttons_reset', undefined, '恢复这个协议的默认按钮',
              this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.saveButtons({ order: [], hidden: [] }); } })
          }.width('100%').padding({ top: AppSpace.md, bottom: AppSpace.xxxl })
        }
      }
      .width('100%').layoutWeight(1)
      .borderRadius(AppRadius.xl)
      .divider({ strokeWidth: 0.5, color: this.pal().cardBorder, startMargin: AppSpace.lg, endMargin: AppSpace.lg })
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%').layoutWeight(1).padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding })
  }

  @Builder private hostsPage() {
    Scroll() {
      Column({ space: AppSpace.sectionGap }) {
        this.hostsSection()
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
    }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
  }

  build() {
    Column() {
      if (this.page === 'main') {
        AppSheetHeader({ title: t('settings.search.r22.title', undefined, '会话工具栏', this.i18nRevision),
          subtitle: t('common.session_toolbar.subtitle', undefined, '手机与平板的侧栏、电脑的会话栏，改动立即保存',
            this.i18nRevision), savedTick: this.savedTick,
          horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
        this.mainPage()
      } else if (this.page === 'windowed') {
        this.subHeader(t('common.session_window_chrome.windowed_section', undefined, '窗口化时', this.i18nRevision))
        this.windowedPage()
      } else if (this.page === 'buttons') {
        this.subHeader(t('common.session_toolbar.buttons_section', undefined, '自定义按钮', this.i18nRevision))
        this.buttonsPage()
      } else {
        this.subHeader(t('common.session_toolbar.hosts_section', undefined, '单独设置的主机', this.i18nRevision))
        this.hostsPage()
      }
    }
    .width('100%').height('100%').backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
    .onAreaChange((_old: Area, area: Area): void => { this.sheetWidth = Number(area.width); })
  }
}
