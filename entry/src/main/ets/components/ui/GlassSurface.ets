import rdpnapi from 'librdpnapi.so';
import { AppMotion } from '../../common/Theme';

/** '#RGB', '#RRGGBB', '#AARRGGBB' or 'rgb(a)(…)' as red, green, blue and how solid, 0..1 each; grey where it is none. */
export function glassColor(text: string): number[] {
  const hex: string = /^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$/.exec(text)?.[1] ?? '';
  if (hex.length > 0) {
    const six: string = hex.length === 3 ? Array.from(hex).map((c: string): string => c + c).join('') : hex.slice(-6);
    const n: number = parseInt(six, 16);
    return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255, hex.length === 8 ? parseInt(hex.slice(0, 2), 16) / 255 : 1];
  }
  const parts: number[] = (/^rgba?\(([^)]*)\)$/.exec(text.trim())?.[1] ?? '').split(',').map((one: string): number => parseFloat(one));
  return parts.length >= 3 && parts.every((one: number): boolean => Number.isFinite(one)) ?
    [parts[0] / 255, parts[1] / 255, parts[2] / 255, parts.length > 3 ? parts[3] : 1] : [0.5, 0.5, 0.5, 1];
}

/** `over` laid on the solid `under`. */
export function glassLaid(over: number[], under: number[]): number[] {
  return [0, 1, 2].map((i: number): number => over[i] * over[3] + under[i] * (1 - over[3])).concat([1]);
}

/** How far apart two solid colours are to the eye: their contrast, 1..21. */
export function glassContrast(a: number[], b: number[]): number {
  const light = (c: number[]): number => {
    const l: number[] = c.slice(0, 3).map((v: number): number => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4));
    return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2];
  };
  const one: number = light(a);
  const two: number = light(b);
  return (Math.max(one, two) + 0.05) / (Math.min(one, two) + 0.05);
}

/** The numbers are the native renderer's (cpp/render/glass_control.h, Kind). */
export enum GlassKind {
  SLIDER = 0,
  SWITCH = 1,
  CHECKBOX = 2,
  TABS = 3
}

export interface GlassPicture {
  pixels: ArrayBuffer;
  width: number;
  height: number;
}

/** What a glass control is asked to be: cpp/render/glass_control.h, Param. Lengths in vp, colours from glassColor. */
export class GlassAsk {
  canvasW: number = 0;
  canvasH: number = 0;
  left: number = 0;
  middle: number = 0;
  length: number = 0;
  thickness: number = 0;
  value: number = 0;
  drag: number = -1;
  pressed: boolean = false;
  pressX: number = 0;
  track: number[] = glassColor('#C6C5C9');
  fill: number[] = glassColor('#0A6CFF');
  ground: number[] = glassColor('#FFFFFF');
  knob: number[] = glassColor('#FFFFFF');
  edge: number[] = glassColor('#E9EBEF');
  ink: number[] = glassColor('#1D1D1F');
  under: number[] = glassColor('#1D1D1F');
  dark: boolean = false;
  extra: number = 0;
  options: number = 0;
  gap: number = 0;

  numbers(): number[] {
    const rgb = (c: number[]): number[] => c.slice(0, 3);
    return [this.canvasW, this.canvasH, this.left, this.middle, this.length, this.thickness, this.value, this.drag,
      this.pressed ? 1 : 0, this.pressX, 0]
      .concat(this.track, rgb(this.fill), rgb(this.ground), rgb(this.knob), rgb(this.edge), rgb(this.ink), rgb(this.under),
        [this.dark ? 1 : 0, AppMotion.reduced() ? 1 : 0, this.extra, this.options, this.gap]);
  }
}

/** Not there by then: the control moves as it did without it. */
const COME_MS: number = 320;
/** It has settled, its light gone out. */
const REST_MS: number = 1100;
/** Before that it has landed: what it covers may take up the look it will have without it. */
const LANDED_MS: number = 700;
/** The plain control stands again; the canvas, over it, is let fade and only then taken away. */
export const GLASS_FADE_MS: number = 140;
const LEAVE_MS: number = 220;
const MISSES: number = 6;

/**
 * When a control wears its glass: from the moment it is touched (or changed) until it has settled again. At rest it is
 * plain components that look the same, so a page full of controls costs nothing.
 */
export class GlassTurn {
  private static misses: number = 0;
  private static warmed: boolean = false;
  private up: boolean = false;
  private leaving: boolean = false;
  private coming: number = -1;
  private resting: number = -1;
  private readonly show: (up: boolean, there: boolean) => void;
  private readonly late: () => void;
  private readonly landed: () => void;
  private landing: number = -1;

  /**
   * `show`: whether the canvas is to be mounted, and whether it has been drawn. `late`: it did not come in time.
   * `landed`: it lies where it is to rest, and goes soon.
   */
  constructor(show: (up: boolean, there: boolean) => void, late: () => void, landed: () => void = (): void => {}) {
    this.show = show;
    this.late = late;
    this.landed = landed;
  }

  /** The first control to come up has the renderer built, before it is needed. */
  static warm(): void {
    if (GlassTurn.warmed || AppMotion.reduced()) { return; }
    GlassTurn.warmed = true;
    rdpnapi.glassWarm();
  }

  /** It is touched or about to move. False when it is to do without. */
  wake(): boolean {
    if (AppMotion.reduced() || GlassTurn.misses >= MISSES) { return false; }
    this.rest(false);
    if (!this.up) {
      this.up = true;
      this.show(true, false);
      this.coming = setTimeout((): void => { this.miss(); }, COME_MS);
    } else if (this.leaving) {
      this.show(true, true);
    }
    this.leaving = false;
    return true;
  }

  /** The canvas has been drawn, or cannot be. */
  drawn(well: boolean): void {
    if (this.coming !== -1) { clearTimeout(this.coming); this.coming = -1; }
    if (!this.up) { return; }
    if (!well) { this.miss(); return; }
    GlassTurn.misses = 0;
    this.show(true, true);
  }

  /** Nobody holds it any more. */
  letGo(): void { this.rest(true); }

  stop(): void {
    this.rest(false);
    if (this.coming !== -1) { clearTimeout(this.coming); this.coming = -1; }
    this.up = false;
    this.leaving = false;
  }

  private rest(soon: boolean): void {
    if (this.resting !== -1) { clearTimeout(this.resting); this.resting = -1; }
    if (this.landing !== -1) { clearTimeout(this.landing); this.landing = -1; }
    if (!soon || !this.up) { return; }
    this.landing = setTimeout((): void => {
      this.landing = -1;
      this.landed();
    }, LANDED_MS);
    this.resting = setTimeout((): void => {
      // The plain control first, and the canvas gone only once that is on the screen: no frame without either.
      this.leaving = true;
      this.show(true, false);
      this.resting = setTimeout((): void => {
        this.resting = -1;
        this.stop();
        this.show(false, false);
      }, LEAVE_MS);
    }, REST_MS);
  }

  private miss(): void {
    GlassTurn.misses++;
    this.stop();
    this.show(false, false);
    this.late();
  }
}

/**
 * A glass control's canvas: Liquid Glass UI's own shader and springs (cpp/render/glass_control.h). It only shows; the
 * control around it takes the touches. Its size stays what it was as it came up.
 */
@Component
export struct GlassCanvas {
  kind: GlassKind = GlassKind.SLIDER;
  /** Where it starts from; from there it moves to `numbers`. */
  from: number[] = [];
  @Prop @Watch('push') numbers: number[] = [];
  makeLabels: () => GlassPicture | null = (): GlassPicture | null => null;
  onDrawn: (drawn: boolean) => void = (_drawn: boolean): void => {};
  private glassId: number = 0;
  private timer: number = -1;
  private readonly controller: XComponentController = new XComponentController();

  aboutToDisappear(): void { this.stop(); }

  /** Plain numbers: the observed array that comes in is none the native side can read. */
  private plain(list: number[]): number[] {
    const out: number[] = [];
    for (const one of list) { out.push(one); }
    return out;
  }

  private start(): void {
    const ui: UIContext = this.getUIContext();
    if (this.glassId !== 0 || this.from.length < 2) { return; }
    this.glassId = rdpnapi.glassCreate(this.controller.getXComponentSurfaceId(), this.kind, Math.round(ui.vp2px(this.from[0])),
      Math.round(ui.vp2px(this.from[1])), this.plain(this.from));
    if (this.glassId === 0) { this.onDrawn(false); return; }
    if (this.kind === GlassKind.TABS) {
      const picture: GlassPicture | null = this.makeLabels();
      if (picture === null) { this.onDrawn(false); return; }
      rdpnapi.glassLabels(this.glassId, picture.pixels, picture.width, picture.height);
    }
    this.push();
    this.timer = setInterval((): void => {
      if (!rdpnapi.glassDrawn(this.glassId)) { return; }
      clearInterval(this.timer);
      this.timer = -1;
      this.onDrawn(true);
    }, 8);
  }

  private stop(): void {
    if (this.timer !== -1) { clearInterval(this.timer); this.timer = -1; }
    if (this.glassId !== 0) { rdpnapi.glassDestroy(this.glassId); this.glassId = 0; }
  }

  private push(): void {
    if (this.glassId !== 0) { rdpnapi.glassSet(this.glassId, this.plain(this.numbers)); }
  }

  build() {
    XComponent({ type: XComponentType.TEXTURE, controller: this.controller })
      .width('100%').height('100%')
      .backgroundColor(Color.Transparent).hitTestBehavior(HitTestMode.None).focusable(false).accessibilityLevel('no')
      .onLoad((): void => { this.start(); })
      .onDestroy((): void => { this.stop(); })
  }
}

/** A pill of round ends, as the glass has them (the system's own corners are a little squarer): for Path, in pixels. */
export function glassPill(x: number, y: number, width: number, height: number): string {
  const r: number = height / 2;
  const end: number = x + Math.max(width, height);
  const f = (n: number): string => n.toFixed(2);
  return `M${f(x + r)} ${f(y)} L${f(end - r)} ${f(y)} A${f(r)} ${f(r)} 0 0 1 ${f(end - r)} ${f(y + height)} L${f(x + r)} ${f(y + height)} A${f(r)} ${f(r)} 0 0 1 ${f(x + r)} ${f(y)} Z`;
}
