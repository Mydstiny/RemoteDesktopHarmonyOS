/**
 * 主机副本: after the copy is saved, its device-local personalization is written once more under the new id, so the
 * copy behaves like the source on this device. What stays behind on purpose: trust and risk decisions (RDP legacy TLS
 * consent, authentication popup choices, VNC RSA-AES pins, the security group of host session overrides), history,
 * health, session logs and diagnostics.
 *
 * Every step is best effort and independent: the host itself is already saved, so a store that cannot be written
 * leaves that one setting at its default and is counted in the result.
 */
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { copyRemoteDisplayProfilesForHost } from './RemoteDisplayProfileStore';
import { RemoteHostKeyboardBindingStore } from './RemoteHostKeyboardBindingStore';
import { SshForwardingProfile } from './SshForwardingPolicy';
import { SshForwardingProfileStore } from './SshForwardingProfileStore';
import { SshSettingsService } from './SshSettingsService';
import { copySshTerminalProfileHostAssignment } from './ssh/profile/SshTerminalProfileStore';
import { hostSessionOverrides } from './hostsession/HostSessionOverrideRuntime';
import { HostSessionBulkResult } from './hostsession/HostSessionOverrideStore';
import { HostSessionProtocol, isHostSessionProtocol } from './hostsession/HostSessionSettingPolicy';

const DOMAIN: number = 0x0001;
const TAG: string = 'HostDuplicate';

/** How many local settings could not be copied (0 means everything that existed was copied). */
export interface HostDuplicateLocalCopyResult {
  failures: number;
}

/** 会话设置跟随主机 (§9.5): the source host's own session settings; returns how many steps failed. */
function copyHostSessionOverrides(context: common.Context, owner: string, protocol: string, sourceId: string,
  targetId: string): number {
  // Any other host (SSH) has no session settings of its own.
  if (!isHostSessionProtocol(protocol)) { return 0; }
  const layer: HostSessionProtocol = protocol as HostSessionProtocol;
  try {
    const copied: HostSessionBulkResult =
      hostSessionOverrides(context).copyHost(layer, sourceId, targetId, owner);
    return copied.failures;
  } catch (_e) {
    return 1;
  }
}

function vncIdForms(id: string): string[] {
  const bare: string = id.startsWith('vnc:') ? id.substring(4) : id;
  return [bare, 'vnc:' + bare];
}

/** remotehosts copies (RDP, SSH, RustDesk). */
export async function copyRemoteHostLocalSettings(context: common.Context, owner: string, protocol: string,
  sourceId: string, targetId: string, isCurrent: () => boolean): Promise<HostDuplicateLocalCopyResult> {
  const result: HostDuplicateLocalCopyResult = { failures: 0 };
  const fail = (what: string): void => {
    result.failures++;
    hilog.warn(DOMAIN, TAG, 'local setting not copied: %{public}s', what);
  };
  try {
    if (!new RemoteHostKeyboardBindingStore().copyHost(context, owner, sourceId, targetId, protocol)) {
      fail('keyboard');
    }
  } catch (_e) { fail('keyboard'); }
  if (copyHostSessionOverrides(context, owner, protocol, sourceId, targetId) > 0) { fail('host_session'); }
  if (protocol === 'rdp' || protocol === 'rustdesk') {
    try {
      if (!copyRemoteDisplayProfilesForHost(context, owner, sourceId, targetId)) { fail('display'); }
    } catch (_e) { fail('display'); }
  }
  if (protocol !== 'ssh') { return result; }
  try {
    const locale: string = SshSettingsService.getInstance().getSshSessionLocale(sourceId);
    if (locale !== '') { SshSettingsService.getInstance().saveSshSessionLocale(locale, targetId); }
  } catch (_e) { fail('ssh_locale'); }
  try {
    if (!copySshTerminalProfileHostAssignment(context, sourceId, targetId)) { fail('ssh_terminal_profile'); }
  } catch (_e) { fail('ssh_terminal_profile'); }
  try {
    const forwarding: SshForwardingProfileStore = new SshForwardingProfileStore();
    if (!forwarding.init(context)) {
      fail('ssh_forwarding');
    } else {
      const profiles: SshForwardingProfile[] = forwarding.load(sourceId);
      for (let i = 0; i < profiles.length; i++) {
        if (!await forwarding.upsert(targetId, profiles[i], isCurrent)) { fail('ssh_forwarding'); break; }
      }
    }
  } catch (_e) { fail('ssh_forwarding'); }
  return result;
}

/** Standard VNC copies: keyboard layout, under both id forms the session may use. */
export function copyVncHostLocalSettings(context: common.Context, owner: string, sourceId: string,
  targetId: string): HostDuplicateLocalCopyResult {
  const result: HostDuplicateLocalCopyResult = { failures: 0 };
  const sources: string[] = vncIdForms(sourceId);
  const targets: string[] = vncIdForms(targetId);
  const keyboard: RemoteHostKeyboardBindingStore = new RemoteHostKeyboardBindingStore();
  for (let i = 0; i < sources.length; i++) {
    try {
      if (!keyboard.copyHost(context, owner, sources[i], targets[i], 'vnc')) { result.failures++; }
    } catch (_e) { result.failures++; }
  }
  // Host session overrides of both id forms in one pass (the store knows the VNC aliases).
  result.failures += copyHostSessionOverrides(context, owner, 'vnc', sourceId, targetId);
  if (result.failures > 0) { hilog.warn(DOMAIN, TAG, 'vnc local settings not copied: %{public}d', result.failures); }
  return result;
}
