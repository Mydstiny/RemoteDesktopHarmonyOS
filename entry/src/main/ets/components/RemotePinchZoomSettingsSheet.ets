import { liteProtocolFollows, liteProtocolShown } from '../services/lite/LiteProtocols';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSpace } from '../common/AppTokens';
import { protocolIcon } from '../services/ProtocolIconPolicy';
import {
  RemotePinchZoomPreferencePresence,
  RemotePinchZoomPreferenceUpdate,
  RemotePinchZoomPreferences,
  RemotePinchZoomProtocol
} from '../services/RemotePinchZoomPreferencePolicy';
import { AppButton, AppButtonKind } from './ui/AppButton';
import { appToast, AppToastKind } from './ui/AppFeedback';
import { AppGroup, AppGroupDivider, AppNote } from './ui/AppGroup';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const ALL_PROTOCOLS: RemotePinchZoomProtocol[] = ['rdp', 'rustdesk', 'ssh', 'vnc', 'moonlight'];

@Component
export struct RemotePinchZoomSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop initialRdp: boolean = false;
  @Prop initialRustDesk: boolean = false;
  @Prop initialSsh: boolean = true;
  @Prop initialVnc: boolean = false;
  @Prop initialMoonlight: boolean = false;
  onClose: () => void = (): void => {};
  onSave: (update: RemotePinchZoomPreferenceUpdate) => boolean =
    (_update: RemotePinchZoomPreferenceUpdate): boolean => false;

  @State draftRdp: boolean = false;
  @State draftRustDesk: boolean = false;
  @State draftSsh: boolean = true;
  @State draftVnc: boolean = false;
  @State draftMoonlight: boolean = false;
  @State savedTick: number = 0;
  /** Bumped when a save fails, so every switch goes back to the draft even where the draft did not change. */
  @State saveRevision: number = 0;

  aboutToAppear(): void {
    this.draftRdp = this.initialRdp;
    this.draftRustDesk = this.initialRustDesk;
    this.draftSsh = this.initialSsh;
    this.draftVnc = this.initialVnc;
    this.draftMoonlight = this.initialMoonlight;
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private draft(): RemotePinchZoomPreferences {
    return {
      rdp: this.draftRdp,
      rustdesk: this.draftRustDesk,
      ssh: this.draftSsh,
      vnc: this.draftVnc,
      moonlight: this.draftMoonlight
    };
  }

  private value(protocol: RemotePinchZoomProtocol): boolean {
    if (protocol === 'rdp') { return this.draftRdp; }
    if (protocol === 'rustdesk') { return this.draftRustDesk; }
    if (protocol === 'ssh') { return this.draftSsh; }
    if (protocol === 'vnc') { return this.draftVnc; }
    return this.draftMoonlight;
  }

  private setValue(protocol: RemotePinchZoomProtocol, enabled: boolean): void {
    if (protocol === 'rdp') { this.draftRdp = enabled; }
    else if (protocol === 'rustdesk') { this.draftRustDesk = enabled; }
    else if (protocol === 'ssh') { this.draftSsh = enabled; }
    else if (protocol === 'vnc') { this.draftVnc = enabled; }
    else { this.draftMoonlight = enabled; }
  }

  private restore(values: RemotePinchZoomPreferences): void {
    this.draftRdp = values.rdp;
    this.draftRustDesk = values.rustdesk;
    this.draftSsh = values.ssh;
    this.draftVnc = values.vnc;
    this.draftMoonlight = values.moonlight;
  }

  /** Every change saves at once; if saving fails the switches go back to the saved values. */
  private commit(protocols: RemotePinchZoomProtocol[], enabled: boolean): void {
    const previous: RemotePinchZoomPreferences = this.draft();
    for (let i = 0; i < protocols.length; i++) { this.setValue(protocols[i], enabled); }
    const touched: RemotePinchZoomPreferencePresence = {
      rdp: protocols.indexOf('rdp') >= 0,
      rustdesk: protocols.indexOf('rustdesk') >= 0,
      ssh: protocols.indexOf('ssh') >= 0,
      vnc: protocols.indexOf('vnc') >= 0,
      moonlight: protocols.indexOf('moonlight') >= 0
    };
    if (!this.onSave({ values: this.draft(), touched: touched })) {
      this.restore(previous);
      this.saveRevision++;
      appToast(t('settings.remotepinchzoomsettingssheet.0ce9e1', undefined, '双指缩放没有保存，请重试', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.savedTick++;
  }

  @Builder private protocolRow(protocol: RemotePinchZoomProtocol, title: string, detail: string) {
    AppSettingsSwitchRow({ icon: protocolIcon(protocol), title: title, detail: detail, isOn: this.value(protocol),
      revision: this.saveRevision, accessibilityLabel: title + t('settings.remotepinchzoomsettingssheet.fb075f', undefined, ' 双指缩放', this.i18nRevision),
      onChange: (enabled: boolean): void => { this.commit([protocol], enabled); } })
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('settings.search.r19.title', undefined, '双指缩放', this.i18nRevision), subtitle: t('settings.remotepinchzoomsettingssheet.ffc472', undefined, '选择允许触屏双指缩放的远程协议，改动会立即保存', this.i18nRevision), savedTick: this.savedTick,
        horizontalPadding: AppSpace.sheetPadding, onClose: (): void => { this.onClose(); } })
      Scroll() {
        Column({ space: AppSpace.sectionGap }) {
          AppNote({ pal: this.pal(), text: t('settings.remotepinchzoomsettingssheet.87e401', undefined, '开关只影响触屏手指手势。实体触控板、滚轮和协议自带的输入不受影响；', this.i18nRevision) +
            t('settings.remotepinchzoomsettingssheet.bec396', undefined, 'RustDesk 本地缩放与「远端应用双指缩放」不能同时开启。改动会立即保存。', this.i18nRevision) })

          Row({ space: AppSpace.md }) {
            AppButton({ label: t('settings.remotepinchzoomsettingssheet.6fe9dc', undefined, '全部关闭', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), false); } }).layoutWeight(1)
            AppButton({ label: t('settings.remotepinchzoomsettingssheet.3f0acb', undefined, '全部开启', this.i18nRevision), kind: AppButtonKind.SECONDARY, stretch: true,
              onTap: (): void => { this.commit(ALL_PROTOCOLS.filter((type: string): boolean => liteProtocolShown(type)), true); } }).layoutWeight(1)
          }.width('100%')

          AppGroup() {
            if (liteProtocolShown('rdp')) {
              this.protocolRow('rdp', 'RDP', t('settings.remotepinchzoomsettingssheet.088388', undefined, '画布捏合、双指移动与放大后光标跟随', this.i18nRevision))
            }
            if (liteProtocolShown('rustdesk')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'rustdesk')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('rustdesk', 'RustDesk', t('settings.remotepinchzoomsettingssheet.6cb7d2', undefined, '本地画布缩放；开启时会关闭「远端应用双指缩放」', this.i18nRevision))
            }
            if (liteProtocolShown('ssh')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'ssh')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('ssh', t('settings.section.ssh', undefined, 'SSH 终端', this.i18nRevision), t('settings.remotepinchzoomsettingssheet.97586f', undefined, '捏合调整终端字号；不影响 SFTP 文件列表', this.i18nRevision))
            }
            if (liteProtocolShown('vnc')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'vnc')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('vnc', 'VNC', t('settings.remotepinchzoomsettingssheet.088388', undefined, '画布捏合、双指移动与放大后光标跟随', this.i18nRevision))
            }
            if (liteProtocolShown('moonlight')) {
              if (liteProtocolFollows(ALL_PROTOCOLS, 'moonlight')) { AppGroupDivider({ pal: this.pal() }) }
              this.protocolRow('moonlight', 'Moonlight', t('settings.remotepinchzoomsettingssheet.1ff3ac', undefined, '串流画布缩放与光标跟随；适应屏幕时保留滚轮', this.i18nRevision))
            }
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
      }.layoutWeight(1).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
    }.width('100%').height('100%').backgroundColor(this.pal().sheetBg).borderRadius(AppRadius.xxl)
  }
}
