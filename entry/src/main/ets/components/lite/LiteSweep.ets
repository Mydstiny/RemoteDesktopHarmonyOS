import { ComponentContent, LevelOrder, UIContext } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import rdpnapi from 'librdpnapi.so';
import { AppMotion, colorLuminance } from '../../common/Theme';
import { appUiButtonFill } from '../../common/AppUiColorPolicy';
import { TopLayerFrame } from './TopLayerFrame';
import { LiteActionButton, LiteButtonLook } from './LiteActionButton';

/** A page as the renderer takes it. */
export interface LitePicture {
  pixels: ArrayBuffer;
  width: number;
  height: number;
}

export interface LiteBox {
  x: number;
  y: number;
  w: number;
  h: number;
}

/** The page under the wave is the page that was there. */
export const LITE_SAME_PAGE: LitePicture = { pixels: new ArrayBuffer(0), width: 0, height: 0 };
/** How long the old page leans in at the least; the droplet has melted in before that. */
const GATHER_MS: number = 850;
/** The wave's own four blues, for an accent too dark or too pale to read as light. */
const BLUES: string[] = ['#0B3FB8', '#0A6CFF', '#5AA9FF', '#D6E9FF'];
/** No frame by then: the change is made without the wave. */
const COVER_LIMIT_MS: number = 1500;
/** Covered but never let go (the app went to the background, the new page would not be photographed). */
const RUN_LIMIT_MS: number = 5000;
export const LITE_SWEEP_PIXELS: number = 1900000;
const TAG: string = 'LiteSweep';

function mixHex(hex: string, with255: number, share: number): number[] {
  const n: number = parseInt(hex.slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((c: number): number => Math.round(c + (with255 - c) * share));
}

/** Deep, vivid, light and pale of the accent: r, g, b each. */
function sweepColors(accent: string): number[] {
  const fill: string = appUiButtonFill(accent);
  const level: number = /^#[0-9A-Fa-f]{6}$/.test(fill) ? colorLuminance(fill) : 0;
  if (level <= 60 || level > 215) {
    return BLUES.map((hex: string): number[] => mixHex(hex, 0, 0)).reduce((all: number[], one: number[]): number[] => all.concat(one), []);
  }
  return mixHex(fill, 0, 0.35).concat(mixHex(fill, 0, 0), mixHex(fill, 255, 0.42), mixHex(fill, 255, 0.84));
}

/** The pixels of a snapshot, which is let go of; null when the renderer cannot take them. */
export async function litePictureOf(map: image.PixelMap): Promise<LitePicture | null> {
  try {
    const info: image.ImageInfo = await map.getImageInfo();
    const bytes: number = info.size.width * info.size.height * 4;
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 || map.getPixelBytesNumber() !== bytes) {
      hilog.warn(0x0000, TAG, 'unexpected picture format=%{public}d bytes=%{public}d want=%{public}d', info.pixelFormat as number,
        map.getPixelBytesNumber(), bytes);
      return null;
    }
    const pixels: ArrayBuffer = new ArrayBuffer(bytes);
    await map.readPixelsToBuffer(pixels);
    return { pixels: pixels, width: info.size.width, height: info.size.height };
  } catch (error) {
    hilog.warn(0x0000, TAG, 'picture failed: %{public}s', (error as Error).message);
    return null;
  } finally {
    void map.release();
  }
}

export class LiteSweepParams {
  /** The page, and what was pressed in it, in vp of the window. */
  area: LiteBox = { x: 0, y: 0, w: 1, h: 1 };
  source: LiteBox = { x: 0, y: 0, w: 1, h: 1 };
  /** Draw 应用 itself over the wave; not where something else was pressed. */
  button: boolean = true;
  accent: string = '#007DFF';
  gatherMs: number = GATHER_MS;
  look: LiteButtonLook = new LiteButtonLook();
  density: number = 1;
  old: LitePicture = { pixels: new ArrayBuffer(0), width: 0, height: 0 };
  /** Changes the page while the old one covers it, and returns the new one's picture. */
  onCovered: () => Promise<LitePicture | null> = async (): Promise<LitePicture | null> => null;
  onRun: () => void = (): void => {};
  onEnd: (covered: boolean) => void = (_covered: boolean): void => {};
  /** The view's: ends the turn at once. */
  cut: () => void = (): void => {};
  /** The wave is out, and the new page the user's. */
  ran: boolean = false;
}

/** The turn on the screen; another one cuts it short. */
let playing: LiteSweepParams | null = null;

/** Ends the turn on the screen at once: another begins, or the app goes to the background and can draw no more. */
export function cutLiteSweep(): void {
  const last: LiteSweepParams | null = playing;
  playing = null;
  if (last === null) { return; }
  try { last.cut(); } catch (error) { hilog.warn(0x0000, TAG, 'cut failed: %{public}s', (error as Error).message); }
}

@Component
export struct LiteSweepView {
  params: LiteSweepParams = new LiteSweepParams();
  @State private phase: string = 'pending';
  @State private buttonIn: boolean = true;
  @State private blocking: boolean = true;
  @State private leaving: boolean = false;
  private readonly controller: XComponentController = new XComponentController();
  private timer: number = -1;
  private since: number = 0;
  private covered: boolean = false;
  private ran: boolean = false;
  private ended: boolean = false;
  private finished: boolean = false;
  private sweep: number = 0;
  private buttonTimer: number = -1;
  private leaveTimer: number = -1;

  aboutToAppear(): void {
    this.since = Date.now();
    this.params.cut = (): void => { this.finish(); };
    this.timer = setInterval((): void => { this.watch(); }, 16);
  }

  aboutToDisappear(): void { this.finish(); }

  /** However the turn ends, once. */
  private finish(): void {
    if (this.finished) { return; }
    this.finished = true;
    this.ended = true;
    if (this.timer !== -1) { clearInterval(this.timer); this.timer = -1; }
    if (this.buttonTimer !== -1) { clearTimeout(this.buttonTimer); this.buttonTimer = -1; }
    if (this.leaveTimer !== -1) { clearTimeout(this.leaveTimer); this.leaveTimer = -1; }
    rdpnapi.pageSweepStop(this.sweep);
    this.params.onEnd(this.covered);
  }

  private start(): void {
    if (this.ended) { return; }
    const p: LiteSweepParams = this.params;
    const w: number = p.area.w * p.density;
    const h: number = p.area.h * p.density;
    const fit: number = Math.min(1, Math.sqrt(LITE_SWEEP_PIXELS / Math.max(1, w * h)));
    this.sweep = rdpnapi.pageSweepStart(this.controller.getXComponentSurfaceId(), Math.round(w * fit), Math.round(h * fit),
      p.area.w, p.area.h, p.source.x - p.area.x, p.source.y - p.area.y, p.source.w, p.source.h, AppMotion.duration(p.gatherMs),
      sweepColors(p.accent), p.old.pixels, p.old.width, p.old.height, p.button);
    if (this.sweep === 0) { this.end(); }
  }

  private watch(): void {
    if (this.ended) { return; }
    const state: number = this.sweep === 0 ? 0 : rdpnapi.pageSweepState(this.sweep);
    const spent: number = Date.now() - this.since;
    if (state === -1 || (!this.covered && spent > COVER_LIMIT_MS) || (!this.ran && spent > RUN_LIMIT_MS)) { this.end(); return; }
    if (!this.covered && state >= 1 && state < 4) {
      this.covered = true;
      this.params.onCovered().then((picture: LitePicture | null): void => {
        if (this.ended) { return; }
        if (picture === null || !rdpnapi.pageSweepReveal(this.sweep, picture.pixels, picture.width, picture.height)) { this.end(); }
      }).catch((): void => { this.end(); });
    }
    if (this.covered && !this.ran && state >= 2) {
      this.ran = true;
      this.params.ran = true;
      this.phase = 'success';
      this.blocking = false;
      this.params.onRun();
      // The button stays in front until the ring has left it behind.
      this.buttonTimer = setTimeout((): void => {
        this.buttonTimer = -1;
        this.getUIContext().animateTo({ duration: 320, curve: Curve.EaseIn }, (): void => { this.buttonIn = false; });
      }, 620);
    }
    if (this.covered && state === 4) { this.end(); }
  }

  private end(): void {
    if (this.ended) { return; }
    this.ended = true;
    if (!this.covered || this.sweep === 0 || rdpnapi.pageSweepState(this.sweep) === 4) { this.finish(); return; }
    // The old page still stands over the new one: it goes softly, and takes no more touches.
    this.blocking = false;
    this.leaveTimer = setTimeout((): void => { this.finish(); }, 320);
    this.getUIContext().animateTo({ duration: 260 }, (): void => { this.leaving = true; });
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      XComponent({ type: XComponentType.TEXTURE, controller: this.controller })
        .width(this.params.area.w).height(this.params.area.h).position({ x: this.params.area.x, y: this.params.area.y })
        .backgroundColor(Color.Transparent).hitTestBehavior(HitTestMode.None).focusable(false)
        .onLoad((): void => { this.start(); })
      if (this.params.button) {
        LiteActionButton({ phase: this.phase, stretch: true, look: this.params.look })
          .width(this.params.source.w)
          .position({ x: this.params.source.x, y: this.params.source.y })
          .opacity(this.buttonIn ? 1 : 0)
          .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%').height('100%').opacity(this.leaving ? 0 : 1)
    .hitTestBehavior(this.blocking ? HitTestMode.Block : HitTestMode.None)
    // The pictures are of one size of window only.
    .onSizeChange((old: SizeOptions, now: SizeOptions): void => {
      if (this.covered && (old.width !== now.width || old.height !== now.height)) { this.end(); }
    })
    .accessibilityLevel('no-hide-descendants')
  }
}

@Builder
function liteSweepLayer(params: LiteSweepParams) {
  TopLayerFrame() {
    LiteSweepView({ params: params })
  }
}

export interface LiteSweepRequest {
  area: LiteBox;
  source: LiteBox;
  button: boolean;
  accent: string;
  /** How long the page leans in, where the wait has been had already. */
  gatherMs?: number;
  /** The button's own look, where it is not 应用. */
  look?: LiteButtonLook;
  old: LitePicture;
  /** The new page's picture; LITE_SAME_PAGE where only the button has changed. */
  onCovered: () => Promise<LitePicture | null>;
  onRun: () => void;
}

function liteSweepParams(ui: UIContext, request: LiteSweepRequest): LiteSweepParams {
  const params: LiteSweepParams = new LiteSweepParams();
  params.area = request.area;
  params.source = request.source;
  params.button = request.button;
  params.accent = request.accent;
  params.gatherMs = request.gatherMs ?? GATHER_MS;
  params.look = request.look ?? new LiteButtonLook();
  params.density = ui.vp2px(1);
  params.old = request.old;
  params.onCovered = request.onCovered;
  params.onRun = request.onRun;
  return params;
}

/**
 * The same, for a page that puts the wave among its own layers (LiteSweepView), under what it was pressed on.
 * `onEnd`: nothing of it is left to see, take it out.
 */
export function pageLiteSweep(ui: UIContext, request: LiteSweepRequest, onEnd: (covered: boolean) => void): LiteSweepParams {
  cutLiteSweep();
  const params: LiteSweepParams = liteSweepParams(ui, request);
  playing = params;
  params.onEnd = (covered: boolean): void => {
    if (playing === params) { playing = null; }
    onEnd(covered);
  };
  return params;
}

/**
 * Turns the page behind a wave, over everything that is open (sheets included). Returns false when nothing could
 * cover the page; `onCovered` was not called then, and the caller changes the page itself.
 */
export function runLiteSweep(ui: UIContext, request: LiteSweepRequest): Promise<boolean> {
  return new Promise<boolean>((resolve: (covered: boolean) => void): void => {
    const params: LiteSweepParams = liteSweepParams(ui, request);
    cutLiteSweep();
    playing = params;
    let content: ComponentContent<LiteSweepParams> | null = null;
    params.onEnd = (covered: boolean): void => {
      if (playing === params) { playing = null; }
      resolve(covered);
      const shown: ComponentContent<LiteSweepParams> | null = content;
      content = null;
      if (shown === null) { return; }
      try {
        ui.getPromptAction().closeCustomDialog(shown).catch((): void => { /* Already closed. */ })
          .finally((): void => { shown.dispose(); });
      } catch (_error) { shown.dispose(); }
    };
    try {
      const created: ComponentContent<LiteSweepParams> = new ComponentContent(ui, wrapBuilder(liteSweepLayer), params);
      content = created;
      ui.getPromptAction().openCustomDialog(created, {
        isModal: false, autoCancel: false, alignment: DialogAlignment.TopStart, offset: { dx: 0, dy: 0 },
        maskColor: Color.Transparent, keyboardAvoidMode: KeyboardAvoidMode.NONE, levelOrder: LevelOrder.clamp(90000),
        transition: TransitionEffect.IDENTITY, focusable: false,
        // Back before the wave is out waits for it; after, the turn is over.
        onWillDismiss: (_action: DismissDialogAction): void => { if (params.ran) { params.cut(); } }
      }).catch((): void => {
        if (content === null) { return; }
        content = null;
        if (playing === params) { playing = null; }
        created.dispose();
        resolve(false);
      });
    } catch (_error) {
      content = null;
      if (playing === params) { playing = null; }
      resolve(false);
    }
  });
}
