import { common } from '@kit.AbilityKit';
import { buffer, util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { huks } from '@kit.UniversalKeystoreKit';
import { DataCrypto } from '../DataCrypto';
import { SshStoreCryptoReceipt, SshStoreCryptoRow, validSshStoreCryptoId } from './SshStoreCryptoReceipt';

const STAGE_ROOT: string = 'ssh-crypto-stage-v1';
const STAGE_TABLE: string = 'ssh-crypto-stage-v1';
const KEY_ALIAS: string = 'remotedesk.ssh.crypto-stage.v1';
const KEY_BYTES: number = 32;
const NONCE_BYTES: number = 12;
const TAG_BYTES: number = 16;
const MAX_ROW_BYTES: number = 16 * 1024 * 1024;

function stageDirectory(context: common.Context, id: string): string {
  if (!validSshStoreCryptoId(id)) { throw new Error('invalid SSH stage identity'); }
  return context.filesDir + '/' + STAGE_ROOT + '/' + id;
}

export function createSshCryptoStage(context: common.Context, id: string): void {
  fileIo.mkdirSync(stageDirectory(context, id), true);
}

export function syncSshCryptoStage(context: common.Context, id: string): void {
  const directories: string[] = [stageDirectory(context, id), context.filesDir + '/' + STAGE_ROOT, context.filesDir];
  for (let i: number = 0; i < directories.length; i++) {
    const directory = fileIo.openSync(directories[i], fileIo.OpenMode.READ_ONLY);
    try { fileIo.fsyncSync(directory.fd); } finally { fileIo.closeSync(directory); }
  }
}

export function sshCryptoStageHasExactRows(context: common.Context, receipt: SshStoreCryptoReceipt): boolean {
  try {
    const names: Set<string> = new Set<string>(fileIo.listFileSync(stageDirectory(context, receipt.id)));
    if (names.size !== receipt.rows) { return false; }
    for (let sequence: number = 0; sequence < receipt.rows; sequence++) {
      if (!names.has(sequence.toString())) { return false; }
    }
    return true;
  } catch (_error) { return false; }
}

export function removeSshCryptoStage(context: common.Context, id: string): boolean {
  try {
    fileIo.rmdirSync(stageDirectory(context, id));
    return true;
  } catch (err) {
    return (err as BusinessError).code === 13900002;
  }
}

function readStageContent(filename: string): string {
  const file = fileIo.openSync(filename, fileIo.OpenMode.READ_ONLY);
  try {
    const size: number = fileIo.statSync(file.fd).size;
    if (size <= 0 || size > MAX_ROW_BYTES) { throw new Error('invalid SSH stage row size'); }
    const bytes: ArrayBuffer = new ArrayBuffer(size);
    if (fileIo.readSync(file.fd, bytes) !== size) { throw new Error('incomplete SSH stage row'); }
    return buffer.from(new Uint8Array(bytes)).toString('utf8');
  } finally {
    fileIo.closeSync(file);
  }
}

export function saveSshCryptoStageRow(context: common.Context, receipt: SshStoreCryptoReceipt, key: Uint8Array,
  sequence: number, row: SshStoreCryptoRow): void {
  const crypto: DataCrypto = DataCrypto.getInstance();
  const record: string = receipt.id + ':' + sequence.toString();
  const sealed: string = crypto.withTemporaryKey(key, (): string =>
    crypto.encryptScoped(receipt.owner, STAGE_TABLE, record, 'payload', JSON.stringify(row), 0));
  if (sealed.length <= 0 || sealed.length > MAX_ROW_BYTES) { throw new Error('invalid SSH stage row size'); }
  const filename: string = stageDirectory(context, receipt.id) + '/' + sequence.toString();
  const file = fileIo.openSync(filename,
    fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
  try {
    if (fileIo.writeSync(file.fd, sealed) !== sealed.length) { throw new Error('incomplete SSH stage write'); }
    fileIo.fsyncSync(file.fd);
  } finally {
    fileIo.closeSync(file);
  }
  if (readStageContent(filename) !== sealed) { throw new Error('SSH stage readback failed'); }
}

export function openSshCryptoStageRow(context: common.Context, receipt: SshStoreCryptoReceipt, key: Uint8Array,
  sequence: number): SshStoreCryptoRow {
  const filename: string = stageDirectory(context, receipt.id) + '/' + sequence.toString();
  const sealed: string = readStageContent(filename);
  const crypto: DataCrypto = DataCrypto.getInstance();
  const body: string = crypto.withTemporaryKey(key, (): string =>
    crypto.decryptScoped(receipt.owner, STAGE_TABLE, receipt.id + ':' + sequence.toString(), 'payload', sealed, 0));
  const row: SshStoreCryptoRow = JSON.parse(body) as SshStoreCryptoRow;
  if ((row.kind !== 'commands' && row.kind !== 'log_index' && row.kind !== 'log_chunk') ||
    typeof row.id !== 'string' || typeof row.value !== 'string' || row.value.length === 0 ||
    typeof row.sourceHash !== 'string' || !/^[0-9a-f]{64}$/.test(row.sourceHash)) {
    throw new Error('invalid SSH stage row');
  }
  return row;
}

export function newSshCryptoStagingKey(): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(KEY_BYTES).data;
}

function huksProperties(purpose: number): huks.HuksParam[] {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
    { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
    { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM }
  ];
}

async function runHuks(purpose: huks.HuksKeyPurpose, receipt: SshStoreCryptoReceipt, data: Uint8Array,
  nonce: Uint8Array, tag: Uint8Array | null): Promise<Uint8Array> {
  const properties: huks.HuksParam[] = huksProperties(purpose);
  const context: string = JSON.stringify([STAGE_TABLE, receipt.owner, receipt.storeIdentity, receipt.id, receipt.mode]);
  properties.push(
    { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
    { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: new util.TextEncoder().encodeInto(context) });
  if (tag !== null) { properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: tag }); }
  const session: huks.HuksSessionHandle = await huks.initSession(KEY_ALIAS, { properties });
  let finished: boolean = false;
  try {
    const result: huks.HuksReturnResult =
      await huks.finishSession(session.handle, { properties, inData: data });
    finished = true;
    if (result.outData === undefined) { throw new Error('SSH staging key unavailable'); }
    return result.outData as Uint8Array;
  } finally {
    if (!finished) {
      try { await huks.abortSession(session.handle, { properties: [] }); } catch (_err) { /* session closed */ }
    }
  }
}

export async function wrapSshCryptoStagingKey(receipt: SshStoreCryptoReceipt, key: Uint8Array): Promise<string> {
  let exists: boolean = false;
  try { exists = await huks.isKeyItemExist(KEY_ALIAS, { properties: [] }); } catch (err) {
    if ((err as BusinessError).code !== 12000011) { throw new Error('SSH staging device key unavailable'); }
  }
  if (!exists) {
    await huks.generateKeyItem(KEY_ALIAS, { properties: huksProperties(
      huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT) });
  }
  const nonce: Uint8Array = cryptoFramework.createRandom().generateRandomSync(NONCE_BYTES).data;
  const wrapped: Uint8Array = await runHuks(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT, receipt, key, nonce, null);
  if (wrapped.length !== KEY_BYTES + TAG_BYTES) { throw new Error('invalid SSH wrapped key'); }
  const envelope: Uint8Array = new Uint8Array(NONCE_BYTES + wrapped.length);
  envelope.set(nonce);
  envelope.set(wrapped, NONCE_BYTES);
  return new util.Base64Helper().encodeToStringSync(envelope);
}

export async function openSshCryptoStagingKey(receipt: SshStoreCryptoReceipt): Promise<Uint8Array> {
  const bytes: Uint8Array = new util.Base64Helper().decodeSync(receipt.wrappedKey);
  if (bytes.length !== NONCE_BYTES + KEY_BYTES + TAG_BYTES) { throw new Error('invalid SSH wrapped key'); }
  const key: Uint8Array = await runHuks(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT, receipt,
    bytes.slice(NONCE_BYTES, NONCE_BYTES + KEY_BYTES), bytes.slice(0, NONCE_BYTES),
    bytes.slice(NONCE_BYTES + KEY_BYTES));
  if (key.length !== KEY_BYTES) { key.fill(0); throw new Error('invalid SSH stage key'); }
  return key;
}
