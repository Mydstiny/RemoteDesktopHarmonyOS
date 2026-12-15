import { AppMotion } from '../common/Theme';
import { AppType, AppWeight } from '../common/AppTokens';
import { pageHeaderTitleScale } from '../services/PageChromeMotionPolicy';

/**
 * Motion for the page chrome on a PC: the title that changes when the sidebar switches page, the content area that
 * swaps with it, and the floating header that collapses as the list scrolls under it.
 */

/** How far an incoming title rises, and an outgoing one leaves upwards. */
const TITLE_SWAP_RISE_VP: number = 10;
const TITLE_SWAP_LEAVE_VP: number = 8;
/** How far a page that comes in from the sidebar rises. */
const PAGE_SWAP_RISE_VP: number = 14;

/**
 * A page arriving from the sidebar: it fades in and rises a little on the usual spring; the page it replaces fades
 * out quickly underneath, so the two never sit side by side. `ready` is false while the app is still opening (the
 * launch veil already animates the first page in).
 */
export function pcPageSwapTransition(ready: boolean): TransitionEffect {
  if (!ready) { return TransitionEffect.IDENTITY; }
  if (AppMotion.reduced()) {
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.instant, curve: Curve.Linear });
  }
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: AppMotion.standard, delay: 40, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ y: PAGE_SWAP_RISE_VP })
        .animation({ delay: 40, curve: AppMotion.springStandard() })),
    TransitionEffect.OPACITY.animation({ duration: AppMotion.instant, curve: AppMotion.easeExit })
  );
}

/**
 * The AI workbench arriving from the sidebar: only a fade, because the workbench reveals its own blocks (chat, header,
 * status card, list) with a rise; a second rise on the page would double the motion.
 */
export function pcAiPageSwapTransition(ready: boolean): TransitionEffect {
  if (!ready) { return TransitionEffect.IDENTITY; }
  if (AppMotion.reduced()) {
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.instant, curve: Curve.Linear });
  }
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.quick), curve: AppMotion.easeEnter }),
    TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.instant), curve: AppMotion.easeExit })
  );
}

/** The PC layout and the bottom-bar layout cross-fading when the window crosses the full-width breakpoint. */
export function layoutSwapTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: AppMotion.duration(AppMotion.standard), curve: AppMotion.easeStandard });
}

/** A title replacing another in place: the old one leaves upwards, the new one rises in just after. */
function titleSwapTransition(): TransitionEffect {
  if (AppMotion.reduced()) {
    return TransitionEffect.OPACITY.animation({ duration: AppMotion.instant, curve: Curve.Linear });
  }
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: AppMotion.standard, delay: 60, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ y: TITLE_SWAP_RISE_VP })
        .animation({ delay: 60, curve: AppMotion.springStandard() })),
    TransitionEffect.OPACITY.animation({ duration: AppMotion.quick, curve: AppMotion.easeExit })
      .combine(TransitionEffect.translate({ y: -TITLE_SWAP_LEAVE_VP })
        .animation({ duration: AppMotion.quick, curve: AppMotion.easeExit }))
  );
}

/**
 * A page title (title1, bold, one line) that cross-fades when its text changes. Each text is its own keyed child, so
 * a change removes the old one with its exit and inserts the new one with its entry; an unchanged text does nothing.
 */
@Component
export struct PageTitleText {
  @Prop text: string = '';
  @Prop textColor: ResourceColor = Color.Black;
  @Prop family: string = '';
  /** Collapse progress of the header (0..1): the title shrinks towards its leading edge. 0 keeps it full size. */
  @Prop collapse: number = 0;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      ForEach([this.text], (title: string): void => {
        Text(title)
          .fontSize(AppType.title1.size).fontWeight(AppWeight.bold)
          .fontColor(this.textColor).fontFamily(this.family)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .transition(titleSwapTransition())
      }, (title: string): string => 'title:' + title)
    }
    .width('100%')
    .scale({ x: pageHeaderTitleScale(this.collapse), y: pageHeaderTitleScale(this.collapse), centerX: 0, centerY: '50%' })
  }
}
