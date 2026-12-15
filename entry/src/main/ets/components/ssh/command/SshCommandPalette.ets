import { appUiAccentInk, appUiTint } from '../../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppType } from '../../../common/AppTokens';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { SEARCH_CAPSULE_HEIGHT, SEARCH_CAPSULE_RADIUS, SEARCH_CAPSULE_TEXT, searchGlassShadow, searchGlassSheen } from '../../../common/SearchBarSurface';
import { KeyCode } from '@kit.InputKit';
import {
  rankSshCommands,
  SshCommandDescriptor
} from '../../../services/ssh/command/SshCommandPolicy';
import { normalizeSshKeyCode } from '../../../services/SshTerminalInputPolicy';
import { formatSshChord, sshShortcutOwner } from '../../../services/ssh/shortcut/SshShortcutPolicy';
import { SshShortcutStore } from '../../../services/ssh/shortcut/SshShortcutStore';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/**
 * Search-first SSH action surface. It consumes one parent-built registry. The parent places it as a floating card
 * above the terminal (not a native Sheet) and bounds the list by the space left above the keyboard.
 */
@Component
export struct SshCommandPalette {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop sheetBackgroundColor: string = '#171D25';
  // > 0: the card sizes to its content and only the list scrolls past this height.
  @Prop maxBodyHeightVp: number = 0;
  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private fitContent(): boolean { return this.maxBodyHeightVp > 0; }
  private bodyMaxHeight(): number { return this.fitContent() ? this.maxBodyHeightVp : 100000; }
  @Prop commands: Array<SshCommandDescriptor> = [];
  @Prop compact: boolean = false;
  onExecute: (commandId: string) => void = (_commandId: string): void => {};
  onClose: () => void = (): void => {};

  @State query: string = '';
  @State selectedIndex: number = 0;
  @State hoveredId: string = '';
  @State pressedId: string = '';
  private listScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.query = '';
    this.selectedIndex = 0;
    setTimeout((): void => {
      try { focusControl.requestFocus('sshCommandPaletteInput'); } catch (_err) {}
    }, 32);
  }

  private results(): Array<SshCommandDescriptor> {
    return rankSshCommands(this.commands, this.query, 60);
  }

  private selectedCommand(): SshCommandDescriptor | null {
    const results: Array<SshCommandDescriptor> = this.results();
    if (results.length === 0) { return null; }
    const index: number = Math.min(Math.max(0, this.selectedIndex), results.length - 1);
    return results[index];
  }

  private moveSelection(delta: number): void {
    const count: number = this.results().length;
    if (count === 0) {
      this.selectedIndex = 0;
      return;
    }
    this.selectedIndex = (this.selectedIndex + delta + count) % count;
    try { this.listScroller.scrollToIndex(this.selectedIndex, true, ScrollAlign.AUTO); } catch (_err) {}
  }

  private execute(command: SshCommandDescriptor | null): void {
    if (command === null || !command.enabled) { return; }
    this.onExecute(command.id);
  }

  private onQueryChange(value: string): void {
    this.query = value.slice(0, 256);
    this.selectedIndex = 0;
  }

  private modifier(event: KeyEvent, name: string): boolean {
    try { return event.getModifierKeyState ? event.getModifierKeyState([name]) : false; } catch (_err) { return false; }
  }

  private handleKeyEvent(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down) { return false; }
    const chord: string = formatSshChord({ code: normalizeSshKeyCode(event.keyCode), ctrl: this.modifier(event, 'Ctrl'),
      alt: this.modifier(event, 'Alt'), shift: this.modifier(event, 'Shift'), meta: event.metaKey === 1 });
    if (event.keyCode === KeyCode.KEYCODE_ESCAPE ||
      sshShortcutOwner(SshShortcutStore.getInstance().bindings(), chord) === 'palette.open') {
      try { event.stopPropagation(); } catch (_err) {}
      this.onClose();
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_UP) {
      try { event.stopPropagation(); } catch (_err) {}
      this.moveSelection(-1);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_DPAD_DOWN) {
      try { event.stopPropagation(); } catch (_err) {}
      this.moveSelection(1);
      return true;
    }
    if (event.keyCode === KeyCode.KEYCODE_ENTER ||
      event.keyCode === KeyCode.KEYCODE_NUMPAD_ENTER) {
      try { event.stopPropagation(); } catch (_err) {}
      this.execute(this.selectedCommand());
      return true;
    }
    return false;
  }

  private categoryLabel(command: SshCommandDescriptor): string {
    if (command.category === 'host') { return t('ssh.sshcommandpalette.2e8a0c', undefined, '主机', this.i18nRevision); }
    if (command.category === 'session') { return t('ssh.sshcommandpalette.836ffe', undefined, '会话', this.i18nRevision); }
    return t('ssh.sshcommandpalette.d9d982', undefined, '动作', this.i18nRevision);
  }

  private categoryIcon(command: SshCommandDescriptor): Resource {
    if (command.category === 'host') { return $r('sys.symbol.computer_host_fill'); }
    if (command.category === 'session') { return $r('sys.symbol.code_square'); }
    return $r('sys.symbol.bolt_fill');
  }

  private rowBackground(command: SshCommandDescriptor, index: number): ResourceColor {
    if (!command.enabled) { return Color.Transparent; }
    if (this.pressedId === command.id) { return appUiTint(this.accentColor, '33'); }
    if (index === this.selectedIndex) { return this.pal().primarySoft; }
    return this.hoveredId === command.id ? this.pal().surface : Color.Transparent;
  }

  @Builder
  private searchField() {
    Row() {
      SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(18).fontColor([this.pal().text2])
        .margin({ left: 14, right: 6 })
      TextInput({ text: this.query, placeholder: t('ssh.sshcommandpalette.15e3bd', undefined, '搜索主机、会话或动作', this.i18nRevision) })
        .id('sshCommandPaletteInput')
        .layoutWeight(1)
        .height(SEARCH_CAPSULE_HEIGHT)
        .fontSize(SEARCH_CAPSULE_TEXT)
        .placeholderFont({ size: SEARCH_CAPSULE_TEXT })
        .padding({ left: 4, right: 4 })
        .fontColor(this.pal().text)
        .placeholderColor(this.pal().text3)
        .caretColor(appUiAccentInk(this.accentColor, this.pal().text))
        .backgroundColor(Color.Transparent)
        .enableAutoFill(false)
        .enablePreviewText(true)
        .onChange((value: string): void => { this.onQueryChange(value); })
        .onSubmit((_key: EnterKeyType, event: SubmitEvent): void => {
          this.execute(this.selectedCommand());
          event.keepEditableState();
        })
        .onKeyEvent((event: KeyEvent): boolean => { return this.handleKeyEvent(event); })
        .accessibilityText(t('ssh.sshcommandpalette.dd76d2', undefined, 'SSH 命令面板搜索', this.i18nRevision))
      if (this.query.length > 0) {
        Button() {
          SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(18).fontColor([this.pal().text3])
        }
        .width(44).height(44).padding(0).backgroundColor(Color.Transparent)
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.6, y: 0.6 }))
          .animation({ duration: AppMotion.duration(160), curve: Curve.FastOutSlowIn }))
        .onClick((): void => {
          this.onQueryChange('');
          try { focusControl.requestFocus('sshCommandPaletteInput'); } catch (_err) {}
        })
        .accessibilityText(t('ssh.sshcommandpalette.318ea1', undefined, '清除搜索', this.i18nRevision))
      }
    }
    .layoutWeight(1)
    .height(SEARCH_CAPSULE_HEIGHT)
    .borderRadius(SEARCH_CAPSULE_RADIUS)
    .backgroundColor(this.pal().surface).linearGradient(searchGlassSheen(this.theme !== 'light')).shadow(searchGlassShadow(this.theme !== 'light'))
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  private commandRow(command: SshCommandDescriptor, index: number) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(this.categoryIcon(command)).fontSize(17)
          .fontColor([command.category === 'action' ? appUiAccentInk(this.accentColor, this.pal().text) : this.pal().text])
      }
      .width(36).height(36).borderRadius(AppRadius.lg)
      .backgroundColor(command.category === 'action' ? appUiTint(this.accentColor, '24') : this.pal().surface)
      .accessibilityText(this.categoryLabel(command))
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(command.title)
            .fontSize(AppType.callout.size).fontWeight(FontWeight.Medium)
            .fontColor(command.enabled ? this.pal().text : this.pal().text2)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          if (command.danger !== 'none') {
            Text(command.danger === 'danger' ? t('ssh.sshcommandpalette.627037', undefined, '危险', this.i18nRevision) : t('ssh.sshcommandpalette.6779ed', undefined, '需确认', this.i18nRevision))
              .fontSize(AppType.caption.size).fontColor(this.pal().danger)
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(AppRadius.sm).backgroundColor(this.pal().dangerSoft)
          }
        }.width('100%')
        Text(command.subtitle)
          .fontSize(12)
          .fontColor(command.enabled
            ? this.pal().text2 : this.pal().text3)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (command.shortcut.length > 0 && !this.compact) {
        Text(command.shortcut).fontSize(AppType.caption.size).fontColor(this.pal().text2)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(AppRadius.sm).backgroundColor(this.pal().surface)
      }
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.md, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
    .borderRadius(AppRadius.xl)
    .backgroundColor(this.rowBackground(command, index))
    .border({ width: 1, color: index === this.selectedIndex && command.enabled
      ? appUiTint(appUiAccentInk(this.accentColor, this.pal().text), '59') : Color.Transparent })
    .scale({ x: this.pressedId === command.id ? 0.98 : 1, y: this.pressedId === command.id ? 0.98 : 1 })
    .animation({ duration: AppMotion.duration(140), curve: Curve.FastOutSlowIn })
    .onHover((hover: boolean): void => {
      this.hoveredId = hover ? command.id : '';
      if (hover && command.enabled) { this.selectedIndex = index; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down && command.enabled) { this.pressedId = command.id; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressedId = ''; }
    })
    .onClick((): void => { this.execute(command); })
    .accessibilityText(command.title + (command.enabled ? '' : t('ssh.sshcommandpalette.5f0b30', undefined, '，当前不可用', this.i18nRevision)))
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        this.searchField()
        Button() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(17).fontColor([this.pal().text])
        }
        .width(44).height(44).padding(0).borderRadius(AppRadius.xxxl)
        .backgroundColor(this.pal().surface)
        .onClick((): void => { this.onClose(); })
        .accessibilityText(t('ssh.sshcommandpalette.d39e2d', undefined, '关闭 SSH 命令面板', this.i18nRevision))
      }
      .width('100%')

      if (this.results().length === 0) {
        Column({ space: 8 }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(28).fontColor([this.pal().text3])
          Text(t('ssh.sshcommandpalette.88aee9', undefined, '没有匹配项', this.i18nRevision)).fontSize(AppType.callout.size).fontColor(this.pal().text)
          Text(t('ssh.sshcommandpalette.d50ee6', undefined, '试试主机名称、会话状态或动作关键词', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3)
        }
        .width('100%').height(160).justifyContent(FlexAlign.Center)
        .transition(TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(160) }))
      } else {
        List({ space: AppSpace.xxs, scroller: this.listScroller }) {
          ForEach(this.results(), (command: SshCommandDescriptor, index: number): void => {
            ListItem() {
              this.commandRow(command, index)
            }
          }, (command: SshCommandDescriptor): string => command.id)
        }
        .width('100%').layoutWeight(this.fitContent() ? 0 : 1)
        .constraintSize({ maxHeight: this.bodyMaxHeight() })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }

      if (!this.compact) {
        Row() {
          Text(t('ssh.sshcommandpalette.72ff82', undefined, '↑↓ 选择 · Enter 执行 · Esc 关闭', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3).layoutWeight(1)
          Text(this.results().length.toString() + t('ssh.sshcommandpalette.12de8e', undefined, ' 项', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.pal().text3)
        }.width('100%').padding({ left: 4, right: 4 })
      }
    }
    .width('100%').height(this.fitContent() ? 'auto' : '100%')
    .padding({ left: 14, right: 14, top: 14, bottom: this.compact ? 14 : 12 })
    .backgroundColor(this.sheetBackgroundColor)
  }
}
