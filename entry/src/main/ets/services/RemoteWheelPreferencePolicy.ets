import { t } from './i18n/I18nService';
export type RemoteWheelProtocol = 'rdp' | 'rustdesk' | 'ssh' | 'vnc' | 'moonlight';

export const REMOTE_WHEEL_PREFERENCE_VERSION: number = 2;
export const REMOTE_WHEEL_PREFERENCE_VERSION_KEY: string =
  'remoteWheelPreferenceVersion';
export const RDP_REVERSE_WHEEL_KEY: string = 'rdpReverseWheel';
export const RUSTDESK_REVERSE_WHEEL_KEY: string = 'rustdeskReverseWheel';
export const SSH_REVERSE_WHEEL_KEY: string = 'sshReverseWheel';
export const VNC_REVERSE_WHEEL_KEY: string = 'vncReverseWheel';
export const MOONLIGHT_REVERSE_WHEEL_KEY: string = 'moonlightReverseWheel';
export const RUSTDESK_WHEEL_DIRECTION_FOLLOWS_KEYBOARD_KEY: string =
  'rustdeskWheelDirectionFollowsKeyboard';

export function defaultRustDeskWheelDirectionFollowsKeyboard(
  followsKeyboardPreferencePresent: boolean,
  storedFollowsKeyboard: boolean,
  legacyReverseWheel: boolean
): boolean {
  if (followsKeyboardPreferencePresent) { return storedFollowsKeyboard; }
  // Preserve an old reversed choice as manual. Legacy false was also the
  // default, so it adopts the new keyboard-following behavior.
  return !legacyReverseWheel;
}

export function rustDeskWheelReversedForKeyboardLayout(layout: string): boolean {
  return layout.trim().toLowerCase() === 'macos';
}

export interface RemoteWheelPreferences {
  rdp: boolean;
  rustdesk: boolean;
  ssh: boolean;
  vnc: boolean;
  moonlight: boolean;
}

export interface RemoteWheelPreferencePresence {
  rdp: boolean;
  rustdesk: boolean;
  ssh: boolean;
  vnc: boolean;
  moonlight: boolean;
}

export interface RemoteWheelPreferenceMigration {
  values: RemoteWheelPreferences;
  shouldPersist: boolean;
  version: number;
}

export interface RemoteWheelPreferenceUpdate {
  values: RemoteWheelPreferences;
  touched: RemoteWheelPreferencePresence;
}

export function defaultRemoteWheelPreferences(): RemoteWheelPreferences {
  return { rdp: false, rustdesk: false, ssh: false, vnc: false, moonlight: false };
}

export function remoteWheelProtocols(): RemoteWheelProtocol[] {
  return ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'];
}

export function remoteWheelPreferenceKey(protocol: RemoteWheelProtocol): string {
  if (protocol === 'rdp') { return RDP_REVERSE_WHEEL_KEY; }
  if (protocol === 'rustdesk') { return RUSTDESK_REVERSE_WHEEL_KEY; }
  if (protocol === 'ssh') { return SSH_REVERSE_WHEEL_KEY; }
  if (protocol === 'vnc') { return VNC_REVERSE_WHEEL_KEY; }
  return MOONLIGHT_REVERSE_WHEEL_KEY;
}

export function remoteWheelPreference(
  values: RemoteWheelPreferences,
  protocol: string
): boolean {
  if (protocol === 'rdp') { return values.rdp; }
  if (protocol === 'rustdesk') { return values.rustdesk; }
  if (protocol === 'ssh') { return values.ssh; }
  if (protocol === 'vnc') { return values.vnc; }
  if (protocol === 'moonlight') { return values.moonlight; }
  return false;
}

export function withRemoteWheelPreference(
  values: RemoteWheelPreferences,
  protocol: RemoteWheelProtocol,
  reversed: boolean
): RemoteWheelPreferences {
  return {
    rdp: protocol === 'rdp' ? reversed : values.rdp,
    rustdesk: protocol === 'rustdesk' ? reversed : values.rustdesk,
    ssh: protocol === 'ssh' ? reversed : values.ssh,
    vnc: protocol === 'vnc' ? reversed : values.vnc,
    moonlight: protocol === 'moonlight' ? reversed : values.moonlight
  };
}

/** Merge a possibly stale editor draft without reverting untouched protocols. */
export function applyRemoteWheelPreferenceUpdate(
  current: RemoteWheelPreferences,
  update: RemoteWheelPreferenceUpdate
): RemoteWheelPreferences {
  return {
    rdp: update.touched.rdp ? update.values.rdp : current.rdp,
    rustdesk: update.touched.rustdesk ? update.values.rustdesk : current.rustdesk,
    ssh: update.touched.ssh ? update.values.ssh : current.ssh,
    vnc: update.touched.vnc ? update.values.vnc : current.vnc,
    moonlight: update.touched.moonlight ? update.values.moonlight : current.moonlight
  };
}

/**
 * Split the legacy RDP/RustDesk/VNC switch without changing an upgraded
 * installation's observed direction. The VNC logical setting is only a
 * fallback when the shared legacy key was never stored.
 */
export function migrateRemoteWheelPreferences(
  current: RemoteWheelPreferences,
  present: RemoteWheelPreferencePresence,
  storedVersion: number,
  legacyVncReverseWheel: boolean
): RemoteWheelPreferenceMigration {
  const legacySharedPresent: boolean = present.rustdesk;
  const legacySharedValue: boolean = current.rustdesk;
  const values: RemoteWheelPreferences = {
    rdp: present.rdp ? current.rdp :
      (legacySharedPresent ? legacySharedValue : false),
    rustdesk: legacySharedPresent ? current.rustdesk : false,
    ssh: present.ssh ? current.ssh : false,
    vnc: present.vnc ? current.vnc :
      (legacySharedPresent ? legacySharedValue : legacyVncReverseWheel),
    moonlight: present.moonlight ? current.moonlight : false
  };
  const everyKeyPresent: boolean = present.rdp && present.rustdesk && present.ssh &&
    present.vnc && present.moonlight;
  return {
    values,
    shouldPersist: storedVersion < REMOTE_WHEEL_PREFERENCE_VERSION || !everyKeyPresent,
    version: REMOTE_WHEEL_PREFERENCE_VERSION
  };
}

function remoteWheelProtocolLabel(protocol: RemoteWheelProtocol): string {
  if (protocol === 'rdp') { return 'RDP'; }
  if (protocol === 'rustdesk') { return 'RustDesk'; }
  if (protocol === 'ssh') { return 'SSH'; }
  if (protocol === 'vnc') { return 'VNC'; }
  return 'Moonlight';
}

export function remoteWheelSelectionSummary(values: RemoteWheelPreferences): string {
  const protocols: RemoteWheelProtocol[] = remoteWheelProtocols();
  const reversedLabels: string[] = [];
  for (let i: number = 0; i < protocols.length; i++) {
    if (remoteWheelPreference(values, protocols[i])) {
      reversedLabels.push(remoteWheelProtocolLabel(protocols[i]));
    }
  }
  if (reversedLabels.length === 0) { return t('settings.remotewheelpreferencepolicy.a41ce7', undefined, '全部协议正常'); }
  if (reversedLabels.length === protocols.length) { return t('settings.remotewheelpreferencepolicy.9dc67b', undefined, '全部协议反转'); }
  return t('settings.remotewheelpreferencepolicy.d17387', undefined, '已反转：') + reversedLabels.join(t('common.punct.enum_sep', undefined, '、'));
}

// ---------------------------------------------------------------- speed

/**
 * 设置 › 显示与交互 › 远程滚轮: each protocol's wheel speed, a percentage of its tuned default (100). One wheel
 * notch, one touchpad stroke or one two-finger swipe moves the remote this much more or less.
 */
export const REMOTE_WHEEL_SPEED_DEFAULT: number = 100;
export const REMOTE_WHEEL_SPEED_MIN: number = 10;
export const REMOTE_WHEEL_SPEED_MAX: number = 1000;
/**
 * VNC servers differ most (macOS Screen Sharing and UltraVNC scroll little per click): device acceptance settled on
 * 1000% for them before the calmer default (2026-08: 10 clicks a tick), so its range goes well past that.
 */
export const VNC_WHEEL_SPEED_MAX: number = 2000;
/** Stepless: any whole percent. */
export const REMOTE_WHEEL_SPEED_STEP: number = 1;
/** Slider positions on the logarithmic track (see remoteWheelSpeedSliderPosition). */
export const REMOTE_WHEEL_SPEED_SLIDER_MAX: number = 1000;
export const RDP_WHEEL_SPEED_KEY: string = 'rdpWheelSpeed';
export const RUSTDESK_WHEEL_SPEED_KEY: string = 'rustdeskWheelSpeed';
export const SSH_WHEEL_SPEED_KEY: string = 'sshWheelSpeed';
export const VNC_WHEEL_SPEED_KEY: string = 'vncWheelSpeed';
export const MOONLIGHT_WHEEL_SPEED_KEY: string = 'moonlightWheelSpeed';

export interface RemoteWheelSpeeds {
  rdp: number;
  rustdesk: number;
  ssh: number;
  vnc: number;
  moonlight: number;
}

export function defaultRemoteWheelSpeeds(): RemoteWheelSpeeds {
  return { rdp: 100, rustdesk: 100, ssh: 100, vnc: 100, moonlight: 100 };
}

export function remoteWheelSpeedKey(protocol: RemoteWheelProtocol): string {
  if (protocol === 'rdp') { return RDP_WHEEL_SPEED_KEY; }
  if (protocol === 'rustdesk') { return RUSTDESK_WHEEL_SPEED_KEY; }
  if (protocol === 'ssh') { return SSH_WHEEL_SPEED_KEY; }
  if (protocol === 'vnc') { return VNC_WHEEL_SPEED_KEY; }
  return MOONLIGHT_WHEEL_SPEED_KEY;
}

/** The highest speed a protocol offers (VNC 2000%, the others 1000%). */
export function remoteWheelSpeedMax(protocol: string): number {
  return protocol === 'vnc' ? VNC_WHEEL_SPEED_MAX : REMOTE_WHEEL_SPEED_MAX;
}

/** A stored or typed speed: a whole percent within the protocol's range; anything unreadable is the default. */
export function normalizeRemoteWheelSpeed(value: number, protocol: string = ''): number {
  if (!Number.isFinite(value) || value <= 0) { return REMOTE_WHEEL_SPEED_DEFAULT; }
  return Math.max(REMOTE_WHEEL_SPEED_MIN, Math.min(remoteWheelSpeedMax(protocol), Math.round(value)));
}

/** Where a speed sits on the slider. The track is logarithmic: equal travel is an equal ratio, 100% near the middle. */
export function remoteWheelSpeedSliderPosition(speed: number, protocol: string = ''): number {
  const value: number = normalizeRemoteWheelSpeed(speed, protocol);
  return Math.log(value / REMOTE_WHEEL_SPEED_MIN) / Math.log(remoteWheelSpeedMax(protocol) / REMOTE_WHEEL_SPEED_MIN) *
    REMOTE_WHEEL_SPEED_SLIDER_MAX;
}

export function remoteWheelSpeedFromSliderPosition(position: number, protocol: string = ''): number {
  const t: number = Number.isFinite(position) ?
    Math.max(0, Math.min(1, position / REMOTE_WHEEL_SPEED_SLIDER_MAX)) : 0;
  return normalizeRemoteWheelSpeed(REMOTE_WHEEL_SPEED_MIN *
    Math.pow(remoteWheelSpeedMax(protocol) / REMOTE_WHEEL_SPEED_MIN, t), protocol);
}

/** Round speeds to name (the AI's choices): the AI may set any of these, the sliders reach every percent. */
export function remoteWheelSpeedChoices(protocol: string = ''): number[] {
  const out: number[] = [];
  const max: number = protocol === 'vnc' ? 1000 : 400;
  for (let v = 25; v <= max; v += 25) { out.push(v); }
  return out;
}

/**
 * The speeds a session's own controls offer (the RDP control centre, the RustDesk bar's 鼠标与触控, the VNC rail's
 * 滚轮): quick picks beside the slider. A speed between them simply selects none.
 */
export function remoteWheelSessionSpeedChoices(protocol: string = ''): number[] {
  return protocol === 'vnc' ? [50, 100, 150, 200, 400, 600, 1000] : [50, 75, 100, 150, 200, 300, 400];
}

export function remoteWheelSpeedLabel(value: number): string {
  const v: number = normalizeRemoteWheelSpeed(value, 'vnc');
  return v === REMOTE_WHEEL_SPEED_DEFAULT ? t('settings.remotewheelpreferencepolicy.52edec', undefined, '100%（默认）') : v.toString() + '%';
}

export function remoteWheelSpeed(values: RemoteWheelSpeeds, protocol: string): number {
  if (protocol === 'rdp') { return values.rdp; }
  if (protocol === 'rustdesk') { return values.rustdesk; }
  if (protocol === 'ssh') { return values.ssh; }
  if (protocol === 'vnc') { return values.vnc; }
  if (protocol === 'moonlight') { return values.moonlight; }
  return REMOTE_WHEEL_SPEED_DEFAULT;
}

export function withRemoteWheelSpeed(values: RemoteWheelSpeeds, protocol: RemoteWheelProtocol,
  speed: number): RemoteWheelSpeeds {
  const v: number = normalizeRemoteWheelSpeed(speed, protocol);
  return {
    rdp: protocol === 'rdp' ? v : values.rdp,
    rustdesk: protocol === 'rustdesk' ? v : values.rustdesk,
    ssh: protocol === 'ssh' ? v : values.ssh,
    vnc: protocol === 'vnc' ? v : values.vnc,
    moonlight: protocol === 'moonlight' ? v : values.moonlight
  };
}

const WHEEL_PROTOCOL_NAMES: string[][] = [['rdp', 'RDP'], ['rustdesk', 'RustDesk'], ['ssh', 'SSH'], ['vnc', 'VNC'],
  ['moonlight', 'Moonlight']];

/** One protocol's row in 远程滚轮: 「方向正常 · 速度 100%（默认）」. */
export function remoteWheelProtocolSummary(reversed: boolean, speed: number): string {
  return (reversed ? t('settings.remotewheelpreferencepolicy.fdefc6', undefined, '方向反转') : t('settings.remotewheelpreferencepolicy.34b9a8', undefined, '方向正常')) + t('settings.remotewheelpreferencepolicy.1f5e79', undefined, ' · 速度 ') + remoteWheelSpeedLabel(speed);
}

/** The 显示与交互 row: what differs from the defaults, or 「全部默认」. */
export function remoteWheelSettingsSummary(directions: RemoteWheelPreferences, speeds: RemoteWheelSpeeds): string {
  const parts: string[] = [];
  WHEEL_PROTOCOL_NAMES.forEach((pair: string[]): void => {
    const reversed: boolean = remoteWheelPreference(directions, pair[0]);
    const speed: number = normalizeRemoteWheelSpeed(remoteWheelSpeed(speeds, pair[0]), pair[0]);
    if (!reversed && speed === REMOTE_WHEEL_SPEED_DEFAULT) { return; }
    const bits: string[] = [];
    if (reversed) { bits.push(t('settings.remotewheelpreferencepolicy.3f32cf', undefined, '反转')); }
    if (speed !== REMOTE_WHEEL_SPEED_DEFAULT) { bits.push(speed.toString() + '%'); }
    parts.push(pair[1] + ' ' + bits.join(' '));
  });
  return parts.length === 0 ? t('settings.remotewheelpreferencepolicy.616794', undefined, '方向与速度均为默认') : parts.join(' · ');
}
