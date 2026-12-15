import { Palette, themePalette } from '../../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType } from '../../../common/AppTokens';
import { AppSettingsSwitchRow } from '../../AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppGroup, AppGroupDivider } from '../../ui/AppGroup';
import { AppIconButton, AppIconTone } from '../../ui/AppIconButton';
import { SshSheetEmpty, SshSheetHeader, SshSheetSearch } from '../SshSheetParts';
import {
  SshSessionLogDocumentV1,
  SshSessionLogSearchHitV1
} from '../../../services/ssh/log/SshSessionLogPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/**
 * Local SSH session-log surface. It only renders sanitized policy output and
 * emits actions; persistence and export authorization stay in SshTerminal.
 */
@Component
export struct SshSessionLogSheet {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** The sheet sizes to its content and only the body scrolls past this height. */
  @Prop maxBodyHeightVp: number = 600;
  @Prop document: SshSessionLogDocumentV1;
  @Prop results: Array<SshSessionLogSearchHitV1>;
  @Prop ready: boolean = false;
  @Prop readOnly: boolean = false;
  @Prop hostLabel: string = '';
  @Prop query: string = '';
  @State bookmarkNote: string = '';
  onClose: () => void = (): void => {};
  onSearchChange: (value: string) => void = (_value: string): void => {};
  onToggleEnabled: (value: boolean) => void = (_value: boolean): void => {};
  onTogglePaused: (value: boolean) => void = (_value: boolean): void => {};
  onToggleBookmark: (hit: SshSessionLogSearchHitV1, note: string) => void =
    (_hit: SshSessionLogSearchHitV1, _note: string): void => {};
  onExport: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private directionLabel(direction: string): string {
    return direction === 'input' ? t('ssh.ui.log_input', undefined, '输入', this.i18nRevision) :
      t('ssh.ui.log_output', undefined, '输出', this.i18nRevision);
  }

  private emptyMessage(): string {
    if (!this.ready) { return t('ssh.sshsessionlogsheet.ab1ed5', undefined, '加密存储未解锁，日志功能已禁用', this.i18nRevision); }
    if (this.readOnly) {
      return t('ssh.sshsessionlogsheet.4b080f', undefined, '加密已关闭：已有日志可以查看，新内容不再记录。', this.i18nRevision);
    }
    return t('ssh.sshsessionlogsheet.4f54b2', undefined, '没有匹配的日志', this.i18nRevision);
  }

  @Builder
  private HeaderActions() {
    AppButton({ label: t('ssh.sshsessionlogsheet.a2ce7c', undefined, '保存日志', this.i18nRevision),
      kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
      isEnabled: this.document.chunks.length > 0, onTap: (): void => { this.onExport(); } })
  }

  @Builder
  private SettingRows() {
    AppSettingsSwitchRow({
      title: t('ssh.sshsessionlogsheet.d8ffd9', undefined, '记录会话日志', this.i18nRevision),
      detail: t('ssh.sshsessionlogsheet.c61457', undefined, '只在本机加密保存；认证、输入密码和全屏程序运行时自动暂停', this.i18nRevision),
      isOn: this.document.settings.enabled,
      onChange: (value: boolean): void => { this.onToggleEnabled(value); } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({
      title: t('ssh.sshsessionlogsheet.29483f', undefined, '暂停记录', this.i18nRevision),
      detail: t('ssh.sshsessionlogsheet.c565ee', undefined, '暂停期间不写入新内容，已有日志仍可搜索', this.i18nRevision),
      isOn: this.document.settings.paused, isEnabled: this.document.settings.enabled,
      onChange: (value: boolean): void => { this.onTogglePaused(value); } })
  }

  @Builder
  private ResultRows() {
    ForEach(this.results.slice(0, 80), (hit: SshSessionLogSearchHitV1, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      Row({ space: AppSpace.md }) {
        Column({ space: AppSpace.xxs }) {
          Text(hit.record.text).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
            .fontFamily('monospace').fontColor(this.pal().text).maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(new Date(hit.record.timestamp).toLocaleTimeString() + ' · ' + this.directionLabel(hit.record.direction))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFeature('"tnum" on')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        AppIconButton({
          symbol: hit.bookmarked ? $r('sys.symbol.bookmark_fill') : $r('sys.symbol.bookmark'),
          label: hit.bookmarked ? t('ssh.sshsessionlogsheet.1deb7a', undefined, '取消书签', this.i18nRevision) :
            t('ssh.sshsessionlogsheet.820f5b', undefined, '加书签', this.i18nRevision),
          tone: hit.bookmarked ? AppIconTone.ACCENT : AppIconTone.PLAIN, selected: hit.bookmarked,
          onTap: (): void => {
            this.onToggleBookmark(hit, this.bookmarkNote.slice(0, 256));
            this.bookmarkNote = '';
          } })
      }
      .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.lg, right: AppSpace.sm, top: AppSpace.sm, bottom: AppSpace.sm })
    }, (hit: SshSessionLogSearchHitV1): string => hit.record.id + (hit.bookmarked ? '1' : '0'))
    if (this.results.length === 0) {
      SshSheetEmpty({ symbol: $r('sys.symbol.doc_text'), message: this.emptyMessage() })
    }
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: t('ssh.sshsessionlogsheet.21bdf8', undefined, '会话日志', this.i18nRevision),
        subtitle: this.hostLabel.length > 0 ? this.hostLabel :
          t('ssh.sshsessionlogsheet.bac586', undefined, '本机加密保存，默认关闭', this.i18nRevision),
        trailing: (): void => { this.HeaderActions() },
        onClose: (): void => { this.onClose(); }
      })
      SshSheetSearch({ text: this.query,
        placeholder: t('ssh.sshsessionlogsheet.a7254b', undefined, '搜索当前主机的日志', this.i18nRevision),
        onChange: (value: string): void => { this.onSearchChange(value); } })
      Scroll() {
        Column({ space: AppSpace.xl }) {
          AppGroup() { this.SettingRows() }
          if (this.results.length > 0) {
            TextInput({ text: this.bookmarkNote,
              placeholder: t('ssh.sshsessionlogsheet.ee1a46', undefined, '书签备注（可选）', this.i18nRevision) })
              .width('100%').height(AppSize.minTouchTarget).fontSize(AppType.body.size).fontColor(this.pal().text)
              .placeholderColor(this.pal().text3).caretColor(this.accentColor)
              .backgroundColor(this.pal().surface).borderRadius(AppRadius.lg).enableAutoFill(false)
              .onChange((value: string): void => { this.bookmarkNote = value.slice(0, 256); })
          }
          AppGroup({ title: t('ssh.sshsessionlogsheet.f524c4', undefined, '日志', this.i18nRevision) }) { this.ResultRows() }
        }.width('100%').padding({ bottom: AppSpace.xxl })
      }
      .width('100%').constraintSize({ maxHeight: Math.max(160, this.maxBodyHeightVp) }).align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
