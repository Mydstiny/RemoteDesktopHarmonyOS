/**
 * HostScopeDot.ets — marks an item the host changed on its own (plan 2026-12-09 §9.6, Q5).
 *
 * HostScopeDot: the 6 vp dot placed after the item's label; tapping it (44 vp hit area) opens the item menu.
 * HostScopeItemArea: wraps a whole setting row so a long press or a right click on it opens the same menu
 * (应用到所有主机 / 恢复跟随全局). The subtree is stable; the menu only opens while the item is overridden.
 */
import { AppSize } from '../../common/AppTokens';
import { sessionGlassPalette } from '../../common/SessionGlass';
import { Palette } from '../../common/Theme';
import { RemoteSessionInputOwner } from '../../services/RemoteSessionInputOwner';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';

/** The dot's diameter (vp). */
export const HOST_SCOPE_DOT_SIZE: number = 6;
const DOT_SIZE: number = HOST_SCOPE_DOT_SIZE;

function itemMenu(canApplyAll: boolean, revision: number, onApplyAll: () => void,
  onFollowGlobal: () => void): Array<MenuElement> {
  const items: Array<MenuElement> = [];
  items.push({
    value: t('common.host_scope.action.apply_all', undefined, '应用到所有主机', revision),
    enabled: canApplyAll,
    action: (): void => { onApplyAll(); }
  });
  items.push({
    value: t('common.host_scope.action.follow_global', undefined, '恢复跟随全局', revision),
    action: (): void => { onFollowGlobal(); }
  });
  return items;
}

@Component
export struct HostScopeDot {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop visible: boolean = false;
  @Prop canApplyAll: boolean = false;
  @Prop dark: boolean = false;
  @Prop accentColor: string = '#007DFF';
  /** Unique per item, for the session input owner. */
  @Prop menuOwnerId: string = 'HostScopeDot';
  onApplyAll: () => void = (): void => {};
  onFollowGlobal: () => void = (): void => {};

  private pal(): Palette {
    return sessionGlassPalette(this.accentColor, this.dark);
  }

  // Always built (hidden when not overridden) so choosing 恢复跟随全局 does not remove the node under its own menu.
  build() {
    Column() {
      Circle()
        .width(DOT_SIZE)
        .height(DOT_SIZE)
        .fill(this.pal().primary)
        .margin({ left: DOT_SIZE })
        .responseRegion({ x: -(AppSize.minTouchTarget - DOT_SIZE) / 2, y: -(AppSize.minTouchTarget - DOT_SIZE) / 2,
          width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
        .accessibilityText(t('common.host_scope.dot_a11y', undefined, '这台主机单独设置了此项', this.i18nRevision))
        .bindMenu(itemMenu(this.canApplyAll, this.i18nRevision, (): void => { this.onApplyAll(); },
          (): void => { this.onFollowGlobal(); }), {
          onAppear: (): void => { this.sessionInputOwner.appeared(this.menuOwnerId + ':Menu:dot'); },
          onDisappear: (): void => { this.sessionInputOwner.disappeared(this.menuOwnerId + ':Menu:dot'); }
        })
    }
    .visibility(this.visible ? Visibility.Visible : Visibility.None)
  }
}

@Component
export struct HostScopeItemArea {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  /** The item is overridden: only then do long press and right click open the menu. */
  @Prop overridden: boolean = false;
  @Prop canApplyAll: boolean = false;
  @Prop menuOwnerId: string = 'HostScopeItemArea';
  @State private menuShown: boolean = false;
  onApplyAll: () => void = (): void => {};
  onFollowGlobal: () => void = (): void => {};
  @BuilderParam content: () => void = this.emptyContent;

  @Builder
  emptyContent() {}

  @Builder
  ItemMenu() {
    Menu() {
      MenuItem({ content: t('common.host_scope.action.apply_all', undefined, '应用到所有主机', this.i18nRevision) })
        .enabled(this.overridden && this.canApplyAll)
        .onClick((): void => { this.onApplyAll(); })
      MenuItem({ content: t('common.host_scope.action.follow_global', undefined, '恢复跟随全局', this.i18nRevision) })
        .enabled(this.overridden)
        .onClick((): void => { this.onFollowGlobal(); })
    }
  }

  private openMenu(): void {
    if (this.overridden) { this.menuShown = true; }
  }

  // One stable subtree whatever `overridden` is: the row is never rebuilt mid-gesture, and the menu node (and its
  // input owner) stays until the menu has disappeared. The menu opens only while the item is overridden.
  build() {
    Column() {
      this.content()
    }
    .width('100%')
    .parallelGesture(LongPressGesture({ repeat: false }).onAction((): void => { this.openMenu(); }))
    .onMouse((event: MouseEvent): void => {
      if (event.button === MouseButton.Right && event.action === MouseAction.Release) { this.openMenu(); }
    })
    .bindContextMenu(this.menuShown, this.ItemMenu(), {
      onWillAppear: (): void => {
        this.sessionInputOwner.appeared('HostScopeItemArea:ContextMenu:item' + ':' + this.menuOwnerId);
      },
      onDisappear: (): void => {
        this.menuShown = false;
        this.sessionInputOwner.disappeared('HostScopeItemArea:ContextMenu:item' + ':' + this.menuOwnerId);
      }
    })
  }
}
