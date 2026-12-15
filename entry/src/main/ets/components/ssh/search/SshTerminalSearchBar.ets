import { appUiAccentInk, appUiLayer } from '../../../common/AppUiColorPolicy';
import { AppElevationLevel, appElevation, AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { SEARCH_CAPSULE_HEIGHT, SEARCH_CAPSULE_RADIUS, SEARCH_CAPSULE_TEXT, searchGlassShadow, searchGlassSheen } from '../../../common/SearchBarSurface';
import { Palette, themePalette } from '../../../common/Theme';
import { normalizeSshKeyCode } from '../../../services/SshTerminalInputPolicy';
import {
  routeSshSearchKey,
  SSH_KEY_STAGE_EDITOR,
  SshKeyContext,
  SshKeyDecision,
  SshKeyEventTracker,
  SshKeyInput
} from '../../../services/ssh/shortcut/SshShortcutPolicy';
import { SshShortcutStore } from '../../../services/ssh/shortcut/SshShortcutStore';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/**
 * Session-local terminal find surface. Query text is owned by the page and is
 * never routed through the SSH input buffer or any persistent settings store.
 */
@Component
export struct SshTerminalSearchBar {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop query: string = '';
  @Prop resultLabel: string = '';
  @Prop validationMessage: string = '';
  @Prop caseSensitive: boolean = false;
  @Prop wholeWord: boolean = false;
  @Prop regex: boolean = false;
  @Prop @Watch('onFocusRequestChange') focusRequest: number = 0;
  onQueryChange: (value: string) => void = (_value: string): void => {};
  onNext: () => void = (): void => {};
  onPrevious: () => void = (): void => {};
  onToggleCaseSensitive: () => void = (): void => {};
  onToggleWholeWord: () => void = (): void => {};
  onToggleRegex: () => void = (): void => {};
  onClose: () => void = (): void => {};
  /** The page's current key context; null while the page is leaving. */
  keyContext: () => SshKeyContext | null = (): SshKeyContext | null => null;
  /** An app shortcut pressed while the search field has focus. */
  onShortcut: (decision: SshKeyDecision) => void = (_decision: SshKeyDecision): void => {};
  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private keyTracker: SshKeyEventTracker = new SshKeyEventTracker();

  @State hoveredAction: string = '';
  @State private narrow: boolean = false;

  aboutToAppear(): void {
    this.requestInputFocus();
  }

  private onFocusRequestChange(): void {
    this.requestInputFocus();
  }

  private requestInputFocus(): void {
    const expectedRequest: number = this.focusRequest;
    setTimeout((): void => {
      if (expectedRequest !== this.focusRequest) { return; }
      try { focusControl.requestFocus('sshTerminalSearchInput'); } catch (_err) {
        // A parent transition can briefly unmount the overlay. The next
        // focusRequest or appearance boundary will retry.
      }
    }, 32);
  }

  private modifier(event: KeyEvent, name: string): boolean {
    try {
      return event.getModifierKeyState ? event.getModifierKeyState([name]) : false;
    } catch (_err) {
      return false;
    }
  }

  private handleKeyEvent(event: KeyEvent): boolean {
    const code: number = normalizeSshKeyCode(event.keyCode);
    if (event.type !== KeyType.Down) {
      this.keyTracker.release(code);
      return false;
    }
    const input: SshKeyInput = {
      code, ctrl: this.modifier(event, 'Ctrl'), alt: this.modifier(event, 'Alt'),
      shift: this.modifier(event, 'Shift'), meta: event.metaKey === 1,
      repeat: this.keyTracker.repeatOf(code, event.timestamp ?? 0, Date.now(), SSH_KEY_STAGE_EDITOR),
      source: 'hardware', imeStage: false
    };
    const context: SshKeyContext | null = this.keyContext();
    if (context === null) { return false; }
    const decision: SshKeyDecision =
      routeSshSearchKey(input, context, SshShortcutStore.getInstance().bindings());
    if (decision.kind === 'pass' || decision.kind === 'terminal') { return false; }
    // TextInput.onSubmit owns plain Enter, including software keyboards.
    if (decision.actionId === 'search.next') { return false; }
    try { event.stopPropagation(); } catch (_err) {}
    if (decision.actionId === 'search.previous') { this.onPrevious(); }
    else if (decision.actionId === 'search.close') { this.onClose(); }
    else if (decision.actionId === 'search.focus') { this.requestInputFocus(); }
    else if (decision.kind === 'action') { this.onShortcut(decision); }
    return true;
  }

  private fill(action: string, active: boolean = false): string {
    const base: string = active ? this.pal().primarySoft : 'rgba(0,0,0,0)';
    if (this.hoveredAction !== action) { return base; }
    return active ? appUiLayer(this.pal().primarySoft, this.pal().hoverOverlay) : this.pal().surface;
  }

  private setHover(action: string, hover: boolean): void {
    if (hover) { this.hoveredAction = action; }
    else if (this.hoveredAction === action) { this.hoveredAction = ''; }
  }

  @Builder
  private iconAction(symbol: Resource, label: string, action: string, onTap: () => void) {
    Stack() {
      SymbolGlyph(symbol).fontSize(AppSize.iconSm + 2).fontColor([this.pal().text]).accessibilityLevel('no')
    }
    .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full)
    .backgroundColor(this.fill(action))
    .stateStyles({ pressed: { .opacity(0.64) }, normal: { .opacity(1) } })
    .focusable(false)
    .onHover((hover: boolean): void => { this.setHover(action, hover); })
    .onClick((): void => { onTap(); })
    .accessibilityRole(AccessibilityRoleType.BUTTON).accessibilityText(label)
  }

  // `active` is a getter: a plain value would be copied when the builder is called and never follow a change.
  @Builder
  private optionChip(label: string, spoken: string, action: string, active: () => boolean, onTap: () => void) {
    Text(label)
      .fontSize(AppType.caption.size).fontWeight(active() ? AppWeight.semibold : AppWeight.medium)
      .fontColor(active() ? appUiAccentInk(this.accentColor, this.pal().text) : this.pal().text2)
      .maxFontScale(AppType.denseMaxFontScale)
      .constraintSize({ minWidth: AppSize.controlSm }).height(AppSize.controlSm).textAlign(TextAlign.Center)
      .padding({ left: AppSpace.sm, right: AppSpace.sm }).borderRadius(AppRadius.sm)
      .backgroundColor(this.fill(action, active()))
      .focusable(false)
      .onHover((hover: boolean): void => { this.setHover(action, hover); })
      .onClick((): void => { onTap(); })
      .accessibilityRole(AccessibilityRoleType.BUTTON).accessibilitySelected(active()).accessibilityText(spoken)
  }

  @Builder
  private options() {
    Row({ space: AppSpace.xxs }) {
      this.optionChip('Aa', this.caseSensitive ? t('ssh.sshterminalsearchbar.6a03c2', undefined, '区分大小写，已开启', this.i18nRevision) : t('ssh.sshterminalsearchbar.0288bf', undefined, '区分大小写，已关闭', this.i18nRevision),
        'case', (): boolean => this.caseSensitive, (): void => { this.onToggleCaseSensitive(); })
      this.optionChip(t('ssh.sshterminalsearchbar.43b30c', undefined, '全词', this.i18nRevision), this.wholeWord ? t('ssh.sshterminalsearchbar.8e05c4', undefined, '全词匹配，已开启', this.i18nRevision) : t('ssh.sshterminalsearchbar.038282', undefined, '全词匹配，已关闭', this.i18nRevision),
        'word', (): boolean => this.wholeWord, (): void => { this.onToggleWholeWord(); })
      this.optionChip('.*', this.regex ? t('ssh.sshterminalsearchbar.819bd8', undefined, '正则表达式，已开启', this.i18nRevision) : t('ssh.sshterminalsearchbar.6b9ce2', undefined, '正则表达式，已关闭', this.i18nRevision),
        'regex', (): boolean => this.regex, (): void => { this.onToggleRegex(); })
    }
  }

  @Builder
  private resultCount() {
    Text(this.resultLabel)
      .constraintSize({ minWidth: 44 }).fontSize(AppType.caption.size).fontFeature('"tnum" on')
      .maxFontScale(AppType.denseMaxFontScale)
      .fontColor(this.pal().text2).textAlign(TextAlign.Center).maxLines(1)
  }

  @Builder
  private steps() {
    Row() {
      this.iconAction($r('sys.symbol.chevron_up'), t('ssh.sshterminalsearchbar.a40a46', undefined, '查找上一个匹配项', this.i18nRevision),
        'previous', (): void => { this.onPrevious(); })
      this.iconAction($r('sys.symbol.chevron_down'), t('ssh.sshterminalsearchbar.7e8e73', undefined, '查找下一个匹配项', this.i18nRevision),
        'next', (): void => { this.onNext(); })
    }
  }

  build() {
    Column({ space: AppSpace.xs }) {
      Row({ space: AppSpace.xs }) {
        Row({ space: AppSpace.xs }) {
          SymbolGlyph($r('sys.symbol.magnifyingglass')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
            .margin({ left: AppSpace.lg }).accessibilityLevel('no')
          TextInput({ text: this.query, placeholder: t('ssh.sshterminalsearchbar.9a3515', undefined, '在当前终端中查找', this.i18nRevision) })
            .id('sshTerminalSearchInput')
            .layoutWeight(1)
            .constraintSize({ minWidth: 72 })
            .height(SEARCH_CAPSULE_HEIGHT)
            .fontSize(SEARCH_CAPSULE_TEXT)
            .placeholderFont({ size: SEARCH_CAPSULE_TEXT })
            .fontColor(this.pal().text)
            .placeholderColor(this.pal().text3)
            .caretColor(appUiAccentInk(this.accentColor, this.pal().text))
            .backgroundColor(Color.Transparent)
            .padding({ left: AppSpace.xs, right: AppSpace.xs })
            .enterKeyType(EnterKeyType.Search)
            .enableAutoFill(false)
            .enablePreviewText(true)
            .onChange((value: string): void => { this.onQueryChange(value); })
            .onSubmit((_key: EnterKeyType, event: SubmitEvent): void => {
              this.onNext();
              event.keepEditableState();
            })
            .onKeyEvent((event: KeyEvent): boolean => { return this.handleKeyEvent(event); })
            .accessibilityText(t('ssh.sshterminalsearchbar.a69a78', undefined, '终端搜索内容', this.i18nRevision))
          if (!this.narrow) {
            this.resultCount()
            this.options()
          }
        }
        .layoutWeight(1).height(SEARCH_CAPSULE_HEIGHT)
        .padding({ right: AppSpace.xs })
        .borderRadius(SEARCH_CAPSULE_RADIUS)
        .backgroundColor(this.pal().surface)
        .linearGradient(searchGlassSheen(this.theme !== 'light')).shadow(searchGlassShadow(this.theme !== 'light'))
        .border({ width: AppStroke.thin, color: this.validationMessage.length > 0 ? this.pal().danger : 'rgba(0,0,0,0)' })
        if (!this.narrow) { this.steps() }
        this.iconAction($r('sys.symbol.xmark'), t('ssh.sshterminalsearchbar.f75a43', undefined, '关闭终端搜索', this.i18nRevision),
          'close', (): void => { this.onClose(); })
      }.width('100%')
      if (this.narrow) {
        Row({ space: AppSpace.xs }) {
          this.options()
          Blank()
          this.resultCount()
          this.steps()
        }.width('100%').padding({ left: AppSpace.xs })
      }
      if (this.validationMessage.length > 0) {
        Text(this.validationMessage).width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg })
          .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().danger)
      }
    }
    .width('100%')
    .padding(AppSpace.sm)
    .borderRadius(AppRadius.xxl)
    .border({ width: AppStroke.hairline, color: this.pal().floatBorder })
    .backgroundColor(this.pal().sheetBg)
    .shadow(appElevation(AppElevationLevel.MID, this.theme !== 'light'))
    .onAreaChange((_old: Area, area: Area): void => { this.narrow = Number(area.width) < 480; })
  }
}
