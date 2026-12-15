import { LengthMetrics } from '@kit.ArkUI';
import { AppConfig, Palette } from '../common/Theme';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../common/SessionGlass';
import { appUiOnAccentText, appUiSwitchOnColor } from '../common/AppUiColorPolicy';
import { RemoteWheelSpeedControl } from './RemoteWheelSpeedControl';
import {
  normalizeRemoteWheelSpeed,
  remoteWheelSessionSpeedChoices,
  remoteWheelSpeedLabel
} from '../services/RemoteWheelPreferencePolicy';
import { HostScopeDot } from './hostsession/HostScopeDot';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { liquidSwitch } from './ui/LiquidSwitch';

/**
 * A session's 滚轮 controls (the VNC rail's and HarmonyOS Link panel's 滚轮): direction and speed, kept for this host and
 * applied at once. Also says how to scroll by touch.
 */
@Component
export struct RemoteSessionWheelPanel {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  @Prop protocol: string = 'vnc';
  @Prop protocolLabel: string = 'VNC';
  @Prop reverse: boolean = false;
  @Prop speed: number = 100;
  /** 会话设置跟随主机: the items this host changed on its own (reverseWheel / wheelSpeed show their dots). */
  @Prop scopeOverridden: string[] = [];
  onScopeApplyAll: (keys: string[]) => void = (_keys: string[]): void => {};
  onScopeFollowGlobal: (keys: string[]) => void = (_keys: string[]): void => {};
  onReverse: (on: boolean) => void = (_on: boolean): void => {};
  onSpeed: (speed: number) => void = (_speed: number): void => {};
  onClose: () => void = (): void => {};

  private pal(): Palette { return sessionGlassPalette(this.accent, this.gt().dark); }

  private current(): number { return normalizeRemoteWheelSpeed(this.speed, this.protocol); }

  @Builder
  private ownDot(key: string) {
    HostScopeDot({
      visible: this.scopeOverridden.indexOf(key) >= 0, canApplyAll: true, dark: this.gt().dark,
      accentColor: this.accent, menuOwnerId: 'RemoteSessionWheelPanel:' + key,
      onApplyAll: (): void => { this.onScopeApplyAll([key]); },
      onFollowGlobal: (): void => { this.onScopeFollowGlobal([key]); }
    })
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(t('settings.remotesessionwheelpanel.06de74', undefined, '滚轮', this.i18nRevision)).fontSize(17).fontWeight(FontWeight.Bold).fontColor(this.gt().ink).fontFamily(AppConfig.fontFamily)
          Text(this.protocolLabel + t('settings.remotesessionwheelpanel.per_host', undefined, ' · 只对这台主机生效', this.i18nRevision)).fontSize(12).fontColor(this.gt().ink2)
            .fontFamily(AppConfig.fontFamily).margin({ top: 3 })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button() { SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2]) }
          .width(30).height(30).padding(0).borderRadius(15).backgroundColor(this.gt().track)
          .accessibilityText(t('settings.remotesessionwheelpanel.acbda2', undefined, '关闭滚轮设置', this.i18nRevision))
          .onClick((): void => { this.onClose(); })
      }.width('100%').padding({ left: 24, right: 20, top: 20, bottom: 14 }).alignItems(VerticalAlign.Center)
      Column({ space: 14 }) {
        Row() {
          Column() {
            Row() {
              Text(t('settings.remotesessionwheelpanel.cb4e5a', undefined, '反转滚轮方向', this.i18nRevision)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
                .fontFamily(AppConfig.fontFamily)
              this.ownDot('reverseWheel')
            }.alignItems(VerticalAlign.Center)
            Text(t('settings.remotesessionwheelpanel.8f5198', undefined, '鼠标滚轮、触控板和三指滑动一起反转', this.i18nRevision)).fontSize(12).fontColor(this.pal().text2)
              .fontFamily(AppConfig.fontFamily).margin({ top: 3 })
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.reverse })
            .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accent, this.pal().text)))
            .selectedColor(appUiSwitchOnColor(this.accent, this.pal().text))
            .accessibilityText(t('settings.remotesessionwheelpanel.d84d74', undefined, '反转 ', this.i18nRevision) + this.protocolLabel + t('settings.remotesessionwheelpanel.0e1459', undefined, ' 滚轮方向', this.i18nRevision))
            .onChange((on: boolean): void => { this.onReverse(on); })
        }.width('100%').constraintSize({ minHeight: 56 }).padding({ left: 15, right: 12, top: 10, bottom: 10 })
        .backgroundColor(this.pal().card).borderRadius(14)

        Column({ space: 10 }) {
          Row() {
            Row() {
              Text(t('settings.remotesessionwheelpanel.8c423b', undefined, '滚轮速度', this.i18nRevision)).fontSize(14).fontWeight(FontWeight.Medium).fontColor(this.pal().text)
                .fontFamily(AppConfig.fontFamily)
              this.ownDot('wheelSpeed')
            }.layoutWeight(1).alignItems(VerticalAlign.Center)
            Text(remoteWheelSpeedLabel(this.current())).fontSize(14).fontWeight(FontWeight.Medium)
              .fontColor(this.gt().ink2).fontFamily(AppConfig.fontFamily)
          }.width('100%')
          RemoteWheelSpeedControl({
            speed: this.current(),
            protocol: this.protocol,
            accent: this.accent,
            textColor: this.pal().text,
            mutedColor: this.pal().text2,
            buttonColor: this.pal().surface,
            onCommit: (speed: number): void => { this.onSpeed(speed); }
          })
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
            ForEach(remoteWheelSessionSpeedChoices(this.protocol), (speed: number): void => {
              Text(speed.toString() + '%').fontSize(13).height(36).padding({ left: 14, right: 14 })
                .textAlign(TextAlign.Center).borderRadius(18)
                .fontColor(this.current() === speed ? appUiOnAccentText(this.accent) : this.pal().text)
                .backgroundColor(this.current() === speed ? this.accent : this.pal().surface)
                .accessibilityText(t('settings.remotesessionwheelpanel.bb40cf', undefined, '滚轮速度 ', this.i18nRevision) + speed.toString() + '%' + (this.current() === speed ? t('settings.remotesessionwheelpanel.2a9fe8', undefined, '，已选中', this.i18nRevision) : ''))
                .onClick((): void => { this.onSpeed(speed); })
            }, (speed: number): string => speed.toString() + (this.current() === speed ? '-on' : '-off'))
          }.width('100%')
          Text(t('settings.remotesessionwheelpanel.505d9c', undefined, '触屏上双指或三指滑动滚动（上下、左右）；画面放大后双指改为移动画面，滚动用三指。', this.i18nRevision))
            .fontSize(12).lineHeight(18).fontColor(this.pal().text2).fontFamily(AppConfig.fontFamily).width('100%')
        }.width('100%').padding({ left: 15, right: 15, top: 14, bottom: 14 })
        .backgroundColor(this.pal().card).borderRadius(14)
      }.width('100%').padding({ left: 20, right: 20, top: 4, bottom: 24 })
    }.width('100%')
  }
}
