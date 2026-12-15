import {
  endpointTransportHost,
  parseEndpointHost
} from './EndpointAddressPolicy';

/**
 * Runtime-only DNS candidates used when the native resolver and NetworkKit
 * disagree.  These values are never persisted as part of RemoteHost.
 */
export const RDP_DNS_FALLBACK_MAX_ADDRESSES: number = 8;

export function normalizeRdpDnsCandidate(value: string): string {
  const parsed = parseEndpointHost(value.trim(), 'runtime');
  if (!parsed.ok || parsed.endpoint.family === 'hostname') {
    return '';
  }
  return endpointTransportHost(parsed.endpoint);
}

export function rdpDnsFallbackCandidates(
  values: string[],
  maxAddresses: number = RDP_DNS_FALLBACK_MAX_ADDRESSES
): string[] {
  if (maxAddresses <= 0) {
    return [];
  }
  const candidates: string[] = [];
  for (let index = 0; index < values.length && candidates.length < maxAddresses; index++) {
    const candidate = normalizeRdpDnsCandidate(values[index]);
    if (candidate !== '' && candidates.indexOf(candidate) < 0) {
      candidates.push(candidate);
    }
  }
  return candidates;
}

export function rdpDnsFallbackEligible(
  host: string,
  errorCode: number,
  endpointMode: string
): boolean {
  if (errorCode !== -11 ||
      (endpointMode !== 'direct_rdp' && endpointMode !== 'transparent_tcp_rdp')) {
    return false;
  }
  const parsed = parseEndpointHost(host.trim(), 'runtime');
  return parsed.ok && parsed.endpoint.family === 'hostname';
}

/**
 * Direct RDP routes use the HarmonyOS resolver as the connection route
 * authority whenever the configured target is a hostname.  This is broader
 * than rdpDnsFallbackEligible: the native probe may succeed while FreeRDP's
 * later resolver selects a different address family or DNS answer.  Keeping
 * the candidate enumeration in both cases makes the preflight and the live
 * socket use the same transport endpoint.
 */
export function rdpDnsFallbackShouldEnumerate(
  host: string,
  endpointMode: string
): boolean {
  if (endpointMode !== 'direct_rdp' && endpointMode !== 'transparent_tcp_rdp') {
    return false;
  }
  const parsed = parseEndpointHost(host.trim(), 'runtime');
  return parsed.ok && parsed.endpoint.family === 'hostname';
}

/**
 * A non-DNS preflight result proves that the numeric candidate reached the
 * RDP service. Keep that candidate for an advisory Continue Once decision;
 * resolver and TCP-connect failures do not prove a reusable transport.
 */
export function rdpDnsFallbackProbeCanReuseTransport(errorCode: number): boolean {
  switch (errorCode) {
    case -13:
    case -14:
    case -15:
    case -16:
    case -17:
    case -18:
    case -19:
    case -20:
    case -21:
    case -22:
    case -23:
    case -24:
    case -25:
    case -36:
    case -37:
    case -38:
      return true;
    default:
      return false;
  }
}

/**
 * Names a Windows client resolves without DNS: a computer name (one label of
 * letters, digits and hyphens) through LLMNR / NetBIOS, or "<name>.local"
 * through multicast DNS. Only these are worth asking the local network.
 */
export function rdpLocalNameEligible(host: string): boolean {
  const name: string = host.trim().replace(/\.$/, '');
  if (name.length === 0 || name.length > 253) {
    return false;
  }
  const labels: string[] = name.split('.');
  const label = /^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/;
  if (!labels.every((part: string): boolean => label.test(part))) {
    return false;
  }
  if (labels.length === 1) {
    return !/^[0-9]+$/.test(name);
  }
  return labels[labels.length - 1].toLowerCase() === 'local';
}

/**
 * The DNS search suffixes a network hands out (DHCP option 15, e.g. "lan",
 * "corp.example.com"), applied to a computer name as mstsc does. At most
 * three, in order, without duplicates.
 */
export function rdpSearchDomainNames(host: string, domains: string): string[] {
  const name: string = host.trim().replace(/\.$/, '');
  if (name.length === 0 || name.indexOf('.') >= 0) {
    return [];
  }
  const result: string[] = [];
  const parts: string[] = domains.split(/[\s,;]+/);
  for (let index = 0; index < parts.length && result.length < 3; index++) {
    const suffix: string = parts[index].trim().replace(/^\.+|\.+$/g, '');
    if (suffix.length === 0 || !/^[A-Za-z0-9.-]+$/.test(suffix)) {
      continue;
    }
    const candidate: string = name + '.' + suffix;
    if (result.indexOf(candidate) < 0) {
      result.push(candidate);
    }
  }
  return result;
}

/**
 * A probe failure the name resolution fallback can help with: the name did
 * not resolve (-11) or no resolved address accepted the TCP connection (-12).
 * Anything later reached the RDP service and its address is already known.
 */
export function rdpDnsFallbackNeedsResolution(errorCode: number): boolean {
  return errorCode === -11 || errorCode === -12 || errorCode === -10;
}

export type RdpReconnectTransportHostAction = 'retain_same_network' | 're_resolve';

/**
 * Recognise FreeRDP native DNS failures (0x20004 ERRCONNECT_DNS_ERROR,
 * 0x20005 ERRCONNECT_DNS_NAME_NOT_FOUND) from either raw native messages
 * or normalised error codes.
 */
export function rdpErrorIsDnsFailure(messageOrCode: string): boolean {
  const upper: string = messageOrCode.trim().toUpperCase();
  if (upper.length === 0) {
    return false;
  }
  return upper.indexOf('ERRCONNECT_DNS_NAME_NOT_FOUND') >= 0 ||
    upper.indexOf('ERRCONNECT_DNS_ERROR') >= 0 ||
    upper.indexOf('[E-CONN-0X00020005]') >= 0 ||
    upper.indexOf('[E-CONN-0X00020004]') >= 0 ||
    upper === '0X20005' ||
    upper === '0X00020005' ||
    upper === '0X20004' ||
    upper === '0X00020004';
}

/**
 * Whether RemoteDesktop itself should run the HarmonyOS NetworkKit DNS fallback
 * after FreeRDP failed with a native resolver error (e.g., when preflight was
 * skipped, bypassed once, or an in-page reconnect dropped the previous candidate).
 */
export function rdpLiveDnsFallbackEligible(
  host: string,
  endpointMode: string,
  alreadyTriedFallback: boolean,
  errorMessage: string
): boolean {
  if (alreadyTriedFallback || !rdpErrorIsDnsFailure(errorMessage)) {
    return false;
  }
  return rdpDnsFallbackShouldEnumerate(host, endpointMode);
}

/**
 * Same-network in-page retries (UDP->TCP or graphics mode switch) may reuse the
 * route-bound numeric candidate already proven for this session, whereas a
 * network-change auto-reconnect must drop stale IPs and resolve afresh.
 */
export function rdpReconnectTransportHostPolicy(reason: string): RdpReconnectTransportHostAction {
  const normalized: string = reason.trim();
  if (normalized === 'rdp-udp-tcp-retry' || normalized === 'rdp-graphics-mode-reconnect') {
    return 'retain_same_network';
  }
  return 're_resolve';
}

/**
 * Whether reconnectRdpWithLease should wipe live DNS fallback progress.
 * A live DNS fallback step itself (`rdp-live-dns-fallback-retry`) must keep
 * its remaining candidate list and gateway-fallback state intact; same-network
 * retries also retain their resolved transport host.
 */
export function shouldResetRdpLiveDnsFallbackOnReconnect(reason: string): boolean {
  const normalized: string = reason.trim();
  if (normalized === 'rdp-live-dns-fallback-retry') {
    return false;
  }
  return rdpReconnectTransportHostPolicy(normalized) === 're_resolve';
}

/**
 * When live DNS fallback is stepping through already-resolved numeric IP
 * candidates (for example, an unreachable IPv6 AAAA record before a reachable
 * IPv4 A record), advance to the next candidate only for transport/DNS/timeout/
 * connection-lost failures (closed categories 1, 2, 9, 15 — plus gateway DNS/TCP
 * errors when stepping gateway candidates). Certificate, auth, TLS, and server
 * ErrorInfo responses proved the peer was reached and stop fallback immediately.
 */
export function rdpLiveDnsFallbackShouldAdvanceCandidate(
  errorMessage: string,
  failureCategory: number,
  isGatewayFallback: boolean = false
): boolean {
  if (rdpErrorIsDnsFailure(errorMessage)) {
    return true;
  }
  const upper: string = errorMessage.trim().toUpperCase();
  if (upper.indexOf('E-RDP-TARGET-CERT') >= 0 ||
    upper.indexOf('E-RDP-GATEWAY-CERT') >= 0 ||
    upper.indexOf('E-RDP-CERT-') >= 0 ||
    upper.indexOf('E-RDP-ERRINFO-') >= 0) {
    return false;
  }
  if (isGatewayFallback &&
    (upper.indexOf('E-RDP-GATEWAY-DNS') >= 0 || upper.indexOf('E-RDP-GATEWAY-TCP') >= 0)) {
    return true;
  }
  return failureCategory === 1 || failureCategory === 2 ||
    failureCategory === 9 || failureCategory === 15;
}

/**
 * Whether an RD Gateway route probe failure should keep stepping through
 * remaining NetworkKit-resolved numeric gateway candidates.
 */
export function rdpGatewayDnsFallbackRetryableProbeError(errorCode: string): boolean {
  const normalized: string = errorCode.trim().toUpperCase();
  return normalized === 'E-RDP-GATEWAY-DNS' || normalized === 'E-RDP-GATEWAY-TCP';
}

/**
 * Whether a Microsoft RD Gateway route may resolve its gateway transport peer
 * through HarmonyOS NetworkKit after native gateway DNS failed (keeping the
 * original hostname for Gateway TLS SNI and certificate verification).
 */
export function rdpGatewayDnsFallbackEligible(
  gatewayHost: string,
  endpointMode: string,
  errorCode: string
): boolean {
  if (endpointMode !== 'microsoft_rd_gateway') {
    return false;
  }
  const normalizedCode: string = errorCode.trim().toUpperCase();
  if (normalizedCode !== 'E-RDP-GATEWAY-DNS' && !rdpErrorIsDnsFailure(normalizedCode)) {
    return false;
  }
  const parsed = parseEndpointHost(gatewayHost.trim(), 'runtime');
  return parsed.ok && parsed.endpoint.family === 'hostname';
}
