import { DEBUG } from 'BuildProfile';
import { RUSTDESK_CHANNEL_RELEASE_OPEN } from '../ReleaseFeatureSwitches';
import { AccountSessionCoordinator } from '../AccountSessionCoordinator';
import { CloudStore } from '../CloudStore';
import { DataCrypto } from '../DataCrypto';
import { DataMutationResult } from '../DataMutationResult';
import { HostSyncService } from '../HostSyncService';
import { RemoteHost } from '../../model/RemoteHost';
import { RustDeskTunnelKeyUsageSource, setRustDeskTunnelKeyUsageSource } from './RustDeskTunnelKeyUsage';
import { RustDeskRelayConfig } from '../../model/RustDeskRelayConfig';
import { SshProxyProfileV1 } from '../SshProxyProfilePolicy';
import { SshTunnelProfileSource, setSshTunnelProfileSource } from '../SshProxyProfileStore';
import { RustDeskTunnelSecretAccess } from './RustDeskTunnelSecretAccess';
import { rustDeskRelayKeyForConnection, RustDeskRelayConnectionKey } from '../RustDeskRelayKeyPolicy';
import { RustDeskProSyncService } from '../RustDeskProSyncService';
import { RustDeskProAccountState } from '../../model/RustDeskProModels';
import { rustDeskProAccountIdForConnection } from '../RustDeskProConnectionPreflightPolicy';
import {
  RustDeskConnectionContext,
  resolveRustDeskConnectionContext
} from '../RustDeskConnectionContextPolicy';
import { RUSTDESK_CONTROL_PLANE_DEFAULT } from '../RustDeskControlPlanePolicy';
import {
  RUSTDESK_TUNNEL_DIRECT_SOURCE,
  isRustDeskTunnelHostId
} from './RustDeskTunnelRoutePolicy';
import {
  RustDeskTunnelHostRecord,
  RustDeskTunnelLinkedDevice,
  RustDeskTunnelLinkResolver,
  projectRustDeskTunnelHost,
  rustDeskTunnelEntryAvailable,
  rustDeskTunnelListId,
  rustDeskTunnelProfileOf,
  rustDeskTunnelRecordId
} from './RustDeskTunnelHostPolicy';
import {
  RustDeskTunnelSecretLoad
} from './RustDeskTunnelTableStore';
import { RustDeskTunnelHostBridge, setRustDeskTunnelHostBridge } from './RustDeskTunnelHostBridge';
import { RustDeskTunnelFormEntry, RustDeskTunnelFormMemory } from './RustDeskTunnelFormMemory';
import {
  RustDeskTunnelSecrets,
  RustDeskTunnelSecretSource,
  setRustDeskTunnelSecretSource
} from './RustDeskTunnelSecretSource';

const DEFAULT_RENDEZVOUS_PORT: number = 21116;
const DEFAULT_RELAY_PORT: number = 21117;
const DEFAULT_DIRECT_PORT: number = 21118;

/**
 * Resolves a tunnel's linked RustDesk host the way the desktop connect does (RemoteDesktop.ets: the host's own
 * rendezvous address, the relay's key and ports, the direct listener of a direct host). `null` means the device is
 * gone or belongs to another account: the tunnel then has no profile and never connects.
 */
export class RustDeskTunnelLinkService implements RustDeskTunnelLinkResolver {
  resolve(ownerId: string, linkedHostId: string): RustDeskTunnelLinkedDevice | null {
    const host: RemoteHost | undefined = HostSyncService.getInstance().getHost(linkedHostId);
    if (host === undefined || host.protocol !== 'rustdesk' || host.userId !== ownerId ||
      isRustDeskTunnelHostId(host.id)) {
      return null;
    }
    const direct: boolean = host.rustdeskDirectEnabled && host.rustdeskDirectHost.trim() !== '';
    const peerId: string = host.customHostname.trim() !== '' ? host.customHostname.trim() : host.username.trim();
    if (direct) {
      const identity: string = peerId !== '' ? peerId : host.id;
      return {
        peerId: identity, source: RUSTDESK_TUNNEL_DIRECT_SOURCE, direct: true,
        serverHost: host.rustdeskDirectHost.trim(),
        serverPort: host.rustdeskDirectPort > 0 ? host.rustdeskDirectPort : DEFAULT_DIRECT_PORT,
        relayHost: '', relayPort: 0, serverKeyMode: 0, requestApproval: false, deviceName: host.label
      };
    }
    if (peerId === '') { return null; }
    const relay: RustDeskRelayConfig | undefined = host.rustdeskRelayId === '' ? undefined :
      HostSyncService.getInstance().getAllRelays().find((item: RustDeskRelayConfig): boolean =>
        item.id === host.rustdeskRelayId);
    const serverHost: string = relay !== undefined && relay.idServer.trim() !== '' ? relay.idServer.trim() : host.host.trim();
    if (serverHost === '') { return null; }
    const key: RustDeskRelayConnectionKey | null = relay === undefined ? null :
      rustDeskRelayKeyForConnection(relay.key, relay.keyMode);
    return {
      peerId: peerId, source: host.rustdeskRelayId === '' ? 'default' : host.rustdeskRelayId, direct: false,
      serverHost: serverHost,
      serverPort: relay !== undefined && relay.idServerPort > 0 ? relay.idServerPort :
        (host.port > 0 ? host.port : DEFAULT_RENDEZVOUS_PORT),
      relayHost: relay === undefined ? '' : relay.relayServer.trim(),
      relayPort: relay !== undefined && relay.relayPort > 0 ? relay.relayPort : DEFAULT_RELAY_PORT,
      serverKeyMode: key === null || key.locked ? 0 : key.ffiMode,
      relayConfigurationRevision: relay === undefined ? '' : JSON.stringify([relay.syncVersion, relay.updatedAt]),
      requestApproval: host.rustdeskAuthMode === 'request_approval', deviceName: host.label
    };
  }

  /** The device password and the relay key of the linked host; the Server Pro token is added by the caller. */
  linkedSecrets(ownerId: string, linkedHostId: string): RustDeskTunnelSecrets | null {
    const host: RemoteHost | undefined = HostSyncService.getInstance().getHost(linkedHostId);
    if (host === undefined || host.protocol !== 'rustdesk' || host.userId !== ownerId) { return null; }
    let serverKey: string = '';
    if (!(host.rustdeskDirectEnabled && host.rustdeskDirectHost.trim() !== '') && host.rustdeskRelayId !== '') {
      const relay: RustDeskRelayConfig | undefined = HostSyncService.getInstance().getAllRelays()
        .find((item: RustDeskRelayConfig): boolean => item.id === host.rustdeskRelayId);
      if (relay !== undefined) {
        const key: RustDeskRelayConnectionKey = rustDeskRelayKeyForConnection(relay.key, relay.keyMode);
        if (key.locked) { return null; }
        serverKey = key.key;
      }
    }
    return {
      password: host.rustdeskAuthMode === 'request_approval' ? '' : host.password,
      serverKey: serverKey,
      token: this.accessTokenOf(host)
    };
  }

  /**
   * The Server Pro session token the desktop connect would send for this host (RemoteDesktop.ets
   * rustDeskConnectionContext): '' when the relay's control plane needs none, or the account cannot supply one.
   */
  private accessTokenOf(host: RemoteHost): string {
    if (host.rustdeskDirectEnabled && host.rustdeskDirectHost.trim() !== '') { return ''; }
    const relay: RustDeskRelayConfig | undefined = host.rustdeskRelayId === '' ? undefined :
      HostSyncService.getInstance().getAllRelays().find((item: RustDeskRelayConfig): boolean =>
        item.id === host.rustdeskRelayId);
    const proSync: RustDeskProSyncService = RustDeskProSyncService.getInstance();
    const explicitAccountId: string = rustDeskProAccountIdForConnection(host.rustdeskProAccountId, host.rustdeskAccountId);
    let account: RustDeskProAccountState | undefined =
      explicitAccountId === '' ? undefined : proSync.getAccount(explicitAccountId);
    if (account === undefined && explicitAccountId === '') {
      const candidates: RustDeskProAccountState[] = proSync.getAccounts()
        .filter((item: RustDeskProAccountState): boolean =>
          item.relayId === host.rustdeskRelayId && item.loginStatus === 'logged_in' && item.accessToken.trim() !== '');
      if (candidates.length === 1) { account = candidates[0]; }
    }
    const context: RustDeskConnectionContext = resolveRustDeskConnectionContext({
      direct: false,
      relayId: relay === undefined ? host.rustdeskRelayId : relay.id,
      profile: relay === undefined ? RUSTDESK_CONTROL_PLANE_DEFAULT : relay.controlPlaneProfile,
      keyMode: relay === undefined ? 'server_public_key' : relay.keyMode,
      accountId: account === undefined ? explicitAccountId : account.id,
      accountRelayId: account === undefined ? '' : account.relayId,
      accountPresent: account !== undefined,
      accountLoginStatus: account === undefined ? 'none' : account.loginStatus,
      accessToken: account === undefined ? '' : account.accessToken,
      accessTokenFingerprint: account === undefined ? '' : account.accessTokenFingerprint,
      tokenGeneration: account === undefined ? 0 : account.tokenGeneration,
      ownerScopeId: this.cloudOwner(),
      accountApiServer: account === undefined ? '' : account.serverUrl,
      configuredApiServer: relay === undefined ? '' : relay.apiServer,
      idServer: relay === undefined ? '' : relay.idServer,
      idServerPort: relay === undefined ? 0 : relay.idServerPort,
      relayServer: relay === undefined ? '' : relay.relayServer,
      relayPort: relay === undefined ? 0 : relay.relayPort,
      serverKeyMode: relay === undefined ? '' : relay.keyMode,
      serverKey: relay === undefined ? '' : relay.key,
      capabilityProof: account === undefined ? undefined : account.controlPlaneCapabilityProof
    });
    return context.ready ? context.accessToken : '';
  }

  private cloudOwner(): string {
    return CloudStore.getInstance().currentScope().ownerScopeId;
  }
}

interface ProjectionCache {
  ownerId: string;
  generation: number;
  records: RustDeskTunnelHostRecord[];
  savedPasswords: Set<string>;
}

/**
 * Owner of the SSH-over-RustDesk host records. The list page, the SSH workbench and HostSyncService reach the
 * records through the projection this class builds; nothing here writes to `remotehosts`, the cloud or the
 * shared SSH route store.
 *
 * The cache holds records (non-secret metadata). Decrypted secrets are never cached here; a read goes to the table
 * store, which answers "locked" instead of a value. The cache is dropped when the master password changes state
 * (lock, unlock, conflict, migration), when the account changes, and after every write (C6).
 */
export class RustDeskTunnelHostService implements SshTunnelProfileSource, RustDeskTunnelSecretSource,
  RustDeskTunnelHostBridge, RustDeskTunnelKeyUsageSource {
  private static instance: RustDeskTunnelHostService;
  private readonly cloud: CloudStore = CloudStore.getInstance();
  private readonly links: RustDeskTunnelLinkService = new RustDeskTunnelLinkService();
  private cache: ProjectionCache | null = null;
  private readonly formMemory: RustDeskTunnelFormMemory = new RustDeskTunnelFormMemory();
  private listeners: Array<() => void> = [];
  private bound: boolean = false;

  static getInstance(): RustDeskTunnelHostService {
    if (!RustDeskTunnelHostService.instance) { RustDeskTunnelHostService.instance = new RustDeskTunnelHostService(); }
    return RustDeskTunnelHostService.instance;
  }

  /** Idempotent. Binds the lock-clears-cache rule and registers the profile and secret sources. */
  init(): void {
    if (this.bound) { return; }
    this.bound = true;
    DataCrypto.getInstance().onStateChange((_ready: boolean, _configured: boolean): void => {
      this.formMemory.clear();
      this.invalidate();
    });
    AccountSessionCoordinator.getInstance().onChange((): void => {
      this.formMemory.clear();
      this.invalidate();
    });
    this.cloud.onCloudChange((): void => { this.invalidate(); });
    setSshTunnelProfileSource(this);
    setRustDeskTunnelSecretSource(this);
    setRustDeskTunnelHostBridge(this);
    setRustDeskTunnelKeyUsageSource(this);
    if (this.isAvailable()) { this.cloud.purgeRustDeskTunnelDrafts(); }
  }

  /** The form's SSH password for the connect that follows (held once, in memory only). */
  stageFormSecret(listId: string, secret: string, saveAfterSuccess: boolean): void {
    this.formMemory.put(listId, secret, saveAfterSuccess, Date.now());
  }

  takeFormSecret(listId: string): RustDeskTunnelFormEntry | null {
    return this.formMemory.take(listId, Date.now());
  }

  clearFormSecrets(): void {
    this.formMemory.clear();
  }

  /** AccountSessionCoordinator.reloadScopeServices: the new scope's rows replace the old ones everywhere. */
  reloadForScopeTransition(): void {
    this.init();
    this.formMemory.clear();
    this.invalidate();
  }

  onChange(listener: () => void): () => void {
    if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); }
    return (): void => {
      const index: number = this.listeners.indexOf(listener);
      if (index >= 0) { this.listeners.splice(index, 1); }
    };
  }

  /** Drops the cache and tells observers (the list rebuilds its projection). */
  invalidate(): void {
    this.cache = null;
    const snapshot: Array<() => void> = this.listeners.slice();
    for (let i = 0; i < snapshot.length; i++) {
      try { snapshot[i](); } catch (_error) { /* isolate observers */ }
    }
  }

  /** The one question every entry asks: Release builds say no (X3), a store that failed its checks says no. */
  isAvailable(): boolean {
    return rustDeskTunnelEntryAvailable(DEBUG || RUSTDESK_CHANNEL_RELEASE_OPEN, this.cloud.rustDeskTunnelStorageAvailable());
  }

  private scope(): ProjectionCache {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const ownerId: string = scope.ownerScopeId.trim();
    if (this.cache !== null && this.cache.ownerId === ownerId && this.cache.generation === scope.generation) {
      return this.cache;
    }
    const empty: ProjectionCache = { ownerId: ownerId, generation: scope.generation, records: [], savedPasswords: new Set<string>() };
    if (ownerId !== '' && this.cloud.rustDeskTunnelStorageAvailable()) {
      empty.records = this.cloud.loadRustDeskTunnelHosts(true);
      const ids: string[] = this.cloud.rustDeskTunnelSavedPasswordHostIds();
      for (let i = 0; i < ids.length; i++) { empty.savedPasswords.add(ids[i]); }
    }
    this.cache = empty;
    return empty;
  }

  /** Real hosts (drafts excluded) of the current account, as the list shows them. */
  records(): RustDeskTunnelHostRecord[] {
    if (!this.isAvailable()) { return []; }
    return this.scope().records.filter((record: RustDeskTunnelHostRecord): boolean => !record.draft);
  }

  record(listId: string, includeDrafts: boolean = false): RustDeskTunnelHostRecord | null {
    const id: string = rustDeskTunnelRecordId(listId);
    if (id === '' || !this.isAvailable()) { return null; }
    const all: RustDeskTunnelHostRecord[] = this.scope().records;
    for (let i = 0; i < all.length; i++) {
      if (all[i].id === id) { return all[i].draft && !includeDrafts ? null : all[i]; }
    }
    return null;
  }

  /** The projection hosts for the list (drafts excluded) of the current account. */
  projectedHosts(): RemoteHost[] {
    const cache: ProjectionCache = this.scope();
    return this.records().map((record: RustDeskTunnelHostRecord): RemoteHost =>
      projectRustDeskTunnelHost(record, cache.savedPasswords.has(record.id)));
  }

  /** One projected host including a draft (a first connection is a draft until it authenticates). */
  projectedHost(listId: string): RemoteHost | undefined {
    const record: RustDeskTunnelHostRecord | null = this.record(listId, true);
    if (record === null) { return undefined; }
    return projectRustDeskTunnelHost(record, this.scope().savedPasswords.has(record.id));
  }

  /** The generated profile: null when locked data, a missing/changed linked device or an invalid route. */
  profile(hostId: string): SshProxyProfileV1 | null {
    const record: RustDeskTunnelHostRecord | null = this.record(hostId, true);
    if (record === null) { return null; }
    return rustDeskTunnelProfileOf(record, this.links.resolve(record.ownerId, record.linkedHostId));
  }

  linkedDevice(listId: string): RustDeskTunnelLinkedDevice | null {
    const record: RustDeskTunnelHostRecord | null = this.record(listId, true);
    return record === null ? null : this.links.resolve(record.ownerId, record.linkedHostId);
  }

  linkedDeviceForHost(linkedHostId: string): RustDeskTunnelLinkedDevice | null {
    return this.links.resolve(this.scope().ownerId, linkedHostId);
  }

  secretsFor(tunnelHostId: string): RustDeskTunnelSecrets | null {
    const record: RustDeskTunnelHostRecord | null = this.record(tunnelHostId, true);
    if (record === null) { return null; }
    return this.links.linkedSecrets(record.ownerId, record.linkedHostId);
  }

  secretAccess(): RustDeskTunnelSecretAccess {
    return this.cloud.rustDeskTunnelSecretAccessState();
  }

  loadSshSecret(listId: string): RustDeskTunnelSecretLoad {
    return this.cloud.loadRustDeskTunnelSecret(rustDeskTunnelRecordId(listId));
  }

  /** Every write drops the cache and notifies; the result is the store's. */
  private after(result: DataMutationResult): DataMutationResult {
    this.invalidate();
    return result;
  }

  add(record: RustDeskTunnelHostRecord): DataMutationResult {
    return this.after(this.cloud.addRustDeskTunnelHost(record));
  }

  promote(listId: string): DataMutationResult {
    return this.after(this.cloud.promoteRustDeskTunnelHost(rustDeskTunnelRecordId(listId), Date.now()));
  }

  abandonDraft(listId: string): DataMutationResult {
    return this.after(this.cloud.abandonRustDeskTunnelDraft(rustDeskTunnelRecordId(listId)));
  }

  update(record: RustDeskTunnelHostRecord): DataMutationResult {
    return this.after(this.cloud.updateRustDeskTunnelHost(record));
  }

  /** The route of HostSyncService.updateHost for an `rdssh:` host: only the white-listed fields are taken. */
  applyProjection(edited: RemoteHost): boolean {
    const result: DataMutationResult = this.cloud.applyRustDeskTunnelProjection(
      rustDeskTunnelRecordId(edited.id), edited, Date.now());
    this.invalidate();
    return result.ok;
  }

  observe(listId: string, lastConnected: number, lastLatency: number, lastHealth: number): boolean {
    const ok: boolean = this.cloud.observeRustDeskTunnelHost(
      rustDeskTunnelRecordId(listId), lastConnected, lastLatency, lastHealth);
    if (ok) { this.invalidate(); }
    return ok;
  }

  setSecurity(listId: string, lastSecure: 'verified' | 'plain', plainAck: boolean): DataMutationResult {
    return this.after(this.cloud.setRustDeskTunnelSecurity(
      rustDeskTunnelRecordId(listId), lastSecure, plainAck, Date.now()));
  }

  saveSshSecret(listId: string, password: string, passphrase: string): DataMutationResult {
    return this.after(this.cloud.saveRustDeskTunnelSecret(
      rustDeskTunnelRecordId(listId), password, passphrase));
  }

  forgetSshSecret(listId: string): DataMutationResult {
    return this.after(this.cloud.deleteRustDeskTunnelSecret(rustDeskTunnelRecordId(listId)));
  }

  /** Delete the records of these list ids, and those of every tunnel linked to a RustDesk host that goes away. */
  remove(listIds: string[]): DataMutationResult {
    const ids: string[] = [];
    for (let i = 0; i < listIds.length; i++) {
      const id: string = rustDeskTunnelRecordId(listIds[i]);
      if (id !== '') { ids.push(id); }
    }
    return this.after(this.cloud.deleteRustDeskTunnelHosts(ids));
  }

  /**
   * Tunnel hosts (not drafts) that log in with this stored key. Reads the table, not the DEBUG-gated entry: rows a
   * Debug build left behind still block the deletion of their key in a Release build.
   */
  keyUsers(keyId: string): number {
    return this.keyUserRecords(keyId).length;
  }

  keyUsersWithSavedPassphrase(keyId: string): number {
    const saved: Set<string> = this.scope().savedPasswords;
    return this.keyUserRecords(keyId).filter((record: RustDeskTunnelHostRecord): boolean => saved.has(record.id)).length;
  }

  private keyUserRecords(keyId: string): RustDeskTunnelHostRecord[] {
    if (keyId === '') { return []; }
    return this.scope().records.filter((record: RustDeskTunnelHostRecord): boolean =>
      !record.draft && record.authKind === 'publickey' && record.sshKeyId === keyId);
  }

  /** How many tunnel hosts go through this RustDesk host (the delete confirmation says "还有 N 个"). */
  linkedCount(linkedHostId: string): number {
    return this.records().filter((record: RustDeskTunnelHostRecord): boolean =>
      record.linkedHostId === linkedHostId).length;
  }

  listIdsLinkedTo(linkedHostId: string): string[] {
    return this.records().filter((record: RustDeskTunnelHostRecord): boolean =>
      record.linkedHostId === linkedHostId).map((record: RustDeskTunnelHostRecord): string =>
      rustDeskTunnelListId(record.id));
  }
}
