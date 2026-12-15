import { describe, it, expect } from '@ohos/hypium';
import {
  MoonlightPadIdentity, identifyMoonlightPad, moonlightPadButtonLabel, moonlightPadVibrationLevel,
  parseMoonlightPadSettings
} from '../main/ets/services/MoonlightControllerBrandPolicy';

export default function moonlightControllerBrandPolicyTest() {
  describe('MoonlightControllerBrandPolicy', () => {
    it('console_makers_by_id', 0, (): void => {
      const xbox: MoonlightPadIdentity = identifyMoonlightPad(0x045E, 0x0B22, 'Xbox Wireless Controller');
      expect(xbox.brand).assertEqual('xbox');
      expect(xbox.model).assertEqual('Xbox Elite 2');
      expect(xbox.imitating).assertFalse();
      const sony: MoonlightPadIdentity = identifyMoonlightPad(0x054C, 0x0CE6, 'Wireless Controller');
      expect(sony.brand).assertEqual('playstation');
      expect(sony.layout).assertEqual('playstation');
      expect(identifyMoonlightPad(0x057E, 0x2009, 'Pro Controller').model).assertEqual('Switch Pro');
    });
    it('a_borrowed_id_keeps_the_brand_and_takes_the_layout', 0, (): void => {
      const pad: MoonlightPadIdentity = identifyMoonlightPad(0x057E, 0x2009, '8BitDo Pro 2');
      expect(pad.brand).assertEqual('8bitdo');
      expect(pad.layout).assertEqual('nintendo');
      expect(pad.imitating).assertTrue();
      expect(pad.model).assertEqual('');
      expect(identifyMoonlightPad(0x045E, 0x028E, 'Flydigi VADER3').layout).assertEqual('xbox');
    });
    it('unknown_pads_are_other', 0, (): void => {
      expect(identifyMoonlightPad(0x1234, 1, 'USB Gamepad').brand).assertEqual('other');
      expect(identifyMoonlightPad(0x3537, 1, 'X2s').brand).assertEqual('gamesir');
    });
    it('labels_follow_the_layout', 0, (): void => {
      expect(moonlightPadButtonLabel(0x1000, 'xbox')).assertEqual('A');
      expect(moonlightPadButtonLabel(0x1000, 'nintendo')).assertEqual('B');
      expect(moonlightPadButtonLabel(0x8000, 'playstation')).assertEqual('△');
    });
    it('bad_saved_settings_fall_back', 0, (): void => {
      expect(parseMoonlightPadSettings('{').vibration).assertTrue();
      expect(parseMoonlightPadSettings('{"type":9,"stickDeadzone":3}').type).assertEqual(0);
      expect(parseMoonlightPadSettings('{"stickDeadzone":0.1,"vibration":false}').stickDeadzone).assertEqual(0.1);
    });
    it('vibration_level', 0, (): void => {
      expect(moonlightPadVibrationLevel(65535, 0, 0, 0, 1)).assertEqual(1);
      expect(moonlightPadVibrationLevel(65535, 0, 0, 0, 0.5)).assertEqual(0.5);
      expect(moonlightPadVibrationLevel(600, 0, 0, 0, 1)).assertEqual(0);
    });
  });
}
