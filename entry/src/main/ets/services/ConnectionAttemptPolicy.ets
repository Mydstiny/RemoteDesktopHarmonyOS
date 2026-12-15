/**
 * Host-list connection entry arbitration.
 * A sheet or route may outlive the click that opened it, so both host ID and
 * generation are required before an async result is allowed to mutate state.
 */
export function nextConnectionAttemptGeneration(current: number): number {
  return current >= Number.MAX_SAFE_INTEGER ? 1 : current + 1;
}

let processConnectionAttemptGeneration: number = 0;

/**
 * Allocate from process scope so rebuilding HostList cannot reuse an attempt
 * token while a callback from the previous component instance is still queued.
 */
export function allocateConnectionAttemptGeneration(): number {
  processConnectionAttemptGeneration = nextConnectionAttemptGeneration(
    processConnectionAttemptGeneration);
  return processConnectionAttemptGeneration;
}

export function shouldBeginConnectionAttempt(activeHostId: string): boolean {
  return activeHostId.trim().length === 0;
}

export function shouldApplyConnectionAttempt(activeGeneration: number, resultGeneration: number,
  activeHostId: string, resultHostId: string): boolean {
  return activeGeneration === resultGeneration && activeHostId.length > 0 &&
    activeHostId === resultHostId;
}

/**
 * Snapshot of every legitimate in-flight owner of a HostListPage connection
 * attempt lock. When an active host lock remains set while every owner is
 * false, the lock is orphaned and safe to reconcile so the host list never
 * wedges indefinitely.
 */
export interface ConnectionAttemptLivenessSnapshot {
  activeHostId: string;
  asyncPrepActive: boolean;
  remoteHostSheetActiveOrClosing: boolean;
  pendingSheetOpenTimerActive: boolean;
  pendingAttemptTransitionActive: boolean;
  activeRdpCertificateProbe: boolean;
  queuedProtocolPreflight: boolean;
  activeHeadlessPreflight: boolean;
}

export function shouldReconcileOrphanConnectionAttempt(
  snapshot: ConnectionAttemptLivenessSnapshot
): boolean {
  if (snapshot.activeHostId.trim().length === 0) {
    return false;
  }
  return !snapshot.asyncPrepActive &&
    !snapshot.remoteHostSheetActiveOrClosing &&
    !snapshot.pendingSheetOpenTimerActive &&
    !snapshot.pendingAttemptTransitionActive &&
    !snapshot.activeRdpCertificateProbe &&
    !snapshot.queuedProtocolPreflight &&
    !snapshot.activeHeadlessPreflight;
}
