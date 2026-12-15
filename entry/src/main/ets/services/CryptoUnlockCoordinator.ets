/**
 * CryptoUnlockCoordinator.ets — 任何页面和窗口都能发起的解锁：先指纹/面容，再主密码。
 * 成功后回到原流程；取消或失败得到 false，由调用方按未解锁继续。
 */
import { common } from '@kit.AbilityKit';
import { ComponentContent } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CloudStore } from './CloudStore';
import { CryptoBiometricUnlockService } from './CryptoBiometricUnlockService';
import { CRYPTO_KDF_ITERATIONS_INVALID, CryptoBiometricUnlockStatus, CryptoUnlockOutcome,
  cryptoBiometricFailureMessage, cryptoKdfIterations, cryptoUnlockFailureMessage } from './CryptoUnlockPolicy';
import { encryptSshStoresIfUnlocked } from './ssh/SshStoreCryptoTransition';
import { LocalBackupService } from './LocalBackupService';
import { DataCrypto } from './DataCrypto';
import { CryptoAutoLockService } from './CryptoAutoLockService';
import { CryptoUnlockDialogParams, cryptoUnlockDialogBuilder } from '../components/CryptoUnlockDialog';
import { AppToastKind, appToast } from '../components/ui/AppFeedback';
import { t, tp } from './i18n/I18nService';

let unlockInFlight: Promise<boolean> | null = null;
let unlockUi: UIContext | null = null;
let cancelPasswordPrompt: (() => void) | null = null;

/** Upgrades newly added plaintext. The key is already verified, so a failure here never undoes the unlock. */
export async function migrateAfterCryptoUnlock(context: common.Context | null = null): Promise<void> {
  const effectiveContext: common.Context | null = context ?? CloudStore.getInstance().getAppContext();
  if (effectiveContext !== null) {
    await encryptSshStoresIfUnlocked(effectiveContext);
    LocalBackupService.getInstance().settlePendingAuxBackupAfterUnlock(effectiveContext);
  }
  try {
    const count: number = await DataCrypto.getInstance().autoMigrate(CloudStore.getInstance());
    const skipped: number = CloudStore.getInstance().lastCryptoMigrationSkippedRecords();
    if (skipped > 0) {
      appToast(tp('keyvault_crypto.unreadable_records_kept', skipped, undefined, '{count} 条记录无法读取，已保持原样'), AppToastKind.ERROR);
    } else if (count > 0) {
      appToast(tp('keyvault_crypto.new_items_encrypted', count, undefined, '{count} 条新数据已加密'), AppToastKind.SUCCESS);
    }
  } catch (err) {
    hilog.warn(0x0001, 'CloudSync', '[migrateAfterCryptoUnlock] 解锁后加密升级未完成: ' + DataCrypto.errDetail(err));
    appToast(t('keyvault_crypto.cryptounlockcoordinator.fb1653', undefined, '部分新数据暂未升级加密，下次解锁时会重试'), AppToastKind.ERROR);
  }
}

/**
 * Callers in one window share its prompt. A caller in another window takes over,
 * because the open prompt may sit in a hidden or destroyed window where nobody
 * can answer it; the earlier caller gets false.
 */
export function requestCryptoUnlock(ui: UIContext, context: common.Context, reason: string): Promise<boolean> {
  const crypto: DataCrypto = DataCrypto.getInstance();
  if (CryptoAutoLockService.getInstance().blocksUnlock()) { return Promise.resolve(false); }
  if (!crypto.isSetupComplete() || crypto.isReady()) { return Promise.resolve(crypto.isReady()); }
  if (unlockInFlight !== null) {
    if (unlockUi === ui || cancelPasswordPrompt === null) { return unlockInFlight; }
    cancelPasswordPrompt();
  }
  unlockUi = ui;
  const run: Promise<boolean> = runCryptoUnlock(ui, context, reason).then((unlocked: boolean): boolean => {
    if (unlockInFlight === run) { unlockInFlight = null; }
    return unlocked;
  }, (): boolean => {
    if (unlockInFlight === run) { unlockInFlight = null; }
    return false;
  });
  unlockInFlight = run;
  return run;
}

async function runCryptoUnlock(ui: UIContext, context: common.Context, reason: string): Promise<boolean> {
  const crypto: DataCrypto = DataCrypto.getInstance();
  const generation: number = crypto.stateGeneration();
  const biometric: CryptoBiometricUnlockService = CryptoBiometricUnlockService.getInstance();
  if (biometric.isAvailable() && biometric.isEnabled(context)) {
    const status: CryptoBiometricUnlockStatus = await biometric.unlock(context);
    if (crypto.stateGeneration() !== generation || CryptoAutoLockService.getInstance().blocksUnlock()) {
      return false;
    }
    if (status === 'ok') {
      await migrateAfterCryptoUnlock(context);
      return crypto.stateGeneration() === generation && crypto.isReady();
    }
    if (status === 'stale') {
      const staleMessage: string = cryptoBiometricFailureMessage(status);
      if (staleMessage !== '') { appToast(staleMessage, AppToastKind.ERROR); }
      return false;
    }
    const message: string = cryptoBiometricFailureMessage(status);
    if (message !== '') { appToast(message, AppToastKind.ERROR); }
  }
  const unlocked: boolean = await askPassword(ui, { reason, cancel: (): void => {},
    submit: async (password: string): Promise<string> => {
      const outcome: CryptoUnlockOutcome = await DataCrypto.getInstance().unlockDetailed(password);
      return outcome.status === 'ok' ? '' : cryptoUnlockFailureMessage(outcome);
    } });
  if (unlocked) { await migrateAfterCryptoUnlock(context); }
  return unlocked && crypto.stateGeneration() === generation && crypto.isReady();
}

/**
 * Asks for the password of another contract (a backup, the offline store). The answer is
 * its key, for the caller to use and zero; null when cancelled.
 */
export async function requestForeignContractKey(ui: UIContext, title: string, reason: string,
  params: Record<string, string>, sourceOwnerScopeId: string = ''): Promise<Uint8Array | null> {
  let key: Uint8Array | null = null;
  let finished: boolean = false;
  const crypto: DataCrypto = DataCrypto.getInstance();
  await askPassword(ui, {
    reason, title, placeholder: t('keyvault_crypto.cryptounlockcoordinator.80d74f', undefined, '输入当时设置的主密码'), actionLabel: t('keyvault_crypto.cryptounlockcoordinator.f526c8', undefined, '打开'), cancel: (): void => {},
    submit: async (password: string): Promise<string> => {
      if (cryptoKdfIterations(params['kdfIterations'] || '', crypto.LEGACY_PBKDF2_ITERATIONS,
        params['kdfVersion'] || '') ===
        CRYPTO_KDF_ITERATIONS_INVALID) {
        return t('keyvault_crypto.cryptounlockcoordinator.8ab0d7', undefined, '加密参数已损坏，无法打开');
      }
      const opened: Uint8Array | null = await crypto.openForeignContract(password, params, sourceOwnerScopeId);
      if (finished) {
        // Cancelled during the derivation: nobody is left to use or zero it.
        if (opened !== null) { opened.fill(0); }
        return '';
      }
      key = opened;
      return opened === null ? t('keyvault_crypto.cryptounlockcoordinator.18a183', undefined, '主密码不正确') : '';
    }
  });
  finished = true;
  return key;
}

/** Stays open until `submit` resolves to '' (true) or the user cancels (false). */
function askPassword(ui: UIContext, request: CryptoUnlockDialogParams): Promise<boolean> {
  const autoLock: CryptoAutoLockService = CryptoAutoLockService.getInstance();
  if (autoLock.blocksUnlock()) { return Promise.resolve(false); }
  return new Promise<boolean>((resolve: (unlocked: boolean) => void): void => {
    let content: ComponentContent<CryptoUnlockDialogParams> | null = null;
    let opened: boolean = false;
    let settled: boolean = false;
    let submitting: boolean = false;
    let unsubscribe: (() => void) | null = null;
    const takeDown = (dialog: ComponentContent<CryptoUnlockDialogParams>): void => {
      ui.getPromptAction().closeCustomDialog(dialog)
        .catch((): void => {})
        .finally((): void => { dialog.dispose(); });
    };
    const finish = (unlocked: boolean): void => {
      if (settled) { return; }
      settled = true;
      unsubscribe?.();
      if (cancelPasswordPrompt === cancel) { cancelPasswordPrompt = null; }
      // The answer settles first: the caller goes on whatever closing the dialog does.
      resolve(unlocked);
      if (content !== null && opened) { takeDown(content); }
    };
    const cancel = (): void => {
      if (!settled && submitting) { DataCrypto.getInstance().invalidatePendingCryptoOperations(); }
      finish(false);
    };
    unsubscribe = autoLock.onInteractionSuspended(cancel);
    cancelPasswordPrompt = cancel;
    const params: CryptoUnlockDialogParams = {
      reason: request.reason,
      title: request.title,
      placeholder: request.placeholder,
      actionLabel: request.actionLabel,
      submit: async (password: string): Promise<string> => {
        if (settled || autoLock.blocksUnlock()) { return ''; }
        submitting = true;
        try {
          const message: string = await request.submit(password);
          if (message === '') { finish(true); }
          return message;
        } finally { submitting = false; }
      },
      cancel
    };
    try {
      const created: ComponentContent<CryptoUnlockDialogParams> =
        new ComponentContent(ui, wrapBuilder(cryptoUnlockDialogBuilder), params);
      content = created;
      ui.getPromptAction().openCustomDialog(created, {
        isModal: true, autoCancel: false, alignment: DialogAlignment.Center,
        onWillDismiss: (_action: DismissDialogAction): void => { cancel(); }
      }).then((): void => {
        opened = true;
        // A prompt answered or replaced while still opening is taken down now.
        if (settled) { takeDown(created); }
      }).catch((): void => {
        created.dispose();
        finish(false);
      });
    } catch (_error) {
      finish(false);
    }
  });
}
