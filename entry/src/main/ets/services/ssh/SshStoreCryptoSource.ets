import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';

/** A write witness covers the exact bytes persisted in the owner slot. */
export function sshStoreCryptoSourceHash(stored: string): string {
  const digest = cryptoFramework.createMd('SHA256');
  digest.updateSync({ data: new util.TextEncoder().encodeInto(stored) });
  return Array.from(digest.digestSync().data)
    .map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
}
