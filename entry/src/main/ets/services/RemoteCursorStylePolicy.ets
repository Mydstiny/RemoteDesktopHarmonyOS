import { t } from './i18n/I18nService';
export type RemoteCursorStyle = 'circle' | 'arrow';
export type RemoteCursorRenderMode = 'none' | 'circle' | 'arrow';

export const VIRTUAL_MOUSE_STYLE_RESTORE_VERSION: number = 1;
export const VIRTUAL_MOUSE_STYLE_RESTORE_VERSION_KEY: string = 'virtualMouseStyleRestoreVersion';
export const REMOTE_CURSOR_FALLBACK_EDGE_VP: number = 22;
export const REMOTE_CURSOR_MIN_EDGE_VP: number = 18;
export const REMOTE_CURSOR_MAX_EDGE_VP: number = 48;
export const REMOTE_NATIVE_POINTER_SCALE: number = 1.5;
export const REMOTE_NATIVE_POINTER_MAX_EDGE_PX: number = 64;

/** The protocols with their own touchpad pointer choice. An RDP-like session that is neither of the others is RDP. */
export type RemoteCursorProtocol = 'rdp' | 'rustdesk' | 'vnc' | 'moonlight';
export const REMOTE_CURSOR_STYLE_KEY_LEGACY: string = 'virtualMouseStyle';
export const REMOTE_CURSOR_STYLE_KEY_RDP: string = 'virtualMouseStyleRdp';
export const REMOTE_CURSOR_STYLE_KEY_RUSTDESK: string = 'virtualMouseStyleRustDesk';
export const REMOTE_CURSOR_STYLE_KEY_VNC: string = 'virtualMouseStyleVnc';
export const REMOTE_CURSOR_STYLE_KEY_MOONLIGHT: string = 'virtualMouseStyleMoonlight';

export function remoteCursorStyleKey(protocol: RemoteCursorProtocol): string {
  if (protocol === 'rdp') { return REMOTE_CURSOR_STYLE_KEY_RDP; }
  if (protocol === 'rustdesk') { return REMOTE_CURSOR_STYLE_KEY_RUSTDESK; }
  if (protocol === 'vnc') { return REMOTE_CURSOR_STYLE_KEY_VNC; }
  return REMOTE_CURSOR_STYLE_KEY_MOONLIGHT;
}

export function remoteCursorSnapshotChanged(previousX: number, previousY: number,
  previousReady: boolean, nextX: number, nextY: number, nextReady: boolean): boolean {
  return previousX !== nextX || previousY !== nextY || previousReady !== nextReady;
}

export function normalizeRemoteCursorStyle(value: string | undefined): RemoteCursorStyle {
  return value === 'arrow' ? 'arrow' : 'circle';
}

/**
 * One line for the settings section: one word when every protocol agrees, as it does right after an update (each
 * protocol starts from the single choice saved before).
 */
export function remoteCursorStylesSummary(rdp: string, rustDesk: string, vnc: string, moonlight: string): string {
  const first: RemoteCursorStyle = normalizeRemoteCursorStyle(rdp);
  const same: boolean = first === normalizeRemoteCursorStyle(rustDesk) &&
    first === normalizeRemoteCursorStyle(vnc) && first === normalizeRemoteCursorStyle(moonlight);
  if (!same) {
    return t('common.remotecursorstylepolicy.d687fc', undefined, '按协议设置');
  }
  return first === 'arrow' ? t('common.remotecursorstylepolicy.1fd952', undefined, '真实鼠标') : t('common.remotecursorstylepolicy.83388d', undefined, '圆环');
}

/**
 * VNC touchpad pointer. An explicit choice in the VNC settings wins. 自动 follows the VNC choice in 触控板鼠标样式 like
 * every other protocol: a server's cursor shape used to override 圆环 here.
 */
export function resolveVncRemoteCursorStyle(localCursorMode: string, protocolStyle: string,
  nativeCursorReady: boolean): RemoteCursorStyle {
  if (localCursorMode === 'arrow') { return 'arrow'; }
  if (localCursorMode === 'circle') { return 'circle'; }
  if (localCursorMode === 'hidden') {
    // Keep a protocol-owned server cursor when available. Otherwise use a
    // safe VNC-only indicator so touchpad mode never loses all feedback.
    return nativeCursorReady ? 'arrow' : 'circle';
  }
  return normalizeRemoteCursorStyle(protocolStyle);
}

/**
 * Resolve one render branch from observed cursor flags. Arrow is authoritative
 * when a stale circle flag overlaps a newly published protocol cursor.
 */
export function resolveRemoteCursorRenderMode(showCircle: boolean,
  showArrow: boolean): RemoteCursorRenderMode {
  return showArrow ? 'arrow' : (showCircle ? 'circle' : 'none');
}

export function shouldApplyCloudVirtualMouseStyle(localVersion: number): boolean {
  return Number.isFinite(localVersion) && localVersion >= VIRTUAL_MOUSE_STYLE_RESTORE_VERSION;
}

export function shouldRenderVirtualTouchpadCursor(connected: boolean, touchpadMode: boolean,
  cursorReady: boolean): boolean {
  return connected && touchpadMode && cursorReady;
}

export function shouldRenderArrowCursor(style: RemoteCursorStyle, connected: boolean,
  touchpadMode: boolean, cursorReady: boolean): boolean {
  return style === 'arrow' && shouldRenderVirtualTouchpadCursor(connected, touchpadMode, cursorReady);
}

/**
 * The controller-side bootstrap bitmap is not a remote cursor shape. Keep it
 * out of the official arrow path so a delayed RustDesk shape cannot present a
 * misleading triangle for the lifetime of the connection.
 */
export function shouldRenderRemoteCursorArrow(style: RemoteCursorStyle, connected: boolean,
  touchpadMode: boolean, cursorReady: boolean, nativeVisible: boolean,
  hasPixelMap: boolean, fallbackShape: boolean): boolean {
  return shouldRenderArrowCursor(style, connected, touchpadMode, cursorReady) &&
    nativeVisible && hasPixelMap && !fallbackShape;
}

/**
 * RustDesk with the arrow style but no drawable protocol shape (the shape PixelMap is missing, its load
 * failed, or the bitmap was rejected) used to draw nothing at all: the protocol arrow needs a PixelMap and
 * the circle only covers the bootstrap shape. Draw the controller-owned symbol arrow at the remote cursor
 * position instead. The bootstrap shape keeps its circle; a real shape, once drawable, wins.
 */
export function shouldRenderRemoteCursorLocalArrowFallback(style: RemoteCursorStyle, connected: boolean,
  touchpadMode: boolean, cursorReady: boolean, nativeVisible: boolean,
  hasPixelMap: boolean, fallbackShape: boolean): boolean {
  return shouldRenderArrowCursor(style, connected, touchpadMode, cursorReady) &&
    !fallbackShape && !(nativeVisible && hasPixelMap);
}

/**
 * While RustDesk has not replayed a real shape, retain a visible and stable
 * touchpad affordance without drawing the non-authoritative bootstrap bitmap.
 */
export function shouldRenderRemoteCursorFallbackIndicator(fallbackShape: boolean,
  connected: boolean, touchpadMode: boolean, cursorReady: boolean): boolean {
  return fallbackShape && shouldRenderVirtualTouchpadCursor(connected, touchpadMode, cursorReady);
}

/**
 * RFB PointerEvent carries no cursor bitmap. Until Cursor pseudo-encoding is
 * negotiated, VNC must keep a controller-owned pointer visible even when the
 * global virtual mouse preference is the official arrow style.
 */
export function shouldRenderVncLocalPointerFallback(isVnc: boolean,
  connected: boolean, touchpadMode: boolean, cursorReady: boolean,
  nativeCursorAvailable: boolean): boolean {
  return isVnc && !nativeCursorAvailable &&
    shouldRenderVirtualTouchpadCursor(connected, touchpadMode, cursorReady);
}

export function shouldRenderCircleCursor(style: RemoteCursorStyle, cursorReady: boolean,
  connected: boolean, touchpadMode: boolean): boolean {
  return style === 'circle' && shouldRenderVirtualTouchpadCursor(connected, touchpadMode, cursorReady);
}

export function shouldRefreshRemoteCursorBitmap(shapeRevision: number, hasPixelMap: boolean,
  _visible: boolean, lastRefreshAtMs: number, nowMs: number, retryIntervalMs: number): boolean {
  if (shapeRevision <= 0 || hasPixelMap) {
    return false;
  }
  const boundedRetryMs: number = Math.min(Math.max(0, retryIntervalMs), 1000);
  return lastRefreshAtMs <= 0 || boundedRetryMs <= 0 ||
    nowMs - lastRefreshAtMs >= boundedRetryMs;
}

/**
 * Resolve one uniform visual scale for a protocol cursor. The bootstrap shape
 * is controller-side metadata, not part of the remote desktop; if it is kept
 * during a transition, it has a fixed physical edge. Protocol shapes retain
 * their aspect ratio while staying legible on Phone/Pad and bounded during a
 * stale viewport handoff.
 */
export function resolveRemoteCursorVisualScale(width: number, height: number,
  projectedScale: number, fallbackShape: boolean): number {
  const edge: number = Math.max(width, height);
  if (!Number.isFinite(edge) || edge <= 0) {
    return 1;
  }
  if (fallbackShape) {
    return REMOTE_CURSOR_FALLBACK_EDGE_VP / edge;
  }
  const safeProjectedScale: number = Number.isFinite(projectedScale) && projectedScale > 0 ?
    projectedScale : REMOTE_CURSOR_MIN_EDGE_VP / edge;
  const minScale: number = REMOTE_CURSOR_MIN_EDGE_VP / edge;
  const maxScale: number = REMOTE_CURSOR_MAX_EDGE_VP / edge;
  return Math.max(minScale, Math.min(maxScale, safeProjectedScale));
}

/**
 * Native physical pointers use protocol pixels directly, which makes small
 * remote cursors hard to see on a Pad. Enlarge only small cursors and keep
 * their aspect ratio; larger protocol cursors are never shrunk.
 */
export function resolveRemoteNativePointerScale(width: number, height: number): number {
  const edge: number = Math.max(width, height);
  if (!Number.isFinite(edge) || edge <= 0) {
    return 1;
  }
  const boundedScale: number = Math.min(REMOTE_NATIVE_POINTER_SCALE,
    REMOTE_NATIVE_POINTER_MAX_EDGE_PX / edge);
  return Math.max(1, boundedScale);
}
