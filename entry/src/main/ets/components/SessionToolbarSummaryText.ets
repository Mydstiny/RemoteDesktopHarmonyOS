/**
 * The 会话工具栏 row's summary in Settings: this device's key choices, kept current as the settings change.
 */
import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { SessionToolbarSettingsStore } from '../services/SessionToolbarSettingsStore';
import { Palette, themePalette } from '../common/Theme';
import { AppType } from '../common/AppTokens';
import { SESSION_RAIL_AUTO_COLLAPSE_KEY, SESSION_RAIL_SIDE_KEY } from '../services/SessionToolbarSettings';
import { SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY } from '../services/SessionWindowChromeModeStore';
import { sessionToolbarSummary } from '../services/SessionToolbarSummary';
import { I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct SessionToolbarSummaryText {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp(SESSION_WINDOW_CHROME_DEFAULT_STORAGE_KEY) encodedDefault: string = '';
  @StorageProp(SESSION_RAIL_SIDE_KEY) railSide: string = 'right';
  @StorageProp(SESSION_RAIL_AUTO_COLLAPSE_KEY) autoCollapseSeconds: number = 0;
  /** The protocols whose control bar is hidden, as the page already words it; '' when none. */
  @Prop hiddenSummary: string = '';
  @Prop fontFamily: string = '';

  aboutToAppear(): void {
    SessionToolbarSettingsStore.getInstance().ensureLoaded(this.getUIContext().getHostContext() as common.Context);
  }

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private pc(): boolean {
    try { return deviceInfo.deviceType === '2in1'; } catch (_error) { return false; }
  }

  build() {
    Text(sessionToolbarSummary(this.pc(), this.encodedDefault, this.railSide, this.autoCollapseSeconds,
      this.hiddenSummary) + (this.i18nRevision >= 0 ? '' : ''))
      .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
      .fontColor(this.pal().text2).fontFamily(this.fontFamily)
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
  }
}
