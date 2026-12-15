/**
 * LockGate.ets — 系统用户身份认证门。
 *
 * 单飞调度队列在 services/LockGateQueue.ets（无界面，宿主可测）；本文件保留原有导出、
 * 错误文案和锁屏密码对话框。所有系统认证（含端到端加密的指纹/面容快捷解锁）都走同一队列。
 */
import { Palette, themePalette } from '../common/Theme';
import { LockGateResult, showLockGate } from '../services/LockGateQueue';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

export {
  LockGateResult,
  LockGateRequestOptions,
  LockGateChallengeSource,
  showLockGate,
  showLockGateWithKinds,
  showLockGateWithOptions
} from '../services/LockGateQueue';

/** 根据认证失败的错误码返回用户友好的提示消息 */
export function lockGateErrorMessage(r: LockGateResult): string {
  const code: number = r.code;
  switch (code) {
    case -1: return t('common.lockgate.c136f3', undefined, '无法启动系统身份认证，请检查设备的锁屏密码和生物识别设置后重试');
    case 12500003: return ''; // 用户取消
    case 12500004: return t('common.auth.status.timeout', undefined, '认证超时');
    case 12500005: return t('common.lockgate.871ccb', undefined, '设备不支持该认证方式');
    case 12500006: return t('common.lockgate.cbdac4', undefined, '设备不支持该认证等级');
    case 12500007: return t('common.lockgate.3f15cc', undefined, '认证服务繁忙');
    case 12500009: return t('common.lockgate.89d317', undefined, '认证器已锁定，请稍后重试');
    case 12500010: return t('common.lockgate.753130', undefined, '未录入认证信息，请先在设置中录入');
    case 12500013: return t('common.lockgate.47b9e1', undefined, '锁屏密码已过期');
    default: return r.errMsg !== '' ? r.errMsg : t('common.lockgate.48927c', undefined, '认证失败 (code: ') + code + ')';
  }
}



@Component
export struct LockGatePinDialog {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  hostLabel: string = '';
  onResult?: (success: boolean) => void;
  onDismiss?: () => void;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private async verifyPin(): Promise<void> {
    const r: LockGateResult = await showLockGate(
      this.hostLabel || t('common.lockgate.938bc6', undefined, '验证系统锁屏密码', this.i18nRevision), 'pin');
    if (this.onResult) {
      this.onResult(r.ok);
    }
  }

  build() {
    Column() {
      Column() {
        Text(t('common.lockgate.a2ce6c', undefined, '安全验证', this.i18nRevision)).fontSize(18).fontWeight(FontWeight.Bold)
          .fontColor(this.pal().text).margin({ bottom: 4 })
        Text(this.hostLabel).fontSize(13).fontColor(this.pal().text2)
          .margin({ bottom: 20 })

        Text(t('common.lockgate.628602', undefined, '将使用设备的系统锁屏密码验证；应用不会读取或保存密码。', this.i18nRevision))
          .fontSize(13).fontColor(this.pal().text2).width('80%')

        Row() {
          Button(t('common.action.cancel', undefined, '取消', this.i18nRevision)).layoutWeight(1).height(44)
            .backgroundColor(this.pal().surface).fontColor(this.pal().text2).borderRadius(10)
            .onClick(() => { if (this.onDismiss) { this.onDismiss(); } })
          Blank().width(12)
          Button(t('common.lockgate.fbb6c0', undefined, '使用锁屏密码', this.i18nRevision)).layoutWeight(1).height(44)
            .backgroundColor(this.accentColor).fontColor('#FFFFFF').borderRadius(10)
            .onClick(() => { this.verifyPin(); })
        }.width('80%').margin({ top: 20 })
      }
      .width('86%').padding(28).borderRadius(20)
      .backgroundColor(this.pal().bg).backgroundBlurStyle(BlurStyle.Regular)
      .shadow({ radius: 32, color: 'rgba(0,0,0,0.2)', offsetY: 8 })
      .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
    }
    .width('100%').height('100%')
    .backgroundColor(this.pal().lockOverlay)
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
  }
}
