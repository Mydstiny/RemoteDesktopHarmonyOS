import rdpnapi from 'librdpnapi.so';
import { SshLifecycleNotice } from '../types/rdpnapi';

type SshLifecycleObserver = (updates: SshLifecycleNotice[]) => void;
const subscribers: Set<SshLifecycleObserver> = new Set<SshLifecycleObserver>();

/** One native sink per runtime, with independent observers for the session windows. */
export function observeSshLifecycle(subscriber: SshLifecycleObserver): () => void {
  if (subscribers.size === 0) {
    try {
      if (!rdpnapi.setSshLifecycleListener((updates: SshLifecycleNotice[]): void => {
        for (const observer of Array.from(subscribers)) {
          if (!subscribers.has(observer)) { continue; }
          try { observer(updates); } catch (_error) {}
        }
      })) { return (): void => {}; }
    } catch (_error) { return (): void => {}; }
  }
  subscribers.add(subscriber);
  return (): void => {
    if (!subscribers.delete(subscriber) || subscribers.size !== 0) { return; }
    try { rdpnapi.setSshLifecycleListener(null); } catch (_error) {}
  };
}
