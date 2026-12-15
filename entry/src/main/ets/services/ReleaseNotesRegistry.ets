import { I18nService, t } from './i18n/I18nService';

export const CURRENT_RELEASE_VERSION: string = '1.3.4';
export const CURRENT_RELEASE_VERSION_CODE: number = 1001019;

export interface ReleaseNotePage {
  id: string;
  symbol: ResourceStr;
  title: string;
  desc: string;
  /** 新功能 / 改进 / 修复 / 即将推出 — shown as a small label. */
  tag?: string;
  points?: string[];
  /** HarmonyOS system symbol drawn instead of `symbol` when present. */
  glyph?: Resource;
  /**
   * A rendered picture of the change (16:10). A change with one is a headline of its release: it leads the update
   * sheet as a large picture card, in the order the pages list them.
   */
  image?: Resource;
}

/** One-line summary shown under the version in the 1.1.6+ 「新功能」 list. */
export function releaseHeadline(version: string): string {
  if (version === '1.3.4') {
    return t('release.headline.1_3_4.base', undefined, '新增精简设置，只留你用的连接方式；连接里的设置跟随主机；启动、登录和控件换上新样子，Moonlight 手柄更好用。');
  }
  if (version === '1.3.3') {
    return t('release.headline.1_3_3.base', undefined,
      '新增远程唤醒和 RDP 共享文件夹；鼠标模式下触屏也能直接点，鼠标侧键和横向滚轮各协议都能用；启动更快，修复 Moonlight 等多项问题。');
  }
  if (version === '1.3.2') {
    return t('release.headline.1_3_2.base', undefined,
      'SSH 终端全面重做，主机卡长按出菜单、可以复制主机，界面支持英文；会话工具栏有了自己的设置页；修复数据恢复、手机用移动网络连 RDP 等多项问题。');
  }
  if (version === '1.3.1') {
    return t('release.headline.1_3_1.base', undefined,
      'RDP 能用本机麦克风、RustDesk 可以语音对讲，整个应用换上全新视觉，连上后画面柔和揭开；修复 PC 后台卡死、断线后停在最后一帧等问题。');
  }
  if (version === '1.3.0') { return t('release.headline.1_3_0_free', undefined, '会话侧栏和 PC 会话栏全面重做，跟随深浅色；RDP 可选经典 RemoteFX 图形模式。'); }
  if (version === '1.2.6') { return t('release.headline.1_2_6_free', undefined, '经 RustDesk 连接 SSH 与原生终端；RustDesk 可选择 Windows 会话，鼠标样式按协议设置；修复 RDP 连接 Windows Server 2008、远端音量与缩放，以及 VNC、Moonlight 黑屏等多项问题。'); }
  if (version === '1.2.5') { return t('release.headline.1_2_5', undefined, '软键盘一点就开、滚轮速度和曲线可调、SSH 能复制粘贴；多设备端到端加密更可靠，RDP 升级到 FreeRDP 3.33；修复 RDP 触控板、VNC 键鼠模式、Moonlight 配对等多项问题。'); }
  if (version === '1.2.4') { return t('release.headline.1_2_4', undefined, '端到端加密支持指纹/面容解锁，键盘与指针分开选择；VNC 支持 Mac 账户登录、缩放更顺滑；修复平板画面缩放、RustDesk 光标等多项问题。'); }
  if (version === '1.2.3') { return t('release.headline.1_2_3_free', undefined, 'RustDesk 最高画质真正生效、键盘类型按主机记住；修复堡垒机、显示缩放与后台保活等多项问题。'); }
  if (version === '1.2.2') { return t('release.headline.1_2_2_free', undefined, '新增 Windows 键盘，RDP、RustDesk 全面打磨；修复堡垒机连接等多项问题。'); }
  if (version === '1.2.1') { return t('release.headline.1_2_1_free', undefined, '新增 Windows 键盘，滚动与手势更准，RDP、RustDesk 全面打磨。'); }
  if (version === '1.2.0') { return t('release.headline.1_2_0_free', undefined, '全新视觉默认开启，SSH 与 PC 体验全面打磨。'); }
  if (version === '1.1.6') { return t('release.headline.1_1_6', undefined, 'RDP 会话内传文件、VNC 多显示器切换、竖屏会话更顺手，连接、终端与设置体验全面打磨。'); }
  return '';
}

function conciseHistoricalReleasePages(version: string): ReleaseNotePage[] {
  let summary: string = releaseHeadline(version);
  if (summary === '') {
    if (version === '1.1.5.1') { summary = t('release.history.1_1_5_1', undefined, '稳定性维护更新，修复已知连接与界面问题。'); }
    else if (version === '1.1.5') { summary = t('release.history.1_1_5', undefined, '优化多协议连接稳定性、主机列表交互与输入体验。'); }
    else if (version === '1.1.4') { summary = t('release.history.1_1_4', undefined, '改进 VNC / RDP 渲染与连接诊断记录。'); }
    else if (version === '1.1.3') { summary = t('release.history.1_1_3', undefined, '早期版本基础功能迭代与稳定性改进。'); }
  }
  if (summary === '') { return []; }
  return [{
    id: 'release-history-' + version.replace(/\./g, '-'),
    symbol: $rawfile('icons/computer-desktop.svg'),
    glyph: $r('sys.symbol.doc_plaintext'),
    tag: t('release.tag.note', undefined, '说明'),
    title: t('release.history.summary_title', [{ key: 'version', value: version }], 'v{version} 版本摘要'),
    desc: summary
  }];
}

export function pagesForReleasedVersion(version: string): ReleaseNotePage[] {
  if (version === CURRENT_RELEASE_VERSION) { return currentReleasePages(); }
  if (version === '1.3.3') { return release133Pages(); }
  if (version === '1.3.2') { return release132Pages(); }
  if (version === '1.3.1') { return release131Pages(); }
  if (version === '1.3.0') { return release130Pages(); }
  const isZh: boolean = I18nService.getInstance().currentLocale().startsWith('zh');
  if (!isZh) {
    if (version === '1.2.6' || version === '1.2.5' || version === '1.2.4' || version === '1.2.3' ||
        version === '1.2.2' || version === '1.2.1' || version === '1.2.0' || version === '1.1.6' ||
        version === '1.1.5.1' || version === '1.1.5' || version === '1.1.4' || version === '1.1.3') {
      return conciseHistoricalReleasePages(version);
    }
    return [];
  }
  if (version === '1.2.6') { return release126Pages(); }
  if (version === '1.2.5') { return release125Pages(); }
  if (version === '1.2.4') { return release124Pages(); }
  if (version === '1.2.3') { return release123Pages(); }
  if (version === '1.2.2') { return release122Pages(); }
  if (version === '1.2.1') { return release121Pages(); }
  if (version === '1.2.0') { return release120Pages(); }
  if (version === '1.1.6') { return release116Pages(); }
  if (version === '1.1.5.1') { return release1151Pages(); }
  if (version === '1.1.5') { return release115Pages(); }
  if (version === '1.1.4') { return release114Pages(); }
  if (version === '1.1.3') { return release113Pages(); }
  return [];
}

export function currentReleasePageCount(): number {
  return currentReleasePages().length;
}

/** The release that makes a change a headline with a picture (see ReleaseNotePage.image). */
export const RELEASE_SPOTLIGHT_SINCE: string = '1.3.0';

// 1.3.4 leads with its pictured headlines (精简设置 and the new look), then the other changes and the bug fixes.
function currentReleasePages(): ReleaseNotePage[] {
  const tagNew: string = t('release.tag.new', undefined, '新功能');
  const tagImproved: string = t('release.tag.improved', undefined, '改进');
  const tagFix: string = t('release.tag.fix', undefined, '修复');
  const pages: ReleaseNotePage[] = [];
  pages.push({
    id: 'release-1-3-4-lite', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.slider_horizontal_2'),
    image: $r('app.media.release_134_lite'),
    tag: tagNew, title: t('release.134.lite.title', undefined, '精简设置：只留你用的'),
    desc: t('release.134.lite.desc', undefined, '在「设置 › 精简设置」勾选要用的连接方式，其余连同设置一起收起来，主机和数据都还在。'),
    points: [
      t('release.134.lite.p0', undefined, '只留一种，打开应用就是它的专属首页；留两种，底栏前两个按钮就是它们'),
      t('release.134.lite.p1', undefined, '留三种以上，首页只出现这几张卡'),
      t('release.134.lite.p2', undefined, '点「应用」才生效，可以撤销，随时能改回来；只影响这台设备')
    ]
  });
  pages.push({
    id: 'release-1-3-4-look', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.paintpalette_fill'),
    image: $r('app.media.release_134_look'),
    tag: tagNew, title: t('release.134.look.title', undefined, '新的启动、登录和控件'),
    desc: t('release.134.look.desc', undefined, '从打开应用到每一个开关，都换上了新的玻璃质感和动画。'),
    points: [
      t('release.134.look.p0', undefined, '打开应用时 RD 亮起，再散成雾进入主页；登录页全新设计'),
      t('release.134.look.p1', undefined, '滑块、开关、勾选框和滑动条换成液态玻璃，跟着手指走'),
      t('release.134.look.p2', undefined, '新用户引导和版本更新有了新的开场，可以跳过；在「设置 › 教程」里能重看')
    ]
  });
  pages.push({
    id: 'release-1-3-4-host', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.gearshape'),
    tag: tagNew, title: t('release.134.host.title', undefined, '连接里的设置跟随主机'),
    desc: t('release.134.host.desc', undefined, '在连接里改的设置只记在这台主机上，不再影响别的主机。'),
    points: [
      t('release.134.host.p0', undefined, '想让所有主机一样，选「应用到所有主机」；想回到默认，选「恢复跟随全局」'),
      t('release.134.host.p1', undefined, '在「设置」里改默认值，只影响没有单独改过的主机'),
      t('release.134.host.p2', undefined, '画质、声音、剪贴板和输入随主机云同步；尺寸、缩放和方向只存在这台设备')
    ]
  });
  pages.push({
    id: 'release-1-3-4-moonlight', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.gamecontroller'),
    tag: tagImproved, title: t('release.134.moonlight.title', undefined, 'Moonlight：手柄与画面'),
    desc: t('release.134.moonlight.desc', undefined, '插上手柄就认得，画面卡住也会自己恢复。'),
    points: [
      t('release.134.moonlight.p0', undefined, '自动识别手柄品牌，可以选主机看到的手柄类型；游戏里的震动会在手柄或本机上响应'),
      t('release.134.moonlight.p1', undefined, '右摇杆、扳机和 View 键按得准了，Xbox 键会作为 Guide 键发给主机'),
      t('release.134.moonlight.p2', undefined, '电脑上换了新的会话栏；串流中可以改分辨率和自定义尺寸，应用列表显示封面'),
      t('release.134.moonlight.p3', undefined, '解不了当前编码时自动换下一种；局域网外会自动改用主机的公网地址')
    ]
  });
  pages.push({
    id: 'release-1-3-4-connect', symbol: $rawfile('icons/folder-open.svg'), glyph: $r('sys.symbol.arrow_left_arrow_right'),
    tag: tagImproved, title: t('release.134.connect.title', undefined, '连接、文件与输入'),
    desc: t('release.134.connect.desc', undefined, '断线、传文件和打字，都更省心。'),
    points: [
      t('release.134.connect.p0', undefined, 'RDP：短暂断网后在原来的画面恢复；RD 网关可以用单独的账户；还能多共享三个文件夹'),
      t('release.134.connect.p1', undefined, 'RustDesk：收到的文件自动存到「Download › 本应用 › 来自电脑」，传到一半断了能接着传'),
      t('release.134.connect.p2', undefined, 'SSH：支持带动态验证码的两步登录，跳板机可以直接选已有主机；按住按键连续输入；老旧设备可开「兼容老旧设备」，另有压缩传输和 Agent 转发')
    ]
  });
  pages.push({
    id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
    tag: tagFix, title: t('release.131.fixes.title', undefined, 'Bug 修复'),
    desc: t('release.134.fixes.desc', undefined, '本版本修复了多项已知问题，连接、画面和数据都更稳。'),
    points: [
      t('release.134.fixes.p0', undefined, 'RDP：取消连接后再打开会闪退；收到的文件无法写入本机；微软账户和 PIN 登录失败时说明更清楚'),
      t('release.134.fixes.p1', undefined, 'RustDesk：丢帧后画面冻住；第一次上滑没有进入画中画'),
      t('release.134.fixes.p2', undefined, 'SSH：取消连接时界面卡死'),
      t('release.134.fixes.p3', undefined, '数据：两台设备同时改一台主机时逐项合并，不再整条覆盖；备份恢复更可靠')
    ]
  });
  return pages;
}

// 1.3.3: 远程唤醒 and the shared folder, input and session changes, then the bug fixes.
function release133Pages(): ReleaseNotePage[] {
  const tagNew: string = t('release.tag.new', undefined, '新功能');
  const tagImproved: string = t('release.tag.improved', undefined, '改进');
  const tagFix: string = t('release.tag.fix', undefined, '修复');
  const pages: ReleaseNotePage[] = [];
  pages.push({
    id: 'release-1-3-3-wake', symbol: $rawfile('icons/folder-open.svg'), glyph: $r('sys.symbol.power'),
    image: $r('app.media.release_133_wake'),
    tag: tagNew, title: t('release.133.wake.title', undefined, '远程唤醒与 RDP 共享文件夹'),
    desc: t('release.133.wake.desc', undefined, '电脑睡着了也能先唤醒再连接；RDP 主机可以各自设置共享给电脑的文件夹。两项都免费。'),
    points: [
      t('release.133.wake.p0', undefined, '在主机设置里填 MAC 地址即可唤醒；局域网里有一台开着的 SSH 主机时，也可以经它转发唤醒'),
      t('release.133.wake.p1', undefined, '唤醒后自动等电脑上线再连接；连接失败时可以直接点「唤醒并连接」'),
      t('release.133.wake.p2', undefined, 'RDP 共享文件夹按主机设置，默认是「下载 › 应用名 › 共享给电脑」，也可以选别的文件夹'),
      t('release.133.wake.p3', undefined, '会话中可以随时挂载或停止共享，面板里看得到文件夹里的文件，也能把文件发进去')
    ]
  });
  pages.push({
    id: 'release-1-3-3-input', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.mouse'),
    image: $r('app.media.release_133_input'),
    tag: tagImproved, title: t('release.133.input.title', undefined, '触屏与外接键鼠'),
    desc: t('release.133.input.desc', undefined, '接着键盘保护套也能直接点屏幕；鼠标侧键和横向滚轮在各协议里都能用。'),
    points: [
      t('release.133.input.p0', undefined, '鼠标模式下，手指点屏幕就是在那里点击，长按右键，滑动滚动；鼠标和触控板照常走指针'),
      t('release.133.input.p1', undefined, '接着实体键盘时，点画面不再自动弹出软键盘；「点击兼容模式」已取消，原来开着的改为智能弹起'),
      t('release.133.input.p2', undefined, '鼠标侧键：VNC 的「前进」键可用；RDP 服务器不支持侧键时改发浏览器前进后退键'),
      t('release.133.input.p3', undefined, 'SSH 里远端程序开启鼠标时，侧键一起转发；Moonlight 斜向滚动不再丢掉横向部分')
    ]
  });
  pages.push({
    id: 'release-1-3-3-session', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
    tag: tagImproved, title: t('release.133.session.title2', undefined, '会话与启动'),
    desc: t('release.133.session.desc2', undefined, 'PC 会话窗口可以记住大小和位置，手机上的 RDP 竖屏选项放进了会话面板，冷启动更快。'),
    points: [
      t('release.133.session.p0', undefined, 'PC：手动断开时询问下次是否按这次的大小、位置和全屏状态打开；连续两次选一样就不再问，也可在主机设置里改'),
      t('release.133.session.p3', undefined, 'RDP：手机的会话面板里可以直接选竖屏方向，以及「适应竖屏」或「完整缩小」'),
      t('release.133.session.p2', undefined, 'RustDesk：连接 Windows 的 RustDesk 虚拟显示器时可以设置自定义分辨率'),
      t('release.133.session.p1', undefined, '冷启动时把不急的工作往后放，首页更快可用')
    ]
  });
  pages.push({
    id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
    tag: tagFix, title: t('release.131.fixes.title', undefined, 'Bug 修复'),
    desc: t('release.133.fixes.desc', undefined, '本版本修复了多项已知问题，连接和画面更稳定。'),
    points: [
      t('release.133.fixes.p1b', undefined, 'Moonlight：手柄在会话窗口之间切换后继续可用，画面卡住后更快恢复；RustDesk：显示已保存的中继服务器，同时连接多台时错误不再串'),
      t('release.133.fixes.p2b', undefined, '主机卡「检测在线状态」和主机健康中心的结论一致了；连接失败后卡片不再一直显示连接中；曾设为「仅 Wi-Fi」的云同步恢复')
    ]
  });
  return pages;
}

// 1.3.2: its changes, then the bug fixes.
function release132Pages(): ReleaseNotePage[] {
  const tagNew: string = t('release.tag.new', undefined, '新功能');
  const tagImproved: string = t('release.tag.improved', undefined, '改进');
  const tagFix: string = t('release.tag.fix', undefined, '修复');
  const pages: ReleaseNotePage[] = [];
  return pages.concat([
    {
      id: 'release-1-3-2-ssh', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.code_square'),
      image: $r('app.media.release_132_ssh'),
      tag: tagImproved, title: t('release.132.ssh.title', undefined, '全新 SSH 终端'),
      desc: t('release.132.ssh.desc', undefined, '终端界面整体重做，深浅色统一，滚动、光标和功能键栏都更顺手。'),
      points: [
        t('release.132.ssh.p0', undefined, '顶栏、标签、侧栏、搜索、命令面板和各个弹窗全部重新设计'),
        t('release.132.ssh.p1', undefined, '终端按像素滚动，带惯性和回弹；光标平滑移动；提示符可放在顶部或靠近键盘'),
        t('release.132.ssh.p2', undefined, '功能键栏浮在软键盘上方，修饰键可单次使用或锁定'),
        t('release.132.ssh.p3', undefined, 'PC：右键菜单出现在点击处并标出快捷键；分屏分隔线可拖动，双击恢复均分')
      ]
    },
    {
      id: 'release-1-3-2-hosts', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.list_bullet'),
      image: $r('app.media.release_132_hosts'),
      tag: tagNew, title: t('release.132.hosts.title', undefined, '长按菜单与复制主机'),
      desc: t('release.132.hosts.desc', undefined, '长按主机卡片就弹出常用操作；复制一台主机，改几项就是一台新主机。'),
      points: [
        t('release.132.hosts.p0', undefined, '长按或右键主机卡：编辑、复制、上锁，检测在线、健康状况、协议工具，多选、排序和删除'),
        t('release.132.hosts.p1', undefined, '「复制」打开预填「原名 副本」的表单，点「添加」才新建；密码和本机个性化一并带上，证书和指纹不复制'),
        t('release.132.hosts.p2', undefined, 'RDP、SSH、RustDesk 和 VNC 主机都能复制'),
        t('release.132.hosts.p3', undefined, '多选栏出现在底部原来标签栏的位置，不再挤压页面；平板和电脑的分类卡片改为 ⚡ 加「⋯」')
      ]
    },
    {
      id: 'release-1-3-2-language', symbol: $rawfile('icons/globe-alt.svg'), glyph: $r('sys.symbol.keyboard_badge_globe'),
      image: $r('app.media.release_132_language'),
      tag: tagNew, title: t('release.132.language.title', undefined, '界面支持英文'),
      desc: t('release.132.language.desc', undefined, '在「设置 › 个性化 › 语言」选择简体中文或英文，切换后不用重启，界面立即刷新。'),
      points: [
        t('release.132.language.p0', undefined, '主机、会话、设置、隐私政策和更新说明都有中英两版'),
        t('release.132.language.p1', undefined, '默认跟随系统语言，也可以单独指定；已打开的会话窗口一起切换，不会断开'),
        t('release.132.language.p2', undefined, '提示文案统一：出错时先说发生了什么，错误码放在最后')
      ]
    },
    {
      id: 'release-1-3-2-session', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
      tag: tagImproved, title: t('release.132.session.title', undefined, '会话工具栏与 PC 窗口'),
      desc: t('release.132.session.desc', undefined, '会话工具栏有了自己的设置页；PC 会话窗口的顶栏可以按需显示。'),
      points: [
        t('release.132.session.p0', undefined, '「设置 › 显示与交互 › 会话工具栏」：按钮文字、侧栏位置、自动收起、收起后的细条和竖屏高度'),
        t('release.132.session.p1', undefined, '侧栏和会话栏的按钮可以按协议隐藏、拖动排序'),
        t('release.132.session.p2', undefined, 'PC：窗口化和全屏时的顶栏显示方式可选，每台主机分别记住；会话栏「更多」或 Ctrl+Alt+B 切换，不断线'),
        t('release.132.session.p3', undefined, 'PC：最大化后最小化的窗口，从任务栏恢复时回到最大化')
      ]
    },
    {
      id: 'release-1-3-2-connect', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.mouse'),
      tag: tagImproved, title: t('release.132.connect.title', undefined, '连接与输入'),
      desc: t('release.132.connect.desc', undefined, '手机竖着也能用竖向的 Windows 桌面，远端文件改为点了才接收，外接键鼠更完整。'),
      points: [
        t('release.132.connect.p0', undefined, 'RDP：手机竖拿时可选「适应竖屏」让 Windows 用竖向桌面，也可「跟随旋转」'),
        t('release.132.connect.p1', undefined, '剪贴板：远端复制的文件和图片点「接收到本机」才下载，文字照常同步；可在设置里改回自动接收'),
        t('release.132.connect.p2', undefined, '外接键盘和鼠标：支持小键盘 NumLock、鼠标侧键和横向滚轮；平板上按键不再丢失'),
        t('release.132.connect.p3', undefined, '主机很多时首页打开更快')
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: tagFix, title: t('release.131.fixes.title', undefined, 'Bug 修复'),
      desc: t('release.132.fixes.desc', undefined, '本版本修复了多项已知问题，数据恢复和连接更可靠。'),
      points: [
        t('release.132.fixes.p0', undefined, '数据：备份恢复或导入后丢失本机设置，RustDesk 托管主机重启后重复，云端为空时可能误清本地数据'),
        t('release.132.fixes.p1', undefined, 'RDP：手机用移动网络连接时不弹「信任此主机」就报错；PC 切换 Wi-Fi 后重连时窗口卡死'),
        t('release.132.fixes.p3', undefined, '「中文经剪贴板发送」发不出去；画面键盘一点就消失；SSH 在 PC 上切换主机卡住、分屏保存不住')
      ]
    }
  ]);
}

// 1.3.1: its changes, then the bug fixes.
function release131Pages(): ReleaseNotePage[] {
  const tagNew: string = t('release.tag.new', undefined, '新功能');
  const tagImproved: string = t('release.tag.improved', undefined, '改进');
  const tagFix: string = t('release.tag.fix', undefined, '修复');
  const pages: ReleaseNotePage[] = [];
  return pages.concat([
    {
      id: 'release-1-3-1-mic', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.mic_fill'),
      image: $r('app.media.release_131_mic'),
      tag: tagNew, title: t('release.131.mic.title', undefined, '麦克风与语音对讲'),
      desc: t('release.131.mic.desc', undefined, '本机麦克风可以带进远程会话：RDP 录音重定向，RustDesk 语音对讲，默认关闭。'),
      points: [
        t('release.131.mic.p0', undefined, 'RDP：在设置里打开「麦克风」，远端的录音机、会议软件就能听到本机的声音'),
        t('release.131.mic.p1', undefined, '会话中在控制中心随时静音或恢复；切到后台也能继续录'),
        t('release.131.mic.p2', undefined, 'RustDesk：打开「语音对讲」后在会话菜单发起，对方点接受才开麦，声音从对方扬声器放出'),
        t('release.131.mic.p3', undefined, '第一次打开时才申请麦克风权限；拒绝了也不影响连接')
      ]
    },
    {
      id: 'release-1-3-1-new-look', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.paintpalette_fill'),
      image: $r('app.media.release_131_new_look'),
      tag: tagImproved, title: t('release.131.new_look.title', undefined, '全新视觉'),
      desc: t('release.131.new_look.desc', undefined, '整个应用换上同一套外观：字号、间距、圆角、按钮和弹窗统一，深浅色下都看得清。'),
      points: [
        t('release.131.new_look.p0', undefined, '主页、添加主机、设置、密钥保险库、中继和各会话页全部改用新外观，经典外观不再保留'),
        t('release.131.new_look.p1', undefined, '单选项改为胶囊滑块；弹窗里正在填的输入框不会被键盘挡住'),
        t('release.131.new_look.p2', undefined, '深色下深藏青、深紫、纯黑主题色的文字和开关提亮'),
        t('release.131.new_look.p3', undefined, 'PC 窗口在宽窄之间切换时停在当前页；跟随系统的「减少动画」设置')
      ]
    },
    {
      id: 'release-1-3-1-reveal', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      image: $r('app.media.release_131_reveal'),
      tag: tagNew, title: t('release.131.reveal.title', undefined, '画面过渡动画'),
      desc: t('release.131.reveal.desc', undefined, '连上之后画面从一点柔和揭开；改分辨率、最大化时新画面从角落展开，不再闪黑。'),
      points: [
        t('release.131.reveal.p0', undefined, 'RDP、RustDesk、VNC 和 Moonlight 都有'),
        t('release.131.reveal.p1', undefined, '手机竖着拿连接时，等转到横屏再揭开'),
        t('release.131.reveal.p2', undefined, 'PC 上最大化、还原和拖动窗口角时，新尺寸从对应的角落展开'),
        t('release.131.reveal.p3', undefined, '在「设置 › 显示与交互 › 画面过渡动画」可以关闭；打开系统「减少动画」时直接显示')
      ]
    },
    {
      id: 'release-1-3-1-vnc-ssh', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.lock_fill'),
      tag: tagNew, title: t('release.131.vnc_ssh.title', undefined, 'VNC 加密与 SSH 文件后备'),
      desc: t('release.131.vnc_ssh.desc', undefined, '能连 RealVNC、TigerVNC 的 RSA-AES 加密，没有 SFTP 的设备也能传文件。'),
      points: [
        t('release.131.vnc_ssh.p0', undefined, 'VNC：支持 RealVNC、TigerVNC 的 RSA-AES 加密，第一次连接核对服务器公钥，信任后直接连上；免费'),
        t('release.131.vnc_ssh.p1', undefined, 'VNC：「仅 TLS」改名「仅加密」，不开 TLS 时也接受已信任公钥的 RSA-AES，明文密码一律拒绝'),
        t('release.131.vnc_ssh.p2', undefined, 'SSH：路由器等没有 SFTP 的设备自动改用 SCP 或命令行传文件，面板顶部有提示'),
        t('release.131.vnc_ssh.p3', undefined, 'SSH：添加主机时可以选文件传输方式：自动、仅 SFTP 或 SCP')
      ]
    },
    {
      id: 'release-1-3-1-input', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.mouse'),
      tag: tagImproved, title: t('release.131.input.title', undefined, '操控与连接'),
      desc: t('release.131.input.desc', undefined, '触控板手势可选，双击更准，Linux 上能打中文，PC 断线后自动重连。'),
      points: [
        t('release.131.input.p0', undefined, '触控板单指手势可选两套（设置 › 显示与交互）：「单指全手势」（长按松开为右键、长按后滑动滚动、点一下再按住拖动）或「长按拖动」'),
        t('release.131.input.p1', undefined, '触控和触控板模式下双击更准，一次就能打开 Windows 桌面上的图标'),
        t('release.131.input.p2', undefined, 'RDP 连 Linux：键盘中心可以打开「中文经剪贴板发送」，fcitx5 等输入法下也能打中文'),
        t('release.131.input.p3', undefined, 'PC：RDP 因断网、休眠或远端重启断开后自动重连，主动断开或关掉窗口才停止')
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: tagFix, title: t('release.131.fixes.title', undefined, 'Bug 修复'),
      desc: t('release.131.fixes.desc', undefined, '本版本修复了多项已知问题，提升连接稳定性与兼容性。'),
      points: [
        t('release.131.fixes.p0', undefined, 'RDP：PC 上后台息屏后会话卡死、关闭后一直重连失败；点一次主机打开两个会话'),
        t('release.131.fixes.p1', undefined, '断网或远端停止后不再停在最后一帧还显示已连接；回到前台不再显示冻结的画面'),
        t('release.131.fixes.p2', undefined, 'RustDesk：长时间会话卡在某一帧不再恢复，静置后连接假死'),
        t('release.131.fixes.p3', undefined, 'SSH 打开后按回车偶尔无效；锁定 Ctrl 后鼠标不能移动；手机横屏双指缩放跳动、松手后画面偏到左上角')
      ]
    }
  ]);
}

// 1.3.0: its pictured headlines, then the other improvements and the bug fixes. It no longer repeated the 1.2.1 pages.
function release130Pages(): ReleaseNotePage[] {
  const tagNew: string = t('release.tag.new', undefined, '新功能');
  const tagImproved: string = t('release.tag.improved', undefined, '改进');
  const tagFix: string = t('release.tag.fix', undefined, '修复');
  return [
    {
      id: 'release-1-3-0-session', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
      image: $r('app.media.release_130_session_ui'),
      tag: tagNew, title: t('release.130.session.title', undefined, '全新会话界面'),
      desc: t('release.130.session.desc', undefined, 'RDP、RustDesk、VNC、Moonlight 在手机和平板上改用同一套玻璃侧栏，跟随深浅色。'),
      points: [
        t('release.130.session.p0', undefined, '侧栏只留面板、键盘、操控方式和断开，其余收进菜单；不用时收成贴边细条'),
        t('release.130.session.p1', undefined, '点键盘先选用哪块：系统键盘、完整键盘或组合键'),
        t('release.130.session.p2', undefined, '各协议的面板、菜单统一为玻璃样式，打开和收起都有动画'),
        t('release.130.session.p3', undefined, '平板上 RDP 的文件传输放进了侧栏')
      ]
    },
    {
      id: 'release-1-3-0-pc-bar', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
      image: $r('app.media.release_130_pc_bar'),
      tag: tagNew, title: t('release.130.pc_bar.title', undefined, 'PC 会话栏'),
      desc: t('release.130.pc_bar.desc', undefined, '在鸿蒙 PC 上，会话窗口的标题栏换成会话栏，常用操作一眼可见。'),
      points: [
        t('release.130.pc_bar.p0', undefined, '窗口模式下会话栏就是标题栏：键盘、快捷键和文件直接点'),
        t('release.130.pc_bar.p1', undefined, '全屏时指针停在屏幕顶端呼出会话栏，移开自动隐藏，也可以固定'),
        t('release.130.pc_bar.p2', undefined, 'RDP、RustDesk、VNC 和 Moonlight 都改用会话栏'),
        t('release.130.pc_bar.p3', undefined, '会话栏和窗口按钮跟随深浅色')
      ]
    },
    {
      id: 'release-1-3-0-remotefx', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      image: $r('app.media.release_130_remotefx'),
      tag: tagNew, title: t('release.130.remotefx.title', undefined, 'RDP 图形模式'),
      desc: t('release.130.remotefx.desc', undefined, '可以按主机选择 RDP 的图形编码：自动、经典 RemoteFX 或兼容。'),
      points: [
        t('release.130.remotefx.p0', undefined, '自动（推荐）：由服务器选择最合适的编码'),
        t('release.130.remotefx.p1', undefined, '经典 RemoteFX：用于较老的服务器，需要 32 位色深'),
        t('release.130.remotefx.p2', undefined, '兼容：画面异常或连不上时使用，只收普通位图'),
        t('release.130.remotefx.p3', undefined, '在主机编辑的「高级」或会话面板里切换，只对这台主机生效，重新连接后生效')
      ]
    },
    {
      id: 'release-1-3-0-improvements', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.gearshape_fill'),
      tag: tagImproved, title: t('release.130.improvements.title', undefined, '更多改进'),
      desc: t('release.130.improvements.desc', undefined, 'SSH 密钥、RustDesk 分辨率和后台连接都有改进。'),
      points: [
        t('release.130.improvements.p0', undefined, 'SSH：在应用里生成和导入 OpenSSH 格式的密钥，已验证的密钥口令本次运行内不再重复询问'),
        t('release.130.improvements.p2', undefined, 'RustDesk：PC 会话窗口改变大小时远端分辨率跟着变，空闲后恢复原生分辨率'),
        t('release.130.improvements.p3', undefined, '切到后台时连接保持得更久；被系统停止时提示一次')
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: tagFix, title: t('release.130.fixes.title', undefined, 'Bug 修复'),
      desc: t('release.130.fixes.desc', undefined, '本版本修复了多项已知问题，提升连接稳定性与兼容性。'),
      points: [
        t('release.130.fixes.p0', undefined, '多台设备同步外观设置后，深浅色不再混在一起'),
        t('release.130.fixes.p1', undefined, 'RDP：证书被拒绝时说明原因，VPN 线路上的检测不再过早超时；文件剪贴板失败后会重试'),
        t('release.130.fixes.p2', undefined, 'Moonlight：修复 PC 上画质上限不对、顶栏挡住画面，以及画中画和会话中切换画质的问题'),
        t('release.130.fixes.p3', undefined, '主机列表：底部添加按钮不再挡住主机卡片')
      ]
    }
  ];
}

// 1.2.6 kept the 1.2.1 pages, then its new features and improvements, and ended with the bug fixes.
function release126Pages(): ReleaseNotePage[] {
  return release121Pages().concat([
    {
      id: 'release-1-2-6-features', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '新功能', title: '会话选择、鼠标样式与 PC 快捷键',
      desc: '本版本让连接 Windows、设置鼠标和在 PC 上切换窗口更方便。',
      points: [
        'RustDesk：连接有多个登录会话的 Windows 时，可以选择进入哪一个',
        '触控板鼠标样式按协议分别设置（RDP、RustDesk、VNC、Moonlight），在单独的设置页里调整',
        'PC：Ctrl+Alt+← / → 在主机列表和远程会话窗口之间切换'
      ]
    },
    {
      id: 'release-1-2-6-rustdesk-ssh', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.code_square'),
      tag: '新功能', title: 'RustDesk SSH 与终端',
      desc: '本版本可以经 RustDesk 连接 SSH、打开原生终端。',
      points: [
        'SSH：添加主机时选「经 RustDesk 设备」，通过已添加的 RustDesk 设备转发，不用开放 SSH 端口',
        'RustDesk：在主机卡片的 ⋯ 菜单或右键菜单直接打开 RustDesk 原生终端，首次使用前核对设备身份'
      ]
    },
    {
      id: 'release-1-2-6-improvements', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
      tag: '改进', title: '主机列表更清爽',
      desc: '本版本根据用户反馈改进了主机列表和会话侧栏。',
      points: [
        '刷新时主机卡片保持原位，不再整页重放入场动画',
        'RustDesk Server Pro 同步的设备与手动添加的同一台主机只显示一张卡片',
        'RustDesk 卡片的「直连」等标签不再和右上角的菜单按钮重叠',
        '平板会话侧栏贴边居中显示'
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '修复', title: 'Bug 修复',
      desc: '本版本修复了多项已知问题，提升连接稳定性与兼容性。',
      points: [
        'RDP：修复 1.2.5 连接 Windows Server 2008 卡在登录界面',
        'RDP：远端调节音量后本机播放音量跟着变化；手机和平板上选择的 Windows 缩放立即生效',
        'VNC、Moonlight：暂时没有新画面时不再断开；RDP 在手机和平板上能接收远端发来的文件',
        'PC：RustDesk 独立窗口不再因等待首帧超时退出；部分主题色下高亮重新可见'
      ]
    }
  ]);
}

// 1.2.5 kept the 1.2.1 pages, then its new features and improvements, and ended with the bug fixes.
function release125Pages(): ReleaseNotePage[] {
  return release121Pages().concat([
    {
      id: 'release-1-2-5-features', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.keyboard'),
      tag: '新功能', title: '键盘、滚动与 SSH 复制粘贴',
      desc: '本版本让打开键盘、调滚动速度和在 SSH 里复制粘贴都更直接。',
      points: [
        'RDP、RustDesk：手机和平板单击键盘按钮直接打开上次用的键盘，长按打开键盘面板',
        '系统键盘收起后留下可拖动的小圆标，点一下恢复，长按本次连接不再显示',
        '滚轮速度可调到 10–1000%（VNC 到 2000%），可直接输入数值；新增线性、平滑、加速三种曲线，RDP、VNC 的实体触控板能横向滚动',
        'SSH：触屏「选择文本」、粘贴入口和鼠标右键；Ctrl+C 只在选中文字时复制，否则仍是中断'
      ]
    },
    {
      id: 'release-1-2-5-encryption', symbol: $rawfile('icons/key.svg'), glyph: $r('sys.symbol.lock_fill'),
      tag: '改进', title: '端到端加密更可靠',
      desc: '本版本重新梳理了解锁、多设备同步和异常恢复。',
      points: [
        '需要加密数据时，任意页面都能一步解锁：先指纹或面容，再主密码；可选切到后台后多久锁定',
        '多台设备主密码不一致时不再互相覆盖，由你选择转入云端主密码或以本机为准，其余数据照常同步',
        '启用前分步说明，状态明确显示已锁定、冲突或等待同步；操作失败后回到原来的状态',
        '读不出的密码会说明原因，改其他字段不会覆盖它；恢复备份时输入原主密码即可把密码一并转入'
      ]
    },
    {
      id: 'release-1-2-5-improvements', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '改进', title: '体验改进',
      desc: '本版本根据用户反馈改进了 RDP、VNC 和后台连接。',
      points: [
        'RDP：升级到 FreeRDP 3.33.0；经网关连接更稳；标准 / 大 / 特大改为以「自动」为基准放大',
        'VNC：设置里可选 Hextile、Tight、Tight+JPEG 编码，画质可自定义',
        '系统结束后台任务时自动重新申请，并把原因写进诊断日志',
        '会话侧栏去掉滚动条，改用边缘渐隐和翻页箭头；RustDesk 密码用完即从内存清除'
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '修复', title: 'Bug 修复',
      desc: '本版本修复了多项已知问题，提升连接稳定性与兼容性。',
      points: [
        'RDP：修复首次进入时触控板没有反应；「输入行为」切换后选项立即显示',
        'VNC：不再每次自动切到实体键鼠，接入新鼠标时询问一次并记住',
        'SSH：菜单类程序按方向键不再直接退出；诊断日志不再保存失败',
        'Moonlight：HTTPS 端口与默认不同时也能完成配对，失败时说明卡在哪一步'
      ]
    }
  ]);
}

// 1.2.4 kept the 1.2.1 pages, then its new features and improvements, and ended with the bug fixes.
function release124Pages(): ReleaseNotePage[] {
  return release121Pages().concat([
    {
      id: 'release-1-2-4-features', symbol: $rawfile('icons/key.svg'), glyph: $r('sys.symbol.lock_fill'),
      tag: '新功能', title: '指纹解锁与键盘选择',
      desc: '本版本新增更便捷的解锁方式，键盘也能单独选择。',
      points: [
        '端到端加密可用指纹或面容解锁，密钥只存在本机安全芯片，新增指纹后需重新用主密码',
        'RDP、RustDesk、VNC 可分开选择键盘（自动 / 虚拟键盘 / 实体键盘）与指针模式',
        '新增「屏幕避让」开关：关闭后弹出键盘时远端画面保持不动',
        'VNC 支持用 Mac 账户登录（主机设置填写「Mac 用户名」）'
      ]
    },
    {
      id: 'release-1-2-4-improvements', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '改进', title: '体验改进',
      desc: '本版本根据用户反馈改进了 VNC、加密与更新说明体验。',
      points: [
        'VNC：捏合缩放和平移不再等待远端新画面，静止桌面上也顺滑',
        'VNC：连接 Mac 失败时分阶段说明原因，并提示去哪里打开设置',
        '端到端加密：密码错误、锁定倒计时、参数未同步等情况分别提示',
        '更新说明改为卡片样式，点开查看每项详情'
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '修复', title: 'Bug 修复',
      desc: '本版本修复了多项已知问题，提升连接稳定性与兼容性。',
      points: [
        'RDP：平板高分辨率下移动鼠标画面不再自己放大；切换应用回来不再缩小留白，侧栏及时显示复位',
        'RustDesk：PC 和平板在触控板模式下重新显示鼠标光标；已安装为服务时不再误报未以服务运行',
        'VNC：修复部分 Mac 握手超时或连上后一直没有画面',
        '端到端加密：部分数据升级失败不再导致整体解锁失败；SSH「更多」菜单里的功能恢复可用'
      ]
    }
  ]);
}

// 1.2.3 kept the 1.2.1 pages, then its improvements, and ended with the bug fixes.
function release123Pages(): ReleaseNotePage[] {
  return release121Pages().concat([
    {
      id: 'release-1-2-3-improvements', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '改进', title: '体验改进',
      desc: '本版本根据用户反馈改进了画质、键盘与显示体验。',
      points: [
        'RustDesk：「最高画质」现在真正生效，诊断面板如实显示所选画质',
        'RustDesk：键盘类型按主机记住，两次选择相同即绑定，可在快捷键面板随时更改',
        'RDP：固定分辨率不再按手机像素密度放大，远端 Windows 界面大小恢复正常'
      ]
    },
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '修复', title: 'Bug 修复',
      desc: '本版本修复了多项已知问题，提升连接稳定性与兼容性。',
      points: [
        'RDP：兼容跳过授权步骤的堡垒机；从远端复制文件到本机更可靠',
        'RDP 键盘按钮点一次即可收起键盘；切换窗口或跨屏协同后快捷键自动恢复',
        '后台保活更稳：修正连接与文件传输同时进行时的保活申请；系统关闭自动画中画时提示开启方式'
      ]
    }
  ]);
}

// 1.2.2 kept the 1.2.1 pages and added the bug fixes last.
function release122Pages(): ReleaseNotePage[] {
  return release121Pages().concat([
    {
      id: 'release-bug-fixes', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '修复', title: 'Bug 修复',
      desc: '本版本修复了多项已知问题，提升连接稳定性与兼容性。',
      points: [
        'RDP：兼容更多堡垒机与旧系统，连接失败时可一键把诊断日志发给开发者',
        '远程音频被语音输入或来电打断后自动恢复；输入法开启时点击不再丢失',
        'RustDesk：DDNS 直连登录、Server Pro 中继与地址簿同步更稳定',
        '登录华为账号后可导入离线模式的数据；动态 IP 主机不再因云同步回滚丢失'
      ]
    }
  ]);
}

function release121Pages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-windows-keyboard', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.keyboard'),
      tag: '新功能', title: 'Windows 键盘',
      desc: 'RDP 和 RustDesk 会话里多了一块按实体键盘排列的 Windows 键盘，Esc、F1–F12、方向键和 Win 键都在原位，按下、松开和长按连发与实体键盘一致。',
      points: [
        '入口：RDP 侧栏与控制中心、RustDesk 侧栏「键盘」菜单',
        'Ctrl、Alt、Shift、Win 单击按一次，双击常驻，组合键面板同步',
        '贴底时画面自动上移让出键盘；Pad 和 PC 可浮动、缩放'
      ]
    },
    {
      id: 'release-input', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.mouse'),
      tag: '改进', title: '滚动、手势与键盘更准',
      desc: '虚拟触控板、鼠标滚轮和实体触控板的滚动变得线性、平滑，上下距离一致。',
      points: [
        '两指可横向滚动，甩动后有惯性；三指轻点是中键',
        '轻点、按住拖动、长按右键的判定统一，慢慢移动不再误点',
        '实体键盘区分 PC 与 Mac 键盘，Ctrl 与 Command 按需对调，F13–F24、媒体键、日韩键位补全',
        '输入的文字不再写进设备日志'
      ]
    },
    {
      id: 'release-rustdesk', symbol: $rawfile('icons/globe-alt.svg'), glyph: $r('sys.symbol.link'),
      tag: '改进', title: 'RustDesk 更稳更好用',
      desc: '自建服务器、隐私模式和画质都重新梳理过。',
      points: [
        '中继 Key 保存时向服务器校验；离线、未响应、Key 错误和服务器要求登录分别说明',
        '卖家搭建的面板只给 ID、API 和 Key 也能用：地址簿选 Server Pro 登录即可，支持邮件验证码与身份验证器',
        '隐私模式支持「模式 1」「模式 2」并说明失败原因；画质优先固定 30 帧，其余可选 自动 / 30 / 60 帧',
        '侧栏直接切换触控板、直接触控和键鼠模式；2FA 后不再卡住，多屏点击落点准确'
      ]
    },
    {
      id: 'release-rdp', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '改进', title: 'RDP 连接与会话控制',
      desc: '能连上只支持旧版安全层的堡垒机，会话控制也更顺手。',
      points: [
        '旧版 RDP 安全层只在你确认后使用，已固定证书的主机不会降级',
        '控制中心里的选项切换后立即显示，不用关掉重开',
        '打开组合键时侧栏自动收起，不再挡住按键',
        'PC 上手动选的分辨率可以让会话窗口自动贴合'
      ]
    },
    {
      id: 'release-more', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.gearshape_fill'),
      tag: '改进', title: '更多改进',
      desc: '其他值得一提的变化：',
      points: [
        '平板电脑模式按 PC 体验：独立会话窗口、沉浸全屏、拖入文件',
        '从文件管理拖文件到 RDP、RustDesk 会话恢复可用',
        '双重验证可导入 Google 身份验证器的迁移二维码',
        '会话快捷键屏蔽、后台保活和网速显示覆盖全部协议'
      ]
    }
  ];
}

function release120Pages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-new-look', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.paintpalette_fill'),
      tag: '改进', title: '全新视觉默认开启',
      desc: '设置按用途分组、顶部可搜索、直接显示当前值；远程主机、密钥保险库和中继页一起换新外观，搜索框统一成玻璃胶囊。想要原来的样子，在「设置 → 个性化 → 全新视觉」关掉即可。应用图标里也多了一款「流光」。'
    },
    {
      id: 'release-touch-scroll', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.mouse'),
      tag: '改进', title: '三指滚动，滚轮随手调',
      desc: '开启双指缩放后，双指只用来缩放和移动画面，滚动改为三指上下滑动，不再和缩放抢手势；三指轻点不再打开控制面板。每个协议的滚轮方向和速度可以分别设置，RDP、RustDesk、VNC 连接中也能直接调。'
    },
    {
      id: 'release-rustdesk-display', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '新功能', title: 'RustDesk 连接中调整显示',
      desc: '侧栏里直接切换远端显示器、分辨率、编解码和画质；Windows 被控端还能开隐私模式、插入虚拟显示器，断开后自动恢复。'
    },
    {
      id: 'release-ssh-polish', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.folder_fill'),
      tag: '改进', title: 'SSH 与 SFTP 焕新',
      desc: 'SFTP 回到弹窗并重新设计，带过渡动画，可以直接把文件拖进来上传；命令面板的搜索框不再被输入法挡住；画中画多次退出到后台也都能出现。PC 上默认开启 SSH 工作台，「更多」里可以直接调终端字号。'
    },
    {
      id: 'release-pc-polish', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '改进', title: 'PC 上更顺手',
      desc: 'RDP 默认按整块屏幕的分辨率连接，窗口怎么缩放都按比例显示；想让远端分辨率跟着窗口变，在 RDP 控制里打开「分辨率跟随窗口」。RDP、VNC、Moonlight 的顶栏不再把「断开」挤出框外，高级主机管理的弹窗居中显示，顶栏子菜单改为点按展开。修复部分 PC 上 RustDesk 硬件解码画面倒置。'
    },
    {
      id: 'release-1-1-6-summary', symbol: $rawfile('icons/folder-open.svg'), glyph: $r('sys.symbol.folder_fill'),
      tag: '改进', title: '也包含 1.1.6 的全部更新',
      desc: 'RDP 会话里直接传文件、VNC 多显示器切换、竖屏显示方式与侧栏高度、点按输入框弹出键盘、RDP 证书预检可跳过，以及 SSH、RustDesk 与设置页的多项打磨。'
    }
  ];
}

// The 1.1.6 notes, as they shipped.
function release116Pages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-rdp-file-transfer', symbol: $rawfile('icons/folder-open.svg'), glyph: $r('sys.symbol.folder_fill'),
      tag: '新功能', title: 'RDP 会话里直接传文件',
      desc: '会话工具栏新增文件传输入口；远端只允许下载时也能打开文件面板，剪贴板文件的接收状态会实时显示。'
    },
    {
      id: 'release-vnc-monitors', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.display'),
      tag: '新功能', title: 'VNC 多显示器切换',
      desc: '连接 UltraVNC 时可以从侧栏选择要查看的显示器，切换失败或超时后可以直接重试。'
    },
    {
      id: 'release-portrait-display', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.rectangle_rotate'),
      tag: '新功能', title: '手机竖屏可选显示方式',
      desc: 'RDP、RustDesk、VNC 与 Moonlight 在手机竖屏时可分别选择画面显示方式，并能开关会话侧栏。'
    },
    {
      id: 'release-portrait-sidebar', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.rectangle_on_rectangle'),
      tag: '新功能', title: '竖屏侧栏高度可调',
      desc: '手机竖屏会话的侧栏提供自动、紧凑、标准、高四档高度，在「设置 → 显示与交互」里按习惯选择。'
    },
    {
      id: 'release-tap-keyboard', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.keyboard'),
      tag: '新功能', title: '点按输入框自动弹出键盘',
      desc: '在「键盘 → 输入行为」打开后，点按远端输入位置会自动弹出软键盘；横屏悬浮显示，竖屏正常避让。默认关闭。'
    },
    {
      id: 'release-rdp-cert-preflight', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.checkmark_shield'),
      tag: '新功能', title: 'RDP 证书预检可以跳过',
      desc: '在「设置 → Windows RDP」可关闭连接前的证书预检，直连更快；连接时仍会核验证书，未知或异常证书需要你确认。'
    },
    {
      id: 'release-rdp-connect', symbol: $rawfile('icons/globe-alt.svg'), glyph: $r('sys.symbol.link'),
      tag: '改进', title: 'RDP 更容易连上',
      desc: '域名解析失败时自动改用备用解析；连接前检查与实际连接走同一条线路；检查未通过时也可以确认风险后直接连接。'
    },
    {
      id: 'release-ssh-polish', symbol: $rawfile('icons/command-line.svg'), glyph: $r('sys.symbol.code_square'),
      tag: '改进', title: 'SSH 终端更清爽',
      desc: '手机默认字号更合适，登录后不再多出空行；终端里的弹窗按内容自动调整高度，标签栏与按钮重新对齐。'
    },
    {
      id: 'release-rustdesk-fixes', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.bolt_fill'),
      tag: '修复', title: 'RustDesk 画质与文件传输',
      desc: '画质档位重新对齐并在诊断中实时显示；修复手机上的文件传输面板，远端路径改用文件浏览器选择。'
    },
    {
      id: 'release-offline-account', symbol: $rawfile('icons/shield-check.svg'), glyph: $r('sys.symbol.person_crop_circle_fill'),
      tag: '修复', title: '没有网络也能进入应用',
      desc: '离线启动时保留上次登录的华为账号，主机列表和本机数据照常可用；VNC 新主机默认记住你输入的密码。'
    },
    {
      id: 'release-diagnostics', symbol: $rawfile('icons/cloud.svg'), glyph: $r('sys.symbol.performance'),
      tag: '改进', title: '诊断信息更完整',
      desc: '日志新增完整抓取档位，覆盖连接前的各项检查，排查问题更快；导出内容仍会自动脱敏。'
    },
    {
      id: 'release-smooth-settings', symbol: $rawfile('icons/cog-6-tooth.svg'), glyph: $r('sys.symbol.gearshape_fill'),
      tag: '改进', title: '设置页更流畅',
      desc: '设置页滑动更顺滑；动效只在屏幕上看得见时运行，并与屏幕刷新同步，更省电也不再卡顿。'
    },
    {
      id: 'release-onboarding', symbol: $rawfile('icons/computer-desktop.svg'), glyph: $r('sys.symbol.sun_max_fill'),
      tag: '改进', title: '新手引导焕新',
      desc: '引导扩充到 9 页，按手机、平板和 PC 分别排版；主页、安全锁与 2FA 都有介绍，随时可在「设置 → 教程」回看。'
    }
  ];
}

function release1151Pages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-1-1-5-1',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '1.1.5.1：集中修复十二项用户反馈',
      desc: '本次更新集中完善鸿蒙 PC 画面、RDP 操控与缩放、RustDesk 工具栏和剪贴板、SSH 常用命令，以及键盘和退出保护。'
    },
    {
      id: 'release-flip-fallback-diagnostics',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '1. PC 画面翻转与诊断',
      desc: 'Moonlight 增加与 RustDesk 一致的手动画面翻转兜底；硬件解码诊断同步记录生产者矩阵、渲染矩阵、代际和应用后的变换，便于复现时直接收敛根因。'
    },
    {
      id: 'release-rdp-ephemeral-auth',
      symbol: $rawfile('icons/shield-check.svg'),
      title: '2. RDP 连接凭据与断线归因',
      desc: 'RDP 可选择每次连接时输入账户和密码，临时凭据退出后即清理；只有服务器 ErrorInfo 才归因为服务器错误，客户端或网络失败不再默认误报为 0x10。'
    },
    {
      id: 'release-rdp-pointer-mapping',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '3. 修正 RDP 全屏鼠标映射',
      desc: '统一画面布局、真实远端尺寸和输入坐标的代际校验，修复 PC 全屏模式下鼠标只能映射到左上角区域的问题。'
    },
    {
      id: 'release-rustdesk-toolbar',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '4. RustDesk 工具栏更直观',
      desc: '可继续选择的工具项会展开二级菜单，画质和编解码等状态不再只读；鼠标悬停按钮时会直接显示名称。'
    },
    {
      id: 'release-rustdesk-codec-telemetry',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '5. RustDesk 编解码选择与监控对齐',
      desc: '修复预鉴权连接遗漏编解码偏好的问题；选择 H.265 后会把请求完整传入协议协商，性能监控继续显示当前会话实际生效的编码与解码后端。'
    },
    {
      id: 'release-rdp-resolution-scaling',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '6. 优化 RDP 分辨率与缩放',
      desc: '重新对齐控制端窗口、远端桌面尺寸、动态布局和显示缩放，自动模式优先填满可用区域，并减少比例不匹配造成的大黑边。'
    },
    {
      id: 'release-dock-input-fence',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '7. Dock 最小化不再误触远端',
      desc: '鸿蒙 PC 窗口失焦、最小化和恢复期间会封锁并释放残留指针事务，避免点击 Dock 应用图标被转成远端右键。'
    },
    {
      id: 'release-ssh-common-commands',
      symbol: $rawfile('icons/command-line.svg'),
      title: '8. SSH 常用命令可编辑调用',
      desc: 'SSH“更多”中新增可维护的常用命令列表，可添加、修改和删除，并在终端中随时选择调用。'
    },
    {
      id: 'release-protected-exit',
      symbol: $rawfile('icons/shield-check.svg'),
      title: '9. 可关闭远程会话快捷退出',
      desc: '设置可要求只能通过明确按钮退出远程会话；启用后会保留顶栏或侧栏，避免误操作后失去安全退出入口。'
    },
    {
      id: 'release-rustdesk-clipboard',
      symbol: $rawfile('icons/command-line.svg'),
      title: '10. 修复 RustDesk 双向文本剪贴板',
      desc: '补全远端到本机的文本剪贴板接收、权限和防回环路径，本机与远端之间均可复制粘贴文本。'
    },
    {
      id: 'release-host-list-safe-area',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '11. 主机列表避让悬浮按钮',
      desc: '经典主机模式增加底部滚动安全区，主机较多时最后一张卡片也能滑出悬浮按钮覆盖范围。'
    },
    {
      id: 'release-harmony-shortcut-capture',
      symbol: $rawfile('icons/key.svg'),
      title: '12. 按设备屏蔽鸿蒙快捷键',
      desc: '键盘设置新增简化后的设备分类开关和图标，明确说明打开即屏蔽鸿蒙快捷键；PC 默认屏蔽，选择会持久化保存。'
    },
    {
      id: 'welcome-1-1-5-1',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '更新完成，等待实机验收',
      desc: '以上能力已完成代码修复与构建复核；不同设备、协议和远端系统的最终效果仍以你的统一实机验收为准。'
    }
  ];
}

function release115Pages(): ReleaseNotePage[] {
  const introduction: ReleaseNotePage[] = [
    {
      id: 'release-1-1-5',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '1.1.5：连接、显示与网络适配再升级',
      desc: '本次更新在五协议工作台现有能力上，继续完善会话画面控制、PC 显示适配、RustDesk 多显示器、连接恢复与脱敏诊断。'
    }
  ];
  const additions: ReleaseNotePage[] = [
    {
      id: 'release-session-view-controls',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '远程画面操作可按协议调整',
      desc: 'RDP、RustDesk、VNC 与 Moonlight 可分别保存双指缩放偏好，并从会话控制区恢复画面状态；选择项、隐藏项和恢复入口都按协议保持一致。'
    },
    {
      id: 'release-rustdesk-quality-displays',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: 'RustDesk 质量与多显示器更完整',
      desc: '会话可选择低延迟、均衡或最佳质量；HarmonyOS PC 的实验多画布模式最多同时查看两块远端显示器，异常时会安全回退到单画布。'
    },
    {
      id: 'release-rdp-adaptive-display',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: 'RDP 更好适配高 DPI 与多屏 PC',
      desc: 'PC 端会结合活动显示器密度、窗口尺寸和方向请求合适的远端画面；跨屏或服务端不支持动态调整时，会保留可用会话并采用兼容回退。'
    },
    {
      id: 'release-network-diagnostics',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '连接恢复与双栈诊断更清晰',
      desc: '网络切换会淘汰过期的连接和重连任务，Moonlight 添加入口不再被可选探测临时置灰；抓日志可按连接记录脱敏 IPv4/IPv6 地址族与作用域，不导出原始地址。'
    },
    {
      id: 'welcome-1-1-5',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '准备就绪，开始连接',
      desc: '五协议工作台会继续按真实运行能力开放入口；需要回看本次变化时，可随时打开“设置 → 教程 → 本版本更新日志”。'
    }
  ];
  return introduction.concat(release114FeaturePages()).concat(additions);
}

function release114FeaturePages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-secret-visibility',
      symbol: $rawfile('icons/shield-check.svg'),
      title: '保存的敏感信息由你决定是否显示',
      desc: '“数据与安全”新增本机显示策略，可按凭据类型隐藏已保存密码；修改主机其他信息时不会误清空原密码，应用锁定和高敏感凭据仍优先保持隐藏。'
    },
    {
      id: 'release-clipboard-activation',
      symbol: $rawfile('icons/command-line.svg'),
      title: '文本剪贴板连接后即可使用',
      desc: 'RDP、RustDesk 与 VNC 会在会话开始时正确激活系统剪贴板读取，无需先传输文件；仅接收模式、权限拒绝提示、断线重连与防回环行为继续保持。'
    },
    {
      id: 'release-app-clone',
      symbol: $rawfile('icons/folder-open.svg'),
      title: '支持系统应用分身',
      desc: '在支持该能力的 HarmonyOS 手机和平板上，可创建一个本地分身并独立保存主机、凭据、密钥和设置；分身默认不登录云账号、不参与云同步，也不启用自动剪贴板桥接。'
    },
    {
      id: 'release-rustdesk-mobile',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '控制手机时画面和触控更准确',
      desc: 'RustDesk 修正手机横竖屏切换、纹理方向、缩放和平移坐标；直接触控的点击、滑动、长按与双指手势更贴近手机语义，异常中断时也会主动释放残留输入。'
    },
    {
      id: 'release-session-ui-stability',
      symbol: $rawfile('icons/key.svg'),
      title: '键盘侧栏与会话界面更可靠',
      desc: '图形会话的贴边入口可统一打开或关闭键盘界面，新增 Delete 编辑键；自定义快捷键编辑器会适应横屏、分屏和 PC 窗口，手机沉浸栏与设置折叠区域也更稳定。'
    },
    {
      id: 'release-cloud-recovery',
      symbol: $rawfile('icons/cloud.svg'),
      title: '云服务异常不再阻断本地数据',
      desc: '登录后的权限竞争或历史数据迁移失败时，会优先保留当前账号的本地读取与保存能力，并在条件恢复后安全重试；删除、清空和离线修改不会被旧云数据静默复活。'
    },
    {
      id: 'release-rustdesk-desktop-flip',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: 'PC 端新增 RustDesk 桌面翻转',
      desc: 'HarmonyOS PC 控制电脑时，可从顶部工具栏分别切换画面与控制层的上下、左右翻转或一键复位；选择按主机保存在本机，重连、画中画和窗口恢复后继续生效。'
    },
    {
      id: 'release-wheel-direction',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '五种协议可分别设置滚轮方向',
      desc: '“显示与交互”现在可独立设置 RDP、RustDesk、SSH、VNC 与 Moonlight 的正常或反向滚动，并提供全部正常、全部反向操作；SFTP 文件列表不受影响。'
    }
  ];
}

function release114Pages(): ReleaseNotePage[] {
  const introduction: ReleaseNotePage[] = [
    {
      id: 'release-1-1-4',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '1.1.4：连接、输入与数据恢复更稳',
      desc: '在保留 1.1.3 全部五协议能力的基础上，集中完善敏感信息保护、剪贴板、会话操控、应用分身和云数据恢复。'
    }
  ];
  const conclusion: ReleaseNotePage[] = [
    {
      id: 'welcome-1-1-4',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '欢迎使用 1.1.4',
      desc: '本次更新延续五协议工作台，并把会话操控、敏感数据和异常恢复做得更稳。需要回看全部变化时，可随时打开“设置 → 教程 → 本版本更新日志”。'
    }
  ];
  return introduction.concat(release114FeaturePages()).concat(conclusion);
}

function release113Pages(): ReleaseNotePage[] {
  return [
    {
      id: 'release-1-1-3',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '1.1.3：五协议工作台持续优化',
      desc: '在 1.1.2 的五协议工作台基础上，继续优化会话操控、设备适配、安全校验和操作引导。'
    },
    {
      id: 'release-moonlight-workflow',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: 'Moonlight 加入主机工作台',
      desc: '可发现或手动添加 Sunshine 主机，完成身份核对与配对，再浏览应用目录并发起串流；主机详情、应用缓存与连接设置都归入统一入口。'
    },
    {
      id: 'release-moonlight-session',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '串流、输入与生命周期更完整',
      desc: 'Moonlight 会话接入画面、声音、键鼠、触控和控制器输入，并处理重连、画中画、前后台恢复以及“仅断开/结束主机应用”的不同退出语义。'
    },
    {
      id: 'release-ssh-workspace',
      symbol: $rawfile('icons/command-line.svg'),
      title: 'SSH 升级为多窗格工作台',
      desc: '标签页、侧栏、终端窗格、检查器和状态栏重新组织；宽屏可并行处理多会话，手机和窄窗口则保留清晰的单任务路径与稳定输入焦点。'
    },
    {
      id: 'release-ssh-productivity',
      symbol: $rawfile('icons/folder-open.svg'),
      title: 'SSH/SFTP 工具集中到手边',
      desc: '新增终端搜索、常用命令、广播输入、配置档案与快捷键；端口转发、SFTP 双栏和传输中心也统一呈现进度、重试与完整性结果。'
    },
    {
      id: 'release-session-keyboard',
      symbol: $rawfile('icons/key.svg'),
      title: '图形会话共用远程键盘',
      desc: 'RDP、RustDesk、VNC 与 Moonlight 共用贴边入口，可切换 Windows/macOS 键位、发送功能键与导航键，并保存常用组合键；手机横屏和输入法弹出时仍可触达。'
    },
    {
      id: 'release-device-layouts',
      symbol: $rawfile('icons/computer-desktop.svg'),
      title: '手机、Pad 与 PC 各得其所',
      desc: '手机优先触控和贴边控制，Pad 兼顾触控与键鼠，PC 使用独立会话窗口和多窗格工作区；弹窗、侧栏和控制面板会随可用窗口尺寸调整。'
    },
    {
      id: 'release-lan-discovery',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '局域网主机更容易找到',
      desc: 'RDP 与 RustDesk 可从局域网发现结果创建主机；保存时明确选择固定地址同步，或保留动态地址仅在本机自动刷新，避免 DHCP 变化污染云端记录。'
    },
    {
      id: 'release-security-preflight',
      symbol: $rawfile('icons/shield-check.svg'),
      title: '连接前校验路径更一致',
      desc: '主机锁、RDP 证书、VNC TLS/明文决策与凭据重试统一在进入会话前完成；一次性凭据不会重复询问，服务器身份发生变化时也不会静默沿用旧信任。'
    },
    {
      id: 'release-guidance',
      symbol: $rawfile('icons/cog-6-tooth.svg'),
      title: '引导只在真正需要时出现',
      desc: '首次教程按设备说明协议选择和安全连接；SSH、Moonlight 与远程触控提示默认各显示一次。需要反复查看时，可在“设置 → 教程”开启“始终显示引导”。'
    },
    {
      id: 'release-data-diagnostics',
      symbol: $rawfile('icons/cloud.svg'),
      title: '数据边界与排障更可靠',
      desc: 'Moonlight 主机删除不再依赖华为云空间在线：无账号、未开通云空间或断网时都会先安全保存到本机，云恢复后自动同步删除状态；配对信任仍只留在本机。'
    },
    {
      id: 'welcome-1-1-3',
      symbol: $rawfile('icons/globe-alt.svg'),
      title: '欢迎使用 1.1.3',
      desc: '现在可以从主机工作台体验五种协议。第一次尝试新能力时先按界面核对服务端、身份与网络条件；完整步骤可从“设置 → 教程 → 操作引导中心”随时查看。'
    }
  ];
}
