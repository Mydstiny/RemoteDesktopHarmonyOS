import { AppType } from '../../../common/AppTokens';
import { defaultSshChrome, SshChromeTokens } from '../../../services/ssh/workspace/SshChromePolicy';
import {
  SshWorkspaceStatusItem,
  SshWorkspaceStatusTone
} from '../../../services/ssh/workspace/SshWorkspaceStatusPolicy';
import { t } from '../../../services/i18n/I18nService';

/** Read-only bottom status chrome; it never competes for terminal focus. */
@Component
export struct SshWorkspaceStatusBar {
  @Prop chrome: SshChromeTokens = defaultSshChrome();
  @Prop items: Array<SshWorkspaceStatusItem> = [];
  @Prop compact: boolean = false;

  private toneColor(tone: SshWorkspaceStatusTone): string {
    // Same state colours as the tab strip, side bar and inspector.
    if (tone === 'positive') { return this.chrome.success; }
    if (tone === 'warning') { return this.chrome.warning; }
    if (tone === 'danger') { return this.chrome.danger; }
    return this.chrome.text2;
  }

  build() {
    Row({ space: 9 }) {
      ForEach(this.items, (item: SshWorkspaceStatusItem, index: number): void => {
        if (index > 0) {
          Column().width(1).height(10).backgroundColor(this.chrome.chip)
        }
        Row({ space: 5 }) {
          if (item.id === 'connection') {
            Column().width(6).height(6).borderRadius(3).backgroundColor(this.toneColor(item.tone))
          }
          Text(item.label)
            .fontSize(AppType.caption.size)
            .fontColor(this.toneColor(item.tone))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
        }.flexShrink(index === 0 ? 0 : 1)
      // Keyed by what it shows: an id alone kept the first size and latency on screen.
      }, (item: SshWorkspaceStatusItem): string => item.id + '|' + item.label + '|' + item.tone)
    }
    .width('100%')
    .height(28)
    .padding({ left: 10, right: 10 })
    .backgroundColor(this.chrome.bar)
    .border({ width: { top: 0.5 }, color: this.chrome.divider })
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityText(this.items.map((item: SshWorkspaceStatusItem): string => item.label).join(t('common.punct.comma_sep', undefined, '，')))
  }
}
