export type CryptoEnvelopeKind =
  'plaintext' | 'legacy_v1' | 'vnc_v2' | 'scoped_v3' |
  'malformed_v1' | 'malformed_v2' | 'malformed_v3' |
  'unknown_versioned';

function decimalVersionPrefix(value: string): boolean {
  const colon: number = value.indexOf(':');
  if (colon <= 0) { return false; }
  const prefix: string = value.substring(0, colon);
  for (let i = 0; i < prefix.length; i++) {
    const code: number = prefix.charCodeAt(i);
    if (code < 48 || code > 57) { return false; }
  }
  return true;
}

const ENVELOPE_IV_BYTES: number = 12;
const ENVELOPE_TAG_BYTES: number = 16;
const BASE64_ALPHABET: string =
  'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const HEADED_ENVELOPE_FIELDS: string[] =
  ['cryptoVersion', 'keyVersion', 'scope', 'table', 'recordId', 'fieldName'];
const FUTURE_ENVELOPE_FIELDS: string[] = ['cryptoVersion'];

/** Decoded size of canonical padded base64, or -1 for anything else. */
function canonicalBase64Bytes(value: string): number {
  if (value.length === 0 || value.length % 4 !== 0) { return -1; }
  let padding: number = 0;
  if (value.charAt(value.length - 1) === '=') { padding++; }
  if (value.charAt(value.length - 2) === '=') { padding++; }
  const dataLength: number = value.length - padding;
  for (let i = 0; i < dataLength; i++) {
    if (BASE64_ALPHABET.indexOf(value.charAt(i)) < 0) { return -1; }
  }
  if (padding > 0) {
    // The bits a padded final character does not carry are always zero when encoded.
    const last: number = BASE64_ALPHABET.indexOf(value.charAt(dataLength - 1));
    if (last % (padding === 1 ? 4 : 16) !== 0) { return -1; }
  }
  return dataLength * 3 / 4 - (dataLength * 3 % 4) / 4;
}

/** One character per byte: enough to read JSON keys, which are ASCII. */
function base64ToByteString(value: string): string {
  let result: string = '';
  let bits: number = 0;
  let buffered: number = 0;
  for (let i = 0; i < value.length && value.charAt(i) !== '='; i++) {
    buffered = buffered * 64 + BASE64_ALPHABET.indexOf(value.charAt(i));
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      const divisor: number = Math.pow(2, bits);
      result += String.fromCharCode(Math.floor(buffered / divisor));
      buffered = buffered % divisor;
    }
  }
  return result;
}

function envelopeHeaderHasFields(encoded: string, fields: string[]): boolean {
  if (canonicalBase64Bytes(encoded) < 2) { return false; }
  try {
    const parsed: Object | null =
      JSON.parse(base64ToByteString(encoded)) as Object | null;
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return false;
    }
    const keys: string[] = Object.keys(parsed);
    for (let i = 0; i < fields.length; i++) {
      if (keys.indexOf(fields[i]) < 0) { return false; }
    }
    return true;
  } catch (_e) {
    return false;
  }
}

function sealedPartsAreValid(iv: string, sealed: string): boolean {
  return canonicalBase64Bytes(iv) === ENVELOPE_IV_BYTES &&
    canonicalBase64Bytes(sealed) >= ENVELOPE_TAG_BYTES;
}

/**
 * Only structures this app writes count as ciphertext, so anything a user can
 * type, such as "12:30" or "3:a:b:c", is plaintext and gets encrypted normally.
 * Ciphertext with an intact identifying part but damaged remainder stays
 * protected and is never rewritten.
 */
export function classifyCryptoEnvelope(value: string): CryptoEnvelopeKind {
  if (value.length === 0 || !decimalVersionPrefix(value)) {
    return 'plaintext';
  }
  const parts: string[] = value.split(':');
  if (parts[0] === '1') {
    // Two-part values such as "1:Password12345678" are user-typed plaintext, not a v1 envelope.
    // A v1 envelope always has three colon-separated parts: 1:<base64(12B IV)>:<base64(>=16B body)>.
    if (parts.length !== 3 || canonicalBase64Bytes(parts[1]) !== ENVELOPE_IV_BYTES) {
      return 'plaintext';
    }
    return sealedPartsAreValid(parts[1], parts[2]) ? 'legacy_v1' : 'malformed_v1';
  }
  if (parts[0] === '2' || parts[0] === '3') {
    if (!envelopeHeaderHasFields(parts[1], HEADED_ENVELOPE_FIELDS)) { return 'plaintext'; }
    const valid: boolean = parts.length === 4 && sealedPartsAreValid(parts[2], parts[3]);
    if (parts[0] === '2') { return valid ? 'vnc_v2' : 'malformed_v2'; }
    return valid ? 'scoped_v3' : 'malformed_v3';
  }
  return Number(parts[0]) > 3 && envelopeHeaderHasFields(parts[1], FUTURE_ENVELOPE_FIELDS)
    ? 'unknown_versioned' : 'plaintext';
}

/**
 * A version-looking secret is never treated as plaintext. Unknown or damaged
 * envelopes remain redacted and fail decryption until an explicit recovery
 * path understands them.
 */
export function cryptoEnvelopeIsProtected(value: string): boolean {
  return classifyCryptoEnvelope(value) !== 'plaintext';
}

/** Whether a stored value would be rewritten by a v3 migration. */
export function cryptoEnvelopeNeedsMigrationToV3(value: string): boolean {
  if (value.length === 0) { return false; }
  const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(value);
  return kind === 'plaintext' || kind === 'legacy_v1';
}

export function cryptoEnvelopeCanMigrateToV3(value: string): boolean {
  const kind: CryptoEnvelopeKind = classifyCryptoEnvelope(value);
  return kind === 'plaintext' || kind === 'legacy_v1' ||
    kind === 'scoped_v3';
}
