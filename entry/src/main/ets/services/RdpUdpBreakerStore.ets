import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { RemoteHost } from '../model/RemoteHost';
import { rdpUdpScopedKey } from './RdpTransportPreference';
import {
  RdpUdpBreakerEvent,
  RdpUdpBreakerOutcome,
  RdpUdpBreakerRecord,
  applyRdpUdpBreakerEvent,
  emptyRdpUdpBreakerRecord,
  parseRdpUdpBreakerRecord,
  rdpUdpBreakerPausedUntil,
  serializeRdpUdpBreakerRecord
} from './RdpUdpBreakerPolicy';

const BREAKER_KEY_PREFIX: string = 'rdpUdpBreaker.v2:';

/** Hosts whose next connection must use TCP once (a tunnel just broke); memory only, gone with the process. */
const tcpOnceHosts: Set<string> = new Set<string>();

function tcpOnceKey(owner: string, host: RemoteHost): string {
  return owner.trim() === '' || host.id.trim() === '' ? '' : owner + '\u0000' + host.id;
}

/**
 * The breaker record of one RDP host and route: counters and a pause time only, on this device, never synced.
 * A changed route or a deleted host takes the record with it.
 */
export class RdpUdpBreakerStore {
  private static key(owner: string, host: RemoteHost): string {
    return rdpUdpScopedKey(BREAKER_KEY_PREFIX, owner, host);
  }

  static read(context: common.Context, owner: string, host: RemoteHost): RdpUdpBreakerRecord {
    const key: string = RdpUdpBreakerStore.key(owner, host);
    if (key === '') { return emptyRdpUdpBreakerRecord(); }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const value = store.getSync(key, '');
      if (typeof value !== 'string' || value === '') { return emptyRdpUdpBreakerRecord(); }
      const record: RdpUdpBreakerRecord | null = parseRdpUdpBreakerRecord(value);
      return record === null ? emptyRdpUdpBreakerRecord() : record;
    } catch (_error) { return emptyRdpUdpBreakerRecord(); }
  }

  /** End of the current pause (epoch ms), 0 when UDP may be tried. */
  static pausedUntil(context: common.Context, owner: string, host: RemoteHost, now: number): number {
    return rdpUdpBreakerPausedUntil(RdpUdpBreakerStore.read(context, owner, host), now);
  }

  /**
   * Applies one event and stores the result; null when it could not be stored (the host cannot carry a record or
   * the write failed). An emptied record is removed instead of stored.
   */
  static record(context: common.Context, owner: string, host: RemoteHost, event: RdpUdpBreakerEvent,
    now: number): RdpUdpBreakerOutcome | null {
    const key: string = RdpUdpBreakerStore.key(owner, host);
    if (key === '') { return null; }
    const outcome: RdpUdpBreakerOutcome = applyRdpUdpBreakerEvent(
      RdpUdpBreakerStore.read(context, owner, host), event, now);
    let store: preferences.Preferences | null = null;
    try {
      store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      const next: RdpUdpBreakerRecord = outcome.record;
      if (next.readyLost === 0 && next.setupFailed === 0 && next.level === 0 && next.pausedUntil === 0) {
        store.deleteSync(key);
      } else {
        store.putSync(key, serializeRdpUdpBreakerRecord(next));
      }
      store.flushSync();
      return outcome;
    } catch (_error) { return null; }
  }

  static clear(context: common.Context, owner: string, host: RemoteHost): boolean {
    const key: string = RdpUdpBreakerStore.key(owner, host);
    if (key === '') { return false; }
    try {
      const store = preferences.getPreferencesSync(context, { name: 'RemoteDesktopAppPrefs' });
      store.deleteSync(key);
      store.flushSync();
      return true;
    } catch (_error) { return false; }
  }

  /** The next connection to this host uses TCP once, whatever the saved choice is. Not persisted. */
  static markTcpOnce(owner: string, host: RemoteHost): void {
    const key: string = tcpOnceKey(owner, host);
    if (key !== '') { tcpOnceHosts.add(key); }
  }

  static tcpOnceMarked(owner: string, host: RemoteHost): boolean {
    const key: string = tcpOnceKey(owner, host);
    return key !== '' && tcpOnceHosts.has(key);
  }

  /** Reads and clears the mark: the connection that starts now is the one it was for. */
  static takeTcpOnce(owner: string, host: RemoteHost): boolean {
    const key: string = tcpOnceKey(owner, host);
    return key !== '' && tcpOnceHosts.delete(key);
  }
}
