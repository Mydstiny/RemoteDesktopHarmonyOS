/**
 * GuideContentRegistry — 全应用引导的唯一内容源。
 *
 * 首次引导只回答“选什么、先做什么”；设置内的操作引导中心再按设备与协议
 * 展开步骤。这样既覆盖完整能力，也不会强迫新用户读完一部长手册。
 */
import { DEBUG } from 'BuildProfile';
import { t, tr } from './i18n/I18nService';

export interface GuideContentPage {
  id: string;
  symbol: ResourceStr;
  title: string;
  desc: string;
  /** Small label above the title, e.g. 「选择协议」 or 「新功能」. */
  tag?: string;
  /** Up to five short bullet lines shown under the description. */
  points?: string[];
  /** HarmonyOS system symbol drawn instead of `symbol` when present. */
  glyph?: Resource;
  /** Theme color (#RRGGBB) of this slide's artwork; the app accent is used when absent. */
  hue?: string;
  /** A rendered picture (16:10) shown instead of the icon hero. */
  image?: Resource;
}

export type GuideDevice = 'phone' | 'tablet' | 'desktop';
/** A guide category: 开始 (all) or one protocol. */
export type GuideProtocol = 'all' | 'rdp' | 'rustdesk' | 'ssh' | 'vnc' | 'moonlight';

export interface GuideProtocolOption {
  id: GuideProtocol;
  label: string;
  summary: string;
}

export interface GuideLesson {
  id: string;
  protocol: GuideProtocol;
  devices: GuideDevice[];
  title: string;
  summary: string;
  steps: string[];
  note: string;
  /** Where it starts in the app (设置 → 云同步), shown above the steps; empty when there is no single place. */
  path: string;
}

const ALL_DEVICES: GuideDevice[] = ['phone', 'tablet', 'desktop'];
const TOUCH_DEVICES: GuideDevice[] = ['phone', 'tablet'];

function clonePage(page: GuideContentPage): GuideContentPage {
  const copy: GuideContentPage = { id: page.id, symbol: page.symbol, title: page.title, desc: page.desc };
  if (page.tag !== undefined) { copy.tag = page.tag; }
  if (page.points !== undefined) { copy.points = page.points.slice(); }
  if (page.glyph !== undefined) { copy.glyph = page.glyph; }
  if (page.hue !== undefined) { copy.hue = page.hue; }
  if (page.image !== undefined) { copy.image = page.image; }
  return copy;
}

function cloneLesson(lesson: GuideLesson): GuideLesson {
  const devices: GuideDevice[] = [];
  const steps: string[] = [];
  lesson.devices.forEach((device: GuideDevice): void => { devices.push(device); });
  lesson.steps.forEach((step: string): void => { steps.push(tr(step)); });
  return {
    id: lesson.id,
    protocol: lesson.protocol,
    devices: devices,
    title: tr(lesson.title),
    summary: tr(lesson.summary),
    steps: steps,
    note: tr(lesson.note),
    path: tr(lesson.path)
  };
}

export function guideDeviceFor(isDesktopDevice: boolean, isPadDevice: boolean,
  breakpoint: string): GuideDevice {
  if (isDesktopDevice) { return 'desktop'; }
  if (isPadDevice) { return 'tablet'; }
  // 设备类型不可用时才用窗口断点兜底；手机横屏不能因此永久变成 Pad。
  return breakpoint === 'lg' || breakpoint === 'xl' ? 'tablet' : 'phone';
}

export function guideDeviceLabel(device: GuideDevice): string {
  if (device === 'desktop') { return 'PC / 2in1'; }
  if (device === 'tablet') { return t('guide_release.guidecontentregistry.38ce47', undefined, 'Pad / 展开态折叠屏'); }
  return t('guide_release.guidecontentregistry.9c01ad', undefined, '手机');
}

export function guideDeviceSummary(device: GuideDevice): string {
  if (device === 'desktop') { return t('guide_release.guidecontentregistry.5eec8a', undefined, '实体键鼠、独立会话窗口与拖放优先'); }
  if (device === 'tablet') { return t('guide_release.guidecontentregistry.01a370', undefined, '触控与外接键鼠并用，适合分栏和多任务'); }
  return t('guide_release.guidecontentregistry.36286e', undefined, '触控板手势、软键盘与贴边控制栏优先');
}

export function guideProtocolOptions(): GuideProtocolOption[] {
  const options: GuideProtocolOption[] = [
    { id: 'all', label: t('guide_release.guidecontentregistry.79cc87', undefined, '开始'), summary: t('guide_release.guidecontentregistry.9d98bc', undefined, '主机、设置、安全与排障') },
    { id: 'rdp', label: 'RDP', summary: t('guide_release.guidecontentregistry.dc328a', undefined, 'Windows 远程桌面') },
    { id: 'rustdesk', label: 'RustDesk', summary: t('guide_release.guidecontentregistry.853935', undefined, '跨平台远控') },
    { id: 'ssh', label: 'SSH / SFTP', summary: t('guide_release.guidecontentregistry.ae7c54', undefined, '终端与文件') },
    { id: 'vnc', label: 'VNC', summary: t('guide_release.guidecontentregistry.b9640b', undefined, '标准兼容远控') },
    { id: 'moonlight', label: 'Moonlight', summary: t('guide_release.guidecontentregistry.3f052e', undefined, '低延迟串流') }
  ];
  return options;
}

// Seven slides: what it is, which protocol, this device, first connection, in a session, security and data,
// then the first host. Pictures come from the 1.3.0 and 1.3.1 release art.
function sharedPages(): GuideContentPage[] {
  return [
    {
      id: 'welcome-five-protocols',
      symbol: $rawfile('icons/computer-desktop.svg'),
      glyph: $r('sys.symbol.desktop_fill'),
      tag: t('guide_release.guidecontentregistry.45557f', undefined, '欢迎'),
      hue: '#4F7CFF',
      image: $r('app.media.release_131_new_look'),
      title: t('guide_release.guidecontentregistry.89a815', undefined, '一个应用，连接你的所有电脑'),
      desc: t('guide_release.guidecontentregistry.2a3d3d', undefined, '远程桌面、服务器终端和游戏串流都在同一个工作台里，手机、平板和鸿蒙 PC 用法一致。'),
      points: [t('guide_release.guidecontentregistry.6aaa9d', undefined, '五种协议：RDP、RustDesk、SSH/SFTP、VNC、Moonlight'), t('guide_release.guidecontentregistry.v133_welcome_wake', undefined, '主页按协议分好类，在线状态一眼可见；电脑睡着了可以先远程唤醒'),
          t('guide_release.guidecontentregistry.24fdca', undefined, '主机、凭据和密钥可选择云同步'), t('guide_release.guidecontentregistry.v132_welcome_language', undefined, '界面支持简体中文和英文，在「设置 › 个性化 › 语言」切换')]
    },
    {
      id: 'choose-by-goal',
      symbol: $rawfile('icons/globe-alt.svg'),
      glyph: $r('sys.symbol.list_bullet'),
      tag: t('guide_release.guidecontentregistry.e1d115', undefined, '选择协议'),
      hue: '#7B61FF',
      title: t('guide_release.guidecontentregistry.82645f', undefined, '按要做的事选协议'),
      desc: t('guide_release.guidecontentregistry.7ef902', undefined, '不确定时就照下面选，之后随时可以给同一台电脑再加一种连接方式。'),
      points: [t('guide_release.guidecontentregistry.6e1694', undefined, 'RDP · 完整的 Windows 桌面'), t('guide_release.guidecontentregistry.e91836', undefined, 'RustDesk · 跨平台远程协助'), t('guide_release.guidecontentregistry.f4ea17', undefined, 'SSH / SFTP · 命令行与文件管理'),
        t('guide_release.guidecontentregistry.133d2d', undefined, 'VNC · 已开启屏幕共享或 VNC 服务的电脑'), t('guide_release.guidecontentregistry.f2c0f8', undefined, 'Moonlight · 游戏与高帧率串流')]
    },
    {
      id: 'connect-safely',
      symbol: $rawfile('icons/shield-check.svg'),
      glyph: $r('sys.symbol.lock_shield_fill'),
      tag: t('guide_release.guidecontentregistry.7fc1d2', undefined, '安全连接'),
      hue: '#2BB673',
      title: t('guide_release.guidecontentregistry.337829', undefined, '第一次连接，先核对身份'),
      desc: t('guide_release.guidecontentregistry.136fce', undefined, '远端服务开好后点底部「+」添加主机。首次连接会请你确认对方身份，只信任你能核对的设备。'),
      points: [t('guide_release.guidecontentregistry.c50fe6', undefined, 'RDP / VNC 核对证书，SSH 核对指纹'), t('guide_release.guidecontentregistry.d1c3e5', undefined, 'RustDesk 核对被控端，Moonlight 输入配对码'), t('guide_release.guidecontentregistry.6f71fd', undefined, '密码与私钥加密保存在本机')]
    },
    {
      id: 'session-toolkit',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      glyph: $r('sys.symbol.keyboard'),
      image: $r('app.media.release_130_session_ui'),
      tag: t('guide_release.guidecontentregistry.8f0a38', undefined, '会话中'),
      hue: '#00A3A3',
      title: t('guide_release.guidecontentregistry.8f170f', undefined, '常用工具都在侧栏里'),
      desc: t('guide_release.guidecontentregistry.v132_session_desc', undefined, '连接后，画面边上的玻璃侧栏放着面板、键盘、操控方式和断开；不用时收成贴边细条，位置和按钮可在「设置 › 显示与交互 › 会话工具栏」里调整。'),
      points: [t('guide_release.guidecontentregistry.2e29c8', undefined, '键盘可选系统键盘、完整键盘或组合键'), t('guide_release.guidecontentregistry.v134_session_panel', undefined, '面板里调显示、画质、声音和滚轮，默认只改这台主机'), t('guide_release.guidecontentregistry.d63692', undefined, 'RDP 与 RustDesk 会话里直接收发文件'),
        t('guide_release.guidecontentregistry.1211b2', undefined, '在设置里打开麦克风后，RDP 能用本机麦克风，RustDesk 可以语音对讲'), t('guide_release.guidecontentregistry.c58d3e', undefined, 'SSH：多标签、SFTP 文件和传输中心')]
    },
    {
      id: 'security-locks',
      symbol: $rawfile('icons/shield-check.svg'),
      glyph: $r('sys.symbol.lock_fill'),
      tag: t('guide_release.guidecontentregistry.3c939c', undefined, '安全与数据'),
      hue: '#E25B8A',
      title: t('guide_release.guidecontentregistry.463379', undefined, '应用锁、主机锁，数据由你掌控'),
      desc: t('guide_release.guidecontentregistry.2fa57a', undefined, '给整个应用或单台主机加一道验证；云同步只同步你勾选的数据，遇到问题有脱敏日志可查。'),
      points: [t('guide_release.guidecontentregistry.94950d', undefined, '应用锁与主机锁：打开应用或连接重要主机前验证身份'), t('guide_release.guidecontentregistry.v134_security_password', undefined, '内置 2FA 验证码；可以用主密码加密云同步，主密码能更改'),
        t('guide_release.guidecontentregistry.c1d403', undefined, '设置 → 云同步：选择范围，恢复前先确认方向'), t('guide_release.guidecontentregistry.d129fa', undefined, '设置 → 日志：导出脱敏诊断，发送前由你确认')]
    }
  ];
}

function devicePoints(device: GuideDevice): string[] {
  if (device === 'desktop') {
    return [t('guide_release.guidecontentregistry.3bd1bd', undefined, '每个会话一个独立窗口，标题栏就是会话栏：键盘、快捷键、文件、截图一点即达'), t('guide_release.guidecontentregistry.06707e', undefined, '全屏时指针停在顶端呼出会话栏'),
      t('guide_release.guidecontentregistry.b487e9', undefined, '实体键鼠直通，文件可直接拖放到 SFTP 和远程会话')];
  }
  if (device === 'tablet') {
    return [t('guide_release.guidecontentregistry.4916a9', undefined, '触控与外接键鼠可以随时切换'), t('guide_release.guidecontentregistry.339309', undefined, '主机列表和设置按两栏排布'), t('guide_release.guidecontentregistry.338317', undefined, '分屏、悬浮窗里也能保持会话，RDP 文件传输就在侧栏')];
  }
  return [t('guide_release.guidecontentregistry.93a67d', undefined, '单指移动光标，轻点即点击，三指上下滑动滚动'), t('guide_release.guidecontentregistry.6948e9', undefined, '侧栏收起后是贴边细条，随时拉出键盘和工具'), t('guide_release.guidecontentregistry.1c56bf', undefined, '横竖屏都能用，输入法弹出时画面自动避让')];
}

function deviceGuidePage(device: GuideDevice): GuideContentPage {
  const page: GuideContentPage = {
    id: 'device-path-' + device,
    symbol: $rawfile('icons/computer-desktop.svg'),
    glyph: device === 'desktop' ? $r('sys.symbol.display') : device === 'tablet' ? $r('sys.symbol.rectangle_on_rectangle') :
      $r('sys.symbol.mouse'),
    tag: t('guide_release.guidecontentregistry.b7a385', undefined, '为') + guideDeviceLabel(device) + t('guide_release.guidecontentregistry.903d37', undefined, '优化'),
    hue: '#00A3FF',
    title: device === 'desktop' ? t('guide_release.guidecontentregistry.5b961f', undefined, '在 PC 上，像本地一样操作') : device === 'tablet' ? t('guide_release.guidecontentregistry.5e70e0', undefined, '在平板上，触控键鼠两相宜') :
      t('guide_release.guidecontentregistry.98b32d', undefined, '在手机上，一只手也能操控'),
    desc: guideDeviceSummary(device) + t('guide_release.guidecontentregistry.1b00c6', undefined, '。常用操作已放在最顺手的位置。'),
    points: devicePoints(device)
  };
  if (device === 'desktop') { page.image = $r('app.media.release_130_pc_bar'); }
  return page;
}

/** The first-install introduction's last page: what to keep (精简设置). GuideShowcase draws it by this id. */
export const LITE_GUIDE_PAGE_ID: string = 'lite-choice';

export function liteGuidePage(): GuideContentPage {
  return {
    id: LITE_GUIDE_PAGE_ID,
    symbol: $rawfile('icons/cog-6-tooth.svg'),
    glyph: $r('sys.symbol.slider_horizontal_2'),
    hue: '#4F7CFF',
    title: t('lite.guide.ask', undefined, '想怎么开始？'),
    desc: t('lite.guide.ask_detail', undefined, '用不到的先收起来，界面会清爽很多。以后随时能改。')
  };
}

export function firstInstallGuidePages(device: GuideDevice = 'phone'): GuideContentPage[] {
  const pages: GuideContentPage[] = sharedPages();
  pages.splice(2, 0, deviceGuidePage(device));
  pages.push({
    id: 'start-first-host',
    symbol: $rawfile('icons/shield-check.svg'),
    glyph: $r('sys.symbol.plus_circle_fill'),
    tag: t('guide_release.guidecontentregistry.79cc87', undefined, '开始'),
    hue: '#4F7CFF',
    title: t('guide_release.guidecontentregistry.08abd6', undefined, '添加第一台主机'),
    desc: t('guide_release.guidecontentregistry.05ea0a', undefined, '准备好了。进入工作台后，三步就能连上第一台电脑；复杂操作随时在「设置 → 教程」里查。'),
    points: [t('guide_release.guidecontentregistry.41fe20', undefined, '点底部「+」，按用途选择协议'), t('guide_release.guidecontentregistry.c3e46e', undefined, '填写地址和登录信息，高级选项先保持默认'), t('guide_release.guidecontentregistry.24c210', undefined, '保存后点主机卡片即可连接')]
  });
  return pages;
}

/**
 * Swiper 的内容在首帧、设备识别刷新和版本说明切换时都必须保持非空。
 * 返回副本，避免 UI 状态意外修改注册表或调用方持有的数组。
 */
export function ensureGuidePages(pages: GuideContentPage[],
  fallbackDevice: GuideDevice = 'phone'): GuideContentPage[] {
  const source: GuideContentPage[] = pages.length > 0 ? pages : firstInstallGuidePages(fallbackDevice);
  const result: GuideContentPage[] = [];
  source.forEach((page: GuideContentPage): void => { result.push(clonePage(page)); });
  return result;
}

/** Keeps Swiper state valid when adaptive content is replaced during a layout change. */
export function clampGuidePageIndex(index: number, pageCount: number): number {
  if (!Number.isSafeInteger(index) || !Number.isSafeInteger(pageCount) || pageCount <= 0) { return 0; }
  if (index < 0) { return 0; }
  return index >= pageCount ? pageCount - 1 : index;
}

export function settingsUsageGuidePages(device: GuideDevice = 'phone'): GuideContentPage[] {
  const pages: GuideContentPage[] = sharedPages();
  pages.splice(2, 0, deviceGuidePage(device));
  pages.push({
    id: 'revisit',
    symbol: $rawfile('icons/cog-6-tooth.svg'),
    glyph: $r('sys.symbol.info_circle_fill'),
    tag: t('guide_release.guidecontentregistry.fe6300', undefined, '随时查看'),
    hue: '#9B5DE5',
    title: t('guide_release.guidecontentregistry.3f2d41', undefined, '复杂操作不必一次记住'),
    desc: t('guide_release.guidecontentregistry.f17b02', undefined, '在「设置 → 教程」里可以按设备和协议，逐步查看每项操作。'),
    points: [t('guide_release.guidecontentregistry.2f2302', undefined, '操作引导中心：连接、操控、文件、安全与排障'), t('guide_release.guidecontentregistry.9367ae', undefined, '连接前准备：各协议服务端如何开启'), t('guide_release.guidecontentregistry.v134_revisit_notes', undefined, '本版本更新日志：这一版改了什么，开场动画也能重看')]
  });
  return pages;
}

const GUIDE_LESSONS: GuideLesson[] = [
  {
    id: 'common-first-host', protocol: 'all', devices: ALL_DEVICES, path: '主机列表 → 底部「+」',
    title: '添加并连接第一台主机', summary: '从「+」到首次安全连接',
    steps: [
      '在主机列表点底部「+」，按用途选择 RDP、RustDesk、SSH、VNC 或 Moonlight。',
      '填写地址、端口和当前协议要求的凭据；不确定的高级选项先保留默认值。填了内容后关闭或下滑，会先问是否放弃。',
      '保存后点主机卡片连接；首次连接出现证书、指纹、配对码或远端批准时，先在目标设备上核对。',
      '进入会话后只调整影响当前问题的设置；画面、输入和网络设置可分别恢复默认。'
    ], note: '不要在来源不明的提示中提交密码、动态口令或信任变更。'
  },
  {
    id: 'common-phone-controls', protocol: 'all', devices: ['phone'], path: '会话中 → 贴边控制柄',
    title: '手机上的通用操控', summary: '触控板手势、软键盘与滚轮',
    steps: [
      '远程桌面默认用触控板映射：单指移动光标、轻点左键、双指轻点右键、三指上下滑动滚动；长按松开是右键，长按后滑动是滚动，点一下再按住滑动是拖动。' +
        '习惯长按拖动的，在「设置 → 显示与交互 → 触控板单指手势」改为「长按拖动」。',
      '开启双指缩放时，双指只用来缩放和移动画面；没开缩放时双指上下滑动也能滚动。',
      '需要键盘或组合键时，点贴边控制柄或会话栏（三指轻点不再打开控制面板）。',
      '滚得太快或太慢，在会话栏里直接调滚轮方向和速度（RDP 控制中心、RustDesk「鼠标与触控」、VNC「滚轮」），或到「设置 → 显示与交互 → 远程滚轮」。'
    ], note: '若手势与远端应用冲突，可在「显示与交互」或协议设置中关闭本地画布缩放。'
  },
  {
    id: 'common-tablet-controls', protocol: 'all', devices: ['tablet'], path: '会话中 → 顶部或贴边工具栏',
    title: 'Pad 与展开态折叠屏', summary: '触控、键鼠与多任务配合',
    steps: [
      '纯触控时先用触控板模式处理桌面应用，需要直接点按时再切到触控模式。',
      '连接实体键盘或鼠标后切到键鼠模式；系统快捷键是否转发由各协议设置决定。',
      '横屏或展开态会显示更多会话工具；窗口尺寸变化时，当前连接和未提交输入会保持。',
      'SSH/SFTP 可利用宽屏分栏；鼠标滚轮的方向和速度在「设置 → 显示与交互 → 远程滚轮」按协议调整。'
    ], note: '折叠或旋转设备时先完成正在进行的拖拽、文件选择或安全确认。'
  },
  {
    id: 'common-desktop-controls', protocol: 'all', devices: ['desktop'], path: '会话窗口 → 顶部工具栏',
    title: 'PC / 2in1 上的通用操控', summary: '独立窗口、键鼠与拖放',
    steps: [
      '从主机卡片发起连接并完成认证后，远程会话进入独立窗口；主工作台仍可继续管理其他主机。',
      '优先使用实体键鼠；组合键、系统快捷键和显示比例由会话顶部工具栏控制。',
      'RDP、RustDesk 支持时可把本地文件拖入远程画面；SSH 文件请从 SFTP 工作区传输。',
      '主机卡片支持右键菜单，内容与「⋯」菜单相同；关闭窗口前先用会话内「断开」。'
    ], note: '自由窗口过窄时界面会切换到紧凑布局，但设备仍按 PC 的键鼠行为处理。'
  },
  {
    id: 'common-workspace', protocol: 'all', devices: ALL_DEVICES,
    path: '底部栏：主机、密钥、中继',
    title: '整理主机、密钥、2FA 和中继', summary: '知道每类资料放在哪里',
    steps: [
      '主机列表保存连接入口；长按、右键或卡片的「⋯」菜单可编辑、复制、上锁、检测、多选或删除；搜索覆盖名称、地址和 RustDesk ID。',
      '密钥保险库保存 SSH 私钥和 2FA 验证码；可先添加密钥，再从 SSH 主机选择或部署对应公钥。',
      '中继页' +
        '管理 RustDesk 中继与 VNC 网关；测试会显示 ID 服务器是否可达、Key 是否通过（Relay 留空时中继在连接时确定）。',
      '多选后批量删除会先确认；含已上锁的主机或密钥时，统一验证一次身份。'
    ], note: '删除主机不等于删除密钥、证书或远端数据；安全资料在「设置 → 安全」单独管理。'
  },
  {
    id: 'common-settings', protocol: 'all', devices: ALL_DEVICES, path: '设置 → 顶部搜索',
    title: '找到并修改设置', summary: '搜索、分组与按协议保存',
    steps: [
      '在设置顶部搜索框输入「滚轮」「画质」「配对」等关键词，直接跳到对应设置。',
      '设置分为通用、连接协议、安全与数据、帮助四组，各项直接显示当前值。',
      '显示与交互里的远程滚轮、双指缩放、竖屏显示、会话侧栏与顶栏都按协议设置，改了就保存并提示「已保存」。'
    ], note: '主题色、深色模式和应用图标在「设置 → 个性化」里调整。'
  },
  {
    id: 'common-security', protocol: 'all', devices: ALL_DEVICES, path: '设置 → 安全',
    title: '主机锁、密钥锁与隐私', summary: '敏感资料先验证身份',
    steps: [
      '在主机或密钥的「⋯」菜单里上锁；上锁的条目查看、编辑、删除前都要验证人脸、指纹或锁屏密码。',
      '2FA 验证码解锁后，应用进入后台会自动重新上锁。',
      '「设置 → 数据安全」管理端到端加密、密码回显、SSH 主机指纹、各协议的证书信任和 2FA 隐私保护。',
      '同步来的已锁定条目，在本机验证身份后即可使用。',
      '想换主密码，在「设置 → 数据安全」里选「更改主密码」；已保存的密码会改用新主密码加密，其他设备要输入新主密码。'
    ], note: '上锁只保护本机查看和修改，不会改变远端服务器的密码或权限。'
  },
  {
    id: 'common-cloud', protocol: 'all', devices: ALL_DEVICES, path: '设置 → 云同步',
    title: '云同步、备份与换机', summary: '先选范围，再确认方向',
    steps: [
      '先登录华为账号并确认云空间可用，再进入「设置 → 云同步」选择数据范围。',
      '上传表示以本机为准写入云端；下载表示从云端恢复到当前账号的数据域。',
      '导出备份用于离线留档，导入会先校验版本并安全合并；不要把备份文件交给不可信的人。',
      'Moonlight 的配对信任、证书与客户端私钥都只留在本机，换机后需要重新配对。'
    ], note: '任何覆盖或清空操作都会二次确认；方向不明确时先导出备份。'
  },
  {
    id: 'common-diagnostics', protocol: 'all', devices: ALL_DEVICES, path: '设置 → 日志',
    title: '连接失败时的排查顺序', summary: '从可达性到脱敏日志',
    steps: [
      '先确认目标设备开机、服务已启动，地址和端口可从当前网络访问。',
      '再核对协议、凭据、证书、指纹或配对状态，以及 VPN、防火墙和中继配置。',
      '画面或输入异常时先恢复该协议的显示、编码与操控默认值，然后重新连接。',
      '仍失败时到「设置 → 日志」抓取脱敏日志，再通过「反馈」发送。'
    ], note: '诊断默认脱敏；提交前仍应检查说明中是否包含你手动输入的主机名称。'
  },
  {
    id: 'rdp-prepare', protocol: 'rdp', devices: ALL_DEVICES, path: '主机列表 → 「+」 → RDP',
    title: '准备 Windows 与首次连接', summary: '远程桌面、账户与证书',
    steps: [
      '在 Windows 专业版或企业版开启「远程桌面」，确认允许的用户并放行 TCP 3389 或自定义端口。',
      '添加 RDP 主机时填写地址、用户名，并选择密码、Windows 凭据、空密码确认或 Restricted Admin Hash 等实际认证方式。',
      '首次连接核对证书主机名与指纹；证书变化时先确认目标机是否重装、换证或被代理。',
      '通过公网连接优先使用 VPN，不建议直接暴露 RDP 端口。'
    ], note: 'Windows 家庭版通常不能作为 RDP 服务端；应用不会替你修改远端安全策略。'
  },
  {
    id: 'rdp-control', protocol: 'rdp', devices: ALL_DEVICES, path: '会话中 → 控制面板',
    title: 'RDP 操控、键盘与组合键', summary: '控制面板和输入模式',
    steps: [
      '从贴边会话栏（PC 为顶部会话栏）打开控制中心，进入键盘、组合键、显示和滚轮设置。',
      '桌面软件优先触控板；需要直接点击触控界面时选触控；外接键鼠或 PC 选键鼠模式。',
      '软键盘用于文本输入；Ctrl、Alt、Shift、Windows 与 Ctrl+Alt+Del 从组合键面板发送。连 Linux 打不出中文时，在键盘中心打开「中文经剪贴板发送」。',
      '滚轮每格滚一行太慢或太快时，到「设置 → 显示与交互 → 远程滚轮 → RDP」调速度。'
    ], note: '系统级快捷键能否被远端接收，还取决于 HarmonyOS 窗口焦点和「转发系统快捷键」设置。'
  },
  {
    id: 'rdp-display', protocol: 'rdp', devices: ALL_DEVICES, path: '设置 → Windows RDP',
    title: 'RDP 画面与网络调优', summary: '分辨率、缩放和色深',
    steps: [
      '「远端桌面大小」决定 Windows 会话分辨率；「本地显示缩放」只改变当前设备的查看比例。',
      '网络较慢时先降低色深、分辨率和视觉效果；画面稳定后再逐项提高。',
      '手机可开启双指画布缩放；画面偏移时重新选择「适应窗口」即可居中。',
      '重连后仍异常，再检查网关、VPN、MTU 与远端会话策略。'
    ], note: '同时修改多项画质设置会让问题难以定位，建议一次只改一项。'
  },
  {
    id: 'rdp-graphics', protocol: 'rdp', devices: ALL_DEVICES, path: '会话中 → 诊断监视（线上编码）',
    title: 'RDP 图形编码与服务端设置', summary: 'Progressive、经典 RemoteFX 与组策略',
    steps: [
      '默认由服务器选择编码：Windows 8 及以后通常是 RDPGFX 里的 Progressive、ClearCodec、Planar（先模糊后清晰是 Progressive 的正常现象）；' +
        'Windows 7 SP1、Server 2008 R2 SP1、xrdp 等老服务器可能改走「经典 RemoteFX」。诊断监视的「线上编码」显示实际收到的编码和占比。',
      '「RemoteFX」有三种含义：经典 RemoteFX（MS-RDPRFX，SurfaceBits 通道）、RDPGFX 里的 RemoteFX 视频（CAVIDEO）、Progressive（自适应图形）。' +
        'Hyper-V 的 RemoteFX vGPU 已被微软移除，与本应用无关。',
      '服务端组策略在「计算机配置 → 管理模板 → Windows 组件 → 远程桌面服务 → 远程桌面会话主机 → 远程会话环境」：' +
        '「Configure image quality for RemoteFX Adaptive Graphics」和「Limit maximum color depth」可能影响画质；「Configure RemoteFX」只对 2008 R2 时代的服务端有意义。' +
        '策略名称以目标机 gpedit 实际显示为准。',
      '「优先使用 H.264/AVC 444 图形模式」和各类硬件编码策略对本应用暂时无效：应用没有向服务器声明 AVC，服务器不会选用 H.264。',
      '诊断监视里出现「Progressive v2」表示服务器发了本应用尚未支持的编码，对应画面不会绘制；抓一份诊断日志反馈即可。'
    ], note: '各策略对本应用的实际效果尚未在真实 Windows 上逐项验证；应用不会替你修改远端策略。'
  },
  {
    id: 'rdp-files', protocol: 'rdp', devices: ALL_DEVICES, path: '会话中 → 控制面板 → 发送文件',
    title: 'RDP 剪贴板与文件发送', summary: '文本通道和文件通道分开理解',
    steps: [
      '在「设置 → Windows RDP」确认剪贴板同步已开启。',
      '发送文件前先在远端打开目标桌面或文件夹，再从控制面板选择「发送文件到桌面」。',
      'PC 支持时可把本地文件拖入远程画面；应用通过文件剪贴板通道并在远端执行粘贴。',
      '接收远端文件：在远端按 Ctrl+C 复制，再到「文件传输 → 从远端接收」读取并接收；也可以把文件放进 Windows「此电脑 › 重定向的驱动器和文件夹」里的共享文件夹后在同一页取回。',
      '按钮不可用时依次检查连接状态、剪贴板开关、文件权限和远端策略。'
    ], note: '文件传输依赖 RDP 剪贴板能力；敏感文件传完后建议清理两端剪贴板。'
  },
  {
    id: 'rustdesk-prepare', protocol: 'rustdesk', devices: ALL_DEVICES, path: '主机列表 → 「+」 → RustDesk',
    title: '准备 RustDesk 与认证方式', summary: 'ID、中继、密码和远端批准',
    steps: [
      '在被控端安装并启动 RustDesk，取得设备 ID；可设置永久密码，或使用远端点击批准。',
      '同一局域网可尝试直连；跨网或受限网络先在中继页添加中继：填 ID 服务器（含端口）和 Key（服务器 id_ed25519.pub 的内容），' +
        'Relay 留空由 ID 服务器在连接时分配；保存时会自动向服务器验证 Key。',
      '服务器要求登录后才能连接时（官方 Server Pro 或卖家搭建的面板），把「地址簿」选为「Server Pro」，填 API 地址，' +
        '保存后在中继卡片上登录面板账号；只想同步设备列表、连接不需要登录时选「同步地址簿」。',
      '添加主机时选择与被控端一致的认证方式；请求批准模式可不保存空密码。',
      '首次连接核对被控端显示的信息，二次验证只提交当前目标设备生成的验证码。'
    ], note: '自建中继改善可达性，但不会绕过被控端权限、密码或批准。'
  },
  {
    id: 'rustdesk-control', protocol: 'rustdesk', devices: ALL_DEVICES, path: '会话中 → 贴边栏',
    title: 'RustDesk 会话工具与操控', summary: '贴边栏、控制菜单和键盘',
    steps: [
      '顶部或贴边栏进入键盘、控制、显示、鼠标与触控（含滚轮方向和速度）与断开。',
      '「鼠标与触控」最上方可直接切换触控板、直接触控或键鼠（控制安卓手机时固定为直接触控）；远端应用需要原生双指缩放时，开启「远端应用双指缩放」。',
      '「键盘」菜单里有 Windows 键盘和 Mac 键盘：点一下打开按实体键盘排布的软键盘，长按打开它的设置；可与组合键面板一起用。',
      '「控制」菜单可发送组合键、切换剪贴板按键并进入文件传输。',
      'PC 端工具栏会保持紧凑，指针离开后仍可从窗口边缘重新唤出。'
    ], note: '远端应用双指缩放与本地画布缩放是两条不同手势路径，不建议同时开启。'
  },
  {
    id: 'rustdesk-display', protocol: 'rustdesk', devices: ALL_DEVICES, path: '会话中 → 显示',
    title: 'RustDesk 显示、画质与编码', summary: '远端显示器、分辨率和画质',
    steps: [
      '「显示」菜单可缩放、复位画面、切换远端显示器，并修改远端电脑的分辨率（最后一个连接断开后远端自动恢复）。',
      '画质分速度优先、平衡、画质优先；切换后侧栏会按远端报告的码率提示是否生效。',
      '编解码可在连接中立即请求远端改用，远端不支持时继续用当前编码；虚拟显示器只支持带驱动的 Windows 被控端。',
      '隐私模式和远端音频也在「显示」菜单里；没开音频的连接要重连后才能开启。'
    ], note: '画质和编码受被控端、当前设备解码器和网络共同限制；文字锐利度还受远端分辨率和本地缩放影响。'
  },
  {
    id: 'rustdesk-files', protocol: 'rustdesk', devices: ALL_DEVICES, path: '会话中 → 控制 → 传输文件',
    title: 'RustDesk 剪贴板与文件', summary: '权限、确认与传输进度',
    steps: [
      '在协议设置和会话「控制」菜单确认剪贴板及文件复制已允许。',
      '从控制面板或「控制 → 传输文件」选择本地文件；PC 支持时也可拖入远程画面。',
      '等待被控端授权，并在传输状态中确认成功、失败或取消。',
      '远端拒绝时不要反复提交，先在被控端检查隐私与文件权限。',
      '收到的文件默认自动存到「Download › 本应用 › 来自电脑」，可以在「收到的文件」里改；传到一半断开，重新连接后能接着传。'
    ], note: '文本剪贴板、剪贴板按键与文件复制是不同能力，任一关闭都可能影响对应操作。'
  },
  {
    id: 'ssh-prepare', protocol: 'ssh', devices: ALL_DEVICES, path: '主机列表 → 「+」 → SSH',
    title: '添加 SSH 主机与认证', summary: '密码、密钥、代理和指纹',
    steps: [
      '确认目标主机 SSH 服务已启动并记录端口；Windows 需安装并启用 OpenSSH Server。',
      '添加主机时选择密码或密钥；密钥先导入保险库，加密私钥的密码可连接时再输入。',
      '需要跳板机时配置代理主机及其独立凭据，不要把目标主机密码复用为代理密码。',
      '首次连接逐字核对主机指纹；指纹变化必须先在服务器侧确认。',
      '路由器等老设备提示 E-SSH-25 时，确认是自己的设备后，在主机设置的「高级」里打开「兼容老旧设备」。'
    ], note: '优先使用 Ed25519 或受保护的 RSA 密钥，并限制 authorized_keys 权限。'
  },
  {
    id: 'ssh-terminal', protocol: 'ssh', devices: ALL_DEVICES, path: '会话中 → 工具菜单',
    title: '终端、多会话与语言', summary: '输入、会话切换和工作区',
    steps: [
      '点终端输入区即可输入；手机从会话工具菜单切换语言、SFTP 或隧道，Pad 和 PC 使用顶部工具。',
      '每台主机有独立终端状态；切换标签不会把输入发送到其他会话。',
      '中日韩字符或快捷键异常时，先核对会话语言、服务器 locale 与当前终端配置。',
      '断开前确认命令已完成；长任务建议使用 tmux 或 screen，避免依赖前台连接。'
    ], note: 'SSH 终端没有远程桌面的剪贴板同步开关，复制粘贴由本地终端选择与系统剪贴板完成。'
  },
  {
    id: 'ssh-workspace', protocol: 'ssh', devices: ALL_DEVICES, path: '会话中 → 分屏工具',
    title: 'SSH 标签、分屏与会话恢复', summary: '工作区会恢复，连接不会擅自重建',
    steps: [
      '用主机标签切换终端；在分屏工具中创建水平或垂直分屏，并先确认当前焦点位置。',
      '应用重开后会恢复工作区布局，原会话只显示「恢复占位」，不会自动连接服务器。',
      '核对主机后点击手动恢复；关闭标签前留意它是关闭一个分屏、一个标签还是活动连接。',
      '画中画、后台通知和持续任务受系统权限与隐私设置限制。'
    ], note: '恢复布局不等于恢复远端进程；敏感会话必须由你明确重新连接。'
  },
  {
    id: 'ssh-productivity', protocol: 'ssh', devices: ALL_DEVICES, path: '会话中 → 命令面板',
    title: 'SSH 搜索、命令、广播与日志', summary: '效率功能先确认范围再执行',
    steps: [
      '终端搜索只查当前会话内容；终端配置可调整字号、行距和渲染，不会修改服务器设置。',
      '从命令面板使用启动命令、片段或历史记录；插入后先检查，再决定是否发送。',
      '安全广播只发送到你勾选且仍在线的会话；执行模式会二次确认，密码和密钥不要广播。',
      '会话日志仅在本机加密保存，认证与敏感输入阶段会暂停；导出前仍要检查并脱敏。'
    ], note: '广播执行不可撤销；生产环境建议先用「仅插入」预览每个目标会话。'
  },
  {
    id: 'ssh-sftp', protocol: 'ssh', devices: ALL_DEVICES, path: '会话中 → SFTP 文件传输',
    title: 'SFTP 上传、下载与双主机传输', summary: '传输箱、冲突处理和任务恢复',
    steps: [
      '连接后打开「SFTP 文件传输」；本机文件先进入受控传输箱，Pad 和 PC 也可拖放文件或目录。',
      '上传、下载或双 SSH 复制前核对左右端点与目录；同名冲突可逐项决定或设置本批次策略。',
      '从 SSH 传输中心查看批量任务、进度和失败原因，可暂停、继续、取消或重试。',
      '断线后从「待恢复传输」重新绑定本机授权或 SSH 端点；身份或完整性不匹配时会拒绝续传。',
      '路由器等没有 SFTP 的主机会自动改用 SCP 或命令行传输，面板顶部会提示；点标题旁的状态胶囊可在「自动 / 仅 SFTP / SCP」间切换。'
    ], note: '覆盖与续传都可能改变目标文件；SCP 与命令行传输不支持断点续传，中断后从头重传。'
  },
  {
    id: 'ssh-forwarding', protocol: 'ssh', devices: ALL_DEVICES, path: '会话中 → 隧道',
    title: 'SSH 本地、远程与动态隧道', summary: '先理解监听在哪一端',
    steps: [
      '本地转发：在当前设备监听端口，把访问转到 SSH 服务器可达的目标。',
      '远程转发：在服务器侧监听端口，把流量转回当前设备可达的目标。',
      '动态转发：创建 SOCKS 代理，由使用方决定每次连接的目的地址。',
      '保存后查看监听状态与流量；报错时检查端口占用、GatewayPorts 与服务器转发策略。'
    ], note: '不要把监听地址设为所有网卡，除非你明确需要并已配置防火墙与访问控制。'
  },
  {
    id: 'vnc-prepare', protocol: 'vnc', devices: ALL_DEVICES, path: '主机列表 → 「+」 → VNC',
    title: '准备 VNC Server 与连接方式', summary: 'TCP 直连或 Repeater mode12',
    steps: [
      '在目标设备启动 VNC Server，确认认证方式、显示编号与端口；常见端口为 5900。',
      '同网或 VPN 内优先 TCP 直连；使用 UltraVNC Repeater 时先在中继页添加网关。',
      '目前只支持 Repeater mode12；添加主机时填写目标 ID 并选择可用网关。',
      'TLS 启用时分别核对网关与目标端证书，证书变化后不要直接沿用旧信任。'
    ], note: 'VNC 的加密与认证能力取决于服务端；公网连接应使用 TLS、VPN 或可信中继。'
  },
  {
    id: 'vnc-control', protocol: 'vnc', devices: ALL_DEVICES, path: '会话中 → VNC 控制栏',
    title: 'VNC 工具栏与输入模式', summary: '键盘、鼠标、组合键和只读',
    steps: [
      '连接后展开 VNC 控制栏；自动收起时点回贴边控制柄。',
      '点当前模式在触控板、触控和键鼠之间切换；只读会话不会发送键盘或指针输入。',
      '键盘、组合键和「滚轮」（方向与速度）都从控制栏进入；触屏上三指上下滑动滚动。',
      'VNC 服务器每格滚动的距离差别很大：嫌快调低，macOS 屏幕共享或 UltraVNC 滚得少可在「远程滚轮」里调到 400%–1000%。'
    ], note: '只读模式适合监看；需要操作时必须编辑主机设置并重新连接。'
  },
  {
    id: 'vnc-display', protocol: 'vnc', devices: ALL_DEVICES, path: '会话中 → VNC 控制栏',
    title: 'VNC 画质、编码与剪贴板', summary: '按服务端能力逐项调整',
    steps: [
      '弱网先降低画质与颜色质量，再尝试更适合服务端的编码；不要一次开启全部高级选项。',
      '从工具栏切换显示比例，切换后画面会重新居中。',
      '需要文本互传时在主机设置开启剪贴板；只读连接不能向远端发送内容。',
      '性能监视只在排障时开启，确认后关闭以减少界面占用。'
    ], note: 'VNC 不提供远程桌面文件传输；需要文件操作时改用 SSH/SFTP 或其他受控通道。'
  },
  {
    id: 'vnc-gateway', protocol: 'vnc', devices: ALL_DEVICES, path: '中继 → 「+」 → VNC 网关',
    title: 'VNC 网关、TLS 与信任', summary: '先测网关，再连目标',
    steps: [
      '到中继页添加 UltraVNC Repeater，填写地址、端口、TLS 与可选令牌。',
      '先执行网关测试；测试通过后，再从 VNC 主机选择它并填写 目标 ID。',
      '证书管理会区分网关与目标端信任；卡片或详情里的「确认证书」会重新检查对应端点。',
      '连接失败先看网关健康状态，再检查 目标 ID 是否已在 Repeater 服务端注册。'
    ], note: '当前新增连接路径以 TCP 直连和 Repeater mode12 为准。'
  },
  {
    id: 'vnc-realvnc', protocol: 'vnc', devices: ALL_DEVICES, path: '主机列表 → 「+」 → VNC',
    title: '连接 RealVNC Server', summary: 'RSA-AES 加密、公钥核对与直连设置',
    steps: [
      'RealVNC Server 不提供 TLS：添加 VNC 主机时关闭 TLS。服务器开启加密（RSA-AES）时可保持「仅加密」，首次连接核对并信任服务器公钥；' +
        '只提供 VNC 密码认证时，安全策略要选「可信网络」。',
      '用系统账户登录时填写用户名和该账户密码；只用 VNC 密码时用户名留空。',
      '首次连接会显示服务器 RSA 公钥指纹，与 RealVNC Server 上显示的核对后再信任；公钥变化时连接会停下并提醒。',
      '提示「认证方式暂不支持」时，在 RealVNC Server「选项 → 安全」把 Authentication 改为 VNC password、Encryption 改为 Prefer off。'
    ], note: 'Prefer off 时画面不加密，只建议在局域网、VPN 或 SSH 隧道内使用；直连需要 RealVNC 订阅包含直接连接功能。'
  },
  {
    id: 'moonlight-prepare', protocol: 'moonlight', devices: ALL_DEVICES, path: '主机列表 → 「+」 → Moonlight',
    title: '准备 Sunshine 并完成配对', summary: '发现、校验、PIN 与信任',
    steps: [
      '在目标电脑安装并启动 Sunshine，完成 Web 管理端初始化并添加可串流应用。',
      '确保当前设备与主机网络可达；添加 Moonlight 主机时可等待局域网发现，也可手动输入地址。',
      '先校验主机身份，再把应用显示的 PIN 输入 Sunshine；配对完成后保存主机。',
      '主机证书变化时停止连接，确认 Sunshine 是否重装或重置后再重新配对。'
    ], note: 'Moonlight 私钥、配对信任和证书始终保存在本机，不会随云同步迁移。'
  },
  {
    id: 'moonlight-catalog', protocol: 'moonlight', devices: ALL_DEVICES, path: '主机卡片 → 应用目录',
    title: '应用目录、收藏与启动', summary: '刷新目录并处理占用状态',
    steps: [
      '从主机卡片打开应用目录并刷新 Sunshine 发布的应用；离线时会保留并标记上次目录。',
      '可收藏和筛选常用应用；启动前确认主机在线、应用可用且没有冲突会话。',
      '计费网络策略为「每次询问」时，确认本次流量后再启动。',
      '检测到上次未完成会话时，先按恢复提示选择继续、仅清理本机记录或结束主机应用。'
    ], note: '删除本机恢复提示不会自动结束 Sunshine 主机上的应用。'
  },
  {
    id: 'moonlight-control', protocol: 'moonlight', devices: TOUCH_DEVICES, path: '串流中 → 控制中心',
    title: 'Moonlight 键鼠、触控板与虚拟手柄', summary: '移动设备的自适应输入',
    steps: [
      '从串流顶部或贴边工具栏打开控制中心，切换自适应、键鼠或虚拟触控板。',
      '自适应模式在触摸画面时用虚拟触控板，在实体键盘、鼠标或触控板活动时切回键鼠。',
      '键盘入口用于文本与常用按键；修饰键柄可发送 Ctrl、Alt、Shift、Windows 和组合键。',
      '需要游戏控制时打开虚拟手柄；编辑模式可调整布局，完成后退出编辑再开始输入。',
      '连接实体手柄后会自动认出品牌，在手柄页可以选主机看到的类型；切换输入方式时先松开正在按住的按键。'
    ], note: '虚拟手柄或实体手柄未就绪时，工具栏会说明原因，不会静默吞掉输入。'
  },
  {
    id: 'moonlight-desktop-control', protocol: 'moonlight', devices: ['desktop'], path: '串流窗口 → 顶部工具栏',
    title: 'PC 上的 Moonlight 输入', summary: '键鼠、手柄与独立窗口',
    steps: [
      '串流在独立窗口中运行，点击画面取得焦点后使用实体键鼠。',
      '从顶部工具栏打开键盘、组合键、手柄、画面或诊断；需要时切换窗口全屏。',
      '实体手柄连接后确认工具栏显示输入就绪，再启动对手柄有要求的游戏。',
      '退出时选择「仅断开」保留主机应用，或「结束主机应用并断开」。'
    ], note: '先从会话内安全断开，再关闭独立窗口，可避免主机应用状态不明确。'
  },
  {
    id: 'moonlight-quality', protocol: 'moonlight', devices: ALL_DEVICES, path: '设置 → Moonlight',
    title: 'Moonlight 画面、音频与网络', summary: '分辨率、帧率、码率和重连',
    steps: [
      '先使用 1080p、60 FPS 与中等码率建立稳定基线，再按设备解码能力提升。',
      '卡顿时优先降低码率，其次降低分辨率或帧率；不要在弱网强制高码率。',
      '音频可选择本机播放、主机同时播放与后台音频；进入画中画前确认系统允许。',
      '网络设置可控制计费网络、自动重连预算、地址族与串流加密兼容性。'
    ], note: '允许旧 SHA-1 是高风险兼容项，只有确认旧 Sunshine 环境确有需要时才开启。'
  },
  {
    id: 'moonlight-lifecycle', protocol: 'moonlight', devices: ALL_DEVICES, path: '串流中 → 退出',
    title: 'Moonlight 画中画、重连与退出', summary: '分清本地串流和主机应用',
    steps: [
      '启动确认会列出主机、应用和画质快照；检查无误后再进入串流。',
      '进入画中画或后台音频前确认系统权限；控制能力可能暂停，返回前不要假设输入仍在发送。',
      '网络中断只在设置的预算内自动重连；超时后返回应用目录，核对主机状态再重试。',
      '「仅断开」保留主机应用；「结束主机应用并断开」会请求 Sunshine 终止，失败时保留恢复记录。'
    ], note: '直接关闭窗口可能让主机状态不明确；优先使用会话内的安全退出入口。'
  },
  {
    id: 'moonlight-data', protocol: 'moonlight', devices: ALL_DEVICES, path: '设置 → Moonlight → 数据',
    title: 'Moonlight 数据、诊断与删除', summary: '区分可同步配置和本机信任',
    steps: [
      '设置、主机和配置档只有在云同步中逐项勾选后才会跨设备；默认不会自动开启。',
      '配对信任、证书、客户端身份与私钥始终留在本机；换机恢复后重新配对。',
      '串流问题可临时打开性能 HUD，并从诊断复制脱敏指标。',
      '忘记主机、解除配对、删除本地数据和删除安全身份含义不同，按确认说明选择。'
    ], note: '删除安全身份会使现有配对失效；执行前先确认没有仍需使用的主机。'
  }
];

const LITE_LESSON: GuideLesson = {
  id: 'common-lite', protocol: 'all', devices: ALL_DEVICES, path: '设置 → 精简设置',
  title: '只留你用的连接方式', summary: '精简设置：首页跟着变样',
  steps: [
    '打开「设置 → 精简设置」，勾选要用的连接方式和其他入口，可以先预览应用后的首页。',
    '点「应用」才生效。没勾的主机和设置只是收起来，数据都在，可以撤销，也随时能改回来。',
    '只留一种，打开应用就是它的专属首页；留两种，底栏前两个按钮就是它们；三种以上，首页只出现这几张卡。'
  ], note: '选择只保存在这台设备上，不影响你的其他设备。'
};

const HOST_SETTINGS_LESSON: GuideLesson = {
  id: 'common-host-settings', protocol: 'all', devices: ALL_DEVICES, path: '会话中 → 面板',
  title: '连接里的设置只改这台主机', summary: '单独设置、应用到所有主机、恢复跟随全局',
  steps: [
    '在会话面板里改画质、声音、显示或输入，默认只记在这台主机上，下次连接照用。',
    '想让所有主机一样，在那一组标题旁的菜单里选「应用到所有主机」；想回到默认，选「恢复跟随全局」。',
    '在「设置」里改默认值，只影响没有单独改过这一项的主机。'
  ], note: '画质、声音、剪贴板和输入随主机云同步；尺寸、缩放和方向只存在这台设备。'
};

// 会话设置 and 精简设置 follow 整理主机、密钥、2FA 和中继.
{
  const after: number = GUIDE_LESSONS.findIndex((lesson: GuideLesson): boolean => lesson.id === 'common-workspace') + 1;
  const added: GuideLesson[] = [HOST_SETTINGS_LESSON, LITE_LESSON];
  added.reverse().forEach((lesson: GuideLesson): void => { GUIDE_LESSONS.splice(after, 0, lesson); });
}
export function guideLessonsFor(device: GuideDevice, protocol: GuideProtocol): GuideLesson[] {
  const lessons: GuideLesson[] = [];
  GUIDE_LESSONS.forEach((lesson: GuideLesson): void => {
    const deviceMatches: boolean = lesson.devices.indexOf(device) >= 0;
    // “开始” owns the cross-protocol workflow. Once a protocol is selected,
    // show that protocol immediately instead of placing five generic cards in
    // front of the requested task.
    const protocolMatches: boolean = lesson.protocol === protocol;
    if (deviceMatches && protocolMatches) { lessons.push(cloneLesson(lesson)); }
  });
  return lessons;
}

/** How many lessons a category has for a device (shown on its chip). */
export function guideLessonCount(device: GuideDevice, protocol: GuideProtocol): number {
  return guideLessonsFor(device, protocol).length;
}

/** The category's label (开始, RDP…), or the id itself. */
export function guideProtocolLabel(protocol: GuideProtocol): string {
  const option: GuideProtocolOption | undefined = guideProtocolOptions().find(
    (item: GuideProtocolOption): boolean => item.id === protocol);
  return option !== undefined ? option.label : protocol;
}

/**
 * Lessons for the device whose title, summary, entry path, steps or note contain every word of `query` (case-
 * insensitive, spaces separate words), across all categories in catalog order. An empty query finds nothing.
 */
export function guideLessonsMatching(device: GuideDevice, query: string): GuideLesson[] {
  const words: string[] = query.toLowerCase().split(/\s+/).filter((word: string): boolean => word.length > 0);
  if (words.length === 0) { return []; }
  const lessons: GuideLesson[] = [];
  GUIDE_LESSONS.forEach((lesson: GuideLesson): void => {
    if (lesson.devices.indexOf(device) < 0) { return; }
    const localized: GuideLesson = cloneLesson(lesson);
    const text: string = [lesson.title, lesson.summary, lesson.path, lesson.note,
      localized.title, localized.summary, localized.path, localized.note, guideProtocolLabel(lesson.protocol)]
      .concat(lesson.steps).concat(localized.steps).join('\n').toLowerCase();
    if (words.every((word: string): boolean => text.indexOf(word) >= 0)) { lessons.push(localized); }
  });
  return lessons;
}

/**
 * 保留旧接口供首次安装兼容检查与第三方调用；设置 UI 已改用可筛选的 lesson 模型。
 */
export function handsOnUsageGuidePages(): GuideContentPage[] {
  const pages: GuideContentPage[] = [];
  GUIDE_LESSONS.forEach((lesson: GuideLesson): void => {
    if (lesson.protocol === 'all' && lesson.devices.indexOf('phone') < 0) { return; }
    const localized: GuideLesson = cloneLesson(lesson);
    const desc: string = localized.steps.length > 0 ? localized.steps[0] +
      (localized.note.length > 0 ? ' ' + localized.note : '') : localized.summary;
    pages.push({
      id: localized.id,
      symbol: localized.protocol === 'ssh' ? $rawfile('icons/command-line.svg') :
        (localized.protocol === 'all' ? $rawfile('icons/cog-6-tooth.svg') :
          $rawfile('icons/computer-desktop.svg')),
      title: localized.title,
      desc: desc
    });
  });
  return pages;
}
