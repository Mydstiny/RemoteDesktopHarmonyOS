import { LengthMetrics } from '@kit.ArkUI';
import { appUiLayer } from '../../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../../common/AppTokens';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { AppSettingsSwitchRow } from '../../AppSettingsSwitchRow';
import { SlidingSegment } from '../../SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppFormField } from '../../ui/AppFormField';
import { AppGroup, AppGroupDivider } from '../../ui/AppGroup';
import { AppIconButton } from '../../ui/AppIconButton';
import { SshSheetEmpty, SshSheetHeader, SshSheetSearch } from '../SshSheetParts';
import { util } from '@kit.ArkTS';
import {
  buildSshQuickCommandSnippet,
  renderSshSnippet,
  snippetVisibleForScope,
  SshCommandHistoryV1,
  SshProductivityDocumentV1,
  SshProductivitySettingsV1,
  SshSnippetV1,
  SshSnippetVariableV1,
  SshSnippetValue,
  sshSnippetEditableAsQuickCommand
} from '../../../services/ssh/productivity/SshProductivityPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/**
 * Local-only SSH productivity surface. It emits semantic insert actions; it
 * never owns a session, writes preferences, or persists variable values.
 */
@Component
export struct SshProductivitySheet {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop maxBodyHeightVp: number = 600;
  @Prop document: SshProductivityDocumentV1;
  @Prop ready: boolean = false;
  @Prop connected: boolean = false;
  @Prop advancedEnabled: boolean = false;
  @Prop hostId: string = '';
  @Prop hostLabel: string = '';
  @Prop groupId: string = '';
  @Prop query: string = '';
  @Prop sessionLogsEnabled: boolean = false;
  @Prop broadcastEnabled: boolean = false;
  onClose: () => void = (): void => {};
  onSearchChange: (value: string) => void = (_value: string): void => {};
  onInsertSnippet: (snippet: SshSnippetV1, values: Array<SshSnippetValue>) => void =
    (_snippet: SshSnippetV1, _values: Array<SshSnippetValue>): void => {};
  onInsertHistory: (command: string) => void = (_command: string): void => {};
  onUpsertSnippet: (snippet: SshSnippetV1) => boolean = (_snippet: SshSnippetV1): boolean => false;
  onRemoveSnippet: (snippetId: string) => boolean = (_snippetId: string): boolean => false;
  onToggleHistory: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onToggleCompletion: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onToggleCompletionNotification: (enabled: boolean) => void =
    (_enabled: boolean): void => {};
  onToggleShellIntegration: (enabled: boolean) => void = (_enabled: boolean): void => {};
  onSetStartup: (snippetId: string, enabled: boolean) => boolean =
    (_snippetId: string, _enabled: boolean): boolean => true;
  onOpenSessionLog: () => void = (): void => {};
  onOpenBroadcast: () => void = (): void => {};

  @State selectedSnippetId: string = '';
  @State variableValues: Array<SshSnippetValue> = [];
  @State startupOverrideId: string = '';
  @State startupOverrideValue: boolean = false;
  @State quickEditorVisible: boolean = false;
  @State quickEditorId: string = '';
  @State quickEditorTitle: string = '';
  @State quickEditorCommand: string = '';
  @State quickEditorHostOnly: boolean = false;
  @State quickEditorError: string = '';
  @State quickRemoveConfirmId: string = '';
  @State private hoveredId: string = '';
  private quickCommandSequence: number = 0;

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  aboutToDisappear(): void {
    this.clearQuickCommandDraft();
    this.selectedSnippetId = '';
    this.variableValues = [];
    this.startupOverrideId = '';
    this.startupOverrideValue = false;
  }

  private visibleSnippets(): Array<SshSnippetV1> {
    const token: string = this.query.trim().toLowerCase().slice(0, 256);
    const result: Array<SshSnippetV1> = [];
    for (let index: number = 0; index < this.document.snippets.length; index++) {
      const snippet: SshSnippetV1 = this.document.snippets[index];
      if (!snippetVisibleForScope(snippet, this.hostId, this.groupId)) { continue; }
      const haystack: string = (snippet.title + ' ' + snippet.description + ' ' +
        snippet.template).toLowerCase();
      if (token.length === 0 || haystack.indexOf(token) >= 0) { result.push(snippet); }
    }
    return result;
  }

  private visibleHistory(): Array<SshCommandHistoryV1> {
    const token: string = this.query.trim().toLowerCase().slice(0, 256);
    const result: Array<SshCommandHistoryV1> = [];
    for (let index: number = this.document.history.length - 1; index >= 0; index--) {
      const item: SshCommandHistoryV1 = this.document.history[index];
      if (item.hostId !== this.hostId.trim()) { continue; }
      if (token.length === 0 || item.command.toLowerCase().indexOf(token) >= 0) {
        result.push(item);
      }
      if (result.length >= 100) { break; }
    }
    return result;
  }

  private selectedSnippet(): SshSnippetV1 | null {
    for (let index: number = 0; index < this.document.snippets.length; index++) {
      if (this.document.snippets[index].id === this.selectedSnippetId) {
        return this.document.snippets[index];
      }
    }
    return null;
  }

  private toggleSnippet(snippet: SshSnippetV1): void {
    if (this.selectedSnippetId === snippet.id) {
      this.selectedSnippetId = '';
      this.quickRemoveConfirmId = '';
      return;
    }
    this.selectSnippet(snippet);
  }

  private selectSnippet(snippet: SshSnippetV1): void {
    this.selectedSnippetId = snippet.id;
    this.quickRemoveConfirmId = '';
    this.variableValues = snippet.variables.map((variable): SshSnippetValue => ({
      name: variable.name,
      value: variable.defaultValue,
      secret: variable.secretRef.length > 0
    }));
  }

  private beginNewQuickCommand(): void {
    this.clearQuickCommandDraft();
    this.quickEditorVisible = true;
  }

  private beginEditQuickCommand(snippet: SshSnippetV1): void {
    if (!sshSnippetEditableAsQuickCommand(snippet)) { return; }
    this.quickEditorId = snippet.id;
    this.quickEditorTitle = snippet.title;
    this.quickEditorCommand = snippet.template;
    this.quickEditorHostOnly = snippet.scope === 'host';
    this.quickEditorError = '';
    this.quickRemoveConfirmId = '';
    this.quickEditorVisible = true;
  }

  private cancelQuickCommandEdit(): void {
    this.clearQuickCommandDraft();
  }

  private clearQuickCommandDraft(): void {
    this.quickEditorVisible = false;
    this.quickEditorId = '';
    this.quickEditorTitle = '';
    this.quickEditorCommand = '';
    this.quickEditorHostOnly = false;
    this.quickEditorError = '';
    this.quickRemoveConfirmId = '';
  }

  private saveQuickCommand(): void {
    if (!this.ready) {
      this.quickEditorError = t('ssh.sshproductivitysheet.9ed42e', undefined, '本地存储尚未就绪', this.i18nRevision);
      return;
    }
    const snippet: SshSnippetV1 | null = buildSshQuickCommandSnippet({
      id: this.quickEditorId.length > 0 ? this.quickEditorId :
        'quick-' + util.generateRandomUUID(true),
      title: this.quickEditorTitle,
      command: this.quickEditorCommand,
      scope: this.quickEditorHostOnly ? 'host' : 'global',
      hostId: this.hostId
    }, Date.now(), ++this.quickCommandSequence);
    if (snippet === null) {
      this.quickEditorError = this.quickEditorHostOnly && this.hostId.trim().length === 0 ?
        t('ssh.sshproductivitysheet.793ca8', undefined, '当前没有可选的 SSH 主机', this.i18nRevision) : t('ssh.sshproductivitysheet.2e1b3b', undefined, '请填写名称和单行命令（不支持控制字符）', this.i18nRevision);
      return;
    }
    if (!this.onUpsertSnippet(snippet)) {
      this.quickEditorError = this.document.snippets.length >= 200 ?
        t('ssh.sshproductivitysheet.e187f6', undefined, '常用命令已达到 200 条上限，请先删除不再使用的命令', this.i18nRevision) :
        t('ssh.sshproductivitysheet.aa4873', undefined, '保存失败，请检查本地存储；若已启用加密，请先解锁', this.i18nRevision);
      return;
    }
    this.selectedSnippetId = snippet.id;
    this.variableValues = [];
    this.clearQuickCommandDraft();
  }

  private requestRemoveQuickCommand(snippet: SshSnippetV1): void {
    if (!sshSnippetEditableAsQuickCommand(snippet)) { return; }
    if (this.quickRemoveConfirmId !== snippet.id) {
      this.quickRemoveConfirmId = snippet.id;
      return;
    }
    if (this.onRemoveSnippet(snippet.id)) {
      this.selectedSnippetId = '';
      this.variableValues = [];
      this.clearQuickCommandDraft();
    }
  }

  private updateVariable(name: string, value: string): void {
    this.variableValues = this.variableValues.map((item: SshSnippetValue): SshSnippetValue =>
      item.name === name ? { name: item.name, value, secret: item.secret } : item);
  }

  private previewText(): string {
    const snippet: SshSnippetV1 | null = this.selectedSnippet();
    if (snippet === null) { return ''; }
    return renderSshSnippet(snippet, this.variableValues).preview;
  }

  private snippetCanInsert(): boolean {
    const snippet: SshSnippetV1 | null = this.selectedSnippet();
    return snippet !== null && renderSshSnippet(snippet, this.variableValues).ok;
  }

  private startupEnabled(snippet: SshSnippetV1): boolean {
    if (this.startupOverrideId === snippet.id) { return this.startupOverrideValue; }
    for (let index: number = 0; index < this.document.startupCommands.length; index++) {
      const item = this.document.startupCommands[index];
      if (item.hostId === this.hostId.trim() && item.snippetId === snippet.id) {
        return item.enabled;
      }
    }
    return false;
  }

  private scopeLabel(snippet: SshSnippetV1): string {
    if (snippet.scope === 'host') { return t('ssh.sshproductivitysheet.50938d', undefined, '仅当前主机', this.i18nRevision); }
    if (snippet.scope === 'group') { return t('ssh.ui.scope_group', undefined, '同分组主机', this.i18nRevision); }
    return t('ssh.sshproductivitysheet.1f822f', undefined, '全部 SSH 主机', this.i18nRevision);
  }

  @Builder
  private QuickCommandEditor() {
    Column({ space: AppSpace.xl }) {
      AppFormField({ label: t('ssh.ui.command_name', undefined, '名称', this.i18nRevision),
        value: this.quickEditorTitle, maxLength: 120,
        placeholder: t('ssh.sshproductivitysheet.8883ab', undefined, '例如：查看磁盘占用', this.i18nRevision),
        onChange: (value: string): void => {
          this.quickEditorTitle = value.slice(0, 120);
          this.quickEditorError = '';
        } })
      Column({ space: AppSpace.sm }) {
        Text(t('ssh.ui.command_text', undefined, '命令', this.i18nRevision)).fontSize(AppType.footnote.size)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text2).width('100%')
        TextArea({ text: this.quickEditorCommand,
          placeholder: t('ssh.sshproductivitysheet.a02016', undefined, '输入一条命令', this.i18nRevision) })
          .constraintSize({ minHeight: 88, maxHeight: 180 }).fontSize(AppType.body.size).fontFamily('monospace')
          .fontColor(this.pal().text).placeholderColor(this.pal().text3).caretColor(this.accentColor)
          .backgroundColor(this.pal().surface).borderRadius(AppRadius.md).padding(AppSpace.lg)
          .enableAutoFill(false)
          .onChange((value: string): void => {
            this.quickEditorCommand = value.slice(0, 4096);
            this.quickEditorError = '';
          })
        Text(t('ssh.sshproductivitysheet.dc41ca', undefined, '使用时只插入到终端，不会自动执行', this.i18nRevision))
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3).width('100%')
      }.width('100%')
      Column({ space: AppSpace.sm }) {
        Text(t('ssh.sshproductivitysheet.f0225b', undefined, '使用范围', this.i18nRevision)).fontSize(AppType.footnote.size)
          .fontWeight(AppWeight.medium).fontColor(this.pal().text2).width('100%')
        SlidingSegment({
          labels: [t('ssh.sshproductivitysheet.1f822f', undefined, '全部 SSH 主机', this.i18nRevision),
            t('ssh.sshproductivitysheet.50938d', undefined, '仅当前主机', this.i18nRevision)],
          selected: this.quickEditorHostOnly ? 1 : 0,
          disabled: this.hostId.trim().length > 0 ? [] : [1],
          itemHeight: 38, radius: 19,
          onSelect: (index: number): void => { this.quickEditorHostOnly = index === 1; }
        })
      }.width('100%')
      if (this.quickEditorError.length > 0) {
        Text(this.quickEditorError).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().danger).width('100%')
      }
      Row({ space: AppSpace.lg }) {
        AppButton({ label: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.cancelQuickCommandEdit(); } }).layoutWeight(1)
        AppButton({ label: t('ssh.sshproductivitysheet.7195b0', undefined, '保存', this.i18nRevision),
          buttonSize: AppButtonSize.LG, stretch: true, isEnabled: this.ready,
          onTap: (): void => { this.saveQuickCommand(); } }).layoutWeight(1)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private SnippetRows() {
    ForEach(this.visibleSnippets(), (snippet: SshSnippetV1, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      Column() {
        Row({ space: AppSpace.md }) {
          Column({ space: AppSpace.xxs }) {
            Text(snippet.title).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
              .fontColor(this.pal().text).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(snippet.template).fontSize(AppType.caption.size).fontFamily('monospace').fontColor(this.pal().text2)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            if (snippet.scope !== 'global') {
              Text(this.scopeLabel(snippet)).fontSize(AppType.caption.size).fontColor(this.pal().text3).maxLines(1)
            }
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          if (snippet.variables.length === 0) {
            AppButton({ label: t('ssh.sshproductivitysheet.022bf3', undefined, '插入', this.i18nRevision),
              kind: AppButtonKind.TONAL, buttonSize: AppButtonSize.SM, isEnabled: this.ready && this.connected,
              a11yLabel: t('ssh.sshproductivitysheet.5b3dd7', undefined, '插入到终端', this.i18nRevision) + ' ' + snippet.title,
              onTap: (): void => { this.onInsertSnippet(snippet, []); } })
          }
          SymbolGlyph(this.selectedSnippetId === snippet.id ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(AppSize.iconSm).fontColor([this.pal().text3]).accessibilityLevel('no')
        }
        .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
        .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
        .backgroundColor(this.hoveredId === snippet.id ? appUiLayer(this.pal().card, this.pal().hoverOverlay) :
          Color.Transparent)
        .onHover((hover: boolean): void => {
          if (hover) { this.hoveredId = snippet.id; } else if (this.hoveredId === snippet.id) { this.hoveredId = ''; }
        })
        .focusable(true)
        .onClick((): void => { this.toggleSnippet(snippet); })
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .accessibilityText(t('ssh.sshproductivitysheet.8ccefa', undefined, '展开命令 ', this.i18nRevision) + snippet.title)
        if (this.selectedSnippetId === snippet.id) { this.SnippetEditor(snippet) }
      }.width('100%')
    }, (snippet: SshSnippetV1): string => snippet.id + ':' + snippet.title + ':' + snippet.template)
    if (this.visibleSnippets().length === 0) {
      SshSheetEmpty({ symbol: $r('sys.symbol.doc_text'),
        message: !this.ready ? t('ssh.sshproductivitysheet.4972dc', undefined, '本地存储不可用；若已启用加密，请先解锁', this.i18nRevision) :
          this.query.trim().length > 0 ? t('ssh.ui.no_match', undefined, '没有匹配的命令', this.i18nRevision) :
          t('ssh.sshproductivitysheet.90c262', undefined, '还没有常用命令，点「新建」添加', this.i18nRevision) })
    }
  }

  @Builder
  private SnippetEditor(snippet: SshSnippetV1) {
    Column({ space: AppSpace.lg }) {
      if (snippet.description.length > 0) {
        Text(snippet.description).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
          .fontColor(this.pal().text2).width('100%')
      }
      ForEach(snippet.variables, (variable: SshSnippetVariableV1): void => {
        AppFormField({ label: variable.label, secure: variable.secretRef.length > 0,
          value: this.variableValues.find((item: SshSnippetValue): boolean => item.name === variable.name)?.value ?? '',
          onChange: (value: string): void => { this.updateVariable(variable.name, value); } })
      }, (variable: SshSnippetVariableV1): string => variable.name)
      if (snippet.variables.length > 0) {
        Text(this.previewText().length > 0 ? this.previewText() :
          t('ssh.sshproductivitysheet.e0c219', undefined, '填写上面的内容后在这里预览', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontFamily('monospace').fontColor(this.pal().text)
          .maxLines(4).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').padding(AppSpace.lg).borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
      }
      if (this.advancedEnabled && !snippet.insertOnly) {
        AppSettingsSwitchRow({
          title: t('ssh.sshproductivitysheet.187d9e', undefined, '连接后自动执行', this.i18nRevision),
          isOn: this.startupEnabled(snippet),
          onChange: (value: boolean): void => {
            this.startupOverrideId = snippet.id;
            this.startupOverrideValue = value;
            if (!this.onSetStartup(snippet.id, value)) {
              this.startupOverrideId = '';
              this.startupOverrideValue = false;
            }
          } })
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(AppSpace.md), cross: LengthMetrics.vp(AppSpace.md) } }) {
        if (snippet.variables.length > 0) {
          AppButton({ label: t('ssh.sshproductivitysheet.5b3dd7', undefined, '插入到终端', this.i18nRevision),
            buttonSize: AppButtonSize.SM, isEnabled: this.snippetCanInsert() && this.ready && this.connected,
            onTap: (): void => { this.onInsertSnippet(snippet, this.variableValues); } })
        }
        if (sshSnippetEditableAsQuickCommand(snippet)) {
          AppButton({ label: t('ssh.sshforwardingsheet.a7f814', undefined, '编辑', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
            onTap: (): void => { this.beginEditQuickCommand(snippet); } })
          AppButton({ label: this.quickRemoveConfirmId === snippet.id ?
            t('ssh.sshproductivitysheet.9ff9b2', undefined, '确认删除', this.i18nRevision) :
            t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision),
            kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
            onTap: (): void => { this.requestRemoveQuickCommand(snippet); } })
        }
      }.width('100%')
      if (!this.connected) {
        Text(t('ssh.sshproductivitysheet.23cd0f', undefined, '当前会话未连接，连接后即可插入', this.i18nRevision))
          .fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%')
      }
    }
    .width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, bottom: AppSpace.lg })
    .transition(AppMotion.fadeTransition())
  }

  @Builder
  private HistoryRows() {
    ForEach(this.visibleHistory().slice(0, 12), (item: SshCommandHistoryV1, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      Row({ space: AppSpace.md }) {
        Text(item.command).fontSize(AppType.footnote.size).fontFamily('monospace').fontColor(this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        AppIconButton({ symbol: $r('sys.symbol.arrow_down_to_line'),
          label: t('ssh.sshproductivitysheet.022bf3', undefined, '插入', this.i18nRevision) + ' ' + item.command,
          onTap: (): void => { this.onInsertHistory(item.command); } })
      }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
        .padding({ left: AppSpace.xl, right: AppSpace.sm })
    }, (item: SshCommandHistoryV1): string => item.id)
    if (this.visibleHistory().length === 0) {
      Text(t('ssh.sshproductivitysheet.086b3e', undefined, '这台主机还没有历史命令', this.i18nRevision))
        .fontSize(AppType.footnote.size).fontColor(this.pal().text3).padding(AppSpace.xl)
    }
  }

  @Builder
  private SettingRows() {
    AppSettingsSwitchRow({ title: t('ssh.sshproductivitysheet.9f458e', undefined, '命令历史', this.i18nRevision),
      detail: t('ssh.sshproductivitysheet.0629da', undefined, '输入密码时和已停用的主机不会记录', this.i18nRevision),
      isOn: this.document.settings.historyEnabled, onChange: (value: boolean): void => { this.onToggleHistory(value); } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.sshproductivitysheet.818498', undefined, '本地补全', this.i18nRevision),
      detail: t('ssh.sshproductivitysheet.b01eae', undefined, '只用本机保存的常用命令和历史', this.i18nRevision),
      isOn: this.document.settings.completionEnabled, onChange: (value: boolean): void => { this.onToggleCompletion(value); } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.sshproductivitysheet.8db292', undefined, '命令完成提醒', this.i18nRevision),
      detail: t('ssh.sshproductivitysheet.61c4bd', undefined, '需要通知权限；通知里不显示命令和主机信息', this.i18nRevision),
      isOn: this.document.settings.completionNotificationEnabled,
      onChange: (value: boolean): void => { this.onToggleCompletionNotification(value); } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.ui.shell_integration', undefined, 'Shell 集成', this.i18nRevision),
      detail: t('ssh.sshproductivitysheet.1d677b', undefined, '识别远端 Shell 报告的命令开始与结束（OSC 133/633）', this.i18nRevision),
      isOn: this.document.settings.shellIntegrationEnabled,
      onChange: (value: boolean): void => { this.onToggleShellIntegration(value); } })
  }

  @Builder
  private HeaderActions() {
    if (!this.quickEditorVisible) {
      AppButton({ label: t('ssh.sshforwardingsheet.0cda8d', undefined, '新建', this.i18nRevision), kind: AppButtonKind.SECONDARY,
        buttonSize: AppButtonSize.SM, symbol: $r('sys.symbol.plus'), isEnabled: this.ready,
        onTap: (): void => { this.beginNewQuickCommand(); } })
    }
  }

  private title(): string {
    if (!this.quickEditorVisible) { return t('ssh.sshproductivitysheet.abdc0c', undefined, '常用命令', this.i18nRevision); }
    return this.quickEditorId.length > 0 ? t('ssh.sshproductivitysheet.ba4495', undefined, '编辑常用命令', this.i18nRevision) :
      t('ssh.sshproductivitysheet.c4397f', undefined, '新建常用命令', this.i18nRevision);
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: this.title(),
        subtitle: this.quickEditorVisible ? '' : (this.hostLabel.length > 0 ? this.hostLabel :
          t('ssh.sshproductivitysheet.5f9f9d', undefined, '当前 SSH 会话', this.i18nRevision)) +
          t('ssh.sshproductivitysheet.105a94', undefined, ' · 本地保存', this.i18nRevision),
        trailing: (): void => { this.HeaderActions() },
        onClose: (): void => { this.onClose(); }
      })
      if (!this.quickEditorVisible) {
        SshSheetSearch({ text: this.query,
          placeholder: this.advancedEnabled ?
            t('ssh.sshproductivitysheet.1c235b', undefined, '搜索常用命令和历史', this.i18nRevision) :
            t('ssh.sshproductivitysheet.eefbe2', undefined, '搜索常用命令', this.i18nRevision),
          onChange: (value: string): void => { this.onSearchChange(value); } })
      }
      Scroll() {
        Column({ space: AppSpace.xl }) {
          if (this.quickEditorVisible) {
            this.QuickCommandEditor()
          } else {
            AppGroup() { this.SnippetRows() }
            if (this.advancedEnabled) {
              AppGroup({ title: t('ssh.sshproductivitysheet.5327dc', undefined, '历史', this.i18nRevision) }) { this.HistoryRows() }
              if (this.sessionLogsEnabled || this.broadcastEnabled) {
                Row({ space: AppSpace.lg }) {
                  if (this.sessionLogsEnabled) {
                    AppButton({ label: t('ssh.sshproductivitysheet.9c37ee', undefined, '会话日志', this.i18nRevision),
                      kind: AppButtonKind.SECONDARY, symbol: $r('sys.symbol.doc_text'), stretch: true,
                      onTap: (): void => { this.onOpenSessionLog(); } }).layoutWeight(1)
                  }
                  if (this.broadcastEnabled) {
                    AppButton({ label: t('ssh.sshbroadcastsheet.83e31b', undefined, '广播输入', this.i18nRevision),
                      kind: AppButtonKind.SECONDARY, symbol: $r('sys.symbol.rectangle_on_rectangle'), stretch: true,
                      onTap: (): void => { this.onOpenBroadcast(); } }).layoutWeight(1)
                  }
                }.width('100%')
              }
              AppGroup({ title: t('ssh.sshproductivitysheet.7debf9', undefined, '设置', this.i18nRevision) }) { this.SettingRows() }
            }
          }
        }.width('100%').padding({ bottom: AppSpace.xxl })
      }
      .width('100%').constraintSize({ maxHeight: Math.max(160, this.maxBodyHeightVp) }).align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
