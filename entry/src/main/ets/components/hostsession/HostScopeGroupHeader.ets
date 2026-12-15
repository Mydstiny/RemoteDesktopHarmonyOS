/**
 * HostScopeGroupHeader.ets — a session panel group title with the 「本机单独 N 项」 capsule (plan 2026-12-09 §9.6, Q5).
 *
 * The capsule appears only when the host changed at least one item of the group; its menu offers 应用到所有主机,
 * 恢复跟随全局 and 这台主机的单独设置 (the summary). Counts and abilities come from HostSessionOverrideStore and the
 * catalog; the header only draws them.
 */
import { AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { sessionGlassPalette } from '../../common/SessionGlass';
import { AppMotion, Palette } from '../../common/Theme';
import { RemoteSessionInputOwner } from '../../services/RemoteSessionInputOwner';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';
import { i18nParam } from '../../services/i18n/I18nTypes';

const CAPSULE_HEIGHT: number = 24;
const CAPSULE_DOT: number = 6;
const PRESS_SCALE: number = 0.96;

/** 「本机单独 N 项」 with the count filled in. */
export function hostScopeOverrideCountText(count: number, revision: number): string {
  return t('common.host_scope.group_badge', [i18nParam('count', count)], '本机单独 {count} 项', revision);
}

@Component
export struct HostScopeGroupHeader {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Consume('sessionInputOwner') sessionInputOwner: RemoteSessionInputOwner = new RemoteSessionInputOwner();
  @Prop title: string = '';
  /** Items of this group the host changed on its own. */
  @Prop count: number = 0;
  /** At least one changed item may be applied to all hosts (Q7 items may not). */
  @Prop canApplyAll: boolean = false;
  @Prop dark: boolean = false;
  @Prop accentColor: string = '#007DFF';
  /** Unique per panel, for the session input owner. */
  @Prop menuOwnerId: string = 'HostScopeGroupHeader';
  @State private pressed: boolean = false;
  onApplyAll: () => void = (): void => {};
  onFollowGlobal: () => void = (): void => {};
  onOpenSummary: () => void = (): void => {};

  private pal(): Palette {
    return sessionGlassPalette(this.accentColor, this.dark);
  }

  private menu(): Array<MenuElement> {
    const items: Array<MenuElement> = [];
    items.push({
      value: t('common.host_scope.action.apply_all', undefined, '应用到所有主机', this.i18nRevision),
      enabled: this.canApplyAll,
      action: (): void => { this.onApplyAll(); }
    });
    items.push({
      value: t('common.host_scope.action.follow_global', undefined, '恢复跟随全局', this.i18nRevision),
      action: (): void => { this.onFollowGlobal(); }
    });
    items.push({
      value: t('common.host_scope.action.open_summary', undefined, '这台主机的单独设置', this.i18nRevision),
      action: (): void => { this.onOpenSummary(); }
    });
    return items;
  }

  build() {
    if (this.title === '') {
      // Capsule only: a panel that draws its own section title places this beside it.
      Row() { this.capsule() }
    } else {
      Row({ space: AppSpace.md }) {
        Text(this.title)
          .fontSize(AppType.footnote.size)
          .lineHeight(AppType.footnote.lineHeight)
          .fontWeight(AppWeight.semibold)
          .fontColor(this.pal().text2)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        this.capsule()
      }
      .width('100%')
      .constraintSize({ minHeight: AppSize.minPointerTarget })
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  capsule() {
      // Always built (hidden at 0) so 恢复跟随全局 does not remove the capsule under its own menu.
      Row({ space: AppSpace.xs }) {
        Circle()
          .width(CAPSULE_DOT)
          .height(CAPSULE_DOT)
          .fill(this.pal().primary)
        Text(hostScopeOverrideCountText(this.count, this.i18nRevision))
          .fontSize(AppType.caption.size)
          .lineHeight(AppType.caption.lineHeight)
          .fontWeight(AppWeight.medium)
          .fontColor(this.pal().primary)
          .maxLines(1)
        SymbolGlyph($r('sys.symbol.chevron_down'))
          .fontSize(AppSize.iconXs - 2)
          .fontColor([this.pal().primary])
      }
      .height(CAPSULE_HEIGHT)
      .padding({ left: AppSpace.md + 2, right: AppSpace.md })
      .borderRadius(CAPSULE_HEIGHT / 2)
      .backgroundColor(this.pal().primarySoft)
      .scale({ x: this.pressed ? PRESS_SCALE : 1, y: this.pressed ? PRESS_SCALE : 1 })
      .animation(this.pressed ? { duration: 80, curve: Curve.EaseOut } :
        { duration: AppMotion.standard, curve: AppMotion.springSnappy() })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.pressed = true; }
        else if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = false; }
      })
      // The capsule is 24 tall; the hit area reaches the 44 touch target.
      .responseRegion({ x: -AppSpace.md, y: -(AppSize.minTouchTarget - CAPSULE_HEIGHT) / 2,
        width: '120%', height: AppSize.minTouchTarget })
      .accessibilityText(hostScopeOverrideCountText(this.count, this.i18nRevision))
      .bindMenu(this.menu(), {
        placement: Placement.BottomRight,
        onAppear: (): void => { this.sessionInputOwner.appeared(this.menuOwnerId + ':Menu:group'); },
        onDisappear: (): void => { this.sessionInputOwner.disappeared(this.menuOwnerId + ':Menu:group'); }
      })
      .visibility(this.count > 0 ? Visibility.Visible : Visibility.None)
  }
}
