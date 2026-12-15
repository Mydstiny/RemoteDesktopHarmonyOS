import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { appUiAccentInk, appUiButtonFill, appUiLayer } from '../../../common/AppUiColorPolicy';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppIconButton } from '../../ui/AppIconButton';
import { AppSettingsSwitchRow } from '../../AppSettingsSwitchRow';
import { normalizeSshKeyCode } from '../../../services/SshTerminalInputPolicy';
import {
  defaultSshShortcutSettings,
  filterSshShortcuts,
  findSshShortcutConflict,
  formatSshChord,
  isSshModifierKeyCode,
  isSshShortcutOverridden,
  SSH_SHORTCUT_MAX_CHORDS,
  SSH_SHORTCUT_TAB_SELECT,
  sshChordCaps,
  SshShortcutConflict,
  SshShortcutDefinition,
  SshShortcutGroup,
  sshShortcutGroupTitle,
  SshShortcutSettings,
  sshShortcutTitle,
  withSshShortcutChords,
  withoutSshShortcutOverride
} from '../../../services/ssh/shortcut/SshShortcutPolicy';
import { SSH_IME_INPUT_MODE_KEY, SSH_SHORTCUT_REVISION_KEY, SshShortcutStore } from
  '../../../services/ssh/shortcut/SshShortcutStore';
import { SshSheetHeader, SshSheetSearch } from '../SshSheetParts';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

const GROUPS: Array<SshShortcutGroup> = ['terminal', 'tabs', 'panes', 'view', 'tools', 'session'];

/** Every SSH shortcut on this device: searchable, and each one can be recorded anew, removed or put back. */
@Component
export struct SshShortcutSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp(SSH_SHORTCUT_REVISION_KEY) revision: number = 0;
  @StorageProp(SSH_IME_INPUT_MODE_KEY) imeMode: boolean = false;
  @State query: string = '';
  @State editingId: string = '';
  /** The chord just recorded, '' while waiting for one. */
  @State recorded: string = '';
  @State hoveredId: string = '';
  @State saveFailed: boolean = false;
  /** The list's room; a shorter (filtered) list makes the sheet shorter. */
  @Prop bodyMaxHeightVp: number = 520;
  onClose: () => void = (): void => {};

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }
  private store(): SshShortcutStore { return SshShortcutStore.getInstance(); }

  private definitions(group: SshShortcutGroup): Array<SshShortcutDefinition> {
    return this.revision < 0 ? [] : filterSshShortcuts(this.store().bindings(), this.query)
      .filter((definition: SshShortcutDefinition): boolean => definition.group === group);
  }

  private chords(id: string): Array<string> {
    if (id === SSH_SHORTCUT_TAB_SELECT) { return ['Ctrl+Alt+1–9']; }
    return this.store().bindings().get(id) ?? [];
  }

  private apply(next: SshShortcutSettings): void {
    this.saveFailed = !this.store().save(next);
    if (!this.saveFailed) { this.recorded = ''; }
  }

  private beginEdit(id: string): void {
    if (id === SSH_SHORTCUT_TAB_SELECT) { return; }
    this.saveFailed = false;
    this.recorded = '';
    this.editingId = this.editingId === id ? '' : id;
    if (this.editingId.length > 0) {
      setTimeout((): void => {
        try { focusControl.requestFocus('sshShortcutRecorder'); } catch (_err) { /* not mounted */ }
      }, 48);
    }
  }

  private conflict(): SshShortcutConflict {
    return findSshShortcutConflict(this.store().bindings(), this.editingId, this.recorded);
  }

  private record(event: KeyEvent): boolean {
    const code: number = normalizeSshKeyCode(event.keyCode);
    if (event.type !== KeyType.Down || isSshModifierKeyCode(code)) { return true; }
    const chord: string = formatSshChord({ code, ctrl: this.modifier(event, 'Ctrl'), alt: this.modifier(event, 'Alt'),
      shift: this.modifier(event, 'Shift'), meta: event.metaKey === 1 });
    if (chord === 'Escape') {
      this.editingId = '';
      return true;
    }
    this.recorded = chord;
    return true;
  }

  private modifier(event: KeyEvent, name: string): boolean {
    try { return event.getModifierKeyState ? event.getModifierKeyState([name]) : false; } catch (_err) { return false; }
  }

  private saveRecorded(add: boolean): void {
    if (this.recorded.length === 0 || this.conflict().level === 'invalid') { return; }
    const chords: Array<string> = add ? this.chords(this.editingId).concat([this.recorded]) : [this.recorded];
    this.apply(withSshShortcutChords(this.store().settings(), this.editingId, chords));
  }

  private setSmart(copy: boolean, enabled: boolean): void {
    const current: SshShortcutSettings = this.store().settings();
    this.apply({ version: current.version, overrides: current.overrides,
      smartCopy: copy ? enabled : current.smartCopy, smartPaste: copy ? current.smartPaste : enabled });
  }

  private resetAll(): void {
    this.editingId = '';
    const current: SshShortcutSettings = this.store().settings();
    const next: SshShortcutSettings = defaultSshShortcutSettings();
    next.smartCopy = current.smartCopy;
    next.smartPaste = current.smartPaste;
    this.apply(next);
  }

  @Builder
  private keyCaps(chord: string) {
    Row({ space: AppSpace.xxs }) {
      ForEach(sshChordCaps(chord), (cap: string): void => {
        Text(cap).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text2)
          .constraintSize({ minWidth: 22 }).textAlign(TextAlign.Center).maxLines(1)
          .padding({ left: AppSpace.sm, right: AppSpace.sm, top: AppSpace.xxs, bottom: AppSpace.xxs })
          .borderRadius(AppRadius.xs + 2).backgroundColor(this.pal().surface)
          .border({ width: { bottom: AppStroke.thin + 1, left: AppStroke.hairline, right: AppStroke.hairline,
            top: AppStroke.hairline }, color: this.pal().cardBorder })
      }, (cap: string, index: number): string => index.toString() + cap)
    }
    .direction(Direction.Ltr)
  }

  @Builder
  private editor() {
    Column({ space: AppSpace.md }) {
      Column({ space: AppSpace.xs }) {
        if (this.recorded.length > 0) {
          this.keyCaps(this.recorded)
        } else {
          Text(t('ssh.shortcut.record_hint', undefined, '按下新的组合键，Esc 取消', this.i18nRevision))
            .fontSize(AppType.footnote.size).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
        }
      }
      .id('sshShortcutRecorder')
      .width('100%').constraintSize({ minHeight: AppSize.controlLg })
      .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      .borderRadius(AppRadius.md).backgroundColor(this.pal().primarySoft)
      .border({ width: AppStroke.thin, color: appUiButtonFill(this.accentColor), style: BorderStyle.Dashed })
      .focusable(true).focusOnTouch(true).defaultFocus(true)
      .onKeyEvent((event: KeyEvent): boolean => {
        const taken: boolean = this.record(event);
        if (taken) { event.stopPropagation(); }
        return taken;
      })
      .accessibilityText(t('ssh.shortcut.record_hint', undefined, '按下新的组合键，Esc 取消', this.i18nRevision))

      if (this.recorded.length > 0 && this.conflict().message.length > 0) {
        Text(this.conflict().message).width('100%').fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.conflict().level === 'invalid' ? this.pal().danger : this.pal().warning)
      }
      if (this.saveFailed) {
        Text(t('ssh.shortcut.save_failed', undefined, '保存失败，请重试', this.i18nRevision)).width('100%')
          .fontSize(AppType.caption.size).fontColor(this.pal().danger)
      }
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(AppSpace.md), cross: LengthMetrics.vp(AppSpace.md) } }) {
        AppButton({ label: t('ssh.shortcut.replace', undefined, '设为快捷键', this.i18nRevision), buttonSize: AppButtonSize.SM,
          isEnabled: this.recorded.length > 0 && this.conflict().level !== 'invalid',
          onTap: (): void => { this.saveRecorded(false); } })
        AppButton({ label: t('ssh.shortcut.add', undefined, '追加', this.i18nRevision), buttonSize: AppButtonSize.SM,
          kind: AppButtonKind.SECONDARY, isEnabled: this.recorded.length > 0 && this.conflict().level !== 'invalid' &&
            this.chords(this.editingId).length < SSH_SHORTCUT_MAX_CHORDS,
          onTap: (): void => { this.saveRecorded(true); } })
        AppButton({ label: t('ssh.shortcut.remove', undefined, '不使用', this.i18nRevision), buttonSize: AppButtonSize.SM,
          kind: AppButtonKind.SECONDARY, isEnabled: this.chords(this.editingId).length > 0,
          onTap: (): void => { this.apply(withSshShortcutChords(this.store().settings(), this.editingId, [])); } })
        AppButton({ label: t('ssh.shortcut.restore', undefined, '恢复默认', this.i18nRevision), buttonSize: AppButtonSize.SM,
          kind: AppButtonKind.TEXT, isEnabled: isSshShortcutOverridden(this.store().settings(), this.editingId),
          onTap: (): void => { this.apply(withoutSshShortcutOverride(this.store().settings(), this.editingId)); } })
      }.width('100%')
    }
    .width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, bottom: AppSpace.lg })
    .transition(AppMotion.fadeScaleTransition())
  }

  @Builder
  private row(definition: SshShortcutDefinition) {
    Column() {
      Row({ space: AppSpace.md }) {
        Text(sshShortcutTitle(definition.id)).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight)
          .fontColor(this.pal().text).layoutWeight(1)
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End,
          space: { main: LengthMetrics.vp(AppSpace.md), cross: LengthMetrics.vp(AppSpace.xs) } }) {
          if (this.chords(definition.id).length === 0) {
            Text(t('ssh.shortcut.none', undefined, '未设置', this.i18nRevision)).fontSize(AppType.caption.size)
              .fontColor(this.pal().text3)
          }
          ForEach(this.chords(definition.id), (chord: string): void => {
            this.keyCaps(chord)
          }, (chord: string): string => chord)
        }.layoutWeight(1)
      }
      .width('100%').constraintSize({ minHeight: AppSize.controlLg })
      .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
      .backgroundColor(this.hoveredId === definition.id ? appUiLayer(this.pal().card, this.pal().hoverOverlay) :
        Color.Transparent)
      .focusable(definition.id !== SSH_SHORTCUT_TAB_SELECT)
      .focusBox({ margin: LengthMetrics.vp(-AppStroke.focus), strokeWidth: LengthMetrics.vp(AppStroke.focus),
        strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)) })
      .onHover((hover: boolean): void => {
        if (hover) { this.hoveredId = definition.id; }
        else if (this.hoveredId === definition.id) { this.hoveredId = ''; }
      })
      .onClick((): void => { this.beginEdit(definition.id); })
      .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(sshShortcutTitle(definition.id) + ' ' + this.chords(definition.id).join(' '))
      if (this.editingId === definition.id) { this.editor() }
    }.width('100%')
  }

  @Builder
  private group(group: SshShortcutGroup) {
    Column({ space: AppSpace.sm }) {
      Text(sshShortcutGroupTitle(group)).fontSize(AppType.caption.size).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text3).width('100%').padding({ left: AppSpace.lg })
      Column() {
        ForEach(this.definitions(group), (definition: SshShortcutDefinition, index: number): void => {
          if (index > 0) {
            Divider().strokeWidth(AppStroke.hairline).color(this.pal().cardBorder)
              .padding({ left: AppSpace.lg, right: AppSpace.lg })
          }
          this.row(definition)
        }, (definition: SshShortcutDefinition): string => definition.id + ':' + this.revision.toString())
      }
      .width('100%').borderRadius(AppRadius.xl).clip(true)
      .backgroundColor(this.pal().card)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
    }.width('100%')
  }

  @Builder
  private headerActions() {
    if (this.store().settings().overrides.length > 0 && this.revision >= 0) {
      AppButton({ label: t('ssh.shortcut.reset_all', undefined, '全部恢复默认', this.i18nRevision),
        buttonSize: AppButtonSize.SM, kind: AppButtonKind.TEXT, onTap: (): void => { this.resetAll(); } })
    }
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: t('ssh.shortcut.title', undefined, '快捷键', this.i18nRevision),
        trailing: (): void => { this.headerActions() },
        onClose: (): void => { this.onClose(); }
      })
      SshSheetSearch({ text: this.query,
        placeholder: t('ssh.shortcut.search_hint', undefined, '搜索动作或按键，例如 Ctrl+Shift', this.i18nRevision),
        onChange: (value: string): void => { this.query = value; } })

      Scroll() {
        Column({ space: AppSpace.xl }) {
          if (this.query.trim().length === 0) {
            Column() {
              AppSettingsSwitchRow({ title: t('ssh.shortcut.smart_copy', undefined, 'Ctrl+C 复制选中内容', this.i18nRevision),
                detail: t('ssh.shortcut.smart_copy_detail', undefined, '没有选中内容时仍是中断', this.i18nRevision),
                isOn: this.store().settings().smartCopy, revision: this.revision,
                onChange: (enabled: boolean): void => { this.setSmart(true, enabled); } })
              AppSettingsSwitchRow({ title: t('ssh.shortcut.smart_paste', undefined, 'Ctrl+V 粘贴', this.i18nRevision),
                detail: t('ssh.shortcut.smart_paste_detail', undefined, '全屏程序里仍发送 Ctrl+V', this.i18nRevision),
                isOn: this.store().settings().smartPaste, revision: this.revision,
                onChange: (enabled: boolean): void => { this.setSmart(false, enabled); } })
              AppSettingsSwitchRow({ title: t('ssh.shortcut.ime_title', undefined, '输入法输入', this.i18nRevision),
                detail: t('ssh.shortcut.ime_detail', undefined, '实体键盘的文字先经过输入法，可直接打中文', this.i18nRevision),
                isOn: this.imeMode, revision: this.imeMode ? 1 : 0,
                onChange: (enabled: boolean): void => { this.store().saveImeMode(enabled); } })
            }
            .width('100%').borderRadius(AppRadius.xl).clip(true).backgroundColor(this.pal().card)
            .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
          }
          ForEach(GROUPS, (group: SshShortcutGroup): void => {
            if (this.definitions(group).length > 0) { this.group(group) }
          }, (group: SshShortcutGroup): string => group + ':' + this.query)
        }.width('100%').padding({ bottom: AppSpace.xxl })
      }
      .width('100%').constraintSize({ maxHeight: Math.max(160, this.bodyMaxHeightVp) }).align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
