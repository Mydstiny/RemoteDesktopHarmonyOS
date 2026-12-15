'use strict';
// Restricted permissions (ACL) granted by a HarmonyOS signing profile (.p7b),
// plus active-product profile selection.
//
// A permission whose ACL the signing profile does not grant makes `hdc install`
// fail with 9568289 for the whole app. The build therefore declares such a
// permission only when the active product's signing profile lists it under
// acls.allowed-acls. The profile is a PKCS#7 envelope around plain JSON, so the
// JSON fields can be read directly from the bytes.
const fs = require('fs');

const INTERCEPT_INPUT_EVENT = 'ohos.permission.INTERCEPT_INPUT_EVENT';

// reason + usedScene attached whenever the build declares these permissions.
// AppGallery Connect requires an in-package reason for every restricted (ACL)
// permission it lists on the Profile page ("请在包体中声明权限使用理由").
const PERMISSION_DECLARATIONS = {
  [INTERCEPT_INPUT_EVENT]: {
    reason: '$string:intercept_input_event_reason',
    usedScene: { abilities: ['EntryAbility', 'RemoteSessionAbility'], when: 'inuse' }
  }
};

function permissionDeclaration(name) {
  const extra = PERMISSION_DECLARATIONS[name];
  if (!extra) { return { name }; }
  return {
    name,
    reason: extra.reason,
    usedScene: { abilities: extra.usedScene.abilities.slice(), when: extra.usedScene.when }
  };
}

function allowedAclsFromProfileText(text) {
  const match = /"allowed-acls"\s*:\s*\[([^\]]*)\]/.exec(text);
  if (!match) { return []; }
  return Array.from(match[1].matchAll(/"([^"]+)"/g), (item) => item[1]);
}

function readAllowedAcls(profilePath) {
  return allowedAclsFromProfileText(fs.readFileSync(profilePath).toString('latin1'));
}

/**
 * Selects only the signing profile(s) belonging to the active build product.
 * Falls back to all configured products only when activeProductName is omitted
 * or matches no product. Prevents a Release product missing an ACL from blocking
 * a Debug product whose profile grants it (backend plan §4.5).
 */
function selectActiveProfilePaths(products, signingConfigs, activeProductName) {
  const safeProducts = Array.isArray(products) ? products : [];
  const safeConfigs = Array.isArray(signingConfigs) ? signingConfigs : [];
  let targetProducts = safeProducts;
  if (typeof activeProductName === 'string' && activeProductName.length > 0) {
    const matched = safeProducts.filter((product) => product && product.name === activeProductName);
    if (matched.length > 0) {
      targetProducts = matched;
    }
  }
  return targetProducts
    .map((product) => safeConfigs
      .find((config) => config && config.name === product.signingConfig)?.material?.profile)
    .filter((profilePath) => typeof profilePath === 'string' && profilePath.length > 0);
}

/** True only when every given profile grants the ACL; unreadable profiles fail closed. */
function profilesAllowAcl(profilePaths, permission) {
  if (profilePaths.length === 0) { return false; }
  return profilePaths.every((profilePath) => {
    try {
      return readAllowedAcls(profilePath).includes(permission);
    } catch (_error) {
      return false;
    }
  });
}

/** Explicit override for unsigned builds or ACL testing: "1" declares, "0" omits. */
function aclOverride(env, name) {
  const value = env[name];
  if (value === '1') { return true; }
  if (value === '0') { return false; }
  return undefined;
}

module.exports = {
  INTERCEPT_INPUT_EVENT,
  PERMISSION_DECLARATIONS,
  aclOverride,
  allowedAclsFromProfileText,
  permissionDeclaration,
  profilesAllowAcl,
  readAllowedAcls,
  selectActiveProfilePaths
};

if (require.main === module) {
  const assert = require('assert');
  if (process.argv.includes('--self-test')) {
    const granted = 'xx{"acls":{"allowed-acls":["ohos.permission.READ_PASTEBOARD","' +
      INTERCEPT_INPUT_EVENT + '"]},"apl":"normal"}yy';
    const notGranted = '{"acls":{"allowed-acls":["ohos.permission.READ_PASTEBOARD"]}}';
    assert.deepStrictEqual(allowedAclsFromProfileText(granted),
      ['ohos.permission.READ_PASTEBOARD', INTERCEPT_INPUT_EVENT]);
    assert.deepStrictEqual(allowedAclsFromProfileText('{"acls":{"allowed-acls":[]}}'), []);
    assert.deepStrictEqual(allowedAclsFromProfileText('no profile json'), []);
    assert.strictEqual(allowedAclsFromProfileText(notGranted).includes(INTERCEPT_INPUT_EVENT), false);
    assert.strictEqual(profilesAllowAcl([], INTERCEPT_INPUT_EVENT), false);
    assert.strictEqual(profilesAllowAcl(['/nonexistent.p7b'], INTERCEPT_INPUT_EVENT), false);
    assert.strictEqual(aclOverride({ X: '1' }, 'X'), true);
    assert.strictEqual(aclOverride({ X: '0' }, 'X'), false);
    assert.strictEqual(aclOverride({}, 'X'), undefined);

    const mockProducts = [
      { name: 'default', signingConfig: 'debugSign' },
      { name: 'release', signingConfig: 'releaseSign' }
    ];
    const mockConfigs = [
      { name: 'debugSign', material: { profile: '/tmp/debug.p7b' } },
      { name: 'releaseSign', material: { profile: '/tmp/release.p7b' } }
    ];
    assert.deepStrictEqual(selectActiveProfilePaths(mockProducts, mockConfigs, 'default'), ['/tmp/debug.p7b']);
    assert.deepStrictEqual(selectActiveProfilePaths(mockProducts, mockConfigs, 'release'), ['/tmp/release.p7b']);
    assert.deepStrictEqual(selectActiveProfilePaths(mockProducts, mockConfigs, ''), ['/tmp/debug.p7b', '/tmp/release.p7b']);
    console.log('signing profile ACL: 12 checks passed');
  }
  for (const profilePath of process.argv.slice(2).filter((arg) => !arg.startsWith('--'))) {
    console.log(profilePath + ': ' + JSON.stringify(readAllowedAcls(profilePath)));
  }
}
