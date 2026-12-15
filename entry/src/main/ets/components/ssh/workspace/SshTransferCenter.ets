import { appUiButtonFill } from '../../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { SlidingSegment } from '../../SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { SshSheetEmpty, SshSheetHeader } from '../SshSheetParts';
import {
  SshTransferCenterAction,
  SshTransferCenterFilter,
  SshTransferCenterSummary,
  SshTransferCenterTaskView
} from '../../../services/ssh/sftp/SshTransferCenterPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

const FILTERS: SshTransferCenterFilter[] = ['all', 'active', 'attention', 'completed'];

/** Path-free task projection for the process-wide SSH transfer store. */
@Component
export struct SshTransferCenter {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** The sheet sizes to its content and only the list scrolls past this height. */
  @Prop maxBodyHeightVp: number = 600;
  @Prop tasks: Array<SshTransferCenterTaskView> = [];
  @Prop summary: SshTransferCenterSummary = { total: 0, active: 0, attention: 0, completed: 0 };
  onClose: () => void = (): void => {};
  onAction: (taskId: string, action: SshTransferCenterAction) => void =
    (_taskId: string, _action: SshTransferCenterAction): void => {};

  @State filter: SshTransferCenterFilter = 'all';

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private filterLabel(filter: SshTransferCenterFilter): string {
    if (filter === 'active') { return t('ssh.sshtransfercenter.6f1972', undefined, '进行中', this.i18nRevision); }
    if (filter === 'attention') { return t('ssh.sshtransfercenter.ed5909', undefined, '需处理', this.i18nRevision); }
    if (filter === 'completed') { return t('ssh.sshtransfercenter.203913', undefined, '已结束', this.i18nRevision); }
    return t('ssh.sshtransfercenter.778fc8', undefined, '全部', this.i18nRevision);
  }

  private filteredTasks(): Array<SshTransferCenterTaskView> {
    if (this.filter === 'all') { return this.tasks; }
    return this.tasks.filter((task: SshTransferCenterTaskView): boolean => {
      if (this.filter === 'active') {
        return !task.canClear && !task.canRetry && task.stage !== 'paused';
      }
      if (this.filter === 'attention') {
        return task.canRetry || task.stage === 'paused';
      }
      return task.canClear;
    });
  }

  private filterCounts(): number[] {
    return [this.summary.total, this.summary.active, this.summary.attention, this.summary.completed];
  }

  private filterLabels(): string[] {
    return FILTERS.map((filter: SshTransferCenterFilter, index: number): string => {
      const count: number = this.filterCounts()[index];
      return this.filterLabel(filter) + (count > 0 ? ' ' + count.toString() : '');
    });
  }

  private stageColor(task: SshTransferCenterTaskView): string {
    if (task.canRetry) { return this.pal().danger; }
    return task.stage === 'paused' ? this.pal().warning : this.pal().text2;
  }

  private progressColor(task: SshTransferCenterTaskView): string {
    if (task.canRetry) { return this.pal().danger; }
    if (task.stage === 'paused') { return this.pal().warning; }
    return task.canClear ? this.pal().success : appUiButtonFill(this.accentColor);
  }

  private act(task: SshTransferCenterTaskView, action: SshTransferCenterAction): void {
    this.onAction(task.taskId, action);
  }

  @Builder
  private TaskRow(task: SshTransferCenterTaskView) {
    Column({ space: AppSpace.md }) {
      Row({ space: AppSpace.md }) {
        Column({ space: AppSpace.xxs }) {
          Text(task.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.CENTER)
          Row() {
            Text(task.hostAlias + ' · ' + task.directionLabel + ' · ').fontSize(AppType.caption.size)
              .fontColor(this.pal().text2).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(task.stageLabel).fontSize(AppType.caption.size).fontColor(this.stageColor(task)).maxLines(1)
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Text(task.progressLabel).fontSize(AppType.caption.size).fontColor(this.pal().text2).fontFeature('"tnum" on')
      }.width('100%')
      Progress({ value: Math.floor(task.progress * 100), total: 100, type: ProgressType.Linear })
        .width('100%').style({ strokeWidth: 4 }).color(this.progressColor(task)).backgroundColor(this.pal().surface)
        .animation(AppMotion.ease(AppMotion.quick))
      if (task.canPause || task.canResume || task.canRetry || task.canCancel || task.canClear) {
        Row({ space: AppSpace.md }) {
          if (task.canPause) {
            AppButton({ label: t('ssh.sshtransfercenter.130448', undefined, '暂停', this.i18nRevision),
              kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM, onTap: (): void => { this.act(task, 'pause'); } })
          }
          if (task.canResume) {
            AppButton({ label: t('ssh.sshconnectionpreflightsheet.1fc1af', undefined, '继续', this.i18nRevision),
              kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, onTap: (): void => { this.act(task, 'resume'); } })
          }
          if (task.canRetry) {
            AppButton({ label: t('ssh.sshkeyinstallsheet.e2d53a', undefined, '重试', this.i18nRevision),
              kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, onTap: (): void => { this.act(task, 'retry'); } })
          }
          if (task.canCancel) {
            AppButton({ label: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision),
              kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM, onTap: (): void => { this.act(task, 'cancel'); } })
          }
          if (task.canClear) {
            AppButton({ label: t('ssh.sshtransfercenter.1e31cf', undefined, '清除记录', this.i18nRevision),
              kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM, onTap: (): void => { this.act(task, 'clear'); } })
          }
        }.width('100%').justifyContent(FlexAlign.End)
      }
    }
    .width('100%').padding(AppSpace.lg)
    .borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
    .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: t('ssh.sshtransfercenter.ba12ec', undefined, '传输中心', this.i18nRevision),
        subtitle: t('ssh.sshtransfercenter.3f8f87', undefined, '关闭终端标签不会取消传输', this.i18nRevision),
        onClose: (): void => { this.onClose(); }
      })
      SlidingSegment({
        labels: this.filterLabels(),
        selected: FILTERS.indexOf(this.filter),
        itemHeight: 36, radius: 18,
        onSelect: (index: number): void => { this.filter = FILTERS[index]; }
      })
      if (this.filteredTasks().length === 0) {
        SshSheetEmpty({ symbol: $r('sys.symbol.folder'),
          message: t('ssh.sshtransfercenter.14ac3e', undefined, '没有传输任务', this.i18nRevision) })
      } else {
        List({ space: AppSpace.md }) {
          ForEach(this.filteredTasks(), (task: SshTransferCenterTaskView): void => {
            ListItem() { this.TaskRow(task) }
          }, (task: SshTransferCenterTaskView): string => task.taskId)
        }
        .width('100%').height('auto').constraintSize({ maxHeight: Math.max(160, this.maxBodyHeightVp) })
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
        .contentEndOffset(AppSpace.xxl)
      }
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
