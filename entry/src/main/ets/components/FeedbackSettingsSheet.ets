/**
 * FeedbackSettingsSheet.ets — 反馈子选项卡：邮箱反馈 / 畅联群聊。
 */
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { DiagnosticAutoFeedbackStore } from '../services/DiagnosticAutoFeedbackStore';
import { appUiAccentTextOnSurface, appUiButtonFill } from '../common/AppUiColorPolicy';
import {
  AppElevationLevel, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight, appElevation
} from '../common/AppTokens';
import { common, Want } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { HdsTabs, HdsTabsController } from '@kit.UIDesignKit';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import {
  SETTINGS_SUPPORT_EMAIL,
  SETTINGS_SUPPORT_SUBJECT
} from '../services/SettingsAccordionPolicy';
import {
  FeedbackCommunityManifest,
  feedbackCommunityImageUrl,
  feedbackCommunityRemainingText
} from '../services/FeedbackCommunityPolicy';
import { FeedbackCommunityService } from '../services/FeedbackCommunityService';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const FEEDBACK_QR_DECODE_EDGE: number = 640;
/** The sheet's widest layout on a tablet or PC. */
const SHEET_MAX_WIDTH: number = 620;
/** The icon-over-label tab bar. */
const TAB_BAR_HEIGHT: number = 56;
/** The large glyph over an empty or error state. */
const HERO_ICON: number = 40;
/** Loading and error states hold the QR code's place so the tab does not jump when it arrives. */
const QR_STATE_HEIGHT: number = 360;

@Component
export struct FeedbackSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'md';
  onClose: () => void = (): void => {};
  onOpenMail: () => void = (): void => {};

  @State community: FeedbackCommunityManifest | null = null;
  @State communityQrPixelMap: image.PixelMap | null = null;
  @State communityLoading: boolean = false;
  @State communityError: string = '';
  @State nowMs: number = Date.now();
  @State savingQr: boolean = false;
  @State activeTab: number = 0;
  /** 「连接失败时提示发送诊断日志」 (on by default; device-local). */
  @State autoFeedbackOn: boolean = true;
  /** Bumped when saving 「连接失败时提示发送诊断日志」 fails, so the switch returns to the kept value. */
  @State autoFeedbackRevision: number = 0;

  private readonly tabsController: HdsTabsController = new HdsTabsController();
  private readonly communityService: FeedbackCommunityService = new FeedbackCommunityService();
  private communityLoadEpoch: number = 0;
  private expiryTimer: number = -1;

  aboutToAppear(): void {
    this.autoFeedbackOn = DiagnosticAutoFeedbackStore.getInstance().isEnabled(getContext(this));
    this.communityLoadEpoch++;
    this.community = null;
    this.clearQrPixelMap();
    this.communityLoading = false;
    this.communityError = '';
    this.nowMs = Date.now();
    this.refreshCommunityQr();
    this.startExpiryTimer();
  }

  aboutToDisappear(): void {
    this.communityLoadEpoch++;
    this.communityLoading = false;
    this.stopExpiryTimer();
    this.clearQrPixelMap();
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string {
    return AppConfig.fontFamily;
  }

  private errorMessage(error: Object): string {
    if (error instanceof Error && error.message !== '') {
      return error.message;
    }
    const details: Record<string, Object> = error as Record<string, Object>;
    const message: Object | undefined = details['message'];
    const code: Object | undefined = details['code'];
    if (typeof message === 'string' && (message as string) !== '') {
      if (typeof code === 'number') {
        return t('legal_about.feedbacksettingssheet.700071', undefined, '错误码 ', this.i18nRevision) + (code as number).toString() + t('common.punct.colon_sep', undefined, '：', this.i18nRevision) + (message as string);
      }
      return message as string;
    }
    return t('legal_about.feedbacksettingssheet.ec1ec9', undefined, '暂时无法读取云端二维码，请稍后重试。', this.i18nRevision);
  }

  private startExpiryTimer(): void {
    this.stopExpiryTimer();
    this.expiryTimer = setInterval((): void => {
      this.nowMs = Date.now();
      if (this.community !== null && this.community.expiresAt <= this.nowMs) {
        this.community = null;
        this.clearQrPixelMap();
        this.communityError = t('legal_about.feedbacksettingssheet.8bf370', undefined, '二维码已过期，请刷新后重试', this.i18nRevision);
      }
    }, 1000);
  }

  private stopExpiryTimer(): void {
    if (this.expiryTimer >= 0) {
      clearInterval(this.expiryTimer);
      this.expiryTimer = -1;
    }
  }

  private async refreshCommunityQr(): Promise<void> {
    if (this.communityLoading) { return; }
    const loadEpoch: number = this.communityLoadEpoch;
    this.communityLoading = true;
    this.communityError = '';
    try {
      const manifest: FeedbackCommunityManifest = await this.communityService.fetchManifest();
      const bytes: ArrayBuffer = await this.communityService.downloadQrImage(
        feedbackCommunityImageUrl(manifest)
      );
      const source: image.ImageSource = image.createImageSource(bytes);
      let pixelMap: image.PixelMap;
      try {
        pixelMap = await source.createPixelMap({
          desiredSize: this.qrDecodeSize(source),
          desiredPixelFormat: image.PixelMapFormat.RGBA_8888
        });
      } finally {
        source.release();
      }
      if (loadEpoch !== this.communityLoadEpoch) {
        this.releasePixelMap(pixelMap);
        return;
      }
      const previousPixelMap: image.PixelMap | null = this.communityQrPixelMap;
      this.communityQrPixelMap = pixelMap;
      this.community = manifest;
      this.nowMs = Date.now();
      this.releasePixelMap(previousPixelMap);
    } catch (error) {
      if (loadEpoch !== this.communityLoadEpoch) { return; }
      this.community = null;
      this.clearQrPixelMap();
      this.communityError = this.errorMessage(error as Object);
    } finally {
      if (loadEpoch === this.communityLoadEpoch) {
        this.communityLoading = false;
      }
    }
  }

  private releasePixelMap(pixelMap: image.PixelMap | null): void {
    if (pixelMap === null) { return; }
    try {
      pixelMap.release();
    } catch (_error) {
      // 解码对象释放失败不影响页面关闭或重试。
    }
  }

  /** Downsample large QR images without changing their aspect ratio. */
  private qrDecodeSize(source: image.ImageSource): image.Size {
    const size: image.Size = source.getImageInfoSync().size;
    const longestEdge: number = Math.max(size.width, size.height);
    if (longestEdge <= FEEDBACK_QR_DECODE_EDGE) {
      return { width: size.width, height: size.height };
    }
    const scale: number = FEEDBACK_QR_DECODE_EDGE / longestEdge;
    return {
      width: Math.max(1, Math.round(size.width * scale)),
      height: Math.max(1, Math.round(size.height * scale))
    };
  }

  private clearQrPixelMap(): void {
    const pixelMap: image.PixelMap | null = this.communityQrPixelMap;
    this.communityQrPixelMap = null;
    this.releasePixelMap(pixelMap);
  }


  private communityManifestIsCurrent(
    current: FeedbackCommunityManifest,
    latest: FeedbackCommunityManifest
  ): boolean {
    return current.version === latest.version &&
      current.qrImageUrl === latest.qrImageUrl &&
      current.expiresAt === latest.expiresAt;
  }

  private async openJoinLink(): Promise<void> {
    const manifest: FeedbackCommunityManifest | null = this.community;
    if (manifest === null || manifest.joinUrl === '') {
      appToast(t('legal_about.feedbacksettingssheet.dcb21f', undefined, '当前未配置直接跳转链接，请保存二维码扫描', this.i18nRevision));
      return;
    }
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: manifest.joinUrl
      };
      await ctx.startAbility(want);
    } catch (error) {
      appToast(t('legal_about.feedbacksettingssheet.a140f5', undefined, '当前设备无法直接打开，请保存二维码后扫描', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  private async saveQrImage(result: SaveButtonOnClickResult): Promise<void> {
    if (result !== SaveButtonOnClickResult.SUCCESS) {
      appToast(t('legal_about.feedbacksettingssheet.434f67', undefined, '未获得相册保存授权，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    const manifest: FeedbackCommunityManifest | null = this.community;
    if (manifest === null || this.savingQr) { return; }
    this.savingQr = true;
    try {
      if (manifest.expiresAt <= Date.now()) {
        await this.refreshCommunityQr();
        throw new Error(t('legal_about.feedbacksettingssheet.245236', undefined, '二维码已过期，已刷新，请重试保存', this.i18nRevision));
      }
      // 保存前重新读取清单，防止用户打开页面后服务器已经轮换二维码。
      const latest: FeedbackCommunityManifest = await this.communityService.fetchManifest();
      if (!this.communityManifestIsCurrent(manifest, latest)) {
        await this.refreshCommunityQr();
        throw new Error(t('legal_about.feedbacksettingssheet.bdd5ae', undefined, '二维码已更新，已刷新，请使用最新二维码重试', this.i18nRevision));
      }
      const bytes: ArrayBuffer = await this.communityService.downloadQrImage(
        feedbackCommunityImageUrl(latest)
      );
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const helper = photoAccessHelper.getPhotoAccessHelper(ctx);
      const assetChangeRequest: photoAccessHelper.MediaAssetChangeRequest =
        photoAccessHelper.MediaAssetChangeRequest.createAssetRequest(
          ctx,
          photoAccessHelper.PhotoType.IMAGE,
          'jpg',
          { title: t('legal_about.feedbacksettingssheet.c099f4', undefined, '畅联群聊二维码', this.i18nRevision) }
        );
      assetChangeRequest.addResource(photoAccessHelper.ResourceType.IMAGE_RESOURCE, bytes);
      await helper.applyChanges(assetChangeRequest);
      appToast(t('legal_about.feedbacksettingssheet.f52946', undefined, '二维码已保存到相册', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (error) {
      appToast(t('legal_about.feedbacksettingssheet.b12163', undefined, '保存失败：', this.i18nRevision) + this.errorMessage(error as Object), AppToastKind.ERROR);
    } finally {
      this.savingQr = false;
    }
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('legal_about.feedbacksettingssheet.42a36e', undefined, '反馈', this.i18nRevision), subtitle: t('legal_about.feedbacksettingssheet.865eea', undefined, '选择一种方式联系作者或加入用户群', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.onClose(); } }).margin({ top: AppSpace.md })

      HdsTabs({ controller: this.tabsController }) {
        TabContent() { this.emailContent() }
          .focusable(false).tabBar(this.emailTabBar)
        TabContent() { this.communityContent() }
          .focusable(false).tabBar(this.communityTabBar)
      }
      .barOverlap(false)
      .barPosition(BarPosition.Start)
      .barHeight(TAB_BAR_HEIGHT)
      .vertical(false)
      .onChange((index: number): void => { this.activeTab = index; })
      .width('100%').layoutWeight(1)
    }
    .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, bottom: AppSpace.xxxl })
    .width('100%')
    .constraintSize({ maxWidth: SHEET_MAX_WIDTH })
    // The host sheet sets the height (fitted to the window); the tabs scroll inside it.
    .height('100%')
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxxl)
  }

  private tabInk(index: number): string {
    return this.activeTab === index ? appUiAccentTextOnSurface(this.accentColor, this.pal().text) : this.pal().text3;
  }

  @Builder emailTabBar() {
    Column({ space: AppSpace.xs }) {
      SymbolGlyph($r('sys.symbol.envelope_fill')).fontSize(AppSize.iconMd)
        .fontColor([this.tabInk(0)]).accessibilityLevel('no')
      Text(t('legal_about.feedbacksettingssheet.59a7fa', undefined, '邮箱反馈', this.i18nRevision)).fontSize(AppType.caption.size).fontWeight(this.activeTab === 0 ? AppWeight.medium : AppWeight.regular)
        .fontColor(this.tabInk(0)).maxFontScale(AppType.denseMaxFontScale)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.alignItems(HorizontalAlign.Center).justifyContent(FlexAlign.Center)
    .padding({ left: AppSpace.xs, right: AppSpace.xs })
    .constraintSize({ minHeight: AppSize.minTouchTarget })
    .accessibilityGroup(true).accessibilitySelected(this.activeTab === 0)
  }

  @Builder communityTabBar() {
    Column({ space: AppSpace.xs }) {
      SymbolGlyph($r('sys.symbol.person_2_fill')).fontSize(AppSize.iconMd)
        .fontColor([this.tabInk(1)]).accessibilityLevel('no')
      Text(t('legal_about.feedbacksettingssheet.0d6dd2', undefined, '加入畅联群聊', this.i18nRevision)).fontSize(AppType.caption.size).fontWeight(this.activeTab === 1 ? AppWeight.medium : AppWeight.regular)
        .fontColor(this.tabInk(1)).maxFontScale(AppType.denseMaxFontScale)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }.alignItems(HorizontalAlign.Center).justifyContent(FlexAlign.Center)
    .padding({ left: AppSpace.xs, right: AppSpace.xs })
    .constraintSize({ minHeight: AppSize.minTouchTarget })
    .accessibilityGroup(true).accessibilitySelected(this.activeTab === 1)
  }

  @Builder emailContent() {
    Scroll() {
      Column() {
        Column({ space: AppSpace.md }) {
          SymbolGlyph($r('sys.symbol.envelope_fill')).fontSize(HERO_ICON)
            .fontColor([appUiButtonFill(this.accentColor)]).accessibilityLevel('no')
          Text(t('legal_about.feedbacksettingssheet.bf4df8', undefined, '通过邮箱反馈', this.i18nRevision)).fontSize(AppType.title3.size).lineHeight(AppType.title3.lineHeight)
            .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(this.font()).margin({ top: AppSpace.md })
          Text(t('legal_about.feedbacksettingssheet.162e4c', undefined, '适合提交问题、功能建议和截图。点击后会打开系统邮件编辑器，并自动填写收件人、主题和设备信息。', this.i18nRevision))
            .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight + 2).textAlign(TextAlign.Center)
            .fontColor(this.pal().text2).fontFamily(this.font())
        }.width('100%').alignItems(HorizontalAlign.Center)
          .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.huge, bottom: AppSpace.xxxl })

        Column({ space: AppSpace.sm }) {
          Text(SETTINGS_SUPPORT_EMAIL).fontSize(AppType.callout.size).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).fontFamily(this.font())
          Text(t('legal_about.feedbacksettingssheet.db0f47', undefined, '主题：', this.i18nRevision) + tr(SETTINGS_SUPPORT_SUBJECT, this.i18nRevision)).fontSize(AppType.caption.size)
            .fontColor(this.pal().text2).fontFamily(this.font())
        }.width('100%').alignItems(HorizontalAlign.Start)
          .padding(AppSpace.cardPadding).borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
          .accessibilityGroup(true)

        AppButton({ label: t('legal_about.feedbacksettingssheet.a39503', undefined, '打开邮件编辑器', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.onOpenMail(); } })
          .width('100%').margin({ top: AppSpace.xl, bottom: AppSpace.lg })

        Column() {
          AppSettingsSwitchRow({ title: t('legal_about.feedbacksettingssheet.f5b54c', undefined, '连接失败时提示发送诊断日志', this.i18nRevision),
            detail: t('legal_about.feedbacksettingssheet.702e8b', undefined, '遇到堡垒机或旧系统这类无法复现的连接失败时，错误界面会提示把最近几分钟的诊断日志（只有数字代码）', this.i18nRevision) +
              t('legal_about.feedbacksettingssheet.04bdbb', undefined, '用邮件发给开发者；由你决定是否发送。关闭后不再提示，也不再在内存里保留这些日志。', this.i18nRevision),
            isOn: this.autoFeedbackOn, revision: this.autoFeedbackRevision,
            onChange: (on: boolean): void => {
              if (DiagnosticAutoFeedbackStore.getInstance().setEnabled(getContext(this), on)) {
                this.autoFeedbackOn = on;
              } else {
                // The switch returns to the kept value.
                this.autoFeedbackRevision++;
                appToast(t('legal_about.feedbacksettingssheet.4c9155', undefined, '没能保存这个设置', this.i18nRevision), AppToastKind.ERROR);
              }
            } })
        }.width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)
          .margin({ bottom: AppSpace.xxxl })
      }.width('100%')
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }

  /**
   * A QR code on the white it needs to scan, inside a rounded frame on the theme's card so it does not glare as a bare
   * white block in dark mode. It fades in when it arrives.
   */
  @Builder qrFrame(pixelMap: image.PixelMap, edge: number) {
    Column() {
      Column() {
        Image(pixelMap)
          .width(edge).height(edge)
          .objectFit(ImageFit.Contain)
          .accessibilityText(t('legal_about.feedbacksettingssheet.2d0366', undefined, '二维码', this.i18nRevision))
      }.padding(AppSpace.lg).backgroundColor(Color.White).borderRadius(AppRadius.lg)
    }
    .padding(AppSpace.sm).borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
    .shadow(appElevation(AppElevationLevel.LOW, this.theme !== 'light'))
    .transition(AppMotion.fadeTransition())
  }

  @Builder communityContent() {
    Scroll() {
      Column() {
        if (this.communityLoading) {
          Column({ space: AppSpace.lg }) {
            LoadingProgress().width(AppSize.spinnerMd).height(AppSize.spinnerMd).color(appUiButtonFill(this.accentColor))
            Text(t('legal_about.feedbacksettingssheet.c69fe1', undefined, '正在获取最新二维码…', this.i18nRevision)).fontSize(AppType.body.size).fontColor(this.pal().text2)
              .fontFamily(this.font())
          }.width('100%').height(QR_STATE_HEIGHT).justifyContent(FlexAlign.Center)
        } else if (this.communityError !== '') {
          Column({ space: AppSpace.md }) {
            SymbolGlyph($r('sys.symbol.exclamationmark_triangle')).fontSize(HERO_ICON)
              .fontColor([this.pal().text3]).accessibilityLevel('no')
            Text(t('legal_about.feedbacksettingssheet.a61761', undefined, '二维码暂时不可用', this.i18nRevision)).fontSize(AppType.headline.size).fontWeight(AppWeight.medium)
              .fontColor(this.pal().text).fontFamily(this.font()).margin({ top: AppSpace.sm })
            Text(this.communityError).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight + 2)
              .textAlign(TextAlign.Center).fontColor(this.pal().text2).fontFamily(this.font())
            AppButton({ label: t('legal_about.feedbacksettingssheet.1d2dc9', undefined, '重新获取', this.i18nRevision), kind: AppButtonKind.PRIMARY,
              onTap: (): void => { this.refreshCommunityQr(); } })
              .margin({ top: AppSpace.md })
          }.width('100%').height(QR_STATE_HEIGHT).justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
        } else if (this.community !== null && this.communityQrPixelMap !== null) {
          Text(this.community.title).fontSize(AppType.title3.size).fontWeight(AppWeight.medium)
            .fontColor(this.pal().text).fontFamily(this.font()).margin({ top: AppSpace.xl, bottom: AppSpace.sm })
          Text(this.community.notice).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight + 2)
            .textAlign(TextAlign.Center).fontColor(this.pal().text2).fontFamily(this.font()).width('100%')
          this.qrFrame(this.communityQrPixelMap as image.PixelMap, this.breakpoint === 'sm' ? 250 : 286)
          Row({ space: AppSpace.sm }) {
            Text(feedbackCommunityRemainingText(this.community.expiresAt, this.nowMs))
              .fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFamily(this.font())
            AppButton({ label: t('legal_about.feedbacksettingssheet.38108e', undefined, '刷新', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              symbol: $r('sys.symbol.arrow_clockwise'), onTap: (): void => { this.refreshCommunityQr(); } })
          }.margin({ top: AppSpace.md })
          Row({ space: AppSpace.md }) {
            Row() {
              SaveButton().width('100%').height(AppSize.minTouchTarget).borderRadius(AppRadius.md)
                .onClick((_event: ClickEvent, result: SaveButtonOnClickResult): void => {
                  this.saveQrImage(result);
                })
            }.layoutWeight(1)
            if (this.community.joinUrl !== '') {
              AppButton({ label: t('legal_about.feedbacksettingssheet.6b983e', undefined, '直接打开', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
                onTap: (): void => { this.openJoinLink(); } })
                .layoutWeight(1)
            }
          }.width('100%').margin({ top: AppSpace.lg, bottom: AppSpace.xxxl })
        }
      }.width('100%').alignItems(HorizontalAlign.Center)
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
  }
}
