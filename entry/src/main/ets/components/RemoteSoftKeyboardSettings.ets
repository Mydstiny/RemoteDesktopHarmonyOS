/**
 * RemoteSoftKeyboardSettings.ets — Windows / Mac 软键盘的设置
 *
 * RDP「键盘」浮窗里内嵌显示；RustDesk 长按键盘菜单里的软键盘项、或点软键盘上的齿轮时
 * 以卡片显示。改动立即写入偏好并递增修订号，打开着的软键盘随之更新。
 */
import { appUiButtonFill, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { SessionGlassTone, sessionGlass } from '../common/SessionGlass';
import {
  normalizeRemoteSoftKeyboardDeviceClass,
  normalizeRemoteSoftKeyboardFamily,
  normalizeRemoteSoftKeyboardScale,
  REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY,
  REMOTE_SOFT_KEYBOARD_SCALES,
  REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY,
  RemoteSoftKeyboardDeviceClass,
  RemoteSoftKeyboardFamily,
  RemoteSoftKeyboardLayoutId,
  remoteSoftKeyboardFamilyLabel,
  remoteSoftKeyboardFloatingAllowed,
  remoteSoftKeyboardFloatingKey,
  remoteSoftKeyboardLayoutKey,
  remoteSoftKeyboardLayoutLabel,
  remoteSoftKeyboardRequestedLayout,
  remoteSoftKeyboardScaleKey
} from '../services/RemoteSoftKeyboardLayout';
import {
  DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE,
  normalizeRemoteSoftModifierTapMode,
  REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY,
  RemoteSoftModifierTapMode
} from '../services/RemoteSoftKeyboardInputPolicy';
import { RemoteKeyboardSettingsService } from '../services/RemoteKeyboardSettingsService';
import { LocalDeviceBadge } from './hostsession/LocalDeviceBadge';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { SlidingSegment } from './SlidingSegment';
import { AppRadius, AppSize } from '../common/AppTokens';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { sessionEdgeFade } from '../common/SessionEdgeFade';

@Component
export struct RemoteSoftKeyboardSettings {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  /** 'windows' | 'mac' */
  @Prop @Watch('reload') family: string = 'windows';
  @Prop deviceClass: string = 'phone';
  /** Inline (RDP 键盘浮窗): no own title, card background or close button. */
  @Prop embedded: boolean = false;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp(REMOTE_SOFT_KEYBOARD_SETTINGS_REVISION_KEY) @Watch('reload') settingsRevision: number = 0;
  @StorageProp(REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY) liftCanvas: boolean = false;
  /** 屏幕避让 of this session's host; the rest of this card belongs to the device. */
  @Prop screenAvoidance: boolean = true;
  onClose: () => void = (): void => {};
  /** Open the keyboard this card configures. */
  onOpenKeyboard: () => void = (): void => {};

  @State private storedLayout: string = '';
  @State private floating: boolean = false;
  @State private keyboardScale: number = 1;
  @State private modifierTapMode: RemoteSoftModifierTapMode = DEFAULT_REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    const deviceClass: RemoteSoftKeyboardDeviceClass = this.cls();
    this.storedLayout = AppStorage.get<string>(remoteSoftKeyboardLayoutKey(deviceClass, this.fam())) ?? '';
    this.floating = AppStorage.get<boolean>(remoteSoftKeyboardFloatingKey(deviceClass)) ?? false;
    this.keyboardScale = normalizeRemoteSoftKeyboardScale(
      AppStorage.get<number>(remoteSoftKeyboardScaleKey(deviceClass)) ?? 1);
    this.modifierTapMode = normalizeRemoteSoftModifierTapMode(
      AppStorage.get<string>(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY));
  }

  private cls(): RemoteSoftKeyboardDeviceClass {
    return normalizeRemoteSoftKeyboardDeviceClass(this.deviceClass);
  }

  private fam(): RemoteSoftKeyboardFamily {
    return normalizeRemoteSoftKeyboardFamily(this.family);
  }

  private currentLayout(): RemoteSoftKeyboardLayoutId {
    return remoteSoftKeyboardRequestedLayout(this.storedLayout, this.fam());
  }

  private scaleSelected(scale: number): boolean {
    return !(Math.abs(this.keyboardScale - scale) >= 0.01);
  }

  private save(key: string, value: string | number | boolean): void {
    RemoteKeyboardSettingsService.getInstance().saveSoftKeyboardPreference(key, value);
  }


  @Builder
  SectionTitle(title: string, detail: string) {
    Column() {
      Text(title).fontSize(13).fontWeight(FontWeight.Medium).fontColor(this.gt().ink)
      if (detail.length > 0) {
        Text(detail).fontSize(11).fontColor(this.gt().ink2).margin({ top: 2 })
      }
    }.alignItems(HorizontalAlign.Start).width('100%').margin({ top: 12, bottom: 8 })
  }

  @Builder
  Content() {
    Column() {
      // Q6: the keyboard's layout, place and size stay with this device, whatever the host.
      Row() {
        LocalDeviceBadge({ dark: this.gt().dark, accentColor: this.accentColor })
      }.width('100%').justifyContent(FlexAlign.Start).margin({ top: 10 })
      this.SectionTitle(t('settings.remotesoftkeyboardsettings.1a681e', undefined, '配列', this.i18nRevision), remoteSoftKeyboardLayoutLabel(this.currentLayout()))
      if (remoteSoftKeyboardFloatingAllowed(this.cls())) {
        this.SectionTitle(t('settings.remotesoftkeyboardsettings.88c344', undefined, '位置', this.i18nRevision), t('settings.remotesoftkeyboardsettings.34b45f', undefined, '浮动时拖动标题栏移动', this.i18nRevision))
        SlidingSegment({
          glassTheme: this.gt().dark ? 'dark' : 'light',
          labels: [t('settings.remotesoftkeyboardsettings.ddeb6c', undefined, '停靠在底部', this.i18nRevision),
            t('settings.remotesoftkeyboardsettings.770f1e', undefined, '浮动', this.i18nRevision)],
          selected: this.floating ? 1 : 0,
          a11yPrefix: t('settings.remotesoftkeyboardsettings.88c344', undefined, '位置', this.i18nRevision),
          trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
          onSelect: (index: number): void => { this.save(remoteSoftKeyboardFloatingKey(this.cls()), index === 1); }
        })
        if (this.floating) {
          this.SectionTitle(t('settings.remotesoftkeyboardsettings.3e5e02', undefined, '浮动大小', this.i18nRevision), '')
          SlidingSegment({
            glassTheme: this.gt().dark ? 'dark' : 'light',
            labels: REMOTE_SOFT_KEYBOARD_SCALES.map((scale: number): string => Math.round(scale * 100).toString() + '%'),
            selected: REMOTE_SOFT_KEYBOARD_SCALES.findIndex((scale: number): boolean => this.scaleSelected(scale)),
            a11yPrefix: t('settings.remotesoftkeyboardsettings.3e5e02', undefined, '浮动大小', this.i18nRevision),
            trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
            onSelect: (index: number): void => { this.save(remoteSoftKeyboardScaleKey(this.cls()), REMOTE_SOFT_KEYBOARD_SCALES[index]); }
          })
        }
      }
      this.SectionTitle(t('settings.remotesoftkeyboardsettings.bfffd0', undefined, '画面', this.i18nRevision), !this.screenAvoidance ? t('settings.remotesoftkeyboardsettings.b41d3c', undefined, '屏幕避让已关闭，画面不随键盘移动', this.i18nRevision) :
        (this.liftCanvas ? t('settings.remotesoftkeyboardsettings.896f34', undefined, '画面整体上移，底部贴在键盘上沿', this.i18nRevision) : t('settings.remotesoftkeyboardsettings.8ddf28', undefined, '跟随远端输入焦点或光标上移，只露出需要的部分', this.i18nRevision)))
      SlidingSegment({
        glassTheme: this.gt().dark ? 'dark' : 'light',
        labels: [t('settings.remotesoftkeyboardsettings.df006b', undefined, '跟随焦点', this.i18nRevision),
          t('settings.remotesoftkeyboardsettings.87f044', undefined, '整体上移', this.i18nRevision)],
        selected: this.liftCanvas ? 1 : 0,
        a11yPrefix: t('settings.remotesoftkeyboardsettings.bfffd0', undefined, '画面', this.i18nRevision),
        trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
        onSelect: (index: number): void => { this.save(REMOTE_SOFT_KEYBOARD_LIFT_CANVAS_KEY, index === 1); }
      })
      this.SectionTitle(t('settings.remotesoftkeyboardsettings.a897f8', undefined, '修饰键', this.i18nRevision), this.modifierTapMode === 'latchOnce' ?
        t('settings.remotesoftkeyboardsettings.5ab8fd', undefined, '单击锁定一次，按任意键后自动释放；长按常驻锁定，再单击解除；按住同时点其他键为临时组合。', this.i18nRevision) :
        t('settings.remotesoftkeyboardsettings.852d33', undefined, '轻点发送该键一次（如 Shift 切换中英文', this.i18nRevision) + (this.fam() === 'windows' ? t('settings.remotesoftkeyboardsettings.dcf9c4', undefined, '、Win 打开开始菜单', this.i18nRevision) : '') +
        t('settings.remotesoftkeyboardsettings.7b0e7e', undefined, '）；长按常驻锁定，再轻点解除；按住同时点其他键为临时组合。', this.i18nRevision))
      SlidingSegment({
        glassTheme: this.gt().dark ? 'dark' : 'light',
        labels: [t('settings.remotesoftkeyboardsettings.eaab88', undefined, '单击锁一次', this.i18nRevision),
          t('settings.remotesoftkeyboardsettings.a395c8', undefined, '轻点发单键', this.i18nRevision)],
        selected: this.modifierTapMode === 'latchOnce' ? 0 : 1,
        a11yPrefix: t('settings.remotesoftkeyboardsettings.a897f8', undefined, '修饰键', this.i18nRevision),
        trackColor: this.gt().track, pillColor: this.gt().chipOn, inkColor: this.gt().ink, ink2Color: this.gt().ink2,
        onSelect: (index: number): void => { this.save(REMOTE_SOFT_KEYBOARD_MODIFIER_TAP_MODE_KEY, index === 0 ? 'latchOnce' : 'tapKey'); }
      })
    }.width('100%')
  }

  build() {
    if (this.embedded) {
      this.Content()
    } else {
      Column() {
        Row() {
          Text(remoteSoftKeyboardFamilyLabel(this.fam()) + t('settings.section.default', undefined, '设置', this.i18nRevision)).fontSize(17).fontWeight(FontWeight.Bold)
            .fontColor(this.gt().ink).layoutWeight(1)
          Text(t('settings.remotesoftkeyboardsettings.65fc81', undefined, '打开', this.i18nRevision)).fontSize(12).fontWeight(FontWeight.Medium).fontColor(appUiOnAccentText(this.accentColor)).height(30)
            .padding({ left: 14, right: 14 }).borderRadius(15).backgroundColor(appUiButtonFill(this.accentColor))
            .onClick((): void => { this.onOpenKeyboard(); })
          Button() {
            SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor([this.gt().ink2])
          }
          .width(30).height(30).padding(0).borderRadius(15).margin({ left: 8 })
          .responseRegion({ x: -7, y: -7, width: AppSize.minTouchTarget, height: AppSize.minTouchTarget })
          .backgroundColor(this.gt().track)
          .onClick((): void => { this.onClose(); })
          .accessibilityText(t('settings.remotesoftkeyboardsettings.959fc1', undefined, '关闭软键盘设置', this.i18nRevision))
        }.width('100%')
        Scroll() {
          this.Content()
        }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).margin({ top: 4 }).fadingEdge(true, sessionEdgeFade())
      }
      .padding(14)
      .borderRadius(24)
      .backgroundEffect(this.gt().effect)
      .linearGradient(this.gt().sheen)
      .border(this.gt().rim)
      .shadow(this.gt().shadow)
      .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
    }
  }
}
