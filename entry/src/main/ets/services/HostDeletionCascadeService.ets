/**
 * HostDeletionCascadeService.ets — Unified host/profile/session deletion cascade (WP-4e, P2-14).
 *
 * Ensures swipe delete, dialog delete, batch delete, VNC delete, Moonlight delete,
 * and Diagnostic AI session delete clean every local satellite store
 * identically with zero orphaned entries or leaked artifacts.
 */

import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { SshLogDeletionReceipt } from './HostDeletionReceipt';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RemoteHost } from '../model/RemoteHost';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { AccountSessionLease } from './AccountScopePolicy';
import { CloudStore } from './CloudStore';
import { DataCrypto } from './DataCrypto';
import { ConnectionJournal } from './ConnectionJournal';
import { DiagnosticAutoFeedbackStore } from './DiagnosticAutoFeedbackStore';
import {
  registerMoonlightHostDeletedHook,
  registerVncHostDeletedHook
} from './HostDeletionCascadeHooks';
import { forgetVncRsaAesPins } from './vnc/VncRsaAesKeyPinStore';
import { MoonlightDesktopFlipStore } from './MoonlightDesktopFlipStore';
import { moonlightOwnerScopeFingerprint } from './MoonlightRuntimeSupport';
import { RdpGraphicsModePreference } from './RdpGraphicsModePreference';
import { RdpLegacyTlsConsentStore } from './RdpLegacyTlsConsentStore';
import { HostAuthPopupPreferenceStore } from './HostAuthPopupPreferenceStore';
import { RdpTransportPreference } from './RdpTransportPreference';
import { RdpUdpBreakerStore } from './RdpUdpBreakerStore';
import { clearRemoteDisplayProfilesForHost } from './RemoteDisplayProfileStore';
import { RemoteHostKeyboardBindingStore } from './RemoteHostKeyboardBindingStore';
import { SessionWindowChromeModeStore } from './SessionWindowChromeModeStore';
import { RustDeskAuthDraftStore } from './RustDeskAuthDraftStore';
import { SshForwardingProfileStore } from './SshForwardingProfileStore';
import { SshProxyProfileStore } from './SshProxyProfileStore';
import { SshSettingsService } from './SshSettingsService';
import { SshSessionLogStore } from './ssh/log/SshSessionLogStore';
import { clearSshTerminalProfileHostAssignment } from './ssh/profile/SshTerminalProfileStore';
import { hostSessionOverrides } from './hostsession/HostSessionOverrideRuntime';
import { HostSessionBulkResult } from './hostsession/HostSessionOverrideStore';
import { HostSessionProtocol, hostSessionHostDeviceOnly, isHostSessionProtocol } from './hostsession/HostSessionSettingPolicy';
import { activeOwnerScopeId } from './ActiveOwnerScopeBridge';

import {
  MoonlightAuxArtwork,
  MoonlightAuxDeletionEntry,
  moonlightAuxArtworkStamp
} from './MoonlightAuxDeletionReceipt';

const DOMAIN: number = 0x0001;
const TAG: string = 'HostDeletionCascade';
export class HostDeletionCascadeService {
  private static instance: HostDeletionCascadeService | null = null;
  private context: common.Context | null = null;
  private hooksInstalled: boolean = false;
  private moonlightCleanupScheduled: boolean = false;
  private moonlightCleanupRequested: boolean = false;
  private readonly runningSshLogCleanups: Set<string> = new Set();
  private readonly requestedSshLogCleanups: Set<string> = new Set();
  private readonly keyboardBindings: RemoteHostKeyboardBindingStore = new RemoteHostKeyboardBindingStore();
  private readonly moonlightFlipStore: MoonlightDesktopFlipStore = new MoonlightDesktopFlipStore();

  static getInstance(): HostDeletionCascadeService {
    if (HostDeletionCascadeService.instance === null) {
      HostDeletionCascadeService.instance = new HostDeletionCascadeService();
    }
    return HostDeletionCascadeService.instance;
  }

  install(context: common.Context): void {
    this.context = context;
    if (this.hooksInstalled) { return; }
    this.hooksInstalled = true;
    registerVncHostDeletedHook((vncId: string, ctx: Object | null, lease: AccountSessionLease): void => {
      this.afterVncHostDeleted(vncId, lease, (ctx as common.Context | null) ?? this.context);
    });
    registerMoonlightHostDeletedHook((): void => { this.resumeMoonlightAuxDeletion(); });
    AccountSessionCoordinator.getInstance().onChange((): void => {
      this.resumeSshHostDeletion();
      this.resumeMoonlightAuxDeletion();
    });
    DataCrypto.getInstance().onStateChange((ready: boolean, configured: boolean): void => {
      if (ready || !configured) { this.resumeSshHostDeletion(); }
    });
    this.resumeSshHostDeletion();
    this.resumeMoonlightAuxDeletion();
  }

  private resolveContext(context?: common.Context | null): common.Context | null {
    if (context !== undefined && context !== null) {
      if (this.context === null) { this.context = context; }
      return context;
    }
    return this.context;
  }

  private resumeSshHostDeletion(): void {
    const cloud: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = cloud.currentAccountLease();
    const ctx: common.Context | null = this.context;
    if (lease === null || ctx === null || !cloud.isLeaseCurrent(lease)) { return; }
    const key: string = lease.ownerScopeId + ':' + lease.generation + ':' + lease.storeInstanceId;
    if (this.runningSshLogCleanups.has(key)) {
      this.requestedSshLogCleanups.add(key);
      return;
    }
    this.runningSshLogCleanups.add(key);
    void this.drainSshLogDeletions(ctx, cloud, lease).catch((): void => {
      hilog.warn(DOMAIN, TAG, 'SSH log deletion remains pending');
    }).finally((): void => {
      this.runningSshLogCleanups.delete(key);
      if (this.requestedSshLogCleanups.delete(key) && cloud.isLeaseCurrent(lease)) {
        this.resumeSshHostDeletion();
      }
    });
  }

  private async drainSshLogDeletions(
    ctx: common.Context, cloud: CloudStore, lease: AccountSessionLease
  ): Promise<void> {
    const receipts: SshLogDeletionReceipt[] = cloud.committedSshLogDeletions(lease)
      .filter((receipt: SshLogDeletionReceipt): boolean =>
        cloud.remoteHostAbsentForDeletionCleanup(lease, receipt.hostId));
    if (receipts.length === 0) { return; }
    const logStore: SshSessionLogStore = new SshSessionLogStore();
    try {
      if (!(await logStore.prepare(ctx)) || !cloud.isLeaseCurrent(lease) || !logStore.init(ctx)) { return; }
      for (let i = 0; i < receipts.length; i++) {
        const receipt: SshLogDeletionReceipt = receipts[i];
        if (!cloud.isLeaseCurrent(lease)) { return; }
        if (!cloud.remoteHostAbsentForDeletionCleanup(lease, receipt.hostId) ||
          !logStore.clearHostThrough(receipt.hostId, receipt.deletedAt)) { continue; }
        if (!cloud.acknowledgeSshLogDeletion(lease, receipt)) { return; }
      }
    } finally {
      await logStore.release();
    }
  }

  /** Unified cleanup for any RemoteHost deleted from HostSyncService / remotehosts. */
  afterRemoteHostDeleted(host: RemoteHost, context?: common.Context | null): void {
    const id: string = host.id.trim();
    if (id === '') { return; }
    const ctx: common.Context | null = this.resolveContext(context);
    const cloud: CloudStore = CloudStore.getInstance();
    const lease: AccountSessionLease | null = cloud.currentAccountLease();
    if (lease === null || !cloud.isLeaseCurrent(lease) ||
      (host.userId.trim() !== '' && host.userId.trim() !== lease.ownerScopeId)) { return; }
    const owner: string = lease.ownerScopeId;

    try { RustDeskAuthDraftStore.getInstance().clearHost(id); } catch (_e) {}
    try { ConnectionJournal.forgetHost(id); } catch (_e) {}
    if (!cloud.isLeaseCurrent(lease)) { return; }

    if (ctx !== null) {
      if (isHostSessionProtocol(host.protocol)) {
        try { this.clearHostSessionOverrides(ctx, owner, host.protocol as HostSessionProtocol, id); } catch (_e) {}
      }
      try { this.keyboardBindings.clearHost(ctx, owner, id, host.protocol); } catch (_e) {}
      try { SessionWindowChromeModeStore.getInstance().clearHost(ctx, owner, id, host.protocol); } catch (_e) {}
      if (host.protocol === 'rdp' || host.protocol === 'rustdesk' || host.protocol === 'ssh' || host.protocol === 'vnc') {
        try {
          HostAuthPopupPreferenceStore.getInstance().clearHost(host.protocol, id, owner, ctx);
        } catch (_e) {}
      }
      if (host.protocol === 'rdp') {
        try { RdpGraphicsModePreference.clear(ctx, owner, host); } catch (_e) {}
        try { RdpTransportPreference.clear(ctx, owner, host); } catch (_e) {}
        try { RdpUdpBreakerStore.clear(ctx, owner, host); } catch (_e) {}
        try { RdpLegacyTlsConsentStore.getInstance().revokeHost(ctx, id); } catch (_e) {}
        try { DiagnosticAutoFeedbackStore.getInstance().forgetHost(ctx, id); } catch (_e) {}
        try { clearRemoteDisplayProfilesForHost(ctx, owner, id); } catch (_e) {}
      } else if (host.protocol === 'rustdesk') {
        try { clearRemoteDisplayProfilesForHost(ctx, owner, id); } catch (_e) {}
      } else if (host.protocol === 'vnc') {
        try { forgetVncRsaAesPins(ctx, owner, id); } catch (_e) {}
      }
    }

    if (host.protocol === 'ssh') {
      try { SshSettingsService.getInstance().clearHostSessionLocale(id); } catch (_e) {}
    }

    if (host.protocol === 'ssh' && ctx !== null) {
      try {
        const proxyStore: SshProxyProfileStore = new SshProxyProfileStore();
        if (proxyStore.init(ctx)) { proxyStore.remove(id); }
      } catch (_e) {}
      try {
        const forwardingStore: SshForwardingProfileStore = new SshForwardingProfileStore();
        if (forwardingStore.init(ctx)) {
          void forwardingStore.clear(id, (): boolean => cloud.isLeaseCurrent(lease)).catch((): void => {});
        }
      } catch (_e) {}
      try {
        clearSshTerminalProfileHostAssignment(ctx, id);
      } catch (_e) {}
      this.resumeSshHostDeletion();
    }
  }

  /**
   * Hosts kept only in this device's tables (SSH-over-RustDesk `rdssh:`) never pass the host
   * repository, so their pages call this after a successful delete, directly or with the device they go through:
   * session overrides and display profiles. Other ids are ignored.
   */
  afterDeviceOnlyHostsDeleted(listIds: string[], context: common.Context): void {
    const owner: string = activeOwnerScopeId();
    for (let i = 0; i < listIds.length; i++) {
      const id: string = listIds[i].trim();
      if (!hostSessionHostDeviceOnly(id)) { continue; }
      const steps: Array<() => void> = [
        // The RustDesk rows of the host (hostSessionProtocolsOfHost).
        (): void => { this.clearHostSessionOverrides(context, owner, 'rustdesk', id); },
        (): void => { clearRemoteDisplayProfilesForHost(context, owner, id); }
      ];
      for (let step = 0; step < steps.length; step++) {
        try { steps[step](); } catch (_error) {
          hilog.warn(DOMAIN, TAG, 'device-only host cleanup step %{public}d failed', step);
        }
      }
    }
  }

  /** Unified cleanup for any VNC / Mac HP host deleted from VncHostService. */
  afterVncHostDeleted(vncId: string, lease: AccountSessionLease, context?: common.Context | null): void {
    const cloud: CloudStore = CloudStore.getInstance();
    const id: string = vncId.trim();
    if (id === '' || !cloud.isLeaseCurrent(lease)) { return; }
    const ctx: common.Context | null = this.resolveContext(context);
    const owner: string = lease.ownerScopeId;
    const bare: string = id.startsWith('vnc:') ? id.substring(4) : id;
    const aliases: string[] = [bare, 'vnc:' + bare];
    // Host session overrides of both id forms in one pass (the store knows the VNC aliases).
    if (ctx !== null) {
      try { this.clearHostSessionOverrides(ctx, owner, 'vnc', bare); } catch (_error) {}
    }
    // The live route is part of the VNC host row and becomes unavailable with
    // its tombstone. Clear the in-memory aliases for the captured account.
    for (const alias of aliases) {
      const steps: Array<() => void> = [
        (): void => { ConnectionJournal.forgetHost(alias); }
      ];
      if (ctx !== null) {
        const appContext: common.Context = ctx;
        steps.push((): void => { forgetVncRsaAesPins(appContext, owner, alias); },
          (): void => { this.keyboardBindings.clearHost(appContext, owner, alias, 'vnc'); },
          (): void => { SessionWindowChromeModeStore.getInstance().clearHost(appContext, owner, alias, 'vnc'); },
          (): void => { HostAuthPopupPreferenceStore.getInstance().clearHost('vnc', alias, owner, appContext); });
      }
      for (let index: number = 0; index < steps.length; index++) {
        if (!cloud.isLeaseCurrent(lease)) { return; }
        try { steps[index](); }
        catch (_error) {
          hilog.warn(DOMAIN, TAG, 'VNC host cleanup step %{public}d failed', index);
        }
      }
    }
  }

  /** Unified cleanup for a deleted Moonlight host: cover artwork files, desktop flip pref, health, keyboard. */
  resumeMoonlightAuxDeletion(): void {
    if (this.moonlightCleanupScheduled) {
      this.moonlightCleanupRequested = true;
      return;
    }
    this.moonlightCleanupScheduled = true;
    setTimeout((): void => {
      const finish = (): void => {
        this.moonlightCleanupScheduled = false;
        if (this.moonlightCleanupRequested) {
          this.moonlightCleanupRequested = false;
          this.resumeMoonlightAuxDeletion();
        }
      };
      const context: common.Context | null = this.context;
      const cloud: CloudStore = CloudStore.getInstance();
      const lease: AccountSessionLease | null = cloud.currentAccountLease();
      if (context !== null && lease !== null && cloud.isLeaseCurrent(lease)) {
        void this.drainMoonlightAuxDeletion(context, cloud, lease).then(finish, finish);
      } else {
        finish();
      }
    }, 0);
  }

  private async drainMoonlightAuxDeletion(
    context: common.Context, cloud: CloudStore, lease: AccountSessionLease): Promise<void> {
    for (const entry of cloud.pendingMoonlightAuxDeletions(lease)) {
      if (!cloud.isLeaseCurrent(lease)) { return; }
      try {
        if ((await this.settleMoonlightAuxDeletion(context, cloud, lease, entry)) && cloud.isLeaseCurrent(lease)) {
          cloud.finishMoonlightAuxDeletion(lease, entry);
        }
      } catch (_error) { /* the physical DB still owns this receipt */ }
    }
  }

  private async settleMoonlightAuxDeletion(context: common.Context, cloud: CloudStore,
    lease: AccountSessionLease, entry: MoonlightAuxDeletionEntry): Promise<boolean> {
    const owner: string = lease.ownerScopeId;
    const receipt = entry.receipt;
    if (receipt.ownerScopeId !== owner || receipt.storeIdentity !== lease.storeIdentity) { return false; }
    let complete: boolean = true;
    for (const id of receipt.hostIds) {
      if (!cloud.isLeaseCurrent(lease)) { return false; }
      const state: string = cloud.moonlightAuxCleanupEligibility(lease, id);
      if (state === 'preserve') { continue; }
      if (state !== 'clear' || !(await this.clearDeletedMoonlightHost(context, cloud, lease, id, receipt.deletedAt))) {
        complete = false;
      }
    }
    for (const item of receipt.artwork) {
      if (!this.clearDeletedMoonlightArtwork(context, cloud, lease, item)) { complete = false; }
    }
    return complete;
  }

  private async clearDeletedMoonlightHost(context: common.Context, cloud: CloudStore, lease: AccountSessionLease,
    id: string, deletedAt: number): Promise<boolean> {
    const owner: string = lease.ownerScopeId;
    const stillDeleted = (): boolean => cloud.isLeaseCurrent(lease) &&
      cloud.moonlightAuxCleanupEligibility(lease, id) === 'clear';
    if (!stillDeleted() ||
      !(await ConnectionJournal.forgetMoonlightHost(owner, id, deletedAt, stillDeleted)) ||
      !stillDeleted() ||
      !this.moonlightFlipStore.clear(context, moonlightOwnerScopeFingerprint(owner), id) ||
      !this.keyboardBindings.clearHost(context, owner, id, 'moonlight') ||
      !this.clearHostSessionOverrides(context, owner, 'moonlight', id) ||
      !SessionWindowChromeModeStore.getInstance().writeHost(context, { owner, hostId: id, protocol: 'moonlight' }, null) ||
      !cloud.isLeaseCurrent(lease)) { return false; }
    return true;
  }

  private clearDeletedMoonlightArtwork(context: common.Context, cloud: CloudStore, lease: AccountSessionLease,
    item: MoonlightAuxArtwork): boolean {
    if (!cloud.isLeaseCurrent(lease)) { return false; }
    const referenced: boolean | null = cloud.moonlightArtworkIsReferenced(lease, item.path);
    if (referenced === null) { return false; }
    if (referenced || moonlightAuxArtworkStamp(context, item.path) !== item.stamp) { return true; }
    if (!cloud.isLeaseCurrent(lease)) { return false; }
    try {
      fileIo.unlinkSync(item.path);
      return true;
    } catch (error) {
      return (error as BusinessError).code === 13900002;
    }
  }

  /**
   * 会话设置跟随主机 (§9.5): tombstones the host's synced overrides and removes its device overrides for every device
   * scope of the owner. False when a step failed (the Moonlight receipt then stays pending and retries).
   */
  private clearHostSessionOverrides(context: common.Context, owner: string, protocol: HostSessionProtocol,
    hostId: string): boolean {
    const result: HostSessionBulkResult = hostSessionOverrides(context).clearHost(protocol, hostId, owner);
    if (result.failures > 0) {
      hilog.warn(DOMAIN, TAG, 'host session overrides not fully cleared: %{public}d', result.failures);
    }
    return result.failures === 0;
  }
}
