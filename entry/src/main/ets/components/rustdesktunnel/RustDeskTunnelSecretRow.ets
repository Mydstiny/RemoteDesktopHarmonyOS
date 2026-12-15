import { Palette, themePalette } from '../../common/Theme';
import { AppSpace, AppType } from '../../common/AppTokens';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppGroup } from '../ui/AppGroup';
import { RustDeskTunnelSecretAccess } from '../../services/rustdesktunnel/RustDeskTunnelSecretAccess';
import {
  RUSTDESK_TUNNEL_KEY_SUGGESTION,
  RustDeskTunnelSecretPanel,
  rustDeskTunnelSecretPanel
} from '../../services/rustdesktunnel/RustDeskTunnelPresentationPolicy';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * "保存密码" and what the master password's state means for it (spec 2a, 2d, 10b, 10e, 10f): the switch works only
 * when the store is ready; a locked store offers "解锁"; a conflict or a migration points at the encryption settings;
 * no master password suggests a key. Shared by the SSH form and the add-host flow so both say the same things.
 */
@Component
export struct RustDeskTunnelSecretRow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop theme: string = 'dark';
  @Prop accent: string = '#007DFF';
  @Prop secretAccess: string = 'ready';
  @Prop savePassword: boolean = false;
  onSavePasswordChange: (checked: boolean) => void = (_checked: boolean): void => {};
  onUnlock: () => void = (): void => {};
  onOpenEncryptionSettings: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private access(): RustDeskTunnelSecretAccess {
    if (this.secretAccess === 'ready' || this.secretAccess === 'locked' || this.secretAccess === 'not_configured' ||
      this.secretAccess === 'conflict') {
      return this.secretAccess;
    }
    return 'blocked';
  }

  private panel(): RustDeskTunnelSecretPanel { return rustDeskTunnelSecretPanel(this.access()); }

  build() {
    Column({ space: AppSpace.md }) {
      if (this.panel().notice.length > 0) {
        AppBanner({ kind: AppBannerKind.WARNING, message: this.panel().notice })
      }
      AppGroup() {
        AppSettingsSwitchRow({ title: t('rustdesk.shared.014b4d', undefined, '保存密码', this.i18nRevision), detail: this.panel().caption,
          isOn: this.savePassword && this.panel().canSave,
          isEnabled: this.panel().canSave,
          onChange: (checked: boolean): void => { this.onSavePasswordChange(checked); } })
      }
      if (this.panel().suggestKey) {
        Text(tr(RUSTDESK_TUNNEL_KEY_SUGGESTION, this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).width('100%')
      }
      if (this.panel().offerUnlock || this.panel().offerEncryptionSettings) {
        Row({ space: AppSpace.md }) {
          if (this.panel().offerUnlock) {
            AppButton({ label: t('rustdesk.rustdesktunnelsecretrow.eb7cf7', undefined, '解锁', this.i18nRevision), kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM,
              symbol: $r('sys.symbol.lock_fill'), a11yLabel: t('rustdesk.rustdesktunnelsecretrow.c8e4c6', undefined, '解锁主密码', this.i18nRevision),
              onTap: (): void => { this.onUnlock(); } })
          }
          if (this.panel().offerEncryptionSettings) {
            AppButton({ label: t('rustdesk.rustdesktunnelsecretrow.66a0bd', undefined, '前往加密设置', this.i18nRevision), kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM,
              onTap: (): void => { this.onOpenEncryptionSettings(); } })
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
