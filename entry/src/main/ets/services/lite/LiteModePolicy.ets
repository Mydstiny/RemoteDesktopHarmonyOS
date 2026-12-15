/**
 * 精简设置 (plan 2026-12-11): which connection types stay on this device's UI, and what the home page looks like.
 * Pure: no @kit, storage or entitlement reads, so host tests run the shipping code.
 *
 *  - Home layout follows the saved choice.
 *  - Hiding is UI only. Records, sync, backups and running sessions are untouched.
 */

export type LiteForm = 'off' | 'single' | 'dual' | 'cards';

export interface LiteState {
  /** The user applied a choice that leaves some type out. Off: every page is as it was without 精简设置. */
  active: boolean;
  /** Free types left out. */
  hiddenTypes: string[];
  /** Shared pages left out: 'vault' (SSH 密钥 / 2FA) and 'relay' (中继服务器). */
  hiddenModules: string[];
  /** The types offered when the choice was applied; a type that appears later stays out until the user answers. */
  seenTypes: string[];
}

export const LITE_TYPES: string[] = ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'];
export const LITE_FREE_TYPES: string[] = ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'];
export const LITE_MODULE_VAULT: string = 'vault';
export const LITE_MODULE_RELAY: string = 'relay';
/** The one version whose update invites the user to choose; later versions only mention it in the introduction. */
export const LITE_INVITE_VERSION: string = '1.3.4';

/** AppStorage: the introduction simplified the home page; the home page says once where to change it. */
export const LITE_GUIDE_NOTICE_KEY: string = 'liteGuideNotice';

export function emptyLiteState(): LiteState {
  return { active: false, hiddenTypes: [], hiddenModules: [], seenTypes: [] };
}

export function isLiteFreeType(type: string): boolean { return LITE_FREE_TYPES.indexOf(type) >= 0; }

function cleanList(raw: Object | undefined, allowed: string[]): string[] {
  if (!Array.isArray(raw)) { return []; }
  const values: Object[] = raw as Object[];
  return allowed.filter((id: string): boolean => values.some((value: Object): boolean => value === id));
}

/** Reads the stored choice; anything unreadable is "nothing hidden". */
export function parseLiteState(raw: string): LiteState {
  const state: LiteState = emptyLiteState();
  try {
    const value: Object | null = JSON.parse(raw) as Object | null;
    if (value === null || typeof value !== 'object' || Array.isArray(value)) { return state; }
    const record: Record<string, Object> = value as Record<string, Object>;
    state.active = record['active'] === true;
    state.hiddenTypes = cleanList(record['hiddenTypes'], LITE_FREE_TYPES);
    state.hiddenModules = cleanList(record['hiddenModules'], [LITE_MODULE_VAULT, LITE_MODULE_RELAY]);
    state.seenTypes = cleanList(record['seenTypes'], LITE_TYPES);
  } catch (_error) {
    return emptyLiteState();
  }
  return state;
}

/** Stored protocols in display order. */
export function keptLiteTypes(state: LiteState, supported: string[]): string[] {
  const known: string[] = LITE_TYPES.filter((type: string): boolean => supported.indexOf(type) >= 0);
  if (!state.active) { return known; }
  const kept: string[] = known.filter((type: string): boolean => {
    if (state.seenTypes.indexOf(type) < 0) { return false; }
    return state.hiddenTypes.indexOf(type) < 0;
  });
  // A build or device that supports none of the kept types must not show an empty home page.
  return kept.length > 0 ? kept : known;
}

export function liteForm(state: LiteState, kept: string[], supported: string[]): LiteForm {
  if (!state.active || kept.length === 0) { return 'off'; }
  if (kept.length === LITE_TYPES.filter((type: string): boolean => supported.indexOf(type) >= 0).length) { return 'off'; }
  return kept.length === 1 ? 'single' : kept.length === 2 ? 'dual' : 'cards';
}

/** The state to store for a choice made on a page that listed `listed`. */
export function appliedLiteState(previous: LiteState, listed: string[], kept: string[],
  hiddenModules: string[]): LiteState {
  const left: string[] = listed.filter((type: string): boolean => kept.indexOf(type) < 0);
  const active: boolean = left.length > 0;
  return {
    active: active,
    hiddenTypes: left.filter((type: string): boolean => isLiteFreeType(type)),
    hiddenModules: cleanList(hiddenModules, [LITE_MODULE_VAULT, LITE_MODULE_RELAY]),
    // A type seen before and not listed now keeps its place.
    seenTypes: active ? LITE_TYPES.filter((type: string): boolean =>
      listed.indexOf(type) >= 0 || (previous.active && previous.seenTypes.indexOf(type) >= 0)) : []
  };
}

/** What to tick for someone who has used the app: the types they have hosts for, or everything when there are none. */
export function suggestedLiteTypes(listed: string[], hostCounts: Map<string, number>): string[] {
  const used: string[] = listed.filter((type: string): boolean => (hostCounts.get(type) ?? 0) > 0);
  return used.length > 0 ? used : listed.slice();
}

/** Hosts the choice takes off the screen. `tunnel` counts SSH-over-RustDesk hosts, which need both types. */
export function hiddenLiteHosts(listed: string[], kept: string[], hostCounts: Map<string, number>, tunnel: number): number {
  let count: number = 0;
  listed.forEach((type: string): void => {
    if (kept.indexOf(type) < 0) { count += hostCounts.get(type) ?? 0; }
  });
  return kept.indexOf('ssh') >= 0 && kept.indexOf('rustdesk') >= 0 ? count : count + tunnel;
}

/** 中继服务器 serves RustDesk relays and VNC gateways; without either there is nothing for it to hold. */
export function liteRelayUseful(kept: string[]): boolean {
  return kept.indexOf('rustdesk') >= 0 || kept.indexOf('vnc') >= 0;
}

/** Which of the two protocol pages a kept type opens on: 0 the first, 1 the second, -1 neither. */
export function litePageTypes(kept: string[], form: LiteForm): string[] {
  if (form !== 'single' && form !== 'dual') { return []; }
  return kept.filter((type: string): boolean => type !== 'ai');
}

/** 首次引导「帮我选」: what people want to reach, and the protocol that does it. */
export interface LiteGoal {
  id: string;
  types: string[];
}

export const LITE_GOALS: LiteGoal[] = [
  { id: 'windows', types: ['rdp'] },
  { id: 'away', types: ['rustdesk'] },
  { id: 'mac', types: ['vnc'] },
  { id: 'linux', types: ['vnc'] },
  { id: 'server', types: ['ssh'] },
  { id: 'game', types: ['moonlight'] }
];

export function liteTypesForGoals(goals: string[]): string[] {
  return LITE_FREE_TYPES.filter((type: string): boolean => LITE_GOALS.some((goal: LiteGoal): boolean =>
    goals.indexOf(goal.id) >= 0 && goal.types.indexOf(type) >= 0));
}

/** An update to LITE_INVITE_VERSION registers the one-time invitation; a first install never does. */
export function shouldRegisterLiteInvite(finishedReleaseNotes: boolean, version: string, alreadyActive: boolean): boolean {
  return finishedReleaseNotes && version === LITE_INVITE_VERSION && !alreadyActive;
}

export interface LiteInviteMoment {
  /** The stored registration: the version it was made for, '' for none. */
  registered: string;
  currentVersion: string;
  active: boolean;
  /** Cold start has settled and the launch veil is gone. */
  settled: boolean;
  hostsLoaded: boolean;
  /** On the host list, in the foreground. */
  onHome: boolean;
  /** Another sheet, dialog, session or pending purchase has the user. */
  busy: boolean;
}

/** 'show' now, 'drop' the registration, or 'wait' for a better moment. */
export function liteInviteDecision(moment: LiteInviteMoment): string {
  if (moment.registered.length === 0) { return 'drop'; }
  if (moment.registered !== moment.currentVersion || moment.active) { return 'drop'; }
  return moment.settled && moment.hostsLoaded && moment.onHome && !moment.busy ? 'show' : 'wait';
}
