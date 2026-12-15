import { AppMotion } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppButton, AppButtonKind } from '../ui/AppButton';
import { RemoteKeyboardLayout, remoteKeyboardLayoutDescription } from '../../services/RemotePhysicalKeyboardPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** Asks once which keyboard the host expects, on session glass over the picture. */
@Component
export struct MoonlightKeyboardTypeCard {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @Prop cancellable: boolean = false;
  onChoose: (layout: RemoteKeyboardLayout) => void = (_layout: RemoteKeyboardLayout): void => {};
  onCancel: () => void = (): void => {};
  @State private pressId: string = '';
  @State private hoverId: string = '';

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }

  @Builder private choice(layout: RemoteKeyboardLayout, title: string, symbol: Resource) {
    Row({ space: AppSpace.lg }) {
      Stack() {
        SymbolGlyph(symbol).fontSize(AppSize.iconLg).fontColor([this.gt().ink]).accessibilityLevel('no')
      }.width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.lg).backgroundColor(this.gt().key)
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.callout.size).fontWeight(AppWeight.semibold).fontColor(this.gt().ink)
        Text(remoteKeyboardLayoutDescription(layout)).fontSize(AppType.caption.size).fontColor(this.gt().ink2)
          .lineHeight(AppType.caption.lineHeight)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(AppSize.iconSm).fontColor([this.gt().ink3]).accessibilityLevel('no')
    }
    .width('100%').padding(AppSpace.lg).borderRadius(AppRadius.xl)
    .backgroundColor(this.pressId === title ? this.gt().keyPressed :
      (this.hoverId === title ? this.gt().key : this.gt().card))
    .border({ width: AppStroke.hairline, color: this.gt().hairline })
    .scale({ x: this.pressId === title ? 0.985 : 1, y: this.pressId === title ? 0.985 : 1 })
    .animation(AppMotion.ease(AppMotion.instant))
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .onHover((hovered: boolean): void => {
      if (hovered) { this.hoverId = title; } else if (this.hoverId === title) { this.hoverId = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressId = title; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressId = ''; }
    })
    .onClick((): void => { this.onChoose(layout); })
  }

  build() {
    Column({ space: AppSpace.md }) {
      Text(t('moonlight.moonlightsettingspage.b87b5c', undefined, '选择远端键盘类型', this.i18nRevision))
        .fontSize(AppType.title3.size).fontWeight(AppWeight.bold).fontColor(this.gt().ink).width('100%')
      Text(t('moonlight.keyboardtype.hint', undefined, '此选择会保存到这台主机，之后点「键鼠」可以更改。', this.i18nRevision))
        .fontSize(AppType.footnote.size).fontColor(this.gt().ink2).width('100%').margin({ bottom: AppSpace.sm })
      this.choice(RemoteKeyboardLayout.WINDOWS, 'Windows', $r('sys.symbol.keyboard'))
      this.choice(RemoteKeyboardLayout.MACOS, 'macOS', $r('sys.symbol.keyboard'))
      if (this.cancellable) {
        AppButton({ label: t('common.action.cancel', undefined, '取消', this.i18nRevision), kind: AppButtonKind.TEXT,
          stretch: true, onTap: (): void => { this.onCancel(); } }).width('100%')
      }
    }
    .width('90%').constraintSize({ maxWidth: 440 })
    .padding(AppSpace.xxl).borderRadius(AppRadius.xxxl)
    .backgroundEffect(this.gt().effect).linearGradient(this.gt().sheen)
    .border(this.gt().rim).shadow(this.gt().shadow)
  }
}
