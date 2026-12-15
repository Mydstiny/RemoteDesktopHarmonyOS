import { parseRustDeskTransportEndpoint, rustDeskTransportHost, rustDeskTransportAuthority } from './RustDeskTransportEndpointPolicy';
import { RustDeskRelayConfig } from '../model/RustDeskRelayConfig';
import {
  DataMutationResult,
  DataMutationStage
} from './DataMutationResult';
import { HostSyncService } from './HostSyncService';
import {
  RustDeskControlPlaneProfile,
  RUSTDESK_CONTROL_PLANE_DEFAULT,
  rustDeskControlPlaneProfileForKeyMode
} from './RustDeskControlPlanePolicy';
import {
  RustDeskRelayKeyMode,
  resolveRustDeskRelayKey
} from './RustDeskRelayKeyPolicy';
import {
  RustDeskRelayCloudSyncState,
  RustDeskRelaySaveResult
} from './RustDeskRelaySavePolicy';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { rustDeskRelayTcpEndpointInputMessage } from './RustDeskRelayHealthPolicy';
import { normalizeRustDeskProServerUrl } from './RustDeskProApiPolicy';
import { endpointTransportHost } from './EndpointAddressPolicy';
import { t } from './i18n/I18nService';

export type RustDeskRelaySaveOperation =
  'create' | 'update';

export class RustDeskRelaySetupDraft {
  operation: RustDeskRelaySaveOperation = 'create';
  editingRelayId: string = '';
  relayId: string = '';
  idServer: string = '';
  idServerPort: number = 21116;
  relayServer: string = '';
  relayPort: number = 21117;
  apiServer: string = '';
  key: string = '';
  // The default is compatibility-first: official exports may contain a
  // public key, while older OSS deployments may use an arbitrary `-k` text.
  // resolveRustDeskRelayKey() makes the final mode explicit at save time.
  keyMode: RustDeskRelayKeyMode = 'auto';
  controlPlaneProfile: RustDeskControlPlaneProfile =
    RUSTDESK_CONTROL_PLANE_DEFAULT;
}

class RustDeskRelayPreparedSave {
  relay: RustDeskRelayConfig | null = null;
  failure: RustDeskRelaySaveResult | null = null;
}

export class RustDeskRelaySetupCoordinator {
  private static instance: RustDeskRelaySetupCoordinator;
  private hosts: HostSyncService =
    HostSyncService.getInstance();
  private attemptSequence: number = 0;

  private diagnosticResult(result: RustDeskRelaySaveResult): RustDeskRelaySaveResult {
    recordDiagnosticEvent('network.routing', 'routing_rustdesk_relay',
      result.ok ? 'succeeded' : 'failed', 0, 0, result.ok ? 0 : -1,
      0, result.localCommitted ? 1 : 0);
    return result;
  }

  static getInstance(): RustDeskRelaySetupCoordinator {
    if (!RustDeskRelaySetupCoordinator.instance) {
      RustDeskRelaySetupCoordinator.instance =
        new RustDeskRelaySetupCoordinator();
    }
    return RustDeskRelaySetupCoordinator.instance;
  }

  nextDraftId(): string {
    return RustDeskRelayConfig.generateId();
  }

  private nextAttemptId(): string {
    this.attemptSequence++;
    return 'relay-save-' + Date.now().toString(36) + '-' +
      this.attemptSequence.toString(36);
  }

  private validationFailure(
    attemptId: string,
    relayId: string,
    message: string
  ): RustDeskRelaySaveResult {
    return RustDeskRelaySaveResult.fromMutation(
      attemptId, relayId,
      DataMutationResult.failure(
        relayId, 'invalid_data', message, 'validating'));
  }

  private prepare(
    draft: RustDeskRelaySetupDraft,
    existing: RustDeskRelayConfig | null,
    resolvedAttemptId: string
  ): RustDeskRelayPreparedSave {
    const prepared = new RustDeskRelayPreparedSave();
    const isUpdate: boolean =
      draft.operation === 'update';
    if (isUpdate) {
      const editingId: string =
        draft.editingRelayId.trim();
      if (editingId === '' || existing === null ||
        existing.id !== editingId) {
        prepared.failure =
          RustDeskRelaySaveResult.fromMutation(
            resolvedAttemptId, editingId,
            DataMutationResult.failure(
              editingId, 'not_found',
              t('rustdesk.rustdeskrelaysetupcoordinato.4caa2e', undefined, '要编辑的服务器已不存在，请重新载入列表'),
              'validating'));
        return prepared;
      }
      draft.relayId = editingId;
    } else if (draft.relayId.trim().length === 0) {
      draft.relayId = this.nextDraftId();
    }

    const relayId: string = draft.relayId;
    const idHint: string = rustDeskRelayTcpEndpointInputMessage(draft.idServer);
    const relayHint: string = rustDeskRelayTcpEndpointInputMessage(draft.relayServer);
    if (idHint !== '' || relayHint !== '') {
      prepared.failure = this.validationFailure(resolvedAttemptId, relayId,
        (idHint !== '' ? t('rustdesk.rustdeskrelaysetupcoordinato.9e072a', undefined, 'ID 服务器：') + idHint : t('rustdesk.rustdeskrelaysetupcoordinato.33fb25', undefined, '中继服务器：') + relayHint));
      return prepared;
    }
    if (draft.apiServer.trim() !== '') {
      try { draft.apiServer = normalizeRustDeskProServerUrl(draft.apiServer); } catch (err) {
        prepared.failure = this.validationFailure(resolvedAttemptId, relayId,
          err instanceof Error ? err.message : t('rustdesk.rustdeskrelaysetupcoordinato.c04a3f', undefined, '地址簿 API 地址格式无效'));
        return prepared;
      }
    }
    const idEndpoint =
      parseRustDeskTransportEndpoint(draft.idServer, draft.idServerPort);
    if (!idEndpoint.ok) {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        idEndpoint.error === 'invalid_port' ? t('rustdesk.rustdeskrelaysetupcoordinato.ae39f3', undefined, '服务器端口必须在 1–65535 之间') :
          t('rustdesk.rustdeskrelaysetupcoordinato.1cee7b', undefined, 'ID 服务器必须是有效的域名/IP 或完整 ws://、wss:// 入口；不支持嵌入账号密码、查询参数或网页锚点'));
      return prepared;
    }
    if (idEndpoint.endpoint.scope !== '') {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        t('rustdesk.rustdeskaddflow.3cfdcd', undefined, 'RustDesk 链路本地 IPv6 尚未完成网卡作用域验证，请先使用全局 IPv6 地址'));
      return prepared;
    }
    const relayInput: string = draft.relayServer === '' ?
      endpointTransportHost(idEndpoint.endpoint) : draft.relayServer;
    const relayEndpoint =
      parseRustDeskTransportEndpoint(relayInput, draft.relayPort);
    if (!relayEndpoint.ok) {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        relayEndpoint.error === 'invalid_port' ? t('rustdesk.rustdeskrelaysetupcoordinato.ae39f3', undefined, '服务器端口必须在 1–65535 之间') :
          t('rustdesk.rustdeskrelaysetupcoordinato.7a2218', undefined, '中继服务器必须是有效的域名/IP 或完整 ws://、wss:// 入口；请向服务商核对独立的中继入口'));
      return prepared;
    }
    if (relayEndpoint.endpoint.scope !== '') {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        t('rustdesk.rustdeskaddflow.3cfdcd', undefined, 'RustDesk 链路本地 IPv6 尚未完成网卡作用域验证，请先使用全局 IPv6 地址'));
      return prepared;
    }
    if (draft.controlPlaneProfile ===
      'official_server_pro_token' &&
      draft.apiServer.trim().length === 0) {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        t('rustdesk.rustdeskrelaysetupcoordinato.f9dbcc', undefined, '选择 Server Pro 时需要填写地址簿 API 地址；也可以在「地址簿」中选择「不使用」后保存'));
      return prepared;
    }
    const key = resolveRustDeskRelayKey(
      draft.key, draft.keyMode, false);
    if (!key.ok) {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId, key.error);
      return prepared;
    }
    const controlPlaneProfile:
      RustDeskControlPlaneProfile =
      rustDeskControlPlaneProfileForKeyMode(
        draft.controlPlaneProfile, key.mode);
    if (controlPlaneProfile === 'direct_ip') {
      prepared.failure = this.validationFailure(
        resolvedAttemptId, relayId,
        t('rustdesk.rustdeskrelaysetupcoordinato.368f72', undefined, 'IP 直连是主机的连接方式，不能保存为中继配置'));
      return prepared;
    }

    const relay = new RustDeskRelayConfig();
    relay.id = relayId;
    relay.idServer = rustDeskTransportHost(idEndpoint);
    relay.idServerPort = idEndpoint.endpoint.port;
    // Keep absence meaningful. A non-empty canonical endpoint (including
    // its port) is an explicit override, including when hbbs/hbbr share a host.
    relay.relayServer = draft.relayServer.trim() === '' ? '' :
      rustDeskTransportAuthority(relayEndpoint);
    relay.relayPort = relayEndpoint.endpoint.port;
    relay.apiServer = draft.apiServer.trim();
    relay.key = key.value;
    relay.keyMode = key.mode;
    relay.controlPlaneProfile = controlPlaneProfile;
    if (isUpdate && existing !== null) {
      relay.userId = existing.userId;
      relay.accounts = existing.accounts;
      relay.apiUsername = existing.apiUsername;
      relay.apiPassword = existing.apiPassword;
      relay.healthStatus = existing.healthStatus;
      relay.healthLatency = existing.healthLatency;
      relay.healthCheckedAt = existing.healthCheckedAt;
      relay.apiLoginStatus = existing.apiLoginStatus;
      relay.syncVersion = existing.syncVersion;
      relay.createdAt = existing.createdAt;
      relay.updatedAt = existing.updatedAt;
    }
    prepared.relay = relay;
    return prepared;
  }

  save(
    draft: RustDeskRelaySetupDraft,
    existing: RustDeskRelayConfig | null = null,
    attemptId: string = ''
  ): RustDeskRelaySaveResult {
    const resolvedAttemptId: string =
      attemptId.trim().length > 0
        ? attemptId : this.nextAttemptId();
    const prepared: RustDeskRelayPreparedSave =
      this.prepare(
        draft, existing, resolvedAttemptId);
    if (prepared.failure !== null) {
      return this.diagnosticResult(prepared.failure);
    }
    const relay: RustDeskRelayConfig =
      prepared.relay as RustDeskRelayConfig;
    const result: RustDeskRelaySaveResult =
      draft.operation === 'update'
        ? this.hosts.updateRelayResult(
          relay, resolvedAttemptId)
        : this.hosts.addRelayResult(
          relay, resolvedAttemptId);
    if (result.ok) {
      void this.hosts.retryRelayCloudSync();
    }
    return this.diagnosticResult(result);
  }

  async saveAsync(
    draft: RustDeskRelaySetupDraft,
    existing: RustDeskRelayConfig | null = null,
    attemptId: string = '',
    onStage:
      ((stage: DataMutationStage) => void) | null = null,
    onCloudState:
      ((state: RustDeskRelayCloudSyncState,
        failureKind: string) => void) | null = null
  ): Promise<RustDeskRelaySaveResult> {
    const resolvedAttemptId: string =
      attemptId.trim().length > 0
        ? attemptId : this.nextAttemptId();
    if (onStage !== null) { onStage('validating'); }
    await new Promise<void>(
      (resolve: () => void): void => {
        setTimeout(resolve, 0);
      });
    const prepared: RustDeskRelayPreparedSave =
      this.prepare(
        draft, existing, resolvedAttemptId);
    if (prepared.failure !== null) {
      if (onStage !== null) {
        onStage(prepared.failure.stage);
      }
      return this.diagnosticResult(prepared.failure);
    }
    const relay: RustDeskRelayConfig =
      prepared.relay as RustDeskRelayConfig;
    const result: RustDeskRelaySaveResult =
      draft.operation === 'update'
        ? await this.hosts.updateRelayResultAsync(
          relay, resolvedAttemptId,
          onStage, onCloudState)
        : await this.hosts.addRelayResultAsync(
          relay, resolvedAttemptId,
          onStage, onCloudState);
    if (onStage !== null) {
      onStage(result.stage);
    }
    return this.diagnosticResult(result);
  }
}
