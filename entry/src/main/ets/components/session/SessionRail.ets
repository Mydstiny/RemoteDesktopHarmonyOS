/**
 * The session rail of a Pad or phone, the same for every protocol: one piece of light frosted glass that is a slim
 * bar on the screen edge when put away and a capsule of a few actions when out. A bead of brighter glass, the lens,
 * rests on the current item and follows a finger along the rail. The session supplies the items; apart from the
 * rail's own 收起 they should open a menu or a panel rather than act at a tap, except an item marked `danger`
 * (断开), which a drag never triggers.
 */
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { SessionTouchShield } from '../../services/SessionTouchShield';
import { SessionRailScroll } from '../SessionRailScroll';
import { curves } from '@kit.ArkUI';
import { AppSize, AppSpace, AppStroke, AppType } from '../../common/AppTokens';
import { AppMotion } from '../../common/Theme';
import { appUiAccentInk } from '../../common/AppUiColorPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';
import {
  SESSION_HANDLE_REST_MS, SESSION_RAIL_AUTO_COLLAPSE_KEY, SESSION_RAIL_HANDLE_KEY, SESSION_TOOLBAR_LABELS_KEY,
  SessionRailHandle, SessionToolbarLabels, normalizeSessionRailAutoCollapse, normalizeSessionRailHandle,
  normalizeSessionToolbarLabels
} from '../../services/SessionToolbarSettings';

export interface SessionRailItem {
  id: string;
  label: string;
  symbol: Resource;
  /** Optional custom monochrome SVG media resource (tinted via fillColor like SymbolGlyph). */
  svgIcon?: Resource;
  /** Red, and only a deliberate tap activates it. */
  danger: boolean;
  /** A small status dot at the item's corner; empty for none. */
  dotColor: string;
}

const RAIL_ITEM: number = 48;
const RAIL_GAP: number = 4;
const RAIL_COLLAPSE_HEIGHT: number = 42;
/** A short screen (a folded phone on its side) gets shorter items, down to these. */
const RAIL_ITEM_MIN: number = 34;
const RAIL_GAP_MIN: number = 2;
const RAIL_COLLAPSE_HEIGHT_MIN: number = 30;
/** Below this item height the labels go and the icons alone remain. */
const RAIL_LABEL_MIN_ITEM: number = 42;
/** The glass's rim and padding above and below the items, and the divider with its margins. */
const RAIL_GLASS_CHROME: number = 14;
const RAIL_DIVIDER: number = 5;
/** The bar put away: its glass, and the touch target around it (the glass itself is only 5vp wide). */
const RAIL_BAR_HEIGHT: number = 56;
const RAIL_BAR_TOUCH_HEIGHT: number = 88;
const RAIL_BAR_TOUCH_WIDTH: number = 40;

/** Item, gap and 收起 heights that fit `count` items into `height` vp of glass, or null when even the shortest do not. */
interface SessionRailMetrics {
  item: number;
  gap: number;
  collapse: number;
}

function railMetricsFor(count: number, height: number): SessionRailMetrics | null {
  const n: number = Math.max(0, Math.floor(count));
  const full: number = n * (RAIL_ITEM + RAIL_GAP) + RAIL_DIVIDER + RAIL_GAP + RAIL_COLLAPSE_HEIGHT + RAIL_GLASS_CHROME;
  if (!Number.isFinite(height) || height <= 0 || height >= full) {
    return { item: RAIL_ITEM, gap: RAIL_GAP, collapse: RAIL_COLLAPSE_HEIGHT };
  }
  const room: number = height - RAIL_DIVIDER - RAIL_GAP_MIN - RAIL_COLLAPSE_HEIGHT_MIN - RAIL_GLASS_CHROME;
  const item: number = n > 0 ? Math.floor(room / n) - RAIL_GAP_MIN : RAIL_ITEM;
  if (item < RAIL_ITEM_MIN) { return null; }
  return { item: Math.min(RAIL_ITEM, item), gap: RAIL_GAP_MIN, collapse: RAIL_COLLAPSE_HEIGHT_MIN };
}

let railSerial: number = 0;

/** Air the open glass keeps above and below inside the rail's height. */
const RAIL_AIR: number = 8;

/**
 * Whether the open rail of `count` items fits in a rail `height` vp tall. Pages keep the rail the bar only when it
 * does not: a short screen (a folded phone on its side) shrinks the items instead, so the bar there still opens.
 */
export function sessionRailFitsHeight(count: number, height: number): boolean {
  return Number.isFinite(height) && height > RAIL_AIR && railMetricsFor(count, height - RAIL_AIR) !== null;
}

export function sessionRailItemsFit(items: SessionRailItem[], height: number): boolean {
  return sessionRailFitsHeight(items.length, height);
}

@Component
export struct SessionRail {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  /** The lens's chosen item in the accent, lifted to 4.5:1 on the dark glass. */
  private railAccent(): string { return appUiAccentInk(this.accentColor, this.gt().ink); }
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop items: Array<SessionRailItem> = [];
  @Prop @Watch('onCollapsedChange') collapsed: boolean = false;
  /** One of the rail's panels is open: 自动收起 waits for it. */
  @Prop @Watch('armAutoCollapse') holdOpen: boolean = false;
  /** False when the page times 自动收起 itself (VNC, which also re-places the rail). */
  @Prop autoCollapse: boolean = true;
  /** 会话工具栏 settings: button names, the put-away bar's look, and how long an untouched rail stays out. */
  @StorageProp(SESSION_TOOLBAR_LABELS_KEY) labelsMode: string = 'auto';
  @StorageProp(SESSION_RAIL_HANDLE_KEY) @Watch('wakeBar') handleStyle: string = 'dim';
  @StorageProp(SESSION_RAIL_AUTO_COLLAPSE_KEY) @Watch('armAutoCollapse') autoCollapseSeconds: number = 0;
  /** 'left' or 'right': the screen edge the rail lives on. */
  @Prop side: string = 'right';
  /** Where the page puts the rail, in vp. With a width of 0 the rail lays itself out in its parent instead. */
  @Prop railX: number = 0;
  @Prop railY: number = 0;
  @Prop railWidth: number = 0;
  @Prop railHeight: number = 0;
  /** How accessibility texts name the session: 'VNC', 'Mac', 'RDP' … */
  @Prop sessionWord: string = '';
  onItem: (id: string) => void = (_id: string): void => {};
  onExpand: () => void = (): void => {};
  onCollapse: () => void = (): void => {};
  /** A drag that is neither along the rail nor a put-away swipe: the page may move the rail with it. */
  onDrag: (offsetX: number, offsetY: number) => void = (_x: number, _y: number): void => {};
  /** A mouse pointer has come over the rail or left it, for pages that hide their remote pointer meanwhile. */
  onPointerOver: (inside: boolean) => void = (_inside: boolean): void => {};

  /** Which item the lens rests on: 0.. for the items, -1 for 收起 (where it starts each time the rail comes out). */
  @State private lensIndex: number = -1;
  @State private lensStretch: number = 1;
  /** A finger is on the rail: the lens swells, follows it and lights up under it. */
  @State private lensPressed: boolean = false;
  @State private lensFreeTop: number = 0;
  @State private lensTouchX: number = 24;
  @State private lensTouchY: number = 24;
  /** How fast the lens is being dragged, 0..0.3: it lengthens along its path, as a drop does. */
  @State private lensFlow: number = 0;
  /** The rail is changing between the bar and the capsule: its content stays inside the glass meanwhile. */
  @State private morphing: boolean = false;
  /** The rail's own height when the page does not give one: what the open glass has to fit into. */
  @State private measuredHeight: number = 0;
  /** The put-away bar has rested: with 闲置后变灰 it fades to a quiet grey. */
  @State private barResting: boolean = false;
  private morphTimer: number = -1;
  private restTimer: number = -1;
  private autoCollapseTimer: number = -1;
  private lensDownIndex: number = -2;
  private lensTracking: boolean = false;
  private lensDownY: number = 0;
  private lensLastY: number = 0;
  private lensLastAt: number = 0;

  private readonly railKey: string = 'session-rail-' + (++railSerial).toString();

  aboutToAppear(): void {
    // The page stacks the rail over the remote picture, whose input layer reads raw touches and the mouse; a hit
    // test block on the rail does not reach that layer through the page's pass-through containers (a tap on the
    // rail was also a click on the remote). So the rail registers where it is, and the canvas leaves alone every
    // finger that goes down there, and the mouse over it.
    SessionTouchShield.register(this.railKey, (x: number, y: number): boolean => this.coversWindowPoint(x, y));
    this.wakeBar();
    this.armAutoCollapse();
  }

  aboutToDisappear(): void {
    SessionTouchShield.unregister(this.railKey);
    if (this.morphTimer >= 0) { clearTimeout(this.morphTimer); this.morphTimer = -1; }
    if (this.restTimer >= 0) { clearTimeout(this.restTimer); this.restTimer = -1; }
    if (this.autoCollapseTimer >= 0) { clearTimeout(this.autoCollapseTimer); this.autoCollapseTimer = -1; }
  }

  /** The bar brightens (it was put away, touched, or its look changed) and rests grey again after a while. */
  wakeBar(): void {
    this.barResting = false;
    if (this.restTimer >= 0) { clearTimeout(this.restTimer); this.restTimer = -1; }
    if (!this.collapsed || normalizeSessionRailHandle(this.handleStyle) !== 'dim') { return; }
    this.restTimer = setTimeout((): void => {
      this.restTimer = -1;
      if (this.collapsed) { this.barResting = true; }
    }, SESSION_HANDLE_REST_MS);
  }

  /** 自动收起: an open rail nobody has touched for the chosen time is put away, unless one of its panels is open. */
  armAutoCollapse(): void {
    if (this.autoCollapseTimer >= 0) { clearTimeout(this.autoCollapseTimer); this.autoCollapseTimer = -1; }
    const seconds: number = normalizeSessionRailAutoCollapse(this.autoCollapseSeconds);
    if (this.collapsed || seconds <= 0 || !this.autoCollapse) { return; }
    this.autoCollapseTimer = setTimeout((): void => {
      this.autoCollapseTimer = -1;
      if (this.collapsed) { return; }
      if (this.holdOpen || this.lensPressed) {
        this.armAutoCollapse();
        return;
      }
      this.onCollapse();
    }, seconds * 1000);
  }

  /** The put-away bar's glass: hidden keeps it touchable but invisible. */
  private barOpacity(): number {
    if (!this.collapsed) { return 1; }
    const style: SessionRailHandle = normalizeSessionRailHandle(this.handleStyle);
    if (style === 'hidden') { return 0; }
    return style === 'dim' && this.barResting ? 0.5 : 1;
  }

  private barFace(): string {
    return this.barResting && normalizeSessionRailHandle(this.handleStyle) === 'dim' ?
      'rgba(150,150,158,0.70)' : 'rgba(255,255,255,0.90)';
  }

  /** Whether a window point (vp) is on the rail: the capsule, or the bar's touch area when put away. */
  private coversWindowPoint(x: number, y: number): boolean {
    const boxed: boolean = this.collapsed && this.railWidth > 0;
    const ui: UIContext = this.getUIContext();
    const info = ui.getComponentUtils().getRectangleById(boxed ? this.railKey : this.railKey + '-glass');
    let left: number = ui.px2vp(info.windowOffset.x);
    let top: number = ui.px2vp(info.windowOffset.y);
    let width: number = ui.px2vp(info.size.width);
    let height: number = ui.px2vp(info.size.height);
    if (!(width > 0 && height > 0)) { return false; }
    if (this.collapsed && !boxed) {
      const region: Rectangle = this.glassResponseRegion();
      left += Number(region.x);
      top += Number(region.y);
      width = Number(region.width);
      height = Number(region.height);
    }
    return x >= left && x < left + width && y >= top && y < top + height;
  }

  onCollapsedChange(): void {
    // Whichever way it is going, no touch from before carries over.
    this.lensPressed = false;
    this.lensTracking = false;
    this.lensFlow = 0;
    this.lensStretch = 1;
    if (!this.collapsed) { this.lensIndex = -1; }
    this.morphing = true;
    this.wakeBar();
    this.armAutoCollapse();
    if (this.morphTimer >= 0) { clearTimeout(this.morphTimer); }
    this.morphTimer = setTimeout((): void => {
      this.morphTimer = -1;
      this.morphing = false;
    }, 560);
  }

  private availableHeight(): number {
    return this.railHeight > 0 ? this.railHeight : this.measuredHeight;
  }

  /** The height the open glass may take, less a little air above and below. */
  private roomHeight(): number {
    return Math.max(0, this.availableHeight() - RAIL_AIR);
  }

  private scrollsItems(): boolean {
    const height = this.availableHeight();
    return !sessionRailFitsHeight(this.items.length, height) && sessionRailItemsFit(this.items, height);
  }

  private scrollItemsHeight(): number {
    return Math.max(RAIL_ITEM_MIN,
      this.roomHeight() - RAIL_GLASS_CHROME - RAIL_DIVIDER - this.itemGap() - this.collapseHeight());
  }

  /** Full-size items when they fit; on a short screen shorter ones, never less than the shortest. */
  private metrics(): SessionRailMetrics {
    const fitted: SessionRailMetrics | null = railMetricsFor(this.items.length, this.roomHeight());
    return fitted !== null ? fitted : { item: RAIL_ITEM_MIN, gap: RAIL_GAP_MIN, collapse: RAIL_COLLAPSE_HEIGHT_MIN };
  }

  private itemHeight(): number { return this.metrics().item; }

  private itemGap(): number { return this.metrics().gap; }

  private collapseHeight(): number { return this.metrics().collapse; }

  /** 按钮文字: always or never as chosen; by default only when the items are tall enough. */
  private showsLabels(): boolean {
    const mode: SessionToolbarLabels = normalizeSessionToolbarLabels(this.labelsMode);
    if (mode !== 'auto') { return mode === 'always'; }
    return this.itemHeight() >= RAIL_LABEL_MIN_ITEM;
  }

  /** Top of 收起 inside the rail's content box: the items, then a divider (5 with its margins). */
  private collapseTop(): number {
    const itemHeight: number = this.scrollsItems() ? this.scrollItemsHeight() :
      this.items.length * (this.itemHeight() + this.itemGap());
    return itemHeight + RAIL_DIVIDER + this.itemGap();
  }

  private contentHeight(): number { return this.collapseTop() + this.collapseHeight(); }

  private glassWidth(): number { return this.collapsed ? 5 : RAIL_ITEM + 12; }

  private glassHeight(): number { return this.collapsed ? RAIL_BAR_HEIGHT : this.contentHeight() + RAIL_GLASS_CHROME; }

  /** The rail's width in its parent: the page's, else the bar's touch strip or the capsule with its margins. */
  private outerWidth(): number {
    return this.railWidth > 0 ? this.railWidth : (this.collapsed ? RAIL_BAR_TOUCH_WIDTH : RAIL_ITEM + 20);
  }

  /**
   * Put away, the glass is a 5vp sliver: its touch area spreads over the strip it stands in (the page's box, or
   * 40 x 88 vp at the edge), so the bar is easy to hit. Out, the capsule itself is the area.
   */
  private glassResponseRegion(): Rectangle {
    if (!this.collapsed) { return { x: 0, y: 0, width: '100%', height: '100%' }; }
    const width: number = this.outerWidth();
    const height: number = this.railHeight > 0 ? this.railHeight : RAIL_BAR_TOUCH_HEIGHT;
    // The glass sits 4vp in from the side edge, centred along the edge.
    const x: number = this.side === 'left' ? -4 : -(width - 4 - 5);
    return { x: x, y: -(height - RAIL_BAR_HEIGHT) / 2, width: width, height: height };
  }

  private lensTop(): number {
    return this.lensIndex >= 0 ? this.lensIndex * (this.itemHeight() + this.itemGap()) : this.collapseTop();
  }

  private lensHeight(): number { return this.lensIndex >= 0 ? this.itemHeight() : this.collapseHeight(); }

  /** The item under a point `y` vp down the content box; -1 is 收起. */
  private indexAt(y: number): number {
    const step: number = this.itemHeight() + this.itemGap();
    if (this.items.length === 0 || y >= this.items.length * step) { return -1; }
    return Math.max(0, Math.min(this.items.length - 1, Math.floor(y / step)));
  }

  private live(): boolean { return !this.collapsed && !this.morphing; }

  /** What a drag released on an item does. A `danger` item never: leaving a session takes a deliberate tap. */
  private activate(index: number): void {
    if (index < 0 || index >= this.items.length) {
      this.onCollapse();
    } else if (!this.items[index].danger) {
      this.onItem(this.items[index].id);
    }
  }

  private expandFromBar(): void {
    if (this.collapsed) { this.onExpand(); }
  }

  /**
   * The lens under the finger: it jumps to the touch, swells, follows the finger along the rail with a light under
   * it, and on release settles on the item there. Only a touch that began on the open, settled rail is followed; a
   * deliberate drag (20 vp or more) released on another item activates that item, whose own tap does not fire then.
   */
  private handleTouch(event: TouchEvent): void {
    if (event.touches.length === 0) { return; }
    if (event.type === TouchType.Down) { this.armAutoCollapse(); }
    if (this.scrollsItems()) {
      this.lensTracking = false;
      return;
    }
    // The content box starts inside the rail's padding and rim.
    const x: number = event.touches[0].x - 6;
    const y: number = event.touches[0].y - 7;
    if (event.type === TouchType.Down) {
      this.lensTracking = this.live();
      if (!this.lensTracking) { return; }
      this.lensDownIndex = this.indexAt(y);
      this.lensDownY = y;
      this.lensLastY = y;
      this.lensLastAt = Date.now();
      this.lensFlow = 0;
    }
    if (!this.lensTracking) { return; }
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      const now: number = Date.now();
      const elapsed: number = Math.max(1, now - this.lensLastAt);
      this.lensFlow = Math.min(0.3, Math.abs(y - this.lensLastY) / elapsed * 0.55);
      this.lensLastY = y;
      this.lensLastAt = now;
      const hovered: number = this.indexAt(y);
      const height: number = hovered >= 0 ? this.itemHeight() : this.collapseHeight();
      this.lensIndex = hovered;
      this.lensFreeTop = Math.max(0, Math.min(this.collapseTop(), y - height / 2));
      this.lensTouchX = Math.max(0, Math.min(RAIL_ITEM, x));
      this.lensTouchY = Math.max(0, Math.min(height, y - this.lensFreeTop));
      this.lensPressed = true;
      return;
    }
    const dragged: boolean = Math.abs(this.lensLastY - this.lensDownY) >= 20 && this.lensDownIndex !== this.lensIndex;
    this.lensTracking = false;
    this.lensPressed = false;
    this.lensFlow = 0;
    this.lensStretch = 1.14;
    setTimeout((): void => { this.lensStretch = 1; }, 130);
    if (event.type === TouchType.Up && dragged) { this.activate(this.lensIndex); }
    this.lensDownIndex = -2;
  }

  private finishPan(event: GestureEvent): void {
    if (this.collapsed) {
      // A drag moves the bar. Opening is by tap only: a flick in from the screen edge is the system's Back
      // gesture, which would leave the session.
      this.onDrag(event.offsetX, event.offsetY);
      return;
    }
    if (Math.abs(event.offsetY) > Math.abs(event.offsetX)) { return; }
    const outward: number = this.side === 'left' ? -event.offsetX : event.offsetX;
    if (outward >= 24) {
      this.onCollapse();
    } else {
      this.onDrag(event.offsetX, event.offsetY);
    }
  }

  /**
   * The lens: a bead of clear, bright glass lying in the rail under the icons, which stay sharp on top of it. It is
   * drawn (a sheen, a rim brightest on top, a radial light); true refraction would need the system's immersive
   * material, which does not activate outside a title bar or tab bar.
   */
  @Builder
  private lensBead() {
    Stack() {
      Column().width('100%').height('100%').borderRadius(18)
        .linearGradient({ angle: 180, colors: this.gt().dark ? [['#4DFFFFFF', 0], ['#26FFFFFF', 0.5], ['#33FFFFFF', 1]] :
          [['#FFFFFFFF', 0], ['#E6FFFFFF', 0.5], ['#F2FFFFFF', 1]] })
      // The light gathers where the finger is.
      Column().width('100%').height('100%').borderRadius(18)
        .radialGradient({
          center: [this.lensPressed ? this.lensTouchX : RAIL_ITEM / 2,
            this.lensPressed ? this.lensTouchY : this.lensHeight()],
          radius: this.lensPressed ? 40 : 30,
          colors: this.lensPressed ? [['#CC7DEBFF', 0], ['#667DE3FF', 0.5], ['#007DE3FF', 1]] :
            [['#337DE3FF', 0], ['#007DE3FF', 1]]
        })
      Column().width('100%').height('100%').borderRadius(18)
        .border({
          width: 1,
          color: this.gt().dark ? { top: 'rgba(255,255,255,0.55)', left: 'rgba(255,255,255,0.28)',
            right: 'rgba(255,255,255,0.28)', bottom: 'rgba(255,255,255,0.18)' } :
            { top: '#FFFFFFFF', left: 'rgba(255,255,255,0.86)',
              right: 'rgba(255,255,255,0.86)', bottom: 'rgba(210,225,235,0.90)' }
        })
    }
    .width(RAIL_ITEM).height(this.lensHeight()).borderRadius(18)
    .shadow({ radius: this.lensPressed ? 26 : 10, color: this.lensPressed ? 'rgba(70,205,255,0.50)' : 'rgba(0,0,0,0.16)',
      offsetY: this.lensPressed ? 2 : 3 })
    .opacity(this.lensPressed ? 0.94 : 0.82)
    .position({ x: 0, y: this.lensPressed ? this.lensFreeTop : this.lensTop() })
    .scale({
      x: this.lensPressed ? 1.2 - this.lensFlow * 0.45 : 2 - this.lensStretch,
      y: this.lensPressed ? 1.2 + this.lensFlow : this.lensStretch
    })
    // Under the finger it keeps up closely; let go, it settles with a soft bounce.
    .animation(AppMotion.spring(this.lensPressed ? curves.responsiveSpringMotion(0.14, 0.9) : curves.springMotion(0.42, 0.62)))
    .hitTestBehavior(HitTestMode.None)
  }

  private lensHighlights(index: number): boolean {
    return this.lensIndex === index && !this.scrollsItems();
  }

  @Builder
  private railButtonContent(item: SessionRailItem, index: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        if (item.svgIcon !== undefined) {
          Image(item.svgIcon)
            .width(this.showsLabels() ? 21 : 19)
            .height(this.showsLabels() ? 21 : 19)
            .fillColor(item.danger ? this.gt().danger : (this.lensHighlights(index) ? this.railAccent() : this.gt().ink))
            .objectFit(ImageFit.Contain)
            .accessibilityLevel('no')
        } else {
          SymbolGlyph(item.symbol).fontSize(this.showsLabels() ? 21 : 19).accessibilityLevel('no')
            .fontColor([item.danger ? this.gt().danger : (this.lensHighlights(index) ? this.railAccent() : this.gt().ink)])
        }
        if (this.showsLabels()) {
          Text(item.label)
            .fontSize(AppType.micro.size).maxLines(1).margin({ top: AppSpace.xxs })
            // A long label ("Disconnect") shrinks a little before it is cut.
            .maxFontSize(AppType.micro.size).minFontSize(AppType.micro.size - 1)
            .maxFontScale(AppType.denseMaxFontScale).accessibilityLevel('no')
            .fontColor(item.danger ? this.gt().danger : (this.lensHighlights(index) ? this.railAccent() : this.gt().ink2))
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width(RAIL_ITEM).height(this.itemHeight()).justifyContent(FlexAlign.Center)
      // The item under the lens stands a little larger, as if seen through it.
      .scale({ x: this.lensHighlights(index) ? 1.1 : 1, y: this.lensHighlights(index) ? 1.1 : 1 })
      .animation(AppMotion.spring(curves.springMotion(0.32, 0.7)))
      if (item.dotColor !== '') {
        Circle().width(7).height(7).fill(item.dotColor).stroke(this.gt().dark ? '#2A2C32' : '#FFFFFF').strokeWidth(1)
          .margin({ top: 7, right: 8 }).hitTestBehavior(HitTestMode.None)
      }
    }
  }

  @Builder
  private railButton(item: SessionRailItem, index: number) {
    Stack() { this.railButtonContent(item, index) }
        .accessibilityText(item.label)
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick((): void => { if (this.live()) { this.onItem(item.id); } })
  }

  @Builder
  private itemButtons() {
    Column({ space: this.itemGap() }) {
      ForEach(this.items, (item: SessionRailItem, index: number): void => {
        this.railButton(item, index)
      // The key leaves the lens out: a key that changed at touch-down would rebuild the button under the finger.
      }, (item: SessionRailItem, index: number): string =>
        item.id + '|' + item.label + '|' + item.dotColor + '|' + index.toString())
    }
  }

  @Builder
  private railItems() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!this.scrollsItems()) { this.lensBead() }
      Column({ space: this.itemGap() }) {
        if (this.scrollsItems()) {
          SessionRailScroll({ maxHeight: this.scrollItemsHeight(), workspaceOverflow: true,
            arrowColor: this.gt().ink }) {
            this.itemButtons()
          }
        } else {
          this.itemButtons()
        }
        Divider().width(28).color(this.gt().dark ? 'rgba(255,255,255,0.18)' : 'rgba(38,40,46,0.16)').margin({ top: 2, bottom: 2 })
        // Put the rail away: the arrow points at the edge it tucks into.
        Column() {
          SymbolGlyph(this.side === 'left' ? $r('sys.symbol.chevron_left') : $r('sys.symbol.chevron_right'))
            .fontSize(AppSize.iconSm).fontColor([this.lensHighlights(-1) ? this.railAccent() : this.gt().ink])
            .accessibilityLevel('no')
          if (this.showsLabels()) {
            Text(t('common.remotesessiontopbar.5d5815', undefined, '收起', this.i18nRevision)).fontSize(AppType.micro.size).fontColor(this.lensHighlights(-1) ? this.railAccent() : this.gt().ink2)
              .margin({ top: AppSpace.xxs }).maxFontScale(AppType.denseMaxFontScale).accessibilityLevel('no')
          }
        }
        .width(RAIL_ITEM).height(this.collapseHeight()).justifyContent(FlexAlign.Center)
        .accessibilityText(t('common.sessionrail.2a712e', undefined, '收起 ', this.i18nRevision) + this.sessionWord + t('common.sessionrail.49b598', undefined, ' 会话栏', this.i18nRevision))
        .accessibilityRole(AccessibilityRoleType.BUTTON)
        .onClick((): void => {
          if (this.live()) { this.onCollapse(); }
        })
      }
    }
    // A fixed size: the glass grows around it, the content does not reflow.
    .width(RAIL_ITEM).height(this.contentHeight())
    .opacity(this.collapsed ? 0 : 1)
    .scale({ x: this.collapsed ? 0.6 : 1, y: this.collapsed ? 0.6 : 1 })
    .animation({ duration: AppMotion.duration(this.collapsed ? 110 : 280),
      delay: this.collapsed || AppMotion.reduced() ? 0 : 110, curve: Curve.EaseOut })
    .hitTestBehavior(this.collapsed ? HitTestMode.None : HitTestMode.Default)
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        // Gone once the rail has settled into the bar: buttons left hidden under it could take the tap meant to
        // open it again.
        if (!this.collapsed || this.morphing) {
          this.railItems()
        }
        // The bar's own light: all that shows while the glass is drawn in. Put away, this face takes the tap.
        Column()
          .width('100%').height('100%')
          .backgroundColor(this.barFace())
          .opacity(this.collapsed ? 1 : 0)
          .animation({ duration: AppMotion.duration(this.barResting ? 900 : (this.collapsed ? 260 : 160)),
            curve: this.barResting ? Curve.EaseInOut : Curve.EaseOut })
          .hitTestBehavior(this.collapsed ? HitTestMode.Default : HitTestMode.None)
          .onClick((): void => { this.expandFromBar(); })
      }
      .width(this.glassWidth()).height(this.glassHeight())
      .opacity(this.barOpacity())
      .borderRadius(this.collapsed ? 3 : 28)
      .margin({ left: 4, right: 4 })
      .shadow({ radius: this.collapsed ? 8 : 30, color: this.collapsed || this.gt().dark ? 'rgba(0,0,0,0.40)' : 'rgba(0,0,0,0.20)',
        offsetY: this.collapsed ? 0 : 10 })
      // Out: low damping, so the glass runs a little past its shape and settles, as a liquid would. In: it draws
      // straight back to the bar, with no rebound to make the bar wobble.
      .animation(AppMotion.spring(this.collapsed ? curves.springMotion(0.36, 1) : curves.springMotion(0.5, 0.68)))
      // The glass: frosted and light, as the system's own bars are, so dark ink reads on it whatever the picture
      // behind; a sheen falling from the top and a rim of white.
      .backgroundEffect({ radius: 60, saturation: this.gt().dark ? 1.6 : 1.9, brightness: this.gt().dark ? 0.86 : 1.06,
        color: 'rgba(' + this.gt().glassRgb + ',0.60)' })
      .linearGradient({ angle: 180, colors: this.gt().dark ?
        [['#2EFFFFFF', 0], ['#0DFFFFFF', 0.18], ['#00FFFFFF', 0.6], ['#0FFFFFFF', 1]] :
        [['#99FFFFFF', 0], ['#33FFFFFF', 0.18], ['#0DFFFFFF', 0.6], ['#40FFFFFF', 1]] })
      .border({
        width: this.collapsed ? AppStroke.hairline : AppStroke.thin,
        color: this.collapsed ? { top: 'rgba(0,0,0,0.18)', left: 'rgba(0,0,0,0.18)', right: 'rgba(0,0,0,0.18)',
          bottom: 'rgba(0,0,0,0.18)' } : (this.gt().dark ? { top: 'rgba(255,255,255,0.30)',
          left: 'rgba(255,255,255,0.16)', right: 'rgba(255,255,255,0.16)', bottom: 'rgba(255,255,255,0.10)' } :
          { top: 'rgba(255,255,255,0.98)', left: 'rgba(255,255,255,0.80)',
            right: 'rgba(255,255,255,0.80)', bottom: 'rgba(255,255,255,0.66)' })
      })
      // Open and settled, the lens may swell past the rim; while the glass is moving its content stays inside.
      .clip(this.collapsed || this.morphing)
      .id(this.railKey + '-glass')
      // The rail's touches and mouse are the rail's alone; the canvas also stays out of them by the shield above.
      .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
      .responseRegion(this.glassResponseRegion())
      .accessibilityText(this.collapsed ? t('common.sessionrail.e6b5f9', undefined, '展开 ', this.i18nRevision) + this.sessionWord + t('common.sessionrail.49b598', undefined, ' 会话栏', this.i18nRevision) : this.sessionWord + t('common.sessionrail.49b598', undefined, ' 会话栏', this.i18nRevision))
      .onTouch((event: TouchEvent): void => {
        if (!this.collapsed) { this.handleTouch(event); } else if (event.type === TouchType.Down) { this.wakeBar(); }
      })
      .onClick((): void => { this.expandFromBar(); })
      .onHover((inside: boolean): void => {
        if (inside) { if (this.collapsed) { this.wakeBar(); } else { this.armAutoCollapse(); } }
        this.onPointerOver(inside);
      })
      .parallelGesture(PanGesture({ fingers: 1, distance: 5 })
        .onActionEnd((event: GestureEvent): void => { this.finishPan(event); }))
    }
    .width(this.outerWidth())
    .height(this.railHeight > 0 ? this.railHeight : '100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(this.side === 'left' ? HorizontalAlign.Start : HorizontalAlign.End)
    .focusable(false).focusOnTouch(false)
    .position(this.railWidth > 0 ? { x: this.railX, y: this.railY } : undefined)
    // The bar and the capsule may be given different places by the page: the glass glides between them.
    .animation(AppMotion.spring(curves.springMotion(0.4, 1)))
    .id(this.railKey)
    // The bar's box the page sized is the bar's own; anything else around the glass is picture, which keeps its
    // touches.
    .hitTestBehavior(this.railWidth > 0 && this.collapsed ? HitTestMode.BLOCK_HIERARCHY : HitTestMode.Transparent)
    .onAreaChange((_old: Area, next: Area): void => {
      const height: number = Number(next.height);
      if (Number.isFinite(height) && Math.abs(height - this.measuredHeight) >= 1) { this.measuredHeight = height; }
    })
  }
}
