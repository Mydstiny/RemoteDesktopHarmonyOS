/**
 * 仅系统三键: the pane of glass the system's three buttons come out on in the top-right corner, with 暂时隐藏 at its
 * left end. The system draws its buttons over the pane's right part, `buttonsWidth` vp wide.
 */
import { common } from '@kit.AbilityKit';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppRadius, AppSize } from '../../common/AppTokens';
import { SESSION_TITLE_BAR_HEIGHT } from '../../services/SessionChromePolicy';
import { SESSION_CORNER_ASK_AFTER } from '../../services/SessionWindowChromeMode';
import { SessionWindowChromeModeStore } from '../../services/SessionWindowChromeModeStore';
import { RemoteSessionInputOwner, withRemoteInputDialog } from '../../services/RemoteSessionInputOwner';
import { AppToastKind, appConfirm, appToast } from '../ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

export const SESSION_CORNER_SNOOZE_BUTTON_WIDTH: number = 40;

/**
 * After 暂时隐藏: says so, and on the third time on this device offers to stop the corner for good (Settings ›
 * 会话侧栏与顶栏 turns it back on).
 */
export function afterSessionCornerSnooze(context: common.Context, uiContext: UIContext,
  inputOwner: RemoteSessionInputOwner): void {
  const store: SessionWindowChromeModeStore = SessionWindowChromeModeStore.getInstance();
  if (store.noteCornerSnooze(context) < SESSION_CORNER_ASK_AFTER) {
    appToast(t('common.session_window_chrome.corner_snoozed', undefined,
      '右上角按钮已隐藏 1 分钟，鼠标停在右上角也不会出现'), AppToastKind.INFO);
    return;
  }
  withRemoteInputDialog(inputOwner, () => appConfirm({
    title: t('common.session_window_chrome.corner_off_title', undefined, '彻底隐藏右上角按钮？'),
    message: t('common.session_window_chrome.corner_off_message', undefined,
      '隐藏后，鼠标停在右上角也不再出现最小化、最大化和关闭。可在「设置 › 显示与交互 › 会话工具栏」里重新打开。'),
    cancelLabel: t('common.session_window_chrome.corner_off_keep', undefined, '只隐藏 1 分钟'),
    confirmLabel: t('common.session_window_chrome.corner_off_confirm', undefined, '彻底隐藏'),
    uiContext: uiContext
  })).then((confirmed: boolean): void => {
    if (!confirmed) {
      store.resetCornerSnoozes(context);
      return;
    }
    if (!store.writeCornerButtonsEnabled(context, false)) {
      appToast(t('common.session_window_chrome.corner_off_failed', undefined, '没能保存，请重试'), AppToastKind.ERROR);
    }
  }).catch((_err: Error): void => {});
}

@Component
export struct SessionCornerButtonsPane {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  /** Vp the system's buttons take at the pane's right end. */
  @Prop buttonsWidth: number = 140;
  @State private hovered: boolean = false;
  onSnooze: () => void = (): void => {};
  onHoverChange: (hovered: boolean) => void = (_hovered: boolean): void => {};

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  build() {
    Row() {
      Stack() {
        SymbolGlyph($r('sys.symbol.eye_slash')).fontSize(AppSize.iconXs).fontColor([this.gt().ink])
      }
      .width(SESSION_CORNER_SNOOZE_BUTTON_WIDTH - 10).height(28).borderRadius(AppRadius.sm)
      .margin({ left: 6 })
      .backgroundColor(this.hovered ? this.gt().subtle : 'rgba(127,127,127,0)')
      .accessibilityText(t('common.session_window_chrome.corner_snooze', undefined, '暂时隐藏右上角按钮',
        this.i18nRevision))
      .accessibilityRole(AccessibilityRoleType.BUTTON)
      .onHover((hovered: boolean): void => { this.hovered = hovered; })
      .onClick((): void => { this.onSnooze(); })
      // The system's buttons sit here, over the pane.
      Blank().width(this.buttonsWidth)
    }
    .height(SESSION_TITLE_BAR_HEIGHT)
    .backgroundColor(this.gt().barFill)
    .backgroundEffect(this.gt().menuEffect)
    .borderRadius({ bottomLeft: AppRadius.lg })
    .shadow(this.gt().menuShadow)
    .onHover((hovered: boolean): void => { this.onHoverChange(hovered); })
    // Nothing on the pane reaches the remote picture under it.
    .onMouse((event: MouseEvent): void => { event.stopPropagation(); })
  }
}
