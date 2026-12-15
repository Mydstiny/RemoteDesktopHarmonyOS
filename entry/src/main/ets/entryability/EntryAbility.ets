import { CRYPTO_AUTO_LOCK_MAIN_WINDOW, CryptoAutoLockService } from '../services/CryptoAutoLockService';
import { recoverSshStoreCryptoTransition } from '../services/ssh/SshStoreCryptoTransition';
import { LocalBackupService } from '../services/LocalBackupService';
import { CURRENT_RELEASE_VERSION } from '../services/ReleaseNotesRegistry';
import { SYSTEM_TRANSFER_ENABLED } from '../services/SystemTransferPolicy';
import { DiagnosticAutoFeedbackStore } from '../services/DiagnosticAutoFeedbackStore';
import { runVncMediaProbeFromWant } from '../services/VncMediaRuntimeProbe';
import { ConnectionJournal } from '../services/ConnectionJournal';
import { SessionBackgroundCoordinator, sessionBackgroundNoticeText } from '../services/SessionBackgroundCoordinator';

import { LiteModeStore } from '../services/lite/LiteModeStore';
/**
 * EntryAbility.ets — 应用入口 UIAbility
 *
 * HarmonyOS 6 沉浸式窗口 + 主题初始化。
 * 网络权限由系统授予；移动端握姿权限由主机页首屏渲染后异步申请。
 */
import {
  AbilityConstant,
  bundleManager,
  common,
  ConfigurationConstant,
  UIAbility,
  Want,
  wantConstant,
  Configuration
} from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { UIContext, window } from '@kit.ArkUI';
import { buffer } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { KeyVaultService } from '../services/KeyVaultService';
import {
  TOUCHPAD_GESTURE_SCHEME_KEY,
  resolveStoredTouchpadGestureScheme
} from '../services/TouchGestureTimingPolicy';
import { HostSyncService } from '../services/HostSyncService';
import { DataCrypto } from '../services/DataCrypto';
import {
  CloudSyncCoordinator,
  CloudSyncOperationResult
} from '../services/CloudSyncCoordinator';
import { cloudFirstTablesForSelectionFinalization } from '../services/CloudSyncCoordinatorPolicy';
import { CloudStore } from '../services/CloudStore';
import { AccountSessionLease } from '../services/AccountScopePolicy';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { BreakpointUtil } from '../utils/BreakpointUtil';
import { ExtensionLoader } from '../services/ExtensionLoader';
import { RemoteSessionWindowCoordinator } from '../services/RemoteSessionWindowCoordinator';
import { FOCUS_SESSION_WINDOW_PARAM } from '../services/SessionWindowFocusParam';
import { scheduleTransferArtifactMaintenance } from '../services/TransferArtifactMaintenance';
import { recordDiagnosticAppLifecycleEvent } from '../services/DiagnosticCaptureRuntime';
import { AppFaultHistoryService } from '../services/AppFaultHistoryService';
import { AppWindowSwitchService } from '../services/AppWindowSwitchService';
import { GuideVisibilityService } from '../services/GuideVisibilityService';
import { RemoteKeyboardSettingsService } from '../services/RemoteKeyboardSettingsService';
import {
  DEFAULT_DARK_HALO_COLOR,
  DEFAULT_LIGHT_HALO_COLOR,
  HALO_COLOR_DARK_KEY,
  HALO_COLOR_LEGACY_KEY,
  HALO_COLOR_LIGHT_KEY,
  resolveStoredHaloColorForTheme
} from '../services/HaloColorPolicy';
import {
  PERSONALIZATION_DEFAULTS_FRESH_INSTALL_KEY,
  PERSONALIZATION_DEFAULTS_PROFILE_VERSION,
  PERSONALIZATION_DEFAULTS_PROFILE_VERSION_KEY,
  PersonalizationDefaultsProfile,
  resolvePersonalizationDefaultsProfile
} from '../services/PersonalizationDefaultsPolicy';
import { startupContentPathForAttempt } from '../services/AppStartupPolicy';
import { StartupSignIn } from '../services/StartupSignIn';
import { StartupVeil } from '../components/startup/StartupVeil';
import { StartupQuietGate } from '../services/StartupQuietGate';
import { SystemMotionPreference } from '../services/SystemMotionPreference';
import { AppCloneContext } from '../services/AppCloneContext';
import { HostDeletionCascadeService } from '../services/HostDeletionCascadeService';
import { HarmonyI18nBridge } from '../services/i18n/HarmonyI18nBridge';
import { t } from '../services/i18n/I18nService';
import auth from '@hw-agconnect/auth';
import { AppColorModeGate } from '../services/AppColorModeGate';

const DOMAIN = 0x0000;
const TAG = 'EntryAbility';

// AppStorage key: 标识应用正在进入后台 (用于 RemoteDesktop 区分 home gesture vs explicit exit)
const BG_FLAG_KEY = 'remoteDesktopBgFlag';
const ENV_COLOR_MODE_UNKNOWN = -1;
const ENV_COLOR_MODE_LIGHT = 0;
const ENV_COLOR_MODE_DARK = 1;


export default class EntryAbility extends UIAbility {
  private windowStage: window.WindowStage | null = null;
  private avoidAreaCallback: ((data: window.AvoidAreaOptions) => void) | null = null;
  private foregroundCloudResumePromise: Promise<void> | null = null;
  private diagnosticLifecycleGeneration: number = 0;

  /**
   * Foreground recovery is Ability-owned so a pending account/cloud barrier
   * cannot depend on the user revisiting HostListPage. Re-register the fenced
   * core baseline first; CloudStore may then recover an explicitly selected
   * optional Moonlight table. A failed optional registration leaves
   * cloudAvailable true only when the legacy eight-table baseline was safely
   * re-asserted, so the following pull remains backward compatible.
   */
  private resumeCloudAfterForeground(): void {
    if (this.foregroundCloudResumePromise !== null) { return; }
    const cloud: CloudStore = CloudStore.getInstance();
    const operation: Promise<void> = (async (): Promise<void> => {
      // A permission dialog blocked immediately after Account Kit login leaves
      // the account in a local-only validating store. Recover that identity and
      // rebind first; setDistributedTables alone cannot repair the old store.
      await AccountSessionCoordinator.getInstance()
        .resumePendingCloudBindingAfterForeground();
      const lease: AccountSessionLease | null =
        cloud.currentAccountLease();
      if (lease === null || !cloud.isLeaseCurrent(lease)) { return; }
      const coreReady: boolean = cloud.isCloudAvailable()
        ? true : await cloud.retryCloudRegistration();
      if (!coreReady || !cloud.isCloudAvailable() ||
          !cloud.isLeaseCurrent(lease)) {
        return;
      }
      const startupRequired: boolean =
        !cloud.hasCloudBootstrapCompleted();
      const result: CloudSyncOperationResult =
        startupRequired
          ? await CloudSyncCoordinator.getInstance().requestStartupPull()
          : await CloudSyncCoordinator.getInstance().requestForegroundPull();
      if (!cloud.isLeaseCurrent(lease)) { return; }
      const finalizedTables: string[] =
        cloudFirstTablesForSelectionFinalization(
          result.ok, result.tables, result.failedTables);
      if (finalizedTables.length > 0 &&
          !cloud.resumeSelectionReenableAfterCloudFirst(
            finalizedTables)) {
        hilog.warn(DOMAIN, TAG,
          'foreground cloud-first completed; selection barriers remain fail-closed');
      }
      hilog.info(DOMAIN, TAG,
        'foreground cloud recovery startup=%{public}s ok=%{public}s tables=%{public}s failed=%{public}s',
        startupRequired.toString(),
        result.ok.toString(), result.tables.join(','),
        result.failedTables.join(','));
    })();
    this.foregroundCloudResumePromise = operation;
    void operation.then((): void => {
      if (this.foregroundCloudResumePromise === operation) {
        this.foregroundCloudResumePromise = null;
      }
    }, (error: Error): void => {
      if (this.foregroundCloudResumePromise === operation) {
        this.foregroundCloudResumePromise = null;
      }
      hilog.warn(DOMAIN, TAG,
        'foreground cloud recovery failed: %{public}s',
        JSON.stringify(error));
    });
  }

  // Session owners release transports on explicit exit or account/trust revocation.
  // Ability/stage destruction owns presentation only; it must not launch a
  // process-wide asynchronous teardown that can retire a successor session.

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // Nice-to-have startup work (WebView prewarm and the like) waits for the home page.
    StartupQuietGate.beginColdStart();
    // Initialize app language before any UI or toast renders.
    HarmonyI18nBridge.initEarly(this.context, this.context.config);
    // The system's 减少动画 setting, for AppMotion; read before the first page builds.
    SystemMotionPreference.start();
    // Watch system faults from launch. Load historical rows on first use or once the home page settles.
    AppFaultHistoryService.init(this.context, true);
    StartupQuietGate.whenSettled((): void => { AppFaultHistoryService.prewarm(); });
    // 连接记录 for the AI chat's reports, per signed-in account.
    ConnectionJournal.init(this.context, (): string => {
      const scope = AccountSessionCoordinator.getInstance().currentScope();
      return scope.ownerScopeId.trim() === '' ? 'device-local' : scope.ownerScopeId;
    }, true);
    StartupQuietGate.whenSettled((): void => { ConnectionJournal.prewarm(); });
    // 「连接失败时提示发送诊断日志」 off also stops the in-memory flight recorder.
    DiagnosticAutoFeedbackStore.getInstance().applyToRuntime(this.context);
    // 精简设置: read before the first frame, so the home page never starts in the wrong form.
    LiteModeStore.getInstance().load(this.context);
    // Unified host/profile/session deletion cascade (WP-4e, P2-14).
    HostDeletionCascadeService.getInstance().install(this.context);
    try {
      const appClone: AppCloneContext = AppCloneContext.getInstance();
      appClone.init(this.context);
      // 读取系统颜色模式 (必须在 setColorMode 前 + AppStorage 初始化在前)
      const sysColorMode: number = this.context.config.colorMode ?? 0;
      const sysDark: boolean = sysColorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
      let followSystem: boolean = true;
      let savedTheme: string = sysDark ? 'dark' : 'light';
      let savedAccent: string = '#007DFF';
      let savedHalo: string = '';
      let savedLightHalo: string = '';
      let savedDarkHalo: string = '';
      let savedWallpaper: string = sysDark ? '#1A1A2E' : '#FFFFFF';
      try {
        const prefs = preferences.getPreferencesSync(this.context, { name: 'RemoteDesktopAppPrefs' });
        const storedProfileVersion: number =
          prefs.getSync(PERSONALIZATION_DEFAULTS_PROFILE_VERSION_KEY, 0) as number;
        const profile: PersonalizationDefaultsProfile = resolvePersonalizationDefaultsProfile(
          storedProfileVersion,
          prefs.getSync(PERSONALIZATION_DEFAULTS_FRESH_INSTALL_KEY, false) as boolean,
          prefs.hasSync('firstLaunch'));
        if (!Number.isFinite(storedProfileVersion) ||
          storedProfileVersion < PERSONALIZATION_DEFAULTS_PROFILE_VERSION) {
          prefs.putSync(PERSONALIZATION_DEFAULTS_PROFILE_VERSION_KEY, profile.version);
          prefs.putSync(PERSONALIZATION_DEFAULTS_FRESH_INSTALL_KEY, profile.freshInstall);
          prefs.flushSync();
        }
        AppStorage.setOrCreate<boolean>(PERSONALIZATION_DEFAULTS_FRESH_INSTALL_KEY,
          profile.freshInstall);
        followSystem = prefs.getSync('followSystem', true) as boolean;
        const prefTheme: string = prefs.getSync('currentTheme', savedTheme) as string;
        if (prefTheme === 'dark' || prefTheme === 'light') { savedTheme = prefTheme; }
        const prefAccent: string = prefs.getSync('accentColor', '') as string;
        const prefHalo: string = prefs.getSync(HALO_COLOR_LEGACY_KEY, '') as string;
        const prefLightHalo: string = prefs.getSync(HALO_COLOR_LIGHT_KEY, '') as string;
        const prefDarkHalo: string = prefs.getSync(HALO_COLOR_DARK_KEY, '') as string;
        const prefWallpaper: string = prefs.getSync('wallpaperColor', '') as string;
        if (prefAccent.length > 0) { savedAccent = prefAccent; }
        if (prefHalo.length > 0) { savedHalo = prefHalo; }
        if (prefLightHalo.length > 0) { savedLightHalo = prefLightHalo; }
        if (prefDarkHalo.length > 0) { savedDarkHalo = prefDarkHalo; }
        if (prefWallpaper.length > 0) { savedWallpaper = prefWallpaper; }
        AppStorage.setOrCreate(TOUCHPAD_GESTURE_SCHEME_KEY, resolveStoredTouchpadGestureScheme(
          prefs.hasSync(TOUCHPAD_GESTURE_SCHEME_KEY),
          prefs.getSync(TOUCHPAD_GESTURE_SCHEME_KEY, '') as string));
      } catch (_e) { /* 首次启动或 Preferences 不可用时使用系统主题 */ }
      const effectiveDark: boolean = followSystem ? sysDark : savedTheme === 'dark';
      const lightHalo: string = resolveStoredHaloColorForTheme('light', savedLightHalo, savedDarkHalo, savedHalo);
      const darkHalo: string = resolveStoredHaloColorForTheme('dark', savedLightHalo, savedDarkHalo, savedHalo);
      const effectiveHalo: string = effectiveDark ? darkHalo : lightHalo;
      // 先写入 AppStorage (setColorMode 会触发 onConfigurationUpdate 读取这些值)
      AppStorage.setOrCreate<number>('systemColorMode', sysColorMode);
      AppStorage.setOrCreate<boolean>('followSystem', followSystem);
      AppStorage.setOrCreate<string>('accentColor', savedAccent);
      AppStorage.setOrCreate<string>(HALO_COLOR_LIGHT_KEY, lightHalo.length > 0 ? lightHalo : DEFAULT_LIGHT_HALO_COLOR);
      AppStorage.setOrCreate<string>(HALO_COLOR_DARK_KEY, darkHalo.length > 0 ? darkHalo : DEFAULT_DARK_HALO_COLOR);
      AppStorage.setOrCreate<string>(HALO_COLOR_LEGACY_KEY, effectiveHalo);
      AppStorage.setOrCreate<string>('wallpaperColor', savedWallpaper);
      // 跟随系统必须使用 NOT_SET；手动模式才显式指定深/浅色。
      AppColorModeGate.apply(this.context.getApplicationContext(),
        followSystem ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET
          : (effectiveDark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
                           : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT)
      );
      AppStorage.setOrCreate<string>('currentTheme', effectiveDark ? 'dark' : 'light');
      AppStorage.setOrCreate<string>('terminalFgColor', '#33FF33');
      AppStorage.setOrCreate<number>('terminalFontSize', 18);
      // 实况窗默认值: 首次启动默认开启 AVSession 模式 (可由设置页关闭)
      // Preferences 中已有的值会由 HostListPage.aboutToAppear 加载覆盖
      AppStorage.setOrCreate<boolean>('liveViewEnabled', true);
      AppStorage.setOrCreate<number>('liveViewMode', 1);
      RemoteKeyboardSettingsService.getInstance().init(this.context);
      GuideVisibilityService.getInstance().init(this.context, true);
      StartupQuietGate.whenSettled((): void => { GuideVisibilityService.getInstance().isAlwaysVisible(); });
      this.migrateTerminalFontUnit();
      // 应用分身第一版固定本地模式，不初始化 AGC Auth 或任何云账号入口。
      if (appClone.accountKitAllowed()) {
        try {
          const rawFile = this.context.resourceManager.getRawFileContentSync('agconnect-services.json');
          const json: string = buffer.from(rawFile.buffer).toString();
          auth.init(this.context, json);
          hilog.info(0x0001, 'Auth', 'AGC Auth SDK 初始化成功');
        } catch (err) {
          hilog.error(0x0001, 'Auth', "AGC Auth SDK 初始化失败: " + JSON.stringify(err));
        }
      } else {
        hilog.info(0x0001, 'Auth', '应用分身本地模式：跳过 AGC Auth SDK 初始化');
      }
      // AccountKit persistence must exist before any silent-login callback can
      // save a credential. Local stores remain usable when it is unavailable.
      hilog.info(0x0001, 'CloudSync', 'EntryAbility: 开始初始化 CloudStore...');
      AccountSessionCoordinator.getInstance().init(this.context).then((scopeReady: boolean): Promise<void> => {
        if (!scopeReady) {
          hilog.warn(0x0001, 'AccountSession',
            '账号生命周期初始化失败；仅保留安全空状态');
        }
        return Promise.all([
          KeyVaultService.getInstance().init(this.context),
          HostSyncService.getInstance().init(this.context)
        ]).then((): void => {
          hilog.info(0x0001, 'CloudSync', 'KeyVaultService and HostSyncService init done');
        });
      }).then((): Promise<void> => {
        if (!CloudStore.getInstance().isCloudAvailable()) {
          hilog.warn(0x0001, 'CloudSync',
            'EntryAbility startup cloud pull skipped: account-scoped cloud store unavailable');
          return Promise.resolve();
        }
        return CloudSyncCoordinator.getInstance().requestStartupPull().then((result): void => {
          hilog.info(0x0001, 'CloudSync',
            'EntryAbility startup cloud pull ok=' + result.ok.toString());
        });
      }).catch((err: Error) => {
        hilog.error(0x0001, 'CloudSync', "服务初始化失败: " + JSON.stringify(err));
      });
    } catch (err) {
      hilog.error(DOMAIN, TAG, '初始化失败: %{public}s', JSON.stringify(err));
    }
    // 提取 rustdesk_helper 到沙箱并配置 IPC 路径
    this.extractAndSetupHelper();
    hilog.info(DOMAIN, TAG, 'Ability onCreate');
    runVncMediaProbeFromWant(want);
  }

  onNewWant(want: Want, launch: AbilityConstant.LaunchParam): void {
    this.focusSessionWindow(want);
    runVncMediaProbeFromWant(want);
  }

  /** A tap on a session window's notification (file transfer, background session) brings that window forward. */
  private focusSessionWindow(want: Want): void {
    const raw: Object | undefined = want.parameters?.[FOCUS_SESSION_WINDOW_PARAM];
    if (typeof raw !== 'string' || raw.length === 0 || this.windowStage === null) { return; }
    const target: number = RemoteSessionWindowCoordinator.getInstance().nativeWindowIdFor(raw);
    if (target <= 0) { void RemoteSessionWindowCoordinator.getInstance().restoreDetached(this.context, raw); return; }
    // The main window must hold focus before it can pass it on; let the tap bring it forward first.
    const stage: window.WindowStage = this.windowStage;
    setTimeout((): void => {
      try {
        const source: number = stage.getMainWindowSync().getWindowProperties().id;
        window.shiftAppWindowFocus(source, target).catch((): void => {});
      } catch (_error) { /* The main window stays in front. */ }
    }, 300);
  }

  async onContinue(_parameters: Record<string, Object>): Promise<AbilityConstant.OnContinueResult> {
    return AbilityConstant.OnContinueResult.REJECT;
  }

  private migrateTerminalFontUnit(): void {
    const version: number = AppStorage.get<number>('terminalFontUnitVersion') ?? 0;
    if (version >= 2) { return; }
    const oldSize: number = AppStorage.get<number>('terminalFontSize') ?? 18;
    let migrated: number = oldSize;
    if (oldSize >= 24) {
      migrated = 18;
    } else if (oldSize > 20) {
      migrated = 20;
    }
    migrated = Math.max(12, Math.min(32, migrated));
    AppStorage.setOrCreate<number>('terminalFontSize', migrated);
    AppStorage.setOrCreate<number>('terminalFontUnitVersion', 2);
    hilog.info(DOMAIN, TAG, `terminalFontSize migrated old=${oldSize} new=${migrated}vp`);
  }

  /**
   * 从 rawfile 提取 rustdesk_helper 到 App 沙箱, 并通过 NAPI 配置 IPC 路径。
   */
  private extractAndSetupHelper(): void {
    try {
      // 设置 IPC socket 路径 (内置 C++ helper pthread, 不需要外部二进制)
      const socketPath: string = this.context.filesDir + '/rustdesk_helper.sock';
      ExtensionLoader.getInstance().setHelperSocketPath(socketPath, '');
      hilog.info(DOMAIN, TAG, 'RustDesk IPC socket 路径: %{public}s', socketPath);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'helper socket 路径设置失败: %{public}s', JSON.stringify(err));
    }
  }

  onDestroy(): void {
    SessionBackgroundCoordinator.getInstance().forgetAbility(this.context);
    // 最终销毁 — 必须完全断连所有远程会话 + 移除灵动岛
    // Keep authenticated runtimes owned by the session services.
    hilog.info(DOMAIN, TAG, 'Ability onDestroy');
  }

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    this.windowStage = windowStage;
    try {
      const mainWindow: window.Window = windowStage.getMainWindowSync();
      this.initArkUIEnvironment(mainWindow);
      AppWindowSwitchService.getInstance().registerMain(mainWindow, this.context);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '预初始化 ArkUI environment 失败: %{public}s', JSON.stringify(err));
    }
    await this.loadStartupContent(windowStage);
    // Stale transfer copies of an earlier run are cleared once the app has settled.
    scheduleTransferArtifactMaintenance(this.context.filesDir, 20000);
  }

  private async loadStartupContent(windowStage: window.WindowStage): Promise<void> {
    for (let attempt: number = 0; ; attempt++) {
      const page: string = startupContentPathForAttempt(attempt);
      if (page.length === 0) { break; }
      try {
        await windowStage.loadContent(page);
        HarmonyI18nBridge.applyRuntimeLanguage(this.context);
        hilog.info(DOMAIN, TAG,
          '启动页面加载成功: page=%{public}s attempt=%{public}d', page, attempt + 1);
        await this.initImmersiveWindow();
        return;
      } catch (err) {
        hilog.error(DOMAIN, TAG,
          '启动页面加载失败: page=%{public}s attempt=%{public}d err=%{public}s',
          page, attempt + 1, JSON.stringify(err));
      }
    }
    hilog.error(DOMAIN, TAG, '所有启动页面均加载失败，WindowStage 无可用 UIContent');
  }

  onWindowStageDestroy(): void {
    StartupVeil.drop();
    StartupSignIn.getInstance().taken();
    // A live transport survives presentation destruction; idle services may be retired.
    // No global protocol/PiP teardown from presentation destruction.
    try {
      const win = this.windowStage?.getMainWindowSync();
      if (win && this.avoidAreaCallback) {
        win.off('avoidAreaChange', this.avoidAreaCallback);
      }
    } catch (_e) { /* ignore */ }
    AppWindowSwitchService.getInstance().unregisterMain(null);
    this.avoidAreaCallback = null;
    this.windowStage = null;
    hilog.info(DOMAIN, TAG, 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    HostDeletionCascadeService.getInstance().resumeMoonlightAuxDeletion();
    recordDiagnosticAppLifecycleEvent('state', 'foreground',
      ++this.diagnosticLifecycleGeneration, 1);
    CryptoAutoLockService.getInstance().load(this.context);
    CryptoAutoLockService.getInstance().windowForeground(CRYPTO_AUTO_LOCK_MAIN_WINDOW);
    void recoverSshStoreCryptoTransition(this.context);
    void RemoteSessionWindowCoordinator.getInstance().restoreDetached(this.context);
    // 前台恢复 — 清除后台标志, 停止后台保活任务
    // 注意: 实况窗由 RemoteDesktop.restoreFromBackground() 控制, 不在此处提前关闭
    AppStorage.setOrCreate<boolean>(BG_FLAG_KEY, false);
    // Protection the system (not the user) withdrew in the background is asked for again, and the kept
    // task is checked against the system's list.
    void SessionBackgroundCoordinator.getInstance().resumeForeground(this.context).then((): void => {
      this.showSessionBackgroundNotice();
    });
    this.syncEffectiveTheme('foreground');
    // Each restored session releases its own background member. A foreground
    // Ability may still contain hidden live sessions or active file transfers.

    this.resumeCloudAfterForeground();
    hilog.info(DOMAIN, TAG, 'Ability onForeground');
  }

  /** Says once, after a return, that the system stopped the app or its protection while sessions were live. */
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
      ++this.diagnosticLifecycleGeneration, 2);
    // API 20+ 在 onBackground 前回调；先通知 RemoteDesktop，避免页面
    // aboutToDisappear 先一步把后台保活连接误判为显式退出。
    AppStorage.setOrCreate<boolean>(BG_FLAG_KEY, true);
    hilog.info(DOMAIN, TAG, 'Ability onWillBackground (background flag set early)');
  }

  onBackground(): void {
    void ConnectionJournal.flushPending();
    recordDiagnosticAppLifecycleEvent('state', 'background',
      ++this.diagnosticLifecycleGeneration, 3);
    // 切后台 — 标记后台标志, 不再无条件断连
    // RemoteDesktop.aboutToDisappear() 读取此标志决定是保活还是完全断连
    AppStorage.setOrCreate<boolean>(BG_FLAG_KEY, true);
    SessionBackgroundCoordinator.getInstance().noteBackground(this.context);

    // DAT-01: the system-transfer outbox is prepared here, never in the backup extension (D-023).
    if (SYSTEM_TRANSFER_ENABLED) {
      try {
        LocalBackupService.getInstance().refreshSystemTransferOutbox(this.context.filesDir, CURRENT_RELEASE_VERSION);
      } catch (_error) {
        hilog.warn(DOMAIN, TAG, 'system transfer outbox not refreshed');
      }
    }

    // 清除内存 DEK：默认立即，用户可在加密设置里放宽
    CryptoAutoLockService.getInstance().windowBackground(CRYPTO_AUTO_LOCK_MAIN_WINDOW);

    // 注意: 不在这里调用 disconnectRemoteSessions.
    // 后台保活决策由 RemoteDesktop 的 aboutToDisappear 配合 BackgroundTaskService 处理.
    // 如果判断应保活: detach render → start background task → keep protocol+audio.
    // 如果判断应断连: full disconnectAndCleanup.

    hilog.info(DOMAIN, TAG, 'Ability onBackground (background flag set, sessions preserved if active)');
  }

  // 监听系统主题与语言变化, 同步到 AppStorage
  onConfigurationUpdate(newConfig: Configuration): void {
    HarmonyI18nBridge.onSystemConfigurationUpdate(this.context, newConfig);
    const sysMode: number = this.resolveSystemColorMode(newConfig);
    const isDark: boolean = sysMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    const follow: boolean = AppStorage.get<boolean>('followSystem') ?? true;
    if (follow) {
      // 仅跟随模式才记录系统颜色模式 (手动 setColorMode 也会触发此回调, 避免污染)
      AppStorage.setOrCreate('systemColorMode', sysMode);
      AppStorage.setOrCreate('currentTheme', isDark ? 'dark' : 'light');
    }
    const barDark: boolean = follow ? isDark
      : (AppStorage.get<string>('currentTheme') ?? 'light') === 'dark';
    this.updateStatusBar(barDark);
    hilog.info(DOMAIN, TAG, '主题更新: mode=%{public}d sysDark=%{public}s follow=%{public}s',
      sysMode, isDark.toString(), follow.toString());
  }

  private resolveSystemColorMode(config?: Configuration): number {
    const mode: number | undefined = config?.colorMode;
    if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      return mode;
    }
    if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    const envMode: number | null = this.resolveEnvironmentColorMode();
    if (envMode !== null) {
      return envMode;
    }
    if (mode === ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    // 系统从深色切回浅色时，部分设备的回调不携带 LIGHT，而 context.config
    // 仍可能短暂保持旧 DARK。回调场景下未知值按浅色处理，避免旧 dark 反向污染。
    if (config !== undefined) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    const ctxMode: number | undefined = this.context.config.colorMode;
    if (ctxMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK) {
      return ctxMode;
    }
    return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  }

  private resolveEnvironmentColorMode(): number | null {
    const envMode: number | undefined = AppStorage.get<number>('colorMode');
    if (envMode === ENV_COLOR_MODE_DARK) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    }
    if (envMode === ENV_COLOR_MODE_LIGHT) {
      return ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    }
    return null;
  }

  private syncFollowSystemTheme(source: string): void {
    const follow: boolean = AppStorage.get<boolean>('followSystem') ?? true;
    if (!follow) { return; }
    const sysMode: number = this.resolveSystemColorMode();
    const isDark: boolean = sysMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    AppStorage.setOrCreate('systemColorMode', sysMode);
    AppStorage.setOrCreate('currentTheme', isDark ? 'dark' : 'light');
    this.updateStatusBar(isDark);
    hilog.info(DOMAIN, TAG, '跟随系统主题同步: source=%{public}s mode=%{public}d theme=%{public}s',
      source, sysMode, isDark ? 'dark' : 'light');
  }

  private syncEffectiveTheme(source: string): void {
    const follow: boolean = AppStorage.get<boolean>('followSystem') ?? true;
    if (follow) {
      this.syncFollowSystemTheme(source);
      return;
    }
    const theme: string = AppStorage.get<string>('currentTheme') ?? 'light';
    const isDark: boolean = theme === 'dark';
    AppColorModeGate.apply(this.context.getApplicationContext(),
      isDark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
    );
    this.updateStatusBar(isDark);
    hilog.info(DOMAIN, TAG, '手动主题前台恢复: source=%{public}s theme=%{public}s',
      source, theme);
  }

  private async updateStatusBar(isDark: boolean): Promise<void> {
    try {
      if (!this.windowStage) { return; }
      const win = await this.windowStage.getMainWindow();
      if (!win) { return; }
      // 深色模式: #E6E6E6 避免纯白 21:1 极端对比度
      // 浅色模式: #1C1C1C 深灰而非纯黑, 保证舒适对比度
      await win.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: isDark ? '#E6E6E6' : '#1C1C1C',
        navigationBarContentColor: isDark ? '#E6E6E6' : '#1C1C1C'
      });
    } catch (err) {
      // 静默
    }
  }

  /**
   * 沉浸式窗口：全屏布局 + 透明系统栏
   */
  private async configureDesktopWindowModes(mainWindow: window.Window): Promise<void> {
    // Do not cap maxWidth/maxHeight: a fixed 2560x1600 ceiling prevented the
    // system maximize action from filling larger PC/2-in-1 displays.
    try {
      await mainWindow.setWindowLimits({ minWidth: 360, minHeight: 480 });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '窗口最小尺寸配置失败: %{public}s', JSON.stringify(err));
    }
    try {
      if (this.windowStage !== null) {
        await this.windowStage.setSupportedWindowModes([
          bundleManager.SupportWindowMode.FULL_SCREEN,
          bundleManager.SupportWindowMode.FLOATING
        ], false);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '窗口模式配置失败: %{public}s', JSON.stringify(err));
    }
    try {
      // recover() restores the pre-maximize floating rectangle; auto-save
      // also preserves that independent window rectangle across launches.
      if (this.windowStage !== null) {
        await this.windowStage.setWindowRectAutoSave(true);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '窗口位置自动保存配置失败: %{public}s', JSON.stringify(err));
    }
    try {
      mainWindow.setWindowTitleMoveEnabled(true);
      await mainWindow.setResizeByDragEnabled(true);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '浮动窗口拖拽配置失败: %{public}s', JSON.stringify(err));
    }
  }

  private async initImmersiveWindow(): Promise<void> {
    try {
      if (!this.windowStage) {
        return;
      }
      const mainWindow = await this.windowStage.getMainWindow();
      if (!mainWindow) {
        return;
      }
      // 初始化响应式断点系统 (PC 自由窗口适配)
      BreakpointUtil.init(mainWindow);
      this.syncAvoidAreas(mainWindow);
      await this.configureDesktopWindowModes(mainWindow);
      const follow: boolean = AppStorage.get<boolean>('followSystem') ?? true;
      const isDark: boolean = follow ? this.resolveSystemColorMode() === ConfigurationConstant.ColorMode.COLOR_MODE_DARK
        : (AppStorage.get<string>('currentTheme') ?? 'light') === 'dark';
      const contentColor: string = isDark ? '#E6E6E6' : '#1C1C1C';
      await mainWindow.setWindowLayoutFullScreen(true);
      await mainWindow.setWindowSystemBarProperties({
        statusBarColor: '#00000000',
        navigationBarColor: '#00000000',
        statusBarContentColor: contentColor,
        navigationBarContentColor: contentColor
      });
      hilog.info(DOMAIN, TAG, '沉浸式窗口初始化完成');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '沉浸式窗口初始化失败: %{public}s', JSON.stringify(err));
    }
  }

  private initArkUIEnvironment(mainWindow: window.Window): void {
    try {
      const uiContext = mainWindow.getUIContext();
      uiContext.runScopedTask((): void => {
        Environment.envProp('colorMode', ENV_COLOR_MODE_UNKNOWN);
      });
      hilog.info(DOMAIN, TAG, 'ArkUI environment colorMode initialized');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'ArkUI environment colorMode init failed: %{public}s', JSON.stringify(err));
    }
  }

  private syncAvoidAreas(mainWindow: window.Window): void {
    try {
      const systemArea: window.AvoidArea = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const bottomArea: window.AvoidArea =
        mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      AppStorage.setOrCreate<number>('topRectHeight', systemArea.topRect.height);
      AppStorage.setOrCreate<number>('bottomRectHeight', bottomArea.bottomRect.height);

      this.avoidAreaCallback = (data: window.AvoidAreaOptions): void => {
        if (data.type === window.AvoidAreaType.TYPE_SYSTEM) {
          // The AI hides the status bar while its panel covers the top: the page keeps its inset, so nothing under
          // the panel moves (and nothing jumps when the bar comes back).
          if (data.area.topRect.height === 0 && AppStorage.get<boolean>('ai.statusBarHidden') === true) { return; }
          AppStorage.setOrCreate<number>('topRectHeight', data.area.topRect.height);
        } else if (data.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) {
          AppStorage.setOrCreate<number>('bottomRectHeight', data.area.bottomRect.height);
        }
      };
      mainWindow.on('avoidAreaChange', this.avoidAreaCallback);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, '同步避让区域失败: %{public}s', JSON.stringify(err));
      AppStorage.setOrCreate<number>('topRectHeight', 0);
      AppStorage.setOrCreate<number>('bottomRectHeight', 0);
    }
  }
}
