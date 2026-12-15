import { appUiTint } from '../common/AppUiColorPolicy';
import { RustDeskDiagnosticsSnapshot } from '../types/rdpnapi';
import { t, i18nRead, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';
import { localizeVncEncoding } from '../services/i18n/NativeMessageLocalizer';

const VNC_EMPTY_DIAGNOSTICS: RustDeskDiagnosticsSnapshot = {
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
  decoderBackend: '等待服务器'
};

const VNC_DIAGNOSTICS_DRAG_THRESHOLD: number = 5;

interface VncDiagnosticMetric {
  label: string;
  value: string;
}

function formatRate(value: number, available: boolean): string {
  return available && Number.isFinite(value) ? value.toFixed(1) : '—';
}

function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) { return '0 B'; }
  if (bytes >= 1024 * 1024 * 1024) { return (bytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB'; }
  if (bytes >= 1024 * 1024) { return (bytes / (1024 * 1024)).toFixed(1) + ' MB'; }
  if (bytes >= 1024) { return (bytes / 1024).toFixed(1) + ' KB'; }
  return Math.round(bytes).toString() + ' B';
}

@Component
export struct VncDiagnosticsHud {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop diagnostics: RustDeskDiagnosticsSnapshot = VNC_EMPTY_DIAGNOSTICS;
  @Prop geometryEpoch: number = 0;
  @Prop surfaceWidth: number = 0;
  @Prop surfaceHeight: number = 0;
  @Prop refreshMs: number = 500;
  @Prop requestedEncoding: string = 'auto';
  @Prop requestedQuality: string = 'balanced';
  @Prop requestedColorDepth: string = 'auto';
  @Prop requestedFrameRate: number = 30;
  @Prop requestedJpegQuality: number = 6;
  @Prop requestedJpegEnabled: boolean = false;
  @Prop metricMask: number = 63;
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

  private presentationState(): string {
    if (!this.diagnostics.sessionActive) { return t('vnc.vncdiagnosticshud.2d7e7f', undefined, '会话未激活', this.i18nRevision); }
    if (!this.diagnostics.videoSeen) { return t('vnc.vncdiagnosticshud.678d8a', undefined, '等待服务器首帧', this.i18nRevision); }
    const staleMs: number = Math.max(3000, this.refreshMs * 6);
    if (this.diagnostics.lastFrameAgeMs >= staleMs) { return t('vnc.vncdiagnosticshud.d97e27', undefined, '服务器更新停滞', this.i18nRevision); }
    if (this.diagnostics.presentedFrames === 0) {
      return this.diagnostics.presentationRejected > 0 ? t('vnc.vncdiagnosticshud.7c0ebd', undefined, '画布拒绝首帧', this.i18nRevision) : t('vnc.vncdiagnosticshud.e1808d', undefined, '等待首帧送显', this.i18nRevision);
    }
    if (this.diagnostics.lastPresentedFrameAgeMs >= staleMs) {
      return this.diagnostics.presentationRejected > 0 ? t('vnc.vncdiagnosticshud.597572', undefined, '画布送显受阻', this.i18nRevision) : t('vnc.vncdiagnosticshud.87866f', undefined, '送显链路停滞', this.i18nRevision);
    }
    return t('vnc.vncdiagnosticshud.5b2b7c', undefined, '画面持续更新', this.i18nRevision);
  }

  private connectionPath(): string {
    if (this.diagnostics.connectionPath === 'direct') { return t('vnc.vncdiagnosticshud.a1f653', undefined, 'TCP 直连', this.i18nRevision); }
    if (this.diagnostics.connectionPath === 'repeater') { return 'UltraVNC Repeater'; }
    return t('vnc.vnccertificatetrustmanagersh.d9c32a', undefined, '未知', this.i18nRevision);
  }

  private requestedDepth(): string {
    const value: string = this.diagnostics.requestedColorDepth !== '' ?
      this.diagnostics.requestedColorDepth : this.requestedColorDepth;
    return value === '' || value === 'auto' ? t('vnc.vncdiagnosticshud.4afad8', undefined, '自动', this.i18nRevision) : value + ' bit';
  }

  private effectiveEncoding(): string {
    const value: string = this.diagnostics.decoderBackend.trim();
    return value === '' || value === 'raw-frame' ? 'RAW' :
      i18nRead(this.i18nRevision, localizeVncEncoding(value));
  }

  private flowMode(): string {
    if (this.diagnostics.vncFlowAdvertised !== true) return t('vnc.vncdiagnosticshud.431d7e', undefined, '待协商', this.i18nRevision);
    switch (this.diagnostics.vncFlowMode) {
      case 1: return t('vnc.vncdiagnosticshud.cd02bc', undefined, '连续更新', this.i18nRevision);
      case 2: return t('vnc.vncdiagnosticshud.a76c43', undefined, '暂停，处理积压', this.i18nRevision);
      case 3: return t('vnc.vncdiagnosticshud.d250f5', undefined, '流控失败', this.i18nRevision);
      default: return t('vnc.vncdiagnosticshud.434485', undefined, '按需请求', this.i18nRevision);
    }
  }

  private effectiveHandleX(): number {
    return this.handleX + this.dragOffsetX;
  }

  private effectivePanelX(): number {
    return this.panelX + this.dragOffsetX;
  }

  private effectiveY(): number {
    return this.panelY + this.dragOffsetY;
  }

  private dockBackground(): string {
    return this.dragging ? 'rgba(12,16,24,0.92)' : 'rgba(12,16,24,0.80)';
  }

  private dockBorder(): string {
    return this.expanded ? appUiTint(this.accentColor, '80') : 'rgba(255,255,255,0.18)';
  }

  private finishDrag(fromPanel: boolean): void {
    const x: number = fromPanel ? this.effectivePanelX() : this.effectiveHandleX();
    const y: number = this.effectiveY();
    const moved: boolean = this.dragMoved;
    this.dragging = false;
    this.dragMoved = false;
    this.dragOffsetX = 0;
    this.dragOffsetY = 0;
    if (moved) {
      this.onPositionChange(x, y, fromPanel);
    }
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
    const x: number = fromPanel ? this.effectivePanelX() : this.effectiveHandleX();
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
  private metric(metric: VncDiagnosticMetric) {
    Row() {
      Text(metric.label).fontSize(10).fontColor('rgba(255,255,255,0.62)').layoutWeight(1)
      Text(metric.value).fontSize(10).fontColor('#FFFFFF').fontFamily('monospace')
    }.width('100%').height(19)
  }

  @Builder
  private panel() {
    Column() {
      Row() {
        Text(t('vnc.vncdiagnosticshud.b1086e', undefined, 'VNC 性能监视', this.i18nRevision)).fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
        Blank().layoutWeight(1)
        Text(this.effectiveEncoding()).fontSize(9).fontColor(this.accentColor)
          .fontWeight(FontWeight.Bold)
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
                VNC_DIAGNOSTICS_DRAG_THRESHOLD) {
                this.dragMoved = true;
              }
            })
            .onActionEnd((_event: GestureEvent): void => { this.finishDrag(true); })
            .onActionCancel((): void => { this.cancelDrag(); })
        )
      )

      this.metric({ label: t('vnc.vncdiagnosticshud.62e951', undefined, '状态', this.i18nRevision), value: this.presentationState() })
      this.metric({
        label: t('vnc.vncdiagnosticshud.8b15bd', undefined, '帧消费 / 送显', this.i18nRevision),
        value: formatRate(this.diagnostics.receivedFps, this.diagnostics.receivedRateAvailable) +
          ' / ' + formatRate(this.diagnostics.displayFps, this.diagnostics.presentedRateAvailable) + ' FPS'
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.f83ada', undefined, '帧缓冲', this.i18nRevision),
        value: (this.diagnostics.width > 0 ? this.diagnostics.width.toString() : '—') + ' × ' +
          (this.diagnostics.height > 0 ? this.diagnostics.height.toString() : '—')
      })
      this.metric({ label: t('vnc.vncdiagnosticshud.8fcc18', undefined, '连接路径', this.i18nRevision), value: this.connectionPath() })
      this.metric({ label: t('vnc.vncdiagnosticshud.bff975', undefined, '画质请求', this.i18nRevision), value: this.requestedQuality })
      this.metric({ label: t('vnc.vncdiagnosticshud.3a739b', undefined, 'JPEG 请求', this.i18nRevision), value: this.requestedEncoding !== 'tight' || !this.requestedJpegEnabled ?
        t('vnc.vncdiagnosticshud.88ee50', undefined, '关闭（无损）', this.i18nRevision) : (this.diagnostics.effectiveColorDepth === 8 ? t('vnc.vncdiagnosticshud.ba365d', undefined, '8 位色不适用', this.i18nRevision) :
          this.requestedJpegQuality.toString() + t('vnc.vncdiagnosticshud.ba098f', undefined, ' / 9（服务器建议值）', this.i18nRevision)) })
      this.metric({
        label: t('vnc.vncdiagnosticshud.36c266', undefined, '请求 / 当前编码', this.i18nRevision),
        value: this.requestedEncoding.toUpperCase() + ' / ' + this.effectiveEncoding()
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.82d5d2', undefined, '请求 / 实际色深', this.i18nRevision),
        value: this.requestedDepth() + ' / ' +
          (this.diagnostics.effectiveColorDepth > 0 ?
            this.diagnostics.effectiveColorDepth.toString() + ' bit' : t('vnc.vncdiagnosticshud.431d7e', undefined, '待协商', this.i18nRevision))
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.dc812f', undefined, '帧率上限', this.i18nRevision),
        value: this.requestedFrameRate > 0 ?
          this.requestedFrameRate.toString() + ' FPS' : t('vnc.vncdiagnosticshud.725811', undefined, '无限制', this.i18nRevision)
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.aa7627', undefined, '帧消费 / 送显总帧', this.i18nRevision),
        value: this.diagnostics.receivedFrames.toString() + ' / ' +
          this.diagnostics.presentedFrames.toString()
      })
      this.metric({ label: t('vnc.vncdiagnosticshud.04172e', undefined, '帧缓冲处理量', this.i18nRevision), value: formatBytes(this.diagnostics.receivedBytes) })
      this.metric({
        label: t('vnc.vncdiagnosticshud.8ab24c', undefined, '服务器帧距今', this.i18nRevision),
        value: this.diagnostics.lastFrameAgeMs >= 0 ?
          this.diagnostics.lastFrameAgeMs.toString() + ' ms' : t('vnc.vncdiagnosticshud.95d537', undefined, '尚无画面', this.i18nRevision)
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.147ef4', undefined, '成功送显距今', this.i18nRevision),
        value: this.diagnostics.lastPresentedFrameAgeMs >= 0 ?
          this.diagnostics.lastPresentedFrameAgeMs.toString() + ' ms' : t('vnc.vncdiagnosticshud.481971', undefined, '尚未送显', this.i18nRevision)
      })
      this.metric({
        label: t('vnc.vncdiagnosticshud.11db93', undefined, '送显拒绝', this.i18nRevision),
        value: this.diagnostics.presentationRejected.toString()
      })
      if ((this.metricMask & 32) !== 0) {
        Divider().color('rgba(255,255,255,0.18)').margin({ top: 3, bottom: 3 })
        this.metric({ label: t('vnc.vncdiagnosticshud.ed8a81', undefined, '更新方式', this.i18nRevision), value: this.flowMode() })
        if (this.diagnostics.vncRawQueueAvailable === true) {
          this.metric({ label: t('vnc.vncdiagnosticshud.adb78c', undefined, '解码快照 / 合帧', this.i18nRevision), value:
            (this.diagnostics.vncRawQueueSubmitted ?? 0).toString() + ' / ' +
              (this.diagnostics.vncRawQueueSuperseded ?? 0).toString() })
          this.metric({ label: t('vnc.vncdiagnosticshud.c226bc', undefined, '快照内存 / 峰值', this.i18nRevision), value:
            formatBytes((this.diagnostics.vncRawQueuePendingBytes ?? 0) +
              (this.diagnostics.vncRawQueueInFlightBytes ?? 0)) + ' / ' +
                formatBytes(this.diagnostics.vncRawQueuePeakOwnedBytes ?? 0) })
          this.metric({ label: t('vnc.vncdiagnosticshud.175d06', undefined, '快照复制总量', this.i18nRevision), value: formatBytes(this.diagnostics.vncRawQueueCopiedBytes ?? 0) })
        } else {
          this.metric({ label: t('vnc.vncdiagnosticshud.aeeeb9', undefined, '帧队列', this.i18nRevision), value: '—' })
        }
        this.metric({
          label: t('vnc.vncdiagnosticshud.f7a251', undefined, '本地画布 / 布局版本', this.i18nRevision),
          value: Math.round(this.surfaceWidth).toString() + '×' +
            Math.round(this.surfaceHeight).toString() + ' / ' + this.geometryEpoch.toString()
        })
        this.metric({
          label: t('vnc.vncdiagnosticshud.f262ae', undefined, '最近更新区域', this.i18nRevision),
          value: this.diagnostics.lastDirtyWidth > 0 && this.diagnostics.lastDirtyHeight > 0 ?
            this.diagnostics.lastDirtyX.toString() + ',' + this.diagnostics.lastDirtyY.toString() +
              ' ' + this.diagnostics.lastDirtyWidth.toString() + '×' +
              this.diagnostics.lastDirtyHeight.toString() : t('vnc.vncdiagnosticshud.3fbe12', undefined, '完整帧', this.i18nRevision)
        })
        this.metric({
          label: t('vnc.vncdiagnosticshud.334b35', undefined, '输入提交 / 丢弃', this.i18nRevision),
          value: this.diagnostics.inputEventsSent.toString() + ' / ' +
            this.diagnostics.inputEventsDropped.toString()
        })
        this.metric({ label: t('vnc.vncdiagnosticshud.01f122', undefined, '采样间隔', this.i18nRevision), value: this.refreshMs.toString() + ' ms' })
      }
    }
    .width(270)
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .backgroundColor(this.dockBackground())
    .borderRadius(8)
    .border({ width: 1, color: this.dockBorder() })
    .shadow({ radius: 10, color: 'rgba(0,0,0,0.30)', offsetY: 2 })
  }

  build() {
    if (this.expanded) {
      Stack() {
        this.panel()
      }
      .width(270)
      .position({ x: this.effectivePanelX(), y: this.effectiveY() })
      .hitTestBehavior(HitTestMode.Default)
      .onAreaChange(this.overlayAreaChangeHandler(true))
    } else {
      Row() {
        Text('VNC').fontSize(9).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
          .width(28).textAlign(TextAlign.Center)
        Text(this.diagnostics.receivedRateAvailable ? this.diagnostics.receivedFps.toFixed(0) : '…')
          .fontSize(10).fontColor(this.accentColor).fontFamily('monospace')
          .width(48).textAlign(TextAlign.Center)
      }
      .height(38).width(76).borderRadius(12)
      .backgroundColor(this.dockBackground())
      .border({ width: 1, color: this.dockBorder() })
      .shadow({ radius: 8, color: 'rgba(0,0,0,0.30)', offsetY: 2 })
      .position({ x: this.effectiveHandleX(), y: this.effectiveY() })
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
                VNC_DIAGNOSTICS_DRAG_THRESHOLD) {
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
