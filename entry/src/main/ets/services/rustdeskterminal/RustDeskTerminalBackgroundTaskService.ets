import { common, wantAgent, WantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SessionBackgroundCoordinator } from '../SessionBackgroundCoordinator';
import { tr } from '../i18n/I18nService';
import {
  RUSTDESK_TERMINAL_NOTIFICATION_TITLE,
  rustDeskTerminalBackgroundKey,
  rustDeskTerminalNotificationText
} from './RustDeskTerminalBackgroundPolicy';

const TAG: string = 'RustDeskTerminalBgTask';
const DOMAIN: number = 0x0016;
const NOTIFICATION_ID: number = 606100;

interface ActiveTask {
  context: common.UIAbilityContext;
  sessionId: number;
  key: string;
}

/**
 * Members `rdterm:<id>` of the shared background lane for running native terminals. This service owns its member
 * records; SessionBackgroundCoordinator owns the OS task. Nothing about a terminal (host, address, output) is put in
 * the notification or the want parameters beyond the session id.
 */
export class RustDeskTerminalBackgroundTaskService {
  private static instance: RustDeskTerminalBackgroundTaskService | null = null;
  private readonly tasks: Map<string, ActiveTask> = new Map<string, ActiveTask>();
  private requestSequence: number = 0;
  private notificationTail: Promise<void> = Promise.resolve();

  static getInstance(): RustDeskTerminalBackgroundTaskService {
    if (RustDeskTerminalBackgroundTaskService.instance === null) {
      RustDeskTerminalBackgroundTaskService.instance = new RustDeskTerminalBackgroundTaskService();
    }
    return RustDeskTerminalBackgroundTaskService.instance;
  }

  async start(context: common.UIAbilityContext, sessionId: number): Promise<boolean> {
    const key: string = rustDeskTerminalBackgroundKey(sessionId);
    if (key === '') { return false; }
    const task: ActiveTask = { context: context, sessionId: sessionId, key: key };
    this.tasks.set(key, task);
    const coordinator: SessionBackgroundCoordinator = SessionBackgroundCoordinator.getInstance();
    const started: boolean = await coordinator.acquire(context, key, ['multiDeviceConnection'],
      async (): Promise<WantAgent> => {
        const parameters: Record<string, Object> = {};
        parameters['rustDeskTerminalSessionId'] = sessionId;
        return wantAgent.getWantAgent({
          wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: 'EntryAbility', parameters }],
          actionType: wantAgent.OperationType.START_ABILITY,
          requestCode: this.nextRequestCode(),
          wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
      });
    // A stop (or an account switch) that came while the start was pending wins: nothing is resurrected.
    if (this.tasks.get(key) !== task) {
      if (started) { await coordinator.release(context, key); }
      return false;
    }
    await this.publishAggregateNotification();
    return started;
  }

  async stopSession(sessionId: number): Promise<void> {
    const key: string = rustDeskTerminalBackgroundKey(sessionId);
    const task: ActiveTask | undefined = this.tasks.get(key);
    if (task === undefined) { return; }
    this.tasks.delete(key);
    await SessionBackgroundCoordinator.getInstance().release(task.context, key);
    await this.publishAggregateNotification();
  }

  /** Account switch: every member goes, and late start completions cannot bring one back. */
  async stopAllSessionTasks(): Promise<void> {
    const tasks: ActiveTask[] = Array.from(this.tasks.values());
    this.tasks.clear();
    const coordinator: SessionBackgroundCoordinator = SessionBackgroundCoordinator.getInstance();
    await Promise.all(tasks.map((task: ActiveTask): Promise<void> => coordinator.release(task.context, task.key)));
    await this.publishAggregateNotification();
  }

  has(sessionId: number): boolean {
    return this.tasks.has(rustDeskTerminalBackgroundKey(sessionId));
  }

  count(): number {
    return this.tasks.size;
  }

  private running(task: ActiveTask): boolean {
    return SessionBackgroundCoordinator.getInstance().running(task.context, task.key);
  }

  private publishAggregateNotification(): Promise<void> {
    const pending: Promise<void> = this.notificationTail.then((): Promise<void> => this.publishLatestNotification());
    this.notificationTail = pending.catch((): void => {});
    return pending;
  }

  private async publishLatestNotification(): Promise<void> {
    const tasks: ActiveTask[] = Array.from(this.tasks.values());
    if (tasks.length === 0) {
      try { await notificationManager.cancel(NOTIFICATION_ID); } catch (_err) { /* best effort */ }
      return;
    }
    let running: number = 0;
    for (let i = 0; i < tasks.length; i++) { if (this.running(tasks[i])) { running++; } }
    const request: notificationManager.NotificationRequest = {
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: tr(RUSTDESK_TERMINAL_NOTIFICATION_TITLE),
          text: rustDeskTerminalNotificationText(running, tasks.length - running)
        }
      },
      id: NOTIFICATION_ID,
      notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
      tapDismissed: false,
      isAlertOnce: true
    };
    try {
      await notificationManager.publish(request);
    } catch (_err) {
      hilog.warn(DOMAIN, TAG, 'terminal notification publish failed');
    }
  }

  private nextRequestCode(): number {
    this.requestSequence = (this.requestSequence + 1) % 10000;
    return NOTIFICATION_ID + this.requestSequence;
  }
}
