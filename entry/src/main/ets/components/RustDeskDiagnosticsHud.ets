import { appUiTint } from '../common/AppUiColorPolicy';
import { SessionTrafficView } from '../services/SessionTrafficSampler';
import { SessionTrafficHud } from './SessionTrafficHud';
import {
  LocalResourceStats,
  RendererViewport,
  RustDeskDiagnosticsSnapshot,
  RustDeskMultiCanvasPreviewSnapshot
} from '../types/rdpnapi';
import {
  formatDiagnosticBitrate,
  formatDiagnosticBytes,
  formatDiagnosticDurationUs,
  formatDiagnosticFrameRate,
  formatDiagnosticLatency,
  RustDeskCodecAlignment,
  rustDeskCodecAlignment,
  rustDeskDiagnosticsStreamState
} from '../services/RustDeskDiagnosticsPolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

const EMPTY_DIAGNOSTICS: RustDeskDiagnosticsSnapshot = {
  supported: false,
  sessionActive: false,
  protocolSnapshotAvailable: false,
  videoSeen: false,
  receivedRateAvailable: false,
  presentedRateAvailable: false,
  decodeRateAvailable: false,
  remoteInputPermissionKnown: false,
  remoteInputAllowed: true,
  remoteClipboardPermissionKnown: false,
  remoteClipboardAllowed: true,
  remoteFilePermissionKnown: false,
  remoteFileAllowed: true,
  sessionId: -1,
  latencyMs: -1,
  targetBitrateKbps: 0,
  requestedImageQuality: -1,
  effectiveImageQuality: -1,
  sentImageQuality: -1,
  qualityProfile: -1,
  qualityFps: 0,
  qualityRequestedGeneration: 0,
  qualityAppliedGeneration: 0,
  qualityUpdateStatus: 0,
  videoMessages: 0,
  receivedFrames: 0,
  keyframes: 0,
  receivedBytes: 0,
  audioFrames: 0,
  cadenceGaps: 0,
  maxCadenceGapMs: 0,
  testDelayCount: 0,
  receivedFps: 0,
  displayFps: 0,
  decodeFps: 0,
  bitrateKbps: 0,
  codec: -1,
  width: 0,
  height: 0,
  connectionPath: 'unknown',
  lastFrameAtMs: 0,
  lastFrameAgeMs: -1,
  lastPresentedAtMs: 0,
  lastPresentedFrameAgeMs: -1,
  decodeOk: 0,
  decodeErrors: 0,
  decodeP50Us: 0,
  decodeP95Us: 0,
  decodeMaxUs: 0,
  presentedFrames: 0,
  presentationRejected: 0,
  lastDirtyX: -1,
  lastDirtyY: -1,
  lastDirtyWidth: 0,
  lastDirtyHeight: 0,
  requestedColorDepth: '',
  effectiveColorDepth: 0,
  inputEventsSent: 0,
  inputEventsDropped: 0,
  presentationWindowSamples: 0,
  presentationWindowMs: 0,
  renderP50Us: 0,
  renderP95Us: 0,
  renderMaxUs: 0,
  queueDepth: 0,
  queueMax: 0,
  droppedFrames: 0,
  decoderBackend: 'unknown'
};

const EMPTY_RESOURCES: LocalResourceStats = {
  supported: false,
  cpuAvailable: false,
  cpuPercent: -1,
  memoryBytes: 0,
  memoryAvailable: false,
  gpuAvailable: false,
  gpuPercent: -1,
  sampledAtMs: 0
};
const EMPTY_MULTI_CANVAS_PREVIEW: RustDeskMultiCanvasPreviewSnapshot = {
  supported: false, active: false, display: -1, status: 'inactive', reason: '',
  decoderBackend: 'paused', sourceWidth: 0, sourceHeight: 0, codec: -1,
  lastDecodeResult: 0, receivedFrames: 0, acceptedFrames: 0, droppedFrames: 0,
  presentedFrames: 0, queueDepth: 0, inputDroppedFrames: 0
};
const DRAG_COMMIT_THRESHOLD = 5;

interface RustDeskDiagnosticMetric {
  label: string;
  value: string;
}

@Component
export struct RustDeskDiagnosticsHud {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop traffic: SessionTrafficView = new SessionTrafficView();
  @Prop diagnostics: RustDeskDiagnosticsSnapshot = EMPTY_DIAGNOSTICS;
  @Prop presentationViewport: RendererViewport | null = null;
  @Prop localResources: LocalResourceStats = EMPTY_RESOURCES;
  @Prop multiCanvasPreview: RustDeskMultiCanvasPreviewSnapshot = EMPTY_MULTI_CANVAS_PREVIEW;
  @Prop protocolLabel: string = 'RustDesk';
  /** 虚拟组网: 「家庭网络 · 直连 12 ms」 (spec 13); '' hides the row. */
  @Prop routeLine: string = '';
  @Prop geometryEpoch: number = 0;
  @Prop surfaceWidth: number = 0;
  @Prop surfaceHeight: number = 0;
  @Prop refreshMs: number = 1000;
  @Prop requestedEncoding: string = '';
  @Prop requestedCodecPreference: number = 0;
  @Prop requestedColorDepth: string = '';
  @Prop requestedFrameRate: number = 0;
  @Prop metricMask: number = 63;
  @Prop proEnabled: boolean = false;
  @Prop expanded: boolean = false;
  @Prop attachSide: string = 'left';
  @Prop handleX: number = -48;
  @Prop panelX: number = 8;
  @Prop panelY: number = 58;
  @Prop measurementGeneration: number = -1;
  @Prop measurementToken: string = '';
  @StorageProp('accentColor') accentColor: string = '#007DFF';
  onToggle: () => void = (): void => {};
  onPositionChange: (x: number, y: number, fromPanel: boolean) => void =
    (_x: number, _y: number, _fromPanel: boolean): void => {};
  onMeasured: (generation: number, measurementToken: string,
    x: number, y: number, width: number, height: number) => void =
    (_generation: number, _token: string, _x: number, _y: number,
      _width: number, _height: number): void => {};
  @State private dragOffsetX: number = 0;
  @State private dragOffsetY: number = 0;
  @State private dragging: boolean = false;
  @State private dragMoved: boolean = false;

  private frameSizeLabel(width: number, height: number): string {
    return width > 0 && height > 0 ? width.toString() + ' × ' + height.toString() : '—';
  }

  private hasDecodedSize(): boolean {
    return (this.presentationViewport?.decodedWidth ?? 0) > 0 &&
      (this.presentationViewport?.decodedHeight ?? 0) > 0;
  }

  private outputScaleLabel(): string {
    const scale: number = this.presentationViewport?.outputScalePercent ?? 0;
    return scale > 0 ? Math.max(1, Math.round(scale)).toString() + '%' : '—';
  }

  private isStreamStale(): boolean {
    return this.diagnostics.videoSeen && this.diagnostics.lastFrameAgeMs >= 3000;
  }

  private vncPresentationState(): string {
    if (!this.diagnostics.sessionActive) { return t('rustdesk.rustdeskdiagnosticshud.2d7e7f', undefined, '会话未激活', this.i18nRevision); }
    if (!this.diagnostics.videoSeen) { return t('rustdesk.rustdeskdiagnosticshud.678d8a', undefined, '等待服务器首帧', this.i18nRevision); }
    const staleThresholdMs: number = Math.max(3000, this.refreshMs * 6);
    if (this.diagnostics.lastFrameAgeMs >= staleThresholdMs) {
      return t('rustdesk.rustdeskdiagnosticshud.94f561', undefined, '服务器停止更新', this.i18nRevision);
    }
    if (this.diagnostics.presentedFrames === 0) {
      return this.diagnostics.presentationRejected > 0 ? t('rustdesk.rustdeskdiagnosticshud.7c0ebd', undefined, '画布拒绝首帧', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.5b9c6d', undefined, '首帧等待送显', this.i18nRevision);
    }
    if (this.diagnostics.lastPresentedFrameAgeMs >= staleThresholdMs) {
      return this.diagnostics.presentationRejected > 0 ? t('rustdesk.rustdeskdiagnosticshud.597572', undefined, '画布送显受阻', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.87866f', undefined, '送显链路停滞', this.i18nRevision);
    }
    return t('rustdesk.rustdeskdiagnosticshud.5b2b7c', undefined, '画面持续更新', this.i18nRevision);
  }

  private connectionPathLabel(): string {
    if (this.diagnostics.connectionPath === 'direct') { return t('rustdesk.rustdeskdiagnosticshud.a1f653', undefined, 'TCP 直连', this.i18nRevision); }
    if (this.diagnostics.connectionPath === 'repeater') { return 'UltraVNC Repeater'; }
    if (this.diagnostics.connectionPath === 'relay') { return t('rustdesk.rustdeskdiagnosticshud.fa5cd5', undefined, 'RustDesk 中继', this.i18nRevision); }
    return this.diagnostics.connectionPath === '' ? t('rustdesk.rustdeskdiagnosticshud.d9c32a', undefined, '未知', this.i18nRevision) : this.diagnostics.connectionPath;
  }

  private remotePermissionLabel(): string {
    // The server only announces disabled permissions; silence means control is allowed.
    if (!this.diagnostics.remoteInputPermissionKnown) { return t('rustdesk.rustdeskdiagnosticshud.762dfd', undefined, '允许控制（默认）', this.i18nRevision); }
    return this.diagnostics.remoteInputAllowed ? t('rustdesk.rustdeskdiagnosticshud.54d7df', undefined, '允许控制', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.e0c8e5', undefined, '仅查看', this.i18nRevision);
  }

  private imageQualityLabel(quality: number): string {
    if (quality === 0) { return t('rustdesk.rustdeskdiagnosticshud.eb66a7', undefined, '流畅', this.i18nRevision); }
    if (quality === 1) { return t('rustdesk.rustdeskdiagnosticshud.d86368', undefined, '平衡', this.i18nRevision); }
    if (quality === 2) { return t('rustdesk.rustdeskdiagnosticshud.c2686b', undefined, '画质优先', this.i18nRevision); }
    if (quality === 2000 * 256) { return t('rustdesk.rustdeskdiagnosticshud.3c3e73', undefined, '最高画质', this.i18nRevision); }
    if (quality >= 10 * 256 && quality <= 2000 * 256 && quality % 256 === 0) {
      return t('rustdesk.rustdeskdiagnosticshud.beeef1', undefined, '自定义 ', this.i18nRevision) + (quality / 256).toString() + '%';
    }
    return t('rustdesk.rustdeskdiagnosticshud.af807e', undefined, '未上报', this.i18nRevision);
  }

  private imageQualityProfileLabel(profile: number): string {
    if (profile === 0) { return 'Stable'; }
    if (profile === 1) { return 'Balanced'; }
    if (profile === 2) { return 'Performance'; }
    if (profile === 3) { return 'Custom'; }
    return t('rustdesk.rustdeskdiagnosticshud.af807e', undefined, '未上报', this.i18nRevision);
  }

  private imageQualityStateLabel(): string {
    if (this.diagnostics.qualityUpdateStatus === 1) { return t('rustdesk.rustdeskdiagnosticshud.63e228', undefined, '等待发送', this.i18nRevision); }
    if (this.diagnostics.qualityUpdateStatus === 2) {
      return this.diagnostics.qualityAppliedGeneration === this.diagnostics.qualityRequestedGeneration ?
        t('rustdesk.rustdeskdiagnosticshud.afb629', undefined, '已发送', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.84b756', undefined, '与当前设置不一致', this.i18nRevision);
    }
    if (this.diagnostics.qualityUpdateStatus === 3) { return t('rustdesk.rustdeskdiagnosticshud.e767d3', undefined, '发送失败', this.i18nRevision); }
    return t('rustdesk.rustdeskdiagnosticshud.1bd440', undefined, '连接初始值', this.i18nRevision);
  }

  private codecAlignment(): RustDeskCodecAlignment {
    return rustDeskCodecAlignment(
      this.requestedCodecPreference, this.diagnostics.codec, this.diagnostics.videoSeen, this.diagnostics);
  }

  private vncRequestedColorDepth(): string {
    const requested: string = this.diagnostics.requestedColorDepth !== '' ?
      this.diagnostics.requestedColorDepth : this.requestedColorDepth;
    return requested === '' || requested === 'auto' ? t('rustdesk.rustdeskdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision) : requested + ' bit';
  }

  private handleEffectiveX(): number {
    return this.handleX + this.dragOffsetX;
  }

  private panelEffectiveX(): number {
    return this.panelX + this.dragOffsetX;
  }

  private effectiveY(): number {
    return this.panelY + this.dragOffsetY;
  }

  private dockBackground(): string {
    return this.dragging ? 'rgba(12,16,24,0.92)' : 'rgba(12,16,24,0.78)';
  }

  private dockBorder(): string {
    return this.expanded ? appUiTint(this.accentColor, '80') : 'rgba(255,255,255,0.18)';
  }

  private visiblePanelWidth(): number {
    const viewportWidth: number = this.surfaceWidth > 0 ? this.surfaceWidth : 360;
    return Math.min(270, Math.max(1, viewportWidth - 16));
  }

  private desiredPanelHeight(): number {
    if (this.protocolLabel === 'VNC') { return 520; }
    return this.proEnabled ? 540 : 375;
  }

  private visiblePanelHeight(): number {
    if (this.surfaceHeight <= 0) { return this.desiredPanelHeight(); }
    const available: number = this.surfaceHeight - Math.max(8, this.effectiveY()) - 8;
    return Math.max(112, Math.min(this.desiredPanelHeight(), available));
  }

  private finishDrag(fromPanel: boolean): void {
    const x: number = fromPanel ? this.panelEffectiveX() : this.handleEffectiveX();
    const y: number = this.effectiveY();
    const moved: boolean = this.dragMoved;
    this.dragging = false;
    this.dragMoved = false;
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    if (!moved) {
      return;
    }
    this.onPositionChange(x, y, fromPanel);
  }

  private cancelDrag(): void {
    this.dragging = false;
    this.dragMoved = false;
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
  }

  private overlayAreaChangeHandler(fromPanel: boolean): (oldArea: Area, next: Area) => void {
    const generation: number = this.measurementGeneration;
    const token: string = this.measurementToken;
    const x: number = fromPanel ? this.panelEffectiveX() : this.handleEffectiveX();
    const y: number = this.effectiveY();
    return (_old: Area, next: Area): void => {
      const width: number = next.width as number;
      const height: number = next.height as number;
      if (Number.isFinite(width) && Number.isFinite(height) && width > 0 && height > 0) {
        this.onMeasured(generation, token, x, y, width, height);
      }
    };
  }

  @Builder
  private metricLine(metric: RustDeskDiagnosticMetric) {
    Row() {
      Text(metric.label).fontSize(10).fontColor('rgba(255,255,255,0.62)').layoutWeight(1)
      Text(metric.value).fontSize(10).fontColor('#FFFFFF').fontFamily('monospace')
    }.width('100%').height(19)
  }

  @Builder
  private panelContent() {
    Column() {
      Row() {
        Text(this.protocolLabel === 'VNC' ? t('rustdesk.rustdeskdiagnosticshud.b1086e', undefined, 'VNC 性能监视', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.943724', undefined, '连接诊断', this.i18nRevision))
          .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
        Blank().layoutWeight(1)
        if (this.protocolLabel === 'VNC') {
          Text('RAW BGRA').fontSize(9).fontColor(this.accentColor).fontWeight(FontWeight.Bold)
        } else {
          Text(this.proEnabled ? t('rustdesk.hud.advanced', undefined, '详细', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.5f83e7', undefined, '基础', this.i18nRevision)).fontSize(9).fontColor(this.accentColor)
            .fontWeight(FontWeight.Bold)
        }
        Text(this.attachSide === 'left' ? '‹' : '›').fontSize(18).fontColor('#FFFFFF')
          .width(22).textAlign(TextAlign.Center).margin({ left: 4 })
      }
      .width('100%').margin({ bottom: 4 })
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 1 }).onAction((): void => { this.onToggle(); }),
          PanGesture({ fingers: 1, distance: 5 })
            .onActionStart((_event: GestureEvent): void => {
              this.dragging = true;
              this.dragMoved = false;
              this.dragOffsetX = 0;
              this.dragOffsetY = 0;
            })
            .onActionUpdate((event: GestureEvent): void => {
              this.dragOffsetX = event.offsetX;
              this.dragOffsetY = event.offsetY;
              if (Math.sqrt(event.offsetX * event.offsetX + event.offsetY * event.offsetY) >=
                DRAG_COMMIT_THRESHOLD) {
                this.dragMoved = true;
              }
            })
            .onActionEnd((_event: GestureEvent): void => { this.finishDrag(true); })
            .onActionCancel((): void => { this.cancelDrag(); })
        )
      )

      Scroll() {
        Column() {
          // API 23 only retains reactive Builder updates for a single object-literal
          // argument. Do not change these metric rows back to separate label/value
          // arguments: that captures the values from the instant the dock opens.
          this.metricLine({
        label: t('rustdesk.rustdeskdiagnosticshud.62e951', undefined, '状态', this.i18nRevision),
        value: this.protocolLabel === 'VNC' ? this.vncPresentationState() :
          rustDeskDiagnosticsStreamState(this.diagnostics.videoSeen, this.diagnostics.lastFrameAgeMs)
      })
      if (this.routeLine !== '') {
        this.metricLine({ label: t('rustdesk.rustdeskdiagnosticshud.5922d9', undefined, '线路', this.i18nRevision), value: this.routeLine })
      }
      this.metricLine({
        label: t('rustdesk.rustdeskdiagnosticshud.e9f092', undefined, '延迟', this.i18nRevision),
        value: this.diagnostics.protocolSnapshotAvailable ?
          formatDiagnosticLatency(this.diagnostics.latencyMs) : t('rustdesk.rustdeskdiagnosticshud.937f1a', undefined, '等待往返采样', this.i18nRevision)
      })
      if (this.protocolLabel !== 'VNC') {
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.fd774c', undefined, '远端权限', this.i18nRevision),
          value: this.remotePermissionLabel()
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.0d4d4f', undefined, '远端目标码率', this.i18nRevision),
          value: this.diagnostics.targetBitrateKbps > 0 ?
            formatDiagnosticBitrate(this.diagnostics.targetBitrateKbps) + ' #' +
              this.diagnostics.testDelayCount.toString() : t('rustdesk.rustdeskdiagnosticshud.d76469', undefined, '远端未报告', this.i18nRevision)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.8634c8', undefined, '画质 请求/本地/已发送', this.i18nRevision),
          value: this.imageQualityLabel(this.diagnostics.requestedImageQuality) + '/' +
            this.imageQualityLabel(this.diagnostics.effectiveImageQuality) + '/' +
            this.imageQualityLabel(this.diagnostics.sentImageQuality)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.623f78', undefined, '画质更新', this.i18nRevision),
          value: this.imageQualityStateLabel() + ' #' +
            this.diagnostics.qualityAppliedGeneration.toString() + '/' +
            this.diagnostics.qualityRequestedGeneration.toString()
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.0e9e1a', undefined, '画质档位/FPS', this.i18nRevision),
          value: this.imageQualityProfileLabel(this.diagnostics.qualityProfile) + '/' +
            this.diagnostics.qualityFps.toString()
        })
        if (this.multiCanvasPreview.active || this.multiCanvasPreview.reason.length > 0) {
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.14f26d', undefined, '第二画布', this.i18nRevision),
            value: 'D' + this.multiCanvasPreview.display.toString() + ' ' +
              this.multiCanvasPreview.status + ' / ' + this.multiCanvasPreview.decoderBackend
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.d806e9', undefined, '预览 送显/丢帧/队列', this.i18nRevision),
            value: this.multiCanvasPreview.presentedFrames.toString() + '/' +
              this.multiCanvasPreview.droppedFrames.toString() + '/' +
              this.multiCanvasPreview.queueDepth.toString()
          })
        }
      }
      this.metricLine({
        label: t('rustdesk.rustdeskdiagnosticshud.9610db', undefined, '帧率 / 送显', this.i18nRevision),
        value: formatDiagnosticFrameRate(this.diagnostics.receivedFps, this.diagnostics.receivedRateAvailable,
          this.diagnostics.videoSeen, this.isStreamStale()) + ' / ' +
          formatDiagnosticFrameRate(this.diagnostics.displayFps, this.diagnostics.presentedRateAvailable,
          this.diagnostics.videoSeen, this.isStreamStale()) + ' FPS'
      })
      this.metricLine({
        label: t('rustdesk.rustdeskdiagnosticshud.11db93', undefined, '送显拒绝', this.i18nRevision),
        value: this.diagnostics.presentationRejected.toString()
      })
      if (this.protocolLabel === 'RustDesk') {
        SessionTrafficHud({ traffic: this.traffic, expanded: this.expanded })
      }
      this.metricLine({
        label: this.protocolLabel === 'VNC' ? t('rustdesk.rustdeskdiagnosticshud.ca4ef0', undefined, '帧缓冲吞吐', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.0c124f', undefined, '码率', this.i18nRevision),
        value: formatDiagnosticBitrate(this.diagnostics.bitrateKbps)
      })
      this.metricLine({
        label: this.protocolLabel === 'RustDesk' ? t('rustdesk.rustdeskdiagnosticshud.2ae666', undefined, '远端桌面', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.bfffd0', undefined, '画面', this.i18nRevision),
        value: this.frameSizeLabel(this.diagnostics.width, this.diagnostics.height)
      })
      if (this.protocolLabel === 'RustDesk') {
        if (this.hasDecodedSize()) {
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.c4dabc', undefined, '码流解码尺寸', this.i18nRevision),
            value: this.frameSizeLabel(this.presentationViewport?.decodedWidth ?? 0,
              this.presentationViewport?.decodedHeight ?? 0)
          })
        }
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.591f4f', undefined, '本机输出', this.i18nRevision),
          value: this.frameSizeLabel(this.presentationViewport?.outputWidth ?? 0,
            this.presentationViewport?.outputHeight ?? 0)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.61b398', undefined, '窗口缩放', this.i18nRevision),
          value: this.outputScaleLabel()
        })
      }
      this.metricLine({
        label: this.protocolLabel === 'VNC' ? t('rustdesk.rustdeskdiagnosticshud.4c9abb', undefined, '编码 / 解码', this.i18nRevision) : t('rustdesk.rustdeskdiagnosticshud.f07e88', undefined, '编码 偏好/实际', this.i18nRevision),
        value: this.protocolLabel === 'VNC' ? 'RAW BGRA' :
          this.codecAlignment().preference + ' / ' + this.codecAlignment().actual
      })
      if (this.protocolLabel !== 'VNC') {
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.ef86c3', undefined, '编码状态 / 解码器', this.i18nRevision),
          value: this.codecAlignment().state + ' / ' + this.diagnostics.decoderBackend
        })
      }
      this.metricLine({
        label: t('rustdesk.rustdeskdiagnosticshud.9132e0', undefined, '路径', this.i18nRevision),
        value: this.diagnostics.protocolSnapshotAvailable ?
          this.connectionPathLabel() : t('rustdesk.rustdeskdiagnosticshud.01c08c', undefined, '连接路径未上报', this.i18nRevision)
      })

          if (this.protocolLabel === 'VNC') {
        Divider().color('rgba(255,255,255,0.18)').margin({ top: 3, bottom: 3 })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.345508', undefined, '接收 / 送显总帧', this.i18nRevision),
          value: this.diagnostics.receivedFrames.toString() + ' / ' +
            this.diagnostics.presentedFrames.toString()
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.04172e', undefined, '帧缓冲处理量', this.i18nRevision),
          value: formatDiagnosticBytes(this.diagnostics.receivedBytes)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.8ab24c', undefined, '服务器帧距今', this.i18nRevision),
          value: this.diagnostics.lastFrameAgeMs >= 0 ?
            this.diagnostics.lastFrameAgeMs.toString() + ' ms' : t('rustdesk.rustdeskdiagnosticshud.95d537', undefined, '尚无画面', this.i18nRevision)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.147ef4', undefined, '成功送显距今', this.i18nRevision),
          value: this.diagnostics.lastPresentedFrameAgeMs >= 0 ?
            this.diagnostics.lastPresentedFrameAgeMs.toString() + ' ms' : t('rustdesk.rustdeskdiagnosticshud.481971', undefined, '尚未送显', this.i18nRevision)
        })
        if ((this.metricMask & 32) !== 0) {
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.f7a251', undefined, '本地画布 / 布局版本', this.i18nRevision),
            value: Math.round(this.surfaceWidth).toString() + '×' +
              Math.round(this.surfaceHeight).toString() + ' / ' + this.geometryEpoch.toString()
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.36c266', undefined, '请求 / 当前编码', this.i18nRevision),
            value: (this.requestedEncoding === '' ? 'auto' : this.requestedEncoding.toUpperCase()) +
              ' / RAW'
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.82d5d2', undefined, '请求 / 实际色深', this.i18nRevision),
            value: this.vncRequestedColorDepth() + ' / ' +
              (this.diagnostics.effectiveColorDepth > 0 ?
                this.diagnostics.effectiveColorDepth.toString() + ' bit' : t('rustdesk.rustdeskdiagnosticshud.431d7e', undefined, '待协商', this.i18nRevision))
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.dc812f', undefined, '帧率上限', this.i18nRevision),
            value: this.requestedFrameRate > 0 ?
              this.requestedFrameRate.toString() + ' FPS' : t('rustdesk.rustdeskdiagnosticshud.725811', undefined, '无限制', this.i18nRevision)
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.f262ae', undefined, '最近更新区域', this.i18nRevision),
            value: this.diagnostics.lastDirtyWidth > 0 && this.diagnostics.lastDirtyHeight > 0 ?
              this.diagnostics.lastDirtyX.toString() + ',' + this.diagnostics.lastDirtyY.toString() +
                ' ' + this.diagnostics.lastDirtyWidth.toString() + '×' +
                this.diagnostics.lastDirtyHeight.toString() : t('rustdesk.rustdeskdiagnosticshud.3fbe12', undefined, '完整帧', this.i18nRevision)
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.334b35', undefined, '输入提交 / 丢弃', this.i18nRevision),
            value: this.diagnostics.inputEventsSent.toString() + ' / ' +
              this.diagnostics.inputEventsDropped.toString()
          })
          this.metricLine({
            label: t('rustdesk.rustdeskdiagnosticshud.01f122', undefined, '采样间隔', this.i18nRevision),
            value: this.refreshMs.toString() + ' ms'
          })
        }
          }

          if (this.proEnabled) {
        Divider().color('rgba(255,255,255,0.18)').margin({ top: 3, bottom: 3 })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.f59a3c', undefined, '解码提交', this.i18nRevision),
          value: formatDiagnosticFrameRate(this.diagnostics.decodeFps, this.diagnostics.decodeRateAvailable,
            this.diagnostics.videoSeen, this.isStreamStale()) + ' FPS'
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.24f2ce', undefined, '队列 / 峰值', this.i18nRevision),
          value: this.diagnostics.queueDepth.toString() + ' / ' + this.diagnostics.queueMax.toString()
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.6bddd1', undefined, '丢帧 / 关键帧', this.i18nRevision),
          value: this.diagnostics.droppedFrames.toString() + ' / ' + this.diagnostics.keyframes.toString()
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.f29825', undefined, '解码 p50 / p95', this.i18nRevision),
          value: formatDiagnosticDurationUs(this.diagnostics.decodeP50Us) + ' / ' +
            formatDiagnosticDurationUs(this.diagnostics.decodeP95Us)
        })
        this.metricLine({ label: t('rustdesk.rustdeskdiagnosticshud.10216d', undefined, '解码最大值', this.i18nRevision), value: formatDiagnosticDurationUs(this.diagnostics.decodeMaxUs) })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.1a324e', undefined, '渲染 p50 / p95', this.i18nRevision),
          value: formatDiagnosticDurationUs(this.diagnostics.renderP50Us) + ' / ' +
            formatDiagnosticDurationUs(this.diagnostics.renderP95Us)
        })
        this.metricLine({ label: t('rustdesk.rustdeskdiagnosticshud.c27376', undefined, '渲染最大值', this.i18nRevision), value: formatDiagnosticDurationUs(this.diagnostics.renderMaxUs) })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.04f33f', undefined, '本机 CPU / 内存', this.i18nRevision),
          value: this.localResources.cpuAvailable ? this.localResources.cpuPercent.toFixed(1) + '% / ' +
            (this.localResources.memoryAvailable ? formatDiagnosticBytes(this.localResources.memoryBytes) : t('rustdesk.rustdeskdiagnosticshud.beff4a', undefined, '不可用', this.i18nRevision)) :
            t('rustdesk.rustdeskdiagnosticshud.beff4a', undefined, '不可用', this.i18nRevision)
        })
        this.metricLine({
          label: t('rustdesk.rustdeskdiagnosticshud.90bcee', undefined, '本机 GPU', this.i18nRevision),
          value: this.localResources.gpuAvailable ? this.localResources.gpuPercent.toFixed(1) + '%' : t('rustdesk.rustdeskdiagnosticshud.beff4a', undefined, '不可用', this.i18nRevision)
        })
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width(this.visiblePanelWidth())
    .height(this.visiblePanelHeight())
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .backgroundColor(this.dockBackground())
    .borderRadius(8)
    .border({ width: 1, color: this.dockBorder() })
    .shadow({ radius: 10, color: 'rgba(0,0,0,0.30)', offsetY: 2 })
  }

  build() {
    if (this.expanded) {
      Stack() {
        this.panelContent()
      }
      .width(this.visiblePanelWidth())
        .position({ x: this.panelEffectiveX(), y: this.effectiveY() })
        .hitTestBehavior(HitTestMode.Default)
        .onAreaChange(this.overlayAreaChangeHandler(true))
    } else {
      Row() {
        Text('FPS').fontSize(9).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          .width(28).textAlign(TextAlign.Center)
        Text(this.diagnostics.receivedRateAvailable ? this.diagnostics.receivedFps.toFixed(0) : '…')
          .fontSize(10).fontColor(this.accentColor).fontFamily('monospace')
          .width(48).textAlign(TextAlign.Center)
      }
      .height(38)
      .width(76)
      .borderRadius(12)
      .backgroundColor(this.dockBackground())
      .border({ width: 1, color: this.dockBorder() })
      .shadow({ radius: 8, color: 'rgba(0,0,0,0.30)', offsetY: 2 })
      .position({ x: this.handleEffectiveX(), y: this.effectiveY() })
      .hitTestBehavior(HitTestMode.Default)
      .onAreaChange(this.overlayAreaChangeHandler(false))
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 1 }).onAction((): void => { this.onToggle(); }),
          PanGesture({ fingers: 1, distance: 5 })
            .onActionStart((_event: GestureEvent): void => {
              this.dragging = true;
              this.dragMoved = false;
              this.dragOffsetX = 0;
              this.dragOffsetY = 0;
            })
            .onActionUpdate((event: GestureEvent): void => {
              this.dragOffsetX = event.offsetX;
              this.dragOffsetY = event.offsetY;
              if (Math.sqrt(event.offsetX * event.offsetX + event.offsetY * event.offsetY) >=
                DRAG_COMMIT_THRESHOLD) {
                this.dragMoved = true;
              }
            })
            .onActionEnd((_event: GestureEvent): void => { this.finishDrag(false); })
            .onActionCancel((): void => { this.cancelDrag(); })
        )
      )
    }
  }
}
