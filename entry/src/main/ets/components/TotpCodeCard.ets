import { liquidCheckbox } from './ui/LiquidCheckbox';
import { totpBrandIndexReady } from '../services/TotpBrandResolver';
import { CloudStore } from '../services/CloudStore';
import { secretFieldStateMessage } from '../services/SensitiveDataStatePolicy';
import {
  appUiAccentInk,
  appUiAccentTextOnSurface,
  appUiButtonFill,
  appUiLayer,
  appUiSwitchOnColor
} from '../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
/**
 * TotpCodeCard.ets — TOTP 验证码卡片 (v4: 纯展示, 操作由 swipeAction 处理)
 */
import { TotpEntry, TotpCode } from '../model/TotpEntry';
import { TotpEngine } from '../services/TotpEngine';
import { Palette, AppTheme, AppMotion, themePalette } from '../common/Theme';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { showLockGate, lockGateErrorMessage } from './LockGate';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import {
  TotpBrandVisual, totpBrandVisualForEntry, totpCustomAvatarUrl
} from '../services/TotpBrandService';
import { shouldRunTotpBrandTicker, TotpBrandTicker } from '../services/TotpBrandTicker';
import {
  TOTP_BRAND_CACHE,
  TotpBrandAssetLease,
  TotpDecodedAsset
} from '../services/TotpBrandCache';
import {
  configureTotpBrandResourceDecoder,
  loadTotpBrandIndex,
  decodeTotpBrandAsset,
  TOTP_BRAND_DECODE_MAX_BYTES
} from '../services/TotpBrandResourceDecoder';
import {
  TotpBrandAvatarState,
  TotpBrandAvatarToken,
  totpBrandAssetVisibility
} from '../services/TotpBrandAvatarState';
import { totpBrandAssetResource } from '../services/TotpBrandAssetRegistry';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** One object argument, so a @Builder row refreshes when its label changes (plain values do not). */
interface TotpMenuRowArgs {
  symbol: Resource;
  label: string;
  danger: boolean;
  action: () => void;
}

/** The last seconds of a period: the countdown turns to the warning colour. */
const TOTP_EXPIRING_SECONDS: number = 5;
/** One countdown step: the shared ticker refreshes the card once a second. */
const TOTP_TICK_MS: number = 1000;

@Component
export struct TotpCodeCard {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop @Watch('onEntryChanged') entry: TotpEntry;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('totpLogoMode') @Watch('onEntryChanged') totpLogoMode: string = 'logo';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('remoteDesktopBgFlag') @Watch('onCardLifecycleChanged') appInBackground: boolean = false;
  @Prop @Watch('onCardLifecycleChanged') pageLocked: boolean = false;
  @Prop showCheckbox: boolean = false;
  @Prop checkboxSelected: boolean = false;
  onCheckChange?: (checked: boolean) => void;
  /** An entry locked on its own (it can arrive locked through sync): verified, then unlocked by the page. */
  onUnlock?: () => void;
  /** PC has no swipe: the ⋯ menu offers what the swipe actions do on a phone. */
  onRename?: () => void;
  onSelect?: () => void;
  onDelete?: () => void;
  @State menuVisible: boolean = false;
  @State codeStr: string = '------';
  @State remaining: number = 30;
  @State brandReady: boolean = false;
  @State brandFailed: boolean = false;
  @State brandResourceFailed: boolean = false;
  @State customAvatarFailed: boolean = false;
  @State customAvatarReady: boolean = false;
  @State brandPixelMap: image.PixelMap | null = null;
  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  /** The countdown went up (a new period): the bar jumps back instead of sliding backwards. */
  private progressRestarted: boolean = true;
  private tickerUnsubscribe: (() => void) | null = null;
  private avatarState: TotpBrandAvatarState = new TotpBrandAvatarState();
  private avatarToken: TotpBrandAvatarToken | null = null;
  private brandLease: TotpBrandAssetLease | null = null;
  @State private avatarKey: string = '';
  private resourceDecoderConfigured: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  aboutToAppear(): void {
    this.resetBrandState();
    this.updateTickerSubscription();
  }

  aboutToDisappear(): void {
    this.stopTicker();
    this.releaseBrandAsset();
    this.avatarState.invalidate();
    this.avatarToken = null;
    this.brandPixelMap = null;
  }

  private onEntryChanged(): void {
    this.resetBrandState();
    this.updateTickerSubscription();
  }

  private onCardLifecycleChanged(): void {
    if (!shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground)) {
      // A background/locked page must not retain native PixelMaps or continue
      // a decode that could repopulate the cache after the clear.
      this.releaseBrandAsset();
      this.avatarState.invalidate();
      this.avatarToken = null;
      this.brandPixelMap = null;
      TOTP_BRAND_CACHE.clear();
    }
    this.updateTickerSubscription();
  }

  private stopTicker(): void {
    if (this.tickerUnsubscribe !== null) {
      this.tickerUnsubscribe();
      this.tickerUnsubscribe = null;
    }
  }

  private updateTickerSubscription(): void {
    if (!shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground)) {
      this.stopTicker();
      this.releaseBrandAsset();
      this.avatarState.invalidate();
      this.avatarToken = null;
      this.brandPixelMap = null;
      TOTP_BRAND_CACHE.clear();
      return;
    }
    if (this.tickerUnsubscribe !== null) { return; }
    if (this.avatarToken === null) { this.resetBrandState(); }
    this.refresh();
    this.tickerUnsubscribe = TotpBrandTicker.sharedTicker().subscribe((): void => {
      if (shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground)) {
        this.refresh();
      } else {
        this.stopTicker();
      }
    });
  }

  /**
   * The secret is empty while the master password is locked or after a
   * forgotten-password reset cleared it; an empty key must never be shown as
   * a code, because HMAC over an empty key still produces plausible digits.
   */
  private secretAvailable(): boolean {
    return this.entry.secret.length > 0;
  }

  private refresh(): void {
    if (!this.secretAvailable()) {
      this.codeStr = '';
      this.remaining = 0;
      return;
    }
    const tc: TotpCode = TotpEngine.generateCode(this.entry);
    this.progressRestarted = tc.remaining >= this.remaining;
    this.codeStr = tc.code;
    this.remaining = tc.remaining;
  }

  /** A locked entry: verify, then let the page unlock it. */
  private async unlockEntry(): Promise<void> {
    if (this.pageLocked || !this.entry.locked || this.showCheckbox) { return; }
    const r = await showLockGate(this.primaryLabel(), 'biometric');
    if (!r.ok) {
      const message: string = lockGateErrorMessage(r);
      if (message !== '') { appToast(message, AppToastKind.ERROR); }
      return;
    }
    if (this.onUnlock) { this.onUnlock(); }
  }

  @Builder totpMenuRow($$: TotpMenuRowArgs) {
    Row({ space: AppSpace.md }) {
      SymbolGlyph($$.symbol).fontSize(AppSize.iconSm).fontColor([$$.danger ? this.pal().danger : this.pal().text])
        .accessibilityLevel('no')
      Text($$.label).fontSize(AppType.body.size).fontColor($$.danger ? this.pal().danger : this.pal().text)
        .fontFamily(AppTheme.fontFamily).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .maxFontScale(AppType.denseMaxFontScale)
    }
    .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
    .padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.sm)
    .stateStyles({
      pressed: { .backgroundColor(this.pal().pressedOverlay) },
      normal: { .backgroundColor(Color.Transparent) }
    })
    .hoverEffect(HoverEffect.Highlight)
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(-AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText($$.label)
    .onClick((): void => {
      animateTo(AppMotion.ease(AppMotion.quick), (): void => { this.menuVisible = false; });
      $$.action();
    })
  }

  @Builder totpMenuBuilder() {
    Column() {
      this.totpMenuRow({ symbol: $r('sys.symbol.square_and_pencil'), label: t('keyvault_crypto.totpcodecard.1cd80f', undefined, '重命名', this.i18nRevision), danger: false,
        action: (): void => { if (this.onRename) { this.onRename(); } } })
      Divider().strokeWidth(AppStroke.hairline).color(this.pal().cardBorder).width('100%')
        .margin({ top: AppSpace.xs, bottom: AppSpace.xs })
      this.totpMenuRow({ symbol: $r('sys.symbol.list_bullet'), label: t('keyvault_crypto.totpcodecard.83c680', undefined, '多选', this.i18nRevision), danger: false,
        action: (): void => { if (this.onSelect) { this.onSelect(); } } })
      this.totpMenuRow({ symbol: $r('sys.symbol.ohos_trash'), label: t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision), danger: true,
        action: (): void => { if (this.onDelete) { this.onDelete(); } } })
    }
    .width('100%').padding(AppSpace.xs).borderRadius(AppRadius.lg)
    .transition(AppMotion.fadeScaleTransition())
  }

  /** The same measured width as the SSH key and host card menus. */
  private totpMenuWidth(): number {
    let longestTextVp: number = 0;
    const uiContext = this.getUIContext();
    [t('keyvault_crypto.totpcodecard.1cd80f', undefined, '重命名', this.i18nRevision), t('keyvault_crypto.totpcodecard.83c680', undefined, '多选', this.i18nRevision), t('keyvault_crypto.totpcodecard.3755f5', undefined, '删除', this.i18nRevision)].forEach((label: string): void => {
      const measuredPx: number = uiContext.getMeasureUtils().measureText({
        textContent: label,
        fontSize: AppType.body.size,
        fontFamily: AppTheme.fontFamily
      });
      longestTextVp = Math.max(longestTextVp, uiContext.px2vp(measuredPx));
    });
    // Popup shell padding (2 × 4) + row padding (2 × 12) + 16vp icon + 8vp text gap, and a little room for font scaling.
    return Math.ceil(longestTextVp + 72);
  }

  /** The avatar tile follows the home host cards: a rounded square, 42vp on a phone, 46vp from md up. */
  private tileSize(): number { return this.breakpoint === 'sm' ? 42 : 46; }

  /** The code in groups of three (123 456), easier to read and type. */
  private groupedCode(): string {
    return this.codeStr.length >= 6 ?
      this.codeStr.substring(0, this.codeStr.length / 2) + ' ' + this.codeStr.substring(this.codeStr.length / 2) :
      this.codeStr;
  }

  private codeVisible(): boolean {
    return !this.entry.locked && !this.pageLocked && this.secretAvailable();
  }

  private expiring(): boolean { return this.remaining <= TOTP_EXPIRING_SECONDS; }

  private cardSelected(): boolean { return this.showCheckbox && this.checkboxSelected; }

  /** The card fill: the selection tint and the pointer overlays are laid over the card colour, never replace it. */
  private cardFill(): string {
    const base: string = this.cardSelected() ? appUiLayer(this.pal().card, this.pal().primarySoft) : this.pal().card;
    if (this.pressed) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hovered ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  private onCardTouch(event: TouchEvent): void {
    if (event.type === TouchType.Down) { this.pressed = true; }
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
  }

  /** A tap selects while selecting, copies the code when there is one, and asks to unlock a locked entry. */
  private onCardTap(): void {
    if (this.showCheckbox) {
      if (this.onCheckChange) { this.onCheckChange(!this.checkboxSelected); }
      return;
    }
    if (this.codeVisible()) { this.copyCode(); return; }
    void this.unlockEntry();
  }

  private cardA11yText(): string {
    const parts: string[] = [this.primaryLabel()];
    if (this.secondaryLabel() !== '') { parts.push(this.secondaryLabel()); }
    if (this.codeVisible()) {
      parts.push(t('keyvault_crypto.totpcodecard.23a20f', undefined, '验证码 ', this.i18nRevision) + this.groupedCode(), t('keyvault_crypto.totpcodecard.4ce94c', undefined, '剩余 ', this.i18nRevision) + this.remaining.toString() + t('keyvault_crypto.totpcodecard.d9ad50', undefined, ' 秒', this.i18nRevision));
    } else if (this.entry.locked || this.pageLocked) {
      parts.push(t('keyvault_crypto.totpcodecard.3cc7a5', undefined, '已锁定', this.i18nRevision));
    }
    return parts.join(t('common.punct.comma_sep', undefined, '，', this.i18nRevision));
  }

  private cardA11yHint(): string {
    if (this.showCheckbox) { return ''; }
    if (this.codeVisible()) { return t('keyvault_crypto.totpcodecard.d3153b', undefined, '复制验证码', this.i18nRevision); }
    return this.entry.locked && !this.pageLocked ? t('keyvault_crypto.totpcodecard.b22482', undefined, '解锁这个 2FA 账户', this.i18nRevision) : '';
  }

  private copyCode(): void {
    if (this.pageLocked || this.entry.locked || !this.secretAvailable()) { return; }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.codeStr);
      pasteboard.getSystemPasteboard().setDataSync(data);
      appToast(t('keyvault_crypto.totpcodecard.27e2e1', [{ key: 'v0', value: String(this.codeStr) }], '验证码 {v0} 已复制', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (err) {
      appToast(t('keyvault_crypto.totpcodecard.f2c6b5', undefined, '复制失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private avatarVisual(): TotpBrandVisual {
    return totpBrandVisualForEntry(this.entry, this.totpLogoMode === 'initials' ? 'initials' : 'logo');
  }

  private resetBrandState(): void {
    this.releaseBrandAsset();
    this.brandPixelMap = null;
    const visual: TotpBrandVisual = this.avatarVisual();
    this.avatarKey = this.brandKey(visual);
    this.brandReady = false;
    this.brandFailed = false;
    this.brandResourceFailed = false;
    this.customAvatarFailed = false;
    this.customAvatarReady = false;
    this.avatarToken = this.avatarState.begin(
      this.entry.id, visual.slug + ':' + visual.sha256);
    if (this.avatarToken !== null) {
      const token = this.avatarToken;
      if (this.totpLogoMode !== 'initials' && !totpBrandIndexReady() &&
        shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground)) {
        void loadTotpBrandIndex(getContext(this) as common.UIAbilityContext).then((ready: boolean): void => {
          if (ready && this.avatarToken === token) { this.resetBrandState(); }
        });
      }
      this.preloadDecodedBrandAsset(visual, token);
    }
  }

  private preloadDecodedBrandAsset(
    visual: TotpBrandVisual,
    token: TotpBrandAvatarToken
  ): void {
    if (this.customAvatarUrl() !== '' || visual.avatarMode !== 'local' || visual.localAsset.length === 0 ||
      !shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground)) {
      return;
    }
    const cached: TotpBrandAssetLease | null = TOTP_BRAND_CACHE.acquire(
      visual.slug, visual.sha256);
    if (cached !== null) {
      if (cached.asset.pixelMap !== undefined) {
        this.brandLease = cached;
        this.brandPixelMap = cached.asset.pixelMap;
        return;
      }
      cached.release();
    }
    const cachedRecord = TOTP_BRAND_CACHE.get(visual.slug, visual.sha256);
    if (cachedRecord !== null && cachedRecord.state === 'failed') { return; }
    if (!this.resourceDecoderConfigured) {
      try {
        configureTotpBrandResourceDecoder(getContext(this) as common.UIAbilityContext);
        this.resourceDecoderConfigured = true;
      } catch (_error) {
        return;
      }
    }
    TOTP_BRAND_CACHE.acquireOrDecode(
      visual.slug,
      visual.sha256,
      TOTP_BRAND_DECODE_MAX_BYTES,
      (): Promise<TotpDecodedAsset | null> =>
        decodeTotpBrandAsset(visual.localAsset)
    ).then((lease): void => {
      // Budget pressure, lifecycle clear, and decoder failure all keep the
      // first-frame initials visible. They must not poison the cache as a
      // permanent decode failure.
      if (lease === null) { return; }
      const current = this.avatarState.snapshot();
      const tokenStillCurrent: boolean = current.entryKey === token.entryKey &&
        current.brandId === token.brandId && current.generation === token.generation &&
        this.avatarKey === this.brandKey(visual) &&
        shouldRunTotpBrandTicker(this.pageLocked, this.entry.locked, this.appInBackground);
      if (!tokenStillCurrent) {
        lease.release();
        return;
      }
      if (lease.asset.pixelMap === undefined) {
        lease.release();
        this.handleBrandDecodeError(visual, token);
        return;
      }
      this.brandLease = lease;
      this.brandPixelMap = lease.asset.pixelMap;
    }).catch((): void => {
      this.handleBrandDecodeError(visual, token);
    });
  }

  private handleBrandDecodeError(visual: TotpBrandVisual,
    token: TotpBrandAvatarToken): void {
    const current = this.avatarState.snapshot();
    if (current.entryKey !== token.entryKey || current.brandId !== token.brandId ||
      current.generation !== token.generation || this.avatarKey !== this.brandKey(visual)) {
      return;
    }
    if (this.avatarState.onError(token)) {
      this.releaseBrandAsset();
      this.brandPixelMap = null;
      this.brandReady = false;
      this.brandFailed = true;
      TOTP_BRAND_CACHE.markFailed(visual.slug, visual.sha256);
    }
  }

  private releaseBrandAsset(): void {
    if (this.brandLease !== null) {
      this.brandLease.release();
      this.brandLease = null;
    }
  }

  private brandKey(visual: TotpBrandVisual): string {
    return this.entry.id + '|' + this.entry.issuer + '|' + this.entry.account + '|' +
      this.entry.iconUrl + '|' +
      visual.slug + '|' + visual.sha256 + '|' + visual.localAsset + '|' +
      visual.avatarMode;
  }

  private customAvatarUrl(): string {
    return totpCustomAvatarUrl(this.entry.iconUrl);
  }

  private shouldRenderCustomAvatar(): boolean {
    return this.customAvatarUrl() !== '' && !this.customAvatarFailed;
  }

  private primaryLabel(): string {
    const customName: string = this.entry.displayName.trim();
    if (customName !== '') { return customName; }
    return this.entry.issuer || this.entry.account || t('keyvault_crypto.totpcodecard.355630', undefined, '未命名', this.i18nRevision);
  }

  private secondaryLabel(): string {
    if (this.entry.displayName.trim() === '') { return this.entry.account; }
    if (this.entry.issuer !== '' && this.entry.account !== '') {
      return this.entry.issuer + ' / ' + this.entry.account;
    }
    return this.entry.issuer || this.entry.account;
  }

  private localBrandFailed(visual: TotpBrandVisual): boolean {
    if (this.brandFailed) { return true; }
    const cached = TOTP_BRAND_CACHE.get(visual.slug, visual.sha256);
    return cached !== null && cached.state === 'failed';
  }

  private visualForBuild(): TotpBrandVisual {
    const visual: TotpBrandVisual = this.avatarVisual();
    if (this.avatarKey !== this.brandKey(visual)) {
      this.resetBrandState();
    }
    return visual;
  }

  private shouldRenderBrandAsset(visual: TotpBrandVisual): boolean {
    return !this.shouldRenderCustomAvatar() && visual.avatarMode === 'local' && this.brandPixelMap !== null &&
      (this.directBrandResource(visual) === null || this.brandResourceFailed) &&
      !this.localBrandFailed(visual);
  }

  private directBrandResource(visual: TotpBrandVisual): Resource | null {
    if (visual.avatarMode !== 'local' || visual.slug.length === 0) { return null; }
    return totpBrandAssetResource(visual.slug);
  }

  private shouldRenderDirectBrandResource(visual: TotpBrandVisual): boolean {
    return !this.shouldRenderCustomAvatar() && this.directBrandResource(visual) !== null && !this.brandResourceFailed;
  }

  private shouldShowInitials(visual: TotpBrandVisual): boolean {
    // A primary avatar owns the slot while it is loading.  Rendering initials
    // underneath it makes transparent/reloaded logos show two avatars during
    // a theme transition.
    if (this.shouldRenderDirectBrandResource(visual) || this.shouldRenderCustomAvatar()) {
      return false;
    }
    const decodedAssetVisible: boolean = this.shouldRenderBrandAsset(visual) &&
      totpBrandAssetVisibility(this.avatarState.snapshot(), this.brandPixelMap !== null) === 'asset';
    return !this.customAvatarReady && !this.brandReady && !decodedAssetVisible;
  }

  private brandLogoBackground(visual: TotpBrandVisual): string {
    // X distributes a transparent white SVG in its official brand kit. Keep
    // the official bytes unchanged and give that variant its required dark
    // field in both light and dark app themes.
    return visual.slug === 'x' ? visual.background : this.pal().surface;
  }

  @Builder
  private brandAvatar(
    visual: TotpBrandVisual,
    token: TotpBrandAvatarToken | null
  ) {
    Stack({ alignContent: Alignment.Center }) {
      if (this.shouldShowInitials(visual)) {
        Text(visual.initials)
          .fontSize(AppType.headline.size).maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.bold)
          .fontColor(visual.foreground)
          .fontFamily(AppTheme.fontFamily)
          .textAlign(TextAlign.Center)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.shouldRenderDirectBrandResource(visual)) {
        Image(this.directBrandResource(visual) as Resource)
          .width(this.tileSize()).height(this.tileSize()).padding(AppSpace.md).borderRadius(AppRadius.lg)
          .backgroundColor(this.brandLogoBackground(visual))
          .objectFit(ImageFit.Contain)
          .onComplete((): void => {
            if (token !== null && this.avatarState.onComplete(token)) {
              this.brandReady = true;
              this.brandFailed = false;
            }
          })
          .onError((): void => {
            if (this.avatarKey === this.brandKey(visual)) {
              // Rawfile is the primary source.  If a malformed/missing asset
              // is ever shipped, fall back to the existing decoded asset or
              // initials instead of leaving a broken Image node in the card.
              this.brandResourceFailed = true;
              this.brandReady = false;
            }
          })
      }
      if (this.shouldRenderBrandAsset(visual)) {
        Image(this.brandPixelMap as image.PixelMap)
          .width(this.tileSize()).height(this.tileSize()).padding(AppSpace.md).borderRadius(AppRadius.lg)
          .backgroundColor(this.brandLogoBackground(visual))
          .objectFit(ImageFit.Contain)
          .opacity(totpBrandAssetVisibility(
            this.avatarState.snapshot(), this.brandPixelMap !== null) === 'asset' ? 1 : 0)
          .onComplete((): void => {
            if (token !== null && this.avatarState.onComplete(token)) {
              this.brandReady = true;
              this.brandFailed = false;
            }
          })
          .onError((): void => {
            if (token !== null && this.avatarState.onError(token)) {
              this.releaseBrandAsset();
              this.brandPixelMap = null;
              this.brandReady = false;
              this.brandFailed = true;
              TOTP_BRAND_CACHE.markFailed(visual.slug, visual.sha256);
            }
          })
      }
      if (this.shouldRenderCustomAvatar()) {
        Image(this.customAvatarUrl())
          .width(this.tileSize()).height(this.tileSize()).borderRadius(AppRadius.lg)
          .backgroundColor(this.pal().surface)
          .objectFit(ImageFit.Cover)
          .onComplete((): void => {
            if (this.avatarKey === this.brandKey(visual)) {
              this.customAvatarFailed = false;
              this.customAvatarReady = true;
            }
          })
          .onError((): void => {
            if (this.avatarKey === this.brandKey(visual)) {
              this.customAvatarFailed = true;
              this.customAvatarReady = false;
              this.brandReady = false;
            }
          })
      }
    }
    .width(this.tileSize()).height(this.tileSize())
    .borderRadius(AppRadius.lg)
    .clip(true)
    .backgroundColor(visual.background)
    .margin({ right: this.breakpoint === 'sm' ? AppSpace.md + 2 : AppSpace.lg })
    .accessibilityLevel('no')
  }

  build() {
    Row() {
      if (this.showCheckbox) {
        Checkbox()
          .select(this.checkboxSelected)
          .contentModifier(liquidCheckbox(appUiSwitchOnColor(this.accentColor, this.pal().text)))
          .margin({ right: AppSpace.md })
          .onChange((v: boolean) => { if (this.onCheckChange) { this.onCheckChange(v); } })
      }
      Row() {
        // An explicitly stored avatar wins; otherwise known brands use the
        // bundled rawfile resource and initials remain the final fallback.
        this.brandAvatar(this.visualForBuild(), this.avatarToken)

        Column() {
          Row() {
            Text(this.primaryLabel())
              .fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
              .fontColor(this.pal().text).fontFamily(AppTheme.fontFamily)
              .maxLines(1).layoutWeight(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.entry.locked) {
              SymbolGlyph($r('sys.symbol.ohos_lock'))
                .fontSize(AppSize.iconXs)
                .fontColor([appUiAccentInk(this.accentColor, this.pal().text)])
                .margin({ left: AppSpace.sm })
            }
          }
          if (this.secondaryLabel() !== '') {
            Text(this.secondaryLabel())
              .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text2)
              .fontFamily(AppTheme.fontFamily)
              .margin({ top: AppSpace.xxs }).maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          if (this.entry.locked || this.pageLocked) {
            Text(t('keyvault_crypto.totpcodecard.2db5e9', undefined, '已锁定 · 需要验证', this.i18nRevision))
              .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text3)
              .fontFamily(AppTheme.fontFamily).margin({ top: AppSpace.xxs })
          } else if (!this.secretAvailable()) {
            Text(secretFieldStateMessage(CloudStore.getInstance().secretFieldState(
              'totpentries', this.entry.id, 'secret'), t('keyvault_crypto.totpcodecard.0d1965', undefined, '密钥', this.i18nRevision)) || t('keyvault_crypto.totpcodecard.4fd4a7', undefined, '密钥不可用 · 请解锁主密码或重新绑定', this.i18nRevision))
              .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale).fontColor(this.pal().text3)
              .fontFamily(AppTheme.fontFamily).margin({ top: AppSpace.xxs })
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)

        if (this.codeVisible()) {
          Column() {
            // The new code fades in over the old one instead of replacing it in one frame.
            Stack({ alignContent: Alignment.End }) {
              ForEach([this.codeStr], (_code: string): void => {
                Text(this.groupedCode())
                  .fontSize(AppType.title2.size).maxFontScale(AppType.denseMaxFontScale).fontWeight(AppWeight.bold)
                  // A light accent is too faint for the code on a white card: then the text colour.
                  .fontColor(appUiAccentTextOnSurface(this.accentColor, this.pal().text)).fontFamily('monospace')
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .transition(AppMotion.fadeTransition())
              }, (code: string): string => code)
            }
            Row() {
              // The bar slides through each second; a new period jumps back to full.
              Stack({ alignContent: Alignment.Start }) {
                Column().width('100%').height(3).borderRadius(AppRadius.full).backgroundColor(this.pal().divider)
                Column()
                  .width(`${Math.max(0, Math.min(1, this.remaining / Math.max(1, this.entry.period))) * 100}%`)
                  .height(3).borderRadius(AppRadius.full)
                  .backgroundColor(this.expiring() ? this.pal().warning : appUiButtonFill(this.accentColor))
                  .animation(AppMotion.ease(this.progressRestarted ? 0 : TOTP_TICK_MS, Curve.Linear))
              }.width(60).height(3)
              Text(`${this.remaining}s`)
                .fontSize(AppType.caption.size).maxFontScale(AppType.denseMaxFontScale)
                .fontColor(this.expiring() ? this.pal().warning : this.pal().text3)
                .fontFamily('monospace').margin({ left: AppSpace.sm })
            }.margin({ top: AppSpace.xs })
            .accessibilityLevel('no')
          }.alignItems(HorizontalAlign.End)
        } else {
          SymbolGlyph($r('sys.symbol.ohos_lock'))
            .fontSize(AppSize.iconLg)
            .fontColor([this.pal().text3])
            .accessibilityLevel('no')
        }
      }
      .layoutWeight(1)
      .focusable(true)
      .focusBox({
        margin: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
        strokeWidth: LengthMetrics.vp(AppStroke.focus)
      })
      .accessibilityGroup(true)
      .accessibilityRole(this.showCheckbox ? AccessibilityRoleType.CHECKBOX : AccessibilityRoleType.BUTTON)
      .accessibilityChecked(this.showCheckbox && this.checkboxSelected)
      .accessibilityText(this.cardA11yText())
      .accessibilityDescription(this.cardA11yHint())
      .onTouch((event: TouchEvent): void => { this.onCardTouch(event); })
      .onClick((): void => { this.onCardTap(); })

      if (!this.showCheckbox && !this.pageLocked) {
        Button() {
          SymbolGlyph($r('sys.symbol.dot_grid_2x2')).fontSize(AppSize.iconMd).fontColor([this.pal().text])
            .accessibilityLevel('no')
        }
        .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full).padding(0)
        .backgroundColor(this.pal().surface)
        .hoverEffect(HoverEffect.Highlight)
        .responseRegion({ x: -AppSpace.xxs, y: -AppSpace.xxs, width: AppSize.minTouchTarget,
          height: AppSize.minTouchTarget })
        .focusBox({
          margin: LengthMetrics.vp(AppStroke.focus),
          strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
          strokeWidth: LengthMetrics.vp(AppStroke.focus)
        })
        .margin({ left: AppSpace.md })
        .accessibilityText(t('keyvault_crypto.totpcodecard.77836d', undefined, '更多操作', this.i18nRevision))
        .bindPopup(this.menuVisible, {
          builder: this.totpMenuBuilder(),
          placement: Placement.BottomRight,
          enableArrow: true,
          popupColor: this.pal().card,
          width: this.totpMenuWidth(),
          onStateChange: (e: Object) => {
            const ev: Record<string, boolean> = e as Record<string, boolean>;
            if (!ev['isVisible']) { this.menuVisible = false; }
          }
        })
        .onClick(() => {
          animateTo(AppMotion.ease(AppMotion.quick), () => { this.menuVisible = !this.menuVisible; });
        })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: this.breakpoint === 'sm' ? 66 : 80 })
    .padding(this.breakpoint === 'sm' ? AppSpace.lg : AppSpace.xl)
    .borderRadius(AppRadius.xl).backgroundColor(this.cardFill())
    .backgroundBlurStyle(BlurStyle.Regular)
    .border({
      width: this.cardSelected() ? AppStroke.thin : AppStroke.hairline,
      color: this.cardSelected() ? appUiButtonFill(this.accentColor) : this.pal().cardBorder,
      style: BorderStyle.Solid
    })
    .scale(this.pressed ? { x: 0.98, y: 0.98 } : { x: 1, y: 1 })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .onHover((hovering: boolean): void => { this.hovered = hovering; })
  }
}
