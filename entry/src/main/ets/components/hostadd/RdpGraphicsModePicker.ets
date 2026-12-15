/**
 * 图形模式 (host editor, 高级): auto / classic RemoteFX / compat. The parents show it only when
 * `rdpGraphicsModeBuildAllowed()` says the build honours it; otherwise every connection asks for auto whatever is
 * stored. It offers no on/off switch for one codec: the choice is
 * between encodings the server may use, applies from the next connection and stays on this device.
 */
import { AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { Palette, themePalette } from '../../common/Theme';
import {
  RDP_GRAPHICS_MODES,
  RdpGraphicsMode,
  rdpGraphicsModeDetail,
  rdpGraphicsModeLabel
} from '../../services/RdpGraphicsModePreference';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

@Component
export struct RdpGraphicsModePicker {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop mode: RdpGraphicsMode = 'auto';
  onChange: (mode: RdpGraphicsMode) => void = (_mode: RdpGraphicsMode): void => {};

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private labels(): string[] {
    return RDP_GRAPHICS_MODES.map((item: RdpGraphicsMode): string => rdpGraphicsModeLabel(item));
  }

  build() {
    Column({ space: AppSpace.sm }) {
      Text(t('rdp.rdpgraphicsmodepicker.e9e315', undefined, '图形模式（实验）', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text2).width('100%')
      SlidingSegment({
        labels: this.labels(),
        selected: Math.max(0, RDP_GRAPHICS_MODES.indexOf(this.mode)),
        tone: SlidingSegmentTone.ACCENT,
        a11yPrefix: t('rdp.rdpgraphicsmodepicker.d8f37d', undefined, '图形模式', this.i18nRevision),
        onSelect: (index: number): void => {
          if (index >= 0 && index < RDP_GRAPHICS_MODES.length) { this.onChange(RDP_GRAPHICS_MODES[index]); }
        }
      })
      Text(rdpGraphicsModeDetail(this.mode) + t('rdp.rdpgraphicsmodepicker.054d2c', undefined, '只在本设备对这台主机生效，下次连接生效；改过地址或端口后回到自动。', this.i18nRevision))
        .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight).fontColor(this.pal().text3)
        .width('100%')
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ bottom: AppSpace.lg })
  }
}
