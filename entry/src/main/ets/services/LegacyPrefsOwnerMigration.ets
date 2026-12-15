/**
 * LegacyPrefsOwnerMigration.ets — 1.3.2 无损旧 Preferences 作用域迁移助手 (Copy-Verify-Switch-Retain)
 *
 * 规则 (1.3.2 计划 §7 / WP-4):
 * 1. 首次在 1.3.2 启动时一次性锁定“原安装主账号”(`legacy_prefs_upgrade_owner_v1`)，绝不随后续切号漂移。
 * 2. 只有当当前活跃账号 === 原安装主账号时，才允许把历史未隔离的全局 Preferences 键拷入该账号新作用域。
 * 3. 迁移严格执行 Copy → Readback Verify → Mark Migrated，并**保留旧键不删**以防异常回退丢数据。
 * 4. 零重型依赖（仅引用 @kit.AbilityKit / @kit.ArkData），内置纯 ArkTS SHA-256 派生 `owner-<sha256>`，
 *    与 `AccountScopePolicy.ownerScopeIdForUnionId()` 逐字节一致，且便于宿主机测试零桩复用。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

const MIGRATION_PREFS_NAME: string = 'RemoteDesktopLegacyMigration';
const LEGACY_OWNER_KEY: string = 'legacy_prefs_upgrade_owner_v1';
const MIGRATED_PREFIX: string = 'legacy_prefs_migrated_v1:';
// Matches AccountKitService.ets (STORE_NAME = 'AccountKitCreds', KEY_CREDENTIAL = 'credential_json').
const ACCOUNT_KIT_PREFS_NAME: string = 'AccountKitCreds';
const ACCOUNT_KIT_CREDENTIAL_KEY: string = 'credential_json';
const OWNER_SCOPE_HASH_PREFIX: string = 'RemoteDeskHarmonyOS:owner:v1:';
const DEVICE_LOCAL_SCOPE: string = 'device-local';

const SHA256_K: number[] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];

function utf8Bytes(input: string): number[] {
  const bytes: number[] = [];
  for (let i: number = 0; i < input.length; i++) {
    let code: number = input.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < input.length) {
      const low: number = input.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        code = ((code - 0xd800) << 10) + (low - 0xdc00) + 0x10000;
        i++;
      }
    }
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      bytes.push(
        0xf0 | (code >> 18),
        0x80 | ((code >> 12) & 0x3f),
        0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f)
      );
    }
  }
  return bytes;
}

function pureSha256Hex(input: string): string {
  const msg: number[] = utf8Bytes(input);
  const bitLenHi: number = Math.floor((msg.length * 8) / 0x100000000);
  const bitLenLo: number = (msg.length * 8) >>> 0;
  msg.push(0x80);
  while ((msg.length % 64) !== 56) {
    msg.push(0);
  }
  msg.push(
    (bitLenHi >>> 24) & 0xff, (bitLenHi >>> 16) & 0xff, (bitLenHi >>> 8) & 0xff, bitLenHi & 0xff,
    (bitLenLo >>> 24) & 0xff, (bitLenLo >>> 16) & 0xff, (bitLenLo >>> 8) & 0xff, bitLenLo & 0xff
  );

  let h0: number = 0x6a09e667;
  let h1: number = 0xbb67ae85;
  let h2: number = 0x3c6ef372;
  let h3: number = 0xa54ff53a;
  let h4: number = 0x510e527f;
  let h5: number = 0x9b05688c;
  let h6: number = 0x1f83d9ab;
  let h7: number = 0x5be0cd19;
  const w: number[] = new Array<number>(64).fill(0);

  for (let offset: number = 0; offset < msg.length; offset += 64) {
    for (let i: number = 0; i < 16; i++) {
      const idx: number = offset + i * 4;
      w[i] = ((msg[idx] << 24) | (msg[idx + 1] << 16) | (msg[idx + 2] << 8) | msg[idx + 3]) >>> 0;
    }
    for (let i: number = 16; i < 64; i++) {
      const w15: number = w[i - 15];
      const w2: number = w[i - 2];
      const s0: number = (((w15 >>> 7) | (w15 << 25)) ^ ((w15 >>> 18) | (w15 << 14)) ^ (w15 >>> 3)) >>> 0;
      const s1: number = (((w2 >>> 17) | (w2 << 15)) ^ ((w2 >>> 19) | (w2 << 13)) ^ (w2 >>> 10)) >>> 0;
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }
    let a: number = h0;
    let b: number = h1;
    let c: number = h2;
    let d: number = h3;
    let e: number = h4;
    let f: number = h5;
    let g: number = h6;
    let h: number = h7;
    for (let i: number = 0; i < 64; i++) {
      const s1: number = (((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7))) >>> 0;
      const ch: number = ((e & f) ^ ((~e) & g)) >>> 0;
      const temp1: number = (h + s1 + ch + SHA256_K[i] + w[i]) >>> 0;
      const s0: number = (((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10))) >>> 0;
      const maj: number = ((a & b) ^ (a & c) ^ (b & c)) >>> 0;
      const temp2: number = (s0 + maj) >>> 0;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }
    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
  }

  const words: number[] = [h0, h1, h2, h3, h4, h5, h6, h7];
  let hex: string = '';
  for (let i: number = 0; i < words.length; i++) {
    hex += (words[i] >>> 0).toString(16).padStart(8, '0');
  }
  return hex;
}

/** Pure-ArkTS derivation matching `AccountScopePolicy.ownerScopeIdForUnionId()`. */
export function deriveLegacyOwnerScopeFromUnionId(unionId: string): string {
  const normalized: string = unionId.trim();
  if (normalized.length === 0) {
    return '';
  }
  return 'owner-' + pureSha256Hex(OWNER_SCOPE_HASH_PREFIX + normalized);
}

function parseSavedUnionId(rawCredentialJson: string): string {
  const trimmed: string = rawCredentialJson.trim();
  if (trimmed === '') {
    return '';
  }
  try {
    const parsed: Object = JSON.parse(trimmed) as Object;
    if (parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed)) {
      const rec: Record<string, Object> = parsed as Record<string, Object>;
      const uid: Object | undefined = rec['unionID'];
      if (typeof uid === 'string' && (uid as string).trim() !== '') {
        return (uid as string).trim();
      }
    }
  } catch (_jsonErr) {
    // Ignore corrupt credential JSON; caller will avoid permanently locking an unverified fallback.
  }
  return '';
}

export function normalizeMigrationOwnerScope(ownerScopeId: string): string {
  const trimmed: string = ownerScopeId.trim();
  if (trimmed === '' || trimmed === 'local') {
    return DEVICE_LOCAL_SCOPE;
  }
  return trimmed;
}

/**
 * Returns the immutable pre-1.3.2 installation owner. On first call, captures either the
 * active signed-in owner (`owner-<sha256>`) or derives it from the persisted `AccountKitCreds`
 * `credential_json.unionID`, falling back to `'device-local'` ONLY when `AccountKitCreds` is
 * confirmed readable with no saved account. Never commits `'device-local'` on transient read errors.
 */
export function resolveLegacyPrefsUpgradeOwner(
  context: common.Context,
  currentOwnerHint: string = ''
): string {
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(
      context, { name: MIGRATION_PREFS_NAME });
    const existing: preferences.ValueType = prefs.getSync(LEGACY_OWNER_KEY, '');
    if (typeof existing === 'string' && existing.trim() !== '') {
      return normalizeMigrationOwnerScope(existing);
    }
    let resolved: string = currentOwnerHint.trim();
    let accountStoreReadUncertain: boolean = false;
    if (resolved === '' || resolved === 'local' || resolved === DEVICE_LOCAL_SCOPE) {
      try {
        const accountPrefs: preferences.Preferences = preferences.getPreferencesSync(
          context, { name: ACCOUNT_KIT_PREFS_NAME });
        const rawCred: preferences.ValueType = accountPrefs.getSync(ACCOUNT_KIT_CREDENTIAL_KEY, '');
        if (typeof rawCred === 'string' && rawCred.trim() !== '') {
          const unionId: string = parseSavedUnionId(rawCred);
          if (unionId !== '') {
            resolved = deriveLegacyOwnerScopeFromUnionId(unionId);
          } else {
            // Non-empty credential_json that could not be parsed cleanly: do not lock device-local prematurely.
            accountStoreReadUncertain = true;
          }
        }
      } catch (_accountReadError) {
        // AccountKitCreds could not be read yet: do not permanently commit device-local.
        accountStoreReadUncertain = true;
      }
    }
    const lockedOwner: string = normalizeMigrationOwnerScope(resolved);
    if (lockedOwner === DEVICE_LOCAL_SCOPE && accountStoreReadUncertain) {
      return lockedOwner;
    }
    prefs.putSync(LEGACY_OWNER_KEY, lockedOwner);
    prefs.flushSync();
    return lockedOwner;
  } catch (_error) {
    return normalizeMigrationOwnerScope(currentOwnerHint);
  }
}

export function isLegacyPrefsStoreMigrated(
  context: common.Context,
  storeTag: string,
  ownerScopeId: string
): boolean {
  const owner: string = normalizeMigrationOwnerScope(ownerScopeId);
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(
      context, { name: MIGRATION_PREFS_NAME });
    return prefs.getSync(MIGRATED_PREFIX + storeTag + ':' + owner, '') === '1';
  } catch (_error) {
    return false;
  }
}

export function markLegacyPrefsStoreMigrated(
  context: common.Context,
  storeTag: string,
  ownerScopeId: string
): boolean {
  const owner: string = normalizeMigrationOwnerScope(ownerScopeId);
  try {
    const prefs: preferences.Preferences = preferences.getPreferencesSync(
      context, { name: MIGRATION_PREFS_NAME });
    const key: string = MIGRATED_PREFIX + storeTag + ':' + owner;
    prefs.putSync(key, '1');
    prefs.flushSync();
    return prefs.getSync(key, '') === '1';
  } catch (_error) {
    return false;
  }
}

/**
 * Convenience predicate: true iff `ownerScopeId` matches the immutable pre-1.3.2 install owner
 * and `storeTag` has not yet completed Copy-Verify-Switch-Retain migration for this owner.
 */
export function legacyPrefsMigrationEligible(
  context: common.Context,
  storeTag: string,
  ownerScopeId: string
): boolean {
  const owner: string = normalizeMigrationOwnerScope(ownerScopeId);
  if (isLegacyPrefsStoreMigrated(context, storeTag, owner)) {
    return false;
  }
  const upgradeOwner: string = resolveLegacyPrefsUpgradeOwner(context, owner);
  return upgradeOwner === owner;
}
