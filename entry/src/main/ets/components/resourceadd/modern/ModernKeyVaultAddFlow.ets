import { LiquidCheck } from '../../ui/LiquidCheckbox';
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI';
import { SshKey, SshKeyType } from '../../../model/SshKey';
import { TotpEntry, TotpAlgorithm } from '../../../model/TotpEntry';
import { KeyVaultService, TotpBatchAddResult } from '../../../services/KeyVaultService';
import { SshKeyImportService, SshKeyImportResult } from '../../../services/SshKeyImportService';
import { TotpImportService, TotpImportResult, totpImportFromMigrationUri } from '../../../services/TotpImportService';
import { isOtpAuthMigrationUri } from '../../../services/TotpMigrationPayloadParser';
import { TotpEngine } from '../../../services/TotpEngine';
import { ExtensionLoader } from '../../../services/ExtensionLoader';
import { AccountSessionCoordinator } from '../../../services/AccountSessionCoordinator';
import { GeneratedSshKeyPair, SshPrivateKeyInfo } from '../../../types/rdpnapi';
import { AppMotion, Palette, themePalette } from '../../../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../../../common/AppTokens';
import { ResourceFabPicker } from '../ResourceFabPicker';
import { QrCodeScanner } from '../../QrCodeScanner';
import { appUiButtonFill, appUiLayer } from '../../../common/AppUiColorPolicy';
import { SlidingSegment, SlidingSegmentTone } from '../../SlidingSegment';
import { HostAddHeader } from '../../hostadd/HostAddHeader';
import { AppBanner, AppBannerKind } from '../../ui/AppBanner';
import { AppButton, AppButtonSize } from '../../ui/AppButton';
import { AppFormField } from '../../ui/AppFormField';
import { AppToastKind, appToast } from '../../ui/AppFeedback';
import { normalizeTotpSecret, totpSecretProblem } from '../../../services/KeyVaultFormPolicy';
import { beginKeyVaultExternalPicker, endKeyVaultExternalPicker } from '../../../services/KeyVaultPickerGuard';
import { t, I18N_STORAGE_REVISION_KEY } from '../../../services/i18n/I18nService';

/** Import rows fade in one after another, the first few only (a long file should not wait). */
const IMPORT_STAGGER_ROWS: number = 8;
/** Multi-line inputs: a PEM private key, an otpauth URI. */
const KEY_AREA_HEIGHT: number = 150;
const URI_AREA_HEIGHT: number = 120;

/** A new step slides in from the side and fades up; the old one goes at once, so the two never stack. */
function keyVaultStepTransition(): TransitionEffect {
  if (AppMotion.reduced()) { return TransitionEffect.OPACITY.animation({ duration: 0 }); }
  return TransitionEffect.asymmetric(
    TransitionEffect.OPACITY.animation({ duration: AppMotion.standard, curve: AppMotion.easeEnter })
      .combine(TransitionEffect.translate({ x: AppSpace.xxxl }).animation({ curve: AppMotion.springStandard() })),
    TransitionEffect.OPACITY.animation({ duration: 0 })
  );
}

@Component
export struct ModernKeyVaultAddFlow {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageLink('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @Prop resourceKind: string = 'ssh_key';
  onClose: () => void = (): void => {};
  onSaved: (resourceId: string) => void = (_resourceId: string): void => {};

  @State step: string = 'method';
  @State busy: boolean = false;
  @State errorText: string = '';
  @State @Watch('reportDirty') label: string = '';
  @State @Watch('reportDirty') comment: string = '';
  @State @Watch('reportDirty') privateKeyText: string = '';
  @State @Watch('reportDirty') importedFileName: string = '';
  @State importedKey: SshKey | null = null;
  @State keyType: number = SshKeyType.ED25519;
  @State rsaBits: number = 4096;
  @State @Watch('reportDirty') passphrase: string = '';
  /** A new key's passphrase is typed twice: a typo would leave a key nobody can unlock. */
  @State passphraseConfirm: string = '';
  /** The window's height (from the page), so a long step scrolls instead of hiding its button. */
  @Prop viewportHeight: number = 0;
  @State @Watch('reportDirty') generatedKey: SshKey | null = null;
  @State @Watch('reportDirty') issuer: string = '';
  @State @Watch('reportDirty') account: string = '';
  @State @Watch('reportDirty') secret: string = '';
  @State @Watch('reportDirty') otpUri: string = '';
  @State digits: number = 6;
  @State period: number = 30;
  @State algorithm: number = TotpAlgorithm.SHA1;
  @State @Watch('reportDirty') importEntries: TotpEntry[] = [];
  @State selectedImportIds: string[] = [];
  @State importFileName: string = '';
  @State importFormat: string = '';
  /** Which multi-line input has the keyboard ('key', 'uri' or ''), for its accent edge. */
  @State private focusedArea: string = '';
  @State private hoverImportId: string = '';
  @State private pressImportId: string = '';

  private kvs = KeyVaultService.getInstance();
  private sshImporter = new SshKeyImportService();
  private totpImporter = new TotpImportService();
  private loader = ExtensionLoader.getInstance();

  private pal(): Palette { return themePalette(this.theme, this.accentColor); }

  /** Whether anything was entered (the page asks before throwing it away). */
  onDirtyChange: (dirty: boolean) => void = (_dirty: boolean): void => {};
  private draftBaseline: string = '';
  private draftDirty: boolean = false;
  private sshRequestGeneration: number = 0;
  private sshPreviewOwner: string = '';
  private sshPreviewGeneration: number = 0;
  /** An import file's first entry per secret: later copies of the same account are skipped. */
  private importFirstIdBySecret: Map<string, string> = new Map<string, string>();

  aboutToAppear(): void {
    this.reset();
    this.draftBaseline = this.draftSnapshot();
  }

  aboutToDisappear(): void {
    this.sshRequestGeneration++;
    this.busy = false;
    this.privateKeyText = '';
    this.passphrase = '';
    this.passphraseConfirm = '';
    this.importedKey = null;
    this.generatedKey = null;
  }

  private draftSnapshot(): string {
    return JSON.stringify([this.label, this.comment, this.privateKeyText, this.importedFileName, this.passphrase,
      this.generatedKey !== null, this.issuer, this.account, this.secret, this.otpUri, this.importEntries.length]);
  }

  private reportDirty(): void {
    if (this.draftBaseline === '') { return; }
    const dirty: boolean = this.draftSnapshot() !== this.draftBaseline;
    if (dirty !== this.draftDirty) {
      this.draftDirty = dirty;
      this.onDirtyChange(dirty);
    }
  }

  private reset(): void {
    this.sshRequestGeneration++;
    this.sshPreviewOwner = '';
    this.sshPreviewGeneration = 0;
    this.step = 'method'; this.busy = false; this.errorText = '';
    this.label = ''; this.comment = ''; this.privateKeyText = ''; this.importedFileName = '';
    this.importedKey = null; this.keyType = SshKeyType.ED25519; this.rsaBits = 4096;
    this.passphrase = ''; this.passphraseConfirm = ''; this.generatedKey = null;
    this.issuer = ''; this.account = ''; this.secret = ''; this.otpUri = '';
    this.digits = 6; this.period = 30; this.algorithm = TotpAlgorithm.SHA1;
    this.importEntries = []; this.selectedImportIds = []; this.importFileName = ''; this.importFormat = '';
    this.importFirstIdBySecret = new Map<string, string>();
  }

  private goBack(): void {
    this.sshRequestGeneration++;
    if (this.resourceKind === 'ssh_key') { this.busy = false; }
    this.errorText = '';
    if (this.step === 'ssh-preview') { this.step = 'method'; this.privateKeyText = ''; this.importedKey = null; }
    else if (this.step === 'ssh-generate-preview') { this.step = 'ssh-generate'; this.generatedKey = null; }
    else if (this.step === 'totp-file-preview') { this.step = 'method'; this.importEntries = []; this.selectedImportIds = []; }
    else { this.step = 'method'; }
  }

  private selectMethod(option: string): void {
    this.errorText = '';
    if (this.resourceKind === 'ssh_key') {
      if (option === 'file') { void this.pickSshFile(); }
      else if (option === 'generate') { this.step = 'ssh-generate'; }
      else { this.step = 'ssh-paste'; }
      return;
    }
    if (option === 'scan') { this.step = 'totp-scan'; }
    else if (option === 'file') { void this.pickTotpFile(); }
    else if (option === 'uri') { this.step = 'totp-uri'; }
    else { this.step = 'totp-manual'; }
  }

  private async runSshWork(work: (current: () => boolean) => Promise<void>): Promise<void> {
    if (this.busy) { return; }
    const request: number = ++this.sshRequestGeneration;
    const account: AccountSessionCoordinator = AccountSessionCoordinator.getInstance();
    const scope = account.currentScope();
    const current = (): boolean => {
      const now = account.currentScope();
      return this.sshRequestGeneration === request &&
        now.ownerScopeId === scope.ownerScopeId && now.generation === scope.generation;
    };
    this.busy = true;
    this.errorText = '';
    try { await work(current); }
    finally { if (this.sshRequestGeneration === request) { this.busy = false; } }
  }

  private rememberSshPreviewAccount(): void {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    this.sshPreviewOwner = scope.ownerScopeId;
    this.sshPreviewGeneration = scope.generation;
  }

  private sshPreviewAccountCurrent(): boolean {
    const scope = AccountSessionCoordinator.getInstance().currentScope();
    return this.sshPreviewOwner === scope.ownerScopeId && this.sshPreviewGeneration === scope.generation;
  }

  private async pickSshFile(): Promise<void> {
    await this.runSshWork(async (current: () => boolean): Promise<void> => {
      const result: SshKeyImportResult | null = await this.sshImporter.pickAndInspect();
      if (!current() || result === null) { return; }
      if (!result.ok || result.key === null) {
        this.errorText = result.error || t('keyvault_crypto.modernkeyvaultaddflow.b47b15', undefined, '私钥文件不可用', this.i18nRevision);
        return;
      }
      this.rememberSshPreviewAccount();
      this.importedKey = result.key;
      this.importedFileName = result.fileName;
      this.privateKeyText = result.key.privateKey;
      this.label = result.key.label;
      this.keyType = result.key.keyType;
      this.step = 'ssh-preview';
    });
  }

  private async inspectPastedKey(): Promise<void> {
    await this.runSshWork(async (current: () => boolean): Promise<void> => {
      const input: string = this.privateKeyText;
      const result = await this.sshImporter.inspectText(
        this.label.trim() || t('keyvault_crypto.modernkeyvaultaddflow.2dd123', undefined, '粘贴的私钥', this.i18nRevision),
        input);
      if (!current() || this.privateKeyText !== input) { return; }
      if (!result.ok || result.key === null) {
        this.errorText = result.error || t('keyvault_crypto.modernkeyvaultaddflow.543c44', undefined, '私钥不可用', this.i18nRevision);
        return;
      }
      this.rememberSshPreviewAccount();
      this.importedKey = result.key;
      this.keyType = result.key.keyType;
      this.step = 'ssh-preview';
    });
  }

  private async saveImportedKey(): Promise<void> {
    if (!this.sshPreviewAccountCurrent()) { return; }
    if (this.importedKey === null || this.label.trim().length === 0) {
      this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.353441', undefined, '请输入密钥名称', this.i18nRevision);
      return;
    }
    const key = SshKey.fromJSON(this.importedKey.toJSON());
    key.id = SshKey.generateId();
    key.label = this.label.trim();
    key.comment = this.comment.trim();
    await this.runSshWork(async (current: () => boolean): Promise<void> => {
      const passphrase: string = this.passphrase;
      if (key.privateKeyEncrypted && passphrase.length > 0) {
        const info: SshPrivateKeyInfo = await this.loader.inspectSshPrivateKeyAsync(key.privateKey, passphrase);
        if (!current() || this.passphrase !== passphrase ||
          this.label.trim() !== key.label || this.comment.trim() !== key.comment) { return; }
        if (!info.ok) {
          this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.65fa51', undefined, '密钥密码不正确，无法验证私钥', this.i18nRevision);
          return;
        }
        key.publicKey = info.publicKeyOpenSsh;
        key.fingerprint = info.fingerprintSha256;
      }
      if (!current()) { return; }
      if (!this.kvs.addSshKey(key)) {
        this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.cc1503', undefined, '密钥保存失败', this.i18nRevision);
        return;
      }
      this.finish(key.id, t('keyvault_crypto.modernkeyvaultaddflow.f97650', undefined, 'SSH 密钥已保存', this.i18nRevision));
    });
  }

  private async generateKey(): Promise<void> {
    if (this.busy) { return; }
    if (this.label.trim().length === 0) {
      this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.353441', undefined, '请输入密钥名称', this.i18nRevision);
      return;
    }
    if (this.passphrase !== '' && this.passphrase !== this.passphraseConfirm) {
      this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.dc980f', undefined, '两次输入的密钥密码不一致', this.i18nRevision);
      return;
    }
    const key = new SshKey();
    key.id = SshKey.generateId();
    key.label = this.label.trim();
    key.comment = this.comment.trim();
    key.keyType = this.keyType as SshKeyType;
    key.privateKeyEncrypted = this.passphrase.length > 0;
    key.formatVersion = 1;
    const rsa: boolean = key.keyType === SshKeyType.RSA;
    await this.runSshWork(async (current: () => boolean): Promise<void> => {
      const bits: number = rsa ? this.rsaBits : 256;
      const passphrase: string = this.passphrase;
      const confirmation: string = this.passphraseConfirm;
      const result: GeneratedSshKeyPair = await this.loader.generateSshKeyPairAsync(
        rsa ? 'rsa' : 'ed25519', bits, key.comment, passphrase);
      if (!current() || this.keyType !== key.keyType || (rsa && this.rsaBits !== bits) ||
        this.label.trim() !== key.label || this.comment.trim() !== key.comment ||
        this.passphrase !== passphrase || this.passphraseConfirm !== confirmation) { return; }
      if (!result.ok) {
        this.errorText = result.error || t('keyvault_crypto.modernkeyvaultaddflow.cba4ea', undefined, '密钥生成失败', this.i18nRevision);
        return;
      }
      this.rememberSshPreviewAccount();
      key.privateKey = result.privateKeyPem;
      key.publicKey = result.publicKeyOpenSsh;
      key.fingerprint = result.fingerprintSha256;
      this.generatedKey = key;
      this.step = 'ssh-generate-preview';
    });
  }

  private saveGeneratedKey(): void {
    if (this.generatedKey === null || !this.sshPreviewAccountCurrent()) { return; }
    const key = SshKey.fromJSON((this.generatedKey as SshKey).toJSON());
    if (!this.kvs.addSshKey(key)) {
      this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.cc1503', undefined, '密钥保存失败', this.i18nRevision);
      return;
    }
    this.finish(key.id, t('keyvault_crypto.modernkeyvaultaddflow.de76ee', undefined, 'SSH 密钥已生成并保存', this.i18nRevision));
  }

  private parseOtpUri(): void {
    if (isOtpAuthMigrationUri(this.otpUri)) {
      const migrated: TotpImportResult = totpImportFromMigrationUri(this.otpUri.trim());
      if (!migrated.ok) { this.errorText = migrated.error; return; }
      this.showTotpImportPreview(migrated);
      return;
    }
    const entry = TotpEngine.parseOtpAuthUri(this.otpUri.trim());
    if (entry === null) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.7ce634', undefined, 'otpauth URI 无效，请检查格式', this.i18nRevision); return; }
    this.issuer = entry.issuer; this.account = entry.account; this.secret = entry.secret;
    this.digits = entry.digits; this.period = entry.period; this.algorithm = entry.algorithm;
    this.step = 'totp-manual'; this.errorText = '';
  }

  private onQrScanned(entry: TotpEntry): void {
    this.issuer = entry.issuer; this.account = entry.account; this.secret = entry.secret;
    this.digits = entry.digits; this.period = entry.period; this.algorithm = entry.algorithm;
    this.step = 'totp-manual'; this.errorText = '';
  }

  private saveTotp(): void {
    const normalized = normalizeTotpSecret(this.secret);
    if (this.issuer.trim().length === 0) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.327983', undefined, '请填写发行方，例如 GitHub', this.i18nRevision); return; }
    // The same rule as the classic form (KeyVaultFormPolicy): stored secrets compared normalized.
    const problem: string = totpSecretProblem(normalized, this.existingSecrets());
    if (problem !== '') { this.errorText = problem; return; }
    const entry = new TotpEntry(); entry.id = TotpEntry.generateId(); entry.issuer = this.issuer.trim();
    entry.account = this.account.trim(); entry.secret = normalized; entry.digits = this.digits;
    entry.period = this.period; entry.algorithm = this.algorithm as TotpAlgorithm;
    if (!this.kvs.addTotpEntry(entry)) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.95bdba', undefined, '2FA 保存失败', this.i18nRevision); return; }
    this.finish(entry.id, t('keyvault_crypto.modernkeyvaultaddflow.3ffa2e', undefined, '2FA 验证器已保存', this.i18nRevision));
  }

  private async pickTotpFile(): Promise<void> {
    if (this.busy) { return; }
    this.busy = true; this.errorText = '';
    beginKeyVaultExternalPicker();
    let result: TotpImportResult | null = null;
    try {
      result = await this.totpImporter.pickAndParse();
    } finally {
      endKeyVaultExternalPicker();
      this.busy = false;
    }
    if (result === null) { return; }
    this.showTotpImportPreview(result);
  }

  /** File imports and Google Authenticator migration codes share one selectable preview. */
  private showTotpImportPreview(result: TotpImportResult): void {
    if (!result.ok) { this.errorText = result.error; return; }
    this.errorText = '';
    const existing: string[] = this.existingSecrets();
    const valid: TotpEntry[] = [];
    for (let i = 0; i < result.entries.length; i++) {
      const entry = result.entries[i];
      const secret: string = normalizeTotpSecret(entry.secret);
      const duplicate = existing.indexOf(secret) >= 0 ||
        valid.find((item: TotpEntry): boolean => normalizeTotpSecret(item.secret) === secret) !== undefined;
      if (!duplicate && totpSecretProblem(secret, []) === '') { valid.push(entry); }
    }
    const firstIds: Map<string, string> = new Map<string, string>();
    result.entries.forEach((entry: TotpEntry): void => {
      const secret: string = normalizeTotpSecret(entry.secret);
      if (!firstIds.has(secret)) { firstIds.set(secret, entry.id); }
    });
    this.importFirstIdBySecret = firstIds;
    this.importEntries = result.entries; this.selectedImportIds = valid.map((entry: TotpEntry): string => entry.id);
    this.importFileName = result.fileName; this.importFormat = result.format; this.step = 'totp-file-preview';
    if (valid.length === 0) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.ceba9a', undefined, '文件中的账户均已存在或无效', this.i18nRevision); }
  }

  private isImportSelected(id: string): boolean { return this.selectedImportIds.includes(id); }
  private existingSecrets(): string[] {
    return this.kvs.getAllTotpEntries().map((entry: TotpEntry): string => normalizeTotpSecret(entry.secret));
  }
  private isExistingSecret(secret: string): boolean {
    return this.existingSecrets().indexOf(normalizeTotpSecret(secret)) >= 0;
  }
  /** Why a file entry will not be imported, or '' when it can be. */
  private importSkipReason(entry: TotpEntry): string {
    if (this.isExistingSecret(entry.secret)) { return t('keyvault_crypto.modernkeyvaultaddflow.e07e12', undefined, '已存在，将跳过', this.i18nRevision); }
    const secret: string = normalizeTotpSecret(entry.secret);
    if (totpSecretProblem(secret, []) !== '') { return t('keyvault_crypto.modernkeyvaultaddflow.3da23d', undefined, '密钥格式无效，将跳过', this.i18nRevision); }
    // The same account twice in one file: the first copy is imported.
    const firstId: string | undefined = this.importFirstIdBySecret.get(secret);
    if (firstId !== undefined && firstId !== entry.id) { return t('keyvault_crypto.modernkeyvaultaddflow.390325', undefined, '与文件中前一条重复，将跳过', this.i18nRevision); }
    return '';
  }
  private toggleImport(entry: TotpEntry): void {
    if (this.importSkipReason(entry) !== '') { return; }
    if (this.isImportSelected(entry.id)) {
      this.selectedImportIds = this.selectedImportIds.filter((id: string): boolean => id !== entry.id);
    } else { this.selectedImportIds = this.selectedImportIds.concat([entry.id]); }
  }

  private saveImportedTotp(): void {
    const pending: TotpEntry[] = [];
    for (let i = 0; i < this.importEntries.length; i++) {
      const source = this.importEntries[i];
      if (!this.isImportSelected(source.id) || this.importSkipReason(source) !== '') { continue; }
      const entry = TotpEntry.fromJSON(source.toJSON()); entry.id = TotpEntry.generateId();
      entry.secret = normalizeTotpSecret(entry.secret);
      pending.push(entry);
    }
    if (pending.length === 0) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.c6137c', undefined, '没有可保存的账户', this.i18nRevision); return; }
    const result: TotpBatchAddResult = this.kvs.addTotpEntries(pending);
    if (result.savedIds.length === 0) { this.errorText = t('keyvault_crypto.modernkeyvaultaddflow.885afd', undefined, '账户导入失败，请稍后重试', this.i18nRevision); return; }
    const detail = result.failedCount > 0 ? t('common.punct.comma_sep', undefined, '，', this.i18nRevision) + result.failedCount.toString() + t('keyvault_crypto.modernkeyvaultaddflow.3c438a', undefined, ' 个失败', this.i18nRevision) : '';
    this.finish(result.savedIds[0], t('keyvault_crypto.modernkeyvaultaddflow.b3099a', undefined, '已导入 ', this.i18nRevision) + result.savedIds.length.toString() + t('keyvault_crypto.modernkeyvaultaddflow.419e1c', undefined, ' 个 2FA 账户', this.i18nRevision) + detail);
  }

  private stepMaxHeight(): number {
    return this.viewportHeight > 0 ? Math.max(260, Math.round(this.viewportHeight * 0.88) - 40) : 640;
  }

  private finish(id: string, message: string): void {
    appToast(message, AppToastKind.SUCCESS);
    this.onSaved(id); this.onClose(); this.reset();
  }

  /** Input steps are 1 of 2; the confirm steps (and an import that skipped typing) are 2 of 2. */
  private stepNumber(): number {
    return this.step === 'ssh-preview' || this.step === 'ssh-generate-preview' || this.step === 'totp-manual' ||
      this.step === 'totp-file-preview' ? 2 : 1;
  }

  private focusRing(): FocusBoxStyle {
    return {
      margin: LengthMetrics.vp(AppStroke.focus),
      strokeColor: ColorMetrics.resourceColor(appUiButtonFill(this.accentColor)),
      strokeWidth: LengthMetrics.vp(AppStroke.focus)
    };
  }

  /** The edge of a multi-line input: accent while typing in it. */
  private areaEdge(id: string): string {
    return this.focusedArea === id ? appUiButtonFill(this.accentColor) : 'rgba(0,0,0,0)';
  }

  @Builder private header(title: string, subtitle: string) {
    HostAddHeader({
      title: title,
      step: this.stepNumber(),
      steps: 2,
      stepName: subtitle,
      backLabel: t('keyvault_crypto.modernkeyvaultaddflow.ea43b5', undefined, '返回上一步', this.i18nRevision),
      onBack: (): void => { this.goBack(); },
      // The page may ask first and keep the flow open, so nothing is cleared here (a new flow starts empty).
      onClose: (): void => { this.onClose(); }
    })
  }

  /** A small caption above a pick-one slider, so 6 位 / 30 秒 say what they set. */
  @Builder private segmentTitle(title: string) {
    Text(title).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
      .width('100%').margin({ bottom: AppSpace.sm }).accessibilityLevel('no')
  }

  @Builder private error() {
    if (this.errorText.length > 0) {
      Column() {
        AppBanner({ kind: AppBannerKind.ERROR, message: this.errorText })
      }.width('100%').margin({ bottom: AppSpace.lg }).transition(AppMotion.slideUpTransition(AppSpace.md))
    }
  }

  @Builder private sshPaste() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.6cf50b', undefined, '粘贴私钥', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.f8dc35', undefined, '检查私钥后再保存到保险库', this.i18nRevision))
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.e16e03', undefined, '密钥名称', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.9338a6', undefined, '例如：生产服务器', this.i18nRevision), value: this.label,
        onChange: (value: string): void => { this.label = value; } })
      Column({ space: AppSpace.sm }) {
        Text(t('keyvault_crypto.modernkeyvaultaddflow.d45209', undefined, '私钥', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium).fontColor(this.pal().text2)
          .width('100%').accessibilityLevel('no')
        TextArea({ placeholder: t('keyvault_crypto.modernkeyvaultaddflow.0015de', undefined, '粘贴 OpenSSH、PEM 或 PKCS#8 私钥', this.i18nRevision), text: this.privateKeyText })
          .height(KEY_AREA_HEIGHT).borderRadius(AppRadius.md).backgroundColor(this.pal().surface)
          .fontSize(AppType.caption.size).fontFamily('monospace')
          .fontColor(this.pal().text).placeholderColor(this.pal().text3).padding(AppSpace.lg)
          .caretColor(appUiButtonFill(this.accentColor))
          .border({ width: AppStroke.thin, color: this.areaEdge('key') })
          .accessibilityDescription(t('keyvault_crypto.modernkeyvaultaddflow.d45209', undefined, '私钥', this.i18nRevision))
          .onFocus((): void => { this.focusedArea = 'key'; })
          .onBlur((): void => { if (this.focusedArea === 'key') { this.focusedArea = ''; } })
          .onChange((value: string): void => { this.privateKeyText = value; })
      }.width('100%')
    }.width('100%').margin({ bottom: AppSpace.lg })
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.d56341', undefined, '检查私钥', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      onTap: (): void => { void this.inspectPastedKey(); } })
  }

  @Builder private sshPreview() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.419483', undefined, '确认 SSH 密钥', this.i18nRevision), this.importedFileName.length > 0 ? this.importedFileName : t('keyvault_crypto.modernkeyvaultaddflow.711ab5', undefined, '私钥检查通过', this.i18nRevision))
    Column({ space: AppSpace.xs }) {
      Text(t('keyvault_crypto.modernkeyvaultaddflow.3eccad', undefined, '密钥类型 · ', this.i18nRevision) + SshKey.typeLabel(this.keyType as SshKeyType)).fontSize(AppType.body.size)
        .fontWeight(AppWeight.medium).fontColor(this.pal().text)
      Text(this.importedKey !== null && (this.importedKey as SshKey).privateKeyEncrypted ? t('keyvault_crypto.modernkeyvaultaddflow.a7e907', undefined, '已使用密码加密', this.i18nRevision) : t('keyvault_crypto.modernkeyvaultaddflow.9854bb', undefined, '未使用密钥密码', this.i18nRevision))
        .fontSize(AppType.caption.size).fontColor(this.pal().text2)
      if (this.importedKey !== null && (this.importedKey as SshKey).fingerprint.length > 0) {
        Text((this.importedKey as SshKey).fingerprint).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).fontFamily('monospace').margin({ top: AppSpace.xs }).maxLines(2)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(AppSpace.cardPadding).borderRadius(AppRadius.xl)
      .backgroundColor(this.pal().surface).margin({ bottom: AppSpace.lg })
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.e16e03', undefined, '密钥名称', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.9338a6', undefined, '例如：生产服务器', this.i18nRevision), value: this.label,
        onChange: (value: string): void => { this.label = value; } })
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.dde95e', undefined, '备注（可选）', this.i18nRevision), placeholder: 'user@example.com', value: this.comment,
        onChange: (value: string): void => { this.comment = value; } })
      if (this.importedKey !== null && (this.importedKey as SshKey).privateKeyEncrypted) {
        AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.72081e', undefined, '密钥密码（填写后才能生成公钥，可留空）', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.de3cd6', undefined, '不会保存密码', this.i18nRevision), value: this.passphrase,
          secure: true, onChange: (value: string): void => { this.passphrase = value; } })
      }
    }.width('100%').margin({ bottom: AppSpace.lg })
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.851cad', undefined, '导入并保存', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      onTap: (): void => { void this.saveImportedKey(); } })
  }

  @Builder private sshGenerate() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.9f9beb', undefined, '生成新密钥', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.cfe19e', undefined, '推荐使用 ED25519', this.i18nRevision))
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.e16e03', undefined, '密钥名称', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.6add88', undefined, '例如：我的 ED25519 密钥', this.i18nRevision), value: this.label,
        onChange: (value: string): void => { this.label = value; } })
      Column() {
        this.segmentTitle(t('keyvault_crypto.modernkeyvaultaddflow.2e0cec', undefined, '密钥类型', this.i18nRevision))
        SlidingSegment({
          labels: ['ED25519', 'RSA'],
          selected: this.keyType === SshKeyType.RSA ? 1 : 0,
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.2e0cec', undefined, '密钥类型', this.i18nRevision),
          onSelect: (index: number): void => {
            this.getUIContext().animateTo(AppMotion.spring(AppMotion.springStandard()), (): void => {
              this.keyType = index === 1 ? SshKeyType.RSA : SshKeyType.ED25519;
            });
          }
        })
      }.width('100%')
      if (this.keyType === SshKeyType.RSA) {
        Column() {
          this.segmentTitle(t('keyvault_crypto.modernkeyvaultaddflow.c9e409', undefined, '密钥长度', this.i18nRevision))
          SlidingSegment({
            labels: [t('keyvault_crypto.modernkeyvaultaddflow.25f6da', undefined, '3072 位', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.f20fe7', undefined, '4096 位', this.i18nRevision)],
            selected: this.rsaBits === 3072 ? 0 : 1,
            tone: SlidingSegmentTone.ACCENT,
              a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.c9e409', undefined, '密钥长度', this.i18nRevision),
            onSelect: (index: number): void => { this.rsaBits = index === 0 ? 3072 : 4096; }
          })
        }.width('100%').transition(AppMotion.slideUpTransition(AppSpace.md))
      }
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.dde95e', undefined, '备注（可选）', this.i18nRevision), placeholder: 'user@example.com', value: this.comment,
        onChange: (value: string): void => { this.comment = value; } })
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.2422cb', undefined, '密钥密码（可选）', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.458114', undefined, '用于保护生成的私钥', this.i18nRevision), value: this.passphrase, secure: true,
        onChange: (value: string): void => {
          this.passphrase = value;
          if (value === '') { this.passphraseConfirm = ''; }
        } })
      if (this.passphrase.length > 0) {
        Column() {
          AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.7217a2', undefined, '再次输入密钥密码', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.b99a55', undefined, '与上面相同', this.i18nRevision), value: this.passphraseConfirm, secure: true,
            onChange: (value: string): void => { this.passphraseConfirm = value; } })
        }.width('100%').transition(AppMotion.slideUpTransition(AppSpace.md))
      }
    }.width('100%').margin({ bottom: AppSpace.lg })
    this.error()
    // The spinner shows while the key is made (RSA-4096 can take a few seconds); taps are ignored meanwhile.
    AppButton({ label: this.busy ? t('keyvault_crypto.modernkeyvaultaddflow.3a98de', undefined, '正在生成…', this.i18nRevision) : t('keyvault_crypto.modernkeyvaultaddflow.fe1c9b', undefined, '生成密钥', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      loading: this.busy, onTap: (): void => { void this.generateKey(); } })
  }

  @Builder private sshGeneratePreview() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.6ee882', undefined, '密钥已生成', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.8e1747', undefined, '确认指纹后保存', this.i18nRevision))
    if (this.generatedKey !== null) {
      Column({ space: AppSpace.xs }) {
        Text((this.generatedKey as SshKey).label).fontSize(AppType.callout.size).fontWeight(AppWeight.semibold)
          .fontColor(this.pal().text)
        Text(SshKey.typeLabel((this.generatedKey as SshKey).keyType)).fontSize(AppType.caption.size)
          .fontColor(this.pal().text2)
        Text((this.generatedKey as SshKey).fingerprint).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
          .fontColor(this.pal().text3).fontFamily('monospace').margin({ top: AppSpace.sm }).maxLines(3)
      }.width('100%').alignItems(HorizontalAlign.Start).padding(AppSpace.cardPadding).borderRadius(AppRadius.xl)
        .backgroundColor(this.pal().surface).margin({ bottom: AppSpace.xl })
        .transition(AppMotion.fadeScaleTransition())
    }
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.c65f13', undefined, '保存到密钥保险库', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      onTap: (): void => { this.saveGeneratedKey(); } })
  }

  @Builder private totpUri() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.6422bf', undefined, '导入 otpauth 配置', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.2d6313', undefined, '粘贴一条 otpauth:// URI', this.i18nRevision))
    TextArea({ placeholder: 'otpauth://totp/...', text: this.otpUri }).height(URI_AREA_HEIGHT).borderRadius(AppRadius.md)
      .backgroundColor(this.pal().surface).fontSize(AppType.caption.size).fontFamily('monospace')
      .fontColor(this.pal().text).placeholderColor(this.pal().text3).padding(AppSpace.lg)
      .caretColor(appUiButtonFill(this.accentColor))
      .border({ width: AppStroke.thin, color: this.areaEdge('uri') })
      .accessibilityDescription(t('keyvault_crypto.modernkeyvaultaddflow.507286', undefined, 'otpauth 配置', this.i18nRevision))
      .onFocus((): void => { this.focusedArea = 'uri'; })
      .onBlur((): void => { if (this.focusedArea === 'uri') { this.focusedArea = ''; } })
      .onChange((value: string): void => { this.otpUri = value; }).margin({ bottom: AppSpace.lg })
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.573707', undefined, '解析并继续', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      onTap: (): void => { this.parseOtpUri(); } })
  }

  @Builder private totpManual() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.c87a2a', undefined, '确认 2FA 账户', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.8998fd', undefined, '检查账户信息后保存', this.i18nRevision))
    Column({ space: AppSpace.lg }) {
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.5a4776', undefined, '发行方', this.i18nRevision), placeholder: t('keyvault_crypto.modernkeyvaultaddflow.78ec9a', undefined, '例如：GitHub', this.i18nRevision), value: this.issuer,
        onChange: (value: string): void => { this.issuer = value; } })
      AppFormField({ label: t('keyvault_crypto.modernkeyvaultaddflow.c3d92b', undefined, '账户', this.i18nRevision), placeholder: 'user@example.com', value: this.account,
        onChange: (value: string): void => { this.account = value; } })
      AppFormField({ label: 'Secret', placeholder: t('keyvault_crypto.modernkeyvaultaddflow.01f384', undefined, 'Base32 字符串', this.i18nRevision), value: this.secret, secure: true,
        onChange: (value: string): void => { this.secret = value; } })
      Column() {
        this.segmentTitle(t('keyvault_crypto.modernkeyvaultaddflow.ff25c5', undefined, '验证码位数', this.i18nRevision))
        SlidingSegment({
          labels: [t('keyvault_crypto.modernkeyvaultaddflow.a62639', undefined, '6 位', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.6ae512', undefined, '8 位', this.i18nRevision)],
          selected: this.digits === 8 ? 1 : 0,
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.ff25c5', undefined, '验证码位数', this.i18nRevision),
          onSelect: (index: number): void => { this.digits = index === 1 ? 8 : 6; }
        })
      }.width('100%')
      // The period is a choice of two, not a button that silently cycles.
      Column() {
        this.segmentTitle(t('keyvault_crypto.modernkeyvaultaddflow.417b9c', undefined, '刷新周期', this.i18nRevision))
        SlidingSegment({
          labels: [t('keyvault_crypto.modernkeyvaultaddflow.262ed7', undefined, '30 秒', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.005d45', undefined, '60 秒', this.i18nRevision)],
          selected: this.period === 60 ? 1 : 0,
          tone: SlidingSegmentTone.ACCENT,
          a11yPrefix: t('keyvault_crypto.modernkeyvaultaddflow.417b9c', undefined, '刷新周期', this.i18nRevision),
          onSelect: (index: number): void => { this.period = index === 1 ? 60 : 30; }
        })
      }.width('100%')
    }.width('100%').margin({ bottom: AppSpace.lg })
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.1ac35c', undefined, '保存 2FA 账户', this.i18nRevision), buttonSize: AppButtonSize.LG, stretch: true,
      onTap: (): void => { this.saveTotp(); } })
  }

  @Builder private totpScan() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.58acc4', undefined, '扫描二维码', this.i18nRevision), t('keyvault_crypto.modernkeyvaultaddflow.705572', undefined, '读取后会先进入确认步骤', this.i18nRevision))
    QrCodeScanner({ showTitle: false, parseLabel: t('keyvault_crypto.modernkeyvaultaddflow.af57b0', undefined, '解析', this.i18nRevision), onScanned: (entry: TotpEntry): void => { this.onQrScanned(entry); },
      onScannedMany: (result: TotpImportResult): void => { this.showTotpImportPreview(result); } })
    this.error()
  }

  private importRowFill(entry: TotpEntry): string {
    const base: string = this.isImportSelected(entry.id) ?
      appUiLayer(this.pal().surface, this.pal().primarySoft) : this.pal().surface;
    if (this.importSkipReason(entry) !== '') { return this.pal().surface; }
    if (this.pressImportId === entry.id) { return appUiLayer(base, this.pal().pressedOverlay); }
    return this.hoverImportId === entry.id ? appUiLayer(base, this.pal().hoverOverlay) : base;
  }

  @Builder private importRow(entry: TotpEntry, index: number) {
    Row({ space: AppSpace.md }) {
      LiquidCheck({ on: this.isImportSelected(entry.id), round: true, color: appUiButtonFill(this.accentColor),
        isEnabled: this.importSkipReason(entry) === '', passive: true })
      Column({ space: AppSpace.xxs }) {
        Text(entry.issuer).fontSize(AppType.body.size).fontWeight(AppWeight.medium)
          .fontColor(this.importSkipReason(entry) !== '' ? this.pal().text3 : this.pal().text)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.importSkipReason(entry) !== '' ? this.importSkipReason(entry) : entry.account)
          .fontSize(AppType.caption.size).fontColor(this.pal().text3)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').constraintSize({ minHeight: AppSize.settingsRowMinHeight })
    .padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
    .borderRadius(AppRadius.lg)
    .backgroundColor(this.importRowFill(entry))
    .animation(AppMotion.ease(AppMotion.quick))
    .focusable(this.importSkipReason(entry) === '')
    .focusBox(this.focusRing())
    .accessibilityGroup(true)
    .accessibilityRole(AccessibilityRoleType.CHECKBOX)
    .accessibilityChecked(this.isImportSelected(entry.id))
    .accessibilityText(entry.issuer + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
      (this.importSkipReason(entry) !== '' ? this.importSkipReason(entry) : entry.account))
    .onHover((isHover: boolean): void => {
      if (isHover) { this.hoverImportId = entry.id; } else if (this.hoverImportId === entry.id) { this.hoverImportId = ''; }
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressImportId = entry.id; }
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressImportId = ''; }
    })
    .onClick((): void => { this.toggleImport(entry); })
    .transition(TransitionEffect.OPACITY.animation({
      duration: AppMotion.duration(AppMotion.standard),
      curve: AppMotion.easeEnter,
      delay: AppMotion.staggerDelay(Math.min(index, IMPORT_STAGGER_ROWS))
    }))
  }

  @Builder private totpFilePreview() {
    this.header(t('keyvault_crypto.modernkeyvaultaddflow.1158ef', undefined, '选择要导入的账户', this.i18nRevision), this.importFormat + ' · ' + this.importFileName)
    Scroll() {
      Column({ space: AppSpace.md }) {
        ForEach(this.importEntries, (entry: TotpEntry, index: number) => {
          this.importRow(entry, index)
        }, (entry: TotpEntry): string => entry.id)
      }.width('100%')
    }.constraintSize({ maxHeight: 300 }).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
      .margin({ bottom: AppSpace.lg })
    this.error()
    AppButton({ label: t('keyvault_crypto.modernkeyvaultaddflow.3cd689', undefined, '导入选中账户（', this.i18nRevision) + this.selectedImportIds.length.toString() + t('common.punct.close_paren', undefined, '）', this.i18nRevision), buttonSize: AppButtonSize.LG,
      stretch: true, onTap: (): void => { this.saveImportedTotp(); } })
  }

  build() {
    Column() {
      if (this.step === 'method') {
        Column() {
          ResourceFabPicker({ kind: this.resourceKind, onSelect: (option: string): void => { this.selectMethod(option); },
            onClose: (): void => { this.onClose(); } })
          // File imports report on this step: there is no other step to show their errors.
          if (this.busy || this.errorText.length > 0) {
            Column({ space: AppSpace.md }) {
              if (this.busy) {
                LoadingProgress().width(AppSize.spinnerMd).height(AppSize.spinnerMd)
                  .color(appUiButtonFill(this.accentColor)).accessibilityText(t('keyvault_crypto.modernkeyvaultaddflow.2b35ef', undefined, '正在读取文件', this.i18nRevision))
              }
              this.error()
            }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding, bottom: AppSpace.xl })
            .transition(AppMotion.fadeTransition())
          }
        }.width('100%').transition(keyVaultStepTransition())
      } else {
        Scroll() {
        Column() {
          if (this.step === 'ssh-paste') {
            Column() { this.sshPaste() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'ssh-preview') {
            Column() { this.sshPreview() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'ssh-generate') {
            Column() { this.sshGenerate() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'ssh-generate-preview') {
            Column() { this.sshGeneratePreview() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'totp-uri') {
            Column() { this.totpUri() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'totp-manual') {
            Column() { this.totpManual() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'totp-scan') {
            Column() { this.totpScan() }.width('100%').transition(keyVaultStepTransition())
          } else if (this.step === 'totp-file-preview') {
            Column() { this.totpFilePreview() }.width('100%').transition(keyVaultStepTransition())
          }
        }.width('100%').padding({ left: AppSpace.sheetPadding, right: AppSpace.sheetPadding,
          top: AppSpace.sheetPadding, bottom: AppSpace.xxxl })
        }.width('100%').constraintSize({ maxHeight: this.stepMaxHeight() })
          .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring).align(Alignment.Top)
      }
    }.width('100%').constraintSize({ maxWidth: 760 }).backgroundColor(this.pal().sheetBg)
      .borderRadius(this.resourceKind === 'ssh_key' || this.resourceKind === 'totp' ? 0 : AppRadius.xxl)
  }
}
