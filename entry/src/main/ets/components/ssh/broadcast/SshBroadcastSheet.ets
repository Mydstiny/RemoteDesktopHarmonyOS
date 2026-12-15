import { Palette, themePalette } from '../../../common/Theme';
import { AppRadius, AppSpace, AppType } from '../../../common/AppTokens';
import { AppBanner, AppBannerKind } from '../../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppChoiceRow } from '../../ui/AppChoiceRow';
import { AppGroup, AppGroupDivider } from '../../ui/AppGroup';
import { SlidingSegment } from '../../SlidingSegment';
import { SshSheetEmpty, SshSheetHeader } from '../SshSheetParts';
import {
  sshBroadcastTargetBlockReason,
  sshBroadcastTargetEligible,
  sshBroadcastTargetReasonText,
  SshBroadcastMode,
  SshBroadcastTargetV1
} from '../../../services/ssh/broadcast/SshBroadcastPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/**
 * High-risk, explicit multi-session input surface. It never owns native
 * sessions; the page revalidates every target before enqueueing bytes.
 */
@Component
export struct SshBroadcastSheet {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** The sheet sizes to its content and only the body scrolls past this height. */
  @Prop maxBodyHeightVp: number = 600;
  @Prop targets: Array<SshBroadcastTargetV1> = [];
  @Prop selectedHostIds: Array<string> = [];
  @Prop text: string = '';
  @Prop mode: SshBroadcastMode = 'insert';
  @Prop active: boolean = false;
  onClose: () => void = (): void => {};
  onStop: () => void = (): void => {};
  onToggleTarget: (hostId: string, selected: boolean) => void =
    (_hostId: string, _selected: boolean): void => {};
  onTextChange: (value: string) => void = (_value: string): void => {};
  onModeChange: (mode: SshBroadcastMode) => void = (_mode: SshBroadcastMode): void => {};
  onSend: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private targetSelected(hostId: string): boolean {
    return this.selectedHostIds.indexOf(hostId) >= 0;
  }

  @Builder
  private HeaderActions() {
    if (this.active) {
      AppButton({ label: t('ssh.sshbroadcastsheet.bf185b', undefined, '立即停止', this.i18nRevision),
        kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM, onTap: (): void => { this.onStop(); } })
    }
  }

  @Builder
  private TargetRows() {
    ForEach(this.targets, (target: SshBroadcastTargetV1, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      AppChoiceRow({
        title: target.label.length > 0 ? target.label :
          t('ssh.sshbroadcastsheet.01ce93', undefined, 'SSH 会话', this.i18nRevision),
        detail: sshBroadcastTargetReasonText(sshBroadcastTargetBlockReason(target)),
        selected: this.targetSelected(target.hostId),
        isEnabled: sshBroadcastTargetEligible(target),
        multiple: true,
        onTap: (): void => { this.onToggleTarget(target.hostId, !this.targetSelected(target.hostId)); }
      })
    }, (target: SshBroadcastTargetV1): string => target.hostId)
    if (this.targets.length === 0) {
      SshSheetEmpty({ symbol: $r('sys.symbol.rectangle_on_rectangle'),
        message: t('ssh.sshbroadcastsheet.39c27e', undefined, '没有可用的 SSH 会话，请先连接至少一个标签', this.i18nRevision) })
    }
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: t('ssh.sshbroadcastsheet.83e31b', undefined, '广播输入', this.i18nRevision),
        subtitle: t('ssh.sshbroadcastsheet.49b291', undefined, '同一段内容发到多个会话 · 最多 16 个', this.i18nRevision),
        trailing: (): void => { this.HeaderActions() },
        onClose: (): void => { this.onClose(); }
      })
      Scroll() {
        Column({ space: AppSpace.xl }) {
          AppGroup({ title: t('ssh.sshbroadcastsheet.619a5b', undefined, '发送到', this.i18nRevision),
            footer: t('ssh.sshbroadcastsheet.26a4d3', undefined,
              '正在认证、输入密码、运行全屏程序或已断开的会话不会收到内容', this.i18nRevision) }) {
            this.TargetRows()
          }
          Column({ space: AppSpace.md }) {
            TextArea({ text: this.text,
              placeholder: t('ssh.sshbroadcastsheet.8ddecb', undefined, '输入要发送的内容', this.i18nRevision) })
              .constraintSize({ minHeight: 88, maxHeight: 180 }).fontSize(AppType.body.size).fontFamily('monospace')
              .fontColor(this.pal().text).placeholderColor(this.pal().text3).caretColor(this.accentColor)
              .backgroundColor(this.pal().surface).borderRadius(AppRadius.lg)
              .padding(AppSpace.lg).enableAutoFill(false)
              .onChange((value: string): void => { this.onTextChange(value.slice(0, 4096)); })
            SlidingSegment({
              labels: [t('ssh.sshbroadcastsheet.684965', undefined, '只插入', this.i18nRevision),
                t('ssh.sshbroadcastsheet.ae1109', undefined, '插入并执行', this.i18nRevision)],
              selected: this.mode === 'execute' ? 1 : 0,
              itemHeight: 38, radius: 19,
              onSelect: (index: number): void => { this.onModeChange(index === 1 ? 'execute' : 'insert'); }
            })
          }.width('100%')
          if (this.mode === 'execute') {
            AppBanner({ kind: AppBannerKind.WARNING,
              title: t('ssh.ui.broadcast_execute', undefined, '内容会在每个会话里立即执行，无法撤回', this.i18nRevision) })
          }
          AppButton({
            label: t('ssh.ui.broadcast_send', [{ key: 'count', value: this.selectedHostIds.length.toString() }],
              '发送到 {count} 个会话', this.i18nRevision),
            kind: this.mode === 'execute' ? AppButtonKind.DANGER : AppButtonKind.PRIMARY,
            buttonSize: AppButtonSize.LG, stretch: true,
            isEnabled: this.selectedHostIds.length > 0 && this.text.trim().length > 0,
            onTap: (): void => { this.onSend(); }
          })
        }.width('100%').padding({ bottom: AppSpace.xxl })
      }
      .width('100%').constraintSize({ maxHeight: Math.max(160, this.maxBodyHeightVp) }).align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
