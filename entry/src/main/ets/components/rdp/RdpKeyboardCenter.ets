/**
 * RdpKeyboardCenter.ets — RDP「键盘」浮窗
 *
 * 和 RDP 控制中心同样的右侧浮窗：选择系统虚拟键盘或 Windows 软键盘，打开组合键面板，
 * 并直接修改 Windows 软键盘的配列、位置和画面跟随。
 */
import { AppTheme, Palette } from '../../common/Theme';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../../common/SessionGlass';
import { RdpScopeDot, RdpSectionTitle } from './RdpControlCenterParts';
import { HS_SCREEN_AVOIDANCE } from '../../services/hostsession/HostSessionSettingCatalog';
import { RemoteSoftKeyboardSettings } from '../RemoteSoftKeyboardSettings';
import { RDP_SESSION_CONTROL_ACCENT } from '../../services/RdpSessionSidebarPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import { liquidSwitch } from '../ui/LiquidSwitch';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';

@Component
export struct RdpKeyboardCenter {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  @StorageProp('isDesktopDevice') isDesktopDevice: boolean = false;
  @Prop keyboardOpen: boolean = false;
  @Prop softKeyboardOpen: boolean = false;
  @Prop shortcutsOpen: boolean = false;
  /** 屏幕避让: a keyboard moves the picture so the input stays above it. */
  @Prop screenAvoidance: boolean = true;
  @Prop deviceClass: string = 'phone';
  onClose: () => void = (): void => {};
  onOpenSystemKeyboard: () => void = (): void => {};
  onOpenSoftKeyboard: () => void = (): void => {};
  onOpenShortcuts: () => void = (): void => {};
  /** Returns whether the change was saved; a refused change puts the switch back. */
  onScreenAvoidance: (enabled: boolean) => boolean = (_enabled: boolean): boolean => true;
  /** Host-follow settings: the keys this host set on its own (屏幕避让 shows its dot here). */
  @Prop hostScopeOverridden: string[] = [];
  onHostScopeApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onHostScopeFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  @State private avoidanceRevision: number = 0;
  /** 中文经剪贴板发送: non-ASCII text is pasted with Ctrl+V (Linux hosts drop it as key events). */
  @Prop textViaClipboard: boolean = false;
  /** Returns whether the change was saved; a refused change puts the switch back. */
  onTextViaClipboard: (enabled: boolean) => boolean = (_enabled: boolean): boolean => true;
  @State private clipboardRevision: number = 0;

  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }

  private panelWidth(): number {
    if (this.breakpoint === 'sm') { return 268; }
    if (this.isDesktopDevice) { return 420; }
    return 370;
  }

  @Builder
  ChoiceRow(icon: Resource, title: string, detail: string, active: boolean, action: () => void) {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        SymbolGlyph(icon).fontSize(18).fontColor([active ? Color.White : this.pal().text])
      }.width(38).height(38).borderRadius(11)
      .backgroundColor(active ? RDP_SESSION_CONTROL_ACCENT : this.pal().surface)
      Column() {
        Text(title).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
          .fontFamily(AppTheme.fontFamily)
        Text(detail).fontSize(11).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 10 })
      if (active) {
        Text(t('rdp.rdpkeyboardcenter.17230f', undefined, '已打开', this.i18nRevision)).fontSize(11).fontColor(RDP_SESSION_CONTROL_ACCENT)
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([this.pal().text3])
      }
    }.width('100%').constraintSize({ minHeight: 62 }).padding({ left: 10, right: 12, top: 7, bottom: 7 })
    .onClick((): void => { action(); })
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(t('rdp.rdpcontrolcenter.e2766f', undefined, '键盘', this.i18nRevision)).fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(this.gt().ink).fontFamily(AppTheme.fontFamily)
          Text(t('rdp.rdpkeyboardcenter.53f9bd', undefined, '选一种输入方式；再点一次已打开的键盘就收起', this.i18nRevision)).fontSize(12).fontColor(this.gt().ink2)
            .maxLines(2).margin({ top: 3 })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button() { SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2]) }
          .width(30).height(30).padding(0).borderRadius(15).backgroundColor(this.gt().track).margin({ left: 8 })
          .onClick((): void => { this.onClose(); }).accessibilityText(t('rdp.rdpkeyboardcenter.2d945d', undefined, '关闭键盘浮窗', this.i18nRevision))
      }.width('100%').padding({ left: 4 }).alignItems(VerticalAlign.Center)
      Scroll() {
        Column() {
          RdpSectionTitle({ title: t('rdp.rdpcontrolcenter.e2766f', undefined, '键盘', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          Column() {
            this.ChoiceRow($r('sys.symbol.keyboard'), t('rdp.rdpkeyboardcenter.8e1618', undefined, '系统软键盘', this.i18nRevision),
              t('rdp.rdpkeyboardcenter.066c6a', undefined, '输入法打字，支持中文和联想；远端输入框可自动唤起', this.i18nRevision), this.keyboardOpen,
              (): void => { this.onOpenSystemKeyboard(); })
            Divider().color(this.pal().divider).margin({ left: 58 })
            this.ChoiceRow($r('sys.symbol.keyboard'), t('rdp.rdpcontrolcenter.399cc2', undefined, 'Windows 键盘', this.i18nRevision),
              t('rdp.rdpkeyboardcenter.5fb86b', undefined, '实体键盘布局：功能键、方向键、Win/Alt/Ctrl 和小键盘', this.i18nRevision), this.softKeyboardOpen,
              (): void => { this.onOpenSoftKeyboard(); })
            Divider().color(this.pal().divider).margin({ left: 58 })
            this.ChoiceRow($r('sys.symbol.keyboard'), t('rdp.rdpcontrolcenter.cdb784', undefined, '组合键与功能键', this.i18nRevision),
              t('rdp.rdpkeyboardcenter.855bf8', undefined, 'Windows 快捷键目录与自定义组合', this.i18nRevision), this.shortcutsOpen,
              (): void => { this.onOpenShortcuts(); })
          }.width('100%').backgroundColor(this.pal().card).borderRadius(14)
          .border({ width: 0.5, color: this.pal().cardBorder })
          RdpSectionTitle({ title: t('rdp.rdpkeyboardcenter.bfffd0', undefined, '画面', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          Row() {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.arrow_up_to_line')).fontSize(18)
                .fontColor([this.screenAvoidance ? Color.White : this.pal().text])
            }.width(38).height(38).borderRadius(11)
            .backgroundColor(this.screenAvoidance ? RDP_SESSION_CONTROL_ACCENT : this.pal().surface)
            Column() {
              Row() {
                Text(t('rdp.rdpkeyboardcenter.9244ed', undefined, '屏幕避让', this.i18nRevision)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
                  .fontFamily(AppTheme.fontFamily)
                RdpScopeDot({ itemKey: HS_SCREEN_AVOIDANCE, overridden: this.hostScopeOverridden,
                  applyAll: [HS_SCREEN_AVOIDANCE],
                  onApplyAll: (keys: string[]): void => { this.onHostScopeApplyAll(keys); },
                  onFollowGlobal: (keys: string[]): void => { this.onHostScopeFollowGlobal(keys); } })
              }.alignItems(VerticalAlign.Center)
              Text(this.screenAvoidance ? t('rdp.rdpkeyboardcenter.ec529b', undefined, '键盘弹出时画面上移，输入位置留在键盘上方', this.i18nRevision) : t('rdp.rdpkeyboardcenter.0d230d', undefined, '键盘弹出时画面保持不动，键盘覆盖在画面上', this.i18nRevision))
                .fontSize(11).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 10, right: 8 })
            ForEach([this.avoidanceRevision], (_revision: number): void => {
              Toggle({ type: ToggleType.Switch, isOn: this.screenAvoidance })
                .contentModifier(liquidSwitch(RDP_SESSION_CONTROL_ACCENT))
                .selectedColor(RDP_SESSION_CONTROL_ACCENT)
                .onChange((isOn: boolean): void => {
                  if (isOn !== this.screenAvoidance && !this.onScreenAvoidance(isOn)) { this.avoidanceRevision++; }
                })
                .accessibilityText(t('rdp.rdpkeyboardcenter.9244ed', undefined, '屏幕避让', this.i18nRevision))
            }, (revision: number): string => 'avoidance-' + revision.toString())
          }.width('100%').constraintSize({ minHeight: 62 }).padding({ left: 10, right: 12, top: 7, bottom: 7 })
          .backgroundColor(this.pal().card).borderRadius(14)
          .border({ width: 0.5, color: this.pal().cardBorder })
          RdpSectionTitle({ title: t('rdp.rdpkeyboardcenter.e88504', undefined, '输入', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          Row() {
            Stack({ alignContent: Alignment.Center }) {
              SymbolGlyph($r('sys.symbol.text_clipboard')).fontSize(18)
                .fontColor([this.textViaClipboard ? Color.White : this.pal().text])
            }.width(38).height(38).borderRadius(11)
            .backgroundColor(this.textViaClipboard ? RDP_SESSION_CONTROL_ACCENT : this.pal().surface)
            Column() {
              Text(t('rdp.rdpkeyboardcenter.ad4195', undefined, '中文经剪贴板发送', this.i18nRevision)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
                .fontFamily(AppTheme.fontFamily)
              Text(this.textViaClipboard ? t('rdp.rdpkeyboardcenter.458780', undefined, '中文等字符放进远端剪贴板后按 Ctrl+V 粘贴，适合 Ubuntu 等 Linux 主机', this.i18nRevision) :
                t('rdp.rdpkeyboardcenter.bbfc35', undefined, 'Linux 主机收不到中文时打开；需要开启剪贴板同步', this.i18nRevision))
                .fontSize(11).fontColor(this.pal().text3).fontFamily(AppTheme.fontFamily)
                .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).margin({ top: 2 })
            }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: 10, right: 8 })
            ForEach([this.clipboardRevision], (_revision: number): void => {
              Toggle({ type: ToggleType.Switch, isOn: this.textViaClipboard })
                .contentModifier(liquidSwitch(RDP_SESSION_CONTROL_ACCENT))
                .selectedColor(RDP_SESSION_CONTROL_ACCENT)
                .onChange((isOn: boolean): void => {
                  if (isOn !== this.textViaClipboard && !this.onTextViaClipboard(isOn)) { this.clipboardRevision++; }
                })
                .accessibilityText(t('rdp.rdpkeyboardcenter.ad4195', undefined, '中文经剪贴板发送', this.i18nRevision))
            }, (revision: number): string => 'text-clipboard-' + revision.toString())
          }.width('100%').constraintSize({ minHeight: 62 }).padding({ left: 10, right: 12, top: 7, bottom: 7 })
          .backgroundColor(this.pal().card).borderRadius(14)
          .border({ width: 0.5, color: this.pal().cardBorder })
          RdpSectionTitle({ title: t('rdp.rdpkeyboardcenter.7ea983', undefined, 'Windows 键盘设置', this.i18nRevision), activation: t('rdp.rdpcontrolcenter.df75c6', undefined, '立即生效', this.i18nRevision) })
          Column() {
            RemoteSoftKeyboardSettings({ family: 'windows', deviceClass: this.deviceClass, embedded: true,
              screenAvoidance: this.screenAvoidance })
          }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
          .backgroundColor(this.pal().card).borderRadius(14)
          .border({ width: 0.5, color: this.pal().cardBorder })
          Column().height(20)
        }.width('100%')
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring).fadingEdge(true, sessionEdgeFade())
      .margin({ top: 4 })
    }
    .width(this.panelWidth()).height('100%')
    .padding({ left: 12, right: 12, top: 14 })
    .borderRadius(24)
    .backgroundEffect(this.gt().effect)
    .linearGradient(this.gt().sheen)
    .border(this.gt().rim)
    .shadow(this.gt().shadow)
    .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
  }
}
