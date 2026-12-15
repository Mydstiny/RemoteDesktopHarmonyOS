import rdpnapi from 'librdpnapi.so';
import { DEBUG } from 'BuildProfile';
import { Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0021;
const TAG: string = 'VncMediaProbe';
const CHUNK: number = 700;
let lastRunId: number = 0;

// An explicit Debug Want runs only built-in synthetic fixtures. The native
// worker owns its codecs; no user settings or remote-session data are involved.
export function runVncMediaProbeFromWant(want: Want): void {
  if (!DEBUG) { return; }
  const software: boolean = want.parameters?.['vncMediaProbe'] === 'software-v1';
  const owned: boolean = want.parameters?.['vncMediaProbe'] === 'owned-software-v1';
  const gpu: boolean = want.parameters?.['vncMediaProbe'] === 'gles-color-v1';
  const samples: boolean = want.parameters?.['vncMediaProbe'] === 'platform-samples-v1';
  if (!software && !owned && !gpu && !samples && want.parameters?.['vncMediaProbe'] !== 'v1') { return; }
  const version: string = samples ? 'platform-samples-v1' : gpu ? 'gles-color-v1' : owned ? 'owned-software-v1' : software ? 'software-v1' : 'v1';
  if (lastRunId >= Number.MAX_SAFE_INTEGER) { return; }
  lastRunId = Math.max(Date.now(), lastRunId + 1);
  const runId: string = lastRunId.toString();
  hilog.info(DOMAIN, TAG, 'start %{public}s run=%{public}s', version, runId);
  const work: Promise<string> = samples ? rdpnapi.runVncPlatformSamplesProbe() : gpu ? rdpnapi.runPlanarGlColorProbe() : owned ? rdpnapi.runOwnedPlanarProbe() : software ?
    rdpnapi.runVncSoftwareProbe() : rdpnapi.runVncMediaProbe();
  work.then((report: string): void => {
    const total: number = Math.ceil(report.length / CHUNK);
    for (let i: number = 0; i < total; i++) {
      hilog.info(DOMAIN, TAG, 'run=%{public}s report[%{public}d/%{public}d] %{public}s',
        runId, i + 1, total, report.substring(i * CHUNK, (i + 1) * CHUNK));
    }
  }).catch((_error: Error): void => {
    hilog.error(DOMAIN, TAG, 'run=%{public}s E-VNC-MEDIA-PROBE-NAPI', runId);
  });
}
