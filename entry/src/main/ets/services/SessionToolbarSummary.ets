/** The 会话工具栏 row's summary in Settings, for this device. */
import { normalizeSessionRailAutoCollapse, normalizeSessionRailSide } from './SessionToolbarSettings';
import { decodeSessionWindowChromeMode } from './SessionWindowChromeModeStore';
import {
  SessionWindowChromeMode, defaultSessionWindowChromeMode, sessionWindowChromeSummary
} from './SessionWindowChromeMode';
import { t } from './i18n/I18nService';
import { i18nParam } from './i18n/I18nTypes';

/** What the row says for this device: the PC window's choices, or the phone/Pad rail's. */
export function sessionToolbarSummary(pc: boolean, encodedDefault: string, railSide: string,
  autoCollapseSeconds: number, hiddenSummary: string): string {
  let text: string;
  if (pc) {
    const mode: SessionWindowChromeMode | null = decodeSessionWindowChromeMode(encodedDefault);
    text = sessionWindowChromeSummary(mode !== null ? mode : defaultSessionWindowChromeMode());
  } else {
    const side: string = normalizeSessionRailSide(railSide);
    const sideText: string = side === 'left' ? t('common.session_toolbar.side_left', undefined, '左侧') :
      (side === 'drag' ? t('common.session_toolbar.side_drag', undefined, '跟随拖动') :
        t('common.session_toolbar.side_right', undefined, '右侧'));
    const seconds: number = normalizeSessionRailAutoCollapse(autoCollapseSeconds);
    const collapseText: string = seconds <= 0 ?
      t('common.session_toolbar.summary_never', undefined, '不自动收起') :
      t('common.session_toolbar.summary_after', [i18nParam('seconds', seconds)], '{seconds} 秒后收起');
    text = sideText + ' · ' + collapseText;
  }
  return hiddenSummary.length > 0 ? text + ' · ' + hiddenSummary : text;
}
