import { liquidCheckbox } from './ui/LiquidCheckbox';
import { AppSheetHeader } from './AppSheetHeader';
import { AppSettingsSwitchRow } from './AppSettingsSwitchRow';
import { AppButton, AppButtonKind, AppButtonSize } from './ui/AppButton';
import { AppChip } from './ui/AppChip';
import { appConfirm } from './ui/AppFeedback';
import { appUiButtonFill, appUiSwitchOnColor } from '../common/AppUiColorPolicy';
import { AppRadius, AppSize, AppSpace, AppStroke, AppType, AppWeight } from '../common/AppTokens';
import { common } from '@kit.AbilityKit';
import { AppConfig, AppMotion, Palette, themePalette } from '../common/Theme';
import {
  DIAGNOSTIC_DEFAULT_DURATION_MINUTES,
  DiagnosticModuleId,
  DiagnosticModuleSpec,
  diagnosticAllModules,
  diagnosticDurationOptions,
  diagnosticModuleSpecs,
  normalizeDiagnosticModules
} from '../services/DiagnosticCapturePolicy';
import { DiagnosticCapturePhase } from '../services/DiagnosticCaptureRuntime';
import {
  DiagnosticCaptureCoordinator,
  DiagnosticCaptureCoordinatorStatus,
  DiagnosticCaptureOwnerKind
} from '../services/DiagnosticCaptureCoordinator';
import {
  DiagnosticCaptureExportService,
  DiagnosticSaveResult
} from '../services/DiagnosticCaptureExportService';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/** The status light beside the capture state. */
const STATUS_DOT: number = 10;
/** One breath of the capturing light (there and back again is twice this). */
const STATUS_PULSE_MS: number = 900;
/** The sheet's widest layout on a tablet or PC. */
const SHEET_MAX_WIDTH: number = 620;

@Component
export struct DiagnosticCaptureSettingsSheet {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @StorageProp('currentTheme') theme: string = 'light';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  @StorageProp('currentBreakpoint') breakpoint: string = 'md';
  onClose: () => void = (): void => {};

  @State selectedDurationMinutes: number = DIAGNOSTIC_DEFAULT_DURATION_MINUTES;
  @State selectedModules: DiagnosticModuleId[] = ['core.app'];
  @State fullLogEnabled: boolean = false;
  @State phase: DiagnosticCapturePhase = 'idle';
  @State captureId: string = '';
  @State remainingSeconds: number = 0;
  @State eventCount: number = 0;
  @State droppedEventCount: number = 0;
  @State approximateBytes: number = 0;
  @State stopReason: string = '';
  @State captureOwnerKind: DiagnosticCaptureOwnerKind | '' = '';
  @State message: string = '';
  @State messageIsError: boolean = false;
  /** Bumped when a 全量日志 change is refused so the switch shows the kept value again. */
  @State fullLogRevision: number = 0;
  /** The capturing light's breathing phase (looped by animateTo while it is shown). */
  @State dotPulse: boolean = false;

  private readonly coordinator: DiagnosticCaptureCoordinator = DiagnosticCaptureCoordinator.getInstance();
  private readonly ownerId: string = 'manual-diagnostic-sheet';
  private readonly exporter: DiagnosticCaptureExportService =
    DiagnosticCaptureExportService.getInstance();
  private refreshTimer: number = -1;
  private readonly durationOptions: number[] = diagnosticDurationOptions();
  private readonly moduleSpecs: DiagnosticModuleSpec[] = diagnosticModuleSpecs();

  aboutToAppear(): void {
    this.syncStatus(true);
    this.refreshTimer = setInterval((): void => { this.syncStatus(false); }, 500);
  }

  aboutToDisappear(): void {
    if (this.refreshTimer >= 0) {
      clearInterval(this.refreshTimer);
      this.refreshTimer = -1;
    }
  }

  private pal(): Palette {
    return themePalette(this.theme, this.accentColor);
  }

  private font(): string {
    return AppConfig.fontFamily;
  }

  private syncStatus(loadActiveSelection: boolean): void {
    const status: DiagnosticCaptureCoordinatorStatus = this.coordinator.status();
    this.phase = status.phase;
    this.captureId = status.captureId;
    this.remainingSeconds = status.remainingSeconds;
    this.eventCount = status.eventCount;
    this.droppedEventCount = status.droppedEventCount;
    this.approximateBytes = status.approximateBytes;
    this.stopReason = status.stopReason;
    this.captureOwnerKind = status.ownerKind;
    this.fullLogEnabled = status.fullLog;
    if (loadActiveSelection && status.phase !== 'idle') {
      this.selectedDurationMinutes = status.durationMinutes;
      this.selectedModules = status.selectedModules.slice();
    }
  }

  private optionsLocked(): boolean {
    return this.phase !== 'idle';
  }

  private moduleSelected(moduleId: DiagnosticModuleId): boolean {
    return this.selectedModules.indexOf(moduleId) >= 0;
  }

  private allModulesSelected(): boolean {
    for (let index: number = 0; index < this.moduleSpecs.length; index++) {
      if (!this.moduleSelected(this.moduleSpecs[index].id)) { return false; }
    }
    return true;
  }

  private toggleModule(moduleId: DiagnosticModuleId, selected: boolean): void {
    if (this.optionsLocked() || moduleId === 'core.app') { return; }
    const next: string[] = this.selectedModules.slice();
    const index: number = next.indexOf(moduleId);
    if (selected && index < 0) { next.push(moduleId); }
    if (!selected && index >= 0) { next.splice(index, 1); }
    this.selectedModules = normalizeDiagnosticModules(next);
  }

  private toggleAllModules(): void {
    if (this.optionsLocked() || this.fullLogEnabled) { return; }
    this.selectedModules = this.allModulesSelected() ?
      ['core.app'] : diagnosticAllModules();
  }

  private statusTitle(): string {
    if (this.phase === 'capturing') {
      return t('diagnostic_errors.diagnosticcapturesettingsshe.6377b3', undefined, '抓取中 · 剩余 ', this.i18nRevision) + this.formatRemaining(this.remainingSeconds);
    }
    if (this.phase === 'saving') {
      return t('diagnostic_errors.diagnosticcapturesettingsshe.69e085', undefined, '正在保存日志…', this.i18nRevision);
    }
    if (this.phase === 'readyToSave') {
      return this.stopReason === 'deadline' ? t('diagnostic_errors.diagnosticcapturesettingsshe.9279a6', undefined, '已到时，待保存', this.i18nRevision) : t('diagnostic_errors.diagnosticcapturesettingsshe.263355', undefined, '抓取已结束，待保存', this.i18nRevision);
    }
    return t('diagnostic_errors.diagnosticcapturesettingsshe.80f547', undefined, '未开始抓取', this.i18nRevision);
  }

  private statusDetail(): string {
    if (this.phase === 'idle') {
      return t('diagnostic_errors.diagnosticcapturesettingsshe.68ea57', undefined, '选择模组和最长时长后开始；关闭此页面不会停止抓取。', this.i18nRevision);
    }
    const dropped: string = this.droppedEventCount > 0 ?
      t('diagnostic_errors.diagnosticcapturesettingsshe.ec43a4', undefined, ' · 已丢弃 ', this.i18nRevision) + this.droppedEventCount.toString() + t('diagnostic_errors.diagnosticcapturesettingsshe.eb8c2d', undefined, ' 条', this.i18nRevision) : '';
    const profile: string = this.fullLogEnabled ? t('diagnostic_errors.diagnosticcapturesettingsshe.f0f4ed', undefined, ' · 全量模式', this.i18nRevision) : '';
    return this.eventCount.toString() + t('diagnostic_errors.diagnosticcapturesettingsshe.6a8a64', undefined, ' 条事件 · ', this.i18nRevision) +
      this.formatBytes(this.approximateBytes) + profile + dropped;
  }

  private formatRemaining(seconds: number): string {
    const safe: number = Math.max(0, Math.floor(seconds));
    const minutes: number = Math.floor(safe / 60);
    const remain: number = safe % 60;
    return minutes.toString() + ':' + (remain < 10 ? '0' : '') + remain.toString();
  }

  private formatBytes(bytes: number): string {
    if (bytes < 1024) { return bytes.toString() + ' B'; }
    if (bytes < 1024 * 1024) { return (bytes / 1024).toFixed(1) + ' KiB'; }
    return (bytes / (1024 * 1024)).toFixed(1) + ' MiB';
  }

  private startCapture(): void {
    const code = this.coordinator.start(this.ownerId, 'manual', this.selectedDurationMinutes,
      this.selectedModules, this.fullLogEnabled);
    this.message = code === 'ok' ? t('diagnostic_errors.diagnosticcapturesettingsshe.9a4311', undefined, '日志抓取已开始，请离开设置复现问题', this.i18nRevision) :
      code === 'already_active' ? t('diagnostic_errors.diagnosticcapturesettingsshe.203586', undefined, '已有一项抓取正在进行', this.i18nRevision) :
        code === 'busy' ? t('diagnostic_errors.diagnosticcapturesettingsshe.85118c', undefined, '已有一项诊断正在进行', this.i18nRevision) :
        code === 'invalid_duration' ? t('diagnostic_errors.diagnosticcapturesettingsshe.f63311', undefined, '请选择有效的抓取时长', this.i18nRevision) : t('diagnostic_errors.diagnosticcapturesettingsshe.f40e6f', undefined, '无法启动日志抓取', this.i18nRevision);
    this.messageIsError = code !== 'ok';
    this.syncStatus(true);
  }

  private async stopAndSave(): Promise<void> {
    this.message = '';
    this.messageIsError = false;
    if (this.phase === 'capturing') {
      const stopCode = this.coordinator.stop(this.ownerId, 'manual');
      if (stopCode !== 'ok') {
        this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.579234', undefined, '无法结束当前抓取，请稍后重试', this.i18nRevision);
        this.messageIsError = true;
        this.syncStatus(false);
        return;
      }
    }
    this.syncStatus(false);
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const pending: Promise<DiagnosticSaveResult> =
      this.exporter.save(this.coordinator.runtime(), context);
    this.syncStatus(false);
    const result: DiagnosticSaveResult = await pending;
    if (result.ok) {
      this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.043eb0', undefined, '日志已保存：', this.i18nRevision) + result.fileName;
      this.messageIsError = false;
    } else if (result.code === 'cancelled') {
      this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.ca088e', undefined, '已取消保存，抓取内容仍保留，可再次保存', this.i18nRevision);
      this.messageIsError = false;
    } else {
      this.message = (result.code === 'invalid_jsonl' ? t('diagnostic_errors.diagnosticcapturesettingsshe.4164b6', undefined, '日志内容校验未通过，没有写出文件', this.i18nRevision) : t('diagnostic_errors.diagnosticcapturesettingsshe.40525a', undefined, '保存失败', this.i18nRevision)) +
        t('common.punct.open_paren', undefined, '（', this.i18nRevision) + result.code + t('diagnostic_errors.diagnosticcapturesettingsshe.efbb17', undefined, '），抓取内容仍保留', this.i18nRevision);
      this.messageIsError = true;
    }
    this.syncStatus(false);
  }

  private confirmDiscard(): void {
    if (this.phase === 'idle' || this.phase === 'saving' || this.captureOwnerKind !== 'manual') { return; }
    const expectedCaptureId: string = this.captureId;
    if (expectedCaptureId.length === 0) { return; }
    void appConfirm({
      title: t('diagnostic_errors.diagnosticcapturesettingsshe.6caead', undefined, '丢弃本次日志？', this.i18nRevision),
      message: t('diagnostic_errors.diagnosticcapturesettingsshe.6ca09c', undefined, '未保存的抓取内容会从内存中删除，且无法恢复。', this.i18nRevision),
      confirmLabel: t('diagnostic_errors.diagnosticcapturesettingsshe.ea4899', undefined, '丢弃', this.i18nRevision),
      destructive: true
    }).then((confirmed: boolean): void => {
      if (!confirmed) { return; }
      const code = this.coordinator.discard(this.ownerId, 'manual', expectedCaptureId);
      if (code === 'ok') {
        this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.bd50f5', undefined, '本次抓取已丢弃', this.i18nRevision);
        this.messageIsError = false;
      } else if (code === 'busy') {
        this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.24abd8', undefined, '日志正在保存，未丢弃任何内容', this.i18nRevision);
        this.messageIsError = true;
      } else {
        this.message = t('diagnostic_errors.diagnosticcapturesettingsshe.8d13ee', undefined, '抓取状态已变化，未丢弃任何内容', this.i18nRevision);
        this.messageIsError = false;
      }
      this.syncStatus(false);
    });
  }

  private primaryButtonText(): string {
    if (this.phase === 'idle') { return t('diagnostic_errors.diagnosticcapturesettingsshe.7782eb', undefined, '开始抓取', this.i18nRevision); }
    if (this.phase === 'capturing') { return t('diagnostic_errors.diagnosticcapturesettingsshe.aa62d9', undefined, '结束并保存', this.i18nRevision); }
    if (this.phase === 'saving') { return t('diagnostic_errors.diagnosticcapturesettingsshe.9ca32f', undefined, '正在保存…', this.i18nRevision); }
    return t('diagnostic_errors.diagnosticcapturesettingsshe.17256a', undefined, '保存日志', this.i18nRevision);
  }

  private primaryAction(): void {
    if (this.phase === 'idle') {
      this.startCapture();
      return;
    }
    if (this.phase === 'saving') { return; }
    void this.stopAndSave();
  }

  @Builder statusDot() {
    if (this.phase === 'capturing') {
      // A capture in progress breathes, unless the system asks for reduced motion.
      Column()
        .width(STATUS_DOT).height(STATUS_DOT).borderRadius(STATUS_DOT / 2)
        .backgroundColor(appUiButtonFill(this.accentColor))
        .opacity(this.dotPulse ? 0.35 : 1)
        .accessibilityLevel('no')
        .onAppear((): void => {
          if (!AppMotion.loopAllowed()) { return; }
          this.getUIContext().animateTo({ duration: STATUS_PULSE_MS, curve: Curve.EaseInOut, iterations: -1,
            playMode: PlayMode.Alternate }, (): void => { this.dotPulse = true; });
        })
        .onDisAppear((): void => { this.dotPulse = false; })
    } else {
      Column()
        .width(STATUS_DOT).height(STATUS_DOT).borderRadius(STATUS_DOT / 2)
        .backgroundColor(this.phase === 'readyToSave' ? this.pal().warning : this.pal().text3)
        .accessibilityLevel('no')
    }
  }

  @Builder sectionTitle(title: string) {
    Text(title).fontSize(AppType.body.size).lineHeight(AppType.body.lineHeight).fontWeight(AppWeight.medium)
      .fontColor(this.pal().text).fontFamily(this.font())
  }

  build() {
    Column() {
      AppSheetHeader({ title: t('diagnostic_errors.diagnosticcapturesettingsshe.4de508', undefined, '日志', this.i18nRevision), subtitle: t('diagnostic_errors.diagnosticcapturesettingsshe.74abc3', undefined, '手动抓取脱敏诊断事件，保存前可以预览', this.i18nRevision),
        onClose: (): void => { this.onClose(); } })

      Scroll() {
        Column() {
          Row({ space: AppSpace.lg }) {
            this.statusDot()
            Column({ space: AppSpace.xs }) {
              Text(this.statusTitle()).fontSize(AppType.callout.size).lineHeight(AppType.callout.lineHeight)
                .fontWeight(AppWeight.medium).fontColor(this.pal().text).fontFamily(this.font())
              Text(this.statusDetail()).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
                .fontColor(this.pal().text2).fontFamily(this.font())
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }
          .width('100%').alignItems(VerticalAlign.Center)
          .padding(AppSpace.cardPadding).borderRadius(AppRadius.xl)
          .backgroundColor(this.pal().card)
          .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .accessibilityGroup(true)

          Row() {
            this.sectionTitle(t('diagnostic_errors.diagnosticcapturesettingsshe.1280a6', undefined, '最长时长', this.i18nRevision))
            Blank()
            Text(this.selectedDurationMinutes.toString() + t('diagnostic_errors.diagnosticcapturesettingsshe.5b0acd', undefined, ' 分钟', this.i18nRevision)).fontSize(AppType.caption.size)
              .fontColor(this.pal().text2).fontFamily(this.font())
          }.width('100%').margin({ top: AppSpace.xxl, bottom: AppSpace.md })

          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
            // The key carries the chosen state so the chip redraws when the choice moves.
            ForEach(this.durationOptions, (minutes: number) => {
              AppChip({ label: minutes.toString() + t('diagnostic_errors.diagnosticcapturesettingsshe.5b0acd', undefined, ' 分钟', this.i18nRevision), selected: this.selectedDurationMinutes === minutes,
                isEnabled: !this.optionsLocked(),
                onTap: (): void => { this.selectedDurationMinutes = minutes; } })
                .margin({ right: AppSpace.md, bottom: AppSpace.lg })
            }, (minutes: number): string => minutes.toString() + (this.selectedDurationMinutes === minutes ? ':on' : ''))
          }.width('100%')

          Row() {
            this.sectionTitle(t('diagnostic_errors.diagnosticcapturesettingsshe.8c7c87', undefined, '抓取模组', this.i18nRevision))
            Blank()
            AppButton({ label: this.allModulesSelected() ? t('diagnostic_errors.diagnosticcapturesettingsshe.78fe5b', undefined, '取消全选', this.i18nRevision) : t('diagnostic_errors.diagnosticcapturesettingsshe.3e44b2', undefined, '全选', this.i18nRevision), kind: AppButtonKind.TEXT,
              buttonSize: AppButtonSize.SM, isEnabled: !this.optionsLocked() && !this.fullLogEnabled,
              onTap: (): void => { this.toggleAllModules(); } })
          }.width('100%').margin({ top: AppSpace.xs, bottom: AppSpace.md })

          Column() {
            AppSettingsSwitchRow({ title: t('diagnostic_errors.diagnosticcapturesettingsshe.d347cc', undefined, '全量日志', this.i18nRevision),
              detail: t('diagnostic_errors.diagnosticcapturesettingsshe.418515', undefined, '一次抓取全部诊断模组、连接前置、路由和运行态事件；建议复现连接失败时开启。', this.i18nRevision),
              isOn: this.fullLogEnabled, revision: this.fullLogRevision, isEnabled: !this.optionsLocked(),
              onChange: (enabled: boolean): void => {
                if (this.optionsLocked()) { this.fullLogRevision++; return; }
                this.fullLogEnabled = enabled;
                if (enabled) { this.selectedModules = diagnosticAllModules(); }
              } })
          }.width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().surface)

          Column() {
            ForEach(this.moduleSpecs, (spec: DiagnosticModuleSpec, index: number) => {
              Row() {
                Checkbox({ name: 'diagnostic-' + spec.id, group: 'diagnostic-modules' })
                  .select(this.moduleSelected(spec.id))
                  .contentModifier(liquidCheckbox(appUiSwitchOnColor(this.accentColor, this.pal().text)))
                  .enabled(!this.optionsLocked() && !this.fullLogEnabled && !spec.alwaysEnabled)
                  .accessibilityText(spec.label)
                  .onChange((selected: boolean): void => { this.toggleModule(spec.id, selected); })
                Text(spec.label).fontSize(AppType.body.size).fontColor(this.pal().text)
                  .fontFamily(this.font()).margin({ left: AppSpace.md }).layoutWeight(1)
                  .accessibilityLevel('no')
                if (spec.alwaysEnabled) {
                  Text(t('diagnostic_errors.diagnosticcapturesettingsshe.74052f', undefined, '始终启用', this.i18nRevision)).fontSize(AppType.caption.size).fontColor(this.pal().text3).fontFamily(this.font())
                }
              }
              .width('100%').constraintSize({ minHeight: AppSize.minTouchTarget })
              .padding({ left: AppSpace.lg, right: AppSpace.lg })
              if (index < this.moduleSpecs.length - 1) {
                Divider().strokeWidth(AppStroke.hairline).color(this.pal().divider).margin({ left: 50 })
              }
            }, (spec: DiagnosticModuleSpec): string => spec.id)
          }
          .width('100%').borderRadius(AppRadius.xl).backgroundColor(this.pal().card)
          .border({ width: AppStroke.hairline, color: this.pal().cardBorder, style: BorderStyle.Solid })
          .margin({ top: AppSpace.lg })

          Column({ space: AppSpace.sm }) {
            Text(t('diagnostic_errors.diagnosticcapturesettingsshe.4ca624', undefined, '隐私说明', this.i18nRevision)).fontSize(AppType.footnote.size).fontWeight(AppWeight.medium)
              .fontColor(this.pal().text).fontFamily(this.font())
            Text(t('diagnostic_errors.diagnosticcapturesettingsshe.dd4234', undefined, '全量模式只扩大结构化诊断覆盖范围，仍不包含密码、密钥正文、主机地址、终端内容、文件路径、剪贴板、屏幕或数据库内容。应用进程被系统终止时，未保存日志会丢失。', this.i18nRevision))
              .fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight + 2).fontColor(this.pal().text2)
              .fontFamily(this.font())
          }
          .width('100%').alignItems(HorizontalAlign.Start).padding(AppSpace.lg)
          .borderRadius(AppRadius.xl).backgroundColor(this.pal().surface).margin({ top: AppSpace.lg })
          .accessibilityGroup(true)
        }
        .width('100%').padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, bottom: AppSpace.lg })
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)

      // A fixed action bar: saving never needs a scroll to the end.
      Column({ space: AppSpace.md }) {
        if (this.message !== '') {
          Text(this.message).fontSize(AppType.caption.size).lineHeight(AppType.caption.lineHeight)
            .fontColor(this.messageIsError ? this.pal().danger : this.pal().text2)
            .fontFamily(this.font()).width('100%')
        }
        Row({ space: AppSpace.md }) {
          if (this.phase !== 'idle') {
            AppButton({ label: t('diagnostic_errors.diagnosticcapturesettingsshe.ea4899', undefined, '丢弃', this.i18nRevision), kind: AppButtonKind.DANGER, buttonSize: AppButtonSize.LG, stretch: true,
              isEnabled: this.phase !== 'saving', onTap: (): void => { this.confirmDiscard(); } })
              .layoutWeight(1)
          }
          AppButton({ label: this.primaryButtonText(), kind: AppButtonKind.PRIMARY, buttonSize: AppButtonSize.LG,
            stretch: true, isEnabled: this.phase !== 'saving', loading: this.phase === 'saving',
            onTap: (): void => { this.primaryAction(); } })
            .layoutWeight(this.phase === 'idle' ? 1 : 2)
        }.width('100%')
      }
      .width('100%')
      .padding({ left: AppSpace.xxxl, right: AppSpace.xxxl, top: AppSpace.lg, bottom: AppSpace.xxxl })
      .border({ width: { top: AppStroke.hairline }, color: { top: this.pal().divider } })
    }
    .width('100%')
    .constraintSize({ maxWidth: SHEET_MAX_WIDTH })
    // The host sheet sets the height (fitted to the window); the body scrolls inside it.
    .height('100%')
    .backgroundColor(this.pal().sheetBg)
    .backgroundBlurStyle(BlurStyle.Regular)
    .borderRadius(this.breakpoint === 'sm' ?
      { topLeft: AppRadius.xxl, topRight: AppRadius.xxl, bottomLeft: 0, bottomRight: 0 } : AppRadius.xxxl)
  }
}
