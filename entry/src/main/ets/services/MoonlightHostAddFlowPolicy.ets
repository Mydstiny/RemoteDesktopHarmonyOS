import {
  MoonlightAddress,
  MoonlightAddressFamily,
  MoonlightHostType,
  canonicalMoonlightAddress,
  moonlightAddressIsValid,
  moonlightAddressKey
} from '../model/MoonlightModels';
import {
  EndpointAddressResult,
  formatEndpointHostPort,
  parseEndpointAuthority,
  parseEndpointPortText
} from './EndpointAddressPolicy';
import { t } from './i18n/I18nService';

export type MoonlightHostAddStep = 1 | 2 | 3 | 4;
export type MoonlightHostAddMode = 'automatic' | 'manual';
export type MoonlightHostAddOperation =
  'none' | 'discovery' | 'verify' | 'pair' | 'trust' | 'catalog' | 'save';
export type MoonlightHostAddTrustState =
  'unknown' | 'pending' | 'trusted' | 'changed' | 'rejected';
export type MoonlightHostAddDismissDecision = 'close' | 'confirm_discard';

export const MOONLIGHT_DEFAULT_CONTROL_PORT: number = 47989;

export interface MoonlightHostAddCandidate {
  serverUuid: string;
  /** DNS-SD instance key; never treated as an authoritative server UUID. */
  discoveryServiceKey?: string;
  displayName: string;
  address: MoonlightAddress;
  addresses?: MoonlightAddress[];
  paired: boolean;
  reachable: boolean;
  lastSeenAt: number;
}

/** Platform-neutral view of one resolved mDNS route. */
export interface MoonlightHostAddLanCandidate {
  serviceKey: string;
  serviceName: string;
  serverUuid: string;
  host: string;
  family: MoonlightAddressFamily;
  scope: string;
  port: number;
}

export interface MoonlightHostAddVerification {
  serverUuid: string;
  serverName: string;
  hostType: MoonlightHostType;
  version: string;
  address: MoonlightAddress;
  candidateAddresses?: MoonlightAddress[];
  /** serverinfo <ExternalIP> as a `wan` candidate, when it is a public address on the same control port. */
  externalAddress?: MoonlightAddress;
  /** serverinfo/HttpsPort; absent only for legacy in-memory test/state data. */
  httpsPort?: number;
  paired: boolean;
  fingerprintSha256: string;
  certificateChanged: boolean;
  udpVerified: boolean;
  duplicateHostId: string;
}

export interface MoonlightHostAddCatalogSummary {
  appCount: number;
  titles: string[];
  stale: boolean;
  errorText: string;
}

export interface MoonlightHostAddAddressResult {
  ok: boolean;
  address: MoonlightAddress;
  canonical: string;
  errorText: string;
}

export interface MoonlightHostAddNativeAddress {
  value: string;
  family: 'unspecified' | 'ipv4' | 'ipv6';
  scope?: string;
}

const MOONLIGHT_MAX_NATIVE_ADDRESSES: number = 8;
const MOONLIGHT_MAX_PERSISTED_ADDRESSES: number = 16;

export function moonlightHostAddNativeAddress(
  address: MoonlightAddress
): MoonlightHostAddNativeAddress {
  const result: MoonlightHostAddNativeAddress = {
    value: address.host,
    family: address.family === 'ipv4' ? 'ipv4' :
      address.family === 'ipv6' ? 'ipv6' : 'unspecified'
  };
  if (address.scope !== undefined && address.scope !== '') {
    result.scope = address.scope;
  }
  return result;
}

/**
 * Native serverName is a TLS/HTTP identity, not Sunshine's display hostname.
 * The latter may contain spaces or non-DNS text and remains UI-only.
 */
export function moonlightHostAddServerIdentity(address: MoonlightAddress): string {
  return canonicalMoonlightAddress(address).host;
}

export function moonlightMergeCandidateAddresses(
  selected: MoonlightAddress,
  candidates: MoonlightAddress[] | undefined,
  maximum: number = MOONLIGHT_MAX_PERSISTED_ADDRESSES
): MoonlightAddress[] {
  if (!moonlightAddressIsValid(selected)) { return []; }
  const limit: number = Number.isInteger(maximum) && maximum > 0 ?
    Math.min(maximum, MOONLIGHT_MAX_PERSISTED_ADDRESSES) :
    MOONLIGHT_MAX_PERSISTED_ADDRESSES;
  const selectedAddress: MoonlightAddress = canonicalMoonlightAddress(selected);
  const keys: string[] = [moonlightAddressKey(selectedAddress)];
  const ipv4: MoonlightAddress[] = [];
  const ipv6: MoonlightAddress[] = [];
  const hostnames: MoonlightAddress[] = [];
  const source: MoonlightAddress[] = candidates === undefined ? [] : candidates;
  // Candidate arrays can originate from discovery callbacks or legacy rows.
  // Bound normalization work even when an in-memory caller bypasses model
  // validation; four full persisted sets still leave room to find both
  // families after a long same-family prefix.
  const scanLimit: number = Math.min(
    source.length, MOONLIGHT_MAX_PERSISTED_ADDRESSES * 4);
  for (let index: number = 0; index < scanLimit; index++) {
    if (!moonlightAddressIsValid(source[index]) || source[index].port !== selected.port) {
      continue;
    }
    const normalized: MoonlightAddress = canonicalMoonlightAddress(source[index]);
    const key: string = moonlightAddressKey(normalized);
    if (keys.indexOf(key) >= 0) { continue; }
    if (normalized.family === 'ipv4' && ipv4.length < limit) {
      ipv4.push(normalized);
    } else if (normalized.family === 'ipv6' &&
      ipv6.length < limit) {
      ipv6.push(normalized);
    } else if (normalized.family === 'hostname' &&
      hostnames.length < limit) {
      hostnames.push(normalized);
    } else {
      continue;
    }
    keys.push(key);
  }
  const buckets: MoonlightAddress[][] = selectedAddress.family === 'ipv6'
    ? [ipv4, ipv6, hostnames]
    : selectedAddress.family === 'ipv4' ? [ipv6, ipv4, hostnames] :
      [ipv6, ipv4, hostnames];
  const ordered: MoonlightAddress[] = [selectedAddress];
  let added: boolean = true;
  while (ordered.length < limit && added) {
    added = false;
    for (let bucket: number = 0;
      bucket < buckets.length && ordered.length < limit;
      bucket++) {
      if (buckets[bucket].length > 0) {
        ordered.push(buckets[bucket].shift() as MoonlightAddress);
        added = true;
      }
    }
  }
  return ordered;
}

function publicIpv4(octets: number[]): boolean {
  const a: number = octets[0];
  const b: number = octets[1];
  return !(a === 0 || a === 10 || a === 127 || a >= 224 ||
    (a === 100 && b >= 64 && b <= 127) || (a === 169 && b === 254) ||
    (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) ||
    (a === 192 && b === 0 && octets[2] === 0) || (a === 198 && (b === 18 || b === 19)) ||
    (a === 192 && b === 0 && octets[2] === 2) || (a === 198 && b === 51 && octets[2] === 100) ||
    (a === 203 && b === 0 && octets[2] === 113));
}

/**
 * The host's public address from serverinfo <ExternalIP>/<ExternalPort> as a `wan` candidate, or null. Only a public
 * IPv4 (no private, CGNAT, loopback, link-local, documentation or multicast range) or a global unicast IPv6 address
 * qualifies. The native endpoint carries one control port for all of a host's addresses, so a WAN address on another
 * external port is not kept (it could never be dialled on the right port).
 */
export function moonlightWanAddressFromServerInfo(externalIp: string, externalPort: string,
  lanAddress: MoonlightAddress): MoonlightAddress | null {
  const text: string = typeof externalIp === 'string' ? externalIp.trim() : '';
  if (text === '' || text.length > 64 || !moonlightAddressIsValid(lanAddress)) { return null; }
  const portText: string = typeof externalPort === 'string' ? externalPort.trim() : '';
  if (portText !== '' && (!/^[0-9]{1,5}$/.test(portText) || Number(portText) !== lanAddress.port)) {
    return null;
  }
  const family: MoonlightAddressFamily = text.indexOf(':') >= 0 ? 'ipv6' : 'ipv4';
  const candidate: MoonlightAddress = canonicalMoonlightAddress({ host: text, family: family, port: lanAddress.port });
  if (!moonlightAddressIsValid(candidate)) { return null; }
  if (family === 'ipv4') {
    const octets: number[] = candidate.host.split('.').map((part: string): number => Number(part));
    if (octets.length !== 4 || !publicIpv4(octets)) { return null; }
  } else {
    const first: number = parseInt(candidate.host.split(':')[0], 16);
    // Global unicast 2000::/3 only, and not the 2001:db8::/32 documentation prefix.
    if (!Number.isFinite(first) || first < 0x2000 || first > 0x3fff ||
        candidate.host.toLowerCase().startsWith('2001:db8:')) { return null; }
  }
  if (moonlightAddressKey(candidate) === moonlightAddressKey(lanAddress)) { return null; }
  candidate.source = 'wan';
  return candidate;
}

/**
 * A host's durable address list after a verification: the verified address first, then the verified and previously
 * saved candidates, and the current public address last, so a LAN address is always tried before it and the WAN
 * one is the automatic fallback away from home. A newly reported public address replaces the previous `wan` entry
 * (public addresses change); without a new report the saved one is kept.
 */
export function moonlightHostAddressesWithWan(primary: MoonlightAddress,
  candidates: MoonlightAddress[] | undefined, current: MoonlightAddress[] | undefined,
  external: MoonlightAddress | undefined): MoonlightAddress[] {
  const saved: MoonlightAddress[] = current === undefined ? [] : current;
  const lan: MoonlightAddress[] = (candidates === undefined ? [] : candidates)
    .filter((item: MoonlightAddress): boolean => item.source !== 'wan')
    .concat(saved.filter((item: MoonlightAddress): boolean => item.source !== 'wan'));
  const wan: MoonlightAddress[] = external !== undefined ? [external] :
    saved.filter((item: MoonlightAddress): boolean => item.source === 'wan');
  const merged: MoonlightAddress[] = moonlightMergeCandidateAddresses(primary, lan.concat(wan));
  // Family interleaving may have pulled the WAN entry ahead of a LAN address of the other family.
  const lanOrdered: MoonlightAddress[] = merged.filter((item: MoonlightAddress, index: number): boolean =>
    index === 0 || item.source !== 'wan');
  const wanOrdered: MoonlightAddress[] = merged.filter((item: MoonlightAddress, index: number): boolean =>
    index !== 0 && item.source === 'wan');
  return lanOrdered.concat(wanOrdered);
}

export function moonlightHostAddNativeAddresses(
  selected: MoonlightAddress,
  candidates: MoonlightAddress[] | undefined
): MoonlightHostAddNativeAddress[] {
  const ordered: MoonlightAddress[] = moonlightMergeCandidateAddresses(
    selected, candidates, MOONLIGHT_MAX_NATIVE_ADDRESSES);
  const result: MoonlightHostAddNativeAddress[] = [];
  for (let index: number = 0; index < ordered.length; index++) {
    result.push(moonlightHostAddNativeAddress(ordered[index]));
  }
  return result;
}

export class MoonlightHostAddOperationKey {
  ownerToken: number = 0;
  generation: number = 0;
  operation: MoonlightHostAddOperation = 'none';
}

export class MoonlightHostAddDiscoveryKey {
  ownerToken: number = 0;
  generation: number = 0;
}

export class MoonlightHostAddState {
  ownerToken: number = 0;
  generation: number = 0;
  discoveryGeneration: number = 0;
  discoveryActive: boolean = false;
  step: MoonlightHostAddStep = 1;
  mode: MoonlightHostAddMode = 'automatic';
  activeOperation: MoonlightHostAddOperation = 'none';
  selectedServerUuid: string = '';
  selectedAddress: MoonlightAddress = emptyMoonlightAddress();
  candidateAddresses: MoonlightAddress[] = [];
  manualAddressText: string = '';
  manualPortText: string = MOONLIGHT_DEFAULT_CONTROL_PORT.toString();
  verification: MoonlightHostAddVerification | null = null;
  displayName: string = '';
  displayNameEdited: boolean = false;
  temporaryIdentityCreated: boolean = false;
  pairingPin: string = '';
  pairingPinExpiresAt: number = 0;
  // The PIN is no longer shown, but the host may already have accepted it.
  pairingPinExpired: boolean = false;
  paired: boolean = false;
  trustState: MoonlightHostAddTrustState = 'unknown';
  catalog: MoonlightHostAddCatalogSummary | null = null;
  savedLocally: boolean = false;
  saveRecoveryRequired: boolean = false;
  errorText: string = '';
}

export interface MoonlightHostAddBeginResult {
  state: MoonlightHostAddState;
  key: MoonlightHostAddOperationKey;
}

export interface MoonlightHostAddDiscoveryBeginResult {
  state: MoonlightHostAddState;
  key: MoonlightHostAddDiscoveryKey;
}

export interface MoonlightHostAddTransitionResult {
  ok: boolean;
  state: MoonlightHostAddState;
  errorText: string;
}

function emptyMoonlightAddress(): MoonlightAddress {
  return { host: '', family: 'hostname', port: MOONLIGHT_DEFAULT_CONTROL_PORT };
}

function cloneAddress(value: MoonlightAddress): MoonlightAddress {
  const copy: MoonlightAddress = {
    host: value.host, family: value.family, port: value.port,
    scope: value.scope
  };
  if (value.source === 'wan') { copy.source = 'wan'; }
  return copy;
}

function cloneAddresses(values: MoonlightAddress[] | undefined): MoonlightAddress[] {
  if (values === undefined) { return []; }
  return values.slice(0, 16).map(
    (value: MoonlightAddress): MoonlightAddress => cloneAddress(value));
}

export function cloneMoonlightHostAddVerification(
  value: MoonlightHostAddVerification
): MoonlightHostAddVerification {
  return {
    serverUuid: value.serverUuid,
    serverName: value.serverName,
    hostType: value.hostType,
    version: value.version,
    address: cloneAddress(value.address),
    candidateAddresses: cloneAddresses(value.candidateAddresses),
    externalAddress: value.externalAddress === undefined ? undefined : cloneAddress(value.externalAddress),
    httpsPort: value.httpsPort,
    paired: value.paired,
    fingerprintSha256: value.fingerprintSha256,
    certificateChanged: value.certificateChanged,
    udpVerified: value.udpVerified,
    duplicateHostId: value.duplicateHostId
  };
}

function cloneVerification(
  value: MoonlightHostAddVerification | null
): MoonlightHostAddVerification | null {
  return value === null ? null : cloneMoonlightHostAddVerification(value);
}

function cloneCatalog(
  value: MoonlightHostAddCatalogSummary | null
): MoonlightHostAddCatalogSummary | null {
  if (value === null) { return null; }
  return {
    appCount: value.appCount,
    titles: value.titles.slice(),
    stale: value.stale,
    errorText: value.errorText
  };
}

export function cloneMoonlightHostAddState(
  value: MoonlightHostAddState
): MoonlightHostAddState {
  const result = new MoonlightHostAddState();
  result.ownerToken = value.ownerToken;
  result.generation = value.generation;
  result.discoveryGeneration = value.discoveryGeneration;
  result.discoveryActive = value.discoveryActive;
  result.step = value.step;
  result.mode = value.mode;
  result.activeOperation = value.activeOperation;
  result.selectedServerUuid = value.selectedServerUuid;
  result.selectedAddress = cloneAddress(value.selectedAddress);
  result.candidateAddresses = cloneAddresses(value.candidateAddresses);
  result.manualAddressText = value.manualAddressText;
  result.manualPortText = value.manualPortText;
  result.verification = cloneVerification(value.verification);
  result.displayName = value.displayName;
  result.displayNameEdited = value.displayNameEdited;
  result.temporaryIdentityCreated = value.temporaryIdentityCreated;
  result.pairingPin = value.pairingPin;
  result.pairingPinExpiresAt = value.pairingPinExpiresAt;
  result.pairingPinExpired = value.pairingPinExpired;
  result.paired = value.paired;
  result.trustState = value.trustState;
  result.catalog = cloneCatalog(value.catalog);
  result.savedLocally = value.savedLocally;
  result.saveRecoveryRequired = value.saveRecoveryRequired;
  result.errorText = value.errorText;
  return result;
}

export function createMoonlightHostAddState(ownerToken: number): MoonlightHostAddState {
  const result = new MoonlightHostAddState();
  result.ownerToken = Number.isSafeInteger(ownerToken) && ownerToken > 0 ? ownerToken : 0;
  return result;
}

function validPort(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 1 && value <= 65535;
}

function fingerprintIsValid(value: string): boolean {
  return /^[0-9a-fA-F]{64}$/.test(value);
}

function addressResult(errorText: string): MoonlightHostAddAddressResult {
  return { ok: false, address: emptyMoonlightAddress(), canonical: '', errorText: errorText };
}

export function parseMoonlightHostAddAddress(
  input: string,
  customPortText: string = MOONLIGHT_DEFAULT_CONTROL_PORT.toString()
): MoonlightHostAddAddressResult {
  if (input === '') { return addressResult(t('moonlight.moonlighthostaddflowpolicy.35bade', undefined, '请输入主机地址')); }
  const defaultPort: number = parseEndpointPortText(customPortText);
  if (defaultPort === 0) { return addressResult(t('moonlight.moonlighthostaddflowpolicy.8f1a75', undefined, '端口必须在 1–65535 之间')); }
  const parsed: EndpointAddressResult = parseEndpointAuthority(input, defaultPort);
  if (!parsed.ok) {
    if (parsed.error === 'invalid_port') { return addressResult(t('moonlight.moonlighthostaddflowpolicy.8f1a75', undefined, '端口必须在 1–65535 之间')); }
    if (parsed.error === 'invalid_ipv4') { return addressResult(t('moonlight.moonlighthostaddflowpolicy.8ec8ed', undefined, 'IPv4 地址格式不正确')); }
    if (parsed.error === 'invalid_ipv6') { return addressResult(t('moonlight.moonlighthostaddflowpolicy.c2f8c9', undefined, 'IPv6 地址格式不正确')); }
    return addressResult(t('moonlight.moonlighthostaddflowpolicy.76d29e', undefined, '请输入有效的域名、IPv4 或带方括号的 IPv6 地址'));
  }
  const family: MoonlightAddressFamily = parsed.endpoint.family;
  return {
    ok: true,
    address: {
      host: parsed.endpoint.canonicalHost,
      family: family,
      port: parsed.endpoint.port,
      scope: parsed.endpoint.scope === '' ? undefined : parsed.endpoint.scope
    },
    canonical: formatEndpointHostPort(parsed.endpoint),
    errorText: ''
  };
}

/**
 * Adds one resolved LAN route while retaining a single host card per DNS-SD
 * service instance. The service key is scan-local aggregation metadata only;
 * the endpoint fallback remains a non-authoritative UUID hint until
 * serverinfo returns the real UUID.
 */
export function mergeMoonlightHostAddLanCandidate(
  current: MoonlightHostAddCandidate[],
  candidate: MoonlightHostAddLanCandidate,
  observedAt: number,
  maximum: number = 32
): MoonlightHostAddCandidate[] {
  const limit: number = Number.isSafeInteger(maximum) && maximum > 0 ?
    Math.min(maximum, 32) : 32;
  const next: MoonlightHostAddCandidate[] = current.slice(0, limit);
  const serviceKey: string = candidate.serviceKey.trim();
  if (serviceKey === '') { return next; }
  const scopedHost: string = candidate.host +
    (candidate.scope === '' ? '' : '%' + candidate.scope);
  const hostText: string = candidate.family === 'ipv6' ?
    '[' + scopedHost + ']' : scopedHost;
  const parsed: MoonlightHostAddAddressResult = parseMoonlightHostAddAddress(
    hostText, candidate.port.toString());
  if (!parsed.ok || parsed.address.family !== candidate.family) { return next; }

  const advertisedUuid: string = candidate.serverUuid.trim();
  const discovered: MoonlightHostAddCandidate = {
    serverUuid: advertisedUuid !== '' ? advertisedUuid : parsed.canonical,
    discoveryServiceKey: serviceKey,
    displayName: candidate.serviceName.trim() || parsed.address.host,
    address: parsed.address,
    addresses: [parsed.address],
    paired: false,
    reachable: true,
    lastSeenAt: Number.isSafeInteger(observedAt) && observedAt >= 0 ? observedAt : 0
  };

  let replaceIndex: number = -1;
  for (let index: number = 0; index < next.length; index++) {
    const existingServiceKey: string = next[index].discoveryServiceKey === undefined ? '' :
      (next[index].discoveryServiceKey as string);
    if (existingServiceKey === serviceKey ||
        (advertisedUuid !== '' && next[index].serverUuid === advertisedUuid) ||
        moonlightAddressKey(next[index].address) === moonlightAddressKey(parsed.address)) {
      replaceIndex = index;
      break;
    }
  }
  if (replaceIndex < 0) {
    if (next.length < limit) { next.push(discovered); }
    return next;
  }

  const existing: MoonlightHostAddCandidate = next[replaceIndex];
  const routes: MoonlightAddress[] = existing.addresses === undefined ?
    [existing.address, parsed.address] : existing.addresses.concat([parsed.address]);
  discovered.serverUuid = advertisedUuid !== '' ? advertisedUuid : existing.serverUuid;
  discovered.discoveryServiceKey = existing.discoveryServiceKey === undefined ?
    serviceKey : existing.discoveryServiceKey;
  discovered.address = existing.address;
  discovered.addresses = moonlightMergeCandidateAddresses(existing.address, routes);
  next[replaceIndex] = discovered;
  return next;
}

export function selectMoonlightHostAddCandidate(
  state: MoonlightHostAddState,
  candidate: MoonlightHostAddCandidate
): MoonlightHostAddState {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.mode = 'automatic';
  next.selectedServerUuid = candidate.serverUuid;
  next.selectedAddress = cloneAddress(candidate.address);
  next.candidateAddresses = cloneAddresses(candidate.addresses);
  if (next.candidateAddresses.length === 0) {
    next.candidateAddresses = [cloneAddress(candidate.address)];
  }
  next.errorText = '';
  return next;
}

export function updateMoonlightHostAddManualAddress(
  state: MoonlightHostAddState,
  addressText: string,
  portText: string
): MoonlightHostAddState {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.mode = 'manual';
  next.manualAddressText = addressText;
  next.manualPortText = portText;
  next.candidateAddresses = [];
  next.errorText = '';
  return next;
}

export function beginMoonlightHostAddOperation(
  state: MoonlightHostAddState,
  operation: MoonlightHostAddOperation
): MoonlightHostAddBeginResult {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.generation += 1;
  next.activeOperation = operation;
  next.errorText = '';
  const key = new MoonlightHostAddOperationKey();
  key.ownerToken = next.ownerToken;
  key.generation = next.generation;
  key.operation = operation;
  return { state: next, key: key };
}

export function beginMoonlightHostAddDiscovery(
  state: MoonlightHostAddState
): MoonlightHostAddDiscoveryBeginResult {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.discoveryGeneration += 1;
  next.discoveryActive = true;
  const key = new MoonlightHostAddDiscoveryKey();
  key.ownerToken = next.ownerToken;
  key.generation = next.discoveryGeneration;
  return { state: next, key: key };
}

export function moonlightHostAddDiscoveryIsCurrent(
  state: MoonlightHostAddState,
  key: MoonlightHostAddDiscoveryKey
): boolean {
  return state.ownerToken > 0 && state.discoveryActive &&
    key.ownerToken === state.ownerToken && key.generation === state.discoveryGeneration;
}

export function cancelMoonlightHostAddDiscovery(
  state: MoonlightHostAddState
): MoonlightHostAddState {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.discoveryGeneration += 1;
  next.discoveryActive = false;
  return next;
}

export function moonlightHostAddOperationIsCurrent(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey
): boolean {
  return state.ownerToken > 0 && key.ownerToken === state.ownerToken &&
    key.generation === state.generation && key.operation === state.activeOperation &&
    key.operation !== 'none';
}

export function cancelMoonlightHostAddOperation(
  state: MoonlightHostAddState
): MoonlightHostAddState {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.generation += 1;
  next.activeOperation = 'none';
  next.pairingPin = '';
  next.pairingPinExpiresAt = 0;
  next.pairingPinExpired = false;
  next.errorText = '';
  return next;
}

export function applyMoonlightHostAddVerification(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  verification: MoonlightHostAddVerification
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'verify') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  next.verification = cloneVerification(verification);
  if (next.verification !== null &&
      (next.verification.candidateAddresses === undefined ||
       next.verification.candidateAddresses.length === 0)) {
    next.verification.candidateAddresses = cloneAddresses(next.candidateAddresses);
  }
  next.selectedServerUuid = verification.serverUuid;
  next.selectedAddress = cloneAddress(verification.address);
  next.paired = verification.paired;
  next.trustState = verification.certificateChanged ? 'changed' :
    (fingerprintIsValid(verification.fingerprintSha256) ? 'pending' : 'unknown');
  if (!next.displayNameEdited) { next.displayName = verification.serverName; }
  next.step = 2;
  next.errorText = '';
  return next;
}

export function setMoonlightHostAddPairingPin(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  pin: string,
  expiresAt: number,
  nowMs: number
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'pair' ||
      !/^[0-9]{4}$/.test(pin) || !Number.isSafeInteger(expiresAt) || expiresAt <= nowMs) {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.temporaryIdentityCreated = true;
  next.pairingPin = pin;
  next.pairingPinExpiresAt = expiresAt;
  next.pairingPinExpired = false;
  next.errorText = '';
  return next;
}

// Only hides the PIN. The pairing stays current so that a host which accepted
// the PIN in the last seconds can still finish; native bounds the wait.
export function expireMoonlightHostAddPairingPin(
  state: MoonlightHostAddState,
  nowMs: number
): MoonlightHostAddState {
  if (state.pairingPin === '' || nowMs < state.pairingPinExpiresAt) {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.pairingPin = '';
  next.pairingPinExpiresAt = 0;
  next.pairingPinExpired = true;
  return next;
}

export function completeMoonlightHostAddPairing(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  paired: boolean,
  errorText: string = ''
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'pair') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  next.pairingPin = '';
  next.pairingPinExpiresAt = 0;
  next.pairingPinExpired = false;
  next.paired = paired;
  next.trustState = next.verification !== null && next.verification.certificateChanged ?
    'changed' : (paired && next.verification !== null &&
      fingerprintIsValid(next.verification.fingerprintSha256) ? 'pending' : 'unknown');
  next.errorText = paired ? '' : (errorText === '' ? t('moonlight.moonlighthostaddflowpolicy.f3688b', undefined, '主机尚未确认配对') : errorText);
  return next;
}

export function completeMoonlightHostAddTrust(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  accepted: boolean
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'trust') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  if (!accepted) {
    next.paired = false;
    next.temporaryIdentityCreated = false;
    next.pairingPin = '';
    next.pairingPinExpiresAt = 0;
    next.trustState = 'rejected';
    next.errorText = t('moonlight.moonlighthostaddflowpolicy.05d8f0', undefined, '已拒绝该主机身份，请重新配对后再继续');
    return next;
  }
  const trustEvidenceValid: boolean = next.paired && next.verification !== null &&
    !next.verification.certificateChanged &&
    fingerprintIsValid(next.verification.fingerprintSha256);
  next.trustState = trustEvidenceValid ? 'trusted' : 'unknown';
  next.errorText = trustEvidenceValid ? '' : t('moonlight.moonlighthostaddflowpolicy.c9fb35', undefined, '主机证书指纹不可用，请重新验证');
  return next;
}

export function failMoonlightHostAddTrust(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  errorText: string = t('moonlight.moonlighthostaddflow.e640d5', undefined, '无法保存主机信任，请重试')
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'trust') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  next.trustState = next.verification !== null && next.verification.certificateChanged ?
    'changed' : 'pending';
  next.errorText = errorText;
  return next;
}

export function completeMoonlightHostAddCatalog(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  catalog: MoonlightHostAddCatalogSummary
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'catalog') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  next.catalog = cloneCatalog(catalog);
  return next;
}

export function completeMoonlightHostAddSave(
  state: MoonlightHostAddState,
  key: MoonlightHostAddOperationKey,
  localCommitted: boolean,
  errorText: string = '',
  commitState: 'committed' | 'not_committed' | 'partial' | 'uncertain' =
    localCommitted ? 'committed' : 'not_committed'
): MoonlightHostAddState {
  if (!moonlightHostAddOperationIsCurrent(state, key) || key.operation !== 'save') {
    return cloneMoonlightHostAddState(state);
  }
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.activeOperation = 'none';
  next.savedLocally = localCommitted && commitState === 'committed';
  next.saveRecoveryRequired = commitState === 'partial' || commitState === 'uncertain';
  next.errorText = next.savedLocally ? errorText :
    (errorText === '' ? t('moonlight.moonlighthostaddflow.b41053', undefined, '本地主机保存失败，请重试') : errorText);
  return next;
}

/**
 * A post-save route may carry only the stable ID returned by the successful
 * local repository commit. A queued/requested write or an object snapshot is
 * never sufficient to open a destination page.
 */
export function committedMoonlightHostAddId(
  localCommitted: boolean,
  hostId: string
): string {
  return localCommitted ? hostId.trim() : '';
}

export function moonlightHostAddSaveCanBegin(
  state: MoonlightHostAddState
): boolean {
  return state.step === 4 && state.paired && state.trustState === 'trusted' &&
    state.activeOperation === 'none' && !state.savedLocally && !state.saveRecoveryRequired;
}

export function setMoonlightHostAddDisplayName(
  state: MoonlightHostAddState,
  displayName: string
): MoonlightHostAddState {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.displayName = displayName;
  next.displayNameEdited = true;
  next.errorText = '';
  return next;
}

function transitionError(
  state: MoonlightHostAddState,
  errorText: string
): MoonlightHostAddTransitionResult {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  next.errorText = errorText;
  return { ok: false, state: next, errorText: errorText };
}

export function advanceMoonlightHostAddStep(
  state: MoonlightHostAddState
): MoonlightHostAddTransitionResult {
  const next: MoonlightHostAddState = cloneMoonlightHostAddState(state);
  if (state.step === 1) {
    if (state.mode === 'automatic') {
      if (state.selectedServerUuid === '' || state.selectedAddress.host === '') {
        return transitionError(state, t('moonlight.moonlighthostaddflow.4cb4f1', undefined, '请选择一台已发现的主机'));
      }
    } else {
      const parsed: MoonlightHostAddAddressResult = parseMoonlightHostAddAddress(
        state.manualAddressText, state.manualPortText);
      if (!parsed.ok) { return transitionError(state, parsed.errorText); }
      next.selectedAddress = cloneAddress(parsed.address);
      next.candidateAddresses = [cloneAddress(parsed.address)];
      next.selectedServerUuid = '';
    }
    next.errorText = '';
    return { ok: true, state: next, errorText: '' };
  }
  if (state.step === 2) {
    if (state.verification === null) {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.5406c1', undefined, '请先完成主机验证'));
    }
    if (state.verification.duplicateHostId !== '') {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.142804', undefined, '这台主机已存在，请查看或更新已有主机'));
    }
    if (state.verification.certificateChanged || state.trustState === 'changed') {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.c756bc', undefined, '主机证书已变化，请先重新验证'));
    }
    if (state.displayName.trim() === '') {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.963e79', undefined, '请输入主机显示名称'));
    }
    next.step = 3;
    next.errorText = '';
    return { ok: true, state: next, errorText: '' };
  }
  if (state.step === 3) {
    if (!state.paired) { return transitionError(state, t('moonlight.moonlighthostaddflow.67aabf', undefined, '请先完成主机配对')); }
    if (state.trustState === 'changed') {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.c756bc', undefined, '主机证书已变化，请先重新验证'));
    }
    if (state.trustState !== 'trusted') {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.2a9c7c', undefined, '请确认并信任主机身份'));
    }
    if (state.verification === null ||
        !fingerprintIsValid(state.verification.fingerprintSha256)) {
      return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.c9fb35', undefined, '主机证书指纹不可用，请重新验证'));
    }
    next.step = 4;
    next.errorText = '';
    return { ok: true, state: next, errorText: '' };
  }
  return transitionError(state, t('moonlight.moonlighthostaddflowpolicy.7eaea2', undefined, '当前已是最后一步'));
}

export function backMoonlightHostAddStep(
  state: MoonlightHostAddState
): MoonlightHostAddState {
  if (state.step === 1) { return cloneMoonlightHostAddState(state); }
  const next: MoonlightHostAddState = cancelMoonlightHostAddOperation(state);
  next.step = (state.step - 1) as MoonlightHostAddStep;
  return next;
}

export function moonlightHostAddDraftIsDirty(state: MoonlightHostAddState): boolean {
  return state.manualAddressText.trim() !== '' || state.selectedServerUuid !== '' ||
    state.temporaryIdentityCreated;
}

export function moonlightHostAddDismissDecision(
  state: MoonlightHostAddState
): MoonlightHostAddDismissDecision {
  return moonlightHostAddDraftIsDirty(state) ? 'confirm_discard' : 'close';
}

export function moonlightHostAddPinDigits(state: MoonlightHostAddState): string[] {
  if (!/^[0-9]{4}$/.test(state.pairingPin)) { return []; }
  return [
    state.pairingPin.charAt(0), state.pairingPin.charAt(1),
    state.pairingPin.charAt(2), state.pairingPin.charAt(3)
  ];
}
