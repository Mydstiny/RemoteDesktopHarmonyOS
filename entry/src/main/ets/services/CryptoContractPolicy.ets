import { BackupCryptoContract } from './BackupCryptoContractPolicy';

export type CloudCryptoContractDecision = 'unchanged' | 'adopt' | 'conflict';

/**
 * Compared on every cryptoparams download. Salt and verifier decide whether data
 * written under the local parameters could still be opened, so a device that has
 * its own parameters never loses them to the cloud, whatever the cloud now says.
 */
export function cloudCryptoContractDecision(
  local: BackupCryptoContract,
  remote: BackupCryptoContract
): CloudCryptoContractDecision {
  if (!local.configured) { return remote.configured ? 'adopt' : 'unchanged'; }
  return remote.configured && remote.salt === local.salt && remote.verifier === local.verifier
    ? 'unchanged' : 'conflict';
}

/** Background work may treat a held table as done; a resolution later pushes and pulls all of them. */
export function cryptoConflictHoldIsQuiet(source: string): boolean {
  return source === 'startup' || source === 'foreground' ||
    source === 'cloudEvent' || source === 'automaticPush';
}

/** The parameter rows in the shape DataCrypto derives from; null when they hold no salt and verifier. */
export function cryptoContractParamsFromRows(
  rows: Array<Record<string, string>>
): Record<string, string> | null {
  const names: Record<string, string> = {
    'crypto_salt': 'salt',
    'crypto_verifier': 'verifier',
    'crypto_kdf_iterations': 'kdfIterations',
    'crypto_key_version': 'keyVersion',
    'crypto_verifier_version': 'verifierVersion'
  };
  const params: Record<string, string> = {};
  for (let i = 0; i < rows.length; i++) {
    const name: string | undefined = names[rows[i]['key'] || ''];
    if (name !== undefined) { params[name] = rows[i]['value'] || ''; }
  }
  return params['salt'] && params['verifier'] ? params : null;
}

/** The parameters verified before an await must still describe the contract about to commit. */
export function cryptoContractParamsEqual(expected: Record<string, string>,
  current: Record<string, string> | null): boolean {
  if (current === null) { return false; }
  const fields: string[] = ['salt', 'verifier', 'kdfVersion', 'kdfIterations', 'keyVersion', 'verifierVersion'];
  return fields.every((field: string): boolean => (expected[field] || '') === (current[field] || ''));
}

/**
 * Written next to the new parameters when the master password is changed: the verifier of the
 * contract it replaced. Another device that still holds that verifier knows the cloud's parameters
 * are a password change of its own contract, not an unrelated one, and can say so. Older versions
 * keep the row as an ordinary parameter row and never read it.
 */
export const CRYPTO_PREVIOUS_VERIFIER_KEY: string = 'crypto_previous_verifier';

/** A master password change: the new contract's parameters and the verifier it replaces. */
export interface CryptoPasswordRotation {
  salt: string;
  verifier: string;
  kdfVersion: number;
  kdfIterations: number;
  keyVersion: number;
  verifierVersion: number;
  envelopeVersion: number;
  previousVerifier: string;
}

/** The key version after a change: one more than the stored one (a missing or broken value counts as 1). */
export function nextCryptoKeyVersion(stored: string): number {
  const value: number = Number(stored);
  const current: number = Number.isFinite(value) && value >= 1 ? Math.floor(value) : 1;
  return current + 1;
}

/** Whether the rotation may be committed: every field present, the key version moves forward. */
export function cryptoPasswordRotationValid(rotation: CryptoPasswordRotation): boolean {
  return rotation.salt !== '' && rotation.verifier !== '' && rotation.previousVerifier !== '' &&
    rotation.verifier !== rotation.previousVerifier &&
    Number.isInteger(rotation.kdfVersion) && rotation.kdfVersion >= 1 &&
    Number.isInteger(rotation.kdfIterations) && rotation.kdfIterations >= 100000 &&
    Number.isInteger(rotation.keyVersion) && rotation.keyVersion >= 2 &&
    Number.isInteger(rotation.verifierVersion) && rotation.verifierVersion >= 1 &&
    Number.isInteger(rotation.envelopeVersion) && rotation.envelopeVersion >= 1;
}

/** Parameter rows a change writes, in a fixed order; crypto_status turns active in the same transaction. */
export function cryptoPasswordRotationRows(rotation: CryptoPasswordRotation): Array<Record<string, string>> {
  const pairs: string[][] = [
    ['crypto_status', 'active'],
    ['crypto_salt', rotation.salt],
    ['crypto_verifier', rotation.verifier],
    ['crypto_kdf_version', rotation.kdfVersion.toString()],
    ['crypto_kdf_iterations', rotation.kdfIterations.toString()],
    ['crypto_key_version', rotation.keyVersion.toString()],
    ['crypto_verifier_version', rotation.verifierVersion.toString()],
    ['crypto_envelope_version', rotation.envelopeVersion.toString()],
    [CRYPTO_PREVIOUS_VERIFIER_KEY, rotation.previousVerifier]
  ];
  return pairs.map((pair: string[]): Record<string, string> => {
    const row: Record<string, string> = {};
    row['key'] = pair[0];
    row['value'] = pair[1];
    return row;
  });
}

export type CryptoContractRotationRelation =
  'remote_changed_from_local' | 'local_changed_from_remote' | 'unrelated';

function rowValue(rows: Array<Record<string, string>>, key: string): string {
  for (let i = 0; i < rows.length; i++) {
    if ((rows[i]['key'] || '') === key) { return rows[i]['value'] || ''; }
  }
  return '';
}

/**
 * How a held cloud contract relates to this device's: the cloud's password was changed from this
 * device's (another device changed it; join with the new password and keep the local data), this
 * device changed its password and the cloud still has the old one (the change has not been
 * uploaded yet, or another device put the old one back), or neither.
 */
export function cryptoContractRotationRelation(
  localRows: Array<Record<string, string>>,
  remoteRows: Array<Record<string, string>>
): CryptoContractRotationRelation {
  const localVerifier: string = rowValue(localRows, 'crypto_verifier');
  const remoteVerifier: string = rowValue(remoteRows, 'crypto_verifier');
  if (localVerifier === '' || remoteVerifier === '' || localVerifier === remoteVerifier) { return 'unrelated'; }
  if (rowValue(remoteRows, CRYPTO_PREVIOUS_VERIFIER_KEY) === localVerifier) { return 'remote_changed_from_local'; }
  if (rowValue(localRows, CRYPTO_PREVIOUS_VERIFIER_KEY) === remoteVerifier) { return 'local_changed_from_remote'; }
  return 'unrelated';
}
