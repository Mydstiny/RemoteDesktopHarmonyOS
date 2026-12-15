import * as path from 'path';
import { getNode, hvigor } from '@ohos/hvigor';
import { hapTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';

// eslint-disable-next-line @typescript-eslint/no-var-requires
const signingAcl = require('../scripts/signing_profile_acl.cjs');

interface SigningConfigLike {
  name?: string;
  material?: { profile?: string };
}

interface ProductLike {
  name?: string;
  signingConfig?: string;
}

interface PermissionLike {
  name: string;
  reason?: string;
  usedScene?: { abilities?: string[]; when?: string };
}

interface CurrentProductLike {
  getProductName?: () => string;
}

interface AppContextExt extends OhosAppContext {
  getCurrentProduct?: () => CurrentProductLike | undefined;
  getBuildMode?: () => string | undefined;
}

// Restricted permissions (ACL): inspect ONLY the active product's signing profile (not every
// product), so a Release product without an ACL does not strip ACL permissions from Debug builds.
getNode(__filename).afterNodeEvaluate((node) => {
  const hapContext = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext;
  const appContext = hvigor.getRootNode().getContext(OhosPluginId.OHOS_APP_PLUGIN) as AppContextExt;
  const appProfile = appContext.getBuildProfileOpt();
  const signingConfigs: SigningConfigLike[] = (appProfile.app.signingConfigs ?? []) as SigningConfigLike[];
  const products: ProductLike[] = (appProfile.app.products ?? []) as ProductLike[];

  const activeProductName: string = appContext.getCurrentProduct?.()?.getProductName?.() ?? '';
  const buildMode: string = (appContext.getBuildMode?.() ?? 'debug').toLowerCase();
  const isRelease: boolean = buildMode === 'release';

  const profilePaths: string[] = signingAcl.selectActiveProfilePaths(
    products, signingConfigs, activeProductName);

  const interceptOverride: boolean | undefined = signingAcl.aclOverride(
    process.env, 'RD_INTERCEPT_INPUT_EVENT_ACL');
  const declareIntercept: boolean = interceptOverride ??
    signingAcl.profilesAllowAcl(profilePaths, signingAcl.INTERCEPT_INPUT_EVENT);

  const moduleJson = hapContext.getModuleJsonOpt();
  if (!isRelease) {
    // The debug profile is a checked derivative of main_pages. Keeping it outside
    // build/ makes clean, parallel Debug/Release builds independent of each other.
    const resDir = path.join(hapContext.getModulePath(), 'src/debug-preview/resources');
    const profile = hapContext.getBuildProfileOpt();
    for (const target of profile.targets ?? []) {
      const existing = target.resource?.directories;
      const directories = existing?.length ? existing : ['./src/main/resources'];
      target.resource = { ...target.resource, directories: [...new Set([...directories, resDir])] };
    }
    hapContext.setBuildProfileOpt(profile);
    moduleJson.module.pages = '$profile:debug_main_pages';
  }
  const permissions: PermissionLike[] = (moduleJson.module.requestPermissions ?? []) as PermissionLike[];
  const managedNames = new Set<string>([signingAcl.INTERCEPT_INPUT_EVENT]);

  const kept: PermissionLike[] = permissions.filter((permission: PermissionLike): boolean =>
    !managedNames.has(permission.name));

  if (declareIntercept) {
    kept.push(signingAcl.permissionDeclaration(signingAcl.INTERCEPT_INPUT_EVENT) as PermissionLike);
  }

  moduleJson.module.requestPermissions = kept;
  hapContext.setModuleJsonOpt(moduleJson);
  console.log('[RD] product=' + (activeProductName || 'default') + ' mode=' + buildMode +
    ' INTERCEPT_INPUT_EVENT=' + (declareIntercept ? 'declared' : 'omitted'));
});

export default {
  system: hapTasks, /* Built-in plugin of Hvigor. It cannot be modified. */
  plugins: []       /* Custom plugin to extend the functionality of Hvigor. */
}
