import { CryptoLifecyclePhase } from './CryptoLifecyclePolicy';
import { DiagnosticOutcome } from './DiagnosticCapturePolicy';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';

/**
 * End-to-end encryption evidence: numbers only. Error text can carry record ids
 * and owner scopes, so it is reduced to a fixed reason code before it is recorded;
 * passwords, keys, salts, envelopes and record ids never reach these functions.
 */
export const CRYPTO_REASON_NONE: number = 0;
export const CRYPTO_REASON_UNKNOWN_ENVELOPE: number = 1;
export const CRYPTO_REASON_DECRYPT_FAILED: number = 2;
export const CRYPTO_REASON_RECORD_IDENTITY: number = 3;
export const CRYPTO_REASON_WRITE_FAILED: number = 4;
export const CRYPTO_REASON_LIFECYCLE: number = 5;
export const CRYPTO_REASON_MALFORMED_JSON: number = 6;
export const CRYPTO_REASON_SYNC_NOT_QUIET: number = 7;
export const CRYPTO_REASON_SCOPE_CHANGED: number = 8;
export const CRYPTO_REASON_ALREADY_CONFIGURED: number = 9;
export const CRYPTO_REASON_STORE_UNAVAILABLE: number = 10;
export const CRYPTO_REASON_TRANSACTION_ROLLED_BACK: number = 11;
export const CRYPTO_REASON_RECORDS_SKIPPED: number = 12;
export const CRYPTO_REASON_UNDECRYPTABLE_RECORDS: number = 13;
export const CRYPTO_REASON_CONTRACT_CONFLICT: number = 14;
export const CRYPTO_REASON_OTHER: number = 99;

const CRYPTO_CODED_ERROR_NAME_PREFIX: string = 'CryptoCodedError:';

export class CryptoCodedError extends Error {
  readonly cryptoReasonCode: number;

  constructor(code: number, message: string) {
    super(message);
    this.cryptoReasonCode = code;
    this.name = CRYPTO_CODED_ERROR_NAME_PREFIX + code.toString();
  }
}

export function cryptoCodedError(code: number, message: string): CryptoCodedError {
  return new CryptoCodedError(code, message);
}

class CryptoReasonRule {
  readonly code: number;
  readonly markers: string[];

  constructor(code: number, markers: string[]) {
    this.code = code;
    this.markers = markers;
  }
}

// Structured error codes always take precedence; text rules accept canonical English
// diagnostics (en-US / internal) as well as legacy Chinese fallback phrases so logs
// classify identically in every locale (I-15).
const CRYPTO_REASON_RULES: CryptoReasonRule[] = [
  new CryptoReasonRule(CRYPTO_REASON_UNDECRYPTABLE_RECORDS, ['undecryptable records']),
  new CryptoReasonRule(CRYPTO_REASON_UNKNOWN_ENVELOPE, [
    'unknown or corrupted ciphertext', 'unsupported or corrupted field ciphertext',
    'unsupported envelope', 'unknown ciphertext version',
    '\u672a\u77e5\u6216\u635f\u574f\u7684\u5bc6\u6587', '\u4e0d\u652f\u6301\u6216\u635f\u574f\u7684\u5b57\u6bb5\u5bc6\u6587'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_DECRYPT_FAILED, [
    'decryption failed', 'decrypt', '\u89e3\u5bc6\u5931\u8d25'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_RECORD_IDENTITY, [
    'record identity', 'field identity mismatch', '\u65e0\u6cd5\u89e3\u6790'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_MALFORMED_JSON, ['json', 'unexpected']),
  new CryptoReasonRule(CRYPTO_REASON_SYNC_NOT_QUIET, [
    'safe idle state', 'sync not quiet', '\u5b89\u5168\u9759\u9ed8'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_SCOPE_CHANGED, [
    'account scope', 'missing account scope', '\u4f5c\u7528\u57df'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_ALREADY_CONFIGURED, [
    'already configured', '\u5df2\u7ecf\u914d\u7f6e'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_LIFECYCLE, ['lifecycle', '\u751f\u547d\u5468\u671f']),
  new CryptoReasonRule(CRYPTO_REASON_STORE_UNAVAILABLE, [
    'store unavailable', 'not initialized', '\u5c1a\u672a\u521d\u59cb\u5316'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_TRANSACTION_ROLLED_BACK, [
    'atomic', 'rolled back', '\u539f\u5b50'
  ]),
  new CryptoReasonRule(CRYPTO_REASON_WRITE_FAILED, [
    'update failed', 'journal failed', 'write failed', 'activation failed', 'insert failed', 'failed'
  ])
];

const STRUCTURED_REASON_PREFIX: string = '[CRYPTO_REASON=';

export function cryptoFailureReasonFromError(err: Object | null | undefined, fallbackDetail: string = ''): number {
  if (err instanceof CryptoCodedError && err.cryptoReasonCode > CRYPTO_REASON_NONE) {
    return err.cryptoReasonCode;
  }
  if (err instanceof Error && err.name.startsWith(CRYPTO_CODED_ERROR_NAME_PREFIX)) {
    const parsedName: number = Number(err.name.substring(CRYPTO_CODED_ERROR_NAME_PREFIX.length));
    if (Number.isInteger(parsedName) && parsedName > CRYPTO_REASON_NONE) {
      return parsedName;
    }
  }
  const detail: string = fallbackDetail !== ''
    ? fallbackDetail
    : (err instanceof Error ? err.message : (err !== null && err !== undefined ? String(err) : ''));
  return cryptoFailureReason(detail);
}

export function cryptoFailureReason(detail: string): number {
  const tagIdx: number = detail.indexOf(STRUCTURED_REASON_PREFIX);
  if (tagIdx >= 0) {
    const endIdx: number = detail.indexOf(']', tagIdx + STRUCTURED_REASON_PREFIX.length);
    if (endIdx > tagIdx) {
      const parsed: number = Number(detail.substring(tagIdx + STRUCTURED_REASON_PREFIX.length, endIdx));
      if (Number.isInteger(parsed) && parsed > CRYPTO_REASON_NONE) {
        return parsed;
      }
    }
  }
  const lower: string = detail.toLowerCase();
  for (let i = 0; i < CRYPTO_REASON_RULES.length; i++) {
    const rule: CryptoReasonRule = CRYPTO_REASON_RULES[i];
    for (let j = 0; j < rule.markers.length; j++) {
      if (lower.indexOf(rule.markers[j]) >= 0) { return rule.code; }
    }
  }
  return CRYPTO_REASON_OTHER;
}

const LIFECYCLE_PHASES: CryptoLifecyclePhase[] = [
  'disabled', 'configuring', 'active_locked', 'active_unlocked', 'migrating',
  'disabling', 'reset_pending', 'reset_committed', 'recovery_required', 'blocked'
];

/** 1-based, so 0 can mean "no lifecycle state". */
export function cryptoLifecyclePhaseCode(phase: CryptoLifecyclePhase | ''): number {
  return LIFECYCLE_PHASES.indexOf(phase as CryptoLifecyclePhase) + 1;
}

const UNLOCK_STATUSES: string[] = [
  'ok', 'wrong_password', 'locked_out', 'params_missing', 'stale', 'persist_failed', 'error',
  'params_invalid'
];

export function cryptoUnlockStatusCode(status: string): number {
  const index: number = UNLOCK_STATUSES.indexOf(status);
  return index < 0 ? CRYPTO_REASON_OTHER : index;
}

export const CRYPTO_UNLOCK_METHOD_PASSWORD: number = 1;
export const CRYPTO_UNLOCK_METHOD_DEVICE_KEY: number = 2;

export const CRYPTO_GATE_ACQUIRED: number = 0;
export const CRYPTO_GATE_CLOSED: number = 1;
export const CRYPTO_GATE_ENVIRONMENT_BLOCKED: number = 2;
export const CRYPTO_GATE_LEASE_STALE: number = 3;
export const CRYPTO_GATE_ALREADY_EXCLUSIVE: number = 4;
export const CRYPTO_GATE_QUIESCE_FAILED: number = 5;
export const CRYPTO_GATE_REOPEN_FAILED: number = 6;

/** The user is waiting on a sheet for enable, disable or reset; sync queues can take this long. */
export const CRYPTO_USER_OPERATION_QUIESCE_MS: number = 60000;
export const CRYPTO_MIGRATION_IDLE_WAIT_MS: number = 30000;

/** disableCryptoV3: nothing changed; some records need the user's consent to be cleared. */
export const CRYPTO_DISABLE_NEEDS_CLEAR_CONSENT: number = -2;
/** joinCloudCryptoContract: the password does not open the cloud's parameters. */
export const CRYPTO_CONTRACT_WRONG_PASSWORD: number = -3;
/** changeMasterPassword: too many wrong current passwords; wait before trying again. Nothing changed. */
export const CRYPTO_CHANGE_LOCKED_OUT: number = -4;
/** How long enabling waits to learn whether the account already has a password. */
export const CRYPTO_ENABLE_CLOUD_CHECK_MS: number = 5000;

export const CRYPTO_OPERATION_CONFIGURE: number = 1;
export const CRYPTO_OPERATION_MIGRATE: number = 2;
export const CRYPTO_OPERATION_DISABLE: number = 3;
export const CRYPTO_OPERATION_RESET: number = 4;

export type CryptoDiagnosticEvent =
  'crypto_enable' | 'crypto_migrate' | 'crypto_disable' | 'crypto_reset';

export function recordCryptoOperation(event: CryptoDiagnosticEvent, outcome: DiagnosticOutcome,
  reason: number = CRYPTO_REASON_NONE, durationMs: number = 0, count: number = 0): void {
  recordDiagnosticEvent('data.local_store', event, outcome, 0, 0, reason, durationMs, count);
}

export function recordCryptoUnlock(status: string, method: number, durationMs: number): void {
  recordDiagnosticEvent('data.local_store', 'crypto_unlock', status === 'ok' ? 'succeeded' : 'failed',
    0, 0, cryptoUnlockStatusCode(status), durationMs, method);
}

export function recordCryptoGate(outcome: DiagnosticOutcome, code: number, durationMs: number = 0): void {
  recordDiagnosticEvent('data.local_store', 'crypto_gate', outcome, 0, 0, code, durationMs);
}

/** operation: which transition rolled back (0 for a lifecycle observation that is not one). */
export function recordCryptoLifecycle(outcome: DiagnosticOutcome, phase: CryptoLifecyclePhase | '',
  operation: number = 0, reason: number = CRYPTO_REASON_NONE): void {
  recordDiagnosticEvent('data.local_store', 'crypto_lifecycle', outcome, operation,
    cryptoLifecyclePhaseCode(phase), reason);
}
