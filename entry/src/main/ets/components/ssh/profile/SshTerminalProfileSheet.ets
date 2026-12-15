import { LengthMetrics } from '@kit.ArkUI';
import { appUiAccentInk, appUiButtonFill } from '../../../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { AppSettingsSwitchRow } from '../../AppSettingsSwitchRow';
import { SlidingSegment } from '../../SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../../ui/AppButton';
import { AppChip } from '../../ui/AppChip';
import { AppFormField } from '../../ui/AppFormField';
import { AppGroup, AppGroupDivider } from '../../ui/AppGroup';
import { AppIconButton, AppIconTone } from '../../ui/AppIconButton';
import { SshSheetEmpty, SshSheetHeader } from '../SshSheetParts';
import {
  cloneSshTerminalProfile,
  emptySshTerminalProfileSettings,
  SSH_TERMINAL_PROFILE_LEGACY_ID,
  SshTerminalCursorStyle,
  SshTerminalFontFamily,
  SshTerminalProfileSettingsV1,
  SshTerminalProfileV1,
  SshTerminalResolvedProfile
} from '../../../services/ssh/profile/SshTerminalProfilePolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

const PROFILE_FOREGROUNDS: string[] = ['#E4E8EE', '#33FF33', '#7DD3FC', '#FACC15', '#F9A8D4', '#1F2328'];
const PROFILE_BACKGROUNDS: string[] = ['#12161F', '#0D0D0D', '#111827', '#1E1E2E', '#FFFFFF', '#FDF6E3'];
const PROFILE_FONT_FAMILIES: SshTerminalFontFamily[] =
  ['monospace', 'HarmonyOS Sans SC', 'Menlo', 'JetBrains Mono'];
const PROFILE_CURSOR_STYLES: SshTerminalCursorStyle[] = ['block', 'bar', 'underline'];
const PROFILE_SCROLLBACKS: number[] = [5000, 10000, 30000, 100000];
type ProfileScope = 'global' | 'host' | 'session';
const PROFILE_SCOPES: ProfileScope[] = ['global', 'host', 'session'];

/** Object arguments, so ArkUI passes them by reference and the rows follow the draft. */
interface SwatchRowArgs {
  colors: string[];
  selected: string;
  label: string;
  choose: (color: string) => void;
}

interface StepperRowArgs {
  label: string;
  value: string;
  down: () => void;
  up: () => void;
}

@Component
export struct SshTerminalProfileSheet {
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** The sheet sizes to its content and only the body scrolls past this height. */
  @Prop maxBodyHeightVp: number = 600;
  @Prop profiles: SshTerminalProfileV1[] = [];
  @Prop resolvedProfile: SshTerminalResolvedProfile;
  @Prop globalProfileId: string = '';
  @Prop hostProfileId: string = '';
  @Prop sessionProfileId: string = '';
  @Prop hostLabel: string = '';
  @StorageProp('sshTerminalForegroundColor') settingsForeground: string = PROFILE_FOREGROUNDS[0];
  @Prop promptAtBottom: boolean = false;
  onPromptAtBottom: (value: boolean) => void = (_value: boolean): void => {};
  onClose: () => void = (): void => {};
  onSaveProfile: (profile: SshTerminalProfileV1) => void =
    (_profile: SshTerminalProfileV1): void => {};
  onRemoveProfile: (profileId: string) => void = (_profileId: string): void => {};
  onSetGlobalProfile: (profileId: string) => void = (_profileId: string): void => {};
  onSetHostProfile: (profileId: string) => void = (_profileId: string): void => {};
  onSetSessionProfile: (profileId: string) => void = (_profileId: string): void => {};

  @State editing: boolean = false;
  @State draftId: string = '';
  @State draftName: string = '';
  @State draftForeground: string = PROFILE_FOREGROUNDS[0];
  @State draftBackground: string = PROFILE_BACKGROUNDS[0];
  @State draftFontFamily: SshTerminalFontFamily = 'monospace';
  @State draftFontSize: number = 18;
  @State draftLineSpacing: number = 1.12;
  @State draftCursorStyle: SshTerminalCursorStyle = 'bar';
  @State draftCursorBlink: boolean = true;
  @State draftScrollback: number = 10000;
  @State draftCopyOnSelect: boolean = false;
  @State draftMouseReporting: boolean = true;
  @State draftRightClickPaste: boolean = false;
  @State draftLinkHandling: boolean = true;
  @State private removeConfirmId: string = '';
  @State private creating: boolean = false;
  private retainedDraftSettings: SshTerminalProfileSettingsV1 =
    emptySshTerminalProfileSettings();

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  private scopeTitle(scope: ProfileScope): string {
    if (scope === 'global') { return t('ssh.sshterminalprofilesheet.a5644f', undefined, '所有主机', this.i18nRevision); }
    return scope === 'host' ? t('ssh.sshterminalprofilesheet.c030b2', undefined, '这台主机', this.i18nRevision) :
      t('ssh.sshterminalprofilesheet.7df96f', undefined, '本次会话', this.i18nRevision);
  }

  private scopeProfileId(scope: ProfileScope): string {
    if (scope === 'global') { return this.globalProfileId; }
    return scope === 'host' ? this.hostProfileId : this.sessionProfileId;
  }

  private setScopeProfile(scope: ProfileScope, profileId: string): void {
    if (scope === 'global') { this.onSetGlobalProfile(profileId); }
    else if (scope === 'host') { this.onSetHostProfile(profileId); }
    else { this.onSetSessionProfile(profileId); }
  }

  private inheritLabel(scope: ProfileScope): string {
    if (scope === 'global') { return t('ssh.sshterminalprofilesheet.4bc963', undefined, '默认外观', this.i18nRevision); }
    return scope === 'host' ? t('ssh.ui.profile_follow_global', undefined, '跟随所有主机', this.i18nRevision) :
      t('ssh.ui.profile_follow_host', undefined, '跟随这台主机', this.i18nRevision);
  }

  private scopeValue(scope: ProfileScope): string {
    const id: string = this.scopeProfileId(scope);
    const profile: SshTerminalProfileV1 | undefined =
      this.profiles.find((item: SshTerminalProfileV1): boolean => item.id === id);
    return profile === undefined ? this.inheritLabel(scope) : this.profileName(profile);
  }

  /** The one made from the appearance in 设置 carries that name, whatever it was called when it was made. */
  private profileName(profile: SshTerminalProfileV1): string {
    return profile.id === SSH_TERMINAL_PROFILE_LEGACY_ID ?
      t('ssh.ui.profile_settings', undefined, '设置里的终端外观', this.i18nRevision) : profile.name;
  }

  private cursorLabel(style: SshTerminalCursorStyle): string {
    if (style === 'block') { return t('ssh.ui.cursor_block', undefined, '方块', this.i18nRevision); }
    return style === 'bar' ? t('ssh.ui.cursor_bar', undefined, '竖线', this.i18nRevision) :
      t('ssh.ui.cursor_underline', undefined, '下划线', this.i18nRevision);
  }

  private fontLabel(family: SshTerminalFontFamily): string {
    return family === 'monospace' ? t('ssh.ui.font_system', undefined, '系统等宽', this.i18nRevision) : family;
  }

  private fontPreview(family: SshTerminalFontFamily): string { return family === 'monospace' ? 'monospace' : family; }


  private beginCreate(): void {
    this.draftId = 'profile-' + Date.now().toString();
    this.draftName = t('ssh.sshterminalprofilesheet.375aa7', undefined, '新终端配置', this.i18nRevision);
    this.draftForeground = this.resolvedProfile.foregroundColor;
    this.draftBackground = this.resolvedProfile.backgroundColor;
    this.draftFontFamily = this.resolvedProfile.fontFamily;
    this.draftFontSize = this.resolvedProfile.fontSize;
    this.draftLineSpacing = this.resolvedProfile.lineSpacing;
    this.draftCursorStyle = this.resolvedProfile.cursorStyle;
    this.draftCursorBlink = this.resolvedProfile.cursorBlink;
    this.draftScrollback = this.resolvedProfile.scrollback;
    this.draftCopyOnSelect = this.resolvedProfile.copyOnSelect;
    this.draftMouseReporting = this.resolvedProfile.mouseReporting;
    this.draftRightClickPaste = this.resolvedProfile.rightClickPaste;
    this.draftLinkHandling = this.resolvedProfile.linkHandling;
    this.creating = true;
    this.retainedDraftSettings = emptySshTerminalProfileSettings();
    this.editing = true;
  }

  private beginEdit(profile: SshTerminalProfileV1): void {
    const copied: SshTerminalProfileV1 = cloneSshTerminalProfile(profile);
    this.draftId = copied.id;
    this.draftName = copied.name;
    this.draftForeground = copied.settings.foregroundColor ?? this.resolvedProfile.foregroundColor;
    this.draftBackground = copied.settings.backgroundColor ?? this.resolvedProfile.backgroundColor;
    this.draftFontFamily = copied.settings.fontFamily ?? this.resolvedProfile.fontFamily;
    this.draftFontSize = copied.settings.fontSize ?? this.resolvedProfile.fontSize;
    this.draftLineSpacing = copied.settings.lineSpacing ?? this.resolvedProfile.lineSpacing;
    this.draftCursorStyle = copied.settings.cursorStyle ?? this.resolvedProfile.cursorStyle;
    this.draftCursorBlink = copied.settings.cursorBlink ?? this.resolvedProfile.cursorBlink;
    this.draftScrollback = copied.settings.scrollback ?? this.resolvedProfile.scrollback;
    this.draftCopyOnSelect = copied.settings.copyOnSelect ?? this.resolvedProfile.copyOnSelect;
    this.draftMouseReporting = copied.settings.mouseReporting ?? this.resolvedProfile.mouseReporting;
    this.draftRightClickPaste = copied.settings.rightClickPaste ?? this.resolvedProfile.rightClickPaste;
    this.draftLinkHandling = copied.settings.linkHandling ?? this.resolvedProfile.linkHandling;
    this.creating = false;
    this.removeConfirmId = '';
    this.retainedDraftSettings = copied.settings;
    this.editing = true;
  }

  private saveDraft(): void {
    const name: string = this.draftName.trim();
    if (name.length === 0) { return; }
    const settings: SshTerminalProfileSettingsV1 = {
      foregroundColor: this.draftForeground,
      backgroundColor: this.draftBackground,
      palette: this.retainedDraftSettings.palette,
      fontFamily: this.draftFontFamily,
      fontSize: this.draftFontSize,
      lineSpacing: this.draftLineSpacing,
      fontWeight: this.retainedDraftSettings.fontWeight,
      cursorStyle: this.draftCursorStyle,
      cursorBlink: this.draftCursorBlink,
      scrollback: this.draftScrollback,
      bellStyle: this.retainedDraftSettings.bellStyle,
      linkHandling: this.draftLinkHandling,
      copyOnSelect: this.draftCopyOnSelect,
      rightClickPaste: this.draftRightClickPaste,
      bracketedPaste: this.retainedDraftSettings.bracketedPaste,
      mouseReporting: this.draftMouseReporting,
      accessoryKeys: this.retainedDraftSettings.accessoryKeys,
      accessoryDensity: this.retainedDraftSettings.accessoryDensity,
      captureGlobalShortcuts: this.retainedDraftSettings.captureGlobalShortcuts
    };
    this.onSaveProfile({
      schemaVersion: 1,
      id: this.draftId,
      name,
      settings,
      updatedAtMs: Date.now()
    });
    this.editing = false;
  }

  private scopeMenu(scope: ProfileScope): MenuElement[] {
    const items: MenuElement[] = [{ value: this.inheritLabel(scope), action: (): void => { this.setScopeProfile(scope, ''); } }];
    this.profiles.forEach((profile: SshTerminalProfileV1): void => {
      items.push({ value: this.profileName(profile), action: (): void => { this.setScopeProfile(scope, profile.id); } });
    });
    return items;
  }

  @Builder
  private ScopeRows() {
    ForEach(PROFILE_SCOPES, (scope: ProfileScope, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      Row({ space: AppSpace.md }) {
        Text(this.scopeTitle(scope)).fontSize(AppType.body.size).fontColor(this.pal().text).layoutWeight(1)
        Text(this.scopeValue(scope)).fontSize(AppType.body.size).fontColor(this.pal().text2)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '60%' })
        SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconXs).fontColor([this.pal().text3])
          .accessibilityLevel('no')
      }
      .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.xl })
      .bindMenu(this.scopeMenu(scope), { placement: Placement.BottomRight })
      .focusable(true)
      .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
      .accessibilityText(this.scopeTitle(scope) + ' ' + this.scopeValue(scope))
    }, (scope: ProfileScope): string => scope + ':' + this.scopeValue(scope) + this.profiles.length.toString())
  }

  @Builder
  private Sample(foreground: string, background: string, family: string, side: number) {
    Text('Aa').fontSize(AppType.callout.size).fontFamily(family).fontColor(foreground)
      .width(side).height(side).textAlign(TextAlign.Center).borderRadius(AppRadius.md).backgroundColor(background)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder }).accessibilityLevel('no')
  }

  @Builder
  private ProfileRows() {
    ForEach(this.profiles, (profile: SshTerminalProfileV1, index: number): void => {
      if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
      Row({ space: AppSpace.md }) {
        this.Sample(profile.id === SSH_TERMINAL_PROFILE_LEGACY_ID ? this.settingsForeground :
          profile.settings.foregroundColor ?? PROFILE_FOREGROUNDS[0],
          profile.settings.backgroundColor ?? PROFILE_BACKGROUNDS[0],
          this.fontPreview(profile.settings.fontFamily ?? 'monospace'), 44)
        Column({ space: AppSpace.xxs }) {
          Text(this.profileName(profile)).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text((profile.settings.fontFamily === null ?
            t('ssh.sshterminalprofilesheet.20011d', undefined, '默认字体', this.i18nRevision) :
            this.fontLabel(profile.settings.fontFamily)) + ' · ' +
            (profile.settings.fontSize?.toString() ??
              t('ssh.sshterminalprofilesheet.08a161', undefined, '默认字号', this.i18nRevision)))
            .fontSize(AppType.caption.size).fontColor(this.pal().text2)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.removeConfirmId === profile.id) {
          AppButton({ label: t('ssh.ui.profile_remove_confirm', undefined, '确认删除', this.i18nRevision),
            kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
            onTap: (): void => { this.removeConfirmId = ''; this.onRemoveProfile(profile.id); } })
          AppButton({ label: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision),
            kind: AppButtonKind.TEXT, buttonSize: AppButtonSize.SM, onTap: (): void => { this.removeConfirmId = ''; } })
        } else {
          AppIconButton({ symbol: $r('sys.symbol.square_and_pencil'),
            label: t('ssh.sshforwardingsheet.a7f814', undefined, '编辑', this.i18nRevision) + ' ' + profile.name,
            onTap: (): void => { this.beginEdit(profile); } })
          AppIconButton({ symbol: $r('sys.symbol.trash'),
            label: t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision) + ' ' + profile.name,
            onTap: (): void => { this.removeConfirmId = profile.id; } })
        }
      }
      .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.lg, right: AppSpace.sm, top: AppSpace.sm, bottom: AppSpace.sm })
    }, (profile: SshTerminalProfileV1): string => profile.id + ':' + profile.updatedAtMs.toString())
    if (this.profiles.length === 0) {
      SshSheetEmpty({ symbol: $r('sys.symbol.paintpalette'),
        message: t('ssh.ui.profile_empty', undefined, '还没有终端配置', this.i18nRevision) })
    }
  }

  @Builder
  private Swatches(args: SwatchRowArgs) {
    Column({ space: AppSpace.md }) {
      Text(args.label).fontSize(AppType.body.size).fontColor(this.pal().text).width('100%')
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(AppSpace.lg), cross: LengthMetrics.vp(AppSpace.md) } }) {
        ForEach(args.colors, (color: string): void => {
          Stack() {
            Circle().width(AppSize.controlSm).height(AppSize.controlSm).fill(color)
              .stroke(this.pal().hairline).strokeWidth(AppStroke.thin)
          }
          .width(AppSize.minTouchTarget).height(AppSize.minTouchTarget).borderRadius(AppRadius.full)
          .border({ width: AppStroke.focus, color: args.selected === color ? appUiAccentInk(appUiButtonFill(this.accentColor), this.pal().text) : 'rgba(0,0,0,0)' })
          .animation(AppMotion.ease(AppMotion.instant))
          .accessibilityRole(AccessibilityRoleType.RADIO).accessibilityChecked(args.selected === color)
          .accessibilityText(args.label + ' ' + color)
          .onClick((): void => { args.choose(color); })
        }, (color: string): string => color + (args.selected === color ? '1' : '0'))
      }.width('100%')
    }.width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.md })
  }

  @Builder
  private Stepper(args: StepperRowArgs) {
    Row({ space: AppSpace.sm }) {
      Text(args.label).fontSize(AppType.body.size).fontColor(this.pal().text).layoutWeight(1)
      AppIconButton({ symbol: $r('sys.symbol.minus'), tone: AppIconTone.SURFACE,
        label: args.label + t('ssh.ui.decrease', undefined, '减小', this.i18nRevision), onTap: (): void => { args.down(); } })
      Text(args.value).fontSize(AppType.body.size).fontColor(this.pal().text).fontFeature('"tnum" on')
        .constraintSize({ minWidth: 44 }).textAlign(TextAlign.Center)
      AppIconButton({ symbol: $r('sys.symbol.plus'), tone: AppIconTone.SURFACE,
        label: args.label + t('ssh.ui.increase', undefined, '增大', this.i18nRevision), onTap: (): void => { args.up(); } })
    }
    .width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.xl, right: AppSpace.lg })
  }

  @Builder
  private ColorRows() {
    this.Swatches({ colors: PROFILE_FOREGROUNDS, selected: this.draftForeground,
      label: t('ssh.sshterminalprofilesheet.fabf23', undefined, '文字颜色', this.i18nRevision),
      choose: (color: string): void => { this.draftForeground = color; } })
    AppGroupDivider({ pal: this.pal() })
    this.Swatches({ colors: PROFILE_BACKGROUNDS, selected: this.draftBackground,
      label: t('ssh.sshterminalprofilesheet.498e30', undefined, '背景颜色', this.i18nRevision),
      choose: (color: string): void => { this.draftBackground = color; } })
  }

  @Builder
  private FontRows() {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(AppSpace.md), cross: LengthMetrics.vp(AppSpace.md) } }) {
      ForEach(PROFILE_FONT_FAMILIES, (family: SshTerminalFontFamily): void => {
        AppChip({ label: this.fontLabel(family), selected: this.draftFontFamily === family,
          onTap: (): void => { this.draftFontFamily = family; } })
      }, (family: SshTerminalFontFamily): string => family)
    }.width('100%').padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg })
    AppGroupDivider({ pal: this.pal() })
    this.Stepper({ label: t('ssh.ui.font_size', undefined, '字号', this.i18nRevision),
      value: this.draftFontSize.toString(),
      down: (): void => { this.draftFontSize = Math.max(12, this.draftFontSize - 1); },
      up: (): void => { this.draftFontSize = Math.min(32, this.draftFontSize + 1); } })
    AppGroupDivider({ pal: this.pal() })
    this.Stepper({ label: t('ssh.ui.line_spacing', undefined, '行距', this.i18nRevision),
      value: this.draftLineSpacing.toFixed(2),
      down: (): void => { this.draftLineSpacing = Math.max(1, Math.round((this.draftLineSpacing - 0.04) * 100) / 100); },
      up: (): void => { this.draftLineSpacing = Math.min(1.6, Math.round((this.draftLineSpacing + 0.04) * 100) / 100); } })
  }

  @Builder
  private CursorRows() {
    Column() {
      SlidingSegment({
        labels: PROFILE_CURSOR_STYLES.map((style: SshTerminalCursorStyle): string => this.cursorLabel(style)),
        selected: PROFILE_CURSOR_STYLES.indexOf(this.draftCursorStyle),
        a11yPrefix: t('ssh.sshterminalprofilesheet.f82508', undefined, '光标', this.i18nRevision),
        onSelect: (index: number): void => { this.draftCursorStyle = PROFILE_CURSOR_STYLES[index]; }
      })
    }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.lg, bottom: AppSpace.md })
    AppSettingsSwitchRow({ title: t('ssh.sshterminalprofilesheet.2ce373', undefined, '闪烁', this.i18nRevision),
      isOn: this.draftCursorBlink, onChange: (value: boolean): void => { this.draftCursorBlink = value; } })
  }

  @Builder
  private BehaviorRows() {
    AppSettingsSwitchRow({ title: t('ssh.sshterminalprofilesheet.16d89c', undefined, '选中即复制', this.i18nRevision),
      isOn: this.draftCopyOnSelect, onChange: (value: boolean): void => { this.draftCopyOnSelect = value; } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.ui.link_handling', undefined, '打开链接', this.i18nRevision),
      detail: t('ssh.ui.link_handling_detail', undefined, '按住 Ctrl 点输出里的网址', this.i18nRevision),
      isOn: this.draftLinkHandling, onChange: (value: boolean): void => { this.draftLinkHandling = value; } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.ui.mouse_reporting', undefined, '鼠标交给终端程序', this.i18nRevision),
      detail: t('ssh.ui.mouse_reporting_detail', undefined, '关闭后 vim、htop 等收不到鼠标，鼠标只用来选择文字', this.i18nRevision),
      isOn: this.draftMouseReporting, onChange: (value: boolean): void => { this.draftMouseReporting = value; } })
    AppGroupDivider({ pal: this.pal() })
    AppSettingsSwitchRow({ title: t('ssh.ui.right_click_paste', undefined, '右键直接复制或粘贴', this.i18nRevision),
      detail: t('ssh.ui.right_click_paste_detail', undefined, '有选中文字时复制，没有时粘贴；关闭则右键打开菜单', this.i18nRevision),
      isOn: this.draftRightClickPaste, onChange: (value: boolean): void => { this.draftRightClickPaste = value; } })
  }

  @Builder
  private Editor() {
    Column({ space: AppSpace.xl }) {
      Column({ space: AppSpace.xs }) {
        Text('user@host:~$ ls -la').fontSize(this.draftFontSize).lineHeight(this.draftFontSize * 1.2 * this.draftLineSpacing)
          .fontFamily(this.fontPreview(this.draftFontFamily)).fontColor(this.draftForeground).maxLines(1)
        Text('drwxr-xr-x  文档 0O1lI').fontSize(this.draftFontSize).lineHeight(this.draftFontSize * 1.2 * this.draftLineSpacing)
          .fontFamily(this.fontPreview(this.draftFontFamily)).fontColor(this.draftForeground).maxLines(1)
      }
      .alignItems(HorizontalAlign.Start).width('100%').padding(AppSpace.xl).clip(true)
      .borderRadius(AppRadius.xl).backgroundColor(this.draftBackground)
      .border({ width: AppStroke.hairline, color: this.pal().cardBorder })
      .accessibilityLevel('no')

      AppFormField({ label: t('ssh.sshterminalprofilesheet.208b4c', undefined, '名称', this.i18nRevision),
        value: this.draftName, maxLength: 64,
        onChange: (value: string): void => { this.draftName = value.slice(0, 64); } })
      AppGroup({ title: t('ssh.ui.profile_colors', undefined, '颜色', this.i18nRevision) }) { this.ColorRows() }
      AppGroup({ title: t('ssh.sshterminalprofilesheet.b50d4d', undefined, '字体', this.i18nRevision) }) { this.FontRows() }
      AppGroup({ title: t('ssh.sshterminalprofilesheet.f82508', undefined, '光标', this.i18nRevision) }) { this.CursorRows() }
      Column({ space: AppSpace.md }) {
        Text(t('ssh.sshterminalprofilesheet.32e8c0', undefined, '保留的输出行数', this.i18nRevision))
          .fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2).width('100%')
          .padding({ left: AppSpace.xs })
        SlidingSegment({
          labels: PROFILE_SCROLLBACKS.map((count: number): string => count.toLocaleString()),
          selected: PROFILE_SCROLLBACKS.indexOf(this.draftScrollback),
          a11yPrefix: t('ssh.sshterminalprofilesheet.32e8c0', undefined, '保留的输出行数', this.i18nRevision),
          onSelect: (index: number): void => { this.draftScrollback = PROFILE_SCROLLBACKS[index]; }
        })
      }.width('100%')
      AppGroup({ title: t('ssh.ui.profile_behavior', undefined, '行为', this.i18nRevision) }) { this.BehaviorRows() }
      Row({ space: AppSpace.lg }) {
        AppButton({ label: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision),
          kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.editing = false; } }).layoutWeight(1)
        AppButton({ label: t('ssh.sshaddflow.fadf24', undefined, '保存', this.i18nRevision),
          buttonSize: AppButtonSize.LG, stretch: true, isEnabled: this.draftName.trim().length > 0,
          onTap: (): void => { this.saveDraft(); } }).layoutWeight(1)
      }.width('100%')
    }.width('100%')
  }

  @Builder
  private HeaderActions() {
    if (!this.editing) {
      AppButton({ label: t('ssh.sshforwardingsheet.0cda8d', undefined, '新建', this.i18nRevision), kind: AppButtonKind.SECONDARY,
        buttonSize: AppButtonSize.SM, symbol: $r('sys.symbol.plus'), onTap: (): void => { this.beginCreate(); } })
    }
  }

  private title(): string {
    if (!this.editing) { return t('ssh.sshterminalprofilesheet.49f7ad', undefined, '终端配置', this.i18nRevision); }
    return this.creating ? t('ssh.sshterminalprofilesheet.445c30', undefined, '新建终端配置', this.i18nRevision) :
      t('ssh.sshterminalprofilesheet.d6389f', undefined, '编辑终端配置', this.i18nRevision);
  }

  build() {
    Column({ space: AppSpace.lg }) {
      SshSheetHeader({
        title: this.title(),
        subtitle: this.editing ? '' : (this.hostLabel.length > 0 ? this.hostLabel :
          t('ssh.sshproductivitysheet.5f9f9d', undefined, '当前 SSH 会话', this.i18nRevision)),
        trailing: (): void => { this.HeaderActions() },
        onClose: (): void => { this.onClose(); }
      })
      Scroll() {
        Column({ space: AppSpace.xl }) {
          if (this.editing) {
            this.Editor()
          } else {
            AppGroup({ title: t('ssh.ui.profile_in_use', undefined, '正在使用', this.i18nRevision),
              footer: t('ssh.sshterminalprofilesheet.dad0ba', undefined,
                '范围越小越优先：本次会话、这台主机、所有主机', this.i18nRevision) }) { this.ScopeRows() }
            Column({ space: AppSpace.md }) {
              Text(t('ssh.ui.prompt_place', undefined, '提示行位置', this.i18nRevision)).fontSize(AppType.footnote.size)
                .fontWeight(AppWeight.medium).fontColor(this.pal().text2).width('100%').padding({ left: AppSpace.xs })
              SlidingSegment({
                labels: [t('ssh.ui.prompt_top', undefined, '从顶部开始', this.i18nRevision),
                  t('ssh.ui.prompt_bottom', undefined, '贴近键盘', this.i18nRevision)],
                selected: this.promptAtBottom ? 1 : 0, itemHeight: 38, radius: 19,
                a11yPrefix: t('ssh.ui.prompt_place', undefined, '提示行位置', this.i18nRevision),
                onSelect: (index: number): void => { this.onPromptAtBottom(index === 1); }
              })
            }.width('100%')
            AppGroup({ title: t('ssh.ui.profile_all', undefined, '全部配置', this.i18nRevision) }) { this.ProfileRows() }
          }
        }.width('100%').padding({ bottom: AppSpace.xxl })
      }
      .width('100%').constraintSize({ maxHeight: Math.max(160, this.maxBodyHeightVp) }).align(Alignment.Top)
      .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring, { alwaysEnabled: false })
    }
    .width('100%')
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, top: AppSpace.md })
  }
}
