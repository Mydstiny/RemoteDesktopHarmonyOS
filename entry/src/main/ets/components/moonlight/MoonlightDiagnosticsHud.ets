import {
  MoonlightDiagnosticsSnapshot,
  moonlightMetric
} from '../../services/MoonlightUiPolicy';

import { AppRadius, AppSize, AppSpace, AppType, AppWeight } from '../../common/AppTokens';
import { SessionGlassTone, sessionGlass } from '../../common/SessionGlass';
import { AppButton, AppButtonKind, AppButtonSize } from '../ui/AppButton';
import { t, I18N_STORAGE_REVISION_KEY } from '../../services/i18n/I18nService';

// The HUD floats over the stream in the session's glass: a capsule of two numbers that opens into grouped rows. Its
// rows update every stats tick, so it only takes static sizes here (no animation, no extra state).
const EMPTY_MOONLIGHT_DIAGNOSTICS: MoonlightDiagnosticsSnapshot = {
  available: false, transportReady: false, videoReady: false, audioReady: false,
  inputReady: false, fps: -1, latencyMs: -1, bitrateKbps: -1,
  configuredBitrateKbps: -1, packetLossPercent: -1, codec: '', width: 0, height: 0,
  targetFps: -1, acceptedVideoFrames: 0, droppedVideoFrames: 0,
  decoderQueueDepth: -1,
  decodeP50Us: -1, decodeP95Us: -1, renderP50Us: -1, renderP95Us: -1,
  codecLatencyMs: -1, codecLatencyMaxMs: -1, surfaceUpdateFailures: 0,
  surfaceCoalescedNotifications: 0, acceptedAudioPackets: 0,
  rejectedAudioPackets: 0, audioBytes: 0, audioUnderruns: -1,
  inputAccepted: 0, inputDrops: -1, presentedFrames: 0, videoBytes: 0,
  ingressAgeMs: -1, presentationAgeMs: -1, stalled: false
};

/**
 * Keep each expanded metric on a primitive reactive boundary. ArkUI API 23
 * can cache @Builder arguments while the surrounding interface-typed
 * snapshot changes; component @Prop primitives update without rebuilding the
 * entire HUD or requiring a collapse/expand cycle.
 */
@Component
struct MoonlightDiagnosticsMetricRow {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Prop label: string = '';
  @Prop value: string = '—';
  @Prop sampleEpoch: number = 0;

  private reactiveValue(): string {
    if (this.sampleEpoch < 0) { return '—'; }
    return this.value;
  }

  build() {
    Row() {
      Text(this.label).fontSize(AppType.caption.size).fontColor(this.gt().ink2).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.reactiveValue()).fontSize(AppType.caption.size).fontWeight(AppWeight.medium).fontColor(this.gt().ink)
        .fontFeature('"tnum" 1')
    }.width('100%').height(AppSize.iconLg)
  }
}

@Component
struct MoonlightDiagnosticsReadiness {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @Prop label: string = '';
  @Prop ready: boolean = false;
  @Prop sampleEpoch: number = 0;

  private reactiveReady(): boolean {
    return this.sampleEpoch >= 0 && this.ready;
  }

  build() {
    Row({ space: AppSpace.xs }) {
      Column().width(AppSpace.sm).height(AppSpace.sm).borderRadius(AppRadius.full)
        .backgroundColor(this.reactiveReady() ? this.gt().good : this.gt().faint)
      Text(this.label).fontSize(AppType.caption.size)
        .fontColor(this.reactiveReady() ? this.gt().ink : this.gt().ink3)
    }
    .padding({ left: AppSpace.md, right: AppSpace.md, top: AppSpace.xs, bottom: AppSpace.xs })
    .borderRadius(AppRadius.full).backgroundColor(this.gt().track)
  }
}

@Component
export struct MoonlightDiagnosticsHud {
  @StorageProp('currentTheme') glassTheme: string = 'light';
  private gt(): SessionGlassTone { return sessionGlass(this.glassTheme === 'dark'); }
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop snapshot: MoonlightDiagnosticsSnapshot = EMPTY_MOONLIGHT_DIAGNOSTICS;
  @Prop sampleEpoch: number = 0;
  @Prop @Watch('onExternalGeometryChange') expanded: boolean = false;
  @Prop @Watch('onExternalGeometryChange') x: number = 18;
  @Prop @Watch('onExternalGeometryChange') y: number = 18;
  @Prop @Watch('onExternalGeometryChange') viewportWidth: number = 360;
  @Prop @Watch('onExternalGeometryChange') viewportHeight: number = 640;
  @State private panelX: number = 18;
  @State private panelY: number = 18;
  @State private dragOffsetX: number = 0;
  @State private dragOffsetY: number = 0;
  @State private dragging: boolean = false;
  private dragAnchorX: number = 18;
  private dragAnchorY: number = 18;
  onToggle: () => void = (): void => {};
  onPositionChange: (x: number, y: number) => void = (_x: number, _y: number): void => {};
  onCopySanitized: () => void = (): void => {};

  aboutToAppear(): void {
    this.panelX = this.clampX(this.x);
    this.panelY = this.clampY(this.y);
  }

  private panelWidth(): number {
    return this.expanded ? 336 : 172;
  }

  private clampX(value: number): number {
    const minimumVisible: number = 64;
    const minimum: number = Math.min(8, -this.panelWidth() + minimumVisible);
    const maximum: number = Math.max(8, this.viewportWidth - minimumVisible);
    return Math.max(minimum, Math.min(maximum, value));
  }

  private clampY(value: number): number {
    // Only the title bar must remain on-screen. The expanded metrics may move
    // outside the viewport so a landscape phone is not artificially limited
    // to a tiny vertical drag range, while the panel can always be recovered.
    const maximum: number = Math.max(8, this.viewportHeight - 36);
    return Math.max(8, Math.min(maximum, value));
  }

  private onExternalGeometryChange(): void {
    if (this.dragging) { return; }
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    this.panelX = this.clampX(this.x);
    this.panelY = this.clampY(this.y);
  }

  private finishDrag(): void {
    this.panelX = this.clampX(this.dragAnchorX + this.dragOffsetX);
    this.panelY = this.clampY(this.dragAnchorY + this.dragOffsetY);
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    this.dragging = false;
    this.onPositionChange(this.panelX, this.panelY);
  }

  private beginDrag(): void {
    this.dragging = true;
    this.dragAnchorX = this.panelX;
    this.dragAnchorY = this.panelY;
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
  }

  private updateDrag(event: GestureEvent): void {
    // Keep the recognizer's layout origin fixed while rendering the movement
    // as a transform. Repositioning during recognition moves the local
    // gesture space under the finger and causes jitter.
    this.dragOffsetX = this.clampX(this.dragAnchorX + event.offsetX) -
      this.dragAnchorX;
    this.dragOffsetY = this.clampY(this.dragAnchorY + event.offsetY) -
      this.dragAnchorY;
  }

  private cancelDrag(): void {
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    this.dragging = false;
  }

  private statusLabel(): string {
    if (!this.reactiveSnapshot().available) { return t('moonlight.moonlightdiagnosticshud.25d23b', undefined, '等待', this.i18nRevision); }
    return this.reactiveSnapshot().stalled ? t('moonlight.moonlightdiagnosticshud.0d283f', undefined, '卡帧', this.i18nRevision) : t('moonlight.moonlightdiagnosticshud.bd1ab1', undefined, '实时', this.i18nRevision);
  }

  private statusColor(): string {
    if (!this.reactiveSnapshot().available) { return this.gt().faint; }
    return this.reactiveSnapshot().stalled ? this.gt().danger : this.gt().good;
  }

  private reactiveSnapshot(): MoonlightDiagnosticsSnapshot {
    // Reading the primitive epoch makes every metric update function depend on
    // the current sample, even if this platform revision does not invalidate a
    // child for an interface-typed object replacement alone.
    if (this.sampleEpoch < 0) { return EMPTY_MOONLIGHT_DIAGNOSTICS; }
    return this.snapshot;
  }

  build() {
    Stack() {
      Column() {
        Row({ space: AppSpace.md }) {
          Column().width(AppSpace.md).height(AppSpace.md).borderRadius(AppRadius.full)
            .backgroundColor(this.statusColor()).accessibilityText(this.statusLabel())
          Text(moonlightMetric(this.reactiveSnapshot().fps, ' FPS')).fontSize(AppType.body.size)
            .fontWeight(AppWeight.bold).fontColor(this.gt().ink).fontFeature('"tnum" 1').maxLines(1)
          Text(moonlightMetric(this.reactiveSnapshot().latencyMs, ' ms')).fontSize(AppType.body.size)
            .fontColor(this.gt().ink2).fontFeature('"tnum" 1').maxLines(1)
          Blank().layoutWeight(1)
          if (this.expanded) {
            Text(this.statusLabel()).fontSize(AppType.caption.size).fontWeight(AppWeight.medium)
              .fontColor(this.statusColor())
          }
          SymbolGlyph(this.expanded ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
            .fontSize(AppSize.iconXs).fontColor([this.gt().ink2])
        }
        .width('100%').height(AppSize.iconLg + AppSpace.xs)
        .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
        // A tap expands/collapses; a drag moves the HUD. Keeping both
        // recognizers on the title itself avoids the child tap recognizer
        // starving the parent pan recognizer on API 23.
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            TapGesture({ count: 1 }).onAction((): void => { this.onToggle(); }),
            PanGesture({ fingers: 1, direction: PanDirection.All, distance: 3 })
              .onActionStart((_event: GestureEvent): void => { this.beginDrag(); })
              .onActionUpdate((event: GestureEvent): void => { this.updateDrag(event); })
              .onActionEnd((_event: GestureEvent): void => { this.finishDrag(); })
              .onActionCancel((): void => { this.cancelDrag(); })
          )
        )

        if (this.expanded) {
          Row({ space: AppSpace.sm }) {
            MoonlightDiagnosticsReadiness({ label: t('moonlight.moonlightdiagnosticshud.0cbda6', undefined, '网络', this.i18nRevision),
              ready: this.reactiveSnapshot().transportReady, sampleEpoch: this.sampleEpoch })
            MoonlightDiagnosticsReadiness({ label: t('moonlight.moonlightdiagnosticshud.fa4e33', undefined, '视频', this.i18nRevision),
              ready: this.reactiveSnapshot().videoReady, sampleEpoch: this.sampleEpoch })
            MoonlightDiagnosticsReadiness({ label: t('moonlight.moonlightcontrolcenter.461189', undefined, '音频', this.i18nRevision),
              ready: this.reactiveSnapshot().audioReady, sampleEpoch: this.sampleEpoch })
            MoonlightDiagnosticsReadiness({ label: t('moonlight.moonlightdiagnosticshud.e88504', undefined, '输入', this.i18nRevision),
              ready: this.reactiveSnapshot().inputReady, sampleEpoch: this.sampleEpoch })
          }.width('100%').margin({ top: AppSpace.lg, bottom: AppSpace.md })
          Column() {
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.7dbd83', undefined, '实时 VBR / 请求上限', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().bitrateKbps, ' Kbps') + ' / ' +
              moonlightMetric(this.reactiveSnapshot().configuredBitrateKbps, ' Kbps'),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.116572', undefined, '视频丢帧率', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().packetLossPercent, '%', 2),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.c94faa', undefined, '编码', this.i18nRevision),
            value: this.reactiveSnapshot().codec === '' ? '—' : this.reactiveSnapshot().codec,
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.bfffd0', undefined, '画面', this.i18nRevision),
            value: this.reactiveSnapshot().width > 0 && this.reactiveSnapshot().height > 0 ?
              this.reactiveSnapshot().width.toString() + ' × ' +
                this.reactiveSnapshot().height.toString() + ' @ ' +
                moonlightMetric(this.reactiveSnapshot().targetFps, ' FPS') : '—',
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.ced794', undefined, '视频接收 / 丢弃', this.i18nRevision),
            value: this.reactiveSnapshot().acceptedVideoFrames.toString() + ' / ' +
              this.reactiveSnapshot().droppedVideoFrames.toString(), sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.8f32ac', undefined, '解码队列', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().decoderQueueDepth, ''),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.553427', undefined, '解码延迟 / 峰值', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().codecLatencyMs, ' ms') + ' / ' +
              moonlightMetric(this.reactiveSnapshot().codecLatencyMaxMs, ' ms'),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.63479c', undefined, '画面推进距今', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().presentationAgeMs, ' ms'),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.da332e', undefined, '码流推进距今', this.i18nRevision),
            value: moonlightMetric(this.reactiveSnapshot().ingressAgeMs, ' ms'),
            sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.ef83c1', undefined, '音频接收 / 拒绝', this.i18nRevision),
            value: this.reactiveSnapshot().acceptedAudioPackets.toString() + ' / ' +
              this.reactiveSnapshot().rejectedAudioPackets.toString(), sampleEpoch: this.sampleEpoch })
          MoonlightDiagnosticsMetricRow({ label: t('moonlight.moonlightdiagnosticshud.c43268', undefined, '输入接收 / 拒绝', this.i18nRevision),
            value: this.reactiveSnapshot().inputAccepted.toString() + ' / ' +
              moonlightMetric(this.reactiveSnapshot().inputDrops, ''), sampleEpoch: this.sampleEpoch })
          }.width('100%').padding({ left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.md })
            .borderRadius(AppRadius.xl).backgroundColor(this.gt().card)
          AppButton({ label: t('moonlight.moonlightdiagnosticshud.2d2264', undefined, '复制脱敏诊断', this.i18nRevision),
            kind: AppButtonKind.SECONDARY, buttonSize: AppButtonSize.SM, stretch: true,
            onTap: (): void => { this.onCopySanitized(); } }).width('100%').margin({ top: AppSpace.lg })
        }
      }
      .width(this.panelWidth())
      .padding(this.expanded ? { left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.md, bottom: AppSpace.lg } :
        { left: AppSpace.lg, right: AppSpace.lg, top: AppSpace.sm, bottom: AppSpace.sm })
      .borderRadius(this.expanded ? AppRadius.xxl : AppRadius.full)
      .backgroundEffect(this.gt().menuEffect).linearGradient(this.gt().sheen)
      .border(this.gt().rim).shadow(this.gt().menuShadow)
      .position({ x: this.panelX, y: this.panelY })
      .translate({ x: this.dragOffsetX, y: this.dragOffsetY })
      .hitTestBehavior(HitTestMode.BLOCK_HIERARCHY)
      // The collapsed HUD is mostly its FPS row. Keeping the pan recognizer on
      // the title alone left less than half of the visible card draggable and
      // made a body drag fall through to the stream input surface. The whole
      // card is the drag target; the title tap above remains the expand toggle.
      .priorityGesture(
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 3 })
          .onActionStart((_event: GestureEvent): void => { this.beginDrag(); })
          .onActionUpdate((event: GestureEvent): void => { this.updateDrag(event); })
          .onActionEnd((_event: GestureEvent): void => { this.finishDrag(); })
          .onActionCancel((): void => { this.cancelDrag(); })
      )
      .accessibilityGroup(true)
      .accessibilityText(t('moonlight.moonlightdiagnosticshud.6b760e', undefined, 'Moonlight 性能监控，', this.i18nRevision) + this.statusLabel() + t('common.punct.comma_sep', undefined, '，', this.i18nRevision) +
        moonlightMetric(this.reactiveSnapshot().fps, ' FPS'))
    }
    .width('100%').height('100%').backgroundColor(Color.Transparent)
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
