import {
  MoonlightLaunchNetwork, moonlightLaunchNetwork, moonlightLaunchNetworkEquals, moonlightNetworkForHost
} from '../services/MoonlightLaunchNetwork';
import { SEARCH_CAPSULE_HEIGHT, SEARCH_CAPSULE_RADIUS, SEARCH_CAPSULE_TEXT, searchGlassShadow, searchGlassSheen } from '../common/SearchBarSurface';
import { ColorMetrics, LengthMetrics, display, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppMotion, AppTheme, Palette, themePalette } from '../common/Theme';
import {
  AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation
} from '../common/AppTokens';
import { appUiAccentInk, appUiButtonFill, appUiLayer } from '../common/AppUiColorPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../components/ui/AppButton';
import { AppIconButton, AppIconTone } from '../components/ui/AppIconButton';
import { AppToastKind, appConfirm, appSheetOptions, appToast } from '../components/ui/AppFeedback';
import { SlidingSegment } from '../components/SlidingSegment';
import { MoonlightBrandIcon } from '../components/moonlight/MoonlightBrandIcon';
import { MoonlightLaunchSheet } from '../components/moonlight/MoonlightLaunchSheet';
import { MoonlightCatalogDataSource } from '../datasources/MoonlightCatalogDataSource';
import {
  MoonlightEffectiveSettings,
  MoonlightHost,
  MoonlightProfile,
  MoonlightSettings,
  moonlightInputControlMode
} from '../model/MoonlightModels';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { CloudStore } from '../services/CloudStore';
import { AccountSessionLease } from '../services/AccountScopePolicy';
import { MoonlightHostLocalView, MoonlightLocalViewService } from '../services/MoonlightLocalViewService';
import { MoonlightAppArtworkFiles } from '../services/MoonlightAppArtworkFiles';
import {
  MoonlightAppArtworkPipeline,
  MoonlightArtworkResult,
  MoonlightArtworkTarget,
  moonlightArtworkOwnerDirectory
} from '../services/MoonlightAppArtworkPolicy';
import { MoonlightAppCacheService } from '../services/MoonlightAppCacheService';
import {
  MoonlightHostContext,
  MoonlightHostService,
  MoonlightHostServiceResult,
  MoonlightNativeApp,
  MoonlightNativeLaunchConfiguration
} from '../services/MoonlightHostService';
import { MoonlightSettingsLocalService } from '../services/MoonlightSettingsLocalService';
import { moonlightHostSettingsLayer, moonlightSettingsForHost } from '../services/hostsession/MoonlightHostSessionLookup';
import { hostSessionOverrides } from '../services/hostsession/HostSessionOverrideRuntime';
import { MoonlightSessionCoordinator } from '../services/MoonlightSessionCoordinator';
import {
  decodeMoonlightEffectiveSettings,
  encodeMoonlightEffectiveSettings,
  moonlightProfileSettingsLayer,
  resolveMoonlightHostProductSettings,
  resolveMoonlightProductSettings
} from '../services/MoonlightSettingsPolicy';
import {
  moonlightDecoderCapability,
  probeMoonlightHardwareDecoderCapabilities
} from
  '../services/MoonlightVideoCapabilityService';
import {
  moonlightInstallationId,
  moonlightSessionRecoveryId,
  moonlightOwnerScopeFingerprint
} from '../services/MoonlightRuntimeSupport';
import { MoonlightSessionRecoveryStore } from '../services/MoonlightSessionRecoveryStore';
import {
  MoonlightSessionRecoveryDecodeCode,
  MoonlightSessionRecoveryHostState,
  MoonlightSessionRecoveryMarker,
  moonlightSessionRecoveryHostState,
  moonlightSessionRecoveryRequiresRemoteReset
} from '../services/MoonlightSessionRecoveryPolicy';
import {
  MoonlightRuntimeOwnerTokenAllocator,
  moonlightLaunchConfiguration,
  moonlightRuntimeContext,
  moonlightSelectedHostAddress
} from '../services/MoonlightRuntimeContextFactory';
import {
  MoonlightCatalogFilter,
  MoonlightCatalogItem,
  MoonlightCatalogOperationKey,
  MoonlightCatalogPresentation,
  MoonlightRouteIdentity,
  createMoonlightCatalogOperationKey,
  filterMoonlightCatalogItems,
  moonlightCatalogHostReachable,
  moonlightCatalogGridColumnCount,
  moonlightCatalogOperationIsCurrent,
  moonlightCatalogPresentation,
  moonlightCatalogSheetHeight,
  moonlightAppRouteParams,
  moonlightHostRouteParams,
  moonlightProfileForApp,
  moonlightRecoverySheetDismissAllowed,
  moonlightRouteIdentity
} from '../services/MoonlightUiPolicy';
import { RemoteSessionWindowLauncher } from '../services/RemoteSessionWindowLauncher';
import { RemoteSessionWindowRequest } from '../services/RemoteSessionWindowPolicy';
import { RemoteSessionWindowAuthorizationService } from '../services/RemoteSessionWindowAuthorization';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nManifest.generated';
import { t, tr } from '../services/i18n/I18nService';

/** The catalog filter, in the order the capsule slider shows it. */
const CATALOG_FILTERS: MoonlightCatalogFilter[] = ['all', 'favorite', 'available', 'unavailable'];
const CATALOG_FILTER_LABELS: string[] = ['全部', '收藏', '可用', '缓存/不可用'];

interface MoonlightCatalogHostAction {
  result: MoonlightHostServiceResult;
  configuration: MoonlightNativeLaunchConfiguration;
  settings: MoonlightEffectiveSettings;
}

interface MoonlightMeteredApproval {
  network: MoonlightLaunchNetwork;
  lease: AccountSessionLease;
  hostId: string;
  appId: string;
}

class MoonlightLaunchFence {
  pageGeneration: number = 0;
  ownerScopeId: string = '';
  accountGeneration: number = 0;
  storeIdentity: string = '';
  storeInstanceId: number = 0;
  hostRecordId: string = '';
  serverUuid: string = '';
  appId: string = '';
  numericAppId: number = 0;
  hostAddress: string = '';
  ownerToken: number = 0;
  recoverySessionId: string = '';
}

/**
 * Non-secret launch ownership passed to the Sheet host only after Sunshine
 * has confirmed the application launch. The parent drains it from the outer
 * Catalog Sheet's onDisappear callback before presenting the stream page or
 * desktop window.
 */
export class MoonlightCatalogLaunchHandoff {
  routeParams: Record<string, Object> = {};
  hostId: string = '';
  title: string = '';
  ownerToken: number = 0;
  recoverySessionId: string = '';
}

function moonlightCatalogLaunchHandoffIsValid(
  handoff: MoonlightCatalogLaunchHandoff
): boolean {
  return handoff.hostId.trim() !== '' && handoff.title.trim() !== '' &&
    Number.isSafeInteger(handoff.ownerToken) && handoff.ownerToken > 0 &&
    handoff.recoverySessionId.trim() !== '';
}

/** Present a confirmed launch after every native Sheet in front of it is gone. */
export async function presentMoonlightCatalogLaunchHandoff(
  context: common.UIAbilityContext,
  isDesktopDevice: boolean,
  handoff: MoonlightCatalogLaunchHandoff
): Promise<boolean> {
  if (!moonlightCatalogLaunchHandoffIsValid(handoff)) { return false; }
  try {
    if (!isDesktopDevice) {
      await router.pushUrl({ url: 'pages/MoonlightStreamPage', params: handoff.routeParams });
      return true;
    }
    const authorizationToken: string =
      RemoteSessionWindowAuthorizationService.getInstance().issue(
        'moonlight', handoff.hostId, 'moonlight_preflight_complete');
    if (authorizationToken.length === 0) { return false; }
    const request: RemoteSessionWindowRequest = {
      target: 'moonlight_stream',
      protocol: 'moonlight',
      hostId: handoff.hostId,
      title: handoff.title,
      authorizationToken: authorizationToken,
      routeParams: handoff.routeParams
    };
    return await RemoteSessionWindowLauncher.open(context, request);
  } catch (error) {
    hilog.error(0x0014, 'MoonlightCatalog',
      'present launch destination failed desktop=' + (isDesktopDevice ? '1' : '0') +
      ' error=' + JSON.stringify(error));
    return false;
  }
}

/** Release a confirmed native launch if its post-Sheet destination cannot open. */
export function rejectMoonlightCatalogLaunchHandoff(
  context: common.UIAbilityContext,
  handoff: MoonlightCatalogLaunchHandoff
): void {
  const lease: AccountSessionLease | null =
    CloudStore.getInstance().currentAccountLease();
  if (lease !== null && CloudStore.getInstance().isLeaseCurrent(lease)) {
    const recoveryStore: MoonlightSessionRecoveryStore =
      new MoonlightSessionRecoveryStore();
    const recovery = recoveryStore.bind(context, lease, handoff.hostId);
    if (recovery.code === 'ready' && recovery.marker !== null &&
        recovery.marker.sessionId === handoff.recoverySessionId) {
      recoveryStore.update(handoff.recoverySessionId, {
        stage: 'terminal_uncertain', heartbeatAt: Date.now(),
        hostAppMayStillBeRunning: true, inputMayBeStuck: false,
        terminalAction: 'none'
      });
    }
  }
  new MoonlightHostService().disposeOwner(handoff.ownerToken);
}

@Component
struct MoonlightAppCard {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @Prop item: MoonlightCatalogItem = {
    id: '', hostId: '', appId: '', title: '', artworkLocalPath: '',
    available: false, stale: true, favorite: false, profileId: '',
    sortOrder: 0, lastCatalogAt: 0
  };
  @State private artworkFailed: boolean = false;
  /** The cover has decoded: it fades in over the surface placeholder instead of popping in. */
  @State private artworkLoaded: boolean = false;
  @State private pressed: boolean = false;
  @State private hovered: boolean = false;
  @Prop hostOnline: boolean = false;
  onMore: (item: MoonlightCatalogItem) => void = (_item: MoonlightCatalogItem): void => {};

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private usable(): boolean {
    return this.hostOnline && this.item.available && !this.item.stale;
  }

  private availabilityLabel(): string {
    if (!this.hostOnline) { return t('moonlight.moonlightappcatalogpage.4df53a', undefined, '主机离线', this.i18nRevision); }
    if (this.item.stale) { return t('moonlight.moonlightappcatalogpage.362b51', undefined, '目录已过期', this.i18nRevision); }
    return this.item.available ? t('moonlight.moonlightappcatalogpage.9188da', undefined, '可启动', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.08b11e', undefined, '主机未报告此应用', this.i18nRevision);
  }

  private cardFill(): string {
    if (this.pressed) { return appUiLayer(this.pal().card, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(this.pal().card, this.pal().hoverOverlay) : this.pal().card;
  }

  // Chips drawn over the cover art keep a fixed dark glass so they read over any picture.
  build() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        if (this.item.artworkLocalPath !== '' && !this.artworkFailed) {
          Image('file://' + this.item.artworkLocalPath).width('100%').height('100%')
            .objectFit(ImageFit.Cover)
            .opacity(this.artworkLoaded ? 1 : 0)
            .animation(AppMotion.ease(AppMotion.quick))
            .onComplete((): void => { this.artworkLoaded = true; })
            .onError((): void => { this.artworkFailed = true; })
        } else {
          Column() {
            MoonlightBrandIcon({ iconSize: AppSize.iconXl + AppSpace.md, tint: appUiAccentInk(this.accentColor, this.pal().text),
              accessibilityLabel: this.item.title + t('moonlight.moonlightappcatalogpage.84318b', undefined, ' 默认封面', this.i18nRevision) })
            Text(this.item.title.substring(0, Math.min(2, this.item.title.length)))
              .fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.pal().text2)
              .margin({ top: AppSpace.lg })
          }
        }
        Row() {
          if (this.item.favorite) {
            SymbolGlyph($r('sys.symbol.star_fill')).fontSize(AppSize.iconXs + 1).fontColor(['#FFD45C'])
              .padding(AppSpace.sm + 1).backgroundColor('rgba(14,18,28,0.66)').borderRadius(AppRadius.lg)
              .accessibilityText(t('moonlight.moonlightappcatalogpage.2d2cda', undefined, '已收藏', this.i18nRevision))
          }
          Blank().layoutWeight(1)
          Button() { Text('⋯').fontSize(AppType.title3.size).fontColor('#FFFFFF') }
            .width(AppSize.controlSm + AppSpace.xxs).height(AppSize.controlSm + AppSpace.xxs)
            .borderRadius(AppRadius.full).backgroundColor('rgba(14,18,28,0.66)')
            .responseRegion({ x: -5, y: -5, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
            .focusBox({
              margin: LengthMetrics.vp(AppStroke.thin),
              strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
              strokeWidth: LengthMetrics.vp(AppStroke.focus)
            })
            .onClick((): void => { this.onMore(this.item); }).accessibilityText(t('moonlight.moonlightappcatalogpage.77836d', undefined, '更多操作', this.i18nRevision))
        }.width('100%').position({ x: 0, y: 0 }).padding(AppSpace.md + 2)
        if (!this.usable()) {
          // Pinned to the cover's bottom-left corner by layout, not by a y offset tied to the cover height.
          Column() {
            Text(!this.hostOnline ? t('moonlight.moonlightappcatalogpage.211357', undefined, '离线', this.i18nRevision) : (this.item.stale ? t('moonlight.moonlightappcatalogpage.6cdba4', undefined, '缓存', this.i18nRevision) : t('moonlight.moonlightphysicalcontrollers.beff4a', undefined, '不可用', this.i18nRevision)))
              .fontSize(AppType.micro.size).fontColor('#FFFFFF')
              .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
              .backgroundColor('rgba(14,18,28,0.72)').borderRadius(AppRadius.full)
          }.width('100%').height('100%').justifyContent(FlexAlign.End).alignItems(HorizontalAlign.Start)
            .padding(AppSpace.md + 2).hitTestBehavior(HitTestMode.Transparent)
        }
      }.width('100%').height(200).backgroundColor(this.pal().surface)

      Column() {
        Text(this.item.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .fontFamily(AppTheme.fontFamily).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').onClick((): void => { this.onMore(this.item); })
        Text(this.item.profileId === '' ? t('moonlight.moonlightappcatalogpage.f28956', undefined, '使用主机默认设置', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.a5d6e0', undefined, '已保存应用配置', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%').margin({ top: AppSpace.xs })
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Blank().layoutWeight(1)
        Row() {
          Text(this.availabilityLabel())
            .fontSize(AppType.caption.size).fontColor(this.usable() ? this.pal().success : this.pal().text3)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          AppButton({
            label: t('moonlight.moonlightappcatalogpage.ebd26d', undefined, '启动', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM, isEnabled: this.usable(),
            a11yLabel: t('moonlight.moonlightappcatalogpage.007aff', undefined, '启动 ', this.i18nRevision) + this.item.title,
            onTap: (): void => { this.onMore(this.item); }
          })
        }.width('100%').margin({ top: AppSpace.sm })
      }.width('100%').height(124).padding(AppSpace.lg)
    }.width('100%').height(324).backgroundColor(this.cardFill()).borderRadius(AppRadius.xxl)
      .clip(true).border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .shadow(appElevation(AppElevationLevel.LOW, this.theme !== 'light'))
      .opacity(this.usable() ? 1 : 0.78)
      .scale(this.pressed ? { x: 0.97, y: 0.97 } : { x: 1, y: 1 })
      .animation(AppMotion.ease(AppMotion.instant))
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.thin),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .onHover((isHover: boolean): void => { this.hovered = isHover; })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.pressed = true; }
        if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
      })
      .onClick((): void => { this.onMore(this.item); })
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.item.title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + (this.usable() ? t('moonlight.moonlightappcatalogpage.9188da', undefined, '可启动', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.bd15b2', undefined, '当前不可用', this.i18nRevision)))
  }
}

@Component
export struct MoonlightAppCatalogSurface {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('topRectHeight') topRectHeight: number = 0;
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @Prop embedded: boolean = false;
  @Prop requestedHostId: string = '';
  @State hostId: string = '';
  @State host: MoonlightHost | null = null;
  @State paired: boolean = false;
  @State allItems: MoonlightCatalogItem[] = [];
  @State query: string = '';
  @State filter: MoonlightCatalogFilter = 'all';
  @State statusCode: string = 'loading';
  @State refreshing: boolean = false;
  @State hostOnline: boolean = false;
  @State hostBusy: boolean = false;
  @State catalogPartial: boolean = false;
  @State visibleItemCount: number = 0;
  @State selectedItem: MoonlightCatalogItem | null = null;
  @State showLaunchSheet: boolean = false;
  @State launching: boolean = false;
  @State launchFeedback: string = '';
  @State launchSettingsEncoded: string = '';
  @State currentNetworkMetered: boolean = false;
  @State networkMeteringUnknown: boolean = false;
  @State networkIdentityAvailable: boolean = false;
  @State meteredApprovedOnce: boolean = false;
  @State showRecoverySheet: boolean = false;
  @State recoveryChecking: boolean = false;
  @State recoveryActing: boolean = false;
  @State recoveryDecodeCode: MoonlightSessionRecoveryDecodeCode = 'absent';
  @State recoveryHostState: MoonlightSessionRecoveryHostState = 'host_unreachable';
  private recoveryMarker: MoonlightSessionRecoveryMarker | null = null;
  private recoveryLease: AccountSessionLease | null = null;
  /** Saved per-app profiles of this host; their overrides layer over the account settings at launch. */
  private profiles: MoonlightProfile[] = [];
  /** The catalog owner kept alive for its artwork reads (native requires the catalog's own owner and generation). */
  private artworkOwnerToken: number = 0;
  private readonly artwork: MoonlightAppArtworkPipeline = new MoonlightAppArtworkPipeline(
    new MoonlightAppArtworkFiles(), new MoonlightAppCacheService(CloudStore.getInstance()));
  private readonly dataSource: MoonlightCatalogDataSource = new MoonlightCatalogDataSource();
  private readonly viewService: MoonlightLocalViewService =
    new MoonlightLocalViewService(CloudStore.getInstance());
  private readonly hostService: MoonlightHostService = new MoonlightHostService();
  private readonly settingsService: MoonlightSettingsLocalService =
    new MoonlightSettingsLocalService(CloudStore.getInstance());
  private readonly recoveryStore: MoonlightSessionRecoveryStore =
    new MoonlightSessionRecoveryStore();
  private pageActive: boolean = false;
  private ownerScopeId: string = '';
  private refreshGeneration: number = 0;
  private busyRefreshRetries: number = 0;
  private refreshTimer: number = -1;
  private currentRefresh: MoonlightCatalogOperationKey | null = null;
  private activeRefreshOwnerToken: number = 0;
  private serverCertificateSha256: string = '';
  private launchGeneration: number = 0;
  private activeLaunchFence: MoonlightLaunchFence | null = null;
  private launchNetwork: MoonlightLaunchNetwork | null = null;
  private meteredApproval: MoonlightMeteredApproval | null = null;
  private pendingLaunchSheetAction: string = '';
  private pendingLaunchHandoff: MoonlightCatalogLaunchHandoff | null = null;
  private pendingRecoveryLaunchHandoff: MoonlightCatalogLaunchHandoff | null = null;
  onClose: () => void = (): void => {};
  onOpenSettings: () => void = (): void => {};
  onOpenHostDetail: () => void = (): void => {};
  onLaunchRequested: (handoff: MoonlightCatalogLaunchHandoff) => void =
    (_handoff: MoonlightCatalogLaunchHandoff): void => {};
  onDismissAllowedChanged: (allowed: boolean) => void = (_allowed: boolean): void => {};

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private topSafeHeight(): number {
    // Native Sheets already live inside the safe area. Reapplying the window
    // status-bar inset creates a large blank strip at the top on Pad.
    if (this.embedded) { return 0; }
    return this.topRectHeight > 0 ? px2vp(this.topRectHeight) : AppTheme.layout.statusBarH;
  }

  private columns(): string {
    const count: number = this.columnCount();
    if (count === 1) { return '1fr'; }
    if (count === 2) { return '1fr 1fr'; }
    if (count === 3) { return '1fr 1fr 1fr'; }
    if (count === 4) { return '1fr 1fr 1fr 1fr'; }
    return '1fr 1fr 1fr 1fr 1fr';
  }

  private columnCount(): number {
    return moonlightCatalogGridColumnCount(
      this.breakpoint, this.embedded, this.visibleItemCount);
  }

  private catalogSurfaceHeight(): number | string {
    if (!this.embedded) { return '100%'; }
    return moonlightCatalogSheetHeight(
      this.visibleItemCount, this.columnCount(), this.topSafeHeight());
  }

  aboutToAppear(): void {
    hostSessionOverrides(getContext(this) as common.UIAbilityContext); // the host's own settings apply to every start here
    this.pageActive = true;
    this.setEmbeddedDismissAllowed(true);
    if (this.embedded) {
      this.hostId = this.requestedHostId.trim();
    } else {
      const params: Record<string, Object> = router.getParams() as Record<string, Object>;
      const route: MoonlightRouteIdentity = moonlightRouteIdentity(params);
      this.hostId = route.valid ? route.hostId : '';
    }
    this.loadLocal();
    // Pairing is only the local trust state. Revalidate the Sunshine endpoint
    // in the background as soon as the catalog page is shown, so the host card
    // never enters a launch flow with a stale reachability decision. The
    // launch BindSheet remains on this page while this handshake runs.
    this.scheduleBackgroundAuthentication();
  }

  aboutToDisappear(): void {
    this.pageActive = false;
    this.setEmbeddedDismissAllowed(true);
    this.invalidateRefresh();
    this.launchGeneration += 1;
    const ownerToken: number = this.activeLaunchFence === null ? 0 :
      this.activeLaunchFence.ownerToken;
    this.activeLaunchFence = null;
    this.launching = false;
    this.clearMeteredApproval();
    if (ownerToken > 0) { this.hostService.disposeOwner(ownerToken); }
    this.releaseArtworkOwner();
  }

  private releaseArtworkOwner(): void {
    const ownerToken: number = this.artworkOwnerToken;
    this.artworkOwnerToken = 0;
    if (ownerToken > 0) { this.hostService.disposeOwner(ownerToken); }
  }

  /**
   * After a successful catalog read: download missing app artwork with the same owner and generation (at most three
   * at a time, each checked as a PNG/JPEG of at most 2 MiB), then drop files no cache row references any more.
   */
  private async fetchMissingArtwork(context: MoonlightHostContext, lease: AccountSessionLease): Promise<void> {
    const ownerToken: number = context.ownerToken;
    try {
      let root: string = '';
      try { root = (getContext(this) as common.UIAbilityContext).filesDir; } catch (_error) { root = ''; }
      const directory: string = moonlightArtworkOwnerDirectory(root, moonlightOwnerScopeFingerprint(lease.ownerScopeId));
      if (directory === '' || this.host === null) { return; }
      const hostId: string = this.host.id;
      const targets: MoonlightCatalogItem[] = this.allItems.filter((item: MoonlightCatalogItem): boolean =>
        item.available && item.artworkLocalPath === '' && Number.isSafeInteger(Number(item.appId)) &&
        Number(item.appId) > 0).slice(0, 48);
      const results: MoonlightArtworkResult[] = await Promise.all(targets.map(
        (item: MoonlightCatalogItem): Promise<MoonlightArtworkResult> => this.artwork.fetchAppAsset(lease, hostId,
          { id: item.id, appId: item.appId } as MoonlightArtworkTarget, directory, async (): Promise<ArrayBuffer | null> => {
            if (!this.pageActive || this.artworkOwnerToken !== ownerToken ||
                !CloudStore.getInstance().isLeaseCurrent(lease)) { return null; }
            const fetched: MoonlightHostServiceResult =
              await this.hostService.asset(context, Number(item.appId), context.generation);
            return fetched.ok && fetched.nativeResult !== null ? fetched.nativeResult.asset : null;
          }, (): number => Date.now())));
      const rows = CloudStore.getInstance().loadMoonlightAppCacheEntries(lease);
      if (rows !== null && CloudStore.getInstance().isLeaseCurrent(lease)) { this.artwork.sweep(directory, rows); }
      if (this.pageActive && results.some((result: MoonlightArtworkResult): boolean => result.code === 'ok')) {
        this.loadLocal();
      }
    } finally {
      if (this.artworkOwnerToken === ownerToken) { this.releaseArtworkOwner(); }
    }
  }

  private setEmbeddedDismissAllowed(allowed: boolean): void {
    if (this.embedded) { this.onDismissAllowedChanged(allowed); }
  }

  onPageShow(): void {
    if (this.hostId !== '') {
      this.loadLocal();
      this.scheduleBackgroundAuthentication();
    }
  }

  private scheduleBackgroundAuthentication(): void {
    setTimeout((): void => {
      if (!this.pageActive || this.hostId === '' || this.ownerScopeId === '' ||
          this.refreshing) { return; }
      this.performCatalogRefresh(false).catch((): void => {
        // The cached catalog remains usable; the status banner reflects that
        // the host is not currently reachable without interrupting the page.
        if (this.pageActive) {
          this.refreshing = false;
          this.currentRefresh = null;
          this.hostOnline = false;
          this.hostBusy = false;
        }
      });
    }, 0);
  }

  private loadLocal(): void {
    if (this.hostId === '') { this.statusCode = 'invalid_route'; return; }
    const view: MoonlightHostLocalView = this.viewService.loadHost(this.hostId, Date.now());
    if (!view.ok || view.host === null) {
      this.statusCode = view.code;
      this.host = null;
      this.ownerScopeId = '';
      this.serverCertificateSha256 = '';
      this.allItems = [];
      this.profiles = [];
      this.recoveryLease = null;
      this.applyFilter();
      return;
    }
    this.host = view.host;
    this.profiles = view.profiles;
    this.ownerScopeId = view.lease === null ? '' : view.lease.ownerScopeId;
    this.paired = view.paired;
    this.serverCertificateSha256 = view.serverCertificateSha256;
    this.allItems = view.catalogItems;
    this.statusCode = view.code;
    this.applyFilter();
    this.inspectRecoveryMarker();
  }

  private inspectRecoveryMarker(showNow: boolean = false): void {
    // Refreshing the app list can race this view's own recovery marker. Only
    // a marker from an earlier view belongs in the recovery panel.
    if (this.activeLaunchFence !== null) { return; }
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    let context: common.UIAbilityContext | null = null;
    try { context = getContext(this) as common.UIAbilityContext; } catch (_error) {}
    if (lease === null || context === null ||
        !CloudStore.getInstance().isLeaseCurrent(lease)) {
      this.recoveryLease = null;
      return;
    }
    const decoded = this.recoveryStore.bind(context, lease, this.hostId);
    this.recoveryLease = lease;
    this.recoveryDecodeCode = decoded.code;
    this.recoveryMarker = decoded.marker;
    if (decoded.code === 'corrupt' || decoded.code === 'too_new') {
      this.showRecoverySheet = true;
      return;
    }
    if (decoded.code === 'ready' && decoded.marker !== null &&
        decoded.marker.hostId === this.hostId) {
      if (showNow) { this.showRecoverySheet = true; }
      this.recoveryHostState = 'host_unreachable';
      this.verifyRecoveryHostState().catch((): void => {
        this.recoveryChecking = false;
        this.recoveryHostState = 'host_unreachable';
      }).then((): void => {
        if (!this.pageActive || this.recoveryMarker === null || this.activeLaunchFence !== null) { return; }
        // The host confirmed the app is gone, so there is nothing to resume or to ask about.
        if (this.recoveryHostState === 'host_stopped') {
          this.clearStoppedRecovery();
        } else {
          this.showRecoverySheet = true;
        }
      });
      return;
    }
    this.showRecoverySheet = false;
  }

  /**
   * True when nothing stands in the way of starting `appId`: the host confirmed the interrupted session's app has
   * stopped, or is still running this same app, which Start then resumes. The local record is removed.
   */
  private async settleStoppedRecovery(marker: MoonlightSessionRecoveryMarker, appId: string): Promise<boolean> {
    this.recoveryDecodeCode = 'ready';
    this.recoveryMarker = marker;
    this.recoveryHostState = 'host_unreachable';
    this.launching = true;
    try {
      await this.verifyRecoveryHostState();
    } catch (_error) {
      this.recoveryHostState = 'host_unreachable';
    } finally {
      this.recoveryChecking = false;
      this.launching = false;
    }
    // Read through a call: the awaited check changes this state, which the compiler cannot see.
    const state: MoonlightSessionRecoveryHostState = this.currentRecoveryHostState();
    const resumable: boolean = state === 'matching_app_running' && marker.appId === appId;
    if ((state !== 'host_stopped' && !resumable) || !this.recoveryStore.clear(marker.sessionId)) { return false; }
    this.recoveryMarker = null;
    this.recoveryDecodeCode = 'absent';
    this.showRecoverySheet = false;
    return true;
  }

  private currentRecoveryHostState(): MoonlightSessionRecoveryHostState { return this.recoveryHostState; }

  private async verifyRecoveryHostState(): Promise<void> {
    if (this.recoveryChecking || this.recoveryActing || this.host === null ||
        this.recoveryMarker === null) { return; }
    const marker: MoonlightSessionRecoveryMarker = this.recoveryMarker;
    const appId: number = Number.parseInt(marker.appId, 10);
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    if (lease === null || !CloudStore.getInstance().isLeaseCurrent(lease) ||
        !Number.isSafeInteger(appId) || appId <= 0) {
      this.recoveryHostState = 'host_unreachable';
      return;
    }
    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const generation: number = Math.max(1, ++this.launchGeneration);
    const settings: MoonlightSettings = this.hostSettings();
    const context: MoonlightHostContext | null = this.runtimeContext(
      this.host, lease, ownerToken, generation,
      this.serverCertificateSha256, settings);
    if (context === null) {
      this.hostService.disposeOwner(ownerToken);
      this.recoveryHostState = 'host_unreachable';
      return;
    }
    this.recoveryChecking = true;
    let result: MoonlightHostServiceResult | null = null;
    try {
      // userConfirmedTermination=false is the existing read-only Host Control
      // preflight. It never quits an app.
      result = await this.hostService.quit(context, appId, false);
    } finally {
      this.hostService.disposeOwner(ownerToken);
      this.recoveryChecking = false;
    }
    const current = this.recoveryStore.snapshot();
    if (!this.pageActive || current.code !== 'ready' || current.marker === null ||
        current.marker.sessionId !== marker.sessionId || result === null) { return; }
    this.recoveryMarker = current.marker;
    this.recoveryHostState = moonlightSessionRecoveryHostState(
      result.code, result.nativeResult !== null && result.nativeResult.idempotent);
  }

  private recoveryStateLabel(): string {
    if (this.recoveryDecodeCode === 'corrupt') {
      return t('moonlight.moonlightappcatalogpage.fac56e', undefined, '本机会话恢复记录已损坏，无法安全判断上次会话状态。重置只删除本机恢复提示，不会结束 Sunshine 主机上的应用。', this.i18nRevision);
    }
    if (this.recoveryDecodeCode === 'too_new') {
      return t('moonlight.moonlightappcatalogpage.1805cf', undefined, '这条本机会话恢复记录来自更高版本。建议保留记录并升级应用；只有确认不再需要恢复时才强制重置。', this.i18nRevision);
    }
    if (this.recoveryChecking) { return t('moonlight.moonlightappcatalogpage.299805', undefined, '正在核对主机当前应用…', this.i18nRevision); }
    if (this.recoveryHostState === 'matching_app_running') {
      return t('moonlight.moonlightappcatalogpage.295829', undefined, '主机仍在运行该应用，可安全恢复串流或结束主机应用。', this.i18nRevision);
    }
    if (this.recoveryHostState === 'host_stopped') {
      return t('moonlight.moonlightappcatalogpage.b740fb', undefined, '主机已停止该应用，可清除这条本地恢复记录。', this.i18nRevision);
    }
    if (this.recoveryHostState === 'different_app_running') {
      return t('moonlight.moonlightappcatalogpage.3ccbb9', undefined, '主机正在运行另一个应用，本应用不会被自动结束。', this.i18nRevision);
    }
    return t('moonlight.moonlightappcatalogpage.8c5ca2', undefined, '暂时无法确认主机状态；恢复记录会继续保留。', this.i18nRevision);
  }

  private async resumeRecoveredSession(): Promise<void> {
    if (this.recoveryActing || this.recoveryChecking ||
        this.recoveryHostState !== 'matching_app_running' ||
        this.host === null || this.recoveryMarker === null) { return; }
    const previousMarker: MoonlightSessionRecoveryMarker = this.recoveryMarker;
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    let uiContext: common.UIAbilityContext;
    try {
      uiContext = getContext(this) as common.UIAbilityContext;
    } catch (_error) {
      appToast(t('moonlight.moonlightappcatalogpage.619e7e', undefined, '无法更新会话恢复记录', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (lease === null || !CloudStore.getInstance().isLeaseCurrent(lease)) { return; }
    if (!MoonlightSessionCoordinator.getInstance().reconcileNativeTerminalReceipt()) {
      appToast(t('moonlight.moonlightappcatalogpage.e56a69', undefined, '上一个 Moonlight 会话仍在关闭，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    // reconcileNativeTerminalReceipt() can synchronously prove that the old
    // local disconnect completed and remove its durable recovery marker. The
    // catalog component may still hold the pre-reconcile projection, though.
    // Rebind before mutating Sunshine and create a fresh recovery owner when
    // the old marker was cleanly cleared; otherwise the new Stream page would
    // reject the confirmed /resume and Sunshine would wait ten seconds for an
    // RTSP client that can never start.
    const rebound = this.recoveryStore.bind(uiContext, lease, this.hostId);
    let marker: MoonlightSessionRecoveryMarker | null = null;
    if (rebound.code === 'ready' && rebound.marker !== null &&
        rebound.marker.sessionId === previousMarker.sessionId &&
        rebound.marker.hostId === previousMarker.hostId &&
        rebound.marker.appId === previousMarker.appId) {
      marker = rebound.marker;
    } else if (rebound.code === 'absent') {
      marker = this.recoveryStore.begin({
        sessionId: moonlightSessionRecoveryId(),
        hostId: previousMarker.hostId,
        profileId: previousMarker.profileId,
        appId: previousMarker.appId
      }, Date.now());
    }
    if (marker === null) {
      this.recoveryDecodeCode = rebound.code;
      this.recoveryMarker = rebound.marker;
      this.showRecoverySheet = rebound.code !== 'absent';
      appToast(rebound.code === 'absent' ?
          t('moonlight.moonlightappcatalogpage.307142', undefined, '无法准备新的会话恢复记录，请重试', this.i18nRevision) :
          t('moonlight.moonlightappcatalogpage.1d3b06', undefined, '会话恢复状态已变化，请重新确认', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.recoveryDecodeCode = 'ready';
    this.recoveryMarker = marker;
    const numericAppId: number = Number.parseInt(marker.appId, 10);
    const effective: MoonlightEffectiveSettings = this.productSettings(
      this.settingsService.load().settings, marker.appId);
    if (!this.codecAvailableOnDevice(effective) || !Number.isSafeInteger(numericAppId) || numericAppId <= 0 ||
        !CloudStore.getInstance().isLeaseCurrent(lease)) { return; }
    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const generation: number = Math.max(1, ++this.launchGeneration);
    const context: MoonlightHostContext | null = this.runtimeContext(
      this.host, lease, ownerToken, generation,
      this.serverCertificateSha256, effective.effective);
    const hostAddress: string = this.selectedHostAddress(this.host, effective.effective);
    if (context === null || hostAddress === '') {
      this.hostService.disposeOwner(ownerToken);
      return;
    }
    this.setEmbeddedDismissAllowed(false);
    this.recoveryActing = true;
    const recoveryAppId: string = marker.appId;
    const recoverySessionId: string = marker.sessionId;
    const current = (): boolean => this.pageActive && CloudStore.getInstance().isLeaseCurrent(lease) &&
      this.recoveryMarker?.sessionId === recoverySessionId;
    const action: MoonlightCatalogHostAction = await this.launchWithHostCodec(
      context, numericAppId, true, effective, current);
    const result: MoonlightHostServiceResult = action.result;
    if (!current()) {
      this.hostService.disposeOwner(ownerToken);
      this.recoveryActing = false;
      this.setEmbeddedDismissAllowed(true);
      return;
    }
    if (!result.ok || result.nativeResult === null) {
      if (!this.launchDefinitelyDidNotMutate(result)) { this.markLaunchUncertain(marker.sessionId); }
      this.hostService.disposeOwner(ownerToken);
      this.recoveryActing = false;
      this.setEmbeddedDismissAllowed(true);
      appToast(this.launchFailureMessage(result, effective.requested), AppToastKind.ERROR);
      return;
    }
    this.recoveryStore.update(marker.sessionId, {
      stage: 'host_launch_confirmed', heartbeatAt: Date.now(),
      hostAppMayStillBeRunning: true,
      inputMayBeStuck: marker.inputMayBeStuck,
      terminalAction: 'none'
    });
    const params: Record<string, Object> | null =
      moonlightAppRouteParams(marker.hostId, marker.appId);
    if (params === null) {
      this.hostService.disposeOwner(ownerToken);
      this.recoveryActing = false;
      this.setEmbeddedDismissAllowed(true);
      return;
    }
    params['launchRequestId'] = result.key.requestId;
    params['launchGeneration'] = result.key.generation;
    params['launchOwnerToken'] = result.key.ownerToken;
    params['serverUuid'] = this.host.serverUuid;
    params['numericAppId'] = numericAppId;
    params['hostAddress'] = hostAddress;
    params['streamWidth'] = action.configuration.width as number;
    params['streamHeight'] = action.configuration.height as number;
    params['moonlightEffectiveSettings'] = encodeMoonlightEffectiveSettings(action.settings);
    params['launchOwnerScopeFingerprint'] = moonlightOwnerScopeFingerprint(lease.ownerScopeId);
    params['launchAccountGeneration'] = lease.generation;
    params['launchInstallationId'] = moonlightInstallationId(lease.storeIdentity);
    params['launchStoreInstanceId'] = lease.storeInstanceId;
    params['moonlightRecoverySessionId'] = marker.sessionId;
    params['resetRemoteInputBeforeAdmission'] =
      moonlightSessionRecoveryRequiresRemoteReset(marker);
    const recoveredAppId: string = marker.appId;
    const appTitle: string = this.allItems.find(
      (item: MoonlightCatalogItem): boolean => item.appId === recoveredAppId)?.title || recoveredAppId;
    const handoff: MoonlightCatalogLaunchHandoff = new MoonlightCatalogLaunchHandoff();
    handoff.routeParams = params;
    handoff.hostId = marker.hostId;
    handoff.title = (this.host.displayName || 'Moonlight') + ' — ' + appTitle;
    handoff.ownerToken = ownerToken;
    handoff.recoverySessionId = marker.sessionId;
    this.pendingRecoveryLaunchHandoff = handoff;
    this.recoveryActing = false;
    this.setEmbeddedDismissAllowed(true);
    this.showRecoverySheet = false;
    if (this.embedded) { this.handleRecoverySheetDisappear(); }
  }

  private async quitRecoveredHostApp(): Promise<void> {
    if (this.recoveryActing || this.recoveryChecking ||
        this.recoveryHostState !== 'matching_app_running' ||
        this.host === null || this.recoveryMarker === null) { return; }
    const marker: MoonlightSessionRecoveryMarker = this.recoveryMarker;
    const appId: number = Number.parseInt(marker.appId, 10);
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    if (lease === null || !Number.isSafeInteger(appId) || appId <= 0 ||
        !CloudStore.getInstance().isLeaseCurrent(lease)) { return; }
    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const context: MoonlightHostContext | null = this.runtimeContext(
      this.host, lease, ownerToken, Math.max(1, ++this.launchGeneration),
      this.serverCertificateSha256, this.hostSettings());
    if (context === null) { this.hostService.disposeOwner(ownerToken); return; }
    this.setEmbeddedDismissAllowed(false);
    this.recoveryActing = true;
    const result: MoonlightHostServiceResult = await this.hostService.quit(context, appId, true);
    this.hostService.disposeOwner(ownerToken);
    this.recoveryActing = false;
    this.setEmbeddedDismissAllowed(true);
    if (result.ok && this.recoveryStore.clear(marker.sessionId)) {
      this.recoveryMarker = null;
      this.recoveryDecodeCode = 'absent';
      this.showRecoverySheet = false;
      appToast(t('moonlight.moonlightappcatalogpage.0bd7da', undefined, '主机应用已结束，恢复记录已清除', this.i18nRevision), AppToastKind.SUCCESS);
      return;
    }
    appToast(t('moonlight.moonlightappcatalogpage.dea98d', undefined, '未能确认主机应用已结束', this.i18nRevision), AppToastKind.ERROR);
    await this.verifyRecoveryHostState();
  }

  private clearStoppedRecovery(): void {
    const marker: MoonlightSessionRecoveryMarker | null = this.recoveryMarker;
    if (marker === null || (this.recoveryHostState !== 'host_stopped' &&
        this.recoveryHostState !== 'different_app_running')) { return; }
    if (this.recoveryStore.clear(marker.sessionId)) {
      this.recoveryMarker = null;
      this.recoveryDecodeCode = 'absent';
      this.showRecoverySheet = false;
    }
  }

  private confirmUnreadableRecoveryReset(): void {
    const expectedCode: MoonlightSessionRecoveryDecodeCode = this.recoveryDecodeCode;
    if (this.recoveryActing ||
        (expectedCode !== 'corrupt' && expectedCode !== 'too_new')) { return; }
    const title: string = expectedCode === 'too_new' ?
      t('moonlight.moonlightappcatalogpage.ffddd2', undefined, '强制重置更高版本记录？', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.5ff23f', undefined, '重置损坏的恢复记录？', this.i18nRevision);
    const message: string = expectedCode === 'too_new' ?
      t('moonlight.moonlightappcatalogpage.950c9e', undefined, '建议先升级应用。继续只会删除当前账号保存在本机的 Moonlight 恢复提示；不会结束主机应用，也不会删除主机、配对或设置。', this.i18nRevision) :
      t('moonlight.moonlightappcatalogpage.171bcf', undefined, '继续只会删除当前账号保存在本机的 Moonlight 恢复提示；不会结束主机应用，也不会删除主机、配对或设置。', this.i18nRevision);
    appConfirm({
      title: title,
      message: message,
      cancelLabel: expectedCode === 'too_new' ? t('moonlight.moonlightappcatalogpage.f7a21a', undefined, '保留并稍后升级', this.i18nRevision) : t('moonlight.moonlightconnectstageoverlay.4d0b46', undefined, '取消', this.i18nRevision),
      confirmLabel: t('moonlight.moonlightappcatalogpage.820ff5', undefined, '重置本机记录', this.i18nRevision),
      destructive: true
    }).then((confirmed: boolean): void => {
      if (confirmed) { this.clearUnreadableRecovery(expectedCode); }
    });
  }

  private clearUnreadableRecovery(
    expectedCode: MoonlightSessionRecoveryDecodeCode
  ): void {
    const lease: AccountSessionLease | null = this.recoveryLease;
    const snapshot = this.recoveryStore.snapshot();
    if (!this.pageActive || this.recoveryActing || lease === null ||
        !CloudStore.getInstance().isLeaseCurrent(lease) ||
        snapshot.code !== expectedCode ||
        (expectedCode !== 'corrupt' && expectedCode !== 'too_new')) {
      appToast(t('moonlight.moonlightappcatalogpage.a55889', undefined, '账号或恢复记录已变化，请重新进入页面', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.recoveryActing = true;
    const cleared: boolean = this.recoveryStore.clearUnreadable();
    this.recoveryActing = false;
    if (!cleared) {
      appToast(t('moonlight.moonlightappcatalogpage.ace209', undefined, '本机恢复记录重置失败，原记录已保留', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.recoveryMarker = null;
    this.recoveryLease = null;
    this.recoveryDecodeCode = 'absent';
    this.showRecoverySheet = false;
    appToast(t('moonlight.moonlightappcatalogpage.00e48a', undefined, '本机恢复记录已重置', this.i18nRevision), AppToastKind.SUCCESS);
  }

  private applyFilter(): void {
    const items = this.allItems;
    const filtered: MoonlightCatalogItem[] = filterMoonlightCatalogItems(
      items, this.query, this.filter);
    // LazyForEach's IDataSource count is not an observed ArkUI property. Keep
    // a state-owned count so the empty/grid branch changes after a refresh.
    this.visibleItemCount = filtered.length;
    this.dataSource.replaceAll(filtered);
  }

  private presentation(): MoonlightCatalogPresentation {
    let staleCount: number = 0;
    let unavailableCount: number = 0;
    for (let i = 0; i < this.allItems.length; i++) {
      if (this.allItems[i].stale) { staleCount++; }
      if (!this.allItems[i].available) { unavailableCount++; }
    }
    return moonlightCatalogPresentation(
      this.allItems.length, staleCount, unavailableCount,
      this.hostOnline || this.refreshing, this.refreshing, this.hostBusy,
      this.statusCode === 'cache_read_failed', this.catalogPartial || unavailableCount > 0);
  }

  private requestRefresh(): void {
    this.performCatalogRefresh().catch((): void => {
      if (this.pageActive) {
        this.refreshing = false;
        this.currentRefresh = null;
        this.hostOnline = false;
        this.hostBusy = false;
        this.catalogPartial = false;
        appToast(t('moonlight.moonlightappcatalogpage.6a12b8', undefined, '应用目录刷新失败，已保留本地缓存', this.i18nRevision), AppToastKind.ERROR);
      }
    });
  }

  private async performCatalogRefresh(showToast: boolean = true): Promise<void> {
    if (this.refreshing || !this.pageActive || this.ownerScopeId === '') { return; }
    const hostValue: MoonlightHost | null = this.host;
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    if (hostValue === null || lease === null ||
        !CloudStore.getInstance().isLeaseCurrent(lease)) {
      if (showToast) {
        appToast(t('moonlight.moonlightappcatalogpage.ac1741', undefined, '账号数据已切换，请重新进入页面', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    }
    this.refreshGeneration += 1;
    const generation: number = Math.max(1, this.refreshGeneration);
    const key: MoonlightCatalogOperationKey | null = createMoonlightCatalogOperationKey(
      this.ownerScopeId, this.hostId, this.refreshGeneration);
    if (key === null) { return; }
    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const settings: MoonlightSettings = this.hostSettings();
    const context: MoonlightHostContext | null = this.runtimeContext(
      hostValue, lease, ownerToken, generation, this.serverCertificateSha256, settings);
    if (context === null) {
      if (showToast) {
        appToast(t('moonlight.moonlightappcatalogpage.5b5b60', undefined, '主机信任已变化，请重新验证主机', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    }
    this.currentRefresh = key;
    this.activeRefreshOwnerToken = ownerToken;
    this.refreshing = true;
    let result: MoonlightHostServiceResult | null = null;
    let keepForArtwork: boolean = false;
    try {
      result = await this.hostService.catalog(context);
    } finally {
      // A successful catalog's owner stays alive for the artwork reads below; every other path disposes it now.
      keepForArtwork = result !== null && result.ok && this.pageActive &&
        this.activeRefreshOwnerToken === ownerToken;
      if (keepForArtwork) {
        this.releaseArtworkOwner();
        this.artworkOwnerToken = ownerToken;
      } else {
        this.hostService.disposeOwner(ownerToken);
      }
      if (this.activeRefreshOwnerToken === ownerToken) {
        this.activeRefreshOwnerToken = 0;
      }
    }
    if (!this.pageActive || !moonlightCatalogOperationIsCurrent(this.currentRefresh, key) ||
        !CloudStore.getInstance().isLeaseCurrent(lease)) {
      if (keepForArtwork && this.artworkOwnerToken === ownerToken) { this.releaseArtworkOwner(); }
      if (this.pageActive && moonlightCatalogOperationIsCurrent(this.currentRefresh, key)) {
        this.refreshing = false;
        this.currentRefresh = null;
      }
      return;
    }
    this.refreshing = false;
    this.currentRefresh = null;
    hilog.info(0x0014, 'MoonlightCatalog', 'refresh code=%{public}s', result === null ? 'none' : result.code);
    // Another request to this host was running, such as the check of an interrupted session. That says nothing about
    // the host being offline, so ask again instead of disabling Start.
    if (result !== null && result.code === 'busy' && this.busyRefreshRetries < 5 && this.refreshTimer < 0) {
      this.busyRefreshRetries += 1;
      this.refreshTimer = setTimeout((): void => {
        this.refreshTimer = -1;
        if (this.pageActive) { this.performCatalogRefresh(showToast).catch((): void => { this.refreshing = false; }); }
      }, 600);
      return;
    }
    this.busyRefreshRetries = 0;
    this.hostOnline = result !== null && moonlightCatalogHostReachable(
      result.code,
      result.nativeResult === null ? '' : result.nativeResult.operation,
      result.nativeResult === null ? '' : result.nativeResult.preflightTruth,
      result.nativeResult === null ? 0 : result.nativeResult.partialAppCount);
    this.hostBusy = result !== null && result.code === 'host_busy';
    this.catalogPartial = result !== null && result.nativeResult !== null &&
      result.nativeResult.partialAppCount > 0;
    this.loadLocal();
    if (keepForArtwork && this.artworkOwnerToken === ownerToken) { void this.fetchMissingArtwork(context, lease); }
    if (showToast) {
      appToast(result !== null && result.ok ? t('moonlight.moonlightappcatalogpage.1fd08b', undefined, '应用目录已刷新', this.i18nRevision) :
          t('moonlight.moonlightappcatalogpage.184456', undefined, '刷新失败，已保留本地缓存（', this.i18nRevision) + (result === null ? 'runtime_error' : result.code) + t('moonlight.moonlightappcatalogpage.547eed', undefined, '）', this.i18nRevision),
        result !== null && result.ok ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    }
  }

  private invalidateRefresh(): void {
    this.refreshGeneration += 1;
    this.currentRefresh = null;
    this.refreshing = false;
    const ownerToken: number = this.activeRefreshOwnerToken;
    this.activeRefreshOwnerToken = 0;
    if (ownerToken > 0) { this.hostService.disposeOwner(ownerToken); }
    if (this.refreshTimer >= 0) {
      clearTimeout(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  private openItem(item: MoonlightCatalogItem): void {
    if (this.recoveryDecodeCode === 'corrupt' ||
        this.recoveryDecodeCode === 'too_new') {
      this.showRecoverySheet = true;
      appToast(t('moonlight.moonlightappcatalogpage.38a818', undefined, '请先处理本机会话恢复记录', this.i18nRevision), AppToastKind.INFO);
      return;
    }
    const resolved: MoonlightEffectiveSettings = this.productSettings(
      this.settingsService.load().settings, item.appId);
    const encoded: string = encodeMoonlightEffectiveSettings(resolved);
    if (encoded === '') {
      appToast(t('moonlight.moonlightappcatalogpage.06f867', undefined, 'Moonlight 设置无效，请先恢复安全默认值', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.launchSettingsEncoded = encoded;
    this.launchFeedback = '';
    this.pendingLaunchSheetAction = '';
    this.pendingLaunchHandoff = null;
    this.clearMeteredApproval();
    this.selectedItem = item;
    this.refreshNetworkMetering(resolved.effective);
    this.showLaunchSheet = true;
  }

  private clearMeteredApproval(): void {
    this.meteredApproval = null;
    this.meteredApprovedOnce = false;
  }

  private refreshNetworkMetering(settings: MoonlightSettings = this.launchEffectiveSettings()):
    MoonlightLaunchNetwork {
    const network = this.host === null ? moonlightLaunchNetwork(settings.network.meteredNetwork) :
      moonlightNetworkForHost(settings.network.meteredNetwork, this.host.id, this.selectedHostAddress(this.host, settings));
    this.launchNetwork = network;
    this.currentNetworkMetered = network.cost !== 'unmetered';
    this.networkMeteringUnknown = network.cost === 'unknown';
    this.networkIdentityAvailable = network.id > 0;
    const approval = this.meteredApproval;
    if (approval !== null && (!moonlightLaunchNetworkEquals(approval.network, network) ||
      approval.appId !== this.selectedItem?.appId || approval.hostId !== this.hostId ||
      !CloudStore.getInstance().isLeaseCurrent(approval.lease))) {
      this.clearMeteredApproval();
    }
    return network;
  }

  private meteredAllowed(settings: MoonlightSettings, approvedOnce: boolean = this.meteredApprovedOnce): boolean {
    if (!this.currentNetworkMetered) { return true; }
    if (settings.network.meteredNetwork === 'allow') { return true; }
    return settings.network.meteredNetwork === 'ask' && approvedOnce;
  }

  private meteredApprovalAvailable(settings: MoonlightSettings, approvedOnce: boolean): boolean {
    return this.currentNetworkMetered && this.networkIdentityAvailable &&
      settings.network.meteredNetwork === 'ask' && !approvedOnce;
  }

  private selectedHostAddress(hostValue: MoonlightHost, settings: MoonlightSettings): string {
    return moonlightSelectedHostAddress(hostValue, settings);
  }

  private runtimeContext(hostValue: MoonlightHost, lease: AccountSessionLease,
    ownerToken: number, generation: number, certificateSha256: string,
    settings: MoonlightSettings): MoonlightHostContext | null {
    if (!this.paired || !/^[0-9a-f]{64}$/.test(certificateSha256) ||
        lease.ownerScopeId.trim() === '' || this.ownerScopeId !== lease.ownerScopeId ||
        !CloudStore.getInstance().isLeaseCurrent(lease) || hostValue.addresses.length === 0) {
      return null;
    }
    return moonlightRuntimeContext(
      hostValue, lease, ownerToken, generation, certificateSha256, settings);
  }

  private launchConfiguration(settings: MoonlightSettings): MoonlightNativeLaunchConfiguration {
    const capabilities = probeMoonlightHardwareDecoderCapabilities();
    const decoder = moonlightDecoderCapability(capabilities,
      settings.video.codecPreference);
    try {
      const current: display.Display = display.getDefaultDisplaySync();
      return moonlightLaunchConfiguration(settings, current.width, current.height,
        decoder.maxWidth, decoder.maxHeight);
    } catch (_error) {
      return moonlightLaunchConfiguration(settings, 0, 0,
        decoder.maxWidth, decoder.maxHeight);
    }
  }

  private productSettings(settings: MoonlightSettings, appId: string): MoonlightEffectiveSettings {
    const profile: MoonlightProfile | null = this.host === null ? null :
      moonlightProfileForApp(this.profiles, this.host.id, appId);
    // Account settings → this host's own values → the app's saved profile → what this device and host can do.
    return resolveMoonlightProductSettings(
      settings, probeMoonlightHardwareDecoderCapabilities(), moonlightHostSettingsLayer(this.hostId, settings),
      moonlightProfileSettingsLayer(settings, profile));
  }

  /** The account settings with this host's own values (address preference, metered policy). */
  private hostSettings(): MoonlightSettings {
    return moonlightSettingsForHost(this.hostId, this.settingsService.load().settings);
  }

  private launchSettings(): MoonlightEffectiveSettings | null {
    return decodeMoonlightEffectiveSettings(this.launchSettingsEncoded);
  }

  private resolutionLabel(settings: MoonlightSettings): string {
    if (settings.video.adaptiveResolution === 'device') { return t('moonlight.moonlightappcatalogpage.28250d', undefined, '适配当前设备', this.i18nRevision); }
    if (settings.video.resolutionMode === 'host' ||
        settings.video.adaptiveResolution === 'host') { return t('moonlight.moonlightappcatalogpage.a4a187', undefined, '适配远端能力', this.i18nRevision); }
    if (settings.video.resolutionMode === 'custom') {
      return settings.video.customWidth.toString() + '×' + settings.video.customHeight.toString();
    }
    return settings.video.resolutionMode;
  }

  private codecLabel(settings: MoonlightSettings): string {
    if (settings.video.codecPreference === 'h264') { return 'H.264'; }
    if (settings.video.codecPreference === 'hevc') { return 'H.265 / HEVC'; }
    if (settings.video.codecPreference === 'av1') { return 'AV1'; }
    return t('moonlight.moonlightlaunchsheet.4afad8', undefined, '自动', this.i18nRevision);
  }

  private audioLabel(settings: MoonlightSettings): string {
    if (!settings.audio.enabled) { return t('moonlight.moonlightappcatalogpage.29916c', undefined, '不在本机播放', this.i18nRevision); }
    if (settings.audio.channels === 'surround51') { return t('moonlight.moonlightappcatalogpage.c284a3', undefined, '5.1 声道', this.i18nRevision); }
    if (settings.audio.channels === 'surround71') { return t('moonlight.moonlightappcatalogpage.242978', undefined, '7.1 声道', this.i18nRevision); }
    return t('moonlight.moonlightlaunchsheet.107bd7', undefined, '立体声', this.i18nRevision);
  }

  private inputLabel(settings: MoonlightSettings): string {
    const mode = moonlightInputControlMode(
      settings.input.controlMode, settings.input.touchMode);
    if (mode === 'keyboardMouse') { return t('moonlight.moonlightcontrolcenter.f0ec6f', undefined, '键鼠', this.i18nRevision); }
    if (mode === 'trackpad') { return t('moonlight.moonlightcontrolcenter.10a6c4', undefined, '虚拟触控板', this.i18nRevision); }
    return t('moonlight.moonlightcontrolcenter.2484f5', undefined, '自适应', this.i18nRevision);
  }

  private launchEffectiveSettings(): MoonlightSettings {
    const snapshot: MoonlightEffectiveSettings | null = this.launchSettings();
    return snapshot === null ?
      this.productSettings(this.settingsService.load().settings, this.selectedItem?.appId ?? '').effective :
      snapshot.effective;
  }

  private launchAdjustmentCount(): number {
    const snapshot: MoonlightEffectiveSettings | null = this.launchSettings();
    return snapshot === null ? 0 : snapshot.adjustments.length;
  }

  private approveMeteredLaunch(): void {
    const item = this.selectedItem;
    const cloud = CloudStore.getInstance();
    const lease = cloud.currentAccountLease();
    if (!this.pageActive || !this.showLaunchSheet || this.launching || item === null ||
        lease === null ||
        lease.ownerScopeId !== this.ownerScopeId || !cloud.isLeaseCurrent(lease)) { return; }
    const settings = this.launchEffectiveSettings();
    const displayedNetwork = this.launchNetwork;
    const network = this.refreshNetworkMetering(settings);
    if (displayedNetwork === null || !moonlightLaunchNetworkEquals(displayedNetwork, network)) {
      this.showLaunchNetworkChanged();
      return;
    }
    if (!this.meteredApprovalAvailable(settings, this.meteredApprovedOnce)) { return; }
    this.meteredApproval = { network: network, lease: lease, hostId: this.hostId, appId: item.appId };
    this.meteredApprovedOnce = true;
    this.launchFeedback = '';
  }

  private showLaunchNetworkChanged(): void {
    this.launchFeedback = t('moonlight.catalog.network_changed', undefined,
      '网络或串流流量规则已变化。请重新确认本次应用启动。', this.i18nRevision);
  }

  private launchFenceCurrent(fence: MoonlightLaunchFence): boolean {
    if (!this.pageActive || this.activeLaunchFence !== fence ||
        this.launchGeneration !== fence.pageGeneration ||
        this.ownerScopeId !== fence.ownerScopeId || this.hostId !== fence.hostRecordId ||
        this.host === null || this.host.id !== fence.hostRecordId ||
        this.host.serverUuid !== fence.serverUuid || this.selectedItem === null ||
        this.selectedItem.appId !== fence.appId) {
      return false;
    }
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    return lease !== null && CloudStore.getInstance().isLeaseCurrent(lease) &&
      lease.ownerScopeId === fence.ownerScopeId &&
      lease.generation === fence.accountGeneration &&
      lease.storeIdentity === fence.storeIdentity &&
      lease.storeInstanceId === fence.storeInstanceId;
  }

  private finishLaunch(fence: MoonlightLaunchFence, disposeOwner: boolean): void {
    if (disposeOwner) { this.hostService.disposeOwner(fence.ownerToken); }
    if (this.activeLaunchFence !== fence) { return; }
    this.activeLaunchFence = null;
    this.launching = false;
    this.clearMeteredApproval();
    this.setEmbeddedDismissAllowed(true);
  }

  private cancelLaunchSheet(): void {
    const fence: MoonlightLaunchFence | null = this.activeLaunchFence;
    if (fence !== null) {
      this.markLaunchUncertain(fence.recoverySessionId);
      this.finishLaunch(fence, true);
    }
    this.pendingLaunchSheetAction = '';
    this.pendingLaunchHandoff = null;
    this.launchFeedback = '';
    this.showLaunchSheet = false;
    this.setEmbeddedDismissAllowed(true);
  }

  private closeLaunchSurface(action: string): void {
    this.pendingLaunchSheetAction = action;
    this.pendingLaunchHandoff = null;
    this.showLaunchSheet = false;
    if (this.embedded) { this.handleLaunchSheetDisappear(); }
  }

  private async presentLaunchAfterSheet(
    handoff: MoonlightCatalogLaunchHandoff
  ): Promise<void> {
    let context: common.UIAbilityContext;
    try {
      context = getContext(this) as common.UIAbilityContext;
    } catch (_error) {
      this.markLaunchUncertain(handoff.recoverySessionId);
      this.hostService.disposeOwner(handoff.ownerToken);
      if (this.pageActive) {
        appToast(t('moonlight.moonlightappcatalogpage.4ba4f5', undefined, '串流窗口不可用，请重试', this.i18nRevision), AppToastKind.ERROR);
      }
      return;
    }
    const opened: boolean = await presentMoonlightCatalogLaunchHandoff(
      context, this.isDesktopDevice, handoff);
    if (opened) { return; }
    this.markLaunchUncertain(handoff.recoverySessionId);
    this.hostService.disposeOwner(handoff.ownerToken);
    if (this.pageActive) {
      appToast(t('moonlight.moonlightappcatalogpage.a975de', undefined, '无法打开串流窗口，请重试', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private handleLaunchSheetDisappear(): void {
    const action: string = this.pendingLaunchSheetAction;
    const handoff: MoonlightCatalogLaunchHandoff | null = this.pendingLaunchHandoff;
    this.pendingLaunchSheetAction = '';
    this.pendingLaunchHandoff = null;
    this.selectedItem = null;
    this.clearMeteredApproval();
    this.launchSettingsEncoded = '';
    this.launchFeedback = '';
    if (!this.pageActive) {
      if (handoff !== null) {
        this.hostService.disposeOwner(handoff.ownerToken);
      }
      return;
    }
    if (action === 'settings') {
      this.openSettings();
      return;
    }
    if (action === 'retry') {
      this.requestRefresh();
      return;
    }
    if (action === 'recover') {
      this.inspectRecoveryMarker(true);
      return;
    }
    if (action !== 'launch' || handoff === null) { return; }
    if (this.embedded) {
      this.onLaunchRequested(handoff);
    } else {
      void this.presentLaunchAfterSheet(handoff);
    }
  }

  private handleRecoverySheetDisappear(): void {
    const handoff: MoonlightCatalogLaunchHandoff | null =
      this.pendingRecoveryLaunchHandoff;
    this.pendingRecoveryLaunchHandoff = null;
    if (handoff === null) { return; }
    if (!this.pageActive) {
      this.markLaunchUncertain(handoff.recoverySessionId);
      this.hostService.disposeOwner(handoff.ownerToken);
      return;
    }
    if (this.embedded) {
      this.onLaunchRequested(handoff);
    } else {
      void this.presentLaunchAfterSheet(handoff);
    }
  }

  private launchFailureMessage(result: MoonlightHostServiceResult, requested: MoonlightSettings): string {
    if (result.code === 'codec_unavailable') {
      return requested.video.codecPreference === 'auto' ?
        t('moonlight.moonlightappcatalogpage.no_common_codec', undefined, '主机与此设备没有共同支持的视频编码。', this.i18nRevision) :
        t('moonlight.moonlightappcatalogpage.host_codec_unavailable', [{ key: 'codec', value: this.codecLabel(requested) }],
          '此主机不支持所选的 {codec} 编码。', this.i18nRevision);
    }
    if (result.code === 'deadline_exceeded') {
      return t('moonlight.moonlightappcatalogpage.074284', undefined, '启动请求已超时。主机可能仍在准备画面，请稍后重试；如主机应用已启动，可按恢复提示继续。', this.i18nRevision);
    }
    if (result.code === 'outcome_unknown') {
      return t('moonlight.moonlightappcatalogpage.1d0d81', undefined, '主机是否已启动应用暂时无法确认，请先核对恢复提示，避免重复启动。', this.i18nRevision);
    }
    if (result.code === 'host_busy') {
      return t('moonlight.moonlightappcatalogpage.abd805', undefined, '主机正在运行其他应用，请先结束主机上的现有会话。', this.i18nRevision);
    }
    if (result.code === 'unpaired' || result.code === 'repair_required') {
      return t('moonlight.moonlightappcatalogpage.b35c4a', undefined, '配对或证书信任已失效，请返回主机详情重新验证。', this.i18nRevision);
    }
    return t('moonlight.moonlightappcatalogpage.1ceceb', undefined, '启动失败，请检查主机状态后重试（', this.i18nRevision) + result.code + t('moonlight.moonlightappcatalogpage.41f43b', undefined, '）', this.i18nRevision);
  }

  private codecAvailableOnDevice(settings: MoonlightEffectiveSettings): boolean {
    const codec = settings.requested.video.codecPreference;
    if (codec === 'auto' || codec === settings.effective.video.codecPreference) { return true; }
    this.launchFeedback = t('moonlight.moonlightappcatalogpage.device_codec_unavailable',
      [{ key: 'codec', value: this.codecLabel(settings.requested) }], '此设备不支持所选的 {codec} 解码。', this.i18nRevision);
    appToast(this.launchFeedback, AppToastKind.ERROR);
    return false;
  }

  private async launchWithHostCodec(context: MoonlightHostContext, appId: number, resume: boolean,
    settings: MoonlightEffectiveSettings, current: () => boolean): Promise<MoonlightCatalogHostAction> {
    const dispatch = (configuration: MoonlightNativeLaunchConfiguration): Promise<MoonlightHostServiceResult> =>
      resume ? this.hostService.resume(context, appId, configuration, current) :
        this.hostService.launch(context, appId, configuration, current);
    const configuration = this.launchConfiguration(settings.effective);
    const first = await dispatch(configuration);
    const mask: number | undefined = first.nativeResult?.supportedVideoCodecMask;
    if (first.code !== 'codec_unavailable' || mask === undefined ||
      settings.requested.video.codecPreference !== 'auto' || !this.launchDefinitelyDidNotMutate(first) || !current()) {
      return { result: first, configuration: configuration, settings: settings };
    }
    const common: MoonlightEffectiveSettings | null = resolveMoonlightHostProductSettings(
      settings.requested, probeMoonlightHardwareDecoderCapabilities(), mask);
    if (common === null || common.effective.video.codecPreference === settings.effective.video.codecPreference) {
      return { result: first, configuration: configuration, settings: settings };
    }
    const fallback = this.launchConfiguration(common.effective);
    return { result: await dispatch(fallback), configuration: fallback, settings: common };
  }

  private launchDefinitelyDidNotMutate(result: MoonlightHostServiceResult): boolean {
    if (result.code === 'invalid_context' || result.code === 'lifecycle_closed') {
      return true;
    }
    const native = result.nativeResult;
    if (native === null) { return false; }
    if (native.operation !== 'launch' && native.operation !== 'resume') {
      return true;
    }
    return !native.mutationMayHaveBeenSent &&
      native.actionTruth !== 'confirmed' && native.actionTruth !== 'unknown';
  }

  private markLaunchUncertain(sessionId: string): void {
    this.recoveryStore.update(sessionId, {
      stage: 'terminal_uncertain', heartbeatAt: Date.now(),
      hostAppMayStillBeRunning: true, inputMayBeStuck: false,
      terminalAction: 'none'
    });
  }

  private async startSelected(): Promise<void> {
    if (!this.pageActive || this.host === null || this.selectedItem === null) { return; }
    if (this.launching) { return; }
    if (!MoonlightSessionCoordinator.getInstance().reconcileNativeTerminalReceipt()) {
      appToast(t('moonlight.moonlightappcatalogpage.e56a69', undefined, '上一个 Moonlight 会话仍在关闭，请稍后重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const launchSettings = this.launchEffectiveSettings();
    const network = this.refreshNetworkMetering(launchSettings);
    if (!this.meteredAllowed(launchSettings)) {
      this.showLaunchSheet = true;
      appToast(t('moonlight.moonlightappcatalogpage.4d8a85', undefined, '当前网络未获 Moonlight 串流授权', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const settingsSnapshot: MoonlightEffectiveSettings | null = this.launchSettings();
    if (settingsSnapshot === null) {
      appToast(t('moonlight.moonlightappcatalogpage.9797a3', undefined, '串流设置已失效，请重新确认', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    if (!this.codecAvailableOnDevice(settingsSnapshot)) { return; }
    const hostValue: MoonlightHost = this.host;
    const selectedAppId: string = this.selectedItem.appId;
    const numericAppId: number = Number.parseInt(selectedAppId, 10);
    const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
    if (lease === null) {
      appToast(t('moonlight.moonlightappcatalogpage.fd76f6', undefined, '当前账号的数据不可用，请重新进入页面', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.launchGeneration += 1;
    const generation: number = Math.max(1, this.launchGeneration);
    const ownerToken: number = MoonlightRuntimeOwnerTokenAllocator.getInstance().next();
    const certificateSha256: string = this.serverCertificateSha256;
    const context: MoonlightHostContext | null =
      this.runtimeContext(hostValue, lease, ownerToken, generation, certificateSha256,
        settingsSnapshot.effective);
    const hostAddress: string = this.selectedHostAddress(hostValue, settingsSnapshot.effective);
    if (context === null || hostAddress === '' ||
        !Number.isSafeInteger(numericAppId) || numericAppId <= 0) {
      appToast(t('moonlight.moonlightappcatalogpage.d4ccbd', undefined, '主机信任或应用信息无效，请重新验证主机', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    let uiContext: common.UIAbilityContext;
    try {
      uiContext = getContext(this) as common.UIAbilityContext;
    } catch (_error) {
      this.hostService.disposeOwner(ownerToken);
      appToast(t('moonlight.moonlightappcatalogpage.0213e9', undefined, '无法准备会话恢复记录', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const recoveryState = this.recoveryStore.bind(
      uiContext, lease, hostValue.id);
    if (recoveryState.code !== 'absent') {
      this.hostService.disposeOwner(ownerToken);
      if (recoveryState.code === 'ready' && recoveryState.marker !== null &&
        await this.settleStoppedRecovery(recoveryState.marker, selectedAppId)) {
        if (this.pageActive && this.showLaunchSheet && this.selectedItem?.appId === selectedAppId &&
          this.host?.id === hostValue.id) {
          await this.startSelected();
        }
        return;
      }
      if (!this.pageActive || !this.showLaunchSheet) { return; }
      appToast(recoveryState.code === 'ready' ?
          t('moonlight.moonlightappcatalogpage.f3bfb8', undefined, '检测到上次未完成的 Moonlight 会话，请先处理恢复提示', this.i18nRevision) :
          t('moonlight.moonlightappcatalogpage.dafee6', undefined, '本地 Moonlight 恢复记录异常，请先处理当前恢复提示', this.i18nRevision), AppToastKind.ERROR);
      // 「暂时忽略」 closed the prompt this toast points to, so bring it back; otherwise nothing could be started.
      this.closeLaunchSurface('recover');
      return;
    }
    const recoverySessionId: string = moonlightSessionRecoveryId();
    const recoveryMarker = this.recoveryStore.begin({
      sessionId: recoverySessionId,
      hostId: hostValue.id,
      profileId: this.selectedItem.profileId,
      appId: selectedAppId
    }, Date.now());
    if (recoveryMarker === null) {
      this.hostService.disposeOwner(ownerToken);
      appToast(t('moonlight.moonlightappcatalogpage.4c3c05', undefined, '无法安全保存本地会话恢复记录', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const fence: MoonlightLaunchFence = new MoonlightLaunchFence();
    fence.pageGeneration = generation;
    fence.ownerScopeId = lease.ownerScopeId;
    fence.accountGeneration = lease.generation;
    fence.storeIdentity = lease.storeIdentity;
    fence.storeInstanceId = lease.storeInstanceId;
    fence.hostRecordId = hostValue.id;
    fence.serverUuid = hostValue.serverUuid;
    fence.appId = selectedAppId;
    fence.numericAppId = numericAppId;
    fence.hostAddress = hostAddress;
    fence.ownerToken = ownerToken;
    fence.recoverySessionId = recoverySessionId;
    this.activeLaunchFence = fence;
    this.launchFeedback = '';
    this.setEmbeddedDismissAllowed(false);
    this.launching = true;
    const ownsLaunch = (): boolean => this.launchFenceCurrent(fence);
    let networkChanged: boolean = false;
    const current = (): boolean => {
      if (!ownsLaunch() || networkChanged) { return false; }
      if (network.policy === 'allow') { return true; }
      networkChanged = !moonlightLaunchNetworkEquals(network, this.refreshNetworkMetering(launchSettings));
      return !networkChanged;
    };
    if (!ownsLaunch()) {
      this.recoveryStore.clear(fence.recoverySessionId);
      this.finishLaunch(fence, true);
      return;
    }
    let action: MoonlightCatalogHostAction = await this.launchWithHostCodec(
      context, numericAppId, false, settingsSnapshot, current);
    if (action.result.code === 'resume_required' && current()) {
      action = await this.launchWithHostCodec(
        context, numericAppId, true, action.settings, current);
    }
    const result: MoonlightHostServiceResult = action.result;
    if (result.ok && result.nativeResult !== null) {
      this.recoveryStore.update(fence.recoverySessionId, {
        stage: 'host_launch_confirmed', heartbeatAt: Date.now(),
        hostAppMayStillBeRunning: true, inputMayBeStuck: false,
        terminalAction: 'none'
      });
    } else if (this.launchDefinitelyDidNotMutate(result) ||
      (networkChanged && result.code === 'stale' && result.nativeResult === null)) {
      this.recoveryStore.clear(fence.recoverySessionId);
    } else {
      this.markLaunchUncertain(fence.recoverySessionId);
    }
    if (!current()) {
      if (networkChanged && ownsLaunch()) { this.showLaunchNetworkChanged(); }
      this.finishLaunch(fence, true);
      return;
    }
    if (!result.ok || result.nativeResult === null) {
      this.launchFeedback = this.launchFailureMessage(result, settingsSnapshot.requested);
      this.finishLaunch(fence, true);
      appToast(this.launchFeedback, AppToastKind.ERROR);
      return;
    }
    const params: Record<string, Object> | null =
      moonlightAppRouteParams(fence.hostRecordId, fence.appId);
    if (params !== null) {
      params['launchRequestId'] = result.key.requestId;
      params['launchGeneration'] = result.key.generation;
      params['launchOwnerToken'] = result.key.ownerToken;
      params['serverUuid'] = fence.serverUuid;
      params['numericAppId'] = fence.numericAppId;
      params['hostAddress'] = fence.hostAddress;
      params['streamWidth'] = action.configuration.width as number;
      params['streamHeight'] = action.configuration.height as number;
      params['moonlightEffectiveSettings'] = encodeMoonlightEffectiveSettings(action.settings);
      params['launchOwnerScopeFingerprint'] = moonlightOwnerScopeFingerprint(fence.ownerScopeId);
      params['launchAccountGeneration'] = fence.accountGeneration;
      params['launchInstallationId'] = moonlightInstallationId(fence.storeIdentity);
      params['launchStoreInstanceId'] = fence.storeInstanceId;
      params['moonlightRecoverySessionId'] = fence.recoverySessionId;
      params['resetRemoteInputBeforeAdmission'] = false;
      if (!this.launchFenceCurrent(fence)) {
        this.finishLaunch(fence, true);
        return;
      }
      const handoff: MoonlightCatalogLaunchHandoff = new MoonlightCatalogLaunchHandoff();
      handoff.routeParams = params;
      handoff.hostId = fence.hostRecordId;
      handoff.title = (this.host?.displayName || 'Moonlight') + ' — ' +
        (this.selectedItem?.title || t('moonlight.moonlightappcatalogpage.4ea6bc', undefined, '串流', this.i18nRevision));
      handoff.ownerToken = fence.ownerToken;
      handoff.recoverySessionId = fence.recoverySessionId;
      // Record the confirmed launch before dismissing the inner preflight
      // Sheet. Embedded surfaces forward it only from onDisappear; their
      // parent then closes the outer Catalog Sheet and presents the stream
      // from that Sheet's onDisappear boundary.
      this.pendingLaunchSheetAction = 'launch';
      this.pendingLaunchHandoff = handoff;
      this.finishLaunch(fence, false);
      this.showLaunchSheet = false;
      if (this.embedded) { this.handleLaunchSheetDisappear(); }
      return;
    }
    this.markLaunchUncertain(fence.recoverySessionId);
    this.finishLaunch(fence, true);
  }

  private openSettings(): void {
    const params: Record<string, Object> | null = moonlightHostRouteParams(this.hostId);
    if (params === null) { return; }
    if (this.embedded) {
      this.onOpenSettings();
    } else {
      router.pushUrl({ url: 'pages/MoonlightSettingsPage', params: params });
    }
  }

  private openHostDetail(): void {
    const params: Record<string, Object> | null = moonlightHostRouteParams(this.hostId);
    if (params === null) { return; }
    if (this.embedded) {
      this.onOpenHostDetail();
    } else {
      router.pushUrl({ url: 'pages/MoonlightHostDetailPage', params: params });
    }
  }

  @Builder private launchSheet() {
    MoonlightLaunchSheet({
      hostName: this.host?.displayName || '',
      appName: this.selectedItem?.title || '',
      resolutionLabel: this.resolutionLabel(this.launchEffectiveSettings()),
      fps: this.launchEffectiveSettings().video.fps,
      codecLabel: this.codecLabel(this.launchEffectiveSettings()),
      audioLabel: this.audioLabel(this.launchEffectiveSettings()),
      inputLabel: this.inputLabel(this.launchEffectiveSettings()),
      routeValid: this.host !== null && this.selectedItem !== null,
      hostAvailable: this.hostOnline || this.hostBusy,
      certificateChanged: false,
      identityAvailable: this.paired,
      appAvailable: this.selectedItem !== null && this.selectedItem.available && !this.selectedItem.stale,
      meteredNetwork: this.currentNetworkMetered,
      meteredAllowed: this.meteredAllowed(this.launchEffectiveSettings(), this.meteredApprovedOnce),
      meteredStateUnknown: this.networkMeteringUnknown,
      meteredApprovalAvailable: this.meteredApprovalAvailable(this.launchEffectiveSettings(), this.meteredApprovedOnce),
      hostBusy: this.hostBusy,
      runtimeAvailable: this.hostService.capabilities().hostControlReady,
      adjustmentCount: this.launchAdjustmentCount(),
      launching: this.launching,
      launchFeedback: this.launchFeedback,
      onCancel: (): void => { this.cancelLaunchSheet(); },
      onOpenSettings: (): void => {
        this.closeLaunchSurface('settings');
      },
      onRetry: (): void => {
        this.closeLaunchSurface('retry');
      },
      onAllowMetered: (): void => { this.approveMeteredLaunch(); },
      onStart: (): void => {
        this.startSelected().catch((): void => {
          if (this.pageActive) {
            const fence: MoonlightLaunchFence | null = this.activeLaunchFence;
            if (fence !== null) { this.finishLaunch(fence, true); }
          }
        });
      }
    })
  }

  @Builder private recoverySheet() {
    Column() {
      Row() {
        MoonlightBrandIcon({ iconSize: AppSize.iconXl + AppSpace.xxs, tint: appUiAccentInk(this.accentColor, this.pal().text) })
        Column() {
          Text(this.recoveryDecodeCode === 'corrupt' || this.recoveryDecodeCode === 'too_new' ?
            t('moonlight.moonlightappcatalogpage.62f108', undefined, '修复本机会话恢复记录', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.1521df', undefined, '恢复上次 Moonlight 会话', this.i18nRevision))
            .fontSize(AppType.title3.size).fontWeight(AppWeight.bold)
            .fontColor(this.pal().text)
          Text(t('moonlight.moonlightappcatalogpage.2957f0', undefined, '仅保存在本机 · 不会自动恢复、删除或结束主机应用', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: AppSpace.xxs })
        }.alignItems(HorizontalAlign.Start).margin({ left: AppSpace.lg }).layoutWeight(1)
      }.width('100%')
      Text(this.recoveryStateLabel()).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight + 1)
        .fontColor(this.pal().text2).width('100%').margin({ top: AppSpace.xl })
      // One main action for the state, the dangerous one in red, and 忽略 last.
      Column({ space: AppSpace.md }) {
        if (this.recoveryDecodeCode === 'corrupt' ||
            this.recoveryDecodeCode === 'too_new') {
          AppButton({
            label: this.recoveryActing ? t('moonlight.moonlightappcatalogpage.2c826f', undefined, '正在重置…', this.i18nRevision) :
              (this.recoveryDecodeCode === 'too_new' ? t('moonlight.moonlightappcatalogpage.1f31de', undefined, '仍要重置本机记录', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.688ac9', undefined, '重置本机恢复记录', this.i18nRevision)),
            kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: !this.recoveryActing, loading: this.recoveryActing,
            onTap: (): void => { this.confirmUnreadableRecoveryReset(); }
          })
        } else if (this.recoveryHostState === 'matching_app_running') {
          AppButton({
            label: this.recoveryActing ? t('moonlight.moonlightappcatalogpage.1cac8a', undefined, '正在处理…', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.b45388', undefined, '恢复串流', this.i18nRevision),
            kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: !this.recoveryActing && !this.recoveryChecking, loading: this.recoveryActing,
            onTap: (): void => { void this.resumeRecoveredSession(); }
          })
          AppButton({
            label: t('moonlight.moonlightappcatalogpage.0957cd', undefined, '结束主机应用', this.i18nRevision), kind: AppButtonKind.DANGER, stretch: true,
            isEnabled: !this.recoveryActing && !this.recoveryChecking,
            onTap: (): void => { void this.quitRecoveredHostApp(); }
          })
        } else if (this.recoveryHostState === 'host_stopped' ||
            this.recoveryHostState === 'different_app_running') {
          AppButton({
            label: t('moonlight.moonlightappcatalogpage.edee61', undefined, '清除已失效的本地记录', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.clearStoppedRecovery(); }
          })
        } else {
          AppButton({
            label: this.recoveryChecking ? t('moonlight.moonlightappcatalogpage.b0845d', undefined, '正在核对…', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.3d4150', undefined, '重试核对', this.i18nRevision),
            kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: !this.recoveryChecking && !this.recoveryActing, loading: this.recoveryChecking,
            onTap: (): void => { void this.verifyRecoveryHostState(); }
          })
        }
        AppButton({
          label: this.recoveryDecodeCode === 'too_new' ? t('moonlight.moonlightappcatalogpage.f7a21a', undefined, '保留并稍后升级', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.26cc44', undefined, '暂时忽略', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, stretch: true, isEnabled: !this.recoveryActing,
          onTap: (): void => { this.showRecoverySheet = false; }
        })
      }.width('100%').margin({ top: AppSpace.xxl })
    }.width('100%').constraintSize({ maxWidth: 520 }).padding(AppSpace.xxxl)
      .backgroundColor(this.pal().sheetBg)
  }

  private filterIndex(): number {
    return CATALOG_FILTERS.indexOf(this.filter);
  }

  @Builder private filterSegment() {
    SlidingSegment({
      labels: CATALOG_FILTER_LABELS.map((label: string): string => tr(label, this.i18nRevision)), selected: this.filterIndex(), a11yPrefix: t('moonlight.moonlightappcatalogpage.dcce9a', undefined, '筛选', this.i18nRevision),
      onSelect: (index: number): void => {
        if (index < 0 || index >= CATALOG_FILTERS.length) { return; }
        this.filter = CATALOG_FILTERS[index];
        this.applyFilter();
      }
    })
  }

  @Builder private header() {
    Row() {
      AppIconButton({
        symbol: $r('sys.symbol.chevron_left'), label: t('moonlight.moonlightappcatalogpage.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, iconSize: AppSize.iconMd + 1,
        onTap: (): void => {
          if (this.embedded) { this.onClose(); } else { router.back(); }
        }
      })
      MoonlightBrandIcon({ iconSize: AppSize.iconLg + AppSpace.xs, tint: appUiAccentInk(this.accentColor, this.pal().text) })
        .margin({ left: AppSpace.lg })
      Column() {
        Text(this.host?.displayName || t('moonlight.moonlightappcatalogpage.4bef05', undefined, 'Moonlight 应用目录', this.i18nRevision)).fontSize(AppType.title2.size).fontWeight(AppWeight.bold)
          .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          .maxFontSize(AppType.title2.size).minFontSize(AppType.headline.size)
        Text(t('moonlight.moonlightappcatalogpage.b39ef9', undefined, '按主机分类 · 仅本地缓存', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md + 2 })
      AppIconButton({
        symbol: $r('sys.symbol.info_circle'), label: t('moonlight.moonlightappcatalogpage.55d6e9', undefined, '主机详情', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, iconSize: AppSize.iconMd - 2, isEnabled: this.host !== null,
        onTap: (): void => { this.openHostDetail(); }
      })
      AppIconButton({
        symbol: $r('sys.symbol.gearshape_fill'), label: t('moonlight.moonlightappcatalogpage.e959f7', undefined, 'Moonlight 设置', this.i18nRevision), tone: AppIconTone.SURFACE,
        diameter: AppSize.minTouchTarget, iconSize: AppSize.iconMd - 2, isEnabled: this.host !== null,
        onTap: (): void => { this.openSettings(); }
      }).margin({ left: AppSpace.md })
    }.width('100%').padding({ left: AppSpace.xl + 2, right: AppSpace.xl + 2, top: this.topSafeHeight() + AppSpace.md,
      bottom: AppSpace.md + 2 })
  }

  @Builder private statusBanner() {
    Row() {
      Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppRadius.full)
        .backgroundColor(this.presentation().status === 'fresh' ? this.pal().success : this.pal().warning)
      Column() {
        Text(this.presentation().title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
          .fontColor(this.pal().text)
        Text(this.presentation().detail).fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .margin({ top: AppSpace.xxs })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.md + 2 })
      AppButton({
        label: this.refreshing ? t('moonlight.moonlightappcatalogpage.b21b63', undefined, '正在读取…', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.38108e', undefined, '刷新', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
        isEnabled: !this.refreshing, loading: this.refreshing,
        onTap: (): void => { this.requestRefresh(); }
      })
    }.width('100%').padding(AppSpace.lg).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  @Builder private searchCapsule() {
    Row() {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(AppSize.iconMd - 2).fontColor([this.pal().text3])
        .accessibilityLevel('no')
      TextInput({ placeholder: t('moonlight.moonlightappcatalogpage.897fdf', undefined, '搜索应用', this.i18nRevision), text: this.query }).layoutWeight(1).height(AppSize.controlMd)
        .backgroundColor(Color.Transparent).fontColor(this.pal().text)
        .placeholderColor(this.pal().text3).fontSize(SEARCH_CAPSULE_TEXT).placeholderFont({ size: SEARCH_CAPSULE_TEXT }).margin({ left: AppSpace.md })
        .accessibilityDescription(t('moonlight.moonlightappcatalogpage.897fdf', undefined, '搜索应用', this.i18nRevision))
        .onChange((value: string): void => { this.query = value; this.applyFilter(); })
    }.layoutWeight(1).height(SEARCH_CAPSULE_HEIGHT).padding({ left: AppSpace.lg + 2, right: AppSpace.md + 2 }).borderRadius(SEARCH_CAPSULE_RADIUS)
      .backgroundColor(this.pal().searchBg).linearGradient(searchGlassSheen(this.theme !== 'light')).backgroundBlurStyle(BlurStyle.Regular).shadow(searchGlassShadow(this.theme !== 'light'))
  }

  @Builder private catalogContent() {
    Column() {
      this.header()
      Column() {
        this.statusBanner()
        if (this.breakpoint === 'sm') {
          Row() { this.searchCapsule() }.width('100%').margin({ top: AppSpace.lg })
          Row() { this.filterSegment() }.width('100%').margin({ top: AppSpace.md, bottom: AppSpace.lg })
        } else {
          Row() {
            this.searchCapsule()
            Row() { this.filterSegment() }.width(360).margin({ left: AppSpace.md + 2 })
          }.width('100%').margin({ top: AppSpace.lg, bottom: AppSpace.lg })
        }

        if (this.visibleItemCount === 0) {
          Column() {
            MoonlightBrandIcon({ iconSize: AppSize.iconXl + AppSpace.lg + 2, tint: this.pal().text3 })
            Text(this.query === '' ? t('moonlight.moonlightappcatalogpage.b25c6b', undefined, '暂无本地应用目录', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.78b850', undefined, '没有匹配的应用', this.i18nRevision))
              .fontSize(AppType.callout.size).fontWeight(AppWeight.bold).fontColor(this.pal().text)
              .margin({ top: AppSpace.lg + 2 })
            Text(this.query === '' ? t('moonlight.moonlightappcatalogpage.37977f', undefined, '主机上线后点「刷新」获取应用目录，已有配置会保留', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.2faabf', undefined, '尝试清除搜索或切换筛选', this.i18nRevision))
              .fontSize(AppType.caption.size).fontColor(this.pal().text3).margin({ top: AppSpace.sm })
            if (this.query === '' && this.filter === 'all') {
              Row() {
                AppButton({
                  label: this.refreshing ? t('moonlight.moonlightappcatalogpage.b21b63', undefined, '正在读取…', this.i18nRevision) : t('moonlight.moonlightappcatalogpage.38108e', undefined, '刷新', this.i18nRevision), kind: AppButtonKind.PRIMARY,
                  isEnabled: !this.refreshing, loading: this.refreshing,
                  onTap: (): void => { this.requestRefresh(); }
                })
              }.margin({ top: AppSpace.xl })
            }
          }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
        } else {
          Grid() {
            LazyForEach(this.dataSource, (item: MoonlightCatalogItem): void => {
              GridItem() {
                MoonlightAppCard({
                  item: item,
                  hostOnline: this.hostOnline,
                  onMore: (selected: MoonlightCatalogItem): void => { this.openItem(selected); }
                })
              }
            }, (item: MoonlightCatalogItem): string => item.id)
          }.columnsTemplate(this.columns()).columnsGap(AppSpace.lg).rowsGap(AppSpace.lg)
            .layoutWeight(1).width('100%').scrollBar(BarState.Off)
        }
      }.width('100%').layoutWeight(1).constraintSize({ maxWidth: 1320 })
        .padding({ left: this.breakpoint === 'sm' ? AppSpace.lg + 2 : AppSpace.xxxl,
          right: this.breakpoint === 'sm' ? AppSpace.lg + 2 : AppSpace.xxxl, bottom: AppSpace.xxxl })
    }.width('100%').height(this.catalogSurfaceHeight())
      .backgroundColor(this.embedded ? this.pal().sheetBg : this.pal().bg)
  }

  build() {
    if (this.embedded) {
      if (this.showRecoverySheet) {
        this.recoverySheet()
      } else if (this.showLaunchSheet) {
        this.launchSheet()
      } else {
        this.catalogContent()
      }
    } else {
      Column() {
        this.catalogContent()
      }.width('100%').height('100%').backgroundColor(this.pal().bg)
        .bindSheet($$this.showLaunchSheet, this.launchSheet(), appSheetOptions(this.pal(), this.breakpoint, {
          height: SheetSize.FIT_CONTENT,
          onWillDismiss: (action: DismissSheetAction): void => {
            if (this.showLaunchSheet) { this.cancelLaunchSheet(); }
            action.dismiss();
          },
          onDisappear: (): void => { this.handleLaunchSheetDisappear(); }
        }))
        .bindSheet($$this.showRecoverySheet, this.recoverySheet(), appSheetOptions(this.pal(), this.breakpoint, {
          height: SheetSize.FIT_CONTENT,
          onWillDismiss: (action: DismissSheetAction): void => {
            if (!moonlightRecoverySheetDismissAllowed(this.recoveryActing)) {
              appToast(t('moonlight.moonlightappcatalogpage.833b1a', undefined, '正在处理恢复请求，请稍候', this.i18nRevision), AppToastKind.INFO);
              return;
            }
            action.dismiss();
          },
          onDisappear: (): void => { this.handleRecoverySheetDisappear(); }
        }))
    }
  }
}

@Entry
@Component
struct MoonlightAppCatalogPage {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  build() {
    Column() {
      MoonlightAppCatalogSurface()
    }.width('100%').height('100%')
  }
}
