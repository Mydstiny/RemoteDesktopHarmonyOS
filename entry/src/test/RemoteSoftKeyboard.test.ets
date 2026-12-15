import { describe, expect, it } from '@ohos/hypium';
import {
  REMOTE_SOFT_KEYBOARD_LAYOUT_IDS,
  REMOTE_SOFT_KEYBOARD_MAC_LAYOUT_IDS,
  RemoteSoftKeyLegend,
  remoteSoftLegendWidth,
  resolveRemoteSoftKeyLegend,
  RemoteSoftKeyDef,
  RemoteSoftKeyboardLayout,
  RemoteSoftKeyboardMetrics,
  remoteSoftKeyboardLayout,
  remoteSoftKeyboardRequestedLayout,
  remoteSoftKeyCode,
  resolveRemoteSoftKeyboardMetrics
} from '../main/ets/services/RemoteSoftKeyboardLayout';
import {
  RemoteSoftHeldKey,
  RemoteSoftHeldKeys,
  RemoteSoftModifierRelease,
  RemoteSoftModifierTracker,
  remoteSoftKeyboardCanvasLift,
  remoteSoftKeyRoutesToSecureAttention
} from '../main/ets/services/RemoteSoftKeyboardInputPolicy';

function keyCount(id: string): number {
  return id === '65f' ? 82 : 77;
}

function overlaps(a: RemoteSoftKeyDef, b: RemoteSoftKeyDef): boolean {
  const eps: number = 0.000001;
  return a.x < b.x + b.w - eps && b.x < a.x + a.w - eps && a.y < b.y + b.h - eps && b.y < a.y + a.h - eps;
}

export default function remoteSoftKeyboardTest(): void {
  describe('RemoteSoftKeyboard', (): void => {
    it('layouts_have_their_key_counts_and_no_overlap', 0, (): void => {
      for (const id of REMOTE_SOFT_KEYBOARD_LAYOUT_IDS.concat(REMOTE_SOFT_KEYBOARD_MAC_LAYOUT_IDS)) {
        const layout: RemoteSoftKeyboardLayout = remoteSoftKeyboardLayout(id);
        expect(layout.keys.length).assertEqual(keyCount(id));
        let right: number = 0;
        let clean: boolean = true;
        for (let i = 0; i < layout.keys.length; i++) {
          right = Math.max(right, layout.keys[i].x + layout.keys[i].w);
          for (let j = i + 1; j < layout.keys.length; j++) {
            if (overlaps(layout.keys[i], layout.keys[j])) { clean = false; }
          }
        }
        expect(clean).assertTrue();
        expect(Math.abs(right - layout.widthU) < 0.001).assertTrue();
      }
    });
    it('fn_layer_and_legacy_layout_fallback', 0, (): void => {
      const layout: RemoteSoftKeyboardLayout = remoteSoftKeyboardLayout('65f');
      const del: RemoteSoftKeyDef | undefined = layout.keys.find((key: RemoteSoftKeyDef): boolean => key.id === 'Delete');
      expect(del !== undefined).assertTrue();
      expect(remoteSoftKeyCode(del as RemoteSoftKeyDef, true)).assertEqual(2083);
      expect(remoteSoftKeyboardRequestedLayout('98', 'windows')).assertEqual('65f');
      expect(remoteSoftKeyboardRequestedLayout('macFull', 'mac')).assertEqual('mac');
    });
    it('compact_layouts_fit_narrow_and_wide_viewports', 0, (): void => {
      const narrow: RemoteSoftKeyboardMetrics = resolveRemoteSoftKeyboardMetrics('65f', 600, 600, 900, 'pad');
      expect(narrow.layoutId).assertEqual('65f');
      expect(narrow.width <= 600).assertTrue();
      const wide: RemoteSoftKeyboardMetrics = resolveRemoteSoftKeyboardMetrics('mac', 1600, 1600, 1000, 'pc');
      expect(wide.layoutId).assertEqual('mac');
      expect(wide.fellBack).assertFalse();
    });
    it('legends_fit_their_keys_on_a_narrow_phone', 0, (): void => {
      const metrics: RemoteSoftKeyboardMetrics = resolveRemoteSoftKeyboardMetrics('65f', 360, 360, 780, 'phone');
      const layout: RemoteSoftKeyboardLayout = remoteSoftKeyboardLayout(metrics.layoutId);
      let fits: boolean = true;
      for (const key of layout.keys) {
        const width: number = key.w * metrics.unitW - 3;
        const legend: RemoteSoftKeyLegend = resolveRemoteSoftKeyLegend(key.label, key.shortLabel, key.shiftLabel,
          width, key.h * metrics.unitH - 3, metrics.unitW, metrics.unitH);
        if (remoteSoftLegendWidth(legend.text, legend.fontSize) > width - 2 + 0.000001) { fits = false; }
      }
      expect(fits).assertTrue();
    });
    it('modifier_tap_defaults_to_latch_once_and_supports_tap_key_mode', 0, (): void => {
      const latchOnce: RemoteSoftModifierTracker = new RemoteSoftModifierTracker();
      expect(latchOnce.begin('shift', 'off', 1000)).assertEqual('held');
      const onceOn: RemoteSoftModifierRelease = latchOnce.end('shift', 1050);
      expect(onceOn.tap).assertFalse();
      expect(onceOn.latch).assertEqual('once');
      latchOnce.begin('shift', 'once', 1200);
      const onceOff: RemoteSoftModifierRelease = latchOnce.end('shift', 1250);
      expect(onceOff.tap).assertFalse();
      expect(onceOff.latch).assertEqual('off');
      latchOnce.begin('alt', 'off', 0);
      latchOnce.noteChord();
      const chord: RemoteSoftModifierRelease = latchOnce.end('alt', 800);
      expect(chord.tap).assertFalse();
      expect(chord.latch).assertEqual('off');
      latchOnce.begin('win', 'off', 0);
      expect(latchOnce.longPress('win')).assertEqual('lock');
      expect(latchOnce.end('win', 600).latch).assertEqual('locked');
      latchOnce.begin('win', 'locked', 0);
      const unlock: RemoteSoftModifierRelease = latchOnce.end('win', 50);
      expect(unlock.tap).assertFalse();
      expect(unlock.latch).assertEqual('off');
      const tapKey: RemoteSoftModifierTracker = new RemoteSoftModifierTracker('tapKey');
      expect(tapKey.begin('shift', 'off', 1000)).assertEqual('held');
      const tap: RemoteSoftModifierRelease = tapKey.end('shift', 1050);
      expect(tap.tap).assertTrue();
    });
    it('secure_attention_held_keys_and_canvas_lift', 0, (): void => {
      expect(remoteSoftKeyRoutesToSecureAttention(2071, true, true, false, false)).assertTrue();
      expect(remoteSoftKeyRoutesToSecureAttention(2071, true, false, false, false)).assertFalse();
      const held: RemoteSoftHeldKeys = new RemoteSoftHeldKeys();
      const key: RemoteSoftHeldKey = new RemoteSoftHeldKey();
      key.keyCode = 2017;
      key.onceModifiers = ['shift'];
      held.add(key);
      expect(held.carries('shift')).assertTrue();
      expect(held.drain().length).assertEqual(1);
      expect(held.count()).assertEqual(0);
      expect(remoteSoftKeyboardCanvasLift(100, 800, 1000, 400, false)).assertEqual(-100);
      expect(remoteSoftKeyboardCanvasLift(100, 800, 1000, 400, true)).assertEqual(-300);
    });
  });
}
