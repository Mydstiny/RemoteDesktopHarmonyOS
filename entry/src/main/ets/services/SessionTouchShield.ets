/**
 * Overlays that sit above a remote session's canvas (the session rail, floating handles) can let touches through to
 * the page as well: the canvas reads raw touches and would move the remote mouse. An overlay registers where it is;
 * a session canvas leaves alone every touch that starts there, until that finger lifts — the remote side never sees
 * its press, its moves or its release.
 */
export class SessionTouchShield {
  private static areas: Map<string, (x: number, y: number) => boolean> = new Map<string, (x: number, y: number) => boolean>();

  /** `hit(x, y)`: window coordinates (vp) on the overlay. */
  static register(id: string, hit: (x: number, y: number) => boolean): void { SessionTouchShield.areas.set(id, hit); }

  static unregister(id: string): void { SessionTouchShield.areas.delete(id); }

  static covers(x: number, y: number): boolean {
    let covered: boolean = false;
    SessionTouchShield.areas.forEach((hit: (x: number, y: number) => boolean): void => {
      if (!covered) {
        try { covered = hit(x, y); } catch (_error) { /* a layer going away */ }
      }
    });
    return covered;
  }
}

/** One canvas's view of the shield: the fingers that went down on an overlay, kept out until they lift. */
export class SessionTouchShieldTracker {
  private ids: number[] = [];

  /** True: this touch event belongs to an overlay and the canvas must not act on it. */
  shields(event: TouchEvent): boolean {
    const changed: TouchObject[] = event.changedTouches !== undefined && event.changedTouches.length > 0 ?
      event.changedTouches : event.touches;
    if (changed.length === 0) { return false; }
    if (event.type === TouchType.Down) {
      const finger: TouchObject = changed[0];
      if (SessionTouchShield.covers(finger.windowX, finger.windowY)) {
        if (this.ids.indexOf(finger.id) < 0) { this.ids.push(finger.id); }
        return true;
      }
      return false;
    }
    const mine: boolean = changed.every((t: TouchObject): boolean => this.ids.indexOf(t.id) >= 0);
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      changed.forEach((t: TouchObject): void => {
        const at: number = this.ids.indexOf(t.id);
        if (at >= 0) { this.ids.splice(at, 1); }
      });
      if (event.type === TouchType.Cancel) { this.ids = []; }
    }
    return mine;
  }
}
