import { t } from './i18n/I18nService';
export interface RemoteVirtualTouchpadKeyboardGuide {
  title: string;
  message: string;
}

export function shouldShowRemoteVirtualTouchpadKeyboardGuide(protocol: string,
  connected: boolean, controlMode: number, shownThisSession: boolean,
  promptVisible: boolean, viewOnly: boolean, alreadyShownEver: boolean = false,
  alwaysVisible: boolean = false): boolean {
  if (!connected || shownThisSession || promptVisible || controlMode !== 0) { return false; }
  if (alreadyShownEver && !alwaysVisible) { return false; }
  if (protocol !== 'rdp' && protocol !== 'rustdesk' && protocol !== 'vnc') { return false; }
  return protocol !== 'vnc' || !viewOnly;
}

export function shouldRetryRemoteVirtualTouchpadKeyboardGuide(
  connected: boolean, retryCount: number): boolean {
  return connected && Number.isSafeInteger(retryCount) && retryCount >= 0 && retryCount < 2;
}

/** How touch input works now: written once here, shown in the first-run guide and in the one-time change notice. */
const REMOTE_TOUCH_GESTURES: string =
  '单指移动光标、轻点左键、按住不动再移动可拖动；双指轻点右键、三指轻点中键；双指或三指滑动滚动，快速划动后松手会继续滚一段。' +
  '画面放大后双指改为移动画面，滚动用三指。';

export function remoteVirtualTouchpadKeyboardGuide(
  protocol: string): RemoteVirtualTouchpadKeyboardGuide {
  if (protocol === 'vnc') {
    return {
      title: t('guide_release.remotevirtualtouchpadguidepo.f00865', undefined, '虚拟触控板已启用'),
      message: t('guide_release.remotevirtualtouchpadguidepo.231339', undefined, '需要输入文字时，展开贴边的 VNC 控制栏，点「键盘」。\n\n') + REMOTE_TOUCH_GESTURES
    };
  }
  const protocolLabel: string = protocol === 'rdp' ? 'RDP' : 'RustDesk';
  return {
    title: t('guide_release.remotevirtualtouchpadguidepo.f00865', undefined, '虚拟触控板已启用'),
    message: protocolLabel + t('guide_release.remotevirtualtouchpadguidepo.bb97be', undefined, ' 会话中需要输入文字时，点顶部或贴边会话栏的键盘入口。\n\n') + REMOTE_TOUCH_GESTURES
  };
}

/**
 * The touch-gesture change notice (once per device, see REMOTE_TOUCH_GESTURE_NOTICE_STORAGE_KEY): RDP, RustDesk and
 * VNC in a touch mode (触控板 or 直接触控), never over another prompt, never for a read-only VNC view.
 */
export function shouldShowRemoteTouchGestureNotice(protocol: string, connected: boolean, controlMode: number,
  promptVisible: boolean, viewOnly: boolean, alreadyShown: boolean): boolean {
  if (!connected || promptVisible || alreadyShown) { return false; }
  if (controlMode !== 0 && controlMode !== 1) { return false; }
  if (protocol !== 'rdp' && protocol !== 'rustdesk' && protocol !== 'vnc') { return false; }
  return protocol !== 'vnc' || !viewOnly;
}

export function remoteTouchGestureNotice(protocol: string): RemoteVirtualTouchpadKeyboardGuide {
  const wheelPlace: string = protocol === 'rdp' ? t('guide_release.remotevirtualtouchpadguidepo.2142db', undefined, '控制中心') :
    (protocol === 'vnc' ? t('guide_release.remotevirtualtouchpadguidepo.e69c4a', undefined, '贴边控制栏的「滚轮」') : t('guide_release.remotevirtualtouchpadguidepo.f944b3', undefined, '会话栏的「鼠标与触控」'));
  return {
    title: t('guide_release.remotevirtualtouchpadguidepo.1463a4', undefined, '触控操作有变化'),
    message: t('guide_release.remotevirtualtouchpadguidepo.cc4e8c', undefined, '· 轻点要短而稳才算点击，慢慢挪光标后抬手不会误点；按住约半秒不动再移动即可拖动。\n') +
      t('guide_release.remotevirtualtouchpadguidepo.37f028', undefined, '· 直接触控时长按会先震动，原地抬手是右键，接着移动则变成拖动。\n') +
      t('guide_release.remotevirtualtouchpadguidepo.57517a', undefined, '· 双指或三指滑动都能滚动，支持左右滚动，快速划动后松手会继续滚一段；画面放大后双指改为移动画面。\n') +
      t('guide_release.remotevirtualtouchpadguidepo.ed8ace', undefined, '· 三指轻点是中键。滚轮的方向和速度可以在') + wheelPlace + t('guide_release.remotevirtualtouchpadguidepo.b2593b', undefined, '里直接调，和「设置 › 远程滚轮」同步。')
  };
}
