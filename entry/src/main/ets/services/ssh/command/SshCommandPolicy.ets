import { t } from '../../i18n/I18nService';
/** Pure command-registry and ranking policy for the SSH workbench. */

export type SshCommandCategory = 'host' | 'session' | 'action';

export type SshCommandDanger = 'none' | 'confirm' | 'danger';

export type SshCommandActionKind =
  | 'open_host'
  | 'activate_session'
  | 'new_session'
  | 'open_terminal_search'
  | 'open_terminal_profile'
  | 'open_productivity'
  | 'open_sftp'
  | 'open_transfer_center'
  | 'open_forwarding'
  | 'close_active_tab'
  | 'toggle_active_tab_pin'
  | 'show_all_tabs'
  | 'run_shortcut';

export interface SshCommandDescriptor {
  id: string;
  title: string;
  subtitle: string;
  keywords: Array<string>;
  category: SshCommandCategory;
  danger: SshCommandDanger;
  enabled: boolean;
  action: SshCommandActionKind;
  targetId: string;
  shortcut: string;
}

export interface SshCommandHostRef {
  hostId: string;
  label: string;
  opened: boolean;
  available: boolean;
}

export interface SshCommandSessionRef {
  tabId: string;
  hostId: string;
  label: string;
  stateLabel: string;
  active: boolean;
  pinned: boolean;
}

/** A keyboard action the palette can also run. */
export interface SshCommandShortcutRef {
  actionId: string;
  title: string;
  groupTitle: string;
  available: boolean;
}

export interface SshCommandCapabilities {
  searchAvailable: boolean;
  profileAvailable: boolean;
  sftpAvailable: boolean;
  transferCenterAvailable: boolean;
  forwardingAvailable: boolean;
  productivityAvailable?: boolean;
  closeAvailable: boolean;
  activePinned: boolean;
}

export interface SshCommandExecutionFence {
  pageGeneration: number;
  bindingGeneration: number;
  hostId: string;
  sessionGeneration: number;
  workbenchEnabled: boolean;
  modalActive: boolean;
}

interface RankedSshCommand {
  command: SshCommandDescriptor;
  score: number;
  sourceIndex: number;
}

/** The floating command palette's enter and exit; a chosen action runs after the exit. */
export const SSH_COMMAND_PALETTE_MOTION_MS: number = 200;

const SSH_COMMAND_QUERY_MAX_CHARS: number = 256;
const SSH_COMMAND_RESULT_MAX: number = 120;

function normalizedText(value: string): string {
  return value.trim().toLowerCase();
}

function commandIdToken(value: string): string {
  const normalized: string = value.trim();
  if (normalized.length <= 64) { return normalized; }
  let hash: number = 2166136261;
  for (let index: number = 0; index < normalized.length; index++) {
    hash ^= normalized.charCodeAt(index);
    hash = Math.imul(hash, 16777619) >>> 0;
  }
  return normalized.slice(0, 40) + '-' + hash.toString(16);
}

function textScore(text: string, token: string, exact: number, prefix: number,
  wordPrefix: number, contains: number): number {
  if (text.length === 0 || token.length === 0) { return -1; }
  if (text === token) { return exact; }
  if (text.startsWith(token)) { return prefix; }
  const words: Array<string> = text.split(/\s+/);
  for (let index: number = 0; index < words.length; index++) {
    if (words[index].startsWith(token)) { return wordPrefix; }
  }
  if (text.indexOf(token) >= 0) { return contains; }
  return -1;
}

function tokenScore(command: SshCommandDescriptor, token: string): number {
  let best: number = textScore(normalizedText(command.title), token, 1200, 900, 820, 650);
  const idScore: number = textScore(normalizedText(command.id), token, 1100, 760, 680, 520);
  if (idScore > best) { best = idScore; }
  for (let index: number = 0; index < command.keywords.length; index++) {
    const keywordScore: number = textScore(
      normalizedText(command.keywords[index]), token, 760, 620, 560, 420);
    if (keywordScore > best) { best = keywordScore; }
  }
  const subtitleScore: number = textScore(
    normalizedText(command.subtitle), token, 360, 300, 260, 180);
  if (subtitleScore > best) { best = subtitleScore; }
  return best;
}

function actionCommand(id: string, title: string, subtitle: string, keywords: Array<string>,
  action: SshCommandActionKind, enabled: boolean, shortcut: string = '',
  danger: SshCommandDanger = 'none'): SshCommandDescriptor {
  return {
    id,
    title,
    subtitle,
    keywords,
    category: 'action',
    danger,
    enabled,
    action,
    targetId: '',
    shortcut
  };
}

/**
 * Build the only command list consumed by the Palette. Components must never
 * infer actions from labels or assemble an alternative registry.
 */
export function buildSshCommandRegistry(hosts: Array<SshCommandHostRef>,
  sessions: Array<SshCommandSessionRef>, capabilities: SshCommandCapabilities,
  shortcutLabel: (actionId: string) => string = (_actionId: string): string => '',
  shortcutActions: Array<SshCommandShortcutRef> = []): Array<SshCommandDescriptor> {
  const commands: Array<SshCommandDescriptor> = [];
  commands.push(actionCommand('ssh.action.new-session', t('ssh.sshworkspacesidebar.4d48ff', undefined, '新建 SSH 会话'),
    t('ssh.sshcommandpolicy.c83f50', undefined, '选择已保存主机并开始连接'), ['new', 'session', 'host', t('ssh.sshcommandpolicy.7328de', undefined, '连接'), t('ssh.sshcommandpalette.2e8a0c', undefined, '主机')],
    'new_session', hosts.length > 0, shortcutLabel('tab.new')));
  commands.push(actionCommand('ssh.action.search', t('ssh.sshcommandpolicy.f9097f', undefined, '搜索当前终端'),
    t('ssh.sshcommandpolicy.e244da', undefined, '在当前会话的输出中查找'), ['find', 'search', 'terminal', t('ssh.sshcommandpolicy.6cb005', undefined, '查找')],
    'open_terminal_search', capabilities.searchAvailable, shortcutLabel('search.open')));
  commands.push(actionCommand('ssh.action.profile', t('ssh.sshterminalprofilesheet.49f7ad', undefined, '终端配置'),
    t('ssh.sshcommandpolicy.9bf319', undefined, '选择配色、字体和终端行为'), ['profile', 'theme', 'font', t('ssh.sshsessioninspector.09b58a', undefined, '外观'), t('ssh.sshterminalprofilesheet.b50d4d', undefined, '字体')],
    'open_terminal_profile', capabilities.profileAvailable, shortcutLabel('view.appearance')));
  commands.push(actionCommand('ssh.action.productivity', t('ssh.sshcommandpolicy.777381', undefined, '常用命令与历史'),
    t('ssh.sshcommandpolicy.501627', undefined, '管理常用命令、历史和 Shell 集成'),
    ['snippet', 'history', 'completion', 'productivity', t('ssh.sshcommandpolicy.70a119', undefined, '片段'), t('ssh.sshcommandpolicy.be78b2', undefined, '历史'), t('ssh.sshcommandpolicy.fd8a1c', undefined, '补全')],
    'open_productivity', capabilities.productivityAvailable === true, shortcutLabel('tools.snippets')));
  commands.push(actionCommand('ssh.action.sftp', t('ssh.sshcommandpolicy.644b91', undefined, '打开 SFTP'),
    t('ssh.sshcommandpolicy.421887', undefined, '在当前 SSH 会话中浏览和传输文件'), ['file', 'transfer', 'sftp', t('ssh.sshcommandpolicy.49deaf', undefined, '文件'), t('ssh.sshcommandpolicy.14b6b3', undefined, '传输')],
    'open_sftp', capabilities.sftpAvailable, shortcutLabel('tools.sftp')));
  commands.push(actionCommand('ssh.action.transfer-center', t('ssh.sshtransfercenter.ba12ec', undefined, '传输中心'),
    t('ssh.sshcommandpolicy.853ea3', undefined, '查看所有主机的上传、下载和待处理任务'),
    ['transfer', 'tasks', 'queue', t('ssh.sshcommandpolicy.14b6b3', undefined, '传输'), t('ssh.sshcommandpolicy.3172b3', undefined, '任务'), t('ssh.sshcommandpolicy.cd3541', undefined, '队列')],
    'open_transfer_center', capabilities.transferCenterAvailable, shortcutLabel('tools.transfers')));
  commands.push(actionCommand('ssh.action.forwarding', t('ssh.sshcommandpolicy.d62b07', undefined, '端口转发'),
    t('ssh.sshcommandpolicy.966b6a', undefined, '管理本地、远端和动态端口转发'), ['forward', 'tunnel', 'proxy', t('ssh.sshcommandpolicy.0d5a8a', undefined, '转发'), t('ssh.sshterminal.96bfff', undefined, '隧道')],
    'open_forwarding', capabilities.forwardingAvailable, shortcutLabel('tools.forwarding')));
  commands.push(actionCommand('ssh.action.pin-tab',
    capabilities.activePinned ? t('ssh.sshcommandpolicy.b8e691', undefined, '取消固定当前标签') : t('ssh.sshcommandpolicy.bc77b0', undefined, '固定当前标签'),
    t('ssh.sshcommandpolicy.ecce1b', undefined, '固定标签始终排列在普通标签之前'), ['pin', 'tab', t('ssh.sshcommandpolicy.f34fcf', undefined, '固定'), t('ssh.sshsessioninspector.ae0a7a', undefined, '标签')],
    'toggle_active_tab_pin', capabilities.closeAvailable));
  commands.push(actionCommand('ssh.action.all-tabs', t('ssh.sshcommandpolicy.cecfba', undefined, '所有 SSH 标签'),
    t('ssh.sshcommandpolicy.66739d', undefined, '打开会话列表并快速切换'), ['tabs', 'sessions', 'overflow', t('ssh.sshsessioninspector.ae0a7a', undefined, '标签'), t('ssh.sshcommandpalette.836ffe', undefined, '会话')],
    'show_all_tabs', sessions.length > 0));
  commands.push(actionCommand('ssh.action.close-tab', t('ssh.sshcommandpolicy.403aea', undefined, '断开并关闭当前标签'),
    t('ssh.sshcommandpolicy.b6735c', undefined, '关闭当前连接；后台传输会保留可恢复记录'), ['close', 'disconnect', 'tab', t('ssh.sshconnectionpreflightsheet.6c14bd', undefined, '关闭'), t('ssh.sshterminal.28fb7c', undefined, '断开')],
    'close_active_tab', capabilities.closeAvailable, shortcutLabel('tab.close'), 'confirm'));

  for (let index: number = 0; index < shortcutActions.length; index++) {
    const action: SshCommandShortcutRef = shortcutActions[index];
    commands.push({
      id: 'ssh.shortcut.' + action.actionId, title: action.title, subtitle: action.groupTitle,
      keywords: [action.actionId, action.groupTitle], category: 'action', danger: 'none', enabled: action.available,
      action: 'run_shortcut', targetId: action.actionId, shortcut: shortcutLabel(action.actionId)
    });
  }

  for (let index: number = 0; index < sessions.length; index++) {
    const session: SshCommandSessionRef = sessions[index];
    const tabToken: string = commandIdToken(session.tabId);
    commands.push({
      id: 'ssh.session.activate.' + tabToken,
      title: session.label.length > 0 ? session.label : t('ssh.sshbroadcastsheet.01ce93', undefined, 'SSH 会话'),
      subtitle: (session.pinned ? t('ssh.sshcommandpolicy.e348ed', undefined, '已固定 · ') : '') + session.stateLabel +
        (session.active ? t('ssh.sshcommandpolicy.19276d', undefined, ' · 当前标签') : ''),
      keywords: ['session', 'tab', 'activate', t('ssh.sshcommandpalette.836ffe', undefined, '会话'), t('ssh.sshsessioninspector.ae0a7a', undefined, '标签'), session.hostId],
      category: 'session',
      danger: 'none',
      enabled: !session.active,
      action: 'activate_session',
      targetId: session.hostId,
      shortcut: index < 9 ? 'Ctrl+Alt+' + (index + 1).toString() : ''
    });
  }

  for (let index: number = 0; index < hosts.length; index++) {
    const host: SshCommandHostRef = hosts[index];
    const hostToken: string = commandIdToken(host.hostId);
    commands.push({
      id: 'ssh.host.open.' + hostToken,
      title: host.label.length > 0 ? host.label : t('ssh.sshcommandpolicy.7e7230', undefined, 'SSH 主机'),
      subtitle: host.opened ? t('ssh.sshcommandpolicy.5a5f5f', undefined, '标签已打开，可直接切换') : t('ssh.sshcommandpolicy.663e32', undefined, '已保存的 SSH 主机'),
      keywords: ['host', 'connect', 'open', t('ssh.sshcommandpalette.2e8a0c', undefined, '主机'), t('ssh.sshcommandpolicy.7328de', undefined, '连接'), host.hostId],
      category: 'host',
      danger: 'none',
      enabled: host.available,
      action: 'open_host',
      targetId: host.hostId,
      shortcut: ''
    });
  }
  return commands;
}

export function rankSshCommands(commands: Array<SshCommandDescriptor>, query: string,
  limit: number = 40): Array<SshCommandDescriptor> {
  const boundedLimit: number = Math.min(SSH_COMMAND_RESULT_MAX,
    Math.max(1, Number.isFinite(limit) ? Math.floor(limit) : 40));
  const normalizedQuery: string = normalizedText(query.slice(0, SSH_COMMAND_QUERY_MAX_CHARS));
  const tokens: Array<string> = normalizedQuery.length === 0 ? [] : normalizedQuery.split(/\s+/);
  const ranked: Array<RankedSshCommand> = [];
  for (let index: number = 0; index < commands.length; index++) {
    const command: SshCommandDescriptor = commands[index];
    let score: number = command.enabled ? 10 : 0;
    let matched: boolean = true;
    for (let tokenIndex: number = 0; tokenIndex < tokens.length; tokenIndex++) {
      const value: number = tokenScore(command, tokens[tokenIndex]);
      if (value < 0) {
        matched = false;
        break;
      }
      score += value;
    }
    if (matched) { ranked.push({ command, score, sourceIndex: index }); }
  }
  ranked.sort((left: RankedSshCommand, right: RankedSshCommand): number => {
    if (left.score !== right.score) { return right.score - left.score; }
    if (left.sourceIndex !== right.sourceIndex) { return left.sourceIndex - right.sourceIndex; }
    if (left.command.id < right.command.id) { return -1; }
    if (left.command.id > right.command.id) { return 1; }
    return 0;
  });
  const result: Array<SshCommandDescriptor> = [];
  for (let index: number = 0; index < ranked.length && result.length < boundedLimit; index++) {
    result.push(ranked[index].command);
  }
  return result;
}

export function findSshCommand(commands: Array<SshCommandDescriptor>,
  commandId: string): SshCommandDescriptor | null {
  const normalizedId: string = commandId.trim();
  if (normalizedId.length === 0) { return null; }
  for (let index: number = 0; index < commands.length; index++) {
    if (commands[index].id === normalizedId) { return commands[index]; }
  }
  return null;
}

export function canExecuteSshCommand(command: SshCommandDescriptor | null): boolean {
  return command !== null && command.id.trim().length > 0 && command.enabled;
}

/** A queued Sheet action may execute only against the exact owner that selected it. */
export function matchesSshCommandExecutionFence(expected: SshCommandExecutionFence,
  current: SshCommandExecutionFence): boolean {
  return expected.workbenchEnabled && current.workbenchEnabled && !current.modalActive &&
    expected.pageGeneration === current.pageGeneration &&
    expected.bindingGeneration === current.bindingGeneration &&
    expected.hostId.trim().length > 0 && expected.hostId === current.hostId &&
    expected.sessionGeneration === current.sessionGeneration;
}
