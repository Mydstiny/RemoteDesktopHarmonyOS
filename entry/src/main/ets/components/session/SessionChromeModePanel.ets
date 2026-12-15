/**
 * 窗口与会话栏: what this host's PC session window shows at its top, windowed and fullscreen. Opened from the session
 * bar's 更多 menu, or with Ctrl+Alt+B when the chosen mode draws no bar. A choice applies at once and is kept for
 * the host; 恢复默认 lets the host follow the global default again.
 */
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppMotion } from '../../common/Theme';
import {
  SESSION_FULLSCREEN_CHROMES, SESSION_WINDOWED_CHROMES, SessionFullscreenChrome, SessionWindowChromeMode,
  SessionWindowedChrome, sessionFullscreenChromeDetail, sessionFullscreenChromeLabel, sessionWindowChromeSummary,
  sessionWindowedChromeDetail, sessionWindowedChromeLabel
} from '../../services/SessionWindowChromeMode';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { i18nParam } from '../../services/i18n/I18nTypes';
import {
  SESSION_PC_PICKER_SHORTCUT_KEY, SessionPickerShortcut, normalizeSessionPickerShortcut, sessionPickerShortcutLabel
} from '../../services/SessionToolbarSettings';

const PANEL_WIDTH: number = 380;

@Component
export struct SessionChromeModePanel {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @Prop hostLabel: string = '';
  @Prop mode: SessionWindowChromeMode = { windowed: 'bar', fullscreen: 'edge' };
  /** The host has its own choice (false: it follows the default, shown as `defaultMode`). */
  @Prop hostOwn: boolean = false;
  @Prop defaultMode: SessionWindowChromeMode = { windowed: 'bar', fullscreen: 'edge' };
  @State private hoverId: string = '';
  /** 会话工具栏 › 快捷键, named in the hint at the bottom. */
  @StorageProp(SESSION_PC_PICKER_SHORTCUT_KEY) shortcutSetting: string = 'ctrlAltB';
  onChange: (mode: SessionWindowChromeMode) => void = (_mode: SessionWindowChromeMode): void => {};
  onFollowDefault: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  private shortcutHint(): string {
    const shortcut: SessionPickerShortcut = normalizeSessionPickerShortcut(this.shortcutSetting);
    if (shortcut === 'off') {
      return t('common.session_window_chrome.shortcut_hint_off', undefined,
        '打开这里的快捷键已关闭，可在「设置 › 显示与交互 › 会话工具栏」里打开', this.i18nRevision);
    }
    return t('common.session_window_chrome.shortcut_hint', [i18nParam('keys', sessionPickerShortcutLabel(shortcut))],
      '没有会话栏时，按 {keys} 打开这里', this.i18nRevision);
  }

  private rowFill(id: string, selected: boolean): string {
    if (selected) { return this.gt().chipOn; }
    return this.hoverId === id ? this.gt().subtle : 'rgba(127,127,127,0)';
  }

  @Builder
  sectionTitle(text: string) {
    Text(text).fontSize(AppType.caption.size).fontColor(this.gt().ink2).fontWeight(AppWeight.medium)
      .width('100%').margin({ top: AppSpace.md, bottom: AppSpace.xs, left: AppSpace.xs })
  }

  @Builder
  optionRow(id: string, label: string, detail: string, selected: boolean, action: () => void) {
    Row() {
      Stack() {
        if (selected) {
          SymbolGlyph($r('sys.symbol.checkmark')).fontSize(AppSize.iconXs).fontColor([this.gt().ink])
        }
      }.width(20).height(20)
      Column() {
        Text(label).fontSize(AppType.footnote.size).fontColor(this.gt().ink).fontWeight(AppWeight.medium)
          .maxFontScale(AppType.denseMaxFontScale)
        Text(detail).fontSize(AppType.caption.size).fontColor(this.gt().soft).margin({ top: 2 })
          .maxFontScale(AppType.denseMaxFontScale)
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.sm })
    }
    .width('100%').padding({ left: AppSpace.sm, right: AppSpace.md, top: AppSpace.sm, bottom: AppSpace.sm })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.rowFill(id, selected))
    .shadow(selected ? { radius: 6, color: 'rgba(0,0,0,0.08)', offsetY: 1 } : { radius: 0 })
    .animation(AppMotion.spring(AppMotion.springSnappy()))
    .accessibilityGroup(true)
    .accessibilityText(label + t('common.punct.comma_sep', undefined, '，') + detail)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(selected)
    .onHover((hovered: boolean): void => {
      if (hovered) { this.hoverId = id; } else if (this.hoverId === id) { this.hoverId = ''; }
    })
    .onClick((): void => { action(); })
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(t('common.session_window_chrome.title', undefined, '窗口与会话栏', this.i18nRevision))
            .fontSize(AppType.callout.size).fontWeight(AppWeight.semibold).fontColor(this.gt().ink)
          Text(t('common.session_window_chrome.scope', [i18nParam('host', this.hostLabel)],
            '只用于「{host}」，改动立即生效', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor(this.gt().soft).margin({ top: 2 })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start).layoutWeight(1)
        Stack() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconSm).fontColor([this.gt().ink])
        }
        .width(30).height(30).borderRadius(AppRadius.full)
        .backgroundColor(this.hoverId === 'close' ? this.gt().subtle : 'rgba(127,127,127,0)')
        .accessibilityText(t('common.session_window_chrome.close', undefined, '关闭', this.i18nRevision))
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onHover((hovered: boolean): void => { this.hoverId = hovered ? 'close' : ''; })
        .onClick((): void => { this.onClose(); })
      }
      .width('100%')

      this.sectionTitle(t('common.session_window_chrome.windowed_section', undefined, '窗口化时', this.i18nRevision))
      ForEach(SESSION_WINDOWED_CHROMES, (value: SessionWindowedChrome): void => {
        this.optionRow('w-' + value, sessionWindowedChromeLabel(value), sessionWindowedChromeDetail(value),
          this.mode.windowed === value, (): void => {
            this.onChange({ windowed: value, fullscreen: this.mode.fullscreen });
          })
      }, (value: SessionWindowedChrome): string => value + (this.mode.windowed === value ? '*' : '') +
        this.i18nRevision.toString())

      this.sectionTitle(t('common.session_window_chrome.fullscreen_section', undefined, '全屏时会话栏',
        this.i18nRevision))
      ForEach(SESSION_FULLSCREEN_CHROMES, (value: SessionFullscreenChrome): void => {
        this.optionRow('f-' + value, sessionFullscreenChromeLabel(value), sessionFullscreenChromeDetail(value),
          this.mode.fullscreen === value, (): void => {
            this.onChange({ windowed: this.mode.windowed, fullscreen: value });
          })
      }, (value: SessionFullscreenChrome): string => value + (this.mode.fullscreen === value ? '*' : '') +
        this.i18nRevision.toString())

      Row() {
        Text(this.hostOwn
          ? t('common.session_window_chrome.follow_default', [i18nParam('mode', sessionWindowChromeSummary(this.defaultMode))],
            '恢复默认（{mode}）', this.i18nRevision)
          : t('common.session_window_chrome.following_default', undefined, '正在使用默认设置', this.i18nRevision))
          .fontSize(AppType.caption.size)
          .fontColor(this.hostOwn ? this.gt().ink : this.gt().soft)
          .maxLines(2).layoutWeight(1)
          .padding({ top: AppSpace.xs, bottom: AppSpace.xs })
          .onClick((): void => { if (this.hostOwn) { this.onFollowDefault(); } })
      }
      .width('100%').margin({ top: AppSpace.md })

      Text(this.shortcutHint())
        .fontSize(AppType.caption.size).fontColor(this.gt().soft).width('100%').margin({ top: AppSpace.xs })
    }
    .width(PANEL_WIDTH)
    .alignItems(HorizontalAlign.Start)
    .padding(AppSpace.lg)
    .borderRadius(AppRadius.xxl)
    .backgroundColor('rgba(255,255,255,0)')
    .backgroundEffect(this.gt().menuEffect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().menuShadow)
    // Nothing on the panel reaches the remote picture under it.
    .onMouse((event: MouseEvent): void => { event.stopPropagation(); })
    .onTouch((event: TouchEvent): void => { event.stopPropagation(); })
  }
}
