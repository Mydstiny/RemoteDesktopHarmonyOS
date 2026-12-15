import { liteProtocolFollows, liteProtocolShown } from '../services/lite/LiteProtocols';
import { AppSheetHeader } from './AppSheetHeader';
import { AppConfig, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import { normalizeRemoteCursorStyle, RemoteCursorProtocol, RemoteCursorStyle } from '../services/RemoteCursorStylePolicy';
import { AppButton, AppButtonKind } from './ui/AppButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { SlidingSegment, SlidingSegmentTone } from './SlidingSegment';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const ALL_PROTOCOLS: RemoteCursorProtocol[] = ['rdp', 'rustdesk', 'vnc', 'moonlight'];
/** The slider's options, in order. */
const CURSOR_STYLES: RemoteCursorStyle[] = ['circle', 'arrow'];
/** Room for the two-option slider at the end of a protocol row. */
const STYLE_SEGMENT_WIDTH: number = 168;

@Component
export struct RemoteMouseStyleSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  // The assistant can change these while the sheet is open.
  @Prop @Watch('syncDrafts') initialRdp: string = 'arrow';
  @Prop @Watch('syncDrafts') initialRustDesk: string = 'arrow';
  @Prop @Watch('syncDrafts') initialVnc: string = 'arrow';
  @Prop @Watch('syncDrafts') initialMoonlight: string = 'arrow';
  onClose: () => void = (): void => {};
  onSave: (protocols: RemoteCursorProtocol[], style: RemoteCursorStyle) => boolean =
    (_protocols: RemoteCursorProtocol[], _style: RemoteCursorStyle): boolean => false;

  @State draftRdp: RemoteCursorStyle = 'arrow';
  @State draftRustDesk: RemoteCursorStyle = 'arrow';
  @State draftVnc: RemoteCursorStyle = 'arrow';
  @State draftMoonlight: RemoteCursorStyle = 'arrow';
  @State savedTick: number = 0;
  /** Bumped when a save fails, so a slider's pill slides back to the saved style. */
  @State saveRevision: number = 0;

  aboutToAppear(): void { this.syncDrafts(); }

  private syncDrafts(): void {
    this.draftRdp = normalizeRemoteCursorStyle(this.initialRdp);
    this.draftRustDesk = normalizeRemoteCursorStyle(this.initialRustDesk);
    this.draftVnc = normalizeRemoteCursorStyle(this.initialVnc);
    this.draftMoonlight = normalizeRemoteCursorStyle(this.initialMoonlight);
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private style(protocol: RemoteCursorProtocol): RemoteCursorStyle {
    if (protocol === 'rdp') { return this.draftRdp; }
    if (protocol === 'rustdesk') { return this.draftRustDesk; }
    if (protocol === 'vnc') { return this.draftVnc; }
    return this.draftMoonlight;
  }

  private setStyle(protocol: RemoteCursorProtocol, style: RemoteCursorStyle): void {
    if (protocol === 'rdp') { this.draftRdp = style; }
    else if (protocol === 'rustdesk') { this.draftRustDesk = style; }
    else if (protocol === 'vnc') { this.draftVnc = style; }
    else { this.draftMoonlight = style; }
  }

  /** Every change saves at once; if saving fails the sliders go back to the saved values. */
  private commit(protocols: RemoteCursorProtocol[], style: RemoteCursorStyle): void {
    const previous: RemoteCursorStyle[] = ALL_PROTOCOLS.map((p: RemoteCursorProtocol): RemoteCursorStyle => this.style(p));
    for (let i = 0; i < protocols.length; i++) { this.setStyle(protocols[i], style); }
    if (!this.onSave(protocols, style)) {
      for (let i = 0; i < ALL_PROTOCOLS.length; i++) { this.setStyle(ALL_PROTOCOLS[i], previous[i]); }
      this.saveRevision++;
      appToast(t('settings.remotemousestylesettingsshee.d36552', undefined, '鼠标样式没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  @Builder private protocolRow(protocol: RemoteCursorProtocol, title: string) {
    Row({ space: AppSpace.sm }) {
      SymbolGlyph(protocolIcon(protocol)).fontSize(AppSize.iconMd).fontColor([this.pal().text2])
        .width(AppSize.iconLg).margin({ right: AppSpace.xs }).accessibilityLevel('no')
      Text(title).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight).fontWeight(AppWeight.medium)
        .fontColor(this.pal().text).fontFamily(AppConfig.fontFamily).layoutWeight(1)
      Column() {
        SlidingSegment({ labels: [t('settings.remotemousestylesettingsshee.83388d', undefined, '圆环', this.i18nRevision), t('settings.remotemousestylesettingsshee.1fd952', undefined, '真实鼠标', this.i18nRevision)], selected: this.style(protocol) === 'circle' ? 0 : 1,
          tone: SlidingSegmentTone.ACCENT, revision: this.saveRevision, a11yPrefix: title,
          onSelect: (index: number): void => { this.commit([protocol], CURSOR_STYLES[index]); } })
      }.width(STYLE_SEGMENT_WIDTH)
    }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('settings.search.r24.title', undefined, '触控板鼠标样式', this.i18nRevision), subtitle: t('settings.remotemousestylesettingsshee.be087b', undefined, '按协议选择圆环或真实鼠标，改动会立即保存', this.i18nRevision), savedTick: this.savedTick,
        horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
      Scroll() {
        Column({ space: AppSpace.sectionGap }) {
          AppNote({ pal: this.pal(), text: t('settings.remotemousestylesettingsshee.0e413b', undefined, '在手机和平板的触控板模式下生效。VNC 设置里选了固定的本地光标时以那边为准；', this.i18nRevision) +
            t('settings.remotemousestylesettingsshee.b0e34c', undefined, 'RustDesk 关闭「显示本地光标」时不显示。改动会立即保存。', this.i18nRevision) })

          Row({ space: AppSpace.md }) {
            AppButton({ label: t('settings.remotemousestylesettingsshee.b2e4bb', undefined, '全部圆环', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), 'circle'); } }).layoutWeight(1)
            AppButton({ label: t('settings.remotemousestylesettingsshee.24a3c5', undefined, '全部真实鼠标', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), 'arrow'); } }).layoutWeight(1)
          }.width('100%')

          AppGroup() {
            if (liteProtocolShown('rdp')) {
              this.protocolRow('rdp', 'RDP')
            }
            if (liteProtocolShown('rustdesk')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'rustdesk')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('rustdesk', 'RustDesk')
            }
            if (liteProtocolShown('vnc')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'vnc')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('vnc', t('settings.remotemousestylesettingsshee.dbd1bb', undefined, 'VNC', this.i18nRevision))
            }
            if (liteProtocolShown('moonlight')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'moonlight')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('moonlight', 'Moonlight')
            }
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
  }
}
