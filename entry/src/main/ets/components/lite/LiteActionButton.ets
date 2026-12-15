import { curves, PathShape } from '@kit.ArkUI';
import { AppConfig, AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppElevationLevel, appElevation, AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { I18N_STORAGE_REVISION_KEY, t } from '../../services/i18n/I18nService';

/** What was pressed: its middle and its size, in vp of the window. */
export interface LiteOrigin {
  x: number;
  y: number;
  w?: number;
  h?: number;
}

/** Where a component stands in the window now, `shift` (liteShiftOf) added. */
export function liteBoxOf(ui: UIContext, id: string, shift: LiteOrigin): LiteOrigin {
  try {
    const box = ui.getComponentUtils().getRectangleById(id);
    const w: number = ui.px2vp(box.size.width);
    const h: number = ui.px2vp(box.size.height);
    return { x: ui.px2vp(box.windowOffset.x) + w / 2 + shift.x, y: ui.px2vp(box.windowOffset.y) + h / 2 + shift.y, w: w, h: h };
  } catch (_error) { return { x: 0, y: 0 }; }
}

/** How far off the system has a component: inside a sheet it leaves the status bar's height out. A press tells. */
export function liteShiftOf(ui: UIContext, id: string, press: ClickEvent): LiteOrigin {
  const none: LiteOrigin = { x: 0, y: 0 };
  try {
    // The keyboard presses a button nowhere.
    if (press.windowX === 0 && press.windowY === 0) { return none; }
    const box = ui.getComponentUtils().getRectangleById(id);
    const shift: LiteOrigin = { x: press.windowX - press.x - ui.px2vp(box.windowOffset.x), y: press.windowY - press.y - ui.px2vp(box.windowOffset.y) };
    return Number.isFinite(shift.x) && Number.isFinite(shift.y) ? shift : none;
  } catch (_error) { return none; }
}

/** How the button looks and what it says; the defaults are 「应用」. */
export class LiteButtonLook {
  idle: string = '';
  pending: string = '';
  success: string = '';
  height: number = AppSize.controlLg;
  fontSize: number = AppType.callout.size;
  /** '' is the accent. */
  fill: string = '';
  ink: string = '';
  rim: string = '';
}

let applyCount: number = 0;
/** The droplet melts in. */
export const LITE_MERGE_MS: number = 360;
/** Either side of the label. */
const SIDE: number = AppSpace.xxxl;

/** Where the body and its drop stand in the button's box, vp: the body's two ends, the drop's middle. */
export class LiteForm {
  left: number = 0;
  right: number = 0;
  drop: number = 0;
}

function liteGap(look: LiteButtonLook): number { return look.height * 0.25; }

/** How wide a label is drawn, vp. */
function liteLabelWidth(ui: UIContext, look: LiteButtonLook, text: string): number {
  const size: number = Math.min(ui.fp2px(look.fontSize), ui.vp2px(look.fontSize) * AppType.denseMaxFontScale);
  return ui.px2vp(ui.getMeasureUtils().measureText({ textContent: text, fontSize: size.toString() + 'px',
    fontWeight: AppWeight.semibold, fontFamily: AppConfig.fontFamily })) + 2;
}

/** The button's box: as wide as the widest it gets, so that nothing around it ever moves. */
export function liteBoxWidth(ui: UIContext, look: LiteButtonLook, labels: string[]): number {
  let most: number = SIDE * 2 + liteLabelWidth(ui, look, labels[0]) + liteGap(look) + look.height;
  for (let i = 1; i < labels.length; i++) { most = Math.max(most, SIDE + liteLabelWidth(ui, look, labels[i]) + look.height); }
  return Math.ceil(most);
}

/** Its form in a box `box` wide: in the middle, or all along it. */
export function liteFormOf(ui: UIContext, look: LiteButtonLook, label: string, merged: boolean, stretch: boolean, box: number): LiteForm {
  const form: LiteForm = new LiteForm();
  const h: number = look.height;
  const apart: number = merged ? 0 : liteGap(look) + h;
  const whole: number = stretch ? box : SIDE + liteLabelWidth(ui, look, label) + (merged ? h : SIDE + apart);
  form.left = (box - whole) / 2;
  form.right = form.left + whole - apart;
  form.drop = form.left + whole - h / 2;
  return form;
}

/** The middle of the label: of what the drop leaves of the body. */
function liteLabelAt(form: LiteForm, merged: boolean, height: number): number {
  return merged ? (form.left + SIDE + form.right - height) / 2 : (form.left + form.right) / 2;
}

/**
 * The body, the drop and the bridge between them as one outline (pixels): two drops of one size, the classic metaball,
 * the bridge thinning to nothing as they part. One outline, so that they can never come apart from each other.
 */
export function liteOutline(left: number, right: number, drop: number, height: number): string {
  const r: number = height / 2 - 0.75;
  const c: number = height / 2;
  const f = (n: number): string => n.toFixed(2);
  const arc = (big: boolean, x: number, y: number): string => ` A${f(r)} ${f(r)} 0 ${big ? 1 : 0} 1 ${f(x)} ${f(y)}`;
  const from: number = left + c;
  const to: number = Math.max(from, right - c);
  const pill = (end: number): string => `M${f(from)} ${f(c - r)} L${f(end)} ${f(c - r)}` + arc(false, end + r, c) + arc(false, end, c + r) +
    ` L${f(from)} ${f(c + r)}` + arc(false, from - r, c) + arc(false, from, c - r) + ' Z';
  const apart: number = drop - to;
  const most: number = height * 1.2;
  if (apart <= 1) { return pill(Math.max(to, drop)); }
  if (apart >= most) {
    return pill(to) + ` M${f(drop)} ${f(c - r)}` + arc(false, drop + r, c) + arc(false, drop, c + r) + arc(false, drop - r, c) +
      arc(false, drop, c - r) + ' Z';
  }
  const u: number = apart < height ? Math.acos(apart / height) : 0;
  const v: number = 0.5 * Math.min(1, (most - apart) / (most - height * 0.6));
  const turn: number = u + (Math.PI / 2 - u) * v;
  const dx: number = r * Math.cos(turn);
  const dy: number = r * Math.sin(turn);
  const pull: number = r * Math.min(v * 2.4, Math.max(0, apart - 2 * dx) / height) * Math.min(1, apart * 2 / height);
  const hx: number = pull * Math.sin(turn);
  const hy: number = pull * Math.cos(turn);
  return `M${f(from)} ${f(c - r)} L${f(to)} ${f(c - r)}` + arc(false, to + dx, c - dy) +
    ` C${f(to + dx + hx)} ${f(c - dy + hy)} ${f(drop - dx - hx)} ${f(c - dy + hy)} ${f(drop - dx)} ${f(c - dy)}` +
    arc(true, drop - dx, c + dy) +
    ` C${f(drop - dx - hx)} ${f(c + dy - hy)} ${f(to + dx + hx)} ${f(c + dy - hy)} ${f(to + dx)} ${f(c + dy)}` +
    arc(false, to, c + r) + ` L${f(from)} ${f(c + r)}` + arc(false, from - r, c) + arc(false, from, c - r) + ' Z';
}

/** A form on its way to another, in pixels: one value, for all of it to move as one. */
class LiteShape implements AnimatableArithmetic<LiteShape> {
  readonly left: number;
  readonly right: number;
  readonly drop: number;
  readonly tall: number;

  constructor(left: number, right: number, drop: number, tall: number) {
    this.left = left;
    this.right = right;
    this.drop = drop;
    this.tall = tall;
  }

  plus(o: LiteShape): AnimatableArithmetic<LiteShape> {
    return new LiteShape(this.left + o.left, this.right + o.right, this.drop + o.drop, this.tall + o.tall);
  }

  subtract(o: LiteShape): AnimatableArithmetic<LiteShape> {
    return new LiteShape(this.left - o.left, this.right - o.right, this.drop - o.drop, this.tall - o.tall);
  }

  multiply(k: number): AnimatableArithmetic<LiteShape> {
    return new LiteShape(this.left * k, this.right * k, this.drop * k, this.tall * k);
  }

  equals(o: LiteShape): boolean {
    return this.left === o.left && this.right === o.right && this.drop === o.drop && this.tall === o.tall;
  }

  outline(): string { return liteOutline(this.left, this.right, this.drop, this.tall); }
}

@AnimatableExtend(Path)
function liteForm(shape: LiteShape) {
  .commands(shape.outline())
}

/** What is drawn in it stays inside the same outline. */
@AnimatableExtend(Column)
function liteWithin(shape: LiteShape) {
  .clipShape(new PathShape({ commands: shape.outline() }))
}

/** One letter of a label that has just changed: it comes in out of a blur, a little after the one before it. */
@Component
struct LiteLetter {
  letter: string = '';
  index: number = 0;
  color: ResourceColor = '#FFFFFF';
  fontSize: number = AppType.callout.size;
  /** There already: the button itself has only just appeared. */
  settled: boolean = false;
  @State private come: boolean = false;

  aboutToAppear(): void {
    if (this.settled) { this.come = true; return; }
    setTimeout((): void => {
      this.getUIContext().animateTo({ duration: AppMotion.duration(250), delay: AppMotion.delay(this.index * 18), curve: Curve.EaseOut },
        (): void => { this.come = true; });
    }, 16);
  }

  build() {
    Text(this.letter).fontSize(this.fontSize).fontWeight(AppWeight.semibold).fontColor(this.color)
      .fontFamily(AppConfig.fontFamily).maxFontScale(AppType.denseMaxFontScale)
      .opacity(this.come ? 1 : 0).blur(this.come ? 0 : 8)
  }
}

/**
 * The look of Liquid Glass UI's Action Button (MIT), in the app's own colours: the arrow floats beside the button as
 * a drop; pressed, the drop stretches back on a bridge and melts in, the label changes letter by letter, and on the
 * success the whole of it swells and lights up from its middle.
 *
 * Its box never changes size, and all of it is placed from one form (left, right, drop) moved by one animation.
 */
@Component
export struct LiteActionButton {
  @StorageProp(I18N_STORAGE_REVISION_KEY) @Watch('onLabels') i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accent: string = '#007DFF';
  /** 'idle', 'pending' or 'success'. */
  @Prop @Watch('onPhase') phase: string = 'idle';
  /** Fill the width it is given. */
  @Prop stretch: boolean = false;
  /** It floats over what it stands on. */
  @Prop raised: boolean = false;
  @Prop @Watch('onLabels') look: LiteButtonLook = new LiteButtonLook();
  /** The app's theme, or the one of the page it stands on. */
  @Prop themeOverride: string = '';
  @State private shown: string = 'idle';
  @State private box: number = 0;
  @State private left: number = 0;
  @State private right: number = 0;
  @State private drop: number = 0;
  @State private labelAt: number = 0;
  @State private shape: LiteShape = new LiteShape(0, 1, 0, 1);
  @State private swollen: boolean = false;
  private changed: boolean = false;
  private timer: number = -1;

  aboutToAppear(): void {
    this.shown = this.phase;
    if (!this.stretch) { this.box = this.wide(); }
    this.place();
  }

  aboutToDisappear(): void { if (this.timer !== -1) { clearTimeout(this.timer); this.timer = -1; } }

  private wide(): number {
    return liteBoxWidth(this.getUIContext(), this.look, [this.label('idle'), this.label('pending'), this.label('success')]);
  }

  private place(): void {
    if (this.box <= 0) { return; }
    const merged: boolean = this.shown !== 'idle';
    const form: LiteForm = liteFormOf(this.getUIContext(), this.look, this.label(this.shown), merged, this.stretch, this.box);
    this.left = form.left;
    this.right = form.right;
    this.drop = form.drop;
    this.labelAt = liteLabelAt(form, merged, this.look.height);
    this.shape = new LiteShape(this.px(form.left), this.px(form.right), this.px(form.drop), this.px(this.look.height));
  }

  private onLabels(): void {
    if (!this.stretch) { this.box = this.wide(); }
    this.place();
  }

  private fill(): string { return this.look.fill.length > 0 ? this.look.fill : this.pal().primary; }

  private ink(): string { return this.look.ink.length > 0 ? this.look.ink : this.pal().onPrimary; }

  private dark(): boolean { return (this.themeOverride.length > 0 ? this.themeOverride : this.theme) !== 'light'; }

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  private label(phase: string): string {
    if (this.look.idle.length > 0) {
      return phase === 'pending' ? this.look.pending : (phase === 'success' ? this.look.success : this.look.idle);
    }
    if (phase === 'pending') { return t('lite.applying', undefined, '正在应用', this.i18nRevision); }
    if (phase === 'success') { return t('lite.applied_short', undefined, '已应用', this.i18nRevision); }
    return t('lite.apply', undefined, '应用', this.i18nRevision);
  }

  private letters(): string[] { return Array.from(this.label(this.shown)); }

  private onPhase(): void {
    if (this.phase === this.shown) { return; }
    this.changed = true;
    this.shown = this.phase;
    const ui: UIContext = this.getUIContext();
    ui.animateTo({ duration: AppMotion.duration(LITE_MERGE_MS), curve: curves.cubicBezierCurve(0.3, 0.7, 0.2, 1) },
      (): void => { this.place(); });
    if (this.phase !== 'success' || AppMotion.reduced()) { return; }
    ui.animateTo(AppMotion.spring(AppMotion.springOf(0.3, 0.7)), (): void => { this.swollen = true; });
    this.timer = setTimeout((): void => {
      this.timer = -1;
      ui.animateTo(AppMotion.spring(AppMotion.springGentle()), (): void => { this.swollen = false; });
    }, 620);
  }

  private px(vp: number): number { return this.getUIContext().vp2px(vp); }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.box > 0) {
        if (this.raised) {
          Column().width(Math.max(0, this.right - this.left)).height(this.look.height).borderRadius(AppRadius.full)
            .backgroundColor(this.fill()).translate({ x: this.left })
            .shadow(appElevation(this.shown === 'idle' ? AppElevationLevel.HIGH : AppElevationLevel.NONE, this.dark()))
          Column().width(this.look.height).height(this.look.height).borderRadius(AppRadius.full)
            .backgroundColor(this.fill()).translate({ x: this.drop - this.look.height / 2 })
            .shadow(appElevation(this.shown === 'idle' ? AppElevationLevel.HIGH : AppElevationLevel.NONE, this.dark()))
        }
        Path().width('100%').height(this.look.height).fill(this.fill()).strokeWidth(0).antiAlias(true)
          .liteForm(this.shape)
        // The light of a success, from its middle.
        Column() {
          Column().width('100%').height('100%')
            .radialGradient({ center: ['50%', '50%'], radius: '60%', colors: [['#8CFFFFFF', 0], ['#00FFFFFF', 1]] })
            .opacity(this.swollen ? 1 : 0)
        }
        .width('100%').height(this.look.height)
        .liteWithin(this.shape)
        if (this.look.rim.length > 0) {
          Path().width('100%').height(this.look.height).fillOpacity(0).stroke(this.look.rim).strokeWidth(0.75).antiAlias(true)
            .liteForm(this.shape)
        }

        Row() {
          if (this.shown === 'idle') {
            Text(this.label('idle')).fontSize(this.look.fontSize).fontWeight(AppWeight.semibold).fontColor(this.ink())
              .fontFamily(AppConfig.fontFamily).maxFontScale(AppType.denseMaxFontScale).maxLines(1)
          } else {
            ForEach(this.letters(), (letter: string, index: number): void => {
              LiteLetter({ letter: letter, index: index, settled: !this.changed, color: this.ink(), fontSize: this.look.fontSize })
            }, (letter: string, index: number): string => this.shown + index.toString() + letter)
          }
        }
        .width('100%').height(this.look.height).justifyContent(FlexAlign.Center).translate({ x: this.labelAt - this.box / 2 })

        Stack() {
          if (this.shown === 'pending') {
            LoadingProgress().width(AppSize.iconMd).height(AppSize.iconMd).color(this.ink())
              .transition(TransitionEffect.OPACITY.animation(AppMotion.ease(AppMotion.quick)))
          } else {
            SymbolGlyph(this.shown === 'success' ? $r('sys.symbol.checkmark') : $r('sys.symbol.arrow_right'))
              .fontSize(AppSize.iconMd).fontColor([this.ink()])
              .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.4, y: 0.4 }))
                .animation(AppMotion.spring(AppMotion.springSnappy())))
          }
        }.width(this.look.height).height(this.look.height).translate({ x: this.drop - this.look.height / 2 })
      }
    }
    .width(this.stretch ? '100%' : this.box).height(this.look.height)
    .scale(this.swollen ? { x: 1.06, y: 1.08 } : { x: 1, y: 1 })
    .onSizeChange((_old: SizeOptions, now: SizeOptions): void => {
      if (!this.stretch) { return; }
      this.box = Number(now.width ?? 0);
      this.place();
    })
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON).accessibilityText(this.label(this.shown))
  }
}

/** 「应用」. Once the drop has melted in, `onApply` is told where the button stands: the change spreads from under it. */
@Component
export struct LiteApplyButton {
  @Prop enabledNow: boolean = true;
  /** Fill the width it is given. */
  @Prop stretch: boolean = false;
  @Prop raised: boolean = false;
  onApply: (origin: LiteOrigin) => void = (_origin: LiteOrigin): void => {};
  @State private pressed: boolean = false;
  @State private phase: string = 'idle';
  private look: LiteButtonLook = new LiteButtonLook();
  private readonly boxId: string = 'lite-apply-' + (++applyCount).toString();
  private shift: LiteOrigin = { x: 0, y: 0 };
  private timer: number = -1;

  aboutToDisappear(): void { if (this.timer !== -1) { clearTimeout(this.timer); } }

  private hold(down: boolean): void {
    this.getUIContext().animateTo(AppMotion.spring(AppMotion.springSnappy()), (): void => { this.pressed = down; });
  }

  private press(): void {
    if (!this.enabledNow || this.phase !== 'idle') { return; }
    this.phase = 'pending';
    this.timer = setTimeout((): void => {
      this.onApply(this.capsule());
      // What it was pressed in usually closes; where it does not, it can be pressed again.
      this.timer = setTimeout((): void => { this.timer = -1; this.phase = 'idle'; }, 2500);
    }, AppMotion.duration(LITE_MERGE_MS) + 40);
  }

  /** Where the capsule itself stands, the drop melted in. */
  private capsule(): LiteOrigin {
    const ui: UIContext = this.getUIContext();
    const box: LiteOrigin = liteBoxOf(ui, this.boxId, this.shift);
    const wide: number = box.w ?? 0;
    if (wide <= 0) { return box; }
    const form: LiteForm = liteFormOf(ui, this.look, t('lite.applying', undefined, '正在应用'), true, this.stretch, wide);
    return { x: box.x - wide / 2 + (form.left + form.right) / 2, y: box.y, w: form.right - form.left, h: box.h };
  }

  build() {
    Row() {
      LiteActionButton({ phase: this.phase, stretch: this.stretch, raised: this.raised, look: this.look })
    }
    .width(this.stretch ? '100%' : undefined)
    .opacity(this.enabledNow ? 1 : 0.4)
    .scale({ x: this.pressed ? 0.97 : 1, y: this.pressed ? 0.97 : 1 })
    .focusable(true).enabled(this.enabledNow)
    .id(this.boxId)
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.hold(true); }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.hold(false); }
    })
    .onClick((event: ClickEvent): void => {
      this.shift = liteShiftOf(this.getUIContext(), this.boxId, event);
      this.press();
    })
  }
}
