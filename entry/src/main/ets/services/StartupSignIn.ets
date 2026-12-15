import { DEBUG } from 'BuildProfile';
import { authentication } from '@kit.AccountKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { BusinessError } from '@kit.BasicServicesKit';
import { connection } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import {
  ACCOUNT_LOGIN_INTERACTIVE, ACCOUNT_LOGIN_OFFLINE, ACCOUNT_LOGIN_SILENT, recordAccountLogin
} from './AccountDiagnosticEvents';
import { AccountKitService } from './AccountKitService';
import { AccountSessionCoordinator, AccountTransitionResult } from './AccountSessionCoordinator';
import { AppCloneContext } from './AppCloneContext';
import { HostSyncService } from './HostSyncService';
import { KeyVaultService } from './KeyVaultService';
import { SILENT_LOGIN_TIMEOUT_MS, silentLoginFallbackMessage } from './LoginStartupPolicy';
import {
  SIGN_IN_CANCELLED, signInFailureKind, SignInFailureKind, signInFailureMessage
} from './StartupSignInPolicy';
import { t } from './i18n/I18nService';
import { hashForLog } from '../utils/SafeLogger';

const PREFS_NAME: string = 'RemoteDesktopAppPrefs';
const KEY_LOGIN_MODE: string = 'loginMode';
const KEY_FIRST_LAUNCH: string = 'firstLaunch';
const TAG: string = 'StartupSignIn';

/** What the app may open with. */
export interface StartupRestore {
  /** The home page may open; otherwise the sign-in page must. */
  ready: boolean;
  /** Why the sign-in page is shown, when there is something to say. */
  message: string;
  /** Said once on the way into the home page. */
  notice: string;
}

/** How a sign-in the user asked for went. */
export interface SignInResult {
  kind: 'ok' | SignInFailureKind;
  message: string;
}

function needsSignIn(message: string = ''): StartupRestore {
  return { ready: false, message: message, notice: '' };
}

function opens(notice: string = ''): StartupRestore {
  return { ready: true, message: '', notice: notice };
}

/**
 * Signing in without a page: the update's cards can bring the last account back while they are read, and the sign-in
 * page only shows how it goes. Account data changes hands in AccountSessionCoordinator alone.
 */
export class StartupSignIn {
  private static readonly instance: StartupSignIn = new StartupSignIn();
  private restoring: Promise<StartupRestore> | null = null;
  /** The last restore, once it is in. */
  private restored: StartupRestore | null = null;

  static getInstance(): StartupSignIn { return StartupSignIn.instance; }

  /** Brings back what this device was last signed in with, silently. Asked again before it is taken: the same one. */
  restore(context: common.Context): Promise<StartupRestore> {
    if (this.restoring !== null) { return this.restoring; }
    const run: Promise<StartupRestore> = this.doRestore(context).catch((error: Error): StartupRestore => {
      hilog.warn(0x0001, TAG, 'restore failed: %{public}s', error.message);
      return needsSignIn();
    }).then((result: StartupRestore): StartupRestore => {
      if (this.restoring === run) { this.restored = result; }
      return result;
    });
    this.restoring = run;
    return run;
  }

  /** What restore() came to, or null while it is not in. */
  restoredNow(): StartupRestore | null { return this.restored; }

  /** A page has acted on it: the next start asks anew. */
  taken(): void {
    this.restoring = null;
    this.restored = null;
  }

  /** The stores an account needs, opened. Their failures are shown by whoever uses them. */
  async prepare(context: common.Context): Promise<void> {
    try {
      await AccountSessionCoordinator.getInstance().init(context);
      await KeyVaultService.getInstance().init(context);
      await HostSyncService.getInstance().init(context);
    } catch (error) {
      hilog.warn(0x0001, TAG, 'prepare failed: %{public}s', (error as Error).message);
    }
  }

  /** Opens the app without an account. */
  async offline(context: common.Context): Promise<SignInResult> {
    try {
      await this.prepare(context);
      const transition: AccountTransitionResult =
        await AccountSessionCoordinator.getInstance().transitionToOffline('offline-login');
      if (!transition.ok && transition.state === 'blocked') { return { kind: 'failed', message: transition.message }; }
      return { kind: 'ok', message: '' };
    } catch (error) {
      hilog.error(0x0001, TAG, 'offline failed: %{public}s', (error as Error).message);
      return { kind: 'failed', message: t('nav_hosts.loginpage.offline_failed', undefined, '本机数据没有准备好，请重试') };
    }
  }

  /** Signs in with the system's own sheet. */
  async signIn(context: common.Context): Promise<SignInResult> {
    if (AppCloneContext.getInstance().isLocalOnly()) {
      return { kind: 'failed', message: t('nav_hosts.loginpage.551699', undefined, '应用分身使用本地模式，华为账号登录与云同步已关闭') };
    }
    try {
      await this.forgetAuthorization(context);
      const response: authentication.AuthorizationWithHuaweiIDResponse = await this.authorize(context, true);
      if (!response.data) {
        recordAccountLogin(ACCOUNT_LOGIN_INTERACTIVE, 'failed', 0);
        return { kind: 'failed', message: t('nav_hosts.loginpage.0043e3', undefined, '登录失败，未获取到账号信息') };
      }
      const failure: string | null = await this.adopt(context, response.data);
      const applied: boolean = failure === null;
      recordAccountLogin(ACCOUNT_LOGIN_INTERACTIVE, applied ? 'succeeded' : 'failed', 0);
      return applied ? { kind: 'ok', message: '' } : { kind: 'failed', message: failure ?? '' };
    } catch (error) {
      const failure: BusinessError = error as BusinessError;
      const code: number = typeof failure.code === 'number' ? failure.code : 0;
      hilog.error(0x0001, TAG, 'sign-in failed code=%{public}d msg=%{public}s', code, failure.message ?? '');
      recordAccountLogin(ACCOUNT_LOGIN_INTERACTIVE, code === SIGN_IN_CANCELLED ? 'cancelled' : 'failed', code);
      return { kind: signInFailureKind(code), message: signInFailureMessage(code) };
    }
  }

  /** Drops the system's remembered consent, so that the next sign-in asks. */
  async forgetAuthorization(context: common.Context): Promise<void> {
    try {
      const request: authentication.CancelAuthorizationRequest =
        new authentication.HuaweiIDProvider().createCancelAuthorizationRequest();
      await new authentication.AuthenticationController(context).executeRequest(request);
    } catch (_error) { /* Nothing was remembered. */ }
  }

  /** A fresh install: what an earlier one left behind is dropped. True once. */
  takeFirstLaunch(context: common.Context): boolean {
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      if (prefs.getSync(KEY_FIRST_LAUNCH, true) !== true) { return false; }
      prefs.putSync(KEY_FIRST_LAUNCH, false);
      prefs.putSync(KEY_LOGIN_MODE, '');
      prefs.flushSync();
      return true;
    } catch (_error) { return true; }
  }

  private savedMode(context: common.Context): string {
    try {
      const prefs: preferences.Preferences = preferences.getPreferencesSync(context, { name: PREFS_NAME });
      // Left for takeFirstLaunch: a first launch restores nothing.
      if (prefs.getSync(KEY_FIRST_LAUNCH, true) === true) { return ''; }
      return prefs.getSync(KEY_LOGIN_MODE, '') as string;
    } catch (_error) { return ''; }
  }

  private async doRestore(context: common.Context): Promise<StartupRestore> {
    if (DEBUG && AppStorage.get<boolean>('twinSignIn') === true) {
      AppStorage.setOrCreate<boolean>('twinSignIn', false);
      return needsSignIn();
    }
    const clone: AppCloneContext = AppCloneContext.getInstance();
    clone.init(context);
    const mode: string = this.savedMode(context);
    if (mode === 'offline') {
      const offline: SignInResult = await this.offline(context);
      return offline.kind === 'ok' ? opens() : needsSignIn(offline.message);
    }
    return mode === 'account' && !clone.isLocalOnly() ? this.restoreAccount(context) : needsSignIn();
  }

  /**
   * Silent authorization touches no store: it starts while the account's stores open, and both are joined before
   * anything reads or switches account data. A failure is no sign-out: the account stays for the next try.
   */
  private async restoreAccount(context: common.Context): Promise<StartupRestore> {
    const prepared: Promise<void> = this.prepare(context);
    let message: string = '';
    let timer: number = -1;
    try {
      const response: authentication.AuthorizationWithHuaweiIDResponse | null =
        await Promise.race<authentication.AuthorizationWithHuaweiIDResponse | null>([this.authorize(context, false),
          new Promise<null>((resolve: (value: null) => void): void => {
            timer = setTimeout((): void => { resolve(null); }, SILENT_LOGIN_TIMEOUT_MS);
          })]);
      await prepared;
      if (response !== null && response.data) {
        const failure: string | null = await this.adopt(context, response.data);
        const applied: boolean = failure === null;
        recordAccountLogin(ACCOUNT_LOGIN_SILENT, applied ? 'succeeded' : 'failed', 0);
        if (applied) { return opens(); }
        message = failure ?? '';
      } else if (response === null) {
        recordAccountLogin(ACCOUNT_LOGIN_SILENT, 'timeout', 0);
        message = silentLoginFallbackMessage(0, true);
      }
    } catch (error) {
      const failure: BusinessError = error as BusinessError;
      const code: number = typeof failure.code === 'number' ? failure.code : 0;
      hilog.info(0x0001, TAG, 'silent sign-in failed code=%{public}d msg=%{public}s', code, failure.message ?? '');
      recordAccountLogin(ACCOUNT_LOGIN_SILENT, code === SIGN_IN_CANCELLED ? 'cancelled' : 'failed', code);
      if (code !== 0) { message = silentLoginFallbackMessage(code, false); }
    } finally {
      if (timer !== -1) { clearTimeout(timer); }
    }
    await prepared;
    return await this.restoreLastAccountOffline() ?
      opens(t('nav_hosts.loginpage.69279b', undefined, '网络不可用，已使用上次登录的华为账号（离线）')) : needsSignIn(message);
  }

  /**
   * Silent Huawei ID authorization needs the network. Without one, keep the last account this device authorized
   * (stored by AccountKitService) so its local data and cached Pro entitlement stay available; the next online start
   * re-authorizes. A provider failure while online still shows the sign-in page.
   */
  private async restoreLastAccountOffline(): Promise<boolean> {
    try { if (connection.hasDefaultNetSync()) { return false; } } catch (_error) { return false; }
    const account: AccountKitService = AccountKitService.getInstance();
    const unionId: string = account.getUnionID();
    if (!account.isAuthorized() || unionId.trim().length === 0) { return false; }
    const transition: AccountTransitionResult = await AccountSessionCoordinator.getInstance().transitionToAccount({
      unionID: unionId,
      openID: account.getOpenID(),
      // Re-save exactly what this device already holds; nothing new is claimed offline.
      authorizationCode: account.getAuthorizationCode(),
      idToken: account.getIdToken(),
      displayName: account.getDisplayName() || t('nav_hosts.hostlistpage.410d98', undefined, '华为用户'),
      avatarUrl: ''
    }, {
      deferCloudBootstrap: true,
      // Cached UnionID only: open the canonical store locally, but never
      // register cloud tables until the next online Account Kit check.
      onlineIdentityVerified: false
    });
    recordAccountLogin(ACCOUNT_LOGIN_OFFLINE, transition.ok ? 'succeeded' : 'failed', 0);
    hilog.info(0x0001, TAG, 'offline account ok=%{public}d union=%{public}s', transition.ok ? 1 : 0, hashForLog(unionId));
    return transition.ok;
  }

  private authorize(context: common.Context, ask: boolean): Promise<authentication.AuthorizationWithHuaweiIDResponse> {
    const request: authentication.AuthorizationWithHuaweiIDRequest =
      new authentication.HuaweiIDProvider().createAuthorizationWithHuaweiIDRequest();
    request.forceAuthorization = ask;
    request.scopes = ['openid', 'profile'];
    request.permissions = ['serviceauthcode'];
    request.state = util.generateRandomUUID();
    return new authentication.AuthenticationController(context).executeRequest(request);
  }

  /** Switches the app to the account. Returns why it could not, or null. */
  private async adopt(context: common.Context, credential: authentication.AuthorizationWithHuaweiIDCredential): Promise<string | null> {
    await this.prepare(context);
    const unionId: string = credential.unionID ?? '';
    const profile: Record<string, Object> = credential as Record<string, Object>;
    if (unionId.trim().length === 0) {
      hilog.error(0x0001, TAG, 'sign-in refused: no UnionID');
      return t('nav_hosts.loginpage.8a1ce1', undefined, '登录失败，华为账号没有返回账号标识，请重试');
    }
    hilog.info(0x0001, TAG, 'identity union=%{public}s', hashForLog(unionId));
    const transition: AccountTransitionResult = await AccountSessionCoordinator.getInstance().transitionToAccount({
      unionID: unionId,
      openID: credential.openID ?? '',
      authorizationCode: credential.authorizationCode ?? '',
      idToken: '',
      displayName: ((profile['nickName'] as string) ?? '') || t('nav_hosts.hostlistpage.410d98', undefined, '华为用户'),
      avatarUrl: (profile['avatarUri'] as string) ?? ''
    }, { deferCloudBootstrap: true });
    if (transition.ok) { return null; }
    return transition.message.length > 0 ? transition.message :
      t('nav_hosts.hostlistpage.6c8f4f', undefined, '登录失败，账号数据没有切换完成，请重试');
  }
}
