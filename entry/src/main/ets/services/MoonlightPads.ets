/** The pads connected to this device, what the user chose for each, and where the host's vibration goes. */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { inputDevice } from '@kit.InputKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { vibrator } from '@kit.SensorServiceKit';
import rdpnapi from 'librdpnapi.so';
import {
  MoonlightPadIdentity, MoonlightPadSettings, defaultMoonlightPadSettings, identifyMoonlightPad,
  moonlightPadVibrationLevel, parseMoonlightPadSettings
} from './MoonlightControllerBrandPolicy';

const DOMAIN: number = 0x0014;
const TAG: string = 'MoonlightPad';
const STORE: string = 'RemoteDesktopMoonlightPads';
/** Linux input bus numbers, which Input Kit passes through. */
const BUS_USB: number = 3;
const BUS_BLUETOOTH: number = 5;

export interface MoonlightPad {
  deviceId: number;
  name: string;
  vendor: number;
  product: number;
  link: 'usb' | 'bluetooth' | 'other';
  identity: MoonlightPadIdentity;
}

export async function connectedMoonlightPads(): Promise<MoonlightPad[]> {
  const pads: MoonlightPad[] = [];
  try {
    for (const id of await inputDevice.getDeviceList()) {
      const device: inputDevice.InputDeviceData = await inputDevice.getDeviceInfo(id);
      if (!device.sources.includes('joystick')) { continue; }
      // One pad, one entry: the same pad can register more than one joystick.
      if (pads.some((pad: MoonlightPad): boolean => pad.vendor === device.vendor &&
        pad.product === device.product && pad.name === device.name)) { continue; }
      pads.push({
        deviceId: id, name: device.name, vendor: device.vendor, product: device.product,
        link: device.bus === BUS_USB ? 'usb' : device.bus === BUS_BLUETOOTH ? 'bluetooth' : 'other',
        identity: identifyMoonlightPad(device.vendor, device.product, device.name)
      });
    }
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'pad list failed');
  }
  return pads;
}

/** One model shares its settings: the ids the system gives do not tell two pads of a kind apart. */
function settingsKey(pad: MoonlightPad): string {
  return pad.vendor.toString(16) + ':' + pad.product.toString(16) + ':' + pad.identity.brand;
}

export function loadMoonlightPadSettings(context: common.Context, pad: MoonlightPad): MoonlightPadSettings {
  try {
    const raw = preferences.getPreferencesSync(context, { name: STORE }).getSync(settingsKey(pad), '');
    return parseMoonlightPadSettings(typeof raw === 'string' ? raw : '');
  } catch (_error) {
    return defaultMoonlightPadSettings();
  }
}

export function saveMoonlightPadSettings(context: common.Context, pad: MoonlightPad,
  settings: MoonlightPadSettings): boolean {
  try {
    const prefs = preferences.getPreferencesSync(context, { name: STORE });
    prefs.putSync(settingsKey(pad), JSON.stringify(settings));
    prefs.flushSync();
    return true;
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'pad settings not saved');
    return false;
  }
}

export function applyMoonlightPadSettings(settings: MoonlightPadSettings): void {
  try {
    rdpnapi.moonlightConfigureController({
      type: settings.type, swapFaceAB: settings.swapFaceAB, swapFaceXY: settings.swapFaceXY,
      stickDeadzone: settings.stickDeadzone, triggerDeadzone: settings.triggerDeadzone
    });
  } catch (_error) {
    hilog.warn(DOMAIN, TAG, 'pad settings not applied');
  }
}

export type MoonlightPadMotor = 'pad' | 'device' | 'none';

interface MotorChoice {
  kind: MoonlightPadMotor;
  deviceId: number;
  vibratorId: number;
  fine: boolean;
}

/** The pad's own motor when the system offers it, else this device's. */
function chooseMotor(pad: MoonlightPad | null): MotorChoice {
  const none: MotorChoice = { kind: 'none', deviceId: -1, vibratorId: 0, fine: false };
  try {
    const all: vibrator.VibratorInfo[] = vibrator.getVibratorInfoSync();
    const outside: vibrator.VibratorInfo[] = all.filter((one: vibrator.VibratorInfo): boolean => !one.isLocalVibrator);
    const own: vibrator.VibratorInfo | undefined = pad === null ? undefined : outside.find(
      (one: vibrator.VibratorInfo): boolean => one.deviceId === pad.deviceId || one.deviceName === pad.name);
    const local: vibrator.VibratorInfo | undefined =
      all.find((one: vibrator.VibratorInfo): boolean => one.isLocalVibrator);
    const chosen: vibrator.VibratorInfo | undefined = own ?? local;
    return chosen === undefined ? none : {
      kind: own !== undefined ? 'pad' : 'device', deviceId: chosen.deviceId, vibratorId: chosen.vibratorId,
      fine: chosen.isHdHapticSupported
    };
  } catch (_error) {
    return none;
  }
}

export function moonlightPadMotor(pad: MoonlightPad | null): MoonlightPadMotor { return chooseMotor(pad).kind; }

const POLL_MS: number = 50;
/** One vibration is asked for longer than the gap to the next, so a steady one has no seams. */
const PULSE_MS: number = 600;
const RENEW_MS: number = 450;
/** A motor without fine control is only on or off: below this it stays off rather than buzz at full strength. */
const COARSE_ON: number = 0.25;

/** Plays the host's vibration while a stream runs. */
export class MoonlightPadRumble {
  private timer: number = -1;
  private motor: MotorChoice = { kind: 'none', deviceId: -1, vibratorId: 0, fine: false };
  private strength: number = 1;
  private level: number = 0;
  private startedAt: number = 0;

  /** Starts, or takes a change of pad or settings. */
  start(pad: MoonlightPad, settings: MoonlightPadSettings): void {
    this.motor = chooseMotor(pad);
    this.strength = settings.vibrationStrength;
    if (!settings.vibration || settings.vibrationStrength <= 0 || this.motor.kind === 'none') {
      this.stop();
      return;
    }
    if (this.timer < 0) { this.timer = setInterval((): void => { this.tick(); }, POLL_MS); }
  }

  stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
    this.play(0);
  }

  /** 「试一下」 */
  test(pad: MoonlightPad, strength: number): void {
    this.motor = chooseMotor(pad);
    this.vibrate(strength);
  }

  private tick(): void {
    try {
      const now = rdpnapi.moonlightReadController();
      this.play(now.connected ? moonlightPadVibrationLevel(now.lowRumble, now.highRumble, now.leftTriggerRumble,
        now.rightTriggerRumble, this.strength) : 0);
    } catch (_error) {
      this.stop();
    }
  }

  private play(wanted: number): void {
    const level: number = this.motor.fine ? wanted : (wanted >= COARSE_ON ? 1 : 0);
    if (level === 0) {
      if (this.level > 0) {
        this.level = 0;
        vibrator.stopVibration(this.motorParam()).catch((): void => {});
      }
      return;
    }
    if (Math.abs(level - this.level) < 0.08 && Date.now() - this.startedAt < RENEW_MS) { return; }
    this.vibrate(level);
  }

  private motorParam(): vibrator.VibratorInfoParam {
    return { deviceId: this.motor.deviceId, vibratorId: this.motor.vibratorId };
  }

  private vibrate(level: number): void {
    this.level = level;
    this.startedAt = Date.now();
    const attribute: vibrator.VibrateAttribute = {
      id: this.motor.vibratorId, deviceId: this.motor.deviceId, usage: 'simulateReality'
    };
    try {
      if (this.motor.fine) {
        const pattern: vibrator.VibrateFromPattern = {
          type: 'pattern',
          pattern: new vibrator.VibratorPatternBuilder().addContinuousEvent(0, PULSE_MS,
            { intensity: Math.max(1, Math.round(level * 100)), frequency: 50 }).build()
        };
        vibrator.startVibration(pattern, attribute).catch((): void => { this.level = 0; });
        return;
      }
      const plain: vibrator.VibrateTime = { type: 'time', duration: PULSE_MS };
      vibrator.startVibration(plain, attribute).catch((): void => { this.level = 0; });
    } catch (_error) {
      this.level = 0;
    }
  }
}
