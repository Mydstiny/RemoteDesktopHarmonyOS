import { describe, it, expect } from '@ohos/hypium';
import {
  RDP_SHARED_FOLDER_MAX_EXTRA,
  RdpSharedFolderConfig,
  cloneRdpSharedFolderConfig,
  defaultRdpSharedFolderConfig,
  legacyRdpSharedFolderConfig,
  parseRdpSharedFolderConfig,
  rdpShareFileManagerPath,
  rdpShareFolderUri,
  rdpShareMapCommand,
  rdpSharePathFromDocsUri,
  rdpShareExtraDrivePairs,
  rdpShareRemoteName,
  rdpShareRemoteNames,
  rdpShareUncPath,
  sanitizeRdpShareName,
  serializeRdpSharedFolderConfig
} from '../main/ets/model/RdpSharedFolderConfig';
import { parseTransferReceiveSaveMode, transferReceivedIsRoot, transferUniqueName } from '../main/ets/model/TransferReceiveSave';

export default function rdpSharedFolderConfigTest() {
  describe('RdpSharedFolderConfig', () => {
    it('new_hosts_start_switched_off_on_the_app_folder', 0, () => {
      const config: RdpSharedFolderConfig = defaultRdpSharedFolderConfig();
      expect(config.enabled).assertFalse();
      expect(config.source).assertEqual('appShared');
      expect(rdpShareRemoteName(config)).assertEqual('Harmony');
    });

    it('legacy_hosts_keep_the_global_switch_and_temp_folder', 0, () => {
      const legacy: RdpSharedFolderConfig = legacyRdpSharedFolderConfig(true, 'OfficeDrive');
      expect(legacy.enabled).assertTrue();
      expect(legacy.source).assertEqual('sessionTemp');
      expect(rdpShareRemoteName(legacy)).assertEqual('OfficeD');
      expect(rdpShareRemoteName(legacyRdpSharedFolderConfig(false, ''))).assertEqual('RemoteD');
    });

    it('round_trips_and_tells_legacy_apart', 0, () => {
      expect(parseRdpSharedFolderConfig('') === null).assertTrue();
      expect(parseRdpSharedFolderConfig('{bad') === null).assertTrue();
      const config: RdpSharedFolderConfig = defaultRdpSharedFolderConfig();
      config.enabled = true;
      config.source = 'picked';
      config.uri = 'file://docs/storage/Users/currentUser/Documents/Work';
      config.label = 'Work';
      const parsed: RdpSharedFolderConfig | null = parseRdpSharedFolderConfig(serializeRdpSharedFolderConfig(config));
      expect(parsed !== null && parsed.source === 'picked' && parsed.enabled).assertTrue();
      expect(rdpShareRemoteName(parsed as RdpSharedFolderConfig)).assertEqual('Work');
      const lost: RdpSharedFolderConfig | null = parseRdpSharedFolderConfig('{"enabled":true,"source":"picked","uri":""}');
      expect(lost !== null && lost.source === 'appShared').assertTrue();
    });

    it('keeps_windows_share_names_safe', 0, () => {
      expect(sanitizeRdpShareName('My Drive/2026', 'X')).assertEqual('My_Driv');
      expect(sanitizeRdpShareName('共享给电脑', 'HarmonyOS')).assertEqual('Harmony');
      expect(sanitizeRdpShareName('a;b&c', 'X')).assertEqual('abc');
      expect(sanitizeRdpShareName('abcdefghijklmnopqrstuvwxyz', 'X').length).assertEqual(7);
    });

    // Windows names the drive and its \\tsclient share after the 7-character PreferredDosName;
    // on 2026-12-09 \\tsclient\remotedesktop was unreachable while \\tsclient\remoted opened.
    it('names_the_share_windows_really_creates', 0, () => {
      expect(sanitizeRdpShareName('RemoteDesktop', 'X')).assertEqual('RemoteD');
      expect(sanitizeRdpShareName('', 'RemoteDesktop')).assertEqual('RemoteD');
      expect(sanitizeRdpShareName('abcdef_ghi', 'X')).assertEqual('abcdef');
      expect(rdpShareUncPath(sanitizeRdpShareName('RemoteDesktop', 'X'))).assertEqual('\\\\tsclient\\RemoteD');
    });

    it('builds_the_paths_shown_on_windows', 0, () => {
      expect(rdpShareUncPath('HarmonyOS')).assertEqual('\\\\tsclient\\HarmonyOS');
      expect(rdpShareMapCommand('HarmonyOS', 's')).assertEqual('net use S: \\\\tsclient\\HarmonyOS /persistent:no');
      expect(rdpShareMapCommand('HarmonyOS', 'C')).assertEqual('net use S: \\\\tsclient\\HarmonyOS /persistent:no');
    });

    // 文件管理 lists the app folder under its bundle name; on 2026-12-09 the panel said 「下载 › 本应用」
    // and the folder could not be found.
    it('shows_the_folder_where_the_file_manager_lists_it', 0, () => {
      const path: string = '/storage/Users/currentUser/Download/com.example.remotedesktop/共享给电脑';
      expect(rdpShareFileManagerPath(path)).assertEqual('Download › com.example.remotedesktop › 共享给电脑');
      expect(rdpShareFolderUri(path)).assertEqual('file://docs' + path);
      expect(rdpShareFileManagerPath('/data/storage/el2/base/files/transfer-artifacts-v1/x')).assertEqual('');
      expect(rdpShareFolderUri('/data/storage/el2/base/files/transfer-artifacts-v1/x')).assertEqual('');
      expect(rdpSharePathFromDocsUri('file://docs/storage/Users/currentUser/Download/com.example.remotedesktop'))
        .assertEqual('/storage/Users/currentUser/Download/com.example.remotedesktop');
      expect(rdpSharePathFromDocsUri('file://docs/storage/Users/currentUser/Documents/My%20Work'))
        .assertEqual('/storage/Users/currentUser/Documents/My Work');
      expect(rdpSharePathFromDocsUri('file://media/Photo/1')).assertEqual('');
    });

    // RDP-20: further folders. Older records have none; names stay unique inside Windows' 7 characters.
    it('older_records_have_no_further_folders', 0, () => {
      const parsed: RdpSharedFolderConfig | null =
        parseRdpSharedFolderConfig('{"enabled":true,"source":"appShared","uri":"","label":"","remoteName":""}');
      expect(parsed !== null && parsed.extraFolders.length === 0).assertTrue();
      expect(defaultRdpSharedFolderConfig().extraFolders.length).assertEqual(0);
      expect(legacyRdpSharedFolderConfig(true, 'X').extraFolders.length).assertEqual(0);
    });

    it('keeps_further_folders_bounded_and_unique', 0, () => {
      const config: RdpSharedFolderConfig = defaultRdpSharedFolderConfig();
      config.enabled = true;
      config.extraFolders = [
        { uri: 'file://docs/storage/Users/currentUser/Documents/Project A', label: 'Project A', remoteName: '' },
        { uri: 'file://docs/storage/Users/currentUser/Documents/Project A', label: 'Dup', remoteName: '' },
        { uri: 'file://docs/storage/Users/currentUser/Documents/Project B', label: 'Project B', remoteName: '' },
        { uri: 'file://docs/storage/Users/currentUser/Documents/Harmony', label: 'harmony', remoteName: '' },
        { uri: 'file://docs/storage/Users/currentUser/Documents/Fifth', label: 'Fifth', remoteName: '' }
      ];
      const parsed: RdpSharedFolderConfig | null = parseRdpSharedFolderConfig(serializeRdpSharedFolderConfig(config));
      expect(parsed !== null).assertTrue();
      const extras = (parsed as RdpSharedFolderConfig).extraFolders;
      expect(extras.length).assertEqual(RDP_SHARED_FOLDER_MAX_EXTRA);
      expect(extras[1].label).assertEqual('Project B');
      // Main 「Harmony」; 「Project A」 and 「Project B」 both start 「Project」; 「harmony」 clashes without case.
      const names: string[] = rdpShareRemoteNames(parsed as RdpSharedFolderConfig);
      expect(names.join(',')).assertEqual('Harmony,Project,Projec2,harmon2');
      for (const name of names) { expect(name.length <= 7).assertTrue(); }
      const lowered: string[] = names.map((name: string): string => name.toLowerCase());
      expect(new Set<string>(lowered).size).assertEqual(names.length);
      const clone: RdpSharedFolderConfig = cloneRdpSharedFolderConfig(parsed as RdpSharedFolderConfig);
      clone.extraFolders[0].label = 'changed';
      expect((parsed as RdpSharedFolderConfig).extraFolders[0].label).assertEqual('Project A');
    });

    it('shares_only_further_folders_with_a_live_grant', 0, () => {
      const config: RdpSharedFolderConfig = defaultRdpSharedFolderConfig();
      config.extraFolders = [
        { uri: 'u1', label: 'Docs', remoteName: '' },
        { uri: 'u2', label: 'Lost', remoteName: '' },
        { uri: 'u3', label: 'Work', remoteName: 'Office' }
      ];
      const pairs: string[] = rdpShareExtraDrivePairs(config, ['/storage/Docs', '', '/storage/Work']);
      expect(pairs.join('|')).assertEqual('Docs|/storage/Docs|Office|/storage/Work');
      expect(rdpShareExtraDrivePairs(config, ['relative', '/x']).join('|')).assertEqual('Lost|/x');
      expect(rdpShareExtraDrivePairs(defaultRdpSharedFolderConfig(), []).length).assertEqual(0);
    });

    it('saves_received_files_without_replacing_any', 0, () => {
      const taken: string[] = ['a.txt', 'a (1).txt', 'Makefile', '.env'];
      const isTaken = (name: string): boolean => taken.indexOf(name) >= 0;
      expect(transferUniqueName('b.txt', isTaken)).assertEqual('b.txt');
      expect(transferUniqueName('a.txt', isTaken)).assertEqual('a (2).txt');
      expect(transferUniqueName('Makefile', isTaken)).assertEqual('Makefile (1)');
      expect(transferUniqueName('.env', isTaken)).assertEqual('.env (1)');
      expect(parseTransferReceiveSaveMode('askBefore')).assertEqual('askBefore');
      expect(parseTransferReceiveSaveMode('')).assertEqual('folder');
      expect(transferReceivedIsRoot('dir', 'dir')).assertTrue();
      expect(transferReceivedIsRoot('b.bin', 'dir/sub/b.bin')).assertFalse();
      expect(transferReceivedIsRoot('a.txt', undefined)).assertTrue();
    });
  });
}
