/**
 * QrCodeScanner.ets — 二维码扫码组件 (v3, API 23)
 *
 * 使用 @kit.ScanKit 系统扫码界面 + 手动 URI 粘贴回退。The camera itself is the system scanner; this view is the
 * launcher: a scan frame (accent corners, a slow scan line while motion is allowed), the scan button and the paste
 * fallback.
 */
import { TotpEntry } from '../model/TotpEntry';
import { appUiButtonFill, appUiTint } from '../common/AppUiColorPolicy';
import { TotpEngine } from '../services/TotpEngine';
import { TotpImportResult, totpImportFromMigrationUri } from '../services/TotpImportService';
import { isOtpAuthMigrationUri } from '../services/TotpMigrationPayloadParser';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppFormField } from './ui/AppFormField';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { beginKeyVaultExternalPicker, endKeyVaultExternalPicker } from '../services/KeyVaultPickerGuard';
import { t, tp, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** What the status line reports, so its colour does not depend on the wording. */
enum QrScanStatusKind {
  INFO = 0,
  SUCCESS = 1,
  ERROR = 2
}

/** The scan frame: its side, the corner marks' length and the scan line's travel. */
const SCAN_FRAME_SIZE: number = 96;
const SCAN_CORNER_LENGTH: number = 20;
const SCAN_CORNER_STROKE: number = 3;
const SCAN_LINE_INSET: number = 12;
/** One sweep of the scan line, top to bottom (it then comes back). */
const SCAN_LINE_PERIOD: number = 1800;

@Component
export struct QrCodeScanner {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  /** The host sheet has its own title. */
  @Prop showTitle: boolean = true;
  /** 解析并添加 adds at once; a flow that confirms first says 解析. */
  @Prop parseLabel: string = t('common.qrcodescanner.8d2a62', undefined, '解析并添加');
  @State otpUri: string = '';
  @State status: string = '';
  @State private statusKind: QrScanStatusKind = QrScanStatusKind.INFO;
  @State private scanning: boolean = false;
  /** Where the scan line is, 0 (top) to 1 (bottom). */
  @State private scanLine: number = 0;
  onScanned?: (entry: TotpEntry) => void;
  /** Google Authenticator migration codes carry several accounts; the host shows its import list. */
  onScannedMany?: (result: TotpImportResult) => void;

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private report(message: string, kind: QrScanStatusKind): void {
    this.status = message;
    this.statusKind = kind;
  }

  /** The scan line sweeps up and down for ever, only while looping decorations are allowed. */
  private startScanLine(): void {
    if (!AppMotion.loopAllowed()) { return; }
    this.getUIContext().animateTo({ duration: SCAN_LINE_PERIOD, curve: Curve.EaseInOut, iterations: -1,
      playMode: PlayMode.Alternate }, (): void => { this.scanLine = 1; });
  }

  private async startScan(): Promise<void> {
    if (this.scanning) { return; }
    this.scanning = true;
    this.report(t('common.qrcodescanner.a7d0aa', undefined, '正在启动扫码…', this.i18nRevision), QrScanStatusKind.INFO);
    beginKeyVaultExternalPicker();
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: false
      };
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(
        getContext(this), options);
      if (result?.originalValue) {
        this.otpUri = result.originalValue;
        this.report('', QrScanStatusKind.INFO);
        // parseUri reports its own errors (corrupt migration data, HOTP-only, missing data).
        this.parseUri();
      } else {
        this.report(t('common.qrcodescanner.e99728', undefined, '未识别到二维码', this.i18nRevision), QrScanStatusKind.ERROR);
      }
    } catch (err) {
      this.report(t('common.qrcodescanner.bf962e', undefined, '没有完成扫码（已取消，或这台设备不能扫码）。也可以在下面粘贴 otpauth 配置', this.i18nRevision), QrScanStatusKind.ERROR);
    } finally {
      endKeyVaultExternalPicker();
      this.scanning = false;
    }
  }

  private parseUri(): void {
    if (isOtpAuthMigrationUri(this.otpUri)) {
      const result: TotpImportResult = totpImportFromMigrationUri(this.otpUri.trim());
      if (!result.ok) { this.report(result.error, QrScanStatusKind.ERROR); return; }
      this.report(t('common.qrcodescanner.3dcc0d', undefined, '解析成功：', this.i18nRevision) + tp('common.qr_account_count', result.entries.length, undefined, '{count} 个账户', this.i18nRevision), QrScanStatusKind.SUCCESS);
      if (this.onScannedMany) { this.onScannedMany(result); }
      else if (result.entries.length === 1 && this.onScanned) { this.onScanned(result.entries[0]); }
      return;
    }
    const entry: TotpEntry | null = TotpEngine.parseOtpAuthUri(this.otpUri.trim());
    if (entry) {
      this.report(t('common.qrcodescanner.64de45', undefined, '解析成功', this.i18nRevision), QrScanStatusKind.SUCCESS);
      if (this.onScanned) { this.onScanned(entry); }
    } else {
      this.report(t('common.qrcodescanner.12b349', undefined, '无效的 otpauth URI（支持 otpauth:// 与 Google 验证器迁移码）', this.i18nRevision), QrScanStatusKind.ERROR);
    }
  }

  private statusColor(): string {
    if (this.statusKind === QrScanStatusKind.SUCCESS) { return this.pal().success; }
    return this.statusKind === QrScanStatusKind.ERROR ? this.pal().danger : this.pal().text2;
  }

  private statusSymbol(): Resource {
    if (this.statusKind === QrScanStatusKind.SUCCESS) { return $r('sys.symbol.checkmark_circle'); }
    return this.statusKind === QrScanStatusKind.ERROR ? $r('sys.symbol.exclamationmark_circle') :
      $r('sys.symbol.info_circle');
  }

  /** One accent corner mark: two strokes meeting at the frame's corner. */
  @Builder private corner(top: boolean, left: boolean) {
    Column()
      .width(SCAN_CORNER_LENGTH).height(SCAN_CORNER_LENGTH)
      .border({
        width: {
          top: top ? SCAN_CORNER_STROKE : 0, bottom: top ? 0 : SCAN_CORNER_STROKE,
          left: left ? SCAN_CORNER_STROKE : 0, right: left ? 0 : SCAN_CORNER_STROKE
        },
        color: appUiButtonFill(this.accentColor),
        radius: {
          topLeft: top && left ? AppRadius.sm : 0, topRight: top && !left ? AppRadius.sm : 0,
          bottomLeft: !top && left ? AppRadius.sm : 0, bottomRight: !top && !left ? AppRadius.sm : 0
        }
      })
  }

  /** The scan frame: tapping it starts the system scanner, as the button below does. */
  @Builder private scanFrame() {
    Stack() {
      Stack({ alignContent: Alignment.TopStart }) {
        this.corner(true, true)
      }.width('100%').height('100%')
      Stack({ alignContent: Alignment.TopEnd }) {
        this.corner(true, false)
      }.width('100%').height('100%')
      Stack({ alignContent: Alignment.BottomStart }) {
        this.corner(false, true)
      }.width('100%').height('100%')
      Stack({ alignContent: Alignment.BottomEnd }) {
        this.corner(false, false)
      }.width('100%').height('100%')
      SymbolGlyph($r('sys.symbol.qrcode')).fontSize(AppSize.iconXl)
        .fontColor([appUiTint(this.pal().text3, '99')]).accessibilityLevel('no')
      Stack({ alignContent: Alignment.Top }) {
        Column()
          .width('100%').height(AppStroke.focus).borderRadius(AppRadius.full)
          .linearGradient({
            angle: 90,
            colors: [[appUiTint(appUiButtonFill(this.accentColor), '00'), 0],
              [appUiButtonFill(this.accentColor), 0.5], [appUiTint(appUiButtonFill(this.accentColor), '00'), 1]]
          })
          .translate({ y: this.scanLine * (SCAN_FRAME_SIZE - SCAN_LINE_INSET * 2) })
          .opacity(AppMotion.loopAllowed() ? 1 : 0)
      }.width('100%').height('100%').padding({ left: SCAN_LINE_INSET, right: SCAN_LINE_INSET, top: SCAN_LINE_INSET })
    }
    .width(SCAN_FRAME_SIZE).height(SCAN_FRAME_SIZE)
    .accessibilityLevel('no')
    .onAppear((): void => { this.startScanLine(); })
    .onClick((): void => { void this.startScan(); })
  }

  build() {
    Column({ space: AppSpace.lg }) {
      if (this.showTitle) {
        Text(t('common.qrcodescanner.a61a72', undefined, '添加 2FA 验证器', this.i18nRevision)).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
          .fontWeight(AppWeight.bold).fontFamily(AppConfig.fontFamily).fontColor(this.pal().text).width('100%')
      }

      Column({ space: AppSpace.md }) {
        this.scanFrame()
        Text(t('common.qrcodescanner.ff892d', undefined, '用相机扫描验证器的二维码', this.i18nRevision)).fontSize(AppType.footnote.size).lineHeight(AppType.footnote.lineHeight)
          .fontColor(this.pal().text2).textAlign(TextAlign.Center)
      }.width('100%').padding({ top: AppSpace.lg, bottom: AppSpace.lg })
      .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)

      AppButton({ label: t('common.qrcodescanner.58acc4', undefined, '扫描二维码', this.i18nRevision), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG, stretch: true,
        symbol: $r('sys.symbol.qrcode'), loading: this.scanning,
        onTap: (): void => { void this.startScan(); } }).width('100%')

      Row({ space: AppSpace.md }) {
        Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider).layoutWeight(1)
        Text(t('common.qrcodescanner.30f4d7', undefined, '或', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3)
        Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider).layoutWeight(1)
      }.width('100%')

      AppFormField({ label: t('common.qrcodescanner.130cd5', undefined, '粘贴 otpauth URI：', this.i18nRevision), placeholder: 'otpauth://totp/...', value: this.otpUri,
        onChange: (v: string): void => { this.otpUri = v; } })

      if (this.status !== '') {
        Row({ space: AppSpace.xs }) {
          SymbolGlyph(this.statusSymbol()).fontSize(AppSize.iconSm).fontColor([this.statusColor()])
            .accessibilityLevel('no')
          Text(this.status).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.statusColor()).layoutWeight(1)
        }.width('100%').alignItems(VerticalAlign.Top).transition(AppMotion.fadeTransition())
      }

      AppButton({ label: this.parseLabel, kind: AppButtonKind.TONAL, stretch: true,
        isEnabled: this.otpUri.trim() !== '', onTap: (): void => { this.parseUri(); } }).width('100%')
    }
    .width('100%')
  }
}
