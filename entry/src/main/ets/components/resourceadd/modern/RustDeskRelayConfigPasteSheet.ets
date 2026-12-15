import { RustDeskRelayImportResult, RustDeskRelayImportService } from '../../../services/RustDeskRelayImportService';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType } from '../../../common/AppTokens';
import { appUiButtonFill } from '../../../common/AppUiColorPolicy';
import { AppSheetHeader } from '../../AppSheetHeader';
import { AppBanner, AppBannerKind } from '../../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppIconButton, AppIconTone } from '../../ui/AppIconButton';
import { appConfirm } from '../../ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/** The paste box is tall enough for a full RustDesk export without scrolling. */
const PASTE_AREA_HEIGHT: number = 170;

@Component
export struct RustDeskRelayConfigPasteSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** Back to the relay form. */
  onCancel: () => void = (): void => {};
  /** ✕: closes the whole sheet (the page asks first when something typed would be lost). */
  onClose: () => void = (): void => {};
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  onImported: (result: RustDeskRelayImportResult) => string = (_result: RustDeskRelayImportResult): string => '';

  @State configText: string = '';
  @State errorText: string = '';
  @State private areaFocused: boolean = false;

  private relayImporter: RustDeskRelayImportService = new RustDeskRelayImportService();

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  /** Back or 取消 with pasted text: ask before it is dropped (only 放弃 drops it; dismissing keeps editing). */
  private cancelWithConfirm(): void {
    if (this.configText.trim() === '') { this.onCancel(); return; }
    appConfirm({
      title: t('rustdesk.rustdeskrelayconfigpasteshee.6ac53d', undefined, '放弃粘贴的配置？', this.i18nRevision),
      message: t('rustdesk.rustdeskrelayconfigpasteshee.20c2ae', undefined, '粘贴的内容还没有解析和填写，返回后不会保留。', this.i18nRevision),
      confirmLabel: t('rustdesk.rustdeskrelayconfigpasteshee.b8a81b', undefined, '放弃', this.i18nRevision),
      cancelLabel: t('rustdesk.rustdeskrelayconfigpasteshee.3a481b', undefined, '继续编辑', this.i18nRevision),
      destructive: true
    }).then((discard: boolean): void => {
      if (discard) { this.onCancel(); }
    });
  }

  private parseAndImport(): void {
    const text: string = this.configText.trim();
    if (text.length === 0) {
      this.errorText = t('rustdesk.rustdeskrelayconfigpasteshee.9da4c0', undefined, '请先粘贴从 RustDesk 客户端复制的配置', this.i18nRevision);
      return;
    }
    if (text.length > RustDeskRelayImportService.MAX_FILE_SIZE) {
      this.errorText = t('rustdesk.rustdeskrelayconfigpasteshee.9c5228', undefined, '配置内容超过 256 KB 限制', this.i18nRevision);
      return;
    }
    const result: RustDeskRelayImportResult = this.relayImporter.parse(t('rustdesk.rustdeskrelayconfigpasteshee.95c951', undefined, '手动粘贴配置', this.i18nRevision), text);
    if (!result.ok) {
      this.errorText = result.error;
      return;
    }
    const saveError: string = this.onImported(result);
    if (saveError !== '') {
      this.errorText = saveError;
    }
  }

  build() {
    Column() {
      Row({ space: AppSpace.md }) {
        AppIconButton({ symbol: $r('sys.symbol.chevron_left'), label: t('rustdesk.rustdeskrelayconfigpasteshee.11d024', undefined, '返回', this.i18nRevision), tone: AppIconTone.SURFACE,
          diameter: AppSize.minTouchTarget, onTap: (): void => { this.cancelWithConfirm(); } })
        Column() {
          AppSheetHeader({
            title: t('rustdesk.rustdeskrelayconfigpasteshee.8e91a0', undefined, '粘贴 RustDesk 加密配置', this.i18nRevision),
            subtitle: t('rustdesk.rustdeskrelayconfigpasteshee.2e1751', undefined, '手动粘贴后解析，确认服务器 Key 类型后再保存', this.i18nRevision),
            horizontalPadding: 0,
            onClose: (): void => { this.onClose(); }
          })
        }.layoutWeight(1)
      }.width('100%').margin({ bottom: AppSpace.md })

      Text(t('rustdesk.rustdeskrelayconfigpasteshee.4e63ce', undefined, '请在 RustDesk 客户端复制服务器配置，再在下方输入框中手动粘贴。应用不会主动读取系统剪贴板。', this.i18nRevision))
        .fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight).fontColor(this.pal().text2)
        .width('100%').margin({ bottom: AppSpace.lg })

      TextArea({ placeholder: t('rustdesk.rustdeskrelayconfigpasteshee.87cf09', undefined, '粘贴从 RustDesk 复制来的加密配置', this.i18nRevision), text: this.configText })
        .height(PASTE_AREA_HEIGHT).width('100%').borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
        .fontSize(AppType.caption.size).fontFamily('monospace')
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).padding(AppSpace.lg)
        .caretColor(appUiButtonFill(this.accentColor))
        .border({
          width: AppStroke.thin,
          color: this.errorText !== '' ? this.pal().danger :
            (this.areaFocused ? appUiButtonFill(this.accentColor) : 'rgba(0,0,0,0)')
        })
        .accessibilityDescription(t('rustdesk.rustdeskrelayconfigpasteshee.da391d', undefined, 'RustDesk 加密配置', this.i18nRevision) + (this.errorText !== '' ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + this.errorText : ''))
        .onFocus((): void => { this.areaFocused = true; })
        .onBlur((): void => { this.areaFocused = false; })
        .onChange((value: string): void => {
          this.configText = value; this.errorText = '';
          this.onDirtyChange(value.trim() !== '');
        })

      if (this.errorText !== '') {
        Column() {
          AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
        }.width('100%').margin({ top: AppSpace.lg }).transition(AppMotion.slideUpTransition(AppSpace.md))
      }

      Row({ space: AppSpace.lg }) {
        AppButton({ label: t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.cancelWithConfirm(); } }).layoutWeight(1)
        AppButton({ label: t('rustdesk.rustdeskrelayconfigpasteshee.59b593', undefined, '解析并填写', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.parseAndImport(); } }).layoutWeight(1)
      }.width('100%').margin({ top: AppSpace.xl })
    }
    .width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.sheetPadding,
      bottom: AppSpace.xxxl })
    .constraintSize({ maxWidth: 760 }).backgroundColor(this.pal().sheetBg)
  }
}
