/**
 * Pure tab-index policy for HostListPage bottom bar & desktop sidebar.
 * Zero @kit / AppStorage dependencies so unit tests and host tests run directly against shipping code.
 */
export enum HomeBottomTab {
  HOSTS = 'hosts',
  /** 精简设置 with two protocols kept: the second one's own page. */
  HOSTS_SECOND = 'hosts_second',
  KEY_VAULT = 'key_vault',
  NETWORK = 'network',
  SETTINGS = 'settings'
}

/** What the bottom bar holds; only 精简设置 changes it. */
export interface HomeBottomShape {
  second: boolean;
  keyVault: boolean;
  network: boolean;
}

/** The full bottom bar, as shown without 精简设置. */
export const HOME_BOTTOM_SHAPE_FULL: HomeBottomShape = { second: false, keyVault: true, network: true };

export type HomeBottomShapeArg = HomeBottomShape;

export function homeBottomShapeKey(shape: HomeBottomShape): string {
  return homeBottomTabs(shape).join('|');
}

export interface HomeDesktopSidebarMove {
  tab: number;
  keyVaultInnerTab: number;
  openSettings: boolean;
}

export const DESKTOP_SIDEBAR_HOSTS_TAB: number = 0;
export const DESKTOP_SIDEBAR_KEY_VAULT_TAB_INDEX: number = 4;
export const DESKTOP_SIDEBAR_TOTP_TAB_INDEX: number = 5;
export const DESKTOP_SIDEBAR_RELAY_TAB_INDEX: number = 6;

/** Ordered mobile/narrow bottom-bar tabs. 设置 is always the last one. */
export function homeBottomTabs(shape: HomeBottomShapeArg): HomeBottomTab[] {
  const value: HomeBottomShape = shape;
  const tabs: HomeBottomTab[] = [HomeBottomTab.HOSTS];
  if (value.second) { tabs.push(HomeBottomTab.HOSTS_SECOND); }
  if (value.keyVault) { tabs.push(HomeBottomTab.KEY_VAULT); }
  if (value.network) { tabs.push(HomeBottomTab.NETWORK); }
  tabs.push(HomeBottomTab.SETTINGS);
  return tabs;
}

/** Position of a logical bottom-bar tab, or -1 if hidden. */
export function homeBottomTabIndex(tab: HomeBottomTab, shape: HomeBottomShapeArg): number {
  const tabs: HomeBottomTab[] = homeBottomTabs(shape);
  return tabs.indexOf(tab);
}

/** Maximum valid index in the bottom bar. */
export function homeBottomTabMaxIndex(shape: HomeBottomShapeArg): number {
  return homeBottomTabs(shape).length - 1;
}

/** Logical tab for a numeric bottom-bar index; out-of-range values fall back to the first tab. */
export function homeBottomTabAt(index: number, shape: HomeBottomShapeArg): HomeBottomTab {
  const tabs: HomeBottomTab[] = homeBottomTabs(shape);
  if (index >= 0 && index < tabs.length) {
    return tabs[index];
  }
  return tabs[0];
}

/** Clamp an arbitrary curTab value into the valid bottom-bar range (otherwise 0 / HOSTS). */
export function clampHomeBottomTabIndex(curTab: number, shape: HomeBottomShapeArg): number {
  const maxIndex: number = homeBottomTabMaxIndex(shape);
  return curTab >= 0 && curTab <= maxIndex ? curTab : 0;
}

/**
 * Re-map the current bottom-bar index when the bar's shape changes: tabs keep their logical identity even as their
 * numeric index shifts, and a tab that disappears lands safely on HOSTS (0).
 */
export function homeBottomTabAfterToggle(curTab: number, prevShape: HomeBottomShapeArg, nextShape: HomeBottomShapeArg): number {
  const logical: HomeBottomTab = homeBottomTabAt(curTab, prevShape);
  if (homeBottomTabIndex(logical, nextShape) < 0) {
    return 0;
  }
  const mapped: number = homeBottomTabIndex(logical, nextShape);
  return mapped >= 0 ? mapped : 0;
}

/** Bidirectional layout swap mapping between the mobile/narrow bottom bar and the PC wide sidebar. */
export function homeTabAcrossLayouts(curTab: number, toSidebar: boolean, keyVaultInnerTab: number,
  settingsOpen: boolean, shape: HomeBottomShapeArg): HomeDesktopSidebarMove {
  const move: HomeDesktopSidebarMove = {
    tab: 0,
    keyVaultInnerTab: keyVaultInnerTab,
    openSettings: false
  };
  if (toSidebar) {
    const logical: HomeBottomTab = homeBottomTabAt(curTab, shape);
    if (logical === HomeBottomTab.KEY_VAULT) {
      move.tab = keyVaultInnerTab === 1 ? DESKTOP_SIDEBAR_TOTP_TAB_INDEX : DESKTOP_SIDEBAR_KEY_VAULT_TAB_INDEX;
    } else if (logical === HomeBottomTab.NETWORK) {
      move.tab = DESKTOP_SIDEBAR_RELAY_TAB_INDEX;
    } else if (logical === HomeBottomTab.SETTINGS) {
      move.openSettings = true;
    }
    return move;
  }
  if (settingsOpen) {
    move.tab = Math.max(0, homeBottomTabIndex(HomeBottomTab.SETTINGS, shape));
  } else if (curTab === DESKTOP_SIDEBAR_KEY_VAULT_TAB_INDEX || curTab === DESKTOP_SIDEBAR_TOTP_TAB_INDEX) {
    move.tab = Math.max(0, homeBottomTabIndex(HomeBottomTab.KEY_VAULT, shape));
    move.keyVaultInnerTab = curTab === DESKTOP_SIDEBAR_TOTP_TAB_INDEX ? 1 : 0;
  } else if (curTab === DESKTOP_SIDEBAR_RELAY_TAB_INDEX) {
    move.tab = Math.max(0, homeBottomTabIndex(HomeBottomTab.NETWORK, shape));
  }
  return move;
}
