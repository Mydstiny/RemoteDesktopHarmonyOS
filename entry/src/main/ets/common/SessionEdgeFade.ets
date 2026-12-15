import { LengthMetrics } from '@kit.ArkUI';

/** How far (vp) a session panel's content dissolves at an edge it continues past. */
const SESSION_EDGE_FADE_VP: number = 32;

/**
 * `.fadingEdge(true, sessionEdgeFade())` on every scrolling area of a session panel, menu or rail: the content itself
 * goes clear, so the glass behind stays one piece. Never paint a band of colour over it instead: on glass that shows
 * as a pale strip with an edge of its own.
 */
export function sessionEdgeFade(): FadingEdgeOptions {
  return { fadingEdgeLength: LengthMetrics.vp(SESSION_EDGE_FADE_VP) };
}
