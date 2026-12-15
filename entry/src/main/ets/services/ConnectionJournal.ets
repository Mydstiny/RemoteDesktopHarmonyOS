import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';

const STORE_NAME: string = 'RemoteDeskConnectionJournal-v1';
const STORE_KEY: string = 'entries';
const JOURNAL_FLUSH_DELAY_MS: number = 500;
const CORRUPT_QUARANTINE_KEY: string = 'entries_corrupt_quarantine';
const KEEP: number = 600;
const KEEP_MS: number = 45 * 24 * 3600 * 1000;
/** A reconnect to the same host within this window is the same visit. */
const SAME_VISIT_MS: number = 10 * 60 * 1000;

/** One connection: when, to which host (its name only), how, and whether it worked. */
export class ConnectionJournalEntry {
  at: number;
  owner: string;
  hostId: string;
  label: string;
  protocol: string;
  /** connected · failed */
  outcome: string;
  /** For a failure: what kind, in words ("网络或端口不通"). */
  detail: string;

  constructor(at: number, owner: string, hostId: string, label: string, protocol: string, outcome: string, detail: string) {
    this.at = at;
    this.owner = owner;
    this.hostId = hostId;
    this.label = label;
    this.protocol = protocol;
    this.outcome = outcome;
    this.detail = detail;
  }
}

/** The signed-in account's scope (set at start-up, so this file needs no account services). */
let ownerProvider: () => string = (): string => 'device-local';

function currentOwner(): string {
  try { return ownerProvider(); } catch (_error) { return 'device-local'; }
}

/**
 * 连接记录: the connections made from this device, kept only here (45 days) and per account — host names, protocols,
 * times and outcomes, never addresses or credentials. The AI chat reads it, when its tool is on, to write weekly
 * reports and host summaries.
 */
export class ConnectionJournal {
  private static context: common.Context | null = null;
  private static entries: ConnectionJournalEntry[] = [];
  private static loaded: boolean = false;
  private static loadCorrupt: boolean = false;
  private static dirty: boolean = false;
  private static flushTimer: number = -1;
  private static flushInFlight: Promise<boolean> | null = null;

  static init(context: common.Context, owner: () => string, deferStorageLoad: boolean = false): void {
    ConnectionJournal.context = context;
    ownerProvider = owner;
    if (!deferStorageLoad) { ConnectionJournal.load(); }
  }

  static prewarm(): void {
    ConnectionJournal.load();
  }

  static connected(hostId: string, label: string, protocol: string): void {
    ConnectionJournal.load();
    const now: number = Date.now();
    const owner: string = currentOwner();
    const last: ConnectionJournalEntry | undefined = ConnectionJournal.entries.length > 0 ?
      ConnectionJournal.entries[ConnectionJournal.entries.length - 1] : undefined;
    if (last !== undefined && last.owner === owner && last.hostId === hostId &&
      last.outcome === 'connected' && now - last.at < SAME_VISIT_MS) {
      return;
    }
    ConnectionJournal.add(new ConnectionJournalEntry(now, owner, hostId, label.slice(0, 80), protocol, 'connected', ''));
  }

  static failed(protocol: string, detail: string): void {
    ConnectionJournal.add(new ConnectionJournalEntry(Date.now(), currentOwner(), '', '', protocol, 'failed', detail.slice(0, 40)));
  }

  /** The current account's entries of the last `days` days, oldest first. */
  static recent(days: number): ConnectionJournalEntry[] {
    ConnectionJournal.load();
    const since: number = Date.now() - Math.max(1, Math.min(45, days)) * 24 * 3600 * 1000;
    const owner: string = currentOwner();
    return ConnectionJournal.entries.filter((entry: ConnectionJournalEntry): boolean => entry.owner === owner && entry.at >= since);
  }

  /** Removes every journal entry of a deleted host for the current account (P2-14, P3-5). */
  static forgetHost(hostId: string): void {
    const id: string = hostId.trim();
    if (id === '') { return; }
    ConnectionJournal.load();
    const owner: string = currentOwner();
    const before: number = ConnectionJournal.entries.length;
    ConnectionJournal.entries = ConnectionJournal.entries.filter(
      (entry: ConnectionJournalEntry): boolean => !(entry.owner === owner && entry.hostId === id));
    if (ConnectionJournal.entries.length !== before) {
      ConnectionJournal.dirty = true;
      ConnectionJournal.saveWhenIdle();
    }
  }

  static async forgetMoonlightHost(owner: string, id: string, throughMs: number,
    isScopeCurrent: () => boolean): Promise<boolean> {
    if (owner !== currentOwner() || ConnectionJournal.context === null || !isScopeCurrent()) { return false; }
    // A pending history write must finish before an erasure can be acknowledged.
    // Check the lease again because the owner or deleted host can change during that write.
    while (ConnectionJournal.flushInFlight !== null) {
      await ConnectionJournal.flushInFlight;
      if (owner !== currentOwner() || !isScopeCurrent()) { return false; }
    }
    ConnectionJournal.load();
    ConnectionJournal.cancelFlushTimer();
    const previous: ConnectionJournalEntry[] = ConnectionJournal.entries;
    ConnectionJournal.entries = previous.filter((entry: ConnectionJournalEntry): boolean =>
      !(entry.owner === owner && entry.hostId === id && entry.protocol === 'moonlight' && entry.at <= throughMs));
    if (ConnectionJournal.save()) {
      ConnectionJournal.dirty = false;
      return true;
    }
    ConnectionJournal.entries = previous;
    ConnectionJournal.dirty = true;
    ConnectionJournal.queueFlush();
    return false;
  }

  private static capPerOwner(entries: ConnectionJournalEntry[]): ConnectionJournalEntry[] {
    const counts: Map<string, number> = new Map();
    const keptReversed: ConnectionJournalEntry[] = [];
    for (let i = entries.length - 1; i >= 0; i--) {
      const entry: ConnectionJournalEntry = entries[i];
      const current: number = counts.get(entry.owner) ?? 0;
      if (current < KEEP) {
        counts.set(entry.owner, current + 1);
        keptReversed.push(entry);
      }
    }
    keptReversed.reverse();
    return keptReversed;
  }

  private static add(entry: ConnectionJournalEntry): void {
    ConnectionJournal.load();
    const cutoff: number = Date.now() - KEEP_MS;
    const recent: ConnectionJournalEntry[] = ConnectionJournal.entries
      .filter((item: ConnectionJournalEntry): boolean => item.at >= cutoff)
      .concat([entry]);
    ConnectionJournal.entries = ConnectionJournal.capPerOwner(recent);
    ConnectionJournal.dirty = true;
    ConnectionJournal.queueFlush();
  }

  /** Retry reading or quarantining after a transient Preferences failure. */
  static resetCorruptState(): boolean {
    if (ConnectionJournal.context === null) { return false; }
    if (ConnectionJournal.loadCorrupt) { ConnectionJournal.loaded = false; }
    ConnectionJournal.load();
    return !ConnectionJournal.loadCorrupt;
  }

  private static load(): void {
    if (ConnectionJournal.loaded || ConnectionJournal.context === null) { return; }
    ConnectionJournal.loaded = true;
    ConnectionJournal.loadCorrupt = false;
    try {
      const prefs: preferences.Preferences =
        preferences.getPreferencesSync(ConnectionJournal.context, { name: STORE_NAME });
      const raw: preferences.ValueType = prefs.getSync(STORE_KEY, '[]');
      try {
        ConnectionJournal.entries = ConnectionJournal.readEntries(raw);
      } catch (_invalid) {
        ConnectionJournal.loadCorrupt = true;
        ConnectionJournal.entries = [];
        ConnectionJournal.quarantine(prefs, raw);
      }
    } catch (_unavailable) {
      ConnectionJournal.loadCorrupt = true;
      ConnectionJournal.entries = [];
      hilog.error(0x0001, 'ConnectionJournal', 'Could not read connection history');
      recordDiagnosticEvent('data.local_store', 'connection_journal_read', 'failed');
    }
  }

  private static readEntries(raw: preferences.ValueType): ConnectionJournalEntry[] {
    if (typeof raw !== 'string') { throw new Error('Invalid connection history value'); }
    const text: string = raw.trim();
    if (text === '') { return []; }
    const parsed: Object = JSON.parse(text) as Object;
    if (!Array.isArray(parsed)) { throw new Error('Invalid connection history document'); }

    const normalized: ConnectionJournalEntry[] = (parsed as Object[]).map((item: Object): ConnectionJournalEntry => {
      const row = item as Record<string, Object>;
      const field = (key: string): string => typeof row[key] === 'string' ? row[key] as string : '';
      return new ConnectionJournalEntry(typeof row['at'] === 'number' ? row['at'] as number : 0,
        field('owner'), field('hostId'), field('label'), field('protocol'), field('outcome'), field('detail'));
    }).filter((entry: ConnectionJournalEntry): boolean => entry.at > 0);
    return ConnectionJournal.capPerOwner(normalized);
  }

  private static quarantine(prefs: preferences.Preferences, raw: preferences.ValueType): void {
    try {
      prefs.putSync(CORRUPT_QUARANTINE_KEY, raw);
      prefs.flushSync();
    } catch (_writeFailed) {
      hilog.error(0x0001, 'ConnectionJournal', 'Could not quarantine damaged connection history');
      recordDiagnosticEvent('data.local_store', 'connection_journal_quarantine', 'failed');
      return;
    }

    // Do not replace the original until the quarantine has reached disk.
    try {
      prefs.putSync(STORE_KEY, '[]');
      prefs.flushSync();
    } catch (_resetFailed) {
      hilog.error(0x0001, 'ConnectionJournal', 'Could not reset damaged connection history');
      recordDiagnosticEvent('data.local_store', 'connection_journal_reset', 'failed');
      return;
    }
    ConnectionJournal.loadCorrupt = false;
    hilog.error(0x0001, 'ConnectionJournal', 'Quarantined damaged connection history');
    recordDiagnosticEvent('data.local_store', 'connection_journal_quarantine', 'succeeded');
  }

  private static cancelFlushTimer(): void {
    if (ConnectionJournal.flushTimer === -1) { return; }
    clearTimeout(ConnectionJournal.flushTimer);
    ConnectionJournal.flushTimer = -1;
  }

  private static queueFlush(): void {
    if (ConnectionJournal.context === null || ConnectionJournal.loadCorrupt ||
      ConnectionJournal.flushTimer !== -1 || ConnectionJournal.flushInFlight !== null) { return; }
    ConnectionJournal.flushTimer = setTimeout((): void => {
      ConnectionJournal.flushTimer = -1;
      void ConnectionJournal.flushPending();
    }, JOURNAL_FLUSH_DELAY_MS);
  }

  /** Persist the newest snapshot without blocking the ability's background transition. */
  static async flushPending(): Promise<boolean> {
    while (ConnectionJournal.flushInFlight !== null) {
      if (!(await ConnectionJournal.flushInFlight)) { return false; }
    }
    if (!ConnectionJournal.dirty) { return true; }
    const context: common.Context | null = ConnectionJournal.context;
    if (context === null || ConnectionJournal.loadCorrupt) { return false; }
    ConnectionJournal.cancelFlushTimer();
    ConnectionJournal.dirty = false;
    const operation: Promise<boolean> = ConnectionJournal.writeAsync(context).then((saved: boolean): boolean => {
      ConnectionJournal.flushInFlight = null;
      if (!saved) { ConnectionJournal.dirty = true; }
      if (saved && ConnectionJournal.dirty) { ConnectionJournal.queueFlush(); }
      return saved;
    });
    ConnectionJournal.flushInFlight = operation;
    return operation;
  }

  private static async writeAsync(context: common.Context): Promise<boolean> {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: STORE_NAME });
      const text: string = JSON.stringify(ConnectionJournal.entries);
      prefs.putSync(STORE_KEY, text);
      await prefs.flush();
      return prefs.getSync(STORE_KEY, '') === text;
    } catch (_error) { return false; }
  }

  private static saveWhenIdle(): void {
    if (!ConnectionJournal.dirty) { return; }
    const pending: Promise<boolean> | null = ConnectionJournal.flushInFlight;
    if (pending !== null) {
      void pending.then((): void => { ConnectionJournal.saveWhenIdle(); });
      return;
    }
    ConnectionJournal.cancelFlushTimer();
    if (ConnectionJournal.save()) { ConnectionJournal.dirty = false; }
  }

  private static save(): boolean {
    if (ConnectionJournal.context === null || ConnectionJournal.loadCorrupt) { return false; }
    try {
      const prefs = preferences.getPreferencesSync(ConnectionJournal.context, { name: STORE_NAME });
      const text: string = JSON.stringify(ConnectionJournal.entries);
      prefs.putSync(STORE_KEY, text);
      prefs.flushSync();
      return prefs.getSync(STORE_KEY, '') === text;
    } catch (_error) { return false; }
  }
}
