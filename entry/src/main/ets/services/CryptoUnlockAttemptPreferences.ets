import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { systemDateTime } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CryptoUnlockAttemptPersistence, CryptoUnlockClockSample } from './CryptoUnlockAttemptBudget';

const STORE: string = 'RemoteDeskCryptoUnlockAttempts-v1';

export function cryptoUnlockAttemptPersistence(context: common.Context | null): CryptoUnlockAttemptPersistence | undefined {
  if (context === null) { return undefined; }
  return {
    clock: (): CryptoUnlockClockSample => ({
      elapsedMs: systemDateTime.getUptime(systemDateTime.TimeType.STARTUP),
      wallMs: Date.now()
    }),
    read: (owner: string): string => {
      try {
        const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE });
        const value: preferences.ValueType = prefs.getSync(owner, '');
        return typeof value === 'string' ? value : 'invalid';
      } catch (_unavailable) {
        hilog.warn(0x0001, 'DataCrypto', 'Unlock attempt storage is unavailable');
        return 'invalid';
      }
    },
    write: (owner: string, value: string): void => {
      try {
        const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: STORE });
        if (value === '') {
          if (!prefs.hasSync(owner)) { return; }
          prefs.deleteSync(owner);
        } else {
          prefs.putSync(owner, value);
        }
        prefs.flushSync();
      } catch (_unavailable) {
        hilog.warn(0x0001, 'DataCrypto', 'Unlock attempt storage could not be written');
      }
    }
  };
}
