import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { AppMotion } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

export type MoonlightControllerSemanticElement =
  'faceA' | 'faceB' | 'faceX' | 'faceY' | 'dpad' | 'leftStick' |
  'rightStick' | 'leftTrigger' | 'rightTrigger' | 'leftShoulder' |
  'rightShoulder' | 'leftStickClick' | 'rightStickClick' | 'menu' |
  'back' | 'special';
export type MoonlightControllerSemanticPhase = 'begin' | 'change' | 'end' | 'cancel';

export interface MoonlightControllerSemanticEvent {
  element: MoonlightControllerSemanticElement;
  phase: MoonlightControllerSemanticPhase;
  pointerId: number;
  primary: number;
  secondary: number;
}


/**
 * The direction pad keys. Three keys and two gaps make 112vp, the stick's width, so the pad never widens the left
 * column (a portrait phone has no room to spare). The keys touch each other, so they cannot borrow a 44vp area.
 */
const DPAD_KEY: number = 36;
const DPAD_GAP: number = AppSpace.xxs;

// The controller floats over the stream: its white-on-dark colours are fixed so it reads over any picture.
@Component
export struct MoonlightControllerOverlay {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('accentColor') accentColor: string = '#007DFF';
  @Prop inputCapabilityReady: boolean = false;
  @Prop editing: boolean = false;
  @Prop physicalControllerPathReady: boolean = false;
  @Prop physicalControllerName: string = '';
  @Prop physicalControllerSlot: number = -1;
  @State private activeButtons: string[] = [];
  @State private leftStickX: number = 0;
  @State private leftStickY: number = 0;
  @State private rightStickX: number = 0;
  @State private rightStickY: number = 0;
  private readonly activePointers: Map<string, number> = new Map<string, number>();
  onSemanticEvent: (event: MoonlightControllerSemanticEvent) => void =
    (_event: MoonlightControllerSemanticEvent): void => {};
  onClose: () => void = (): void => {};
  onEditToggle: () => void = (): void => {};

  private controllerPrimary(): string { return '#5B8FF9'; }

  private element(controlId: string): MoonlightControllerSemanticElement {
    if (controlId === 'A') { return 'faceA'; }
    if (controlId === 'B') { return 'faceB'; }
    if (controlId === 'X') { return 'faceX'; }
    if (controlId === 'Y') { return 'faceY'; }
    if (controlId === 'LT') { return 'leftTrigger'; }
    if (controlId === 'RT') { return 'rightTrigger'; }
    if (controlId === 'LB') { return 'leftShoulder'; }
    if (controlId === 'RB') { return 'rightShoulder'; }
    if (controlId === 'L3') { return 'leftStickClick'; }
    if (controlId === 'R3') { return 'rightStickClick'; }
    if (controlId === 'view') { return 'back'; }
    if (controlId === 'guide') { return 'special'; }
    if (controlId === 'menu') { return 'menu'; }
    if (controlId === 'leftStick') { return 'leftStick'; }
    if (controlId === 'rightStick') { return 'rightStick'; }
    return 'dpad';
  }

  private fallbackPointerId(controlId: string): number {
    if (controlId === 'A') { return 101; }
    if (controlId === 'B') { return 102; }
    if (controlId === 'X') { return 103; }
    if (controlId === 'Y') { return 104; }
    if (controlId === 'LT') { return 105; }
    if (controlId === 'RT') { return 106; }
    if (controlId === 'LB') { return 107; }
    if (controlId === 'RB') { return 108; }
    if (controlId === 'L3') { return 109; }
    if (controlId === 'R3') { return 110; }
    if (controlId === 'menu') { return 111; }
    if (controlId === 'view') { return 112; }
    if (controlId === 'guide') { return 113; }
    if (controlId === 'up') { return 114; }
    if (controlId === 'down') { return 115; }
    if (controlId === 'left') { return 116; }
    if (controlId === 'right') { return 117; }
    if (controlId === 'leftStick') { return 118; }
    return 119;
  }

  private pointerId(event: TouchEvent, fallback: number): number {
    const points = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    return points.length > 0 ? Math.max(1, Math.floor(points[0].id) + 1) : fallback;
  }

  private emit(controlId: string, phase: MoonlightControllerSemanticPhase,
    pointerId: number, primary: number = 0, secondary: number = 0): void {
    this.onSemanticEvent({
      element: this.element(controlId), phase: phase, pointerId: pointerId,
      primary: primary, secondary: secondary
    });
  }

  private press(controlId: string, event: TouchEvent): void {
    if (!this.inputCapabilityReady || this.editing) { return; }
    const id: number = this.pointerId(event, this.fallbackPointerId(controlId));
    this.activePointers.set(controlId, id);
    if (this.activeButtons.indexOf(controlId) < 0) {
      this.activeButtons = this.activeButtons.concat([controlId]);
    }
    let primary: number = controlId === 'LT' || controlId === 'RT' ? 1 : 0;
    let secondary: number = 0;
    if (controlId === 'up') { secondary = -1; }
    else if (controlId === 'down') { secondary = 1; }
    else if (controlId === 'left') { primary = -1; }
    else if (controlId === 'right') { primary = 1; }
    this.emit(controlId, 'begin', id, primary, secondary);
  }

  private release(controlId: string, event: TouchEvent, cancelled: boolean): void {
    const pointer: number = this.activePointers.get(controlId) ||
      this.pointerId(event, this.fallbackPointerId(controlId));
    this.activePointers.delete(controlId);
    this.activeButtons = this.activeButtons.filter((value: string): boolean => value !== controlId);
    if (this.inputCapabilityReady && !this.editing) {
      this.emit(controlId, cancelled ? 'cancel' : 'end', pointer);
    }
  }

  private releaseAll(): void {
    this.activePointers.forEach((pointer: number, label: string): void => {
      if (this.inputCapabilityReady && !this.editing) {
        this.emit(label, 'cancel', pointer);
      }
    });
    this.activePointers.clear();
    this.activeButtons = [];
    this.leftStickX = 0; this.leftStickY = 0;
    this.rightStickX = 0; this.rightStickY = 0;
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.thin),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  // A held key shrinks a little (no animation: it follows the touch at once).
  private pressScale(label: string): ScaleOptions {
    return this.activeButtons.indexOf(label) >= 0 ? { x: 0.94, y: 0.94 } : { x: 1, y: 1 };
  }

  @Builder private faceButton(label: string, color: string) {
    Button(label).width(AppSize.controlLg).height(AppSize.controlLg).borderRadius(AppRadius.full)
      .fontSize(AppType.body.size).fontWeight(AppWeight.bold)
      .backgroundColor(this.activeButtons.indexOf(label) >= 0 ? color : 'rgba(255,255,255,0.12)')
      .scale(this.pressScale(label))
      .fontColor('#FFFFFF').enabled(this.inputCapabilityReady && !this.editing)
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.press(label, event); }
        else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.release(label, event, event.type === TouchType.Cancel);
        }
      })
      .accessibilityText(label + t('moonlight.moonlightcontrolleroverlay.90a870', undefined, ' 键', this.i18nRevision))
  }

  @Builder private commandButton(controlId: string, label: string) {
    Button(label).height(AppSize.minTouchTarget).constraintSize({ minWidth: 64, maxWidth: 116 })
      .layoutWeight(1).borderRadius(AppRadius.lg).fontSize(AppType.caption.size)
      .backgroundColor(this.activeButtons.indexOf(controlId) >= 0 ?
        this.controllerPrimary() : 'rgba(255,255,255,0.12)')
      .scale(this.pressScale(controlId))
      .fontColor('#FFFFFF').enabled(this.inputCapabilityReady && !this.editing)
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.press(controlId, event); }
        else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.release(controlId, event, event.type === TouchType.Cancel);
        }
      })
      .accessibilityText(label + t('moonlight.moonlightcontrolleroverlay.90a870', undefined, ' 键', this.i18nRevision))
  }

  private stickTouch(side: 'leftStick' | 'rightStick', event: TouchEvent): void {
    if (!this.inputCapabilityReady || this.editing) { return; }
    const points = event.changedTouches.length > 0 ? event.changedTouches : event.touches;
    const observedPointer: number = this.pointerId(
      event, this.fallbackPointerId(side));
    const pointer: number = this.activePointers.get(side) || observedPointer;
    const element: MoonlightControllerSemanticElement = side;
    let phase: MoonlightControllerSemanticPhase = 'change';
    if (event.type === TouchType.Down) {
      phase = 'begin';
      this.activePointers.set(side, observedPointer);
    }
    else if (event.type === TouchType.Up) { phase = 'end'; }
    else if (event.type === TouchType.Cancel) { phase = 'cancel'; }
    let x: number = 0;
    let y: number = 0;
    if (phase === 'begin' || phase === 'change') {
      if (points.length === 0) { return; }
      x = Math.max(-1, Math.min(1, (points[0].x - 56) / 44));
      y = Math.max(-1, Math.min(1, (points[0].y - 56) / 44));
    }
    if (side === 'leftStick') { this.leftStickX = x; this.leftStickY = y; }
    else { this.rightStickX = x; this.rightStickY = y; }
    this.onSemanticEvent({ element: element, phase: phase, pointerId: pointer,
      primary: x, secondary: y });
    if (phase === 'end' || phase === 'cancel') {
      this.activePointers.delete(side);
    }
  }

  @Builder private stick(side: 'leftStick' | 'rightStick', label: string) {
    Stack({ alignContent: Alignment.Center }) {
      Column().width(104).height(104).borderRadius(52)
        .backgroundColor('rgba(255,255,255,0.08)')
        .border({ width: 1, color: 'rgba(255,255,255,0.16)' })
      Column().width(54).height(54).borderRadius(27)
        .backgroundColor('rgba(255,255,255,0.22)')
        .translate({
          x: (side === 'leftStick' ? this.leftStickX : this.rightStickX) * 24,
          y: (side === 'leftStick' ? this.leftStickY : this.rightStickY) * 24
        })
      Text(label).fontSize(AppType.micro.size).fontColor('rgba(255,255,255,0.64)')
    }.width(112).height(112).opacity(this.inputCapabilityReady && !this.editing ? 1 : 0.55)
      .onTouch((event: TouchEvent): void => { this.stickTouch(side, event); })
  }

  @Builder private dpadButton(direction: 'up' | 'down' | 'left' | 'right', label: string) {
    Button(label).width(DPAD_KEY).height(DPAD_KEY).borderRadius(AppRadius.md).fontSize(AppType.footnote.size)
      .fontWeight(AppWeight.bold)
      .backgroundColor(this.activeButtons.indexOf(direction) >= 0 ? this.accentColor : 'rgba(255,255,255,0.12)')
      .scale(this.pressScale(direction))
      .fontColor('#FFFFFF').enabled(this.inputCapabilityReady && !this.editing)
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) { this.press(direction, event); }
        else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.release(direction, event, event.type === TouchType.Cancel);
        }
      }).accessibilityText(t('moonlight.moonlightcontrolleroverlay.092aaa', undefined, '方向键', this.i18nRevision) + label)
  }

  @Builder private dpad() {
    Column({ space: DPAD_GAP }) {
      this.dpadButton('up', t('moonlight.moonlightcontrolleroverlay.b967ce', undefined, '上', this.i18nRevision))
      Row({ space: DPAD_GAP }) {
        this.dpadButton('left', t('moonlight.moonlightcontrolleroverlay.df3ee6', undefined, '左', this.i18nRevision))
        Column().width(DPAD_KEY).height(DPAD_KEY).borderRadius(AppRadius.md).backgroundColor('rgba(255,255,255,0.07)')
        this.dpadButton('right', t('moonlight.moonlightcontrolleroverlay.851cdd', undefined, '右', this.i18nRevision))
      }
      this.dpadButton('down', t('moonlight.moonlightcontrolleroverlay.a6caf2', undefined, '下', this.i18nRevision))
    }.width(DPAD_KEY * 3 + DPAD_GAP * 2)
  }

  build() {
    Column() {
      Row() {
        Column() {
          Text(t('moonlight.moonlightcontrolleroverlay.0b7d34', undefined, '虚拟手柄', this.i18nRevision)).fontSize(AppType.callout.size).fontWeight(AppWeight.bold).fontColor('#FFFFFF')
          Text(this.physicalControllerName !== '' ?
            this.physicalControllerName + t('moonlight.moonlightcontrolleroverlay.39e66f', undefined, ' · 手柄 ', this.i18nRevision) + (this.physicalControllerSlot + 1).toString() :
            (this.physicalControllerPathReady ?
              t('moonlight.moonlightcontrolleroverlay.b4ead7', undefined, '实体手柄检测已就绪，接入后自动作为 1 号手柄', this.i18nRevision) :
              t('moonlight.moonlightcontrolleroverlay.6033bd', undefined, '当前设备无法检测实体手柄，虚拟手柄不受影响', this.i18nRevision)))
            .fontSize(AppType.caption.size).fontColor('rgba(255,255,255,0.60)').margin({ top: AppSpace.xxs })
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Button(this.editing ? t('moonlight.moonlightcontrolleroverlay.08ead6', undefined, '完成布局', this.i18nRevision) : t('moonlight.moonlightcontrolleroverlay.f7d900', undefined, '编辑布局', this.i18nRevision)).height(AppSize.controlMd).fontSize(AppType.caption.size)
          .borderRadius(AppRadius.md)
          .backgroundColor('rgba(255,255,255,0.10)').fontColor('#FFFFFF')
          .responseRegion({ x: 0, y: -AppSpace.xxs, width: '100%', height: AppSize.minTouchTarget })
          .focusBox(this.focusRing())
          .onClick((): void => { this.releaseAll(); this.onEditToggle(); })
        Button() { SymbolGlyph($r('sys.symbol.xmark')).fontSize(AppSize.iconXs + 1).fontColor(['#FFFFFF']) }
          .width(AppSize.controlMd).height(AppSize.controlMd).borderRadius(AppRadius.full)
          .backgroundColor('rgba(255,255,255,0.10)')
          .responseRegion({ x: -AppSpace.xxs, y: -AppSpace.xxs, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
          .focusBox(this.focusRing())
          .accessibilityText(t('moonlight.moonlightcontrolleroverlay.a30125', undefined, '关闭虚拟手柄', this.i18nRevision))
          .margin({ left: AppSpace.md }).onClick((): void => { this.releaseAll(); this.onClose(); })
      }.width('100%')

      if (!this.inputCapabilityReady) {
        Row() {
          SymbolGlyph($r('sys.symbol.info_circle')).fontSize(AppSize.iconSm).fontColor(['#8FB5FF'])
            .accessibilityLevel('no')
          Text(t('moonlight.moonlightcontrolleroverlay.a3ea6e', undefined, '手柄输入通道尚未就绪；就绪前不会发送任何手柄信号。', this.i18nRevision))
            .fontSize(AppType.caption.size).fontColor('rgba(255,255,255,0.72)').layoutWeight(1)
            .margin({ left: AppSpace.md })
        }.width('100%').padding(AppSpace.md + 2).margin({ top: AppSpace.lg })
          .backgroundColor('rgba(91,143,249,0.12)').borderRadius(AppRadius.md)
      }

      Row() {
        this.faceButton('LT', this.controllerPrimary())
        this.faceButton('LB', this.controllerPrimary())
        Blank().layoutWeight(1)
        Text(t('moonlight.moonlightcontrolleroverlay.7a75e4', undefined, '实体与虚拟手柄的输入会合并发送', this.i18nRevision)).fontSize(AppType.micro.size).fontColor('rgba(255,255,255,0.48)')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(2).textAlign(TextAlign.Center)
        Blank().layoutWeight(1)
        this.faceButton('RB', this.controllerPrimary())
        this.faceButton('RT', this.controllerPrimary())
      }.width('100%').margin({ top: AppSpace.lg + 2 })

      Row() {
        Column({ space: AppSpace.md + 2 }) {
          this.dpad()
          this.stick('leftStick', t('moonlight.moonlightcontrolleroverlay.e57f75', undefined, '左摇杆', this.i18nRevision))
        }
        Blank().layoutWeight(1)
        Column({ space: AppSpace.md }) {
          this.faceButton('Y', this.controllerPrimary())
          Row({ space: 48 }) {
            this.faceButton('X', this.controllerPrimary())
            this.faceButton('B', this.controllerPrimary())
          }
          this.faceButton('A', this.controllerPrimary())
        }.width(160)
        Blank().layoutWeight(1)
        this.stick('rightStick', t('moonlight.moonlightcontrolleroverlay.dd489c', undefined, '右摇杆', this.i18nRevision))
      }.width('100%').alignItems(VerticalAlign.Center).margin({ top: AppSpace.xl })

      Row({ space: AppSpace.md }) {
        this.commandButton('L3', 'L3')
        this.commandButton('view', t('moonlight.moonlightcontrolleroverlay.cebbb4', undefined, '视图', this.i18nRevision))
        this.commandButton('guide', t('moonlight.moonlightcontrolleroverlay.e26405', undefined, '指南', this.i18nRevision))
        this.commandButton('menu', t('moonlight.moonlightcontrolleroverlay.708245', undefined, '菜单', this.i18nRevision))
        this.commandButton('R3', 'R3')
      }.width('100%').margin({ top: AppSpace.md })
    }
    .width('92%').constraintSize({ maxWidth: 760 })
    .padding(AppSpace.xl + 2).backgroundColor('rgba(14,18,28,0.88)').borderRadius(AppRadius.xxl)
    .border({ width: this.editing ? AppStroke.focus : AppStroke.thin,
      color: this.editing ? this.accentColor : 'rgba(255,255,255,0.16)' })
    .transition(AppMotion.fadeScaleTransition())
  }
}
