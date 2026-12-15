import {
  abilityAccessCtrl,
  common,
  Permissions
} from '@kit.AbilityKit';
import { distributedAccount } from '@kit.BasicServicesKit';
import {
  PlatformCloudIdentityProof,
  platformCloudIdentityProofFromApi23,
  unavailablePlatformCloudIdentityProof
} from './PlatformCloudIdentityPolicy';

const DISTRIBUTED_DATA_PERMISSION: Permissions =
  'ohos.permission.DISTRIBUTED_DATASYNC' as Permissions;

/**
 * Reads an identity from the platform account service independently from
 * Account Kit. Failure to obtain a logged-in distributed account or a stable
 * platform id always fails closed.
 *
 * This service is deliberately read-only. It must never raise a permission
 * dialog: cloud sync is enabled by default and is bound to the verified
 * Account Kit identity, so a login, silent login or foreground resume has no
 * user action that corresponds to the distributed-data permission. That
 * permission is requested only by the explicit cross-device continuation and
 * sharing entries when the user turns them on.
 *
 * When the optional permission was granted, the stronger platform proof is
 * still returned and upgrades the cloud binding; otherwise the caller keeps
 * the verified Account Kit binding and must not ask again.
 */
export class PlatformCloudIdentityService {
  private static instance: PlatformCloudIdentityService;

  static getInstance(): PlatformCloudIdentityService {
    if (!PlatformCloudIdentityService.instance) {
      PlatformCloudIdentityService.instance =
        new PlatformCloudIdentityService();
    }
    return PlatformCloudIdentityService.instance;
  }

  async proveCurrentCloudAccount(
    context: common.Context,
    accountKitUnionId: string
  ): Promise<PlatformCloudIdentityProof> {
    const uiContext: common.UIAbilityContext =
      context as common.UIAbilityContext;
    try {
      const manager: abilityAccessCtrl.AtManager =
        abilityAccessCtrl.createAtManager();
      const tokenId: number =
        uiContext.applicationInfo.accessTokenId;
      if (!tokenId) {
        return unavailablePlatformCloudIdentityProof(
          'identity_unavailable');
      }
      const current: abilityAccessCtrl.GrantStatus =
        manager.checkAccessTokenSync(
          tokenId, DISTRIBUTED_DATA_PERMISSION);
      if (current !==
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        // No dialog here: the caller falls back to the verified Account Kit
        // binding instead of turning an automatic cloud sync into a
        // just-in-time permission request.
        return unavailablePlatformCloudIdentityProof(
          'permission_not_requested');
      }
      const info: distributedAccount.DistributedInfo =
        await distributedAccount.getDistributedAccountAbility()
          .getOsAccountDistributedInfo();
      if (!info.id || info.id.trim() === '') {
        return unavailablePlatformCloudIdentityProof(
          'identity_unavailable');
      }
      return platformCloudIdentityProofFromApi23(
        info.id,
        info.status ===
          distributedAccount.DistributedAccountStatus.LOGGED_IN);
    } catch (_error) {
      return unavailablePlatformCloudIdentityProof(
        'platform_error');
    }
  }
}
