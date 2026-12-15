import {
  normalizeRustDeskControlPlaneProfile,
  RustDeskControlPlaneCapabilitySource,
  RustDeskControlPlaneProfile,
  rustDeskControlPlaneProfileForKeyMode,
  rustDeskControlPlaneRequiresAccount,
  rustDeskControlPlaneTokenForConnection
} from './RustDeskControlPlanePolicy';
import {
  RustDeskControlPlaneCapabilityProof
} from '../model/RustDeskControlPlaneCapabilityModels';
import {
  rustDeskControlPlaneCapabilitySourceForProof,
  rustDeskControlPlaneCapabilityProofMatches,
  rustDeskControlPlaneBindingIdentity,
  RustDeskControlPlaneCapabilityBinding
} from './RustDeskControlPlaneCapabilityPolicy';
import { t } from './i18n/I18nService';

export type RustDeskConnectionContextCode =
  | 'ready'
  | 'account_required'
  | 'account_missing'
  | 'account_relay_mismatch'
  | 'reauthentication_required'
  | 'capability_unverified'
  | 'api_only_fallback';

export interface RustDeskConnectionContextInput {
  direct: boolean
  relayId: string
  profile: RustDeskControlPlaneProfile
  keyMode: string
  accountId: string
  accountRelayId: string
  accountPresent: boolean
  accountLoginStatus: string
  accessToken: string
  accessTokenFingerprint: string
  tokenGeneration: number
  ownerScopeId: string
  accountApiServer: string
  configuredApiServer: string
  idServer: string
  idServerPort: number
  relayServer: string
  relayPort: number
  serverKeyMode: string
  serverKey: string
  capabilityProof?: RustDeskControlPlaneCapabilityProof
}

export interface RustDeskConnectionContext {
  /** False only for a context that cannot connect at all; an account problem just withholds the token. */
  ready: boolean
  code: RustDeskConnectionContextCode
  profile: RustDeskControlPlaneProfile
  requiresAccount: boolean
  accessToken: string
  capabilitySource: RustDeskControlPlaneCapabilitySource
  message: string
}

function context(
  ready: boolean,
  code: RustDeskConnectionContextCode,
  profile: RustDeskControlPlaneProfile,
  requiresAccount: boolean,
  accessToken: string,
  capabilitySource: RustDeskControlPlaneCapabilitySource,
  message: string
): RustDeskConnectionContext {
  return {
    ready,
    code,
    profile,
    requiresAccount,
    accessToken,
    capabilitySource,
    message
  };
}

/**
 * Resolve the one connection contract used by list preflight and the remote
 * session page. Host sourceType is intentionally absent: profile, account
 * owner binding and local capability evidence decide token projection.
 */
export function resolveRustDeskConnectionContext(
  input: RustDeskConnectionContextInput
): RustDeskConnectionContext {
  if (input.direct) {
    return context(true, 'ready', 'direct_ip', false, '', 'none', '');
  }
  const storedProfile: RustDeskControlPlaneProfile =
    normalizeRustDeskControlPlaneProfile(input.profile);
  const profile: RustDeskControlPlaneProfile =
    rustDeskControlPlaneProfileForKeyMode(storedProfile, input.keyMode);
  const profileRequiresAccount: boolean =
    rustDeskControlPlaneRequiresAccount(profile);
  if (!profileRequiresAccount) {
    return context(true, 'ready', profile, false, '', 'none', '');
  }
  const capabilitySource: RustDeskControlPlaneCapabilitySource =
    rustDeskControlPlaneCapabilitySourceForProof(
      input.capabilityProof);
  const sourceFitsProfile: boolean =
    (profile === 'official_server_pro_token' &&
      capabilitySource === 'official_server_pro') ||
    (profile === 'third_party_control_plane' &&
      capabilitySource === 'verified_third_party');
  // An account problem withholds the token but never blocks the
  // connection: the Key alone is what the official client sends when it is
  // not signed in, and most third-party panels and resold sub-panels accept
  // it. A server that does require a login answers so, and the caller then
  // shows this message as the reason no token was sent.
  if (input.accountId.trim() === '') {
    return context(true, 'account_required', profile, true, '', 'none',
      t('rustdesk.rustdeskconnectioncontextpol.6f8764', undefined, '这个中继还没有登录地址簿账号。'));
  }
  if (!input.accountPresent) {
    return context(true, 'account_missing', profile, true, '', 'none',
      t('rustdesk.rustdeskconnectioncontextpol.bf57c0', undefined, '绑定的地址簿账号在本机不存在，请重新登录。'));
  }
  if (input.accountRelayId !== input.relayId) {
    return context(true, 'account_relay_mismatch', profile, true, '', 'none',
      t('rustdesk.rustdeskconnectioncontextpol.c92560', undefined, '绑定的账号属于另一个中继，请在这个中继上重新登录。'));
  }
  if (input.accountLoginStatus !== 'logged_in' ||
    input.accessToken.trim() === '') {
    return context(true, 'reauthentication_required', profile, true, '', 'none',
      t('rustdesk.rustdeskconnectioncontextpol.9af783', undefined, '地址簿账号的登录已失效，请重新登录。'));
  }
  const binding: RustDeskControlPlaneCapabilityBinding = {
    ownerScopeId: input.ownerScopeId,
    accountId: input.accountId,
    relayId: input.relayId,
    tokenGeneration: input.tokenGeneration,
    accessTokenFingerprint: input.accessTokenFingerprint,
    accountApiServer: input.accountApiServer,
    configuredApiServer: input.configuredApiServer,
    idServer: input.idServer,
    idServerPort: input.idServerPort,
    relayServer: input.relayServer,
    relayPort: input.relayPort,
    serverKeyMode: input.serverKeyMode,
    serverKey: input.serverKey
  };
  // Projection gate for this release:
  //   1. a trusted adapter attestation (future registry), or
  //   2. a binding-identity check that proves the account HTTP token came
  //      from the same API origin as the configured relay and the relay
  //      endpoints/server key are intact.
  // A missing attestation must NOT short-circuit into api_only_fallback before
  // binding identity is evaluated; otherwise no account profile can ever
  // project the token (registry is empty by design) and every connection on a
  // control-plane relay fails with "please login" after a successful HTTP
  // login + address-book sync, diverging from the official client which reuses
  // the same HTTP token on one deployment.
  // The official RustDesk client reuses the /api/login access token as the
  // rendezvous control-plane token on the same deployment; binding identity
  // is the cross-service guard that keeps an address-book token from leaking
  // to a different server. OSS and API-only profiles never reach this path.
  const proofMatches: boolean =
    rustDeskControlPlaneCapabilityProofMatches(
      input.capabilityProof, binding);
  const identity = rustDeskControlPlaneBindingIdentity(binding);
  const identityVerified: boolean = identity.ok;
  const proofProvided: boolean = input.capabilityProof !== undefined;
  // A missing proof may use the same-deployment binding gate.  An explicitly
  // present but untrusted proof must never be silently treated as missing.
  const bindingVerified: boolean = proofProvided
    ? proofMatches : identityVerified;
  // Without a trusted attestation, binding identity itself is the capability
  // source: the account token demonstrably came from the same API origin as
  // the configured relay. A locally fabricated proof is never accepted: if a
  // proof exists it must be trusted AND match this exact binding.
  const effectiveSource: RustDeskControlPlaneCapabilitySource =
    proofProvided
      ? (sourceFitsProfile && proofMatches ? capabilitySource : 'none')
      : (identityVerified
        ? (profile === 'official_server_pro_token'
          ? 'official_server_pro' : 'verified_third_party')
        : 'none');
  const verified: boolean = bindingVerified &&
    (!proofProvided || sourceFitsProfile);
  const accessToken: string = rustDeskControlPlaneTokenForConnection(
    profile, false, input.accessToken,
    verified ? effectiveSource : 'none');
  if (!verified || accessToken === '') {
    return context(true, 'capability_unverified', profile, true, '',
      effectiveSource,
      identity.code === 'server_identity_missing'
        ? t('rustdesk.rustdeskconnectioncontextpol.48c402', undefined, '这个中继没有服务器 Key，无法安全携带账号。请向管理员索取服务器公钥并保存；普通免登录连接不受此要求影响。')
        : (proofProvided
          ? t('rustdesk.rustdeskconnectioncontextpol.253456', undefined, '本机的服务器能力记录已失效，未附带账号。请在这个中继上重新登录后重试。')
          : (identity.code === 'endpoint_invalid'
            ? t('rustdesk.rustdeskconnectioncontextpol.5d1dff', undefined, 'ID 服务器或中继地址无效，未附带账号。请编辑中继并检查域名、IP 和端口。')
            : t('rustdesk.rustdeskconnectioncontextpol.00333b', undefined, '账号登录时的地址簿 API 与中继配置或本机账号状态不一致，未附带账号。请检查 API 地址，并在这个中继上重新登录。'))));
  }
  return context(true, 'ready', profile, true, accessToken,
    effectiveSource, '');
}

export function rustDeskConnectionContextDiagnostic(
  value: RustDeskConnectionContext
): string {
  return 'profile=' + value.profile +
    ', code=' + value.code +
    ', account=' + (value.requiresAccount ? 'required' : 'not_required') +
    ', token=' + (value.accessToken === '' ? 'withheld' : 'projected') +
    ', capability=' + value.capabilitySource;
}
