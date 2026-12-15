import { CryptoAutoLockService } from '../services/CryptoAutoLockService';
import { AbilityConstant, bundleManager, Configuration, UIAbility, Want, wantConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HarmonyI18nBridge } from '../services/i18n/HarmonyI18nBridge';
import { t } from '../services/i18n/I18nService';
import {
  RemoteSessionWindowCoordinator,
  RemoteSessionWindowRecord
} from '../services/RemoteSessionWindowCoordinator';
import { LiteModeStore } from '../services/lite/LiteModeStore';
import { recordDiagnosticAppLifecycleEvent } from '../services/DiagnosticCaptureRuntime';
import { AppWindowSwitchService } from '../services/AppWindowSwitchService';
import { SystemMotionPreference } from '../services/SystemMotionPreference';
import { SessionBackgroundCoordinator, sessionBackgroundNoticeText } from '../services/SessionBackgroundCoordinator';

const DOMAIN: number = 0x0025;
const TAG: string = 'RemoteSessionAbility';

interface RemoteSessionWindowStorageState {
  sessionWindowId: string;
  sessionWindowBackground: boolean;
  sessionWindowFullscreen: boolean;
  sessionWindowDirectLoad: boolean;
  sessionWindowStartupError: string;
}

export default class RemoteSessionAbility extends UIAbility {
  private sessionWindowId: string = '';
  private windowStage: window.WindowStage | null = null;
  private uiStorage: LocalStorage | null = null;
  private released: boolean = false;
  private releasePromise: Promise<void> | null = null;
  private closeWindow: window.Window | null = null;
  // API 15+: this callback is the explicit title-bar close request, not stage destruction.
  private readonly onUserWindowClose = async (): Promise<boolean> => {
    // A manual close asks about the host's next window before the session ends (PC window restore).
    if (!this.released && this.sessionWindowId.length > 0 &&
      !await RemoteSessionWindowCoordinator.getInstance().beforeUserClose(this.sessionWindowId)) {
      // Kept, or handed to the background (which closes the window itself).
      return true;
    }
    await this.releaseRuntime();
    return false;
  };
  private readonly terminateOwnedWindow = (): void => {
    if (this.released) { return; }
    this.released = true;
    void this.context.terminateSelf();
  };
  private diagnosticLifecycleGeneration: number = 0;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // Initialize i18n early.
    HarmonyI18nBridge.initEarly(this.context, this.context.config);
    // The system's 减少动画 setting, for AppMotion; read before the first page builds.
    SystemMotionPreference.start();
    // 精简设置: read before the first frame, so the home page never starts in the wrong form.
    LiteModeStore.getInstance().load(this.context);
    const raw: Object | undefined = want.parameters?.['sessionWindowId'];
    const id: string = typeof raw === 'string' ? raw.trim() : '';
    const coordinator = RemoteSessionWindowCoordinator.getInstance();
    const record: RemoteSessionWindowRecord | null = coordinator.activate(id);
    if (record === null || !coordinator.registerTargetCloser(id, this.terminateOwnedWindow)) {
      hilog.error(DOMAIN, TAG, 'missing or expired session window launch');
      void this.context.terminateSelf();
      return;
    }
    this.sessionWindowId = id;
    hilog.info(DOMAIN, TAG, 'created target=%{public}s protocol=%{public}s',
      record.request.target, record.request.protocol);
  }

  async onContinue(_parameters: Record<string, Object>): Promise<AbilityConstant.OnContinueResult> {
    return AbilityConstant.OnContinueResult.REJECT;
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    this.windowStage = windowStage;
    const coordinator = RemoteSessionWindowCoordinator.getInstance();
    const record: RemoteSessionWindowRecord | null = coordinator.resolve(this.sessionWindowId);
    if (record === null) {
      hilog.error(DOMAIN, TAG, 'window stage created after session launch expired');
      await this.context.terminateSelf();
      return;
    }
    const initialStorage: RemoteSessionWindowStorageState = {
      sessionWindowId: this.sessionWindowId,
      sessionWindowBackground: false,
      sessionWindowFullscreen: false,
      sessionWindowDirectLoad: true,
      sessionWindowStartupError: ''
    };
    const storage: LocalStorage = new LocalStorage(initialStorage);
    this.uiStorage = storage;
    const mainWindow: window.Window = windowStage.getMainWindowSync();
    const nativeWindowId: number = mainWindow.getWindowProperties().id;
    if (!coordinator.registerNativeWindow(this.sessionWindowId, nativeWindowId, this.terminateOwnedWindow)) { return; }
    this.closeWindow = mainWindow;
    try { mainWindow.on('windowWillClose', this.onUserWindowClose); }
    catch (_error) { hilog.warn(DOMAIN, TAG, 'title-bar close intent unavailable; use the session disconnect control'); }
    AppWindowSwitchService.getInstance().registerSession(this.sessionWindowId, mainWindow, this.context);
    let direct: boolean;
    try {
      direct = await this.loadSessionWindowPage(windowStage, storage, record);
      if (this.windowStage !== windowStage) { return; }
      HarmonyI18nBridge.applyRuntimeLanguage(this.context);
    } catch (err) {
      if (this.windowStage !== windowStage) { return; }
      hilog.error(DOMAIN, TAG, 'bootstrap load failed: %{public}s', JSON.stringify(err));
      coordinator.failBeforeReady(this.sessionWindowId, 'bootstrap-load-failed');
      return;
    }
    // Window-mutating APIs can report 1300002 before content exists. Apply the
    // complete PC contract exactly once after loadContent; StartOptions owns
    // the initial rect and min constraints.
    try {
      await windowStage.setSupportedWindowModes([
        bundleManager.SupportWindowMode.FULL_SCREEN,
        bundleManager.SupportWindowMode.SPLIT,
        bundleManager.SupportWindowMode.FLOATING
      ], false);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'supported window modes failed: %{public}s', JSON.stringify(err));
    }
    if (this.windowStage !== windowStage) { return; }
    await this.configureSessionWindow(mainWindow, record.request.title);
    if (this.windowStage !== windowStage) { return; }
    record.frameController.attach(mainWindow, (fullscreen: boolean): void => {
      storage.set<boolean>('sessionWindowFullscreen', fullscreen);
    });
    if (direct) {
      const alreadyReady: boolean = coordinator.isContentReady(record.id);
      coordinator.markPageReady(record.id);
      if (alreadyReady) { void coordinator.promoteTargetWindow(record.id); }
    }
  }

  private async loadSessionWindowPage(stage: window.WindowStage, storage: LocalStorage,
    record: RemoteSessionWindowRecord): Promise<boolean> {
    const coordinator = RemoteSessionWindowCoordinator.getInstance();
    let prepared: boolean = false;
    try { prepared = await coordinator.preparePageRestore(record.id); } catch (_error) {}
    if (this.windowStage !== stage) { return false; }
    if (!prepared || coordinator.resolve(record.id) !== record) {
      await this.loadSessionWindowError(stage, storage, 'prepare');
      return false;
    }
    try {
      await stage.loadContent(record.page, storage);
      return this.windowStage === stage;
    } catch (err) {
      if (this.windowStage !== stage) { return false; }
      if (coordinator.isContentReady(record.id)) { return true; }
      hilog.warn(DOMAIN, TAG, 'session page load failed: %{public}s', JSON.stringify(err));
      try { await this.loadSessionWindowError(stage, storage, 'load'); }
      finally {
        if (this.windowStage === stage) { coordinator.failBeforeReady(record.id, 'target-route-load-failed'); }
      }
      return false;
    }
  }

  private async loadSessionWindowError(stage: window.WindowStage, storage: LocalStorage, reason: string): Promise<void> {
    storage.set<boolean>('sessionWindowDirectLoad', false);
    storage.set<string>('sessionWindowStartupError', reason);
    await stage.loadContent('pages/RemoteSessionWindowBootstrap', storage);
  }

  private async configureSessionWindow(mainWindow: window.Window, title: string): Promise<void> {
    const labels: string[] = ['title move', 'resize by drag', 'focusable', 'touchable', 'layout', 'title'];
    const pending: Promise<void>[] = [
      Promise.resolve().then((): void => mainWindow.setWindowTitleMoveEnabled(true)),
      Promise.resolve().then((): Promise<void> => mainWindow.setResizeByDragEnabled(true)),
      Promise.resolve().then((): Promise<void> => mainWindow.setWindowFocusable(true)),
      Promise.resolve().then((): Promise<void> => mainWindow.setWindowTouchable(true)),
      Promise.resolve().then((): Promise<void> => mainWindow.setWindowLayoutFullScreen(false)),
      Promise.resolve().then((): Promise<void> =>
        mainWindow.setWindowTitle(title.length > 0 ? title : t('common.ability.remote_session_title', undefined, '远程会话')))
    ];
    const settled = await Promise.allSettled(pending);
    for (let index: number = 0; index < settled.length; index++) {
      const result = settled[index];
      if (result.status === 'rejected') {
        hilog.warn(DOMAIN, TAG, 'window setting %{public}s failed: %{public}s', labels[index], JSON.stringify(result.reason));
      }
    }
  }

  onWindowStageDestroy(): void {
    this.detachWindowUi();
    RemoteSessionWindowCoordinator.getInstance().detachPresentation(this.sessionWindowId, this.terminateOwnedWindow);
  }

  private detachWindowUi(): void {
    const closingWindow: window.Window | null = this.closeWindow;
    this.closeWindow = null;
    this.windowStage = null;
    this.uiStorage = null;
    if (closingWindow === null) { return; }
    try { closingWindow.off('windowWillClose', this.onUserWindowClose); } catch (_error) {}
    AppWindowSwitchService.getInstance().unregisterSession(this.sessionWindowId, closingWindow);
  }

  private readonly autoLockInstance: string = Date.now().toString() + Math.random().toString();

  onForeground(): void {
    recordDiagnosticAppLifecycleEvent('state', 'foreground',
      ++this.diagnosticLifecycleGeneration, 11);
    CryptoAutoLockService.getInstance().windowForeground(this.autoLockWindowName());
    this.uiStorage?.set<boolean>('sessionWindowBackground', false);
    void SessionBackgroundCoordinator.getInstance().resumeForeground(this.context).then((): void => {
      this.showSessionBackgroundNotice();
    });
    // A PC mission can be restored through the system task/window switcher
    // after the primary EntryAbility has been brought to the front.  The
    // mission callback alone does not guarantee that an application main
    // window is the top WMS surface, so re-assert the same foreground
    // promotion used at content-ready.  The coordinator keeps this fenced to
    // a live, content-ready record and no-ops during early lifecycle turns.
    if (this.sessionWindowId.length > 0) {
      void RemoteSessionWindowCoordinator.getInstance().promoteTargetWindow(
        this.sessionWindowId);
    }
  }

  private showSessionBackgroundNotice(): void {
    const text: string = sessionBackgroundNoticeText(
      SessionBackgroundCoordinator.getInstance().takeNotice(this.context));
    if (text.length === 0 || this.windowStage === null) { return; }
    try {
      this.windowStage.getMainWindowSync().getUIContext().getPromptAction().showToast({ message: text, duration: 4000 });
    } catch (_error) {
      hilog.warn(DOMAIN, TAG, 'session background notice not shown');
    }
  }

  onWillBackground(): void {
    recordDiagnosticAppLifecycleEvent('state', 'background',
      ++this.diagnosticLifecycleGeneration, 12);
    this.uiStorage?.set<boolean>('sessionWindowBackground', true);
  }

  onBackground(): void {
    recordDiagnosticAppLifecycleEvent('state', 'background',
      ++this.diagnosticLifecycleGeneration, 13);
    CryptoAutoLockService.getInstance().windowBackground(this.autoLockWindowName());
    this.uiStorage?.set<boolean>('sessionWindowBackground', true);
    SessionBackgroundCoordinator.getInstance().noteBackground(this.context);
  }

  private autoLockWindowName(): string {
    return 'session:' + this.context.abilityInfo.name + ':' + this.autoLockInstance;
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    HarmonyI18nBridge.onSystemConfigurationUpdate(this.context, newConfig);
  }

  async onDestroy(): Promise<void> {
    SessionBackgroundCoordinator.getInstance().forgetAbility(this.context);
    CryptoAutoLockService.getInstance().windowBackground(this.autoLockWindowName());
    this.detachWindowUi();
    this.released = true;
    try {
      await RemoteSessionWindowCoordinator.getInstance().closeDestroyedPresentation(
        this.sessionWindowId, this.terminateOwnedWindow);
    } catch (_error) { hilog.warn(DOMAIN, TAG, 'independent session close failed during Ability destruction'); }
  }

  private async releaseRuntime(): Promise<void> {
    if (this.releasePromise !== null) { await this.releasePromise; return; }
    if (this.released || this.sessionWindowId.length === 0) { return; }
    this.released = true;
    const pending = RemoteSessionWindowCoordinator.getInstance().closeAndWait(this.sessionWindowId)
      .then((): void => { hilog.info(DOMAIN, TAG, 'released independent session window'); });
    this.releasePromise = pending;
    await pending;
  }
}
