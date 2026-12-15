/**
 * HostSessionSettingCatalog.ets — the registry of host-follow session settings (plan 2026-12-09 §9.1).
 *
 * Panels derive group counts, dots, reset and 「应用到所有主机」 from here, and the routing check
 * (scripts/tests/test_host_session_settings_routing.cjs) reads `hostSessionBuiltinItems()` to forbid session-page
 * writes to the registered global keys. Protocol milestones (M3+) add their items to HOST_SESSION_BUILTIN_ITEMS.
 *
 * No `@kit` import: Node host tests load this file directly.
 */
import {
  HostSessionDeviceScope,
  HostSessionGroup,
  HostSessionProtocol,
  HostSessionSettingItem,
  HostSessionValue,
  hostSessionItemProblem
} from './HostSessionSettingPolicy';

/** One host as the panels and adapters see it. */
export interface HostSessionHostRef {
  ownerScopeId: string;
  protocol: HostSessionProtocol;
  hostId: string;
  deviceScope: HostSessionDeviceScope;
}

/**
 * An existing per-host store (§9.4) that keeps its own values; the catalog only indexes it so the panels can show a
 * dot, reset it and apply it to all hosts. Every callback is best effort and returns false when it could not finish.
 */
export interface HostSessionExternalAdapter {
  /** Protocols whose hosts this store serves; clearHost / copyHost call it only for these. */
  protocols: HostSessionProtocol[];
  isOverridden(host: HostSessionHostRef, itemKey: string): boolean;
  /** The host's own value when overridden; undefined lets the caller read its store as before. */
  read?(host: HostSessionHostRef, itemKey: string): HostSessionValue | undefined;
  reset(host: HostSessionHostRef, itemKey: string): boolean;
  applyToAll(host: HostSessionHostRef, itemKey: string): boolean;
  /**
   * Leave copy / clear out when HostDuplicateLocalSettings / HostDeletionCascadeService already copy or clear the
   * store (most §9.4 stores): the store must not be copied or cleared twice.
   */
  copy?(ownerScopeId: string, protocol: HostSessionProtocol, sourceHostId: string, targetHostId: string): boolean;
  clear?(ownerScopeId: string, protocol: HostSessionProtocol, hostId: string): boolean;
}

// ---- RDP (M3, plan §4) ----

/** Item keys of the RDP host-follow settings (inside protocol 'rdp'). */
export const RDP_HS_FOLLOW_WINDOW: string = 'followWindow';
export const RDP_HS_MULTI_MONITOR: string = 'multiMonitorCount';
export const RDP_HS_PORTRAIT_MODE: string = 'portraitMode';
export const RDP_HS_PORTRAIT_FIT: string = 'portraitFit';
export const RDP_HS_PORTRAIT_FOLLOW: string = 'portraitFollowRotation';
export const RDP_HS_REMOTE_DISPLAY: string = 'remoteDisplay';
export const RDP_HS_LOCAL_VIEW: string = 'localViewScale';
export const RDP_HS_COLOR_DEPTH: string = 'colorDepth';
export const RDP_HS_DIAGNOSTICS: string = 'showDiagnostics';
export const RDP_HS_GRAPHICS_MODE: string = 'graphicsMode';
export const RDP_HS_TRANSPORT: string = 'transport';
export const RDP_HS_AUDIO: string = 'audioEnabled';
export const RDP_HS_MIC: string = 'micEnabled';
export const RDP_HS_CLIPBOARD: string = 'clipboardEnabled';
export const RDP_HS_AUTH_IDENTITY: string = 'authIdentityMode';
export const RDP_HS_TLS_WITHOUT_NLA: string = 'tlsWithoutNla';
export const RDP_HS_SHARED_FOLDER: string = 'sharedFolder';
export const RDP_HS_CONTROL_MODE: string = 'controlMode';
export const RDP_HS_PINCH_ZOOM: string = 'pinchZoom';
export const RDP_HS_REVERSE_WHEEL: string = 'reverseWheel';
export const RDP_HS_WHEEL_SPEED: string = 'wheelSpeed';
export const RDP_HS_TOUCHPAD_SPEED: string = 'touchpadSpeed';

/** External adapters (§9.4) of the RDP per-host stores; HostSessionOverrideRuntime registers them. */
export const RDP_ADAPTER_DISPLAY_PROFILE: string = 'rdp-display-profile';
export const RDP_ADAPTER_GRAPHICS_MODE: string = 'rdp-graphics-mode';
export const RDP_ADAPTER_TRANSPORT: string = 'rdp-transport';
export const RDP_ADAPTER_SHARED_FOLDER: string = 'rdp-shared-folder';

// ---- shared by several protocols (M7, plan §4): the same item key inside each protocol, so every host keeps its own ----

/** 触控板单指手势. */
export const HS_TOUCHPAD_GESTURE: string = 'touchpadGesture';
/** 键盘 / 按键来源 (automatic / virtual / physical). */
export const HS_KEYBOARD_INTENT: string = 'keyboardIntent';
export const HS_SCREEN_AVOIDANCE: string = 'screenAvoidance';
/** The Windows / macOS switch of the shortcut panel. */
export const HS_SHORTCUT_PLATFORM: string = 'shortcutPlatform';
/** 自定义组合键, as RemoteCustomShortcutPolicy encodes them. */
export const HS_CUSTOM_SHORTCUTS: string = 'customShortcuts';
export const HS_AUTO_RECEIVE: string = 'clipboardAutoReceive';
/** Existing per-host stores: the confirmed keyboard type, the PC window's chrome and 恢复窗口大小和位置. */
export const HS_KEYBOARD_LAYOUT: string = 'keyboardLayout';
export const HS_WINDOW_CHROME: string = 'windowChrome';
export const HS_WINDOW_RESTORE: string = 'windowRestore';

export const SHARED_ADAPTER_KEYBOARD_LAYOUT: string = 'shared-keyboard-layout';
export const SHARED_ADAPTER_WINDOW_CHROME: string = 'shared-window-chrome';
export const SHARED_ADAPTER_WINDOW_RESTORE: string = 'shared-window-restore';

/** Keyboard defaults kept by RemoteKeyboardSettingsService (one versioned record). */
export const HOST_SESSION_GLOBAL_SOURCE_KEYBOARD: string = 'keyboardPrefs';
/** RemoteCustomShortcutPolicy refuses more than 16 KB. */
const CUSTOM_SHORTCUTS_MAX_LENGTH: number = 16384;

function sharedItem(protocol: HostSessionProtocol, key: string, group: HostSessionGroup, valueType: 'bool' | 'string',
  globalKey: string, fallback: HostSessionValue, labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: protocol, key: key, group: group, scope: 'synced', valueType: valueType, globalKey: globalKey,
    fallback: fallback, allowApplyAll: globalKey !== '', labelKey: labelKey, labelFallback: labelFallback
  };
}

/** A per-host store registered as it is: the summary lists and resets it, nothing else touches it. */
function sharedExternal(protocol: HostSessionProtocol, key: string, group: HostSessionGroup, adapter: string,
  labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: protocol, key: key, group: group, scope: 'device', valueType: 'string', globalKey: '', fallback: '',
    allowApplyAll: false, labelKey: labelKey, labelFallback: labelFallback, external: adapter, summaryOnly: true
  };
}

function touchpadGestureItem(protocol: HostSessionProtocol): HostSessionSettingItem {
  const gesture: HostSessionSettingItem = sharedItem(protocol, HS_TOUCHPAD_GESTURE, 'input', 'string',
    'touchpadGestureScheme', 'hold-drag', 'nav_hosts.hostlistpage.20f797', '触控板单指手势');
  gesture.allowedStrings = ['hold-drag', 'one-finger'];
  return gesture;
}

function customShortcutsItem(protocol: HostSessionProtocol): HostSessionSettingItem {
  const shortcuts: HostSessionSettingItem = sharedItem(protocol, HS_CUSTOM_SHORTCUTS, 'input', 'string',
    HOST_SESSION_GLOBAL_SOURCE_KEYBOARD + ':customShortcuts', '', 'common.host_scope.item.custom_shortcuts', '自定义组合键');
  shortcuts.maxLength = CUSTOM_SHORTCUTS_MAX_LENGTH;
  return shortcuts;
}

function windowChromeItem(protocol: HostSessionProtocol): HostSessionSettingItem {
  return sharedExternal(protocol, HS_WINDOW_CHROME, 'display', SHARED_ADAPTER_WINDOW_CHROME,
    'common.session_window_chrome.title', '窗口与会话栏');
}

/** The input items RDP, RustDesk and VNC / Mac share, and the per-host stores they register. */
function sharedSessionItems(protocol: HostSessionProtocol): HostSessionSettingItem[] {
  const items: HostSessionSettingItem[] = [];
  items.push(touchpadGestureItem(protocol));
  const intent: HostSessionSettingItem = sharedItem(protocol, HS_KEYBOARD_INTENT, 'input', 'string',
    HOST_SESSION_GLOBAL_SOURCE_KEYBOARD + ':inputIntent', 'automatic', 'common.macinspector.a2655a', '按键来源');
  intent.allowedStrings = ['automatic', 'virtual', 'physical'];
  items.push(intent);
  items.push(sharedItem(protocol, HS_SCREEN_AVOIDANCE, 'input', 'bool',
    HOST_SESSION_GLOBAL_SOURCE_KEYBOARD + ':avoidanceEnabled', true, 'common.macinspector.9244ed', '屏幕避让'));
  const platform: HostSessionSettingItem = sharedItem(protocol, HS_SHORTCUT_PLATFORM, 'input', 'string',
    HOST_SESSION_GLOBAL_SOURCE_KEYBOARD + ':shortcutPlatform', 'windows', 'common.host_scope.item.shortcut_platform',
    '组合键平台');
  platform.allowedStrings = ['windows', 'macos'];
  items.push(platform);
  items.push(customShortcutsItem(protocol));
  items.push(sharedExternal(protocol, HS_KEYBOARD_LAYOUT, 'input', SHARED_ADAPTER_KEYBOARD_LAYOUT,
    'common.host_scope.item.keyboard_layout', '远端键盘类型'));
  items.push(windowChromeItem(protocol));
  items.push(sharedExternal(protocol, HS_WINDOW_RESTORE, 'display', SHARED_ADAPTER_WINDOW_RESTORE,
    'common.session_window_restore.setting_title', '恢复窗口大小和位置'));
  if (protocol === 'rdp' || protocol === 'rustdesk') {
    items.push(sharedItem(protocol, HS_AUTO_RECEIVE, 'audio_clipboard', 'bool', 'remoteClipboardAutoReceive', false,
      'rdp.rdpcontrolcenter.2eaf91', '自动接收文件和图片'));
  }
  return items;
}

/** Moonlight keeps its own keyboard items (远端键盘, 捕获键盘); it shares the rest. */
function sharedMoonlightItems(): HostSessionSettingItem[] {
  return [touchpadGestureItem('moonlight'), customShortcutsItem('moonlight'), windowChromeItem('moonlight')];
}

function rdpItem(key: string, group: HostSessionGroup, scope: 'synced' | 'device', valueType: 'bool' | 'int' | 'number' |
  'string', globalKey: string, fallback: HostSessionValue, labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: key, group: group, scope: scope, valueType: valueType, globalKey: globalKey,
    fallback: fallback, allowApplyAll: globalKey !== '', labelKey: labelKey, labelFallback: labelFallback
  };
}

function rdpExternal(key: string, group: HostSessionGroup, valueType: 'bool' | 'string', fallback: HostSessionValue,
  adapter: string, allowApplyAll: boolean, labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'rdp', key: key, group: group, scope: 'device', valueType: valueType, globalKey: '',
    fallback: fallback, allowApplyAll: allowApplyAll, labelKey: labelKey, labelFallback: labelFallback,
    external: adapter
  };
}

function rdpItems(): HostSessionSettingItem[] {
  const items: HostSessionSettingItem[] = [];
  // 显示 (device: follows this device's screen, Q4)
  items.push(rdpExternal(RDP_HS_REMOTE_DISPLAY, 'display', 'string', '', RDP_ADAPTER_DISPLAY_PROFILE, true,
    'rdp.rdpcontrolcenter.975958', '远端显示方案'));
  const localView: HostSessionSettingItem = rdpExternal(RDP_HS_LOCAL_VIEW, 'display', 'string', 'fit',
    RDP_ADAPTER_DISPLAY_PROFILE, true, 'rdp.hostscope.local_view', '本地显示缩放');
  items.push(localView);
  items.push(rdpItem(RDP_HS_FOLLOW_WINDOW, 'display', 'device', 'bool', 'rdpFollowWindow', false,
    'rdp.rdpcontrolcenter.8e0e36', '分辨率跟随窗口'));
  const multi: HostSessionSettingItem = rdpItem(RDP_HS_MULTI_MONITOR, 'display', 'device', 'int', 'rdpMultiMonitorCount', 0,
    'rdp.rdpcontrolcenter.ba419c', '多显示器（实验）');
  multi.allowedNumbers = [0, 2, 3, 4];
  items.push(multi);
  const portraitMode: HostSessionSettingItem = rdpItem(RDP_HS_PORTRAIT_MODE, 'display', 'device', 'string',
    'rdpPortraitDisplayMode', 'default', 'rdp.rdpcontrolcenter.3837a3', '竖屏显示');
  portraitMode.allowedStrings = ['default', 'portrait'];
  items.push(portraitMode);
  const portraitFollow: HostSessionSettingItem = rdpItem(RDP_HS_PORTRAIT_FOLLOW, 'display', 'device', 'bool',
    'rdpPortraitFollowRotation', false, 'settings.remoteportraitdisplaysetting.rdp_follow', '跟随旋转');
  items.push(portraitFollow);
  const portraitFit: HostSessionSettingItem = rdpItem(RDP_HS_PORTRAIT_FIT, 'display', 'device', 'string',
    'rdpPortraitDisplayFit', 'fill', 'settings.remoteportraitdisplaysetting.rdp_fit', '竖屏画面');
  portraitFit.allowedStrings = ['fill', 'fit'];
  items.push(portraitFit);
  // 画质 (synced)
  const depth: HostSessionSettingItem = rdpItem(RDP_HS_COLOR_DEPTH, 'quality', 'synced', 'int', 'rdpColorDepth', 32,
    'rdp.rdpcontrolcenter.d226bb', '色彩深度');
  depth.allowedNumbers = [16, 24, 32];
  items.push(depth);
  items.push(rdpItem(RDP_HS_DIAGNOSTICS, 'quality', 'synced', 'bool', 'rdpShowDiagnostics', false,
    'rdp.rdpcontrolcenter.e888b3', '悬浮性能监视器'));
  const graphics: HostSessionSettingItem = rdpExternal(RDP_HS_GRAPHICS_MODE, 'quality', 'string', 'auto',
    RDP_ADAPTER_GRAPHICS_MODE, false, 'rdp.rdpgraphicsmodepicker.e9e315', '图形模式（实验）');
  graphics.allowedStrings = ['auto', 'classic', 'compat'];
  items.push(graphics);
  const transport: HostSessionSettingItem = rdpExternal(RDP_HS_TRANSPORT, 'quality', 'string', 'tcp',
    RDP_ADAPTER_TRANSPORT, false, 'rdp.rdptransportpicker.e659fd', '传输方式');
  transport.allowedStrings = ['tcp', 'auto'];
  items.push(transport);
  // 声音与剪贴板 (synced)
  items.push(rdpItem(RDP_HS_AUDIO, 'audio_clipboard', 'synced', 'bool', 'rdpAudioEnabled', true,
    'rdp.rdpcontrolcenter.759c46', '远端音频'));
  items.push(rdpItem(RDP_HS_MIC, 'audio_clipboard', 'synced', 'bool', 'rdpMicEnabled', false,
    'rdp.rdpcontrolcenter.bbefc7', '麦克风'));
  items.push(rdpItem(RDP_HS_CLIPBOARD, 'audio_clipboard', 'synced', 'bool', 'rdpClipboardEnabled', true,
    'rdp.rdpcontrolcenter.bdf3ca', '剪贴板同步'));
  // 安全 (synced; TLS has no global default and no 应用到所有主机, Q7)
  const identity: HostSessionSettingItem = rdpItem(RDP_HS_AUTH_IDENTITY, 'security', 'synced', 'int',
    'rdpAuthIdentityMode', 1, 'rdp.rdpcontrolcenter.6173db', '登录身份格式');
  identity.min = 0;
  identity.max = 4;
  items.push(identity);
  items.push(rdpItem(RDP_HS_TLS_WITHOUT_NLA, 'security', 'synced', 'bool', '', false,
    'rdp.rdpcontrolcenter.5e8a9a', 'TLS 兼容登录'));
  items.push(rdpExternal(RDP_HS_SHARED_FOLDER, 'security', 'bool', false, RDP_ADAPTER_SHARED_FOLDER, false,
    'rdp.rdpcontrolcenter.08df9d', '共享文件夹'));
  // 输入 (synced, Q2)
  const control: HostSessionSettingItem = rdpItem(RDP_HS_CONTROL_MODE, 'input', 'synced', 'int', 'rdpControlMode', 0,
    'rdp.hostscope.control_mode', '操作方式');
  control.min = 0;
  control.max = 2;
  items.push(control);
  items.push(rdpItem(RDP_HS_PINCH_ZOOM, 'input', 'synced', 'bool', 'rdpPinchZoomEnabled', false,
    'rdp.rdpcontrolcenter.91ad80', '手势缩放与平移'));
  items.push(rdpItem(RDP_HS_REVERSE_WHEEL, 'input', 'synced', 'bool', 'rdpReverseWheel', false,
    'rdp.rdpcontrolcenter.cb4e5a', '反转滚轮方向'));
  const wheel: HostSessionSettingItem = rdpItem(RDP_HS_WHEEL_SPEED, 'input', 'synced', 'int', 'rdpWheelSpeed', 100,
    'rdp.rdpcontrolcenter.8c423b', '滚轮速度');
  wheel.min = 10;
  wheel.max = 1000;
  items.push(wheel);
  const touchpad: HostSessionSettingItem = rdpItem(RDP_HS_TOUCHPAD_SPEED, 'input', 'synced', 'number', 'rdpTouchpadSpeed',
    1, 'rdp.rdpcontrolcenter.bf3c8c', '触控板速度');
  touchpad.min = 0.4;
  touchpad.max = 2.2;
  items.push(touchpad);
  return items.concat(sharedSessionItems('rdp'));
}

// ---- RustDesk (M4, plan §4) ----

/** Item keys of the RustDesk host-follow settings (inside protocol 'rustdesk'). */
export const RUSTDESK_HS_REMOTE_DISPLAY: string = 'remoteDisplay';
export const RUSTDESK_HS_LOCAL_VIEW: string = 'localViewScale';
export const RUSTDESK_HS_FOLLOW_WINDOW: string = 'followWindow';
export const RUSTDESK_HS_PORTRAIT_MODE: string = 'portraitMode';
export const RUSTDESK_HS_PHONE_ORIENTATION: string = 'phoneOrientation';
export const RUSTDESK_HS_DESKTOP_FLIP: string = 'desktopFlip';
export const RUSTDESK_HS_IMAGE_QUALITY: string = 'imageQuality';
export const RUSTDESK_HS_QUALITY_MORE: string = 'qualityMore';
export const RUSTDESK_HS_FPS: string = 'fps';
export const RUSTDESK_HS_CODEC: string = 'codec';
export const RUSTDESK_HS_LOCAL_CURSOR: string = 'showLocalCursor';
export const RUSTDESK_HS_DIAGNOSTICS: string = 'showDiagnostics';
export const RUSTDESK_HS_AUDIO: string = 'audioEnabled';
export const RUSTDESK_HS_MIC: string = 'micEnabled';
export const RUSTDESK_HS_CLIPBOARD: string = 'clipboardEnabled';
export const RUSTDESK_HS_FILE_PASTE: string = 'filePasteEnabled';
export const RUSTDESK_HS_PRIVACY: string = 'privacyMode';
export const RUSTDESK_HS_CONTROL_MODE: string = 'controlMode';
export const RUSTDESK_HS_BROWSE_MODE: string = 'browseMode';
export const RUSTDESK_HS_RELATIVE_MOUSE: string = 'relativeMouse';
export const RUSTDESK_HS_SWAP_BUTTONS: string = 'swapMouseButtons';
export const RUSTDESK_HS_TOUCHPAD_SPEED: string = 'touchpadSpeed';
export const RUSTDESK_HS_REVERSE_WHEEL: string = 'reverseWheel';
export const RUSTDESK_HS_WHEEL_SPEED: string = 'wheelSpeed';
export const RUSTDESK_HS_WHEEL_FOLLOWS_KEYBOARD: string = 'wheelFollowsKeyboard';
export const RUSTDESK_HS_PINCH_ZOOM: string = 'pinchZoom';

/** External adapters (§9.4) of the RustDesk per-host stores. */
export const RUSTDESK_ADAPTER_DISPLAY_PROFILE: string = 'rustdesk-display-profile';
/** Host-record fields kept on this device (HostLocalPersonalizationPolicy): desktop flip and phone orientation. */
export const RUSTDESK_ADAPTER_HOST_LOCAL: string = 'rustdesk-host-local';

function rustDeskItem(key: string, group: HostSessionGroup, scope: 'synced' | 'device', valueType: 'bool' | 'int' |
  'number' | 'string', globalKey: string, fallback: HostSessionValue, labelKey: string,
  labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'rustdesk', key: key, group: group, scope: scope, valueType: valueType, globalKey: globalKey,
    fallback: fallback, allowApplyAll: globalKey !== '', labelKey: labelKey, labelFallback: labelFallback
  };
}

function rustDeskExternal(key: string, group: HostSessionGroup, valueType: 'bool' | 'string', fallback: HostSessionValue,
  adapter: string, allowApplyAll: boolean, labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'rustdesk', key: key, group: group, scope: 'device', valueType: valueType, globalKey: '',
    fallback: fallback, allowApplyAll: allowApplyAll, labelKey: labelKey, labelFallback: labelFallback,
    external: adapter
  };
}

function rustDeskItems(): HostSessionSettingItem[] {
  const items: HostSessionSettingItem[] = [];
  // 显示 (device: follows this device's screen, Q4)
  items.push(rustDeskExternal(RUSTDESK_HS_REMOTE_DISPLAY, 'display', 'string', '', RUSTDESK_ADAPTER_DISPLAY_PROFILE,
    true, 'common.remotesessiontopbar.edf2c8', '显示器与分辨率'));
  items.push(rustDeskExternal(RUSTDESK_HS_LOCAL_VIEW, 'display', 'string', 'fit', RUSTDESK_ADAPTER_DISPLAY_PROFILE,
    true, 'rdp.hostscope.local_view', '本地显示缩放'));
  items.push(rustDeskItem(RUSTDESK_HS_FOLLOW_WINDOW, 'display', 'device', 'bool', 'rustdeskResolutionFollowWindow',
    true, 'common.remotesessiontopbar.c21c97', '匹配本机屏幕'));
  const portrait: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_PORTRAIT_MODE, 'display', 'device', 'string',
    'rustdeskPortraitDisplayMode', 'default', 'common.remotesessiontopbar.3837a3', '竖屏显示');
  portrait.allowedStrings = ['default', 'portrait'];
  items.push(portrait);
  items.push(rustDeskExternal(RUSTDESK_HS_PHONE_ORIENTATION, 'display', 'bool', false, RUSTDESK_ADAPTER_HOST_LOCAL,
    false, 'rdp.hostscope.phone_orientation', '手机方向'));
  const flip: HostSessionSettingItem = rustDeskExternal(RUSTDESK_HS_DESKTOP_FLIP, 'display', 'string', 'reset',
    RUSTDESK_ADAPTER_HOST_LOCAL, false, 'common.remotesessiontopbar.c04290', '画面翻转');
  items.push(flip);
  // 画质 (synced)
  const quality: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_IMAGE_QUALITY, 'quality', 'synced', 'int',
    'rustdeskImageQuality', 1, 'common.remotesessiontopbar.878081', '画质');
  quality.min = 0;
  quality.max = 2000 * 256; // tiers 0–2, custom percent << 8 (RustDeskImageQualityPolicy)
  items.push(quality);
  items.push(rustDeskItem(RUSTDESK_HS_QUALITY_MORE, 'quality', 'synced', 'bool', 'rustdeskQualityMoreEnabled', false,
    'common.remotesessiontopbar.72f3e5', '更高画质'));
  const fps: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_FPS, 'quality', 'synced', 'int', 'rustdeskFps', 0,
    'common.remotesessiontopbar.7757a0', '帧率');
  fps.allowedNumbers = [0, 30, 60];
  items.push(fps);
  const codec: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_CODEC, 'quality', 'synced', 'int', 'rustdeskCodec', 0,
    'common.remotesessiontopbar.48bef4', '编解码');
  codec.min = 0;
  codec.max = 5;
  items.push(codec);
  items.push(rustDeskItem(RUSTDESK_HS_LOCAL_CURSOR, 'quality', 'synced', 'bool', 'rustdeskShowLocalCursor', true,
    'common.remotesessiontopbar.6092ae', '显示我的光标'));
  items.push(rustDeskItem(RUSTDESK_HS_DIAGNOSTICS, 'quality', 'synced', 'bool', 'rustdeskShowDiagnostics', false,
    'common.remotesessiontopbar.289eb8', '性能监视'));
  // 声音与剪贴板 (synced)
  items.push(rustDeskItem(RUSTDESK_HS_AUDIO, 'audio_clipboard', 'synced', 'bool', 'rustdeskAudioEnabled', true,
    'common.remotesessiontopbar.759c46', '远端音频'));
  items.push(rustDeskItem(RUSTDESK_HS_MIC, 'audio_clipboard', 'synced', 'bool', 'rustdeskMicEnabled', false,
    'rdp.rdpcontrolcenter.bbefc7', '麦克风'));
  items.push(rustDeskItem(RUSTDESK_HS_CLIPBOARD, 'audio_clipboard', 'synced', 'bool', 'rustdeskClipboardEnabled', true,
    'rdp.rdpcontrolcenter.bdf3ca', '剪贴板同步'));
  items.push(rustDeskItem(RUSTDESK_HS_FILE_PASTE, 'audio_clipboard', 'synced', 'bool', 'rustdeskFilePasteEnabled', true,
    'common.remotesessiontopbar.db36dc', '允许复制粘贴文件'));
  // 安全 (synced)
  items.push(rustDeskItem(RUSTDESK_HS_PRIVACY, 'security', 'synced', 'bool', 'rustdeskPrivacyMode', false,
    'common.remotesessiontopbar.54d260', '隐私模式'));
  // 输入 (synced, Q2)
  const control: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_CONTROL_MODE, 'input', 'synced', 'int',
    'rustdeskControlMode', 0, 'common.remotesessiontopbar.6066ab', '控制模式');
  control.min = 0;
  control.max = 2;
  items.push(control);
  items.push(rustDeskItem(RUSTDESK_HS_BROWSE_MODE, 'input', 'synced', 'bool', 'rustdeskBrowseMode', false,
    'common.remotesessiontopbar.0af64d', '浏览模式'));
  items.push(rustDeskItem(RUSTDESK_HS_RELATIVE_MOUSE, 'input', 'synced', 'bool', 'rustdeskRelativeMouseMode', false,
    'common.remotesessiontopbar.7fc5a7', '相对鼠标模式'));
  items.push(rustDeskItem(RUSTDESK_HS_SWAP_BUTTONS, 'input', 'synced', 'bool', 'rustdeskSwapMouseButtons', false,
    'common.remotesessiontopbar.2b1d63', '交换鼠标左右键'));
  const touchpad: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_TOUCHPAD_SPEED, 'input', 'synced', 'number',
    'rustdeskTouchpadSpeed', 1, 'common.remotesessiontopbar.bf3c8c', '触控板速度');
  touchpad.min = 0.4;
  touchpad.max = 2.2;
  items.push(touchpad);
  items.push(rustDeskItem(RUSTDESK_HS_REVERSE_WHEEL, 'input', 'synced', 'bool', 'rustdeskReverseWheel', false,
    'common.remotesessiontopbar.0a94c1', '远程滚轮反向'));
  const wheel: HostSessionSettingItem = rustDeskItem(RUSTDESK_HS_WHEEL_SPEED, 'input', 'synced', 'int',
    'rustdeskWheelSpeed', 100, 'common.remotesessiontopbar.8c423b', '滚轮速度');
  wheel.min = 10;
  wheel.max = 1000;
  items.push(wheel);
  items.push(rustDeskItem(RUSTDESK_HS_WHEEL_FOLLOWS_KEYBOARD, 'input', 'synced', 'bool',
    'rustdeskWheelDirectionFollowsKeyboard', true, 'common.remotesessiontopbar.de5c9f', '滚轮方向跟随键盘映射'));
  items.push(rustDeskItem(RUSTDESK_HS_PINCH_ZOOM, 'input', 'synced', 'bool', 'rustdeskPinchZoomEnabled', false,
    'rdp.rdpcontrolcenter.91ad80', '手势缩放与平移'));
  return items.concat(sharedSessionItems('rustdesk'));
}

// ---- VNC / Mac (M5, plan §4) ----

/**
 * Global defaults that do not live in RemoteDesktopAppPrefs are addressed as `<source>:<field>`; HostSessionGlobalDefaults
 * hands them to the registered source (VNC: the account's VNC settings record).
 */
export const HOST_SESSION_GLOBAL_SOURCE_VNC: string = 'vncSettings';
/** The account's Moonlight settings record (M6). */
export const HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT: string = 'moonlightSettings';

export function hostSessionSourceGlobalKey(source: string, field: string): string {
  return source + ':' + field;
}

/** Item keys of the VNC / Mac host-follow settings (inside protocol 'vnc', canonical bare host id). */
export const VNC_HS_DISPLAY_SCALE: string = 'displayScale';
export const VNC_HS_CUSTOM_SCALE: string = 'customScalePercent';
export const VNC_HS_PORTRAIT_MODE: string = 'portraitMode';
export const VNC_HS_MONITOR: string = 'monitor';
export const VNC_HS_QUALITY_PRESET: string = 'qualityPreset';
export const VNC_HS_ENCODING: string = 'preferredEncoding';
export const VNC_HS_COLOR_DEPTH: string = 'colorDepth';
export const VNC_HS_FRAME_RATE: string = 'frameRateLimit';
export const VNC_HS_JPEG_QUALITY: string = 'jpegQuality';
export const VNC_HS_JPEG_ENABLED: string = 'jpegEnabled';
export const VNC_HS_LOCAL_CURSOR: string = 'localCursorMode';
export const VNC_HS_DIAGNOSTICS: string = 'showDiagnostics';
export const VNC_HS_CLIPBOARD: string = 'clipboardEnabled';
export const VNC_HS_CONTROL_MODE: string = 'controlMode';
export const VNC_HS_REVERSE_WHEEL: string = 'reverseWheel';
export const VNC_HS_WHEEL_SPEED: string = 'wheelSpeed';
export const VNC_HS_PINCH_ZOOM: string = 'pinchZoom';


function vncItem(key: string, group: HostSessionGroup, scope: 'synced' | 'device', valueType: 'bool' | 'int' |
  'string', globalKey: string, fallback: HostSessionValue, labelKey: string, labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'vnc', key: key, group: group, scope: scope, valueType: valueType, globalKey: globalKey,
    fallback: fallback, allowApplyAll: globalKey !== '', labelKey: labelKey, labelFallback: labelFallback
  };
}

function vncSettingsKey(field: string): string {
  return hostSessionSourceGlobalKey(HOST_SESSION_GLOBAL_SOURCE_VNC, field);
}

function vncItems(): HostSessionSettingItem[] {
  const items: HostSessionSettingItem[] = [];
  // 显示 (device, Q4)
  const scale: HostSessionSettingItem = vncItem(VNC_HS_DISPLAY_SCALE, 'display', 'device', 'string',
    vncSettingsKey('displayScaleMode'), 'fit', 'common.macinspector.b33939', '显示缩放');
  scale.allowedStrings = ['fit', '100', 'integer', 'custom'];
  items.push(scale);
  const custom: HostSessionSettingItem = vncItem(VNC_HS_CUSTOM_SCALE, 'display', 'device', 'int',
    vncSettingsKey('customScalePercent'), 100, 'rdp.hostscope.vnc_custom_scale', '自定义缩放');
  custom.min = 50;
  custom.max = 300;
  items.push(custom);
  const portrait: HostSessionSettingItem = vncItem(VNC_HS_PORTRAIT_MODE, 'display', 'device', 'string',
    'vncPortraitDisplayMode', 'default', 'common.remotesessiontopbar.3837a3', '竖屏显示');
  portrait.allowedStrings = ['default', 'portrait'];
  items.push(portrait);
  // The peer's own monitor numbering: no global default, never applied to all hosts.
  const monitor: HostSessionSettingItem = vncItem(VNC_HS_MONITOR, 'display', 'device', 'int', '', -1,
    'common.macinspector.43b338', '显示器');
  monitor.min = -1;
  monitor.max = 63;
  items.push(monitor);
  // 画质 (synced)
  const preset: HostSessionSettingItem = vncItem(VNC_HS_QUALITY_PRESET, 'quality', 'synced', 'string',
    vncSettingsKey('imageQualityPreset'), 'balanced', 'vnc.vncsettingssheet.7448a3', '画质预设');
  preset.allowedStrings = ['speed', 'balanced', 'quality', 'custom'];
  items.push(preset);
  const encoding: HostSessionSettingItem = vncItem(VNC_HS_ENCODING, 'quality', 'synced', 'string',
    vncSettingsKey('preferredEncoding'), 'auto', 'vnc.vncsettingssheet.9a39a9', '编码偏好');
  encoding.allowedStrings = ['auto', 'zrle', 'hextile', 'tight', 'raw'];
  items.push(encoding);
  const depth: HostSessionSettingItem = vncItem(VNC_HS_COLOR_DEPTH, 'quality', 'synced', 'string',
    vncSettingsKey('colorDepth'), 'auto', 'vnc.vncsettingssheet.f79e99', '色深');
  depth.allowedStrings = ['auto', '32', '16', '8'];
  items.push(depth);
  const fps: HostSessionSettingItem = vncItem(VNC_HS_FRAME_RATE, 'quality', 'synced', 'int',
    vncSettingsKey('frameRateLimit'), 30, 'vnc.vncdiagnosticshud.dc812f', '帧率上限');
  fps.allowedNumbers = [0, 15, 30, 60];
  items.push(fps);
  items.push(vncItem(VNC_HS_JPEG_ENABLED, 'quality', 'synced', 'bool', vncSettingsKey('jpegEnabled'), false,
    'vnc.vncsettingssheet.17f0ed', 'JPEG 有损压缩'));
  const jpeg: HostSessionSettingItem = vncItem(VNC_HS_JPEG_QUALITY, 'quality', 'synced', 'int',
    vncSettingsKey('jpegQuality'), 6, 'vnc.vncsettingssheet.9c87fc', 'JPEG 质量请求');
  jpeg.min = 0;
  jpeg.max = 9;
  items.push(jpeg);
  const cursor: HostSessionSettingItem = vncItem(VNC_HS_LOCAL_CURSOR, 'quality', 'synced', 'string',
    vncSettingsKey('localCursorMode'), 'auto', 'vnc.vncsettingssheet.c7e8f4', '本地光标');
  cursor.allowedStrings = ['auto', 'arrow', 'circle', 'hidden'];
  items.push(cursor);
  items.push(vncItem(VNC_HS_DIAGNOSTICS, 'quality', 'synced', 'bool', vncSettingsKey('showDiagnostics'), false,
    'common.macinspector.6a6ef5', '性能浮层'));
  // 剪贴板 (synced)
  // The host record keeps a copy for older app versions; this item is what sessions use.
  items.push(vncItem(VNC_HS_CLIPBOARD, 'audio_clipboard', 'synced', 'bool', vncSettingsKey('clipboardEnabled'), false,
    'common.macinspector.c4eb94', '剪贴板'));
  // 输入 (synced, Q2)
  const control: HostSessionSettingItem = vncItem(VNC_HS_CONTROL_MODE, 'input', 'synced', 'int',
    vncSettingsKey('controlMode'), 0, 'common.macinspector.b577f7', '操控方式');
  control.min = 0;
  control.max = 2;
  items.push(control);
  items.push(vncItem(VNC_HS_REVERSE_WHEEL, 'input', 'synced', 'bool', 'vncReverseWheel', false,
    'rdp.rdpcontrolcenter.cb4e5a', '反转滚轮方向'));
  const wheel: HostSessionSettingItem = vncItem(VNC_HS_WHEEL_SPEED, 'input', 'synced', 'int', 'vncWheelSpeed', 100,
    'rdp.rdpcontrolcenter.8c423b', '滚轮速度');
  wheel.min = 10;
  wheel.max = 2000; // VNC_WHEEL_SPEED_MAX
  items.push(wheel);
  items.push(vncItem(VNC_HS_PINCH_ZOOM, 'input', 'synced', 'bool', 'vncPinchZoomEnabled', false,
    'rdp.rdpcontrolcenter.91ad80', '手势缩放与平移'));
  return items.concat(sharedSessionItems('vnc'));
}

// ---- Moonlight (M6, plan §4) ----

/**
 * Item keys of the Moonlight host-follow settings (inside protocol 'moonlight'). Every item whose global default is
 * `moonlightSettings:<path>` overrides that field of the account's settings record; 分辨率 is one item for the four
 * linked resolution fields (MoonlightHostSessionLayer encodes it).
 */
export const MOONLIGHT_HS_RESOLUTION: string = 'resolution';
export const MOONLIGHT_HS_PORTRAIT_MODE: string = 'portraitMode';
export const MOONLIGHT_HS_DESKTOP_FLIP: string = 'desktopFlip';
export const MOONLIGHT_HS_BITRATE: string = 'bitrateKbps';
export const MOONLIGHT_HS_FPS: string = 'fps';
export const MOONLIGHT_HS_CODEC: string = 'codec';
export const MOONLIGHT_HS_DIAGNOSTICS: string = 'showDiagnostics';
export const MOONLIGHT_HS_AUDIO: string = 'audioEnabled';
export const MOONLIGHT_HS_PLAY_ON_HOST: string = 'playOnHost';
export const MOONLIGHT_HS_BACKGROUND_AUDIO: string = 'backgroundAudio';
export const MOONLIGHT_HS_CONTROL_MODE: string = 'controlMode';
export const MOONLIGHT_HS_KEYBOARD_TARGET: string = 'keyboardTarget';
export const MOONLIGHT_HS_CAPTURE_KEYBOARD: string = 'captureKeyboard';
export const MOONLIGHT_HS_TOUCHPAD_SPEED: string = 'touchpadSpeed';
export const MOONLIGHT_HS_REVERSE_WHEEL: string = 'reverseWheel';
export const MOONLIGHT_HS_WHEEL_SPEED: string = 'wheelSpeed';
export const MOONLIGHT_HS_PINCH_ZOOM: string = 'pinchZoom';
export const MOONLIGHT_HS_ADDRESS_FAMILY: string = 'addressFamily';
export const MOONLIGHT_HS_METERED_NETWORK: string = 'meteredNetwork';
export const MOONLIGHT_HS_AUTO_RECONNECT: string = 'autoReconnect';
export const MOONLIGHT_HS_RECONNECT_BUDGET: string = 'reconnectBudgetMs';
export const MOONLIGHT_HS_ENCRYPTION: string = 'streamEncryption';

/** External adapter (§9.4) of MoonlightDesktopFlipStore. */
export const MOONLIGHT_ADAPTER_DESKTOP_FLIP: string = 'moonlight-desktop-flip';

/** The global key of a field of the account's Moonlight settings record. */
export function moonlightSettingsKey(path: string): string {
  return hostSessionSourceGlobalKey(HOST_SESSION_GLOBAL_SOURCE_MOONLIGHT, path);
}

function moonlightItem(key: string, group: HostSessionGroup, scope: 'synced' | 'device', valueType: 'bool' | 'int' |
  'number' | 'string', globalKey: string, fallback: HostSessionValue, labelKey: string,
  labelFallback: string): HostSessionSettingItem {
  return {
    protocol: 'moonlight', key: key, group: group, scope: scope, valueType: valueType, globalKey: globalKey,
    fallback: fallback, allowApplyAll: globalKey !== '', labelKey: labelKey, labelFallback: labelFallback
  };
}

function moonlightChoice(key: string, group: HostSessionGroup, path: string, values: string[], labelKey: string,
  labelFallback: string): HostSessionSettingItem {
  const item: HostSessionSettingItem = moonlightItem(key, group, 'synced', 'string', moonlightSettingsKey(path),
    values[0], labelKey, labelFallback);
  item.allowedStrings = values;
  return item;
}

function moonlightSwitch(key: string, group: HostSessionGroup, path: string, fallback: boolean, labelKey: string,
  labelFallback: string): HostSessionSettingItem {
  return moonlightItem(key, group, 'synced', 'bool', moonlightSettingsKey(path), fallback, labelKey, labelFallback);
}

function moonlightItems(): HostSessionSettingItem[] {
  const items: HostSessionSettingItem[] = [];
  // 显示 (device, Q4). 翻转 keeps its own store and has no global default.
  items.push(moonlightItem(MOONLIGHT_HS_RESOLUTION, 'display', 'device', 'string',
    moonlightSettingsKey('video.resolution'), 'host|host|1920|1080', 'moonlight.moonlightcontrolcenter.cde9b5', '分辨率'));
  const portrait: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_PORTRAIT_MODE, 'display', 'device', 'string',
    'moonlightPortraitDisplayMode', 'default', 'moonlight.moonlightcontrolcenter.3837a3', '竖屏显示');
  portrait.allowedStrings = ['default', 'portrait'];
  items.push(portrait);
  const flip: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_DESKTOP_FLIP, 'display', 'device', 'string', '',
    'reset', 'moonlight.moonlightcontrolcenter.b52ebd', 'PC 画面翻转');
  flip.external = MOONLIGHT_ADAPTER_DESKTOP_FLIP;
  items.push(flip);
  // 画质 (synced)
  const bitrate: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_BITRATE, 'quality', 'synced', 'int',
    moonlightSettingsKey('video.bitrateKbps'), 20000, 'moonlight.moonlightcontrolcenter.0c124f', '码率');
  bitrate.min = 1000;
  bitrate.max = 200000;
  items.push(bitrate);
  const fps: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_FPS, 'quality', 'synced', 'int',
    moonlightSettingsKey('video.fps'), 60, 'moonlight.moonlightcontrolcenter.7757a0', '帧率');
  fps.min = 30;
  fps.max = 240;
  items.push(fps);
  items.push(moonlightChoice(MOONLIGHT_HS_CODEC, 'quality', 'video.codecPreference', ['auto', 'h264', 'hevc', 'av1'],
    'moonlight.moonlightsettingspage.656816', '硬件解码器'));
  items.push(moonlightSwitch(MOONLIGHT_HS_DIAGNOSTICS, 'quality', 'diagnostics.showPerformanceHud', false,
    'moonlight.moonlightcontrolcenter.7ca204', '性能监控'));
  // 声音 (synced)
  items.push(moonlightSwitch(MOONLIGHT_HS_AUDIO, 'audio_clipboard', 'audio.enabled', true,
    'moonlight.moonlightsettingspage.1cf8e4', '接收主机音频'));
  items.push(moonlightSwitch(MOONLIGHT_HS_PLAY_ON_HOST, 'audio_clipboard', 'audio.playOnHost', false,
    'moonlight.moonlightsettingspage.8fdf9d', '主机同时播放'));
  items.push(moonlightSwitch(MOONLIGHT_HS_BACKGROUND_AUDIO, 'audio_clipboard', 'background.allowAudioInBackground',
    true, 'moonlight.moonlightsettingspage.ff843a', '后台继续音频'));
  // 输入 (synced, Q2)
  items.push(moonlightChoice(MOONLIGHT_HS_CONTROL_MODE, 'input', 'input.controlMode',
    ['adaptive', 'keyboardMouse', 'trackpad'], 'moonlight.moonlightsettingspage.6066ab', '控制模式'));
  items.push(moonlightChoice(MOONLIGHT_HS_KEYBOARD_TARGET, 'input', 'input.keyboardTarget',
    ['ask', 'windows', 'macos'], 'moonlight.moonlightsettingspage.136dd0', '远端键盘'));
  items.push(moonlightSwitch(MOONLIGHT_HS_CAPTURE_KEYBOARD, 'input', 'input.captureKeyboard', false,
    'moonlight.moonlightsettingspage.9c6d2a', '捕获键盘'));
  const touchpad: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_TOUCHPAD_SPEED, 'input', 'synced', 'number',
    'moonlightTouchpadSpeed', 1, 'moonlight.moonlightcontrolcenter.bf3c8c', '触控板速度');
  touchpad.min = 0.4;
  touchpad.max = 2.2;
  items.push(touchpad);
  items.push(moonlightItem(MOONLIGHT_HS_REVERSE_WHEEL, 'input', 'synced', 'bool', 'moonlightReverseWheel', false,
    'rdp.rdpcontrolcenter.cb4e5a', '反转滚轮方向'));
  const wheel: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_WHEEL_SPEED, 'input', 'synced', 'int',
    'moonlightWheelSpeed', 100, 'rdp.rdpcontrolcenter.8c423b', '滚轮速度');
  wheel.min = 10;
  wheel.max = 1000;
  items.push(wheel);
  items.push(moonlightItem(MOONLIGHT_HS_PINCH_ZOOM, 'input', 'synced', 'bool', 'moonlightPinchZoomEnabled', false,
    'rdp.rdpcontrolcenter.91ad80', '手势缩放与平移'));
  // 网络与安全 (synced)
  items.push(moonlightChoice(MOONLIGHT_HS_ADDRESS_FAMILY, 'network', 'network.preferredAddressFamily',
    ['auto', 'ipv4', 'ipv6'], 'moonlight.moonlightsettingspage.0e8977', '地址偏好'));
  items.push(moonlightChoice(MOONLIGHT_HS_METERED_NETWORK, 'network', 'network.meteredNetwork',
    ['ask', 'allow', 'deny'], 'moonlight.moonlightsettingspage.dab60d', '计费网络'));
  items.push(moonlightSwitch(MOONLIGHT_HS_AUTO_RECONNECT, 'network', 'network.autoReconnect', true,
    'moonlight.moonlightsettingspage.f4c208', '自动重连'));
  const budget: HostSessionSettingItem = moonlightItem(MOONLIGHT_HS_RECONNECT_BUDGET, 'network', 'synced', 'int',
    moonlightSettingsKey('network.reconnectBudgetMs'), 15500, 'moonlight.moonlightsettingspage.f0cde3', '重连时限');
  budget.min = 0;
  budget.max = 120000;
  items.push(budget);
  items.push(moonlightChoice(MOONLIGHT_HS_ENCRYPTION, 'security', 'network.streamEncryption',
    ['auto', 'required', 'compatible'], 'moonlight.moonlightsettingspage.8d556e', '串流加密'));
  return items.concat(sharedMoonlightItems());
}

/** Items shipped with the app. */
const HOST_SESSION_BUILTIN_ITEMS: HostSessionSettingItem[] =
  rdpItems().concat(rustDeskItems()).concat(vncItems()).concat(moonlightItems());

export function hostSessionBuiltinItems(): HostSessionSettingItem[] {
  return HOST_SESSION_BUILTIN_ITEMS.slice();
}

function itemId(protocol: HostSessionProtocol, key: string): string {
  return protocol + '.' + key;
}

export class HostSessionSettingCatalog {
  private static instance: HostSessionSettingCatalog | null = null;
  private readonly items: HostSessionSettingItem[] = [];
  private readonly byId: Map<string, HostSessionSettingItem> = new Map<string, HostSessionSettingItem>();
  private readonly adapters: Map<string, HostSessionExternalAdapter> = new Map<string, HostSessionExternalAdapter>();

  /** The app catalog, holding the built-in items. */
  static getInstance(): HostSessionSettingCatalog {
    if (HostSessionSettingCatalog.instance === null) {
      const catalog: HostSessionSettingCatalog = new HostSessionSettingCatalog();
      const builtins: HostSessionSettingItem[] = hostSessionBuiltinItems();
      for (let i = 0; i < builtins.length; i++) { catalog.register(builtins[i]); }
      HostSessionSettingCatalog.instance = catalog;
    }
    return HostSessionSettingCatalog.instance;
  }

  /** Adds an item; false for an invalid item or a protocol+key that is already registered. */
  register(item: HostSessionSettingItem): boolean {
    if (hostSessionItemProblem(item) !== '') { return false; }
    const id: string = itemId(item.protocol, item.key);
    if (this.byId.has(id)) { return false; }
    this.byId.set(id, item);
    this.items.push(item);
    return true;
  }

  /** Why register would refuse the item ('' when it would accept it). */
  problem(item: HostSessionSettingItem): string {
    const reason: string = hostSessionItemProblem(item);
    if (reason !== '') { return reason; }
    return this.byId.has(itemId(item.protocol, item.key)) ? 'duplicate' : '';
  }

  lookup(protocol: HostSessionProtocol, key: string): HostSessionSettingItem | null {
    const item: HostSessionSettingItem | undefined = this.byId.get(itemId(protocol, key));
    return item === undefined ? null : item;
  }

  /** Every item of a protocol, in registration order (panel order). */
  list(protocol: HostSessionProtocol): HostSessionSettingItem[] {
    return this.items.filter((item: HostSessionSettingItem): boolean => item.protocol === protocol);
  }

  listByGroup(protocol: HostSessionProtocol, group: HostSessionGroup): HostSessionSettingItem[] {
    return this.items.filter((item: HostSessionSettingItem): boolean =>
      item.protocol === protocol && item.group === group);
  }

  /** Groups that have at least one item for the protocol, in first-registration order. */
  groups(protocol: HostSessionProtocol): HostSessionGroup[] {
    const result: HostSessionGroup[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const item: HostSessionSettingItem = this.items[i];
      if (item.protocol === protocol && result.indexOf(item.group) < 0) { result.push(item.group); }
    }
    return result;
  }

  all(): HostSessionSettingItem[] {
    return this.items.slice();
  }

  /** Whether a global key belongs to a registered item (session pages must not write it directly, §9.3). */
  isRegisteredGlobalKey(globalKey: string): boolean {
    if (globalKey === '') { return false; }
    return this.items.some((item: HostSessionSettingItem): boolean => item.globalKey === globalKey);
  }

  globalKeys(): string[] {
    const keys: string[] = [];
    for (let i = 0; i < this.items.length; i++) {
      const key: string = this.items[i].globalKey;
      if (key !== '' && keys.indexOf(key) < 0) { keys.push(key); }
    }
    return keys;
  }

  registerExternal(adapterId: string, adapter: HostSessionExternalAdapter): void {
    if (adapterId.trim() === '') { return; }
    this.adapters.set(adapterId, adapter);
  }

  external(adapterId: string): HostSessionExternalAdapter | null {
    const adapter: HostSessionExternalAdapter | undefined = this.adapters.get(adapterId);
    return adapter === undefined ? null : adapter;
  }

  externalIds(): string[] {
    const ids: string[] = [];
    this.adapters.forEach((_adapter: HostSessionExternalAdapter, id: string): void => { ids.push(id); });
    return ids;
  }
}
