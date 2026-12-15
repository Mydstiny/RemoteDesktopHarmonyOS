import { RdpUdpStats } from '../types/rdpnapi';
import { RDP_UDP_OFFER_WAIT_MS, RDP_UDP_SILENCE_WARN_MS } from './RdpTransportPolicy';
import { RDP_UDP_BREAKER_HEALTHY_MS } from './RdpUdpBreakerPolicy';

/**
 * What a running RDP session's UDP statistics mean over time. The page polls the native statistics once a second and
 * feeds them here; this returns the moments worth acting on, each exactly once per change: a diagnostic event, a
 * breaker input, the stall hint. No text and no addresses, only numbers and closed kinds.
 */
export type RdpUdpMonitorKind =
  'policy' | 'offer' | 'tunnel_ready' | 'tunnel_failed' | 'migration' | 'stall_start' | 'stall_end' | 'healthy';

export interface RdpUdpMonitorEvent {
  kind: RdpUdpMonitorKind;
  /** The closed code of the event (reason, channel mask, protocol version, bucket...). */
  code: number;
  generation: number;
  count: number;
  bytes: number;
  durationMs: number;
}

/** Wire bytes in log2 buckets of KiB (0 none, 1 below 2 KiB ... 12 and up), so the log keeps a size class only. */
export function rdpUdpBytesBucket(bytes: number): number {
  if (!Number.isFinite(bytes) || bytes <= 0) { return 0; }
  let bucket: number = 1;
  let limit: number = 2048;
  while (bytes >= limit && bucket < 12) {
    bucket++;
    limit *= 2;
  }
  return bucket;
}

/** Silence in buckets: 1 from the warning threshold, 2 from 10 s, 3 from 15 s. */
export function rdpUdpSilenceBucket(silenceMs: number): number {
  if (silenceMs < RDP_UDP_SILENCE_WARN_MS) { return 0; }
  if (silenceMs < 10000) { return 1; }
  return silenceMs < 15000 ? 2 : 3;
}

function eventOf(kind: RdpUdpMonitorKind, code: number, generation: number, count: number, bytes: number,
  durationMs: number): RdpUdpMonitorEvent {
  return { kind, code, generation, count, bytes, durationMs };
}

export class RdpUdpMonitor {
  private readonly startedAt: number;
  /** ArkTS-side reasons a saved UDP choice was not sent: 1 breaker pause, 2 TCP once, 4 TCP recovery. */
  private readonly suppressedBy: number;
  private policyReported: boolean = false;
  private offerReported: boolean = false;
  private readyReported: boolean = false;
  private failedReported: boolean = false;
  private reportedMask: number = 0;
  private reportedMigrations: number = 0;
  private stallBucket: number = 0;
  private healthySince: number = 0;
  private healthyReported: boolean = false;
  private last: RdpUdpStats | undefined = undefined;

  constructor(startedAt: number, suppressedBy: number) {
    this.startedAt = startedAt;
    this.suppressedBy = suppressedBy;
  }

  /** The last statistics seen, for the loss event: how long the tunnel had been silent and how much it carried. */
  lastStats(): RdpUdpStats | undefined {
    return this.last;
  }

  step(stats: RdpUdpStats, now: number): RdpUdpMonitorEvent[] {
    const events: RdpUdpMonitorEvent[] = [];
    this.last = stats;
    const elapsed: number = Math.max(0, now - this.startedAt);
    if (!this.policyReported) {
      this.policyReported = true;
      const flags: number = (stats.policyRequested ? 1 : 0) + (stats.routeEligible ? 2 : 0) +
        (stats.experimentalAllowed ? 4 : 0);
      events.push(eventOf('policy', stats.fallbackReason, flags, this.suppressedBy, 0, 0));
    }
    if (!stats.policyRequested) { return events; }
    if (!this.offerReported && (stats.serverOffered || (stats.tunnelState === 0 && elapsed >= RDP_UDP_OFFER_WAIT_MS &&
      stats.fallbackReason !== 6))) {
      this.offerReported = true;
      events.push(eventOf('offer', 0, stats.serverOffered ? 1 : 0, 0, 0, elapsed));
    }
    if (stats.tunnelState === 2 && !this.readyReported) {
      this.readyReported = true;
      events.push(eventOf('tunnel_ready', 0, stats.udpVersion, 0, 0, elapsed));
    }
    if (!this.failedReported && !stats.failedAfterReady && stats.tunnelState !== 2 && stats.fallbackReason === 6) {
      this.failedReported = true;
      events.push(eventOf('tunnel_failed', stats.fallbackReason, stats.udpVersion, 0, 0, elapsed));
    }
    if (stats.tunnelState === 2 && (stats.channelMask !== this.reportedMask ||
      stats.channelMigrations !== this.reportedMigrations)) {
      this.reportedMask = stats.channelMask;
      this.reportedMigrations = stats.channelMigrations;
      events.push(eventOf('migration', stats.channelMask, 0, stats.channelMigrations,
        stats.channelBytesSent + stats.channelBytesReceived, elapsed));
    }
    const bucket: number = stats.tunnelState === 2 && !stats.failedAfterReady ? rdpUdpSilenceBucket(stats.silenceMs) : 0;
    if (bucket > this.stallBucket) {
      events.push(eventOf('stall_start', 0, 0, bucket, 0, stats.silenceMs));
    } else if (bucket === 0 && this.stallBucket > 0) {
      events.push(eventOf('stall_end', 0, 0, this.stallBucket, 0, 0));
    }
    this.stallBucket = bucket;
    const flowing: boolean = stats.tunnelState === 2 && !stats.failedAfterReady && bucket === 0 &&
      stats.channelBytesSent + stats.channelBytesReceived > 0;
    if (!flowing) {
      this.healthySince = 0;
    } else if (this.healthySince === 0) {
      this.healthySince = now;
    } else if (!this.healthyReported && now - this.healthySince >= RDP_UDP_BREAKER_HEALTHY_MS) {
      this.healthyReported = true;
      events.push(eventOf('healthy', 0, 0, 0, rdpUdpBytesBucket(stats.wireBytesSent + stats.wireBytesReceived),
        now - this.healthySince));
    }
    return events;
  }
}
