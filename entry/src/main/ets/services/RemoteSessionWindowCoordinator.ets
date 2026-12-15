/**
 * Process-local ownership boundary for independent remote-session windows.
 *
 * Secrets and one-shot trust handoffs stay in memory. The system Want only
 * receives the opaque window id, preventing credentials from entering mission
 * metadata, logs, or system persistence.
 */
import { guardSessionWindowFocus } from './SessionWindowFocusGuard';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { ExtensionLoader, NativeDisconnectIdentity, NativeDisconnectSubmission } from './ExtensionLoader';
import { nativeDisconnectStateIsSuccessful } from './RemoteSessionTerminationPolicy';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { RemoteSessionTransitionGate } from './RemoteSessionTransitionGate';
import {
  ActiveRemoteSessionRecord,
  ActiveRemoteSessionRegistry,
  ActiveRemoteSessionRestoreAdoption,
  ActiveRemoteSessionTermination
} from './ActiveRemoteSessionRegistry';
import { SshTerminalTabStore } from './SshTerminalTabStore';
import { SshTerminalTranscriptStore } from './SshTerminalTranscriptStore';
import { TerminalCoreRegistry } from './TerminalCoreRegistry';
import { SshSessionStore } from './SshSessionStore';
import {
  SshSessionHandle,
  SshSessionLifecycleState
} from './SshSessionStore';
import { SshNativeFacade } from './SshNativeFacade';
import {
  SshForwardingController,
  SshForwardingNativePort
} from './SshForwardingController';
import {
  SshForwardingConfig,
  SshForwardingSnapshotsResult
} from '../types/rdpnapi';
import { RemoteProtocol } from './RemoteSessionState';
import {
  RemoteSessionWindowRequest,
  remoteSessionWindowPage,
  remoteSessionWindowRequestIsValid
} from './RemoteSessionWindowPolicy';
import { RemoteSessionWindowFrameController } from './RemoteSessionWindowFrameController';
import { SessionWindowChromeMode, sessionWindowDecor } from './SessionWindowChromeMode';
import { RemoteSessionWindowReadinessBarrier } from './RemoteSessionWindowReadiness';
import { RustDeskTerminalLaunchTarget } from './rustdeskterminal/RustDeskTerminalLaunch';

export type RemoteSessionWindowState =
  'pending' | 'active' | 'page_ready' | 'content_ready' | 'closing';

export interface RemoteSessionWindowNativeCloser {
  close: () => boolean;
  release: () => void;
}

/** Structural contract shared by the legacy singleton and a window-local registry. */
export interface RemoteSessionRecordRegistry {
  bindScope(ownerScopeId: string, accountGeneration: number): void;
  setActive(record: ActiveRemoteSessionRecord,
    adoption?: ActiveRemoteSessionRestoreAdoption | null): boolean;
  reserveActive(record: ActiveRemoteSessionRecord): boolean;
  promoteReserved(ownerScopeId: string, accountGeneration: number, reservationSessionId: number,
    next: ActiveRemoteSessionRecord): boolean;
  rotateMoonlightToReconnectReservation(ownerScopeId: string, accountGeneration: number,
    currentSessionId: number, reservationSessionId: number, hostId: string): boolean;
  getActive(): ActiveRemoteSessionRecord | null;
  hasRestorePending(ownerScopeId: string, accountGeneration: number,
    hostId: string, sessionId: number): boolean;
  beginRestoreAdoption(record: ActiveRemoteSessionRecord):
    ActiveRemoteSessionRestoreAdoption | null;
  isRestoreAdoptionCurrent(adoption: ActiveRemoteSessionRestoreAdoption | null): boolean;
  isRestoreOwnerCurrent(adoption: ActiveRemoteSessionRestoreAdoption | null): boolean;
  completeRestoreAdoption(adoption: ActiveRemoteSessionRestoreAdoption | null): boolean;
  beginTermination(record: ActiveRemoteSessionRecord,
    adoption: ActiveRemoteSessionRestoreAdoption | null):
    ActiveRemoteSessionTermination | null;
  isTerminationCurrent(termination: ActiveRemoteSessionTermination | null): boolean;
  completeTermination(termination: ActiveRemoteSessionTermination | null): boolean;
  /** Ends a failed teardown's claim on the slot so the next connect is not fenced. */
  releaseFailedTermination(termination: ActiveRemoteSessionTermination | null, reason: string): boolean;
  /** Drops a restore adoption that its page abandoned before it attached. */
  abandonRestoreAdoption(adoption: ActiveRemoteSessionRestoreAdoption | null): boolean;
  markRenderDetached(adoption?: ActiveRemoteSessionRestoreAdoption | null): boolean;
  markRenderAttached(surfaceId: string,
    adoption?: ActiveRemoteSessionRestoreAdoption | null): boolean;
  markRestoreNeeded(value: boolean,
    adoption?: ActiveRemoteSessionRestoreAdoption | null): boolean;
  clear(reason: string): void;
  clearIfMatches(ownerScopeId: string, accountGeneration: number, sessionId: number,
    protocol: RemoteProtocol,
    adoption?: ActiveRemoteSessionRestoreAdoption | null): boolean;
}

class WindowRemoteSessionRecordRegistry implements RemoteSessionRecordRegistry {
  private ownerScopeId: string = '';
  private accountGeneration: number = 0;
  private active: ActiveRemoteSessionRecord | null = null;
  private restoreAdoptionEpoch: number = 0;
  private restoreAdoption: ActiveRemoteSessionRestoreAdoption | null = null;
  private terminationEpoch: number = 0;
  private termination: ActiveRemoteSessionTermination | null = null;

  bindScope(ownerScopeId: string, accountGeneration: number): void {
    const nextOwner: string = ownerScopeId.trim();
    const nextGeneration: number = Math.max(0, Math.floor(accountGeneration));
    if (this.ownerScopeId !== nextOwner || this.accountGeneration !== nextGeneration) {
      this.active = null;
      this.restoreAdoption = null;
      this.termination = null;
    }
    this.ownerScopeId = nextOwner;
    this.accountGeneration = nextGeneration;
  }

  setActive(record: ActiveRemoteSessionRecord,
    adoption: ActiveRemoteSessionRestoreAdoption | null = null): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(adoption)) { return false; }
    if (record.ownerScopeId.trim() === '' || record.accountGeneration <= 0 || record.sessionId <= 0 ||
      record.ownerScopeId !== this.ownerScopeId || record.accountGeneration !== this.accountGeneration) {
      return false;
    }
    if (this.active !== null && (this.active.sessionId !== record.sessionId ||
      this.active.protocol !== record.protocol)) {
      return false;
    }
    const now: number = Date.now();
    this.active = this.cloneRecord(record, now);
    return true;
  }

  reserveActive(record: ActiveRemoteSessionRecord): boolean {
    return this.active === null && this.setActive(record);
  }

  promoteReserved(ownerScopeId: string, accountGeneration: number, reservationSessionId: number,
    next: ActiveRemoteSessionRecord): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(null)) { return false; }
    if (this.active === null || this.active.ownerScopeId !== ownerScopeId ||
      this.active.accountGeneration !== accountGeneration ||
      this.active.sessionId !== reservationSessionId) {
      return false;
    }
    this.active = this.cloneRecord(next, Date.now());
    return true;
  }

  rotateMoonlightToReconnectReservation(ownerScopeId: string, accountGeneration: number,
    currentSessionId: number, reservationSessionId: number, hostId: string): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(null)) { return false; }
    if (this.active === null || this.active.ownerScopeId !== ownerScopeId ||
      this.active.accountGeneration !== accountGeneration || this.active.sessionId !== currentSessionId ||
      reservationSessionId <= 0 || this.active.hostId !== hostId) {
      return false;
    }
    this.active.sessionId = reservationSessionId;
    this.active.protocolConnected = false;
    this.active.renderAttached = false;
    this.active.restoreNeeded = true;
    this.active.latestSurfaceId = '';
    this.active.updatedAtMs = Date.now();
    return true;
  }

  getActive(): ActiveRemoteSessionRecord | null {
    return this.active === null ? null : this.cloneRecord(this.active, this.active.updatedAtMs);
  }

  hasRestorePending(ownerScopeId: string, accountGeneration: number,
    hostId: string, sessionId: number): boolean {
    const active: ActiveRemoteSessionRecord | null = this.active;
    return active !== null && active.ownerScopeId === ownerScopeId &&
      active.accountGeneration === accountGeneration && active.hostId === hostId &&
      active.sessionId === sessionId && active.protocolConnected && active.restoreNeeded;
  }

  beginRestoreAdoption(
    record: ActiveRemoteSessionRecord
  ): ActiveRemoteSessionRestoreAdoption | null {
    const active: ActiveRemoteSessionRecord | null = this.active;
    if (this.termination !== null || active === null ||
        !active.protocolConnected || !active.restoreNeeded ||
        active.ownerScopeId !== record.ownerScopeId ||
        active.accountGeneration !== record.accountGeneration ||
        active.sessionId !== record.sessionId || active.hostId !== record.hostId ||
        active.protocol !== record.protocol ||
        this.restoreAdoptionEpoch >= Number.MAX_SAFE_INTEGER) {
      return null;
    }
    this.restoreAdoptionEpoch += 1;
    const adoption: ActiveRemoteSessionRestoreAdoption = {
      ownerScopeId: active.ownerScopeId,
      accountGeneration: active.accountGeneration,
      sessionId: active.sessionId,
      hostId: active.hostId,
      protocol: active.protocol,
      epoch: this.restoreAdoptionEpoch
    };
    this.restoreAdoption = this.cloneAdoption(adoption);
    return this.cloneAdoption(adoption);
  }

  isRestoreAdoptionCurrent(
    adoption: ActiveRemoteSessionRestoreAdoption | null
  ): boolean {
    const active: ActiveRemoteSessionRecord | null = this.active;
    const current: ActiveRemoteSessionRestoreAdoption | null = this.restoreAdoption;
    return adoption !== null && current !== null && active !== null &&
      active.protocolConnected &&
      current.ownerScopeId === adoption.ownerScopeId &&
      current.accountGeneration === adoption.accountGeneration &&
      current.sessionId === adoption.sessionId && current.hostId === adoption.hostId &&
      current.protocol === adoption.protocol && current.epoch === adoption.epoch &&
      active.ownerScopeId === adoption.ownerScopeId &&
      active.accountGeneration === adoption.accountGeneration &&
      active.sessionId === adoption.sessionId && active.hostId === adoption.hostId &&
      active.protocol === adoption.protocol;
  }

  isRestoreOwnerCurrent(
    adoption: ActiveRemoteSessionRestoreAdoption | null
  ): boolean {
    return this.termination === null && this.active !== null &&
      this.active.protocolConnected && this.restoreOwnerAllows(adoption);
  }

  completeRestoreAdoption(
    adoption: ActiveRemoteSessionRestoreAdoption | null
  ): boolean {
    const current: ActiveRemoteSessionRestoreAdoption | null = this.restoreAdoption;
    const active: ActiveRemoteSessionRecord | null = this.active;
    if (adoption === null || current === null || active === null ||
        current.epoch !== adoption.epoch ||
        current.ownerScopeId !== adoption.ownerScopeId ||
        current.accountGeneration !== adoption.accountGeneration ||
        current.sessionId !== adoption.sessionId || current.hostId !== adoption.hostId ||
        current.protocol !== adoption.protocol ||
        active.ownerScopeId !== adoption.ownerScopeId ||
        active.accountGeneration !== adoption.accountGeneration ||
        active.sessionId !== adoption.sessionId || active.hostId !== adoption.hostId ||
        active.protocol !== adoption.protocol) {
      return false;
    }
    // Keep the successful adopter as the process-local session owner until an
    // exact termination or a newer page reconstruction supersedes it.
    return true;
  }

  beginTermination(record: ActiveRemoteSessionRecord,
    adoption: ActiveRemoteSessionRestoreAdoption | null):
    ActiveRemoteSessionTermination | null {
    const active: ActiveRemoteSessionRecord | null = this.active;
    if (this.termination !== null || active === null ||
        active.ownerScopeId !== record.ownerScopeId ||
        active.accountGeneration !== record.accountGeneration ||
        active.sessionId !== record.sessionId || active.hostId !== record.hostId ||
        active.protocol !== record.protocol ||
        this.terminationEpoch >= Number.MAX_SAFE_INTEGER) {
      return null;
    }
    if (this.restoreAdoption === null) {
      if (adoption !== null) { return null; }
    } else if (!this.adoptionEquals(this.restoreAdoption, adoption)) {
      return null;
    }
    this.terminationEpoch += 1;
    const termination: ActiveRemoteSessionTermination = {
      ownerScopeId: active.ownerScopeId,
      accountGeneration: active.accountGeneration,
      sessionId: active.sessionId,
      hostId: active.hostId,
      protocol: active.protocol,
      epoch: this.terminationEpoch
    };
    this.termination = this.cloneTermination(termination);
    this.restoreAdoption = null;
    return this.cloneTermination(termination);
  }

  isTerminationCurrent(
    termination: ActiveRemoteSessionTermination | null
  ): boolean {
    const active: ActiveRemoteSessionRecord | null = this.active;
    const current: ActiveRemoteSessionTermination | null = this.termination;
    return termination !== null && current !== null && active !== null &&
      current.ownerScopeId === termination.ownerScopeId &&
      current.accountGeneration === termination.accountGeneration &&
      current.sessionId === termination.sessionId && current.hostId === termination.hostId &&
      current.protocol === termination.protocol && current.epoch === termination.epoch &&
      active.ownerScopeId === termination.ownerScopeId &&
      active.accountGeneration === termination.accountGeneration &&
      active.sessionId === termination.sessionId && active.hostId === termination.hostId &&
      active.protocol === termination.protocol;
  }

  completeTermination(
    termination: ActiveRemoteSessionTermination | null
  ): boolean {
    if (!this.isTerminationCurrent(termination)) { return false; }
    this.clear('terminated-session-clear');
    return true;
  }

  releaseFailedTermination(termination: ActiveRemoteSessionTermination | null,
    _reason: string): boolean {
    if (!this.isTerminationCurrent(termination)) { return false; }
    this.clear('termination-failed');
    return true;
  }

  abandonRestoreAdoption(adoption: ActiveRemoteSessionRestoreAdoption | null): boolean {
    if (this.restoreAdoption === null || !this.adoptionEquals(this.restoreAdoption, adoption)) {
      return false;
    }
    this.restoreAdoption = null;
    return true;
  }

  markRenderDetached(
    adoption: ActiveRemoteSessionRestoreAdoption | null = null
  ): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(adoption)) { return false; }
    if (this.active === null) { return false; }
    this.active.renderAttached = false;
    this.active.restoreNeeded = true;
    this.active.updatedAtMs = Date.now();
    return true;
  }

  markRenderAttached(surfaceId: string,
    adoption: ActiveRemoteSessionRestoreAdoption | null = null): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(adoption)) { return false; }
    if (this.active === null) { return false; }
    this.active.renderAttached = true;
    this.active.restoreNeeded = false;
    this.active.latestSurfaceId = surfaceId;
    this.active.updatedAtMs = Date.now();
    return true;
  }

  markRestoreNeeded(value: boolean,
    adoption: ActiveRemoteSessionRestoreAdoption | null = null): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(adoption)) { return false; }
    if (this.active === null) { return false; }
    this.active.restoreNeeded = value;
    this.active.updatedAtMs = Date.now();
    return true;
  }

  clear(_reason: string): void {
    this.active = null;
    this.restoreAdoption = null;
    this.termination = null;
  }

  clearIfMatches(ownerScopeId: string, accountGeneration: number, sessionId: number,
    protocol: RemoteProtocol,
    adoption: ActiveRemoteSessionRestoreAdoption | null = null): boolean {
    if (this.termination !== null || !this.restoreOwnerAllows(adoption)) { return false; }
    if (this.active === null || this.active.ownerScopeId !== ownerScopeId ||
      this.active.accountGeneration !== accountGeneration || this.active.sessionId !== sessionId ||
      this.active.protocol !== protocol) {
      return false;
    }
    this.active = null;
    this.restoreAdoption = null;
    this.termination = null;
    return true;
  }

  private cloneAdoption(
    adoption: ActiveRemoteSessionRestoreAdoption
  ): ActiveRemoteSessionRestoreAdoption {
    return {
      ownerScopeId: adoption.ownerScopeId,
      accountGeneration: adoption.accountGeneration,
      sessionId: adoption.sessionId,
      hostId: adoption.hostId,
      protocol: adoption.protocol,
      epoch: adoption.epoch
    };
  }

  private adoptionEquals(left: ActiveRemoteSessionRestoreAdoption,
    right: ActiveRemoteSessionRestoreAdoption | null): boolean {
    return right !== null && left.ownerScopeId === right.ownerScopeId &&
      left.accountGeneration === right.accountGeneration &&
      left.sessionId === right.sessionId && left.hostId === right.hostId &&
      left.protocol === right.protocol && left.epoch === right.epoch;
  }

  private restoreOwnerAllows(
    adoption: ActiveRemoteSessionRestoreAdoption | null
  ): boolean {
    if (this.restoreAdoption === null) { return adoption === null; }
    return this.adoptionEquals(this.restoreAdoption, adoption);
  }

  private cloneTermination(
    termination: ActiveRemoteSessionTermination
  ): ActiveRemoteSessionTermination {
    return {
      ownerScopeId: termination.ownerScopeId,
      accountGeneration: termination.accountGeneration,
      sessionId: termination.sessionId,
      hostId: termination.hostId,
      protocol: termination.protocol,
      epoch: termination.epoch
    };
  }

  private cloneRecord(record: ActiveRemoteSessionRecord, updatedAtMs: number): ActiveRemoteSessionRecord {
    const copy: ActiveRemoteSessionRecord = {
      ownerScopeId: record.ownerScopeId,
      accountGeneration: record.accountGeneration,
      sessionId: record.sessionId,
      hostId: record.hostId,
      protocol: record.protocol,
      hostAddress: record.hostAddress,
      protocolConnected: record.protocolConnected,
      renderAttached: record.renderAttached,
      restoreNeeded: record.restoreNeeded,
      latestSurfaceId: record.latestSurfaceId,
      createdAtMs: record.createdAtMs,
      updatedAtMs
    };
    return copy;
  }
}

class WindowSshForwardingNativePort implements SshForwardingNativePort {
  private readonly facade: SshNativeFacade;

  constructor(facade: SshNativeFacade) { this.facade = facade; }

  accepts(handle: SshSessionHandle): boolean { return this.facade.accepts(handle); }

  forwardingSessionState(handle: SshSessionHandle): SshSessionLifecycleState | '' {
    return this.facade.forwardingSessionState(handle);
  }

  configureSshForwarding(handle: SshSessionHandle, config: SshForwardingConfig): number {
    return this.facade.configureSshForwarding(handle, config);
  }

  removeSshForwarding(handle: SshSessionHandle, id: string): number {
    return this.facade.removeSshForwarding(handle, id);
  }

  startSshForwarding(handle: SshSessionHandle, id: string): number {
    return this.facade.startSshForwarding(handle, id);
  }

  stopSshForwarding(handle: SshSessionHandle, id: string): number {
    return this.facade.stopSshForwarding(handle, id);
  }

  completeSshForwardingStop(handle: SshSessionHandle, id: string): number {
    return this.facade.completeSshForwardingStop(handle, id);
  }

  acquireSshForwardingConnection(handle: SshSessionHandle, id: string): number {
    return this.facade.acquireSshForwardingConnection(handle, id);
  }

  releaseSshForwardingConnection(handle: SshSessionHandle, id: string): number {
    return this.facade.releaseSshForwardingConnection(handle, id);
  }

  getSshForwardingSnapshots(handle: SshSessionHandle): SshForwardingSnapshotsResult {
    return this.facade.getSshForwardingSnapshots(handle);
  }
}

export class RemoteSessionWindowRuntime {
  readonly loader: ExtensionLoader = new ExtensionLoader();
  readonly activeSessionRegistry: RemoteSessionRecordRegistry =
    new WindowRemoteSessionRecordRegistry();
  readonly sshTabStore: SshTerminalTabStore = new SshTerminalTabStore();
  readonly sshTranscriptStore: SshTerminalTranscriptStore = new SshTerminalTranscriptStore();
  readonly terminalCoreRegistry: TerminalCoreRegistry = new TerminalCoreRegistry();
  readonly sshSessionStore: SshSessionStore = new SshSessionStore();
  readonly sshNativeFacade: SshNativeFacade;
  readonly sshForwardingController: SshForwardingController;

  constructor() {
    this.sshNativeFacade = new SshNativeFacade(this.loader, this.sshSessionStore);
    this.sshForwardingController = new SshForwardingController(
      new WindowSshForwardingNativePort(this.sshNativeFacade));
  }

  closeNativeSessions(): void {
    const sshSessionIds: number[] = this.sshTabStore.closeAll();
    for (let index: number = 0; index < sshSessionIds.length; index++) {
      this.loader.disconnectSshSession(sshSessionIds[index]);
    }
    const closing: ActiveRemoteSessionRecord | null = this.activeSessionRegistry.getActive();
    this.loader.disconnect();
    this.activeSessionRegistry.clear('session-window-closed');
    // A session this window closes can never stay registered in the main window's registry (a stale copy there
    // refuses every later connection as "another session is live").
    if (closing !== null) {
      ActiveRemoteSessionRegistry.getInstance().clearIfMatches(closing.ownerScopeId, closing.accountGeneration,
        closing.sessionId, closing.protocol);
    }
  }

  /** Freeze native generations before an asynchronous page retirement can outlive its session. */
  captureNativeCloser(): RemoteSessionWindowNativeCloser {
    const closing = this.activeSessionRegistry.getActive();
    const foreground = this.loader.captureDisconnectIdentity();
    const sessions: NativeDisconnectIdentity[] = [];
    const ids = this.sshTabStore.sessionIds();
    const foregroundId: number = this.loader.getSessionId();
    if (foregroundId > 0 && !ids.includes(foregroundId)) {
      ids.push(foregroundId);
    }
    let unresolved: boolean = false;
    for (const id of ids) {
      const identity = this.loader.captureExplicitDisconnectIdentity(id);
      if (identity !== null) { sessions.push(identity); } else { unresolved = true; }
    }
    const observed: NativeDisconnectIdentity[] = foreground !== null && foreground.sessionId <= 0 ?
      sessions.concat([foreground]) : sessions;
    const observation = this.loader.observeDisconnectSubmissions(observed);
    const submitted: Map<number, NativeDisconnectSubmission> = new Map<number, NativeDisconnectSubmission>();
    const completed: Set<number> = new Set<number>();
    const receiptComplete = (id: number, submission: NativeDisconnectSubmission): boolean => {
      if (!submission.accepted) { return false; }
      submitted.set(id, submission);
      const done: boolean = submission.terminal ? submission.successful :
        nativeDisconnectStateIsSuccessful(this.loader.getDisconnectState(submission.requestId));
      if (done) { completed.add(id); }
      return done;
    };
    const close = (): boolean => {
      let done: boolean = !unresolved;
      for (const identity of sessions) {
        if (completed.has(identity.sessionId)) { continue; }
        const pending: NativeDisconnectSubmission | undefined = submitted.get(identity.sessionId) ?? observation.get(identity) ?? undefined;
        if (pending !== undefined) { if (!receiptComplete(identity.sessionId, pending)) { done = false; } continue; }
        const current = this.loader.captureExplicitDisconnectIdentity(identity.sessionId);
        if (current === null) { done = false; continue; }
        if (current.generation !== identity.generation || current.ownerToken !== identity.ownerToken) {
          // A replacement generation is never ours to disconnect.
          completed.add(identity.sessionId);
          continue;
        }
        let submission: NativeDisconnectSubmission;
        if (this.loader.getSessionId() === identity.sessionId) {
          const exact = this.loader.captureDisconnectIdentity(identity.sessionId);
          if (exact === null) { done = false; continue; }
          submission = this.loader.disconnectWithReceipt(exact);
        } else { submission = this.loader.disconnectSshSessionWithReceipt(identity.sessionId, current); }
        if (!receiptComplete(identity.sessionId, submission)) { done = false; }
      }
      if (foreground !== null && foreground.sessionId <= 0 && !completed.has(0)) {
        const pending: NativeDisconnectSubmission | undefined = submitted.get(0) ?? observation.get(foreground) ?? undefined;
        if (pending !== undefined) { if (!receiptComplete(0, pending)) { done = false; } }
        else if (!this.loader.ownsDisconnectIdentity(foreground)) { completed.add(0); }
        else if (!receiptComplete(0, this.loader.disconnectWithReceipt(foreground))) { done = false; }
      }
      if (!done) { return false; }
      if (closing !== null) {
        const original = sessions.find((identity: NativeDisconnectIdentity): boolean => identity.sessionId === closing.sessionId);
        const current = this.loader.captureExplicitDisconnectIdentity(closing.sessionId);
        if (original === undefined || current === null ||
            (original.generation === current.generation && original.ownerToken === current.ownerToken)) {
          this.activeSessionRegistry.clearIfMatches(closing.ownerScopeId, closing.accountGeneration,
            closing.sessionId, closing.protocol);
          ActiveRemoteSessionRegistry.getInstance().clearIfMatches(closing.ownerScopeId, closing.accountGeneration,
            closing.sessionId, closing.protocol);
        }
      }
      return true;
    };
    return { close, release: (): void => { observation.release(); } };
  }
}

/** A page that never confirms its native disconnect must not hold the window close forever. */
export const REMOTE_SESSION_PAGE_CLOSE_TIMEOUT_MS: number = 8000;

/** Settles when `work` settles or after `timeoutMs`; a timeout resolves to false. */
export function settleWithin(work: Promise<void>, timeoutMs: number): Promise<boolean> {
  return new Promise<boolean>((resolve: (settled: boolean) => void,
    reject: (error: Error) => void): void => {
    const timer: number = setTimeout((): void => { resolve(false); }, timeoutMs);
    work.then((): void => { clearTimeout(timer); resolve(true); },
      (error: Error): void => { clearTimeout(timer); reject(error); });
  });
}

/** Live-session ownership supplied only after an existing auth flow commits. */
export class RemoteSessionWindowNativeHandoff {
  sourceLoader: ExtensionLoader;
  sourceRegistry: ActiveRemoteSessionRegistry;
  activeRecord: ActiveRemoteSessionRecord;

  constructor(sourceLoader: ExtensionLoader, sourceRegistry: ActiveRemoteSessionRegistry,
    activeRecord: ActiveRemoteSessionRecord) {
    this.sourceLoader = sourceLoader;
    this.sourceRegistry = sourceRegistry;
    this.activeRecord = activeRecord;
  }
}

export class AppliedRemoteSessionWindowNativeHandoff extends RemoteSessionWindowNativeHandoff {
  transferred: boolean;

  constructor(sourceLoader: ExtensionLoader, sourceRegistry: ActiveRemoteSessionRegistry,
    activeRecord: ActiveRemoteSessionRecord, transferred: boolean) {
    super(sourceLoader, sourceRegistry, activeRecord);
    this.transferred = transferred;
  }
}

export interface RemoteSessionWindowPageOwner {
  retireForRestore: () => Promise<boolean>;
  close: () => Promise<void>;
  /** The user closes the window with the title-bar ×: the page may ask its question first (window restore). */
  beforeUserClose?: () => Promise<boolean>;
}

export interface RemoteSessionWindowRecord {
  id: string;
  page: string;
  state: RemoteSessionWindowState;
  createdAtMs: number;
  ownerScopeId: string;
  request: RemoteSessionWindowRequest;
  runtime: RemoteSessionWindowRuntime;
  frameController: RemoteSessionWindowFrameController;
  nativeHandoff: AppliedRemoteSessionWindowNativeHandoff | null;
  readinessBarrier: RemoteSessionWindowReadinessBarrier;
  closeTarget: (() => void) | null;
  pageOwner: RemoteSessionWindowPageOwner | null;
  pageOwnerRetired: boolean;
  rustDeskTerminalLaunch?: RustDeskTerminalLaunchTarget;
  closePromise: Promise<void> | null;
  restorePromise: Promise<boolean> | null;
  /** A rejected or unfinished exact native close stays managed after the page/Ability is gone. */
  pendingNativeClose: RemoteSessionWindowNativeCloser | null;
  /** The window's system window id once its stage exists; a notification tap brings it forward by this id. */
  nativeWindowId: number;
  /** Why the launch rolled back before ready; the launcher reports it after the record is gone. */
  rollbackReason: string;
}

export class RemoteSessionWindowCoordinator {
  private static instance: RemoteSessionWindowCoordinator | null = null;
  private records: Map<string, RemoteSessionWindowRecord> =
    new Map<string, RemoteSessionWindowRecord>();
  private launchSequence: number = 0;
  private restoring: Set<string> = new Set<string>();

  static getInstance(): RemoteSessionWindowCoordinator {
    if (RemoteSessionWindowCoordinator.instance === null) {
      RemoteSessionWindowCoordinator.instance = new RemoteSessionWindowCoordinator();
    }
    return RemoteSessionWindowCoordinator.instance;
  }

  reserve(request: RemoteSessionWindowRequest,
    nativeHandoff: RemoteSessionWindowNativeHandoff | null = null): RemoteSessionWindowRecord | null {
    if (!RemoteSessionTransitionGate.getInstance()
      .newSessionAllowed()) { return null; }
    if (!remoteSessionWindowRequestIsValid(request)) { return null; }
    let id: string = util.generateRandomUUID(true);
    while (this.records.has(id)) { id = util.generateRandomUUID(true); }
    const routeParams: Record<string, Object> = {};
    Object.keys(request.routeParams).forEach((key: string): void => {
      routeParams[key] = request.routeParams[key];
    });
    const storedRequest: RemoteSessionWindowRequest = {
      target: request.target,
      protocol: request.protocol,
      hostId: request.hostId.trim(),
      title: request.title.trim(),
      authorizationToken: request.authorizationToken.trim(),
      routeParams
    };
    const ownerScopeId: string = AccountSessionCoordinator.getInstance().currentScope().ownerScopeId.trim();
    const record: RemoteSessionWindowRecord = {
      id,
      page: remoteSessionWindowPage(request.target),
      state: 'pending',
      createdAtMs: Date.now(),
      ownerScopeId,
      request: storedRequest,
      runtime: new RemoteSessionWindowRuntime(),
      frameController: new RemoteSessionWindowFrameController(),
      nativeHandoff: null,
      readinessBarrier: new RemoteSessionWindowReadinessBarrier(),
      closeTarget: null,
      pageOwner: null,
      pageOwnerRetired: false,
      closePromise: null,
      restorePromise: null,
      pendingNativeClose: null,
      nativeWindowId: 0,
      rollbackReason: ''
    };
    if (nativeHandoff !== null && !this.applyNativeHandoff(record, nativeHandoff)) {
      return null;
    }
    this.records.set(id, record);
    this.launchSequence += 1;
    return record;
  }

  activate(id: string): RemoteSessionWindowRecord | null {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing' || record.closeTarget !== null) { return null; }
    if (record.state === 'pending') { record.state = 'active'; }
    return record;
  }

  registerTargetCloser(id: string, closeTarget: () => void): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing' || record.closeTarget !== null) { return false; }
    record.closeTarget = closeTarget;
    return true;
  }

  registerPageOwner(id: string, owner: RemoteSessionWindowPageOwner): boolean {
    const record = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing' ||
        (record.pageOwner !== null && !record.pageOwnerRetired)) { return false; }
    record.pageOwner = owner;
    record.pageOwnerRetired = false;
    return true;
  }

  /** Serialize old-page retirement before mounting a new page on the same runtime. */
  async preparePageRestore(id: string): Promise<boolean> {
    const record = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    const owner = record.pageOwner;
    if (owner === null || record.pageOwnerRetired) { return true; }
    if (record.restorePromise === null) { record.restorePromise = owner.retireForRestore(); }
    const pending = record.restorePromise;
    let retired: boolean = false;
    try { retired = await pending; }
    catch (_error) { retired = false; }
    finally { if (record.restorePromise === pending) { record.restorePromise = null; } }
    if (!retired) { return false; }
    if (this.records.get(record.id) !== record || this.records.get(record.id)?.state === 'closing' || record.pageOwner !== owner) {
      return false;
    }
    // Keep an exact closer across asynchronous router.replaceUrl until the next page claims it.
    record.pageOwnerRetired = true;
    record.request.routeParams['sessionWindowRestored'] = true;
    return true;
  }

  /** Await an already requested rollback without changing its return-to-source semantics. */
  async waitForRollback(id: string): Promise<void> {
    const pending = this.records.get(id.trim())?.closePromise;
    if (pending !== null && pending !== undefined) { await pending; }
  }

  /** Lets the window's page ask before a title-bar close. False keeps the window; an error lets it close. */
  async beforeUserClose(id: string): Promise<boolean> {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    const ask: (() => Promise<boolean>) | undefined = record?.pageOwner?.beforeUserClose;
    if (record === undefined || record.state === 'closing' || ask === undefined) { return true; }
    try { return await ask(); } catch (_error) { return true; }
  }

  async closeAndWait(id: string): Promise<boolean> {
    const record = this.records.get(id.trim());
    if (record === undefined) { return false; }
    this.release(id);
    if (record.closePromise !== null) { await record.closePromise; }
    return this.records.get(id.trim()) !== record;
  }

  registerNativeWindow(id: string, nativeWindowId: number, owner: () => void): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing' || record.closeTarget !== owner) { return false; }
    if (nativeWindowId > 0) { record.nativeWindowId = nativeWindowId; }
    return true;
  }

  /** The system window id of an open session window, or 0. */
  nativeWindowIdFor(id: string): number {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    return record === undefined || record.state === 'closing' ? 0 : record.nativeWindowId;
  }

  markPageReady(id: string): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    if (record.state === 'content_ready') { return true; }
    record.state = 'page_ready';
    // Non-live targets do not transfer an authenticated native session and do
    // not need the source-side two-phase ownership barrier.
    return record.nativeHandoff === null ? this.markContentReady(id) : true;
  }

  markContentReady(id: string): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    if (record.state === 'content_ready') { return true; }
    record.state = 'content_ready';
    // The target page is now the only owner. Drop rollback references to the
    // originating page/runtime so later window closure can only disconnect
    // the target session and can never resurrect the source owner.
    record.nativeHandoff = null;
    record.readinessBarrier.markReady();
    void record.frameController.promoteInteractive();
    return true;
  }

  async waitUntilContentReady(id: string, timeoutMs: number): Promise<boolean> {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    if (record.state === 'content_ready') { return true; }
    return await record.readinessBarrier.wait(timeoutMs);
  }

  isContentReady(id: string): boolean {
    return this.records.get(id.trim())?.state === 'content_ready';
  }

  resolve(id: string): RemoteSessionWindowRecord | null {
    return this.records.get(id.trim()) ?? null;
  }

  /** Direct window entries have no Router params. Read the authorized in-memory record for that exact page. */
  paramsForWindowPage(page: string, routerParams: Object | undefined,
    storage: LocalStorage | undefined): Record<string, Object> {
    const supplied: Record<string, Object> = (routerParams as Record<string, Object>) || {};
    if (storage === undefined || storage.get<boolean>('sessionWindowDirectLoad') !== true) { return supplied; }
    const id: string = storage.get<string>('sessionWindowId')?.trim() ?? '';
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id);
    if (record === undefined || record.state === 'closing') { return {}; }
    if (record.page !== page) { return supplied; }
    const owner: string = AccountSessionCoordinator.getInstance().currentScope().ownerScopeId.trim();
    if (record.ownerScopeId !== owner) { return {}; }
    const params: Record<string, Object> = {};
    Object.keys(record.request.routeParams).forEach((key: string): void => {
      params[key] = record.request.routeParams[key];
    });
    params['sessionWindowId'] = record.id;
    return params;
  }

  rollbackReservation(id: string): boolean {
    const normalized: string = id.trim();
    const record: RemoteSessionWindowRecord | undefined = this.records.get(normalized);
    if (record === undefined) { return false; }
    return this.rollbackBeforeReady(normalized, record, true, 'window-launch-rollback');
  }

  failBeforeReady(id: string, reason: string): boolean {
    const normalized: string = id.trim();
    const record: RemoteSessionWindowRecord | undefined = this.records.get(normalized);
    if (record === undefined) { return false; }
    return this.rollbackBeforeReady(normalized, record, true, reason);
  }

  /** The Ability may rebuild its stage and keep the same authenticated runtime. */
  detachPresentation(id: string, owner: () => void): void {
    const normalized: string = id.trim();
    const record: RemoteSessionWindowRecord | undefined = this.records.get(normalized);
    if (record === undefined || record.state === 'closing' || record.closeTarget !== owner) { return; }
    if (record.state !== 'content_ready') {
      this.rollbackBeforeReady(normalized, record, false, 'presentation-lost-before-ready');
      return;
    }
    record.frameController.detach();
    record.nativeWindowId = 0;
  }

  /** A terminal Ability exit retires only the runtime it still owns. */
  async closeDestroyedPresentation(id: string, owner: () => void): Promise<void> {
    const normalized: string = id.trim();
    const record: RemoteSessionWindowRecord | undefined = this.records.get(normalized);
    if (record === undefined || record.closeTarget !== owner) { return; }
    record.closeTarget = null;
    await this.closeAndWait(normalized);
  }

  /** A surviving process can reopen a lost Ability using its existing runtime. */
  async restoreDetached(context: common.UIAbilityContext, id: string = ''): Promise<void> {
    if (!RemoteSessionTransitionGate.getInstance().newSessionAllowed()) { return; }
    const candidates: Array<RemoteSessionWindowRecord> = Array.from(this.records.values());
    for (const record of candidates) {
      if ((id.length > 0 && record.id !== id) || record.state !== 'content_ready' ||
          record.nativeWindowId > 0 || record.closeTarget !== null || this.restoring.has(record.id)) { continue; }
      this.restoring.add(record.id);
      try {
        await context.startAbility({ bundleName: context.abilityInfo.bundleName,
          moduleName: context.abilityInfo.moduleName, abilityName: 'RemoteSessionAbility',
          parameters: { sessionWindowId: record.id } });
      } catch (_error) {
        // Keep ownership for the next user foreground/notification attempt.
      } finally { this.restoring.delete(record.id); }
    }
  }

  release(id: string): boolean {
    const normalized: string = id.trim();
    const record: RemoteSessionWindowRecord | undefined = this.records.get(normalized);
    if (record === undefined) { return false; }
    if (record.state === 'closing') {
      if (record.pendingNativeClose === null || record.pendingNativeClose === undefined || record.closePromise !== null) {
        return false;
      }
      record.closePromise = this.drainNativeClose(record).finally((): void => { record.closePromise = null; });
      return true;
    }
    if (record.state !== 'content_ready') {
      return this.rollbackBeforeReady(
        normalized, record, false, 'target-released-before-ready');
    }
    record.state = 'closing';
    record.readinessBarrier.fail();
    record.frameController.detach();
    record.pendingNativeClose = record.runtime.captureNativeCloser();
    const owner = record.pageOwner;
    if (owner === null) {
      record.closePromise = this.drainNativeClose(record).finally((): void => { record.closePromise = null; });
    } else {
      // close() sets page fences synchronously, before ArkUI can deliver disappear.
      const closePage = async (): Promise<void> => {
        if (record.restorePromise !== null) {
          const restoring: Promise<void> = record.restorePromise.then((): void => {}, (): void => {});
          if (!await settleWithin(restoring, REMOTE_SESSION_PAGE_CLOSE_TIMEOUT_MS)) {
            hilog.warn(0x0014, 'SessionWindow', 'page restore did not settle before close');
          }
        }
        const settled: boolean = await settleWithin(owner.close(), REMOTE_SESSION_PAGE_CLOSE_TIMEOUT_MS);
        if (!settled) {
          hilog.warn(0x0014, 'SessionWindow', 'page close timed out; closing native sessions directly');
        }
      };
      // Whatever the page does (hangs, throws), keep its captured native owner
      // managed until an exact receipt confirms successful teardown.
      record.closePromise = closePage().catch((error: Error): void => {
        hilog.warn(0x0014, 'SessionWindow', 'page close failed: ' + (error?.message ?? 'unknown'));
      }).then(async (): Promise<void> => {
        if (this.records.get(normalized) !== record) { record.pendingNativeClose?.release(); return; }
        record.pageOwner = null;
        await this.drainNativeClose(record);
      }).finally((): void => { record.closePromise = null; });
    }
    return true;
  }

  hasOpenOrPendingWindows(): boolean { return this.records.size > 0; }

  /**
   * Main-window lifecycle must not tear down a background task owned by an
   * independent session Ability.  Keep the query protocol-scoped so bringing
   * the host list foreground does not accidentally preserve an unrelated SSH
   * task merely because an RDP/VNC/RustDesk window is still open.
   */
  hasOpenOrPendingWindowForProtocol(protocol: string): boolean {
    const normalized: string = protocol.trim();
    if (normalized.length === 0) { return false; }
    let found: boolean = false;
    this.records.forEach((record: RemoteSessionWindowRecord): void => {
      if (record.request.protocol === normalized) { found = true; }
    });
    return found;
  }

  /**
   * Find an already-open (non-closing) independent window for the same protocol
   * and host within the current account scope so PC reconnects focus the live
   * window instead of spawning a duplicate RemoteSessionAbility.
   */
  findOpenWindowIdForHost(protocol: string, hostId: string, ownerScopeId: string = ''): string {
    const normalizedProtocol: string = protocol.trim();
    const normalizedHostId: string = hostId.trim();
    const normalizedOwner: string = ownerScopeId.trim();
    if (normalizedProtocol.length === 0 || normalizedHostId.length === 0) { return ''; }
    let matchedId: string = '';
    this.records.forEach((record: RemoteSessionWindowRecord): void => {
      if (matchedId.length > 0 || record.state === 'closing') { return; }
      if (record.request.protocol !== normalizedProtocol ||
        record.request.hostId !== normalizedHostId) {
        return;
      }
      if (normalizedOwner.length > 0) {
        const recordOwner: string = record.ownerScopeId.trim();
        if (recordOwner !== normalizedOwner) { return; }
        const routeOwner: string =
          ((record.request.routeParams['rdpCredentialOwnerScopeId'] as string) ||
            (record.request.routeParams['ownerScopeId'] as string) || '').trim();
        if (routeOwner.length > 0 && routeOwner !== normalizedOwner) { return; }
        const active: ActiveRemoteSessionRecord | null = record.runtime.activeSessionRegistry.getActive();
        if (active !== null && active.ownerScopeId.trim().length > 0 &&
          active.ownerScopeId.trim() !== normalizedOwner) {
          return;
        }
      }
      matchedId = record.id;
    });
    return matchedId;
  }

  /**
   * True while an independent session window has been reserved or activated
   * before its window stage has finished creating and registering with
   * AppWindowSwitchService. Callers must not spawn a second window during this
   * startup window.
   */
  isWindowPending(id: string): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    return record.state === 'pending' || (record.state === 'active' && record.nativeWindowId <= 0);
  }

  activeWindowCount(): number { return this.records.size; }

  nextPlacementSequence(): number { return this.launchSequence; }

  async toggleFullscreen(id: string): Promise<boolean> {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    return await record.frameController.toggle();
  }

  /** See RemoteSessionWindowFrameController.applyDecorTheme. */
  applyDecorTheme(id: string): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record !== undefined) { record.frameController.applyDecorTheme(); }
  }

  /** See RemoteSessionWindowFrameController.setCustomTitle. */
  setCustomTitle(id: string, enabled: boolean): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    return record.frameController.setCustomTitle(enabled);
  }

  /**
   * Gives the window the system chrome the page's chosen mode keeps, windowed and fullscreen. Returns whether the
   * page now holds the window's chrome; false leaves the system's own title bar in both states.
   */
  setChromeMode(id: string, mode: SessionWindowChromeMode): boolean {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state === 'closing') { return false; }
    return record.frameController.setChromeDecor(sessionWindowDecor(mode, false), sessionWindowDecor(mode, true));
  }

  /** See RemoteSessionWindowFrameController.setTitleButtonsRevealed. */
  revealTitleButtons(id: string, revealed: boolean): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record !== undefined) { record.frameController.setTitleButtonsRevealed(revealed); }
  }

  setChromeListener(id: string, listener: ((fullscreen: boolean) => void) | null): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record !== undefined) { record.frameController.setChromeListener(listener); }
  }

  titleButtonsWidth(id: string): number {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    return record === undefined ? 0 : record.frameController.titleButtonsWidth();
  }

  startMovingWindow(id: string): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record !== undefined) { record.frameController.startMoving(); }
  }

  minimizeWindow(id: string): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record !== undefined) { record.frameController.minimize(); }
  }

  async promoteTargetWindow(id: string): Promise<boolean> {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state !== 'content_ready') { return false; }
    return await record.frameController.promoteInteractive();
  }

  /** BGW-19: re-promote the new window once, only if the closing source route actually takes activation back. */
  guardTargetFocus(id: string): void {
    const record: RemoteSessionWindowRecord | undefined = this.records.get(id.trim());
    if (record === undefined || record.state !== 'content_ready') { return; }
    const current = (): boolean => this.records.get(record.id) === record && record.state === 'content_ready';
    guardSessionWindowFocus({
      isFocused: (): boolean => !current() || record.frameController.isWindowFocused(),
      watchActivation: (listener: (active: boolean) => void): (() => void) | null =>
        record.frameController.watchActivation(listener),
      promote: (): Promise<boolean> => current() ? record.frameController.promoteInteractive() : Promise.resolve(false)
    });
  }

  resetForTest(): void {
    const ids: string[] = Array.from(this.records.keys());
    for (let index: number = 0; index < ids.length; index++) { this.release(ids[index]); }
    this.launchSequence = 0;
  }

  private applyNativeHandoff(record: RemoteSessionWindowRecord,
    handoff: RemoteSessionWindowNativeHandoff): boolean {
    const active: ActiveRemoteSessionRecord = handoff.activeRecord;
    const sourceActive: ActiveRemoteSessionRecord | null = handoff.sourceRegistry.getActive();
    if (active.sessionId <= 0 || active.hostId !== record.request.hostId ||
      (active.protocol as string) !== record.request.protocol || sourceActive === null ||
      sourceActive.sessionId !== active.sessionId || sourceActive.hostId !== active.hostId ||
      sourceActive.protocol !== active.protocol || !sourceActive.protocolConnected ||
      sourceActive.ownerScopeId !== active.ownerScopeId ||
      sourceActive.accountGeneration !== active.accountGeneration) {
      return false;
    }
    record.runtime.activeSessionRegistry.bindScope(
      active.ownerScopeId, active.accountGeneration);
    if (!record.runtime.activeSessionRegistry.setActive(sourceActive)) { return false; }
    if (!handoff.sourceLoader.transferActiveSessionTo(
      record.runtime.loader, active.sessionId)) {
      record.runtime.activeSessionRegistry.clear('window-handoff-loader-rejected');
      return false;
    }
    if (!handoff.sourceRegistry.clearIfMatches(
      active.ownerScopeId, active.accountGeneration, active.sessionId, active.protocol)) {
      record.runtime.loader.transferActiveSessionTo(handoff.sourceLoader, active.sessionId);
      record.runtime.activeSessionRegistry.clear('window-handoff-registry-rejected');
      return false;
    }
    record.nativeHandoff = new AppliedRemoteSessionWindowNativeHandoff(
      handoff.sourceLoader, handoff.sourceRegistry, sourceActive, true);
    return true;
  }

  private rollbackBeforeReady(id: string, record: RemoteSessionWindowRecord,
    terminateTarget: boolean, reason: string): boolean {
    if (record.state === 'content_ready' || record.state === 'closing') { return false; }
    record.state = 'closing';
    record.rollbackReason = reason;
    const closeTarget: (() => void) | null = record.closeTarget;
    const handoff: AppliedRemoteSessionWindowNativeHandoff | null = record.nativeHandoff;
    const closeNative: RemoteSessionWindowNativeCloser = record.runtime.captureNativeCloser();
    const handoffOwner: NativeDisconnectIdentity | null = handoff === null ? null :
      record.runtime.loader.captureExplicitDisconnectIdentity(handoff.activeRecord.sessionId);
    record.readinessBarrier.fail();
    record.frameController.detach();
    const finish = async (restoreSource: boolean): Promise<void> => {
      if (this.records.get(id) !== record) { closeNative.release(); return; }
      let restored: boolean = false;
      try {
        const currentOwner: NativeDisconnectIdentity | null = handoffOwner === null ? null :
          record.runtime.loader.captureExplicitDisconnectIdentity(handoffOwner.sessionId, handoffOwner.generation);
        if (restoreSource && handoff !== null && handoff.transferred && currentOwner !== null &&
            currentOwner.ownerToken === handoffOwner?.ownerToken) {
          restored = this.restoreNativeHandoff(record, handoff, reason);
        } else {
          if (handoff !== null) { handoff.transferred = false; }
        }
      } catch (_error) {
        // A failed source rollback never grants ownership to an unrelated source session.
        if (handoff !== null) { handoff.transferred = false; }
      } finally {
        record.nativeHandoff = null;
        record.pageOwner = null;
        if (restored) { closeNative.release(); this.records.delete(id); }
        else { record.pendingNativeClose = closeNative; }
        record.closeTarget = null;
        if (terminateTarget && closeTarget !== null) {
          try { closeTarget(); } catch (_err) {}
        }
      }
      if (!restored) { await this.drainNativeClose(record); }
    };
    const owner = record.pageOwner;
    const rollback = async (): Promise<void> => {
      if (owner === null) { await finish(true); }
      else {
        let retired: boolean = false;
        if (handoff !== null && handoff.transferred) {
          try {
            // Do not transfer from a late retirement continuation after the timeout.
            const retirement = owner.retireForRestore().then((value: boolean): void => { retired = value; });
            const settled = await settleWithin(retirement, REMOTE_SESSION_PAGE_CLOSE_TIMEOUT_MS);
            if (settled && retired) { await finish(true); return; }
          } catch (_error) { /* close the exact target instead of returning its live presentation */ }
        }
        // close() synchronously fences reconnect/input, even if its async cleanup later stalls.
        try { await settleWithin(owner.close(), REMOTE_SESSION_PAGE_CLOSE_TIMEOUT_MS); }
        catch (_error) { /* exact native fallback below */ }
        await finish(false);
      }
    };
    record.closePromise = rollback().finally((): void => { record.closePromise = null; });
    return true;
  }

  /** Bounded automatic retries; an unfinished receipt keeps its exact owner quarantined for a later release. */
  private async drainNativeClose(record: RemoteSessionWindowRecord): Promise<void> {
    for (let attempt: number = 0; attempt < 32; attempt++) {
      const closeNative: RemoteSessionWindowNativeCloser | null = record.pendingNativeClose;
      if (closeNative === null) { return; }
      if (this.records.get(record.id) !== record) { closeNative.release(); return; }
      try {
        if (closeNative.close()) {
          closeNative.release();
          record.pendingNativeClose = null;
          this.records.delete(record.id);
          return;
        }
      } catch (_error) { /* retry the same captured owner; never clear a rejected native close */ }
      if (attempt < 31) {
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 250); });
      }
    }
    hilog.warn(0x0014, 'SessionWindow', 'native close remains quarantined for retry');
  }

  private restoreNativeHandoff(record: RemoteSessionWindowRecord,
    handoff: AppliedRemoteSessionWindowNativeHandoff, reason: string): boolean {
    const active: ActiveRemoteSessionRecord = handoff.activeRecord;
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    if (scope.ownerScopeId !== active.ownerScopeId || scope.generation !== active.accountGeneration ||
        handoff.sourceRegistry.getActive() !== null) {
      handoff.transferred = false;
      return false;
    }
    const transferred: boolean = record.runtime.loader.transferActiveSessionTo(
      handoff.sourceLoader, active.sessionId);
    let registryRestored: boolean = false;
    if (transferred) {
      handoff.sourceRegistry.bindScope(active.ownerScopeId, active.accountGeneration);
      registryRestored = handoff.sourceRegistry.setActive(active);
    }
    handoff.transferred = false;
    if (transferred && registryRestored) {
      record.runtime.activeSessionRegistry.clear(reason);
      return true;
    }
    if (transferred) {
      // A registry refusal leaves the session with no safe source owner. Move
      // it back to the target runtime and close it there rather than leaking or
      // attaching it to an unrelated source-page generation.
      handoff.sourceLoader.transferActiveSessionTo(record.runtime.loader, active.sessionId);
    }
    return false;
  }
}
