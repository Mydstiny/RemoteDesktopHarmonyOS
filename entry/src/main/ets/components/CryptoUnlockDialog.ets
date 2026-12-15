/**
 * CryptoUnlockDialog.ets — 全局解锁对话框。输入的密码只留在这个组件的状态里。
 */
import { Palette, themePalette } from '../common/Theme';
import { appUiOnAccentText } from '../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

export interface CryptoUnlockDialogParams {
  reason: string;
  /** Replaces the unlock wording when this asks for the password of something else. */
  title?: string;
  placeholder?: string;
  actionLabel?: string;
  /** Resolves to '' on success, otherwise the message to show. */
  submit: (password: string) => Promise<string>;
  cancel: () => void;
}

@Builder
export function cryptoUnlockDialogBuilder(params: CryptoUnlockDialogParams) {
  CryptoUnlockDialogBody({ params })
}

@Component
struct CryptoUnlockDialogBody {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  params: CryptoUnlockDialogParams = { reason: '', submit: async (): Promise<string> => '', cancel: (): void => {} };
  @State private password: string = '';
  @State private message: string = '';
  @State private busy: boolean = false;
  @StorageProp('currentTheme') private theme: string = 'light';
  @StorageProp('accentColor') private accentColor: string = '#007DFF';

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  aboutToDisappear(): void {
    this.password = '';
    this.message = '';
  }

  private async submit(): Promise<void> {
    if (this.busy || this.password.length === 0) { return; }
    this.busy = true;
    this.message = '';
    const password: string = this.password;
    this.password = '';
    try {
      this.message = await this.params.submit(password);
    } catch (_error) {
      this.message = t('keyvault_crypto.cryptounlockdialog.641511', undefined, '解锁失败，请重试', this.i18nRevision);
    } finally {
      this.busy = false;
      this.password = '';
    }
  }

  build() {
    Column() {
      Text(this.params.title ?? t('keyvault_crypto.cryptounlockdialog.876499', undefined, '解锁加密数据', this.i18nRevision)).fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
        .margin({ bottom: 8 })
      Text(this.params.reason).fontSize(13).fontColor(this.pal().text2).width('100%').margin({ bottom: 12 })
      TextInput({ placeholder: this.params.placeholder ?? t('keyvault_crypto.cryptounlockdialog.20abf4', undefined, '输入主密码', this.i18nRevision), text: this.password })
        .type(InputType.Password).enableAutoFill(true).defaultFocus(true)
        .height(44).width('100%').fontSize(15)
        .backgroundColor(this.pal().surface).borderRadius(10)
        .padding({ left: 12, right: 12 })
        .onChange((value: string): void => { this.password = value; })
        .onSubmit((): void => { void this.submit(); })
      if (this.message !== '') {
        Text(this.message).fontSize(12).fontColor(this.pal().danger).width('100%').margin({ top: 8 })
      }
      Row() {
        Button(t('keyvault_crypto.cryptounlockdialog.4d0b46', undefined, '取消', this.i18nRevision)).layoutWeight(1).height(44).fontSize(14)
          .backgroundColor(this.pal().surface).fontColor(this.pal().text2).borderRadius(12)
          .onClick((): void => { this.params.cancel(); })
        Blank().width(12)
        Button(this.params.actionLabel ?? t('keyvault_crypto.cryptolockedbanner.eb7cf7', undefined, '解锁', this.i18nRevision)).layoutWeight(1).height(44).fontSize(14)
          .enabled(this.password.length > 0 && !this.busy).borderRadius(12)
          .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor))
          .onClick((): void => { void this.submit(); })
      }.width('100%').margin({ top: 16 })
    }
    .width(300).padding(20).borderRadius(16).backgroundColor(this.pal().bg)
  }
}
