import { t } from './i18n/I18nService';
/**
 * Where a Moonlight pairing stopped. The service code alone folds many causes
 * into transport_failure, so these facts keep the step and the host error apart.
 * Every text field is one fixed token; addresses, certificates and PINs never
 * reach this shape.
 */
export interface DiagnosticMoonlightPairFacts {
  preflight: string;
  failedStage: string;
  pairingCode: string;
  hostError: string;
  transportStage: string;
  sendState: string;
  portClass: string;
  remoteCleanup: string;
  httpStatus: number;
  xmlStatus: number;
  transportAttempts: number;
}

const UNKNOWN: string = 'unknown';
const HOST_ERRORS: string[] = [
  'none', 'invalid_request', 'invalid_endpoint', 'invalid_port', 'invalid_query', 'url_too_long',
  'request_busy', 'shutting_down', 'cancelled', 'stale_request', 'deadline_exceeded',
  'dns_failure', 'connect_failure', 'tls_version_failure', 'tls_chain_failure', 'trust_conflict',
  'http_unauthorized', 'http_not_found', 'http_failure', 'body_too_large', 'malformed_xml',
  'xml_budget_exceeded', 'xml_status_rejected', 'missing_required_field', 'invalid_field',
  'duplicate_app', 'host_busy', 'action_unknown', 'transport_failure', 'internal_failure'
];
const PREFLIGHTS: string[] = HOST_ERRORS.concat(['ok', 'identity_mismatch']);
const STAGES: string[] = [
  'none', 'idle', 'preflight', 'server_certificate', 'awaiting_trust', 'client_challenge',
  'server_challenge', 'secret_verification', 'client_secret', 'final_challenge', 'committing',
  'paired'
];
const PAIRING_CODES: string[] = [
  'none', 'ok', 'invalid_argument', 'busy', 'unavailable', 'legacy_sha1_disabled',
  'identity_failure', 'transport_failure', 'mutation_outcome_unknown', 'already_in_progress', 'already_paired',
  'certificate_invalid', 'trust_rejected', 'trust_timeout', 'stale', 'pin_wrong',
  'server_authentication_failed', 'protocol_failure', 'crypto_failure', 'cancelled',
  'deadline_exceeded', 'commit_failed', 'repair_required', 'shutting_down', 'host_rejected',
  'host_busy'
];
const TRANSPORT_STAGES: string[] = [
  'none', 'dns', 'connect', 'tls', 'http', 'body', 'parse', 'commit', 'complete'
];
const SEND_STATES: string[] = ['not_sent', 'sent_response_unknown', 'confirmed_response'];
const PORT_CLASSES: string[] = ['none', 'default', 'custom'];
const REMOTE_CLEANUPS: string[] = ['not_needed', 'confirmed', 'failed', 'outcome_unknown'];
const FACT_KEYS: string[] = [
  'preflight', 'failedStage', 'pairingCode', 'hostError', 'transportStage', 'sendState',
  'portClass', 'remoteCleanup', 'httpStatus', 'xmlStatus', 'transportAttempts'
];

function closedToken(value: string, allowed: string[]): string {
  return allowed.indexOf(value) >= 0 ? value : UNKNOWN;
}

function tokenIsValid(value: string, allowed: string[]): boolean {
  return value === UNKNOWN || allowed.indexOf(value) >= 0;
}

function safeNumber(value: number): number {
  return Number.isSafeInteger(value) ? value : 0;
}

/** Builds the facts from native tokens; anything outside the fixed lists becomes unknown. */
export function moonlightPairDiagnosticFact(preflight: string, failedStage: string,
  pairingCode: string, hostError: string, transportStage: string, sendState: string,
  portClass: string, remoteCleanup: string, httpStatus: number, xmlStatus: number,
  transportAttempts: number): DiagnosticMoonlightPairFacts {
  return {
    preflight: closedToken(preflight, PREFLIGHTS),
    failedStage: closedToken(failedStage, STAGES),
    pairingCode: closedToken(pairingCode, PAIRING_CODES),
    hostError: closedToken(hostError, HOST_ERRORS),
    transportStage: closedToken(transportStage, TRANSPORT_STAGES),
    sendState: closedToken(sendState, SEND_STATES),
    portClass: closedToken(portClass, PORT_CLASSES),
    remoteCleanup: closedToken(remoteCleanup, REMOTE_CLEANUPS),
    httpStatus: safeNumber(httpStatus),
    xmlStatus: safeNumber(xmlStatus),
    transportAttempts: Math.max(0, safeNumber(transportAttempts))
  };
}

export function diagnosticMoonlightPairFactsAreValid(facts: DiagnosticMoonlightPairFacts): boolean {
  return tokenIsValid(facts.preflight, PREFLIGHTS) &&
    tokenIsValid(facts.failedStage, STAGES) &&
    tokenIsValid(facts.pairingCode, PAIRING_CODES) &&
    tokenIsValid(facts.hostError, HOST_ERRORS) &&
    tokenIsValid(facts.transportStage, TRANSPORT_STAGES) &&
    tokenIsValid(facts.sendState, SEND_STATES) &&
    tokenIsValid(facts.portClass, PORT_CLASSES) &&
    tokenIsValid(facts.remoteCleanup, REMOTE_CLEANUPS) &&
    Number.isSafeInteger(facts.httpStatus) && Number.isSafeInteger(facts.xmlStatus) &&
    Number.isSafeInteger(facts.transportAttempts) && facts.transportAttempts >= 0;
}

export function copyDiagnosticMoonlightPairFacts(
  facts: DiagnosticMoonlightPairFacts): DiagnosticMoonlightPairFacts {
  return {
    preflight: facts.preflight,
    failedStage: facts.failedStage,
    pairingCode: facts.pairingCode,
    hostError: facts.hostError,
    transportStage: facts.transportStage,
    sendState: facts.sendState,
    portClass: facts.portClass,
    remoteCleanup: facts.remoteCleanup,
    httpStatus: facts.httpStatus,
    xmlStatus: facts.xmlStatus,
    transportAttempts: facts.transportAttempts
  };
}

export function parseDiagnosticMoonlightPairFacts(value: Object): DiagnosticMoonlightPairFacts | null {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) { return null; }
  const source: Record<string, Object> = value as Record<string, Object>;
  const keys: string[] = Object.keys(source).sort();
  const expected: string[] = FACT_KEYS.slice().sort();
  if (keys.length !== expected.length) { return null; }
  for (let index: number = 0; index < keys.length; index++) {
    if (keys[index] !== expected[index]) { return null; }
  }
  const facts: DiagnosticMoonlightPairFacts = {
    preflight: source['preflight'] as string,
    failedStage: source['failedStage'] as string,
    pairingCode: source['pairingCode'] as string,
    hostError: source['hostError'] as string,
    transportStage: source['transportStage'] as string,
    sendState: source['sendState'] as string,
    portClass: source['portClass'] as string,
    remoteCleanup: source['remoteCleanup'] as string,
    httpStatus: source['httpStatus'] as number,
    xmlStatus: source['xmlStatus'] as number,
    transportAttempts: source['transportAttempts'] as number
  };
  return diagnosticMoonlightPairFactsAreValid(facts) ? facts : null;
}

function finalChallengeFailureText(facts: DiagnosticMoonlightPairFacts): string {
  if (facts.hostError === 'trust_conflict') {
    return t('moonlight.moonlightpairdiagnosticfacts.4c79f8', undefined, '主机已接受配对码，但 HTTPS 端口返回的证书与配对时不同，可能转发到了另一台主机。请检查端口转发设置');
  }
  if (facts.hostError === 'http_unauthorized' || facts.xmlStatus === 401) {
    return t('moonlight.moonlightpairdiagnosticfacts.3e898b', undefined, '主机已接受配对码，但没有承认本设备的证书。请在主机上移除本设备后重新配对；') +
      t('moonlight.moonlightpairdiagnosticfacts.4e6bc9', undefined, '主机版本较旧时，还要确认电脑和本设备的时间一致');
  }
  if (facts.hostError === 'tls_version_failure' || facts.hostError === 'tls_chain_failure') {
    return t('moonlight.moonlightpairdiagnosticfacts.c40bb3', undefined, '主机已接受配对码，但加密连接建立失败。请确认 HTTPS 端口没有转发到其他服务，或升级主机上的 Sunshine');
  }
  if (facts.hostError === 'connect_failure' || facts.hostError === 'deadline_exceeded') {
    return t('moonlight.moonlightpairdiagnosticfacts.cd2d29', undefined, '主机已接受配对码，但连不上它的 HTTPS 端口。请检查防火墙或端口转发是否放行该端口') +
      t('moonlight.moonlightpairdiagnosticfacts.0f268e', undefined, '（默认 47984，自定义端口时通常是控制端口减 5）');
  }
  return t('moonlight.moonlightpairdiagnosticfacts.54fba5', undefined, '主机已接受配对码，但最后一步确认没有完成。请确认网络稳定后重试');
}

function hostRejectedText(facts: DiagnosticMoonlightPairFacts): string {
  const status: number = facts.xmlStatus !== 0 ? facts.xmlStatus : facts.httpStatus;
  if (status === 408) {
    return t('moonlight.moonlightpairdiagnosticfacts.d9e664', undefined, '主机上的配对请求已过期，请重新配对');
  }
  return t('moonlight.moonlightpairdiagnosticfacts.1d9c85', undefined, '主机拒绝了这次配对，请重新配对（状态码 ') + status + t('moonlight.moonlightpairdiagnosticfacts.1fb6f2', undefined, '）');
}

function pairFailureDetail(facts: DiagnosticMoonlightPairFacts): string {
  switch (facts.pairingCode) {
    case 'cancelled':
    case 'stale':
      return '';
    case 'already_in_progress':
      return t('moonlight.moonlightpairdiagnosticfacts.5b9ff5', undefined, '主机上还有一个未完成的配对请求。请在主机的配对页面取消它，或稍后重试');
    case 'already_paired':
      return t('moonlight.moonlightpairdiagnosticfacts.already_paired', undefined, '主机报告本设备已配对。请在主机上核对已配对的客户端。');
    case 'host_busy':
      return t('moonlight.moonlightpairdiagnosticfacts.e53132', undefined, '主机正忙，或待处理的配对请求已满，请稍后重试');
    case 'pin_wrong':
      return t('moonlight.moonlightpairdiagnosticfacts.26dffd', undefined, '配对码不正确，请重新配对并核对主机上输入的配对码');
    case 'trust_rejected':
      return t('moonlight.moonlightpairdiagnosticfacts.50a230', undefined, '主机证书与之前保存的不一致。如果主机重装过 Sunshine，请删除这台主机后重新添加');
    case 'server_authentication_failed':
      return t('moonlight.moonlightpairdiagnosticfacts.4e7cde', undefined, '无法验证主机身份，请确认连接的是正确的主机');
    default:
      break;
  }
  if (facts.failedStage === 'final_challenge') {
    const leftover: string = facts.remoteCleanup === 'confirmed' ? '' :
      t('moonlight.moonlightpairdiagnosticfacts.2b887f', undefined, '。主机上可能仍显示本设备已配对，这不影响重新配对');
    return finalChallengeFailureText(facts) + leftover;
  }
  if (facts.pairingCode === 'host_rejected') {
    return hostRejectedText(facts);
  }
  if (facts.pairingCode === 'deadline_exceeded' && facts.failedStage === 'server_certificate') {
    return t('moonlight.moonlightpairdiagnosticfacts.bf943e', undefined, '配对码已失效，请重新生成');
  }
  if (facts.hostError === 'connect_failure' || facts.preflight === 'connect_failure') {
    return t('moonlight.moonlightpairdiagnosticfacts.713210', undefined, '连不上主机。请确认主机在线，并检查防火墙设置');
  }
  return '';
}

/** Turns one finished pairing into text the user can act on, keeping the fixed tokens for support. */
export function moonlightPairFailureText(serviceCode: string,
  facts: DiagnosticMoonlightPairFacts): string {
  const detail: string = pairFailureDetail(facts);
  if (detail === '') {
    return t('moonlight.moonlightpairdiagnosticfacts.05e742', undefined, '主机未完成配对（') + serviceCode + t('common.punct.close_paren', undefined, '）');
  }
  const tokens: string[] = [serviceCode];
  if (facts.failedStage !== UNKNOWN && facts.failedStage !== 'none') {
    tokens.push(facts.failedStage);
  }
  if (facts.hostError !== UNKNOWN && facts.hostError !== 'none') {
    tokens.push(facts.hostError);
  }
  return detail + t('common.punct.open_paren', undefined, '（') + tokens.join(' / ') + t('common.punct.close_paren', undefined, '）');
}
