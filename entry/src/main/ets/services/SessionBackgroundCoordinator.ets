import { common, WantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError, systemDateTime } from '@kit.BasicServicesKit';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import { t, tp } from './i18n/I18nService';

const STOP_RETRY_MAX_MS: number = 30000;
/** After this many failed stops the task is presumed gone (for example a missed cancel event). */
const STOP_MAX_ATTEMPTS: number = 6;
const REPLACE_RETRY_MAX_MS: number = 60000;
/** ContinuousTaskCancelReason USER_CANCEL / USER_CANCEL_REMOVE_NOTIFICATION: the user's own dismissal. */
function userDismissed(reason: number): boolean { return reason === 1 || reason === 3; }
/** SYSTEM_CANCEL_AUDIO_PLAYBACK_NOT_USE_AVSESSION / _NOT_RUNNING: the audio mode was the problem, not the connection. */
function audioModeRefused(reason: number): boolean { return reason === 5 || reason === 6; }
/** SYSTEM_CANCEL_AUDIO_RECORDING_NOT_RUNNING: the task named audioRecording while nothing captured. */
function recordingModeRefused(reason: number): boolean { return reason === 7; }
/**
 * A task the system keeps ending is not requested forever. A new member starts the count again, and so does a long
 * stretch without an ending: a session that lives for days must not run out of recoveries one at a time.
 */
const SYSTEM_RECOVERY_MAX: number = 3;
const SYSTEM_RECOVERY_QUIET_MS: number = 10 * 60 * 1000;
/** While in the background, a tick every 5 s; a gap over 20 s means the process did not run (frozen or asleep). */
const FREEZE_TICK_MS: number = 5000;
const FREEZE_GAP_MS: number = 20000;
const CONNECTION_MODE: string = 'multiDeviceConnection';
const TASK_KEEPING_MODE: string = 'taskKeeping';
/** Uptime including deep sleep: a wall-clock adjustment must not read as a freeze. */
function monotonicNowMs(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP); } catch (_error) { return Date.now(); }
}

/** What the last background stretch looked like, for a one-time notice on return. */
export class SessionBackgroundNotice {
  /** Longest stretch the process did not run, in milliseconds (0 when none was seen). */
  frozenMs: number = 0;
  /** The system suspended, revoked or refused protection while members were live. */
  protectionLimited: boolean = false;
}

/** Below a minute a stopped process is ordinary power management and the connections usually carry on. */
const NOTICE_FROZEN_MS: number = 60000;

/** The one-time text for a foreground return, or '' when the background stretch needs no word. */
export function sessionBackgroundNoticeText(notice: SessionBackgroundNotice): string {
  if (notice.frozenMs >= NOTICE_FROZEN_MS) {
    const minutes: number = Math.max(1, Math.round(notice.frozenMs / 60000));
    return tp('common.bg.suspended_notice', minutes, undefined,
      '后台期间系统暂停了本应用约 {count} 分钟，远程连接可能已断开或正在重建');
  }
  if (notice.protectionLimited) {
    return t('common.bg.restricted_notice', undefined,
      '系统限制了后台保活，应用在后台时连接可能中断');
  }
  return '';
}

/**
 * Pure part of the PC decision: the connection mode members declare is kept unless the
 * device supports MODE_TASK_KEEPING and that mode was not refused on this lane.
 */
export function resolveSessionConnectionMode(taskKeepingSupported: boolean, taskKeepingRefused: boolean): string {
  return taskKeepingSupported && !taskKeepingRefused ? TASK_KEEPING_MODE : CONNECTION_MODE;
}

/** Members declare multiDeviceConnection; the lane decides which OS mode carries the connection. */
export function resolveSessionModes(modes: Array<string>, connectionMode: string): Array<string> {
  const resolved: Array<string> = [];
  for (const mode of modes) {
    const next: string = mode === CONNECTION_MODE ? connectionMode : mode;
    if (resolved.indexOf(next) < 0) { resolved.push(next); }
  }
  return resolved;
}

/** The gap between two background ticks that counts as "the process did not run". */
export function sessionFreezeGapMs(previousTickMs: number, nowMs: number): number {
  if (previousTickMs <= 0 || nowMs <= previousTickMs) { return 0; }
  const gap: number = nowMs - previousTickMs;
  return gap > FREEZE_GAP_MS ? gap : 0;
}

class BackgroundMember {
  key: string = '';
  modes: Array<string> = [];
  /** The task covering this member was dismissed by the user or revoked by the system. */
  revoked: boolean = false;
  /** The revocation came from the system, not the user: a return to the foreground asks again. */
  systemRevoked: boolean = false;
  workspaceActivity: boolean = false;
  agent: () => Promise<WantAgent> = (): Promise<WantAgent> => Promise.reject(new Error('missing-agent'));
}
class BackgroundLane {
  members: Map<string, BackgroundMember> = new Map<string, BackgroundMember>();
  tail: Promise<void> = Promise.resolve();
  taskId: number = -1;
  modes: string = '';
  primaryKey: string = '';
  state: string = 'idle';
  revision: number = 0;
  retryTimer: number = -1;
  stopAttempts: number = 0;
  stoppingId: number = -1;
  rejectedSignature: string = '';
  /** Replaced tasks whose stop failed, with the attempts made so far. */
  retired: Map<number, number> = new Map<number, number>();
  retireTimer: number = -1;
  /** A refused replacement or a re-request after the system ended a stale task is retried on this timer. */
  replaceTimer: number = -1;
  replaceAttempts: number = 0;
  recovering: boolean = false;
  systemRecoveries: number = 0;
  lastSystemRecoveryMs: number = 0;
  /** The OS suspended the current task (API20 continuousTaskSuspend); the process may be frozen. */
  suspended: boolean = false;
  /** MODE_TASK_KEEPING was refused here; connections fall back to multiDeviceConnection. */
  taskKeepingRefused: boolean = false;
  /** Protection was suspended, revoked or refused since the last foreground notice. */
  limitedSinceNotice: boolean = false;
}

/** One serial, API21 task-ID lane per Ability, shared by all protocols and real file transfers. */
export class SessionBackgroundCoordinator {
  private static shared: SessionBackgroundCoordinator = new SessionBackgroundCoordinator();
  private lanes: Map<common.UIAbilityContext, BackgroundLane> = new Map<common.UIAbilityContext, BackgroundLane>();
  private listening: boolean = false;
  private cancelled: Array<number> = [];
  private observers: Array<(context: common.UIAbilityContext) => void> = [];
  private taskKeepingSupport: number = -1;
  private activeAbilities: Set<common.UIAbilityContext> = new Set<common.UIAbilityContext>();
  private seenFreeze: WeakMap<common.UIAbilityContext, number> = new WeakMap<common.UIAbilityContext, number>();
  private watchingBackground: boolean = false;
  private tickTimer: number = -1;
  private lastTickMs: number = 0;
  private freezeEpoch: number = 0;
  private freezeRecordedInBackground: boolean = false;
  private frozenMs: number = 0;
  observe(observer: (context: common.UIAbilityContext) => void): void { this.observers.push(observer); }
  private changed(context: common.UIAbilityContext): void {
    for (const observer of this.observers) { try { observer(context); } catch (_) {} }
  }
  static getInstance(): SessionBackgroundCoordinator { return SessionBackgroundCoordinator.shared; }

  private listen(): void {
    if (this.listening) { return; }
    try {
      backgroundTaskManager.on('continuousTaskCancel', (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
        this.cancelled.push(info.id); if (this.cancelled.length > 128) { this.cancelled.shift(); }
        this.lanes.forEach((lane: BackgroundLane, context: common.UIAbilityContext): void => {
          if (lane.taskId !== info.id && lane.stoppingId !== info.id) { return; }
          // An explicit API stop reports reason 0. User/system revocation can
          // race that stop and must still retire members, even if the expected
          // stop event already cleared taskId while the stop Promise is pending.
          // A replaced task is stopped after its successor took taskId: neither
          // its stop event nor the system ending it may clear the successor.
          const reason: number = Number(info.reason);
          if (lane.stoppingId === info.id && (reason === 0 || (lane.taskId !== info.id && !userDismissed(reason)))) {
            if (lane.taskId === info.id) { lane.taskId = -1; lane.modes = ''; }
            return;
          }
          if (lane.taskId === info.id && !userDismissed(reason) && this.staleTransfer(lane)) {
            // A task kept after a refused replacement still carries a finished
            // transfer; the system ends it once no progress is reported. That is
            // not the remaining members' dismissal: request them again.
            lane.taskId = -1; lane.modes = ''; lane.rejectedSignature = ''; lane.recovering = true; lane.revision++;
            hilog.warn(0x0014, 'SessionBackground', 'stale transfer task ended id=' + info.id.toString() +
              ' reason=' + reason.toString());
            void this.enqueue(context, lane); this.changed(context);
            return;
          }
          const endedCurrent: boolean = lane.taskId === info.id;
          if (endedCurrent) { lane.taskId = -1; lane.modes = ''; lane.suspended = false; }
          // Goes into a capture too: without the reason, a session lost in the background cannot be explained.
          // API 26 adds a detailed reason; older systems leave it undefined (count 0).
          const detailedReason: number = info.detailedReason === undefined ? 0 : Number(info.detailedReason);
          recordDiagnosticEvent('core.app', 'session_background_task', 'failed', 0, lane.revision, reason, 0,
            Number.isFinite(detailedReason) ? detailedReason : 0);
          hilog.warn(0x0014, 'SessionBackground', 'task revoked id=' + info.id.toString() + ' reason=' +
            info.reason.toString() + ' detailed=' + detailedReason.toString());
          const now: number = Date.now();
          if (now - lane.lastSystemRecoveryMs >= SYSTEM_RECOVERY_QUIET_MS) { lane.systemRecoveries = 0; }
          if (endedCurrent && !userDismissed(reason) && lane.systemRecoveries < SYSTEM_RECOVERY_MAX) {
            // Only the user's dismissal means "stop". Without a task the process is frozen and every connection dies,
            // so ask again: a refusal in the background is retried and the return to the foreground asks once more.
            lane.systemRecoveries++;
            lane.lastSystemRecoveryMs = now;
            if (audioModeRefused(reason)) {
              lane.members.forEach((member: BackgroundMember): void => {
                member.modes = member.modes.filter((mode: string): boolean => mode !== 'audioPlayback');
              });
            }
            if (recordingModeRefused(reason)) {
              lane.members.forEach((member: BackgroundMember): void => {
                member.modes = member.modes.filter((mode: string): boolean => mode !== 'audioRecording');
              });
            }
            lane.rejectedSignature = ''; lane.recovering = true; lane.revision++;
            void this.enqueue(context, lane); this.changed(context);
            return;
          }
          if (endedCurrent && !userDismissed(reason)) {
            // The system ended the task again after the recovery budget was spent: no more requests until
            // the user returns. Without this event the capture shows the revocation but not why it stuck.
            recordDiagnosticEvent('core.app', 'session_background_task', 'failed', 0, lane.revision, -3, 0,
              lane.systemRecoveries);
            hilog.warn(0x0014, 'SessionBackground', 'system recovery budget spent recoveries=' +
              lane.systemRecoveries.toString());
          }
          this.revokeMembers(lane, !userDismissed(reason)); lane.state = 'revoked'; lane.revision++;
          lane.limitedSinceNotice = true; this.changed(context);
        });
      });
      this.listening = true;
    } catch (_error) { hilog.warn(0x0014, 'SessionBackground', 'cancellation observer unavailable'); }
    this.listenSuspension();
  }

  /**
   * API20: the system can suspend a task it judges unused (for example multiDeviceConnection without a
   * distributed service) instead of cancelling it. A suspended task does not keep the process running,
   * so its members are not reported as protected; it is not re-requested either (that would loop), and
   * the activation event or the next foreground return puts it back.
   */
  private listenSuspension(): void {
    try {
      backgroundTaskManager.on('continuousTaskSuspend', (info: backgroundTaskManager.ContinuousTaskSuspendInfo): void => {
        this.lanes.forEach((lane: BackgroundLane, context: common.UIAbilityContext): void => {
          if (lane.taskId !== info.continuousTaskId) { return; }
          const suspended: boolean = info.suspendState === true;
          if (lane.suspended === suspended) { return; }
          lane.suspended = suspended;
          if (suspended) { lane.limitedSinceNotice = true; }
          lane.state = suspended ? 'suspended' : 'running'; lane.revision++;
          const reason: number = Number(info.suspendReason);
          recordDiagnosticEvent('core.app', 'session_background_suspend', 'state', 0, lane.revision, reason, 0,
            suspended ? 1 : 0);
          // API 26 explains the suspension in words; the system text names no user data.
          const suspendText: string = info.suspendMessage === undefined ? '' : info.suspendMessage.message;
          hilog.warn(0x0014, 'SessionBackground', 'task ' + (suspended ? 'suspended' : 'resumed') + ' id=' +
            info.continuousTaskId.toString() + ' reason=' + reason.toString() +
            (suspendText.length > 0 ? ' message=' + suspendText : ''));
          this.changed(context);
        });
      });
      backgroundTaskManager.on('continuousTaskActive', (info: backgroundTaskManager.ContinuousTaskActiveInfo): void => {
        this.lanes.forEach((lane: BackgroundLane, context: common.UIAbilityContext): void => {
          if (lane.taskId !== info.id || !lane.suspended) { return; }
          // The system gave the task back: later revocations start a fresh recovery budget.
          lane.suspended = false; lane.state = 'running'; lane.revision++; lane.systemRecoveries = 0;
          recordDiagnosticEvent('core.app', 'session_background_suspend', 'state', 0, lane.revision, 0, 0, 0);
          this.changed(context);
        });
      });
    } catch (_error) { hilog.warn(0x0014, 'SessionBackground', 'suspension observer unavailable'); }
  }

  /** MODE_TASK_KEEPING is open to PC/2in1 without ACL (API21); elsewhere it needs a restricted permission. */
  private taskKeepingSupported(): boolean {
    if (this.taskKeepingSupport < 0) {
      this.taskKeepingSupport = 0;
      try {
        const probe: backgroundTaskManager.ContinuousTaskRequest = new backgroundTaskManager.ContinuousTaskRequest();
        probe.backgroundTaskModes = [backgroundTaskManager.BackgroundTaskMode.MODE_TASK_KEEPING];
        probe.backgroundTaskSubmodes = [backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION];
        this.taskKeepingSupport = probe.isModeSupported() ? 1 : 0;
      } catch (_error) { this.taskKeepingSupport = 0; }
      hilog.info(0x0014, 'SessionBackground', 'taskKeeping supported=' + (this.taskKeepingSupport === 1).toString());
    }
    return this.taskKeepingSupport === 1;
  }
  private connectionMode(lane: BackgroundLane): string {
    return resolveSessionConnectionMode(this.taskKeepingSupported(), lane.taskKeepingRefused);
  }

  /** Track process suspension only once every Ability has left the foreground. */
  noteBackground(context: common.UIAbilityContext): void {
    if (!this.seenFreeze.has(context)) { this.seenFreeze.set(context, this.freezeEpoch); }
    this.activeAbilities.delete(context);
    this.watchWhenAllBackgrounded();
  }
  forgetAbility(context: common.UIAbilityContext): void {
    const wasActive: boolean = this.activeAbilities.delete(context);
    this.seenFreeze.delete(context);
    if (wasActive) { this.watchWhenAllBackgrounded(); }
  }
  private watchWhenAllBackgrounded(): void {
    if (this.activeAbilities.size !== 0 || this.watchingBackground) { return; }
    this.watchingBackground = true;
    this.freezeRecordedInBackground = false;
    this.ensureFreezeTick();
  }
  private ensureFreezeTick(): void {
    if (!this.watchingBackground || this.lanes.size === 0 || this.tickTimer >= 0) { return; }
    this.lastTickMs = monotonicNowMs();
    this.tickTimer = setTimeout((): void => {
      this.tickTimer = -1;
      this.recordFreeze(sessionFreezeGapMs(this.lastTickMs, monotonicNowMs()));
      this.lastTickMs = 0;
      this.ensureFreezeTick();
    }, FREEZE_TICK_MS);
  }
  private cancelFreezeTick(): void {
    if (this.tickTimer >= 0) { clearTimeout(this.tickTimer); this.tickTimer = -1; }
    this.lastTickMs = 0;
  }
  private recordFreeze(gapMs: number): void {
    if (!this.watchingBackground || gapMs <= 0 || this.lanes.size === 0) { return; }
    if (!this.freezeRecordedInBackground) {
      this.freezeEpoch++;
      this.freezeRecordedInBackground = true;
      this.frozenMs = gapMs;
    } else {
      this.frozenMs = Math.max(this.frozenMs, gapMs);
    }
    recordDiagnosticEvent('core.app', 'session_background_freeze', 'state', 0, 0, 0, gapMs, this.lanes.size);
    hilog.warn(0x0014, 'SessionBackground', 'process did not run for ms=' + gapMs.toString());
  }

  /**
   * The Ability is in front again. Members the system (not the user) revoked, and a signature refused in
   * the background, are requested again; the kept task ID is checked against the system's own list so a
   * missed cancellation does not leave a dead ID reported as running.
   */
  async resumeForeground(context: common.UIAbilityContext): Promise<void> {
    this.recordFreeze(sessionFreezeGapMs(this.lastTickMs, monotonicNowMs()));
    this.watchingBackground = false;
    this.cancelFreezeTick();
    this.activeAbilities.add(context);
    if (!this.seenFreeze.has(context)) { this.seenFreeze.set(context, this.freezeEpoch); }
    const lane: BackgroundLane | undefined = this.lanes.get(context);
    if (lane === undefined || lane.members.size === 0) { return; }
    lane.members.forEach((member: BackgroundMember): void => {
      if (member.revoked && member.systemRevoked) { member.revoked = false; member.systemRevoked = false; }
    });
    lane.systemRecoveries = 0; lane.rejectedSignature = ''; lane.replaceAttempts = 0;
    // A taskKeeping refusal may have been the background's, not the device's: ask once more in front.
    lane.taskKeepingRefused = false;
    const checkedId: number = lane.taskId;
    if (checkedId >= 0) {
      try {
        const tasks: Array<backgroundTaskManager.ContinuousTaskInfo> =
          await backgroundTaskManager.getAllContinuousTasks(context, true);
        const kept: backgroundTaskManager.ContinuousTaskInfo | undefined =
          tasks.find((task: backgroundTaskManager.ContinuousTaskInfo): boolean => task.continuousTaskId === checkedId);
        if (lane.taskId !== checkedId) {
          // A queued reconcile replaced or stopped the task while the list was read: that one is current.
        } else if (kept === undefined) {
          hilog.warn(0x0014, 'SessionBackground', 'kept task missing id=' + checkedId.toString());
          recordDiagnosticEvent('core.app', 'session_background_task', 'failed', 0, lane.revision, -2, 0, 0);
          lane.taskId = -1; lane.modes = ''; lane.suspended = false; lane.limitedSinceNotice = true;
        } else {
          lane.suspended = kept.suspendState === true;
        }
      } catch (_error) { hilog.warn(0x0014, 'SessionBackground', 'task list unavailable'); }
    }
    lane.revision++;
    await this.enqueue(context, lane);
  }

  /** Read once per foreground return: how the background stretch went for this Ability. */
  takeNotice(context: common.UIAbilityContext): SessionBackgroundNotice {
    const notice: SessionBackgroundNotice = new SessionBackgroundNotice();
    const seen: number | undefined = this.seenFreeze.get(context);
    if (this.activeAbilities.has(context) && seen !== undefined && seen < this.freezeEpoch) {
      notice.frozenMs = this.frozenMs;
      this.seenFreeze.set(context, this.freezeEpoch);
    }
    const lane: BackgroundLane | undefined = this.lanes.get(context);
    if (lane !== undefined) { notice.protectionLimited = lane.limitedSinceNotice; lane.limitedSinceNotice = false; }
    return notice;
  }

  acquire(context: common.UIAbilityContext, key: string, modes: Array<string>,
    agent: () => Promise<WantAgent>, workspaceActivity: boolean = false): Promise<boolean> {
    if (key.length === 0 || modes.length === 0 || modes.some((mode: string): boolean =>
        ['multiDeviceConnection', 'audioPlayback', 'audioRecording', 'dataTransfer'].indexOf(mode) < 0)) {
      return Promise.resolve(false);
    }
    this.listen();
    let lane: BackgroundLane | undefined = this.lanes.get(context);
    if (lane === undefined) {
      lane = new BackgroundLane();
      this.lanes.set(context, lane);
      this.ensureFreezeTick();
    }
    const member: BackgroundMember = new BackgroundMember(); member.key = key; member.modes = modes.slice(); member.agent = agent;
    member.workspaceActivity = workspaceActivity;
    // Revocation belongs to the members the dismissed task covered. A new member (a new connection
    // or transfer) is a fresh request for itself only; an existing member re-acquiring (background
    // entry, media-mode update) keeps its revocation, so a dismissed task is not requested again.
    const previous: BackgroundMember | undefined = lane.members.get(key);
    if (previous === undefined) { lane.rejectedSignature = ''; lane.systemRecoveries = 0; } else {
      member.revoked = previous.revoked; member.systemRevoked = previous.systemRevoked;
    }
    lane.members.set(key, member); lane.revision++;
    const current: BackgroundLane = lane;
    return this.enqueue(context, current).then((): boolean =>
      current.members.get(key) === member && this.running(context, key));
  }
  release(context: common.UIAbilityContext, key: string): Promise<void> {
    const lane: BackgroundLane | undefined = this.lanes.get(context);
    if (lane === undefined) { return Promise.resolve(); }
    lane.members.delete(key); lane.revision++;
    if (lane.members.size === 0) { lane.rejectedSignature = ''; }
    return this.enqueue(context, lane);
  }
  async stopAll(): Promise<void> {
    this.cancelFreezeTick();
    const pending: Array<Promise<void>> = [];
    this.lanes.forEach((lane: BackgroundLane, context: common.UIAbilityContext): void => {
      lane.members.clear(); lane.rejectedSignature = ''; lane.revision++;
      pending.push(this.enqueue(context, lane));
    });
    await Promise.all(pending);
  }
  running(context: common.UIAbilityContext, key: string): boolean {
    const lane: BackgroundLane | undefined = this.lanes.get(context);
    const member: BackgroundMember | undefined = lane?.members.get(key);
    if (lane === undefined || member === undefined || lane.taskId < 0 || member.revoked || lane.suspended) { return false; }
    const held: Array<string> = lane.modes.split(',');
    return resolveSessionModes(member.modes, this.connectionMode(lane))
      .every((mode: string): boolean => held.indexOf(mode) >= 0);
  }
  state(context: common.UIAbilityContext): string { return this.lanes.get(context)?.state ?? 'idle'; }
  taskId(context: common.UIAbilityContext): number { return this.lanes.get(context)?.taskId ?? -1; }

  private enqueue(context: common.UIAbilityContext, lane: BackgroundLane): Promise<void> {
    const queued: Promise<void> = lane.tail.then((): Promise<void> => this.reconcile(context, lane)).then((): void => {
      this.changed(context);
      if (lane.members.size === 0 && lane.taskId < 0 && lane.retired.size === 0 && this.lanes.get(context) === lane) {
        this.clearReplaceRetry(lane);
        this.lanes.delete(context);
        if (this.lanes.size === 0) { this.cancelFreezeTick(); }
      }
    });
    lane.tail = queued.catch((): void => {}); return queued;
  }
  private revokeMembers(lane: BackgroundLane, bySystem: boolean = false): void {
    lane.members.forEach((member: BackgroundMember): void => {
      if (!member.revoked) { member.systemRevoked = bySystem; }
      member.revoked = true;
    });
  }
  private activeMembers(lane: BackgroundLane): Array<BackgroundMember> {
    return Array.from(lane.members.values()).filter((member: BackgroundMember): boolean => !member.revoked);
  }
  /** The kept task carries dataTransfer that no remaining member needs. */
  private staleTransfer(lane: BackgroundLane): boolean {
    return lane.modes.split(',').indexOf('dataTransfer') >= 0 && !this.activeMembers(lane)
      .some((member: BackgroundMember): boolean => member.modes.indexOf('dataTransfer') >= 0);
  }
  private clearReplaceRetry(lane: BackgroundLane): void {
    if (lane.replaceTimer >= 0) { clearTimeout(lane.replaceTimer); lane.replaceTimer = -1; }
    lane.replaceAttempts = 0; lane.recovering = false;
  }
  /**
   * A start the OS refused (for example from the background) is retried with a capped backoff, a bounded number
   * of times so a permanent refusal is not requested forever; a membership change (foreground return) asks again.
   */
  private scheduleReplaceRetry(context: common.UIAbilityContext, lane: BackgroundLane): void {
    if (lane.replaceTimer >= 0 || lane.replaceAttempts >= STOP_MAX_ATTEMPTS) { return; }
    const delay: number = Math.min(REPLACE_RETRY_MAX_MS, 2000 * Math.pow(2, Math.min(lane.replaceAttempts, 5)));
    lane.replaceAttempts++;
    lane.replaceTimer = setTimeout((): void => {
      lane.replaceTimer = -1;
      if (this.lanes.get(context) !== lane) { return; }
      lane.rejectedSignature = ''; void this.enqueue(context, lane);
    }, delay);
  }
  /** Stops a task its successor replaced; a failed stop is retried with a capped backoff. */
  private async retire(context: common.UIAbilityContext, lane: BackgroundLane, taskId: number): Promise<void> {
    lane.stoppingId = taskId;
    try {
      await backgroundTaskManager.stopBackgroundRunning(context, taskId);
      lane.retired.delete(taskId);
    } catch (_error) {
      const attempts: number = (lane.retired.get(taskId) ?? 0) + 1;
      if (attempts >= STOP_MAX_ATTEMPTS) { lane.retired.delete(taskId); } else { lane.retired.set(taskId, attempts); }
      hilog.warn(0x0014, 'SessionBackground', 'replaced task stop failed id=' + taskId.toString());
      if (lane.retired.has(taskId) && lane.retireTimer < 0) {
        lane.retireTimer = setTimeout((): void => {
          lane.retireTimer = -1; void this.enqueue(context, lane);
        }, Math.min(STOP_RETRY_MAX_MS, 1000 * Math.pow(2, Math.min(attempts, 5))));
      }
    } finally { lane.stoppingId = -1; }
  }
  private async reconcile(context: common.UIAbilityContext, lane: BackgroundLane): Promise<void> {
    for (const taskId of Array.from(lane.retired.keys())) { await this.retire(context, lane, taskId); }
    const active: Array<BackgroundMember> = this.activeMembers(lane);
    if (active.length === 0) {
      this.clearReplaceRetry(lane);
      if (lane.taskId < 0) { lane.state = lane.members.size > 0 ? 'revoked' : 'idle'; return; }
      const taskId: number = lane.taskId;
      try {
        lane.stoppingId = taskId;
        await backgroundTaskManager.stopBackgroundRunning(context, taskId);
        if (lane.taskId === taskId) { lane.taskId = -1; lane.modes = ''; }
        lane.state = lane.members.size > 0 ? 'revoked' : 'idle'; lane.stopAttempts = 0;
      } catch (_error) {
        lane.state = 'stop-failed';
        if (lane.stopAttempts >= STOP_MAX_ATTEMPTS) {
          // Presume the task is gone so new members can start a fresh task instead of
          // updating a dead ID forever; the lane can then be dropped.
          hilog.warn(0x0014, 'SessionBackground', 'stop abandoned id=' + taskId.toString());
          if (lane.taskId === taskId) { lane.taskId = -1; lane.modes = ''; }
          lane.state = 'stop-abandoned'; lane.stopAttempts = 0;
          return;
        }
        // Retry with a capped backoff: a leftover task keeps the notification.
        if (lane.retryTimer < 0) {
          const delay: number = Math.min(STOP_RETRY_MAX_MS, 1000 * Math.pow(2, Math.min(lane.stopAttempts, 5)));
          lane.stopAttempts++;
          lane.retryTimer = setTimeout((): void => {
            lane.retryTimer = -1; void this.enqueue(context, lane);
          }, delay);
        }
      } finally { lane.stoppingId = -1; }
      return;
    }
    const modes: Array<string> = [];
    const connectionMode: string = this.connectionMode(lane);
    active.forEach((member: BackgroundMember): void => {
      for (const mode of resolveSessionModes(member.modes, connectionMode)) { if (modes.indexOf(mode) < 0) { modes.push(mode); } }
    });
    modes.sort(); const signature: string = modes.join(',');
    const first: BackgroundMember = active.find((member: BackgroundMember): boolean =>
      member.workspaceActivity) ?? active[0];
    const requestSignature = JSON.stringify([signature, first.key]);
    if (requestSignature === lane.rejectedSignature) { return; }
    if (lane.taskId >= 0 && lane.modes === signature && lane.primaryKey === first.key) {
      lane.state = lane.suspended ? 'suspended' : 'running'; return;
    }
    const revision: number = lane.revision;
    let previousId: number = -1;
    let requested: boolean = false;
    try {
      lane.state = lane.taskId < 0 ? 'requesting' : 'updating';
      const agent: WantAgent = await first.agent();
      if (this.activeMembers(lane).length === 0 || revision !== lane.revision) { return; }
      const request: backgroundTaskManager.ContinuousTaskRequest = new backgroundTaskManager.ContinuousTaskRequest();
      request.backgroundTaskModes = modes.map((mode: string): backgroundTaskManager.BackgroundTaskMode =>
        mode === 'dataTransfer' ? backgroundTaskManager.BackgroundTaskMode.MODE_DATA_TRANSFER :
          (mode === 'audioPlayback' ? backgroundTaskManager.BackgroundTaskMode.MODE_AUDIO_PLAYBACK :
            (mode === 'audioRecording' ? backgroundTaskManager.BackgroundTaskMode.MODE_AUDIO_RECORDING :
              (mode === TASK_KEEPING_MODE ? backgroundTaskManager.BackgroundTaskMode.MODE_TASK_KEEPING :
                backgroundTaskManager.BackgroundTaskMode.MODE_MULTI_DEVICE_CONNECTION))));
      // Native setters copy arrays; each mode requires the submode at the same
      // index, including repeated NORMAL entries for connection + audio.
      request.backgroundTaskSubmodes = modes.map((mode: string): backgroundTaskManager.BackgroundTaskSubmode =>
        mode === 'dataTransfer' ? backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_LIVE_VIEW_NOTIFICATION :
          backgroundTaskManager.BackgroundTaskSubmode.SUBMODE_NORMAL_NOTIFICATION);
      request.wantAgent = agent; request.combinedTaskNotification = false;
      // The OS forbids updateBackgroundRunning if either the existing or new
      // task contains dataTransfer. Make the replacement before retiring the
      // old task (API21 allows several tasks per Ability): a start refused in
      // the background, for example after a transfer ends there, keeps the old
      // task protecting the connection instead of leaving nothing.
      const replacing: boolean = lane.taskId >= 0 && (modes.indexOf('dataTransfer') >= 0 ||
        lane.modes.split(',').indexOf('dataTransfer') >= 0);
      previousId = replacing ? lane.taskId : -1;
      const updating: boolean = lane.taskId >= 0 && !replacing;
      if (updating) { request.continuousTaskId = lane.taskId; }
      requested = true;
      const result: backgroundTaskManager.ContinuousTaskNotification = updating ?
        await backgroundTaskManager.updateBackgroundRunning(context, request) :
        await backgroundTaskManager.startBackgroundRunning(context, request);
      const taskId: number = result.continuousTaskId ?? (updating ? lane.taskId : -1);
      if (taskId < 0) { lane.state = 'rejected'; return; }
      if (this.cancelled.indexOf(taskId) >= 0) {
        this.revokeMembers(lane); lane.state = 'revoked'; lane.limitedSinceNotice = true;
        if (previousId < 0) { lane.taskId = -1; lane.modes = ''; return; }
        // The old task still runs for the now dismissed members: stop it too.
        await this.reconcile(context, lane); lane.state = 'revoked'; return;
      }
      lane.taskId = taskId; lane.modes = signature; lane.primaryKey = first.key; lane.state = 'running';
      lane.suspended = false;
      this.clearReplaceRetry(lane);
      recordDiagnosticEvent('core.app', 'session_background_task', 'succeeded', 0, revision, 0, 0, modes.length);
      // An old task the system already ended needs no stop.
      if (previousId >= 0 && previousId !== taskId && this.cancelled.indexOf(previousId) < 0) {
        await this.retire(context, lane, previousId);
      }
      // A late start is still owned by this lane. The queued stop/update reconciles the latest membership.
      if (revision !== lane.revision) { await this.reconcile(context, lane); }
    } catch (error) {
      if (requested && modes.indexOf(TASK_KEEPING_MODE) >= 0 && !lane.taskKeepingRefused) {
        // PC-only mode refused (policy or a device that reports support but declines): carry the
        // connection on multiDeviceConnection instead and ask again at once.
        lane.taskKeepingRefused = true; lane.state = 'requesting';
        hilog.warn(0x0014, 'SessionBackground', 'taskKeeping refused code=' +
          (Number((error as BusinessError)?.code) || -1).toString() + '; falling back');
        await this.reconcile(context, lane);
        return;
      }
      lane.state = 'rejected'; lane.rejectedSignature = requestSignature; lane.limitedSinceNotice = true;
      // A refused replacement keeps the old task; it and a re-request after a
      // stale task ended are tried again rather than left stale until the next
      // membership change.
      if ((previousId >= 0 && lane.taskId === previousId) || lane.recovering) { this.scheduleReplaceRetry(context, lane); }
      const code: number = Number((error as BusinessError)?.code) || -1;
      hilog.warn(0x0014, 'SessionBackground', 'task request rejected code=' + code.toString() + ' modes=' + signature);
      recordDiagnosticEvent('core.app', 'session_background_task', 'failed', 0, revision, code, 0, modes.length);
    }
  }
}
