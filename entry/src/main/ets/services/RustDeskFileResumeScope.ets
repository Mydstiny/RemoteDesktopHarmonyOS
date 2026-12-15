/**
 * RustDesk file resume (RDK-03) keeps, per account, the verified prefix of an interrupted download and the block
 * count of an interrupted upload in the app's private files. The native store keeps one scope: preparing another
 * account's scope removes every other record, and any account change (sign-out, switch, lock) removes them all
 * before the next transfer prepares the new account again.
 */
import { AccountScopeToken } from './AccountScopePolicy';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { transferScopeKey } from './TransferArtifactStore';

export const RUSTDESK_FILE_RESUME_FOLDER: string = 'rustdesk-resume';

/** ExtensionLoader.configureRustDeskFileResume. */
export type RustDeskFileResumeNative = (root: string, scope: string) => boolean;

/** A folder-safe name for an account scope; the scope id itself never reaches the disk. */
export function rustDeskFileResumeScope(accountScope: string): string {
  if (accountScope.length === 0) { return ''; }
  return 'a' + transferScopeKey(accountScope, 'rustdesk-file-resume').substring(0, 40);
}

export class RustDeskFileResumeScope {
  private static configuredOwner: string = '';
  private static configuredRoot: string = '';
  private static native: RustDeskFileResumeNative | null = null;
  private static unsubscribe: (() => void) | null = null;

  /**
   * Before a RustDesk upload or download: resume records of this account only. Returns false (transfers stay
   * whole) when the scope cannot be prepared.
   */
  static prepare(native: RustDeskFileResumeNative, filesDir: string, accountScope: string): boolean {
    if (filesDir.length === 0 || accountScope.length === 0) { return false; }
    RustDeskFileResumeScope.native = native;
    RustDeskFileResumeScope.watchAccount();
    const root: string = filesDir + '/' + RUSTDESK_FILE_RESUME_FOLDER;
    const ok: boolean = native(root, rustDeskFileResumeScope(accountScope));
    RustDeskFileResumeScope.configuredRoot = root;
    RustDeskFileResumeScope.configuredOwner = ok ? accountScope : '';
    return ok;
  }

  /** Removes every record (an account change or sign-out). */
  static clear(): void {
    const native: RustDeskFileResumeNative | null = RustDeskFileResumeScope.native;
    const root: string = RustDeskFileResumeScope.configuredRoot;
    RustDeskFileResumeScope.configuredOwner = '';
    if (native !== null && root.length > 0) { native(root, ''); }
  }

  private static watchAccount(): void {
    if (RustDeskFileResumeScope.unsubscribe !== null) { return; }
    RustDeskFileResumeScope.unsubscribe = AccountSessionCoordinator.getInstance().onChange(
      (scope: AccountScopeToken): void => {
        if (scope.ownerScopeId !== RustDeskFileResumeScope.configuredOwner || scope.sessionState === 'switching' ||
          scope.sessionState === 'locked' || scope.sessionState === 'blocked') {
          RustDeskFileResumeScope.clear();
        }
      });
  }
}
