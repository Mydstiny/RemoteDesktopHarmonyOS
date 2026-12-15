import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { TotpEntry, TotpAlgorithm } from '../model/TotpEntry';
import { TotpEngine } from './TotpEngine';
import { BoundedDocumentIo } from './BoundedDocumentIo';
import {
  AtsfTotpImportParser,
  AtsfTotpParseResult,
  totpEntryFromImportObject
} from './AtsfTotpImportParser';
import {
  isOtpAuthMigrationUri,
  parseOtpAuthMigrationUri,
  TotpMigrationAccount,
  TotpMigrationParseResult
} from './TotpMigrationPayloadParser';
import { t, tp } from './i18n/I18nService';

export type TotpImportFormatCode = 'google_authenticator' | 'txt' | 'csv' | 'atsf' | 'json' | '';

/** Google Authenticator "Transfer accounts" QR codes (otpauth-migration://), one batch per code. */
export function totpImportFromMigrationUri(uri: string): TotpImportResult {
  const parsed: TotpMigrationParseResult = parseOtpAuthMigrationUri(uri);
  const name: string = parsed.batchSize > 1 ?
    t('keyvault_crypto.totpimportservice.ba550a', undefined, '迁移码 ') + (parsed.batchIndex + 1).toString() + '/' + parsed.batchSize.toString() : t('keyvault_crypto.totpimportservice.706bd0', undefined, '迁移码');
  if (!parsed.ok) {
    return {
      ok: false,
      fileName: name,
      format: t('keyvault_crypto.totpimportservice.ccbb63', undefined, 'Google 验证器'),
      formatCode: 'google_authenticator',
      entries: [],
      error: parsed.error
    };
  }
  const now: number = Date.now();
  const entries: TotpEntry[] = parsed.accounts.map((account: TotpMigrationAccount): TotpEntry => {
    const entry: TotpEntry = new TotpEntry();
    entry.id = TotpEntry.generateId();
    entry.issuer = account.issuer;
    entry.account = account.account;
    entry.secret = account.secret;
    entry.digits = account.digits;
    entry.period = 30;
    entry.algorithm = account.algorithm === 'SHA256' ? TotpAlgorithm.SHA256 :
      (account.algorithm === 'SHA512' ? TotpAlgorithm.SHA512 : TotpAlgorithm.SHA1);
    entry.createdAt = now;
    return entry;
  });
  const skipped: string = parsed.skipped > 0 ? t('keyvault_crypto.totpimportservice.b9fc69', undefined, '（跳过 ') + tp('keyvault_crypto.totp_import_counter_skipped', parsed.skipped, undefined, '{count} 个计数器型账户）') : '';
  return {
    ok: true,
    fileName: name + skipped,
    format: t('keyvault_crypto.totpimportservice.ccbb63', undefined, 'Google 验证器'),
    formatCode: 'google_authenticator',
    entries,
    error: ''
  };
}


export interface TotpImportResult {
  ok: boolean
  fileName: string
  format: string
  formatCode?: TotpImportFormatCode
  entries: TotpEntry[]
  error: string
}

export function totpImportFileName(uri: string): string {
  let value: string = uri;
  const query = value.indexOf('?');
  if (query >= 0) { value = value.substring(0, query); }
  const slash = Math.max(value.lastIndexOf('/'), value.lastIndexOf('\\'));
  let name = slash >= 0 ? value.substring(slash + 1) : value;
  try { name = decodeURIComponent(name); } catch (_err) { /* keep URI tail */ }
  return name.length > 0 ? name : '2fa-import.atsf';
}

export const MAX_TOTP_IMPORT_ENTRIES: number = 2000;

export class TotpImportService {
  static readonly MAX_FILE_SIZE: number = 4 * 1024 * 1024;
  private atsfParser = new AtsfTotpImportParser();

  async pickAndParse(): Promise<TotpImportResult | null> {
    let file: fileIo.File | null = null;
    try {
      const options = new picker.DocumentSelectOptions();
      const uris = await new picker.DocumentViewPicker().select(options);
      if (uris.length === 0) { return null; }
      const uri = uris[0];
      const fileName = totpImportFileName(uri);
      file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const size = fileIo.statSync(file.fd).size;
      const read = BoundedDocumentIo.readFully(file.fd, size, TotpImportService.MAX_FILE_SIZE);
      if (!read.ok) {
        if (read.code === 'empty') {
          return this.failure(fileName, t('keyvault_crypto.totpimportservice.dfdb42', undefined, '文件为空'));
        }
        if (read.code === 'too_large') {
          return this.failure(fileName, t('keyvault_crypto.totpimportservice.bdbfd5', undefined, '文件超过 4 MB 限制'));
        }
        return this.failure(fileName, t('keyvault_crypto.totpimportservice.7e5ff3', undefined, '文件读取不完整'));
      }
      const text = new util.TextDecoder().decodeToString(read.bytes).replace(/^\uFEFF/, '');
      return this.parse(fileName, text);
    } catch (err) {
      return this.failure('', t('keyvault_crypto.totpimportservice.ce85cc', undefined, '文件读取失败：') + JSON.stringify(err));
    } finally {
      if (file !== null) { try { fileIo.closeSync(file); } catch (_closeErr) { /* ignore */ } }
    }
  }

  parse(fileName: string, text: string): TotpImportResult {
    const lower = fileName.toLowerCase();
    if (lower.endsWith('.csv')) { return this.parseCsv(fileName, text); }
    if (lower.endsWith('.txt')) { return this.parseText(fileName, text); }
    if (lower.endsWith('.atsf')) { return this.parseAtsf(fileName, text); }
    if (lower.endsWith('.json')) { return this.parseJson(fileName, text); }
    const trimmed = text.trim();
    const trimmedLower = trimmed.toLowerCase();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) { return this.parseJson(fileName, text); }
    if (trimmedLower.indexOf('otpauth://') >= 0 || trimmedLower.indexOf('otpauth-migration://') >= 0) {
      return this.parseText(fileName, text);
    }
    return this.failure(fileName, t('keyvault_crypto.totpimportservice.60831c', undefined, '不支持的文件格式，请选择 ATSF、TXT、JSON 或 CSV'));
  }

  private parseText(fileName: string, text: string): TotpImportResult {
    const lines = text.split(/\r?\n/);
    const entries: TotpEntry[] = [];
    for (let i = 0; i < lines.length && entries.length < MAX_TOTP_IMPORT_ENTRIES; i++) {
      const lowerLine: string = lines[i].toLowerCase();
      const migrationStart = lowerLine.indexOf('otpauth-migration://');
      if (migrationStart >= 0) {
        const migrated: TotpImportResult = totpImportFromMigrationUri(lines[i].substring(migrationStart).trim());
        for (let j = 0; j < migrated.entries.length && entries.length < MAX_TOTP_IMPORT_ENTRIES; j++) {
          entries.push(migrated.entries[j]);
        }
        continue;
      }
      // P1-24: Case-insensitive otpauth:// detection (supports OTPAUTH://TOTP/...).
      const start = lowerLine.indexOf('otpauth://');
      if (start < 0) { continue; }
      const entry = TotpEngine.parseOtpAuthUri(lines[i].substring(start).trim());
      if (entry !== null) { entries.push(entry); }
    }
    return entries.length > 0 ? this.success(fileName, 'TXT', entries) : this.failure(fileName, t('keyvault_crypto.totpimportservice.44af1b', undefined, '没有识别到有效的 otpauth 配置'));
  }

  private parseCsv(fileName: string, text: string): TotpImportResult {
    const rows: string[][] = this.parseCsvRecords(text);
    if (rows.length < 2) { return this.failure(fileName, t('keyvault_crypto.totpimportservice.db1420', undefined, 'CSV 没有账户数据')); }
    const headers = rows[0].map((value: string): string => value.trim().toLowerCase());
    const entries: TotpEntry[] = [];
    for (let i = 1; i < rows.length && entries.length < MAX_TOTP_IMPORT_ENTRIES; i++) {
      const values = rows[i];
      const issuer = this.csvValue(headers, values, 'issuer');
      const account = this.csvValue(headers, values, 'account');
      const secret = this.csvValue(headers, values, 'secret').replace(/\s+/g, '');
      // P2-16: Allow empty issuer when account + secret are valid.
      if ((issuer.length === 0 && account.length === 0) || secret.length === 0) { continue; }
      const entry = new TotpEntry();
      entry.id = TotpEntry.generateId();
      entry.issuer = issuer;
      entry.account = account;
      entry.secret = secret;
      const digitsRaw: string = this.csvValue(headers, values, 'digits');
      const periodRaw: string = this.csvValue(headers, values, 'period');
      const parsedDigits: number = /^\d+$/.test(digitsRaw) ? Number(digitsRaw) : 6;
      const parsedPeriod: number = /^\d+$/.test(periodRaw) ? Number(periodRaw) : 30;
      entry.digits = parsedDigits >= 4 && parsedDigits <= 10 ? parsedDigits : 6;
      entry.period = parsedPeriod >= 1 && parsedPeriod <= 3600 ? parsedPeriod : 30;
      entry.algorithm = this.algorithm(this.csvValue(headers, values, 'algorithm'));
      entries.push(entry);
    }
    return entries.length > 0 ? this.success(fileName, 'CSV', entries) : this.failure(fileName, t('keyvault_crypto.totpimportservice.c7b3ca', undefined, 'CSV 中没有有效账户'));
  }

  /** RFC 4180 CSV state machine supporting multi-line quoted fields (P2-16). */
  private parseCsvRecords(text: string): string[][] {
    const records: string[][] = [];
    let row: string[] = [];
    let field: string = '';
    let quoted: boolean = false;
    for (let i = 0; i < text.length; i++) {
      const ch: string = text.charAt(i);
      if (quoted) {
        if (ch === '"') {
          if (i + 1 < text.length && text.charAt(i + 1) === '"') {
            field += '"';
            i++;
          } else {
            quoted = false;
          }
        } else {
          field += ch;
        }
      } else if (ch === '"') {
        quoted = true;
      } else if (ch === ',') {
        row.push(field);
        field = '';
      } else if (ch === '\r' || ch === '\n') {
        if (ch === '\r' && i + 1 < text.length && text.charAt(i + 1) === '\n') { i++; }
        row.push(field);
        field = '';
        if (row.some((cell: string): boolean => cell.trim().length > 0)) {
          records.push(row);
        }
        row = [];
      } else {
        field += ch;
      }
    }
    if (field.length > 0 || row.length > 0) {
      row.push(field);
      if (row.some((cell: string): boolean => cell.trim().length > 0)) {
        records.push(row);
      }
    }
    return records;
  }

  private csvValue(headers: string[], values: string[], name: string): string {
    const index = headers.indexOf(name);
    return index >= 0 && index < values.length ? values[index].trim() : '';
  }

  private parseAtsf(fileName: string, text: string): TotpImportResult {
    const parsed: AtsfTotpParseResult = this.atsfParser.parse(text);
    return parsed.ok ? this.success(fileName, 'ATSF', parsed.entries) : this.failure(fileName, parsed.error);
  }

  private parseJson(fileName: string, text: string): TotpImportResult {
    try {
      const parsed = JSON.parse(text) as Object;
      let rows: Object[] = [];
      if (Array.isArray(parsed)) { rows = parsed as Object[]; }
      else {
        const root = parsed as Record<string, Object>;
        const value = root['entries'] ?? root['accounts'] ?? root['items'];
        if (Array.isArray(value)) { rows = value as Object[]; }
      }
      const entries: TotpEntry[] = [];
      for (let i = 0; i < rows.length && entries.length < MAX_TOTP_IMPORT_ENTRIES; i++) {
        const entry = totpEntryFromImportObject(rows[i]);
        if (entry !== null) { entries.push(entry); }
      }
      return entries.length > 0 ? this.success(fileName, 'JSON', entries) : this.failure(fileName, t('keyvault_crypto.totpimportservice.043732', undefined, 'JSON 中没有有效账户'));
    } catch (_err) {
      return this.failure(fileName, t('keyvault_crypto.totpimportservice.489817', undefined, 'JSON 文件损坏'));
    }
  }

  private algorithm(value: string): TotpAlgorithm {
    const normalized = value.toUpperCase();
    if (normalized === 'SHA256') { return TotpAlgorithm.SHA256; }
    if (normalized === 'SHA512') { return TotpAlgorithm.SHA512; }
    return TotpAlgorithm.SHA1;
  }

  private success(fileName: string, format: string, entries: TotpEntry[]): TotpImportResult {
    const lower: string = format.toLowerCase();
    const formatCode: TotpImportFormatCode =
      lower === 'txt' ? 'txt' :
      lower === 'csv' ? 'csv' :
      lower === 'atsf' ? 'atsf' :
      lower === 'json' ? 'json' : '';
    return { ok: true, fileName, format, formatCode, entries, error: '' };
  }

  private failure(fileName: string, error: string): TotpImportResult {
    return { ok: false, fileName, format: '', formatCode: '', entries: [], error };
  }
}
