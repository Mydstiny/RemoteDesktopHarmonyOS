import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { appUiButtonFill, appUiSwitchOnColor, appUiTint } from '../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { AppTheme, Palette } from '../../common/Theme';
import { SessionGlassTone, sessionGlass, sessionGlassPalette } from '../../common/SessionGlass';
import { sessionEdgeFade } from '../../common/SessionEdgeFade';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { liquidSwitch } from '../ui/LiquidSwitch';
import { MoonlightPadTester } from './MoonlightPadTester';
import { MoonlightPad, MoonlightPadMotor } from '../../services/MoonlightPads';
import {
  MoonlightPadBrand, MoonlightPadSettings, defaultMoonlightPadSettings, moonlightPadButtonLabel
} from '../../services/MoonlightControllerBrandPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

const DEADZONES: number[] = [0, 0.05, 0.1, 0.15, 0.2, 0.3];
const STRENGTHS: number[] = [0.4, 0.7, 1];

/** A maker's colour, only for the small tile beside its name. */
function brandColor(brand: MoonlightPadBrand, accent: string): string {
  if (brand === 'xbox') { return '#107C10'; }
  if (brand === 'playstation') { return '#0070D1'; }
  if (brand === 'nintendo') { return '#E60012'; }
  return accent;
}

function brandName(brand: MoonlightPadBrand, revision: number): string {
  if (brand === 'xbox') { return 'Xbox'; }
  if (brand === 'playstation') { return 'PlayStation'; }
  if (brand === 'nintendo') { return 'Nintendo'; }
  if (brand === '8bitdo') { return t('moonlight.pad.brand.8bitdo', undefined, '8BitDo 八位堂', revision); }
  if (brand === 'gamesir') { return t('moonlight.pad.brand.gamesir', undefined, 'GameSir 盖世小鸡', revision); }
  if (brand === 'flydigi') { return t('moonlight.pad.brand.flydigi', undefined, '飞智', revision); }
  if (brand === 'betop') { return t('moonlight.pad.brand.betop', undefined, '北通', revision); }
  if (brand === 'machenike') { return t('moonlight.pad.brand.machenike', undefined, '机械师', revision); }
  if (brand === 'gulikit') { return t('moonlight.pad.brand.gulikit', undefined, 'GuliKit 谷粒', revision); }
  if (brand === 'logitech') { return t('moonlight.pad.brand.logitech', undefined, '罗技', revision); }
  if (brand === 'razer') { return t('moonlight.pad.brand.razer', undefined, '雷蛇', revision); }
  if (brand === 'steam') { return 'Steam'; }
  return t('moonlight.pad.brand.generic', undefined, '通用手柄', revision);
}

export function moonlightPadTitle(pad: MoonlightPad, revision: number): string {
  return pad.identity.model.length > 0 ? pad.identity.model : brandName(pad.identity.brand, revision);
}

/** 手柄: the settings of the connected pad, made for its brand. Without one, how to connect it. */
@Component
export struct MoonlightPadPanel {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop pads: MoonlightPad[] = [];
  @Prop settings: MoonlightPadSettings = defaultMoonlightPadSettings();
  @Prop motor: MoonlightPadMotor = 'none';
  @Prop controllerReady: boolean = false;
  @Prop bodyMaxHeight: number = 560;
  @State private guideHeld: boolean = false;
  onChange: (settings: MoonlightPadSettings) => void = (_settings: MoonlightPadSettings): void => {};
  onTestVibration: () => void = (): void => {};
  onRefresh: () => void = (): void => {};
  onOpenVirtualController: () => void = (): void => {};
  onClose: () => void = (): void => {};

  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  private pal(): Palette { return sessionGlassPalette(this.accentColor, this.gt().dark); }
  private pad(): MoonlightPad | null { return this.pads.length > 0 ? this.pads[0] : null; }
  private brand(): MoonlightPadBrand { return this.pad()?.identity.brand ?? 'other'; }

  private change(edit: (next: MoonlightPadSettings) => void): void {
    const next: MoonlightPadSettings = JSON.parse(JSON.stringify(this.settings)) as MoonlightPadSettings;
    edit(next);
    this.onChange(next);
  }

  private subtitle(): string {
    const pad: MoonlightPad | null = this.pad();
    if (pad === null) {
      return t('moonlight.pad.none.title', undefined, '没有连接手柄', this.i18nRevision);
    }
    const link: string = pad.link === 'usb' ? 'USB' :
      pad.link === 'bluetooth' ? t('moonlight.pad.bluetooth', undefined, '蓝牙', this.i18nRevision) : '';
    const maker: string = brandName(pad.identity.brand, this.i18nRevision);
    return [maker, link, this.controllerReady ? t('moonlight.pad.in_use', undefined, '正在使用', this.i18nRevision) :
      t('moonlight.pad.waiting', undefined, '等待串流就绪', this.i18nRevision)]
      .filter((part: string): boolean => part.length > 0).join(' · ');
  }

  /** What this brand's owner should know. */
  private tip(): string {
    const brand: MoonlightPadBrand = this.brand();
    if (brand === 'xbox') {
      return t('moonlight.pad.tip.xbox', undefined,
        'Xbox 键会作为 Guide 键发给主机。系统没有向应用开放手柄自带的马达。', this.i18nRevision);
    }
    if (brand === 'playstation') {
      return t('moonlight.pad.tip.playstation', undefined,
        '游戏里会显示 ✕○□△ 图标。系统没有向应用开放触摸板、体感、灯条和自适应扳机。', this.i18nRevision);
    }
    if (brand === 'nintendo') {
      return t('moonlight.pad.tip.nintendo', undefined,
        '按键默认按位置对应，最下面的键相当于 Xbox 的 A。想按字母对应，请打开下面两个互换开关。', this.i18nRevision);
    }
    return t('moonlight.pad.tip.generic', undefined,
      '手柄有多种模式时，建议切到 Xbox（XInput）模式，按键最全。切换方法请看手柄说明书。', this.i18nRevision);
  }

  private swapTitle(first: number, second: number): string {
    const layout = this.pad()?.identity.layout ?? 'xbox';
    return t('moonlight.pad.swap', [{ key: 'first', value: moonlightPadButtonLabel(first, layout) },
      { key: 'second', value: moonlightPadButtonLabel(second, layout) }], '互换 {first} 和 {second}', this.i18nRevision);
  }

  private motorText(): string {
    if (this.motor === 'pad') { return t('moonlight.pad.motor.pad', undefined, '用手柄的马达震动', this.i18nRevision); }
    if (this.motor === 'device') {
      return t('moonlight.pad.motor.device', undefined, '系统没有开放这只手柄的马达，改用本机震动', this.i18nRevision);
    }
    return t('moonlight.pad.motor.none', undefined, '系统没有开放这只手柄的马达，本机也没有马达，无法震动', this.i18nRevision);
  }

  private nearest(values: number[], value: number): number {
    let best: number = 0;
    for (let i: number = 1; i < values.length; i++) {
      if (Math.abs(values[i] - value) < Math.abs(values[best] - value)) { best = i; }
    }
    return best;
  }

  @Builder private section(title: string) {
    Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink2)
      .width('100%').margin({ top: AppSpace.xl, bottom: AppSpace.md, left: AppSpace.xs })
  }

  @Builder private label(title: string, detail: string) {
    Column() {
      Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
        .fontFamily(AppTheme.fontFamily)
      if (detail.length > 0) {
        Text(detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
          .fontFamily(AppTheme.fontFamily).margin({ top: AppSpace.xxs })
      }
    }.alignItems(HorizontalAlign.Start)
  }

  @Builder private switchRow($$: PadSwitchRow) {
    Row() {
      Column() { this.label($$.title, $$.detail) }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: $$.on })
        .contentModifier(liquidSwitch(appUiSwitchOnColor(this.accentColor, this.pal().text)))
        .selectedColor(appUiSwitchOnColor(this.accentColor, this.pal().text))
        .enabled($$.enabled).opacity($$.enabled ? 1 : 0.5)
        .accessibilityText($$.title)
        .onChange((on: boolean): void => { if (on !== $$.on) { $$.set(on); } })
    }.width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
      .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
  }

  @Builder private line() {
    Divider().color(this.pal().divider).margin({ left: AppSpace.lg, right: AppSpace.lg })
  }

  @Builder private testCard() {
    Column() {
      MoonlightPadTester({ layoutKind: this.pad()?.identity.layout ?? 'xbox', guideHeld: this.guideHeld })
      Text(t('moonlight.pad.test_hint', undefined, '按下按键或推动摇杆，对应位置会亮起。面板打开时不会发给主机。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
        .width('100%').textAlign(TextAlign.Center)
        .padding({ left: AppSpace.lg, right: AppSpace.lg, bottom: AppSpace.lg })
    }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  @Builder private layoutCard() {
    Column() {
      this.switchRow({ title: this.swapTitle(0x1000, 0x2000), detail: '', on: this.settings.swapFaceAB, enabled: true,
        set: (on: boolean): void => { this.change((next: MoonlightPadSettings): void => { next.swapFaceAB = on; }); } })
      this.line()
      this.switchRow({ title: this.swapTitle(0x4000, 0x8000), detail: '', on: this.settings.swapFaceXY, enabled: true,
        set: (on: boolean): void => { this.change((next: MoonlightPadSettings): void => { next.swapFaceXY = on; }); } })
      this.line()
      Column({ space: AppSpace.md }) {
        Column() {
          this.label(t('moonlight.pad.type', undefined, '主机看到的手柄', this.i18nRevision),
            t('moonlight.pad.type_detail', undefined, '决定游戏里显示哪种按键图标，重新串流后生效', this.i18nRevision))
        }.width('100%').alignItems(HorizontalAlign.Start)
        SlidingSegment({
          glassTheme: this.gt().dark ? 'dark' : 'light',
          labels: [t('moonlight.pad.type_auto', undefined, '自动', this.i18nRevision), 'Xbox', 'PlayStation', 'Nintendo'],
          selected: this.settings.type, tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('moonlight.pad.type', undefined, '主机看到的手柄', this.i18nRevision),
          onSelect: (index: number): void => { this.change((next: MoonlightPadSettings): void => { next.type = index; }); }
        })
      }.width('100%').padding(AppSpace.lg)
    }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  @Builder private feelCard() {
    Column({ space: AppSpace.lg }) {
      Column({ space: AppSpace.md }) {
        Column() {
          this.label(t('moonlight.pad.stick_deadzone', undefined, '摇杆死区', this.i18nRevision),
            t('moonlight.pad.stick_deadzone_detail', undefined, '松手后视角还在动，就调大一点', this.i18nRevision))
        }.width('100%').alignItems(HorizontalAlign.Start)
        SlidingSegment({
          glassTheme: this.gt().dark ? 'dark' : 'light',
          labels: DEADZONES.map((value: number): string => Math.round(value * 100).toString() + '%'),
          selected: this.nearest(DEADZONES, this.settings.stickDeadzone), tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('moonlight.pad.stick_deadzone', undefined, '摇杆死区', this.i18nRevision),
          onSelect: (index: number): void => {
            this.change((next: MoonlightPadSettings): void => { next.stickDeadzone = DEADZONES[index]; });
          }
        })
      }.width('100%')
      Column({ space: AppSpace.md }) {
        Column() {
          this.label(t('moonlight.pad.trigger_deadzone', undefined, '扳机死区', this.i18nRevision), '')
        }.width('100%').alignItems(HorizontalAlign.Start)
        SlidingSegment({
          glassTheme: this.gt().dark ? 'dark' : 'light',
          labels: DEADZONES.map((value: number): string => Math.round(value * 100).toString() + '%'),
          selected: this.nearest(DEADZONES, this.settings.triggerDeadzone), tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('moonlight.pad.trigger_deadzone', undefined, '扳机死区', this.i18nRevision),
          onSelect: (index: number): void => {
            this.change((next: MoonlightPadSettings): void => { next.triggerDeadzone = DEADZONES[index]; });
          }
        })
      }.width('100%')
    }.width('100%').padding(AppSpace.lg).backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  @Builder private vibrationCard() {
    Column() {
      this.switchRow({ title: t('moonlight.pad.vibration', undefined, '跟随主机震动', this.i18nRevision),
        detail: this.motorText(), on: this.settings.vibration && this.motor !== 'none', enabled: this.motor !== 'none',
        set: (on: boolean): void => { this.change((next: MoonlightPadSettings): void => { next.vibration = on; }); } })
      if (this.motor !== 'none' && this.settings.vibration) {
        Row({ space: AppSpace.md }) {
          Column() {
            SlidingSegment({
              glassTheme: this.gt().dark ? 'dark' : 'light',
              labels: [t('moonlight.pad.strength_low', undefined, '弱', this.i18nRevision),
                t('moonlight.pad.strength_mid', undefined, '中', this.i18nRevision),
                t('moonlight.pad.strength_high', undefined, '强', this.i18nRevision)],
              selected: this.nearest(STRENGTHS, this.settings.vibrationStrength), tone: SlidingSegmentTone.ACCENT,
              a11yPrefix: t('moonlight.pad.strength', undefined, '震动强度', this.i18nRevision),
              onSelect: (index: number): void => {
                this.change((next: MoonlightPadSettings): void => { next.vibrationStrength = STRENGTHS[index]; });
              }
            })
          }.layoutWeight(1)
          AppButton({ label: t('moonlight.pad.vibration_test', undefined, '试一下', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM,
            onTap: (): void => { this.onTestVibration(); } })
        }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, bottom: AppSpace.lg })
      }
    }.width('100%').backgroundColor(this.pal().card).borderRadius(AppRadius.xl)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
  }

  build() {
    Column() {
      Row() {
        Stack() {
          SymbolGlyph($r('sys.symbol.gamecontroller_fill')).fontSize(AppSize.iconLg)
            .fontColor([brandColor(this.brand(), this.accentColor)]).accessibilityLevel('no')
        }.width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.xl)
          .backgroundColor(appUiTint(brandColor(this.brand(), this.accentColor), '1C'))
        Column() {
          Text(this.pads.length > 0 ? moonlightPadTitle(this.pads[0], this.i18nRevision) :
            t('moonlight.moonlightphysicalcontrollers.3c40a2', undefined, '实体手柄', this.i18nRevision))
            .fontSize(AppType.headline.size).fontWeight(AppWeight.bold).fontColor(this.gt().ink)
            .fontFamily(AppTheme.fontFamily).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle()).fontSize(AppType.caption.size).fontColor(this.gt().ink2).margin({ top: AppSpace.xxs })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1).margin({ left: AppSpace.lg })
        Button() {
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconXs).fontColor([this.gt().ink2])
        }.width(AppSize.controlSm).height(AppSize.controlSm).padding(0).borderRadius(AppRadius.full)
          .backgroundColor(this.gt().track)
          .responseRegion({ x: -6, y: -6, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
          .focusBox({
            margin: LengthMetrics.vp(AppStroke.thin),
            strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
            strokeWidth: LengthMetrics.vp(AppStroke.focus)
          })
          .onClick((): void => { this.onClose(); })
          .accessibilityText(t('moonlight.moonlightphysicalcontrollers.eda8ac', undefined, '关闭实体手柄管理', this.i18nRevision))
      }.width('100%').alignItems(VerticalAlign.Center)

      Scroll() {
        Column() {
          if (this.pads.length > 0) {
            Text(this.tip()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight + 2)
              .fontColor(this.gt().ink2).width('100%').margin({ bottom: AppSpace.lg })
            this.testCard()
            this.section(t('moonlight.pad.section_buttons', undefined, '按键', this.i18nRevision))
            this.layoutCard()
            this.section(t('moonlight.pad.section_feel', undefined, '手感', this.i18nRevision))
            this.feelCard()
            this.section(t('moonlight.moonlightphysicalcontrollers.198e04', undefined, '震动反馈', this.i18nRevision))
            this.vibrationCard()
            Text(t('moonlight.pad.combo', [
              { key: 'first', value: moonlightPadButtonLabel(0x20, this.pads[0].identity.layout) },
              { key: 'second', value: moonlightPadButtonLabel(0x10, this.pads[0].identity.layout) }],
              '串流时同时按住 {first} 和 {second} 约 1.5 秒，可以打开控制中心。', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.gt().ink2)
              .width('100%').margin({ top: AppSpace.xl })
            if (this.pads.length > 1) {
              Text(t('moonlight.pad.more', undefined, '同时连了多只手柄时，目前只有一只能控制主机。', this.i18nRevision))
                .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.gt().ink2)
                .width('100%').margin({ top: AppSpace.md })
            }
          } else {
            Text(t('moonlight.pad.none.detail', undefined, '用蓝牙或 USB 连上手柄，这里会自动认出品牌并显示它的设置。', this.i18nRevision))
              .fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontColor(this.gt().ink2)
              .width('100%').margin({ top: AppSpace.md, bottom: AppSpace.md })
          }
          Row({ space: AppSpace.md }) {
            if (this.pads.length > 0) {
              AppButton({ label: t('moonlight.pad.reset', undefined, '恢复默认', this.i18nRevision),
                kind: AppButtonKind.SECONDARY, stretch: true,
                onTap: (): void => { this.onChange(defaultMoonlightPadSettings()); } }).layoutWeight(1)
            } else {
              AppButton({ label: t('moonlight.moonlightphysicalcontrollers.7bdeca', undefined, '重新检测', this.i18nRevision),
                kind: AppButtonKind.SECONDARY, stretch: true, onTap: (): void => { this.onRefresh(); } }).layoutWeight(1)
            }
            AppButton({ label: t('moonlight.moonlightphysicalcontrollers.884fac', undefined, '打开虚拟手柄（备用）', this.i18nRevision),
              kind: this.pads.length > 0 ? AppButtonKind.SECONDARY : AppButtonKind.PRIMARY, stretch: true,
              isEnabled: this.controllerReady,
              onTap: (): void => { this.onOpenVirtualController(); } }).layoutWeight(1)
          }.width('100%').margin({ top: AppSpace.xl, bottom: AppSpace.xxl })
        }.width('100%')
      }.width('100%').scrollBar(BarState.Off).margin({ top: AppSpace.lg }).fadingEdge(true, sessionEdgeFade())
        .constraintSize({ maxHeight: this.bodyMaxHeight })
    }
    .width('100%').padding({ left: AppSpace.xxl, right: AppSpace.xxl, top: AppSpace.xxl })
    // The pad's keys light the drawing up; they must not press the panel's own buttons.
    .onKeyEventDispatch((event: KeyEvent): boolean => {
      if (event.keySource !== KeySource.JOYSTICK) { return false; }
      if (event.keyCode === KeyCode.KEYCODE_BUTTON_MODE) {
        this.guideHeld = event.type === KeyType.Down;
      }
      return true;
    })
  }
}

/** One object, so the row follows a change. */
interface PadSwitchRow {
  title: string;
  detail: string;
  on: boolean;
  enabled: boolean;
  set: (on: boolean) => void;
}
