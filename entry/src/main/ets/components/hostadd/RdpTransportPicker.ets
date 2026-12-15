/**
 * 传输方式 (host editor, 高级): 仅 TCP / 自动尝试 UDP（测试版）. The parents show it only when the build allows UDP;
 * on a Gateway, bastion or transparent route the UDP choice is greyed out with the reason. Applies from the next
 * connection and stays on this device. The first time UDP is chosen on a device it is explained once.
 */
import { common } from '@kit.AbilityKit';
import { AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { Palette, themePalette } from '../../common/Theme';
import { RdpTransportPolicy } from '../../services/RdpTransportPreference';
import { confirmRdpUdpFirstUse } from '../../services/RdpUdpAvailability';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

const TRANSPORT_CHOICES: RdpTransportPolicy[] = ['tcp', 'auto'];

@Component
export struct RdpTransportPicker {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop choice: RdpTransportPolicy = 'tcp';
  /** Why UDP cannot be used on this route; empty when it can. */
  @Prop routeNote: string = '';
  onChange: (choice: RdpTransportPolicy) => void = (_choice: RdpTransportPolicy): void => {};
  /** Bumped when the UDP explanation is declined, so the pill slides back to 仅 TCP. */
  @State private segmentRevision: number = 0;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  /** UDP (index 1) cannot be chosen on a route that does not carry it. */
  private disabledChoices(): number[] {
    const disabled: number[] = [];
    if (this.routeNote !== '') { disabled.push(1); }
    return disabled;
  }

  private pickAuto(): void {
    if (this.routeNote !== '' || this.choice === 'auto') { this.segmentRevision += 1; return; }
    void confirmRdpUdpFirstUse(this.getUIContext(), getContext(this) as common.Context).then(
      (agreed: boolean): void => {
        if (agreed) { this.onChange('auto'); } else { this.segmentRevision += 1; }
      });
  }

  build() {
    Column({ space: AppSpace.sm }) {
      Text(t('rdp.rdptransportpicker.e659fd', undefined, '传输方式', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text2).width('100%')
      SlidingSegment({
        labels: [t('rdp.rdptransportpicker.2e5bd9', undefined, '仅 TCP', this.i18nRevision), t('rdp.rdptransportpicker.c7ee87', undefined, '自动尝试 UDP（测试版）', this.i18nRevision)],
        selected: this.choice === 'auto' ? 1 : 0,
        revision: this.segmentRevision,
        disabled: this.disabledChoices(),
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rdp.rdptransportpicker.e659fd', undefined, '传输方式', this.i18nRevision),
        onSelect: (index: number): void => {
          if (TRANSPORT_CHOICES[index] === 'auto') { this.pickAuto(); } else { this.onChange('tcp'); }
        }
      })
      Text((this.routeNote !== '' ? tr(this.routeNote, this.i18nRevision) + ' ' :
        t('rdp.rdptransportpicker.1854df', undefined, '直连且服务器支持时尝试 UDP，不行就自动用 TCP。', this.i18nRevision)) + t('rdp.rdptransportpicker.8d1f1e', undefined, '只在本设备对这台主机生效，下次连接生效；改过地址或端口后回到仅 TCP。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
        .width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: AppSpace.lg })
  }
}
