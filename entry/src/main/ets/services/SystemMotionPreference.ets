import { accessibility } from '@kit.AccessibilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { APP_REDUCE_MOTION_KEY } from '../common/Theme';

/**
 * Mirrors the system's 减少动画 (accessibility animation reduction) into AppStorage under APP_REDUCE_MOTION_KEY, so
 * AppMotion and any @StorageProp see it and follow changes while the app runs. Both abilities call start(); the
 * listener is a static method, so it lives as long as the process and is never removed.
 */
export class SystemMotionPreference {
  private static listening: boolean = false;

  /** Named, as the accessibility API asks: an anonymous callback leaks and cannot be removed. */
  private static onReduceChanged(enabled: boolean): void {
    AppStorage.setOrCreate<boolean>(APP_REDUCE_MOTION_KEY, enabled === true);
  }

  static start(): void {
    let enabled: boolean = false;
    try {
      enabled = accessibility.isAnimationReduceEnabledSync();
    } catch (error) {
      hilog.warn(0x0000, 'SystemMotion', 'read animation reduce failed: %{public}s', String(error));
    }
    AppStorage.setOrCreate<boolean>(APP_REDUCE_MOTION_KEY, enabled);
    if (SystemMotionPreference.listening) { return; }
    try {
      accessibility.onAnimationReduceStateChange(SystemMotionPreference.onReduceChanged);
      SystemMotionPreference.listening = true;
    } catch (error) {
      hilog.warn(0x0000, 'SystemMotion', 'listen animation reduce failed: %{public}s', String(error));
    }
  }
}
