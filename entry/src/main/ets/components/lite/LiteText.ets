import { hostGroupTitle, HostGroupType } from '../../services/HostGroupCardPolicy';
import { protocolIcon, ProtocolIconKey } from '../../services/ProtocolIconPolicy';
import { LiteForm } from '../../services/lite/LiteModePolicy';
import { t } from '../../services/i18n/I18nService';

/** One connection type as 精简设置 lists it. */
export interface LiteTypeRow {
  id: string;
  hosts: number;
  isNew: boolean;
}

/** One shared page or Pro entry as 精简设置 lists it. */
export interface LiteModuleRow {
  id: string;
  title: string;
  detail: string;
  icon: Resource;
  pro: boolean;
  /** The types it serves; with none of them kept it has nothing to show. Empty: always useful. */
  needs: string[];
}

export function liteTypeName(type: string, revision: number): string {
  return revision < 0 ? '' : type === 'moonlight' ? 'Moonlight' : hostGroupTitle(type as HostGroupType);
}

export function liteTypeIcon(type: string): Resource { return protocolIcon(type as ProtocolIconKey); }

export function liteTypeDetail(type: string, revision: number): string {
  switch (type) {
    case 'rdp': return t('nav_hosts.hostprotocolpicker.b9c8d3', undefined, '连接 Windows 远程桌面', revision);
    case 'rustdesk': return t('nav_hosts.hostprotocolpicker.ec10e4', undefined, '中继、直连与局域网发现', revision);
    case 'ssh': return t('nav_hosts.hostprotocolpicker.5da24d', undefined, '密码或密钥登录服务器', revision);
    case 'vnc': return t('lite.type.vnc', undefined, 'Mac、Linux 和树莓派的屏幕共享', revision);
    case 'moonlight': return t('nav_hosts.hostprotocolpicker.9b43c7', undefined, '低延迟游戏与桌面串流', revision);
    default: return '';
  }
}

/** The home page a set of types gives, in a few words. `listed`: what the user may choose from. */
export function liteFormOf(listed: string[], kept: string[]): LiteForm | 'none' {
  if (kept.length === 0) { return 'none'; }
  if (listed.every((type: string): boolean => kept.indexOf(type) >= 0)) { return 'off'; }
  return kept.length === 1 ? 'single' : kept.length === 2 ? 'dual' : 'cards';
}

export function liteFormTitle(listed: string[], kept: string[], desktop: boolean, revision: number): string {
  switch (liteFormOf(listed, kept)) {
    case 'none': return t('lite.form.none', undefined, '还没选', revision);
    case 'off': return t('lite.form.off', undefined, '和现在一样', revision);
    case 'single': return t('lite.form.single', [{ key: 'type', value: liteTypeName(kept[0], revision) }], '{type} 专属首页', revision);
    case 'dual': return liteTypeName(kept[0], revision) + ' + ' + liteTypeName(kept[1], revision);
    default: return desktop ? t('lite.form.cards_pc', [{ key: 'count', value: kept.length.toString() }], '保留 {count} 种', revision) :
      t('lite.form.cards', [{ key: 'count', value: kept.length.toString() }], '{count} 张分类卡', revision);
  }
}

export function liteFormDetail(listed: string[], kept: string[], desktop: boolean, revision: number): string {
  switch (liteFormOf(listed, kept)) {
    case 'none': return t('lite.form.none_detail', undefined, '至少选一种连接类型', revision);
    case 'off': return t('lite.form.off_detail', undefined, '全部保留，不改变任何界面', revision);
    case 'single': return t('lite.form.single_detail', undefined, '打开应用就是它，没有分类这一层', revision);
    case 'dual': return desktop ? t('lite.form.dual_detail_pc', undefined, '侧栏只剩这两项，各开各的页', revision) :
      t('lite.form.dual_detail', undefined, '底栏前两个按钮就是它们，各开各的页', revision);
    default: return desktop ? t('lite.form.cards_detail_pc', undefined, '侧栏只列这几项', revision) :
      t('lite.form.cards_detail', undefined, '首页按类型分成卡片，只出现保留的', revision);
  }
}

/** When a host was last used, for the 「继续上次」 card. */
export function liteWhen(at: number, revision: number, now: number = Date.now()): string {
  if (!(at > 0)) { return ''; }
  const date: Date = new Date(at);
  const today: Date = new Date(now);
  const two = (value: number): string => value < 10 ? '0' + value.toString() : value.toString();
  const time: string = two(date.getHours()) + ':' + two(date.getMinutes());
  const day = (value: Date): number => new Date(value.getFullYear(), value.getMonth(), value.getDate()).getTime();
  const days: number = Math.round((day(today) - day(date)) / 86400000);
  if (days === 0) { return t('lite.when.today', [{ key: 'time', value: time }], '今天 {time}', revision); }
  if (days === 1) { return t('lite.when.yesterday', [{ key: 'time', value: time }], '昨天 {time}', revision); }
  const full: string = date.getFullYear().toString() + '-' + two(date.getMonth() + 1) + '-' + two(date.getDate());
  return date.getFullYear() === today.getFullYear() ? full.substring(5) : full;
}
