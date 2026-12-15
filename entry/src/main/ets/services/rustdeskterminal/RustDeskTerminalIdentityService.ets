import { AccountSessionCoordinator } from '../AccountSessionCoordinator';
import { CloudStore } from '../CloudStore';
import { HostSyncService } from '../HostSyncService';
import { RemoteHost } from '../../model/RemoteHost';
import { RustDeskTunnelLinkService } from '../rustdesktunnel/RustDeskTunnelHostService';
import { RustDeskTunnelLinkedDevice } from '../rustdesktunnel/RustDeskTunnelHostPolicy';
import {
  RustDeskTerminalDeviceKey,
  rustDeskTerminalDeviceKey,
  rustDeskTerminalFingerprint
} from './RustDeskTerminalPolicy';
import { RustDeskTerminalPinRead, RustDeskTerminalPinWrite } from './RustDeskTerminalPinStore';
import { RustDeskTerminalRegistry } from './RustDeskTerminalRegistry';
import { t } from '../i18n/I18nService';

/** What the host details show under "终端设备身份". */
export class RustDeskTerminalIdentitySummary {
  /** 'none' nothing recorded yet, 'pinned' a key is recorded, 'unavailable' the record could not be read. */
  status: string = 'unavailable';
  /** The recorded key as 16 groups of four hex digits ('' unless pinned). */
  fingerprint: string = '';
  pinnedAt: number = 0;
}

/**
 * The management side of the terminal's device identity records (plan 4.7): read them for a RustDesk host, reset one,
 * and drop a record when the last host that used the device is deleted. The records are the current account's only.
 */
export class RustDeskTerminalIdentityService {
  private static instance: RustDeskTerminalIdentityService | null = null;

  static getInstance(): RustDeskTerminalIdentityService {
    if (RustDeskTerminalIdentityService.instance === null) {
      RustDeskTerminalIdentityService.instance = new RustDeskTerminalIdentityService();
    }
    return RustDeskTerminalIdentityService.instance;
  }

  private ownerId(): string {
    return AccountSessionCoordinator.getInstance().currentScope().ownerScopeId.trim();
  }

  private deviceOf(hostId: string): RustDeskTunnelLinkedDevice | null {
    const owner: string = this.ownerId();
    return owner === '' ? null : new RustDeskTunnelLinkService().resolve(owner, hostId);
  }

  /** The record key of a RustDesk host's device; `null` for a direct host (the terminal refuses it) or no device. */
  keyOfHost(hostId: string): RustDeskTerminalDeviceKey | null {
    const device: RustDeskTunnelLinkedDevice | null = this.deviceOf(hostId);
    return device === null ? null : rustDeskTerminalDeviceKey(device);
  }

  read(key: RustDeskTerminalDeviceKey): RustDeskTerminalPinRead {
    return CloudStore.getInstance().readRustDeskTerminalPin(key.source, key.peerId);
  }

  summary(hostId: string): RustDeskTerminalIdentitySummary {
    const result: RustDeskTerminalIdentitySummary = new RustDeskTerminalIdentitySummary();
    const key: RustDeskTerminalDeviceKey | null = this.keyOfHost(hostId);
    if (key === null) { return result; }
    const pin: RustDeskTerminalPinRead = this.read(key);
    result.status = pin.status;
    result.fingerprint = pin.status === 'pinned' ? rustDeskTerminalFingerprint(pin.key) : '';
    result.pinnedAt = pin.pinnedAt;
    return result;
  }

  /** The reset: the terminals of that device close first (RN05), then the record goes. */
  reset(hostId: string): RustDeskTerminalPinWrite {
    const key: RustDeskTerminalDeviceKey | null = this.keyOfHost(hostId);
    if (key === null) { return { ok: false, code: 'invalid', message: t('rustdesk.rustdeskterminalidentityserv.c07b00', undefined, '设备身份无效') }; }
    RustDeskTerminalRegistry.getInstance().closeDevice(key.source + '|' + key.peerId);
    return CloudStore.getInstance().resetRustDeskTerminalPin(key.source, key.peerId);
  }

  /**
   * A RustDesk host was deleted. Its record goes when no other RustDesk host of the account uses the same device.
   * `key` was captured with keyOfHost before the deletion (afterwards the host no longer resolves).
   */
  forgetIfUnused(key: RustDeskTerminalDeviceKey | null, deletedHostIds: string[]): void {
    if (key === null) { return; }
    const others: RemoteHost[] = HostSyncService.getInstance().getAllHosts().filter((host: RemoteHost): boolean =>
      host.protocol === 'rustdesk' && deletedHostIds.indexOf(host.id) < 0);
    for (let i = 0; i < others.length; i++) {
      const otherKey: RustDeskTerminalDeviceKey | null = this.keyOfHost(others[i].id);
      if (otherKey !== null && otherKey.source === key.source && otherKey.peerId === key.peerId) { return; }
    }
    RustDeskTerminalRegistry.getInstance().closeDevice(key.source + '|' + key.peerId);
    CloudStore.getInstance().resetRustDeskTerminalPin(key.source, key.peerId);
  }
}
