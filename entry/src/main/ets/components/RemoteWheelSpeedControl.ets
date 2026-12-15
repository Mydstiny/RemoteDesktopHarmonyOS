import { liquidSlider } from './ui/LiquidSlider';
import {
  REMOTE_WHEEL_SPEED_MIN,
  REMOTE_WHEEL_SPEED_SLIDER_MAX,
  normalizeRemoteWheelSpeed,
  remoteWheelSpeedFromSliderPosition,
  remoteWheelSpeedLabel,
  remoteWheelSpeedMax,
  remoteWheelSpeedSliderPosition
} from '../services/RemoteWheelPreferencePolicy';
import { t, I18N_STORAGE_REVISION_KEY } from '../services/i18n/I18nService';

/**
 * The stepless wheel speed: the settings sheet, the RDP control centre, the RustDesk bar and the VNC rail all use it.
 * The track is logarithmic so 100% sits in the middle and low speeds have as much room as high ones; − and + move by 1%.
 */
@Component
export struct RemoteWheelSpeedControl {
  @StorageProp(I18N_STORAGE_REVISION_KEY) i18nRevision: number = 0;
  @Prop speed: number = 100;
  @Prop protocol: string = '';
  @Prop accent: string = '#007DFF';
  @Prop textColor: string = '#111111';
  @Prop mutedColor: string = '#6B7280';
  @Prop buttonColor: string = 'rgba(127,127,127,0.14)';
  onCommit: (speed: number) => void = (_speed: number): void => {};
  /** The speed under the finger while the slider moves (-1: none); it is saved when the finger lets go. */
  @State private dragSpeed: number = -1;

  private saved(): number { return normalizeRemoteWheelSpeed(this.speed, this.protocol); }

  private shown(): number { return this.dragSpeed >= 0 ? this.dragSpeed : this.saved(); }

  private nudge(by: number): void {
    const next: number = normalizeRemoteWheelSpeed(this.saved() + by, this.protocol);
    if (next !== this.saved()) { this.onCommit(next); }
  }

  @Builder private stepButton(label: string, by: number, accessibility: string) {
    Text(label).fontSize(18).fontColor(this.textColor).width(36).height(36).borderRadius(18)
      .textAlign(TextAlign.Center).backgroundColor(this.buttonColor).accessibilityText(accessibility)
      .onClick((): void => { this.nudge(by); })
  }

  build() {
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        this.stepButton('−', -1, t('settings.remotewheelspeedcontrol.658eb1', undefined, '滚轮速度减 1%', this.i18nRevision))
        Slider({ value: remoteWheelSpeedSliderPosition(this.shown(), this.protocol), min: 0,
          max: REMOTE_WHEEL_SPEED_SLIDER_MAX, step: 1, style: SliderStyle.OutSet })
          .layoutWeight(1).contentModifier(liquidSlider(this.accent))
          .accessibilityText(t('settings.remotesessionwheelpanel.bb40cf', undefined, '滚轮速度 ', this.i18nRevision) + this.shown().toString() + '%')
          .onChange((position: number, mode: SliderChangeMode): void => {
            const value: number = remoteWheelSpeedFromSliderPosition(position, this.protocol);
            // Shown as it moves; saved once the finger lets go (or a tap on the track).
            if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
              this.dragSpeed = -1;
              if (value !== this.saved()) { this.onCommit(value); }
            } else {
              this.dragSpeed = value;
            }
          })
        this.stepButton('+', 1, t('settings.remotewheelspeedcontrol.d537a1', undefined, '滚轮速度加 1%', this.i18nRevision))
      }.width('100%')
      Row() {
        Text(REMOTE_WHEEL_SPEED_MIN.toString() + '%').fontSize(11).fontColor(this.mutedColor).layoutWeight(1)
        Text(remoteWheelSpeedLabel(this.shown())).fontSize(12).fontColor(this.accent)
        Text(remoteWheelSpeedMax(this.protocol).toString() + '%').fontSize(11).fontColor(this.mutedColor)
          .layoutWeight(1).textAlign(TextAlign.End)
      }.width('100%')
    }.width('100%')
  }
}
