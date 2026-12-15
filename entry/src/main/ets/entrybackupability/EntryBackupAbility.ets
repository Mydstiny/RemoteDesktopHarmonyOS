import { hilog } from '@kit.PerformanceAnalysisKit';
import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';
import { SystemTransferFiles } from '../services/SystemTransferFiles';
import { SystemTransferCheck, SystemTransferMarker, SYSTEM_TRANSFER_ENABLED } from '../services/SystemTransferPolicy';

const DOMAIN = 0x0000;

/**
 * D-023 two-step system transfer (DAT-01). This process may run while the app was never opened or unlocked,
 * so it never touches the database or a key: onBackup only re-checks the redacted v3 snapshot the main process
 * left in the outbox (the only path backup_config includes) and removes it if it fails, so nothing unsafe is
 * packaged; onRestore only quarantines the restored file in the inbox and marks it. The main process restores
 * it later through LocalBackupService.restoreDetailed (receipt, account and E2EE checks). Logs carry codes only.
 */
export default class EntryBackupAbility extends BackupExtensionAbility {
  onBackup(): void {
    const files: SystemTransferFiles = new SystemTransferFiles(this.context.filesDir);
    if (!SYSTEM_TRANSFER_ENABLED) {
      // backup_config keeps this extension off until a real two-device clone has proven the pipeline.
      // Never log a false success from this compatibility entry point.
      files.clearOutbox();
      hilog.warn(DOMAIN, 'EntryBackup', 'system backup is disabled; use portable backup v3');
      return;
    }
    const check: SystemTransferCheck = files.verifyOutbox();
    if (!check.ok) {
      const cleared: boolean = files.clearOutbox();
      hilog.warn(DOMAIN, 'EntryBackup', 'system transfer snapshot withheld reason=%{public}s cleared=%{public}s',
        check.reason, cleared ? 'yes' : 'no');
      return;
    }
    hilog.info(DOMAIN, 'EntryBackup', 'system transfer snapshot verified');
  }

  onRestore(bundleVersion: BundleVersion): void {
    if (!SYSTEM_TRANSFER_ENABLED) {
      hilog.warn(DOMAIN, 'EntryBackup', 'system restore ignored while disabled source=%{public}d', bundleVersion.code);
      return;
    }
    const marker: SystemTransferMarker = new SystemTransferFiles(this.context.filesDir)
      .stageRestored(this.context.backupDir, Date.now(), bundleVersion.code);
    hilog.info(DOMAIN, 'EntryBackup', 'system restore quarantined state=%{public}s reason=%{public}s source=%{public}d',
      marker.state, marker.reason, bundleVersion.code);
  }
}
