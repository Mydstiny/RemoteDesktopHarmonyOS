/**
 * RDP-20: the RD Gateway's own account. A host whose `rdpGatewayCredentialId` is '' (every existing host) keeps
 * the old behaviour: the Gateway signs in with the host's own account. Otherwise the Gateway uses that saved
 * Windows credential (the same vault and sync rules as the host's own credential).
 *
 * Fail-closed: a chosen Gateway credential that is missing or still locked is sent as an empty Gateway login, which
 * the Gateway refuses ([E-RDP-GATEWAY-CREDENTIAL] in the log). The host's own password is never sent in its place.
 */
import { RdpCredential } from '../../model/RdpCredential';
import { RemoteHost, normalizeRdpCredentialParts, RdpEffectiveIdentity } from '../../model/RemoteHost';

export interface RdpGatewayCredentialFields {
  rdpGatewaySeparateCredentials: boolean;
  rdpGatewayUsername: string;
  rdpGatewayPassword: string;
  rdpGatewayDomain: string;
  /** '' when usable; otherwise why the chosen Gateway credential could not be used. */
  problem: string;
}

/** True when this host has a Gateway route and a separate Gateway credential was chosen. */
export function rdpGatewayUsesSeparateCredential(host: RemoteHost): boolean {
  return host.protocol === 'rdp' && host.gatewayHost.trim() !== '' && host.rdpGatewayCredentialId !== '';
}

export function rdpGatewayCredentialFields(host: RemoteHost, credential: RdpCredential | undefined,
  authIdentityMode: number): RdpGatewayCredentialFields {
  const fields: RdpGatewayCredentialFields = {
    rdpGatewaySeparateCredentials: false, rdpGatewayUsername: '', rdpGatewayPassword: '', rdpGatewayDomain: '',
    problem: ''
  };
  if (!rdpGatewayUsesSeparateCredential(host)) { return fields; }
  fields.rdpGatewaySeparateCredentials = true;
  if (credential === undefined || credential.id !== host.rdpGatewayCredentialId) {
    fields.problem = 'missing';
    return fields;
  }
  // A vault value that is still sealed ('1:' envelope) is not a password.
  if (credential.username.trim() === '' || credential.password === '' || credential.password.startsWith('1:')) {
    fields.problem = 'locked';
    return fields;
  }
  const identity: RdpEffectiveIdentity = normalizeRdpCredentialParts(credential.username, authIdentityMode);
  fields.rdpGatewayUsername = identity.username;
  fields.rdpGatewayDomain = identity.domain;
  fields.rdpGatewayPassword = credential.password;
  return fields;
}
