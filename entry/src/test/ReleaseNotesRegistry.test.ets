import { describe, it, expect } from '@ohos/hypium';
import {
  CURRENT_RELEASE_VERSION,
  currentReleasePageCount,
  pagesForReleasedVersion,
  ReleaseNotePage
} from '../main/ets/services/ReleaseNotesRegistry';

function containsPage(pages: ReleaseNotePage[], id: string): boolean {
  return pages.some((page: ReleaseNotePage): boolean => page.id === id);
}

export default function releaseNotesRegistryTest(): void {
  describe('ReleaseNotesRegistry', (): void => {
    it('leads_1_3_4_with_two_pictured_headlines_and_ends_with_the_bug_fixes', 0, (): void => {
      expect(CURRENT_RELEASE_VERSION).assertEqual('1.3.4');
      const pages: ReleaseNotePage[] = pagesForReleasedVersion(CURRENT_RELEASE_VERSION);
      expect(pages.length).assertEqual(6);
      expect(currentReleasePageCount()).assertEqual(6);
      expect(pages[0].id).assertEqual('release-1-3-4-lite');
      expect(pages[1].id).assertEqual('release-1-3-4-look');
      expect(pages.filter((page: ReleaseNotePage): boolean => page.image !== undefined).length).assertEqual(2);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pages[pages.length - 1].tag).assertEqual('修复');
      expect(containsPage(pages, 'release-pro-purchase')).assertFalse();
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_shipped_1_3_3_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.3.3');
      expect(pages.length).assertEqual(4);
      expect(pages[0].id).assertEqual('release-1-3-3-wake');
      expect(pages[1].id).assertEqual('release-1-3-3-input');
      expect(pages[2].id).assertEqual('release-1-3-3-session');
      expect(pages.filter((page: ReleaseNotePage): boolean => page.image !== undefined).length).assertEqual(2);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pages[pages.length - 1].tag).assertEqual('修复');
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_shipped_1_3_2_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.3.2');
      expect(pages.length).assertEqual(6);
      expect(pages[0].id).assertEqual('release-1-3-2-ssh');
      expect(pages[1].id).assertEqual('release-1-3-2-hosts');
      expect(pages[2].id).assertEqual('release-1-3-2-language');
      expect(pages.filter((page: ReleaseNotePage): boolean => page.image !== undefined).length).assertEqual(3);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pages[pages.length - 1].tag).assertEqual('修复');
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_shipped_1_3_1_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.3.1');
      expect(pages.length).assertEqual(6);
      expect(pages[0].id).assertEqual('release-1-3-1-mic');
      expect(pages.filter((page: ReleaseNotePage): boolean => page.image !== undefined).length).assertEqual(3);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pages[pages.length - 1].tag).assertEqual('修复');
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_shipped_1_3_0_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.3.0');
      expect(pages.length).assertEqual(5);
      expect(pages[0].id).assertEqual('release-1-3-0-session');
      expect(pages[2].id).assertEqual('release-1-3-0-remotefx');
      expect(pages.filter((page: ReleaseNotePage): boolean => page.image !== undefined).length).assertEqual(3);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pages[pages.length - 1].tag).assertEqual('修复');
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_shipped_1_2_6_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.2.6');
      expect(pages.length).assertEqual(9);
      expect(pages[pages.length - 4].id).assertEqual('release-1-2-6-features');
      expect(pages[pages.length - 3].id).assertEqual('release-1-2-6-rustdesk-ssh');
      expect(pages[pages.length - 2].id).assertEqual('release-1-2-6-improvements');
      const shipped125: ReleaseNotePage[] = pagesForReleasedVersion('1.2.5');
      expect(shipped125.length).assertEqual(9);
      expect(shipped125[shipped125.length - 4].id).assertEqual('release-1-2-5-features');
      expect(pagesForReleasedVersion('1.2.4').length).assertEqual(8);
      expect(pagesForReleasedVersion('1.2.3').length).assertEqual(7);
      expect(pagesForReleasedVersion('1.2.2').length).assertEqual(6);
      expect(pages[pages.length - 1].id).assertEqual('release-bug-fixes');
      expect(pagesForReleasedVersion('1.2.1').length).assertEqual(5);
      expect(containsPage(pagesForReleasedVersion('1.2.1'), 'release-bug-fixes')).assertFalse();
      expect(pages[0].id).assertEqual('release-windows-keyboard');
    });

    it('keeps_the_shipped_1_2_0_notes_as_history', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.2.0');
      expect(pages.length).assertEqual(6);
      expect(pages[0].id).assertEqual('release-new-look');
      expect(pages[pages.length - 1].id).assertEqual('release-1-1-6-summary');
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_1_1_6_changes', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.6');
      expect(pages.length).assertEqual(13);
      expect(containsPage(pages, 'release-portrait-sidebar')).assertTrue();
      expect(containsPage(pages, 'release-tap-keyboard')).assertTrue();
      expect(containsPage(pages, 'release-rdp-cert-preflight')).assertTrue();
      expect(pages[pages.length - 1].id).assertEqual('release-onboarding');
      expect(containsPage(pages, 'release-rdp-file-transfer')).assertTrue();
      expect(containsPage(pages, 'release-vnc-monitors')).assertTrue();
      pages.forEach((page: ReleaseNotePage): void => { expect((page.tag ?? '').length > 0).assertTrue(); });
    });

    it('keeps_the_1_1_5_1_release_in_exactly_fourteen_pages', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.5.1');
      expect(pages.length).assertEqual(14);
      expect(pages.length <= 14).assertTrue();
      expect(containsPage(pages, 'release-1-1-5-1')).assertTrue();
      expect(containsPage(pages, 'release-flip-fallback-diagnostics')).assertTrue();
      expect(containsPage(pages, 'release-rdp-ephemeral-auth')).assertTrue();
      expect(containsPage(pages, 'release-rdp-pointer-mapping')).assertTrue();
      expect(containsPage(pages, 'release-rustdesk-toolbar')).assertTrue();
      expect(containsPage(pages, 'release-rustdesk-codec-telemetry')).assertTrue();
      expect(containsPage(pages, 'release-rdp-resolution-scaling')).assertTrue();
      expect(containsPage(pages, 'release-dock-input-fence')).assertTrue();
      expect(containsPage(pages, 'release-ssh-common-commands')).assertTrue();
      expect(containsPage(pages, 'release-protected-exit')).assertTrue();
      expect(containsPage(pages, 'release-rustdesk-clipboard')).assertTrue();
      expect(containsPage(pages, 'release-host-list-safe-area')).assertTrue();
      expect(containsPage(pages, 'release-harmony-shortcut-capture')).assertTrue();
      expect(containsPage(pages, 'release-1-1-5')).assertFalse();
      expect(containsPage(pages, 'release-1-1-4')).assertFalse();
      expect(containsPage(pages, 'welcome-1-1-4')).assertFalse();
      expect(containsPage(pages, 'release-1-1-3')).assertFalse();
      expect(containsPage(pages, 'welcome-1-1-3')).assertFalse();
      expect(pages[pages.length - 1].id).assertEqual('welcome-1-1-5-1');
      expect(pages[pages.length - 1].title).assertEqual('更新完成，等待实机验收');
      let currentVersionPages: number = 0;
      pages.forEach((page: ReleaseNotePage): void => {
        const content: string = page.title + page.desc;
        if (content.indexOf('1.1.5.1') >= 0) { currentVersionPages += 1; }
      });
      expect(currentVersionPages).assertEqual(1);
    });

    it('keeps_the_1_1_5_pages_available_only_for_their_version', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.5');
      expect(pages.length).assertEqual(14);
      expect(pages[0].id).assertEqual('release-1-1-5');
      expect(containsPage(pages, 'release-secret-visibility')).assertTrue();
      expect(containsPage(pages, 'release-rustdesk-desktop-flip')).assertTrue();
      expect(containsPage(pages, 'release-rdp-adaptive-display')).assertTrue();
      expect(containsPage(pages, 'release-1-1-5-1')).assertFalse();
      expect(pages[pages.length - 1].id).assertEqual('welcome-1-1-5');
    });

    it('keeps_the_1_1_4_pages_available_only_for_their_version', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.4');
      expect(pages.length).assertEqual(10);
      expect(pages[0].id).assertEqual('release-1-1-4');
      expect(containsPage(pages, 'release-secret-visibility')).assertTrue();
      expect(containsPage(pages, 'release-rustdesk-desktop-flip')).assertTrue();
      expect(containsPage(pages, 'release-network-diagnostics')).assertFalse();
      expect(pages[pages.length - 1].id).assertEqual('welcome-1-1-4');
    });

    it('keeps_the_1_1_3_pages_available_only_for_their_version', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.3');
      expect(pages.length).assertEqual(12);
      expect(pages[0].id).assertEqual('release-1-1-3');
      expect(containsPage(pages, 'release-moonlight-workflow')).assertTrue();
      expect(containsPage(pages, 'release-ssh-workspace')).assertTrue();
      expect(containsPage(pages, 'release-guidance')).assertTrue();
      expect(pages[pages.length - 1].id).assertEqual('welcome-1-1-3');
    });

    it('does_not_advertise_unverified_or_removed_features', 0, (): void => {
      const pages: ReleaseNotePage[] = pagesForReleasedVersion('1.1.5.1');
      pages.forEach((page: ReleaseNotePage): void => {
        const content = page.title + page.desc;
        expect(content.indexOf('收藏')).assertEqual(-1);
        expect(content.indexOf('最近使用')).assertEqual(-1);
        expect(content.indexOf('排序')).assertEqual(-1);
        expect(content.indexOf('AUTO/P2P 已可用')).assertEqual(-1);
      });
    });

    it('returns_no_pages_for_unreleased_versions', 0, (): void => {
      expect(pagesForReleasedVersion('1.0.8').length).assertEqual(0);
      expect(pagesForReleasedVersion('1.1.1').length).assertEqual(0);
    });
  });
}
