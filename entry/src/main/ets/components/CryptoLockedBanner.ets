import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
/**
 * CryptoLockedBanner.ets — 加密数据已锁定时的中性提示条；未启用或已解锁时调用方不显示。
 */
@Component
export struct CryptoLockedBanner {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  textColor: ResourceColor = '#666666';
  actionColor: ResourceColor = '#0A59F7';
  surfaceColor: ResourceColor = '#F1F3F5';
  onUnlock: () => void = (): void => {};

  build() {
    Row() {
      Text(t('keyvault_crypto.cryptolockedbanner.aea26a', undefined, '加密数据已锁定', this.i18nRevision)).fontSize(13).fontColor(this.textColor).layoutWeight(1)
      Text(t('keyvault_crypto.cryptolockedbanner.eb7cf7', undefined, '解锁', this.i18nRevision)).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.actionColor)
    }
    .width('100%').padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(10).backgroundColor(this.surfaceColor)
    .onClick((): void => { this.onUnlock(); })
  }
}
