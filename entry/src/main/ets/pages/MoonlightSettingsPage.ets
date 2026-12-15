import { liquidSlider } from '../components/ui/LiquidSlider';
import { common } from '@kit.AbilityKit';
import { ColorMetrics, display, LengthMetrics, router } from '@kit.ArkUI';
import {
  appUiAccentInk,
  appUiAccentTextOnSurface,
  appUiButtonFill,
  appUiLayer,
  appUiOnAccentText,
  appUiSwitchOnColor,
  appUiTint
} from '../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { AppSettingsSwitchRow } from '../components/AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../components/SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppBanner, AppBannerKind } from '../components/ui/AppBanner';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppToastKind, appChoose, appConfirm, appToast } from '../components/ui/AppFeedback';
import { moonlightStatusText } from '../services/MoonlightStatusTextPolicy';
import { wifiManager } from '@kit.ConnectivityKit';
import { AppMotion, AppTheme, Palette, themePalette } from '../common/Theme';
import { MoonlightBrandIcon } from '../components/moonlight/MoonlightBrandIcon';
import {
  MoonlightCodecPreference,
  MoonlightInputControlMode,
  MoonlightKeyboardTarget,
  MoonlightResolutionMode,
  MoonlightSettings,
  defaultMoonlightSettings,
  moonlightInputControlMode
} from '../model/MoonlightModels';
import {
  RemoteKeyboardLayout,
  remoteKeyboardLayoutDescription
} from '../services/RemotePhysicalKeyboardPolicy';
import {
  AccountSessionLease,
  accountSessionLeaseEquals,
  cloneAccountSessionLease
} from '../services/AccountScopePolicy';
import { CloudStore } from '../services/CloudStore';
import {
  MoonlightDeletionCommandResult,
  MoonlightDeletionPreview,
  MoonlightDeletionSelectionSnapshot
} from '../services/MoonlightDeletionCommandService';
import {
  MoonlightDeletionCommandType
} from '../services/MoonlightDeletionPolicy';
import {
  MoonlightDeletionRuntime
} from '../services/MoonlightDeletionRuntime';
import {
  MoonlightLocalSettingsResult,
  MoonlightSettingsLocalService
} from '../services/MoonlightSettingsLocalService';
import {
  MoonlightRouteIdentity,
  MoonlightSettingsSection,
  moonlightRouteIdentity,
  moonlightSettingsSectionLabel,
  moonlightSettingsSections
} from '../services/MoonlightUiPolicy';
import {
  MoonlightHardwareDecoderCapabilities,
  MoonlightHardwareDecoderCapability,
  moonlightDecoderCapability,
  probeMoonlightHardwareDecoderCapabilities
} from '../services/MoonlightVideoCapabilityService';
import { MoonlightNativeLaunchConfiguration } from '../services/MoonlightHostService';
import {
  moonlightLaunchConfiguration,
  moonlightNetworkSafeBitrateKbps,
  moonlightWifiReceiveLinkSpeedMbps
} from '../services/MoonlightRuntimeContextFactory';
import { resolveMoonlightProductSettings } from '../services/MoonlightSettingsPolicy';
import { MoonlightHostLocalView, MoonlightLocalViewService } from '../services/MoonlightLocalViewService';
import { hostSessionOverrides } from '../services/hostsession/HostSessionOverrideRuntime';
import { HostSessionOverrideStore } from '../services/hostsession/HostSessionOverrideStore';
import { HostSessionDeviceScope, HostSessionValue } from '../services/hostsession/HostSessionSettingPolicy';
import { currentHostSessionDeviceScope } from '../services/hostsession/RdpHostSessionLookup';
import {
  MoonlightHostResolution,
  encodeMoonlightResolution,
  moonlightHostSettingChanges,
  moonlightSettingsTakingKeys,
  parseMoonlightResolution
} from '../services/hostsession/MoonlightHostSessionLayer';
import { moonlightSettingsForHost } from '../services/hostsession/MoonlightHostSessionLookup';
import {
  MOONLIGHT_HOST_SCOPE_SECTIONS,
  moonlightHostScopeNeedsReconnect,
  moonlightHostScopeOwn,
  moonlightHostScopeSectionKeys
} from '../services/hostsession/MoonlightHostScopePanelPolicy';
import {
  MOONLIGHT_HS_ADDRESS_FAMILY,
  MOONLIGHT_HS_AUDIO,
  MOONLIGHT_HS_AUTO_RECONNECT,
  MOONLIGHT_HS_BACKGROUND_AUDIO,
  MOONLIGHT_HS_BITRATE,
  MOONLIGHT_HS_CAPTURE_KEYBOARD,
  MOONLIGHT_HS_CODEC,
  MOONLIGHT_HS_CONTROL_MODE,
  MOONLIGHT_HS_DIAGNOSTICS,
  MOONLIGHT_HS_ENCRYPTION,
  MOONLIGHT_HS_FPS,
  MOONLIGHT_HS_KEYBOARD_TARGET,
  MOONLIGHT_HS_METERED_NETWORK,
  MOONLIGHT_HS_PLAY_ON_HOST,
  MOONLIGHT_HS_RECONNECT_BUDGET,
  MOONLIGHT_HS_RESOLUTION
} from '../services/hostsession/HostSessionSettingCatalog';
import { HostScopeDot } from '../components/hostsession/HostScopeDot';
import { HostScopeGroupHeader } from '../components/hostsession/HostScopeGroupHeader';
import { HostScopeSummaryEntry, HostScopeSummarySheet } from '../components/hostsession/HostScopeSummarySheet';
import { moonlightHostScopeApplicable, moonlightHostScopeEntries } from '../components/hostsession/MoonlightHostScopeEntries';
import { RemoteSessionInputOwner } from '../services/RemoteSessionInputOwner';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tp } from '../services/i18n/I18nService';
import { i18nParam } from '../services/i18n/I18nTypes';
import { liquidSwitch } from '../components/ui/LiquidSwitch';

interface MoonlightResolutionRequestPixels {
  width: number;
  height: number;
}

function cloneSettings(settings: MoonlightSettings): MoonlightSettings {
  return JSON.parse(JSON.stringify(settings)) as MoonlightSettings;
}

/** The stored values behind each capsule slider, in option order. */
const MOONLIGHT_PRESET_BITRATES: number[] = [20000, 30000, 50000];
const MOONLIGHT_DECODER_VALUES: MoonlightCodecPreference[] = ['auto', 'h264', 'hevc', 'av1'];
const MOONLIGHT_CONTROL_MODES: MoonlightInputControlMode[] = ['adaptive', 'keyboardMouse', 'trackpad'];
const MOONLIGHT_DISCOVERY_VALUES: string[] = ['manualOrMdns', 'manualOnly', 'none'];
const MOONLIGHT_ADDRESS_FAMILIES: string[] = ['auto', 'ipv4', 'ipv6'];
const MOONLIGHT_METERED_VALUES: string[] = ['ask', 'allow', 'deny'];

/**
 * Moonlight settings. Opened from a host it edits only that host's own values (会话设置跟随主机, plan 2026-12-09 §9.11):
 * shown values are the host's effective ones, and saving writes just what changed. Without a host it edits the account
 * defaults.
 */
@Component
export struct MoonlightSettingsSurface {
  // The host-scope menus report to a session's input owner; this page has none of its own above it.
  @Provide({ allowOverride: 'sessionInputOwner' }) sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @State customWidthText: string = '';
  @State customWidthEditing: boolean = false;
  @State customHeightText: string = '';
  @State customHeightEditing: boolean = false;
  /** The width / height when typing started. A slider drag or a resolution choice ends the typing; so does any other
   * change of the value meanwhile. */
  private customWidthBase: number = 0;
  private customHeightBase: number = 0;
  @Prop embedded: boolean = false;
  @Prop requestedSection: MoonlightSettingsSection = 'video';
  @Prop requestedHostId: string = '';
  @State hostId: string = '';
  @State hostName: string = '';
  /** Host mode: the items this host set on its own, and the rows of 「这台主机的单独设置」. */
  @State scopeOverridden: string[] = [];
  @State scopeEntries: HostScopeSummaryEntry[] = [];
  @State scopeSummaryVisible: boolean = false;
  @State section: MoonlightSettingsSection = 'video';
  @State settings: MoonlightSettings = defaultMoonlightSettings();
  @State dirty: boolean = false;
  @State saveCode: string = '';
  @State dataBusy: boolean = false;
  @State dataStatusCode: string = '';
  @State dataSyncSelected: boolean = false;
  @State dataCloudSchemaReady: boolean = false;
  @State dataLocalRows: number = 0;
  @State dataCacheRows: number = 0;
  @State dataRuntimeStates: number = 0;
  @State dataSecureIdentities: number = 0;
  @State decoderCapabilityRevision: number = 0;
  @State videoCodecDraft: MoonlightCodecPreference = 'auto';
  @State videoResolutionDraft: string = 'host';
  @State videoFpsDraft: number = 60;
  @State videoBitrateDraft: number = 20000;
  @State wifiReceiveLinkSpeedMbps: number = 0;
  @State videoWidthDraft: number = 1920;
  @State videoHeightDraft: number = 1080;
  @State reconnectBudgetSecondsDraft: number = 15.5;
  @State inputControlModeDraft: MoonlightInputControlMode = 'adaptive';
  /** Bumped when a slider choice did not take (no editing lease, a prompt still open), so the pill slides back. */
  @State choiceRevision: number = 0;
  /** Which choice, tab or row the pointer is over / a finger is on ('' for none). */
  @State hoveredKey: string = '';
  @State pressedKey: string = '';
  private decoderCapabilities: MoonlightHardwareDecoderCapabilities =
    probeMoonlightHardwareDecoderCapabilities();
  private readonly service: MoonlightSettingsLocalService =
    new MoonlightSettingsLocalService(CloudStore.getInstance());
  private readonly deletionRuntime: MoonlightDeletionRuntime =
    MoonlightDeletionRuntime.getInstance();
  private savedSettingsCanonical: string = '';
  /** The frame rate the user wants; a decoder with a lower limit only caps it while it is selected. */
  private chosenFps: number = 60;
  private editingLease: AccountSessionLease | null = null;
  private surfaceActive: boolean = false;
  private keyboardTargetPromptVisible: boolean = false;
  /** One 放弃未保存的 Moonlight 设置？ at a time, even when back is pressed twice quickly. */
  private closePromptVisible: boolean = false;
  onClose: () => void = (): void => {};
  onDirtyChanged: (dirty: boolean) => void = (_dirty: boolean): void => {};
  /** Bumped by the routed page's system back gesture; closes like the back button. */
  @Prop @Watch('onCloseRequest') closeRequest: number = 0;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private topSafeHeight(): number {
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  aboutToAppear(): void {
    this.surfaceActive = true;
    hostSessionOverrides(getContext(this) as common.UIAbilityContext);
    if (this.embedded) {
      this.hostId = this.requestedHostId.trim();
      this.section = moonlightSettingsSections().indexOf(this.requestedSection) >= 0 ?
        this.requestedSection : 'video';
    } else {
      const params: Record<string, Object> = router.getParams() as Record<string, Object>;
      const route: MoonlightRouteIdentity = moonlightRouteIdentity(params);
      this.hostId = route.valid ? route.hostId : '';
      const sectionValue: Object | undefined = params['moonlightSettingsSection'];
      if (typeof sectionValue === 'string' &&
          moonlightSettingsSections().indexOf(sectionValue as MoonlightSettingsSection) >= 0) {
        this.section = sectionValue as MoonlightSettingsSection;
      }
    }
    if (this.hostMode()) {
      if (this.sections().indexOf(this.section) < 0) { this.section = 'video'; }
      this.hostName = this.loadHostView().host?.displayName ?? '';
    }
    this.loadCurrentSettings();
    this.refreshWifiReceiveLinkSpeed();
    this.refreshDecoderCapabilities();
    this.refreshDataStatus();
  }

  aboutToDisappear(): void { this.surfaceActive = false; }

  // ---------- 会话设置跟随主机 ----------

  /** Opened from a host: edits this host's own values, never the account defaults. */
  private hostMode(): boolean { return this.hostId !== ''; }

  private sections(): MoonlightSettingsSection[] {
    if (!this.hostMode()) { return moonlightSettingsSections(); }
    const result: MoonlightSettingsSection[] = [];
    for (let i = 0; i < MOONLIGHT_HOST_SCOPE_SECTIONS.length; i++) {
      result.push(MOONLIGHT_HOST_SCOPE_SECTIONS[i] as MoonlightSettingsSection);
    }
    return result;
  }

  private loadHostView(): MoonlightHostLocalView {
    return new MoonlightLocalViewService(CloudStore.getInstance()).loadHost(this.hostId, Date.now());
  }

  private hostStore(): HostSessionOverrideStore {
    return hostSessionOverrides(getContext(this) as common.UIAbilityContext);
  }

  private deviceScope(): HostSessionDeviceScope { return currentHostSessionDeviceScope(); }

  /** The values the page starts from: the account's, with this host's own on top in host mode. */
  private editedSettings(loaded: MoonlightSettings): MoonlightSettings {
    return this.hostMode() ? moonlightSettingsForHost(this.hostId, loaded) : loaded;
  }

  private savedSettings(): MoonlightSettings {
    return JSON.parse(this.savedSettingsCanonical) as MoonlightSettings;
  }

  private refreshHostScope(): void {
    if (!this.hostMode()) { return; }
    const store: HostSessionOverrideStore = this.hostStore();
    this.scopeOverridden = store.overriddenKeys('moonlight', this.hostId, this.deviceScope());
    this.scopeEntries = moonlightHostScopeEntries(store, this.hostId, this.deviceScope(), this.scopeOverridden,
      this.i18nRevision);
  }

  /** The account is still the one this draft was read for. */
  private editingLeaseCurrent(): boolean {
    const store: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = store.currentAccountLease();
    return this.editingLease !== null && lease !== null && accountSessionLeaseEquals(lease, this.editingLease) &&
      store.isLeaseCurrent(lease);
  }

  private dropStaleDraft(): void {
    this.loadCurrentSettings();
    appToast(t('moonlight.moonlightsettingspage.d94afb', undefined, '账号已切换，旧账号的设置草稿已丢弃', this.i18nRevision), AppToastKind.INFO);
  }

  /** Reads the saved values again: only what the user changed here, and not in `taken`, stays from the draft. */
  private rebaseHostDraft(taken: string[]): void {
    const loaded: MoonlightLocalSettingsResult = this.service.load();
    const base: MoonlightSettings = this.editedSettings(loaded.settings);
    const kept: string[] = [];
    moonlightHostSettingChanges(this.savedSettings(), this.settings).forEach(
      (_value: HostSessionValue, key: string): void => {
        if (taken.indexOf(key) < 0) { kept.push(key); }
      });
    const draft: MoonlightSettings = moonlightSettingsTakingKeys(base, this.settings, kept);
    this.chosenFps = draft.video.fps;
    this.savedSettingsCanonical = JSON.stringify(base);
    this.settings = draft;
    this.syncVideoSliderDrafts(draft);
    this.syncInputControlModeDraft(draft);
    this.dirty = moonlightHostSettingChanges(base, draft).size > 0;
    this.onDirtyChanged(this.unsaved());
    this.choiceRevision++;
    this.refreshHostScope();
  }

  /** Saves only what the draft changed, as this host's own values. */
  private saveHost(): void {
    if (!this.editingLeaseCurrent()) { this.dropStaleDraft(); return; }
    if (!this.loadHostView().ok) {
      appToast(t('moonlight.hostscope.host_missing', undefined, '这台主机已不在列表里，设置没有保存', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const failed: string[] = this.writeHostValues(moonlightHostSettingChanges(this.savedSettings(), this.settings));
    this.rebaseHostDraft([]);
    if (failed.length > 0) {
      appToast(t('moonlight.hostscope.save_failed', undefined, '有设置没能保存到这台主机，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    appToast(t('rdp.hostscope.vnc_next_connection', undefined, '已保存到这台主机，下次连接生效', this.i18nRevision), AppToastKind.SUCCESS);
  }

  /** The keys that could not be written. */
  private writeHostValues(values: Map<string, HostSessionValue>): string[] {
    const store: HostSessionOverrideStore = this.hostStore();
    const failed: string[] = [];
    values.forEach((value: HostSessionValue, key: string): void => {
      if (!store.set('moonlight', this.hostId, key, this.deviceScope(), value)) { failed.push(key); }
    });
    return failed;
  }

  /** 恢复跟随全局. */
  private followGlobal(keys: string[]): void {
    if (!this.editingLeaseCurrent()) { this.dropStaleDraft(); return; }
    const store: HostSessionOverrideStore = this.hostStore();
    let ok: boolean = true;
    keys.forEach((key: string): void => {
      if (!store.resetKey('moonlight', this.hostId, key, this.deviceScope())) { ok = false; }
    });
    this.rebaseHostDraft(keys);
    appToast(ok ? (moonlightHostScopeNeedsReconnect(keys) ?
      t('rdp.hostscope.followed_global_next', undefined, '已恢复跟随全局设置，下次连接生效', this.i18nRevision) :
      t('rdp.hostscope.followed_global', undefined, '已恢复跟随全局设置', this.i18nRevision)) :
      t('rdp.hostscope.follow_failed', undefined, '有设置没能恢复跟随全局，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  /** 应用到所有主机: what the page shows for these items becomes the account default. */
  private applyToAllHosts(keys: string[]): void {
    if (!this.editingLeaseCurrent()) { this.dropStaleDraft(); return; }
    const store: HostSessionOverrideStore = this.hostStore();
    const applicable: string[] = moonlightHostScopeApplicable(store, keys);
    if (applicable.length === 0) { return; }
    const drafted: Map<string, HostSessionValue> = new Map<string, HostSessionValue>();
    moonlightHostSettingChanges(this.savedSettings(), this.settings).forEach((value: HostSessionValue, key: string): void => {
      if (applicable.indexOf(key) >= 0) { drafted.set(key, value); }
    });
    let ok: boolean = this.writeHostValues(drafted).length === 0;
    applicable.forEach((key: string): void => {
      if (!store.applyToAll('moonlight', this.hostId, key, this.deviceScope())) { ok = false; }
    });
    this.rebaseHostDraft(applicable);
    appToast(ok ? t('rdp.hostscope.applied_all', undefined, '已设为所有主机的默认设置；单独设置过的主机不受影响', this.i18nRevision) :
      t('rdp.hostscope.apply_failed', undefined, '有设置没能应用到所有主机，请重试', this.i18nRevision),
      ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
  }

  private canApplyAll(keys: string[]): boolean {
    return moonlightHostScopeApplicable(this.hostStore(), keys).length > 0;
  }

  private sectionOwn(): string[] {
    return moonlightHostScopeOwn(moonlightHostScopeSectionKeys(this.section), this.scopeOverridden);
  }

  /** The dot after a label; nothing on the account settings page. */
  @Builder private scopeDot(key: string) {
    if (this.hostMode() && key !== '') {
      HostScopeDot({
        visible: this.scopeOverridden.indexOf(key) >= 0, canApplyAll: this.canApplyAll([key]),
        dark: this.theme === 'dark', accentColor: this.accentColor, menuOwnerId: 'MoonlightSettings:' + key,
        onApplyAll: (): void => { this.applyToAllHosts([key]); },
        onFollowGlobal: (): void => { this.followGlobal([key]); }
      })
    }
  }

  /** The section's 「本机单独 N 项」 capsule and the way to 「这台主机的单独设置」. */
  @Builder private hostScopeHeader() {
    Column({ space: AppSpace.sm }) {
      HostScopeGroupHeader({
        title: moonlightSettingsSectionLabel(this.section),
        count: this.sectionOwn().length,
        canApplyAll: this.canApplyAll(this.sectionOwn()),
        dark: this.theme === 'dark', accentColor: this.accentColor,
        menuOwnerId: 'MoonlightSettings:section',
        onApplyAll: (): void => { this.applyToAllHosts(this.sectionOwn()); },
        onFollowGlobal: (): void => { this.followGlobal(this.sectionOwn()); },
        onOpenSummary: (): void => { this.scopeSummaryVisible = true; }
      })
      if (this.scopeOverridden.length > 0) {
        Row() {
          Text(t('common.host_scope.summary.title', undefined, '这台主机的单独设置', this.i18nRevision))
            .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).layoutWeight(1)
            .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
          Text(this.scopeOverridden.length.toString()).fontSize(AppType.footnote.size)
            .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text))
          SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconXs).margin({ left: AppSpace.xs })
            .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text)]).accessibilityLevel('no')
        }
        .width('100%').height(AppSize.minTouchTarget).padding({ left: AppSpace.lg, right: AppSpace.lg })
        .borderRadius(AppRadius.lg).backgroundColor(this.stateFill('host-scope', this.pal().primarySoft))
        .alignItems(VerticalAlign.Center)
        .focusable(true).focusBox(this.focusRing())
        .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((isHover: boolean): void => { this.hover('host-scope', isHover); })
        .onTouch((event: TouchEvent): void => { this.touch('host-scope', event); })
        .onClick((): void => { this.scopeSummaryVisible = true; })
      }
    }.width('100%').margin({ bottom: AppSpace.md })
  }

  @Builder private hostScopeSummary() {
    Column() {
      HostScopeSummarySheet({
        hostName: this.hostName, entries: this.scopeEntries, dark: this.theme === 'dark', accentColor: this.accentColor,
        onFollowGlobal: (key: string): void => { this.followGlobal([key]); },
        onApplyAll: (key: string): void => { this.applyToAllHosts([key]); },
        onFollowGlobalAll: (): void => { this.followGlobal(this.scopeOverridden.slice()); }
      })
    }.width('100%').constraintSize({ maxWidth: 820 }).height(0).layoutWeight(1)
  }

  /** The host's sections in a sheet: the account page opens one section at a time, a host edits them all here. */
  @Builder private sectionTabs() {
    Scroll() {
      Row({ space: AppSpace.sm }) {
        ForEach(this.sections(), (item: MoonlightSettingsSection): void => {
          this.categoryButton(item)
        }, (item: MoonlightSettingsSection): string => item)
      }
    }.width('100%').height(AppSize.minTouchTarget + AppSpace.sm).scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .padding({ left: this.embedded ? AppSpace.sheetPadding : AppSpace.xl,
        right: this.embedded ? AppSpace.sheetPadding : AppSpace.xl })
  }

  private hostTitle(): string {
    return t('moonlight.hostscope.page_title', undefined, '这台主机的 Moonlight 设置', this.i18nRevision);
  }

  private hostSubtitle(): string {
    return this.hostName === '' ?
      t('moonlight.hostscope.page_subtitle_plain', undefined, '修改只影响这台主机', this.i18nRevision) :
      t('moonlight.hostscope.page_subtitle', [i18nParam('host', this.hostName)], '「{host}」· 修改只影响这台主机', this.i18nRevision);
  }

  private refreshWifiReceiveLinkSpeed(): void {
    try {
      const linkedInfo: wifiManager.WifiLinkedInfo = wifiManager.getLinkedInfoSync();
      this.wifiReceiveLinkSpeedMbps = moonlightWifiReceiveLinkSpeedMbps(
        linkedInfo.linkSpeed, linkedInfo.rxLinkSpeed);
    } catch (_) {
      this.wifiReceiveLinkSpeedMbps = 0;
    }
  }

  private loadCurrentSettings(): void {
    this.customWidthEditing = false;
    this.customHeightEditing = false;
    const store: CloudStore = CloudStore.getInstance();
    const before: AccountSessionLease | null = store.currentAccountLease();
    const loaded: MoonlightLocalSettingsResult = this.service.load();
    const after: AccountSessionLease | null = store.currentAccountLease();
    if (before === null || after === null ||
        !accountSessionLeaseEquals(before, after) || !store.isLeaseCurrent(after)) {
      this.editingLease = null;
      this.settings = defaultMoonlightSettings();
      this.syncVideoSliderDrafts(this.settings);
      this.syncInputControlModeDraft(this.settings);
      this.savedSettingsCanonical = JSON.stringify(this.settings);
      this.saveCode = 'account_changed';
      this.dirty = false;
      this.onDirtyChanged(false);
      return;
    }
    this.editingLease = cloneAccountSessionLease(after);
    const edited: MoonlightSettings = this.editedSettings(loaded.settings);
    this.settings = edited;
    this.syncVideoSliderDrafts(edited);
    this.syncInputControlModeDraft(edited);
    this.savedSettingsCanonical = JSON.stringify(edited);
    this.chosenFps = edited.video.fps;
    this.refreshHostScope();
    this.saveCode = loaded.ok ? '' : loaded.code;
    this.dirty = false;
    this.onDirtyChanged(false);
  }

  private update(change: (next: MoonlightSettings) => void): void {
    if (this.editingLease === null) {
      this.saveCode = 'account_changed';
      return;
    }
    const next: MoonlightSettings = cloneSettings(this.settings);
    change(next);
    this.settings = next;
    this.syncVideoSliderDrafts(next);
    this.syncInputControlModeDraft(next);
    this.dirty = this.hostMode() ? moonlightHostSettingChanges(this.savedSettings(), next).size > 0 :
      JSON.stringify(next) !== this.savedSettingsCanonical;
    this.onDirtyChanged(this.unsaved());
    this.saveCode = '';
  }

  private syncVideoSliderDrafts(settings: MoonlightSettings): void {
    this.videoCodecDraft = settings.video.codecPreference;
    this.videoResolutionDraft = settings.video.adaptiveResolution === 'host' ? 'host' :
      settings.video.adaptiveResolution === 'device' ? 'device' : settings.video.resolutionMode;
    this.videoFpsDraft = settings.video.fps;
    this.videoBitrateDraft = settings.video.bitrateKbps;
    this.videoWidthDraft = settings.video.customWidth;
    this.videoHeightDraft = settings.video.customHeight;
    this.reconnectBudgetSecondsDraft = settings.network.reconnectBudgetMs / 1000;
  }

  private syncInputControlModeDraft(settings: MoonlightSettings): void {
    this.inputControlModeDraft = moonlightInputControlMode(
      settings.input.controlMode, settings.input.touchMode);
  }

  private commitInputControlMode(value: MoonlightInputControlMode,
    keyboardTarget?: MoonlightKeyboardTarget): void {
    // update() refreshes the draft only when the change takes (no editing lease → refused, the slider slides back).
    this.update((next: MoonlightSettings): void => {
      next.input.controlMode = value;
      if (keyboardTarget !== undefined) { next.input.keyboardTarget = keyboardTarget; }
      // New product modes use the relative-pointer lane. Keep the old
      // low-level field bounded for older clients and cloud records.
      next.input.touchMode = 'absoluteMouse';
    });
  }

  private selectInputControlMode(value: MoonlightInputControlMode): void {
    if (value !== 'keyboardMouse') {
      this.commitInputControlMode(value);
      return;
    }
    this.promptKeyboardTargetForKeyboardMouse();
  }

  private promptKeyboardTargetForKeyboardMouse(): void {
    if (this.keyboardTargetPromptVisible || !this.surfaceActive) { return; }
    this.keyboardTargetPromptVisible = true;
    void appChoose(t('moonlight.moonlightsettingspage.b87b5c', undefined, '选择远端键盘类型', this.i18nRevision),
      t('moonlight.moonlightsettingspage.1c1752', undefined, 'Moonlight 会按远端系统映射实体键盘。\n\nWindows：', this.i18nRevision) +
        remoteKeyboardLayoutDescription(RemoteKeyboardLayout.WINDOWS) + '\n\nmacOS：' +
        remoteKeyboardLayoutDescription(RemoteKeyboardLayout.MACOS),
      [{ label: 'Windows', primary: true }, { label: 'macOS', primary: true }]
    ).then((index: number): void => {
      this.keyboardTargetPromptVisible = false;
      // Dismissed (-1): the mode stays as it was, as before.
      if (!this.surfaceActive || index < 0) { return; }
      this.commitInputControlMode('keyboardMouse', index === 1 ? 'macos' : 'windows');
    });
  }

  private setVideoFps(value: number): void {
    const fps: number = Math.max(30, Math.min(this.maximumVideoFps(), Math.round(value)));
    this.chosenFps = fps;
    this.videoFpsDraft = fps;
    this.update((next: MoonlightSettings): void => { next.video.fps = fps; });
  }

  private setVideoBitrate(value: number): void {
    const bitrate: number = Math.max(1000, Math.min(200000, Math.round(value / 1000) * 1000));
    this.videoBitrateDraft = bitrate;
    this.update((next: MoonlightSettings): void => { next.video.bitrateKbps = bitrate; });
  }

  private clampVideoWidth(value: number): number {
    return Math.max(320, Math.min(7680, Math.round(value / 2) * 2));
  }

  private clampVideoHeight(value: number): number {
    return Math.max(240, Math.min(4320, Math.round(value / 2) * 2));
  }

  private setVideoWidth(value: number): void {
    const width: number = this.clampVideoWidth(value);
    this.videoWidthDraft = width;
    this.update((next: MoonlightSettings): void => { next.video.customWidth = width; });
  }

  private setVideoHeight(value: number): void {
    const height: number = this.clampVideoHeight(value);
    this.videoHeightDraft = height;
    this.update((next: MoonlightSettings): void => { next.video.customHeight = height; });
  }

  private setReconnectBudgetSeconds(value: number): void {
    const seconds: number = Math.max(0, Math.min(120, Math.round(value * 2) / 2));
    this.reconnectBudgetSecondsDraft = seconds;
    this.update((next: MoonlightSettings): void => {
      next.network.reconnectBudgetMs = Math.round(seconds * 1000);
    });
  }

  private refreshDecoderCapabilities(): void {
    this.decoderCapabilities = probeMoonlightHardwareDecoderCapabilities(true);
    this.decoderCapabilityRevision++;
  }

  private selectedDecoderCapability(): MoonlightHardwareDecoderCapability {
    // Reading the revision makes an in-place native capability refresh visible
    // to the reactive builder even though the detailed snapshot stays private.
    const revision: number = this.decoderCapabilityRevision;
    if (revision < 0) { return this.decoderCapabilities.h264; }
    return moonlightDecoderCapability(this.decoderCapabilities,
      this.videoCodecDraft);
  }

  private selectVideoCodec(value: MoonlightCodecPreference): void {
    // The draft follows update(); a refused change leaves it, so the slider slides back.
    // Back on the saved decoder, an unchanged frame rate is the saved one again.
    const saved: MoonlightSettings = this.savedSettings();
    const fps: number = value === saved.video.codecPreference && this.chosenFps === saved.video.fps ? saved.video.fps :
      Math.min(this.chosenFps, this.maximumVideoFpsFor(value));
    this.update((next: MoonlightSettings): void => {
      next.video.codecPreference = value;
      next.video.fps = fps;
    });
  }

  private adaptiveResolution(): string {
    if (this.settings.video.adaptiveResolution !== undefined) {
      return this.settings.video.adaptiveResolution;
    }
    return this.settings.video.resolutionMode === 'host' ? 'host' : 'off';
  }

  private selectResolution(value: string): void {
    if (this.hostMode() && this.restoreResolution(value)) { return; }
    this.customWidthEditing = false;
    this.customHeightEditing = false;
    this.videoResolutionDraft = value;
    this.update((next: MoonlightSettings): void => {
      if (value === 'host') {
        next.video.resolutionMode = 'host';
        next.video.adaptiveResolution = 'host';
        const capability: MoonlightHardwareDecoderCapability =
          moonlightDecoderCapability(this.decoderCapabilities, next.video.codecPreference);
        if (capability.maxWidth >= 3840 && capability.maxHeight >= 2160) {
          next.video.customWidth = 3840; next.video.customHeight = 2160;
        } else if (capability.maxWidth >= 2560 && capability.maxHeight >= 1440) {
          next.video.customWidth = 2560; next.video.customHeight = 1440;
        } else if (capability.maxWidth >= 1920 && capability.maxHeight >= 1080) {
          next.video.customWidth = 1920; next.video.customHeight = 1080;
        } else {
          next.video.customWidth = 1280; next.video.customHeight = 720;
        }
        return;
      }
      if (value === 'device') {
        next.video.resolutionMode = 'custom';
        next.video.adaptiveResolution = 'device';
        try {
          const current: display.Display = display.getDefaultDisplaySync();
          next.video.customWidth = Math.floor(Math.max(current.width, current.height) / 2) * 2;
          next.video.customHeight = Math.floor(Math.min(current.width, current.height) / 2) * 2;
        } catch (_error) {
          next.video.customWidth = 1920;
          next.video.customHeight = 1080;
        }
        return;
      }
      next.video.adaptiveResolution = 'off';
      next.video.resolutionMode = value as MoonlightResolutionMode;
    });
  }

  /** The choice the page shows for these settings. */
  private resolutionChoice(settings: MoonlightSettings): string {
    const resolution: MoonlightHostResolution | null = parseMoonlightResolution(encodeMoonlightResolution(settings));
    if (resolution === null) { return settings.video.resolutionMode; }
    return resolution.adaptive === 'off' ? resolution.mode : resolution.adaptive;
  }

  /**
   * Host page: tapping the choice already shown changes nothing, and going back to the saved choice brings its sizes
   * back, so a detour does not become this host's own value. False when it is a new choice.
   */
  private restoreResolution(value: string): boolean {
    if (this.resolutionChoice(this.settings) === value) { return true; }
    const saved: MoonlightSettings = this.savedSettings();
    if (this.resolutionChoice(saved) !== value) { return false; }
    this.customWidthEditing = false;
    this.customHeightEditing = false;
    this.update((next: MoonlightSettings): void => {
      next.video.resolutionMode = saved.video.resolutionMode;
      next.video.adaptiveResolution = saved.video.adaptiveResolution;
      next.video.customWidth = saved.video.customWidth;
      next.video.customHeight = saved.video.customHeight;
    });
    return true;
  }

  private resolutionAvailable(width: number, height: number): boolean {
    const capability: MoonlightHardwareDecoderCapability = this.selectedDecoderCapability();
    if (!capability.available) { return false; }
    return (capability.maxWidth <= 0 || width <= capability.maxWidth) &&
      (capability.maxHeight <= 0 || height <= capability.maxHeight);
  }

  private maximumVideoFps(): number {
    const maximum: number = this.selectedDecoderCapability().maxFps;
    return Math.max(30, Math.min(240, maximum >= 30 ? maximum : 60));
  }

  private maximumVideoFpsFor(codec: MoonlightCodecPreference): number {
    const maximum: number = moonlightDecoderCapability(this.decoderCapabilities, codec).maxFps;
    return Math.max(30, Math.min(240, maximum >= 30 ? maximum : 60));
  }

  private decoderCapabilityDetail(): string {
    const capability: MoonlightHardwareDecoderCapability = this.selectedDecoderCapability();
    if (!capability.available) { return t('moonlight.moonlightsettingspage.519c00', undefined, '当前选择没有可用的硬件解码器', this.i18nRevision); }
    const size: string = capability.maxWidth > 0 && capability.maxHeight > 0 ?
      capability.maxWidth.toString() + '×' + capability.maxHeight.toString() : t('moonlight.moonlightsettingspage.5fcf8d', undefined, '分辨率由系统决定', this.i18nRevision);
    const fps: string = capability.maxFps > 0 ? capability.maxFps.toString() + ' FPS' : t('moonlight.moonlightsettingspage.7ae340', undefined, '帧率由系统决定', this.i18nRevision);
    const implementation: string = capability.name.trim() === '' ? t('moonlight.moonlightsettingspage.99fb6e', undefined, '鸿蒙硬件解码器', this.i18nRevision) : capability.name;
    return implementation + ' · ' + size + ' · ' + fps +
      (capability.lowLatency ? t('moonlight.moonlightsettingspage.19c5de', undefined, ' · 硬件低延迟', this.i18nRevision) : '');
  }

  private selectedDecoderLabel(): string {
    if (this.videoCodecDraft === 'hevc') { return 'H.265 / HEVC'; }
    if (this.videoCodecDraft === 'av1') { return 'AV1'; }
    if (this.videoCodecDraft === 'h264') { return 'H.264'; }
    return t('moonlight.moonlightsettingspage.fe40bf', undefined, '自动 / H.264', this.i18nRevision);
  }

  private save(): void {
    this.commitCustomSize(true);
    this.commitCustomSize(false);
    const editingLease: AccountSessionLease | null = this.editingLease;
    if (editingLease === null) {
      this.loadCurrentSettings();
      appToast(t('moonlight.moonlightsettingspage.e6556f', undefined, '账号状态已变化，请重新确认设置后再保存', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    if (this.hostMode()) {
      this.saveHost();
      return;
    }
    let saved: MoonlightLocalSettingsResult;
    try {
      saved = this.service.save(this.settings, Date.now(), editingLease);
    } catch (_error) {
      this.saveCode = 'local_save_exception';
      appToast(t('moonlight.moonlightsettingspage.789a3b', undefined, 'Moonlight 本地设置保存失败，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (saved.code === 'stale_account') {
      this.loadCurrentSettings();
      appToast(t('moonlight.moonlightsettingspage.d94afb', undefined, '账号已切换，旧账号的设置草稿已丢弃', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    this.saveCode = saved.code;
    if (saved.localCommitted) {
      this.savedSettingsCanonical = JSON.stringify(this.settings);
      this.dirty = false;
      this.onDirtyChanged(false);
      if (saved.ok) {
        appToast(t('moonlight.moonlightsettingspage.8f76d5', undefined, 'Moonlight 设置已保存到当前账号本地', this.i18nRevision), AppToastKind.SUCCESS);
      } else {
        appToast(t('moonlight.moonlightsettingspage.6b4548', undefined, '设置已写入本机，正在确认', this.i18nRevision), AppToastKind.INFO);
      }
    } else {
      appToast(t('moonlight.moonlightsettingspage.425bce', undefined, '本地设置保存失败：', this.i18nRevision) + saved.code, AppToastKind.ERROR);
    }
  }

  private refreshDataStatus(): void {
    const store: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = this.deletionRuntime.currentLease();
    this.dataCloudSchemaReady = store.moonlightCloudSchemaReady();
    if (lease === null || !this.deletionRuntime.isLeaseCurrent(lease)) {
      this.dataStatusCode = 'account_changed';
      this.dataSyncSelected = false;
      this.dataLocalRows = 0;
      this.dataCacheRows = 0;
      this.dataRuntimeStates = 0;
      this.dataSecureIdentities = 0;
      return;
    }
    const selection: MoonlightDeletionSelectionSnapshot | null =
      store.selectionSnapshot(lease);
    this.dataSyncSelected = selection !== null &&
      selection.physicalSelected;
    const preview: MoonlightDeletionPreview = this.deletionRuntime.preview(
      lease, 'delete_local_data');
    this.dataStatusCode = preview.code === 'ok' || preview.code === 'unchanged' ?
      '' : preview.code;
    if (this.dataStatusCode === '') {
      this.dataLocalRows = preview.impact.localRowsRemoved;
      this.dataCacheRows = preview.impact.cacheRowsRemoved;
      this.dataRuntimeStates = preview.impact.localRuntimeStatesRemoved;
      this.dataSecureIdentities = preview.impact.secureIdentitiesRemoved;
    } else {
      this.dataLocalRows = 0;
      this.dataCacheRows = 0;
      this.dataRuntimeStates = 0;
      this.dataSecureIdentities = 0;
    }
  }

  private dataCommandTitle(command: MoonlightDeletionCommandType): string {
    if (command === 'cancel_sync') { return t('moonlight.moonlightsettingspage.a11942', undefined, '停止此设备的 Moonlight 云同步？', this.i18nRevision); }
    if (command === 'delete_cloud_data') { return t('moonlight.moonlightsettingspage.bf2ca4', undefined, '删除 Moonlight 云端数据？', this.i18nRevision); }
    return t('moonlight.moonlightsettingspage.b4ffb8', undefined, '删除此设备的 Moonlight 本地数据？', this.i18nRevision);
  }

  private dataCommandMessage(command: MoonlightDeletionCommandType,
    preview: MoonlightDeletionPreview): string {
    if (command === 'cancel_sync') {
      return t('moonlight.moonlightsettingspage.91f342', undefined, '只停止此设备未来对 Moonlight 云端数据的上传和下载。', this.i18nRevision) +
        t('moonlight.moonlightsettingspage.ef1e55', undefined, '本机与云端现有数据都不会删除，其他协议的云同步不受影响。', this.i18nRevision);
    }
    if (command === 'delete_cloud_data') {
      return t('moonlight.moonlightsettingspage.9e461c', undefined, '将先下载并核对当前账号的 Moonlight 云端数据，再为可跨设备的设置、主机与配置写入删除标记。', this.i18nRevision) +
        t('moonlight.moonlightsettingspage.8fd361', undefined, '本机数据、配对信任、证书和客户端私钥全部保留；删除完成后会自动停止 Moonlight 同步。', this.i18nRevision);
    }
    const stopSync: string = preview.impact.selectionChanged ?
      t('moonlight.moonlightsettingspage.ac2fcd', undefined, '为防止云端副本立即同步回来，将先停止此设备的 Moonlight 云同步。', this.i18nRevision) : '';
    return stopSync + t('moonlight.moonlightsettingspage.0d85db', undefined, '将删除当前账号在此设备上的 ', this.i18nRevision) +
      tp('moonlight.account_delete_record_count', preview.impact.localRowsRemoved, undefined, '{count} 条记录、', this.i18nRevision) +
      tp('moonlight.account_delete_cache_count', preview.impact.cacheRowsRemoved, undefined, '{count} 条目录缓存和 ', this.i18nRevision) +
      tp('moonlight.account_delete_recovery_count', preview.impact.localRuntimeStatesRemoved, undefined, '{count} 条恢复状态，并清理本机安全身份。', this.i18nRevision) +
      t('moonlight.moonlightsettingspage.a50d9d', undefined, '云端公开数据会保留；再次启用同步前请确认希望从云端恢复还是重新建立本机数据。', this.i18nRevision);
  }

  private requestDataCommand(command: MoonlightDeletionCommandType): void {
    if (this.dataBusy) { return; }
    if (this.unsaved()) {
      appToast(t('moonlight.moonlightsettingspage.fd759b', undefined, '请先保存或放弃当前设置草稿，再管理数据', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const lease: AccountSessionLease | null = this.deletionRuntime.currentLease();
    if (lease === null || !this.deletionRuntime.isLeaseCurrent(lease)) {
      this.refreshDataStatus();
      appToast(t('moonlight.moonlighthostdetailpage.b0425f', undefined, '账号数据已切换，请重试', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const preview: MoonlightDeletionPreview =
      this.deletionRuntime.preview(lease, command);
    if (preview.code === 'unchanged') {
      appToast(command === 'cancel_sync' ? t('moonlight.moonlightsettingspage.5e29c5', undefined, '此设备尚未启用 Moonlight 云同步', this.i18nRevision) : t('moonlight.moonlightsettingspage.caf65c', undefined, '没有可删除的数据', this.i18nRevision), AppToastKind.INFO);
      this.refreshDataStatus();
      return;
    }
    if (preview.code !== 'ok') {
      appToast(preview.code === 'cloud_unavailable' ?
        t('moonlight.moonlightsettingspage.6a0955', undefined, 'Moonlight 云端数据尚未就绪，暂不能安全删除云端数据', this.i18nRevision) :
        t('moonlight.moonlightsettingspage.8335d8', undefined, '无法生成安全的数据影响预览，请刷新后重试', this.i18nRevision), AppToastKind.ERROR);
      this.refreshDataStatus();
      return;
    }
    // Cancel, back and tapping outside all resolve false.
    void appConfirm({
      title: this.dataCommandTitle(command),
      message: this.dataCommandMessage(command, preview),
      confirmLabel: command === 'cancel_sync' ? t('moonlight.moonlightsettingspage.839a27', undefined, '停止同步', this.i18nRevision) : t('moonlight.moonlightsettingspage.3c06ab', undefined, '确认删除', this.i18nRevision),
      destructive: command !== 'cancel_sync'
    }).then((confirmed: boolean): void => {
      if (confirmed) {
        void this.executeDataCommand(lease, preview);
      }
    });
  }

  private async executeDataCommand(lease: AccountSessionLease,
    preview: MoonlightDeletionPreview): Promise<void> {
    if (this.dataBusy || !this.surfaceActive) { return; }
    this.dataBusy = true;
    let result: MoonlightDeletionCommandResult;
    try {
      result = await this.deletionRuntime.execute(lease, preview);
    } catch (_error) {
      if (this.surfaceActive) {
        this.refreshDataStatus();
        appToast(t('moonlight.moonlightsettingspage.dff786', undefined, 'Moonlight 数据操作异常中止，未确认的数据保持不变', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    } finally {
      this.dataBusy = false;
    }
    if (!this.surfaceActive) { return; }
    if (preview.command === 'delete_local_data' && result.localCommitted) {
      // Never retain a stale in-memory settings draft after its backing row
      // has been removed. A secure-identity retry still starts from defaults.
      this.loadCurrentSettings();
    }
    this.refreshDataStatus();
    if (!result.ok) {
      let message: string = t('moonlight.moonlightsettingspage.f5ffa5', undefined, '操作未完成，未确认的数据保持不变，请刷新后重试', this.i18nRevision);
      if (result.code === 'stale_preview') {
        message = t('moonlight.moonlightsettingspage.b61f14', undefined, '数据在确认期间发生变化，已停止操作，请重新确认', this.i18nRevision);
      } else if (result.code === 'selection_failed') {
        message = t('moonlight.moonlightsettingspage.3927ee', undefined, '未能完整停止 Moonlight 同步，因此没有删除本地数据', this.i18nRevision);
      } else if (result.code === 'identity_delete_failed' &&
          result.localCommitted) {
        message = t('moonlight.moonlightsettingspage.ea0f56', undefined, '本地记录已删除，但安全身份清理未完成；请再次执行「删除 Moonlight 本地数据」重试', this.i18nRevision);
      } else if (result.code === 'cloud_unavailable') {
        message = t('moonlight.moonlightsettingspage.c528d5', undefined, '云端状态无法核对，没有执行删除', this.i18nRevision);
      }
      appToast(message, AppToastKind.ERROR);
      return;
    }
    let message: string = t('moonlight.moonlightsettingspage.65a163', undefined, 'Moonlight 数据操作已完成', this.i18nRevision);
    if (preview.command === 'cancel_sync') {
      message = t('moonlight.moonlightsettingspage.2f3ea3', undefined, '已停止此设备的 Moonlight 云同步，现有数据均保留', this.i18nRevision);
    } else if (preview.command === 'delete_cloud_data') {
      message = result.code === 'pending_cloud' ?
        t('moonlight.moonlightsettingspage.a99e48', undefined, '云端删除标记正在上传；本机数据保留，完成前不会重新启用同步', this.i18nRevision) :
        t('moonlight.moonlightsettingspage.3c46d6', undefined, 'Moonlight 云端数据已删除，本机数据保留', this.i18nRevision);
    } else {
      message = t('moonlight.moonlightsettingspage.8885d4', undefined, '此设备的 Moonlight 本地数据和安全身份已删除；云端副本保留', this.i18nRevision);
    }
    appToast(message, AppToastKind.SUCCESS);
  }

  private onCloseRequest(): void {
    if (this.closeRequest > 0) { this.close(); }
  }

  private close(): void {
    if (this.scopeSummaryVisible) {
      this.scopeSummaryVisible = false;
      return;
    }
    this.commitCustomSize(true);
    this.commitCustomSize(false);
    if (this.embedded) {
      this.onClose();
      return;
    }
    if (!this.unsaved()) { router.back(); return; }
    if (this.closePromptVisible) { return; }
    this.closePromptVisible = true;
    // 继续编辑, back and tapping outside all resolve false and keep the draft.
    void appConfirm({
      title: t('moonlight.moonlighthostdetailpage.51b133', undefined, '放弃未保存的 Moonlight 设置？', this.i18nRevision),
      message: t('moonlight.moonlightsettingspage.58898f', undefined, '当前修改只在本页草稿中，尚未写入本地记录。', this.i18nRevision),
      cancelLabel: t('moonlight.moonlighthostdetailpage.3a481b', undefined, '继续编辑', this.i18nRevision),
      confirmLabel: t('moonlight.moonlighthostdetailpage.1cead0', undefined, '放弃修改', this.i18nRevision),
      destructive: true
    }).then((discard: boolean): void => {
      this.closePromptVisible = false;
      if (discard) { router.back(); }
    });
  }

  private focusRing(inset: boolean = false): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(inset ? -AppStroke.focus : AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** A base fill with the pointer or press overlay laid over it, so a chosen option still looks chosen. */
  private stateFill(key: string, base: string): string {
    if (this.pressedKey === key) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoveredKey === key) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  private hover(key: string, isHover: boolean): void {
    if (isHover) { this.hoveredKey = key; } else if (this.hoveredKey === key) { this.hoveredKey = ''; }
  }

  private touch(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressedKey = key; }
    if ((event.type === TouchType.Up || event.type === TouchType.Cancel) && this.pressedKey === key) {
      this.pressedKey = '';
    }
  }

  @Builder private unsavedPill() {
    Text(t('moonlight.moonlightsettingspage.4123f1', undefined, '未保存', this.i18nRevision)).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.pal().editColor)
      .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
      .backgroundColor(appUiTint(this.pal().editColor, '1F')).borderRadius(AppRadius.full)
      .margin({ right: AppSpace.md })
      .transition(AppMotion.fadeTransition())
  }

  @Builder private busyLabel() {
    Row({ space: AppSpace.xs }) {
      LoadingProgress().width(AppSize.iconSm).height(AppSize.iconSm).color(this.pal().text2)
        .accessibilityLevel('no')
      Text(t('moonlight.moonlightsettingspage.fcb979', undefined, '正在处理…', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2)
    }.margin({ right: AppSpace.md })
  }

  @Builder private header() {
    if (this.embedded) {
      Row() {
        MoonlightBrandIcon({ iconSize: AppSize.iconLg, tint: appUiAccentInk(this.accentColor, this.pal().text) })
        Column({ space: AppSpace.xs }) {
          Text(this.hostMode() ? this.hostTitle() : moonlightSettingsSectionLabel(this.section)).fontSize(AppType.title3.size)
            .lineHeight(AppType.title3.lineHeight).fontWeight(AppWeight.bold).fontColor(this.pal().text)
            .fontFamily(AppTheme.fontFamily)
          Text(this.hostMode() ? this.hostSubtitle() : this.section === 'data' ? t('moonlight.moonlightsettingspage.906fb2', undefined, 'Moonlight · 当前账号数据', this.i18nRevision) :
            t('moonlight.moonlightsettingspage.c0248b', undefined, '修改立即预览，保存后用于下一次连接', this.i18nRevision)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg })
        if (this.unsaved()) {
          this.unsavedPill()
        } else if (this.dataBusy) {
          this.busyLabel()
        }
        AppIconButton({ symbol: this.scopeSummaryVisible ? $r('sys.symbol.chevron_left') : $r('sys.symbol.xmark'),
          label: this.scopeSummaryVisible ? t('moonlight.moonlightappcatalogpage.11d024', undefined, '返回', this.i18nRevision) :
            t('moonlight.moonlightsettingspage.f1bf42', undefined, '关闭 Moonlight 设置', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.close(); } })
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.xl,
        bottom: AppSpace.lg })
    } else {
      Row() {
        AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: t('moonlight.moonlightappcatalogpage.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.close(); } })
        MoonlightBrandIcon({ iconSize: AppSize.iconXl - 2, tint: appUiAccentInk(this.accentColor, this.pal().text) }).margin({ left: AppSpace.lg })
        Column({ space: AppSpace.xxs }) {
          Text(this.hostMode() ? this.hostTitle() : t('moonlight.moonlightappcatalogpage.e959f7', undefined, 'Moonlight 设置', this.i18nRevision)).fontSize(AppType.title2.size).lineHeight(AppType.title2.lineHeight)
            .fontWeight(AppWeight.bold).fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
          Text(this.hostMode() ? this.hostSubtitle() : t('moonlight.moonlightsettingspage.d3ab3a', undefined, '当前账号全局默认 · 安全身份始终仅限本机', this.i18nRevision)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md })
        if (this.unsaved()) {
          this.unsavedPill()
        }
        if (this.section !== 'data') {
          AppButton({ label: t('moonlight.moonlighthostaddflow.fadf24', undefined, '保存', this.i18nRevision), kind: AppButtonKind.PRIMARY, a11yLabel: t('moonlight.moonlightsettingspage.2568f2', undefined, '保存 Moonlight 设置', this.i18nRevision),
            isEnabled: this.unsaved() && this.editingLease !== null,
            onTap: (): void => { this.save(); } })
        } else if (this.dataBusy) {
          this.busyLabel()
        }
      }.width('100%').padding({
        left: AppSpace.xl, right: AppSpace.xl, top: this.topSafeHeight() + AppSpace.md, bottom: AppSpace.md
      })
    }
  }

  private categoryWide(): boolean {
    // A sheet lists a host's sections in one scrolling row, whatever its width.
    return !this.embedded && this.breakpoint === 'xl';
  }

  private selectSection(section: MoonlightSettingsSection): void {
    this.section = section;
    this.scopeSummaryVisible = false;
    if (section === 'data') { this.refreshDataStatus(); }
  }

  @Builder private categoryButton(section: MoonlightSettingsSection) {
    Row() {
      Text(moonlightSettingsSectionLabel(section)).fontSize(AppType.footnote.size)
        .fontWeight(this.section === section ? AppWeight.bold : AppWeight.medium)
        .fontColor(this.section === section ? appUiAccentTextOnSurface(this.accentColor, this.pal().text) :
          this.pal().text2)
        .maxFontScale(AppType.denseMaxFontScale).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1).textAlign(TextAlign.Start)
    }
    .width(this.categoryWide() ? '100%' : 118).height(AppSize.minTouchTarget)
    .padding({ left: AppSpace.lg, right: AppSpace.lg }).borderRadius(AppRadius.lg)
    .backgroundColor(this.stateFill('section:' + section,
      this.section === section ? this.pal().primarySoft : this.pal().surface))
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityText(moonlightSettingsSectionLabel(section))
    .accessibilityChecked(this.section === section).accessibilitySelected(this.section === section)
    .onHover((isHover: boolean): void => { this.hover('section:' + section, isHover); })
    .onTouch((event: TouchEvent): void => { this.touch('section:' + section, event); })
    .onClick((): void => { this.selectSection(section); })
  }

  @Builder private sectionHeader(title: string, detail: string) {
    Column({ space: AppSpace.xs }) {
      if (!this.embedded) {
        Text(title).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight).fontWeight(AppWeight.bold)
          .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
      }
      Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(AppTheme.fontFamily)
        .lineHeight(AppType.caption.lineHeight)
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: this.embedded ? AppSpace.md : AppSpace.lg })
  }

  @Builder private cardTitle(title: string, subtitle: string = '', scopeKey: string = '') {
    Column({ space: AppSpace.xxs }) {
      Row() {
        Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.bold)
          .fontColor(this.pal().text)
        this.scopeDot(scopeKey)
      }.alignItems(VerticalAlign.Center)
      if (subtitle !== '') {
        Text(subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
      }
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: AppSpace.md })
  }

  /** A small caption above a row of choices. */
  @Builder private choiceLabel(text: string, top: number = 0, scopeKey: string = '') {
    Row() {
      Text(text).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
      this.scopeDot(scopeKey)
    }.width('100%').alignItems(VerticalAlign.Center).margin({ top: top, bottom: AppSpace.md })
  }

  private resolutionPreview(): string {
    const request: MoonlightResolutionRequestPixels = this.effectiveResolutionRequest();
    if (this.adaptiveResolution() === 'device') {
      return t('moonlight.moonlightsettingspage.12521f', undefined, '本机 ', this.i18nRevision) + request.width.toString() + '×' + request.height.toString();
    }
    if (this.adaptiveResolution() === 'host') {
      return t('moonlight.moonlightsettingspage.eba1e9', undefined, '远端上限 ', this.i18nRevision) + request.width.toString() + '×' + request.height.toString();
    }
    if (this.settings.video.resolutionMode === '720p') { return '720p'; }
    if (this.settings.video.resolutionMode === '1080p') { return '1080p'; }
    if (this.settings.video.resolutionMode === '1440p') { return '1440p'; }
    if (this.settings.video.resolutionMode === '2160p') { return '4K'; }
    if (this.settings.video.resolutionMode === 'custom') { return t('moonlight.moonlightsettingspage.c49333', undefined, '自定义', this.i18nRevision); }
    return t('moonlight.moonlightcontrolcenter.3e20d2', undefined, '跟随主机', this.i18nRevision);
  }

  private effectiveResolutionRequest(): MoonlightResolutionRequestPixels {
    const effective: MoonlightSettings = resolveMoonlightProductSettings(
      this.settings, this.decoderCapabilities).effective;
    const decoder: MoonlightHardwareDecoderCapability = moonlightDecoderCapability(
      this.decoderCapabilities, effective.video.codecPreference);
    let deviceWidth: number = 0;
    let deviceHeight: number = 0;
    try {
      const current: display.Display = display.getDefaultDisplaySync();
      deviceWidth = current.width;
      deviceHeight = current.height;
    } catch (_error) {}
    const request: MoonlightNativeLaunchConfiguration =
      moonlightLaunchConfiguration(effective, deviceWidth, deviceHeight,
        decoder.maxWidth, decoder.maxHeight);
    return {
      width: request.width ?? 1920,
      height: request.height ?? 1080
    };
  }

  private resolutionRequestPixels(): string {
    const request: MoonlightResolutionRequestPixels = this.effectiveResolutionRequest();
    return request.width.toString() + ' × ' + request.height.toString();
  }

  private resolutionRequestDetail(): string {
    if (this.adaptiveResolution() === 'device') {
      return t('moonlight.moonlightsettingspage.77b21d', undefined, '保持当前设备宽高比，长边不超过 1920 像素，并受当前硬件解码器上限约束', this.i18nRevision);
    }
    if (this.adaptiveResolution() === 'host') {
      return t('moonlight.moonlightsettingspage.d9a660', undefined, '保持当前设备宽高比，并按远端编码能力与硬件解码器上限调整，避免重复黑边', this.i18nRevision);
    }
    return t('moonlight.moonlightsettingspage.208ecb', undefined, '固定请求尺寸；更改会立即反映在预览中，保存后用于下一次连接', this.i18nRevision);
  }

  private inputPreview(): string {
    const mode: MoonlightInputControlMode = this.inputControlModeDraft;
    if (mode === 'keyboardMouse') { return t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision); }
    if (mode === 'trackpad') { return t('moonlight.moonlightcontrolcenter.10a6c4', undefined, '虚拟触控板', this.i18nRevision); }
    return t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision);
  }

  private inputKeyboardPreview(): string {
    const mode: MoonlightInputControlMode = this.inputControlModeDraft;
    if (mode === 'adaptive') { return t('moonlight.moonlightsettingspage.6b0708', undefined, '键盘自动', this.i18nRevision); }
    if (mode === 'keyboardMouse') {
      return t('moonlight.moonlightsettingspage.4fd750', undefined, '键盘直通 · ', this.i18nRevision) + this.keyboardTargetLabel();
    }
    return this.settings.input.captureKeyboard ? t('moonlight.moonlightsettingspage.02707f', undefined, '键盘开', this.i18nRevision) : t('moonlight.moonlightsettingspage.aa5b93', undefined, '键盘关', this.i18nRevision);
  }

  private keyboardTargetLabel(): string {
    if (this.settings.input.keyboardTarget === 'macos') { return 'macOS'; }
    if (this.settings.input.keyboardTarget === 'windows') { return 'Windows'; }
    return t('moonlight.moonlightsettingspage.dd515c', undefined, '待选择', this.i18nRevision);
  }

  private networkPreview(): string {
    const reconnect: string = this.settings.network.autoReconnect ? t('moonlight.moonlightsettingspage.f4c208', undefined, '自动重连', this.i18nRevision) : t('moonlight.moonlightsettingspage.d6844f', undefined, '不重连', this.i18nRevision);
    let encryption: string = t('moonlight.moonlightsettingspage.4efe90', undefined, '自动加密', this.i18nRevision);
    if (this.settings.network.streamEncryption === 'compatible') { encryption = t('moonlight.moonlightsettingspage.ecfe59', undefined, '兼容加密', this.i18nRevision); }
    else if (this.settings.network.streamEncryption === 'required') { encryption = t('moonlight.moonlightsettingspage.4e5373', undefined, '强制加密', this.i18nRevision); }
    return reconnect + ' · ' + encryption;
  }

  private bitratePreview(): string {
    const requested: number = this.settings.video.bitrateKbps;
    const effective: number = moonlightNetworkSafeBitrateKbps(
      requested, this.wifiReceiveLinkSpeedMbps);
    if (effective < requested) {
      return requested.toString() + t('moonlight.moonlightsettingspage.51a29a', undefined, ' 设置 / ', this.i18nRevision) + effective.toString() + t('moonlight.moonlightsettingspage.bf267f', undefined, ' 当前链路', this.i18nRevision);
    }
    return requested.toString() + ' Kbps';
  }

  private bitrateRuntimeDetail(): string {
    if (this.wifiReceiveLinkSpeedMbps <= 0) {
      return t('moonlight.moonlightsettingspage.7420d3', undefined, '当前未取得 Wi-Fi 协商速率，下一次串流保持设置值', this.i18nRevision);
    }
    return t('moonlight.moonlightsettingspage.f0ce90', undefined, '当前 Wi-Fi 接收链路 ', this.i18nRevision) + this.wifiReceiveLinkSpeedMbps.toString() +
      t('moonlight.moonlightsettingspage.8a3b68', undefined, ' Mbps；串流最多使用 60%，为音频、FEC 与突发流量保留余量', this.i18nRevision);
  }

  @Builder private previewItem(title: string, value: string) {
    Column({ space: AppSpace.xxs }) {
      Text(title).fontSize(AppType.caption.size).fontColor(this.pal().text2)
      Text(value).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.md, bottom: AppSpace.md })
      .backgroundColor(this.pal().card).borderRadius(AppRadius.md)
      .accessibilityGroup(true)
  }

  @Builder private liveSettingsPreview() {
    Column({ space: AppSpace.md }) {
      Row() {
        Text(t('moonlight.moonlightsettingspage.033b0d', undefined, '当前连接预览', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
          .layoutWeight(1)
        Text(this.unsaved() ? t('moonlight.moonlightsettingspage.7fbaa2', undefined, '有未保存更改', this.i18nRevision) : t('moonlight.moonlightsettingspage.cdfab9', undefined, '已保存', this.i18nRevision)).fontSize(AppType.caption.size).fontWeight(AppWeight.medium)
          .fontColor(this.unsaved() ? this.pal().editColor : this.pal().success)
          .animation(AppMotion.ease(AppMotion.quick))
      }.width('100%')
      Row({ space: AppSpace.md }) {
        this.previewItem(t('moonlight.moonlightdiagnosticshud.bfffd0', undefined, '画面', this.i18nRevision), this.resolutionPreview() + ' · ' +
          this.settings.video.fps.toString() + ' FPS · ' +
          this.bitratePreview())
        this.previewItem(t('moonlight.moonlightcontrolcenter.223826', undefined, '控制', this.i18nRevision), this.inputPreview() + ' · ' + this.inputKeyboardPreview())
      }.width('100%')
      Row({ space: AppSpace.md }) {
        this.previewItem(t('moonlight.moonlightdiagnosticshud.0cbda6', undefined, '网络', this.i18nRevision), this.networkPreview())
        this.previewItem(t('moonlight.moonlightcontrolcenter.836ffe', undefined, '会话', this.i18nRevision), (this.settings.audio.enabled ? t('moonlight.moonlightsettingspage.4796b0', undefined, '音频开', this.i18nRevision) : t('moonlight.moonlightsettingspage.d941e7', undefined, '音频关', this.i18nRevision)) +
          (this.settings.diagnostics.showPerformanceHud ? t('moonlight.moonlightsettingspage.eb633d', undefined, ' · 性能开', this.i18nRevision) : t('moonlight.moonlightsettingspage.6f93a9', undefined, ' · 性能关', this.i18nRevision)))
      }.width('100%')
    }.width('100%').padding(AppSpace.lg).backgroundColor(this.pal().surface)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).borderRadius(AppRadius.xl)
      .margin({ bottom: AppSpace.lg })
  }

  /**
   * A switch row inside a padded card. Local rather than AppSettingsSwitchRow: the shared row brings its own 16/12vp
   * side padding, which would indent it past the other rows of these cards.
   */
  // `checked` is read while rendering, so the switch follows a reset or a reload (a builder parameter is passed by value).
  @Builder private toggleRow(title: string, detail: string, checked: () => boolean,
    onChange: (value: boolean) => void, enabled: boolean = true, scopeKey: string = '') {
    Row({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xxs }) {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
            .fontColor(enabled ? this.pal().text : this.pal().text3)
          this.scopeDot(scopeKey)
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: checked() })
        .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text), true))
        .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text))
        .constraintSize({ minWidth: 52, minHeight: AppSize.minTouchTarget })
        .enabled(enabled).opacity(enabled ? 1 : 0.45).focusable(enabled)
        .accessibilityText(title)
        .onChange(onChange)
    }.width('100%').height('auto').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ top: AppSpace.sm, bottom: AppSpace.sm })
  }

  /** A title, a description and the current value above a slider. */
  @Builder private sliderHeading(title: string, detail: string, value: string, enabled: boolean = true,
    scopeKey: string = '') {
    Row({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xxs }) {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
            .fontColor(enabled ? this.pal().text : this.pal().text3)
          this.scopeDot(scopeKey)
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (value !== '') {
        Text(value).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
      }
    }.width('100%')
  }

  @Builder private videoFpsSlider() {
    Column() {
      this.sliderHeading(t('moonlight.moonlightcontrolcenter.7757a0', undefined, '帧率', this.i18nRevision), '30–' + this.maximumVideoFps().toString() + t('moonlight.moonlightsettingspage.bf1836', undefined, ' FPS，逐帧连续调节', this.i18nRevision),
        this.videoFpsDraft.toString() + ' FPS', true, MOONLIGHT_HS_FPS)
      Slider({ style: SliderStyle.OutSet, value: this.videoFpsDraft,
        min: 30, max: this.maximumVideoFps(), step: 1 })
        .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .accessibilityText(t('moonlight.moonlightcontrolcenter.7757a0', undefined, '帧率', this.i18nRevision))
        .onChange((next: number, _mode: SliderChangeMode): void => { this.setVideoFps(next); })
        .margin({ top: AppSpace.sm })
    }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
  }

  @Builder private videoBitrateSlider() {
    Column() {
      this.sliderHeading(t('moonlight.moonlightcontrolcenter.0c124f', undefined, '码率', this.i18nRevision), t('moonlight.moonlightsettingspage.373cdf', undefined, '拖动时实时预览；点击保存后才写入本地', this.i18nRevision),
        this.videoBitrateDraft.toString() + ' Kbps', true, MOONLIGHT_HS_BITRATE)
      Slider({ style: SliderStyle.OutSet, value: this.videoBitrateDraft,
        min: 1000, max: 200000, step: 1000 })
        .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .accessibilityText(t('moonlight.moonlightcontrolcenter.0c124f', undefined, '码率', this.i18nRevision))
        .onChange((next: number, _mode: SliderChangeMode): void => { this.setVideoBitrate(next); })
        .margin({ top: AppSpace.sm })
    }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
  }

  /**
   * Type the custom width or height; it is applied on Enter, on blur, and before saving or closing, and clamped like
   * the slider (320–7680 × 240–4320, even numbers). Typing not applied yet counts as unsaved.
   */
  @Builder private customSizeField(width: boolean) {
    Row({ space: AppSpace.xs }) {
      TextInput({ text: this.customSizeText(width) })
        .type(InputType.Number).width(92).height(AppSize.minTouchTarget).fontSize(AppType.body.size)
        .textAlign(TextAlign.End).caretColor(appUiButtonFill(this.accentColor))
        .fontColor(this.pal().text).backgroundColor(this.pal().surface).borderRadius(AppRadius.md)
        // A description, not accessibilityText: the reader still announces the typed number.
        .accessibilityDescription(width ? t('moonlight.moonlightsettingspage.dfcd20', undefined, '自定义宽度', this.i18nRevision) : t('moonlight.moonlightsettingspage.e55e61', undefined, '自定义高度', this.i18nRevision))
        .onFocus((): void => {
          if (this.customSizeTyping(width)) { return; }
          if (width) {
            this.customWidthBase = this.videoWidthDraft;
            this.customWidthText = this.videoWidthDraft.toString();
            this.customWidthEditing = true;
          } else {
            this.customHeightBase = this.videoHeightDraft;
            this.customHeightText = this.videoHeightDraft.toString();
            this.customHeightEditing = true;
          }
        })
        .onChange((value: string): void => { this.typeCustomSize(width, value); })
        .onSubmit((): void => { this.commitCustomSize(width); })
        .onBlur((): void => { this.commitCustomSize(width); })
      Text('px').fontSize(AppType.caption.size).fontColor(this.pal().text2)
    }
  }

  /** The draft or a typed value counts as unsaved. */
  private unsaved(): boolean {
    return this.dirty || this.customSizePending(true) || this.customSizePending(false);
  }

  /** Typing still applies only while the value it started from is unchanged. */
  private customSizeTyping(width: boolean): boolean {
    return width ? this.customWidthEditing && this.customWidthBase === this.videoWidthDraft :
      this.customHeightEditing && this.customHeightBase === this.videoHeightDraft;
  }

  /** Unsaved only when applying the typed text would change the value (an empty field changes nothing). */
  private customSizePending(width: boolean): boolean {
    if (!this.customSizeTyping(width)) { return false; }
    const text: string = (width ? this.customWidthText : this.customHeightText).trim();
    const value: number = Number(text);
    if (text === '' || !Number.isFinite(value)) { return false; }
    return width ? this.clampVideoWidth(value) !== this.videoWidthDraft :
      this.clampVideoHeight(value) !== this.videoHeightDraft;
  }

  private customSizeText(width: boolean): string {
    if (width) { return this.customSizeTyping(true) ? this.customWidthText : this.videoWidthDraft.toString(); }
    return this.customSizeTyping(false) ? this.customHeightText : this.videoHeightDraft.toString();
  }

  private typeCustomSize(width: boolean, value: string): void {
    if (!this.customSizeTyping(width)) {
      // The field showing a value set elsewhere is not typing; a different value starts a new edit.
      const draft: number = width ? this.videoWidthDraft : this.videoHeightDraft;
      if (width) { this.customWidthEditing = value !== draft.toString(); this.customWidthBase = draft; }
      else { this.customHeightEditing = value !== draft.toString(); this.customHeightBase = draft; }
    }
    if (width) { this.customWidthText = value; } else { this.customHeightText = value; }
    this.onDirtyChanged(this.unsaved());
  }

  private commitCustomSize(width: boolean): void {
    const typing: boolean = this.customSizeTyping(width);
    const text: string = (width ? this.customWidthText : this.customHeightText).trim();
    if (width) { this.customWidthEditing = false; } else { this.customHeightEditing = false; }
    const value: number = Number(text);
    if (!typing || text === '' || !Number.isFinite(value)) {
      this.onDirtyChanged(this.unsaved());
      return;
    }
    if (width) { this.setVideoWidth(value); } else { this.setVideoHeight(value); }
  }

  @Builder private videoWidthSlider() {
    Column() {
      Row({ space: AppSpace.lg }) {
        Column({ space: AppSpace.xxs }) {
          Text(t('moonlight.moonlightsettingspage.dfcd20', undefined, '自定义宽度', this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          Text(t('moonlight.moonlightsettingspage.9a7fb4', undefined, '320–7680，会按解码器上限自动调整为偶数', this.i18nRevision))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        this.customSizeField(true)
      }.width('100%')
      Slider({ style: SliderStyle.OutSet, value: this.videoWidthDraft,
        min: 320, max: 7680, step: 2 })
        .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .accessibilityText(t('moonlight.moonlightsettingspage.dfcd20', undefined, '自定义宽度', this.i18nRevision))
        .onChange((next: number, _mode: SliderChangeMode): void => {
          this.customWidthEditing = false;
          this.setVideoWidth(next);
        })
        .margin({ top: AppSpace.sm })
    }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
  }

  @Builder private videoHeightSlider() {
    Column() {
      Row({ space: AppSpace.lg }) {
        Column({ space: AppSpace.xxs }) {
          Text(t('moonlight.moonlightsettingspage.e55e61', undefined, '自定义高度', this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          Text(t('moonlight.moonlightsettingspage.5165c1', undefined, '240–4320，保持与远端显示模式一致可避免拉伸', this.i18nRevision))
            .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        this.customSizeField(false)
      }.width('100%')
      Slider({ style: SliderStyle.OutSet, value: this.videoHeightDraft,
        min: 240, max: 4320, step: 2 })
        .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .accessibilityText(t('moonlight.moonlightsettingspage.e55e61', undefined, '自定义高度', this.i18nRevision))
        .onChange((next: number, _mode: SliderChangeMode): void => {
          this.customHeightEditing = false;
          this.setVideoHeight(next);
        })
        .margin({ top: AppSpace.sm })
    }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
  }

  @Builder private reconnectBudgetSlider() {
    Column() {
      this.sliderHeading(t('moonlight.moonlightsettingspage.f0cde3', undefined, '重连时限', this.i18nRevision), t('moonlight.moonlightsettingspage.547545', undefined, '最多尝试 6 次；0 秒等同于不自动重连', this.i18nRevision),
        (Number.isInteger(this.reconnectBudgetSecondsDraft) ?
          this.reconnectBudgetSecondsDraft.toString() :
          this.reconnectBudgetSecondsDraft.toFixed(1)) + t('moonlight.moonlighthostaddflow.d9ad50', undefined, ' 秒', this.i18nRevision), this.settings.network.autoReconnect, MOONLIGHT_HS_RECONNECT_BUDGET)
      Slider({ style: SliderStyle.OutSet, value: this.reconnectBudgetSecondsDraft,
        min: 0, max: 120, step: 0.5 })
        .width('100%').contentModifier(liquidSlider(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .enabled(this.settings.network.autoReconnect)
        .accessibilityText(t('moonlight.moonlightsettingspage.f0cde3', undefined, '重连时限', this.i18nRevision))
        .onChange((next: number, _mode: SliderChangeMode): void => {
          this.setReconnectBudgetSeconds(next);
        }).margin({ top: AppSpace.sm })
    }.width('100%').padding({ top: AppSpace.sm, bottom: AppSpace.sm })
      .opacity(this.settings.network.autoReconnect ? 1 : 0.45)
  }

  @Builder private statusRow(title: string, detail: string, value: string,
    available: boolean = true, scopeKey: string = '') {
    Row() {
      Column({ space: AppSpace.xxs }) {
        Row() {
          Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          this.scopeDot(scopeKey)
        }.alignItems(VerticalAlign.Center)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(value).fontSize(AppType.caption.size).fontWeight(AppWeight.medium)
        .fontColor(available ? this.pal().text2 : this.pal().text3)
        .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
        .backgroundColor(this.pal().surface).borderRadius(AppRadius.md).margin({ left: AppSpace.lg })
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.End).constraintSize({ maxWidth: '40%' })
    }.width('100%').padding({ top: AppSpace.md, bottom: AppSpace.md }).accessibilityGroup(true)
  }

  /**
   * The pick-one button the resolution rows still use (two labelled rows share one value, and seven options do not
   * fit a capsule slider; every other pick-one group is `segmentGroup`):
   * accent fill when chosen, hover and press overlays laid over it, keyboard focus ring, 44vp tall, read as a radio.
   * Local rather than AppSettingsChoiceButton because some options here can be unavailable. `selected` and `enabled`
   * are read while rendering, so the button follows the draft (a builder parameter is passed by value).
   */
  @Builder private segmentChoice(key: string, label: string, selected: () => boolean, enabled: () => boolean,
    onChoose: () => void) {
    Row() {
      Text(label).fontSize(AppType.footnote.size).fontFamily(AppTheme.fontFamily)
        .fontWeight(selected() ? AppWeight.medium : AppWeight.regular)
        .fontColor(selected() ? appUiOnAccentText(this.accentColor) : this.pal().text2)
        .maxFontScale(AppType.denseMaxFontScale).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
    }
    .layoutWeight(1).height(AppSize.minTouchTarget).justifyContent(FlexAlign.Center)
    .padding({ left: AppSpace.sm, right: AppSpace.sm }).borderRadius(AppRadius.md)
    .backgroundColor(this.choiceFill('choice:' + key, selected(), enabled()))
    .animation(AppMotion.ease(AppMotion.instant))
    .opacity(enabled() ? 1 : 0.45)
    // As before the migration: an unavailable option is disabled, so a screen reader announces it as such.
    .enabled(enabled())
    .focusable(enabled()).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityText(label).accessibilityChecked(selected()).accessibilitySelected(selected())
    .onHover((isHover: boolean): void => { this.hover('choice:' + key, isHover && enabled()); })
    .onTouch((event: TouchEvent): void => {
      if (enabled() || event.type !== TouchType.Down) { this.touch('choice:' + key, event); }
    })
    .onClick((): void => { if (enabled()) { onChoose(); } })
  }

  private choiceFill(key: string, selected: boolean, enabled: boolean): string {
    const base: string = selected ? appUiButtonFill(this.accentColor) : this.pal().surface;
    return enabled ? this.stateFill(key, base) : base;
  }

  /**
   * A pick-one group as the capsule slider with the accent pill (preset, decoder, control mode, network options).
   * `selected` and `disabled` are read while rendering, so the pill follows the draft; when a choice does not take
   * (no editing lease, the keyboard prompt asks first) the revision is bumped and the pill slides back to the draft.
   */
  @Builder private segmentGroup(a11yPrefix: string, labels: string[], selected: () => number,
    onChoose: (index: number) => void, disabled: () => number[] = (): number[] => [],
    onReselect: (index: number) => void = (_index: number): void => {}) {
    SlidingSegment({
      labels: labels,
      selected: selected(),
      disabled: disabled(),
      tone: SlidingSegmentTone.ACCENT,
      revision: this.choiceRevision,
      a11yPrefix: a11yPrefix,
      onSelect: (index: number): void => {
        onChoose(index);
        if (selected() !== index) { this.choiceRevision++; }
      },
      onReselect: onReselect
    })
  }

  private decoderIndex(): number {
    return Math.max(0, MOONLIGHT_DECODER_VALUES.indexOf(this.videoCodecDraft));
  }

  /** Decoders this device does not return are shown dimmed and cannot be chosen (自动 always can). */
  private decoderDisabled(): number[] {
    const disabled: number[] = [];
    if (!this.decoderCapabilities.h264.available) { disabled.push(1); }
    if (!this.decoderCapabilities.hevc.available) { disabled.push(2); }
    if (!this.decoderCapabilities.av1.available) { disabled.push(3); }
    return disabled;
  }

  private videoPresetIndex(): number {
    const bitrate: number = this.settings.video.bitrateKbps;
    if (bitrate >= 50000) { return 2; }
    return bitrate > 20000 ? 1 : 0;
  }

  @Builder private resolutionChoiceButton(label: string, value: string,
    enabled: () => boolean = (): boolean => true) {
    this.segmentChoice('resolution:' + value, label, (): boolean => this.videoResolutionDraft === value, enabled,
      (): void => { this.selectResolution(value); })
  }

  private applyVideoPreset(bitrateKbps: number): void {
    this.update((next: MoonlightSettings): void => {
      next.video.fps = Math.min(60, this.maximumVideoFpsFor(next.video.codecPreference));
      this.chosenFps = next.video.fps;
      next.video.bitrateKbps = bitrateKbps;
    });
  }
  @Builder private cardDivider() {
    Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider)
  }

  @Builder private videoContent() {
    this.sectionHeader(t('moonlight.moonlightdiagnosticshud.bfffd0', undefined, '画面', this.i18nRevision), t('moonlight.moonlightsettingspage.ab724b', undefined, '在这里设置预设、编码、分辨率、帧率与码率；需要重连的选项会标出。', this.i18nRevision))
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.3c91e2', undefined, '画面预设', this.i18nRevision), t('moonlight.moonlightsettingspage.0dde1f', undefined, '选择后立即更新上方预览，保存后用于下一次 Moonlight 连接', this.i18nRevision))
      this.segmentGroup(t('moonlight.moonlightsettingspage.3c91e2', undefined, '画面预设', this.i18nRevision), [t('moonlight.moonlightsettingspage.6b944b', undefined, '省流', this.i18nRevision), t('moonlight.moonlightsettingspage.d86368', undefined, '平衡', this.i18nRevision), t('moonlight.moonlightsettingspage.c2686b', undefined, '画质优先', this.i18nRevision)], (): number => this.videoPresetIndex(),
        (index: number): void => { this.applyVideoPreset(MOONLIGHT_PRESET_BITRATES[index]); })
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.656816', undefined, '硬件解码器', this.i18nRevision), t('moonlight.moonlightsettingspage.6b7149', undefined, '只列出本设备支持的硬件解码格式；自动模式优先保证兼容。', this.i18nRevision), MOONLIGHT_HS_CODEC)
      this.segmentGroup(t('moonlight.moonlightsettingspage.656816', undefined, '硬件解码器', this.i18nRevision), [t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动', this.i18nRevision), 'H.264', 'H.265 / HEVC', 'AV1'], (): number => this.decoderIndex(),
        (index: number): void => { this.selectVideoCodec(MOONLIGHT_DECODER_VALUES[index]); },
        (): number[] => this.decoderDisabled())
      this.statusRow(t('moonlight.moonlightsettingspage.75cafc', undefined, '当前解码器', this.i18nRevision), this.decoderCapabilityDetail(),
        this.selectedDecoderLabel(), this.selectedDecoderCapability().available)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.1e9d87', undefined, '分辨率与帧率', this.i18nRevision), t('moonlight.moonlightsettingspage.5b8666', undefined, '每项会实时进入上方连接预览；保存后用于下一次连接。', this.i18nRevision), MOONLIGHT_HS_RESOLUTION)
      this.choiceLabel(t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision))
      Row({ space: AppSpace.sm }) {
        this.resolutionChoiceButton(t('moonlight.moonlightsettingspage.c47477', undefined, '适配远端', this.i18nRevision), 'host')
        this.resolutionChoiceButton(t('moonlight.moonlightappcatalogpage.28250d', undefined, '适配当前设备', this.i18nRevision), 'device')
      }.width('100%')
      this.statusRow(t('moonlight.moonlightsettingspage.2b198a', undefined, '下一次串流请求', this.i18nRevision), this.resolutionRequestDetail(),
        this.resolutionRequestPixels())
      this.choiceLabel(t('moonlight.moonlightsettingspage.90b72b', undefined, '常用画质', this.i18nRevision), AppSpace.lg)
      Row({ space: AppSpace.sm }) {
        this.resolutionChoiceButton('720p', '720p', (): boolean => this.resolutionAvailable(1280, 720))
        this.resolutionChoiceButton('1080p', '1080p', (): boolean => this.resolutionAvailable(1920, 1080))
        this.resolutionChoiceButton('1440p', '1440p', (): boolean => this.resolutionAvailable(2560, 1440))
      }.width('100%')
      Row({ space: AppSpace.sm }) {
        this.resolutionChoiceButton('4K', '2160p', (): boolean => this.resolutionAvailable(3840, 2160))
        this.resolutionChoiceButton(t('moonlight.moonlightsettingspage.c49333', undefined, '自定义', this.i18nRevision), 'custom')
      }.width('100%').margin({ top: AppSpace.sm })
      if (this.videoResolutionDraft === 'custom') {
        this.videoWidthSlider()
        this.videoHeightSlider()
      }
      this.videoFpsSlider()
      this.videoBitrateSlider()
      this.statusRow(t('moonlight.moonlightsettingspage.b08bc6', undefined, '本次链路有效码率', this.i18nRevision), this.bitrateRuntimeDetail(),
        moonlightNetworkSafeBitrateKbps(this.settings.video.bitrateKbps,
          this.wifiReceiveLinkSpeedMbps).toString() + ' Kbps')
      this.statusRow('HDR', t('moonlight.moonlightsettingspage.56340e', undefined, '当前版本暂不支持', this.i18nRevision), t('moonlight.moonlightsettingspage.58aabf', undefined, '尚未开放', this.i18nRevision), false)
      this.cardDivider()
      this.statusRow('YUV 4:4:4', t('moonlight.moonlightsettingspage.94702b', undefined, '当前版本暂不支持，使用 8-bit YUV420', this.i18nRevision), t('moonlight.moonlightsettingspage.58aabf', undefined, '尚未开放', this.i18nRevision), false)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.c462ca', undefined, '画面与后台', this.i18nRevision), t('moonlight.moonlightsettingspage.5a94c4', undefined, '公共显示与画中画仍由应用级设置统一管理', this.i18nRevision))
      this.statusRow(t('moonlight.moonlightsettingspage.f42629', undefined, '画面不可见时', this.i18nRevision), t('moonlight.moonlightsettingspage.f82e88', undefined, '暂停显示新画面但保持连接，回到画面后继续', this.i18nRevision), t('moonlight.moonlightsettingspage.fb66e7', undefined, '保持连接', this.i18nRevision))
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private audioContent() {
    this.sectionHeader(t('moonlight.moonlightcontrolcenter.461189', undefined, '音频', this.i18nRevision), t('moonlight.moonlightsettingspage.39af38', undefined, 'Moonlight 只管理协议独有的音频启用与主机播放策略；音量跟随系统。', this.i18nRevision))
    Column() {
      this.toggleRow(t('moonlight.moonlightsettingspage.1cf8e4', undefined, '接收主机音频', this.i18nRevision), t('moonlight.moonlightsettingspage.729db3', undefined, '关闭后不初始化音频输出', this.i18nRevision), (): boolean => this.settings.audio.enabled,
        (value: boolean): void => { this.update((next: MoonlightSettings): void => { next.audio.enabled = value; }); }, true, MOONLIGHT_HS_AUDIO)
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.1aa999', undefined, '音量', this.i18nRevision), t('moonlight.moonlightsettingspage.88928a', undefined, '与其他远程协议一致，统一使用系统媒体音量', this.i18nRevision), t('moonlight.moonlightsettingspage.f4bbd9', undefined, '跟随系统', this.i18nRevision))
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.1f8c5f', undefined, '声道', this.i18nRevision), t('moonlight.moonlightsettingspage.80549f', undefined, '当前支持 Opus 双声道输出', this.i18nRevision), t('moonlight.moonlightlaunchsheet.107bd7', undefined, '立体声', this.i18nRevision))
      this.cardDivider()
      this.toggleRow(t('moonlight.moonlightsettingspage.8fdf9d', undefined, '主机同时播放', this.i18nRevision), t('moonlight.moonlightsettingspage.8086a7', undefined, '由 Sunshine 能力与主机设置共同决定', this.i18nRevision), (): boolean => this.settings.audio.playOnHost,
        (value: boolean): void => { this.update((next: MoonlightSettings): void => { next.audio.playOnHost = value; }); }, true, MOONLIGHT_HS_PLAY_ON_HOST)
      this.cardDivider()
      this.toggleRow(t('moonlight.moonlightsettingspage.ff843a', undefined, '后台继续音频', this.i18nRevision),
        t('moonlight.moonlightsettingspage.2521f9', undefined, '进入后台或画中画时保持主机音频；关闭后会暂停并在回前台恢复', this.i18nRevision),
        (): boolean => this.settings.background.allowAudioInBackground,
        (value: boolean): void => {
          this.update((next: MoonlightSettings): void => {
            next.background.allowAudioInBackground = value;
          });
        }, true, MOONLIGHT_HS_BACKGROUND_AUDIO)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private inputContent() {
    this.sectionHeader(t('moonlight.moonlightsettingspage.c4584e', undefined, '控制与手柄', this.i18nRevision), t('moonlight.moonlightsettingspage.e807f1', undefined, '设置键鼠、虚拟触控板和自适应的控制方式。', this.i18nRevision))
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.6066ab', undefined, '控制模式', this.i18nRevision), t('moonlight.hostscope.control_mode_detail', undefined, '保存后用于下一次连接；连接中也可以在侧栏控制中心切换，只改当前主机', this.i18nRevision), MOONLIGHT_HS_CONTROL_MODE)
      this.segmentGroup(t('moonlight.moonlightsettingspage.6066ab', undefined, '控制模式', this.i18nRevision), [t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision), t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision), t('moonlight.moonlightcontrolcenter.10a6c4', undefined, '虚拟触控板', this.i18nRevision)],
        (): number => Math.max(0, MOONLIGHT_CONTROL_MODES.indexOf(this.inputControlModeDraft)),
        (index: number): void => { this.selectInputControlMode(MOONLIGHT_CONTROL_MODES[index]); },
        (): number[] => [],
        // Tapping 键鼠 again asks for the remote keyboard type again (the 远端键盘 row says so).
        (index: number): void => {
          if (MOONLIGHT_CONTROL_MODES[index] === 'keyboardMouse') { this.promptKeyboardTargetForKeyboardMouse(); }
        })
      this.statusRow(t('moonlight.moonlightsettingspage.ed1883', undefined, '自适应规则', this.i18nRevision),
        t('moonlight.moonlightsettingspage.6848c4', undefined, '手机默认虚拟触控板；Pad/PC 默认键鼠。触摸画面切换为虚拟触控板，实体键盘、鼠标或触控板活动切回键鼠。', this.i18nRevision),
        t('moonlight.moonlightsettingspage.16d260', undefined, '实时识别', this.i18nRevision))
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.136dd0', undefined, '远端键盘', this.i18nRevision),
        t('moonlight.moonlightsettingspage.e04b5e', undefined, 'Windows 保持 Ctrl/Win；macOS 将物理 Ctrl 映射为 Command、Win/Meta 映射为 Control。重新点击「键鼠」可修改。', this.i18nRevision),
        this.keyboardTargetLabel(), this.settings.input.keyboardTarget !== 'ask', MOONLIGHT_HS_KEYBOARD_TARGET)
      this.cardDivider()
      this.toggleRow(t('moonlight.moonlightsettingspage.9c6d2a', undefined, '捕获键盘', this.i18nRevision),
        t('moonlight.moonlightsettingspage.82800a', undefined, '虚拟触控板模式下手机按此开关；自适应、键鼠、Pad 与 PC 始终直通，退出时会松开所有按键', this.i18nRevision),
        (): boolean => this.settings.input.captureKeyboard,
        (value: boolean): void => { this.update((next: MoonlightSettings): void => { next.input.captureKeyboard = value; }); }, true, MOONLIGHT_HS_CAPTURE_KEYBOARD)
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.4d1cac', undefined, '转发系统快捷键', this.i18nRevision),
        t('moonlight.moonlightsettingspage.ff81ef', undefined, '键鼠与自适应模式完整发送 Win、Alt+Tab、Ctrl+Esc 等组合键；仅保留设备电源键、Home 键与会话控制键', this.i18nRevision),
        t('moonlight.moonlightsettingspage.49be4e', undefined, '键鼠模式自动', this.i18nRevision))
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.a1e3b4', undefined, '手柄', this.i18nRevision), t('moonlight.moonlightsettingspage.6f9f67', undefined, '实体手柄和虚拟手柄合并处理，避免重复或冲突输入', this.i18nRevision))
      this.statusRow(t('moonlight.moonlightsettingspage.2a26ee', undefined, '手柄编号', this.i18nRevision), t('moonlight.moonlightsettingspage.e963f7', undefined, '实体与虚拟手柄共用 1 号手柄', this.i18nRevision), t('moonlight.moonlightsettingspage.e02304', undefined, '1 号手柄', this.i18nRevision))
      this.statusRow(t('moonlight.moonlightsettingspage.37b451', undefined, '手柄震动', this.i18nRevision), t('moonlight.moonlightsettingspage.5d3ae0', undefined, '当前版本暂不支持主机到手柄的震动反馈', this.i18nRevision), t('moonlight.moonlightsettingspage.58aabf', undefined, '尚未开放', this.i18nRevision), false)
      Row({ space: AppSpace.md }) {
        SymbolGlyph($r('sys.symbol.lock_shield_fill')).fontSize(AppSize.iconMd).fontColor([this.pal().editColor])
          .accessibilityLevel('no')
        Text(t('moonlight.moonlightsettingspage.dc99fd', undefined, '切换输入源、编辑配置、进入后台或退出时，都会先释放按键并将手柄复位。', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text2).layoutWeight(1)
          .lineHeight(AppType.caption.lineHeight)
      }.width('100%').padding(AppSpace.md).backgroundColor(this.pal().surface).borderRadius(AppRadius.lg)
        .margin({ top: AppSpace.md })
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private networkContent() {
    this.sectionHeader(t('moonlight.moonlightsettingspage.a9af28', undefined, '网络与安全', this.i18nRevision), t('moonlight.moonlightsettingspage.4b5e0e', undefined, '局域网发现、计费网络、断线恢复、地址族与串流加密。', this.i18nRevision))
    Column() {
      this.cardTitle(t('moonlight.moonlightdiagnosticshud.0cbda6', undefined, '网络', this.i18nRevision))
      // Finding hosts happens before there is one: only the account page sets it.
      if (!this.hostMode()) {
        this.choiceLabel(t('moonlight.moonlightsettingspage.91a24a', undefined, '发现方式', this.i18nRevision))
        this.segmentGroup(t('moonlight.moonlightsettingspage.91a24a', undefined, '发现方式', this.i18nRevision), [t('moonlight.moonlightsettingspage.181676', undefined, '自动 + 手动', this.i18nRevision), t('moonlight.moonlightsettingspage.77b86f', undefined, '仅手动', this.i18nRevision), '—'],
          (): number => Math.max(0, MOONLIGHT_DISCOVERY_VALUES.indexOf(this.settings.network.discovery)),
          (index: number): void => {
            const value: string = MOONLIGHT_DISCOVERY_VALUES[index];
            this.update((next: MoonlightSettings): void => { next.network.discovery = value as 'manualOnly'; });
          }, (): number[] => [2])
      }
      this.choiceLabel(t('moonlight.moonlightsettingspage.0e8977', undefined, '地址偏好', this.i18nRevision),
        this.hostMode() ? 0 : AppSpace.lg, MOONLIGHT_HS_ADDRESS_FAMILY)
      this.segmentGroup(t('moonlight.moonlightsettingspage.0e8977', undefined, '地址偏好', this.i18nRevision), [t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动', this.i18nRevision), 'IPv4', 'IPv6'],
        (): number => Math.max(0, MOONLIGHT_ADDRESS_FAMILIES.indexOf(this.settings.network.preferredAddressFamily)),
        (index: number): void => {
          const value: string = MOONLIGHT_ADDRESS_FAMILIES[index];
          this.update((next: MoonlightSettings): void => { next.network.preferredAddressFamily = value as 'auto'; });
        })
      this.choiceLabel(t('moonlight.moonlightsettingspage.dab60d', undefined, '计费网络', this.i18nRevision), AppSpace.lg, MOONLIGHT_HS_METERED_NETWORK)
      this.segmentGroup(t('moonlight.moonlightsettingspage.dab60d', undefined, '计费网络', this.i18nRevision), [t('moonlight.moonlightsettingspage.393704', undefined, '每次询问', this.i18nRevision), t('moonlight.moonlightsettingspage.2c28b7', undefined, '始终允许', this.i18nRevision), t('moonlight.moonlightsettingspage.572daa', undefined, '禁止串流', this.i18nRevision)],
        (): number => Math.max(0, MOONLIGHT_METERED_VALUES.indexOf(this.settings.network.meteredNetwork)),
        (index: number): void => {
          const value: string = MOONLIGHT_METERED_VALUES[index];
          this.update((next: MoonlightSettings): void => { next.network.meteredNetwork = value as 'ask'; });
        })
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.2a9613', undefined, '断线恢复', this.i18nRevision), t('moonlight.moonlightsettingspage.2dfe9c', undefined, '只恢复当前 Moonlight 会话', this.i18nRevision))
      this.toggleRow(t('moonlight.moonlightsettingspage.f4c208', undefined, '自动重连', this.i18nRevision), t('moonlight.moonlightsettingspage.345814', undefined, '传输意外中断后，在限定时间内恢复当前应用与输入会话', this.i18nRevision),
        (): boolean => this.settings.network.autoReconnect, (value: boolean): void => {
          this.update((next: MoonlightSettings): void => { next.network.autoReconnect = value; });
      }, true, MOONLIGHT_HS_AUTO_RECONNECT)
      this.cardDivider()
      this.reconnectBudgetSlider()
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.8e662a', undefined, '安全', this.i18nRevision))
      this.choiceLabel(t('moonlight.moonlightsettingspage.8d556e', undefined, '串流加密', this.i18nRevision), 0, MOONLIGHT_HS_ENCRYPTION)
      this.segmentGroup(t('moonlight.moonlightsettingspage.8d556e', undefined, '串流加密', this.i18nRevision), [t('moonlight.moonlightsettingspage.ca3da1', undefined, '自动协商', this.i18nRevision), t('moonlight.moonlightsettingspage.stream_encryption_required', undefined, '要求加密', this.i18nRevision), t('moonlight.moonlightsettingspage.396047', undefined, '兼容旧主机', this.i18nRevision)],
        (): number => this.settings.network.streamEncryption === 'compatible' ? 2 :
          (this.settings.network.streamEncryption === 'required' ? 1 : 0),
        (index: number): void => {
          const value: string = index === 2 ? 'compatible' : (index === 1 ? 'required' : 'auto');
          this.update((next: MoonlightSettings): void => { next.network.streamEncryption = value as 'auto'; });
        })
      // Read only while pairing a new host: only the account page sets it.
      if (!this.hostMode()) {
        this.cardDivider()
        this.toggleRow(t('moonlight.moonlightsettingspage.d7a841', undefined, '允许旧 SHA-1', this.i18nRevision), t('moonlight.moonlightsettingspage.e5902c', undefined, '高风险兼容项，默认关闭', this.i18nRevision), (): boolean => this.settings.network.allowLegacySha1,
          (value: boolean): void => { this.update((next: MoonlightSettings): void => { next.network.allowLegacySha1 = value; }); })
      }
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private diagnosticsContent() {
    this.sectionHeader(t('moonlight.moonlightcontrolcenter.e0b478', undefined, '诊断', this.i18nRevision), t('moonlight.moonlightsettingspage.22e87d', undefined, '只保留 Moonlight 会话指标与脱敏日志；默认关闭，避免无意义采样。', this.i18nRevision))
    Column() {
      this.toggleRow(t('moonlight.moonlightsettingspage.d93087', undefined, '性能监控', this.i18nRevision),
        t('moonlight.moonlightsettingspage.a21154', undefined, '串流中每秒读取一次性能数据；关闭后立即停止', this.i18nRevision),
        (): boolean => this.settings.diagnostics.showPerformanceHud,
        (value: boolean): void => {
          this.update((next: MoonlightSettings): void => {
            next.diagnostics.showPerformanceHud = value;
          });
        }, true, MOONLIGHT_HS_DIAGNOSTICS)
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.307ac5', undefined, '日志级别', this.i18nRevision), t('moonlight.moonlightsettingspage.34b2d1', undefined, '发布版只保留错误级别，不开放包含更多运行细节的调试日志', this.i18nRevision), t('moonlight.moonlightsettingspage.b859c7', undefined, '错误', this.i18nRevision))
      Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider).margin({ top: AppSpace.lg })
      Row({ space: AppSpace.md }) {
        SymbolGlyph($r('sys.symbol.text_clipboard')).fontSize(AppSize.iconMd)
          .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text2)]).accessibilityLevel('no')
        Column({ space: AppSpace.xxs }) {
          Text(t('moonlight.moonlightsettingspage.9d8b8b', undefined, '脱敏诊断导出', this.i18nRevision)).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          Text(t('moonlight.moonlightsettingspage.7adb85', undefined, '不包含地址、PIN、证书、身份材料或会话密钥', this.i18nRevision)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(t('moonlight.moonlightsettingspage.38330a', undefined, '会话内可用', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().success)
      }.width('100%').padding({ top: AppSpace.lg, bottom: AppSpace.sm }).accessibilityGroup(true)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private trustContent() {
    this.sectionHeader(t('moonlight.moonlighthostaddflow.8ca705', undefined, '配对与信任', this.i18nRevision), t('moonlight.moonlightsettingspage.9f4ba5', undefined, '安全身份只保存在本机；证书变化会阻止连接并要求重新配对。', this.i18nRevision))
    Column() {
      this.cardTitle(this.hostId === '' ? t('moonlight.moonlightsettingspage.b8795d', undefined, '全局信任策略', this.i18nRevision) : t('moonlight.moonlightsettingspage.db5b39', undefined, '当前主机', this.i18nRevision),
        this.hostId === '' ? t('moonlight.moonlightsettingspage.019e1d', undefined, '从具体主机详情进入可查看绑定状态', this.i18nRevision) : t('moonlight.moonlightsettingspage.95119d', undefined, '主机 ID：', this.i18nRevision) + this.hostId)
      this.toggleRow(t('moonlight.moonlightsettingspage.3ee0a4', undefined, '阻止证书变化', this.i18nRevision), t('moonlight.moonlightsettingspage.0a0ac2', undefined, '强制开启，不能永久忽略，以降低中间人攻击风险', this.i18nRevision),
        (): boolean => this.settings.security.blockCertificateChanges, (value: boolean): void => {
          this.update((next: MoonlightSettings): void => { next.security.blockCertificateChanges = value; });
        }, false)
      Row({ space: AppSpace.md }) {
        SymbolGlyph($r('sys.symbol.lock_shield_fill')).fontSize(AppSize.iconLg - 2).fontColor([this.pal().success])
          .accessibilityLevel('no')
        Column({ space: AppSpace.xs }) {
          Text(t('moonlight.moonlightsettingspage.fa9974', undefined, '身份存储：仅本地安全存储', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text)
          Text(t('moonlight.moonlightsettingspage.655891', undefined, 'PIN、私钥和会话密钥不会进入日志或云同步。', this.i18nRevision)).fontSize(AppType.caption.size)
            .lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      }.width('100%').padding({ top: AppSpace.lg, bottom: AppSpace.sm }).accessibilityGroup(true)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private dataActionRow(icon: Resource, title: string,
    detail: string, label: string, dangerous: boolean,
    enabled: boolean, action: () => void) {
    Row({ space: AppSpace.md }) {
      Row() {
        SymbolGlyph(icon).fontSize(AppSize.iconMd)
          .fontColor([dangerous ? this.pal().danger : appUiAccentTextOnSurface(this.accentColor, this.pal().text2)])
          .accessibilityLevel('no')
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg)
        .backgroundColor(dangerous ? this.pal().dangerSoft : this.pal().primarySoft)
        .justifyContent(FlexAlign.Center)
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
          .fontColor(enabled ? this.pal().text : this.pal().text3)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .lineHeight(AppType.caption.lineHeight).maxLines(2)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      AppButton({ label: label, kind: dangerous ? AppButtonKind.DANGER : AppButtonKind.PRIMARY,
        a11yLabel: title, isEnabled: enabled, onTap: action })
    }.width('100%').padding({ top: AppSpace.md, bottom: AppSpace.md })
  }

  @Builder private dataCount(value: number, label: string) {
    Column({ space: AppSpace.xxs }) {
      Text(value.toString()).fontSize(AppType.title3.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
      Text(label).fontSize(AppType.caption.size).fontColor(this.pal().text2)
    }.layoutWeight(1).height(66).justifyContent(FlexAlign.Center)
      .backgroundColor(this.pal().surface).borderRadius(AppRadius.lg).accessibilityGroup(true)
  }

  @Builder private dataContent() {
    this.sectionHeader(t('moonlight.moonlightsettingspage.d97701', undefined, '数据管理', this.i18nRevision),
      t('moonlight.moonlightsettingspage.53f949', undefined, '本机、云端与配对安全身份分别管理；每个删除动作都先计算影响范围并再次确认。', this.i18nRevision))
    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.d426cd', undefined, '当前设备', this.i18nRevision), t('moonlight.moonlightsettingspage.c402e6', undefined, '只描述 Moonlight，不改变其他协议的云同步选择', this.i18nRevision))
      this.statusRow(t('moonlight.moonlightsettingspage.cfe730', undefined, 'Moonlight 云同步', this.i18nRevision),
        t('moonlight.moonlightsettingspage.072776', undefined, '自动开启；设置、主机与配置始终一起同步', this.i18nRevision),
        this.dataSyncSelected ? t('moonlight.moonlightsettingspage.0a4a5f', undefined, '此设备已选择', this.i18nRevision) : t('moonlight.moonlightsettingspage.970d59', undefined, '此设备未选择', this.i18nRevision),
        this.dataSyncSelected)
      this.cardDivider()
      this.statusRow(t('moonlight.moonlightsettingspage.276496', undefined, '云端数据状态', this.i18nRevision),
        this.dataCloudSchemaReady ?
          t('moonlight.moonlightsettingspage.360a2a', undefined, '本机已通过云端数据检查', this.i18nRevision) :
          t('moonlight.moonlightsettingspage.2bf025', undefined, '其他数据的云同步不受影响；Moonlight 云操作保持关闭', this.i18nRevision),
        this.dataCloudSchemaReady ? t('moonlight.moonlightsettingspage.f2afde', undefined, '已就绪', this.i18nRevision) : t('moonlight.moonlightsettingspage.9cc478', undefined, '尚未就绪', this.i18nRevision),
        this.dataCloudSchemaReady)
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })

    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.60ffca', undefined, '此设备上的 Moonlight 数据', this.i18nRevision),
        this.dataStatusCode === '' ? t('moonlight.moonlightsettingspage.10ab4d', undefined, '影响数量来自当前账号的实时预览', this.i18nRevision) :
          t('moonlight.moonlightsettingspage.6dd4fa', undefined, '当前无法生成完整预览：', this.i18nRevision) + moonlightStatusText(this.dataStatusCode))
      Row({ space: AppSpace.md }) {
        this.dataCount(this.dataLocalRows, t('moonlight.moonlightsettingspage.0e28dc', undefined, '本地记录', this.i18nRevision))
        this.dataCount(this.dataCacheRows, t('moonlight.moonlightsettingspage.c13050', undefined, '目录缓存', this.i18nRevision))
        this.dataCount(this.dataRuntimeStates + this.dataSecureIdentities, t('moonlight.moonlightsettingspage.294429', undefined, '运行与安全状态', this.i18nRevision))
      }.width('100%')
      Text(t('moonlight.moonlightsettingspage.732a42', undefined, '配对信任、主机证书和客户端私钥永远不会作为 Moonlight 云数据上传。', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2).lineHeight(AppType.caption.lineHeight)
        .width('100%').margin({ top: AppSpace.md })
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })

    Column() {
      this.cardTitle(t('moonlight.moonlightsettingspage.7cac5f', undefined, '分别处理', this.i18nRevision), t('moonlight.moonlightsettingspage.1d0676', undefined, '三个入口互不代替，也不会跳转到其他设置', this.i18nRevision))
      this.dataActionRow($r('sys.symbol.link'), t('moonlight.moonlightsettingspage.e4ae15', undefined, '停止 Moonlight 云同步', this.i18nRevision),
        t('moonlight.moonlightsettingspage.0f5121', undefined, '保留本机和云端数据，仅停止此设备未来上传与下载', this.i18nRevision), t('moonlight.moonlightsettingspage.a17f70', undefined, '停止', this.i18nRevision), false,
        this.dataSyncSelected && !this.dataBusy,
        (): void => { this.requestDataCommand('cancel_sync'); })
      this.cardDivider()
      this.dataActionRow($r('sys.symbol.cloud_fill'), t('moonlight.moonlightsettingspage.055eb1', undefined, '删除 Moonlight 云端数据', this.i18nRevision),
        t('moonlight.moonlightsettingspage.834732', undefined, '保留本机数据与安全身份；云端完成后自动停止同步', this.i18nRevision),
        this.dataCloudSchemaReady ? t('moonlight.moonlightsettingspage.e02ea8', undefined, '删除云端数据', this.i18nRevision) : t('moonlight.moonlightsettingspage.678957', undefined, '未就绪', this.i18nRevision), true,
        this.dataCloudSchemaReady && !this.dataBusy,
        (): void => { this.requestDataCommand('delete_cloud_data'); })
      this.cardDivider()
      this.dataActionRow($r('sys.symbol.ohos_trash'), t('moonlight.moonlightsettingspage.d53a6a', undefined, '删除 Moonlight 本地数据', this.i18nRevision),
        t('moonlight.moonlightsettingspage.808261', undefined, '先停止此设备同步，再删除本地记录、缓存、恢复状态与安全身份；云端副本保留', this.i18nRevision),
        t('moonlight.moonlightsettingspage.087ab2', undefined, '删除本机数据', this.i18nRevision), true, !this.dataBusy && this.dataStatusCode === '',
        (): void => { this.requestDataCommand('delete_local_data'); })
    }.width('100%').padding(AppSpace.cardPadding).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).margin({ bottom: AppSpace.lg })
  }

  @Builder private activeContent() {
    if (this.hostMode()) { this.hostScopeHeader() }
    if (this.section !== 'data') { this.liveSettingsPreview() }
    if (this.section === 'video') { this.videoContent() }
    else if (this.section === 'audio') { this.audioContent() }
    else if (this.section === 'input') { this.inputContent() }
    else if (this.section === 'networkSecurity') { this.networkContent() }
    else if (this.section === 'diagnostics') { this.diagnosticsContent() }
    else if (this.section === 'trust') { this.trustContent() }
    else { this.dataContent() }
  }

  @Builder private embeddedFooter() {
    if (this.section !== 'data' && !this.scopeSummaryVisible) {
      Column() {
        Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider).margin({ bottom: AppSpace.lg })
        AppButton({ label: this.unsaved() ? t('moonlight.moonlightsettingspage.cd5cd9', undefined, '保存更改', this.i18nRevision) : t('moonlight.moonlightsettingspage.cb84a9', undefined, '设置已保存', this.i18nRevision), kind: AppButtonKind.PRIMARY,
          buttonSize: AppButtonSize.LG, stretch: true,
          isEnabled: this.unsaved() && this.editingLease !== null,
          onTap: (): void => { this.save(); } })
      }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xl })
    }
  }

  build() {
    Column() {
      this.header()
      if (moonlightStatusText(this.saveCode) !== '') {
        Column() {
          AppBanner({ kind: AppBannerKind.WARNING, message: t('moonlight.moonlightsettingspage.dade68', undefined, '本地设置：', this.i18nRevision) + moonlightStatusText(this.saveCode) })
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.sm })
      }
      if (this.embedded && this.hostMode()) { this.sectionTabs() }
      if (this.scopeSummaryVisible) {
        this.hostScopeSummary()
      } else if (this.embedded) {
        Scroll() {
          Column() { this.activeContent() }.width('100%').constraintSize({ maxWidth: 720 })
            .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.xs,
              bottom: AppSpace.lg })
            .enabled(this.editingLease !== null).opacity(this.editingLease !== null ? 1 : 0.45)
        }.width('100%').height(0).layoutWeight(1)
          .align(Alignment.TopStart).scrollBar(BarState.Off)
        this.embeddedFooter()
      } else if (this.breakpoint === 'xl') {
        Row() {
          Scroll() {
            Column({ space: AppSpace.sm }) {
              ForEach(this.sections(), (item: MoonlightSettingsSection): void => {
                this.categoryButton(item)
              }, (item: MoonlightSettingsSection): string => item)
            }.width('100%')
          }.width(220).height('100%').scrollBar(BarState.Off)
          Scroll() {
            Column() { this.activeContent() }
              .width('100%').constraintSize({ maxWidth: 820 })
              .padding({ left: AppSpace.xxxl, right: AppSpace.huge - AppSpace.xs, bottom: AppSpace.huge - AppSpace.xs })
              .enabled(this.editingLease !== null).opacity(this.editingLease !== null ? 1 : 0.45)
          }.layoutWeight(1).height('100%').scrollBar(BarState.Off)
        }.width('100%').layoutWeight(1).padding({ left: AppSpace.xxxl })
      } else {
        this.sectionTabs()
        Scroll() {
          Column() { this.activeContent() }.width('100%').constraintSize({ maxWidth: 820 })
            .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.huge - AppSpace.xs })
            .enabled(this.editingLease !== null).opacity(this.editingLease !== null ? 1 : 0.45)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%').backgroundColor(this.embedded ? this.pal().sheetBg : this.pal().bg)
  }
}

@Entry
@Component
struct MoonlightSettingsPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @State closeRequest: number = 0;

  /** The system back gesture asks before dropping unsaved changes, like the back button. */
  onBackPress(): boolean {
    this.closeRequest++;
    return true;
  }

  build() {
    Column() {
      MoonlightSettingsSurface({ closeRequest: this.closeRequest })
    }.width('100%').height('100%')
  }
}
