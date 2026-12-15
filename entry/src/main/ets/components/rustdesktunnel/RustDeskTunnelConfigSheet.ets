import { ColorMetrics, LengthMetrics, display } from '@kit.ArkUI';
import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../common/AppTokens';
import { appUiButtonFill, appUiLayer } from '../../common/AppUiColorPolicy';
import { AppSheetHeader } from '../AppSheetHeader';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { AppBanner, AppBannerKind } from '../ui/AppBanner';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider, AppNote } from '../ui/AppGroup';
import { KeyVaultService } from '../../services/KeyVaultService';
import { SshKey } from '../../model/SshKey';
import { RustDeskTunnelSecretAccess } from '../../services/rustdesktunnel/RustDeskTunnelSecretAccess';
import {
  RUSTDESK_TUNNEL_GUIDE_LINES,
  RUSTDESK_TUNNEL_LOCAL_ONLY_NOTE,
  RustDeskTunnelFormCheck,
  RustDeskTunnelFormValues,
  checkRustDeskTunnelForm,
  rustDeskTunnelDefaultForm
} from '../../services/rustdesktunnel/RustDeskTunnelFormPolicy';
import { RustDeskTunnelSecretRow } from './RustDeskTunnelSecretRow';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

export interface RustDeskTunnelFormSubmit {
  values: RustDeskTunnelFormValues;
  check: RustDeskTunnelFormCheck;
}

/**
 * Step 2 of "SSH 连接" (plan 4.9): the device (read-only), the SSH login and, folded away, the target. "连接" starts the
 * three-step connect; "仅保存" keeps the host without connecting. Nothing is typed here that is not about SSH: the
 * RustDesk password is asked later, under its own title.
 */
@Component
export struct RustDeskTunnelConfigSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop theme: string = 'dark';
  @Prop accent: string = '#007DFF';
  @Prop deviceName: string = '';
  @Prop deviceId: string = '';
  @Prop secretAccess: string = 'ready';
  @Prop banner: string = '';
  @Prop editing: boolean = false;
  initialValues: RustDeskTunnelFormValues = rustDeskTunnelDefaultForm('');
  onConnect: (submit: RustDeskTunnelFormSubmit) => void = (_submit: RustDeskTunnelFormSubmit): void => {};
  onSave: (submit: RustDeskTunnelFormSubmit) => void = (_submit: RustDeskTunnelFormSubmit): void => {};
  onCancel: () => void = (): void => {};
  /** C4: a locked master password is unlocked from here; the page refreshes `secretAccess` afterwards. */
  onUnlock: () => void = (): void => {};
  /** Conflict or migration: leave for the encryption settings. */
  onOpenEncryptionSettings: () => void = (): void => {};
  @State label: string = '';
  @State username: string = '';
  @State authKind: string = 'password';
  @State sshKeyId: string = '';
  @State password: string = '';
  @State savePassword: boolean = false;
  @State targetHost: string = '';
  @State targetPort: string = '';
  @State advancedOpen: boolean = false;
  @State guideOpen: boolean = false;
  @State error: string = '';
  @State keys: SshKey[] = [];
  @State hoverKey: string = '';
  @State pressKey: string = '';
  /** How tall the form may grow before it scrolls: a share of the screen instead of one fixed 520vp. */
  @State scrollMaxHeight: number = 520;

  private pal(): Palette { return themePalette(this.theme, this.accent); }

  aboutToAppear(): void {
    const values: RustDeskTunnelFormValues = this.initialValues;
    this.label = values.label;
    this.username = values.username;
    this.authKind = values.authKind;
    this.sshKeyId = values.sshKeyId;
    this.password = '';
    this.savePassword = values.savePassword;
    this.targetHost = values.targetHost;
    this.targetPort = values.targetPort;
    try {
      const screenVp: number = this.getUIContext().px2vp(display.getDefaultDisplaySync().height);
      this.scrollMaxHeight = Math.max(280, Math.min(720, Math.round(screenVp * 0.62)));
    } catch (_error) {
      this.scrollMaxHeight = 520;
    }
    this.keys = KeyVaultService.getInstance().getAllSshKeys().filter((key: SshKey): boolean => key.privateKey.length > 0);
  }

  aboutToDisappear(): void {
    // Whatever was typed does not outlive the sheet.
    this.password = '';
  }

  private access(): RustDeskTunnelSecretAccess {
    if (this.secretAccess === 'ready' || this.secretAccess === 'locked' || this.secretAccess === 'not_configured' ||
      this.secretAccess === 'conflict') {
      return this.secretAccess;
    }
    return 'blocked';
  }

  private currentValues(): RustDeskTunnelFormValues {
    return {
      label: this.label, username: this.username, authKind: this.authKind === 'publickey' ? 'publickey' : 'password',
      sshKeyId: this.sshKeyId, password: this.password, savePassword: this.savePassword,
      targetHost: this.targetHost, targetPort: this.targetPort
    };
  }

  private submit(connect: boolean): void {
    const values: RustDeskTunnelFormValues = this.currentValues();
    const check: RustDeskTunnelFormCheck = checkRustDeskTunnelForm(values, this.deviceName, this.access());
    if (!check.ok) {
      this.error = check.message;
      if (check.field === 'target' || check.field === 'port') { this.advancedOpen = true; }
      return;
    }
    this.error = '';
    if (connect) { this.onConnect({ values: values, check: check }); } else { this.onSave({ values: values, check: check }); }
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accent)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  private isOpen(key: string): boolean { return key === 'advanced' ? this.advancedOpen : this.guideOpen; }

  private toggle(key: string): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
      if (key === 'advanced') { this.advancedOpen = !this.advancedOpen; } else { this.guideOpen = !this.guideOpen; }
    });
  }

  private keyTitle(key: SshKey): string {
    return key.label.length > 0 ? key.label : (key.comment.length > 0 ? key.comment : t('rustdesk.rustdesktunnelconfigsheet.ed89a7', undefined, 'SSH 密钥', this.i18nRevision));
  }

  /** A folded section's header: 44vp, a chevron that turns, hover, press and keyboard focus. */
  @Builder disclosureRow(key: string, title: string) {
    Row({ space: AppSpace.md }) {
      Text(title).fontSize(AppType.body.size).fontWeight(AppWeight.medium).fontColor(this.pal().text).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(AppSize.iconSm).fontColor([this.pal().text3])
        .rotate({ angle: this.isOpen(key) ? 180 : 0 })
        .animation(AppMotion.spring(AppMotion.springSnappy()))
        .accessibilityLevel('no')
    }
    .width('100%').height(AppSize.minTouchTarget).padding({ left: AppSpace.lg, right: AppSpace.lg })
    .borderRadius(AppRadius.md)
    .backgroundColor(this.pressKey === key ? appUiLayer(this.pal().surface, this.pal().pressedOverlay) :
      (this.hoverKey === key ? appUiLayer(this.pal().surface, this.pal().hoverOverlay) : this.pal().surface))
    .animation(AppMotion.ease(AppMotion.instant))
    .focusable(true).focusBox(this.focusRing())
    .accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilityText(title + (this.isOpen(key) ? t('rustdesk.shared.6d1b7f', undefined, '，已展开', this.i18nRevision) : t('rustdesk.shared.f62b97', undefined, '，已收起', this.i18nRevision)))
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverKey = key; } else if (this.hoverKey === key) { this.hoverKey = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressKey = key; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressKey = ''; }
    })
    .onClick((): void => { this.toggle(key); })
  }

  build() {
    Column() {
      AppSheetHeader({ title: this.editing ? t('rustdesk.rustdesktunnelconfigsheet.f4d77c', undefined, '编辑 SSH 连接', this.i18nRevision) : t('rustdesk.rustdesktunnelconfigsheet.384a41', undefined, 'SSH 连接', this.i18nRevision), horizontalPadding: 0,
        onClose: (): void => { this.onCancel(); } })
      Scroll() {
        Column({ space: AppSpace.lg }) {
          if (this.banner.length > 0) {
            AppBanner({ kind: AppBannerKind.WARNING, message: this.banner })
          }
          AppGroup({ title: t('rustdesk.shared.01f2c1', undefined, '设备', this.i18nRevision) }) {
            Column({ space: AppSpace.xxs }) {
              Text(this.deviceName).fontSize(AppType.callout.size).fontWeight(AppWeight.medium)
                .fontColor(this.pal().text).width('100%')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text('ID ' + this.deviceId).fontSize(AppType.caption.size).fontColor(this.pal().text3).width('100%')
            }.padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.lg, bottom: AppSpace.lg }).width('100%')
            .accessibilityGroup(true)
          }
          AppFormField({ label: t('rustdesk.rustdesktunnelconfigsheet.7bf1fe', undefined, 'SSH 用户名', this.i18nRevision), value: this.username, placeholder: t('rustdesk.rustdesktunnelconfigsheet.32945d', undefined, '必填', this.i18nRevision),
            onChange: (value: string): void => { this.username = value; } })
          Column({ space: AppSpace.sm }) {
            Text(t('rustdesk.rustdesktunnelconfigsheet.e9492d', undefined, '认证方式', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
              .width('100%').accessibilityLevel('no')
            SlidingSegment({
              labels: [t('rustdesk.rustdesktunnelconfigsheet.c839a8', undefined, '密码', this.i18nRevision), t('rustdesk.rustdesktunnelconfigsheet.6ce99c', undefined, '选择密钥', this.i18nRevision)], selected: this.authKind === 'publickey' ? 1 : 0,
              tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('rustdesk.rustdesktunnelconfigsheet.e9492d', undefined, '认证方式', this.i18nRevision),
              onSelect: (index: number): void => { this.authKind = index === 1 ? 'publickey' : 'password'; }
            })
          }.width('100%')
          // Password and key fields swap in place with a fade.
          Stack({ alignContent: Alignment.Top }) {
            if (this.authKind === 'password') {
              Column({ space: AppSpace.lg }) {
                AppFormField({ label: t('rustdesk.rustdesktunnelconfigsheet.0c953d', undefined, 'SSH 密码', this.i18nRevision), value: this.password, secure: true,
                  placeholder: t('rustdesk.rustdesktunnelconfigsheet.cf84a4', undefined, 'SSH 密码（可留空，连接时再输入）', this.i18nRevision),
                  onChange: (value: string): void => { this.password = value; } })
                RustDeskTunnelSecretRow({
                  theme: this.theme, accent: this.accent, secretAccess: this.secretAccess, savePassword: this.savePassword,
                  onSavePasswordChange: (checked: boolean): void => { this.savePassword = checked; },
                  onUnlock: (): void => { this.onUnlock(); },
                  onOpenEncryptionSettings: (): void => { this.onOpenEncryptionSettings(); }
                })
              }.width('100%').transition(AppMotion.fadeTransition())
            } else if (this.keys.length === 0) {
              Column() {
                AppNote({ pal: this.pal(), text: t('rustdesk.rustdesktunnelconfigsheet.44990a', undefined, '密钥保险库里还没有密钥，请先在「密钥」页面添加', this.i18nRevision) })
              }.width('100%').transition(AppMotion.fadeTransition())
            } else {
              Column() {
                AppGroup() {
                  ForEach(this.keys, (key: SshKey, index: number): void => {
                    if (index > 0) { AppGroupDivider({ pal: this.pal() }) }
                    AppChoiceRow({ title: this.keyTitle(key), selected: this.sshKeyId === key.id,
                      onTap: (): void => { this.sshKeyId = key.id; } })
                  }, (key: SshKey): string => key.id + (this.sshKeyId === key.id ? ':on' : ''))
                }
              }.width('100%').transition(AppMotion.fadeTransition())
            }
          }.width('100%')
          this.disclosureRow('advanced', t('rustdesk.rustdesktunnelconfigsheet.c009d0', undefined, '高级', this.i18nRevision))
          if (this.advancedOpen) {
            Column({ space: AppSpace.lg }) {
              AppFormField({ label: t('rustdesk.rustdesktunnelconfigsheet.5bacd4', undefined, '目标主机（在被控端一侧解析，默认 127.0.0.1）', this.i18nRevision), value: this.targetHost,
                placeholder: '127.0.0.1', onChange: (value: string): void => { this.targetHost = value; } })
              AppFormField({ label: t('rustdesk.shared.6cbb73', undefined, '端口', this.i18nRevision), value: this.targetPort, placeholder: '22', inputType: InputType.Number,
                onChange: (value: string): void => { this.targetPort = value; } })
            }.width('100%').transition(AppMotion.fadeTransition())
          }
          this.disclosureRow('guide', t('rustdesk.rustdesktunnelconfigsheet.8bd89c', undefined, '如何开启被控端的 SSH', this.i18nRevision))
          if (this.guideOpen) {
            Column({ space: AppSpace.xs }) {
              ForEach(RUSTDESK_TUNNEL_GUIDE_LINES, (line: string): void => {
                Text(line).fontSize(AppType.caption.size).lineHeight(AppType.footnote.lineHeight)
                  .fontColor(this.pal().text2).width('100%')
              }, (line: string): string => line)
            }.width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs }).transition(AppMotion.fadeTransition())
          }
          if (this.error.length > 0) {
            AppBanner({ kind: AppBannerKind.ERROR, message: this.error }).transition(AppMotion.fadeTransition())
          }
          Text(tr(RUSTDESK_TUNNEL_LOCAL_ONLY_NOTE, this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text3).width('100%')
        }.width('100%').padding({ bottom: AppSpace.md })
      }.width('100%').constraintSize({ maxHeight: this.scrollMaxHeight }).scrollBar(BarState.Auto)
      .align(Alignment.Top)
      Row({ space: AppSpace.md }) {
        AppButton({ label: t('rustdesk.shared.4d0b46', undefined, '取消', this.i18nRevision), kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.LG, stretch: true,
          onTap: (): void => { this.onCancel(); } }).layoutWeight(1)
        AppButton({ label: t('rustdesk.shared.7f4d92', undefined, '仅保存', this.i18nRevision), kind: this.editing ? AppButtonKind.PRIMARY : AppButtonKind.TONAL,
          buttonSize: AppButtonSize.LG, stretch: true, onTap: (): void => { this.submit(false); } }).layoutWeight(1)
        if (!this.editing) {
          AppButton({ label: t('rustdesk.rustdesktunnelconfigsheet.7328de', undefined, '连接', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
            onTap: (): void => { this.submit(true); } }).layoutWeight(1)
        }
      }.width('100%').padding({ top: AppSpace.lg })
    }
    .padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.sheetPadding })
    .width('100%')
    .backgroundColor(this.pal().sheetBg)
  }
}
