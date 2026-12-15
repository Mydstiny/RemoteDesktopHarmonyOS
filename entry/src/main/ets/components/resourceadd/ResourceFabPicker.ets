import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import { ProtocolIconKey, protocolIcon } from '../../services/ProtocolIconPolicy';
import { AppSheetHeader } from '../AppSheetHeader';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** Shared first-step picker matching HostProtocolPicker exactly. */
@Component
export struct ResourceFabPicker {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** PC has no camera scanner: 扫描二维码 is not offered there. */
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @Prop kind: string = 'ssh_key';
  onSelect: (option: string) => void = (_option: string): void => {};
  onClose: () => void = (): void => {};
  @State private hoverId: string = '';
  @State private pressId: string = '';
  /** Flips once the sheet is on screen, so the options fade in one after another. */
  @State private appeared: boolean = false;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private title(): string {
    if (this.kind === 'totp') { return t('common.qrcodescanner.a61a72', undefined, '添加 2FA 验证器', this.i18nRevision); }
    if (this.kind === 'gateway') { return t('common.resourcefabpicker.df118c', undefined, '添加中继服务器', this.i18nRevision); }
    if (this.kind === 'relay') { return t('common.resourcefabpicker.79e807', undefined, '添加 RustDesk 中继', this.i18nRevision); }
    return t('common.resourcefabpicker.24712f', undefined, '添加 SSH 密钥', this.i18nRevision);
  }

  private subtitle(): string {
    if (this.kind === 'totp') { return t('common.resourcefabpicker.c150e5', undefined, '选择验证器配置方式', this.i18nRevision); }
    if (this.kind === 'gateway') { return t('common.resourcefabpicker.65d459', undefined, '选择中继协议', this.i18nRevision); }
    if (this.kind === 'relay') { return t('common.resourcefabpicker.55eb1e', undefined, '选择服务器类型', this.i18nRevision); }
    return t('common.resourcefabpicker.1b6375', undefined, '选择密钥添加方式', this.i18nRevision);
  }

  private iconKey(id: string): ProtocolIconKey {
    // 'rustdesk' (gateway kind) is the RustDesk relay entry; oss / pro / advanced are RustDesk server types.
    if (id === 'rustdesk') { return 'rustdesk_relay'; }
    if (id === 'oss' || id === 'pro' || id === 'advanced') { return 'rustdesk'; }
    if (id === 'vnc') { return 'vnc_gateway'; }
    if (this.kind === 'ssh_key') { return 'key_vault'; }
    if (this.kind === 'totp') { return 'totp'; }
    return 'settings';
  }

  private rowFill(id: string): string {
    const base: string = this.pal().surface;
    if (this.pressId === id) { return appUiLayer(base, this.pal().pressedOverlay); }
    if (this.hoverId === id) { return appUiLayer(base, this.pal().hoverOverlay); }
    return base;
  }

  @Builder private option(id: string, title: string, subtitle: string, index: number) {
    Row({ space: AppSpace.lg }) {
      Stack() {
        SymbolGlyph(protocolIcon(this.iconKey(id))).fontSize(AppSize.iconLg)
          .fontColor([appUiAccentTextOnSurface(this.accentColor, this.pal().text)])
          .accessibilityLevel('no')
      }.width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.lg)
      .backgroundColor(this.pal().primarySoft)
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitle).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconMd).fontColor([this.pal().text3])
        .accessibilityLevel('no')
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight + AppSpace.md })
    .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.xl).backgroundColor(this.rowFill(id)).margin({ bottom: AppSpace.md })
    .scale(this.pressId === id ? { x: 0.98, y: 0.98 } : { x: 1, y: 1 })
    .animation(AppMotion.ease(AppMotion.instant))
    .opacity(this.appeared ? 1 : 0)
    .translate({ y: this.appeared ? 0 : AppSpace.md })
    .animation({ duration: AppMotion.duration(AppMotion.standard), curve: AppMotion.easeEnter,
      delay: AppMotion.staggerDelay(index) })
    .focusable(true)
    .focusBox({
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    })
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(title + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + subtitle)
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverId = id; } else if (this.hoverId === id) { this.hoverId = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressId = id; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressId = ''; }
    })
    .onClick((): void => { this.onSelect(id); })
  }

  build() {
    Column() {
      AppSheetHeader({ title: this.title(), subtitle: this.subtitle(), horizontalPadding: 0,
        onClose: (): void => { this.onClose(); } })
        .margin({ bottom: AppSpace.md })
      if (this.kind === 'ssh_key') {
        this.option('file', t('common.resourcefabpicker.58333d', undefined, '从文件导入', this.i18nRevision), t('common.resourcefabpicker.aec0c8', undefined, '选择现有 OpenSSH 私钥文件', this.i18nRevision), 0)
        this.option('generate', t('common.resourcefabpicker.9f9beb', undefined, '生成新密钥', this.i18nRevision), t('common.resourcefabpicker.24b926', undefined, '创建 ED25519 或 RSA 密钥对', this.i18nRevision), 1)
        this.option('paste', t('common.resourcefabpicker.6cf50b', undefined, '粘贴私钥', this.i18nRevision), t('common.resourcefabpicker.5c10e7', undefined, '粘贴已有私钥文本并检查', this.i18nRevision), 2)
      } else if (this.kind === 'totp') {
        if (!this.isDesktopDevice) {
          this.option('scan', t('common.qrcodescanner.58acc4', undefined, '扫描二维码', this.i18nRevision), t('common.resourcefabpicker.382c7e', undefined, '使用相机读取 TOTP 配置', this.i18nRevision), 0)
        }
        this.option('file', t('common.resourcefabpicker.58333d', undefined, '从文件导入', this.i18nRevision), t('common.resourcefabpicker.38a5c8', undefined, '支持 ATSF、TXT、JSON 和 CSV', this.i18nRevision), 1)
        this.option('uri', t('common.resourcefabpicker.6422bf', undefined, '导入 otpauth 配置', this.i18nRevision), t('common.resourcefabpicker.5b83d5', undefined, '粘贴 otpauth:// URI 后解析', this.i18nRevision), 2)
        this.option('manual', t('common.resourcefabpicker.58dc64', undefined, '手动输入', this.i18nRevision), t('common.resourcefabpicker.835735', undefined, '填写发行方、账户和密钥（Secret）', this.i18nRevision), 3)
      } else if (this.kind === 'gateway') {
        this.option('rustdesk', t('common.resourcefabpicker.fa5cd5', undefined, 'RustDesk 中继', this.i18nRevision), t('common.resourcefabpicker.bad471', undefined, '配置 RustDesk ID、中继与 Server Pro', this.i18nRevision), 0)
        this.option('vnc', 'VNC Gateway', t('common.resourcefabpicker.72fbb5', undefined, '配置 VNC Repeater 或版本化网关', this.i18nRevision), 1)
      } else {
        this.option('oss', 'RustDesk OSS', t('common.resourcefabpicker.36ba0a', undefined, '自建开源 ID 与中继服务', this.i18nRevision), 0)
        this.option('pro', 'RustDesk Server Pro', t('common.resourcefabpicker.80751c', undefined, 'API 登录与地址簿设备同步', this.i18nRevision), 1)
        this.option('advanced', t('common.resourcefabpicker.62bbd6', undefined, '高级自定义', this.i18nRevision), t('common.resourcefabpicker.b11a51', undefined, '配置完整服务器地址与端口', this.i18nRevision), 2)
      }
    }.width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md, bottom: AppSpace.lg })
    .backgroundColor(this.pal().sheetBg)
    .onAppear((): void => { this.appeared = true; })
  }
}
