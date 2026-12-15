import { inputDevice } from '@kit.InputKit';
import { vibrator } from '@kit.SensorServiceKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0014;
const TAG: string = 'MoonlightPad';

/**
 * The input devices that belong to a pad. One pad can be several: an Xbox pad over Bluetooth also registers a keyboard
 * and a consumer-control device, whose keys are pad buttons and must not be typed on the host.
 */
export async function moonlightPadInputDeviceIds(): Promise<Array<number>> {
  const result: Array<number> = [];
  try {
    const all: Array<inputDevice.InputDeviceData> = [];
    for (const id of await inputDevice.getDeviceList()) { all.push(await inputDevice.getDeviceInfo(id)); }
    const pads: Array<inputDevice.InputDeviceData> = all.filter(
      (device: inputDevice.InputDeviceData): boolean => device.sources.includes('joystick'));
    for (const device of all) {
      if (pads.some((pad: inputDevice.InputDeviceData): boolean => pad.id === device.id ||
        (pad.vendor !== 0 && pad.vendor === device.vendor && pad.product === device.product &&
          device.name.startsWith(pad.name)))) {
        result.push(device.id);
      }
    }
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'pad device query failed');
  }
  return result;
}

/** Logs what the system exposes for connected pads: ids from Input Kit, and any motor that is not this device's own. */
export async function logMoonlightControllerCapabilities(): Promise<void> {
  try {
    const ids: Array<number> = await inputDevice.getDeviceList();
    for (const id of ids) {
      const device: inputDevice.InputDeviceData = await inputDevice.getDeviceInfo(id);
      if (device.sources.includes('joystick')) {
        hilog.info(DOMAIN, TAG, 'input device id=%{public}d name=%{public}s vendor=%{public}d product=%{public}d bus=%{public}d',
          device.id, device.name, device.vendor, device.product, device.bus);
      }
    }
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'input device query failed');
  }
  try {
    for (const motor of vibrator.getVibratorInfoSync()) {
      if (!motor.isLocalVibrator) {
        hilog.info(DOMAIN, TAG, 'external vibrator device=%{public}d vibrator=%{public}d name=%{public}s hd=%{public}s',
          motor.deviceId, motor.vibratorId, motor.deviceName, motor.isHdHapticSupported ? '1' : '0');
      }
    }
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'vibrator query failed');
  }
}
