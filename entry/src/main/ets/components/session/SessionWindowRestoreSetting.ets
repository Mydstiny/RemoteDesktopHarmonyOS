import { common } from '@kit.AbilityKit';
import { AppGroup } from '../ui/AppGroup';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { appToast, AppToastKind } from '../ui/AppFeedback';
import { AccountSessionCoordinator } from '../../services/AccountSessionCoordinator';
import {
  SessionWindowRestoreMode, SessionWindowRestoreState, setSessionWindowRestoreMode
} from '../../services/SessionWindowRestorePolicy';
import { SessionWindowRestoreScope, SessionWindowRestoreStore } from '../../services/SessionWindowRestoreStore';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/**
 * 主机设置 › 恢复窗口大小和位置 (PC only): 每次断开时询问 / 总是恢复 / 不恢复 for this host's session window. The choice
 * is device-local and saves at once, independent of the host form's 保存 (a window's place is this display's).
 */
@Component
export struct SessionWindowRestoreSetting {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  /** The host's id as its session names it (`vnc:<id>` for VNC hosts). */
  @Prop @Watch('load') hostId: string = '';
  @Prop hostLabel: string = '';
  @State private mode: SessionWindowRestoreMode = 'ask';

  aboutToAppear(): void { this.load(); }

  private scope(): SessionWindowRestoreScope {
    return {
      owner: AccountSessionCoordinator.getInstance().currentScope().ownerScopeId || 'device-local',
      hostId: this.hostId.trim()
    };
  }

  private load(): void {
    if (this.hostId.trim().length === 0) { this.mode = 'ask'; return; }
    const context: common.Context = this.getUIContext().getHostContext() as common.Context;
    this.mode = SessionWindowRestoreStore.getInstance().read(context, this.scope()).mode;
  }

  private choose(mode: SessionWindowRestoreMode): void {
    if (mode === this.mode || this.hostId.trim().length === 0) { return; }
    const context: common.Context = this.getUIContext().getHostContext() as common.Context;
    const store: SessionWindowRestoreStore = SessionWindowRestoreStore.getInstance();
    const next: SessionWindowRestoreState = setSessionWindowRestoreMode(store.read(context, this.scope()), mode);
    if (!store.write(context, this.scope(), next, this.hostLabel)) {
      appToast(t('common.session_window_restore.save_failed', undefined, '没能保存窗口设置，请重试',
        this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.mode = mode;
  }

  build() {
    if (this.isDesktopDevice && this.hostId.trim().length > 0) {
      AppGroup({
        title: t('common.session_window_restore.setting_title', undefined, '恢复窗口大小和位置', this.i18nRevision),
        footer: t('common.session_window_restore.setting_footer', undefined,
          '断开时记下会话窗口的大小、位置和是否全屏，下次连接按它打开。只在这台设备上生效，改动立即生效。', this.i18nRevision)
      }) {
        Column() {
          AppChoiceRow({
            title: t('common.session_window_restore.mode_ask', undefined, '每次断开时询问', this.i18nRevision),
            detail: t('common.session_window_restore.mode_ask_detail', undefined, '连续两次选同一项后会自动记住',
              this.i18nRevision),
            selected: this.mode === 'ask',
            onTap: (): void => { this.choose('ask'); }
          })
          AppChoiceRow({
            title: t('common.session_window_restore.mode_restore', undefined, '总是恢复', this.i18nRevision),
            selected: this.mode === 'restore',
            onTap: (): void => { this.choose('restore'); }
          })
          AppChoiceRow({
            title: t('common.session_window_restore.mode_never', undefined, '不恢复', this.i18nRevision),
            selected: this.mode === 'never',
            onTap: (): void => { this.choose('never'); }
          })
        }.width('100%')
      }
    }
  }
}
