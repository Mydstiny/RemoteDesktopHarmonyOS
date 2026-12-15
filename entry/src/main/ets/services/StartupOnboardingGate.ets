/**
 * StartupOnboardingGate.ets — Build-mode gate for the new startup onboarding experience
 * (opening RD animation, starry bokeh backdrop, floating Liquid-Glass cards, startup
 * linear-motor haptics, and Settings replay triggers).
 *
 * Always on in Debug; Release follows STARTUP_ONBOARDING_EXPERIENCE_RELEASE_OPEN (open since 1.3.4).
 */
import { DEBUG } from 'BuildProfile';
import { STARTUP_ONBOARDING_EXPERIENCE_RELEASE_OPEN } from './ReleaseFeatureSwitches';
import { isStartupOnboardingExperienceEnabled } from './StartupOnboardingPolicy';

export function startupOnboardingExperienceEnabled(): boolean {
  return isStartupOnboardingExperienceEnabled(DEBUG, STARTUP_ONBOARDING_EXPERIENCE_RELEASE_OPEN);
}
