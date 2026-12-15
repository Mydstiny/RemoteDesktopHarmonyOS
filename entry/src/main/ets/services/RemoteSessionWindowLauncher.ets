import { bundleManager, common, StartOptions, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  RemoteSessionWindowCoordinator,
  RemoteSessionWindowRecord,
  RemoteSessionWindowNativeHandoff
} from './RemoteSessionWindowCoordinator';
import {
  RemoteSessionWindowRequest,
  REMOTE_SESSION_WINDOW_MIN_HEIGHT_VP,
  REMOTE_SESSION_WINDOW_MIN_WIDTH_VP,
  remoteSessionWindowPlacement,
  remoteSessionWindowTicketMatchesTarget,
  remoteSessionWindowRequestIsValid
} from './RemoteSessionWindowPolicy';
import {
  RemoteSessionWindowAuthorizationProof,
  RemoteSessionWindowAuthorizationService,
  remoteSessionWindowAuthorizationRequiresLiveHandoff
} from './RemoteSessionWindowAuthorization';
import { REMOTE_SESSION_WINDOW_READY_TIMEOUT_MS } from './RemoteSessionWindowReadiness';
import { RustDeskTerminalLaunchTarget } from './rustdeskterminal/RustDeskTerminalLaunch';
import { WorkspaceFrame, workspaceWindowRect, WorkspaceWindowRect } from './SessionWindowFrame';
import { AccountSessionCoordinator } from './AccountSessionCoordinator';
import { sessionWindowRestoreFrame } from './SessionWindowRestorePolicy';
import { SessionWindowRestoreStore } from './SessionWindowRestoreStore';
import {
  recordSessionWindowLaunch,
  SESSION_WINDOW_LAUNCH_AUTHORIZATION,
  SESSION_WINDOW_LAUNCH_HANDOFF_MISSING,
  SESSION_WINDOW_LAUNCH_INVALID_REQUEST,
  SESSION_WINDOW_LAUNCH_OPENED,
  SESSION_WINDOW_LAUNCH_READY_TIMEOUT,
  SESSION_WINDOW_LAUNCH_RESERVE_REJECTED,
  SESSION_WINDOW_LAUNCH_START_REFUSED,
  sessionWindowReadyProgress,
  sessionWindowRollbackLaunchCode
} from './RemoteSessionWindowLaunchDiagnostics';

const DOMAIN: number = 0x0025;
const TAG: string = 'SessionWindowLaunch';

export class RemoteSessionWindowLauncher {
  /** The closed code of the most recent failed open(), for the caller's failure message. */
  static lastFailureCode: number = SESSION_WINDOW_LAUNCH_OPENED;

  private static failed(code: number, startedAtMs: number, count: number = 0): boolean {
    RemoteSessionWindowLauncher.lastFailureCode = code;
    recordSessionWindowLaunch('failed', code, Date.now() - startedAtMs, count);
    return false;
  }

  static async open(context: common.UIAbilityContext,
    request: RemoteSessionWindowRequest,
    nativeHandoff: RemoteSessionWindowNativeHandoff | null = null,
    terminalLaunch: RustDeskTerminalLaunchTarget | null = null): Promise<boolean> {
    const startedAtMs: number = Date.now();
    if (!remoteSessionWindowRequestIsValid(request)) {
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_INVALID_REQUEST, startedAtMs);
    }
    const proof: RemoteSessionWindowAuthorizationProof | null =
      RemoteSessionWindowAuthorizationService.getInstance().consume(
        request.authorizationToken, request.protocol, request.hostId);
    if (proof === null) {
      hilog.warn(DOMAIN, TAG,
        'independent session window rejected: missing/expired authorization');
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_AUTHORIZATION, startedAtMs);
    }
    if (!remoteSessionWindowTicketMatchesTarget(proof.kind === 'rustdesk_terminal_prepared', request.target)) {
      hilog.warn(DOMAIN, TAG, 'independent session window rejected: ticket does not belong to this target');
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_AUTHORIZATION, startedAtMs);
    }
    if (request.target === 'rustdesk_terminal' && (terminalLaunch === null ||
      terminalLaunch.hostId !== request.hostId.trim() || terminalLaunch.currentHost() === null)) {
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_AUTHORIZATION, startedAtMs);
    }
    const liveHandoffRequired: boolean =
      remoteSessionWindowAuthorizationRequiresLiveHandoff(proof.kind);
    if (liveHandoffRequired && nativeHandoff === null) {
      hilog.warn(DOMAIN, TAG,
        'independent session window rejected: authenticated native handoff missing');
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_HANDOFF_MISSING, startedAtMs);
    }
    const coordinator: RemoteSessionWindowCoordinator =
      RemoteSessionWindowCoordinator.getInstance();
    const record = coordinator.reserve(request, nativeHandoff);
    if (record === null) {
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_RESERVE_REJECTED, startedAtMs);
    }
    if (request.target === 'rustdesk_terminal' && terminalLaunch !== null) {
      record.rustDeskTerminalLaunch = terminalLaunch;
    }
    return await RemoteSessionWindowLauncher.openReserved(context, request, record, startedAtMs);
  }

  /** The frame a remote desktop of this host reopens with, or null (SessionWindowRestorePolicy). */
  private static restoredFrame(context: common.UIAbilityContext,
    request: RemoteSessionWindowRequest): WorkspaceFrame | null {
    if (request.target !== 'remote_desktop' || request.hostId.trim().length === 0) { return null; }
    const owner: string = AccountSessionCoordinator.getInstance().currentScope().ownerScopeId || 'device-local';
    return sessionWindowRestoreFrame(SessionWindowRestoreStore.getInstance().read(context,
      { owner: owner, hostId: request.hostId.trim() }));
  }

  private static async openReserved(context: common.UIAbilityContext,
    request: RemoteSessionWindowRequest, record: RemoteSessionWindowRecord, startedAtMs: number): Promise<boolean> {
    const coordinator: RemoteSessionWindowCoordinator = RemoteSessionWindowCoordinator.getInstance();
    let densityPixels: number = 1;
    let displayWidth: number = 0;
    let displayHeight: number = 0;
    try {
      const defaultDisplay: display.Display = display.getDefaultDisplaySync();
      densityPixels = Math.max(1, defaultDisplay.densityPixels);
      displayWidth = defaultDisplay.width;
      displayHeight = defaultDisplay.height;
    } catch (_err) {}
    const placement = remoteSessionWindowPlacement(
      coordinator.nextPlacementSequence() - 1, densityPixels);
    // A remote desktop reopens where the user kept it at a manual disconnect (window restore).
    const restoredFrame: WorkspaceFrame | null = RemoteSessionWindowLauncher.restoredFrame(context, request);
    const openFrame: WorkspaceFrame | null = restoredFrame;
    if (openFrame !== null && displayWidth > 0 && displayHeight > 0) {
      const rect: WorkspaceWindowRect = workspaceWindowRect(openFrame, displayWidth, displayHeight,
        Math.round(REMOTE_SESSION_WINDOW_MIN_WIDTH_VP * densityPixels),
        Math.round(REMOTE_SESSION_WINDOW_MIN_HEIGHT_VP * densityPixels));
      placement.left = rect.left; placement.top = rect.top;
      placement.width = rect.width; placement.height = rect.height;
    }
    const want: Want = {
      bundleName: context.abilityInfo.bundleName,
      moduleName: context.abilityInfo.moduleName,
      abilityName: 'RemoteSessionAbility',
      parameters: { sessionWindowId: record.id }
    };
    const options: StartOptions = {
      // The system launch scale races the first native surface geometry on
      // PC/2-in-1. Start at its final rect and let later window operations use
      // the platform title-bar animation.
      withAnimation: false,
      windowLeft: placement.left,
      windowTop: placement.top,
      windowWidth: placement.width,
      windowHeight: placement.height,
      minWindowWidth: REMOTE_SESSION_WINDOW_MIN_WIDTH_VP,
      minWindowHeight: REMOTE_SESSION_WINDOW_MIN_HEIGHT_VP,
      supportWindowModes: [
        bundleManager.SupportWindowMode.FULL_SCREEN,
        bundleManager.SupportWindowMode.SPLIT,
        bundleManager.SupportWindowMode.FLOATING
      ]
    };
    try {
      await context.startAbility(want, options);
      hilog.info(DOMAIN, TAG,
        'independent session window requested protocol=%{public}s target=%{public}s',
        request.protocol, request.target);
      // Every target must cross the real route/content-ready boundary before
      // the source page releases its launch ownership.  Moonlight starts its
      // native session before opening the window but does not use the generic
      // nativeHandoff structure; returning immediately here used to orphan the
      // Sunshine launch when loadContent/replaceUrl failed.
      const ready: boolean = await coordinator.waitUntilContentReady(
        record.id, REMOTE_SESSION_WINDOW_READY_TIMEOUT_MS);
      // A timeout and a target ready callback can land on adjacent event-loop
      // turns. Recheck the committed record before attempting rollback.
      if (ready || coordinator.isContentReady(record.id)) {
        if (restoredFrame?.fullscreen === true) {
          void record.frameController.enterFullscreen();
        }
        void coordinator.promoteTargetWindow(record.id);
        // The source route closes immediately after open() resolves. Reassert
        // the new native window once if that ArkUI transaction takes
        // activation back, so the host list cannot retain a stale input owner.
        coordinator.guardTargetFocus(record.id);
        hilog.info(DOMAIN, TAG,
          'independent session window interactive protocol=%{public}s target=%{public}s',
          request.protocol, request.target);
        recordSessionWindowLaunch('succeeded', SESSION_WINDOW_LAUNCH_OPENED, Date.now() - startedAtMs);
        return true;
      }
      // A rollback the target already started is the real cause; only a still-waiting window timed out.
      const targetRollback: string = record.rollbackReason;
      const reachedState: string = record.state;
      coordinator.failBeforeReady(record.id, 'target-readiness-timeout');
      await coordinator.waitForRollback(record.id);
      hilog.error(DOMAIN, TAG,
        'independent session window readiness timeout protocol=%{public}s target=%{public}s',
        request.protocol, request.target);
      return targetRollback.length > 0 ?
        RemoteSessionWindowLauncher.failed(sessionWindowRollbackLaunchCode(targetRollback), startedAtMs) :
        RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_READY_TIMEOUT, startedAtMs,
          sessionWindowReadyProgress(reachedState));
    } catch (err) {
      coordinator.rollbackReservation(record.id);
      await coordinator.waitForRollback(record.id);
      hilog.error(DOMAIN, TAG, 'independent session window failed: %{public}s',
        JSON.stringify(err));
      // The capture drops a negative or non-numeric count, and with it this event.
      const systemCode: number = (err as BusinessError).code;
      return RemoteSessionWindowLauncher.failed(SESSION_WINDOW_LAUNCH_START_REFUSED, startedAtMs,
        typeof systemCode === 'number' && systemCode >= 0 ? systemCode : 0);
    }
  }
}
