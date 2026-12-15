/**
 * CryptoAutoLockService.ets — 按用户设置在切到后台后锁定。
 *
 * 定时器只是尽力而为：应用被系统挂起时它不走，密钥会留在内存里，直到下次回到
 * 前台时按开机时长判断。要求严格的用户应选“立即”（默认）。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { systemDateTime } from '@kit.BasicServicesKit';
import { DataCrypto } from './DataCrypto';
import { cryptoAutoLockDue, normalizedCryptoAutoLockDelay } from './CryptoAutoLockPolicy';

const PREFERENCES_NAME: string = 'crypto_auto_lock';
const DELAY_KEY: string = 'delay_ms';
export const CRYPTO_AUTO_LOCK_MAIN_WINDOW: string = 'main';

export class CryptoAutoLockService {
  private static instance: CryptoAutoLockService | null = null;
  private delayMs: number = 0;
  private armedAtMs: number = 0;
  private timer: number = -1;
  private foregroundWindows: string[] = [];
  private observedWindowLifecycle: boolean = false;
  private screenLocked: boolean = false;
  private readonly interactionListeners: Set<() => void> = new Set<() => void>();

  static getInstance(): CryptoAutoLockService {
    if (CryptoAutoLockService.instance === null) {
      CryptoAutoLockService.instance = new CryptoAutoLockService();
    }
    return CryptoAutoLockService.instance;
  }

  load(context: common.Context): void {
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      this.delayMs = normalizedCryptoAutoLockDelay(prefs.getSync(DELAY_KEY, 0) as number);
    } catch (_error) {
      this.delayMs = 0;
    }
  }

  delay(): number {
    return this.delayMs;
  }

  setDelay(context: common.Context, delayMs: number): boolean {
    const next: number = normalizedCryptoAutoLockDelay(delayMs);
    try {
      const prefs = preferences.getPreferencesSync(context, { name: PREFERENCES_NAME });
      prefs.putSync(DELAY_KEY, next);
      prefs.flushSync();
      this.delayMs = next;
      return true;
    } catch (_error) {
      return false;
    }
  }

  blocksUnlock(): boolean {
    return this.screenLocked || (this.observedWindowLifecycle && this.foregroundWindows.length === 0);
  }

  onInteractionSuspended(listener: () => void): () => void {
    this.interactionListeners.add(listener);
    return (): void => { this.interactionListeners.delete(listener); };
  }

  screenLockChanged(locked: boolean): void {
    if (locked === this.screenLocked) { return; }
    this.screenLocked = locked;
    if (locked) { this.suspendInteraction(true); }
  }

  windowForeground(window: string): void {
    this.observedWindowLifecycle = true;
    if (this.foregroundWindows.indexOf(window) < 0) { this.foregroundWindows.push(window); }
    this.disarm(this.screenLocked || cryptoAutoLockDue(this.delayMs, this.armedAtMs, this.now()));
  }

  windowBackground(window: string): void {
    this.observedWindowLifecycle = true;
    const wasForeground: boolean = this.foregroundWindows.indexOf(window) >= 0;
    this.foregroundWindows = this.foregroundWindows.filter((name: string): boolean => name !== window);
    const mainGone: boolean = this.foregroundWindows.indexOf(CRYPTO_AUTO_LOCK_MAIN_WINDOW) < 0;
    const immediate: boolean = this.screenLocked || (this.delayMs <= 0 && mainGone);
    if (immediate || (wasForeground && (window === CRYPTO_AUTO_LOCK_MAIN_WINDOW ||
      this.foregroundWindows.length === 0))) {
      this.suspendInteraction(immediate);
    }
    if (this.delayMs <= 0 || this.screenLocked ||
      this.foregroundWindows.length > 0 || this.armedAtMs > 0) { return; }
    this.armedAtMs = this.now();
    this.timer = setTimeout((): void => {
      this.timer = -1;
      this.disarm(this.foregroundWindows.length === 0);
    }, this.delayMs);
  }

  private suspendInteraction(lock: boolean): void {
    if (lock) {
      this.disarm(true);
    } else {
      DataCrypto.getInstance().invalidatePendingCryptoOperations();
    }
    this.interactionListeners.forEach((listener: () => void): void => {
      try { listener(); } catch (_error) { /* another window must still clear its drafts */ }
    });
  }

  private disarm(lock: boolean): void {
    if (this.timer >= 0) { clearTimeout(this.timer); }
    this.timer = -1;
    this.armedAtMs = 0;
    if (lock) {
      try {
        DataCrypto.getInstance().lock();
      } catch (_error) { /* nothing is unlocked then */ }
    }
  }

  /** Counts time asleep too, and a changed wall clock cannot extend the grace. */
  private now(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);
  }
}
