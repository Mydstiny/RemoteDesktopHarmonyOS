import { RustDeskTerminalBackgroundTaskService } from './rustdeskterminal/RustDeskTerminalBackgroundTaskService';
import { RustDeskTerminalHandoff } from './rustdeskterminal/RustDeskTerminalHandoff';
import { RustDeskTerminalRegistry } from './rustdeskterminal/RustDeskTerminalRegistry';
import { RustDeskTerminalSessionHost } from './rustdeskterminal/RustDeskTerminalSessionHost';
import { RustDeskFileResumeScope } from './RustDeskFileResumeScope';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { ActiveRemoteSessionRegistry } from './ActiveRemoteSessionRegistry';
import { DataCrypto } from './DataCrypto';
import { CryptoAutoLockService } from './CryptoAutoLockService';
import { ExtensionLoader } from './ExtensionLoader';
import { RemoteSessionBackgroundTaskService } from './RemoteSessionBackgroundTaskService';
import { SshTerminalBackgroundTaskService } from './SshTerminalBackgroundTaskService';
import { RemoteSessionLiveViewService } from './RemoteSessionLiveViewService';
import { RemoteSessionPipService } from './RemoteSessionPipService';
import { RustDeskProSyncService } from './RustDeskProSyncService';
import { RustDeskHostAddHandoff } from './RustDeskHostAddHandoff';
import { SshPreflightService } from './SshPreflightService';
import { SshOperationRouteSecretService } from './SshOperationRouteSecretService';
import { VncSessionCredentialHandoff } from './VncSessionCredentialHandoff';
import { RdpSessionCredentialHandoff } from './RdpSessionCredentialHandoff';
import { VncPlaintextDecisionHandoff } from './VncPlaintextDecisionHandoff';
import { MoonlightDataLifecycleBarrier } from './MoonlightDataLifecycleBarrier';
import { RustDeskTunnelSessionHandoff } from './rustdesktunnel/RustDeskTunnelSessionHandoff';
import { RustDeskTunnelHostService } from './rustdesktunnel/RustDeskTunnelHostService';
import { RustDeskAuthDraftStore } from './RustDeskAuthDraftStore';

/**
 * One transition boundary shared by login, logout, account switch and restore.
 * New scope data must not be opened until every old-scope session and plaintext
 * handoff has been drained.
 */
export class SensitiveDataBarrier {
  private static instance: SensitiveDataBarrier;
  private context: common.UIAbilityContext | null = null;
  private cryptoLockListenerBound: boolean = false;
  private lastCryptoClear: number = -1;

  static getInstance(): SensitiveDataBarrier {
    if (!SensitiveDataBarrier.instance) {
      SensitiveDataBarrier.instance = new SensitiveDataBarrier();
    }
    return SensitiveDataBarrier.instance;
  }

  init(context: common.UIAbilityContext): void {
    this.context = context;
    this.ensureCryptoLockListenerBound();
  }

  /** Subscribes once so locking E2EE immediately clears every short-lived credential handoff in memory (P3-2). */
  ensureCryptoLockListenerBound(): void {
    if (this.cryptoLockListenerBound) { return; }
    this.cryptoLockListenerBound = true;
    const crypto: DataCrypto = DataCrypto.getInstance();
    crypto.onStateChange((ready: boolean, configured: boolean): void => {
      if (!ready && configured) { this.clearLockedScope(); }
    });
    CryptoAutoLockService.getInstance().onInteractionSuspended((): void => {
      if (!crypto.isReady() && crypto.isSetupComplete()) { this.clearLockedScope(); }
    });
  }

  private clearLockedScope(): void {
    const generation: number = DataCrypto.getInstance().stateGeneration();
    if (generation === this.lastCryptoClear) { return; }
    this.lastCryptoClear = generation;
    this.clearTransientCredentialHandoffs();
    // RDK-04: a locked app keeps no shell that no page shows (nor its output in memory).
    RustDeskTerminalSessionHost.getInstance().closeDetached();
  }

  /** Synchronously zeroes every short-lived plaintext credential handoff and auth draft (P3-2). */
  clearTransientCredentialHandoffs(): void {
    RdpSessionCredentialHandoff.getInstance().clearAll();
    VncSessionCredentialHandoff.getInstance().clearAll();
    VncPlaintextDecisionHandoff.getInstance().clearAll();
    const rustDeskTunnelHandoff: RustDeskTunnelSessionHandoff = RustDeskTunnelSessionHandoff.getInstance();
    rustDeskTunnelHandoff.clearAll();
    RustDeskTerminalHandoff.getInstance().clearAll();
    RustDeskHostAddHandoff.getInstance().clearAll();
    SshOperationRouteSecretService.getInstance().clearAll();
    RustDeskAuthDraftStore.getInstance().clearAll();
    RustDeskTunnelHostService.getInstance().clearFormSecrets();
  }

  async drain(reason: string, previousScope?: string, nextScope?: string): Promise<boolean> {
    RustDeskTunnelHostService.getInstance().clearFormSecrets();
    // Invalidate the ArkTS handoff before the first await. Native route probes
    // may already own a synchronous copy, so cancel and drain those workers
    // before the account/store scope is allowed to change.
    RdpSessionCredentialHandoff.getInstance().clearAll();
    RustDeskTunnelSessionHandoff.getInstance().clearAll();
    RustDeskTerminalHandoff.getInstance().clearAll();
    // Native terminals close at once: the shell and what runs in it end, and the next account sees nothing. (Waiting for
    // them comes after the synchronous hooks, below.)
    // RDK-04: terminals kept for pages that went away, and their history, go too.
    RustDeskTerminalSessionHost.getInstance().closeAll();
    RustDeskTerminalRegistry.getInstance().closeAll();
    // RDK-03: interrupted RustDesk transfers of the old account cannot be continued by the next one.
    RustDeskFileResumeScope.clear();
    if (!(await ExtensionLoader.getInstance()
      .prepareRdpPreflightScopeTransition(10000))) {
      hilog.error(0x0001, 'AccountSession',
        'RDP preflight operations did not reach a terminal state');
      return false;
    }
    if (this.context === null) {
      hilog.error(0x0001, 'AccountSession',
        'sensitive data barrier has no UIAbilityContext');
      return false;
    }
    let pipStopped: boolean = false;
    for (let attempt: number = 0; attempt < 2 && !pipStopped; attempt++) {
      try {
        pipStopped = await RemoteSessionPipService.getInstance().stop();
      } catch (err) {
        hilog.warn(0x0001, 'AccountSession',
          'PIP drain failed: ' + JSON.stringify(err));
      }
    }
    if (!pipStopped) {
      hilog.error(0x0001, 'AccountSession',
        'PIP did not reach a terminal state; account transition blocked');
      return false;
    }
    await RemoteSessionLiveViewService.getInstance().stop(this.context);
    await SshTerminalBackgroundTaskService.getInstance().stopAllSessionTasks();
    await RustDeskTerminalBackgroundTaskService.getInstance().stopAllSessionTasks();
    await RemoteSessionBackgroundTaskService.getInstance().stopAllSessionTasks();
    if (!(await RustDeskTerminalRegistry.getInstance().drain(8000))) {
      hilog.error(0x0001, 'AccountSession', 'RustDesk terminals did not reach a terminal state');
      return false;
    }
    try {
      ExtensionLoader.getInstance().disconnectAll();
    } catch (err) {
      hilog.warn(0x0001, 'AccountSession', 'native session drain failed: ' + JSON.stringify(err));
      return false;
    }
    const nativeStopped: boolean =
      await ExtensionLoader.getInstance().waitForPendingTeardown(10000);
    if (!nativeStopped) {
      hilog.error(0x0001, 'AccountSession',
        'native teardown did not reach a terminal state; account transition blocked');
      return false;
    }
    if (!(await RustDeskProSyncService.getInstance()
      .prepareScopeTransition(10000))) {
      hilog.error(0x0001, 'AccountSession',
        'RustDesk Pro operations did not reach a terminal state');
      return false;
    }
    if (!(await MoonlightDataLifecycleBarrier.getInstance()
      .drain(reason, 10000))) {
      hilog.error(0x0001, 'AccountSession',
        'Moonlight operations did not reach a terminal state');
      return false;
    }
    ActiveRemoteSessionRegistry.getInstance().clear(reason);
    RustDeskHostAddHandoff.getInstance().clearAll();
    VncSessionCredentialHandoff.getInstance().clearAll();
    VncPlaintextDecisionHandoff.getInstance().clearAll();
    SshPreflightService.getInstance().clearAll();
    SshOperationRouteSecretService.getInstance().clearAll();
    RustDeskAuthDraftStore.getInstance().clearAll();
    if (!(await DataCrypto.getInstance().prepareScopeTransition(10000))) {
      hilog.error(0x0001, 'AccountSession',
        'crypto tasks did not reach a terminal state; account transition blocked');
      return false;
    }
    return true;
  }
}
