/**
 * MicrophoneRedirect — the local microphone sent to the remote (RDP 录音重定向; RustDesk 语音对讲).
 *
 * The preference is per protocol and off by default. A connection asks native for the microphone only when the
 * preference is on and the system permission is granted; inside a session the switch then mutes and unmutes that
 * connection's capture (muting stops the platform capture, so the privacy indicator goes off).
 */
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { t } from './i18n/I18nService';

export const RDP_MIC_ENABLED_KEY: string = 'rdpMicEnabled';
export const RUSTDESK_MIC_ENABLED_KEY: string = 'rustdeskMicEnabled';
const MICROPHONE: Permissions = 'ohos.permission.MICROPHONE';

/** Native per-session microphone state (getSessionMicState). */
export interface SessionMicState {
  open: boolean;
  capturing: boolean;
  muted: boolean;
  failed: boolean;
}

/** The protocols whose remote can take the local microphone. */
export function micRedirectSupported(protocol: string): boolean {
  return protocol === 'rdp' || protocol === 'rustdesk';
}

/** Whether a new connection to `protocol` should ask for the microphone, given the two preferences. */
export function micRedirectWanted(protocol: string, rdpOn: boolean, rustdeskOn: boolean): boolean {
  if (protocol === 'rdp') { return rdpOn; }
  if (protocol === 'rustdesk') { return rustdeskOn; }
  return false;
}

/** The in-session switch: on = the microphone reaches the remote now (or will, at the next connection). */
export function micSwitchOn(startedWithMic: boolean, muted: boolean, preferenceOn: boolean): boolean {
  return startedWithMic ? !muted : preferenceOn;
}

/** The detail line under the in-session switch. */
export function micSwitchDetail(protocol: string, startedWithMic: boolean, muted: boolean, failed: boolean,
  preferenceOn: boolean): string {
  const target: string = protocol === 'rustdesk' ? t('common.microphoneredirect.11dcf5', undefined, '语音对讲') : t('common.microphoneredirect.4c0dc0', undefined, '远端的「远程音频」录音设备');
  if (startedWithMic) {
    if (failed) { return t('common.microphoneredirect.a6b798', undefined, '麦克风暂时不可用（可能被其他应用占用）；关掉再打开会重试'); }
    return muted ? t('common.microphoneredirect.3c60e5', undefined, '已静音；打开后继续把本机麦克风送到') + target : t('common.microphoneredirect.e9ac49', undefined, '本机麦克风正在送到') + target;
  }
  return preferenceOn ? t('common.microphoneredirect.dc25df', undefined, '已开启，下次连接时生效') : t('common.microphoneredirect.dfb5cb', undefined, '关闭；打开后下次连接时生效');
}

/** RustDesk 语音对讲 states (getRustDeskVoiceCallState). */
export const VOICE_IDLE: number = 0;
export const VOICE_REQUESTING: number = 1;
export const VOICE_ACTIVE: number = 2;
export const VOICE_REJECTED: number = 3;
export const VOICE_ENDED_BY_PEER: number = 4;
export const VOICE_FAILED: number = 5;

/** The menu check: a call is asked for or under way. */
export function rustDeskVoiceCallOn(state: number): boolean {
  return state === VOICE_REQUESTING || state === VOICE_ACTIVE;
}

export function rustDeskVoiceMenuLabel(state: number): string {
  if (state === VOICE_REQUESTING) { return t('common.microphoneredirect.ce42bd', undefined, '语音对讲（等待对方接听）'); }
  if (state === VOICE_ACTIVE) { return t('common.microphoneredirect.096b20', undefined, '语音对讲（通话中）'); }
  return t('common.microphoneredirect.11dcf5', undefined, '语音对讲');
}

/** The toast when the state changes to `state`; empty when there is nothing to say. */
export function rustDeskVoiceStateMessage(state: number): string {
  if (state === VOICE_ACTIVE) { return t('common.microphoneredirect.447089', undefined, '对方已接听，语音对讲中'); }
  if (state === VOICE_REJECTED) { return t('common.microphoneredirect.dc6952', undefined, '对方拒绝了语音对讲'); }
  if (state === VOICE_ENDED_BY_PEER) { return t('common.microphoneredirect.a0fe9a', undefined, '对方结束了语音对讲'); }
  if (state === VOICE_FAILED) { return t('common.microphoneredirect.c8dc5d', undefined, '语音对讲没有接通'); }
  return '';
}

/** Whether the microphone permission is granted now (no prompt). */
export function micPermissionGranted(context: common.UIAbilityContext): boolean {
  try {
    const manager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    return manager.checkAccessTokenSync(context.applicationInfo.accessTokenId, MICROPHONE) ===
      abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (error) {
    hilog.warn(0x0000, 'MicRedirect', 'permission check failed %{public}s', String((error as BusinessError).code));
    return false;
  }
}

/**
 * Asks for the microphone permission. `openSettingsOnDenial` (an explicit switch in 设置) falls back to the
 * system settings page after a denial; a connection only shows the first prompt.
 */
export async function ensureMicPermission(context: common.UIAbilityContext,
  openSettingsOnDenial: boolean): Promise<boolean> {
  if (micPermissionGranted(context)) { return true; }
  const manager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
  try {
    const result = await manager.requestPermissionsFromUser(context, [MICROPHONE]);
    if (result.authResults.length > 0 && result.authResults[0] === 0) { return true; }
    if (!openSettingsOnDenial) { return false; }
    const again: abilityAccessCtrl.GrantStatus[] = await manager.requestPermissionOnSetting(context, [MICROPHONE]);
    return again.length > 0 && again[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
  } catch (error) {
    hilog.warn(0x0000, 'MicRedirect', 'permission request failed %{public}s', String((error as BusinessError).code));
    return false;
  }
}
