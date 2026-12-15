/**
 * Features that started Debug-only and that the owner opened for Release (2026-11-08). Each one still needs the
 * matching native switch in entry/build-profile.json5, so the native layer and these flags must be turned on or off
 * together; the native capability answer stays the last word on what a build can do.
 */

/** SSH over RustDesk and the RustDesk native terminal (native: REMOTEDESK_RUSTDESK_CHANNEL_RELEASE). */
export const RUSTDESK_CHANNEL_RELEASE_OPEN: boolean = true;

/**
 * New startup onboarding opening animation, starry bokeh backdrop, floating Liquid-Glass
 * showcase cards, phone startup haptics, and Settings replay entries.
 * Opened for 1.3.4 by the owner (2026-12-12). Closed, Release keeps the classic GuidePage / Showcase flow.
 */
export const STARTUP_ONBOARDING_EXPERIENCE_RELEASE_OPEN: boolean = true;
