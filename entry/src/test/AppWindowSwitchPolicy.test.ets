import { describe, it, expect } from '@ohos/hypium';
import {
  APP_WINDOW_MAIN_SLOT,
  appWindowSwitchHotkeysWanted,
  appWindowSwitchSlots,
  appWindowSwitchTarget
} from '../main/ets/services/AppWindowSwitchPolicy';

export default function appWindowSwitchPolicyTest() {
  describe('AppWindowSwitchPolicy', () => {
    it('puts the host list first and keeps session windows in open order', 0, () => {
      const slots: string[] = appWindowSwitchSlots(['s1', ' s2 ', '', 's1', APP_WINDOW_MAIN_SLOT]);
      expect(slots.join(',')).assertEqual('main,s1,s2');
    });

    it('toggles between the host list and a single session window', 0, () => {
      const slots: string[] = appWindowSwitchSlots(['s1']);
      expect(appWindowSwitchTarget(slots, 'main', 'next')).assertEqual('s1');
      expect(appWindowSwitchTarget(slots, 'main', 'previous')).assertEqual('s1');
      expect(appWindowSwitchTarget(slots, 's1', 'next')).assertEqual('main');
      expect(appWindowSwitchTarget(slots, 's1', 'previous')).assertEqual('main');
    });

    it('walks several session windows and wraps at both ends', 0, () => {
      const slots: string[] = appWindowSwitchSlots(['s1', 's2']);
      expect(appWindowSwitchTarget(slots, 's1', 'next')).assertEqual('s2');
      expect(appWindowSwitchTarget(slots, 's2', 'next')).assertEqual('main');
      expect(appWindowSwitchTarget(slots, 'main', 'previous')).assertEqual('s2');
      expect(appWindowSwitchTarget(slots, 's2', 'previous')).assertEqual('s1');
    });

    it('does nothing for a foreign window or without a session window', 0, () => {
      expect(appWindowSwitchTarget(appWindowSwitchSlots(['s1']), '', 'next')).assertEqual('');
      expect(appWindowSwitchTarget(appWindowSwitchSlots([]), 'main', 'next')).assertEqual('');
      expect(appWindowSwitchHotkeysWanted(0)).assertFalse();
      expect(appWindowSwitchHotkeysWanted(1)).assertTrue();
    });
  });
}
