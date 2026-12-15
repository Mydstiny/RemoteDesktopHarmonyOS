/**
 * LanguageSettingsSheet.ets — Settings › Appearance › Language picker sheet.
 *
 * Displays:
 *  - Follow System (shows currently matched locale's native name)
 *  - Every locale registered in `i18n/locales.manifest.json`, always displaying each
 *    locale's own `nativeName` so users can always navigate back regardless of active language.
 *
 * Saves immediately to device-local Preferences (never cloud-synced, D7) and triggers
 * instant hot-refresh across the main window and all open RemoteSessionAbility windows
 * without interrupting active connections.
 */
import { common } from '@kit.AbilityKit';
import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../common/AppTokens';
import { appUiAccentTextOnSurface, appUiButtonFill, appUiOnAccentText } from '../common/AppUiColorPolicy';
import { AppConfig, Palette, themePalette } from '../common/Theme';
import { HarmonyI18nBridge } from '../services/i18n/HarmonyI18nBridge';
import {
  I18N_STORAGE_DIRECTION_KEY,
  I18N_STORAGE_LOCALE_KEY,
  I18N_STORAGE_PREF_KEY,
  I18N_STORAGE_REVISION_KEY
} from '../services/i18n/I18nManifest.generated';
import { matchSystemLanguage } from '../services/i18n/I18nLocaleMatcher';
import { I18nService, t } from '../services/i18n/I18nService';
import { LANGUAGE_PREF_SYSTEM, LanguagePreference, LocaleDescriptor } from '../services/i18n/I18nTypes';
import { resolveHostAddBodyMaxHeight } from '../services/HostAddSheetLayoutPolicy';
import { AppSheetHeader } from './AppSheetHeader';
import { HostAddWindowHeight } from './hostadd/HostAddWindowHeight';
import { AppChoiceRow } from './ui/AppChoiceRow';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider } from './ui/AppGroup';

function localeBadgeText(locale: LocaleDescriptor): string {
  const lower: string = locale.code.toLowerCase();
  if (lower.startsWith('zh-hant') || lower === 'zh-tw' || lower === 'zh-hk') {
    return '繁';
  }
  if (lower.startsWith('zh')) {
    return '中';
  }
  if (lower.startsWith('ja')) {
    return '日';
  }
  if (lower.startsWith('ko')) {
    return '한';
  }
  const primary: string = locale.code.split('-')[0] ?? locale.code;
  return primary.slice(0, 2).toUpperCase();
}

function localeSubtitle(locale: LocaleDescriptor): string {
  if (locale.nativeName !== locale.englishName) {
    return locale.englishName;
  }
  if (locale.code === 'en-US') {
    return 'English (US)';
  }
  return locale.code;
}

@Component
export struct LanguageSettingsSheet {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRev: number = 0;
  @StorageProp(I18N_STORAGE_LOCALE_KEY) activeLocale: string = 'zh-CN';
  @StorageProp(I18N_STORAGE_PREF_KEY) currentPref: string = LANGUAGE_PREF_SYSTEM;
  @StorageProp(I18N_STORAGE_DIRECTION_KEY) appLayoutDirection: string = 'ltr';
  @State savedTick: number = 0;
  @State private windowHeightVp: number = 0;
  @State private headerHeightVp: number = 0;
  private readonly windowHeight: HostAddWindowHeight = new HostAddWindowHeight();
  onClose: () => void = (): void => {};

  aboutToAppear(): void {
    this.windowHeight.start(this.getUIContext(), (heightVp: number): void => { this.windowHeightVp = heightVp; });
  }

  aboutToDisappear(): void {
    this.windowHeight.stop();
  }

  /** At most 540, less in a short window so the list scrolls instead of running past the sheet. */
  private bodyMaxHeight(): number {
    return Math.min(540, resolveHostAddBodyMaxHeight(this.windowHeightVp, this.headerHeightVp + AppSpace.xl));
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private service(): I18nService {
    return I18nService.getInstance();
  }

  private systemMatchedName(_rev: number): string {
    const sysLang: string = this.service().systemLanguage();
    const matchedLocale: string = this.currentPref === LANGUAGE_PREF_SYSTEM
      ? this.activeLocale
      : matchSystemLanguage(sysLang);
    return this.service().descriptor(matchedLocale).nativeName;
  }

  private selectPreference(pref: LanguagePreference): void {
    if (pref === this.currentPref) {
      return;
    }
    const uiContext = this.getUIContext();
    const hostContext = uiContext.getHostContext() as common.Context | undefined;
    if (hostContext === undefined) {
      appToast(t('settings.language.save_failed_toast', undefined, '语言切换未保存，请重试', this.i18nRev),
        AppToastKind.ERROR);
      return;
    }
    const ok: boolean = HarmonyI18nBridge.setUserPreference(hostContext, pref);
    if (!ok) {
      appToast(t('settings.language.save_failed_toast', undefined, '语言切换未保存，请重试', this.i18nRev),
        AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
    const activeName: string = this.service().descriptor().nativeName;
    appToast(t('settings.language.applied_toast', [{ key: 'language', value: activeName }],
      '语言已切换为 {language}', this.i18nRev), AppToastKind.SUCCESS);
  }

  @Builder
  private localeBadge(locale: LocaleDescriptor, selected: boolean) {
    Stack() {
      Text(localeBadgeText(locale))
        .fontSize(AppType.footnote.size)
        .fontWeight(AppWeight.semibold)
        .fontFamily(AppConfig.fontFamily)
        .fontColor(selected ? appUiOnAccentText(this.accentColor) :
          appUiAccentTextOnSurface(this.accentColor, this.pal().text2))
        .maxLines(1)
    }
    .width(AppSize.controlSm + 4)
    .height(AppSize.controlSm + 4)
    .borderRadius((AppSize.controlSm + 4) / 2)
    .backgroundColor(selected ? appUiButtonFill(this.accentColor) : this.pal().primarySoft)
    .accessibilityLevel('no')
  }

  build() {
    Column() {
      Column() {
        AppSheetHeader({
          title: t('settings.language.sheet_title', undefined, '应用语言', this.i18nRev),
          subtitle: t('settings.language.sheet_subtitle', undefined,
            '立即应用于当前窗口与所有已打开的会话窗口，不会断开远程连接', this.i18nRev),
          savedTick: this.savedTick,
          horizontalPadding: AppSpace.sheetPadding,
          onClose: (): void => { this.onClose(); }
        })
      }
      .width('100%')
      .onAreaChange((_old: Area, area: Area): void => { this.headerHeightVp = Number(area.height); })

      Scroll() {
        Column({ space: AppSpace.sectionGap }) {
          AppGroup() {
            AppChoiceRow({
              icon: $r('sys.symbol.translate'),
              title: t('settings.language.follow_system_title', undefined, '跟随系统', this.i18nRev),
              detail: t('settings.language.follow_system_desc',
                [{ key: 'language', value: this.systemMatchedName(this.i18nRev) }],
                '当前匹配：{language}', this.i18nRev),
              selected: this.currentPref === LANGUAGE_PREF_SYSTEM,
              onTap: (): void => { this.selectPreference(LANGUAGE_PREF_SYSTEM); }
            })
          }

          AppGroup({
            title: t('settings.language.list_section', undefined, '选择语言', this.i18nRev),
            footer: t('settings.language.local_only_note', undefined,
              '语言偏好仅保存在本机，不会同步到其他设备；与 SSH 远端终端的地区语言（LANG）相互独立。', this.i18nRev)
          }) {
            ForEach(this.service().supportedLocales(), (locale: LocaleDescriptor, index: number): void => {
              if (index > 0) {
                AppGroupDivider({ pal: this.pal() })
              }
              AppChoiceRow({
                title: locale.nativeName,
                detail: localeSubtitle(locale),
                selected: this.currentPref === locale.code,
                customLeading: true,
                onTap: (): void => { this.selectPreference(locale.code); }
              }) {
                this.localeBadge(locale, this.currentPref === locale.code)
              }
            }, (locale: LocaleDescriptor): string =>
              locale.code + ':' + (this.currentPref === locale.code ? '1' : '0') + ':' + this.i18nRev.toString())
          }
        }
        .width('100%')
        .padding({
          left: AppSpace.sheetPadding,
          right: AppSpace.sheetPadding,
          top: AppSpace.xs,
          bottom: AppSpace.huge
        })
      }
      .width('100%')
      .constraintSize({ maxHeight: this.bodyMaxHeight() })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
      .align(Alignment.Top)
    }
    .width('100%')
    .height('auto')
    .backgroundColor(this.pal().sheetBg)
    .direction(this.appLayoutDirection === 'rtl' ? Direction.Rtl : Direction.Ltr)
  }
}
