import { preferences } from '@kit.ArkData';
import { LocalBackupRestoreFence } from './LocalBackupRestoreReceipt';

export function readRestorePreference(prefs: preferences.Preferences, key: string): string | null {
  if (!prefs.hasSync(key)) { return null; }
  const raw: Object = prefs.getSync(key, '') as Object;
  if (typeof raw !== 'string') { throw new Error('unexpected backup preference value'); }
  return raw as string;
}

/** Compare the original value and count a write only after flush and readback. */
export function writeRestorePreference(prefs: preferences.Preferences, key: string, previous: string | null,
  value: string | null, fence: LocalBackupRestoreFence): boolean {
  if (!fence.isCurrent() || readRestorePreference(prefs, key) !== previous) { return false; }
  try {
    if (value === null) { prefs.deleteSync(key); } else { prefs.putSync(key, value); }
    prefs.flushSync();
    return fence.isCurrent() && readRestorePreference(prefs, key) === value;
  } catch (_error) {
    try {
      if (fence.isCurrent() && readRestorePreference(prefs, key) === value) {
        if (previous === null) { prefs.deleteSync(key); } else { prefs.putSync(key, previous); }
        prefs.flushSync();
      }
    } catch (_rollbackError) {}
    return false;
  }
}
