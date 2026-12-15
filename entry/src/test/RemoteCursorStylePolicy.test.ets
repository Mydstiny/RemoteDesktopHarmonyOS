import { describe, it, expect } from '@ohos/hypium';
import {
  normalizeRemoteCursorStyle,
  REMOTE_CURSOR_FALLBACK_EDGE_VP,
  REMOTE_CURSOR_MAX_EDGE_VP,
  REMOTE_CURSOR_MIN_EDGE_VP,
  REMOTE_NATIVE_POINTER_MAX_EDGE_PX,
  REMOTE_NATIVE_POINTER_SCALE,
  remoteCursorSnapshotChanged,
  resolveRemoteNativePointerScale,
  resolveRemoteCursorVisualScale,
  shouldRenderArrowCursor,
  shouldRenderCircleCursor,
  shouldRenderRemoteCursorArrow,
  shouldRenderRemoteCursorFallbackIndicator,
  shouldRenderRemoteCursorLocalArrowFallback,
  shouldRenderVncLocalPointerFallback,
  remoteCursorStylesSummary,
  resolveVncRemoteCursorStyle,
  shouldRefreshRemoteCursorBitmap,
  shouldRenderVirtualTouchpadCursor,
  resolveRemoteCursorRenderMode
} from '../main/ets/services/RemoteCursorStylePolicy';

export default function remoteCursorStylePolicyTest() {
  describe('RemoteCursorStylePolicy', (): void => {
    it('normalizes only arrow and falls back to circle', 0, (): void => {
      expect(normalizeRemoteCursorStyle('arrow')).assertEqual('arrow');
      expect(normalizeRemoteCursorStyle('circle')).assertEqual('circle');
      expect(normalizeRemoteCursorStyle('bad')).assertEqual('circle');
      expect(normalizeRemoteCursorStyle(undefined)).assertEqual('circle');
    });
    it('renders virtual cursors only for ready touchpad sessions', 0, (): void => {
      expect(shouldRenderVirtualTouchpadCursor(true, true, true)).assertTrue();
      expect(shouldRenderVirtualTouchpadCursor(true, false, true)).assertFalse();
      expect(shouldRenderArrowCursor('arrow', true, true, true)).assertTrue();
      expect(shouldRenderArrowCursor('circle', true, true, true)).assertFalse();
      expect(shouldRenderCircleCursor('circle', true, true, true)).assertTrue();
      expect(shouldRenderCircleCursor('circle', false, true, true)).assertFalse();
      expect(shouldRenderCircleCursor('arrow', true, true, true)).assertFalse();
    });
    it('prefers the authoritative arrow when observed flags overlap', 0, (): void => {
      expect(resolveRemoteCursorRenderMode(false, false)).assertEqual('none');
      expect(resolveRemoteCursorRenderMode(true, false)).assertEqual('circle');
      expect(resolveRemoteCursorRenderMode(false, true)).assertEqual('arrow');
      expect(resolveRemoteCursorRenderMode(true, true)).assertEqual('arrow');
    });
    it('uses a circle placeholder for a non-authoritative cursor shape', 0, (): void => {
      expect(shouldRenderRemoteCursorFallbackIndicator(true, true, true, true)).assertTrue();
      expect(shouldRenderRemoteCursorFallbackIndicator(false, true, true, true)).assertFalse();
      expect(shouldRenderRemoteCursorFallbackIndicator(true, false, true, true)).assertFalse();
      expect(shouldRenderRemoteCursorFallbackIndicator(true, true, false, true)).assertFalse();
      expect(shouldRenderRemoteCursorFallbackIndicator(true, true, true, false)).assertFalse();
    });
    it('vnc_auto_follows_the_protocol_choice_and_an_explicit_vnc_mode_wins', 0, (): void => {
      // A server cursor shape must not override 圆环 in 自动.
      expect(resolveVncRemoteCursorStyle('auto', 'circle', true)).assertEqual('circle');
      expect(resolveVncRemoteCursorStyle('auto', 'arrow', false)).assertEqual('arrow');
      expect(resolveVncRemoteCursorStyle('arrow', 'circle', false)).assertEqual('arrow');
      expect(resolveVncRemoteCursorStyle('circle', 'arrow', true)).assertEqual('circle');
      expect(resolveVncRemoteCursorStyle('hidden', 'circle', true)).assertEqual('arrow');
      expect(resolveVncRemoteCursorStyle('hidden', 'arrow', false)).assertEqual('circle');
    });

    it('summarises_the_protocol_choices', 0, (): void => {
      expect(remoteCursorStylesSummary('circle', 'circle', 'circle', 'circle')).assertEqual('圆环');
      expect(remoteCursorStylesSummary('arrow', 'arrow', 'arrow', 'arrow')).assertEqual('真实鼠标');
      expect(remoteCursorStylesSummary('circle', 'arrow', 'circle', 'circle')).assertEqual('按协议设置');
    });

    it('keeps a local pointer visible when VNC has no cursor pseudo-encoding', 0, (): void => {
      expect(shouldRenderVncLocalPointerFallback(true, true, true, true, false)).assertTrue();
      expect(shouldRenderVncLocalPointerFallback(true, true, true, true, true)).assertFalse();
      expect(shouldRenderVncLocalPointerFallback(false, true, true, true, false)).assertFalse();
      expect(shouldRenderVncLocalPointerFallback(true, false, true, true, false)).assertFalse();
    });
    it('never renders the fallback bitmap as an authoritative arrow', 0, (): void => {
      expect(shouldRenderRemoteCursorArrow('arrow', true, true, true, true, true, false)).assertTrue();
      expect(shouldRenderRemoteCursorArrow('arrow', true, true, true, true, true, true)).assertFalse();
      expect(shouldRenderRemoteCursorArrow('circle', true, true, true, true, true, false)).assertFalse();
    });
    it('invalidates the cursor view only when its rendered snapshot changes', 0, (): void => {
      expect(remoteCursorSnapshotChanged(100, 200, true, 101, 200, true)).assertTrue();
      expect(remoteCursorSnapshotChanged(100, 200, false, 100, 200, true)).assertTrue();
      expect(remoteCursorSnapshotChanged(100, 200, true, 100, 200, true)).assertFalse();
    });
    it('retries only missing cursor bitmaps and never replaces a current map on a timer', 0, (): void => {
      expect(shouldRefreshRemoteCursorBitmap(1, false, true, 0, 1000, 30000)).assertTrue();
      expect(shouldRefreshRemoteCursorBitmap(1, false, true, 1000, 1500, 30000)).assertFalse();
      expect(shouldRefreshRemoteCursorBitmap(1, false, true, 1000, 2000, 30000)).assertTrue();
      expect(shouldRefreshRemoteCursorBitmap(1, true, true, 1000, 31000, 30000)).assertFalse();
      expect(shouldRefreshRemoteCursorBitmap(1, true, true, 1000, 30999, 30000)).assertFalse();
      expect(shouldRefreshRemoteCursorBitmap(1, true, false, 1000, 60000, 30000)).assertFalse();
      expect(shouldRefreshRemoteCursorBitmap(0, false, true, 0, 60000, 30000)).assertFalse();
    });
    it('keeps fallback and protocol cursor sizes bounded without changing aspect ratio', 0, (): void => {
      expect(resolveRemoteCursorVisualScale(16, 16, 100, true)).assertEqual(
        REMOTE_CURSOR_FALLBACK_EDGE_VP / 16);
      expect(resolveRemoteCursorVisualScale(16, 16, 0.1, false)).assertEqual(
        REMOTE_CURSOR_MIN_EDGE_VP / 16);
      expect(resolveRemoteCursorVisualScale(16, 16, 100, false)).assertEqual(
        REMOTE_CURSOR_MAX_EDGE_VP / 16);
      expect(resolveRemoteCursorVisualScale(384, 16, 1, false)).assertEqual(
        REMOTE_CURSOR_MAX_EDGE_VP / 384);
    });
    it('draws the local arrow when the arrow style has no drawable protocol shape', 0, (): void => {
      // No PixelMap (never loaded / rejected) and no bootstrap: previously nothing was drawn.
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, true, true, false, false)).assertTrue();
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, true, false, true, false)).assertTrue();
      // A drawable protocol shape wins; the bootstrap shape keeps its circle.
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, true, true, true, false)).assertFalse();
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, true, true, false, true)).assertFalse();
      // Circle style, keyboard-mouse mode, disconnected or no position: unchanged.
      expect(shouldRenderRemoteCursorLocalArrowFallback('circle', true, true, true, true, false, false)).assertFalse();
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, false, true, true, false, false)).assertFalse();
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', false, true, true, true, false, false)).assertFalse();
      expect(shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, false, true, false, false)).assertFalse();
      // Never both the protocol arrow and the local arrow for one state.
      expect(shouldRenderRemoteCursorArrow('arrow', true, true, true, true, true, false) &&
        shouldRenderRemoteCursorLocalArrowFallback('arrow', true, true, true, true, true, false)).assertFalse();
    });
    it('enlarges small native pointers without shrinking large cursors', 0, (): void => {
      expect(resolveRemoteNativePointerScale(23, 22)).assertEqual(REMOTE_NATIVE_POINTER_SCALE);
      expect(resolveRemoteNativePointerScale(28, 40)).assertEqual(REMOTE_NATIVE_POINTER_SCALE);
      expect(resolveRemoteNativePointerScale(80, 40)).assertEqual(1);
      expect(resolveRemoteNativePointerScale(48, 48)).assertEqual(
        REMOTE_NATIVE_POINTER_MAX_EDGE_PX / 48);
      expect(resolveRemoteNativePointerScale(0, 32)).assertEqual(1);
    });
  });
}
