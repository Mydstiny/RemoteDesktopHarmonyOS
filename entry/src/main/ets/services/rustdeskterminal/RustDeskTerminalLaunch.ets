import { util } from '@kit.ArkTS';
import { RemoteHost } from '../../model/RemoteHost';
import { RustDeskRelayConfig } from '../../model/RustDeskRelayConfig';
import { AccountScopeToken, AccountSessionLease, accountSessionLeaseEquals } from '../AccountScopePolicy';
import { AccountSessionCoordinator } from '../AccountSessionCoordinator';
import { CloudStore } from '../CloudStore';
import { HostSyncService } from '../HostSyncService';
import { RemoteSessionTransitionGate } from '../RemoteSessionTransitionGate';
import { RustDeskTerminalHandoff } from './RustDeskTerminalHandoff';

export const RUSTDESK_TERMINAL_LAUNCH_PARAM: string = 'rustDeskTerminalLaunch';
const TERMINAL_LAUNCH_TTL_MS: number = 60000;

/** The route a RustDesk host connects through; unchanged so remembered launch identities stay stable. */
function rustDeskTerminalRouteKey(host: RemoteHost, extraRoute: string): string {
  return JSON.stringify([host.userId, host.host, String(host.port), host.customHostname, host.username,
    host.sshProxyType, host.proxyHost, String(host.proxyPort), host.proxyUsername, host.sshKeyId,
    host.rustdeskRelayId, host.rustdeskAccountId, String(host.rustdeskDirectEnabled), host.rustdeskDirectHost,
    String(host.rustdeskDirectPort), host.meshLinkKind, host.meshPeerId, host.meshAddress, host.meshProfileHint,
    host.meshRoutePreference, host.meshTargetMode, host.meshSubnetCidr, host.hmlinkPeerId, host.hmlinkAddresses,
    host.hmlinkPinnedAddress, host.hmlinkRouteMode, extraRoute]);
}

/** The metadata needed to recognize the selected device, independent of secret hydration after unlock. */
export function rustDeskTerminalConfigurationVersion(host: RemoteHost, relay: RustDeskRelayConfig | undefined,
  credentialVersion: number): string {
  const relayVersion: string = relay === undefined ? '' : JSON.stringify([relay.id, relay.idServer,
    relay.idServerPort, relay.relayServer, relay.relayPort, relay.keyMode, relay.controlPlaneProfile,
    relay.apiServer, relay.syncVersion, relay.updatedAt]);
  return JSON.stringify([rustDeskTerminalRouteKey(host, relayVersion), host.createdAt, host.syncVersion,
    host.locked, host.lockType, host.rustdeskAuthMode, host.rustdeskPasswordMode, host.rustdeskProAccountId,
    host.passwordConfigured || host.password.length > 0, credentialVersion]);
}

function configurationVersion(host: RemoteHost, hosts: HostSyncService): string {
  const relay: RustDeskRelayConfig | undefined = host.rustdeskRelayId === '' ? undefined :
    hosts.getAllRelays().find((item: RustDeskRelayConfig): boolean => item.id === host.rustdeskRelayId);
  return rustDeskTerminalConfigurationVersion(host, relay, hosts.rustDeskTerminalCredentialVersion(host.id));
}

function accountCurrent(lease: AccountSessionLease): boolean {
  const scope: AccountScopeToken = AccountSessionCoordinator.getInstance().currentScope();
  return scope.ownerScopeId.trim() === lease.ownerScopeId && scope.generation === lease.generation &&
    CloudStore.getInstance().isLeaseCurrent(lease) && RemoteSessionTransitionGate.getInstance().newSessionAllowed();
}

/** A remembered authorization target, carrying no connection secrets. */
export class RustDeskTerminalLaunchTarget {
  readonly hostId: string;
  readonly lease: AccountSessionLease;
  private readonly version: string;
  private readonly barrierCurrent: () => boolean;

  constructor(hostId: string, lease: AccountSessionLease, version: string, barrierCurrent: () => boolean) {
    this.hostId = hostId;
    this.lease = lease;
    this.version = version;
    this.barrierCurrent = barrierCurrent;
  }

  ownerCurrent(): boolean { return accountCurrent(this.lease); }

  currentHost(): RemoteHost | null {
    if (!this.barrierCurrent() || !this.ownerCurrent()) { return null; }
    const hosts = HostSyncService.getInstance();
    const host = hosts.getHost(this.hostId);
    return host !== undefined && host.protocol === 'rustdesk' && host.userId === this.lease.ownerScopeId &&
      configurationVersion(host, hosts) === this.version ? host : null;
  }

  matches(other: RustDeskTerminalLaunchTarget): boolean {
    return this.hostId === other.hostId && this.version === other.version &&
      accountSessionLeaseEquals(this.lease, other.lease);
  }
}

export function captureRustDeskTerminalTarget(hostId: string, selected?: RemoteHost): RustDeskTerminalLaunchTarget | null {
  const lease: AccountSessionLease | null = CloudStore.getInstance().currentAccountLease();
  if (lease === null || hostId === '' || !accountCurrent(lease)) { return null; }
  if (selected !== undefined && (selected.id !== hostId || selected.userId !== lease.ownerScopeId ||
    selected.protocol !== 'rustdesk')) { return null; }
  const hosts = HostSyncService.getInstance();
  const host: RemoteHost | undefined = hosts.getHost(hostId);
  if (host === undefined || host.protocol !== 'rustdesk' || host.userId !== lease.ownerScopeId) { return null; }
  const version = configurationVersion(host, hosts);
  if (selected !== undefined && configurationVersion(selected, hosts) !== version) { return null; }
  return new RustDeskTerminalLaunchTarget(hostId, lease, version,
    RustDeskTerminalHandoff.getInstance().captureBarrier());
}

export function rustDeskTerminalLaunchId(params: Record<string, Object>): string {
  const value = params[RUSTDESK_TERMINAL_LAUNCH_PARAM];
  return typeof value === 'string' ? value : '';
}

interface RustDeskTerminalLaunchTicket {
  target: RustDeskTerminalLaunchTarget;
  issuedAt: number;
}

/** Only an opaque, single-use identifier travels in router parameters. */
export class RustDeskTerminalLaunchService {
  private static instance: RustDeskTerminalLaunchService = new RustDeskTerminalLaunchService();
  private tickets: Map<string, RustDeskTerminalLaunchTicket> = new Map();

  static getInstance(): RustDeskTerminalLaunchService { return RustDeskTerminalLaunchService.instance; }

  issue(target: RustDeskTerminalLaunchTarget, now: number = Date.now()): string {
    this.prune(now);
    if (target.currentHost() === null) { return ''; }
    let id = util.generateRandomUUID(true);
    while (this.tickets.has(id)) { id = util.generateRandomUUID(true); }
    this.tickets.set(id, { target: target, issuedAt: now });
    return id;
  }

  take(id: string, hostId: string, now: number = Date.now()): RustDeskTerminalLaunchTarget | null {
    const ticket = this.tickets.get(id);
    this.tickets.delete(id);
    this.prune(now);
    if (ticket === undefined || ticket.target.hostId !== hostId ||
      now < ticket.issuedAt || now - ticket.issuedAt > TERMINAL_LAUNCH_TTL_MS || ticket.target.currentHost() === null) {
      return null;
    }
    return ticket.target;
  }

  discard(id: string): void { this.tickets.delete(id); }

  private prune(now: number): void {
    this.tickets.forEach((ticket: RustDeskTerminalLaunchTicket, id: string): void => {
      if (now < ticket.issuedAt || now - ticket.issuedAt > TERMINAL_LAUNCH_TTL_MS) { this.tickets.delete(id); }
    });
  }
}
