import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { ExtensionLoader } from './ExtensionLoader';
import { RdpTransportPreference } from './RdpTransportPreference';
import { t } from './i18n/I18nService';

/**
 * Whether this build lets the user turn reliable RDP-UDP on (Debug, or a release configured with
 * REMOTEDESK_RDP_UDP_RELEASE). When it does not, every UDP entry is hidden and behaviour is as before UDP existed.
 */
export function rdpUdpBuildAllowed(): boolean {
  try { return ExtensionLoader.getInstance().rdpUdpBuildAllowed(); } catch (_error) { return false; }
}

export const RDP_UDP_FIRST_PROMPT_TITLE: string = '尝试 UDP（测试版）';
export const RDP_UDP_FIRST_PROMPT_MESSAGE: string = '适合高延迟或丢包网络下的画面。如果 UDP 中断，连接会自动重建。';

/**
 * Asks once per device before the first host is switched to UDP. Resolves true when the user agrees, or when the
 * explanation was shown before.
 */
export function confirmRdpUdpFirstUse(uiContext: UIContext, context: common.Context): Promise<boolean> {
  if (RdpTransportPreference.firstPromptSeen(context)) { return Promise.resolve(true); }
  return uiContext.getPromptAction().showDialog({
    title: RDP_UDP_FIRST_PROMPT_TITLE,
    message: RDP_UDP_FIRST_PROMPT_MESSAGE,
    buttons: [{ text: t('rdp.rdpsecuritykeyprompt.4d0b46', undefined, '取消'), color: '#8A8A8A' }, { text: t('rdp.rdpudpavailability.256783', undefined, '开启'), color: '#007DFF' }]
  }).then((result: promptAction.ShowDialogSuccessResponse): boolean => {
    if (result.index !== 1) { return false; }
    RdpTransportPreference.markFirstPromptSeen(context);
    return true;
  }).catch((): boolean => false);
}
