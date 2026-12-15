import { common } from '@kit.AbilityKit';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { AccountSessionLease } from './AccountScopePolicy';
import { CloudStore } from './CloudStore';
import { VncRecord } from '../model/VncRecord';
import {
  VncHostValues, VncTransport, VncRepeaterMode, VncScalingMode, VncSecurityPolicy,
  defaultVncSettings, validateVncHost, vncHostPayload, finalizeVncRecord,
  vncHostRequiresLocalStorage, vncConnectionModeFromPayload
} from './VncModelPolicy';
import { normalizeMeshLinkKind, normalizeMeshRoutePreference } from '../model/RemoteHost';
import { VncCloudSyncService } from './VncCloudSyncService';
import { VncSecretLoadResult, VncSecretSaveResult, VncSecretService } from './VncSecretService';
import { VncTrustService } from './VncTrustService';
import { vncHostTrustEndpointChanged } from './VncTrustInvalidationPolicy';
import { SecretEditMutationKind } from './SecretEditMutationPolicy';
import { vncSecretBindingUnchanged } from './VncSecretEditPolicy';
import {
  copyVncHostValues,
  applyVncHostLocalPersonalization,
  vncHostCloudValuesForSave,
  vncHostLocalPersonalizationPayload
} from './HostLocalPersonalizationPolicy';
import { t } from './i18n/I18nService';
import { notifyVncHostDeleted } from './HostDeletionCascadeHooks';

export interface VncHostView extends VncHostValues {
  id: string;
  userId: string;
  createdAt: number;
  updatedAt: number;
  syncVersion: number;
  passwordConfigured: boolean;
  passwordRevision?: string;
}

export interface VncHostSaveResult {
  ok: boolean;
  message: string;
  id: string;
}

/** VNC host owner. It never uses RemoteHost or the mixed remotehosts table. */
export class VncHostService {
  private static instance: VncHostService;
  private readonly cloud: CloudStore = CloudStore.getInstance();
  private readonly secrets: VncSecretService = VncSecretService.getInstance();
  private readonly trust: VncTrustService = VncTrustService.getInstance();
  private userId: string = 'device-local';
  private context: common.Context | null = null;
  private initialized: boolean = false;
  private listenerBound: boolean = false;
  private listeners: Array<() => void> = [];

  static getInstance(): VncHostService {
    if (!VncHostService.instance) { VncHostService.instance = new VncHostService(); }
    return VncHostService.instance;
  }

  init(context: common.Context): void {
    this.context = context;
    this.userId = this.currentUserId();
    VncCloudSyncService.getInstance().init(context);
    this.secrets.init(context);
    if (!this.listenerBound) {
      this.listenerBound = true;
      this.cloud.onCloudChange((): void => { this.emitChange(); });
      AccountSessionCoordinator.getInstance().onChange((): void => {
        this.userId = this.currentUserId();
        this.emitChange();
      });
    }
    this.initialized = true;
  }

  isReady(): boolean { return this.initialized && this.cloud.isReady(); }

  currentUserId(): string {
    return AccountSessionCoordinator.getInstance().currentScope().ownerScopeId;
  }

  getUserId(): string { this.userId = this.currentUserId(); return this.userId; }

  onChange(listener: () => void): () => void {
    if (this.listeners.indexOf(listener) < 0) { this.listeners.push(listener); }
    return (): void => {
      const index: number = this.listeners.indexOf(listener);
      if (index >= 0) { this.listeners.splice(index, 1); }
    };
  }

  list(): VncHostView[] {
    const result: VncHostView[] = [];
    const userId: string = this.getUserId();
    const records: VncRecord[] = this.cloud.loadVncRecords(userId);
    let passwordRevision: ((ownerId: string) => string | null) | null = null;
    for (let i = 0; i < records.length; i++) {
      if (records[i].recordType === 'host' && records[i].deletedAt <= 0) {
        if (passwordRevision === null && records[i].userId === userId) {
          passwordRevision = this.secrets.configuredRevisionLookup(userId, 'vnc_password');
        }
        result.push(this.toView(records[i], true, records[i].userId === userId ? passwordRevision : null));
      }
    }
    return result;
  }

  find(id: string): VncHostView | null {
    const values: VncHostView[] = this.list();
    for (let i = 0; i < values.length; i++) { if (values[i].id === id) { return values[i]; } }
    return null;
  }

  /** Connection metadata for system continuation, without password or display settings. */
  findRouteView(id: string): VncHostView | null {
    const record: VncRecord | null = this.cloud.findVncRouteRecord(this.getUserId(), id);
    return record !== null && record.recordType === 'host' ? this.toView(record, false) : null;
  }

  save(input: VncHostValues, id: string = '', password: string = '',
    allowPlaintext: boolean = false,
    passwordMutation: SecretEditMutationKind = 'keep'): VncHostSaveResult {
    const values: VncHostValues = copyVncHostValues(input);
    const result: VncHostSaveResult = { ok: false, message: '', id };
    const errors: string[] = validateVncHost(values);
    if (errors.length > 0) { result.message = errors[0]; return result; }
    const currentRecord: VncRecord | null = id === '' ? null : this.findActiveRecord(id);
    const current: VncHostView | null = currentRecord === null ? null : this.toView(currentRecord);
    const previousCloudValues: VncHostValues | null = currentRecord === null ? null :
      this.parsePayload(currentRecord.payload);
    if (current !== null && values.meshLinkKind === undefined) {
      // Editors that do not carry the 虚拟组网 link keep the stored one.
      values.meshLinkKind = current.meshLinkKind;
      values.meshPeerId = current.meshPeerId;
      values.meshAddress = current.meshAddress;
      values.meshPeerName = current.meshPeerName;
      values.meshRoutePreference = current.meshRoutePreference;
      values.meshProfileHint = current.meshProfileHint;
      values.meshTargetMode = current.meshTargetMode;
      values.meshSubnetCidr = current.meshSubnetCidr;
      values.proxyProfileId = current.proxyProfileId;
    }
    if (current !== null && values.wakeOnLan === undefined) {
      // Editors that do not carry Wake-on-LAN keep the stored settings.
      values.wakeOnLan = current.wakeOnLan;
    }
    const localOnly: boolean = vncHostRequiresLocalStorage(values);
    const previousLocalOnly: boolean = previousCloudValues !== null &&
      vncHostRequiresLocalStorage(previousCloudValues);
    if (currentRecord !== null && localOnly !== previousLocalOnly) {
      result.message = t('vnc.vnchostservice.fe7625', undefined, 'VNC 主机不能在可同步的地址与仅本机网卡有效的地址之间切换，请新建主机');
      return result;
    }
    const record: VncRecord = new VncRecord();
    const now: number = Date.now();
    record.id = id === '' ? VncRecord.generateId('vnchost') : id;
    record.userId = this.getUserId();
    record.recordType = 'host';
    record.ownerId = record.userId;
    record.ownerType = 'account';
    record.secretKind = '';
    record.payload = vncHostPayload(vncHostCloudValuesForSave(values, previousCloudValues));
    record.createdAt = current === null ? now : current.createdAt;
    record.updatedAt = now;
    record.syncVersion = current === null ? 1 : current.syncVersion + 1;
    finalizeVncRecord(record);
    const previousLocalPayload: string =
      this.cloud.loadVncHostLocalPersonalization(record.id);
    if (!this.cloud.saveVncHostLocalPersonalization(
      record.id, vncHostLocalPersonalizationPayload(values))) {
      result.message = t('vnc.vnchostservice.24c4cd', undefined, 'VNC 本机个性化设置保存失败');
      return result;
    }
    const cloudBaseChanged: boolean = currentRecord === null ||
      currentRecord.payload !== record.payload;
    if (cloudBaseChanged && !this.cloud.upsertVncRecord(record, localOnly)) {
      this.restoreLocalPersonalization(record.id, previousLocalPayload);
      result.message = this.cloud.getLastMutationResult().message || t('vnc.vncsettingspage.a9b624', undefined, 'VNC 主机保存失败');
      return result;
    }
    result.id = record.id;
    if (current !== null && vncHostTrustEndpointChanged(current, values)) {
      // Invalidate before touching the password so a failed marker write can
      // roll the configuration back without a second secret mutation.
      const invalidation = this.trust.invalidateOwner('host', record.id);
      if (!invalidation.ok) {
        const rolledBack: boolean = !cloudBaseChanged ? true : currentRecord === null
          ? this.cloud.discardVncRecordAfterFailedCreate(record.userId, record.id)
          : this.cloud.upsertVncRecord(currentRecord, previousLocalOnly);
        this.restoreLocalPersonalization(record.id, previousLocalPayload);
        result.message = rolledBack
          ? invalidation.message + t('vnc.vnchostservice.dec659', undefined, '；主机配置已回滚')
          : invalidation.message + t('vnc.vnchostservice.8836ee', undefined, '；主机配置回滚失败，请检查 VNC 数据状态');
        return result;
      }
    }
    const existingSecret: boolean = currentRecord !== null &&
      this.secrets.has(record.userId, record.id, 'vnc_password');
    let effectivePasswordMutation: SecretEditMutationKind = values.rememberPassword ?
      passwordMutation : 'clear';
    if (current !== null && effectivePasswordMutation === 'keep' &&
      !vncSecretBindingUnchanged(current, values)) {
      effectivePasswordMutation = 'clear';
    }
    if (effectivePasswordMutation === 'replace' && password.length > 0) {
      const secretResult = this.secrets.save(record.userId, record.id, 'host', 'vnc_password', password,
        values.label, allowPlaintext, localOnly);
      if (!secretResult.ok) {
        const rolledBack: boolean = !cloudBaseChanged ? true : currentRecord === null
          ? this.cloud.discardVncRecordAfterFailedCreate(record.userId, record.id)
          : this.cloud.upsertVncRecord(currentRecord, previousLocalOnly);
        this.restoreLocalPersonalization(record.id, previousLocalPayload);
        result.message = rolledBack
          ? secretResult.message + t('vnc.vnchostservice.dec659', undefined, '；主机配置已回滚')
          : secretResult.message + t('vnc.vnchostservice.8836ee', undefined, '；主机配置回滚失败，请检查 VNC 数据状态');
        return result;
      }
    } else if ((effectivePasswordMutation === 'clear' ||
      effectivePasswordMutation === 'replace') && existingSecret) {
      if (!this.secrets.remove(record.userId, record.id, 'vnc_password', localOnly)) {
        const rolledBack: boolean = !cloudBaseChanged ? true : currentRecord === null
          ? this.cloud.deleteVncRecord(record.userId, record.id, localOnly)
          : this.cloud.upsertVncRecord(currentRecord, previousLocalOnly);
        this.restoreLocalPersonalization(record.id, previousLocalPayload);
        result.message = rolledBack ? t('vnc.vnchostservice.fd88cc', undefined, 'VNC 密码删除失败，主机配置已回滚') :
          t('vnc.vnchostservice.8ec228', undefined, 'VNC 密码删除失败且主机配置回滚失败，请检查 VNC 数据状态');
        return result;
      }
    }
    result.ok = true;
    this.emitChange();
    return result;
  }

  remove(id: string): boolean {
    const lease: AccountSessionLease | null = this.cloud.currentAccountLease();
    if (id.trim() === '' || lease === null || !this.cloud.isLeaseCurrent(lease) ||
      lease.ownerScopeId !== this.getUserId()) { return false; }
    const owner: string = lease.ownerScopeId;
    const current = (): boolean => this.cloud.isLeaseCurrent(lease);
    const previousRecord: VncRecord | null = this.findActiveRecord(id, owner);
    if (!current() || (previousRecord !== null && previousRecord.userId !== owner)) { return false; }
    if (!current()) { return false; }
    const previousLocalOnly: boolean = previousRecord !== null &&
      vncHostRequiresLocalStorage(this.parsePayload(previousRecord.payload));
    if (!current() || !this.cloud.deleteVncRecord(owner, id, previousLocalOnly)) { return false; }
    if (!current()) { return true; }

    const invalidation = this.trust.invalidateOwner('host', id);
    if (!current()) { return true; }
    if (!invalidation.ok) {
      if (previousRecord !== null) { this.cloud.upsertVncRecord(previousRecord, previousLocalOnly); }
      return false;
    }
    this.secrets.remove(owner, id, 'vnc_password', previousLocalOnly);
    if (!current()) { return true; }
    this.cloud.deleteVncHostLocalPersonalization(id);
    if (!current()) { return true; }
    notifyVncHostDeleted(id, this.context, lease);
    if (current()) { this.emitChange(); }
    return true;
  }

  passwordFor(id: string): string {
    return this.secrets.load(this.getUserId(), id, 'vnc_password');
  }

  passwordStateFor(id: string): VncSecretLoadResult {
    return this.secrets.loadResult(this.getUserId(), id, 'vnc_password');
  }

  savePassword(id: string, password: string, remember: boolean,
    allowPlaintext: boolean = false): VncSecretSaveResult {
    const current: VncHostView | null = this.find(id);
    const localOnly: boolean = current !== null && vncHostRequiresLocalStorage(current);
    if (!remember) {
      const removed: boolean = this.secrets.remove(this.getUserId(), id, 'vnc_password', localOnly);
      return {
        ok: removed, recordId: 'vncsecret_vnc_password_' + id, code: removed ? 'none' : 'remove_failed',
        message: removed ? '' : (this.cloud.getLastMutationResult().message || t('vnc.vnchostservice.2e84c0', undefined, 'VNC 密码删除失败'))
      };
    }
    return this.secrets.save(
      this.getUserId(), id, 'host', 'vnc_password', password, '', allowPlaintext, localOnly);
  }

  grantPlaintextPasswordConsent(id: string): boolean {
    return this.secrets.grantPlaintextConsent(this.getUserId(), id, 'vnc_password');
  }

  private toView(record: VncRecord, includeLocalState: boolean = true,
    passwordRevisionOf: ((ownerId: string) => string | null) | null = null): VncHostView {
    const cloudValues: VncHostValues = this.parsePayload(record.payload);
    const localPayload: string = includeLocalState ? this.cloud.loadVncHostLocalPersonalization(record.id) : '';
    // Presence is independent from decryption readiness. Use the same fact
    // for the legacy password intent and for the current editor view.
    const passwordRevision: string | null = !includeLocalState ? null : passwordRevisionOf !== null ?
      passwordRevisionOf(record.id) : this.secrets.configuredRevision(record.userId, record.id, 'vnc_password');
    const passwordConfigured: boolean = passwordRevision !== null;
    if (localPayload === '') { cloudValues.rememberPassword = passwordConfigured; }
    const values: VncHostValues =
      applyVncHostLocalPersonalization(cloudValues, localPayload);
    const view: VncHostView = {
      id: record.id,
      userId: record.userId,
      label: values.label,
      host: values.host,
      port: values.port,
      username: values.username,
      gatewayId: values.gatewayId,
      transport: values.transport,
      repeaterMode: values.repeaterMode,
      rememberPassword: values.rememberPassword || passwordConfigured,
      viewOnly: values.viewOnly,
      displayOverrideEnabled: values.displayOverrideEnabled,
      scalingMode: values.scalingMode,
      clipboardEnabled: values.clipboardEnabled,
      securityPolicy: values.securityPolicy,
      tls: values.tls,
      locked: values.locked,
      lockType: values.lockType,
      connectionMode: values.connectionMode === 'apple_hp' ? 'apple_hp' : 'standard',
      appleHevc444: values.connectionMode === 'apple_hp' && values.appleHevc444 === true,
      appleAudioMuted: values.connectionMode === 'apple_hp' && values.appleAudioMuted === true,
      appleFixedResolution: values.connectionMode === 'apple_hp' && values.appleFixedResolution === true,
      meshLinkKind: values.meshLinkKind,
      meshPeerId: values.meshPeerId,
      meshAddress: values.meshAddress,
      meshPeerName: values.meshPeerName,
      meshRoutePreference: values.meshRoutePreference,
      meshProfileHint: values.meshProfileHint === undefined ? '' : values.meshProfileHint,
      meshTargetMode: values.meshTargetMode === 'subnet' ? 'subnet' : 'peer',
      meshSubnetCidr: values.meshSubnetCidr === undefined ? '' : values.meshSubnetCidr,
      wakeOnLan: values.wakeOnLan === undefined ? '' : values.wakeOnLan,
      proxyProfileId: values.proxyProfileId === undefined ? '' : values.proxyProfileId,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      syncVersion: record.syncVersion,
      passwordConfigured: passwordConfigured,
      passwordRevision: passwordRevision ?? ''
    };
    return view;
  }

  private parsePayload(payload: string): VncHostValues {
    const defaults = defaultVncSettings();
    const result: VncHostValues = {
      label: '', host: '', port: defaults.defaultPort, username: '', gatewayId: '',
      transport: defaults.defaultTransport, repeaterMode: defaults.repeaterMode,
      rememberPassword: false,
      viewOnly: defaults.viewOnly,
      // Missing means a legacy record. Preserve its saved scaling choice.
      displayOverrideEnabled: true, scalingMode: defaults.scalingMode,
      clipboardEnabled: defaults.clipboardEnabled,
      securityPolicy: defaults.securityPolicy, tls: false,
      locked: false, lockType: 0, connectionMode: 'standard',
      meshLinkKind: 'direct', meshPeerId: '', meshAddress: '', meshPeerName: '', meshRoutePreference: 'auto',
      proxyProfileId: ''
    };
    try {
      const parsed: Object = JSON.parse(payload) as Object;
      const values: Record<string, Object> = parsed as Record<string, Object>;
      if (typeof values['label'] === 'string') { result.label = values['label'] as string; }
      if (typeof values['host'] === 'string') { result.host = values['host'] as string; }
      if (typeof values['port'] === 'number') { result.port = values['port'] as number; }
      if (typeof values['username'] === 'string') { result.username = values['username'] as string; }
      if (typeof values['gatewayId'] === 'string') { result.gatewayId = values['gatewayId'] as string; }
      if (typeof values['transport'] === 'string') { result.transport = values['transport'] as VncTransport; }
      if (typeof values['repeaterMode'] === 'string') { result.repeaterMode = values['repeaterMode'] as VncRepeaterMode; }
      if (typeof values['rememberPassword'] === 'boolean') {
        result.rememberPassword = values['rememberPassword'] as boolean;
      }
      if (typeof values['viewOnly'] === 'boolean') { result.viewOnly = values['viewOnly'] as boolean; }
      if (typeof values['displayOverrideEnabled'] === 'boolean') {
        result.displayOverrideEnabled = values['displayOverrideEnabled'] as boolean;
      }
      if (typeof values['scalingMode'] === 'string') { result.scalingMode = values['scalingMode'] as VncScalingMode; }
      if (typeof values['clipboardEnabled'] === 'boolean') { result.clipboardEnabled = values['clipboardEnabled'] as boolean; }
      if (typeof values['securityPolicy'] === 'string') { result.securityPolicy = values['securityPolicy'] as VncSecurityPolicy; }
      if (typeof values['tls'] === 'boolean') { result.tls = values['tls'] as boolean; }
      if (typeof values['locked'] === 'boolean') { result.locked = values['locked'] as boolean; }
      if (typeof values['lockType'] === 'number' && Number.isInteger(values['lockType'] as number) &&
        (values['lockType'] as number) >= 0 && (values['lockType'] as number) <= 3) {
        result.lockType = values['lockType'] as number;
      }
      result.connectionMode = vncConnectionModeFromPayload(values['connectionMode']);
      result.appleHevc444 = result.connectionMode === 'apple_hp' && values['appleHevc444'] === true;
      result.appleAudioMuted = result.connectionMode === 'apple_hp' && values['appleAudioMuted'] === true;
      result.appleFixedResolution = result.connectionMode === 'apple_hp' && values['appleFixedResolution'] === true;
      result.meshLinkKind = normalizeMeshLinkKind(
        typeof values['meshLinkKind'] === 'string' ? values['meshLinkKind'] as string : '');
      result.meshPeerId = typeof values['meshPeerId'] === 'string' ? values['meshPeerId'] as string : '';
      result.meshAddress = typeof values['meshAddress'] === 'string' ? values['meshAddress'] as string : '';
      result.meshPeerName = typeof values['meshPeerName'] === 'string' ? values['meshPeerName'] as string : '';
      result.meshRoutePreference = normalizeMeshRoutePreference(
        typeof values['meshRoutePreference'] === 'string' ? values['meshRoutePreference'] as string : '');
      result.meshTargetMode = values['meshTargetMode'] === 'subnet' ? 'subnet' : 'peer';
      result.meshSubnetCidr = typeof values['meshSubnetCidr'] === 'string' ? values['meshSubnetCidr'] as string : '';
      result.wakeOnLan = typeof values['wakeOnLan'] === 'string' && (values['wakeOnLan'] as string).length <= 2048 ?
        values['wakeOnLan'] as string : '';
      result.proxyProfileId = typeof values['proxyProfileId'] === 'string' ? values['proxyProfileId'] as string : '';
    } catch (_e) {}
    return result;
  }

  /** Persist the host-card lock without crossing into HostSyncService. */
  updateLock(id: string, locked: boolean, lockType: number = locked ? 1 : 0): boolean {
    const current: VncHostView | null = this.find(id);
    if (current === null) { return false; }
    const values: VncHostValues = {
      label: current.label, host: current.host, port: current.port, username: current.username,
      gatewayId: current.gatewayId, transport: current.transport, repeaterMode: current.repeaterMode,
      rememberPassword: current.rememberPassword, viewOnly: current.viewOnly,
      displayOverrideEnabled: current.displayOverrideEnabled,
      scalingMode: current.scalingMode, clipboardEnabled: current.clipboardEnabled,
      securityPolicy: current.securityPolicy, tls: current.tls,
      locked, lockType: locked ? lockType : 0,
      connectionMode: current.connectionMode === 'apple_hp' ? 'apple_hp' : 'standard',
      appleHevc444: current.appleHevc444 === true,
      appleAudioMuted: current.appleAudioMuted === true,
      appleFixedResolution: current.appleFixedResolution === true,
      meshLinkKind: current.meshLinkKind,
      meshPeerId: current.meshPeerId,
      meshAddress: current.meshAddress,
      meshPeerName: current.meshPeerName,
      meshRoutePreference: current.meshRoutePreference,
      meshProfileHint: current.meshProfileHint,
      proxyProfileId: current.proxyProfileId,
      meshTargetMode: current.meshTargetMode,
      meshSubnetCidr: current.meshSubnetCidr,
      wakeOnLan: current.wakeOnLan
    };
    return this.save(values, id, '', false).ok;
  }

  /** Mac 高性能 only: H.264 or HEVC 4:4:4 (文字优先), switched from the running session. */
  updateAppleHevc444(id: string, on: boolean): boolean {
    const current: VncHostView | null = this.find(id);
    if (current === null || current.connectionMode !== 'apple_hp') { return false; }
    const values: VncHostValues = {
      label: current.label, host: current.host, port: current.port, username: current.username,
      gatewayId: current.gatewayId, transport: current.transport, repeaterMode: current.repeaterMode,
      rememberPassword: current.rememberPassword, viewOnly: current.viewOnly,
      displayOverrideEnabled: current.displayOverrideEnabled,
      scalingMode: current.scalingMode, clipboardEnabled: current.clipboardEnabled,
      securityPolicy: current.securityPolicy, tls: current.tls,
      locked: current.locked, lockType: current.lockType,
      connectionMode: current.connectionMode === 'apple_hp' ? 'apple_hp' : 'standard',
      appleHevc444: on,
      appleAudioMuted: current.appleAudioMuted === true,
      appleFixedResolution: current.appleFixedResolution === true,
      meshLinkKind: current.meshLinkKind,
      meshPeerId: current.meshPeerId,
      meshAddress: current.meshAddress,
      meshPeerName: current.meshPeerName,
      meshRoutePreference: current.meshRoutePreference,
      meshProfileHint: current.meshProfileHint,
      proxyProfileId: current.proxyProfileId,
      meshTargetMode: current.meshTargetMode,
      meshSubnetCidr: current.meshSubnetCidr,
      wakeOnLan: current.wakeOnLan
    };
    return this.save(values, id, '', false).ok;
  }

  private findActiveRecord(id: string, owner: string = this.getUserId()): VncRecord | null {
    const records: VncRecord[] = this.cloud.loadVncRecords(owner, true);
    for (let i = 0; i < records.length; i++) {
      if (records[i].id === id && records[i].recordType === 'host' && records[i].deletedAt <= 0) {
        return VncRecord.fromJSON(records[i].toJSON());
      }
    }
    return null;
  }

  private restoreLocalPersonalization(id: string, previousPayload: string): void {
    if (previousPayload === '') {
      this.cloud.deleteVncHostLocalPersonalization(id);
      return;
    }
    this.cloud.saveVncHostLocalPersonalization(id, previousPayload);
  }

  private emitChange(): void {
    const callbacks: Array<() => void> = this.listeners.slice();
    for (let i = 0; i < callbacks.length; i++) { try { callbacks[i](); } catch (_e) {} }
  }
}
