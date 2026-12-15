/**
 * LockGateQueue.ets — 系统用户身份认证的单飞调度队列（无界面）。
 *
 * UserAuthInstance 是系统级资源，不允许多个业务同时 start（并发会得到 12500007 BUSY），
 * 也不能只 resolve Promise 而把 result listener 留在实例上。这里把所有调用串成
 * single-flight 队列，并把实例清理绑定到唯一的 finish 路径。
 *
 * 需要 HUKS 访问控制密钥的调用方通过 challengeSource 提供外部 challenge：它只在本请求
 * 排到队首、且至少有一种认证方式可用时才被调用，所以 HUKS 会话不会在排队期间空占。
 */
import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { BusinessError } from '@kit.BasicServicesKit';
import {
  LockGateAuthKind,
  lockGateAvailableAuthKinds,
  lockGatePreferredUnavailableCode,
  lockGateRequestedAuthKinds
} from './LockGateAuthPolicy';
import { t } from './i18n/I18nService';

export class LockGateResult {
  ok: boolean = false;
  code: number = 0;
  errMsg: string = '';
  token?: Uint8Array;
  authType?: userAuth.UserAuthType;
  enrolledState?: userAuth.EnrolledState;
}

/**
 * Supplies the challenge when the request reaches the front of the queue (for example the challenge of a
 * HUKS session the caller opens right then). Throwing ends the request without showing any prompt.
 */
export type LockGateChallengeSource = () => Promise<Uint8Array>;

/** Code reported when the external challenge source failed or returned no challenge. */
export const LOCK_GATE_CHALLENGE_UNAVAILABLE: number = -2;

export class LockGateRequestOptions {
  authTrustLevel: userAuth.AuthTrustLevel = userAuth.AuthTrustLevel.ATL2;
  challengeSource?: LockGateChallengeSource;
}

interface LockGateRequest {
  label: string;
  requestedKinds: LockGateAuthKind[];
  authTrustLevel: userAuth.AuthTrustLevel;
  challengeSource?: LockGateChallengeSource;
  resolve: (result: LockGateResult) => void;
}

class LockGateResultCallback {
  onResult: (result: userAuth.UserAuthResult) => void =
    (_result: userAuth.UserAuthResult): void => {};
}

// ArkTS does not support the TypeScript utility type ReturnType in all
// DevEco compiler versions. Keep the small API surface we actually use here
// instead of depending on a compiler-only inferred type.
interface LockGateAuthInstance {
  on(event: string, callback: Object): void;
  off(event: string, callback: Object): void;
  start(): void;
  cancel(): void;
}

const lockGateQueue: LockGateRequest[] = [];
let lockGateRunning: boolean = false;

function authTypeForKind(kind: LockGateAuthKind): userAuth.UserAuthType {
  switch (kind) {
    case 'pin': return userAuth.UserAuthType.PIN;
    case 'fingerprint': return userAuth.UserAuthType.FINGERPRINT;
    case 'face': return userAuth.UserAuthType.FACE;
  }
}

function businessErrorCode(err: Object, fallback: number = -1): number {
  const businessError: BusinessError = err as BusinessError;
  return typeof businessError.code === 'number' ? businessError.code : fallback;
}

function businessErrorMessage(err: Object): string {
  const businessError: BusinessError = err as BusinessError;
  return typeof businessError.message === 'string' ? businessError.message : '';
}

function pumpLockGate(): void {
  if (lockGateRunning || lockGateQueue.length === 0) {
    return;
  }
  const request: LockGateRequest | undefined = lockGateQueue.shift();
  if (request === undefined) {
    return;
  }
  lockGateRunning = true;

  let finished: boolean = false;
  const finishRequest = (result: LockGateResult): void => {
    if (finished) { return; }
    finished = true;
    lockGateRunning = false;
    request.resolve(result);
    setTimeout((): void => { pumpLockGate(); }, 0);
  };
  runLockGateRequest(request, finishRequest).catch((err: Object): void => {
    finishRequest({ ok: false, code: businessErrorCode(err), errMsg: businessErrorMessage(err) });
  });
}

async function runLockGateRequest(request: LockGateRequest,
  finishRequest: (result: LockGateResult) => void): Promise<void> {
  const availableKinds: LockGateAuthKind[] = [];
  const unavailableCodes: number[] = [];
  for (let i = 0; i < request.requestedKinds.length; i++) {
    const kind: LockGateAuthKind = request.requestedKinds[i];
    try {
      userAuth.getAvailableStatus(authTypeForKind(kind), request.authTrustLevel);
      availableKinds.push(kind);
    } catch (err) {
      unavailableCodes.push(businessErrorCode(err as Object));
    }
  }

  const admittedKinds: LockGateAuthKind[] = lockGateAvailableAuthKinds(
    request.requestedKinds, availableKinds);
  if (admittedKinds.length === 0) {
    finishRequest({
      ok: false,
      code: lockGatePreferredUnavailableCode(unavailableCodes),
      errMsg: ''
    });
    return;
  }

  let challenge: Uint8Array;
  if (request.challengeSource !== undefined) {
    try {
      challenge = await request.challengeSource();
    } catch (err) {
      finishRequest({
        ok: false,
        code: businessErrorCode(err as Object, LOCK_GATE_CHALLENGE_UNAVAILABLE),
        errMsg: ''
      });
      return;
    }
    if (!(challenge instanceof Uint8Array) || challenge.length === 0) {
      finishRequest({ ok: false, code: LOCK_GATE_CHALLENGE_UNAVAILABLE, errMsg: '' });
      return;
    }
  } else {
    try {
      challenge = cryptoFramework.createRandom().generateRandomSync(16).data;
    } catch (err) {
      const message: string = businessErrorMessage(err as Object);
      finishRequest({
        ok: false,
        code: businessErrorCode(err as Object),
        errMsg: message !== '' ? message : t('common.lockgate.277543', undefined, '系统身份认证准备失败')
      });
      return;
    }
  }

  const authTypes: userAuth.UserAuthType[] = admittedKinds.map(
    (kind: LockGateAuthKind): userAuth.UserAuthType => authTypeForKind(kind));
  const authParam: userAuth.AuthParam = {
    challenge: challenge,
    authType: authTypes,
    authTrustLevel: request.authTrustLevel
  };
  const widgetParam: userAuth.WidgetParam = {
    title: request.label || t('common.lockgate.34ae4d', undefined, '验证系统身份')
  };

  let instance: LockGateAuthInstance | undefined;
  const callback: LockGateResultCallback = new LockGateResultCallback();
  let settledInstance: boolean = false;
  const cleanupInstance = (): void => {
    if (instance === undefined) { return; }
    try { instance.off('result', callback); } catch (_e) { /* completed instance */ }
    try { instance.cancel(); } catch (_e) { /* completed/cancelled instance */ }
    instance = undefined;
  };
  const settleInstance = (result: LockGateResult): void => {
    if (settledInstance) { return; }
    settledInstance = true;
    cleanupInstance();
    finishRequest(result);
  };
  callback.onResult = (result: userAuth.UserAuthResult): void => {
    const code: number = result.result as number;
    settleInstance(code === userAuth.UserAuthResultCode.SUCCESS ?
      {
        ok: true,
        code: 0,
        errMsg: '',
        token: result.token,
        authType: result.authType,
        enrolledState: result.enrolledState
      } :
      {
        ok: false,
        code: code,
        errMsg: '',
        token: result.token,
        authType: result.authType,
        enrolledState: result.enrolledState
      });
  };

  try {
    instance = userAuth.getUserAuthInstance(authParam, widgetParam) as LockGateAuthInstance;
    if (!instance || typeof instance.start !== 'function') {
      settleInstance({ ok: false, code: -1, errMsg: t('common.lockgate.887ce2', undefined, '系统身份认证不可用') });
      return;
    }
    instance.on('result', callback);
    instance.start();
  } catch (err) {
    settleInstance({ ok: false, code: businessErrorCode(err as Object), errMsg: businessErrorMessage(err as Object) });
  }
}

/**
 * Queues one system authentication. Requests run strictly one at a time, so concurrent callers wait for
 * the prompt in front of them instead of failing with 12500007.
 */
export function showLockGateWithOptions(
  label: string,
  requestedKinds: LockGateAuthKind[],
  options: LockGateRequestOptions
): Promise<LockGateResult> {
  if (requestedKinds.length === 0) {
    const result: LockGateResult = new LockGateResult();
    result.code = 12500010;
    result.errMsg = t('common.lockgate.d57f0c', undefined, '未指定系统身份认证方式');
    return Promise.resolve(result);
  }
  const uniqueKinds: LockGateAuthKind[] = lockGateAvailableAuthKinds(
    requestedKinds, requestedKinds);
  return new Promise((resolve: (result: LockGateResult) => void): void => {
    lockGateQueue.push({
      label: label || t('common.lockgate.34ae4d', undefined, '验证系统身份'),
      requestedKinds: uniqueKinds,
      authTrustLevel: options.authTrustLevel,
      challengeSource: options.challengeSource,
      resolve: resolve
    });
    pumpLockGate();
  });
}

export function showLockGateWithKinds(
  label: string,
  requestedKinds: LockGateAuthKind[],
  authTrustLevel: userAuth.AuthTrustLevel = userAuth.AuthTrustLevel.ATL2
): Promise<LockGateResult> {
  const options: LockGateRequestOptions = new LockGateRequestOptions();
  options.authTrustLevel = authTrustLevel;
  return showLockGateWithOptions(label, requestedKinds, options);
}

export function showLockGate(label: string, lockType: string): Promise<LockGateResult> {
  const requestedKinds: LockGateAuthKind[] = lockGateRequestedAuthKinds(lockType);
  if (requestedKinds.length === 0) {
    const result: LockGateResult = new LockGateResult();
    result.ok = true;
    return Promise.resolve(result);
  }
  return showLockGateWithKinds(label, requestedKinds);
}
