export type SshStoreCryptoMode = 'disable' | 'rekey';
export type SshStoreCryptoRecovery = 'normal' | 'historical' | 'blocked';
export type SshStoreCryptoSettlement = 'publish' | 'proved_historical' | 'proved_commands_only' | 'leave_shared_unchanged';
export type SshStoreCryptoPhase = 'staging' | 'prepared' | 'committed' | 'finalized';
export type SshStoreCryptoRowKind = 'commands' | 'log_index' | 'log_chunk';

export const SSH_STORE_CRYPTO_MAX_ROWS: number = 2050;

export interface SshStoreCryptoOrigin {
  id: string;
  owner: string;
  storeIdentity: string;
}

export interface SshStoreCryptoReceipt extends SshStoreCryptoOrigin {
  version: number;
  mode: SshStoreCryptoMode;
  phase: SshStoreCryptoPhase;
  rows: number;
  wrappedKey: string;
  targetVerifier: string;
}

export interface SshStoreCryptoRow {
  kind: SshStoreCryptoRowKind;
  id: string;
  value: string;
  sourceHash: string;
}

export type SshStoreCryptoWriter =
  (kind: SshStoreCryptoRowKind, id: string, value: string, sourceHash: string) => boolean;

export function validSshStoreCryptoId(id: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id);
}

export function sshStoreCryptoReceiptKey(owner: string): string {
  return 'ssh_store_crypto_v1:' + owner;
}

export function sshStoreCryptoReceiptPhase(receipt: SshStoreCryptoReceipt, phase: SshStoreCryptoPhase,
  targetVerifier: string = ''): SshStoreCryptoReceipt {
  return {
    version: receipt.version, id: receipt.id, owner: receipt.owner, storeIdentity: receipt.storeIdentity,
    mode: receipt.mode, phase: phase, rows: receipt.rows,
    wrappedKey: phase === 'finalized' ? '' : receipt.wrappedKey, targetVerifier: targetVerifier
  };
}

export function sameSshStoreCryptoOrigin(left: SshStoreCryptoOrigin | null | undefined,
  right: SshStoreCryptoOrigin): boolean {
  return left !== null && left !== undefined && left.id === right.id &&
    left.owner === right.owner && left.storeIdentity === right.storeIdentity;
}

export function parseSshStoreCryptoReceipt(raw: string, owner: string, storeIdentity: string = ''): SshStoreCryptoReceipt | null {
  try {
    const r: SshStoreCryptoReceipt = JSON.parse(raw) as SshStoreCryptoReceipt;
    if (r.version !== 2 || typeof r.id !== 'string' || !validSshStoreCryptoId(r.id) || r.owner !== owner ||
      typeof r.storeIdentity !== 'string' || r.storeIdentity.length === 0 ||
      (storeIdentity !== '' && r.storeIdentity !== storeIdentity) || owner.length === 0 || (r.mode !== 'disable' && r.mode !== 'rekey') ||
      !Number.isInteger(r.rows) || r.rows < 0 || r.rows > SSH_STORE_CRYPTO_MAX_ROWS ||
      typeof r.wrappedKey !== 'string' || r.wrappedKey.length > 128 ||
      typeof r.targetVerifier !== 'string' || r.targetVerifier.length > 128) { return null; }
    switch (r.phase) {
      case 'staging': return r.rows === 0 && r.wrappedKey === '' && r.targetVerifier === '' ? r : null;
      case 'prepared': return r.wrappedKey !== '' && r.targetVerifier === '' ? r : null;
      case 'committed': return r.wrappedKey !== '' &&
        (r.mode === 'rekey' ? r.targetVerifier !== '' : r.targetVerifier === '') ? r : null;
      case 'finalized': return r.wrappedKey === '' && r.targetVerifier === '' ? r : null;
      default: return null;
    }
  } catch (_error) {
    return null;
  }
}
