import { vibrator } from '@kit.SensorServiceKit';
import { deviceInfo } from '@kit.BasicServicesKit';

/**
 * Short haptic confirmations for touch gestures and high-confidence state transitions:
 * - 'press': hold or long press recognized (drag starts, right-click armed)
 * - 'click': multi-finger click or copy chip tap
 * - 'success': pairing complete or control granted (distinct crisp cue; silent on PC/2in1)
 * Devices without a motor, PC/2in1 desktops, or failed requests stay silent.
 */
export type TouchHapticKind = 'press' | 'click' | 'success';

function isDesktopSilent(): boolean {
  try {
    const dt: string = (deviceInfo.deviceType ?? '').toLowerCase();
    return dt === '2in1' || dt === 'pc';
  } catch (_error) {
    return false;
  }
}

export function playTouchHaptic(kind: TouchHapticKind): void {
  if (isDesktopSilent()) {
    return;
  }
  try {
    const effectId: string = kind === 'press' ? 'haptic.effect.hard'
      : (kind === 'success' ? 'haptic.effect.sharp' : 'haptic.effect.soft');
    const intensity: number = kind === 'press' ? 80 : (kind === 'success' ? 75 : 60);
    vibrator.startVibration(
      { type: 'preset', effectId, count: 1, intensity },
      { usage: 'touch' }
    ).catch((_error: Error): void => { /* no haptics on this device */ });
  } catch (_error) {
    /* no haptics on this device */
  }
}
