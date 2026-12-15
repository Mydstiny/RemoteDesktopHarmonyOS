import { describe, expect, it } from '@ohos/hypium';
import {
  DESKTOP_SIDEBAR_KEY_VAULT_TAB_INDEX,
  DESKTOP_SIDEBAR_RELAY_TAB_INDEX,
  DESKTOP_SIDEBAR_TOTP_TAB_INDEX,
  HOME_BOTTOM_SHAPE_FULL,
  HomeBottomShape,
  HomeBottomTab,
  clampHomeBottomTabIndex,
  homeBottomTabAfterToggle,
  homeBottomTabAt,
  homeBottomTabIndex,
  homeBottomTabMaxIndex,
  homeBottomTabs,
  homeTabAcrossLayouts
} from '../main/ets/services/HomeTabPolicy';

export default function homeTabPolicyTest() {
  describe('HomeTabPolicyTest', () => {
    it('maps_the_four_default_tabs', 0, () => {
      const shape: HomeBottomShape = HOME_BOTTOM_SHAPE_FULL;
      expect(homeBottomTabs(shape).length).assertEqual(4);
      expect(homeBottomTabMaxIndex(shape)).assertEqual(3);
      expect(homeBottomTabIndex(HomeBottomTab.HOSTS, shape)).assertEqual(0);
      expect(homeBottomTabIndex(HomeBottomTab.HOSTS_SECOND, shape)).assertEqual(-1);
      expect(homeBottomTabIndex(HomeBottomTab.KEY_VAULT, shape)).assertEqual(1);
      expect(homeBottomTabIndex(HomeBottomTab.NETWORK, shape)).assertEqual(2);
      expect(homeBottomTabIndex(HomeBottomTab.SETTINGS, shape)).assertEqual(3);
      expect(homeBottomTabAt(2, shape)).assertEqual(HomeBottomTab.NETWORK);
      expect(homeBottomTabAt(99, shape)).assertEqual(HomeBottomTab.HOSTS);
      expect(clampHomeBottomTabIndex(4, shape)).assertEqual(0);
    });

    it('preserves_tab_identity_when_the_shape_changes', 0, () => {
      const second: HomeBottomShape = { second: true, keyVault: true, network: true };
      expect(homeBottomTabs(second).length).assertEqual(5);
      expect(homeBottomTabIndex(HomeBottomTab.HOSTS_SECOND, second)).assertEqual(1);
      expect(homeBottomTabAfterToggle(1, HOME_BOTTOM_SHAPE_FULL, second)).assertEqual(2);
      expect(homeBottomTabAfterToggle(3, HOME_BOTTOM_SHAPE_FULL, second)).assertEqual(4);
      expect(homeBottomTabAfterToggle(1, second, HOME_BOTTOM_SHAPE_FULL)).assertEqual(0);
      expect(homeBottomTabAfterToggle(4, second, HOME_BOTTOM_SHAPE_FULL)).assertEqual(3);
    });

    it('maps_between_bottom_bar_and_pc_sidebar_both_ways', 0, () => {
      const shape: HomeBottomShape = HOME_BOTTOM_SHAPE_FULL;
      expect(homeTabAcrossLayouts(1, true, 1, false, shape).tab).assertEqual(DESKTOP_SIDEBAR_TOTP_TAB_INDEX);
      expect(homeTabAcrossLayouts(1, true, 0, false, shape).tab).assertEqual(DESKTOP_SIDEBAR_KEY_VAULT_TAB_INDEX);
      expect(homeTabAcrossLayouts(2, true, 0, false, shape).tab).assertEqual(DESKTOP_SIDEBAR_RELAY_TAB_INDEX);
      expect(homeTabAcrossLayouts(3, true, 0, false, shape).openSettings).assertTrue();

      const toBottomKv = homeTabAcrossLayouts(DESKTOP_SIDEBAR_TOTP_TAB_INDEX, false, 0, false, shape);
      expect(toBottomKv.tab).assertEqual(1);
      expect(toBottomKv.keyVaultInnerTab).assertEqual(1);
      expect(homeTabAcrossLayouts(DESKTOP_SIDEBAR_RELAY_TAB_INDEX, false, 0, false, shape).tab).assertEqual(2);
      expect(homeTabAcrossLayouts(2, false, 0, true, shape).tab).assertEqual(3);
    });
  });
}
