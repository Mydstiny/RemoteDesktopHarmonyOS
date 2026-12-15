import { AppMotion, Palette, themePalette } from '../../common/Theme';
import { AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { AppSettingsSwitchRow } from '../AppSettingsSwitchRow';
import { SlidingSegment, SlidingSegmentTone } from '../SlidingSegment';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { AppChoiceRow } from '../ui/AppChoiceRow';
import { AppFormField } from '../ui/AppFormField';
import { AppGroup, AppGroupDivider, AppNote } from '../ui/AppGroup';
import { AppIconButton, AppIconTone } from '../ui/AppIconButton';
import { SshKey } from '../../model/SshKey';
import { HostSyncService } from '../../services/HostSyncService';
import {
  SshJumpHostOption,
  applySshJumpHostOption,
  sshJumpHostOptionSelected,
  sshJumpHostOptions
} from '../../services/SshJumpHostOptionPolicy';
import { formatUserAtHost } from '../../services/EndpointAddressPolicy';
import {
  SshProxyEditorAuthMethod,
  SshProxyEditorKind,
  SshProxyEditorValue,
  SshProxyHopDraft,
  defaultSshProxyEditorValue,
  defaultSshProxyHop
} from '../../services/SshProxyEditorPolicy';
import { t, tr, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

/** The routes in the order the capsule slider shows them. */
const ROUTE_KINDS: SshProxyEditorKind[] = ['direct', 'http_connect', 'socks5', 'ssh_jump', 'frp_tcp'];
const ROUTE_LABELS: string[] = ['直连', 'HTTP', 'SOCKS5', 'SSH 跳板', 'FRP'];
const AUTH_METHODS: SshProxyEditorAuthMethod[] = ['password', 'publickey', 'kbd-interactive'];
const AUTH_LABELS: string[] = ['密码', '私钥', '交互认证'];
const MAX_HOPS: number = 3;
const HOST_LIST_MAX_HEIGHT: number = 280;

@Component
export struct SshProxyEditor {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop keys: SshKey[] = [];
  @Prop value: SshProxyEditorValue = defaultSshProxyEditorValue();
  /** The host being edited; it cannot be its own jump host. */
  @Prop targetHostId: string = '';
  onChange: (value: SshProxyEditorValue) => void = (_value: SshProxyEditorValue): void => {};
  @State kind: SshProxyEditorKind = 'direct';
  @State proxyHost: string = '';
  @State proxyPortText: string = '8080';
  @State proxyUsername: string = '';
  @State proxyAuthRequired: boolean = false;
  @State hops: SshProxyHopDraft[] = [defaultSshProxyHop(0)];
  @State selectedHop: number = 0;
  /** Saved SSH hosts a hop can be filled from. */
  @State hostOptions: SshJumpHostOption[] = [];
  @State hostListOpen: boolean = false;

  private cloneHop(hop: SshProxyHopDraft): SshProxyHopDraft {
    return {
      hopId: hop.hopId, label: hop.label, host: hop.host, portText: hop.portText,
      username: hop.username, authMethod: hop.authMethod, keyId: hop.keyId,
      expectedHostKeyFingerprintSha256: hop.expectedHostKeyFingerprintSha256,
      connectTimeoutMs: hop.connectTimeoutMs
    };
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private snapshot(): SshProxyEditorValue {
    return {
      kind: this.kind, proxyHost: this.proxyHost, proxyPortText: this.proxyPortText,
      proxyUsername: this.proxyUsername, proxyAuthRequired: this.proxyAuthRequired,
      hops: this.hops.map((hop: SshProxyHopDraft): SshProxyHopDraft => this.cloneHop(hop))
    };
  }

  private publish(): void { this.onChange(this.snapshot()); }

  private selectKind(kind: SshProxyEditorKind): void {
    this.kind = kind;
    if (kind === 'http_connect' && this.proxyPortText === '') { this.proxyPortText = '8080'; }
    if (kind === 'socks5' && (this.proxyPortText === '' || this.proxyPortText === '8080')) {
      this.proxyPortText = '1080';
    }
    if (kind === 'frp_tcp' && (this.proxyPortText === '' || this.proxyPortText === '1080')) {
      this.proxyPortText = '60022';
    }
    if (kind === 'ssh_jump' && this.hops.length === 0) { this.hops = [defaultSshProxyHop(0)]; }
    this.publish();
  }

  private updateHop(index: number, update: (hop: SshProxyHopDraft) => void): void {
    if (index < 0 || index >= this.hops.length) { return; }
    const next: SshProxyHopDraft[] = this.hops.map(
      (hop: SshProxyHopDraft): SshProxyHopDraft => this.cloneHop(hop));
    update(next[index]);
    if (next[index].authMethod !== 'publickey') { next[index].keyId = ''; }
    this.hops = next;
    this.publish();
  }

  private addHop(): void {
    if (this.hops.length >= MAX_HOPS) { return; }
    this.hops = this.hops.concat([defaultSshProxyHop(this.hops.length)]);
    this.selectedHop = this.hops.length - 1;
    this.hostListOpen = false;
    this.publish();
  }

  private removeHop(index: number): void {
    if (this.hops.length <= 1 || index < 0 || index >= this.hops.length) { return; }
    const next: SshProxyHopDraft[] = this.hops.filter((_hop: SshProxyHopDraft, itemIndex: number): boolean =>
      itemIndex !== index).map((hop: SshProxyHopDraft, itemIndex: number): SshProxyHopDraft => {
        const cloned: SshProxyHopDraft = this.cloneHop(hop);
        cloned.label = hop.label.trim().length === 0 ? t('ssh.sshproxyeditor.7c7605', undefined, '跳板机 ', this.i18nRevision) + (itemIndex + 1).toString() : hop.label;
        return cloned;
      });
    this.hops = next;
    this.selectedHop = Math.min(this.selectedHop, next.length - 1);
    this.hostListOpen = false;
    this.publish();
  }

  /** The line under the route slider: what the chosen route does. */
  private routeCaption(): string {
    if (this.kind === 'direct') { return t('ssh.sshproxyeditor.879d41', undefined, '直接连接 SSH 主机，不经过代理或跳板。', this.i18nRevision); }
    if (this.kind === 'frp_tcp') {
      return t('ssh.sshproxyeditor.d0bb20', undefined, '填写外部 frpc/frps 或 Visitor 在本机或网络中开放的 TCP 入口。本应用只连接这个入口，不运行 FRP 服务。', this.i18nRevision);
    }
    if (this.kind === 'http_connect' || this.kind === 'socks5') { return t('ssh.sshproxyeditor.90cd51', undefined, '代理只用于建立到目标 SSH 的 TCP 连接。', this.i18nRevision); }
    return '';
  }

  private hopLabels(): string[] {
    return this.hops.map((_hop: SshProxyHopDraft, index: number): string => t('ssh.sshproxyeditor.f49534', undefined, '第 ', this.i18nRevision) + (index + 1).toString() + t('ssh.sshproxyeditor.d21981', undefined, ' 跳', this.i18nRevision));
  }

  private selectHop(index: number): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
      this.selectedHop = index;
      this.hostListOpen = false;
    });
  }

  private hostOptionDetail(option: SshJumpHostOption): string {
    const address: string = formatUserAtHost(option.username, option.host, option.port);
    return option.fingerprintSha256.length > 0 ? address : address + '\n' +
      t('ssh.sshproxyeditor.saved_host_untrusted', undefined, '还没确认主机密钥，请先连接一次这台主机，再回来选择', this.i18nRevision);
  }

  private pickHost(index: number, option: SshJumpHostOption): void {
    this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
      this.updateHop(index, (hop: SshProxyHopDraft): void => { applySshJumpHostOption(hop, option); });
      this.hostListOpen = false;
    });
  }

  @Builder private hostPicker(index: number) {
    Column({ space: AppSpace.sm }) {
      AppButton({ label: t('ssh.sshproxyeditor.choose_saved_host', undefined, '选择已有主机', this.i18nRevision),
        kind: AppButtonKind.TONAL, stretch: true,
        onTap: (): void => {
          this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
            this.hostListOpen = !this.hostListOpen;
          });
        } })
      if (this.hostListOpen) {
        Scroll() {
          AppGroup() {
            ForEach(this.hostOptions, (option: SshJumpHostOption, optionIndex: number): void => {
              if (optionIndex > 0) { AppGroupDivider({ pal: this.pal() }) }
              AppChoiceRow({ title: option.label, detail: this.hostOptionDetail(option),
                selected: sshJumpHostOptionSelected(this.hops[index], option),
                isEnabled: option.fingerprintSha256.length > 0,
                onTap: (): void => { this.pickHost(index, option); } })
            }, (option: SshJumpHostOption): string => 'jump-host-' + option.hostId)
          }
        }
        .width('100%').constraintSize({ maxHeight: HOST_LIST_MAX_HEIGHT }).scrollBar(BarState.Auto)
        .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
        .transition(AppMotion.fadeTransition())
      }
    }.width('100%')
  }

  @Builder private keyPicker(index: number) {
    Column({ space: AppSpace.sm }) {
      Text(t('ssh.sshproxyeditor.9d4119', undefined, '跳板机私钥', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
        .width('100%')
      if (this.keys.length === 0) {
        AppNote({ pal: this.pal(), text: t('ssh.sshproxyeditor.dd31c9', undefined, '密钥库为空，请先在「SSH 密钥」中添加。', this.i18nRevision) })
      } else {
        AppGroup() {
          ForEach(this.keys, (key: SshKey, keyIndex: number): void => {
            if (keyIndex > 0) { AppGroupDivider({ pal: this.pal() }) }
            AppChoiceRow({ title: key.label, detail: key.fingerprint,
              selected: this.hops[index].keyId === key.id,
              onTap: (): void => { this.updateHop(index, (next: SshProxyHopDraft): void => { next.keyId = key.id; }); } })
          }, (key: SshKey): string => 'proxy-key-' + key.id + (this.hops[index].keyId === key.id ? ':on' : ''))
        }
      }
    }.width('100%')
  }

  @Builder private hopEditor(index: number) {
    if (index >= 0 && index < this.hops.length) {
      Column({ space: AppSpace.lg }) {
        Row({ space: AppSpace.md }) {
          Text(t('ssh.sshproxyeditor.f49534', undefined, '第 ', this.i18nRevision) + (index + 1).toString() + t('ssh.sshproxyeditor.d21981', undefined, ' 跳', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
            .fontWeight(AppWeight.semibold)
            .fontColor(this.pal().text).layoutWeight(1)
          if (this.hops.length > 1) {
            AppButton({ label: t('ssh.sshproxyeditor.3755f5', undefined, '删除', this.i18nRevision), kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.SM,
              symbol: $r('sys.symbol.trash'), a11yLabel: t('ssh.sshproxyeditor.d1117f', undefined, '删除第 ', this.i18nRevision) + (index + 1).toString() + t('ssh.sshproxyeditor.d21981', undefined, ' 跳', this.i18nRevision),
              onTap: (): void => { this.removeHop(index); } })
          }
        }.width('100%')
        if (this.hostOptions.length > 0) { this.hostPicker(index) }
        AppFormField({ label: t('ssh.sshproxyeditor.1be7ae', undefined, '名称', this.i18nRevision), value: this.hops[index].label, placeholder: t('ssh.sshproxyeditor.693626', undefined, '例如：入口跳板机', this.i18nRevision),
          onChange: (value: string): void => {
            this.updateHop(index, (hop: SshProxyHopDraft): void => { hop.label = value; });
          } })
        AppFormField({ label: t('ssh.sshproxyeditor.67d2d7', undefined, '地址', this.i18nRevision), value: this.hops[index].host, placeholder: 'bastion.example.com',
          onChange: (value: string): void => {
            this.updateHop(index, (hop: SshProxyHopDraft): void => { hop.host = value; });
          } })
        Row({ space: AppSpace.lg }) {
          AppFormField({ label: t('ssh.sshproxyeditor.6cbb73', undefined, '端口', this.i18nRevision), value: this.hops[index].portText, placeholder: '22',
            onChange: (value: string): void => {
              this.updateHop(index, (hop: SshProxyHopDraft): void => { hop.portText = value; });
            } }).layoutWeight(1)
          AppFormField({ label: t('ssh.sshproxyeditor.a1aaf3', undefined, '用户名', this.i18nRevision), value: this.hops[index].username, placeholder: 'jump-user',
            onChange: (value: string): void => {
              this.updateHop(index, (hop: SshProxyHopDraft): void => { hop.username = value; });
            } }).layoutWeight(2)
        }.width('100%').alignItems(VerticalAlign.Top)
        SlidingSegment({
          labels: AUTH_LABELS.map((label: string): string => tr(label, this.i18nRevision)), selected: Math.max(0, AUTH_METHODS.indexOf(this.hops[index].authMethod)),
          tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('ssh.sshproxyeditor.e69ae7', undefined, '跳板机认证', this.i18nRevision),
          onSelect: (choice: number): void => {
            this.updateHop(index, (next: SshProxyHopDraft): void => { next.authMethod = AUTH_METHODS[choice]; });
          }
        })
        if (this.hops[index].authMethod === 'publickey') {
          Column() { this.keyPicker(index) }.width('100%').transition(AppMotion.fadeTransition())
        }
        AppFormField({ label: t('ssh.sshproxyeditor.0af413', undefined, '主机密钥指纹（必填）', this.i18nRevision), value: this.hops[index].expectedHostKeyFingerprintSha256,
          placeholder: 'SHA256:...', onChange: (value: string): void => {
            this.updateHop(index, (hop: SshProxyHopDraft): void => {
              hop.expectedHostKeyFingerprintSha256 = value;
            });
          } })
      }.width('100%')
    }
  }

  @Builder private jumpContent() {
    // Keep every form factor on one predictable vertical flow. This avoids
    // the route selector changing shape between phone, tablet, and PC sheets.
    Column({ space: AppSpace.lg }) {
      Row({ space: AppSpace.md }) {
        Column() {
          SlidingSegment({ labels: this.hopLabels(), selected: this.selectedHop, a11yPrefix: t('ssh.sshproxyeditor.c54a27', undefined, '跳板机', this.i18nRevision),
            onSelect: (index: number): void => { this.selectHop(index); } })
        }.layoutWeight(1)
        if (this.hops.length < MAX_HOPS) {
          AppIconButton({ symbol: $r('sys.symbol.plus'), label: t('ssh.sshproxyeditor.d7a425', undefined, '添加跳板机', this.i18nRevision), tone: AppIconTone.SURFACE, diameter: AppSize.controlMd,
            onTap: (): void => { this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => { this.addHop(); }); } })
        }
      }.width('100%')
      // Each hop is its own block: switching, adding or removing one fades the editor over.
      Stack({ alignContent: Alignment.Top }) {
        ForEach([this.selectedHop], (index: number): void => {
          Column() { this.hopEditor(index) }.width('100%').transition(AppMotion.fadeTransition())
        }, (index: number): string => index < this.hops.length ? this.hops[index].hopId : 'none')
      }.width('100%')
    }.width('100%')
  }

  @Builder private details() {
    Column({ space: AppSpace.lg }) {
      if (this.kind === 'ssh_jump') {
        this.jumpContent()
      } else if (this.kind !== 'direct') {
        AppFormField({ label: this.kind === 'frp_tcp' ? t('ssh.sshproxyeditor.694dfa', undefined, '外部 FRP TCP/Visitor 入口', this.i18nRevision) : t('ssh.sshproxyeditor.903f8d', undefined, '代理地址', this.i18nRevision), value: this.proxyHost,
          placeholder: this.kind === 'frp_tcp' ? t('ssh.sshproxyeditor.0125ee', undefined, '127.0.0.1 或 frps.example.com', this.i18nRevision) : 'proxy.example.com',
          onChange: (value: string): void => { this.proxyHost = value; this.publish(); } })
        AppFormField({ label: t('ssh.sshproxyeditor.6cbb73', undefined, '端口', this.i18nRevision), value: this.proxyPortText,
          placeholder: this.kind === 'frp_tcp' ? '60022' : (this.kind === 'socks5' ? '1080' : '8080'),
          onChange: (value: string): void => { this.proxyPortText = value; this.publish(); } })
        if (this.kind === 'http_connect' || this.kind === 'socks5') {
          AppGroup() {
            AppSettingsSwitchRow({ title: t('ssh.sshproxyeditor.99892b', undefined, '代理认证', this.i18nRevision), detail: t('ssh.sshproxyeditor.fdc62e', undefined, '密码仅在连接时询问，不保存。', this.i18nRevision),
              isOn: this.proxyAuthRequired,
              onChange: (enabled: boolean): void => {
                this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
                  this.proxyAuthRequired = enabled;
                });
                this.publish();
              } })
          }
          if (this.proxyAuthRequired) {
            AppFormField({ label: t('ssh.sshproxyeditor.b6f6ca', undefined, '代理用户名', this.i18nRevision), value: this.proxyUsername, placeholder: 'proxy-user',
              onChange: (value: string): void => { this.proxyUsername = value; this.publish(); } })
              .transition(AppMotion.fadeTransition())
          }
        }
      }
    }.width('100%')
  }

  aboutToAppear(): void {
    this.kind = this.value.kind;
    this.proxyHost = this.value.proxyHost;
    this.proxyPortText = this.value.proxyPortText;
    this.proxyUsername = this.value.proxyUsername;
    this.proxyAuthRequired = this.value.proxyAuthRequired;
    this.hops = this.value.hops.map((hop: SshProxyHopDraft): SshProxyHopDraft => this.cloneHop(hop));
    if (this.hops.length === 0) { this.hops = [defaultSshProxyHop(0)]; }
    this.selectedHop = 0;
    this.hostOptions = sshJumpHostOptions(HostSyncService.getInstance().getAllHosts(), this.targetHostId);
    this.publish();
  }

  build() {
    Column({ space: AppSpace.lg }) {
      Column({ space: AppSpace.xxs }) {
        Text(t('ssh.sshproxyeditor.999365', undefined, '连接方式', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.semibold).fontColor(this.pal().text)
          .width('100%')
        Text(t('ssh.sshproxyeditor.5a9225', undefined, '路由与认证相互独立', this.i18nRevision)).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).width('100%')
      }.alignItems(HorizontalAlign.Start).width('100%')
      Column({ space: AppSpace.sm }) {
        SlidingSegment({
          labels: ROUTE_LABELS.map((label: string): string => tr(label, this.i18nRevision)), selected: Math.max(0, ROUTE_KINDS.indexOf(this.kind)),
          tone: SlidingSegmentTone.ACCENT, a11yPrefix: t('ssh.sshproxyeditor.999365', undefined, '连接方式', this.i18nRevision),
          onSelect: (index: number): void => {
            this.getUIContext().animateTo(AppMotion.ease(AppMotion.standard), (): void => {
              this.selectKind(ROUTE_KINDS[index]);
            });
          }
        })
        if (this.routeCaption().length > 0) {
          Text(this.routeCaption()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.pal().text2).width('100%').padding({ left: AppSpace.xs, right: AppSpace.xs })
        }
      }.width('100%')
      this.details()
    }.width('100%')
  }
}
