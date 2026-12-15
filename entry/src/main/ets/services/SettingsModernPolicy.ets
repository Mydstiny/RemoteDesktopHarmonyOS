import { I18nService, t, tr } from './i18n/I18nService';
import { rustDeskImageQualityLabel } from './RustDeskImageQualityPolicy';
import {
  SETTINGS_SECTION_ABOUT,
  SETTINGS_SECTION_APPEARANCE,
  SETTINGS_SECTION_CLOUD_SYNC,
  SETTINGS_SECTION_CONNECTION_LIVE,
  SETTINGS_SECTION_DIAGNOSTICS,
  SETTINGS_SECTION_DISPLAY_INTERACTION,
  SETTINGS_SECTION_HOME,
  SETTINGS_SECTION_MOONLIGHT,
  SETTINGS_SECTION_RDP,
  SETTINGS_SECTION_RUSTDESK,
  SETTINGS_SECTION_SECURITY,
  SETTINGS_SECTION_SSH,
  SETTINGS_SECTION_TUTORIAL,
  SETTINGS_SECTION_VIRTUAL_KEYBOARD,
  SETTINGS_SECTION_VNC
} from './SettingsAccordionPolicy';

/**
 * 全新视觉 (设置 → 个性化). The classic settings page is left exactly as it was; everything here only applies when
 * the new look is on: how the sections are grouped, where a section sits in the list (to scroll to it), and the
 * words and icons the new rows show.
 */

/** The pseudo-section of the 反馈 / 评价 rows at the end of 帮助. */
export const SETTINGS_MODERN_ACTIONS: string = 'actions';
/** The 精简设置 row, first in 通用. */
export const SETTINGS_MODERN_LITE: string = 'lite';

export interface SettingsModernGroup {
  title: string;
  sections: string[];
}

export interface SettingsModernVisibility {
  /** Kept for callers; no section reads it any more. */
  sessions?: boolean;
  /** Sections 精简设置 hides with their protocol. */
  hidden?: string[];
  /** 精简设置 hides VNC and keeps Mac 高性能: its one row stands in VNC's place. */
  macOnly?: boolean;
}

/** Group headings and their sections, in the order HostListPage.settingsModernSections() renders them. */
export function settingsModernGroups(): SettingsModernGroup[] {
  return [
    { title: '通用', sections: [SETTINGS_MODERN_LITE, SETTINGS_SECTION_APPEARANCE, SETTINGS_SECTION_HOME, SETTINGS_SECTION_CONNECTION_LIVE,
      SETTINGS_SECTION_DISPLAY_INTERACTION, SETTINGS_SECTION_VIRTUAL_KEYBOARD] },
    { title: '连接协议', sections: [SETTINGS_SECTION_RDP, SETTINGS_SECTION_RUSTDESK, SETTINGS_SECTION_SSH,
      SETTINGS_SECTION_VNC, SETTINGS_SECTION_MOONLIGHT] },
    { title: '安全与数据', sections: [SETTINGS_SECTION_CLOUD_SYNC, SETTINGS_SECTION_SECURITY, SETTINGS_SECTION_DIAGNOSTICS] },
    { title: '帮助', sections: [SETTINGS_SECTION_TUTORIAL, SETTINGS_SECTION_ABOUT, SETTINGS_MODERN_ACTIONS] }
  ];
}

/** The classic page's section order (HostListPage.settingsContent()). */
export function settingsClassicSectionOrder(): string[] {
  return [SETTINGS_SECTION_APPEARANCE, SETTINGS_SECTION_HOME, SETTINGS_SECTION_CLOUD_SYNC, SETTINGS_SECTION_CONNECTION_LIVE,
    SETTINGS_SECTION_DISPLAY_INTERACTION, SETTINGS_SECTION_VIRTUAL_KEYBOARD, SETTINGS_SECTION_RDP, SETTINGS_SECTION_RUSTDESK,
    SETTINGS_SECTION_SSH, SETTINGS_SECTION_VNC, SETTINGS_SECTION_MOONLIGHT,
    SETTINGS_SECTION_SECURITY, SETTINGS_SECTION_TUTORIAL, SETTINGS_SECTION_ABOUT, SETTINGS_SECTION_DIAGNOSTICS];
}

/** Whether `upper` comes before `lower` on the page, in the classic or the grouped order. */
export function settingsSectionIsAbove(upper: string, lower: string, modern: boolean): boolean {
  const order: string[] = [];
  if (modern) {
    const groups: SettingsModernGroup[] = settingsModernGroups();
    for (let g = 0; g < groups.length; g++) {
      for (let s = 0; s < groups[g].sections.length; s++) { order.push(groups[g].sections[s]); }
    }
  } else {
    const classic: string[] = settingsClassicSectionOrder();
    for (let i = 0; i < classic.length; i++) { order.push(classic[i]); }
  }
  const upperIndex: number = order.indexOf(upper);
  const lowerIndex: number = order.indexOf(lower);
  return upperIndex >= 0 && lowerIndex >= 0 && upperIndex < lowerIndex;
}

/** ListItems a section renders: a header and a card, 连接实况窗 has two cards, the end rows are two. */
export function settingsModernSectionItemCount(section: string, visibility: SettingsModernVisibility): number {
  if (section === SETTINGS_MODERN_LITE) { return 1; }
  if (visibility.hidden !== undefined && visibility.hidden.indexOf(section) >= 0) {
    return section === SETTINGS_SECTION_VNC && visibility.macOnly === true ? 1 : 0;
  }
  if (section === SETTINGS_SECTION_CONNECTION_LIVE) { return 3; }
  if (section === SETTINGS_MODERN_ACTIONS) { return 2; }
  return 2;
}

/** Items above the first group: the title spacer, the search field and the account card. */
export const SETTINGS_MODERN_LEADING_ITEMS: number = 3;

/** The List index of a section's header in the grouped list, or -1 when the section is not shown. */
export function settingsModernSectionIndex(section: string, visibility: SettingsModernVisibility): number {
  let index: number = SETTINGS_MODERN_LEADING_ITEMS;
  const groups: SettingsModernGroup[] = settingsModernGroups();
  for (let g = 0; g < groups.length; g++) {
    index += 1; // the group heading
    for (let s = 0; s < groups[g].sections.length; s++) {
      const current: string = groups[g].sections[s];
      const count: number = settingsModernSectionItemCount(current, visibility);
      if (current === section) { return count > 0 ? index : -1; }
      index += count;
    }
  }
  return -1;
}

/** Section icons in the new look: no two sections share one (classic reuses a few). */
export function settingsModernSectionSymbol(section: string, fallback: Resource): Resource {
  if (section === SETTINGS_SECTION_HOME) { return $r('sys.symbol.house_fill'); }
  if (section === SETTINGS_SECTION_CONNECTION_LIVE) { return $r('sys.symbol.smal_window_playback'); }
  if (section === SETTINGS_SECTION_DISPLAY_INTERACTION) { return $r('sys.symbol.slider_horizontal_2'); }
  if (section === SETTINGS_SECTION_DIAGNOSTICS) { return $r('sys.symbol.ellipsis_bubble'); }
  if (section === SETTINGS_SECTION_ABOUT) { return $r('sys.symbol.info_circle'); }
  return fallback;
}

/**
 * Row icons in the new look, by row title: each row gets its own symbol instead of the shared desktop / info /
 * terminal images. A title not listed keeps the row's own icon.
 */
const MODERN_ROW_CANONICAL_ZH_TITLES: string[] = [
  '语言', '后台连接展示', 'RustDesk 在线检测', '跳过连接前证书预检', 'TLS 兼容登录', '远端音频',
  '剪贴板同步', '性能监视与诊断日志', '文件共享盘', '允许隐私模式', '远端应用双指缩放', '显示连接诊断信息',
  '管理 SSH 主机', 'SSH 密钥保险库', '连接默认值', '超时与连接行为', '安全策略与 TLS',
  '显示与画面', '输入与光标', '性能监视看板', '剪贴板', '证书与信任', '管理 VNC 主机',
  '管理 VNC 网关', '画面', '音频', '控制与手柄', '网络与安全', '诊断', '配对与信任', '数据管理',
  '连接与配对', '显示与恢复', '本机数据管理', '电脑端安装', '密码与秘密回显', 'SSH 主机指纹',
  'RDP 证书信任', 'VNC TLS 证书信任', 'RustDesk 认证信任', '版本', '关于应用', '隐私政策',
  '本版本更新日志', '快速认识应用', '操作引导中心', '连接前准备', '我的网络',
  '空闲后断开', '使用移动数据时提醒', '线路变化时提示', '说明与许可'
];

let modernRowLocalizedCacheRevision: number = -1;
let modernRowLocalizedCache: Map<string, Resource> | null = null;

function settingsModernRowSymbolExact(title: string): Resource | null {
  switch (title) {
    case 'settings.language':
    case 'Language':
    case '语言': return $r('sys.symbol.translate');
    case 'Background connection display':
    case '后台连接展示': return $r('sys.symbol.smal_window_playback');
    case 'RustDesk online detection':
    case 'RustDesk 在线检测': return $r('sys.symbol.link');
    case 'Skip pre-connection certificate check':
    case '跳过连接前证书预检': return $r('sys.symbol.checkmark_shield');
    case 'TLS-compatible sign-in':
    case 'TLS 兼容登录': return $r('sys.symbol.lock_open');
    case 'Remote audio':
    case '远端音频': return $r('sys.symbol.speaker_wave_2_fill');
    case 'Clipboard sync':
    case '剪贴板同步': return $r('sys.symbol.text_clipboard');
    case 'Performance monitor & diagnostics':
    case '性能监视与诊断日志': return $r('sys.symbol.performance');
    case 'Shared drive':
    case '文件共享盘': return $r('sys.symbol.folder_fill');
    case 'Allow privacy mode':
    case '允许隐私模式': return $r('sys.symbol.eye_slash');
    case 'Remote app pinch zoom':
    case '远端应用双指缩放': return $r('sys.symbol.arrow_up_left_and_arrow_down_right');
    case 'Show connection diagnostics':
    case '显示连接诊断信息': return $r('sys.symbol.performance');
    case 'Manage SSH hosts':
    case '管理 SSH 主机': return $r('sys.symbol.code_square');
    case 'SSH key vault':
    case 'SSH 密钥保险库': return $r('sys.symbol.key_fill');
    case 'Connection defaults':
    case '连接默认值': return $r('sys.symbol.link');
    case 'Timeouts & behavior':
    case '超时与连接行为': return $r('sys.symbol.timer');
    case 'Security policy & TLS':
    case '安全策略与 TLS': return $r('sys.symbol.lock_shield');
    case 'Display & video':
    case '显示与画面': return $r('sys.symbol.display');
    case 'Input & cursor':
    case '输入与光标': return $r('sys.symbol.mouse');
    case 'Performance dashboard':
    case '性能监视看板': return $r('sys.symbol.performance');
    case 'Clipboard':
    case '剪贴板': return $r('sys.symbol.text_clipboard');
    case 'Certificates & trust':
    case '证书与信任': return $r('sys.symbol.checkmark_shield');
    case 'Manage VNC hosts':
    case '管理 VNC 主机': return $r('sys.symbol.computer_host_fill');
    case 'Manage VNC gateways':
    case '管理 VNC 网关': return $r('sys.symbol.arrowshape_right_fill');
    case 'Video':
    case '画面': return $r('sys.symbol.display');
    case 'Audio':
    case '音频': return $r('sys.symbol.speaker_wave_2_fill');
    case 'Controls & gamepad':
    case '控制与手柄': return $r('sys.symbol.gamecontroller_fill');
    case 'Network & security':
    case '网络与安全': return $r('sys.symbol.lock_shield');
    case 'Diagnostics':
    case '诊断': return $r('sys.symbol.performance');
    case 'Pair & trust':
    case '配对与信任': return $r('sys.symbol.link');
    case 'Data management':
    case '数据管理': return $r('sys.symbol.folder');
    case 'Connection & pairing':
    case '连接与配对': return $r('sys.symbol.link');
    case 'Display & recovery':
    case '显示与恢复': return $r('sys.symbol.eye');
    case 'Local data management':
    case '本机数据管理': return $r('sys.symbol.folder');
    case 'Computer setup':
    case '电脑端安装': return $r('sys.symbol.computer_host_fill');
    case 'Password & secret visibility':
    case '密码与秘密回显': return $r('sys.symbol.eye_slash');
    case 'SSH host fingerprints':
    case 'SSH 主机指纹': return $r('sys.symbol.key_fill');
    case 'RDP certificate trust':
    case 'RDP 证书信任': return $r('sys.symbol.desktop_fill');
    case 'VNC TLS certificate trust':
    case 'VNC TLS 证书信任': return $r('sys.symbol.display');
    case 'RustDesk device trust':
    case 'RustDesk 认证信任': return $r('sys.symbol.checkmark_shield');
    case 'Version':
    case '版本': return $r('sys.symbol.info_circle');
    case 'About app':
    case '关于应用': return $r('sys.symbol.doc_text');
    case 'Privacy policy':
    case '隐私政策': return $r('sys.symbol.lock_shield');
    case 'What\'s new':
    case '本版本更新日志': return $r('sys.symbol.bolt_fill');
    case 'Quick start guide':
    case '快速认识应用': return $r('sys.symbol.info_circle_fill');
    case 'Help & guides':
    case '操作引导中心': return $r('sys.symbol.list_bullet');
    case 'Connection setup guide':
    case '连接前准备': return $r('sys.symbol.checkmark_circle');
    case 'My networks':
    case 'My network':
    case '我的网络': return $r('sys.symbol.connection');
    case 'Disconnect when idle':
    case '空闲后断开': return $r('sys.symbol.timer');
    case 'Warn on mobile data':
    case '使用移动数据时提醒': return $r('sys.symbol.phone');
    case 'Notify on route change':
    case '线路变化时提示': return $r('sys.symbol.ellipsis_bubble');
    case 'Info & licenses':
    case '说明与许可': return $r('sys.symbol.doc_text');
    default: return null;
  }
}

export function settingsModernRowSymbol(title: string): Resource | null {
  const direct: Resource | null = settingsModernRowSymbolExact(title);
  if (direct !== null) {
    return direct;
  }
  const rev: number = I18nService.getInstance().currentRevision();
  if (modernRowLocalizedCache === null || modernRowLocalizedCacheRevision !== rev) {
    const cache: Map<string, Resource> = new Map<string, Resource>();
    for (let i: number = 0; i < MODERN_ROW_CANONICAL_ZH_TITLES.length; i++) {
      const zh: string = MODERN_ROW_CANONICAL_ZH_TITLES[i];
      const sym: Resource | null = settingsModernRowSymbolExact(zh);
      if (sym !== null) {
        const localized: string = tr(zh);
        if (localized.length > 0 && !cache.has(localized)) {
          cache.set(localized, sym);
        }
      }
    }
    modernRowLocalizedCache = cache;
    modernRowLocalizedCacheRevision = rev;
  }
  return modernRowLocalizedCache.get(title) ?? null;
}

/** 触控板 / 触控 / 鼠标, as the RDP, RustDesk and VNC control-mode pickers name them (键盘 is chosen apart). */
export function settingsControlModeLabel(mode: number): string {
  if (mode === 1) { return t('settings.modern.control_touch', undefined, '触控'); }
  if (mode === 2) { return t('settings.modern.control_mouse', undefined, '鼠标'); }
  return t('settings.modern.control_touchpad', undefined, '触控板');
}

export function settingsRustDeskQualityLabel(quality: number, moreEnabled: boolean = false): string {
  return rustDeskImageQualityLabel(quality, moreEnabled);
}

export function settingsRustDeskCodecLabel(codec: number): string {
  const names: string[] = [
    t('settings.modern.codec_auto', undefined, '自动'), 'VP8', 'VP9', 'AV1', 'H.264', 'H.265'
  ];
  return codec >= 0 && codec < names.length ? names[codec] : names[0];
}

export function settingsThemeLabel(followSystem: boolean, theme: string): string {
  if (followSystem) { return t('settings.modern.theme_system', undefined, '跟随系统'); }
  return theme === 'dark' ?
    t('settings.modern.theme_dark', undefined, '深色') :
    t('settings.modern.theme_light', undefined, '浅色');
}

export function settingsVncTransportLabel(transport: string): string {
  if (transport === 'ultravnc_repeater') { return 'Repeater'; }
  if (transport === 'websocket_gateway') { return 'WebSocket'; }
  if (transport === 'ssh_tunnel') { return t('settings.modern.vnc_ssh_tunnel', undefined, 'SSH 隧道'); }
  return t('settings.modern.vnc_tcp_direct', undefined, 'TCP 直连');
}

export function settingsVncSecurityLabel(policy: string): string {
  if (policy === 'secure_only') { return t('settings.modern.vnc_secure_only', undefined, '仅加密连接'); }
  if (policy === 'allow_plaintext') { return t('settings.modern.vnc_allow_plaintext', undefined, '允许明文'); }
  return t('settings.modern.vnc_trusted_plaintext', undefined, '可信网络可明文');
}

/** VNC 显示与画面 as its sheet names the choice (displayScaleMode, not the legacy scalingMode). */
export function settingsVncDisplayScaleLabel(mode: string, customPercent: number): string {
  if (mode === '100') { return '100%'; }
  if (mode === 'integer') { return t('settings.modern.vnc_scale_integer', undefined, '整数倍率'); }
  if (mode === 'custom') {
    return t('settings.modern.vnc_scale_custom', [{ key: 'percent', value: Math.round(customPercent) }], '自定义 {percent}%');
  }
  return t('settings.modern.vnc_scale_fit', undefined, '适应窗口');
}

/** Seconds with at most one decimal (10000 → 10 秒, 1500 → 1.5 秒). */
export function settingsSecondsLabel(ms: number): string {
  if (!Number.isFinite(ms) || ms <= 0) { return '—'; }
  const seconds: number = Math.round(ms / 100) / 10;
  const formatted: string = Number.isInteger(seconds) ? seconds.toFixed(0) : seconds.toFixed(1);
  return t('settings.modern.seconds_value', [{ key: 'value', value: formatted }], '{value} 秒');
}

/** 1080p · 60 帧 · 20 Mbps style summary for Moonlight 画面. */
export function settingsMoonlightVideoLabel(resolutionMode: string, customWidth: number, customHeight: number,
  fps: number, bitrateKbps: number): string {
  let resolution: string = resolutionMode;
  if (resolutionMode === 'custom') {
    resolution = customWidth.toString() + '×' + customHeight.toString();
  } else if (resolutionMode === 'host' || resolutionMode === 'auto' || resolutionMode === 'native') {
    resolution = t('settings.modern.resolution_adaptive', undefined, '自适应');
  }
  const mbps: number = Math.round(bitrateKbps / 100) / 10;
  const mbpsText: string = Number.isInteger(mbps) ? mbps.toFixed(0) : mbps.toFixed(1);
  return t('settings.modern.moonlight_video_summary', [
    { key: 'resolution', value: resolution },
    { key: 'fps', value: fps },
    { key: 'mbps', value: mbpsText }
  ], '{resolution} · {fps} 帧 · {mbps} Mbps');
}
