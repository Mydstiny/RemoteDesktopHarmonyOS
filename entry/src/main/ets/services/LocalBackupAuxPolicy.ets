/**
 * LocalBackupAuxPolicy.ets — Pure validation, sanitization, and summary helpers
 * for optional Local Backup v3 auxiliary sections (WP-7 / D4):
 * - SSH multi-hop proxy profiles, port-forwarding profiles, snippets & startup commands
 * - Non-sensitive Diagnostic AI provider profiles/settings & custom AI skills (API keys STRICTLY excluded)
 *
 * 1.3.1 Backward-Compatibility Rule:
 * - Whenever all auxiliary sections are empty / default, `sanitizeLocalBackupAuxForExport`
 *   returns `undefined` so `createLocalBackupDocument` omits `auxBackup` entirely,
 *   producing a v3 JSON document 100% byte-identical to 1.3.1.
 * - 1.3.2 validators always accept v1, v2, and 1.2.x/1.3.0/1.3.1 v3 backups without `auxBackup`.
 */
import { util } from '@kit.ArkTS';
import { localBackupRestoreDigestValid, localBackupRestoreOperationIdValid } from './LocalBackupRestoreReceipt';
import { BackupSensitivityMode } from './BackupManifestV3';
import {
  SshProxyProfileV1,
  deserializeSshProxyProfiles,
  serializeSshProxyProfiles,
  sshProxyProfileIsPersistable
} from './SshProxyProfilePolicy';
import {
  SshForwardingProfile,
  validateSshForwardingProfiles
} from './SshForwardingPolicy';
import {
  SSH_PRODUCTIVITY_MAX_SNIPPETS,
  SshSnippetV1,
  SshStartupCommandV1,
  normalizeSshSnippet,
  sshSnippetAllowedAsStartup
} from './ssh/productivity/SshProductivityPolicy';
import { SshJumpHop } from '../types/rdpnapi';

export const LOCAL_BACKUP_AUX_VERSION: number = 1;
export const LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_TABLE: string = 'auxbackup/sshproductivity';
export const LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_RECORD: string = 'productivity';
export const LOCAL_BACKUP_SSH_PRODUCTIVITY_AAD_FIELD: string = 'payload';
export const PENDING_SSH_PRODUCTIVITY_AUX_PREFS: string = 'RemoteDesktopPendingAuxRestore';
const PENDING_SSH_PRODUCTIVITY_AUX_KEY_PREFIX: string = 'pending_ssh_prod_v1:';
const PENDING_SCOPED_SSH_PRODUCTIVITY_AUX_KEY_PREFIX: string = 'pending_ssh_prod_scoped_v2:';
const MAX_AUX_PROXY_PROFILES: number = 256;
const MAX_AUX_FORWARDING_HOSTS: number = 256;
const MAX_AUX_STARTUP_COMMANDS: number = 64;
const MAX_AUX_ENCRYPTED_PRODUCTIVITY_CHARS: number = 524288;
const MAX_PENDING_AUX_RESTORE_QUEUE: number = 16;
const MAX_PENDING_AUX_RESTORE_BYTES: number =
  MAX_PENDING_AUX_RESTORE_QUEUE * (MAX_AUX_ENCRYPTED_PRODUCTIVITY_CHARS + 4096);

export interface PendingSshProductivityConsumer {
  storeIdentity: string;
  fileDigest: string;
  operationId: string;
  operationSequence: number;
  operationSeriesId: string;
}

export interface PendingEncryptedSshProductivityRestore {
  cipher: string;
  sourceOwner: string;
  resetEpoch: number;
  verifierFingerprint?: string;
  restoreDigests?: string[];
  restoreConsumers?: PendingSshProductivityConsumer[];
}

export function pendingSshProductivityAuxKey(ownerScopeId: string): string {
  const normalized: string = ownerScopeId.trim();
  return PENDING_SSH_PRODUCTIVITY_AUX_KEY_PREFIX + (normalized !== '' ? normalized : 'device-local');
}

/** Version 1 stays readable for receipts whose original physical library was never recorded. */
export function pendingScopedSshProductivityAuxKey(ownerScopeId: string): string {
  const normalized: string = ownerScopeId.trim();
  return PENDING_SCOPED_SSH_PRODUCTIVITY_AUX_KEY_PREFIX + (normalized !== '' ? normalized : 'device-local');
}

export function serializePendingEncryptedSshProductivityRestore(
  entry: PendingEncryptedSshProductivityRestore
): string {
  const out: Record<string, Object> = {};
  out['cipher'] = entry.cipher;
  out['sourceOwner'] = entry.sourceOwner.trim();
  out['resetEpoch'] = Number.isFinite(entry.resetEpoch) && entry.resetEpoch >= 0
    ? Math.floor(entry.resetEpoch) : 0;
  if (typeof entry.verifierFingerprint === 'string' && entry.verifierFingerprint.trim() !== '') {
    out['verifierFingerprint'] = entry.verifierFingerprint.trim();
  }
  if (entry.restoreDigests !== undefined && entry.restoreDigests.length > 0) {
    out['restoreDigests'] = entry.restoreDigests;
  }
  if (entry.restoreConsumers !== undefined && entry.restoreConsumers.length > 0) {
    out['restoreConsumers'] = entry.restoreConsumers;
  }
  return JSON.stringify(out);
}

export function parsePendingEncryptedSshProductivityRestore(
  raw: string
): PendingEncryptedSshProductivityRestore | null {
  if (raw.trim() === '') { return null; }
  try {
    const parsed: Object = JSON.parse(raw) as Object;
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return null;
    }
    return parseSinglePendingAuxEntry(parsed as Record<string, Object>);
  } catch (_err) {
    return null;
  }
}

function parseSinglePendingAuxEntry(
  obj: Record<string, Object>
): PendingEncryptedSshProductivityRestore | null {
  if (!isValidEncryptedProductivityEnvelope(obj['cipher'])) { return null; }
  if ((obj['sourceOwner'] !== undefined && typeof obj['sourceOwner'] !== 'string') ||
    (obj['resetEpoch'] !== undefined && (typeof obj['resetEpoch'] !== 'number' ||
      !Number.isSafeInteger(obj['resetEpoch'] as number) || (obj['resetEpoch'] as number) < 0)) ||
    (obj['verifierFingerprint'] !== undefined && typeof obj['verifierFingerprint'] !== 'string')) {
    return null;
  }
  const sourceOwner: string = typeof obj['sourceOwner'] === 'string' ? (obj['sourceOwner'] as string).trim() : '';
  const rawEpoch: number = typeof obj['resetEpoch'] === 'number' ? obj['resetEpoch'] as number : 0;
  const resetEpoch: number = Number.isFinite(rawEpoch) && rawEpoch >= 0 ? Math.floor(rawEpoch) : 0;
  const verifierFingerprint: string = typeof obj['verifierFingerprint'] === 'string'
    ? (obj['verifierFingerprint'] as string).trim() : '';
  const entry: PendingEncryptedSshProductivityRestore = {
    cipher: obj['cipher'] as string,
    sourceOwner,
    resetEpoch
  };
  if (verifierFingerprint !== '') {
    entry.verifierFingerprint = verifierFingerprint;
  }
  if (obj['restoreDigests'] !== undefined) {
    const value: Object = obj['restoreDigests'];
    if (!Array.isArray(value)) { return null; }
    const digests: Set<string> = new Set<string>();
    for (const digest of value as Object[]) {
      if (typeof digest !== 'string' || !localBackupRestoreDigestValid(digest as string)) { return null; }
      digests.add(digest as string);
    }
    entry.restoreDigests = Array.from(digests);
  }
  if (obj['restoreConsumers'] !== undefined) {
    const value: Object = obj['restoreConsumers'];
    if (!Array.isArray(value)) { return null; }
    const consumers: PendingSshProductivityConsumer[] = [];
    const keys: Set<string> = new Set<string>();
    for (const item of value as Object[]) {
      if (item === null || typeof item !== 'object' || Array.isArray(item)) { return null; }
      const consumer: PendingSshProductivityConsumer = item as PendingSshProductivityConsumer;
      if (Object.keys(item).length !== 5 ||
        typeof consumer.storeIdentity !== 'string' || consumer.storeIdentity.trim() === '' ||
        consumer.storeIdentity.length > 256 || typeof consumer.fileDigest !== 'string' ||
        !localBackupRestoreDigestValid(consumer.fileDigest) || typeof consumer.operationId !== 'string' ||
        !localBackupRestoreOperationIdValid(consumer.operationId, consumer.fileDigest) ||
        !Number.isSafeInteger(consumer.operationSequence) || consumer.operationSequence < 0 ||
        typeof consumer.operationSeriesId !== 'string' ||
        !localBackupRestoreOperationIdValid(consumer.operationSeriesId, consumer.fileDigest) ||
        (consumer.operationId === 'portable:' + consumer.fileDigest) !== (consumer.operationSequence === 0)) {
        return null;
      }
      const key: string = JSON.stringify([consumer.storeIdentity, consumer.operationId]);
      if (!keys.has(key)) {
        keys.add(key);
        consumers.push(consumer);
      }
    }
    entry.restoreConsumers = consumers;
  }
  return entry;
}

export function pendingSshProductivityHasReceipt(entry: PendingEncryptedSshProductivityRestore): boolean {
  return (entry.restoreConsumers?.length ?? 0) > 0 || (entry.restoreDigests?.length ?? 0) > 0;
}

export type PendingSshProductivityQueueState = 'missing' | 'valid_empty' | 'valid' | 'corrupt' | 'future';

export interface PendingSshProductivityQueueRecord {
  entry: PendingEncryptedSshProductivityRestore | null;
  raw: Object | null;
  issue: '' | 'corrupt' | 'future';
}

export interface PendingSshProductivityQueue {
  state: PendingSshProductivityQueueState;
  records: PendingSshProductivityQueueRecord[] | null;
}

export interface PendingSshProductivityQueueAppend {
  state: 'queued' | 'duplicate' | 'full' | 'unreadable';
  value: string;
}

function inspectPendingSshProductivityRecord(raw: Object | null): PendingSshProductivityQueueRecord {
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    return { entry: null, raw, issue: 'corrupt' };
  }
  const fields: Record<string, Object> = raw as Record<string, Object>;
  const cipher: Object = fields['cipher'];
  if (Object.keys(fields).some((key: string): boolean => key !== 'cipher' && key !== 'sourceOwner' &&
    key !== 'resetEpoch' && key !== 'verifierFingerprint' && key !== 'restoreDigests' && key !== 'restoreConsumers') ||
    (typeof cipher === 'string' && /^[0-9]+:/.test(cipher as string) && !/^[123]:/.test(cipher as string))) {
    return { entry: null, raw, issue: 'future' };
  }
  const entry: PendingEncryptedSshProductivityRestore | null = parseSinglePendingAuxEntry(fields);
  return { entry, raw, issue: entry === null ? 'corrupt' : '' };
}

/** Keep unrecognized array entries opaque so other records can settle independently. */
export function inspectPendingSshProductivityQueue(raw: string | null): PendingSshProductivityQueue {
  if (raw === null) { return { state: 'missing', records: [] }; }
  if (raw.length > MAX_PENDING_AUX_RESTORE_BYTES ||
    new util.TextEncoder().encode(raw).length > MAX_PENDING_AUX_RESTORE_BYTES) {
    return { state: 'corrupt', records: null };
  }
  try {
    const decoded: Object = JSON.parse(raw) as Object;
    if (!Array.isArray(decoded)) {
      const record: PendingSshProductivityQueueRecord = inspectPendingSshProductivityRecord(decoded);
      return record.issue === '' ? { state: 'valid', records: [record] } : { state: record.issue, records: null };
    }
    const values: Object[] = decoded as Object[];
    if (values.length > MAX_PENDING_AUX_RESTORE_QUEUE) { return { state: 'corrupt', records: null }; }
    const records: PendingSshProductivityQueueRecord[] = [];
    let state: PendingSshProductivityQueueState = values.length === 0 ? 'valid_empty' : 'valid';
    for (const value of values) {
      const record: PendingSshProductivityQueueRecord = inspectPendingSshProductivityRecord(value);
      if (record.issue === 'future' || (record.issue === 'corrupt' && state !== 'future')) {
        state = record.issue;
      }
      records.push(record);
    }
    return { state, records };
  } catch (_error) { return { state: 'corrupt', records: null }; }
}

export function parsePendingEncryptedSshProductivityQueue(raw: string): PendingEncryptedSshProductivityRestore[] {
  const records: PendingSshProductivityQueueRecord[] | null = inspectPendingSshProductivityQueue(raw).records;
  const result: PendingEncryptedSshProductivityRestore[] = [];
  if (records !== null) {
    for (const record of records) {
      if (record.entry !== null) { result.push(record.entry); }
    }
  }
  return result;
}

export function serializePendingEncryptedSshProductivityQueue(
  entries: PendingEncryptedSshProductivityRestore[]
): string {
  return JSON.stringify(entries);
}

export function serializePendingSshProductivityQueueRecords(records: PendingSshProductivityQueueRecord[]): string {
  return JSON.stringify(records.map((record: PendingSshProductivityQueueRecord): Object | null => record.raw));
}

export function appendPendingSshProductivityQueue(
  raw: string | null, incoming: PendingEncryptedSshProductivityRestore
): PendingSshProductivityQueueAppend {
  const queue: PendingSshProductivityQueue = inspectPendingSshProductivityQueue(raw);
  if (queue.records === null) { return { state: 'unreadable', value: '' }; }
  const records: PendingSshProductivityQueueRecord[] = queue.records;
  const duplicate = records.find((record: PendingSshProductivityQueueRecord): boolean =>
    record.entry !== null && record.entry.cipher === incoming.cipher &&
    record.entry.sourceOwner === incoming.sourceOwner && record.entry.resetEpoch === incoming.resetEpoch &&
    record.entry.verifierFingerprint === incoming.verifierFingerprint &&
    pendingSshProductivityHasReceipt(record.entry) === pendingSshProductivityHasReceipt(incoming));
  if (duplicate !== undefined && duplicate.entry !== null) {
    const digests: string[] = duplicate.entry.restoreDigests ?? [];
    const additional: string[] = (incoming.restoreDigests ?? []).filter((digest: string): boolean =>
      digests.indexOf(digest) < 0);
    const consumers: PendingSshProductivityConsumer[] = duplicate.entry.restoreConsumers ?? [];
    const addedConsumers: PendingSshProductivityConsumer[] = (incoming.restoreConsumers ?? [])
      .filter((incomingConsumer: PendingSshProductivityConsumer): boolean =>
        !consumers.some((consumer: PendingSshProductivityConsumer): boolean =>
          consumer.storeIdentity === incomingConsumer.storeIdentity && consumer.operationId === incomingConsumer.operationId));
    if (additional.length === 0 && addedConsumers.length === 0) { return { state: 'duplicate', value: '' }; }
    if (additional.length > 0) { duplicate.entry.restoreDigests = digests.concat(additional); }
    if (addedConsumers.length > 0) { duplicate.entry.restoreConsumers = consumers.concat(addedConsumers); }
    duplicate.raw = duplicate.entry;
  } else {
    if (records.length >= MAX_PENDING_AUX_RESTORE_QUEUE) { return { state: 'full', value: '' }; }
    records.push({ entry: incoming, raw: incoming, issue: '' });
  }
  const value: string = serializePendingSshProductivityQueueRecords(records);
  if (new util.TextEncoder().encode(value).length > MAX_PENDING_AUX_RESTORE_BYTES) {
    return { state: 'full', value: '' };
  }
  return { state: 'queued', value };
}

export interface LocalBackupSshAuxV1 {
  proxyProfiles?: SshProxyProfileV1[];
  forwardingByHost?: Record<string, SshForwardingProfile[]>;
  snippets?: SshSnippetV1[];
  startupCommands?: SshStartupCommandV1[];
  /** E2EE-protected `{ snippets, startupCommands }` envelope exported in `full` mode when E2EE is configured. */
  encryptedProductivityPayload?: string;
}

export interface DecryptedSshProductivityBackupPayload {
  snippets: SshSnippetV1[];
  startupCommands: SshStartupCommandV1[];
}

export interface LocalBackupAuxV1 {
  version: number;
  ssh?: LocalBackupSshAuxV1;
}

export interface LocalBackupAuxCounts {
  sshProxyProfiles: number;
  sshForwardingHosts: number;
  sshSnippets: number;
  encryptedSshProductivityIncluded: boolean;
}

/**
 * D2 P1-2: Strip SSH ProxyJump hop host-key trust pins before persisting restored
 * profiles so a backup can never silently pre-trust MITM bastion host keys.
 */
export function stripSshProxyProfileHostKeyTrustForRestore(
  profile: SshProxyProfileV1
): SshProxyProfileV1 {
  const encoded: string | null = serializeSshProxyProfiles([profile]);
  const decoded: SshProxyProfileV1[] | null = encoded !== null ? deserializeSshProxyProfiles(encoded) : null;
  const copy: SshProxyProfileV1 = decoded !== null && decoded.length > 0 ? decoded[0] : profile;
  if (copy.route && Array.isArray(copy.route.hops)) {
    copy.route.hops = copy.route.hops.map((hop: SshJumpHop): SshJumpHop => {
      const clean: SshJumpHop = {
        host: hop.host,
        port: hop.port,
        username: hop.username,
        authMethod: hop.authMethod,
        connectTimeoutMs: hop.connectTimeoutMs
      };
      return clean;
    });
  }
  return copy;
}

function sanitizeProxyProfileForBackup(
  profile: SshProxyProfileV1,
  mode: BackupSensitivityMode
): SshProxyProfileV1 | null {
  if (!profile || typeof profile !== 'object' || typeof profile.hostId !== 'string' ||
    !profile.route || typeof profile.route !== 'object') { return null; }
  if (!sshProxyProfileIsPersistable(profile)) { return null; }
  const encoded: string | null = serializeSshProxyProfiles([profile]);
  if (encoded === null) { return null; }
  const decoded: SshProxyProfileV1[] | null = deserializeSshProxyProfiles(encoded);
  if (decoded === null || decoded.length === 0) { return null; }
  const copy: SshProxyProfileV1 = decoded[0];
  if (mode === 'redacted') {
    // Strip SSH jump-host device trust metadata in redacted backups (matches remotehosts trust rule).
    const cleanHops: SshJumpHop[] = copy.route.hops.map((hop: SshJumpHop): SshJumpHop => {
      const next: SshJumpHop = {
        host: hop.host,
        port: hop.port,
        username: hop.username,
        authMethod: hop.authMethod,
        connectTimeoutMs: hop.connectTimeoutMs
      };
      return next;
    });
    copy.route.hops = cleanHops;
  }
  return copy;
}

function isValidEncryptedProductivityEnvelope(value: Object | undefined): boolean {
  if (typeof value !== 'string') { return false; }
  const s: string = value as string;
  return s.length > 2 && s.length <= MAX_AUX_ENCRYPTED_PRODUCTIVITY_CHARS &&
    /^[123]:[A-Za-z0-9+/=:_.-]+$/.test(s);
}

export function parseDecryptedSshProductivityBackupPayload(
  rawJson: string
): DecryptedSshProductivityBackupPayload | null {
  try {
    const parsed: Object = JSON.parse(rawJson) as Object;
    if (parsed === null || parsed === undefined || typeof parsed !== 'object' || Array.isArray(parsed)) {
      return null;
    }
    const obj: Record<string, Object> = parsed as Record<string, Object>;
    const keys: string[] = Object.keys(obj);
    if (keys.length === 0 || keys.some((key: string): boolean => key !== 'snippets' && key !== 'startupCommands')) {
      return null;
    }
    const snippets: SshSnippetV1[] = [];
    const rawSnippets: Object | undefined = obj['snippets'];
    if (rawSnippets !== undefined) {
      if (!Array.isArray(rawSnippets) || rawSnippets.length > SSH_PRODUCTIVITY_MAX_SNIPPETS) { return null; }
      for (const item of rawSnippets as SshSnippetV1[]) {
        const normalized: SshSnippetV1 | null = normalizeSshSnippet(item);
        if (normalized === null) { return null; }
        snippets.push(normalized);
      }
    }
    const startupCommands: SshStartupCommandV1[] = [];
    const rawStartup: Object | undefined = obj['startupCommands'];
    if (rawStartup !== undefined) {
      if (!Array.isArray(rawStartup) || rawStartup.length > MAX_AUX_STARTUP_COMMANDS) { return null; }
      for (const item of rawStartup as SshStartupCommandV1[]) {
        if (!item || typeof item.hostId !== 'string' || item.hostId.trim() === '' ||
          typeof item.snippetId !== 'string' || item.snippetId.trim() === '' || typeof item.enabled !== 'boolean') {
          return null;
        }
        startupCommands.push({ hostId: item.hostId.trim(), snippetId: item.snippetId.trim(), enabled: item.enabled });
      }
    }
    return { snippets, startupCommands };
  } catch (_err) {
    return null;
  }
}

export function sanitizeLocalBackupAuxForExport(
  raw: LocalBackupAuxV1 | undefined,
  mode: BackupSensitivityMode,
  sourceCryptoConfigured: boolean = false
): LocalBackupAuxV1 | undefined {
  if (raw === undefined || raw === null) { return undefined; }
  const sshOut: LocalBackupSshAuxV1 = {};
  let hasSsh: boolean = false;
  if (raw.ssh !== undefined && raw.ssh !== null) {
    if (Array.isArray(raw.ssh.proxyProfiles)) {
      const cleanProxies: SshProxyProfileV1[] = [];
      const seenHostIds: Set<string> = new Set<string>();
      for (let i = 0; i < raw.ssh.proxyProfiles.length && cleanProxies.length < MAX_AUX_PROXY_PROFILES; i++) {
        const clean: SshProxyProfileV1 | null = sanitizeProxyProfileForBackup(raw.ssh.proxyProfiles[i], mode);
        if (clean !== null && !seenHostIds.has(clean.hostId)) {
          seenHostIds.add(clean.hostId);
          cleanProxies.push(clean);
        }
      }
      if (cleanProxies.length > 0) {
        sshOut.proxyProfiles = cleanProxies;
        hasSsh = true;
      }
    }
    if (raw.ssh.forwardingByHost !== undefined && raw.ssh.forwardingByHost !== null) {
      const hostIds: string[] = Object.keys(raw.ssh.forwardingByHost).sort();
      const cleanFwd: Record<string, SshForwardingProfile[]> = {};
      let fwdHostCount: number = 0;
      for (let i = 0; i < hostIds.length && fwdHostCount < MAX_AUX_FORWARDING_HOSTS; i++) {
        const hostId: string = hostIds[i].trim();
        if (hostId === '' || hostId.length > 160) { continue; }
        const list: SshForwardingProfile[] | undefined = raw.ssh.forwardingByHost[hostIds[i]];
        if (!Array.isArray(list) || list.length === 0) { continue; }
        try {
          const validated = validateSshForwardingProfiles(list);
          if (validated.valid && validated.profiles.length > 0) {
            cleanFwd[hostId] = validated.profiles;
            fwdHostCount++;
          }
        } catch (_e) { /* skip malformed forwarding list */ }
      }
      if (fwdHostCount > 0) {
        sshOut.forwardingByHost = cleanFwd;
        hasSsh = true;
      }
    }
    // P1-6 / D4: SSH snippets & startup commands are E2EE-protected at rest.
    // Omit completely in `redacted` mode; in `full` mode when E2EE is configured,
    // only allow an encrypted envelope (`encryptedProductivityPayload`) and never
    // emit plaintext snippets/startup commands.
    if (mode === 'full') {
      if (isValidEncryptedProductivityEnvelope(raw.ssh.encryptedProductivityPayload)) {
        sshOut.encryptedProductivityPayload = raw.ssh.encryptedProductivityPayload;
        hasSsh = true;
      } else if (!sourceCryptoConfigured) {
        if (Array.isArray(raw.ssh.snippets)) {
          const cleanSnippets: SshSnippetV1[] = [];
          const seenSnippetIds: Set<string> = new Set<string>();
          for (let i = 0; i < raw.ssh.snippets.length && cleanSnippets.length < SSH_PRODUCTIVITY_MAX_SNIPPETS; i++) {
            const normalized: SshSnippetV1 | null = normalizeSshSnippet(raw.ssh.snippets[i]);
            if (normalized !== null && !seenSnippetIds.has(normalized.id)) {
              seenSnippetIds.add(normalized.id);
              cleanSnippets.push(normalized);
            }
          }
          if (cleanSnippets.length > 0) {
            sshOut.snippets = cleanSnippets;
            hasSsh = true;
          }
        }
        if (Array.isArray(raw.ssh.startupCommands)) {
          const cleanStartup: SshStartupCommandV1[] = [];
          const seenStartupHosts: Set<string> = new Set<string>();
          const validSnippets: SshSnippetV1[] = sshOut.snippets || [];
          for (let i = 0; i < raw.ssh.startupCommands.length && cleanStartup.length < MAX_AUX_STARTUP_COMMANDS; i++) {
            const item: SshStartupCommandV1 = raw.ssh.startupCommands[i];
            if (!item || typeof item.hostId !== 'string' || item.hostId.trim() === '' ||
              typeof item.snippetId !== 'string' || item.snippetId.trim() === '' ||
              seenStartupHosts.has(item.hostId)) {
              continue;
            }
            const linked: SshSnippetV1 | undefined =
              validSnippets.find((s: SshSnippetV1): boolean => s.id === item.snippetId);
            if (linked === undefined || !sshSnippetAllowedAsStartup(linked)) { continue; }
            seenStartupHosts.add(item.hostId);
            cleanStartup.push({
              hostId: item.hostId.trim(),
              snippetId: item.snippetId.trim(),
              enabled: item.enabled === true
            });
          }
          if (cleanStartup.length > 0) {
            sshOut.startupCommands = cleanStartup;
            hasSsh = true;
          }
        }
      }
    }
  }

  if (!hasSsh) { return undefined; }
  const out: LocalBackupAuxV1 = { version: LOCAL_BACKUP_AUX_VERSION };
  out.ssh = sshOut;
  return out;
}

export function isValidLocalBackupAux(
  raw: Object,
  mode?: BackupSensitivityMode
): boolean {
  if (raw === null || raw === undefined || typeof raw !== 'object' || Array.isArray(raw)) {
    return false;
  }
  const obj: Record<string, Object> = raw as Record<string, Object>;
  if (obj['version'] !== LOCAL_BACKUP_AUX_VERSION) { return false; }
  const rootKeys: string[] = Object.keys(obj);
  for (let i = 0; i < rootKeys.length; i++) {
    // 'diagnosticAi': written by editions with the AI assistant; accepted and ignored.
    if (rootKeys[i] !== 'version' && rootKeys[i] !== 'ssh' && rootKeys[i] !== 'diagnosticAi') {
      return false;
    }
  }
  if (obj['ssh'] !== undefined) {
    if (obj['ssh'] === null || typeof obj['ssh'] !== 'object' || Array.isArray(obj['ssh'])) {
      return false;
    }
    const ssh: Record<string, Object> = obj['ssh'] as Record<string, Object>;
    const sshKeys: string[] = Object.keys(ssh);
    for (let i = 0; i < sshKeys.length; i++) {
      if (sshKeys[i] !== 'proxyProfiles' && sshKeys[i] !== 'forwardingByHost' &&
        sshKeys[i] !== 'snippets' && sshKeys[i] !== 'startupCommands' &&
        sshKeys[i] !== 'encryptedProductivityPayload') {
        return false;
      }
    }
    if (ssh['encryptedProductivityPayload'] !== undefined &&
      !isValidEncryptedProductivityEnvelope(ssh['encryptedProductivityPayload'])) {
      return false;
    }
    if (ssh['proxyProfiles'] !== undefined) {
      if (!Array.isArray(ssh['proxyProfiles']) ||
        (ssh['proxyProfiles'] as Object[]).length > MAX_AUX_PROXY_PROFILES) {
        return false;
      }
      const list: SshProxyProfileV1[] = ssh['proxyProfiles'] as SshProxyProfileV1[];
      for (let i = 0; i < list.length; i++) {
        try {
          if (!list[i] || typeof list[i] !== 'object' || typeof list[i].hostId !== 'string' ||
            !sshProxyProfileIsPersistable(list[i]) || serializeSshProxyProfiles([list[i]]) === null) {
            return false;
          }
          // D2 P1-2: Redacted backups must never carry SSH ProxyJump device-trust host keys.
          if (mode === 'redacted' && list[i].route && Array.isArray(list[i].route.hops)) {
            for (let h = 0; h < list[i].route.hops.length; h++) {
              const hop: SshJumpHop = list[i].route.hops[h];
              if (((hop.expectedHostKeyRawBase64 || '').trim() !== '') ||
                ((hop.expectedHostKeyFingerprintSha256 || '').trim() !== '')) {
                return false;
              }
            }
          }
        } catch (_e) { return false; }
      }
    }
    if (ssh['forwardingByHost'] !== undefined) {
      if (ssh['forwardingByHost'] === null || typeof ssh['forwardingByHost'] !== 'object' ||
        Array.isArray(ssh['forwardingByHost'])) {
        return false;
      }
      const fwdMap: Record<string, Object> = ssh['forwardingByHost'] as Record<string, Object>;
      const hostIds: string[] = Object.keys(fwdMap);
      if (hostIds.length > MAX_AUX_FORWARDING_HOSTS) { return false; }
      for (let i = 0; i < hostIds.length; i++) {
        const entry: Object = fwdMap[hostIds[i]];
        try {
          if (!Array.isArray(entry) || !validateSshForwardingProfiles(entry as SshForwardingProfile[]).valid) {
            return false;
          }
        } catch (_e) { return false; }
      }
    }
    if (ssh['snippets'] !== undefined) {
      if (!Array.isArray(ssh['snippets']) ||
        (ssh['snippets'] as Object[]).length > SSH_PRODUCTIVITY_MAX_SNIPPETS) {
        return false;
      }
      const snippets: SshSnippetV1[] = ssh['snippets'] as SshSnippetV1[];
      for (let i = 0; i < snippets.length; i++) {
        if (normalizeSshSnippet(snippets[i]) === null) { return false; }
      }
    }
    if (ssh['startupCommands'] !== undefined) {
      if (!Array.isArray(ssh['startupCommands']) ||
        (ssh['startupCommands'] as Object[]).length > MAX_AUX_STARTUP_COMMANDS) {
        return false;
      }
      const cmds: Object[] = ssh['startupCommands'] as Object[];
      for (let i = 0; i < cmds.length; i++) {
        const c: Record<string, Object> = cmds[i] as Record<string, Object>;
        if (!c || typeof c !== 'object' || typeof c['hostId'] !== 'string' ||
          (c['hostId'] as string).trim() === '' || typeof c['snippetId'] !== 'string' ||
          (c['snippetId'] as string).trim() === '' || typeof c['enabled'] !== 'boolean') {
          return false;
        }
      }
    }
  }
  return true;
}

export function localBackupAuxCounts(aux: LocalBackupAuxV1 | undefined): LocalBackupAuxCounts {
  const counts: LocalBackupAuxCounts = {
    sshProxyProfiles: 0,
    sshForwardingHosts: 0,
    sshSnippets: 0,
    encryptedSshProductivityIncluded: false
  };
  if (aux === undefined || aux === null) { return counts; }
  if (aux.ssh !== undefined) {
    counts.sshProxyProfiles = Array.isArray(aux.ssh.proxyProfiles) ? aux.ssh.proxyProfiles.length : 0;
    counts.sshForwardingHosts = aux.ssh.forwardingByHost !== undefined
      ? Object.keys(aux.ssh.forwardingByHost).length : 0;
    counts.sshSnippets = Array.isArray(aux.ssh.snippets) ? aux.ssh.snippets.length : 0;
    counts.encryptedSshProductivityIncluded =
      typeof aux.ssh.encryptedProductivityPayload === 'string' &&
      aux.ssh.encryptedProductivityPayload.trim().length > 0;
  }
  return counts;
}
