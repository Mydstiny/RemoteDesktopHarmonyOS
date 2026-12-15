const CLOUD_USER_SETTING_NAMES: string[] = [
  'accentColor',
  'currentTheme',
  'followSystem',
  'wallpaperColor',
  'wallpaperIdx',
  'haloColorLight',
  'haloColorDark',
  'hostAddMode',
  'totpLogoMode',
  'settingsVisualStyle',
  // 会话工具栏: button names, the phone/Pad rail and the buttons follow the user; the PC window items stay local.
  'sessionToolbarLabels',
  'sessionRailSide',
  'sessionRailAutoCollapse',
  'sessionRailHandle',
  'sessionToolbarButtons'
];

// Structured rows share usersettings. Values are serialized JSON strings so CloudStore keeps its primitive-value
// contract. The pro.* rows belong to features this edition no longer has: nothing here writes them, but rows another
// install synced stay syncable so they pass through unchanged instead of being dropped or deleted.
const PRO_STRUCTURED_SETTING_PREFIXES: string[] = [
  'pro.org.groups.v1',
  'pro.org.membership.v1',
  'pro.ws.',
  'pro.proxy.',
  // 会话设置跟随主机 (plan 2026-12-09 §9.2): one row per host item, `{"v","at"}` or a `{"deleted":true}` tombstone.
  'host.session.v1.'
];

/**
 * These keys existed in the legacy cloud usersettings allowlist.  They remain
 * readable from device Preferences after an upgrade, but must not be uploaded
 * or applied from cloud because their correct value depends on the local
 * screen, input devices, network, performance or protocol runtime.
 */
const DEVICE_LOCAL_USER_SETTING_NAMES: string[] = [
  'secretPresentationPolicyV1',
  'ambientLightEffectEnabled',
  'liveViewEnabled',
  'liveViewMode',
  'virtualMouseStyle',
  'virtualMouseStyleRdp',
  'virtualMouseStyleRustDesk',
  'virtualMouseStyleVnc',
  'virtualMouseStyleMoonlight',
  'sshTerminalForegroundColor',
  'sshTerminalFontSize',
  'sshTerminalLineSpacing',
  'terminalFgColor',
  'terminalFontSize',
  'terminalLineSpacing',
  'useNativeTerminalCore',
  'rdpDesktopPreset',
  'rdpDesktopResolutionId',
  'rdpCustomWidth',
  'rdpCustomHeight',
  'rdpRemoteUiScale',
  'rdpDesktopScaleMode',
  'rdpDesktopScalePercent',
  'rdpDeviceScaleMode',
  'rdpDeviceScalePercent',
  'rdpColorDepth',
  'rdpAudioEnabled',
  'rdpClipboardEnabled',
  'rdpDriveEnabled',
  'rdpDriveName',
  'rdpControlMode',
  'rdpAuthIdentityMode',
  'remoteWheelPreferenceVersion',
  'rdpReverseWheel',
  'rustdeskReverseWheel',
  'sshReverseWheel',
  'vncReverseWheel',
  'moonlightReverseWheel',
  'remotePinchZoomPreferenceVersion',
  'rdpPinchZoomEnabled',
  'rustdeskPinchZoomEnabled',
  'sshPinchZoomEnabled',
  'vncPinchZoomEnabled',
  'moonlightPinchZoomEnabled',
  'remotePortraitDisplayPreferenceVersion',
  'remotePortraitDisplayRevision',
  'remotePortraitDisplayEncoded',
  'remotePortraitSidebarHeightMode',
  'rdpPortraitDisplayEnabled',
  'rdpPortraitDisplayMode',
  'rdpPortraitDisplayFit',
  'rdpPortraitFollowRotation',
  'rustdeskPortraitDisplayEnabled',
  'rustdeskPortraitDisplayMode',
  'vncPortraitDisplayEnabled',
  'vncPortraitDisplayMode',
  'moonlightPortraitDisplayEnabled',
  'moonlightPortraitDisplayMode',
  'remoteKeyboardAutoOpenOnRemoteClick',
  'remoteKeyboardBehaviorVersion',
  'remoteKeyboardAutoOpenPolicy',
  'remoteKeyboardInputIntent',
  'remoteKeyboardAvoidanceEnabled',
  'remoteKeyboardPlacement',
  'remoteKeyboardGapVp',
  'rustdeskImageQuality',
  'rustdeskQualityMoreEnabled',
  'rustdeskFps',
  'rustdeskCodec',
  'rustdeskDirectIp',
  'rustdeskDirectPort',
  'rustdeskLanDiscovery',
  'rustdeskPrivacyMode',
  'rustdeskAudioEnabled',
  'rustdeskClipboardEnabled',
  'rustdeskFilePasteEnabled',
  'rustdeskControlMode'
];

export type CloudUserSettingValue = string | number | boolean;

export function cloudUserSettingNames(): string[] {
  return CLOUD_USER_SETTING_NAMES.slice();
}

export function deviceLocalUserSettingNames(): string[] {
  return DEVICE_LOCAL_USER_SETTING_NAMES.slice();
}

export function cloudUserSettingIsDeviceLocal(key: string): boolean {
  return DEVICE_LOCAL_USER_SETTING_NAMES.indexOf(key) >= 0;
}

/**
 * Synced keys that are also runtime preferences (RemoteDesktopAppPrefs + AppStorage). Structured rows (`pro.*`,
 * `host.session.v1.*`) are read from CloudStore by their own stores and must never be copied into the global prefs.
 */
export function cloudUserSettingIsRuntimePreference(key: string): boolean {
  return CLOUD_USER_SETTING_NAMES.indexOf(key) >= 0;
}

/** 仅同步可跨设备复用的外观、分组与工作区数据；设备、协议运行时、账号和临时会话状态留在本机。 */
export function cloudUserSettingIsSyncable(key: string): boolean {
  if (CLOUD_USER_SETTING_NAMES.indexOf(key) >= 0) { return true; }
  return PRO_STRUCTURED_SETTING_PREFIXES.some((prefix: string): boolean =>
    prefix.endsWith('.') ? key.indexOf(prefix) === 0 && key.length > prefix.length : key === prefix);
}
