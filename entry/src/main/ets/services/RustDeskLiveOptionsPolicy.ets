import { t } from './i18n/I18nService';
/**
 * RustDesk options that now change while connected (2026-10-07): privacy mode (Misc.toggle_privacy_mode — peers from
 * 1.2.4 on ignore the login option), remote audio and the codec (a live OptionMessage), and a Windows peer's virtual
 * displays. The peer answers privacy-mode requests with a BackNotification; these are the words the user reads.
 */

/** A privacy-mode implementation the peer offers, named as the official client names it (模式 1 / 模式 2). */
export interface RustDeskPrivacyImplChoice {
  /** The code the native core sends the key for: 1 mag, 2 exclude-from-capture, 3 virtual display, 4 macOS. */
  code: number;
  label: string;
}

/**
 * How long a request waits for the peer's BackNotification before the app says nothing came back. The peer itself
 * waits up to 7.5 s for a virtual display to plug in before it answers.
 */
export const RUSTDESK_PRIVACY_ANSWER_TIMEOUT_MS: number = 10000;

export const RUSTDESK_PRIVACY_NO_ANSWER_MESSAGE: string =
  '远端没有回应隐私模式请求：被控端 RustDesk 可能低于 1.2.4 或未开启隐私模式权限，下次连接时会按设置再请求';

export const RUSTDESK_PRIVACY_SEND_FAILED_MESSAGE: string = '隐私模式请求没能发送到远端，请稍后重试';

function rustDeskPrivacyImplLabel(code: number): string {
  if (code === 1 || code === 2) { return t('rustdesk.rustdeskliveoptionspolicy.74e89f', undefined, '隐私模式 1'); }
  if (code === 3) { return t('rustdesk.rustdeskliveoptionspolicy.7fb74e', undefined, '隐私模式 2'); }
  return t('rustdesk.rustdeskliveoptionspolicy.54d260', undefined, '隐私模式');
}

/**
 * The implementations to offer from the peer's list (bit n-1 for code n). Like the official client, a peer that lists
 * one or none gets the single 隐私模式 switch; a Windows peer with the service gets 模式 1 (screen covered) and
 * 模式 2 (virtual display), and each one is asked by its own key.
 */
export function rustDeskPrivacyImplChoices(mask: number): RustDeskPrivacyImplChoice[] {
  const choices: RustDeskPrivacyImplChoice[] = [];
  if (!Number.isFinite(mask) || mask <= 0) { return choices; }
  for (let code = 1; code <= 4; code++) {
    if ((Math.floor(mask) & (1 << (code - 1))) !== 0) {
      choices.push({ code: code, label: rustDeskPrivacyImplLabel(code) });
    }
  }
  return choices;
}

/** BackNotification.details as words (codes from the native core's privacy_details_code). */
export function rustDeskPrivacyReason(detailsCode: number): string {
  switch (detailsCode) {
    case 1: return t('rustdesk.rustdeskliveoptionspolicy.22f7c9', undefined, '隐私模式正被远端的其他连接占用');
    case 2: return t('rustdesk.rustdeskliveoptionspolicy.fff2db', undefined, '远端没有物理显示器，不需要隐私模式');
    case 3: return t('rustdesk.rustdeskliveoptionspolicy.3cd532', undefined, '远端有多块屏幕或许可证不支持');
    case 4: return t('rustdesk.rustdeskliveoptionspolicy.59aefd', undefined, '远端不支持这种隐私模式');
    case 5: return t('rustdesk.rustdeskliveoptionspolicy.30d24f', undefined, '隐私模式属于远端的其他连接');
    case 6: return t('rustdesk.rustdeskliveoptionspolicy.36e171', undefined, '远端处理超时，插入虚拟显示器可能较慢，可稍后再试');
    case 7: return t('rustdesk.rustdeskliveoptionspolicy.3b5557', undefined, '远端没有所选的隐私模式，请改用另一种');
    case 15: return t('rustdesk.rustdeskliveoptionspolicy.8cbfa4', undefined, '远端返回了错误，详情见被控端 RustDesk 日志');
    default: return '';
  }
}

/** BackNotification.PrivacyModeState → what happened, in plain words, with the reason the peer gave ('' : nothing). */
export function rustDeskPrivacyStateMessage(state: number, detailsCode: number = 0, implCode: number = 0): string {
  const reason: string = rustDeskPrivacyReason(detailsCode);
  const withReason = (text: string): string => reason.length > 0 ? text + t('common.punct.colon_sep', undefined, '：') + reason : text;
  const mode: string = implCode === 1 || implCode === 2 ? t('rustdesk.rustdeskliveoptionspolicy.a9ecd6', undefined, '（模式 1）') : (implCode === 3 ? t('rustdesk.rustdeskliveoptionspolicy.41e433', undefined, '（模式 2，虚拟显示器）') : '');
  switch (state) {
    case 2: return t('rustdesk.rustdeskliveoptionspolicy.cee958', undefined, '隐私模式已被远端的其他连接开启，本连接无法使用');
    case 3: return t('rustdesk.rustdeskliveoptionspolicy.b3fd41', undefined, '远端不支持隐私模式（多显示器、系统版本或许可证不支持）');
    case 4: return t('rustdesk.rustdeskliveoptionspolicy.c28a27', undefined, '隐私模式已开启') + mode + t('rustdesk.rustdeskliveoptionspolicy.02bbde', undefined, '，远端屏幕已变黑');
    case 5: return t('rustdesk.rustdeskliveoptionspolicy.0b3511', undefined, '远端没有允许隐私模式（需要在被控端的权限里允许）');
    case 6: return t('rustdesk.rustdeskliveoptionspolicy.deffed', undefined, '远端缺少隐私模式组件，未能开启');
    case 7: return withReason(t('rustdesk.rustdeskliveoptionspolicy.cc32bf', undefined, '隐私模式开启失败'));
    case 8: return t('rustdesk.rustdeskliveoptionspolicy.9982a5', undefined, '隐私模式已关闭');
    case 9: return t('rustdesk.rustdeskliveoptionspolicy.4c5bc9', undefined, '远端已关闭隐私模式');
    case 10: return withReason(t('rustdesk.rustdeskliveoptionspolicy.9f37a9', undefined, '隐私模式关闭失败'));
    case 11: return t('rustdesk.rustdeskliveoptionspolicy.9982a5', undefined, '隐私模式已关闭');
    default: return '';
  }
}

/**
 * This connection's privacy mode is on at the peer after this answer (true), off (false), or unchanged (null).
 * On by another connection (2) is not this one's: the official client leaves the session then.
 */
export function rustDeskPrivacyStateOn(state: number): boolean | null {
  if (state === 4) { return true; }
  if (state === 2 || state === 3 || state === 5 || state === 6 || state === 7 || state === 8 || state === 9 ||
    state === 11) {
    return false;
  }
  return null;
}

export function rustDeskCodecName(codec: number): string {
  switch (codec) {
    case 1: return 'VP8';
    case 2: return 'VP9';
    case 3: return 'AV1';
    case 4: return 'H.264';
    case 5: return 'H.265';
    default: return t('rustdesk.rustdeskdiagnosticshud.4afad8', undefined, '自动');
  }
}

/** Remote audio can be switched on live only when the session started with audio (its local player exists). */
export function rustDeskLiveAudioPossible(on: boolean, startedWithAudio: boolean): boolean {
  return !on || startedWithAudio;
}
