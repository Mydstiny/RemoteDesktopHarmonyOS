import { REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH } from './RemoteSessionTopBarPolicy';
import { t } from './i18n/I18nService';

export type RdpSessionSettingActivation = 'live' | 'reconnect';

export const RDP_SESSION_CONTROL_ACCENT: string = '#4F8DFF';
export const RDP_SESSION_CONTROL_ACCENT_SOFT: string = 'rgba(79,141,255,0.22)';
export const RDP_SESSION_NEUTRAL_ACCENT: string = '#A8B0BF';
export const RDP_SESSION_NEUTRAL_ACCENT_SOFT: string = 'rgba(168,176,191,0.12)';

export interface RdpSessionPerformanceSummary {
  status: string;
  color: string;
  transport: string;
  frameAge: string;
  queueP95: string;
}

export function normalizeRdpSessionControlMode(mode: number): number {
  if (!Number.isFinite(mode)) { return 0; }
  const value: number = Math.floor(mode);
  return value >= 0 && value <= 2 ? value : 0;
}

export function normalizeRdpSessionColorDepth(depth: number): number {
  return depth === 16 || depth === 24 ? depth : 32;
}

/** Windows keeps only the first 7 characters of a redirected drive name (RDPDR PreferredDosName). */
export function normalizeRdpSessionDriveName(value: string): string {
  let out: string = '';
  for (let index: number = 0; index < value.length && out.length < 7; index++) {
    const ch: string = value.charAt(index);
    const code: number = ch.charCodeAt(0);
    const alnum: boolean = (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
    if (alnum || ch === '_' || ch === '-') {
      out += ch;
    } else if (ch === ' ' || ch === '.' || ch === '/' || ch === '\\') {
      out += '_';
    }
  }
  return out.length > 0 ? out : 'RemoteD';
}

/** 共享文件夹 (rdpDriveEnabled / rdpDriveName) is mounted and re-mounted during the session, so it is live. */
export function rdpSessionSettingActivation(key: string): RdpSessionSettingActivation {
  if (key === 'rdpDesktopResolutionId' || key === 'rdpRemoteUiScale' || key === 'rdpColorDepth' ||
    key === 'rdpAudioEnabled' || key === 'rdpAuthIdentityMode' ||
    key === 'rdpTlsWithoutNla' || key === 'rdpClipboardEnabled') {
    return 'reconnect';
  }
  return 'live';
}

function durationUs(value: number): string {
  if (!Number.isFinite(value) || value <= 0) { return '—'; }
  return value >= 1000 ? (value / 1000).toFixed(1) + ' ms' :
    Math.round(value).toString() + ' μs';
}

function ageMs(value: number): string {
  if (!Number.isFinite(value) || value < 0) { return '—'; }
  return Math.round(value).toString() + ' ms';
}

export function rdpSessionPerformanceSummary(lastRenderResult: number,
  lastRemoteUpdateAgeMs: number, queueP95Us: number,
  gfxChannelConnected: boolean): RdpSessionPerformanceSummary {
  const sampled: boolean = Number.isFinite(lastRemoteUpdateAgeMs) && lastRemoteUpdateAgeMs >= 0;
  const stalled: boolean = sampled &&
    lastRemoteUpdateAgeMs >= 2500;
  const failed: boolean = lastRenderResult < 0;
  return {
    status: failed ? t('rdp.rdpsessionsidebarpolicy.d6426a', undefined, '恢复中') : (!sampled ? t('rdp.rdpdiagnosticshud.04f6b5', undefined, '待采样') : (stalled ? t('rdp.rdpsessionsidebarpolicy.117343', undefined, '画面停滞') : t('rdp.rdpcontrolcenter.bd1ab1', undefined, '实时'))),
    color: failed || stalled ? '#FF6B6B' :
      (sampled ? RDP_SESSION_CONTROL_ACCENT : RDP_SESSION_NEUTRAL_ACCENT),
    transport: gfxChannelConnected ? 'GFX' : 'GDI',
    frameAge: ageMs(lastRemoteUpdateAgeMs),
    queueP95: durationUs(queueP95Us)
  };
}

/**
 * The RDP toolbar sits above the floating keyboard panels (zIndex 220). When 组合键与功能键 opens, an open rail
 * folds away so the panels are not covered; the folded handle then closes them, as it already does.
 */
export function rdpToolbarFoldsForShortcuts(shortcutsJustOpened: boolean, expanded: boolean): boolean {
  return shortcutsJustOpened && expanded;
}

/**
 * Room the floating panels keep free at the right edge in an RDP session: on a phone or tablet the folded rail
 * handle lives there above them; the PC toolbar sits at the top and needs none.
 */
export function rdpFloatingPanelRightInset(rdpToolbarShown: boolean, deviceClass: string): number {
  return rdpToolbarShown && deviceClass !== 'pc' ? REMOTE_SESSION_COLLAPSED_RAIL_TOUCH_WIDTH : 0;
}
