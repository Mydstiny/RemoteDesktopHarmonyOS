import { t } from './i18n/I18nService';
/**
 * Cross-connection UDP circuit breaker for one RDP host and route. Pure rules, no storage: the store and the
 * page feed events in and read the verdict.
 *
 * A UDP tunnel that breaks after it was ready costs a full reconnect (a migrated channel cannot move back to TCP),
 * and a route that never gets a tunnel up wastes the setup wait on every connection. Two ready-then-lost events or
 * three failed setups pause UDP for this host. Once a pause has run, a single further failure pauses it again for
 * longer: 24 hours, 72 hours, then 7 days. UDP that carried business bytes for 10 minutes, or the user pressing
 * 重新尝试, clears the record.
 */

export type RdpUdpBreakerEvent = 'ready_lost' | 'setup_failed' | 'healthy' | 'manual_retry';

export const RDP_UDP_BREAKER_READY_LOST_LIMIT: number = 2;
export const RDP_UDP_BREAKER_SETUP_FAILED_LIMIT: number = 3;
export const RDP_UDP_BREAKER_HOUR_MS: number = 3600 * 1000;
export const RDP_UDP_BREAKER_PAUSE_HOURS: number[] = [24, 72, 168];
/** UDP with business bytes for this long counts as healthy and clears the record. */
export const RDP_UDP_BREAKER_HEALTHY_MS: number = 10 * 60 * 1000;

export interface RdpUdpBreakerRecord {
  readyLost: number;
  setupFailed: number;
  /** 0 never paused, 1..3 the pause step already used. */
  level: number;
  /** Epoch ms; 0 when not paused. */
  pausedUntil: number;
}

export interface RdpUdpBreakerOutcome {
  record: RdpUdpBreakerRecord;
  /** This event started a new pause. */
  triggered: boolean;
  pauseHours: number;
  /** The event emptied a record that held something. */
  cleared: boolean;
}

export function emptyRdpUdpBreakerRecord(): RdpUdpBreakerRecord {
  return { readyLost: 0, setupFailed: 0, level: 0, pausedUntil: 0 };
}

function recordIsEmpty(record: RdpUdpBreakerRecord): boolean {
  return record.readyLost === 0 && record.setupFailed === 0 && record.level === 0 && record.pausedUntil === 0;
}

function copyRecord(record: RdpUdpBreakerRecord): RdpUdpBreakerRecord {
  return { readyLost: record.readyLost, setupFailed: record.setupFailed, level: record.level,
    pausedUntil: record.pausedUntil };
}

/** The longest pause there is, 7 days. A stored end further away than this cannot have been set by a pause. */
export const RDP_UDP_BREAKER_MAX_PAUSE_MS: number =
  RDP_UDP_BREAKER_PAUSE_HOURS[RDP_UDP_BREAKER_PAUSE_HOURS.length - 1] * RDP_UDP_BREAKER_HOUR_MS;

/**
 * The end of a pause is an absolute time, so a clock that was moved into the future while a pause started leaves an
 * end far beyond any real pause once the clock is back. Such an end is treated as expired, not as a pause that runs
 * for months.
 */
function pausedUntilIsPlausible(pausedUntil: number, now: number): boolean {
  return pausedUntil - now <= RDP_UDP_BREAKER_MAX_PAUSE_MS;
}

/** End of the current pause (epoch ms), or 0 when UDP may be tried. */
export function rdpUdpBreakerPausedUntil(record: RdpUdpBreakerRecord, now: number): number {
  return record.pausedUntil > now && pausedUntilIsPlausible(record.pausedUntil, now) ? record.pausedUntil : 0;
}

export function rdpUdpBreakerPauseHours(level: number): number {
  if (!Number.isSafeInteger(level) || level < 1) { return 0; }
  return RDP_UDP_BREAKER_PAUSE_HOURS[Math.min(level, RDP_UDP_BREAKER_PAUSE_HOURS.length) - 1];
}

/**
 * Applies one event. Failures while a pause is running are ignored (UDP was not attempted, so they cannot be real);
 * healthy and manual_retry always clear.
 */
export function applyRdpUdpBreakerEvent(current: RdpUdpBreakerRecord, event: RdpUdpBreakerEvent,
  now: number): RdpUdpBreakerOutcome {
  if (event === 'healthy' || event === 'manual_retry') {
    return { record: emptyRdpUdpBreakerRecord(), triggered: false, pauseHours: 0, cleared: !recordIsEmpty(current) };
  }
  const record: RdpUdpBreakerRecord = copyRecord(current);
  if (rdpUdpBreakerPausedUntil(record, now) > 0) {
    return { record, triggered: false, pauseHours: 0, cleared: false };
  }
  // An end that is further away than any pause can be does not start one, and is not kept either.
  if (record.pausedUntil > now) { record.pausedUntil = 0; }
  if (event === 'ready_lost') { record.readyLost++; } else { record.setupFailed++; }
  // After a pause has run, one more failure of either kind is enough.
  const limitReached: boolean = record.level > 0 ||
    record.readyLost >= RDP_UDP_BREAKER_READY_LOST_LIMIT ||
    record.setupFailed >= RDP_UDP_BREAKER_SETUP_FAILED_LIMIT;
  if (!limitReached) {
    return { record, triggered: false, pauseHours: 0, cleared: false };
  }
  record.level = Math.min(record.level + 1, RDP_UDP_BREAKER_PAUSE_HOURS.length);
  record.readyLost = 0;
  record.setupFailed = 0;
  const hours: number = rdpUdpBreakerPauseHours(record.level);
  record.pausedUntil = now + hours * RDP_UDP_BREAKER_HOUR_MS;
  return { record, triggered: true, pauseHours: hours, cleared: false };
}

function validCount(value: number): boolean {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0;
}

/** Strict: exactly the four fields, small counters, a known level. Anything else reads as no record. */
export function parseRdpUdpBreakerRecord(text: string): RdpUdpBreakerRecord | null {
  let parsed: Object;
  try { parsed = JSON.parse(text) as Object; } catch (_error) { return null; }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) { return null; }
  const keys: string[] = Object.keys(parsed);
  const fields: string[] = ['readyLost', 'setupFailed', 'level', 'pausedUntil'];
  if (keys.length !== fields.length || !keys.every((key: string): boolean => fields.indexOf(key) >= 0)) { return null; }
  const candidate: RdpUdpBreakerRecord = parsed as RdpUdpBreakerRecord;
  if (!validCount(candidate.readyLost) || !validCount(candidate.setupFailed) || !validCount(candidate.level) ||
    !validCount(candidate.pausedUntil)) { return null; }
  if (candidate.readyLost > 1000 || candidate.setupFailed > 1000 ||
    candidate.level > RDP_UDP_BREAKER_PAUSE_HOURS.length) { return null; }
  return copyRecord(candidate);
}

export function serializeRdpUdpBreakerRecord(record: RdpUdpBreakerRecord): string {
  return '{"readyLost":' + record.readyLost.toString() + ',"setupFailed":' + record.setupFailed.toString() +
    ',"level":' + record.level.toString() + ',"pausedUntil":' + record.pausedUntil.toString() + '}';
}

function two(value: number): string {
  return value < 10 ? '0' + value.toString() : value.toString();
}

/** MM-DD HH:mm in local time. */
export function rdpUdpBreakerUntilLabel(pausedUntil: number): string {
  const date: Date = new Date(pausedUntil);
  return two(date.getMonth() + 1) + '-' + two(date.getDate()) + ' ' + two(date.getHours()) + ':' +
    two(date.getMinutes());
}

export function rdpUdpBreakerPauseLabel(hours: number): string {
  return hours >= 168 ? t('rdp.rdpudpbreakerpolicy.e45a81', undefined, '7 天') : hours.toString() + t('rdp.rdpudpbreakerpolicy.8d383e', undefined, ' 小时');
}

/** The toast shown when a pause starts. */
export function rdpUdpBreakerTriggeredMessage(hours: number): string {
  return t('rdp.rdpudpbreakerpolicy.6e7fc0', undefined, '这台主机的 UDP 多次中断，已暂停 ') + rdpUdpBreakerPauseLabel(hours) + t('rdp.rdpudpbreakerpolicy.120a30', undefined, '，可在连接设置中重新尝试');
}
