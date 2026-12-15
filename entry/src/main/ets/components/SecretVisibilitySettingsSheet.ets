import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppButton, AppButtonKind } from './ui/AppButton';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { AppToastKind, appToast } from './ui/AppFeedback';
import { AppRadius, AppSize, AppSpace, AppType } from '../common/AppTokens';
import { Palette, themePalette } from '../common/Theme';
import {
  EditableSecretKind,
  SecretPresentationPolicy,
  SecretPresentationStore,
  allHiddenSecretPresentationPolicy,
  defaultSecretPresentationPolicy,
  parseSecretPresentationPolicy,
  secretPresentationHidden,
  serializeSecretPresentationPolicy,
  withSecretPresentationHidden
} from '../services/SecretPresentationPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct SecretVisibilitySettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialPolicyJson: string = '';
  onClose: () => void = (): void => {};
  onSave: (policy: SecretPresentationPolicy) => boolean =
    (_policy: SecretPresentationPolicy): boolean => false;

  @State policyJson: string = '';
  @State savedTick: number = 0;
  /** Bumped when a save fails, so the tapped switch goes back to the saved value. */
  @State saveRevision: number = 0;
  private readonly store: SecretPresentationStore = SecretPresentationStore.getInstance();
  private storeUnsubscribe: (() => void) | null = null;

  aboutToAppear(): void {
    this.policyJson = this.store.getJson();
    if (this.storeUnsubscribe === null) {
      this.storeUnsubscribe = this.store.onChange((): void => {
        this.policyJson = this.store.getJson();
      });
    }
  }

  aboutToDisappear(): void {
    if (this.storeUnsubscribe !== null) {
      this.storeUnsubscribe();
      this.storeUnsubscribe = null;
    }
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private policy(): SecretPresentationPolicy {
    return parseSecretPresentationPolicy(this.policyJson);
  }

  private persist(policy: SecretPresentationPolicy): void {
    if (!this.onSave(policy)) {
      appToast(t('settings.secretvisibilitysettingsshee.967aca', undefined, '本机密码回显设置保存失败，已保留原设置', this.i18nRevision), AppToastKind.ERROR);
      this.policyJson = this.store.getJson();
      this.saveRevision++;
      return;
    }
    this.policyJson = serializeSecretPresentationPolicy(policy);
    this.savedTick++;
  }

  private toggle(kind: EditableSecretKind, hidden: boolean): void {
    this.persist(withSecretPresentationHidden(this.store.get(), kind, hidden));
  }

  @Builder private secretRow(kind: EditableSecretKind, title: string, detail: string) {
    AppSettingsSwitchRow({
      title: title, detail: detail, isOn: secretPresentationHidden(this.policy(), kind), revision: this.saveRevision,
      accessibilityLabel: t('settings.secretvisibility.hide_saved_a11y', [{ key: 'title', value: title }], '隐藏{title}的旧值', this.i18nRevision),
      onChange: (hidden: boolean): void => { this.toggle(kind, hidden); }
    })
  }

  @Builder private alwaysHiddenRow(title: string, detail: string) {
    Row({ space: AppSpace.lg }) {
      SymbolGlyph($r('sys.symbol.lock_fill')).fontSize(AppSize.iconMd).fontColor([this.pal().text3])
        .accessibilityLevel('no')
      Column({ space: AppSpace.xxs }) {
        Text(title).fontSize(AppType.body.size).fontColor(this.pal().text).width('100%')
        Text(detail).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text2).width('100%')
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text(t('settings.secretvisibilitysettingsshee.53ac96', undefined, '始终隐藏', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text2)
    }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
      .padding({ left: AppSpace.xl, right: AppSpace.xl, top: AppSpace.md, bottom: AppSpace.md })
      .accessibilityGroup(true)
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('settings.search.r81.title', undefined, '密码与秘密回显', this.i18nRevision), subtitle: t('settings.secretvisibilitysettingsshee.6f9c31', undefined, '选择编辑时不读取、不显示旧值的密码类型，改动会立即保存', this.i18nRevision),
        savedTick: this.savedTick, horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
      Scroll() {
        Column({ space: AppSpace.xxl }) {
          AppNote({ pal: this.pal(), text: t('settings.secretvisibilitysettingsshee.2f572f', undefined, '隐藏后，旧密码只显示「已保存」。留空保存会保留旧值；输入新值才会覆盖。', this.i18nRevision) +
            t('settings.secretvisibilitysettingsshee.441738', undefined, '该选择仅保存在本机，不改变密码的加密、同步或连接方式。', this.i18nRevision) })

          Row({ space: AppSpace.md }) {
            AppButton({ label: t('settings.remotesessioncontrolbarsetti.facab5', undefined, '全部隐藏', this.i18nRevision), kind: AppButtonKind.PRIMARY, stretch: true,
              onTap: (): void => { this.persist(allHiddenSecretPresentationPolicy()); } }).layoutWeight(1)
            AppButton({ label: t('settings.secretvisibilitysettingsshee.10a0a4', undefined, '恢复默认', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.persist(defaultSecretPresentationPolicy()); } }).layoutWeight(1)
          }.width('100%')

          AppGroup({ title: t('settings.secretvisibilitysettingsshee.dce8bc', undefined, '可选择隐藏', this.i18nRevision) }) {
            this.secretRow('rdp_host_password', t('settings.secretvisibilitysettingsshee.69bb83', undefined, 'RDP 主机密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.e0d0c2', undefined, '主机记录中直接保存的 Windows 登录密码', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.secretRow('rdp_saved_credential', t('settings.secretvisibilitysettingsshee.af11d6', undefined, 'Windows 凭据密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.d9f877', undefined, 'RDP 凭据管理器中的共享账号密码', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.secretRow('rustdesk_device_password', t('settings.secretvisibilitysettingsshee.27e793', undefined, 'RustDesk 设备密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.aef3c1', undefined, '一次性或永久设备密码', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.secretRow('ssh_host_password', t('settings.secretvisibilitysettingsshee.7f1e2e', undefined, 'SSH 登录密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.421905', undefined, 'SSH 主机密码认证使用的密码', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.secretRow('ssh_key_passphrase', t('settings.secretvisibilitysettingsshee.d9d03c', undefined, 'SSH 私钥密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.ce5af7', undefined, '主机绑定的加密私钥的解锁密码', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.secretRow('vnc_host_password', t('settings.secretvisibilitysettingsshee.4c98a6', undefined, 'VNC 主机密码', this.i18nRevision), t('settings.secretvisibilitysettingsshee.c047fe', undefined, '编辑 VNC 主机时是否隐藏已保存的密码', this.i18nRevision))
          }

          AppGroup({ title: t('settings.secretvisibilitysettingsshee.53ac96', undefined, '始终隐藏', this.i18nRevision) }) {
            this.alwaysHiddenRow(t('settings.secretvisibilitysettingsshee.3aa995', undefined, '高敏感认证材料', this.i18nRevision), t('settings.secretvisibilitysettingsshee.7abe10', undefined, 'NTLM 哈希、TOTP 种子与访问令牌', this.i18nRevision))
            AppGroupDivider({ pal: this.pal() })
            this.alwaysHiddenRow(t('settings.secretvisibilitysettingsshee.f3f152', undefined, '密钥材料', this.i18nRevision), t('settings.secretvisibilitysettingsshee.24fbb0', undefined, 'SSH 私钥正文、Moonlight 客户端身份与应用主密码', this.i18nRevision))
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg)
      .borderRadius(AppRadius.xxl)
  }
}
