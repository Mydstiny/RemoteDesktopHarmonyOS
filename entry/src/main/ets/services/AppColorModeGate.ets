import { common, ConfigurationConstant } from '@kit.AbilityKit';

/**
 * Every ApplicationContext.setColorMode call is a configuration update that rebuilds every page (~250 ms on a Pad),
 * even when the mode is the one already set. Startup used to set the same light mode four more times after the home
 * page appeared (page show, synced theme from the cloud). Only this process changes the app-level colour mode, so a
 * repeat of the last mode it set is skipped.
 */
export class AppColorModeGate {
  private static applied: ConfigurationConstant.ColorMode | null = null;

  /** Returns true when the mode was handed to the system, false when it was already in effect. Throws as setColorMode does. */
  static apply(target: common.ApplicationContext, mode: ConfigurationConstant.ColorMode): boolean {
    if (AppColorModeGate.applied === mode) { return false; }
    target.setColorMode(mode);
    AppColorModeGate.applied = mode;
    return true;
  }
}
