import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { TransferReceiveSaveMode, parseTransferReceiveSaveMode } from '../model/TransferReceiveSave';

const PREFS_NAME: string = 'TransferReceiveSavePrefs';
const MODE_KEY: string = 'mode';
/** Folder URI the user picked for 'folder' mode; '' = 下载/<应用名>/来自电脑. */
const FOLDER_URI_KEY: string = 'folderUri';
/** Display label of the picked folder. */
const FOLDER_LABEL_KEY: string = 'folderLabel';

/** Device-local choice of how received files are saved (not synced: folder grants belong to this device). */
export class TransferReceiveSaveStore {
  private static prefs(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context, { name: PREFS_NAME });
  }

  private static read(context: common.Context, key: string): string {
    try {
      const value: preferences.ValueType = TransferReceiveSaveStore.prefs(context).getSync(key, '');
      return typeof value === 'string' ? value as string : '';
    } catch (_err) {
      return '';
    }
  }

  private static write(context: common.Context, key: string, value: string): void {
    try {
      const store: preferences.Preferences = TransferReceiveSaveStore.prefs(context);
      store.putSync(key, value);
      store.flush();
    } catch (_err) { /* the choice then lasts for this run only */ }
  }

  static mode(context: common.Context): TransferReceiveSaveMode {
    return parseTransferReceiveSaveMode(TransferReceiveSaveStore.read(context, MODE_KEY));
  }

  static setMode(context: common.Context, mode: TransferReceiveSaveMode): void {
    TransferReceiveSaveStore.write(context, MODE_KEY, mode);
  }

  static folderUri(context: common.Context): string {
    return TransferReceiveSaveStore.read(context, FOLDER_URI_KEY);
  }

  static folderLabel(context: common.Context): string {
    return TransferReceiveSaveStore.read(context, FOLDER_LABEL_KEY);
  }

  static setFolder(context: common.Context, uri: string, label: string): void {
    TransferReceiveSaveStore.write(context, FOLDER_URI_KEY, uri);
    TransferReceiveSaveStore.write(context, FOLDER_LABEL_KEY, label);
  }
}
