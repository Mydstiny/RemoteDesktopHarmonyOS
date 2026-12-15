/**
 * PC window strip: Ctrl+Alt+← / Ctrl+Alt+→ move focus between the host list
 * and the independent session windows.
 *
 * The system keeps touchpad three- and four-finger swipes for itself (the
 * four-finger desktop slide is reserved for its own virtualization service),
 * so an application shortcut is the switch the app can own. It is registered
 * through inputConsumer 'hotkeyChange', which the input service consumes
 * before window dispatch: the combination never reaches the remote host.
 */
import { common } from '@kit.AbilityKit';
import { Router, window } from '@kit.ArkUI';
import { inputConsumer, KeyCode } from '@kit.InputKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  APP_WINDOW_MAIN_SLOT,
  AppWindowSwitchDirection,
  appWindowSwitchHotkeysWanted,
  appWindowSwitchSlots,
  appWindowSwitchTarget
} from './AppWindowSwitchPolicy';

const DOMAIN: number = 0x0000;
const TAG: string = 'AppWindowSwitch';

interface AppWindowSlot {
  win: window.Window;
  context: common.UIAbilityContext;
}

export interface AppMainWindowRoute {
  router: Router;
  isFocused: () => boolean;
}

export class AppWindowSwitchService {
  private static instance: AppWindowSwitchService | null = null;
  private main: AppWindowSlot | null = null;
  private readonly sessions: Map<string, AppWindowSlot> = new Map<string, AppWindowSlot>();
  private readonly registrationObservers: Set<() => void> = new Set<() => void>();
  private subscribed: boolean = false;
  private switching: boolean = false;
  private readonly previousOptions: inputConsumer.HotkeyOptions = {
    preKeys: [KeyCode.KEYCODE_CTRL_LEFT, KeyCode.KEYCODE_ALT_LEFT],
    finalKey: KeyCode.KEYCODE_DPAD_LEFT,
    isRepeat: false
  };
  private readonly nextOptions: inputConsumer.HotkeyOptions = {
    preKeys: [KeyCode.KEYCODE_CTRL_LEFT, KeyCode.KEYCODE_ALT_LEFT],
    finalKey: KeyCode.KEYCODE_DPAD_RIGHT,
    isRepeat: false
  };
  private readonly onPrevious = (_options: inputConsumer.HotkeyOptions): void => {
    void this.switchWindow('previous');
  };
  private readonly onNext = (_options: inputConsumer.HotkeyOptions): void => {
    void this.switchWindow('next');
  };

  static getInstance(): AppWindowSwitchService {
    if (AppWindowSwitchService.instance === null) {
      AppWindowSwitchService.instance = new AppWindowSwitchService();
    }
    return AppWindowSwitchService.instance;
  }

  registerMain(win: window.Window, context: common.UIAbilityContext): void {
    this.main = { win: win, context: context };
    this.notifyWindowRegistrations();
  }

  unregisterMain(win: window.Window | null): void {
    if (this.main !== null && (win === null || this.main.win === win)) {
      this.main = null;
      this.notifyWindowRegistrations();
    }
  }

  registerSession(id: string, win: window.Window, context: common.UIAbilityContext): void {
    const key: string = id.trim();
    if (key.length === 0 || key === APP_WINDOW_MAIN_SLOT) { return; }
    this.sessions.set(key, { win: win, context: context });
    this.refreshSubscription();
    this.notifyWindowRegistrations();
  }

  unregisterSession(id: string, win: window.Window): void {
    const key: string = id.trim();
    if (this.sessions.get(key)?.win === win) {
      this.sessions.delete(key);
      this.refreshSubscription();
      this.notifyWindowRegistrations();
    }
  }

  private notifyWindowRegistrations(): void {
    for (const check of Array.from(this.registrationObservers)) { check(); }
  }

  private refreshSubscription(): void {
    const wanted: boolean = appWindowSwitchHotkeysWanted(this.sessions.size);
    if (wanted === this.subscribed) { return; }
    if (wanted) {
      const previousOk: boolean = this.subscribe(this.previousOptions, this.onPrevious, 'ctrl+alt+left');
      const nextOk: boolean = this.subscribe(this.nextOptions, this.onNext, 'ctrl+alt+right');
      this.subscribed = previousOk || nextOk;
      return;
    }
    try { inputConsumer.off('hotkeyChange', this.previousOptions, this.onPrevious); } catch (_error) {}
    try { inputConsumer.off('hotkeyChange', this.nextOptions, this.onNext); } catch (_error) {}
    this.subscribed = false;
  }

  private subscribe(options: inputConsumer.HotkeyOptions,
    callback: (options: inputConsumer.HotkeyOptions) => void, label: string): boolean {
    try {
      inputConsumer.on('hotkeyChange', options, callback);
      hilog.info(DOMAIN, TAG, 'hotkey %{public}s registered', label);
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'hotkey %{public}s unavailable: %{public}s', label, JSON.stringify(err));
      return false;
    }
  }

  private focusedSlot(): string {
    if (this.main !== null && this.isFocused(this.main.win)) { return APP_WINDOW_MAIN_SLOT; }
    for (const entry of this.sessions.entries()) {
      if (this.isFocused(entry[1].win)) { return entry[0]; }
    }
    return '';
  }

  private isFocused(win: window.Window): boolean {
    try { return win.isFocused(); } catch (_error) { return false; }
  }

  private async switchWindow(direction: AppWindowSwitchDirection): Promise<void> {
    if (this.switching) { return; }
    const focused: string = this.focusedSlot();
    const target: string = appWindowSwitchTarget(
      appWindowSwitchSlots(Array.from(this.sessions.keys())), focused, direction);
    if (target.length === 0) { return; }
    const source: AppWindowSlot | undefined =
      focused === APP_WINDOW_MAIN_SLOT ? (this.main ?? undefined) : this.sessions.get(focused);
    if (source === undefined) { return; }
    this.switching = true;
    try {
      if (target === APP_WINDOW_MAIN_SLOT && this.main === null) {
        // The host list window was closed: bring EntryAbility back.
        await source.context.startAbility({
          bundleName: source.context.abilityInfo.bundleName, abilityName: 'EntryAbility'
        });
        return;
      }
      const destination: AppWindowSlot | undefined =
        target === APP_WINDOW_MAIN_SLOT ? (this.main ?? undefined) : this.sessions.get(target);
      if (destination === undefined) { return; }
      await this.bringForward(source.win, destination.win);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'switch %{public}s failed: %{public}s', direction, JSON.stringify(err));
    } finally {
      this.switching = false;
    }
  }

  private isWindowAlive(win: window.Window): boolean {
    try {
      const id: number = win.getWindowProperties().id;
      return typeof id === 'number' && id > 0;
    } catch (_error) {
      return false;
    }
  }

  isSessionWindowFocused(sessionWindowId: string): boolean {
    const slot: AppWindowSlot | undefined = this.sessions.get(sessionWindowId.trim());
    return slot !== undefined && this.isWindowAlive(slot.win) && this.isFocused(slot.win);
  }

  isMainWindowFocused(): boolean { return this.focusedSlot() === APP_WINDOW_MAIN_SLOT; }

  mainWindowRoute(): AppMainWindowRoute | null {
    const slot = this.main;
    if (slot === null || !this.isWindowAlive(slot.win)) { return null; }
    try {
      return {
        router: slot.win.getUIContext().getRouter(),
        isFocused: (): boolean => this.main === slot && this.isWindowAlive(slot.win) && this.isFocused(slot.win)
      };
    } catch (_error) { return null; }
  }

  hasFocusedOtherWindow(sessionWindowId: string): boolean {
    const ownerSlot = sessionWindowId === '' ? APP_WINDOW_MAIN_SLOT : sessionWindowId;
    const focused = this.focusedSlot();
    return focused !== '' && focused !== ownerSlot;
  }

  async focusSessionWindow(sessionWindowId: string): Promise<boolean> {
    const key: string = sessionWindowId.trim();
    if (key.length === 0) { return false; }
    const destination: AppWindowSlot | undefined = this.sessions.get(key);
    if (destination === undefined) { return false; }
    if (!this.isWindowAlive(destination.win)) {
      this.sessions.delete(key);
      this.refreshSubscription();
      return false;
    }
    const focused: string = this.focusedSlot();
    const source: AppWindowSlot | undefined =
      focused === APP_WINDOW_MAIN_SLOT ? (this.main ?? undefined) :
        (focused.length > 0 ? this.sessions.get(focused) : undefined);
    if (source !== undefined && source.win !== destination.win && this.isWindowAlive(source.win)) {
      try {
        await this.bringForward(source.win, destination.win);
        return true;
      } catch (err) {
        hilog.info(DOMAIN, TAG,
          'focusSessionWindow shift refused, falling back to showWindow id=%{public}s: %{public}s',
          key, JSON.stringify(err));
      }
    }
    try {
      try { await destination.win.restore(); } catch (_restoreErr) {}
      await destination.win.showWindow();
      if (!this.isWindowAlive(destination.win)) {
        this.sessions.delete(key);
        this.refreshSubscription();
        return false;
      }
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'focusSessionWindow failed id=%{public}s: %{public}s',
        key, JSON.stringify(err));
      if (!this.isWindowAlive(destination.win)) {
        this.sessions.delete(key);
        this.refreshSubscription();
      }
      return false;
    }
  }

  async focusWorkspaceMainWindow(sourceSessionWindowId: string): Promise<boolean> {
    const key: string = sourceSessionWindowId.trim();
    const source: AppWindowSlot | undefined = this.sessions.get(key);
    if (source === undefined || !this.isWindowAlive(source.win)) { return false; }
    const destination: window.Window | null =
      this.main !== null && this.isWindowAlive(this.main.win) ? this.main.win : null;
    if (!await this.focusMainWindow(key)) { return false; }
    if (await this.waitForWorkspaceMainFocus(key, source.win, destination)) { return true; }
    // A split pair refuses a focus shift and keeps the main window underneath; starting the main ability again
    // brings it over the pair.
    if (this.sessions.get(key) !== source || !this.isWindowAlive(source.win)) { return false; }
    try {
      await source.context.startAbility({ bundleName: source.context.abilityInfo.bundleName, abilityName: 'EntryAbility' });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'focusWorkspaceMainWindow startAbility failed: %{public}s', JSON.stringify(err));
      return false;
    }
    return await this.waitForWorkspaceMainFocus(key, source.win, destination);
  }

  private waitForWorkspaceMainFocus(sourceId: string, source: window.Window,
    requested: window.Window | null): Promise<boolean> {
    return new Promise<boolean>((resolve: (focused: boolean) => void): void => {
      let target: window.Window | null = requested;
      let watched: window.Window | null = null;
      let timeout: number = -1;
      let settled: boolean = false;
      const finish = (result: boolean): void => {
        if (settled) { return; }
        settled = true;
        this.registrationObservers.delete(check);
        if (timeout >= 0) { clearTimeout(timeout); }
        try { watched?.off('windowEvent', onWindowEvent); } catch (_error) {}
        resolve(result);
      };
      const check = (): void => {
        if (settled) { return; }
        const main: window.Window | null = this.main?.win ?? null;
        if (this.sessions.get(sourceId)?.win !== source || !this.isWindowAlive(source) ||
          (target !== null && main !== target)) {
          finish(false);
          return;
        }
        if (main === null || !this.isWindowAlive(main)) { return; }
        target = main;
        if (this.isFocused(main)) { finish(true); return; }
        if (watched === null) {
          watched = main;
          try { main.on('windowEvent', onWindowEvent); } catch (_error) { /* The deadline samples focus once. */ }
        }
      };
      const onWindowEvent = (event: window.WindowEventType): void => {
        if (event === window.WindowEventType.WINDOW_DESTROYED) { finish(false); }
        else if (event === window.WindowEventType.WINDOW_ACTIVE) { check(); }
      };
      this.registrationObservers.add(check);
      check();
      if (!settled) {
        timeout = setTimeout((): void => { check(); finish(false); }, 800);
      }
    });
  }

  async focusMainWindow(sourceSessionWindowId: string = ''): Promise<boolean> {
    const sourceKey: string = sourceSessionWindowId.trim();
    const source: AppWindowSlot | undefined = sourceKey.length > 0 ?
      this.sessions.get(sourceKey) : undefined;
    if (this.main !== null && this.isWindowAlive(this.main.win)) {
      if (source !== undefined && source.win !== this.main.win &&
        this.isWindowAlive(source.win) && this.isFocused(source.win)) {
        try {
          await this.bringForward(source.win, this.main.win);
          return true;
        } catch (err) {
          hilog.info(DOMAIN, TAG, 'focusMainWindow shift refused, falling back to showWindow: %{public}s',
            JSON.stringify(err));
        }
      }
      try {
        try { await this.main.win.restore(); } catch (_restoreErr) {}
        await this.main.win.showWindow();
        return this.isWindowAlive(this.main.win);
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'focusMainWindow showWindow failed: %{public}s', JSON.stringify(err));
      }
    }
    if (source !== undefined) {
      try {
        await source.context.startAbility({
          bundleName: source.context.abilityInfo.bundleName,
          abilityName: 'EntryAbility'
        });
        return true;
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'focusMainWindow startAbility failed: %{public}s', JSON.stringify(err));
      }
    }
    return false;
  }

  private async bringForward(source: window.Window, destination: window.Window): Promise<void> {
    const sourceId: number = source.getWindowProperties().id;
    const destinationId: number = destination.getWindowProperties().id;
    try {
      await window.shiftAppWindowFocus(sourceId, destinationId);
      return;
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'focus shift refused, restoring target: %{public}s', JSON.stringify(err));
    }
    // A minimized target cannot take focus until it is restored.
    try { await destination.restore(); } catch (_error) {}
    await window.shiftAppWindowFocus(sourceId, destinationId);
  }
}
