/**
 * SshKeyManagerSheet.ets — SSH 密钥详情/管理 Sheet
 *
 * 替换旧的 keyVaultEditSheet() + sshEditFormSheet().
 * 分区: 摘要 / 基本信息 / 私钥内容 / 公钥 / 私钥保护 / 导出 / 危险区
 * 旧格式 (formatVersion=0) 密钥隐藏公钥/私钥保护/导出区.
 */
import { promptAction, display } from '@kit.ArkUI';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { saveSshDocument } from '../services/ssh/SshDocumentExport';
import { SshKey, SshKeyType } from '../model/SshKey';
import { Palette, AppTheme, themePalette } from '../common/Theme';
import { showLockGate, lockGateErrorMessage } from './LockGate';
import { ExtensionLoader } from '../services/ExtensionLoader';
import { AccountSessionCoordinator } from '../services/AccountSessionCoordinator';
import { AccountScopeToken } from '../services/AccountScopePolicy';
import { GeneratedSshKeyPair, SshPrivateKeyInfo } from '../types/rdpnapi';
import { appUiAccentInk, appUiOnAccentText, appUiTint } from '../common/AppUiColorPolicy';
import { sshKeyTypePending, sshPublicKeyMissingHint } from '../services/KeyVaultFormPolicy';
import {
  isOpenSshPrivateKeyText,
  sshPrivateKeyExportFileName,
  sshPrivateKeyNeedsExportConversion
} from '../services/SshKeyImportService';
import { AppToastKind, appConfirm, appToast } from './ui/AppFeedback';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

@Component
export struct SshKeyManagerSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop sshKey: SshKey;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'sm';
  /** Saves the key; false when it was not saved (the sheet says so instead of 已保存). */
  onChange?: (updatedKey: SshKey) => boolean;
  onDelete?: (keyId: string) => void;
  onInstallToHost?: (key: SshKey) => void;
  /** `remove`: 移除密码 (the passphrase form asks only for the current one). */
  onManagePassphrase?: (key: SshKey, remove: boolean) => void;
  /** The window's height, so the sheet's scroll area fits a small PC window or split screen. */
  @Prop viewportHeight: number = 0;
  onDismiss?: () => void;

  @State editLabel: string = '';
  @State editComment: string = '';
  @State showFullPublicKey: boolean = false;
  @State saving: boolean = false;
  /** 私钥内容编辑区（默认收起，展开后可编辑 PEM 全文） */
  @State showPrivateKeyEditor: boolean = false;
  @State editPrivateKey: string = '';
  @State editKeyPassphrase: string = '';
  @State editKeyError: string = '';
  @State savingPrivateKey: boolean = false;

  private loader: ExtensionLoader = ExtensionLoader.getInstance();
  private exporting: boolean = false;
  private exportGeneration: number = 0;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }
  /** Scroll 最大高度：按屏幕可用高度动态计算，保证保存按钮不被 Sheet 底部截断。 */
  private scrollMaxHeight(): number {
    if (this.viewportHeight > 0) {
      return Math.max(240, Math.min(560, this.viewportHeight - 280));
    }
    try {
      const d: display.Display = display.getDefaultDisplaySync();
      const heightVp: number = d.height / d.densityPixels;
      return Math.max(280, Math.min(560, heightVp - 280));
    } catch (_err) {
      return 560;
    }
  }

  private publicKeyMissing(): boolean {
    return this.sshKey.publicKey === '' && this.sshKey.privateKey !== '' && !this.sshKey.isLegacyFormat();
  }

  aboutToAppear(): void {
    this.exportGeneration++;
    this.editLabel = this.sshKey.label;
    this.editComment = this.sshKey.comment;
    this.editPrivateKey = this.sshKey.privateKey;
  }

  aboutToDisappear(): void {
    this.exportGeneration++;
    this.exporting = false;
  }

  private exportCurrent(generation: number, keyId: string, scope: AccountScopeToken): boolean {
    const now = AccountSessionCoordinator.getInstance().currentScope();
    return this.exportGeneration === generation && this.sshKey.id === keyId &&
      now.ownerScopeId === scope.ownerScopeId && now.generation === scope.generation &&
      now.storeIdentity === scope.storeIdentity;
  }

  // ====== 基本信息保存 ======
  private saveBasicInfo(): void {
    if (this.editLabel.trim() === '') {
      appToast(t('ssh.sshkeymanagersheet.ca8984', undefined, '名称不能为空', this.i18nRevision), AppToastKind.ERROR);
      return;
    }
    this.saving = true;
    const updated: SshKey = new SshKey();
    // 克隆所有字段
    updated.id = this.sshKey.id;
    updated.label = this.editLabel.trim();
    updated.comment = this.editComment.trim();
    updated.keyType = this.sshKey.keyType;
    updated.privateKey = this.sshKey.privateKey;
    updated.publicKey = this.sshKey.publicKey;
    updated.fingerprint = this.sshKey.fingerprint;
    updated.locked = this.sshKey.locked;
    updated.lockType = this.sshKey.lockType;
    updated.createdAt = this.sshKey.createdAt;
    updated.syncVersion = this.sshKey.syncVersion;
    updated.userId = this.sshKey.userId;
    updated.formatVersion = this.sshKey.formatVersion;
    updated.privateKeyEncrypted = this.sshKey.privateKeyEncrypted;
    const saved: boolean = this.onChange ? this.onChange(updated) : false;
    appToast(saved ? t('ssh.sshkeymanagersheet.cdfab9', undefined, '已保存', this.i18nRevision) : t('ssh.sshkeymanagersheet.86cbd0', undefined, '没有保存，请重试', this.i18nRevision), saved ? AppToastKind.SUCCESS : AppToastKind.ERROR);
    this.saving = false;
  }

  // ====== 私钥内容保存 ======
  private savePrivateKey(): void {
    if (this.savingPrivateKey) { return; }
    const pem: string = this.editPrivateKey.trim();
    if (pem === '') {
      this.editKeyError = t('ssh.sshkeymanagersheet.31133f', undefined, '私钥内容不能为空', this.i18nRevision);
      return;
    }
    if (!SshKey.looksLikeOpenSshPrivateKey(pem)) {
      this.editKeyError = t('ssh.sshkeymanagersheet.c9e552', undefined, '不是有效的 OpenSSH 私钥格式（缺少 BEGIN/END PRIVATE KEY 标记）', this.i18nRevision);
      return;
    }
    const info: SshPrivateKeyInfo = this.loader.inspectSshPrivateKey(pem, this.editKeyPassphrase);
    if (!info.ok) {
      if (info.encrypted && this.editKeyPassphrase === '') {
        this.editKeyError = t('ssh.sshkeymanagersheet.95694a', undefined, '私钥已加密，请输入当前私钥密码后保存', this.i18nRevision);
        return;
      }
      this.editKeyError = t('ssh.sshkeymanagersheet.b60584', undefined, '私钥校验失败：', this.i18nRevision) + (info.error || t('ssh.sshkeymanagersheet.606161', undefined, '无法解析该私钥', this.i18nRevision));
      return;
    }
    this.savingPrivateKey = true;
    const updated: SshKey = new SshKey();
    updated.id = this.sshKey.id;
    updated.label = this.sshKey.label;
    updated.comment = this.sshKey.comment;
    updated.keyType = this.mapKeyType(info.keyType);
    updated.privateKey = pem;
    updated.publicKey = info.publicKeyOpenSsh;
    updated.fingerprint = info.fingerprintSha256;
    updated.locked = this.sshKey.locked;
    updated.lockType = this.sshKey.lockType;
    updated.createdAt = this.sshKey.createdAt;
    updated.syncVersion = this.sshKey.syncVersion;
    updated.userId = this.sshKey.userId;
    updated.formatVersion = 1;
    updated.privateKeyEncrypted = info.encrypted;
    const saved: boolean = this.onChange ? this.onChange(updated) : false;
    this.savingPrivateKey = false;
    if (!saved) {
      this.editKeyError = t('ssh.sshkeymanagersheet.7b453c', undefined, '私钥没有保存，请重试', this.i18nRevision);
      return;
    }
    appToast(t('ssh.sshkeymanagersheet.8cd6ff', undefined, '私钥已保存', this.i18nRevision), AppToastKind.SUCCESS);
    this.showPrivateKeyEditor = false;
    this.editKeyPassphrase = '';
    this.editKeyError = '';
  }

  /** inspectSshPrivateKey 的 keyType 字符串 → SshKeyType 枚举 */
  private mapKeyType(type: string): SshKeyType {
    if (type === 'ssh-ed25519') { return SshKeyType.ED25519; }
    if (type === 'ssh-rsa') { return SshKeyType.RSA; }
    if (type.startsWith('ecdsa-sha2-')) { return SshKeyType.ECDSA; }
    return this.sshKey.keyType;
  }

  // ====== 复制公钥 ======
  private async copyPublicKey(): Promise<void> {
    if (this.publicKeyMissing()) {
      appToast(sshPublicKeyMissingHint(), AppToastKind.ERROR, 3200);
      return;
    }
    if (this.sshKey.locked) {
      const r = await showLockGate(this.sshKey.label, 'biometric');
      if (!r.ok) { const m = lockGateErrorMessage(r); if (m !== '') { appToast(m, AppToastKind.ERROR); } return; }
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.sshKey.publicKey);
      pasteboard.getSystemPasteboard().setDataSync(data);
      appToast(t('ssh.sshkeycard.3a2a3b', undefined, '公钥已复制', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (err) {
      appToast(t('ssh.sshkeycard.f2c6b5', undefined, '复制失败', this.i18nRevision), AppToastKind.ERROR);
    }
  }

  // ====== 导出公钥文件 ======
  private async exportPublicKey(): Promise<void> {
    if (this.exporting) { return; }
    if (this.publicKeyMissing()) {
      appToast(sshPublicKeyMissingHint(), AppToastKind.ERROR, 3200);
      return;
    }
    const generation: number = this.exportGeneration;
    const keyId: string = this.sshKey.id;
    const publicKey: string = this.sshKey.publicKey;
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const isCurrent = (): boolean => this.exportCurrent(generation, keyId, scope) &&
      this.sshKey.publicKey === publicKey;
    this.exporting = true;
    try {
      const pickerInstance = new picker.DocumentViewPicker();
      const safeName: string = this.sshKey.label.replace(/[^a-zA-Z0-9_-]/g, '_');
      const saveOptions: picker.DocumentSaveOptions = { newFileNames: [safeName + '.pub'] };
      const uris: string[] = await pickerInstance.save(saveOptions);
      if (!isCurrent() || uris.length === 0) { return; }
      const buf: Uint8Array = new util.TextEncoder().encodeInto(publicKey + '\n');
      const result = await saveSshDocument(uris[0], buf, false, isCurrent);
      if (!isCurrent() || result === 'stale') { return; }
      if (result !== 'ok') {
        appToast(t('ssh.sshkeymanagersheet.de7992', undefined, '公钥没有导出：', this.i18nRevision) + result, AppToastKind.ERROR);
        return;
      }
      appToast(t('ssh.sshkeymanagersheet.be309c', undefined, '公钥已导出', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      if (isCurrent() && be.code !== 0) {
        appToast(t('ssh.sshkeymanagersheet.de7992', undefined, '公钥没有导出：', this.i18nRevision) + be.message, AppToastKind.ERROR);
      }
    } finally {
      if (this.exportGeneration === generation) { this.exporting = false; }
    }
  }

  // ====== 导出私钥文件 ======
  private async exportPrivateKey(): Promise<void> {
    if (this.exporting) { return; }
    const generation: number = this.exportGeneration;
    const keyId: string = this.sshKey.id;
    const privateKey: string = this.sshKey.privateKey;
    const locked: boolean = this.sshKey.locked;
    const encrypted: boolean = this.sshKey.privateKeyEncrypted;
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    const isCurrent = (): boolean => this.exportCurrent(generation, keyId, scope) &&
      this.sshKey.privateKey === privateKey && this.sshKey.locked === locked &&
      this.sshKey.privateKeyEncrypted === encrypted;
    this.exporting = true;
    try {
      if (locked) {
        const gate = await showLockGate(this.sshKey.label, 'biometric');
        if (!isCurrent()) { return; }
        if (!gate.ok) {
          const message: string = lockGateErrorMessage(gate);
          if (message !== '') { appToast(message, AppToastKind.ERROR); }
          return;
        }
      }
      if (!encrypted) {
        const confirmed: boolean = await new Promise<boolean>((resolve: (v: boolean) => void) => {
          promptAction.showDialog({
            title: t('ssh.sshkeymanagersheet.9cc20b', undefined, '安全提示', this.i18nRevision),
            message: t('ssh.sshkeymanagersheet.ff725d', undefined, '此私钥未设置密码。导出的文件可直接用于登录服务器。\n\n建议先设置密码再导出。\n\n确定导出未加密私钥？', this.i18nRevision),
            buttons: [
              { text: t('ssh.sshconnectionpreflightsheet.4d0b46', undefined, '取消', this.i18nRevision), color: this.pal().text2 },
              { text: t('ssh.sshkeymanagersheet.da1b9a', undefined, '添加密码', this.i18nRevision), color: this.accentColor },
              { text: t('ssh.sshkeymanagersheet.3262b8', undefined, '仍然导出', this.i18nRevision), color: this.pal().danger }
            ]
          }).then((r: Object) => {
            const result: Record<string, number> = r as Record<string, number>;
            if (result['index'] === 1 && isCurrent() && this.onManagePassphrase) {
              this.onManagePassphrase(this.sshKey, false);
            }
            resolve(result['index'] === 2);
          }).catch(() => resolve(false));
        });
        if (!confirmed || !isCurrent()) { return; }
      }

      // Convert old unencrypted key files when possible; keep their original format on failure.
      let content: string = privateKey;
      if (sshPrivateKeyNeedsExportConversion(content, encrypted)) {
        const converted: string = this.loader.convertSshPrivateKeyToOpenSsh(content);
        if (isOpenSshPrivateKeyText(converted)) { content = converted; }
      }
      const pickerInstance = new picker.DocumentViewPicker();
      const saveOptions: picker.DocumentSaveOptions = {
        newFileNames: [sshPrivateKeyExportFileName(this.sshKey.label, content)]
      };
      const uris: string[] = await pickerInstance.save(saveOptions);
      if (!isCurrent() || uris.length === 0) { return; }
      const buf: Uint8Array = new util.TextEncoder().encodeInto(content);
      const result = await saveSshDocument(uris[0], buf, false, isCurrent);
      if (!isCurrent() || result === 'stale') { return; }
      if (result !== 'ok') {
        appToast(t('ssh.sshkeymanagersheet.642ff5', undefined, '私钥没有导出：', this.i18nRevision) + result, AppToastKind.ERROR);
        return;
      }
      appToast(t('ssh.sshkeymanagersheet.e0dcd9', undefined, '私钥已导出', this.i18nRevision), AppToastKind.SUCCESS);
    } catch (err) {
      const be: BusinessError = err as BusinessError;
      if (isCurrent() && be.code !== 0) {
        appToast(t('ssh.sshkeymanagersheet.642ff5', undefined, '私钥没有导出：', this.i18nRevision) + be.message, AppToastKind.ERROR);
      }
    } finally {
      if (this.exportGeneration === generation) { this.exporting = false; }
    }
  }

  // ====== 删除密钥 ======
  private async deleteKey(): Promise<void> {
    if (this.sshKey.locked) {
      const r = await showLockGate(this.sshKey.label, 'biometric');
      if (!r.ok) { const m = lockGateErrorMessage(r); if (m !== '') { appToast(m, AppToastKind.ERROR); } return; }
    }
    const confirmed: boolean = await appConfirm({
      title: t('ssh.sshkeymanagersheet.3c06ab', undefined, '确认删除', this.i18nRevision),
      message: t('ssh.sshkeymanagersheet.52ca41', undefined, '确定要删除密钥「', this.i18nRevision) + this.sshKey.label + t('ssh.sshkeymanagersheet.e0ce49', undefined, '」吗？此操作不可恢复。', this.i18nRevision),
      confirmLabel: t('ssh.sshkeycard.3755f5', undefined, '删除', this.i18nRevision),
      destructive: true
    });
    if (confirmed && this.onDelete) { this.onDelete(this.sshKey.id); }
  }

  build() {
    Scroll() {
      Column() {
        // ========== 摘要区 ==========
        this.sectionHeader(t('ssh.sshkeymanagersheet.0a85be', undefined, '密钥信息', this.i18nRevision))
        Column() {
          // Legacy warning
          if (this.sshKey.isLegacyFormat()) {
            Row() {
              Text(t('ssh.sshkeymanagersheet.f6425b', undefined, '这把密钥是旧版本生成的格式，不能安装到主机或导出。请重新生成密钥，或导入 OpenSSH 格式的私钥。', this.i18nRevision))
                .fontSize(13).fontColor('#FF9500').fontFamily(this.font())
            }
            .width('100%').padding(10).borderRadius(8)
            .backgroundColor('#FF950015')
            .margin({ bottom: 10 })
          }

          // 类型 + 指纹
          Row() {
            Text(this.sshKey.isLegacyFormat() ? t('ssh.sshkeycard.b12cb4', undefined, '旧格式', this.i18nRevision) :
              (sshKeyTypePending(this.sshKey.privateKey, this.sshKey.publicKey) ? t('ssh.sshkeycard.cb4be1', undefined, '类型待识别', this.i18nRevision) : SshKey.typeLabel(this.sshKey.keyType)))
              .fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor(this.sshKey.isLegacyFormat() ? '#FFFFFF' : appUiOnAccentText(this.accentColor))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(6)
              .backgroundColor(this.sshKey.isLegacyFormat() ? '#FF9500' : this.accentColor)
            Blank()
            if (this.sshKey.locked) {
              SymbolGlyph($r('sys.symbol.ohos_lock')).fontSize(14).fontColor([appUiAccentInk(this.accentColor, this.pal().text)]).margin({ right: 8 })
            }
            if (this.sshKey.privateKeyEncrypted) {
              SymbolGlyph($r('sys.symbol.key_fill')).fontSize(14).fontColor([this.pal().text2]).margin({ right: 4 })
              Text(t('ssh.sshkeymanagersheet.41c482', undefined, '有密码', this.i18nRevision)).fontSize(13).fontColor(this.pal().text2).fontFamily(this.font())
            } else {
              Text(t('ssh.sshkeymanagersheet.7ad46d', undefined, '无密码', this.i18nRevision)).fontSize(13).fontColor(this.pal().text3).fontFamily(this.font())
            }
          }.width('100%').margin({ bottom: 8 })

          // 指纹
          if (this.sshKey.fingerprint !== '') {
            Text(this.sshKey.fingerprint)
              .fontSize(12).fontColor(this.pal().text2)
              .fontFamily('monospace').maxLines(2)
              .width('100%')
          }

          if (this.sshKey.comment !== '') {
            Text(this.sshKey.comment).fontSize(12).fontColor(this.pal().text3)
              .fontFamily(this.font()).margin({ top: 4 })
          }
        }
        .width('100%').padding(14).borderRadius(12)
        .backgroundColor(this.pal().card)
        .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
        .margin({ bottom: 16 })

        // ========== 基本信息区 ==========
        this.sectionHeader(t('ssh.sshkeymanagersheet.b122f8', undefined, '基本信息', this.i18nRevision))
        Column() {
          this._input(t('ssh.sshkeymanagersheet.1be7ae', undefined, '名称', this.i18nRevision), t('ssh.sshkeymanagersheet.d032a9', undefined, '如 myserver-key', this.i18nRevision), this.editLabel, (v: string) => { this.editLabel = v; })
          this._input(t('ssh.sshkeymanagersheet.e03614', undefined, '备注', this.i18nRevision), t('ssh.sshkeymanagersheet.1fcd39', undefined, '如 user@host.com', this.i18nRevision), this.editComment, (v: string) => { this.editComment = v; })

          Button(t('ssh.sshkeymanagersheet.60b4ae', undefined, '保存修改', this.i18nRevision))
            .width('100%').height(44).fontSize(14).fontWeight(FontWeight.Medium)
            .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor)).borderRadius(10)
            .enabled(!this.saving)
            .onClick(() => { this.saveBasicInfo(); })
        }
        .width('100%').padding(14).borderRadius(12)
        .backgroundColor(this.pal().card)
        .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
        .margin({ bottom: 16 })

        // ========== 私钥内容区 (仅标准格式) ==========
        if (!this.sshKey.isLegacyFormat()) {
          this.sectionHeader(t('ssh.sshkeymanagersheet.2e4c3b', undefined, '私钥内容', this.i18nRevision))
          Column() {
            Row() {
              Text(this.sshKey.privateKeyEncrypted ? t('ssh.sshkeymanagersheet.4e950d', undefined, '私钥设有密码，保存修改时需要输入密码', this.i18nRevision) : t('ssh.sshkeymanagersheet.50774b', undefined, '私钥未设密码', this.i18nRevision))
                .fontSize(11).fontColor(this.pal().text3).fontFamily(this.font())
                .layoutWeight(1).margin({ right: 8 })
              this._actionBtn(this.showPrivateKeyEditor ? t('ssh.sshkeymanagersheet.5d5815', undefined, '收起', this.i18nRevision) : t('ssh.sshkeymanagersheet.ec40d4', undefined, '编辑私钥', this.i18nRevision), () => {
                this.showPrivateKeyEditor = !this.showPrivateKeyEditor;
                if (this.showPrivateKeyEditor && this.editPrivateKey === '') {
                  this.editPrivateKey = this.sshKey.privateKey;
                }
              })
            }.width('100%').margin({ bottom: 8 })

            if (this.showPrivateKeyEditor) {
              TextArea({ placeholder: t('ssh.sshkeymanagersheet.c8d773', undefined, '粘贴 OpenSSH 格式私钥…', this.i18nRevision), text: this.editPrivateKey })
                .height(160)
                .backgroundColor(this.pal().surface).borderRadius(10)
                .fontColor(this.pal().text).placeholderColor(this.pal().text3)
                .fontFamily('monospace').fontSize(12)
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .width('100%')
                .onChange((v: string) => { this.editPrivateKey = v; this.editKeyError = ''; })

              if (this.sshKey.privateKeyEncrypted) {
                TextInput({ placeholder: t('ssh.sshkeymanagersheet.155d5d', undefined, '当前私钥密码（用于验证）', this.i18nRevision), text: this.editKeyPassphrase })
                  .type(InputType.Password).height(38)
                  .backgroundColor(this.pal().surface).borderRadius(8)
                  .fontColor(this.pal().text).placeholderColor(this.pal().text3)
                  .fontFamily(this.font()).fontSize(13)
                  .padding({ left: 10, right: 10 }).margin({ top: 8 })
                  .width('100%')
                  .onChange((v: string) => { this.editKeyPassphrase = v; this.editKeyError = ''; })
              }

              if (this.editKeyError !== '') {
                Text(this.editKeyError).fontSize(11).fontColor(this.pal().danger)
                  .fontFamily(this.font()).width('100%').margin({ top: 6 })
              }

              Button(t('ssh.sshkeymanagersheet.765335', undefined, '保存私钥', this.i18nRevision))
                .width('100%').height(40).fontSize(13).fontWeight(FontWeight.Medium)
                .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor)).borderRadius(8)
                .margin({ top: 10 }).enabled(!this.savingPrivateKey)
                .onClick(() => { this.savePrivateKey(); })
            }
          }
          .width('100%').padding(14).borderRadius(12)
          .backgroundColor(this.pal().card)
          .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .margin({ bottom: 16 })
        }

        // ========== 公钥区 (仅标准格式) ==========
        if (!this.sshKey.isLegacyFormat()) {
          this.sectionHeader(t('ssh.sshkeymanagersheet.b6965e', undefined, '公钥', this.i18nRevision))
          Column() {
            if (this.publicKeyMissing()) {
              Text(sshPublicKeyMissingHint()).fontSize(12).fontColor('#B66A00').lineHeight(18)
                .width('100%').padding(8).borderRadius(6).backgroundColor('#B66A0015').margin({ bottom: 8 })
            }
            if (this.showFullPublicKey && this.sshKey.publicKey !== '') {
              Text(this.sshKey.publicKey)
                .fontSize(11).fontColor(this.pal().text2)
                .fontFamily('monospace').maxLines(6)
                .padding(8).borderRadius(6)
                .backgroundColor(this.pal().surface)
                .width('100%').margin({ bottom: 8 })
            }

            // Wraps on a phone, where four buttons in one row would push 展开 out of the card.
            Flex({ wrap: FlexWrap.Wrap }) {
              this._actionBtn(t('ssh.sshkeymanagersheet.4edd1d', undefined, '复制', this.i18nRevision), () => { this.copyPublicKey(); })
              this._actionBtn(t('ssh.sshkeymanagersheet.0c039b', undefined, '安装到主机', this.i18nRevision), () => {
                if (this.publicKeyMissing()) {
                  appToast(sshPublicKeyMissingHint(), AppToastKind.ERROR, 3200);
                  return;
                }
                if (this.onInstallToHost) { this.onInstallToHost(this.sshKey); }
              })
              this._actionBtn(t('ssh.sshkeymanagersheet.a94337', undefined, '导出 .pub', this.i18nRevision), () => { this.exportPublicKey(); })
              this._actionBtn(this.showFullPublicKey ? t('ssh.sshkeymanagersheet.5d5815', undefined, '收起', this.i18nRevision) : t('ssh.sshkeymanagersheet.b0e248', undefined, '展开', this.i18nRevision), () => {
                this.showFullPublicKey = !this.showFullPublicKey;
              })
            }.width('100%')
          }
          .width('100%').padding(14).borderRadius(12)
          .backgroundColor(this.pal().card)
          .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .margin({ bottom: 16 })
        }

        // ========== 私钥保护区 (仅标准格式) ==========
        if (!this.sshKey.isLegacyFormat()) {
          this.sectionHeader(t('ssh.sshkeymanagersheet.f9e872', undefined, '私钥保护', this.i18nRevision))
          Column() {
            Row() {
              SymbolGlyph($r('sys.symbol.lock_fill'))
                .fontSize(16).fontColor([this.sshKey.privateKeyEncrypted ? this.pal().success : this.pal().text3])
              Text(this.sshKey.privateKeyEncrypted ? t('ssh.sshkeymanagersheet.536926', undefined, '已有密码保护', this.i18nRevision) : t('ssh.sshkeymanagersheet.eb0094', undefined, '未设置密码', this.i18nRevision))
                .fontSize(13).fontColor(this.pal().text).fontFamily(this.font())
                .margin({ left: 6 })
              Blank()
            }.width('100%').margin({ bottom: 10 })

            Row() {
              if (this.sshKey.privateKeyEncrypted) {
                this._actionBtn(t('ssh.sshkeymanagersheet.0ae20a', undefined, '修改密码', this.i18nRevision), () => {
                  if (this.onManagePassphrase) { this.onManagePassphrase(this.sshKey, false); }
                })
                this._actionBtn(t('ssh.sshkeymanagersheet.51ebe1', undefined, '移除密码', this.i18nRevision), () => {
                  appConfirm({
                    title: t('ssh.sshkeymanagersheet.91c667', undefined, '移除私钥密码？', this.i18nRevision),
                    message: t('ssh.sshkeymanagersheet.2ec772', undefined, '移除后，这把私钥不再需要密码就能使用。下一步需要输入当前密码确认。', this.i18nRevision),
                    confirmLabel: t('ssh.sshconnectionpreflightsheet.1fc1af', undefined, '继续', this.i18nRevision),
                    destructive: true
                  }).then((confirmed: boolean): void => {
                    if (confirmed && this.onManagePassphrase) { this.onManagePassphrase(this.sshKey, true); }
                  });
                })
              } else {
                this._actionBtn(t('ssh.sshkeymanagersheet.364ecf', undefined, '设置密码', this.i18nRevision), () => {
                  if (this.onManagePassphrase) { this.onManagePassphrase(this.sshKey, false); }
                })
              }
            }.width('100%')
          }
          .width('100%').padding(14).borderRadius(12)
          .backgroundColor(this.pal().card)
          .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .margin({ bottom: 16 })
        }

        // ========== 导出区 (仅标准格式) ==========
        if (!this.sshKey.isLegacyFormat()) {
          this.sectionHeader(t('ssh.sshkeymanagersheet.188896', undefined, '导出', this.i18nRevision))
          Column() {
            this._exportRow(t('ssh.sshkeymanagersheet.affbf0', undefined, '导出公钥文件', this.i18nRevision), '<name>.pub', () => { this.exportPublicKey(); })
            Divider().strokeWidth(0.5).color(this.pal().cardBorder).margin({ top: 8, bottom: 8 })
            this._exportRow(t('ssh.sshkeymanagersheet.5cf592', undefined, '导出私钥文件', this.i18nRevision),
              isOpenSshPrivateKeyText(this.sshKey.privateKey) ||
                sshPrivateKeyNeedsExportConversion(this.sshKey.privateKey, this.sshKey.privateKeyEncrypted) ?
                t('ssh.sshkeymanagersheet.9a2eeb', undefined, 'OpenSSH 格式', this.i18nRevision) : '<name>.pem',
              async () => { await this.exportPrivateKey(); })
          }
          .width('100%').padding(14).borderRadius(12)
          .backgroundColor(this.pal().card)
          .border({ width: 0.5, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .margin({ bottom: 16 })
        }

        // ========== 危险区 ==========
        this.sectionHeader('')
        Button() {
          Row() {
            SymbolGlyph($r('sys.symbol.ohos_trash')).fontSize(16).fontColor([this.pal().danger])
            Text(t('ssh.sshkeymanagersheet.678e4d', undefined, '删除此密钥', this.i18nRevision)).fontSize(14).fontColor(this.pal().danger)
              .fontWeight(FontWeight.Medium).fontFamily(this.font()).margin({ left: 6 })
          }
        }
        .width('100%').height(44)
        .backgroundColor(this.pal().card).borderRadius(10)
        .border({ width: 1, color: appUiTint(this.pal().danger, '44'), style: BorderStyle.Solid })
        .onClick(() => { this.deleteKey(); })

        // Passphrase sub-sheet
        Blank().height(4)
      }
      .width('100%')
    }
    .scrollBar(BarState.Off).edgeEffect(EdgeEffect.Spring)
    .constraintSize({ maxHeight: this.scrollMaxHeight() })
    .width('100%')
  }

  // ====== Builders ======
  @Builder sectionHeader(title: string) {
    if (title !== '') {
      Text(title).fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor(this.pal().text3).fontFamily(this.font())
        .margin({ bottom: 10 })
    }
  }

  @Builder _input(l: string, h: string, v: string, cb: (v: string) => void) {
    Column() {
      Text(l).fontSize(13).fontColor(this.pal().text2).margin({ bottom: 4 }).fontFamily(this.font())
      TextInput({ placeholder: h, text: v }).height(42).backgroundColor(this.pal().surface).borderRadius(10)
        .fontColor(this.pal().text).placeholderColor(this.pal().text3).fontFamily(this.font())
        .fontSize(14).padding({ left: 12, right: 12 }).onChange(cb)
    }.width('100%').margin({ bottom: 10 })
  }

  @Builder _actionBtn(label: string, onClick: () => void) {
    Button(label).fontSize(13)
      .height(36).padding({ left: 12, right: 12 })
      .backgroundColor(this.pal().surface).fontColor(appUiAccentInk(this.accentColor, this.pal().text))
      .borderRadius(8).margin({ right: 6, bottom: 6 })
      .onClick(onClick)
  }

  @Builder _exportRow(label: string, hint: string, onClick: () => void) {
    Row() {
      Column() {
        Text(label).fontSize(14).fontColor(this.pal().text).fontFamily(this.font())
        Text(hint).fontSize(11).fontColor(this.pal().text3)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)

      Button(t('ssh.sshkeymanagersheet.188896', undefined, '导出', this.i18nRevision)).fontSize(13).height(34).padding({ left: 14, right: 14 })
        .backgroundColor(this.accentColor).fontColor(appUiOnAccentText(this.accentColor)).borderRadius(8)
        .onClick(onClick)
    }.width('100%').padding({ top: 4, bottom: 4 })
  }
}

/**
 * Passphrase 子组件 (在管理 Sheet 内部使用)
 */
@Component
export struct SshKeyPassphraseSubSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop sshKey: SshKey;
  /** 移除密码: only the current password is asked for. */
  @Prop removeMode: boolean = false;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  onComplete?: (newPrivateKey: string, newEncrypted: boolean) => void;
  /** Whether a passphrase has been typed (the page asks before throwing it away). */
  onDirtyChange?: (dirty: boolean) => void;

  @State @Watch('reportDirty') oldPass: string = '';
  @State @Watch('reportDirty') newPass: string = '';
  @State @Watch('reportDirty') confirmPass: string = '';
  private typedDirty: boolean = false;
  @State saving: boolean = false;
  private submission: number = 0;
  private active: boolean = false;

  aboutToAppear(): void { this.active = true; }

  aboutToDisappear(): void {
    this.active = false;
    this.submission++;
    this.saving = false;
    this.oldPass = '';
    this.newPass = '';
    this.confirmPass = '';
  }

  private reportDirty(): void {
    const dirty: boolean = this.oldPass !== '' || this.newPass !== '' || this.confirmPass !== '';
    if (dirty !== this.typedDirty) {
      this.typedDirty = dirty;
      if (this.onDirtyChange) { this.onDirtyChange(dirty); }
    }
  }
  @State showOldPass: boolean = false;
  @State showNewPass: boolean = false;
  @State error: string = '';
  private loader: ExtensionLoader = ExtensionLoader.getInstance();

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string { return AppTheme.fontFamily; }

  private async submit(): Promise<void> {
    if (this.saving || !this.active) { return; }
    this.error = '';

    // 验证
    if (!this.removeMode && this.newPass !== this.confirmPass) {
      this.error = t('ssh.sshkeymanagersheet.d0b9c5', undefined, '两次输入的新密码不一致', this.i18nRevision);
      return;
    }
    if (!this.removeMode && this.newPass === '') {
      this.error = t('ssh.sshkeymanagersheet.23ba22', undefined, '请输入新密码', this.i18nRevision);
      return;
    }
    if (this.sshKey.privateKeyEncrypted && this.oldPass === '') {
      this.error = t('ssh.sshkeymanagersheet.4b0b00', undefined, '请输入当前密码', this.i18nRevision);
      return;
    }

    const oldPass: string = this.sshKey.privateKeyEncrypted ? this.oldPass : '';
    const removeMode: boolean = this.removeMode;
    const newPass: string = removeMode ? '' : this.newPass;
    const confirmation: string = this.confirmPass;

    const keyId: string = this.sshKey.id;
    const privateKey: string = this.sshKey.privateKey;
    const account: AccountSessionCoordinator = AccountSessionCoordinator.getInstance();
    const scope = account.currentScope();
    const request: number = ++this.submission;
    this.saving = true;
    const result: string = await this.loader.changeSshPrivateKeyPassphraseAsync(privateKey, oldPass, newPass);
    if (this.submission !== request || !this.active) { return; }
    this.saving = false;
    const currentScope = account.currentScope();
    if (currentScope.ownerScopeId !== scope.ownerScopeId || currentScope.generation !== scope.generation ||
      this.sshKey.id !== keyId || this.sshKey.privateKey !== privateKey || this.removeMode !== removeMode ||
      (this.sshKey.privateKeyEncrypted && this.oldPass !== oldPass) ||
      (!removeMode && (this.newPass !== newPass || this.confirmPass !== confirmation))) { return; }

    if (result === '' || result.length < 20) {
      this.error = t('ssh.sshkeymanagersheet.88cae6', undefined, '密码修改失败。', this.i18nRevision) +
        (this.sshKey.privateKeyEncrypted ? t('ssh.sshkeymanagersheet.235132', undefined, '请确认旧密码是否正确。', this.i18nRevision) : t('ssh.sshkeymanagersheet.a7e79b', undefined, '请重试。', this.i18nRevision));
      return;
    }

    if (this.onComplete) {
      this.onComplete(result, newPass !== '');
    }
  }

  build() {
    Column() {
      if (this.sshKey.privateKeyEncrypted) {
        this._pwField(t('ssh.sshkeymanagersheet.33abf7', undefined, '当前密码', this.i18nRevision), t('ssh.sshkeymanagersheet.616c7a', undefined, '输入现有密码', this.i18nRevision), this.oldPass,
          this.showOldPass, (v: string) => { this.oldPass = v; },
          () => { this.showOldPass = !this.showOldPass; })
      }

      if (!this.removeMode) {
        this._pwField(t('ssh.sshkeymanagersheet.d22c9c', undefined, '新密码', this.i18nRevision), t('ssh.sshkeymanagersheet.743012', undefined, '输入新密码', this.i18nRevision), this.newPass,
          this.showNewPass, (v: string) => { this.newPass = v; },
          () => { this.showNewPass = !this.showNewPass; })
        this._pwField(t('ssh.sshkeymanagersheet.d4477a', undefined, '确认新密码', this.i18nRevision), t('ssh.sshkeymanagersheet.e03274', undefined, '再次输入新密码', this.i18nRevision), this.confirmPass,
          false, (v: string) => { this.confirmPass = v; }, undefined)
      }

      if (this.error !== '') {
        Text(this.error).fontSize(12).fontColor(this.pal().danger)
          .fontFamily(this.font()).width('100%').margin({ top: 8, bottom: 8 })
      }

      Button(this.removeMode ? t('ssh.sshkeymanagersheet.51ebe1', undefined, '移除密码', this.i18nRevision) : this.sshKey.privateKeyEncrypted ? t('ssh.sshkeymanagersheet.0ae20a', undefined, '修改密码', this.i18nRevision) : t('ssh.sshkeymanagersheet.364ecf', undefined, '设置密码', this.i18nRevision))
        .width('100%').height(40).fontSize(14).fontWeight(FontWeight.Medium)
        .backgroundColor(this.removeMode ? this.pal().danger : this.accentColor)
        .fontColor(this.removeMode ? '#FFFFFF' : appUiOnAccentText(this.accentColor)).borderRadius(10)
        .margin({ top: 12 })
        .enabled(!this.saving)
        .onClick((): void => { void this.submit(); })

      if (this.removeMode) {
        Text(t('ssh.sshkeymanagersheet.305672', undefined, '移除后，这把私钥不再需要密码就能使用', this.i18nRevision))
          .fontSize(11).fontColor(this.pal().text3).fontFamily(this.font())
          .margin({ top: 8 }).width('100%').textAlign(TextAlign.Center)
      }
    }
  }

  @Builder _pwField(l: string, h: string, v: string, show: boolean,
                     onChange: (v: string) => void, onEye?: (() => void) | undefined) {
    Column() {
      Text(l).fontSize(11).fontColor(this.pal().text2).margin({ bottom: 4 }).fontFamily(this.font())
      Row() {
        TextInput({ placeholder: h, text: v })
          .type(show ? InputType.Normal : InputType.Password)
          .height(38).backgroundColor(this.pal().surface).borderRadius(8)
          .fontColor(this.pal().text).placeholderColor(this.pal().text3)
          .fontFamily(this.font()).fontSize(13).layoutWeight(1)
          .padding({ left: 10, right: 10 })
          .onChange(onChange)
        if (onEye) {
          SymbolGlyph(show ? $r('sys.symbol.eye_slash') : $r('sys.symbol.eye'))
            .fontSize(16).fontColor([this.pal().text3])
            .margin({ left: 8 })
            .onClick(onEye)
        }
      }.width('100%')
    }.width('100%').margin({ bottom: 10 })
  }
}
