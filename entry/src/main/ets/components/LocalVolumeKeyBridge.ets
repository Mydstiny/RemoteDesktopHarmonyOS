import { audio, AVVolumePanel } from '@kit.AudioKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HarmonyLocalVolumeStep, harmonyLocalVolumeStep } from '../services/HarmonyShortcutBlockingPolicy';

/**
 * Volume keys stay on this device by default, but the full-key interceptor that blocks HarmonyOS keyboard shortcuts
 * also takes the volume buttons (it cannot filter by key). A session page hands such a key here and this bridge
 * applies it to the device volume through the public AVVolumePanel, so the buttons keep working.
 */
export const LOCAL_VOLUME_KEY_REQUEST: string = 'localVolumeKeyRequest';

let localVolumeRequestSeq: number = 0;

/** Ask the bridge of `owner` (a session page's capture owner) to apply a volume key to this device. */
export function requestLocalVolumeKey(owner: string, keyCode: number): void {
  localVolumeRequestSeq++;
  AppStorage.setOrCreate<string>(LOCAL_VOLUME_KEY_REQUEST,
    localVolumeRequestSeq.toString() + '|' + owner + '|' + keyCode.toString());
}

@Component
export struct LocalVolumeKeyBridge {
  /** Only requests from this page's capture owner apply, so two session windows never step twice. */
  @Prop owner: string = '';
  @StorageProp(LOCAL_VOLUME_KEY_REQUEST) @Watch('onRequest') request: string = '';
  @State private level: number = -1;
  private mutedFrom: number = -1;
  private seenRequest: string = '';

  aboutToAppear(): void { this.seenRequest = this.request; }

  private onRequest(): void {
    if (this.request === this.seenRequest) { return; }
    this.seenRequest = this.request;
    const parts: string[] = this.request.split('|');
    if (parts.length !== 3 || parts[1] !== this.owner) { return; }
    const keyCode: number = Number(parts[2]);
    try {
      const manager: audio.AudioVolumeManager = audio.getAudioManager().getVolumeManager();
      const usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
      const step: HarmonyLocalVolumeStep = harmonyLocalVolumeStep(keyCode, manager.getVolumeByStream(usage),
        manager.getMinVolumeByStream(usage), manager.getMaxVolumeByStream(usage), this.mutedFrom);
      this.mutedFrom = step.mutedFrom;
      if (step.level >= 0) { this.level = step.level; }
    } catch (error) {
      hilog.warn(0x0014, 'LocalVolumeKey', 'local volume unavailable: ' + JSON.stringify(error));
    }
  }

  build() {
    Stack() {
      if (this.level >= 0) {
        // The panel sets the device volume; the system shows its own volume indicator.
        AVVolumePanel({ volumeLevel: this.level, volumeParameter: { position: { x: -10000, y: -10000 } } })
          .width(1).height(1).opacity(0)
      }
    }.width(1).height(1).position({ x: 0, y: 0 }).hitTestBehavior(HitTestMode.None)
  }
}
