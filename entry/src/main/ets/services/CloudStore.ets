import { rdpHostSessionNumber } from './hostsession/RdpHostSessionLookup';
import { RDP_HS_AUTH_IDENTITY } from './hostsession/HostSessionSettingCatalog';
import { endpointTransportHost, parseEndpointFields } from './EndpointAddressPolicy';
import { acknowledgeSshLogDeletion, readSshLogDeletions, SshLogDeletionReceipt, writeSshLogDeletion } from './HostDeletionReceipt';
import {
  parseSshStoreCryptoReceipt, sameSshStoreCryptoOrigin, SshStoreCryptoMode, SshStoreCryptoOrigin,
  SshStoreCryptoReceipt, SshStoreCryptoRecovery, SshStoreCryptoSettlement, sshStoreCryptoReceiptKey,
  sshStoreCryptoReceiptPhase
} from './ssh/SshStoreCryptoReceipt';
import {
  acquireSshStoreCryptoSharedGate, parseSshStoreContractPublication, publishSshStoreEffectiveContract,
  readSshStoreCryptoSharedGate, readSshStoreEffectiveContracts, releaseSshStoreCryptoSharedGate,
  SSH_STORE_PLAIN_CONTRACT, sshStoreContractWriteUncertain, SshStoreContractPublication, SshStoreCryptoAccess,
  SshStoreContractTarget, SshStoreEffectiveContract, SshStoreEffectiveContracts
} from './ssh/SshStoreCryptoSharedGate';
import { setSshStoreRecoveryPending } from './ssh/SshStoreCryptoFence';
import { sshStoreCryptoSourceHash } from './ssh/SshStoreCryptoSource';
/**
 * CloudStore.ets — 端云分布式数据库封装
 *
 * 基于 @kit.ArkData relationalStore + setDistributedTables,
 * 登录同一华为账号的设备数据自动同步, 无需自建服务器。
 *
 * 表结构 (名称不含下划线, AGC 限制):
 *   remotehosts  — 远程主机 (RDP/RustDesk/SSH)
 *   sshkeys      — SSH 密钥
 *   totpentries  — 2FA TOTP 条目
 */
import {
  CANONICAL_RESTORE_PENDING_KEY,
  CanonicalHandoffArchive,
  STORE_IDENTITY_KEY,
  STORE_OWNER_SCOPE_KEY,
  STORE_PLATFORM_IDENTITY_KEY
} from './CanonicalHandoffArchive';
import { CanonicalHandoffSnapshot } from './CanonicalHandoffSnapshot';
import { PortableSecretOpener, PortableSecretTranscodeTally } from './BackupManifestV3';
import { VncTrustResetEpochRead, decodeVncTrustResetEpoch } from './VncRecordPolicy';
import { util } from '@kit.ArkTS';
import { relationalStore, preferences } from '@kit.ArkData';
import { RdbScopeSession, ScopedRdbRead } from './RdbScopeSession';
import { RdbScopeSchema } from './RdbScopeSchema';
import { cryptoUnlockAttemptPersistence } from './CryptoUnlockAttemptPreferences';
import { fileIo } from '@kit.CoreFileKit';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  RemoteHost,
  RemoteHostJSON,
  DisplayConfig,
  DisplayConfigJSON,
  normalizeMeshLinkKind,
  normalizeMeshRoutePreference,
  sanitizeHmlinkAddressesJson,
  normalizeRdpAuthMode,
  normalizeRdpCredentialStorageMode,
  normalizeRdpCredentialParts,
  normalizeRdpNtlmHash,
  normalizeRdpRestrictedAdminSecretSource,
  RdpAuthMode,
  RdpRestrictedAdminSecretSource
} from '../model/RemoteHost';
import {
  DYNAMIC_LAN_HOST_EXTENSION_TABLE,
  lanHostLocalOnlyStorageIsValid,
  lanLocalExtensionMayEnterPortableBackup,
  lanLocalExtensionSurvivesRestore,
  lanRestrictedAdminSecretOwnedByScope,
  lanHostUsesDynamicAddressStorage,
  lanHostUsesLocalOnlyStorage,
  remoteHostEndpointIsDevicePrivateForTransfer,
  normalizeLanDiscoveryIdentity
} from './LanHostAddressPolicy';
import {
  RustDeskRelayConfig,
  RustDeskRelayCloudJSON,
  RustDeskRelayJSON
} from '../model/RustDeskRelayConfig';
import { RustDeskAccount, RustDeskAccountJSON } from '../model/RustDeskAccount';
import { RdpCredential } from '../model/RdpCredential';
import { SshKey, SshKeyType } from '../model/SshKey';
import { TotpEntry, TotpAlgorithm } from '../model/TotpEntry';
import { VncRecord, VncRecordType } from '../model/VncRecord';
import {
  MOONLIGHT_APP_CACHE_TABLE,
  MOONLIGHT_CLOUD_TABLE,
  MOONLIGHT_LOCAL_RECORD_COLUMNS,
  MOONLIGHT_LOCAL_TABLE,
  MOONLIGHT_RECORD_COLUMNS,
  MoonlightRecord,
  moonlightLocalOnlyFlagIsValid,
  moonlightRecordFromCloudRow,
  moonlightRecordToCloudRow
} from '../model/MoonlightRecord';
import {
  MoonlightAppCacheEntry,
  moonlightAppCacheEntryIsValid
} from '../model/MoonlightAppCache';
import { MoonlightAppCachePort } from './MoonlightAppCacheService';
import {
  MoonlightRepositoryCommit,
  MoonlightRepositoryPort
} from './MoonlightRepository';
import { DataCrypto, CryptoCloudStore } from './DataCrypto';
import { hashForLog, safeError } from '../utils/SafeLogger';
import {
  CloudDistributedRegistrationPlan,
  cloudDistributedRegistrationPlan,
  cloudRollbackRequiresOptionalQuarantine,
  cloudRollbackRestoreTableNames,
  cloudSnapshotTableNames,
  CloudSyncDirection
} from './CloudSyncPolicy';
import { CloudSyncCoordinator, CloudSyncCoordinatorHooks, CloudSyncOperationResult } from './CloudSyncCoordinator';
import { CloudSyncExecutor, CloudSyncTableTransfer } from './CloudSyncExecutor';
import {
  CloudSyncTerminalReceipts, EmptySnapshotReceipt, EmptySnapshotTerminalOutcome, EMPTY_SNAPSHOT_RECEIPT_PREFIX
} from './CloudSyncTerminalReceipts';
import {
  CloudSyncCallbackIdentity,
  cloudDataChangeShouldRequestPull,
  CloudNetworkStrategyResetResult,
  cloudLocalMutationAllowed,
  cloudSyncProgressFailureMessage,
  cloudSyncCallbackIdentityMatches,
  CloudSyncFailureKind,
  CloudSyncSource,
  classifyCloudSyncFailure,
  cloudSyncBlockedByLocalRestore,
  mergeMutationRevisionMaps,
  mutationRevisionsAfterAcknowledgement,
  shouldRejectAutomaticEmptyCloudSnapshot,
  shouldProtectMoonlightBeforeEmptyCloudMaterialization
} from './CloudSyncCoordinatorPolicy';
import {
  CloudStartupFinalizationResult,
  finalizeCloudStartupDownload
} from './CloudStartupFinalizationPolicy';
import { CloudSyncSelectionStore } from './CloudSyncSelectionStore';
import {
  cloudSelectionAfterLocalCryptoTransition,
  cloudDownloadValidationMode,
  cloudDownloadDowngradesSecrets,
  cloudTableRequiresConfiguredCrypto,
  cloudRowsFailOnlyOnPlaintextSecrets,
  cloudTableDependsOnCryptoParams,
  cloudTableRowsAreDownloadCompatible,
  cloudTableRowsAreUploadSafe,
  moonlightPhysicalMutationShouldRemainPending,
  moonlightPhysicalCloudRowsAreUploadSafe,
  vncSelectionAfterLocalCryptoTransition
} from './CloudSensitiveTransferPolicy';
import {
  cloudServiceGuidanceRequiredForMessage,
  rdbInsertSucceeded,
  rdbSingleRowAffected
} from './CloudStoreMutationPolicy';
import {
  cloudUserSettingIsRuntimePreference,
  cloudUserSettingIsSyncable,
  CloudUserSettingValue
} from './CloudSyncSettingsPolicy';
import {
  DeviceLocalImportPreparation,
  DeviceLocalImportSource,
  deviceLocalImportBlockedByEncryption,
  deviceLocalImportLocalTableNames,
  deviceLocalImportPlan,
  DeviceLocalImportPlanResult,
  deviceLocalImportTableNames,
  deviceLocalImportTotal,
  LocalBackupDocument,
  localBackupColumnsForTable,
  localBackupLocalExtensionColumns,
  localBackupLocalTableColumns,
  localBackupLocalTableNames,
  localBackupSha256,
  PortableBackupRestorePlan,
  PortableRestoreCryptoPlan,
  adaptLocalBackupDocumentForRestore,
  openDeviceLocalImportSecrets,
  planForTargetCryptoContract,
  portableRestoreCryptoDecision,
  validateCloudDownloadRollbackSnapshot,
  validateLocalBackupSnapshot
} from './LocalBackupPolicy';
import {
  PortableBackupSnapshot,
  PortableBackupStore,
  PortableExtensionPreRead,
  PortablePrimaryRestoreMergeResult,
  PORTABLE_RESTORE_CORRUPT_PAYLOAD,
  PORTABLE_RESTORE_SEAL_FAILED
} from './PortableBackupStore';
import { LocalBackupRestoreReceipt, localBackupRestoreReceiptPrefix } from './LocalBackupRestoreReceipt';
import {
  cryptoResetExtensionPayload,
  cryptoResetJournalTables,
  cryptoResetRelayAccountsJson,
  cryptoResetSecretColumns,
  cryptoResetSecretTables,
  cryptoResetUploadBlockTables
} from './CryptoResetDataPolicy';
import {
  BackupCryptoContract,
  backupCryptoContractFromRows,
  backupResetEpochFromRows,
  BackupCryptoRestoreDecision,
  backupCryptoContract
} from './BackupCryptoContractPolicy';
import {
  DataMutationCode,
  DataMutationResult,
  DataMutationStage
} from './DataMutationResult';
import { recordDiagnosticEvent } from './DiagnosticCaptureRuntime';
import {
  CRYPTO_REASON_CONTRACT_CONFLICT,
  cryptoFailureReason,
  recordCryptoLifecycle
} from './CryptoDiagnosticEvents';
import { canonicalHostPassword } from './SensitiveDataMigrationPolicy';
import { rustDeskRelayKeyForStorage, rustDeskRelayKeyFromStorage } from './RustDeskRelayKeyPolicy';
import {
  RustDeskRelayCloudSyncOutcome,
  RustDeskRelayCloudSyncState,
  rustDeskRelayIdFingerprint,
} from './RustDeskRelaySavePolicy';
import { HostsSnapshotLoadResult, RemoteHostRepo } from './RemoteHostRepo';
import { KeyVaultRepo, SshKeysSnapshotLoadResult, TotpSnapshotLoadResult } from './KeyVaultRepo';
import { ExtensionRepo } from './ExtensionRepo';
import {
  commitRustDeskRelayPersistence,
  RustDeskRelayPersistenceGate,
  RustDeskRelayPersistencePort,
  rustDeskRelayPersistenceGateResult,
  verifyRustDeskRelayPersistence
} from './RustDeskRelayPersistencePolicy';
import {
  normalizeRustDeskControlPlaneProfile,
  rustDeskControlPlaneProfileMetadataKey,
  RUSTDESK_CONTROL_PLANE_PROFILE_METADATA_PREFIX
} from './RustDeskControlPlanePolicy';
import {
  sensitiveWriteRequiresUnlock,
  SecretFieldState,
  shouldRedactLockedCiphertext
} from './SensitiveDataStatePolicy';
import {
  SSH_LEGACY_FONT_SIZE_KEY,
  SSH_LEGACY_FOREGROUND_COLOR_KEY,
  SSH_LEGACY_LINE_SPACING_KEY,
  SSH_SETTINGS_SCHEMA_VERSION,
  SSH_SETTINGS_SCHEMA_VERSION_KEY,
  SSH_TERMINAL_FONT_SIZE_KEY,
  SSH_TERMINAL_FOREGROUND_COLOR_KEY,
  SSH_TERMINAL_LINE_SPACING_KEY,
  SshTerminalAppearance,
  hasSshTerminalAppearanceCloudSettings,
  isSshTerminalAppearanceKey,
  resolveSshTerminalAppearance,
  resolveSshTerminalAppearanceFromCloudSettings
} from './SshSettingsPolicy';
import {
  cloudTableColumns,
  encodeUserSettingsPayload,
  decodeUserSettingsPayload,
  normalizeMoonlightCloudRowExact,
  projectRemoteHostCloudExtension,
  encodeRemoteHostDisplayPayload,
  decodeRemoteHostDisplayPayload,
  RemoteHostDisplayPayload
} from './CloudTableAdapter';
import { remoteHostDisplayConfigWithForwardFields } from './RemoteHostFieldRegistry';
import {
  extractLegacyRemoteHostDeviceTrust,
  mergeRemoteHostDeviceTrust,
  mergeRestoredRemoteHostDeviceTrust,
  projectRemoteHostDeviceTrust,
  remoteHostDeviceTrustIsMeaningful
} from './RemoteHostDeviceTrustPolicy';
import {
  applyRemoteHostLocalPersonalization,
  RemoteHostLegacyPersonalization,
  remoteHostLocalPersonalizationValues
} from './HostLocalPersonalizationPolicy';
import { hasExplicitRustDeskPhoneChoice, restoreLocalRustDeskPhoneChoice } from './RustDeskExplicitPhonePolicy';
import {
  decodeRustDeskPeerTwoFactorLegacyBackupRows,
  decodeRustDeskPeerTwoFactorLegacyDisplayConfig,
  RustDeskPeerTwoFactorLegacyCandidate
} from './RustDeskPeerTwoFactorLegacyMigration';
import {
  VNC_CLOUD_TABLE,
  VNC_LOCAL_TABLE,
  VNC_RECORD_COLUMNS,
  vncRecordFromCloudRow,
  vncRecordIdentity,
  vncRecordIsValid,
  vncRecordContainsDevicePrivateEndpoint,
  vncRecordWins,
  vncPayloadHashSha256,
  vncCanonicalJson,
  vncPayloadObject,
  VNC_AAD_VERSION,
  VNC_CRYPTO_VERSION,
  VNC_KEY_VERSION,
  VNC_LEGACY_AAD_VERSION,
  VNC_LEGACY_CRYPTO_VERSION,
  VNC_LEGACY_KEY_VERSION,
  VNC_LEGACY_SECRET_ENVELOPE_VERSION,
  VNC_SECRET_ENVELOPE_VERSION,
  VNC_PLAIN_SECRET_ENVELOPE_VERSION,
  vncRecordHasActiveEncryptedCiphertext
} from './VncRecordPolicy';
import { VncCloudSyncSelectionStore } from './VncCloudSyncSelectionStore';
import {
  vncPrivateOwnerKeys,
  vncRecordFromIndexedResult,
  vncRecordIsBoundToPrivateOwner,
  vncRecordReadResetEpoch,
  vncResultColumnIndexes,
  VncRepo
} from './VncRepo';
import { VncCloudSyncService } from './VncCloudSyncService';
import { decodePlainVncSecret, encodePlainVncSecret, vncSecretStorageModeFromPayload } from './VncSecretStoragePolicy';
import {
  CloudAccountBinding,
  CLOUD_LIFECYCLE_BLOCKED_REASON,
  cloudAccountBindingIsValid,
  cloudDistributedRegistrationAllowed,
  cloudRegistrationRetryAllowed,
  cloudRegistrationRetrySucceeded,
  cloudRuntimeRegistrationAdmissionAllowed,
  cloudTransferAllowed,
  legacyRelayMigrationCloudAdmissionAllowed,
  localMutationCommitAllowed,
  moonlightCloudSchemaProvisioned,
  optionalCloudTableRegistrationAllowed,
  remoteCryptoLifecycleMutationAllowed,
  unboundCloudAccountBinding
} from './CloudLifecycleSafetyPolicy';
import {
  AccountSessionLease,
  AccountScopeToken,
  ACCOUNT_CLOUD_STORE_IDENTITY,
  accountScopeIdentityVerification,
  accountScopeRebindSucceeded,
  accountSessionLeaseEquals,
  accountStoreIdentity,
  cloudAccountBindingForScope,
  cloneAccountSessionLease,
  cryptoParamCloudRecordId,
  DEVICE_LOCAL_OWNER_SCOPE_ID,
  deviceLocalScopeToken,
  legacyScopedCryptoParamRecordId,
  ownerRecordWriteAllowed,
  verifyAccountScopeCloudBinding
} from './AccountScopePolicy';
import {
  PlatformCloudIdentityProof,
  unavailablePlatformCloudIdentityProof
} from './PlatformCloudIdentityPolicy';
import {
  CloudDownloadTransactionEnvelope,
  CloudDownloadTransactionOperation,
  cloudDownloadTransactionEnvelope,
  parseCloudDownloadTransactionEnvelope
} from './CloudDownloadTransactionPolicy';
import {
  CLOUD_DOWNLOAD_TRANSACTION_KEY,
  CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
  VNC_SELECTION_REENABLE_TRANSACTION_KEY,
  CloudDownloadTransactionPayload,
  CloudStoreVncAuthoritativeCompletionPort,
  CloudStoreVncSelectionFinalizationPort,
  VncAuthoritativeCompletionWiringResult,
  VncSelectionCheckpointIdentity,
  VncSelectionFinalizationWiringResult,
  VncSelectionReenableCheckpoint,
  VncSelectionReenableCheckpointRead,
  VncSelectionReenableTransactionPayload,
  completeVncAuthoritativeCloudFirst as
    completeVncAuthoritativeCloudFirstWiring,
  finalizeVncSelectionReenable,
  readVncSelectionReenableCheckpointState
} from './CloudStoreVncLifecycleWiring';
import {
  CloudStoreStartupRecoveryIo,
  CloudStoreStartupRecoveryRunner
} from './CloudStoreStartupRecoveryRunner';
import {
  CloudMetadataReadResult,
  cloudMetadataAbsentProven,
  cloudMetadataBoundaryReadable,
  cloudMetadataCheckpointBlocks,
  readCloudMetadataState
} from './CloudMetadataSafetyPolicy';
import {
  CLOUD_BOOTSTRAP_COMPLETED_KEY,
  CLOUD_SYNC_DURABLE_STATE_KEY,
  RESTORED_NOT_UPLOADED_KEY,
  RESTORED_NOT_UPLOADED_TABLE_PREFIX,
  CloudRestoreResolutionResult,
  completeCloudRestoreResolution,
  pendingRestoreResolutionTables,
  writeFullRestoreQuarantineMarkers
} from './CloudStoreRestoreResolutionWiring';
import {
  CloudSelectionReenablePhase,
  cloudSelectionActionableBarrierTables,
  cloudSelectionBarrierAfterRollback,
  cloudSelectionBarriersAfterAuthoritativePull,
  cloudSelectionAfterLocalPromotion,
  cloudSelectionLocalPromotionAllowed,
  cloudSelectionNativeFirstAllowed,
  normalizeCloudSelectionReenablePhase,
  vncSelectionRecoveryBarrier,
  vncSettingsRollbackJournal,
  vncSettingsRollbackRows
} from './CloudSelectionReenablePolicy';
import { AppColorModeGate } from './AppColorModeGate';
import {
  CloudBootstrapRecordReconcileAction,
  cloudBootstrapMustRestoreWholeTable,
  cloudBootstrapRecordReconcileAction
} from './CloudBootstrapReconcilePolicy';
import {
  CloudSyncDurableState,
  cloudSyncExternalRecoveryRequired,
  cloudSyncExternalRecoverySettled,
  corruptedCloudSyncDurableState,
  recoverCloudSyncDurableState
} from './CloudSyncLifecyclePolicy';
import {
  MOONLIGHT_APP_CACHE_COLUMNS,
  MOONLIGHT_CACHE_INTEGER_COLUMNS,
  MOONLIGHT_RECORD_INTEGER_COLUMNS
} from './MoonlightStoragePolicy';
import { moonlightValidateRecord } from './MoonlightRecordPolicy';
import { resolveMoonlightRecordConflict } from './MoonlightRecordConflictPolicy';
import {
  RustDeskTunnelCryptoFacts,
  RustDeskTunnelSecretAccess,
  rustDeskTunnelSecretAccess
} from './rustdesktunnel/RustDeskTunnelSecretAccess';
import {
  LOCAL_SECRET_COUNT_UNKNOWN,
  LocalSavedPasswordCounts
} from './CryptoLocalSecretsNoticePolicy';
import {
  RUSTDESK_TERMINAL_PEERS_TABLE
} from './rustdeskterminal/RustDeskTerminalPinPolicy';
import {
  RustDeskTerminalPinRead,
  RustDeskTerminalPinRow,
  RustDeskTerminalPinStore,
  RustDeskTerminalPinWrite
} from './rustdeskterminal/RustDeskTerminalPinStore';
import { CloudStoreRustDeskTerminalPinPort } from './rustdeskterminal/CloudStoreRustDeskTerminalPinPort';
import {
  RUSTDESK_TUNNEL_HOSTS_TABLE,
  RUSTDESK_TUNNEL_SECRETS_TABLE,
  RustDeskTunnelHostRecord,
  RustDeskTunnelLastSecure
} from './rustdesktunnel/RustDeskTunnelHostPolicy';
import {
  RustDeskTunnelSecretField,
  RustDeskTunnelSecretLoad,
  RustDeskTunnelStoreResult,
  RustDeskTunnelTableStore
} from './rustdesktunnel/RustDeskTunnelTableStore';
import { CloudStoreRustDeskTunnelPort } from './rustdesktunnel/CloudStoreRustDeskTunnelPort';
import { isRustDeskTunnelHostId } from './rustdesktunnel/RustDeskTunnelRoutePolicy';
import {
  MOONLIGHT_RESTORE_QUARANTINE_KEY,
  MoonlightRestoreActivationState,
  moonlightCanonicalAliasTombstone,
  moonlightRestoreAliasFenceId,
  moonlightRestoreActivationState as
    resolveMoonlightRestoreActivationState,
  moonlightRestoreRuntimeAdmissionAllowed,
  moonlightRestoreTransferBlocked
} from './MoonlightBackupPolicy';
import { moonlightRecordFromStoredRow, MoonlightLocalReadSnapshot, MoonlightRepo } from './MoonlightRepo';
import { MoonlightRepositoryReadResult } from './MoonlightRepository';
import {
  MoonlightCloudLocalMutation,
  MoonlightCloudMaterializationResult,
  MoonlightCloudQuarantineMutation,
  MoonlightCloudSyncGateSnapshot,
  MoonlightCloudSyncService,
  MoonlightCloudSyncServicePort
} from './MoonlightCloudSyncService';
import {
  MOONLIGHT_CLOUD_SYNC_PREFERENCES_NAME,
  MoonlightCloudSyncSelectionStore,
  MoonlightCloudSyncSelectionStorePort,
  MoonlightSelectionStoreResult,
  moonlightCloudSyncSelectionPreferenceKey
} from './MoonlightCloudSyncSelectionStore';
import {
  MoonlightCloudSyncScope,
  isMoonlightRecordTypeSelected,
  moonlightForcedCloudSyncSelection,
  moonlightCloudSyncSelectionExpands,
  moonlightProjectionLocalOnlyAfterReconcile,
  normalizeMoonlightCloudSyncSelection
} from './MoonlightCloudSyncSelectionPolicy';
import { MoonlightDeletionCommandType } from './MoonlightDeletionPolicy';
import {
  MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY,
  MoonlightCloudDeletionCheckpoint,
  encodeMoonlightCloudDeletionCheckpoint,
  moonlightCloudDeletionTombstone,
  moonlightLocalDeletionTombstone,
  moonlightCloudDeletionCheckpointForLease,
  moonlightCloudDeletionCheckpointUploaded,
  moonlightCloudPromotionBlocked,
  moonlightPreservedLocalAfterCloudDelete,
  moonlightRecordTypeIsPublicCloudData,
  moonlightCloudSelectionMutationAllowed,
  newMoonlightCloudDeletionCheckpoint,
  parseMoonlightCloudDeletionCheckpoint,
  recoverMoonlightCloudDeletionCheckpoint
} from './MoonlightCloudDeletionPolicy';
import {
  MoonlightDeletionCommandPort,
  MoonlightDeletionSelectionPort,
  MoonlightDeletionSelectionSnapshot,
  MoonlightDeletionMutationRequest,
  MoonlightDeletionMutationResult
} from './MoonlightDeletionCommandService';
import {
  MOONLIGHT_AUX_DELETION_PREFIX,
  MoonlightAuxArtwork,
  MoonlightAuxDeletionEntry,
  MoonlightAuxDeletionReceipt,
  moonlightAuxArtworkStamp,
  parseMoonlightAuxDeletionReceipt
} from './MoonlightAuxDeletionReceipt';
import { notifyMoonlightHostDeleted } from './HostDeletionCascadeHooks';
import {
  CryptoCloudSelectionSnapshot, CryptoDisableRowsResult, CryptoLifecycleExecutor,
  PreparedCryptoContractReseal, VNC_RESET_EPOCH_KEY
} from './CryptoLifecycleExecutor';
import { cryptoEnvelopeNeedsMigrationToV3 } from './CryptoEnvelopePolicy';
import {
  applySyncConflictChoice,
  parseSyncConflicts,
  parseSyncMergeBase,
  serializeSyncConflicts,
  SyncConflictChoice,
  syncConflictKey,
  SyncMergeBase,
  syncMergeBaseFromRows,
  SyncMergeConflict,
  syncFieldDigest,
  SyncTableMerge,
  threeWayMergeTable
} from './SyncThreeWayMergePolicy';
import {
  cloudCryptoContractDecision,
  cryptoConflictHoldIsQuiet,
  cryptoContractParamsFromRows,
  CRYPTO_PREVIOUS_VERIFIER_KEY,
  CryptoContractRotationRelation,
  cryptoContractRotationRelation,
  CryptoPasswordRotation
} from './CryptoContractPolicy';
import {
  ACCOUNT_SCOPED_SOURCE_CHANGED_ERROR,
  COMPATIBILITY_MUTATION_METADATA_PREFIX,
  COMPATIBILITY_MUTATION_PREFERENCES_NAME,
  compatibilityMutationPreferenceKey,
  AccountScopedRecoveryBaselineCapture,
  LegacySharedStoreMigrationResult,
  LegacySharedStoreMigrator
} from './LegacySharedStoreMigrator';
import { parseLegacyRelayJson } from './LegacyRelayMigrationPolicy';
import {
  LegacyVncRowMigrationDecision,
  legacyVncRowMigrationDecision
} from './LegacySharedStoreMigrationPolicy';
import { AppCloneContext } from './AppCloneContext';
import {
  RdpConnectTimeRowSanitization,
  remoteHostMergeUsesConnectTimeRdpCredentials,
  remoteHostRowUsesConnectTimeRdpCredentials,
  sanitizeRemoteHostExtensionForRdpCredentialPolicy,
  sanitizeRemoteHostRowForRdpCredentialPolicy
} from './RdpSessionCredentialPolicy';

export function remoteHostPersistentPasswordAllowed(host: RemoteHost): boolean {
  return !(host.protocol === 'rdp' &&
    normalizeRdpAuthMode(host.rdpAuthMode) === 'password' &&
    normalizeRdpCredentialStorageMode(host.rdpCredentialStorageMode) ===
      'connect_time');
}

/** Reject a caller that attempts to smuggle process-only RDP credentials into storage. */
export function dynamicLanHostCredentialStateIsPersistable(host: RemoteHost): boolean {
  return remoteHostPersistentPasswordAllowed(host) ||
    (host.username === '' && host.password === '' &&
      !host.passwordConfigured && host.rdpCredentialId === '');
}

export interface DynamicLanHostCredentialPayloadSanitization {
  values: Record<string, string>;
  changed: boolean;
}

/**
 * Address-only discovery refreshes must not preserve an encrypted password
 * from an older saved-mode row after the host policy becomes connect_time.
 */
export function sanitizeDynamicLanHostCredentialPayload(
  host: RemoteHost,
  source: Record<string, string>
): DynamicLanHostCredentialPayloadSanitization {
  const values: Record<string, string> = {};
  const keys: string[] = Object.keys(source);
  for (let i: number = 0; i < keys.length; i++) {
    values[keys[i]] = source[keys[i]];
  }
  if (remoteHostPersistentPasswordAllowed(host)) {
    return { values, changed: false };
  }
  const changed: boolean = (values['password'] || '') !== '';
  values['password'] = '';
  return { values, changed };
}

const CLOUD_REGISTRATION_PLAN: CloudDistributedRegistrationPlan =
  cloudDistributedRegistrationPlan();
const TABLES: string[] = CLOUD_REGISTRATION_PLAN.optionalSuperset;
const CORE_CLOUD_TABLES: string[] = CLOUD_REGISTRATION_PLAN.baseline;
const RDP_RESTRICTED_ADMIN_SECRET_TABLE: string = 'rdprestrictedadminsecrets';
const DYNAMIC_LAN_HOST_AAD_TABLE: string = 'localextensions/dynamiclanhosts';
const DEVICE_LOCAL_HOST_SECRET_KEYS: string[] = [
  'password', 'sshkeydata', 'sshkeypassphrase',
  'sshproxypassword', 'sshproxykeypassphrase'
];
const LOCAL_METADATA_TABLE: string = 'localmetadata';
const VNC_HOST_LOCAL_PERSONALIZATION_PREFIX: string =
  'vnc_host_local_personalization_v1:';
const MOONLIGHT_HOST_MESH_LINK_PREFIX: string =
  'moonlight_host_mesh_link_v1:';
const LOCAL_MUTATION_JOURNAL_TABLE: string = 'localmutationjournal';
const MIGRATION_QUARANTINE_TABLE: string = 'migrationquarantine';
const CANONICAL_SECRET_STORAGE_VERSION_KEY: string = 'canonical_secret_storage_version';
const CANONICAL_SECRET_STORAGE_VERSION: string = '3';
const DEVICE_LOCAL_HOST_TRUST_MIGRATION_KEY: string =
  'device_local_host_trust_migrated_v1';
const LEGACY_RELAY_JSON_MIGRATION_KEY: string =
  'legacy_relay_json_migrated_v1';
const LEGACY_RELAY_JSON_MIGRATION_ID: string =
  'legacy-relay-cryptoparams-v1';
const LEGACY_VNC_MIGRATION_ID: string =
  'legacy-vnc-table-v1';
const STORE_SCHEMA_REVISION_KEY: string = 'store_schema_revision';
// Compatibility only: this table is never registered again. Existing rows are
// copied into the device-local VNC overlay before the new `vncrecord` table is
// registered, so a table-name correction cannot erase an installed user's data
// or silently publish it to the replacement cloud table.
const LEGACY_VNC_CLOUD_TABLE: string = 'vncrecords';
const VNC_LEGACY_MIGRATION_KEY: string = 'vnc_legacy_vncrecords_migrated_v1';
const TABLE_MUTATION_RECORD_ID: string = '__table__';
/** Per-table upload block written by a forgotten-password reset. */
const CRYPTO_RESET_UPLOAD_BLOCK_PREFIX: string = 'crypto_reset_upload_block|';
/** P0-6 / D2: Persisted non-empty row count watermark observed on the last successful sync. */
const LAST_SYNCED_NONEMPTY_PREFIX: string = 'last_synced_nonempty_count|';
/** P0-6 / D2: Per-table empty-cloud-snapshot protection marker awaiting explicit user choice. */
const EMPTY_SNAPSHOT_PROTECTED_PREFIX: string = 'empty_snapshot_protected|';
const EMPTY_SNAPSHOT_BEFORE_IMAGE_PREFIX: string = 'empty_snapshot_before_image_v1|';
const EMPTY_SNAPSHOT_ROLLBACK_GUARD_PREFIX: string = 'empty_snapshot_rollback_guard_v1|';

export interface EmptySnapshotTarget {
  table: string;
  protectionVersion: string;
}

export interface EmptySnapshotConfirmation {
  lease: AccountSessionLease;
  selectionRevision: number;
  targets: EmptySnapshotTarget[];
}

interface EmptySnapshotReviewItem {
  table: string;
  operationId: string;
  direction: CloudSyncDirection;
  protectionVersion: string;
}

export interface EmptySnapshotRecoveryReview {
  lease: AccountSessionLease;
  selectionRevision: number;
  items: EmptySnapshotReviewItem[];
}

interface EmptySnapshotBeforeImage {
  version: number;
  operationId: string;
  cloudRows: Array<relationalStore.ValuesBucket>;
  localRows: Array<relationalStore.ValuesBucket>;
  journalRows: Array<relationalStore.ValuesBucket>;
  cryptoWaiting: boolean;
}

/** P2-4: Tables holding downloaded plaintext rows waiting for E2EE unlock to seal & push. */
const CRYPTO_WAITING_TABLES_KEY: string = 'crypto_waiting_tables_v1';
function diagnosticLocalMutationCode(code: DataMutationCode): number {
  switch (code) {
    case 'ok': return 0;
    case 'not_ready': return 1;
    case 'not_found': return 2;
    case 'unchanged': return 3;
    case 'unlock_required': return 4;
    case 'local_write_failed': return 5;
    case 'extension_write_failed': return 6;
    case 'metadata_write_failed': return 7;
    case 'journal_write_failed': return 8;
    case 'readback_not_found': return 9;
    case 'readback_mismatch': return 10;
    case 'restore_in_progress': return 11;
    case 'sync_deferred': return 12;
    case 'invalid_data': return 13;
    case 'crypto_lifecycle_blocked': return 14;
  }
}

interface LegacyVncQuarantineItem {
  recordId: string;
  reason: LegacyVncRowMigrationDecision;
  payloadHashSha256: string;
}
class UnreadableSecretField {
  readonly state: SecretFieldState;
  readonly stored: string;

  constructor(state: SecretFieldState, stored: string) {
    this.state = state;
    this.stored = stored;
  }
}

function localExtensionKeyIsSensitive(table: string, key: string): boolean {
  return (table === 'remotehosts' && (key === 'sshkeypassphrase' ||
    key === 'sshproxypassword' || key === 'sshproxykeypassphrase')) ||
    (table === DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
      DEVICE_LOCAL_HOST_SECRET_KEYS.indexOf(key) >= 0) ||
    (table === RDP_RESTRICTED_ADMIN_SECRET_TABLE &&
      (key === 'hash' || key === 'binding'));
}

// DAT-06: tables a version conflict is settled for by a field-level three-way merge instead of a whole-table block.
const SYNC_MERGE_TABLES: string[] = ['remotehosts'];
const SYNC_MERGE_IGNORED_COLUMNS: string[] = ['updatedat', 'syncversion', 'lastconnected', 'lasthealth', 'lastlatency'];
const SYNC_MERGE_JSON_COLUMNS: string[] = ['displayconfig'];
const SYNC_MERGE_BASE_PREFIX: string = 'sync_merge_base_v1:';
const SYNC_MERGE_PENDING_PREFIX: string = 'sync_merge_pending_v1:';
const SYNC_MERGE_CONFLICTS_PREFIX: string = 'sync_merge_conflicts_v1:';

type SyncMergeOutcome = 'merged' | 'conflicts' | 'no_base' | 'storage' | 'pull_failed' | 'unsupported';

/** What a version-conflict merge saved before its pull: the base it merges against and this device's changes. */
interface SyncMergePending {
  version: number;
  base: SyncMergeBase;
  localIds: string[];
  dirtyRows: Array<Record<string, string>>;
}

const CRYPTO_CONTRACT_CONFLICT_KEY: string = 'crypto_contract_conflict';
const CRYPTO_CONTRACT_GUARD_KEY: string = 'crypto_contract_guard';
const CRYPTO_CONTRACT_ADOPT_PENDING_KEY: string = 'crypto_contract_adopt_pending';
const CRYPTO_SECRET_PARAM_KEYS: string[] = [
  'crypto_salt',
  'crypto_verifier',
  'crypto_kdf_version',
  'crypto_kdf_iterations',
  'crypto_key_version',
  'crypto_verifier_version',
  'crypto_envelope_version',
  CRYPTO_PREVIOUS_VERIFIER_KEY
];
const LOCAL_METADATA_COLUMNS: string[] = ['key', 'value', 'updatedat'];
const LOCAL_MUTATION_JOURNAL_COLUMNS: string[] = [
  'id', 'tablename', 'recordid', 'operation', 'revision', 'createdat', 'updatedat'
];

interface ResealRowWrite {
  table: string;
  id: string;
  bucket: relationalStore.ValuesBucket;
  journal: boolean;
}

interface ResealOwnerWrite {
  table: string;
  pkColumn: string;
  pkValue: string;
  ownerColumn: string;
  ownerValue: string;
  bucket: relationalStore.ValuesBucket;
  deleteRow?: boolean;
}

interface ResealLocalExtWrite {
  id: string;
  deleteRow: boolean;
  payload: string;
}

interface ResealVncWrite {
  table: string;
  id: string;
  userId: string;
  deleteRow: boolean;
  bucket: relationalStore.ValuesBucket;
  journal: boolean;
}

interface CryptoContractResealPlan {
  rowWrites: ResealRowWrite[];
  ownerWrites: ResealOwnerWrite[];
  extWrites: ResealLocalExtWrite[];
  vncWrites: ResealVncWrite[];
  resealedCount: number;
}

export class RdpRestrictedAdminSecretResult {
  status: string = 'missing';
  hash: string = '';
}

/** Versioned, collision-safe local binding for an RDP Restricted Admin secret. */
export function rdpRestrictedAdminSecretBindingForHost(
  host: RemoteHost,
  authIdentityMode: number
): string {
  const identity = normalizeRdpCredentialParts(host.username, authIdentityMode);
  const endpointIdentity: string = lanHostUsesLocalOnlyStorage(host) &&
    normalizeLanDiscoveryIdentity(host.lanDiscoveryIdentity) !== ''
    ? 'lan-dynamic:' + normalizeLanDiscoveryIdentity(host.lanDiscoveryIdentity)
    : 'endpoint:' + host.host.trim().toLowerCase();
  const field = (value: string): string => value.length.toString() + ':' + value;
  return 'rdp-binding-v3|' + [
    endpointIdentity,
    host.port.toString(),
    host.customHostname.trim().toLowerCase(),
    identity.username.trim().toLowerCase(),
    identity.domain.trim().toLowerCase(),
    authIdentityMode.toString(),
    normalizeRdpRestrictedAdminSecretSource(host.rdpRestrictedAdminSecretSource)
  ].map((value: string): string => field(value)).join('');
}

/** 单表同步状态 */
export class TableSyncStatus {
  ok: number = 0;
  fail: number = 0;
  last: number = 0;
}

/** 同步状态快照 */
export interface SyncStatus {
  lastSyncTime: number;
  syncSuccessCount: number;
  syncFailCount: number;
  lastError: string;
  tableStatus: Record<string, TableSyncStatus>;
}

export type CloudScopeRebindFailureKind =
  'none' | 'transient' | 'identity_conflict' | 'source_changed';

interface IndeterminateCloudSyncOperation {
  operationId: number;
  storeInstanceId: number;
  table: string;
  direction: CloudSyncDirection;
  label: string;
  lease: AccountSessionLease;
  scopedEmptySnapshot: boolean;
  terminalObserved: boolean;
  terminalOutcome: EmptySnapshotTerminalOutcome;
}

export { PortableBackupSnapshot } from './PortableBackupStore';

interface SelectionReenableBarrierSnapshot {
  readable: boolean;
  barriers: Record<string, string>;
}

interface MoonlightCloudDeletionCheckpointSnapshot {
  readable: boolean;
  checkpoint: MoonlightCloudDeletionCheckpoint | null;
}

interface MoonlightCloudDeletionProjection {
  affectedRows: number;
  tombstones: Map<string, MoonlightRecord>;
  physicallyDeletedIds: string[];
}

/**
 * Narrow metadata I/O boundary used by every safety-sensitive metadata read.
 * The live adapter performs the actual RdbStore.querySync call.
 */
export interface CloudStoreMetadataQueryPort {
  queryValue(key: string): string | null;
}

export interface CloudStoreWiringPorts {
  metadataQuery?: CloudStoreMetadataQueryPort;
}

/**
 * Authoritative vs routine origin of a CloudStore data-snapshot notification.
 * Non-`cloud_event` reasons require service caches to discard local observation
 * / tombstone guards and replace memory verbatim from RDB (P0-3).
 */
export type CloudSnapshotChangeReason =
  'cloud_event' | 'crypto_lock' | 'crypto_unlock' | 'manual_download' | 'portable_restore' | 'scope_change';

export { TotpSnapshotLoadResult, SshKeysSnapshotLoadResult } from './KeyVaultRepo';
export { HostsSnapshotLoadResult } from './RemoteHostRepo';

export interface RdpCredentialsSnapshotLoadResult {
  ok: boolean;
  credentials: RdpCredential[];
}

export interface RelaysSnapshotLoadResult {
  ok: boolean;
  relays: RustDeskRelayConfig[];
}

export type MoonlightCloudScopeMutationCode =
  'ok' | 'unchanged' | 'stale_lease' | 'registration_unavailable' |
  'barrier_failed' | 'selection_failed' | 'cloud_first_pending' |
  'deletion_pending' | 'restore_activation_pending' |
  'reconcile_pending';

export interface MoonlightCloudScopeMutationResult {
  ok: boolean;
  code: MoonlightCloudScopeMutationCode;
  selected: MoonlightCloudSyncScope[];
  durableChanged: boolean;
  cloudFirstPending: boolean;
}

export type MoonlightRestoreActivationCode =
  'ok' | 'not_pending' | 'metadata_blocked' | 'stale_lease' |
  'selection_required' | 'registration_unavailable' |
  'bootstrap_pending' | 'barrier_failed' | 'cloud_first_failed' |
  'marker_clear_failed';

export interface MoonlightRestoreActivationResult {
  ok: boolean;
  code: MoonlightRestoreActivationCode;
  cloudFirstCompleted: boolean;
  uploadQueued: boolean;
}

export class CloudStore implements CryptoCloudStore, MoonlightRepositoryPort,
  MoonlightAppCachePort, MoonlightCloudSyncServicePort,
  MoonlightCloudSyncSelectionStorePort, MoonlightDeletionCommandPort,
  MoonlightDeletionSelectionPort {
  private static instance: CloudStore;
  private readonly rdbScopeSession: RdbScopeSession = new RdbScopeSession();
  private readonly cryptoLifecycle: CryptoLifecycleExecutor = new CryptoLifecycleExecutor({
    store: (): relationalStore.RdbStore | null => this.store,
    currentLease: (): AccountSessionLease | null => this.currentLease,
    isLeaseCurrent: (lease: AccountSessionLease): boolean => this.isLeaseCurrent(lease),
    currentOwnerScopeId: (): string => this.currentOwnerScopeId(),
    readCryptoParamState: (key: string): CloudMetadataReadResult => this.readCryptoParamStateForCurrentStore(key),
    cryptoParamBucket: (key: string, value: string): relationalStore.ValuesBucket => this.cryptoParamBucket(key, value),
    readLocalMetadataStrict: (key: string): string => this.readLocalMetadataStrict(key),
    writeLocalMetadata: (key: string, value: string): boolean => this.writeLocalMetadata(key, value),
    localMutationAllowed: (): boolean => this.localMutationAllowed(),
    localMutationEnvironmentAllowed: (): boolean => this.localMutationEnvironmentAllowed(),
    mutationGateOpen: (): boolean => this.mutationGateOpen,
    openLocalMutationGate: (): void => { this.mutationGateOpen = true; },
    scopeQuiesceRequests: (): number => this.scopeQuiesceRequests,
    quiesceScopeGate: (timeoutMs: number): Promise<boolean> => this.quiesceScopeGate(timeoutMs),
    hasIndeterminateCloudSync: (): boolean => this.indeterminateCloudSyncOperation !== null,
    reopenCoordinatorGate: (lease: AccountSessionLease): boolean =>
      CloudSyncCoordinator.getInstance().reopenMutationGate(lease),
    requeuePendingMutations: (): void => {
      const pending: string[] = Object.keys(this.pendingMutationTableRevisions());
      for (let i = 0; i < pending.length; i++) {
        this.pushTable(pending[i]);
      }
    },
    sshConfigurationReady: (lease: AccountSessionLease): boolean =>
      this.readSharedSshStoreCryptoGate(lease) === null && this.readSshStoreCryptoTransition(lease) === null,
    prepareSshConfigurationPublication: (lease: AccountSessionLease, verifier: string): SshStoreContractPublication | null =>
      this.localSshStoreContractPublication(lease, sshStoreCryptoSourceHash(verifier), false),
    saveSshContractPublication: (lease: AccountSessionLease, publication: SshStoreContractPublication | null): boolean =>
      this.saveLocalSshStoreContractPublication(lease, publication),
    migrateSensitiveRows: (crypto: DataCrypto, changedTables: string[]): number =>
      this.migrateAllDataToScopedV3InTransaction(crypto, changedTables),
    recordTableMutation: (table: string, action: string): boolean => this.recordTableMutation(table, action),
    commitTrackedTransaction: (): void => this.commitTrackedTransaction(),
    rollbackTrackedTransaction: (): void => this.rollbackTrackedTransaction(),
    clearUnreadableSecretFields: (): void => this.unreadableSecretFields.clear(),
    pushTable: (table: string): void => { this.pushTable(table); },
    localTransition: {
      prepareSshDisableTransition: (lease: AccountSessionLease | null, stageId: string): SshStoreCryptoReceipt | null =>
        this.preparedSshStoreCryptoTransition(lease, stageId, 'disable'),
      commitSshDisableTransition: (receipt: SshStoreCryptoReceipt): boolean => this.commitSshStoreCryptoTransition(receipt),
      readSshTransition: (lease: AccountSessionLease): SshStoreCryptoReceipt | null | undefined =>
        this.readSshStoreCryptoTransition(lease),
      readSharedSshGate: (lease: AccountSessionLease): SshStoreCryptoOrigin | null | undefined =>
        this.readSharedSshStoreCryptoGate(lease),
      prepareSshResetPublication: (lease: AccountSessionLease): SshStoreContractPublication | null =>
        this.localSshStoreContractPublication(lease, SSH_STORE_PLAIN_CONTRACT, true),
      refreshSshRecoveryFence: (lease: AccountSessionLease | null): void => this.refreshSshCryptoRecoveryFence(lease),
      pauseCloudSelection: (reset: boolean): CryptoCloudSelectionSnapshot | null =>
        this.pauseCloudSelectionForLocalCryptoTransition(reset),
      restoreCloudSelection: (snapshot: CryptoCloudSelectionSnapshot): void =>
        this.restoreCloudSelectionAfterFailedCryptoTransition(snapshot),
      decryptRowsForDisable: (crypto: DataCrypto, lease: AccountSessionLease | null): CryptoDisableRowsResult =>
        this.decryptSensitiveRowsForDisable(crypto, lease),
      readVncResetEpoch: (): number => this.readVncResetEpoch(),
      clearResetSensitiveRows: (currentEpoch: number, nextEpoch: number): void =>
        this.clearEncryptedSecretsInActiveTransaction(currentEpoch, nextEpoch),
      clearCryptoSecrets: (): void => this.clearCryptoSecretsInActiveTransaction(),
      clearCryptoContractHold: (): boolean => this.clearCryptoContractHoldInTransaction(),
      clearCryptoContractConflict: (): void => { this.cryptoContractConflictUnsaved = false; },
      notifyResetCommitted: (): void => {
        // The reset transaction already removed its journal rows. Retire compatibility markers too.
        this.discardMutationJournalForTables(cryptoResetJournalTables(VNC_CLOUD_TABLE, VNC_LOCAL_TABLE));
        this.notifyCryptoReset();
        this.notifyDataSnapshotChanged('crypto_lock');
      },
      pushCommittedTables: (reset: boolean): void => this.pushCryptoTransitionTables(reset)
    },
    contract: {
      withheldRows: (): Array<Record<string, string>> => this.withheldCryptoContractRows(),
      externalWriteAllowed: (lease: AccountSessionLease | null): boolean => this.externalCryptoContractWriteAllowed(lease),
      prepareSshRekeyTransition: (lease: AccountSessionLease | null, stageId: string): SshStoreCryptoReceipt | null =>
        this.preparedSshStoreCryptoTransition(lease, stageId, 'rekey'),
      commitSshRekeyTransition: (receipt: SshStoreCryptoReceipt, verifier: string): boolean =>
        this.commitSshStoreCryptoTransition(receipt, verifier),
      writeIncomingParams: (rows: Array<Record<string, string>>, targetResetEpoch: number): void =>
        this.writeWithheldCryptoContractRows(rows, targetResetEpoch),
      clearDiscardedLocalSecrets: (): void => {
        this.clearAllRustDeskTunnelSecretsInActiveTransaction();
      },
      bumpNonSecretVncEpoch: (localEpoch: number, targetEpoch: number): void =>
        this.bumpNonSecretVncResetEpochInTransaction(localEpoch, targetEpoch),
      keepLocalJournalTables: (): string[] => TABLES.filter((table: string): boolean =>
        table === 'cryptoparams' || cloudTableDependsOnCryptoParams(table)),
      recordAdoptionPending: (): boolean => {
        const pending: string[] = CORE_CLOUD_TABLES.concat([VNC_CLOUD_TABLE, MOONLIGHT_CLOUD_TABLE])
          .filter((table: string): boolean => table === 'cryptoparams' || cloudTableDependsOnCryptoParams(table));
        return this.writeLocalMetadata(CRYPTO_CONTRACT_ADOPT_PENDING_KEY, JSON.stringify(pending));
      },
      prepareReseal: (crypto: DataCrypto, newKey: Uint8Array, localEpoch: number, targetEpoch: number,
        clearUndecryptable: boolean): PreparedCryptoContractReseal =>
        this.prepareCryptoContractReseal(crypto, newKey, localEpoch, targetEpoch, clearUndecryptable),
      resyncAfterKeepLocal: (): void => this.resyncCloudAfterCryptoContractChange(true)
    }
  });
  private readonly portableBackupStore: PortableBackupStore = new PortableBackupStore({
    store: (): relationalStore.RdbStore | null => this.store,
    scope: (): AccountScopeToken => this.currentScopeToken,
    lease: (): AccountSessionLease | null => this.currentLease,
    isLeaseCurrent: (lease: AccountSessionLease): boolean => this.isLeaseCurrent(lease),
    metadataTable: LOCAL_METADATA_TABLE,
    readMetadataState: (store: relationalStore.RdbStore, key: string): CloudMetadataReadResult =>
      this.readLocalMetadataStateFromStore(store, key),
    cloudTableInventory: (): string[] => this.cloudSnapshotInventory(),
    moonlightStorageReady: (): boolean => this.moonlightStorageReady,
    exportCloudRows: (table: string, store: relationalStore.RdbStore, owner: string): Array<Record<string, string>> =>
      this.exportTableRows(table, false, store, owner),
    exportLocalRows: (table: string, columns: string[], store: relationalStore.RdbStore | null,
      owner: string): Array<Record<string, string>> => this.exportDeviceLocalRows(table, columns, store, owner),
    extensionOwnerExists: (table: string, id: string, store: relationalStore.RdbStore, owner: string): boolean =>
      this.portableRowExists(table, id, store, owner),
    readCryptoStatus: (): string => this.getCryptoStatus(),
    localExtensionKeyIsSensitive,
    dynamicLanHostAadTable: DYNAMIC_LAN_HOST_AAD_TABLE,
    deviceLocalHostSecretKeys: DEVICE_LOCAL_HOST_SECRET_KEYS,
    primaryRestore: {
      cloudTables: TABLES,
      mergeRows: (requireRestoreTransaction: () => void, table: string, rows: Array<Record<string, string>>,
        inserted: Set<string> | null, mergedOwners: Set<string>, mergedConnectTimeHostIds: Set<string>,
        targetResetEpoch: number, mergeableSettingIds: Set<string> | null,
        extensionPreRead: PortableExtensionPreRead, replaceDirectly: boolean): number =>
        this.mergePortableRows(requireRestoreTransaction, table, rows, inserted, mergedOwners, mergedConnectTimeHostIds,
          targetResetEpoch, mergeableSettingIds, extensionPreRead, replaceDirectly),
      mergeExtensions: (requireRestoreTransaction: () => void, rows: Array<Record<string, string>>,
        connectTimeHostIds: string[], inserted: Set<string> | null, extensionPreRead: PortableExtensionPreRead,
        mergedOwners: Set<string>, mergedConnectTimeHostIds: Set<string>): number =>
        this.mergePortableExtensions(requireRestoreTransaction, rows, connectTimeHostIds, inserted,
          extensionPreRead, mergedOwners, mergedConnectTimeHostIds),
      insertDynamicLanHosts: (requireRestoreTransaction: () => void, rows: Array<Record<string, string>>,
        extensionPreRead: PortableExtensionPreRead, mergedOwners: Set<string>): number =>
        this.insertImportedDynamicLanHosts(requireRestoreTransaction, rows, extensionPreRead, mergedOwners),
      recordTableMutation: (requireRestoreTransaction: () => void, table: string, action: string): boolean =>
        this.recordTableMutation(table, action, requireRestoreTransaction),
      writeMetadata: (key: string, value: string): boolean => this.writeLocalMetadata(key, value),
      bumpNonSecretVncResetEpoch: (requireRestoreTransaction: () => void, localEpoch: number, targetEpoch: number): void =>
        this.bumpNonSecretVncResetEpochInTransaction(localEpoch, targetEpoch, requireRestoreTransaction),
      clearCryptoSecrets: (requireRestoreTransaction: () => void): void =>
        this.clearCryptoSecretsInActiveTransaction(requireRestoreTransaction)
    },
    stripSupersededEncryptedVncCloudRows: (tables: Record<string, Array<Record<string, string>>>,
      localTables: Record<string, Array<Record<string, string>>>): void =>
      this.stripSupersededEncryptedVncCloudRows(tables, localTables),
    commitTrackedTransaction: (store: relationalStore.RdbStore): void => this.commitTrackedTransaction(store),
    rollbackTrackedTransaction: (store: relationalStore.RdbStore, lease: AccountSessionLease): void =>
      this.rollbackTrackedTransaction(store, lease)
  });
  private readonly remoteHostRepo: RemoteHostRepo = new RemoteHostRepo({
    store: (): relationalStore.RdbStore | null => this.store,
    lease: (): AccountSessionLease | null => this.currentAccountLease(),
    isLeaseCurrent: (lease: AccountSessionLease): boolean =>
      this.isLeaseCurrent(lease) && lease.ownerScopeId.trim() === this.currentOwnerScopeId(),
    rowIsCloudDeleted: (rows: relationalStore.ResultSet, deletedIndex: number): boolean =>
      this.rowIsCloudDeleted(rows, deletedIndex),
    decodeHost: (rows: relationalStore.ResultSet, decrypt: boolean, scope: ScopedRdbRead): RemoteHost =>
      decrypt ? this.rowToHost(rows, scope) : this.rowToHostRaw(rows),
    mergeHostExtension: (host: RemoteHost, scope: ScopedRdbRead): RemoteHost =>
      this.mergeHostExtension(host, scope)
  });
  private readonly keyVaultRepo: KeyVaultRepo = new KeyVaultRepo({
    store: (): relationalStore.RdbStore | null => this.store,
    lease: (): AccountSessionLease | null => this.currentAccountLease(),
    isLeaseCurrent: (lease: AccountSessionLease): boolean =>
      this.isLeaseCurrent(lease) && lease.ownerScopeId.trim() === this.currentOwnerScopeId(),
    readSecret: (scope: ScopedRdbRead, table: string, id: string, field: string, stored: string): string =>
      this.decryptIfReady(DataCrypto.getInstance(), table, id, field, stored, '', scope),
    isCloudDeleted: (rows: relationalStore.ResultSet, deletedIndex: number): boolean =>
      this.rowIsCloudDeleted(rows, deletedIndex)
  });
  private readonly vncRepo: VncRepo = new VncRepo({
    store: (): relationalStore.RdbStore | null => this.store,
    lease: (): AccountSessionLease | null => this.currentAccountLease(),
    // Legacy mirror migration runs on the acquired store before initialized is set.
    isLeaseCurrent: (lease: AccountSessionLease): boolean =>
      this.rdbScopeSession.leaseIsCurrent(this.store, this.currentLease, lease) &&
      lease.ownerScopeId.trim() === this.currentOwnerScopeId() &&
      lease.generation === this.currentScopeToken.generation &&
      lease.storeIdentity === this.currentScopeToken.storeIdentity,
    readResetEpoch: (store: relationalStore.RdbStore, owner: string): number =>
      vncRecordReadResetEpoch(this.readCryptoParamStateFromStore(store, owner, VNC_RESET_EPOCH_KEY).value),
    cloudTableSelected: (): boolean => this.syncSelection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0,
    recordTypeSelected: (type: VncRecordType): boolean => this.vncSyncSelection.isRecordTypeSelected(type),
    secretsAllowed: (): boolean => this.vncSyncSelection.secretsAllowed()
  });
  private readonly moonlightRepo: MoonlightRepo = new MoonlightRepo({
    store: (): relationalStore.RdbStore | null => this.store,
    isLeaseCurrent: (lease: AccountSessionLease): boolean => this.isLeaseCurrent(lease)
  });
  private readonly canonicalHandoffArchive: CanonicalHandoffArchive = new CanonicalHandoffArchive(
    (rdb: relationalStore.RdbStore, table: string): boolean => this.storeTableExists(rdb, table),
    LEGACY_VNC_CLOUD_TABLE);
  private store: relationalStore.RdbStore | null = null;
  private appContext: common.Context | null = null;
  private initialized: boolean = false;
  private initPromise: Promise<void> | null = null;
  private lastScopeRebindFailure:
    CloudScopeRebindFailureKind = 'none';
  private cloudAvailable: boolean = false;
  // Optional registration is isolated from the legacy eight-table contract.
  // A missing AGC Moonlight schema must never make existing protocol cloud
  // sync unavailable after an app upgrade.
  private moonlightCloudAvailable: boolean = false;
  // Local schema admission is independent from the account store itself. A
  // malformed pre-release Moonlight table must disable only Moonlight, never
  // prevent an upgraded user from opening or syncing the deployed tables.
  private moonlightStorageReady: boolean = false;
  private moonlightSchemaReceiptReady: boolean = false;
  // SSH over RustDesk's two device-local tables (T-4). Failing to create or verify them disables that feature only.
  private rustDeskTunnelStorageReady: boolean = false;
  private rustDeskTunnelTables: RustDeskTunnelTableStore | null = null;
  // The native terminal's device identity records (N-4): one device-local table, failing to make it disables the terminal only.
  private rustDeskTerminalPinStorageReady: boolean = false;
  private rustDeskTerminalPins: RustDeskTerminalPinStore | null = null;
  private moonlightCloudRegistrationError: string = '';
  private forwardCompatibleSchemaLocalOnly: boolean = false;
  private cloudRegistrationRetryPromise: Promise<boolean> | null = null;
  private moonlightCloudRegistrationRetryPromise: Promise<boolean> | null = null;
  private lastCloudRegistrationRetryAtMs: number = 0;
  private cloudServiceGuidanceNeeded: boolean = false;
  private onChangeCallbacks: Array<(reason: CloudSnapshotChangeReason) => void> = [];
  private onCryptoResetCallbacks: Array<() => void> = [];
  // 同步状态追踪
  private lastSyncTime: number = 0;
  private syncSuccessCount: number = 0;
  private syncFailCount: number = 0;
  private lastError: string = '';
  private lastSyncProgressCode: number = -1;
  private lastSyncProgressTable: string = '';
  private lastSyncBusinessErrorCode: number = 0;
  private lastTableSyncDiagnosticsTable: string = '';
  private lastTableSyncProgressCode: number = -1;
  private lastTableSyncBusinessErrorCode: number = 0;
  private cloudNetworkStrategyResetApplied: boolean = false;
  private lastSyncFailureKind: CloudSyncFailureKind = 'none';
  /** Sub-step of the last failed selection re-enable promotion (diagnostics). */
  private lastSelectionPromotionFailure: string = '';
  private activeManualReleaseResetUpload: boolean = false;
  /** P1-18: Tables quietly held back by a crypto contract conflict during the latest sync. */
  private lastSyncCryptoConflictDeferredTables: Set<string> = new Set<string>();
  /** P2-4: Tables holding downloaded plaintext rows that still require post-unlock encryption & push. */
  private cryptoWaitingTables: Set<string> = new Set<string>();
  private tableStatus: Record<string, TableSyncStatus> = {}
  private automaticPushSuppressed: boolean = false;
  private manualDownloadSnapshot: Record<string, Array<Record<string, string>>> | null = null;
  private manualDownloadExtensions: Array<Record<string, string>> | null = null;
  private manualDownloadMetadata: Array<Record<string, string>> | null = null;
  private manualDownloadMutationJournal: Array<Record<string, string>> | null = null;
  private manualDownloadMutationRevisions:
    Record<string, number> | null = null;
  private manualDownloadCompatibilityMutationRevisions:
    Record<string, number> | null = null;
  private manualDownloadLocalTables: Record<string, Array<Record<string, string>>> | null = null;
  private cloudDownloadCheckpointOperation:
    CloudDownloadTransactionOperation | null = null;
  private localRestoreActive: boolean = false;
  /** Crypto decision of the last successful full-backup restore (UI feedback). */
  private lastPortableCryptoDecision: string = '';
  private localRestorePending: boolean = false;
  // Device-local starts unbound. AccountSessionCoordinator supplies identity
  // from the current Account Kit authorization; this store verifies that it
  // derives the exact owner and physical database before enabling cloud I/O.
  private currentScopeToken: AccountScopeToken = deviceLocalScopeToken(1);
  // Kept only for the active Account Kit session. It is never persisted or
  // logged; the value lets a later cloud-first callback normalize rows written
  // by 1.0.7/1.0.8 with a raw UnionID.
  private currentVerifiedUnionId: string = '';
  private currentLease: AccountSessionLease | null = null;
  private readonly cloudSyncExecutor: CloudSyncExecutor = new CloudSyncExecutor();
  private emptySnapshotResolutionLease: AccountSessionLease | null = null;
  private readonly emptySnapshotRows: CanonicalHandoffSnapshot = new CanonicalHandoffSnapshot();
  private readonly emptySnapshotTerminals: CloudSyncTerminalReceipts = new CloudSyncTerminalReceipts({
    context: (): common.Context | null => this.appContext,
    isLeaseCurrent: (lease: AccountSessionLease): boolean => this.isLeaseCurrent(lease),
    readMetadata: (key: string): CloudMetadataReadResult => this.readLocalMetadataState(key),
    writeMetadata: (key: string, value: string): boolean => this.writeLocalMetadata(key, value),
    metadataValueMatches: (key: string, value: string): boolean => this.localMetadataValueMatches(key, value)
  });
  private indeterminateCloudSyncOperation: IndeterminateCloudSyncOperation | null = null;
  private cloudDownloadActive: boolean = false;
  // SUBSCRIBE_TYPE_CLOUD may deliver this process' own materialization event
  // after the native terminal callback has already cleared
  // cloudDownloadActive. Keep a short post-terminal quiet boundary so that a
  // late self-event cannot start the endless pull loop seen on real devices.
  private lastCloudFirstCompletedAtMs: number = 0;
  // Narrow internal authority for Moonlight's local projection while the
  // coordinator intentionally freezes all user mutations during cloud-first.
  // It is installed only around one current-lease terminal callback and is
  // always cleared synchronously in a finally block.
  private moonlightCloudApplyLease: AccountSessionLease | null = null;
  // Explicit portable-restore activation is separately fenced. A process
  // death clears this in-memory authority while the durable restore marker
  // remains, so restored rows cannot become upload-eligible by accident.
  private moonlightRestoreActivationLease:
    AccountSessionLease | null = null;
  private mutationGateOpen: boolean = false;
  private cryptoContractConflictUnsaved: boolean = false;
  // Account and Moonlight transitions close the same gate and own reopening it.
  private scopeQuiesceRequests: number = 0;
  private cryptoMigrationSkippedRecords: number = 0;
  // What each unreadable secret read as last time. Saving a record with the field
  // still empty puts the stored bytes back, so an edit never destroys them.
  private unreadableSecretFields: Map<string, UnreadableSecretField> =
    new Map<string, UnreadableSecretField>();
  private collectingUndecryptableRecords: boolean = false;
  private undecryptableRecords: number = 0;
  private cloudChangeObserver: ((accounts: Array<string>) => void) | null = null;
  private cloudAccountBinding: CloudAccountBinding = unboundCloudAccountBinding();
  private cryptoStateListenerBound: boolean = false;
  // The first process-wide cloud operation is a pull barrier. It is enabled
  // before service migrations run so startup defaults cannot become an upload.
  private startupSyncPending: boolean = true;
  private cloudBootstrapCompleted: boolean = false;
  private lastMutationResult: DataMutationResult = DataMutationResult.success('');
  private lastMutationRevision: number = 0;
  // Independent of the RDB journal: a broken/missing sync metadata table must
  // not roll back a valid business-row write. The marker is owner/store scoped
  // and is consumed only after a confirmed upload covers its revision.
  private compatibilityMutationRevisions: Record<string, number> = {};
  private compatibilityMutationRevisionsLoaded: boolean = false;
  // Preferences are outside the active RDB transaction. Journal fallbacks
  // therefore stay staged until the business transaction has committed; a
  // rollback must never leave a durable upload intention for rows that were
  // not actually saved.
  private stagedCompatibilityMutationRevisions: Record<string, number> = {};
  // Cloud registration admission is process state, not a one-shot local
  // variable. Foreground retry must respect every unresolved startup blocker.
  private cloudRuntimeAdmissionReady: boolean = true;
  private localMutationAdmissionReady: boolean = true;
  private readonly syncSelection: CloudSyncSelectionStore = CloudSyncSelectionStore.getInstance();
  private readonly vncSyncSelection: VncCloudSyncSelectionStore =
    VncCloudSyncSelectionStore.getInstance();
  private readonly moonlightSyncSelection: MoonlightCloudSyncSelectionStore;
  // A cloud-first apply may synchronously lock/unlock DataCrypto.  Hold its
  // state callback until the completed cloud snapshot is published once.
  private suppressCryptoStateSnapshot: boolean = false;
  private readonly wiringPorts:
    CloudStoreWiringPorts | null;
  // Set only on a detached instance created by the startup verification
  // factory. It never exposes or replaces the singleton's private RDB handle.
  private startupRecoveryVerificationIo:
    CloudStoreStartupRecoveryIo | null = null;

  constructor(
    wiringPorts: CloudStoreWiringPorts | null = null
  ) {
    this.wiringPorts = wiringPorts;
    this.moonlightSyncSelection =
      new MoonlightCloudSyncSelectionStore(this);
  }

  /** 获取同步状态快照 (用于诊断) */
  getSyncStatus(): SyncStatus {
    return {
      lastSyncTime: this.lastSyncTime,
      syncSuccessCount: this.syncSuccessCount,
      syncFailCount: this.syncFailCount,
      lastError: this.lastError,
      tableStatus: this.tableStatus
    };
  }

  /** 调试: 打印本地数据库行数 + 同步状态 */
  debugDump(): string {
    const parts: string[] = [];
    parts.push("isReady=" + this.initialized.toString());
    if (this.store && this.initialized) {
      for (let i = 0; i < TABLES.length; i++) {
        let rs: relationalStore.ResultSet | null = null;
        try {
          const predicates = new relationalStore.RdbPredicates(TABLES[i]);
          rs = this.store.querySync(predicates);
          parts.push(TABLES[i] + "=" + rs.rowCount.toString() + "rows");
        } catch (e) {
          parts.push(TABLES[i] + "=err");
        } finally {
          if (rs !== null) { rs.close(); }
        }
      }
    }
    const st = this.getSyncStatus();
    parts.push("syncOK=" + st.syncSuccessCount.toString() + " syncFAIL=" + st.syncFailCount.toString());
    const result = parts.join(' | ');
    hilog.info(0x0001, 'CloudSync', "[DEBUG] " + result);
    return result;
  }

  static getInstance(): CloudStore {
    if (!CloudStore.instance) {
      CloudStore.instance = new CloudStore();
    }
    return CloudStore.instance;
  }

  /**
   * Build a detached, RDB-free initialization target for executable startup
   * wiring verification. The returned instance can only exercise the
   * startup-recovery I/O supplied by the caller; it cannot mutate the
   * production singleton or obtain a relationalStore handle.
   */
  static createStartupRecoveryVerificationStore(
    io: CloudStoreStartupRecoveryIo
  ): CloudStore {
    const detached: CloudStore =
      new CloudStore();
    detached.startupRecoveryVerificationIo =
      io;
    return detached;
  }

  /** 初始化数据库 + 开启云同步 */
  async init(
    context: common.Context | null
  ): Promise<void> {
    if (this.initialized) { return; }
    if (this.initPromise !== null) {
      await this.initPromise;
      return;
    }
    const initStartedAt: number = Date.now();
    recordDiagnosticEvent('data.local_store', 'local_store_init', 'started',
      0, this.currentScopeToken.generation);
    this.initPromise = this.openScopeStore(context, this.currentScopeToken);
    try {
      await this.initPromise;
      recordDiagnosticEvent('data.local_store', 'local_store_init',
        this.initialized && this.store !== null ? 'succeeded' : 'failed',
        0, this.currentScopeToken.generation,
        this.initialized && this.store !== null ? 0 : -1,
        Math.max(0, Date.now() - initStartedAt));
    } catch (error) {
      recordDiagnosticEvent('data.local_store', 'local_store_init', 'failed',
        0, this.currentScopeToken.generation, -1,
        Math.max(0, Date.now() - initStartedAt));
      throw new Error(safeError(error));
    } finally {
      this.initPromise = null;
    }
  }

  /**
   * Switch the singleton facade to a physically separate scope store. The
   * caller must drain sessions and clear service caches before invoking this.
   */
  async rebindScope(context: common.Context, token: AccountScopeToken,
    verifiedUnionId: string = '',
    platformProof: PlatformCloudIdentityProof =
      unavailablePlatformCloudIdentityProof(),
    preserveAccountCompatibilityStore: boolean = false): Promise<boolean> {
    const rebindStartedAt: number = Date.now();
    recordDiagnosticEvent('data.local_store', 'local_store_rebind', 'started',
      0, token.generation);
    this.lastScopeRebindFailure = 'none';
    if (this.initialized &&
      accountScopeRebindSucceeded(token, this.currentScopeToken)) {
      recordDiagnosticEvent('data.local_store', 'local_store_rebind', 'succeeded',
        0, token.generation, 1, Math.max(0, Date.now() - rebindStartedAt));
      return true;
    }
    // D1 P1-2: Serialize closeCurrentStore() + openScopeStore() behind this.initPromise
    // synchronously BEFORE the first await so concurrent CloudStore.init() calls cannot
    // open the old scope while rebindScope() is awaiting closeCurrentStore().
    const priorInit: Promise<void> | null = this.initPromise;
    let rebindResult: boolean = false;
    const lifecycleTask: Promise<void> = (async (): Promise<void> => {
      if (priorInit !== null) {
        try { await priorInit; } catch (_priorErr) {
          hilog.warn(0x0001, 'CloudSync', 'E_SCOPE_PRIOR_INIT_FAILED');
        }
      }
      if (this.initialized &&
        accountScopeRebindSucceeded(token, this.currentScopeToken)) {
        rebindResult = true;
        return;
      }
      if (this.initialized && this.mutationGateOpen) {
        this.lastScopeRebindFailure = 'transient';
        hilog.error(0x0001, 'CloudSync',
          '拒绝切换物理数据域：mutation gate 尚未关闭');
        recordDiagnosticEvent('data.local_store', 'local_store_rebind', 'failed',
          0, token.generation, -1, Math.max(0, Date.now() - rebindStartedAt));
        rebindResult = false;
        return;
      }
      if (!(await this.closeCurrentStore())) {
        this.lastScopeRebindFailure = 'transient';
        recordDiagnosticEvent('data.local_store', 'local_store_rebind', 'failed',
          0, token.generation, -2, Math.max(0, Date.now() - rebindStartedAt));
        rebindResult = false;
        return;
      }
      await this.openScopeStore(
        context, token, verifiedUnionId, platformProof,
        preserveAccountCompatibilityStore);
      rebindResult = this.initialized && this.store !== null &&
        accountScopeRebindSucceeded(token, this.currentScopeToken);
    })();
    this.initPromise = lifecycleTask;
    try {
      await lifecycleTask;
    } catch (error) {
      recordDiagnosticEvent('data.local_store', 'local_store_rebind', 'failed',
        0, token.generation, -3, Math.max(0, Date.now() - rebindStartedAt));
      throw new Error(safeError(error));
    } finally {
      if (this.initPromise === lifecycleTask) {
        this.initPromise = null;
      }
    }
    recordDiagnosticEvent('data.local_store', 'local_store_rebind',
      rebindResult ? 'succeeded' : 'failed', 0, token.generation,
      rebindResult ? 0 : -4, Math.max(0, Date.now() - rebindStartedAt));
    return rebindResult;
  }

  currentScope(): AccountScopeToken {
    return {
      kind: this.currentScopeToken.kind,
      ownerScopeId: this.currentScopeToken.ownerScopeId,
      generation: this.currentScopeToken.generation,
      sessionState: this.currentScopeToken.sessionState,
      cloudBindingState: this.currentScopeToken.cloudBindingState,
      storeIdentity: this.currentScopeToken.storeIdentity,
      schemaRevision: this.currentScopeToken.schemaRevision,
      selectionRevision: this.currentScopeToken.selectionRevision,
      platformIdentityFingerprint:
        this.currentScopeToken.platformIdentityFingerprint,
      identityVerification:
        accountScopeIdentityVerification(this.currentScopeToken)
    };
  }

  lastScopeRebindFailureKind(): CloudScopeRebindFailureKind {
    return this.lastScopeRebindFailure;
  }

  capturePendingCloudBindingSourceBaseline():
    AccountScopedRecoveryBaselineCapture {
    if (!this.initialized || this.store === null ||
        this.currentScopeToken.kind !== 'huawei_account' ||
        this.currentScopeToken.storeIdentity ===
          ACCOUNT_CLOUD_STORE_IDENTITY) {
      return { fingerprint: '', storedInSource: false };
    }
    return LegacySharedStoreMigrator.getInstance()
      .captureAccountScopedRecoveryBaseline(
        this.store,
        this.appContext,
        this.currentScopeToken.ownerScopeId,
        this.currentScopeToken.storeIdentity);
  }

  currentAccountLease(): AccountSessionLease | null {
    return this.currentLease === null ? null : cloneAccountSessionLease(this.currentLease);
  }

  getAppContext(): common.Context | null {
    return this.appContext;
  }

  private currentOwnerScopeId(): string {
    return this.currentScopeToken.ownerScopeId.trim();
  }

  /**
   * Blank owners are new local drafts and may be claimed by the active scope.
   * A non-blank different owner is a stale/cross-account object and must never
   * be silently rebound into the current account.
   */
  private recordOwnerWriteAllowed(candidateOwner: string): boolean {
    return ownerRecordWriteAllowed(this.currentOwnerScopeId(), candidateOwner);
  }

  private addCurrentOwnerPredicate(
    predicates: relationalStore.RdbPredicates
  ): void {
    predicates.equalTo('userid', this.currentOwnerScopeId());
  }

  isLeaseCurrent(lease: AccountSessionLease): boolean {
    return this.initialized && this.rdbScopeSession.leaseIsCurrent(this.store, this.currentLease, lease);
  }

  closeMutationGate(): boolean {
    this.scopeQuiesceRequests++;
    const lease: AccountSessionLease | null = this.currentAccountLease();
    if (lease === null) {
      this.mutationGateOpen = false;
      return true;
    }
    const closed: boolean =
      CloudSyncCoordinator.getInstance().closeMutationGate(lease);
    if (closed) { this.mutationGateOpen = false; }
    return closed;
  }

  async quiesceCurrentScope(timeoutMs: number = 15000): Promise<boolean> {
    this.scopeQuiesceRequests++;
    return await this.quiesceScopeGate(timeoutMs);
  }

  private async quiesceScopeGate(timeoutMs: number): Promise<boolean> {
    this.mutationGateOpen = false;
    const lease: AccountSessionLease | null = this.currentAccountLease();
    if (lease === null) { return true; }
    if (this.indeterminateCloudSyncOperation !== null) {
      hilog.error(0x0001, 'CloudSync',
        '底层云同步仍处于不确定状态；拒绝切换账号或关闭物理库');
      return false;
    }
    const quiet: boolean =
      await CloudSyncCoordinator.getInstance().quiesce(lease, timeoutMs);
    // A transfer can turn indeterminate while the queue drains.
    return quiet && this.indeterminateCloudSyncOperation === null;
  }

  activateScope(token: AccountScopeToken): boolean {
    if (!this.updateScopeState(token)) { return false; }
    if (this.indeterminateCloudSyncOperation !== null) { return false; }
    if (token.sessionState !== 'offline' && token.sessionState !== 'ready' &&
      token.sessionState !== 'bound') {
      return false;
    }
    const lease: AccountSessionLease | null = this.currentAccountLease();
    if (lease === null ||
      !CloudSyncCoordinator.getInstance().reopenMutationGate(lease)) {
      return false;
    }
    if (!this.forwardCompatibleSchemaLocalOnly) {
      this.recoverMalformedMoonlightCloudDeletionCheckpoint(lease);
    }
    this.mutationGateOpen = this.localMutationAdmissionReady;
    this.refreshSshCryptoRecoveryFence(lease);
    if (!this.localMutationAdmissionReady) {
      hilog.error(0x0001, 'CloudSync',
        '未终结云下载无法安全隔离；账号保持登录，本地数据只读等待恢复');
      return true;
    }
    // Preferences are the durable Moonlight scope truth. Reconcile the local
    // projection before exposing a newly activated account, covering process
    // death or account replacement between the projection and preference
    // commits of an earlier scope change.
    if (this.moonlightStorageReady &&
        !this.moonlightSyncSelection.reconcileProjection(lease)) {
      // Moonlight is additive. Projection repair failure may pause its cloud
      // mirror, but must never close the shared local CRUD gate used by every
      // protocol or block an offline/device-local owner scope.
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] optional Moonlight projection reconcile deferred; ' +
        'shared local mutation gate remains open');
    }
    this.queueMoonlightPendingSelectionReconcile(lease);
    return true;
  }

  /**
   * Account switching may interrupt a scope-selection commit after its
   * fail-closed pending_pull barrier is durable. Returning to that account
   * must resume the optional registration/cloud-first work automatically;
   * requiring the user to toggle the scope again would leave a safe but
   * permanently disabled Moonlight selection.
   */
  private queueMoonlightPendingSelectionReconcile(
    lease: AccountSessionLease
  ): void {
    if (!this.isLeaseCurrent(lease) ||
        this.syncSelection.persistedSelectedBusinessTables()
          .indexOf(MOONLIGHT_CLOUD_TABLE) < 0 ||
        this.selectionReenableBarrierPhase(
          MOONLIGHT_CLOUD_TABLE) !== 'pending_pull') {
      return;
    }
    const captured: AccountSessionLease =
      cloneAccountSessionLease(lease);
    setTimeout((): void => {
      if (!this.isLeaseCurrent(captured) ||
          this.selectionReenableBarrierPhase(
            MOONLIGHT_CLOUD_TABLE) !== 'pending_pull') {
        return;
      }
      void this.retryMoonlightCloudRegistration();
    }, 0);
  }

  updateScopeState(token: AccountScopeToken): boolean {
    if (!this.initialized ||
      token.generation !== this.currentScopeToken.generation ||
      token.storeIdentity !== this.currentScopeToken.storeIdentity ||
      token.ownerScopeId !== this.currentScopeToken.ownerScopeId) {
      return false;
    }
    this.currentScopeToken = {
      kind: token.kind,
      ownerScopeId: token.ownerScopeId,
      generation: token.generation,
      sessionState: token.sessionState,
      cloudBindingState: token.cloudBindingState,
      storeIdentity: token.storeIdentity,
      schemaRevision: this.store === null ? token.schemaRevision : this.store.version,
      selectionRevision: token.selectionRevision,
      platformIdentityFingerprint:
        token.platformIdentityFingerprint,
      identityVerification:
        accountScopeIdentityVerification(token)
    };
    this.cloudAccountBinding = cloudAccountBindingForScope(this.currentScopeToken);
    return true;
  }

  private async closeCurrentStore(): Promise<boolean> {
    const pendingRegistration: Promise<boolean> | null =
      this.cloudRegistrationRetryPromise;
    if (pendingRegistration !== null) {
      try { await pendingRegistration; } catch (_registrationError) {
        hilog.warn(0x0001, 'CloudSync', 'E_SCOPE_PRIOR_CLOUD_REGISTRATION_FAILED');
      }
    }
    const pendingMoonlightRegistration: Promise<boolean> | null =
      this.moonlightCloudRegistrationRetryPromise;
    if (pendingMoonlightRegistration !== null) {
      try { await pendingMoonlightRegistration; } catch (_registrationError) {
        hilog.warn(0x0001, 'CloudSync', 'E_SCOPE_PRIOR_MOONLIGHT_REGISTRATION_FAILED');
      }
    }
    const closing: relationalStore.RdbStore | null = this.store;
    const closingLease: AccountSessionLease | null = this.currentAccountLease();
    this.mutationGateOpen = false;
    this.cryptoLifecycle.clearExclusiveOperation();
    if (this.indeterminateCloudSyncOperation !== null) {
      hilog.error(0x0001, 'CloudSync',
        '底层云同步尚无终态；拒绝关闭或复用当前物理数据库');
      return false;
    }
    const coordinator: CloudSyncCoordinator = CloudSyncCoordinator.getInstance();
    const coordinatorLease: AccountSessionLease | null =
      coordinator.currentAccountLease();
    if (closingLease !== null && coordinatorLease !== null &&
      !(await coordinator.dispose(closingLease))) {
      hilog.error(0x0001, 'CloudSync',
        '旧账号同步队列未达到终态；拒绝关闭或复用物理数据库');
      return false;
    }
    if (closing !== null) {
      this.unsubscribeCloudChanges();
    }
    this.initialized = false;
    this.cloudAvailable = false;
    this.moonlightCloudAvailable = false;
    this.rustDeskTunnelStorageReady = false;
    this.rustDeskTunnelTables = null;
    this.rustDeskTerminalPinStorageReady = false;
    this.rustDeskTerminalPins = null;
    this.unreadableSecretFields.clear();
    this.moonlightStorageReady = false;
    this.moonlightSchemaReceiptReady = false;
    this.moonlightCloudRegistrationError = '';
    this.forwardCompatibleSchemaLocalOnly = false;
    this.syncSelection.setRuntimeTableAvailable(
      MOONLIGHT_CLOUD_TABLE, false);
    this.cloudServiceGuidanceNeeded = false;
    this.startupSyncPending = true;
    this.cloudBootstrapCompleted = false;
    if (closing !== null) {
      try {
        await this.rdbScopeSession.closeStore(closing);
      } catch (err) {
        hilog.error(0x0001, 'CloudSync',
          '关闭旧账号物理库失败；保留旧 handle 并阻止打开新库: ' + safeError(err));
        return false;
      }
    }
    this.store = null;
    this.currentLease = null;
    this.compatibilityMutationRevisions = {};
    this.compatibilityMutationRevisionsLoaded = false;
    this.stagedCompatibilityMutationRevisions = {};
    this.cloudRuntimeAdmissionReady = true;
    this.localMutationAdmissionReady = true;
    this.currentVerifiedUnionId = '';
    this.cryptoLifecycle.discardRuntimeState();
    this.cloudDownloadActive = false;
    this.lastCloudFirstCompletedAtMs = 0;
    this.moonlightCloudApplyLease = null;
    this.moonlightRestoreActivationLease = null;
    this.indeterminateCloudSyncOperation = null;
    this.cloudRegistrationRetryPromise = null;
    this.moonlightCloudRegistrationRetryPromise = null;
    this.lastCloudRegistrationRetryAtMs = 0;
    this.cloudNetworkStrategyResetApplied = false;
    this.resetLastSyncDiagnostics();
    this.lastSyncFailureKind = 'none';
    this.clearManualDownloadSnapshot();
    return true;
  }

  private async openScopeStore(
    context: common.Context | null,
    token: AccountScopeToken,
    verifiedUnionId: string = '',
    platformProof: PlatformCloudIdentityProof =
      unavailablePlatformCloudIdentityProof(),
    preserveAccountCompatibilityStore: boolean = false): Promise<void> {
    this.appContext = context;
    this.currentScopeToken = {
      kind: token.kind,
      ownerScopeId: token.ownerScopeId,
      generation: token.generation,
      sessionState: token.sessionState,
      cloudBindingState: token.cloudBindingState,
      storeIdentity: token.storeIdentity,
      schemaRevision: token.schemaRevision,
      selectionRevision: token.selectionRevision,
      platformIdentityFingerprint:
        token.platformIdentityFingerprint,
      identityVerification:
        accountScopeIdentityVerification(token)
    };
    this.compatibilityMutationRevisions = {};
    this.compatibilityMutationRevisionsLoaded = false;
    this.stagedCompatibilityMutationRevisions = {};
    this.cloudRuntimeAdmissionReady = true;
    this.localMutationAdmissionReady = true;
    this.currentVerifiedUnionId = verifiedUnionId.trim();
    this.cloudAccountBinding = cloudAccountBindingForScope(this.currentScopeToken);
    this.startupSyncPending = true;
    this.moonlightCloudAvailable = false;
    this.rustDeskTunnelStorageReady = false;
    this.rustDeskTunnelTables = null;
    this.rustDeskTerminalPinStorageReady = false;
    this.rustDeskTerminalPins = null;
    this.unreadableSecretFields.clear();
    this.moonlightStorageReady = false;
    this.moonlightSchemaReceiptReady = false;
    this.moonlightCloudRegistrationError = '';
    this.forwardCompatibleSchemaLocalOnly = false;
    this.cloudDownloadActive = false;
    this.lastCloudFirstCompletedAtMs = 0;
    this.moonlightCloudApplyLease = null;
    this.moonlightRestoreActivationLease = null;
    this.indeterminateCloudSyncOperation = null;
    this.cryptoLifecycle.clearExclusiveOperation();
    this.lastSyncCryptoConflictDeferredTables.clear();
    this.cryptoWaitingTables.clear();
    this.cloudNetworkStrategyResetApplied = false;
    this.resetLastSyncDiagnostics();
    this.lastSyncFailureKind = 'none';
    // 初始化表级同步状态
    for (let i = 0; i < TABLES.length; i++) {
      this.tableStatus[TABLES[i]] = new TableSyncStatus();
    }
    const startupRecoveryVerification:
      boolean =
      this.startupRecoveryVerificationIo !==
        null;
    this.cloudRuntimeAdmissionReady = true;
    try {
      if (!startupRecoveryVerification) {
        if (context === null) {
          throw new Error(
            'CloudStore production initialization requires a context');
        }
      this.store = await this.rdbScopeSession.openStore(context, this.currentScopeToken.storeIdentity);
      this.currentLease = this.rdbScopeSession.nextLease(this.currentScopeToken);
      hilog.info(0x0001, 'CloudSync',
        "[DEBUG] 系统版本: " + deviceInfo.osFullName + ", RDB已创建");

      // P1-3 & P1-17 (D1) & D1 P0-2: Inspect existing canonical owner (including unstamped
      // 1.0.7/1.0.8 databases with foreign/local rows or foreign cryptoparams) BEFORE running
      // createTables() or writing any DDL/receipts so a foreign account's physical store is
      // NEVER mutated or registered for DISTRIBUTED_CLOUD.
      if (this.currentScopeToken.kind === 'huawei_account' &&
        this.currentScopeToken.storeIdentity === ACCOUNT_CLOUD_STORE_IDENTITY &&
        this.store !== null) {
        const storedOwner: string =
          this.canonicalHandoffArchive.readStoreMetadataValue(this.store, STORE_OWNER_SCOPE_KEY);
        let handoffSourceOwner: string = '';
        let unstampedConflict: boolean = false;
        if (storedOwner !== '' &&
          storedOwner !== this.currentScopeToken.ownerScopeId) {
          handoffSourceOwner = storedOwner;
        } else if (storedOwner === '') {
          const unstampedDisposition: string = this.canonicalHandoffArchive.inspectUnstampedCanonicalStoreOwner(
            context, this.store, this.currentScopeToken.ownerScopeId, verifiedUnionId);
          if (unstampedDisposition.indexOf('handoff:') === 0) {
            handoffSourceOwner = unstampedDisposition.slice('handoff:'.length);
          } else if (unstampedDisposition === 'conflict') {
            unstampedConflict = true;
          }
        }
        if (handoffSourceOwner !== '' || unstampedConflict) {
          const freshCanonicalStore: relationalStore.RdbStore | null =
            handoffSourceOwner !== ''
              ? await this.canonicalHandoffArchive.handoffCanonicalStoreFromPreviousOwner(
                  context, this.store, handoffSourceOwner,
                  this.currentScopeToken.ownerScopeId)
              : null;
          if (freshCanonicalStore !== null) {
            this.store = freshCanonicalStore;
            this.currentLease = this.rdbScopeSession.nextLease(this.currentScopeToken);
          } else {
            const fallbackIdentity: string =
              accountStoreIdentity(this.currentScopeToken.ownerScopeId);
            if (fallbackIdentity.length === 0) {
              throw new Error('account-scoped local store identity unavailable');
            }
            const foreignStore: relationalStore.RdbStore = this.store;
            this.store = null;
            this.currentLease = null;
            try { await this.rdbScopeSession.closeStore(foreignStore); } catch (_closeError) {
              hilog.warn(0x0001, 'CloudSync', 'E_SCOPE_FOREIGN_STORE_CLOSE_FAILED');
            }
            this.currentScopeToken.storeIdentity = fallbackIdentity;
            preserveAccountCompatibilityStore = true;
            this.currentScopeToken.cloudBindingState = 'blocked';
            this.lastScopeRebindFailure = 'identity_conflict';
            this.cloudAccountBinding =
              cloudAccountBindingForScope(this.currentScopeToken);
            // P1-3: Reset forward-compat / admission flags cleanly before opening fallback store.
            this.forwardCompatibleSchemaLocalOnly = false;
            this.cloudRuntimeAdmissionReady = true;
            this.store = await this.rdbScopeSession.openStore(context, fallbackIdentity);
            this.currentLease = this.rdbScopeSession.nextLease(this.currentScopeToken);
            hilog.warn(0x0001, 'CloudSync',
              '规范云库安全交接未通过，已回退到本地哈希作用域（云同步 fail-closed）');
          }
        }
      }
      await this.createTables();
      if (this.forwardCompatibleSchemaLocalOnly) {
        this.cloudRuntimeAdmissionReady = false;
      }
      this.currentScopeToken.schemaRevision = this.store.version;
      // D1 round-trip: if this account previously handed off remotedesktop.db
      // and has a verified archived store, restore it back into canonical now.
      if (this.currentScopeToken.kind === 'huawei_account' &&
        this.currentScopeToken.storeIdentity === ACCOUNT_CLOUD_STORE_IDENTITY &&
        this.store !== null) {
        const archiveRestoreOutcome: string = await this.canonicalHandoffArchive.restoreArchivedCanonicalStoreIfNeeded(
          context, this.store, this.currentScopeToken.ownerScopeId);
        if (archiveRestoreOutcome === 'failed') {
          throw new Error('returning account handoff archive restore failed');
        }
        if (archiveRestoreOutcome === 'forward_schema') {
          this.forwardCompatibleSchemaLocalOnly = true;
          this.cloudRuntimeAdmissionReady = false;
        }
        if (archiveRestoreOutcome === 'none' || archiveRestoreOutcome === 'restored') {
          this.deleteLocalMetadata(CANONICAL_RESTORE_PENDING_KEY);
        }
      }
      this.currentScopeToken = verifyAccountScopeCloudBinding(
        this.currentScopeToken, verifiedUnionId, platformProof);
      this.cloudAccountBinding =
        cloudAccountBindingForScope(this.currentScopeToken);
      if (this.currentScopeToken.kind === 'huawei_account' &&
        this.currentScopeToken.cloudBindingState === 'blocked') {
        throw new Error(
          'Account Kit scope or independent platform cloud identity does not match target binding');
      }
      if (!this.forwardCompatibleSchemaLocalOnly &&
        !this.verifyStoreIdentity()) {
        this.cloudRuntimeAdmissionReady = false;
      }
      if (!this.forwardCompatibleSchemaLocalOnly) {
        this.moonlightSchemaReceiptReady =
          this.writeMoonlightSchemaReceipt();
      if (!this.moonlightSchemaReceiptReady) {
        // The receipt belongs only to the optional Moonlight table. Keep the
        // existing account store and its eight deployed cloud tables usable;
        // Moonlight registration will retry this proof before it touches AGC.
        if (this.moonlightStorageReady) {
          this.moonlightCloudRegistrationError =
            'Moonlight local schema receipt unavailable';
        }
        hilog.warn(0x0001, 'CloudSync',
          'Moonlight schema receipt unavailable; optional cloud table disabled');
      }
      const migrator: LegacySharedStoreMigrator =
        LegacySharedStoreMigrator.getInstance();
      if (this.currentScopeToken.kind === 'huawei_account' &&
        this.currentScopeToken.storeIdentity === ACCOUNT_CLOUD_STORE_IDENTITY) {
        // remotedesktop.db == the canonical cloud target, so the legacy
        // self-migration is skipped; instead migrate the 1.0.9/1.0.10
        // account-scoped store into the canonical cloud store first, then
        // recover any pending download transaction carried over with it.
        try {
          await migrator.migrateAccountScopedStoreIfNeeded(
            context, this.store, this.currentScopeToken,
            verifiedUnionId);
        } catch (migrationError) {
          // The source store is the last durable copy after an earlier
          // canonical rollback. Never continue on a stale canonical snapshot:
          // AccountSessionCoordinator will open this exact-owner hashed store
          // as local-only, so login remains available without hiding edits.
          hilog.warn(0x0001, 'CloudSync',
            '旧账号作用域库迁移未完成，切回源库继续登录: ' +
            DataCrypto.errDetail(migrationError));
          throw new Error(DataCrypto.errDetail(migrationError));
        }
        try {
          const claimed:
            LegacySharedStoreMigrationResult =
            await migrator.claimLegacyRowsInPlace(
              this.store, this.currentScopeToken,
              verifiedUnionId);
          if (claimed.copiedRows > 0) {
            hilog.info(0x0001, 'CloudSync',
              '已认领 1.0.7/1.0.8 旧 owner 行数=' +
              claimed.copiedRows.toString());
          }
        } catch (claimError) {
          // In-place owner normalization is idempotent. Keep legacy rows
          // intact and retry later instead of making authentication depend on
          // the exact historical schema shape. Physical cloud registration is
          // paused because blank/legacy owners have not yet been proven safe.
          this.cloudRuntimeAdmissionReady = false;
          hilog.warn(0x0001, 'CloudSync',
            '旧 owner 行认领已延后，原数据保持不变且云传输暂停: ' +
            DataCrypto.errDetail(claimError));
        }
      } else if (!preserveAccountCompatibilityStore) {
        try {
          await migrator.migrateIfNeeded(
            context, this.store, this.currentScopeToken,
            verifiedUnionId,
            { targetStoreName: this.currentScopeToken.storeIdentity });
        } catch (migrationError) {
          // The isolated target store is already usable. Preserve the legacy
          // source for a later compatible retry and keep local account access.
          hilog.warn(0x0001, 'CloudSync',
            '兼容数据迁移已延后，本地数据域继续可用: ' +
            DataCrypto.errDetail(migrationError));
        }
      } else {
        // This is the exact-owner compatibility store selected after the
        // canonical attempt failed. It is authoritative local recovery state;
        // importing remotedesktop.db back into it could overwrite newer rows
        // with the stale canonical copy that just failed admission.
        hilog.info(0x0001, 'CloudSync',
          '账号兼容数据域保持原样，跳过 canonical 反向导入');
      }
      if (!(await this.recoverPendingCloudDownloadTransaction())) {
        // Prefer the current rows and atomically quarantine them before local
        // writes resume. If even that retirement cannot commit, keep the
        // account readable but close its mutation gate; a future whole-store
        // rollback must never erase newly accepted edits.
        const quarantined: boolean =
          this.quarantineUnrecoverableCloudDownloadTransaction();
        this.cloudRuntimeAdmissionReady = false;
        this.localMutationAdmissionReady = quarantined;
        hilog.warn(0x0001, 'CloudSync', quarantined
          ? '云下载事务无法回滚；当前本地数据已隔离并可继续保存'
          : '云下载事务无法回滚或隔离；账号保持可读，本地写入暂停');
      }
      try {
        this.migrateCryptoParamIdentity();
      } catch (cryptoMigrationError) {
        // Do not guess ownership of encryption material. Keep the rows and
        // local database available, but defer cloud registration until a
        // later compatible migration can prove the mapping.
        this.cloudRuntimeAdmissionReady = false;
        hilog.warn(0x0001, 'CloudSync',
          '密码参数兼容迁移已延后；本地数据保留，云传输暂停: ' +
          DataCrypto.errDetail(cryptoMigrationError));
      }
      try {
        const migratedRelays: number = this.migrateLegacyRelayJson();
        if (!legacyRelayMigrationCloudAdmissionAllowed(migratedRelays)) {
          this.cloudRuntimeAdmissionReady = false;
          hilog.warn(0x0001, 'CloudSync',
            '旧中继数据迁移未完成，原记录保持可读且云传输暂停');
        }
      } catch (relayMigrationError) {
        this.cloudRuntimeAdmissionReady = false;
        hilog.warn(0x0001, 'CloudSync',
          '旧中继数据迁移已延后，原记录保持可读且云传输暂停: ' +
          DataCrypto.errDetail(relayMigrationError));
      }
      try {
        await this.migrateLocalExtensions();
      } catch (extensionMigrationError) {
        this.cloudRuntimeAdmissionReady = false;
        hilog.warn(0x0001, 'CloudSync',
          '本地扩展迁移已延后，主数据继续可用且云传输暂停: ' +
          DataCrypto.errDetail(extensionMigrationError));
      }
      try {
        await this.migrateDeviceLocalHostTrust();
      } catch (trustMigrationError) {
        this.cloudRuntimeAdmissionReady = false;
        hilog.warn(0x0001, 'CloudSync',
          '设备信任数据迁移已延后，主机数据继续可用且云传输暂停: ' +
          DataCrypto.errDetail(trustMigrationError));
      }
      const connectTimeCredentialCleanup: number =
        this.stripRemoteHostConnectTimeCredentialsFromStorage();
      if (connectTimeCredentialCleanup < 0) {
        this.cloudRuntimeAdmissionReady = false;
        throw new Error('连接时输入的 RDP 凭据残留无法安全清除');
      }
      try {
        await this.migrateLegacyVncRecords();
      } catch (vncMigrationError) {
        hilog.warn(0x0001, 'CloudSync',
          '旧 VNC 数据迁移已延后，原记录保持不变: ' +
          DataCrypto.errDetail(vncMigrationError));
      }
      }
      const bootstrapMetadata:
        CloudMetadataReadResult =
        this.readLocalMetadataState(
          CLOUD_BOOTSTRAP_COMPLETED_KEY);
      if (!cloudMetadataBoundaryReadable(
        bootstrapMetadata)) {
        this.cloudRuntimeAdmissionReady = false;
        this.cloudBootstrapCompleted = false;
        hilog.warn(0x0001, 'CloudSync',
          '云启动元数据不可读；本地保存继续，云端稍后重新核对');
      } else {
        this.cloudBootstrapCompleted =
          bootstrapMetadata.state === 'present' &&
          bootstrapMetadata.value === '1';
      }
      // 本地库必须独立可用；云服务未开通或网络策略设置失败时仍要恢复缓存数据。
      this.initialized = true;
      this.syncSelection.init(context, this.currentScopeToken.ownerScopeId);
      hilog.info(0x0001, 'CloudSync',
        '启动同步选择=' +
        this.syncSelection.persistedSelectedBusinessTables().join(',') +
        ' Moonlight显式停止=' +
        this.syncSelection.moonlightCloudTableExplicitlyDisabled().toString());
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, false);
      this.vncSyncSelection.init(context, this.currentScopeToken.ownerScopeId);
      } else {
        // The detached verification store has no RDB and cannot proceed beyond
        // the production startup-recovery gate.
        this.initialized = true;
      }
      if (!this.forwardCompatibleSchemaLocalOnly && !this
        .retirePendingVncSelectionReenableTransaction()) {
        // The retired VNC scope transaction is cloud-only state. Keep the
        // account RDB usable and leave VNC upload fail-closed; it must never
        // invalidate a successful Account Kit login or disable other tables.
        hilog.error(0x0001, 'CloudSync',
          '遗留 VNC 选择事务隔离失败：账号继续可用，VNC 上传保持暂停');
      }
      if (startupRecoveryVerification) {
        return;
      }
      if (this.store === null ||
        this.currentLease === null) {
        throw new Error(
          'CloudStore startup state unavailable after VNC recovery');
      }
      const lease: AccountSessionLease =
        cloneAccountSessionLease(this.currentLease);
      if (!this.moonlightSyncSelection.init(lease, false)) {
        this.moonlightCloudAvailable = false;
        this.moonlightStorageReady = false;
        hilog.warn(0x0001, 'CloudSync',
          'Moonlight 选择状态暂不可用；仅停用 Moonlight 云镜像');
      }
      // A crash during a parameter pull must not let the lifecycle read the cloud's parameters.
      this.cryptoContractConflictUnsaved = false;
      await this.settleCryptoContractGuard();
      this.cryptoLifecycle.recoverAtStartup(lease, this.forwardCompatibleSchemaLocalOnly);
      const crypto: DataCrypto = DataCrypto.getInstance();
      crypto.init(this, lease, cryptoUnlockAttemptPersistence(this.appContext));
      if (!this.cryptoStateListenerBound) {
        this.cryptoStateListenerBound = true;
        crypto.onStateChange((ready: boolean, _configured: boolean): void => {
          if (!this.initialized) { return; }
          // Models may currently contain either decrypted values or locked-state
          // redactions. Reload them once from RDB for the new DEK state.
          this.cryptoLifecycle.rememberStatus(this.getCryptoStatus());
          if (!this.suppressCryptoStateSnapshot) {
            this.notifyDataSnapshotChanged(ready ? 'crypto_unlock' : 'crypto_lock');
          }
          if (ready) {
            this.settlePendingCryptoWaitingTablesOnUnlock();
            CloudSyncCoordinator.getInstance().retryAfterCryptoUnlock(
              (table: string): boolean => this.nativeFirstTableIsSafe(table));
          }
        });
      }
      this.restoreCryptoWaitingTables();
      const settledEmptySnapshots: string[] = this.resumeEmptySnapshotSettlements(lease);
      const coordinatorBound: boolean = CloudSyncCoordinator.getInstance().bind(
        lease,
        this.cloudAccountBinding,
        (table: string, direction: CloudSyncDirection, label: string): Promise<boolean> =>
          this.executeSyncTable(table, direction, label),
        (tables: string[], source?: CloudSyncSource): void => { this.notifyCloudDataApplied(tables, source); },
        this.coordinatorHooks()
      );
      if (!coordinatorBound) {
        throw new Error('CloudSyncCoordinator refused account lease');
      }
      CloudSyncCoordinator.getInstance().finishRecoveredEmptySnapshotTables(settledEmptySnapshots);
      // A physical distributed table is the platform sync boundary. Never
      // register a shared/unbound store: SQL row filters cannot constrain what
      // setDistributedTables/cloudSync publishes for another account.
      if (cloudRuntimeRegistrationAdmissionAllowed(
        this.cloudRuntimeAdmissionReady,
        this.forwardCompatibleSchemaLocalOnly,
        this.localMutationAdmissionReady,
        CloudSyncCoordinator.getInstance()
          .isDurabilityDegradedLocalOnly()) &&
        AppCloneContext.getInstance().cloudSyncAllowed() &&
        cloudDistributedRegistrationAllowed(this.cloudAccountBinding)) {
        try {
          await this.cloudSyncExecutor.registerBaseline(this.store);
          hilog.info(0x0001, 'CloudSync',
            'setDistributedTables 成功 — 云同步已生效');
          this.cloudAvailable = true;
          if (moonlightCloudSchemaProvisioned() &&
              this.syncSelection.persistedSelectedBusinessTables()
            .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0) {
            await this.registerMoonlightDistributedTable(
              this.store, lease);
          }
        } catch (e) {
          const be: BusinessError = e as BusinessError;
          hilog.error(0x0001, 'CloudSync',
            "setDistributedTables 失败! code=" + be.code.toString() + " msg=" + be.message);
          this.cloudAvailable = false;
          this.moonlightCloudAvailable = false;
          this.syncSelection.setRuntimeTableAvailable(
            MOONLIGHT_CLOUD_TABLE, false);
          this.cloudServiceGuidanceNeeded = this.errorRequiresCloudServiceGuidance(be);
          this.lastError = 'setDistributedTables: code=' + be.code.toString() + ' msg=' + be.message;
        }
        // 恢复系统默认网络策略，同时清理老版本持久化在 datamgr_service 中的「仅 Wi-Fi」限制，
        // 避免鸿蒙 PC 有线以太网或蜂窝网络被 ProgressCode.BLOCKED_BY_NETWORK_STRATEGY (7) 拦截。
        await this.resetCloudNetworkStrategy();
      } else {
        this.cloudAvailable = false;
        this.moonlightCloudAvailable = false;
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
        this.cloudServiceGuidanceNeeded = false;
        this.lastError = AppCloneContext.getInstance().isLocalOnly()
          ? AppCloneContext.getInstance().snapshot().statusText + '，云同步已关闭'
          : !this.cloudRuntimeAdmissionReady
            ? '兼容恢复尚未完成，本地数据可正常保存，云同步稍后重试'
          : CLOUD_LIFECYCLE_BLOCKED_REASON;
        hilog.warn(0x0001, 'CloudSync',
          AppCloneContext.getInstance().isLocalOnly()
            ? '本地安全模式：未注册分布式云表'
            : '云同步已按安全策略暂停：账号作用域与独立物理库尚未完成验证');
      }
      // Resume only this owner's durable Moonlight deletion checkpoint. A
      // pending upload is deferred by the coordinator until bootstrap is safe;
      // an already-uploaded checkpoint can finish selection cleanup now.
      this.resumeMoonlightCloudDeletion(lease);
      hilog.info(0x0001, 'CloudSync', 'CloudStore 初始化完成');
      hilog.info(0x0001, 'CloudSync',
        '物理数据域=' + this.currentScopeToken.storeIdentity +
        ' generation=' + this.currentScopeToken.generation.toString());
      hilog.info(0x0001, 'CloudSync', "旧版兼容分布式表: " +
        CORE_CLOUD_TABLES.join(',') + ", autoSync=false (应用显式协调)");
      hilog.info(0x0001, 'CloudSync', '可选 Moonlight 云表=' +
        this.moonlightCloudAvailable.toString());
      // Row counts are diagnostics only; querying every table here sat on the cold-start path
      // (once for the device-local scope and again for the account scope). Call debugDump() on demand.
      // 订阅云端数据变更 (事件驱动, 替代定时轮询)
      if (this.cloudAvailable) {
        this.subscribeCloudChanges();
      }
      // 初始化加密状态追踪
      this.cryptoLifecycle.rememberStatus(this.getCryptoStatus());
      if (this.cloudAvailable) {
        hilog.info(0x0001, 'CloudSync',
          '云空间同步已就绪 — 请确认两台设备"设置→华为账号"为同一账号');
      }
    } catch (err) {
      const detail: string = DataCrypto.errDetail(err);
      if (detail.indexOf(
        ACCOUNT_SCOPED_SOURCE_CHANGED_ERROR) >= 0) {
        this.lastScopeRebindFailure = 'source_changed';
      } else if (this.lastScopeRebindFailure === 'none') {
        this.lastScopeRebindFailure =
          this.currentScopeToken.cloudBindingState === 'blocked'
            ? 'identity_conflict' : 'transient';
      }
      this.initialized = false;
      this.cloudAvailable = false;
      this.mutationGateOpen = false;
      this.cryptoLifecycle.clearExclusiveOperation();
      const failedStore: relationalStore.RdbStore | null = this.store;
      const failedLease: AccountSessionLease | null = this.currentAccountLease();
      const coordinator: CloudSyncCoordinator = CloudSyncCoordinator.getInstance();
      if (failedLease !== null &&
        accountSessionLeaseEquals(coordinator.currentAccountLease(), failedLease)) {
        await coordinator.dispose(failedLease);
      }
      this.store = null;
      this.currentLease = null;
      if (failedStore !== null) {
        try { await this.rdbScopeSession.closeStore(failedStore); } catch (_closeError) {
          hilog.warn(0x0001, 'CloudSync', 'E_SCOPE_FAILED_STORE_CLOSE_FAILED');
        }
      }
      hilog.error(0x0001, 'CloudSync', "初始化失败: " + detail);
    }
  }

  /** 注册云端数据变更回调 (供 Service 层使用) */
  onCloudChange(callback: (reason: CloudSnapshotChangeReason) => void): void {
    this.onChangeCallbacks.push(callback);
  }

  /** 注册加密重置回调 (供 Service 层使用, 重置时清空内存数据) */
  onCryptoReset(callback: () => void): void {
    this.onCryptoResetCallbacks.push(callback);
  }

  /** Notify local VNC owners after the initiating device completes a reset. */
  notifyCryptoReset(): void {
    const callbacks: Array<() => void> = this.onCryptoResetCallbacks.slice();
    for (let i = 0; i < callbacks.length; i++) {
      try { callbacks[i](); } catch (err) {
        hilog.warn(0x0001, 'CloudSync', '[CloudStore] crypto reset listener failed: ' + safeError(err));
      }
    }
  }

  private notifyDataSnapshotChanged(reason: CloudSnapshotChangeReason = 'cloud_event'): void {
    const callbacks: Array<(reason: CloudSnapshotChangeReason) => void> = this.onChangeCallbacks.slice();
    for (let i = 0; i < callbacks.length; i++) {
      try { callbacks[i](reason); } catch (err) {
        hilog.warn(0x0001, 'CloudSync', '[CloudStore] data listener failed: ' + safeError(err));
      }
    }
  }

  /** 订阅云空间数据变更事件 (系统级推送, 替代轮询) */
  private subscribeCloudChanges(): void {
    if (!this.store || this.currentLease === null) { return; }
    const callbackStore: relationalStore.RdbStore = this.store;
    const callbackLease: AccountSessionLease =
      cloneAccountSessionLease(this.currentLease);
    try {
      const observer = (accounts: Array<string>): void => {
        if (this.store !== callbackStore || !this.isLeaseCurrent(callbackLease)) {
          hilog.warn(0x0001, 'CloudSync',
            '忽略旧账号物理库的迟到 dataChange 回调 generation=' +
            callbackLease.generation.toString());
          return;
        }
        // HarmonyOS emits SUBSCRIBE_TYPE_CLOUD dataChange while this same
        // store is applying a cloud-first transfer. Feeding that callback
        // straight back into requestCloudEventPull() creates a self-sustaining
        // pull loop. Besides wasting I/O, the loop keeps the local mutation
        // gate closed and makes otherwise valid host saves fail. The external
        // event that started the transfer is observed before this flag opens;
        // only the transfer's own materialization callbacks are suppressed.
        if (!cloudDataChangeShouldRequestPull(
          this.cloudDownloadActive,
          this.indeterminateCloudSyncOperation !== null,
          Date.now(), this.lastCloudFirstCompletedAtMs)) {
          hilog.info(0x0001, 'CloudSync',
            '忽略当前 cloud-first 应用产生的 dataChange 回调');
          return;
        }
        this.lastSyncTime = Date.now();
        hilog.info(0x0001, 'CloudSync',
          '云端数据变更: ' + accounts.length.toString() + ' 个账号, 进入串行 cloud-first 拉取');
        CloudSyncCoordinator.getInstance().requestCloudEventPull()
          .then((result: CloudSyncOperationResult): void => {
            if (!this.isLeaseCurrent(callbackLease)) { return; }
            if (!result.ok) {
              hilog.warn(0x0001, 'CloudSync',
                '云端变更拉取未完成 failure=' + result.failureKind);
            }
          });
      };
      this.cloudChangeObserver = observer;
      callbackStore.on('dataChange',
        relationalStore.SubscribeType.SUBSCRIBE_TYPE_CLOUD,
        observer
      );
      hilog.info(0x0001, 'CloudSync', '已订阅云空间数据变更事件');
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        "订阅云空间变更失败: " + JSON.stringify(err));
    }
  }

  /** 取消订阅云空间数据变更 */
  unsubscribeCloudChanges(): void {
    if (!this.store || this.cloudChangeObserver === null) { return; }
    try {
      this.store.off('dataChange',
        relationalStore.SubscribeType.SUBSCRIBE_TYPE_CLOUD,
        this.cloudChangeObserver
      );
      this.cloudChangeObserver = null;
      hilog.info(0x0001, 'CloudSync', '已取消订阅云空间数据变更');
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        "取消订阅失败: " + JSON.stringify(err));
    }
  }

  /** 成功本地写入后的自动推送统一进入协调器。 */
  pushTable(table: string): void {
    if (table === VNC_CLOUD_TABLE) {
      if (!this.localMutationAllowed() || this.automaticPushSuppressed || !this.isCloudAvailable()) {
        return;
      }
      CloudSyncCoordinator.getInstance().requestVncTableAutomaticPush();
      return;
    }
    if (!this.localMutationAllowed() || this.automaticPushSuppressed || this.syncableTables().indexOf(table) < 0) {
      return;
    }
    if (!this.isCloudAvailable()) {
      hilog.warn(0x0001, 'CloudSync', 'pushTable 跳过: 云同步不可用 table=' + table);
      return;
    }
    CloudSyncCoordinator.getInstance().requestAutomaticPush(table);
  }

  /** Explicit crypto-reset path; intentionally bypasses VNC scope filtering. */
  pushVncResetTable(): void {
    if (!this.localMutationAllowed() || this.automaticPushSuppressed || !this.isCloudAvailable()) {
      return;
    }
    CloudSyncCoordinator.getInstance().requestVncTableAutomaticPush(true);
  }

  /** 兼容服务层调用；所有启动/恢复拉取都由协调器合并。 */
  pullNowAsync(): Promise<boolean> {
    if (!this.isCloudAvailable()) { return Promise.resolve(false); }
    return CloudSyncCoordinator.getInstance().requestStartupPull()
      .then((result): boolean => result.ok);
  }

  /** 手动触发拉取 (fire-and-forget, 内部用) */
  pullNow(): void {
    this.pullNowAsync(); // fire Promise, 不 await
  }

  /** 用户确认后覆盖云端：强制本地优先，并等待每个表完成。 */
  async uploadAllToCloud(releaseResetBlock: boolean = false): Promise<boolean> {
    const result: CloudSyncOperationResult =
      await this.uploadAllToCloudResult([], releaseResetBlock);
    return result.ok;
  }

  async uploadAllToCloudResult(
    resolvingEmptySnapshotTables: string[] = [],
    releaseResetBlock: boolean = false
  ): Promise<CloudSyncOperationResult> {
    const emptyFailure: CloudSyncOperationResult = {
      ok: false,
      source: 'manualUpload',
      tables: [],
      failedTables: this.syncableTables(),
      rollbackFailed: false,
      failureKind: 'cloud_service'
    };
    if (!this.isCloudAvailable()) {
      hilog.warn(0x0001, 'CloudSync', 'manual upload blocked: account-scoped cloud store unavailable');
      this.resetLastSyncDiagnostics();
      this.lastSyncFailureKind = 'cloud_service';
      return emptyFailure;
    }
    if (!this.hasAnyBusinessRows() &&
      !this.requiresRestoreDirectionDecision() &&
      resolvingEmptySnapshotTables.length === 0) {
      hilog.warn(0x0001, 'CloudSync', 'manual upload blocked: local business tables are empty');
      this.resetLastSyncDiagnostics();
      this.lastSyncFailureKind = 'cloud_service';
      return emptyFailure;
    }
    this.resetLastSyncDiagnostics();
    const prevRelease: boolean = this.activeManualReleaseResetUpload;
    if (releaseResetBlock) {
      this.activeManualReleaseResetUpload = true;
    }
    let result: CloudSyncOperationResult;
    try {
      result = await CloudSyncCoordinator.getInstance()
        .requestManualUpload(resolvingEmptySnapshotTables, releaseResetBlock);
    } finally {
      this.activeManualReleaseResetUpload = prevRelease;
    }
    this.applyOperationDiagnostics(result);
    hilog.info(0x0001, 'CloudSync',
      'manual upload result ok=' + result.ok.toString() +
      ' tables=' + result.tables.join(',') +
      ' failed=' + result.failedTables.join(',') +
      ' kind=' + result.failureKind +
      ' rollbackFailed=' + result.rollbackFailed.toString());
    return result;
  }

  /** 启动恢复或用户确认下载：强制云端优先，避免空白本地库覆盖云端。 */
  async downloadAllFromCloud(): Promise<boolean> {
    const result = await this.downloadAllFromCloudResult();
    return result.ok;
  }

  async downloadAllFromCloudResult(): Promise<CloudSyncOperationResult> {
    if (!this.isCloudAvailable()) {
      this.resetLastSyncDiagnostics();
      this.lastSyncFailureKind = 'cloud_service';
      return {
        ok: false,
        source: 'manualDownload',
        tables: this.syncableTables(),
        failedTables: this.syncableTables(),
        rollbackFailed: false,
        failureKind: 'cloud_service'
      };
    }
    this.resetLastSyncDiagnostics();
    const result: CloudSyncOperationResult =
      await CloudSyncCoordinator.getInstance()
        .requestManualDownload();
    this.applyOperationDiagnostics(result);
    return result;
  }

  syncableTables(): string[] {
    return this.syncSelection.effectiveTables();
  }

  private readLastSyncedNonEmptyCount(table: string): number {
    if (!this.store || table === '') { return 0; }
    const raw: string = this.readLocalMetadata(LAST_SYNCED_NONEMPTY_PREFIX + table);
    const parsed: number = Number(raw || '0');
    return Number.isFinite(parsed) && parsed > 0 ? Math.floor(parsed) : 0;
  }

  /** Show only protected physical business tables currently admitted for sync. */
  emptySnapshotProtectedTables(): string[] {
    return this.syncSelection.selectedBusinessTables().filter((table: string): boolean => {
      const marker: string = this.readLocalMetadata(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table);
      return marker !== '' && marker !== '0';
    });
  }

  captureEmptySnapshotConfirmation(displayedTables: string[]): EmptySnapshotConfirmation | null {
    const lease: AccountSessionLease | null = this.currentAccountLease();
    if (lease === null || !this.isLeaseCurrent(lease)) { return null; }
    const selected: string[] = this.syncSelection.selectedBusinessTables();
    const targets: EmptySnapshotTarget[] = [];
    for (let i = 0; i < displayedTables.length; i++) {
      const table: string = displayedTables[i];
      const marker: string = this.readLocalMetadata(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table);
      if (selected.indexOf(table) < 0 || marker === '' || marker === '0') { return null; }
      if (!targets.some((target: EmptySnapshotTarget): boolean => target.table === table)) {
        targets.push({ table, protectionVersion: marker });
      }
    }
    if (targets.length === 0) { return null; }
    // VNC and Moonlight both use a dependency-complete logical projection
    // today. Their physical table is the smallest admissible write scope.
    return { lease, selectionRevision: this.syncSelection.revision(), targets };
  }

  captureEmptySnapshotRecoveryReview(displayedTables: string[]): EmptySnapshotRecoveryReview | null {
    const confirmation: EmptySnapshotConfirmation | null = this.captureEmptySnapshotConfirmation(displayedTables);
    if (confirmation === null) { return null; }
    const items: EmptySnapshotReviewItem[] = [];
    for (const target of confirmation.targets) {
      try {
        const receipt: EmptySnapshotReceipt | null = this.readEmptySnapshotReceipt(target.table, confirmation.lease);
        if (receipt !== null && receipt.phase === 'started' &&
            receipt.protectionVersion === target.protectionVersion &&
            this.emptySnapshotTerminals.readTerminalProof(confirmation.lease, receipt) === 'unknown') {
          items.push({
            table: target.table, operationId: receipt.id, direction: receipt.direction,
            protectionVersion: target.protectionVersion
          });
        }
      } catch (_error) {
        hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_REVIEW_READ_FAILED');
      }
    }
    return items.length > 0 ? { lease: confirmation.lease, selectionRevision: confirmation.selectionRevision, items } : null;
  }

  /** User verified the external result or chose to retain current local data.
   * This retires only the incomplete request. It applies no data or transfer. */
  completeEmptySnapshotRecoveryReview(review: EmptySnapshotRecoveryReview): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    const lease: AccountSessionLease = review.lease;
    if (store === null || !this.isLeaseCurrent(lease) || this.forwardCompatibleSchemaLocalOnly ||
        this.syncSelection.revision() !== review.selectionRevision || review.items.length === 0 ||
        this.emptySnapshotResolutionLease !== null || this.indeterminateCloudSyncOperation !== null ||
        this.cloudDownloadActive || this.localRestoreActive || this.localRestorePending) { return false; }
    const selected: string[] = this.syncSelection.selectedBusinessTables();
    const receipts: EmptySnapshotReceipt[] = [];
    try {
      for (const item of review.items) {
        if (selected.indexOf(item.table) < 0 ||
            !this.localMetadataValueMatches(EMPTY_SNAPSHOT_PROTECTED_PREFIX + item.table, item.protectionVersion)) {
          return false;
        }
        const receipt: EmptySnapshotReceipt | null = this.readEmptySnapshotReceipt(item.table, lease);
        if (receipt === null || receipt.phase !== 'started' || receipt.id !== item.operationId ||
            receipt.direction !== item.direction || receipt.protectionVersion !== item.protectionVersion ||
            this.emptySnapshotTerminals.readTerminalProof(lease, receipt) !== 'unknown') { return false; }
        receipt.phase = 'reviewed';
        receipts.push(receipt);
      }
      store.beginTransaction();
      for (const receipt of receipts) {
        if (!this.writeLocalMetadata(EMPTY_SNAPSHOT_RECEIPT_PREFIX + receipt.table, JSON.stringify(receipt))) {
          throw new Error('empty snapshot review write failed');
        }
      }
      this.commitTrackedTransaction();
      return receipts.every((receipt: EmptySnapshotReceipt): boolean =>
        this.localMetadataValueMatches(EMPTY_SNAPSHOT_RECEIPT_PREFIX + receipt.table, JSON.stringify(receipt)));
    } catch (_error) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      return false;
    }
  }

  async resolveEmptySnapshotKeepLocalUpload(
    confirmation: EmptySnapshotConfirmation | null
  ): Promise<boolean> {
    return (await this.resolveEmptySnapshot(confirmation, 'nativeFirst')).ok;
  }

  async resolveEmptySnapshotAcceptCloudEmpty(
    confirmation: EmptySnapshotConfirmation | null
  ): Promise<boolean> {
    return (await this.resolveEmptySnapshot(confirmation, 'cloudFirst')).ok;
  }

  private emptySnapshotResult(
    direction: CloudSyncDirection, table: string,
    failureKind: CloudSyncFailureKind, rollbackFailed: boolean = false
  ): CloudSyncOperationResult {
    return {
      ok: failureKind === 'none' && !rollbackFailed,
      source: direction === 'nativeFirst' ? 'manualUpload' : 'manualDownload',
      tables: table === '' ? [] : [table],
      failedTables: failureKind === 'none' || table === '' ? [] : [table],
      rollbackFailed,
      failureKind
    };
  }

  private async resolveEmptySnapshot(
    confirmation: EmptySnapshotConfirmation | null, direction: CloudSyncDirection
  ): Promise<CloudSyncOperationResult> {
    const changed: CloudSyncOperationResult =
      this.emptySnapshotResult(direction, '', 'empty_snapshot_changed');
    if (confirmation === null || !this.emptySnapshotSelectionCurrent(confirmation) ||
        accountSessionLeaseEquals(this.emptySnapshotResolutionLease, confirmation.lease)) {
      this.applyOperationDiagnostics(changed);
      return changed;
    }
    if (!this.isCloudAvailable()) {
      const unavailable: CloudSyncOperationResult =
        this.emptySnapshotResult(direction, '', 'cloud_service');
      this.applyOperationDiagnostics(unavailable);
      return unavailable;
    }
    const targets: EmptySnapshotTarget[] = confirmation.targets.map(
      (target: EmptySnapshotTarget): EmptySnapshotTarget => ({
        table: target.table, protectionVersion: target.protectionVersion
      }));
    const captured: EmptySnapshotConfirmation = {
      lease: cloneAccountSessionLease(confirmation.lease),
      selectionRevision: confirmation.selectionRevision,
      targets
    };
    this.emptySnapshotResolutionLease = captured.lease;
    try {
      const result: CloudSyncOperationResult = await CloudSyncCoordinator.getInstance()
        .requestEmptySnapshotResolution(captured.lease, direction,
          targets.map((target: EmptySnapshotTarget): string => target.table), {
            isCurrent: (): boolean => this.emptySnapshotSelectionCurrent(captured),
            runTable: (table: string): Promise<CloudSyncOperationResult> =>
              this.resolveEmptySnapshotTable(captured, direction, table)
          });
      if (this.isLeaseCurrent(captured.lease)) { this.applyOperationDiagnostics(result); }
      return result;
    } finally {
      if (this.emptySnapshotResolutionLease === captured.lease) {
        this.emptySnapshotResolutionLease = null;
      }
    }
  }

  private emptySnapshotSelectionCurrent(confirmation: EmptySnapshotConfirmation): boolean {
    return this.isLeaseCurrent(confirmation.lease) &&
      confirmation.selectionRevision === this.syncSelection.revision();
  }

  private readEmptySnapshotReceipt(table: string, lease: AccountSessionLease): EmptySnapshotReceipt | null {
    return this.emptySnapshotTerminals.readEmptySnapshotReceipt(table, lease);
  }

  private emptySnapshotReceiptBlocks(table: string): boolean {
    const lease: AccountSessionLease | null = this.currentLease;
    if (lease === null) { return true; }
    try {
      const receipt: EmptySnapshotReceipt | null = this.readEmptySnapshotReceipt(table, lease);
      return receipt !== null && (receipt.phase === 'started' || receipt.phase === 'acknowledged');
    } catch (_error) {
      return true;
    }
  }

  private emptySnapshotBlocksAutomaticSync(table: string): boolean {
    const marker: CloudMetadataReadResult =
      this.readLocalMetadataState(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table);
    return marker.state === 'error' ||
      (marker.state === 'present' && marker.value !== '' && marker.value !== '0') ||
      this.emptySnapshotReceiptBlocks(table);
  }

  private async resolveEmptySnapshotTable(
    confirmation: EmptySnapshotConfirmation, direction: CloudSyncDirection, table: string
  ): Promise<CloudSyncOperationResult> {
    const lease: AccountSessionLease = confirmation.lease;
    const target: EmptySnapshotTarget | undefined = confirmation.targets.find(
      (candidate: EmptySnapshotTarget): boolean => candidate.table === table);
    if (target === undefined || !this.emptySnapshotSelectionCurrent(confirmation) ||
        !this.localMetadataValueMatches(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table, target.protectionVersion)) {
      return this.emptySnapshotResult(direction, table, 'empty_snapshot_changed');
    }
    let receipt: EmptySnapshotReceipt | null;
    try {
      receipt = this.readEmptySnapshotReceipt(table, lease);
    } catch (_error) {
      return this.emptySnapshotResult(direction, table, 'unknown');
    }
    if (receipt !== null && receipt.phase === 'started') {
      receipt = this.recoverEmptySnapshotTerminal(lease, receipt);
    }
    if (receipt !== null && receipt.phase === 'started') {
      if (receipt.direction === 'cloudFirst') {
        const restored: boolean = this.rollbackEmptySnapshotDownload(lease, receipt);
        return this.emptySnapshotResult(direction, table, restored
          ? 'empty_snapshot_changed' : 'empty_snapshot_unverified');
      }
      return this.emptySnapshotResult(direction, table,
        this.emptySnapshotTerminals.readTerminalProof(lease, receipt) === 'unknown' ? 'empty_snapshot_unverified' : 'empty_snapshot_finalize');
    }
    if (receipt !== null && receipt.phase === 'acknowledged') {
      if (receipt.protectionVersion !== target.protectionVersion) {
        return this.emptySnapshotResult(direction, table, 'empty_snapshot_changed');
      }
      return this.finishEmptySnapshotReceipt(lease, receipt, direction);
    }
    if (direction === 'nativeFirst' && this.cryptoResetUploadBlocked(table)) {
      return this.emptySnapshotResult(direction, table, 'crypto_reset_pending');
    }
    const visible: number = this.countVisibleTableRows(table);
    if (visible < 0) { return this.emptySnapshotResult(direction, table, 'unknown'); }
    receipt = {
      version: 1,
      id: util.generateRandomUUID(),
      ownerScopeId: lease.ownerScopeId,
      storeIdentity: lease.storeIdentity,
      table,
      protectionVersion: target.protectionVersion,
      direction,
      coveredRevision: this.pendingMutationTableRevisions()[table] || 0,
      watermark: direction === 'cloudFirst' ? '0' : (visible > 0 ? visible.toString() : ''),
      lifecycleRevision: this.emptySnapshotLifecycleRevision(),
      phase: 'started'
    };
    const download: boolean = direction === 'cloudFirst';
    if (!this.beginEmptySnapshotAttempt(lease, receipt)) {
      return this.emptySnapshotResult(direction, table, 'unknown');
    }
    let transferred: boolean = false;
    try {
      transferred = await this.executeSyncTable(
        table, direction, download ? 'manualDownload' : 'manualUpload', true);
    } catch (_error) {
      this.lastSyncFailureKind = 'unknown';
    }
    if (!this.isLeaseCurrent(lease)) {
      return this.emptySnapshotResult(direction, table, 'empty_snapshot_changed');
    }
    if (!transferred) {
      const failure: CloudSyncFailureKind = this.lastSyncFailureKind;
      if (failure === 'indeterminate') { return this.emptySnapshotResult(direction, table, failure); }
      if (download) {
        if (!this.recordEmptySnapshotRollbackGuard(lease, receipt) ||
            !this.rollbackEmptySnapshotDownload(lease, receipt)) {
          // The platform has stopped. A pending rollback is table-local and
          // is only replayable while the persisted full-table witness matches.
          return this.emptySnapshotResult(direction, table, 'empty_snapshot_unverified');
        }
      } else if (failure !== 'empty_snapshot_unverified') {
        this.recordEmptySnapshotTerminal(lease, receipt, 'failed');
      }
      return this.emptySnapshotResult(direction, table, failure === 'none' ? 'unknown' : failure);
    }

    // Record the terminal outcome separately from local settlement. An
    // acknowledged pull keeps its scoped before-image until settlement commits.
    if (!this.recordEmptySnapshotTerminal(lease, receipt, 'acknowledged')) {
      return this.emptySnapshotResult(direction, table, 'empty_snapshot_finalize');
    }
    if (!this.emptySnapshotSelectionCurrent(confirmation)) {
      return this.emptySnapshotResult(direction, table, 'empty_snapshot_changed');
    }
    return this.finishEmptySnapshotReceipt(lease, receipt, direction);
  }

  private emptySnapshotOverlayTable(table: string): string {
    if (table === MOONLIGHT_CLOUD_TABLE) { return MOONLIGHT_LOCAL_TABLE; }
    return table === VNC_CLOUD_TABLE ? VNC_LOCAL_TABLE : '';
  }

  private beginEmptySnapshotAttempt(lease: AccountSessionLease, receipt: EmptySnapshotReceipt): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null || !this.isLeaseCurrent(lease)) { return false; }
    const table: string = receipt.table;
    const key: string = EMPTY_SNAPSHOT_RECEIPT_PREFIX + table;
    const beforeImageKey: string = EMPTY_SNAPSHOT_BEFORE_IMAGE_PREFIX + table;
    const encoded: string = JSON.stringify(receipt);
    let checkpoint: string = '';
    try {
      if (receipt.direction === 'cloudFirst') {
        const beforeImage: EmptySnapshotBeforeImage = this.readEmptySnapshotImage(receipt, false);
        const envelope: CloudDownloadTransactionEnvelope | null =
          cloudDownloadTransactionEnvelope('manual_download', lease.ownerScopeId, lease.storeIdentity,
            lease.generation, JSON.stringify(beforeImage));
        if (envelope === null) { return false; }
        checkpoint = JSON.stringify(envelope);
      }
      store.beginTransaction();
      if (!this.writeLocalMetadata(key, encoded) ||
          (checkpoint !== '' && (!this.writeLocalMetadata(beforeImageKey, checkpoint) ||
            !this.deleteLocalMetadata(EMPTY_SNAPSHOT_ROLLBACK_GUARD_PREFIX + table)))) {
        throw new Error('empty snapshot before-image write failed');
      }
      this.commitTrackedTransaction();
      return this.localMetadataValueMatches(key, encoded) &&
        (checkpoint === '' || (this.localMetadataValueMatches(beforeImageKey, checkpoint) &&
          cloudMetadataAbsentProven(this.readLocalMetadataState(EMPTY_SNAPSHOT_ROLLBACK_GUARD_PREFIX + table))));
    } catch (_error) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      return false;
    }
  }

  private readEmptySnapshotRows(
    store: relationalStore.RdbStore, table: string, witness: boolean
  ): Array<relationalStore.ValuesBucket> {
    const rows: Array<relationalStore.ValuesBucket> =
      this.emptySnapshotRows.readStoreTableRowSnapshot(store, table, undefined, true);
    const deletedFlag: string = relationalStore.Field.DELETED_FLAG_FIELD;
    const captured: Array<relationalStore.ValuesBucket> = [];
    for (const row of rows) {
      if (!witness && row[deletedFlag] !== 0) {
        // The client cannot faithfully recreate the platform's soft-delete record.
        throw new Error('empty snapshot cannot capture a platform tombstone');
      }
      const values: relationalStore.ValuesBucket = {};
      for (const column of Object.keys(row)) {
        if (row[column] instanceof Uint8Array) {
          throw new Error('empty snapshot cannot serialize a binary column');
        }
        if (witness || column !== deletedFlag) { values[column] = row[column]; }
      }
      captured.push(values);
    }
    return captured;
  }

  private readEmptySnapshotImage(receipt: EmptySnapshotReceipt, witness: boolean): EmptySnapshotBeforeImage {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) { throw new Error('empty snapshot store unavailable'); }
    const table: string = receipt.table;
    const overlay: string = this.emptySnapshotOverlayTable(table);
    return {
      version: 2,
      operationId: receipt.id,
      cloudRows: this.readEmptySnapshotRows(store, table, witness),
      localRows: overlay === '' ? [] : this.readEmptySnapshotRows(store, overlay, witness)
        .filter((row: relationalStore.ValuesBucket): boolean => row['userid'] === receipt.ownerScopeId),
      journalRows: this.readEmptySnapshotRows(store, LOCAL_MUTATION_JOURNAL_TABLE, witness)
        .filter((row: relationalStore.ValuesBucket): boolean =>
          row['tablename'] === table || (overlay !== '' && row['tablename'] === overlay)),
      cryptoWaiting: this.cryptoWaitingTables.has(table)
    };
  }

  private emptySnapshotRowsStamp(rows: Array<relationalStore.ValuesBucket>): string {
    const encoded: string[] = [];
    for (const row of rows) {
      const fields: string[] = [];
      for (const column of Object.keys(row).sort()) {
        fields.push(JSON.stringify(column) + ':' + JSON.stringify(row[column]));
      }
      encoded.push(JSON.stringify(fields));
    }
    return JSON.stringify(encoded.sort());
  }

  private emptySnapshotRollbackWitness(receipt: EmptySnapshotReceipt): string {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) { throw new Error('empty snapshot store unavailable'); }
    const image: EmptySnapshotBeforeImage = this.readEmptySnapshotImage(receipt, true);
    const extensions: Array<relationalStore.ValuesBucket> = this.readEmptySnapshotRows(store, 'localextensions', true)
      .filter((row: relationalStore.ValuesBucket): boolean => row['tablename'] === receipt.table);
    const revisions: Record<string, number> = this.pendingMutationTableRevisions();
    const overlay: string = this.emptySnapshotOverlayTable(receipt.table);
    const fields: string[] = [
      receipt.ownerScopeId, receipt.storeIdentity, receipt.id, receipt.table,
      this.emptySnapshotRowsStamp(image.cloudRows),
      this.emptySnapshotRowsStamp(image.localRows),
      this.emptySnapshotRowsStamp(image.journalRows),
      this.emptySnapshotRowsStamp(extensions),
      image.cryptoWaiting.toString(),
      (revisions[receipt.table] || 0).toString(), (revisions[overlay] || 0).toString()
    ];
    return receipt.id + '|' + localBackupSha256(JSON.stringify(fields));
  }

  /** Only the live terminal callback can establish a rollback witness. */
  private recordEmptySnapshotRollbackGuard(lease: AccountSessionLease, receipt: EmptySnapshotReceipt): boolean {
    if (!this.isLeaseCurrent(lease) || receipt.direction !== 'cloudFirst') { return false; }
    const key: string = EMPTY_SNAPSHOT_ROLLBACK_GUARD_PREFIX + receipt.table;
    try {
      const previous: string = this.readLocalMetadataStrict(key);
      const witness: string = this.emptySnapshotRollbackWitness(receipt);
      if (previous !== '') { return previous === witness; }
      return this.writeLocalMetadata(key, witness) && this.localMetadataValueMatches(key, witness);
    } catch (_error) {
      return false;
    }
  }

  private emptySnapshotRestoreRows(
    store: relationalStore.RdbStore, table: string, rows: Array<relationalStore.ValuesBucket>
  ): boolean {
    const columns: string[] = this.tableColumns(table);
    const ids: Set<string> = new Set();
    for (const row of rows) {
      const id = row['id'];
      if (typeof id !== 'string' || id === '' || ids.has(id) || Object.keys(row).length !== columns.length) {
        return false;
      }
      ids.add(id);
      for (const column of columns) {
        const value = row[column];
        if (value !== null && typeof value !== 'number' && typeof value !== 'string') { return false; }
        if (typeof value === 'number' && (!Number.isFinite(value) ||
            (Number.isInteger(value) && !Number.isSafeInteger(value)))) { return false; }
      }
      if (!rdbInsertSucceeded(store.insertSync(table, row, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        return false;
      }
    }
    return true;
  }

  private rollbackEmptySnapshotDownload(
    lease: AccountSessionLease, receipt: EmptySnapshotReceipt
  ): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null || !this.isLeaseCurrent(lease) || receipt.direction !== 'cloudFirst' ||
        receipt.phase !== 'started' ||
        !this.localMetadataValueMatches(EMPTY_SNAPSHOT_PROTECTED_PREFIX + receipt.table, receipt.protectionVersion)) {
      return false;
    }
    const table: string = receipt.table;
    const key: string = EMPTY_SNAPSHOT_RECEIPT_PREFIX + table;
    const beforeImageKey: string = EMPTY_SNAPSHOT_BEFORE_IMAGE_PREFIX + table;
    if (!this.localMetadataValueMatches(key, JSON.stringify(receipt))) { return false; }
    const overlay: string = this.emptySnapshotOverlayTable(table);
    const guardKey: string = EMPTY_SNAPSHOT_ROLLBACK_GUARD_PREFIX + table;
    const waitingBefore: boolean = this.cryptoWaitingTables.has(table);
    try {
      const witness: string = this.readLocalMetadataStrict(guardKey);
      if (!witness.startsWith(receipt.id + '|')) { return false; }
      const checkpoint: string = this.readLocalMetadataStrict(beforeImageKey);
      // The durable preimage and terminal witness both belong to this physical
      // DB and operation. Process-local lease generations can restart at 1.
      const envelope: CloudDownloadTransactionEnvelope | null =
        parseCloudDownloadTransactionEnvelope(checkpoint, lease.ownerScopeId, lease.storeIdentity);
      if (envelope === null || envelope.operation !== 'manual_download') { return false; }
      const beforeImage: EmptySnapshotBeforeImage = JSON.parse(envelope.payloadJson) as EmptySnapshotBeforeImage;
      if (beforeImage.version !== 2 || beforeImage.operationId !== receipt.id ||
          typeof beforeImage.cryptoWaiting !== 'boolean' || !Array.isArray(beforeImage.cloudRows) ||
          !Array.isArray(beforeImage.localRows) || !Array.isArray(beforeImage.journalRows) ||
          beforeImage.localRows.some((row: relationalStore.ValuesBucket): boolean =>
            overlay === '' || row['userid'] !== receipt.ownerScopeId) ||
          beforeImage.journalRows.some((row: relationalStore.ValuesBucket): boolean =>
            row['tablename'] !== table && (overlay === '' || row['tablename'] !== overlay))) {
        return false;
      }
      store.beginTransaction();
      // Acquire this DB's write lock before comparing committed rows. A
      // successful edit through any writer, including restore or native
      // protocol storage, invalidates the witness before the first row delete.
      if (!this.writeLocalMetadata(guardKey, witness) ||
        !this.localMetadataValueMatches(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table, receipt.protectionVersion) ||
        this.emptySnapshotRollbackWitness(receipt) !== witness) {
        throw new Error('empty snapshot rollback witness changed');
      }
      if (store.deleteSync(new relationalStore.RdbPredicates(table)) < 0 ||
          !this.emptySnapshotRestoreRows(store, table, beforeImage.cloudRows)) {
        throw new Error('empty snapshot table rollback failed');
      }
      if (overlay !== '') {
        const overlayPredicates = new relationalStore.RdbPredicates(overlay);
        this.addCurrentOwnerPredicate(overlayPredicates);
        if (store.deleteSync(overlayPredicates) < 0 ||
            !this.emptySnapshotRestoreRows(store, overlay, beforeImage.localRows)) {
          throw new Error('empty snapshot overlay rollback failed');
        }
      }
      const journalTables: string[] = overlay === '' ? [table] : [table, overlay];
      for (let i = 0; i < journalTables.length; i++) {
        const journalPredicates = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
        journalPredicates.equalTo('tablename', journalTables[i]);
        if (store.deleteSync(journalPredicates) < 0) { throw new Error('empty snapshot journal delete failed'); }
      }
      if (!this.emptySnapshotRestoreRows(store, LOCAL_MUTATION_JOURNAL_TABLE, beforeImage.journalRows)) {
        throw new Error('empty snapshot journal rollback failed');
      }
      if (beforeImage.cryptoWaiting) { this.cryptoWaitingTables.add(table); }
      else { this.cryptoWaitingTables.delete(table); }
      const waiting: string[] = Array.from(this.cryptoWaitingTables.values());
      if (!(waiting.length > 0
        ? this.writeLocalMetadata(CRYPTO_WAITING_TABLES_KEY, JSON.stringify(waiting))
        : this.deleteLocalMetadata(CRYPTO_WAITING_TABLES_KEY)) ||
          !this.deleteLocalMetadata(beforeImageKey) || !this.deleteLocalMetadata(guardKey) ||
          !this.deleteLocalMetadata(key)) {
        throw new Error('empty snapshot rollback bookkeeping failed');
      }
      this.commitTrackedTransaction();
      return cloudMetadataAbsentProven(this.readLocalMetadataState(key)) &&
        cloudMetadataAbsentProven(this.readLocalMetadataState(beforeImageKey)) &&
        cloudMetadataAbsentProven(this.readLocalMetadataState(guardKey));
    } catch (_error) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      if (waitingBefore) { this.cryptoWaitingTables.add(table); }
      else { this.cryptoWaitingTables.delete(table); }
      return false;
    }
  }

  private recordEmptySnapshotTerminal(
    lease: AccountSessionLease, receipt: EmptySnapshotReceipt, outcome: EmptySnapshotTerminalOutcome
  ): boolean {
    return this.emptySnapshotTerminals.recordEmptySnapshotTerminal(lease, receipt, outcome);
  }

  private recoverEmptySnapshotTerminal(lease: AccountSessionLease, receipt: EmptySnapshotReceipt): EmptySnapshotReceipt {
    return this.emptySnapshotTerminals.recoverEmptySnapshotTerminal(lease, receipt);
  }

  private finishEmptySnapshotReceipt(
    lease: AccountSessionLease, receipt: EmptySnapshotReceipt, direction: CloudSyncDirection
  ): CloudSyncOperationResult {
    if (receipt.direction !== direction) {
      return this.emptySnapshotResult(direction, receipt.table, 'empty_snapshot_finalize');
    }
    const settled: boolean = this.settleEmptySnapshotReceipt(lease, receipt);
    return this.emptySnapshotResult(direction, receipt.table, settled ? 'none' : 'empty_snapshot_finalize');
  }

  private settleEmptySnapshotReceipt(lease: AccountSessionLease, receipt: EmptySnapshotReceipt): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    const marker: string = EMPTY_SNAPSHOT_PROTECTED_PREFIX + receipt.table;
    const watermark: string = LAST_SYNCED_NONEMPTY_PREFIX + receipt.table;
    const key: string = EMPTY_SNAPSHOT_RECEIPT_PREFIX + receipt.table;
    const beforeImage: string = EMPTY_SNAPSHOT_BEFORE_IMAGE_PREFIX + receipt.table;
    const download: boolean = receipt.direction === 'cloudFirst';
    if (store === null || !this.isLeaseCurrent(lease) || receipt.phase !== 'acknowledged' ||
        !this.localMetadataValueMatches(marker, receipt.protectionVersion)) {
      return false;
    }
    try {
      if ((download && this.readLocalMetadataStrict(beforeImage) === '') ||
          (receipt.coveredRevision > 0 && !this.acknowledgeMutationJournal(receipt.table, receipt.coveredRevision))) {
        return false;
      }
      const settled: EmptySnapshotReceipt = {
        version: receipt.version,
        id: receipt.id,
        ownerScopeId: receipt.ownerScopeId,
        storeIdentity: receipt.storeIdentity,
        table: receipt.table,
        protectionVersion: receipt.protectionVersion,
        direction: receipt.direction,
        coveredRevision: receipt.coveredRevision,
        watermark: receipt.watermark,
        lifecycleRevision: this.emptySnapshotLifecycleRevision(),
        phase: 'settled'
      };
      const encoded: string = JSON.stringify(settled);
      store.beginTransaction();
      const markerPredicate = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
      markerPredicate.equalTo('key', marker);
      markerPredicate.equalTo('value', receipt.protectionVersion);
      if (store.deleteSync(markerPredicate) !== 1 ||
          (receipt.watermark !== '' && !this.writeLocalMetadata(watermark, receipt.watermark)) ||
          (download && !this.deleteLocalMetadata(beforeImage)) ||
          !this.writeLocalMetadata(key, encoded)) {
        throw new Error('empty snapshot settlement write failed');
      }
      this.commitTrackedTransaction();
      return this.localMetadataValueMatches(key, encoded) &&
        cloudMetadataAbsentProven(this.readLocalMetadataState(marker)) &&
        (!download || cloudMetadataAbsentProven(this.readLocalMetadataState(beforeImage))) &&
        (receipt.watermark === '' || this.localMetadataValueMatches(watermark, receipt.watermark));
    } catch (_error) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      return false;
    }
  }

  private emptySnapshotLifecycleRevision(): number {
    const state: CloudSyncDurableState | null = this.loadCloudSyncDurableState();
    return state !== null && Number.isSafeInteger(state.revision) ? state.revision : 0;
  }

  private resumeEmptySnapshotSettlements(lease: AccountSessionLease): string[] {
    const settled: string[] = [];
    if (this.forwardCompatibleSchemaLocalOnly || !this.isLeaseCurrent(lease)) { return settled; }
    const state: CloudSyncDurableState | null = this.loadCloudSyncDurableState();
    for (let i = 0; i < TABLES.length; i++) {
      const table: string = TABLES[i];
      try {
        const original: EmptySnapshotReceipt | null = this.readEmptySnapshotReceipt(table, lease);
        if (original === null) { continue; }
        const receipt: EmptySnapshotReceipt = this.recoverEmptySnapshotTerminal(lease, original);
        if (receipt.phase === 'acknowledged' && this.settleEmptySnapshotReceipt(lease, receipt)) {
          settled.push(table);
        } else if (receipt.phase === 'settled' && state !== null &&
          (state.revision === receipt.lifecycleRevision || state.revision === receipt.lifecycleRevision + 1) &&
          state.lastDirection === receipt.direction &&
          state.lastSource === (receipt.direction === 'cloudFirst' ? 'manualDownload' : 'manualUpload') &&
          cloudMetadataAbsentProven(this.readLocalMetadataState(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table)) &&
          (receipt.watermark === '' || this.localMetadataValueMatches(LAST_SYNCED_NONEMPTY_PREFIX + table, receipt.watermark))) {
          // A committed settlement may precede the coordinator's dirty/block
          // publication. A newer lifecycle operation owns its own barriers.
          settled.push(table);
        } else if (receipt.phase === 'started' && receipt.direction === 'cloudFirst') {
          // Replay only an unmodified table with a durable terminal witness.
          // A reboot on its own does not prove that this before-image is current.
          this.rollbackEmptySnapshotDownload(lease, receipt);
        }
      } catch (_error) {
        // Malformed or unreadable receipts block only the affected table.
        hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_SETTLEMENT_DEFERRED');
      }
    }
    return settled;
  }

  private restoreCryptoWaitingTables(): void {
    if (!this.store) { return; }
    const stored: CloudMetadataReadResult = this.readLocalMetadataState(CRYPTO_WAITING_TABLES_KEY);
    if (stored.state === 'error') {
      this.suspendCloudAfterStorageFailure('E_CRYPTO_WAITING_READ_FAILED');
      return;
    }
    const waiting: Set<string> = new Set<string>();
    if (stored.state === 'present' && stored.value !== '') {
      try {
        const parsed: Object = JSON.parse(stored.value) as Object;
        if (!Array.isArray(parsed)) { throw new Error('invalid crypto waiting list'); }
        const list: Object[] = parsed as Object[];
        for (let i = 0; i < list.length; i++) {
          if (typeof list[i] !== 'string') { throw new Error('invalid crypto waiting entry'); }
          const table: string = list[i] as string;
          if (TABLES.indexOf(table) >= 0) { waiting.add(table); }
        }
      } catch (_error) {
        // A corrupt recovery marker cannot authorize uploading rows that were
        // materialized while their target encryption key was unavailable.
        this.suspendCloudAfterStorageFailure('E_CRYPTO_WAITING_PAYLOAD_INVALID');
        return;
      }
    }
    this.cryptoWaitingTables = waiting;
  }

  private persistCryptoWaitingTables(): void {
    if (!this.store) { return; }
    const list: string[] = Array.from(this.cryptoWaitingTables);
    if (list.length === 0) {
      this.deleteLocalMetadata(CRYPTO_WAITING_TABLES_KEY);
    } else {
      this.writeLocalMetadata(CRYPTO_WAITING_TABLES_KEY, JSON.stringify(list));
    }
  }

  private markTableCryptoWaiting(table: string): void {
    if (table === '' || TABLES.indexOf(table) < 0) { return; }
    if (!this.cryptoWaitingTables.has(table)) {
      this.cryptoWaitingTables.add(table);
      this.persistCryptoWaitingTables();
    }
  }

  private clearTableCryptoWaiting(table: string): void {
    if (this.cryptoWaitingTables.delete(table)) {
      this.persistCryptoWaitingTables();
    }
  }

  /** P2-4 / D3 P2-9: Seal any plaintext cloud rows downloaded while E2EE was locked and queue upload. */
  private settlePendingCryptoWaitingTablesOnUnlock(): void {
    if (!this.store || this.cryptoWaitingTables.size === 0 ||
        !DataCrypto.getInstance().isReady() || !this.localMutationAllowed()) {
      return;
    }
    const tables: string[] = Array.from(this.cryptoWaitingTables);
    for (let i = 0; i < tables.length; i++) {
      const table: string = tables[i];
      if (this.downloadedTableIsCompatible(table)) {
        this.clearTableCryptoWaiting(table);
        continue;
      }
      const outcome: CloudSyncFailureKind = this.settlePlaintextSecrets(table, []);
      if (outcome === 'none') {
        this.clearTableCryptoWaiting(table);
      }
    }
  }

  selectionReenableBarrierPhase(
    table: string
  ): CloudSelectionReenablePhase | null {
    if (TABLES.indexOf(table) < 0) { return null; }
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) {
      return 'pending_pull';
    }
    return normalizeCloudSelectionReenablePhase(
      snapshot.barriers[table]);
  }

  beginSelectionReenableBarrier(table: string): boolean {
    if (TABLES.indexOf(table) < 0) { return false; }
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return false; }
    snapshot.barriers[table] = 'pending_pull';
    return this.persistSelectionReenableBarriers(
      snapshot.barriers);
  }

  abortSelectionReenableBarrier(table: string): boolean {
    if (TABLES.indexOf(table) < 0) { return false; }
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return false; }
    return this.persistSelectionReenableBarriers(
      this.selectionReenableBarriersWithout(
        snapshot.barriers, [table]));
  }

  restoreSelectionReenableBarrier(
    table: string,
    previousPhase: CloudSelectionReenablePhase | null,
    verify: boolean = true
  ): boolean {
    if (TABLES.indexOf(table) < 0) { return false; }
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return false; }
    const restored: CloudSelectionReenablePhase | null =
      cloudSelectionBarrierAfterRollback(
        previousPhase);
    if (restored === null) {
      return this.persistSelectionReenableBarriers(
        this.selectionReenableBarriersWithout(
          snapshot.barriers, [table]), verify);
    }
    snapshot.barriers[table] = restored;
    return this.persistSelectionReenableBarriers(
      snapshot.barriers, verify);
  }

  /**
   * Establish the fail-closed VNC settings transaction before either the
   * logical selector or deterministic settings row is changed. The same RDB
   * commit writes the checkpoint and pending barrier, so a process death can
   * never expose an enabled secret scope without a recovery record.
   */
  beginVncSelectionReenableTransaction(
    previousScopes: string[],
    previousBarrier:
      CloudSelectionReenablePhase | null,
    settingsId: string,
    lease: AccountSessionLease
  ): boolean {
    if (!this.store ||
      !this.vncSelectionExclusiveLeaseCurrent(
        lease) ||
      settingsId.trim() === '') {
      return false;
    }
    try {
      this.store.beginTransaction();
      const checkpointRead:
        CloudMetadataReadResult =
        this.readLocalMetadataState(
          VNC_SELECTION_REENABLE_TRANSACTION_KEY);
      const barrierSnapshot:
        SelectionReenableBarrierSnapshot =
        this.selectionReenableBarrierSnapshot();
      if (!cloudMetadataAbsentProven(
        checkpointRead) ||
        !barrierSnapshot.readable) {
        throw new Error(
          'VNC selection safety metadata unavailable');
      }
      const base: CloudDownloadTransactionPayload =
        this.captureCloudDownloadPayload();
      const payload:
        VncSelectionReenableTransactionPayload = {
        snapshot: base.snapshot,
        extensions: base.extensions,
        metadata: base.metadata,
        mutationJournal: base.mutationJournal,
        compatibilityMutationRevisions:
          base.compatibilityMutationRevisions || {},
        localTables: base.localTables,
        stage: 'prepared',
        previousScopes: previousScopes.slice(),
        previousBarrier:
          previousBarrier === null
            ? '' : previousBarrier,
        settingsId
      };
      const envelope:
        CloudDownloadTransactionEnvelope | null =
        cloudDownloadTransactionEnvelope(
          'vnc_scope_reenable',
          this.currentScopeToken.ownerScopeId,
          this.currentScopeToken.storeIdentity,
          this.currentScopeToken.generation,
          JSON.stringify(payload));
      const encodedEnvelope: string =
        envelope === null
          ? '' : JSON.stringify(envelope);
      if (envelope === null) {
        throw new Error(
          'VNC selection checkpoint envelope unavailable');
      }
      if (!this.writeLocalMetadata(
        VNC_SELECTION_REENABLE_TRANSACTION_KEY,
        encodedEnvelope)) {
        throw new Error(
          'VNC selection checkpoint write failed');
      }
      barrierSnapshot.barriers[
        VNC_CLOUD_TABLE] = 'pending_pull';
      const barriersEncoded: string =
        JSON.stringify(barrierSnapshot.barriers);
      if (!this.writeLocalMetadata(
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
        barriersEncoded)) {
        throw new Error(
          'VNC pending barrier write failed');
      }
      this.commitTrackedTransaction();
      // Real-device OpenHarmony RDB does not expose uncommitted writes to a
      // subsequent querySync, so verify both rows only after commit.
      if (!this.localMetadataValueMatches(
        VNC_SELECTION_REENABLE_TRANSACTION_KEY,
        encodedEnvelope) ||
        !this.localMetadataValueMatches(
          CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
          barriersEncoded)) {
        this.deleteLocalMetadata(
          VNC_SELECTION_REENABLE_TRANSACTION_KEY);
        this.deleteLocalMetadata(
          CLOUD_SELECTION_REENABLE_BARRIERS_KEY);
        throw new Error(
          'VNC selection checkpoint persistence verification failed');
      }
      return true;
    } catch (err) {
try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        'VNC scope checkpoint 建立失败: ' +
        safeError(err));
      return false;
    }
  }

  async requestSelectionReenableCloudFirst(
    table: string
  ): Promise<CloudSyncOperationResult> {
    if (table === VNC_CLOUD_TABLE &&
      cloudMetadataCheckpointBlocks(
        this.readLocalMetadataState(
          VNC_SELECTION_REENABLE_TRANSACTION_KEY))) {
      this.resetLastSyncDiagnostics();
      this.lastSyncFailureKind = 'unknown';
      hilog.warn(0x0001, 'CloudSync',
        'selection re-enable refused table=' + table + ' step=vnc-checkpoint');
      return {
        ok: false,
        source: 'selectionReenable',
        tables: [table],
        failedTables: [table],
        rollbackFailed: true,
        failureKind: 'unknown',
        failureStep: 'vnc-checkpoint'
      };
    }
    this.resetLastSyncDiagnostics();
    const result: CloudSyncOperationResult =
      await CloudSyncCoordinator.getInstance()
        .requestSelectionReenableCloudFirst(table);
    this.applyOperationDiagnostics(result);
    if (!result.ok) { return result; }
    this.lastSelectionPromotionFailure = '';
    const step: string = !this.markSelectionReenablePulled(
      result.tables.length > 0 ? result.tables : [table]) ? 'mark-pulled' :
      !this.prepareSelectionReenablePromotions() ?
        'promote-' + (this.lastSelectionPromotionFailure !== '' ?
          this.lastSelectionPromotionFailure : 'unknown') :
      !this.releaseSelectionReenableBarriers() ? 'release' : '';
    if (step !== '') {
      hilog.warn(0x0001, 'CloudSync',
        'selection re-enable after pull failed table=' + table +
        ' step=' + step + ' barriers=' + this.selectionReenableBarrierSummary());
      this.resetLastSyncDiagnostics();
      this.lastSyncFailureKind = 'unknown';
      return {
        ok: false,
        source: result.source,
        tables: result.tables.slice(),
        failedTables: [table],
        rollbackFailed: false,
        failureKind: 'unknown',
        failureStep: step
      };
    }
    return result;
  }

  async completeExclusiveVncSelectionCloudFirst(
    result: CloudSyncOperationResult,
    lease: AccountSessionLease,
    keepLocalOnPlatformFailure: boolean = false
  ): Promise<CloudSyncOperationResult> {
    if (!this.vncSelectionExclusiveLeaseCurrent(
      lease)) {
      return {
        ok: false,
        source: result.source,
        tables: result.tables.slice(),
        failedTables: [VNC_CLOUD_TABLE],
        rollbackFailed: true,
        failureKind: 'unknown'
      };
    }
    const finalized: boolean = result.ok &&
      this.finalizeVncSelectionReenableTransaction();
    if (result.ok && finalized) {
      return result;
    }
    if (keepLocalOnPlatformFailure && !result.ok) {
      // The cloud-first pull itself failed at the platform/table layer (for
      // example the AGC vncrecord table has no primary key, so the platform
      // sync returns a generic error). The local scope selection was already
      // persisted before the pull; keep it, clear the pending checkpoint, and
      // retain the pending_pull barrier so uploads stay fail-closed until a
      // successful cloud-first completes. Finalization failures still roll
      // back because they may leave an inconsistent authoritative checkpoint.
      this.deleteLocalMetadata(
        VNC_SELECTION_REENABLE_TRANSACTION_KEY);
      hilog.warn(0x0001, 'CloudSync',
        'VNC cloud-first 平台失败：保留本地范围选择，上传保持暂停');
      return {
        ok: false,
        source: result.source,
        tables: result.tables.slice(),
        failedTables: result.failedTables.length > 0
          ? result.failedTables.slice()
          : [VNC_CLOUD_TABLE],
        rollbackFailed: false,
        failureKind: result.failureKind === 'none'
          ? 'unknown' : result.failureKind
      };
    }
    const restored: boolean =
      await this
        .rollbackVncSelectionReenableTransactionInternal();
    return {
      ok: false,
      source: result.source,
      tables: result.tables.slice(),
      failedTables: result.failedTables.length > 0
        ? result.failedTables.slice()
        : [VNC_CLOUD_TABLE],
      rollbackFailed:
        result.rollbackFailed || !restored,
      failureKind: result.failureKind === 'none'
        ? 'unknown' : result.failureKind
    };
  }

  markStartupSelectionReenablePulled(
    pulledTables: string[]
  ): boolean {
    return this.markSelectionReenablePulled(
      pulledTables);
  }

  prepareSelectionReenablePromotions(): boolean {
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) {
      return this.failSelectionPromotion('unreadable');
    }
    const tables: string[] =
      Object.keys(snapshot.barriers)
      .filter((table: string): boolean =>
        snapshot.barriers[table] ===
          'pull_complete');
    if (tables.length === 0) { return true; }
    if (tables.indexOf(VNC_CLOUD_TABLE) >= 0 &&
      !this.reconcileVncSyncSelection(true)) {
      return this.failSelectionPromotion('vnc');
    }
    if (tables.indexOf(MOONLIGHT_CLOUD_TABLE) >= 0) {
      const lease: AccountSessionLease | null =
        this.currentAccountLease();
      if (lease === null) {
        return this.failSelectionPromotion('moonlight-account');
      }
      const internalApply: boolean = this.cloudDownloadActive;
      if (internalApply && !this.beginMoonlightCloudApply(lease)) {
        return this.failSelectionPromotion('moonlight-apply');
      }
      try {
        const activationAuthorized: boolean =
          this.moonlightRestoreActivationAuthorized(lease);
        if (!activationAuthorized) {
          const promoted: MoonlightCloudMaterializationResult =
            this.moonlightCloudService().promoteSelectedLocalRecords(
              lease, this.moonlightCloudGates());
          if (!promoted.ok) {
            return this.failSelectionPromotion('moonlight-records');
          }
        }
        // Explicit restore activation first completes an authoritative pull
        // without promoting the restored local-only rows. The durable marker
        // is removed only by the caller after this barrier has committed.
        if (!this.moonlightSyncSelection.reconcileProjection(lease)) {
          return this.failSelectionPromotion('moonlight-projection');
        }
      } finally {
        if (internalApply) { this.endMoonlightCloudApply(lease); }
      }
    }
    for (let i = 0; i < tables.length; i++) {
      snapshot.barriers[tables[i]] =
        cloudSelectionAfterLocalPromotion(
          'pull_complete');
    }
    if (!this.persistSelectionReenableBarriers(snapshot.barriers)) {
      return this.failSelectionPromotion('persist');
    }
    return true;
  }

  /** Records which promotion sub-step failed so the page can name it. */
  private failSelectionPromotion(reason: string): boolean {
    this.lastSelectionPromotionFailure = reason;
    hilog.warn(0x0001, 'CloudSync',
      'selection re-enable promotion failed reason=' + reason);
    return false;
  }

  /** `table:state` pairs of the durable re-enable barriers, for logs only. */
  private selectionReenableBarrierSummary(): string {
    const snapshot: SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return 'unreadable'; }
    const keys: string[] = Object.keys(snapshot.barriers);
    if (keys.length === 0) { return 'none'; }
    return keys.map((key: string): string =>
      key + ':' + snapshot.barriers[key]).join(',');
  }

  releaseSelectionReenableBarriers(): boolean {
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return false; }
    const tables: string[] =
      Object.keys(snapshot.barriers)
      .filter((table: string): boolean =>
        snapshot.barriers[table] ===
          'promotion_complete');
    if (tables.length === 0) { return true; }
    if (!this.persistSelectionReenableBarriers(
      this.selectionReenableBarriersWithout(
        snapshot.barriers, tables))) {
      return false;
    }
    for (let i = 0; i < tables.length; i++) {
      if (tables[i] === VNC_CLOUD_TABLE) {
        void CloudSyncCoordinator.getInstance()
          .requestVncTableAutomaticPush();
      } else {
        void CloudSyncCoordinator.getInstance()
          .requestAutomaticPush(tables[i]);
      }
    }
    return true;
  }

  /**
   * Only barriers an automatic cloud-first can advance count as pending. A
   * barrier of a table outside the runtime-admitted selection (Moonlight under
   * restore quarantine, an unregistered optional schema) remains durable and
   * keeps that table blocked until its own activation pull.
   */
  hasPendingSelectionReenableBarriers(): boolean {
    const snapshot: SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    return !snapshot.readable ||
      this.actionableSelectionReenableTables(snapshot).length > 0;
  }

  private actionableSelectionReenableTables(
    snapshot: SelectionReenableBarrierSnapshot
  ): string[] {
    return cloudSelectionActionableBarrierTables(
      snapshot.barriers, this.syncSelection.selectedBusinessTables());
  }

  /**
   * Idempotently finish selection promotion after any successful cloud-first.
   * Startup commits data before this metadata; a transient metadata failure
   * therefore remains fail-closed and is retried on every later foreground.
   */
  resumeSelectionReenableAfterCloudFirst(
    pulledTables: string[]
  ): boolean {
    const step: string = !this.markStartupSelectionReenablePulled(pulledTables) ? 'mark_pulled' :
      !this.prepareSelectionReenablePromotions() ? 'promote' :
      !this.releaseSelectionReenableBarriers() ? 'release' :
      this.hasPendingSelectionReenableBarriers() ? 'pending' : '';
    if (step !== '') {
      // Diagnostic only: which step held the barrier and each table's barrier state.
      const snapshot: SelectionReenableBarrierSnapshot = this.selectionReenableBarrierSnapshot();
      const states: string[] = snapshot.readable ? Object.keys(snapshot.barriers)
        .map((table: string): string => table + ':' + snapshot.barriers[table]) : ['unreadable'];
      hilog.warn(0x0001, 'CloudSync', 'selection promotion held step=' + step + ' pulled=' +
        pulledTables.join(',') + ' barriers=' + states.join(','));
      return false;
    }
    const remaining: SelectionReenableBarrierSnapshot = this.selectionReenableBarrierSnapshot();
    const deferred: string[] = Object.keys(remaining.barriers);
    if (deferred.length > 0) {
      hilog.info(0x0001, 'CloudSync', 'selection promotion complete; deferred barriers=' +
        deferred.map((table: string): string => table + ':' + remaining.barriers[table]).join(',') +
        ' (not runtime-admitted, table stays blocked)');
    }
    return true;
  }

  setAutomaticPushSuppressed(suppressed: boolean): void {
    this.automaticPushSuppressed = suppressed;
  }

  /** True after this device has completed one authoritative cloud-first pull. */
  hasCloudBootstrapCompleted(): boolean {
    return this.cloudBootstrapCompleted;
  }

  /**
   * Explains why a manual upload was rejected before it reached the transfer
   * queue. The coordinator's pre-enqueue gates (bootstrap not completed,
   * pending selection-re-enable barriers, crypto not configured) do not set
   * lastSyncFailureKind, so without this the UI would show a misleading
   * "check network" error.
   */
  manualUploadBlockedReason(): string {
    if (!this.hasCloudBootstrapCompleted()) {
      return '请先完成首次云端核对：云同步设置 → 从云端重新下载，之后再手动上传';
    }
    const snapshot: SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (snapshot.readable) {
      const tables: string[] = this.actionableSelectionReenableTables(snapshot);
      if (tables.length > 0) {
        const vncBlocked: boolean =
          tables.indexOf(VNC_CLOUD_TABLE) >= 0;
        if (vncBlocked && tables.length === 1) {
          return 'VNC 云表正在后台完成首次云端核对，核对结束前仅暂停 VNC 上传；无需修改 VNC 设置，请稍后重试';
        }
        return '云表正在后台完成云端优先核对（' +
          tables.join(',') +
          '）；核对结束前仅暂停相关表上传，无需修改协议设置，请稍后重试';
      }
    }
    return '';
  }

  /**
   * Startup attempts may fail because Cloud Space is unavailable. Release the
   * local write gate after the attempt, but keep the coordinator's automatic
   * upload gate closed until a later authoritative operation succeeds.
   */
  setStartupSyncPending(pending: boolean): void {
    this.startupSyncPending = pending;
  }

  markCloudBootstrapCompleted(): boolean {
    if (!this.store ||
      !this.writeLocalMetadata(
        CLOUD_BOOTSTRAP_COMPLETED_KEY, '1') ||
      !this.localMetadataValueMatches(
        CLOUD_BOOTSTRAP_COMPLETED_KEY, '1')) {
      return false;
    }
    this.cloudBootstrapCompleted = true;
    return true;
  }

  private loadCloudSyncDurableState(): CloudSyncDurableState | null {
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(
        CLOUD_SYNC_DURABLE_STATE_KEY);
    if (metadata.state === 'error') {
      hilog.error(0x0001, 'CloudSync',
        '云同步持久状态查询失败，已阻止传输并等待恢复');
      return corruptedCloudSyncDurableState(
        this.cloudAccountBinding,
        this.cloudBootstrapCompleted);
    }
    if (metadata.state === 'absent') {
      return null;
    }
    try {
      return JSON.parse(metadata.value) as
        CloudSyncDurableState;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        '云同步持久状态损坏，已阻止传输并等待恢复: ' + safeError(err));
      return corruptedCloudSyncDurableState(
        this.cloudAccountBinding, this.cloudBootstrapCompleted);
    }
  }

  private persistCloudSyncDurableState(
    state: CloudSyncDurableState
  ): boolean {
    if (!this.store || this.currentLease === null ||
      state.ownerScopeId !== this.currentScopeToken.ownerScopeId ||
      state.storeIdentity !== this.currentScopeToken.storeIdentity ||
      state.generation !== this.currentScopeToken.generation) {
      hilog.error(0x0001, 'CloudSync',
        '云同步持久状态前置校验失败 store=' + (this.store !== null).toString() +
        ' lease=' + (this.currentLease !== null).toString() +
        ' ownerMatch=' +
        (state.ownerScopeId === this.currentScopeToken.ownerScopeId).toString() +
        ' storeMatch=' +
        (state.storeIdentity === this.currentScopeToken.storeIdentity).toString() +
        ' generationMatch=' +
        (state.generation === this.currentScopeToken.generation).toString() +
        ' phase=' + state.phase);
      return false;
    }
    try {
      const encoded: string =
        JSON.stringify(state);
      const written: boolean = this.writeLocalMetadata(
        CLOUD_SYNC_DURABLE_STATE_KEY,
        encoded);
      const verified: boolean = written &&
        this.localMetadataValueMatches(
          CLOUD_SYNC_DURABLE_STATE_KEY,
          encoded);
      if (!verified) {
        hilog.error(0x0001, 'CloudSync',
          '云同步持久状态提交失败 phase=' + state.phase +
          ' written=' + written.toString() +
          ' verified=' + verified.toString() +
          ' bytes=' + encoded.length.toString());
      }
      return verified;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        '云同步持久状态写入失败: ' + safeError(err));
      return false;
    }
  }

  /**
   * Publish the terminal result of the user's explicit restore decision as
   * one durable RDB transaction. A selected subset may have synced
   * successfully, but no global marker is removed while another restored
   * table remains uncovered.
   */
  private completeRestoreResolution(
    state: CloudSyncDurableState,
    resolvedTables: string[]
  ): boolean {
    if (!this.store || this.currentLease === null ||
      state.ownerScopeId !==
        this.currentScopeToken.ownerScopeId ||
      state.storeIdentity !==
        this.currentScopeToken.storeIdentity ||
      state.generation !==
        this.currentScopeToken.generation) {
      return false;
    }
    const store: relationalStore.RdbStore =
      this.store;
    let encoded: string;
    try {
      encoded = JSON.stringify(state);
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        '恢复隔离状态编码失败: ' + safeError(err));
      return false;
    }
    const result: CloudRestoreResolutionResult =
      completeCloudRestoreResolution(
        encoded, resolvedTables, TABLES, {
          beginTransaction: (): void =>
            store.beginTransaction(),
          commit: (): void => store.commit(),
          rollback: (): void => store.rollBack(),
          readMetadata: (key: string):
            CloudMetadataReadResult =>
            this.readLocalMetadataState(key),
          writeMetadata: (key: string,
            value: string): boolean =>
            this.writeLocalMetadata(key, value),
          deleteMetadata: (key: string): boolean =>
            this.deleteLocalMetadata(key)
        }, CORE_CLOUD_TABLES);
    if (!result.ok) {
      hilog.error(0x0001, 'CloudSync',
        '恢复隔离终结事务失败 committed=' +
        result.committed.toString() +
        ' reason=' + result.reason);
      return false;
    }
    this.cloudBootstrapCompleted = true;
    return true;
  }

  private localMutationAllowed(): boolean {
    return this.mutationGateOpen &&
      this.localMutationEnvironmentAllowed();
  }

  private beginMoonlightCloudApply(
    lease: AccountSessionLease
  ): boolean {
    if (!this.cloudDownloadActive ||
        this.moonlightCloudApplyLease !== null ||
        !this.isLeaseCurrent(lease)) {
      return false;
    }
    this.moonlightCloudApplyLease = cloneAccountSessionLease(lease);
    return true;
  }

  private endMoonlightCloudApply(lease: AccountSessionLease): void {
    if (accountSessionLeaseEquals(
      this.moonlightCloudApplyLease, lease)) {
      this.moonlightCloudApplyLease = null;
    }
  }

  private moonlightProjectionMutationAllowed(
    lease: AccountSessionLease
  ): boolean {
    return this.isLeaseCurrent(lease) &&
      (this.localMutationAllowed() ||
        (this.cloudDownloadActive &&
         accountSessionLeaseEquals(
           this.moonlightCloudApplyLease, lease)));
  }

  private localMutationEnvironmentAllowed(): boolean {
    return cloudLocalMutationAllowed(
      this.manualDownloadSnapshot !== null,
      this.localRestoreActive || this.localRestorePending,
      this.startupSyncPending,
      this.cloudBootstrapCompleted,
      this.cloudDownloadActive,
      this.indeterminateCloudSyncOperation !== null
    );
  }

  private cryptoLifecycleMutationAllowed(
    lease: AccountSessionLease | null
  ): boolean {
    return this.cryptoLifecycle.cryptoLifecycleMutationAllowed(lease);
  }

  private finalizeStartupDownloadTransaction(
    dirtyTables: string[],
    completedTables: string[],
    mode: string
  ): boolean {
    const finalization: CloudStartupFinalizationResult =
      finalizeCloudStartupDownload({
        reconcileMutationJournal: (): boolean =>
          this.reconcileStartupMutationSnapshot(
            dirtyTables),
        markSelectionPulled: (): boolean =>
          this.markStartupSelectionReenablePulled(
            completedTables),
        prepareSelectionPromotions: (): boolean =>
          this.prepareSelectionReenablePromotions(),
        clearDownloadCheckpoint: (): boolean =>
          this.completeCloudDownloadTransaction(),
        releaseSelectionBarriers: (): boolean =>
          this.releaseSelectionReenableBarriers()
      });
    if (!finalization.ok) {
      hilog.error(0x0001, 'CloudSync',
        'startup local finalization failed mode=' + mode +
        ' step=' + finalization.failureStep +
        ' rollback=' +
        finalization.rollbackRequired.toString());
      return false;
    }
    if (finalization.deferredSelectionStep !== 'none') {
      hilog.warn(0x0001, 'CloudSync',
        'startup download committed; selection finalization deferred mode=' +
        mode + ' step=' +
        finalization.deferredSelectionStep +
        ' barriers=closed');
    }
    return true;
  }

  private coordinatorHooks(): CloudSyncCoordinatorHooks {
    return {
      beginManualDownload: (): boolean => {
        return this.beginCloudDownloadTransaction(
          'manual_download');
      },
      rollbackManualDownload: async (): Promise<boolean> => {
        return await this.rollbackCloudDownloadTransaction();
      },
      completeManualDownload: (tables: string[]): boolean => {
        // The local intent must be discarded before exposing a cloud-first
        // success; otherwise a later automatic retry could overwrite it.
        // Delete only rows covered by the before-image. Sanitizers and schema
        // adapters may create a newer journal entry while the download is
        // being applied, and that repair must survive this completion hook.
        if (!this.acknowledgeMutationJournalSnapshot(
          tables, this.manualDownloadMutationJournal || [],
          this.manualDownloadMutationRevisions || {})) {
          return false;
        }
        return this.completeCloudDownloadTransaction();
      },
      completeManualDownloadPartial: async (
        tables: string[], failedTables: string[]
      ): Promise<boolean> => {
        // A VNC request may finish its independent vncrecord transfer while
        // cryptoparams is unavailable. The same hook restores a failed
        // optional Moonlight table from the before-image while retaining all
        // successfully downloaded legacy tables.
        if (!(await this.restoreFailedOptionalCloudDownloadState(
          failedTables))) {
          return false;
        }
        if (!this.acknowledgeMutationJournalSnapshot(
          tables, this.manualDownloadMutationJournal || [],
          this.manualDownloadMutationRevisions || {})) {
          return false;
        }
        return this.completeCloudDownloadTransaction();
      },
      beginSelectionReenableDownload: (): boolean =>
        this.beginCloudDownloadTransaction(
          'selection_reenable'),
      rollbackSelectionReenableDownload: ():
        Promise<boolean> =>
        this.rollbackCloudDownloadTransaction(),
      completeSelectionReenableDownload: (
        tables: string[]): boolean => {
        if (tables.indexOf(
          VNC_CLOUD_TABLE) >= 0) {
          const checkpointRead:
            CloudMetadataReadResult =
            this.readLocalMetadataState(
              VNC_SELECTION_REENABLE_TRANSACTION_KEY);
          if (!cloudMetadataBoundaryReadable(
            checkpointRead)) {
            return false;
          }
          if (checkpointRead.state ===
            'present') {
            return this
              .completeVncAuthoritativeCloudFirst(
                tables);
          }
        }
        if (!this.reconcileStartupMutationSnapshot(
          tables)) {
          return false;
        }
        return this.completeCloudDownloadTransaction();
      },
      beginStartupDownload: (): boolean =>
        this.beginCloudDownloadTransaction(
          'startup_bootstrap'),
      rollbackStartupDownload: (): Promise<boolean> =>
        this.rollbackCloudDownloadTransaction(),
      completeStartupDownload: (
        dirtyTables: string[], completedTables: string[]): boolean =>
        this.finalizeStartupDownloadTransaction(
          dirtyTables, completedTables, 'full'),
      completeStartupDownloadPartial: async (
        dirtyTables: string[], completedTables: string[],
        failedTables: string[]
      ): Promise<boolean> => {
        if (!(await this.restoreFailedOptionalCloudDownloadState(
          failedTables))) {
          hilog.error(0x0001, 'CloudSync',
            'startup local finalization failed mode=partial step=optional_restore rollback=true');
          return false;
        }
        return this.finalizeStartupDownloadTransaction(
          dirtyTables, completedTables, 'partial');
      },
      setRestorePending: (pending: boolean): void => { this.localRestorePending = pending; },
      setCloudDownloadPending: (pending: boolean, resolvingEmptySnapshot: boolean = false): void => {
        // A watchdog timeout releases the coordinator queue but cannot cancel
        // the native RDB transfer. Keep local writes frozen until the exact
        // late terminal callback clears the indeterminate fence.
        if (!pending && this.indeterminateCloudSyncOperation !== null) { return; }
        const completedCloudFirst: boolean =
          this.cloudDownloadActive && !pending;
        this.cloudDownloadActive = pending;
        if (completedCloudFirst) {
          this.lastCloudFirstCompletedAtMs = Date.now();
          if (!resolvingEmptySnapshot &&
              this.cryptoWaitingTables.size > 0 && DataCrypto.getInstance().isReady()) {
            this.settlePendingCryptoWaitingTablesOnUnlock();
          }
        }
      },
      settlePendingIndeterminate: (): void => {
        this.trySettlePendingIndeterminate();
      },
      setStartupSyncPending: (pending: boolean): void => { this.setStartupSyncPending(pending); },
      hasCloudBootstrapCompleted: (): boolean => this.hasCloudBootstrapCompleted(),
      markCloudBootstrapCompleted: (): boolean => this.markCloudBootstrapCompleted(),
      discardMutationJournalForTables: (tables: string[]): boolean =>
        this.discardMutationJournalForTables(tables),
      pendingMutationTableRevisions: (): Record<string, number> => this.pendingMutationTableRevisions(),
      emptySnapshotBlocked: (table: string): boolean => this.emptySnapshotBlocksAutomaticSync(table),
      emptySnapshotSettlementPending: (table: string): boolean => this.emptySnapshotReceiptBlocks(table),
      acknowledgeMutationJournal: (table: string, revision: number): boolean =>
        this.acknowledgeMutationJournal(table, revision),
      failureKindForTable: (_table: string): CloudSyncFailureKind => this.lastSyncFailureKind,
      progressCodeForTable: (table: string): number =>
        this.lastTableSyncDiagnosticsTable === table ? this.lastTableSyncProgressCode : -1,
      businessErrorCodeForTable: (table: string): number =>
        this.lastTableSyncDiagnosticsTable === table ? this.lastTableSyncBusinessErrorCode : 0,
      hasRestoredNotUploaded: (): boolean => this.hasRestoredNotUploaded(),
      pendingRestoreTables: (): string[] | null =>
        this.restoredTablesAwaitingDecision(),
      clearRestoredNotUploaded: (): boolean => this.clearRestoredNotUploaded(),
      completeRestoreResolution: (
        state: CloudSyncDurableState,
        resolvedTables: string[]): boolean =>
        this.completeRestoreResolution(
          state, resolvedTables),
      loadDurableState: (): CloudSyncDurableState | null =>
        this.loadCloudSyncDurableState(),
      persistDurableState: (state: CloudSyncDurableState): boolean =>
        !this.forwardCompatibleSchemaLocalOnly &&
          this.persistCloudSyncDurableState(state),
      selectionReenableBlocked: (table: string): boolean =>
        this.selectionReenableBlocked(table),
      clearSelectionReenableBarrier: (table: string): boolean =>
        this.abortSelectionReenableBarrier(table),
      cryptoResetUploadBlocked: (table: string): boolean =>
        this.cryptoResetUploadBlocked(table),
      releaseCryptoResetUploadBlock: (): boolean =>
        this.releaseCryptoResetUploadBlock(),
      wasTableDeferredByCryptoConflict: (table: string): boolean =>
        this.lastSyncCryptoConflictDeferredTables.has(table),
      hasPendingCloudRestoreQuarantine: (): boolean =>
        this.hasRestoredNotUploaded(),
      hasCryptoWaitingTables: (): boolean =>
        this.cryptoWaitingTables.size > 0
    };
  }

  private clearManualDownloadSnapshot(): void {
    this.manualDownloadSnapshot = null;
    this.manualDownloadExtensions = null;
    this.manualDownloadMetadata = null;
    this.manualDownloadMutationJournal = null;
    this.manualDownloadMutationRevisions = null;
    this.manualDownloadCompatibilityMutationRevisions = null;
    this.manualDownloadLocalTables = null;
    this.cloudDownloadCheckpointOperation = null;
  }

  private failClosedSelectionReenableBarriers():
    Record<string, string> {
    const result: Record<string, string> = {};
    for (let i = 0; i < TABLES.length; i++) {
      result[TABLES[i]] = 'pending_pull';
    }
    return result;
  }

  private selectionReenableBarrierSnapshot():
    SelectionReenableBarrierSnapshot {
    const result: Record<string, string> = {};
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(
      CLOUD_SELECTION_REENABLE_BARRIERS_KEY);
    if (!cloudMetadataBoundaryReadable(
      metadata)) {
      return {
        readable: false,
        barriers:
          this.failClosedSelectionReenableBarriers()
      };
    }
    if (metadata.state === 'absent') {
      return { readable: true, barriers: result };
    }
    try {
      const parsed: Record<string, Object> =
        JSON.parse(metadata.value) as
          Record<string, Object>;
      const keys: string[] = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const phase: CloudSelectionReenablePhase | null =
          normalizeCloudSelectionReenablePhase(
            parsed[keys[i]]);
        if (TABLES.indexOf(keys[i]) >= 0 &&
          phase !== null) {
          result[keys[i]] = phase;
        }
      }
    } catch (_error) {
      return {
        readable: false,
        barriers:
          this.failClosedSelectionReenableBarriers()
      };
    }
    return { readable: true, barriers: result };
  }

  private persistSelectionReenableBarriers(
    barriers: Record<string, string>,
    verify: boolean = true
  ): boolean {
    const keys: string[] = Object.keys(barriers);
    if (keys.length === 0) {
      return this.deleteLocalMetadata(
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY) &&
        (!verify ||
          cloudMetadataAbsentProven(
            this.readLocalMetadataState(
              CLOUD_SELECTION_REENABLE_BARRIERS_KEY)));
    }
    const encoded: string =
      JSON.stringify(barriers);
    if (!this.writeLocalMetadata(
      CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
      encoded)) {
      return false;
    }
    // In-transaction callers (VNC lifecycle wiring) verify the committed row
    // after commit; the RDB service does not expose uncommitted writes to a
    // subsequent querySync on this platform.
    return !verify ||
      this.localMetadataValueMatches(
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
        encoded);
  }

  private selectionReenableBarriersWithout(
    barriers: Record<string, string>,
    removedTables: string[]
  ): Record<string, string> {
    const next: Record<string, string> = {};
    const keys: string[] = Object.keys(barriers);
    for (let i = 0; i < keys.length; i++) {
      if (removedTables.indexOf(keys[i]) < 0) {
        next[keys[i]] = barriers[keys[i]];
      }
    }
    return next;
  }

  selectionReenableBlocked(
    table: string
  ): boolean {
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return true; }
    const phase: CloudSelectionReenablePhase | null =
      normalizeCloudSelectionReenablePhase(
        snapshot.barriers[table]);
    return !cloudSelectionNativeFirstAllowed(phase);
  }

  private markSelectionReenablePulled(
    tables: string[]
  ): boolean {
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable) { return false; }
    snapshot.barriers =
      cloudSelectionBarriersAfterAuthoritativePull(
        snapshot.barriers, tables);
    return this.persistSelectionReenableBarriers(
      snapshot.barriers);
  }

  private captureCloudDownloadPayload():
    CloudDownloadTransactionPayload {
    const snapshot: Record<string, Array<Record<string, string>>> = {};
    const inventory: string[] = this.cloudSnapshotInventory();
    for (let i = 0; i < inventory.length; i++) {
      // Rollback images must include legacy/foreign physical rows as well as
      // the current owner. They may be hidden by the userid predicate, but a
      // whole-table restore must never erase them after a partial cloud pull.
      snapshot[inventory[i]] =
        this.exportTableRows(inventory[i], true);
    }
    this.loadCompatibilityMutationRevisions();
    return {
      snapshot,
      extensions: this.exportLocalExtensionRows(),
      metadata: this.exportLocalMetadataRows(),
      mutationJournal:
        this.exportMutationJournalRows(),
      compatibilityMutationRevisions:
        mergeMutationRevisionMaps(
          this.compatibilityMetadataMutationRevisions(),
          this.compatibilityMutationRevisions),
      localTables: this.exportAllLocalTableRows()
    };
  }

  private vncSelectionCheckpointIdentity():
    VncSelectionCheckpointIdentity {
    return {
      ownerScopeId:
        this.currentScopeToken.ownerScopeId,
      storeIdentity:
        this.currentScopeToken.storeIdentity,
      generation:
        this.currentScopeToken.generation
    };
  }

  private readVncSelectionReenableCheckpointState():
    VncSelectionReenableCheckpointRead {
    return readVncSelectionReenableCheckpointState(
      (key: string): CloudMetadataReadResult =>
        this.readLocalMetadataState(key),
      this.vncSelectionCheckpointIdentity());
  }

  private readVncSelectionReenableCheckpoint():
    VncSelectionReenableCheckpoint | null {
    return this
      .readVncSelectionReenableCheckpointState()
      .checkpoint;
  }

  private cloneMetadataRow(
    row: Record<string, string>
  ): Record<string, string> {
    const result: Record<string, string> = {};
    const keys: string[] = Object.keys(row);
    for (let i = 0; i < keys.length; i++) {
      result[keys[i]] = row[keys[i]];
    }
    return result;
  }

  private metadataRow(
    rows: Array<Record<string, string>>,
    key: string
  ): Record<string, string> | null {
    for (let i = 0; i < rows.length; i++) {
      if (rows[i]['key'] === key) {
        return this.cloneMetadataRow(rows[i]);
      }
    }
    return null;
  }

  private metadataWithoutKeys(
    rows: Array<Record<string, string>>,
    keys: string[]
  ): Array<Record<string, string>> {
    const result: Array<Record<string, string>> = [];
    for (let i = 0; i < rows.length; i++) {
      if (keys.indexOf(rows[i]['key'] || '') < 0) {
        result.push(
          this.cloneMetadataRow(rows[i]));
      }
    }
    return result;
  }

  private metadataWithVncBarrier(
    rows: Array<Record<string, string>>,
    phase: CloudSelectionReenablePhase | null
  ): Array<Record<string, string>> {
    const result: Array<Record<string, string>> =
      this.metadataWithoutKeys(
        rows,
        [CLOUD_SELECTION_REENABLE_BARRIERS_KEY]);
    const current: Record<string, string> | null =
      this.metadataRow(
        rows,
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY);
    let barriers: Record<string, string> = {};
    if (current !== null) {
      try {
        barriers = JSON.parse(
          current['value'] || '{}') as
            Record<string, string>;
      } catch (_error) {
        barriers = {};
      }
    }
    if (phase === null) {
      barriers =
        this.selectionReenableBarriersWithout(
          barriers, [VNC_CLOUD_TABLE]);
    } else {
      barriers[VNC_CLOUD_TABLE] = phase;
    }
    if (Object.keys(barriers).length > 0) {
      const row: Record<string, string> = {};
      row['key'] =
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY;
      row['value'] = JSON.stringify(barriers);
      row['updatedat'] = Date.now().toString();
      result.push(row);
    }
    return result;
  }

  /**
   * Once cloud-first has committed, replace the prepared checkpoint with a
   * rollback image that preserves the authoritative cloud mirror. The
   * pre-save local settings row, selector barrier and its journal entries are
   * spliced back into that image so finalization failure undoes only the
   * user's uncommitted scope change.
   */
  private stageAuthoritativeVncSelectionBeforeImageWithinTransaction():
    boolean {
    if (!this.store) { return false; }
    const checkpoint:
      VncSelectionReenableCheckpoint | null =
      this.readVncSelectionReenableCheckpoint();
    if (checkpoint === null ||
      checkpoint.payload.stage !== 'prepared') {
      return false;
    }
    const current: CloudDownloadTransactionPayload =
      this.captureCloudDownloadPayload();
    const rollbackRows = vncSettingsRollbackRows(
      current.snapshot[VNC_CLOUD_TABLE] || [],
      current.localTables[VNC_LOCAL_TABLE] || [],
      checkpoint.payload.localTables[
        VNC_LOCAL_TABLE] || [],
      checkpoint.payload.settingsId);
    current.snapshot[VNC_CLOUD_TABLE] =
      rollbackRows.cloudRows;
    current.localTables[VNC_LOCAL_TABLE] =
      rollbackRows.localRows;
    current.mutationJournal =
      vncSettingsRollbackJournal(
        current.mutationJournal,
        checkpoint.payload.mutationJournal,
        checkpoint.payload.settingsId,
        VNC_CLOUD_TABLE, VNC_LOCAL_TABLE);
    const previousBarrier:
      CloudSelectionReenablePhase | null =
      checkpoint.payload.previousBarrier === ''
        ? null
        : normalizeCloudSelectionReenablePhase(
          checkpoint.payload.previousBarrier);
    current.metadata =
      this.metadataWithVncBarrier(
        this.metadataWithoutKeys(
          current.metadata,
          [
            VNC_SELECTION_REENABLE_TRANSACTION_KEY,
            CLOUD_DOWNLOAD_TRANSACTION_KEY
          ]),
        previousBarrier);
    const next:
      VncSelectionReenableTransactionPayload = {
      snapshot: current.snapshot,
      extensions: current.extensions,
      metadata: current.metadata,
      mutationJournal:
        current.mutationJournal,
      compatibilityMutationRevisions:
        current.compatibilityMutationRevisions || {},
      localTables: current.localTables,
      stage: 'authoritative',
      previousScopes:
        checkpoint.payload.previousScopes.slice(),
      previousBarrier:
        checkpoint.payload.previousBarrier,
      settingsId:
        checkpoint.payload.settingsId
    };
    const envelope:
      CloudDownloadTransactionEnvelope | null =
      cloudDownloadTransactionEnvelope(
        'vnc_scope_reenable',
        this.currentScopeToken.ownerScopeId,
        this.currentScopeToken.storeIdentity,
        this.currentScopeToken.generation,
        JSON.stringify(next));
    const encodedEnvelope: string =
      envelope === null
        ? '' : JSON.stringify(envelope);
    if (envelope === null ||
      !this.writeLocalMetadata(
        VNC_SELECTION_REENABLE_TRANSACTION_KEY,
        encodedEnvelope)) {
      return false;
    }
    return true;
  }

  private persistVncSelectionBarrierPhase(
    expected: CloudSelectionReenablePhase,
    next: CloudSelectionReenablePhase
  ): boolean {
    const snapshot:
      SelectionReenableBarrierSnapshot =
      this.selectionReenableBarrierSnapshot();
    if (!snapshot.readable ||
      snapshot.barriers[VNC_CLOUD_TABLE] !==
        expected) {
      return false;
    }
    snapshot.barriers[VNC_CLOUD_TABLE] = next;
    return this.persistSelectionReenableBarriers(
      snapshot.barriers, false);
  }

  private promoteVncSelectionWithinTransaction(
    records: VncRecord[]
  ): boolean {
    const physicalTableSelected: boolean =
      this.syncSelection.selectedBusinessTables()
        .indexOf(VNC_CLOUD_TABLE) >= 0;
    if (!physicalTableSelected) { return false; }
    for (let i = 0; i < records.length; i++) {
      const record: VncRecord = records[i];
      const selected: boolean =
        this.vncSyncSelection.isRecordTypeSelected(
          record.recordType);
      const secretAllowed: boolean =
        record.recordType !== 'secret' ||
        this.vncSyncSelection.secretsAllowed();
      if (selected && secretAllowed) {
        if (!this.upsertVncRecordInternal(
          record, false) ||
          !this.upsertVncRecordInternal(
            record, true) ||
          !this.recordLocalMutation(
            VNC_CLOUD_TABLE, record.id,
            'scope_promote')) {
          return false;
        }
      } else if (!this.upsertVncRecordInternal(
        record, true)) {
        return false;
      }
    }
    return true;
  }

  /**
   * Promotion, phase changes, release and checkpoint deletion form one RDB
   * commit. Automatic upload is scheduled only after that commit.
   */
  private finalizeVncSelectionReenableTransaction():
    boolean {
    const port:
      CloudStoreVncSelectionFinalizationPort | null =
      this.vncSelectionFinalizationPort();
    if (port === null) { return false; }
    const result:
      VncSelectionFinalizationWiringResult =
      finalizeVncSelectionReenable(port);
    if (!result.ok &&
      !result.transaction.ok) {
      hilog.error(0x0001, 'CloudSync',
        'VNC scope finalization failed step=' +
        result.transaction.failedStep);
    }
    return result.ok;
  }

  private vncSelectionFinalizationPort():
    CloudStoreVncSelectionFinalizationPort | null {
    if (!this.store) { return null; }
    const store: relationalStore.RdbStore =
      this.store;
    let records: VncRecord[] = [];
    // P1-7: Pre-read selection barrier snapshot BEFORE beginTransaction() and track
    // phase transitions in memory so the single transaction stays pure-write (zero querySync).
    let barriersState: Record<string, string> = {};
    let barriersReadable: boolean = false;
    const port:
      CloudStoreVncSelectionFinalizationPort = {
      checkpointIdentity:
        (): VncSelectionCheckpointIdentity =>
          this.vncSelectionCheckpointIdentity(),
      readMetadataState:
        (key: string):
          CloudMetadataReadResult =>
          this.readLocalMetadataState(key),
      preparePromotion: (): boolean => {
        const snapshot: SelectionReenableBarrierSnapshot =
          this.selectionReenableBarrierSnapshot();
        barriersReadable = snapshot.readable;
        barriersState = {};
        if (snapshot.readable) {
          const keys: string[] = Object.keys(snapshot.barriers);
          for (let i = 0; i < keys.length; i++) {
            barriersState[keys[i]] = snapshot.barriers[keys[i]];
          }
        }
        records = this.mergeVncRecords(
          true,
          this.currentOwnerScopeId(),
          false);
        return barriersReadable;
      },
      beginTransaction: (): boolean => {
        store.beginTransaction();
        return true;
      },
      persistPullComplete: (): boolean => {
        if (!barriersReadable || barriersState[VNC_CLOUD_TABLE] !== 'pending_pull') {
          return false;
        }
        barriersState[VNC_CLOUD_TABLE] = 'pull_complete';
        return this.persistSelectionReenableBarriers(barriersState, false);
      },
      promote: (): boolean =>
        this.promoteVncSelectionWithinTransaction(
          records),
      persistPromotionComplete: (): boolean => {
        if (!barriersReadable || barriersState[VNC_CLOUD_TABLE] !== 'pull_complete') {
          return false;
        }
        barriersState[VNC_CLOUD_TABLE] = 'promotion_complete';
        return this.persistSelectionReenableBarriers(barriersState, false);
      },
      releaseBarrier: (): boolean => {
        if (!barriersReadable || barriersState[VNC_CLOUD_TABLE] !== 'promotion_complete') {
          return false;
        }
        barriersState = this.selectionReenableBarriersWithout(
          barriersState, [VNC_CLOUD_TABLE]);
        return this.persistSelectionReenableBarriers(barriersState, false);
      },
      deleteCheckpoint: (): boolean =>
        this.deleteLocalMetadata(
          VNC_SELECTION_REENABLE_TRANSACTION_KEY),
      commit: (): boolean => {
        store.commit();
        this.confirmStagedCompatibilityMutations();
        return true;
      },
      rollback: (): void => {
        try { store.rollBack(); } finally {
          this.discardStagedCompatibilityMutations();
        }
      },
      requestAutomaticUpload: (): void => {
        void CloudSyncCoordinator.getInstance()
          .requestVncTableAutomaticPush();
      }
    };
    return port;
  }

  private cloudDownloadPayloadFromMemory():
    CloudDownloadTransactionPayload | null {
    if (this.manualDownloadSnapshot === null ||
      this.manualDownloadExtensions === null ||
      this.manualDownloadMetadata === null ||
      this.manualDownloadMutationJournal === null ||
      this.manualDownloadLocalTables === null) {
      return null;
    }
    return {
      snapshot: this.manualDownloadSnapshot,
      extensions: this.manualDownloadExtensions,
      metadata: this.manualDownloadMetadata,
      mutationJournal:
        this.manualDownloadMutationJournal,
      compatibilityMutationRevisions:
        this.manualDownloadCompatibilityMutationRevisions || {},
      localTables: this.manualDownloadLocalTables
    };
  }

  /**
   * Persist the before-image in the account's non-distributed metadata table
   * before the platform is allowed to mutate any cloud table. A process death
   * therefore leaves a recoverable transaction instead of an in-memory-only
   * rollback promise.
   */
  private beginCloudDownloadTransaction(
    operation: CloudDownloadTransactionOperation
  ): boolean {
    if (!this.store ||
      !cloudMetadataAbsentProven(
        this.readLocalMetadataState(
          CLOUD_DOWNLOAD_TRANSACTION_KEY))) {
      return false;
    }
    try {
      this.store.beginTransaction();
      this.manualDownloadSnapshot = {};
      const inventory: string[] = this.cloudSnapshotInventory();
      for (let i = 0; i < inventory.length; i++) {
        this.manualDownloadSnapshot[inventory[i]] =
          this.exportTableRows(inventory[i], true);
      }
      this.manualDownloadExtensions =
        this.exportLocalExtensionRows();
      this.manualDownloadMetadata =
        this.exportLocalMetadataRows();
      this.manualDownloadMutationJournal =
        this.exportMutationJournalRows();
      this.manualDownloadMutationRevisions =
        this.pendingMutationTableRevisions();
      this.loadCompatibilityMutationRevisions();
      this.manualDownloadCompatibilityMutationRevisions =
        mergeMutationRevisionMaps(
          this.compatibilityMetadataMutationRevisions(),
          this.compatibilityMutationRevisions);
      this.manualDownloadLocalTables =
        this.exportAllLocalTableRows();
      const payload: CloudDownloadTransactionPayload | null =
        this.cloudDownloadPayloadFromMemory();
      if (payload === null) {
        throw new Error(
          'cloud download before-image unavailable');
      }
      const payloadJson: string = JSON.stringify(payload);
      const envelope: CloudDownloadTransactionEnvelope | null =
        cloudDownloadTransactionEnvelope(
          operation,
          this.currentScopeToken.ownerScopeId,
          this.currentScopeToken.storeIdentity,
          this.currentScopeToken.generation,
          payloadJson);
      const encodedEnvelope: string =
        envelope === null
          ? '' : JSON.stringify(envelope);
      if (envelope === null) {
        throw new Error(
          'cloud download before-image envelope unavailable');
      }
      if (!this.writeLocalMetadata(
        CLOUD_DOWNLOAD_TRANSACTION_KEY,
        encodedEnvelope)) {
        throw new Error(
          'cloud download transaction metadata write failed');
      }
      this.commitTrackedTransaction();
      // Real-device OpenHarmony RDB does not expose uncommitted writes to a
      // subsequent querySync on the same store, so the read-back verification
      // must run after commit. A verification failure removes the row and
      // fails the transaction (the in-memory snapshots are discarded).
      if (!this.localMetadataValueMatches(
        CLOUD_DOWNLOAD_TRANSACTION_KEY,
        encodedEnvelope)) {
        this.deleteLocalMetadata(
          CLOUD_DOWNLOAD_TRANSACTION_KEY);
        throw new Error(
          'cloud download transaction persistence verification failed');
      }
      this.cloudDownloadCheckpointOperation = operation;
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      this.clearManualDownloadSnapshot();
      hilog.error(0x0001, 'CloudSync',
        '云下载 before-image 建立失败: ' +
        safeError(err));
      return false;
    }
  }

  private completeCloudDownloadTransaction(): boolean {
    if (this.cloudDownloadCheckpointOperation === null ||
      !this.deleteLocalMetadata(
        CLOUD_DOWNLOAD_TRANSACTION_KEY) ||
      !cloudMetadataAbsentProven(
        this.readLocalMetadataState(
          CLOUD_DOWNLOAD_TRANSACTION_KEY))) {
      return false;
    }
    this.clearManualDownloadSnapshot();
    return true;
  }

  private insertSnapshotRowsWithinTransaction(
    table: string, columns: string[],
    rows: Array<Record<string, string>>
  ): boolean {
    if (!this.store) { return false; }
    for (let i = 0; i < rows.length; i++) {
      const bucket: relationalStore.ValuesBucket = {};
      const keys: string[] = Object.keys(rows[i]);
      for (let k = 0; k < keys.length; k++) {
        if (columns.indexOf(keys[k]) < 0) { return false; }
        bucket[keys[k]] = rows[i][keys[k]];
      }
      if (!rdbInsertSucceeded(this.store.insertSync(
        table, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        return false;
      }
    }
    return true;
  }

  private moonlightJournalRows(
    rows: Array<Record<string, string>>
  ): Array<Record<string, string>> {
    return rows.filter(
      (row: Record<string, string>): boolean =>
        row['tablename'] === MOONLIGHT_CLOUD_TABLE ||
        row['tablename'] === MOONLIGHT_LOCAL_TABLE);
  }

  /**
   * A failed optional transfer must not make the legacy eight-table download
   * disappear, but its own physical/local projection cannot be left in a
   * platform-dependent partial state. Restore only Moonlight's cloud table,
   * local overlay and related mutation journal from the durable before-image;
   * the caller then commits the independently successful legacy tables.
   */
  private async restoreFailedOptionalCloudDownloadState(
    failedTables: string[]
  ): Promise<boolean> {
    const failedMoonlight: boolean =
      failedTables.indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    const failedVnc: boolean =
      failedTables.indexOf(VNC_CLOUD_TABLE) >= 0;
    if (!failedMoonlight && !failedVnc) { return true; }
    if (failedTables.some(
      (table: string): boolean =>
        table !== MOONLIGHT_CLOUD_TABLE &&
        table !== VNC_CLOUD_TABLE &&
        !(failedVnc && table === 'cryptoparams'))) {
      return false;
    }
    const payload: CloudDownloadTransactionPayload | null =
      this.cloudDownloadPayloadFromMemory();
    const lease: AccountSessionLease | null =
      this.currentAccountLease();
    if (!this.store || payload === null || lease === null ||
        !this.isLeaseCurrent(lease) ||
        !validateCloudDownloadRollbackSnapshot(
          payload.snapshot, payload.extensions,
          payload.localTables)) {
      return false;
    }
    if (failedMoonlight &&
        (payload.snapshot[MOONLIGHT_CLOUD_TABLE] === undefined ||
         payload.localTables[MOONLIGHT_LOCAL_TABLE] === undefined)) {
      return false;
    }
    if (failedVnc &&
        (payload.snapshot[VNC_CLOUD_TABLE] === undefined ||
         payload.localTables[VNC_LOCAL_TABLE] === undefined)) {
      return false;
    }
    // Every failed isolated pull retains a durable table-local cloud-first barrier
    // so healthy core tables commit while the failing table waits safely.
    if (failedMoonlight &&
        !this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE) &&
        !this.beginSelectionReenableBarrier(MOONLIGHT_CLOUD_TABLE)) {
      return false;
    }
    if (failedVnc &&
        !this.selectionReenableBlocked(VNC_CLOUD_TABLE) &&
        !this.beginSelectionReenableBarrier(VNC_CLOUD_TABLE)) {
      return false;
    }
    const cloudRows: Array<Record<string, string>> = failedMoonlight
      ? payload.snapshot[MOONLIGHT_CLOUD_TABLE] : [];
    const localRows: Array<Record<string, string>> = failedMoonlight
      ? payload.localTables[MOONLIGHT_LOCAL_TABLE] : [];
    const journalRows: Array<Record<string, string>> = failedMoonlight
      ? this.moonlightJournalRows(payload.mutationJournal) : [];
    if (failedMoonlight &&
        (!this.deviceLocalRowsValid(
          localRows, localBackupLocalTableColumns(MOONLIGHT_LOCAL_TABLE), 'id') ||
         !this.deviceLocalRowsValid(
          journalRows, LOCAL_MUTATION_JOURNAL_COLUMNS, 'id'))) {
      return false;
    }
    const vncCloudRows: Array<Record<string, string>> = failedVnc
      ? payload.snapshot[VNC_CLOUD_TABLE] : [];
    const vncLocalRows: Array<Record<string, string>> = failedVnc
      ? payload.localTables[VNC_LOCAL_TABLE] : [];
    const vncJournalRows: Array<Record<string, string>> = failedVnc
      ? payload.mutationJournal.filter((row: Record<string, string>): boolean =>
          row['tablename'] === VNC_CLOUD_TABLE || row['tablename'] === VNC_LOCAL_TABLE)
      : [];
    if (failedVnc &&
        (!this.deviceLocalRowsValid(
          vncLocalRows, localBackupLocalTableColumns(VNC_LOCAL_TABLE), 'id') ||
         !this.deviceLocalRowsValid(
          vncJournalRows, LOCAL_MUTATION_JOURNAL_COLUMNS, 'id'))) {
      return false;
    }
    this.localRestoreActive = true;
    try {
      this.store.beginTransaction();
      if (failedMoonlight) {
        if (this.store.deleteSync(new relationalStore.RdbPredicates(MOONLIGHT_CLOUD_TABLE)) < 0) {
          throw new Error('Moonlight optional cloud before-image clear failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          MOONLIGHT_CLOUD_TABLE,
          localBackupColumnsForTable(MOONLIGHT_CLOUD_TABLE),
          cloudRows)) {
          throw new Error(
            'Moonlight optional cloud before-image insert failed');
        }
        if (this.store.deleteSync(new relationalStore.RdbPredicates(MOONLIGHT_LOCAL_TABLE)) < 0) {
          throw new Error('Moonlight optional local before-image clear failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          MOONLIGHT_LOCAL_TABLE,
          localBackupLocalTableColumns(MOONLIGHT_LOCAL_TABLE),
          localRows)) {
          throw new Error(
            'Moonlight optional local before-image insert failed');
        }
        const cloudJournal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        cloudJournal.equalTo('tablename', MOONLIGHT_CLOUD_TABLE);
        if (this.store.deleteSync(cloudJournal) < 0) {
          throw new Error('Moonlight cloud journal delete failed');
        }
        const localJournal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        localJournal.equalTo('tablename', MOONLIGHT_LOCAL_TABLE);
        if (this.store.deleteSync(localJournal) < 0) {
          throw new Error('Moonlight local journal delete failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          LOCAL_MUTATION_JOURNAL_TABLE,
          LOCAL_MUTATION_JOURNAL_COLUMNS,
          journalRows) || !this.isLeaseCurrent(lease)) {
          throw new Error(
            'Moonlight optional journal before-image insert failed');
        }
      }
      if (failedVnc) {
        if (this.store.deleteSync(new relationalStore.RdbPredicates(VNC_CLOUD_TABLE)) < 0) {
          throw new Error('VNC isolated cloud before-image clear failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          VNC_CLOUD_TABLE,
          localBackupColumnsForTable(VNC_CLOUD_TABLE),
          vncCloudRows)) {
          throw new Error('VNC isolated cloud before-image insert failed');
        }
        if (this.store.deleteSync(new relationalStore.RdbPredicates(VNC_LOCAL_TABLE)) < 0) {
          throw new Error('VNC isolated local before-image clear failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          VNC_LOCAL_TABLE,
          localBackupLocalTableColumns(VNC_LOCAL_TABLE),
          vncLocalRows)) {
          throw new Error('VNC isolated local before-image insert failed');
        }
        const vncCloudJournal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        vncCloudJournal.equalTo('tablename', VNC_CLOUD_TABLE);
        if (this.store.deleteSync(vncCloudJournal) < 0) {
          throw new Error('VNC cloud journal delete failed');
        }
        const vncLocalJournal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        vncLocalJournal.equalTo('tablename', VNC_LOCAL_TABLE);
        if (this.store.deleteSync(vncLocalJournal) < 0) {
          throw new Error('VNC local journal delete failed');
        }
        if (!this.insertSnapshotRowsWithinTransaction(
          LOCAL_MUTATION_JOURNAL_TABLE,
          LOCAL_MUTATION_JOURNAL_COLUMNS,
          vncJournalRows) || !this.isLeaseCurrent(lease)) {
          throw new Error('VNC isolated journal before-image insert failed');
        }
      }
      this.commitTrackedTransaction();
      if (!this.isLeaseCurrent(lease)) { return false; }
      if (failedMoonlight) {
        const currentCloud: Array<Record<string, string>> =
          this.exportTableRows(MOONLIGHT_CLOUD_TABLE, true);
        const currentLocal: Array<Record<string, string>> =
          this.exportDeviceLocalRows(
            MOONLIGHT_LOCAL_TABLE,
            localBackupLocalTableColumns(MOONLIGHT_LOCAL_TABLE));
        const currentJournal: Array<Record<string, string>> =
          this.moonlightJournalRows(
            this.exportMutationJournalRows());
        if (JSON.stringify(currentCloud) !== JSON.stringify(cloudRows) ||
            JSON.stringify(currentLocal) !== JSON.stringify(localRows) ||
            JSON.stringify(currentJournal) !== JSON.stringify(journalRows)) {
          return false;
        }
      }
      if (failedVnc) {
        const currentVncCloud: Array<Record<string, string>> =
          this.exportTableRows(VNC_CLOUD_TABLE, true);
        const currentVncLocal: Array<Record<string, string>> =
          this.exportDeviceLocalRows(
            VNC_LOCAL_TABLE,
            localBackupLocalTableColumns(VNC_LOCAL_TABLE));
        const currentVncJournal: Array<Record<string, string>> =
          this.exportMutationJournalRows().filter((row: Record<string, string>): boolean =>
            row['tablename'] === VNC_CLOUD_TABLE || row['tablename'] === VNC_LOCAL_TABLE);
        if (JSON.stringify(currentVncCloud) !== JSON.stringify(vncCloudRows) ||
            JSON.stringify(currentVncLocal) !== JSON.stringify(vncLocalRows) ||
            JSON.stringify(currentVncJournal) !== JSON.stringify(vncJournalRows)) {
          return false;
        }
      }
      return true;
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync',
        'Isolated cloud pull before-image restore failed: ' +
        safeError(error));
      return false;
    } finally {
      this.localRestoreActive = false;
    }
  }

  /**
   * Coordinator completion boundary. Persistence I/O is injectable, while
   * admission, ordering, read-back validation and publication stay in this
   * production method.
   */
  private completeVncAuthoritativeCloudFirst(
    tables: string[]
  ): boolean {
    const port:
      CloudStoreVncAuthoritativeCompletionPort | null =
      this.vncAuthoritativeCompletionPort();
    if (port === null) { return false; }
    const result:
      VncAuthoritativeCompletionWiringResult =
      completeVncAuthoritativeCloudFirstWiring(
        tables, port);
    if (!result.transaction.ok) {
      hilog.error(0x0001, 'CloudSync',
        'VNC cloud-first 权威 checkpoint 原子提交失败 step=' +
        result.transaction.failedStep);
    } else if (!result.ok) {
      hilog.error(0x0001, 'CloudSync',
        'VNC cloud-first 权威 checkpoint 提交后校验失败');
    }
    return result.ok;
  }

  private vncAuthoritativeCompletionPort():
    CloudStoreVncAuthoritativeCompletionPort | null {
    if (!this.store) { return null; }
    const store: relationalStore.RdbStore =
      this.store;
    const port:
      CloudStoreVncAuthoritativeCompletionPort = {
      activeOperation:
        (): CloudDownloadTransactionOperation | null =>
          this.cloudDownloadCheckpointOperation,
      checkpointIdentity:
        (): VncSelectionCheckpointIdentity =>
          this.vncSelectionCheckpointIdentity(),
      readMetadataState:
        (key: string):
          CloudMetadataReadResult =>
          this.readLocalMetadataState(key),
      beginTransaction: (): boolean => {
        store.beginTransaction();
        return true;
      },
      rebaseAuthoritativeCheckpoint:
        (): boolean =>
          this
            .stageAuthoritativeVncSelectionBeforeImageWithinTransaction(),
      reconcileJournal:
        (tables: string[]): boolean =>
          this
            .reconcileStartupMutationSnapshotWithinTransaction(
              tables),
      deleteDownloadCheckpoint: (): boolean =>
        this.deleteLocalMetadata(
          CLOUD_DOWNLOAD_TRANSACTION_KEY),
      commit: (): boolean => {
        store.commit();
        this.confirmStagedCompatibilityMutations();
        return true;
      },
      rollback: (): void => {
        try { store.rollBack(); } finally {
          this.discardStagedCompatibilityMutations();
        }
      },
      clearInMemorySnapshot: (): void => {
        this.clearManualDownloadSnapshot();
      }
    };
    return port;
  }

  private async rollbackCloudDownloadTransaction():
    Promise<boolean> {
    const payload: CloudDownloadTransactionPayload | null =
      this.cloudDownloadPayloadFromMemory();
    const restored: boolean = payload !== null &&
      (await this.restoreManualDownloadSnapshot(
        payload.snapshot,
        payload.extensions,
        payload.metadata,
        payload.mutationJournal,
        payload.localTables));
    const checkpointCleared: boolean =
      restored &&
      this.deleteLocalMetadata(
        CLOUD_DOWNLOAD_TRANSACTION_KEY) &&
      cloudMetadataAbsentProven(
        this.readLocalMetadataState(
          CLOUD_DOWNLOAD_TRANSACTION_KEY));
    this.clearManualDownloadSnapshot();
    return restored && checkpointCleared;
  }

  private async recoverPendingCloudDownloadTransaction():
    Promise<boolean> {
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(
      CLOUD_DOWNLOAD_TRANSACTION_KEY);
    if (metadata.state === 'absent') {
      return true;
    }
    if (metadata.state === 'error') {
      return false;
    }
    const envelope: CloudDownloadTransactionEnvelope | null =
      parseCloudDownloadTransactionEnvelope(
        metadata.value,
        this.currentScopeToken.ownerScopeId,
        this.currentScopeToken.storeIdentity,
        this.currentScopeToken.generation);
    if (envelope === null) { return false; }
    try {
      const payload: CloudDownloadTransactionPayload =
        JSON.parse(envelope.payloadJson) as
          CloudDownloadTransactionPayload;
      const restored: boolean =
        await this.restoreManualDownloadSnapshot(
          payload.snapshot,
          payload.extensions,
          payload.metadata,
          payload.mutationJournal,
          payload.localTables);
      if (!restored) { return false; }
      if (!this.deleteLocalMetadata(
        CLOUD_DOWNLOAD_TRANSACTION_KEY) ||
        !cloudMetadataAbsentProven(
          this.readLocalMetadataState(
            CLOUD_DOWNLOAD_TRANSACTION_KEY))) {
        return false;
      }
      hilog.warn(0x0001, 'CloudSync',
        '已回滚上次未终结的云下载事务 operation=' +
        envelope.operation);
      return true;
    } catch (_error) {
      return false;
    }
  }

  /**
   * If an old/corrupt before-image cannot be replayed, retain the current
   * physical rows as the only available local truth. The checkpoint is
   * retired atomically with restore quarantine and table-level dirty intent,
   * so no later launch can roll back edits made after this point and no cloud
   * direction is chosen implicitly.
   */
  private quarantineUnrecoverableCloudDownloadTransaction(): boolean {
    if (!this.store) { return false; }
    try {
      this.store.beginTransaction();
      if (!this.deleteLocalMetadata(
        CLOUD_DOWNLOAD_TRANSACTION_KEY)) {
        throw new Error('unrecoverable cloud checkpoint delete failed');
      }
      if (!writeFullRestoreQuarantineMarkers(
        TABLES,
        (key: string, value: string): boolean =>
          this.writeLocalMetadata(key, value))) {
        throw new Error('unrecoverable cloud checkpoint quarantine failed');
      }
      for (let i = 0; i < TABLES.length; i++) {
        if (!this.recordTableMutation(
          TABLES[i], 'unrecoverable_cloud_checkpoint_preserved')) {
          throw new Error(
            'unrecoverable cloud checkpoint journal failed table=' +
            TABLES[i]);
        }
      }
      this.commitTrackedTransaction();
      if (!cloudMetadataAbsentProven(
        this.readLocalMetadataState(
          CLOUD_DOWNLOAD_TRANSACTION_KEY))) {
        throw new Error(
          'unrecoverable cloud checkpoint retirement verification failed');
      }
      this.clearManualDownloadSnapshot();
      hilog.warn(0x0001, 'CloudSync',
        '损坏的云下载检查点已隔离；保留当前本地行并等待用户选择云方向');
      return true;
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '损坏的云下载检查点无法安全隔离: ' + safeError(error));
      return false;
    }
  }

  private vncRecoveryMetadata(
    checkpoint: VncSelectionReenableCheckpoint
  ): Array<Record<string, string>> {
    let metadata: Array<Record<string, string>> =
      this.metadataWithoutKeys(
        checkpoint.payload.metadata,
        [
          VNC_SELECTION_REENABLE_TRANSACTION_KEY,
          CLOUD_DOWNLOAD_TRANSACTION_KEY,
          CLOUD_SELECTION_REENABLE_BARRIERS_KEY,
          CLOUD_SYNC_DURABLE_STATE_KEY
        ]);
    // Keep the coordinator's latest post-pull/failure lifecycle and retry
    // state aligned with its in-memory state during an in-process rollback.
    const currentMetadata: Array<Record<string, string>> =
      this.exportLocalMetadataRows();
    const durable: Record<string, string> | null =
      this.metadataRow(
        currentMetadata,
        CLOUD_SYNC_DURABLE_STATE_KEY);
    if (durable !== null) {
      metadata.push(durable);
    }
    const previousBarrier:
      CloudSelectionReenablePhase | null =
      checkpoint.payload.previousBarrier === ''
        ? null
        : normalizeCloudSelectionReenablePhase(
          checkpoint.payload.previousBarrier);
    const originalBarrierRow:
      Record<string, string> | null =
      this.metadataRow(
        checkpoint.payload.metadata,
        CLOUD_SELECTION_REENABLE_BARRIERS_KEY);
    let barriers: Record<string, string> = {};
    if (originalBarrierRow !== null) {
      try {
        barriers = JSON.parse(
          originalBarrierRow['value'] || '{}') as
            Record<string, string>;
      } catch (_error) {
        barriers = {};
      }
    }
    const recoveryPhase:
      CloudSelectionReenablePhase | null =
      vncSelectionRecoveryBarrier(
        true, previousBarrier);
    if (recoveryPhase !== null) {
      barriers[VNC_CLOUD_TABLE] =
        recoveryPhase;
    }
    const barrierMetadata:
      Record<string, string> = {};
    barrierMetadata['key'] =
      CLOUD_SELECTION_REENABLE_BARRIERS_KEY;
    barrierMetadata['value'] =
      JSON.stringify(barriers);
    barrierMetadata['updatedat'] =
      Date.now().toString();
    metadata.push(barrierMetadata);
    // The checkpoint survives the data restore and is removed only after the
    // previous selector has also been durably restored.
    const checkpointMetadata:
      Record<string, string> = {};
    checkpointMetadata['key'] =
      VNC_SELECTION_REENABLE_TRANSACTION_KEY;
    checkpointMetadata['value'] =
      checkpoint.raw;
    checkpointMetadata['updatedat'] =
      Date.now().toString();
    metadata.push(checkpointMetadata);
    return metadata;
  }

  private markVncSelectionRecoveryRequired():
    boolean {
    const coordinator: CloudSyncCoordinator =
      CloudSyncCoordinator.getInstance();
    if (this.currentLease !== null &&
      accountSessionLeaseEquals(
        coordinator.currentAccountLease(),
        this.currentLease) &&
      coordinator.requireExternalRecovery(
        [VNC_CLOUD_TABLE])) {
      return true;
    }
    const recovered: CloudSyncDurableState =
      recoverCloudSyncDurableState(
        this.loadCloudSyncDurableState(),
        this.cloudAccountBinding,
        cloudTransferAllowed(
          this.cloudAccountBinding),
        this.cloudBootstrapCompleted);
    const required: CloudSyncDurableState =
      cloudSyncExternalRecoveryRequired(
        recovered, [VNC_CLOUD_TABLE]);
    return this.persistCloudSyncDurableState(
      required);
  }

  private vncSelectionExclusiveLeaseCurrent(
    lease: AccountSessionLease | null
  ): boolean {
    return lease !== null &&
      this.currentLease !== null &&
      accountSessionLeaseEquals(
        this.currentLease, lease) &&
      CloudSyncCoordinator.getInstance()
        .isExclusiveVncSelectionLease(lease);
  }

  async rollbackVncSelectionReenableTransaction(
    lease: AccountSessionLease
  ): Promise<boolean> {
    if (!this.vncSelectionExclusiveLeaseCurrent(
      lease)) {
      this.markVncSelectionRecoveryRequired();
      return false;
    }
    return await this
      .rollbackVncSelectionReenableTransactionInternal();
  }

  private async rollbackVncSelectionReenableTransactionInternal():
    Promise<boolean> {
    return await this
      .rollbackVncSelectionCheckpointInternal(
        null);
  }

  private async rollbackVncSelectionCheckpointInternal(
    checkpointOverride:
      VncSelectionReenableCheckpoint | null
  ): Promise<boolean> {
    const runner:
      CloudStoreStartupRecoveryRunner | null =
      this.vncSelectionStartupRecoveryRunner();
    if (runner === null) {
      this.markVncSelectionRecoveryRequired();
      return false;
    }
    const checkpoint:
      VncSelectionReenableCheckpoint | null =
      checkpointOverride === null
        ? this.readVncSelectionReenableCheckpoint()
        : checkpointOverride;
    if (checkpoint === null) {
      this.markVncSelectionRecoveryRequired();
      return false;
    }
    const restored: boolean =
      await runner.rollbackCheckpoint(
        checkpoint);
    if (!restored) {
      hilog.error(0x0001, 'CloudSync',
        'VNC scope rollback finalization failed');
    }
    return restored;
  }

  private vncSelectionStartupRecoveryRunner():
    CloudStoreStartupRecoveryRunner | null {
    const io:
      CloudStoreStartupRecoveryIo | null =
      this.vncSelectionStartupRecoveryIo();
    if (io === null) {
      return null;
    }
    return new CloudStoreStartupRecoveryRunner(
      io);
  }

  /**
   * Construct the live startup adapter once for both production and the
   * detached initialization contract. The verification branch substitutes
   * only bottom-level I/O; checkpoint projection, table/key routing and the
   * startup state machine remain production code.
   */
  private vncSelectionStartupRecoveryIo():
    CloudStoreStartupRecoveryIo | null {
    const verification:
      CloudStoreStartupRecoveryIo | null =
      this.startupRecoveryVerificationIo;
    const store:
      relationalStore.RdbStore | null =
      this.store;
    const context:
      common.Context | null =
      this.appContext;
    if (verification === null &&
      (store === null || context === null)) {
      return null;
    }
    return {
      checkpointIdentity:
        (): VncSelectionCheckpointIdentity =>
          verification !== null
            ? verification
              .checkpointIdentity()
            : this
              .vncSelectionCheckpointIdentity(),
      readMetadataState:
        (key: string):
          CloudMetadataReadResult =>
          verification !== null
            ? verification
              .readMetadataState(key)
            : this
              .readLocalMetadataState(key),
      recoveryMetadata: (
        checkpoint:
          VncSelectionReenableCheckpoint
      ): Array<Record<string, string>> =>
        verification !== null
          ? verification
            .recoveryMetadata(checkpoint)
          : this.vncRecoveryMetadata(
            checkpoint),
      restoreManualDownloadSnapshot:
        async (
          snapshot:
            Record<string,
              Array<Record<string, string>>>,
          extensions:
            Array<Record<string, string>>,
          metadata:
            Array<Record<string, string>>,
          mutationJournal:
            Array<Record<string, string>>,
          localTables:
            Record<string,
              Array<Record<string, string>>>
        ): Promise<boolean> => {
          if (verification !== null) {
            return await verification
              .restoreManualDownloadSnapshot(
                snapshot,
                extensions,
                metadata,
                mutationJournal,
                localTables);
          }
          return await this
            .restoreManualDownloadSnapshot(
              snapshot,
              extensions,
              metadata,
              mutationJournal,
              localTables);
        },
      stageSelectedScopes:
        (scopes: string[]): void => {
          if (verification !== null) {
            verification
              .stageSelectedScopes(scopes);
            return;
          }
          this.vncSyncSelection
            .stageSelectedScopes(scopes);
        },
      persistSelectedScopes:
        (): boolean => {
          if (verification !== null) {
            return verification
              .persistSelectedScopes();
          }
          if (context === null) {
            return false;
          }
          return this.vncSyncSelection
            .persistSelectedScopes(context);
        },
      beginTransaction: (): boolean => {
        if (verification !== null) {
          return verification
            .beginTransaction();
        }
        if (store === null) {
          return false;
        }
        store.beginTransaction();
        return true;
      },
      settleRecoveryLifecycle: (): boolean => {
        if (verification !== null) {
          return verification
            .settleRecoveryLifecycle();
        }
        const durable:
          CloudSyncDurableState | null =
          this.loadCloudSyncDurableState();
        if (durable === null ||
          durable.phase !==
            'recovery_required' ||
          durable.lastFailureKind !==
            'unknown' ||
          durable.failedTables.indexOf(
            VNC_CLOUD_TABLE) < 0) {
          return true;
        }
        const coordinator:
          CloudSyncCoordinator =
          CloudSyncCoordinator.getInstance();
        if (this.currentLease !== null &&
          accountSessionLeaseEquals(
            coordinator.currentAccountLease(),
            this.currentLease)) {
          return false;
        }
        const settled:
          CloudSyncDurableState =
          cloudSyncExternalRecoverySettled(
            durable,
            this.cloudAccountBinding,
            cloudTransferAllowed(
              this.cloudAccountBinding),
            [VNC_CLOUD_TABLE]);
        return settled.phase !==
          'recovery_required' &&
          this.persistCloudSyncDurableState(
            settled);
      },
      restoreSelectionReenableBarrier: (
        table: string,
        previousPhase:
          CloudSelectionReenablePhase | null,
        verify: boolean = true
      ): boolean => {
        if (table !== VNC_CLOUD_TABLE) {
          return false;
        }
        if (verification !== null) {
          return verification
            .restoreSelectionReenableBarrier(
              table, previousPhase,
              verify);
        }
        return this
          .restoreSelectionReenableBarrier(
            table, previousPhase,
            verify);
      },
      deleteLocalMetadata:
        (key: string): boolean =>
          verification !== null
            ? verification
              .deleteLocalMetadata(key)
            : this
              .deleteLocalMetadata(key),
      commit: (): boolean => {
        if (verification !== null) {
          return verification.commit();
        }
        if (store === null) {
          return false;
        }
        store.commit();
        this.confirmStagedCompatibilityMutations();
        return true;
      },
      rollback: (): void => {
        if (verification !== null) {
          verification.rollback();
        } else if (store !== null) {
          try { store.rollBack(); } finally {
            this.discardStagedCompatibilityMutations();
          }
        }
      },
      publishSnapshot: (): void => {
        if (verification !== null) {
          verification.publishSnapshot();
        } else {
          this.notifyDataSnapshotChanged();
        }
      },
      markRecoveryRequired: (): void => {
        if (verification !== null) {
          verification
            .markRecoveryRequired();
        } else {
          this
            .markVncSelectionRecoveryRequired();
        }
      },
      onRecovered: (): void => {
        if (verification !== null) {
          verification.onRecovered();
        } else {
          hilog.warn(0x0001, 'CloudSync',
            '已回滚上次未终结的 VNC scope 事务');
        }
      }
    };
  }

  private retirePendingVncSelectionReenableTransaction():
    boolean {
    const checkpointBefore:
      CloudMetadataReadResult =
      this.readLocalMetadataState(
        VNC_SELECTION_REENABLE_TRANSACTION_KEY);
    const runner:
      CloudStoreStartupRecoveryRunner | null =
      this.vncSelectionStartupRecoveryRunner();
    if (runner === null) {
      this.markVncSelectionRecoveryRequired();
      return false;
    }
    const retired: boolean =
      runner.retireLegacySelectionCheckpoint();
    if (retired) {
      if (checkpointBefore.state === 'present') {
        // Force the normal protected startup bootstrap so the pending VNC
        // barrier is released only after the entire physical table has been
        // pulled successfully.
        this.cloudBootstrapCompleted = false;
      }
      hilog.warn(0x0001, 'CloudSync',
        '已退役旧 VNC 分栏事务；整表 cloud-first 完成前仅暂停 VNC 上传');
    }
    return retired;
  }

  /**
   * Re-apply only records named by the pre-bootstrap journal. Cloud rows for
   * unrelated records remain authoritative, while genuine offline/user
   * mutations keep both their value and upload intent.
   */
  private reconcileStartupMutationSnapshot(
    tables: string[]
  ): boolean {
    if (!this.store) { return false; }
    try {
      this.store.beginTransaction();
      if (!this
        .reconcileStartupMutationSnapshotWithinTransaction(
          tables)) {
        throw new Error(
          'record-level journal reconcile failed');
      }
      this.commitTrackedTransaction();
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '启动 journal 记录级 reconcile 失败: ' +
        safeError(err));
      return false;
    }
  }

  private reconcileStartupMutationSnapshotWithinTransaction(
    tables: string[]
  ): boolean {
    if (!this.store) { return false; }
    const payload: CloudDownloadTransactionPayload | null =
      this.cloudDownloadPayloadFromMemory();
    if (payload === null) { return false; }
    try {
      for (let i = 0; i < tables.length; i++) {
        const table: string = tables[i];
        if (TABLES.indexOf(table) < 0) { continue; }
        const journalRows: Array<Record<string, string>> =
          payload.mutationJournal.filter(
            (row: Record<string, string>): boolean =>
              row['tablename'] === table);
        const compatibilityRevision: number =
          payload.compatibilityMutationRevisions === undefined
            ? 0
            : (payload.compatibilityMutationRevisions[table] || 0);
        if (journalRows.length === 0 &&
            compatibilityRevision <= 0) { continue; }
        const restoreWholeTable: boolean =
          cloudBootstrapMustRestoreWholeTable(
            compatibilityRevision,
            journalRows.map(
              (row: Record<string, string>): string =>
                row['recordid'] || ''));
        if (restoreWholeTable) {
          this.store.deleteSync(
            new relationalStore.RdbPredicates(table));
          const allRows: Array<Record<string, string>> =
            payload.snapshot[table] || [];
          for (let r = 0; r < allRows.length; r++) {
            if (!rdbInsertSucceeded(
              this.store.insertSync(
                table, allRows[r],
                relationalStore.ConflictResolution
                  .ON_CONFLICT_REPLACE))) {
              throw new Error(
                'startup table reconcile insert failed');
            }
          }
          continue;
        }
        const beforeRows: Array<Record<string, string>> =
          payload.snapshot[table] || [];
        for (let j = 0; j < journalRows.length; j++) {
          let recordId: string =
            journalRows[j]['recordid'] || '';
          if (table === 'usersettings' &&
            recordId.indexOf('setting:') !== 0) {
            recordId = 'setting:' + recordId;
          }
          if (recordId === '') { throw new Error(
            'startup journal record identity missing'); }
          const predicates =
            new relationalStore.RdbPredicates(table);
          predicates.equalTo('id', recordId);
          const before = beforeRows.find(
            (row: Record<string, string>): boolean =>
              row['id'] === recordId);
          if (table === MOONLIGHT_CLOUD_TABLE &&
              before !== undefined) {
            const exactMoonlight: Record<string, string> | null =
              normalizeMoonlightCloudRowExact(before);
            if (exactMoonlight === null) {
              throw new Error(
                'Moonlight journal before-image shape invalid');
            }
            const pendingRecord: MoonlightRecord =
              moonlightRecordFromCloudRow(exactMoonlight);
            if (!moonlightValidateRecord(pendingRecord).valid ||
                pendingRecord.userId !== this.currentOwnerScopeId()) {
              throw new Error(
                'Moonlight journal before-image owner invalid');
            }
            if (!moonlightPhysicalMutationShouldRemainPending(
              pendingRecord.recordType, pendingRecord.deletedAt,
              this.moonlightSyncSelection.selectedScopes())) {
              // The user reduced consent while this physical mutation was
              // pending. Keep the local overlay/localonly=1 row for a future
              // re-selection, retain the cloud-first physical value, and
              // atomically retire only this no-longer-authorized upload.
              const journalId: string = journalRows[j]['id'] || '';
              if (journalId === '') {
                throw new Error(
                  'Moonlight journal identity missing');
              }
              const journalPredicate =
                new relationalStore.RdbPredicates(
                  LOCAL_MUTATION_JOURNAL_TABLE);
              journalPredicate.equalTo('id', journalId);
              if (!rdbSingleRowAffected(
                this.store.deleteSync(journalPredicate))) {
                throw new Error(
                  'Moonlight deselected journal retirement failed');
              }
              continue;
            }
          }
          const action:
            CloudBootstrapRecordReconcileAction =
            cloudBootstrapRecordReconcileAction(
              false,
              journalRows[j]['operation'] || '',
              before !== undefined);
          if (action === 'invalid') {
            throw new Error(
              'startup journal before-image missing');
          }
          this.store.deleteSync(predicates);
          if (before !== undefined &&
            !rdbInsertSucceeded(this.store.insertSync(
              table, before,
              relationalStore.ConflictResolution
                .ON_CONFLICT_REPLACE))) {
            throw new Error(
              'startup record reconcile insert failed');
          }
        }
      }
      return true;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        '事务内 journal 记录级 reconcile 失败: ' +
        safeError(err));
      return false;
    }
  }

  getLastSyncFailureKind(): CloudSyncFailureKind {
    return this.lastSyncFailureKind;
  }

  getLastSyncErrorMessage(): string {
    return cloudSyncProgressFailureMessage(
      this.lastSyncProgressCode,
      this.lastSyncProgressTable,
      this.lastSyncFailureKind
    );
  }

  private resetLastSyncDiagnostics(): void {
    this.lastSyncProgressCode = -1;
    this.lastSyncProgressTable = '';
    this.lastSyncBusinessErrorCode = 0;
    this.lastTableSyncDiagnosticsTable = '';
    this.lastTableSyncProgressCode = -1;
    this.lastTableSyncBusinessErrorCode = 0;
  }

  private applyOperationDiagnostics(result: CloudSyncOperationResult): void {
    this.lastSyncFailureKind = result.failureKind;
    if (result.ok) {
      this.lastSyncProgressCode = -1;
      this.lastSyncProgressTable = '';
      this.lastSyncBusinessErrorCode = 0;
      return;
    }
    const code: number = result.progressCode !== undefined &&
      Number.isSafeInteger(result.progressCode) && result.progressCode > 0
      ? result.progressCode : -1;
    this.lastSyncProgressCode = code;
    this.lastSyncProgressTable = code > 0 && result.progressTable !== undefined
      ? result.progressTable : '';
    this.lastSyncBusinessErrorCode = result.businessErrorCode !== undefined &&
      Number.isSafeInteger(result.businessErrorCode) && result.businessErrorCode > 0
      ? result.businessErrorCode : 0;
  }

  private async resetCloudNetworkStrategy(): Promise<CloudNetworkStrategyResetResult> {
    const mode: CloudNetworkStrategyResetResult = await this.cloudSyncExecutor.resetNetworkStrategy();
    this.cloudNetworkStrategyResetApplied = (mode !== 'unchanged');
    return mode;
  }

  pendingSyncTableCount(): number {
    return CloudSyncCoordinator.getInstance().pendingTableCount();
  }

  /** 本地备份专用：以稳定列顺序导出云表，不触发云同步。 */
  exportAllTableRows(): Record<string, Array<Record<string, string>>> {
    return this.portableBackupStore.exportAllTableRows(this.store, this.currentOwnerScopeId());
  }

  /**
   * A missing/incompatible optional schema is not allowed to break legacy
   * rollback snapshots or portable backups. The original eight-table
   * inventory remains complete and independently restorable.
   */
  private cloudSnapshotInventory(): string[] {
    return cloudSnapshotTableNames(this.moonlightStorageReady);
  }

  private exportTableRows(
    table: string,
    includeAllPhysicalOwners: boolean = false,
    store: relationalStore.RdbStore | null = this.store,
    owner: string = this.currentOwnerScopeId()
  ): Array<Record<string, string>> {
    const result: Array<Record<string, string>> = [];
    if (store === null) {
      throw new Error('portable backup store unavailable');
    }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      if (table !== 'cryptoparams' && !includeAllPhysicalOwners) {
        predicates.equalTo('userid', owner);
      }
      rows = store.querySync(predicates);
      const columns: string[] = localBackupColumnsForTable(table);
      // Column positions are fixed for a result set: look them up once, not per row (each failed lookup also
      // writes a native error log line, thousands of them during the startup cloud pull).
      const deletedIndex: number =
        rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const resultSet: relationalStore.ResultSet = rows;
      const columnIndexes: number[] = columns.map((column: string): number => resultSet.getColumnIndex(column));
      while (rows.goToNextRow()) {
        // Cloud deleted rows have no portable application-level tombstone
        // contract. Exclude them instead of stripping the system flag and
        // accidentally restoring them as live records.
        if (deletedIndex >= 0 && rows.getLong(deletedIndex) !== 0) {
          continue;
        }
        const row: Record<string, string> = {};
        for (let c = 0; c < columns.length; c++) {
          const index: number = columnIndexes[c];
          // Keep nullable migration columns absent instead of converting NULL
          // into an invalid typed value during a safety restore.
          if (index >= 0 && !rows.isColumnNull(index)) { row[columns[c]] = rows.getString(index); }
        }
        result.push(row);
      }
      result.sort((a: Record<string, string>, b: Record<string, string>): number =>
        (a['id'] || '').localeCompare(b['id'] || ''));
    } catch (err) {
      throw new Error(
        'portable backup table export failed table=' + table +
        ' — ' + safeError(err));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  private rowIsCloudDeleted(
    rows: relationalStore.ResultSet,
    deletedFlagIndex?: number
  ): boolean {
    const idx: number = deletedFlagIndex !== undefined
      ? deletedFlagIndex : rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
    return idx >= 0 && rows.getLong(idx) !== 0;
  }

  private countVisibleTableRows(table: string): number {
    if (!this.store) { return -1; }
    let count: number = 0;
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(new relationalStore.RdbPredicates(table));
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (!this.rowIsCloudDeleted(rows, deletedIndex)) { count++; }
      }
      return count;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] count visible rows failed table=' + table +
        ' err=' + safeError(err));
      return -1;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private countCloudDeletedRows(table: string): number {
    if (!this.store) { return -1; }
    let count: number = 0;
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(new relationalStore.RdbPredicates(table));
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) { count++; }
      }
      return count;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] count deleted rows failed table=' + table +
        ' err=' + safeError(err));
      return -1;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private async restoreProtectedTableRows(table: string,
    rows: Array<Record<string, string>>): Promise<boolean> {
    if (!this.store) { return false; }
    this.setAutomaticPushSuppressed(true);
    this.localRestoreActive = true;
    try {
      const columns: string[] = localBackupColumnsForTable(table);
      this.store.beginTransaction();
      if (this.store.deleteSync(new relationalStore.RdbPredicates(table)) < 0) {
        throw new Error('restore delete failed');
      }
      for (let i = 0; i < rows.length; i++) {
        const bucket: relationalStore.ValuesBucket = {};
        const keys: string[] = Object.keys(rows[i]);
        for (let k = 0; k < keys.length; k++) {
          if (columns.indexOf(keys[k]) < 0) { throw new Error('restore unknown column'); }
          bucket[keys[k]] = rows[i][keys[k]];
        }
        if (!rdbInsertSucceeded(this.store.insertSync(table, bucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('restore insert failed');
        }
      }
      this.commitTrackedTransaction();
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] protected snapshot restore failed table=' +
        table + ' err=' + safeError(err));
      return false;
    } finally {
      this.localRestoreActive = false;
      this.setAutomaticPushSuppressed(false);
    }
  }

  private async cleanCloudDeletedRows(table: string): Promise<boolean> {
    if (!this.store) { return false; }
    try {
      await this.store.cleanDirtyData(table);
      hilog.info(0x0001, 'CloudSync', '[CloudStore] cleaned cloud-deleted rows table=' + table);
      return true;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] clean dirty data failed table=' + table +
        ' err=' + safeError(err));
      return false;
    }
  }

  private hasAnyBusinessRows(): boolean {
    if (!this.store) { return false; }
    const tables: string[] = ['usersettings', 'remotehosts', 'rdpcredentials', 'rustdeskrelays',
      'sshkeys', 'totpentries', VNC_CLOUD_TABLE];
    for (let i = 0; i < tables.length; i++) {
      let rows: relationalStore.ResultSet | null = null;
      try {
        const predicates = new relationalStore.RdbPredicates(tables[i]);
        this.addCurrentOwnerPredicate(predicates);
        if (tables[i] === VNC_CLOUD_TABLE) {
          predicates.equalTo('deletedat', 0);
        }
        rows = this.store.querySync(predicates);
        const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (!this.rowIsCloudDeleted(rows, deletedIndex)) {
            return true;
          }
        }
      } catch (_queryError) {
        hilog.warn(0x0001, 'CloudSync', 'E_UPLOAD_BUSINESS_ROWS_UNREADABLE');
      } finally {
        if (rows !== null) { rows.close(); }
      }
    }
    // Moonlight owns a local-first overlay rather than writing directly into
    // its optional distributed table. Without this final probe, an account
    // containing only Moonlight hosts/settings is incorrectly reported empty
    // and can never enter the confirmed manual-upload path.
    let moonlightRows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(
        MOONLIGHT_LOCAL_TABLE);
      predicates.equalTo('userid', this.currentOwnerScopeId());
      predicates.equalTo('deletedat', 0);
      moonlightRows = this.store.querySync(predicates);
      if (moonlightRows.rowCount > 0) { return true; }
    } catch (_queryError) {
      hilog.warn(0x0001, 'CloudSync', 'E_UPLOAD_MOONLIGHT_ROWS_UNREADABLE');
    } finally {
      if (moonlightRows !== null) { moonlightRows.close(); }
    }
    return false;
  }

  /**
   * Return true only for active VNC secrets that are still encrypted with the
   * context-bound v2 envelope. Explicitly confirmed plain-v1 secrets are
   * already compatible with the global disabled state and must not block it.
   * Scan every owner table without applying the VNC selection projection so a
   * deselected or locked device cannot strand a secret owned by another device.
   */
  hasEncryptedVncSecrets(): boolean {
    if (!this.store) { return false; }
    const tables: string[] = [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE, LEGACY_VNC_CLOUD_TABLE];
    for (let i = 0; i < tables.length; i++) {
      const compatibilityTable: boolean = tables[i] === LEGACY_VNC_CLOUD_TABLE;
      try {
        const rows = this.store.querySync(new relationalStore.RdbPredicates(tables[i]));
        try {
          const deletedFlagIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
          while (rows.goToNextRow()) {
            if (deletedFlagIndex >= 0 && rows.getLong(deletedFlagIndex) === 1) { continue; }
            const record: VncRecord = this.vncRecordFromResult(rows);
            if (vncRecordHasActiveEncryptedCiphertext(record)) {
              return true;
            }
          }
        } finally {
          rows.close();
        }
      } catch (err) {
        if (!compatibilityTable) {
          hilog.error(0x0001, 'CloudSync', '[CloudStore] VNC crypto guard read failed table=' + tables[i] +
            ' err=' + safeError(err));
          return true;
        }
        // The renamed legacy table is optional. It is not registered as a
        // distributed table and is absent on clean installations.
      }
    }
    return false;
  }

  exportLocalExtensionRows(): Array<Record<string, string>> {
    return this.portableBackupStore.exportLocalExtensionRows(this.store, this.currentOwnerScopeId());
  }

  exportAllLocalTableRows(): Record<string, Array<Record<string, string>>> {
    return this.portableBackupStore.exportAllLocalTableRows(this.store, this.currentOwnerScopeId());
  }

  /** Capture one local-scope, transaction-consistent portable snapshot. */
  createPortableBackupSnapshot(): PortableBackupSnapshot {
    return this.portableBackupStore.createSnapshot();
  }

  /**
   * Reads the offline (device-local) store read-only and plans copying its own
   * rows into the signed-in account. The offline store is never written, so
   * leaving the account always shows the original offline data again.
   */
  async prepareDeviceLocalImport(
    openSecret: PortableSecretOpener | null = null
  ): Promise<DeviceLocalImportPreparation> {
    const owner: string = this.currentOwnerScopeId();
    const unavailable: DeviceLocalImportPreparation =
      { state: 'unavailable', ownerScopeId: owner, plan: null, counts: null };
    const context: common.Context | null = this.appContext;
    const sourceName: string = deviceLocalScopeToken(1).storeIdentity;
    if (context === null || !this.store || !this.initialized || this.currentLease === null ||
      this.currentScopeToken.kind !== 'huawei_account' ||
      this.currentScopeToken.storeIdentity === sourceName) {
      return unavailable;
    }
    if (!fileIo.accessSync(context.databaseDir + '/rdb/' + sourceName)) {
      return { state: 'absent', ownerScopeId: owner, plan: null, counts: null };
    }
    const lease: AccountSessionLease = cloneAccountSessionLease(this.currentLease);
    let source: relationalStore.RdbStore | null = null;
    let data: DeviceLocalImportSource | null = null;
    try {
      source = await relationalStore.getRdbStore(context, {
        name: sourceName,
        securityLevel: relationalStore.SecurityLevel.S1,
        isReadOnly: true
      });
      data = this.readDeviceLocalImportSource(source);
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync', 'device-local import read failed: ' + safeError(error));
    } finally {
      if (source !== null) {
        try { await source.close(); } catch (_closeError) {
          hilog.warn(0x0001, 'CloudSync', 'E_OFFLINE_IMPORT_SOURCE_CLOSE_FAILED');
        }
      }
    }
    if (data === null || !this.store || !accountSessionLeaseEquals(this.currentLease, lease)) {
      return unavailable;
    }
    const tally: PortableSecretTranscodeTally = { opened: 0, unreadable: 0, withheld: 0 };
    if (openSecret !== null) { data = openDeviceLocalImportSecrets(data, openSecret, tally); }
    if (deviceLocalImportBlockedByEncryption(data)) {
      return {
        state: 'encrypted', ownerScopeId: owner, plan: null, counts: null,
        sourceCryptoRows: data.tables['cryptoparams'] || []
      };
    }
    const existingIds: Record<string, string[]> = {};
    const targetTables: string[] =
      deviceLocalImportTableNames().concat(deviceLocalImportLocalTableNames());
    for (let i = 0; i < targetTables.length; i++) {
      existingIds[targetTables[i]] = this.physicalRowIds(targetTables[i]);
    }
    existingIds['localextensions'] = this.physicalRowIds('localextensions');
    const existingUserSettings: Record<string, string> = {};
    const planned: DeviceLocalImportPlanResult | null =
      deviceLocalImportPlan(data, owner, existingIds, existingUserSettings);
    if (planned === null) { return unavailable; }
    return {
      state: deviceLocalImportTotal(planned.counts) > 0 ? 'ready' : 'empty',
      ownerScopeId: owner,
      plan: planned.plan,
      counts: planned.counts,
      skippedSecrets: openSecret === null ? undefined : tally.unreadable + tally.withheld
    };
  }

  private readDeviceLocalImportSource(source: relationalStore.RdbStore): DeviceLocalImportSource {
    const tables: Record<string, Array<Record<string, string>>> = {};
    const tableNames: string[] = deviceLocalImportTableNames().concat(['cryptoparams']);
    for (let i = 0; i < tableNames.length; i++) {
      if (this.storeTableExists(source, tableNames[i])) {
        tables[tableNames[i]] = this.readImportRows(
          source, tableNames[i], localBackupColumnsForTable(tableNames[i]), true);
      }
    }
    const localTables: Record<string, Array<Record<string, string>>> = {};
    const localNames: string[] = deviceLocalImportLocalTableNames();
    for (let i = 0; i < localNames.length; i++) {
      if (this.storeTableExists(source, localNames[i])) {
        localTables[localNames[i]] = this.readImportRows(
          source, localNames[i], localBackupLocalTableColumns(localNames[i]), false);
      }
    }
    const extensions: Array<Record<string, string>> = [];
    const dynamicLanHosts: Array<Record<string, string>> = [];
    if (this.storeTableExists(source, 'localextensions')) {
      const rows: Array<Record<string, string>> = this.readImportRows(
        source, 'localextensions', localBackupLocalExtensionColumns(), true);
      for (let i = 0; i < rows.length; i++) {
        const extensionTable: string = rows[i]['tablename'] || '';
        if (extensionTable === DYNAMIC_LAN_HOST_EXTENSION_TABLE) {
          dynamicLanHosts.push(rows[i]);
        } else if (lanLocalExtensionMayEnterPortableBackup(extensionTable)) {
          extensions.push(rows[i]);
        }
      }
    }
    const cryptoContractRows: Array<Record<string, string>> = tables['cryptoparams'] || [];
    const sourceHasActiveCrypto: boolean =
      backupCryptoContractFromRows(cryptoContractRows).configured;
    if (!sourceHasActiveCrypto) {
      this.stripSupersededEncryptedVncCloudRows(tables, localTables);
    }
    return { tables, extensions, localTables, dynamicLanHosts };
  }

  /**
   * D2 P0-2 defense-in-depth: When E2EE is disabled, strip any stale encrypted_v2/v3 secret row
   * in vncrecordv2 whose id is superseded by a winning plain_explicit_v1 row in vnclocalrecords.
   */
  private stripSupersededEncryptedVncCloudRows(
    tables: Record<string, Array<Record<string, string>>>,
    localTables: Record<string, Array<Record<string, string>>>
  ): void {
    const cloudRows: Array<Record<string, string>> | undefined = tables[VNC_CLOUD_TABLE];
    const localRows: Array<Record<string, string>> | undefined = localTables[VNC_LOCAL_TABLE];
    if (!cloudRows || cloudRows.length === 0 || !localRows || localRows.length === 0) { return; }
    const plainLocalById: Map<string, VncRecord> = new Map<string, VncRecord>();
    for (let i = 0; i < localRows.length; i++) {
      const rec: VncRecord = vncRecordFromCloudRow(localRows[i]);
      if (rec.recordType === 'secret' && !vncRecordHasActiveEncryptedCiphertext(rec)) {
        const existing: VncRecord | undefined = plainLocalById.get(rec.id);
        if (existing === undefined || vncRecordWins(rec, existing)) {
          plainLocalById.set(rec.id, rec);
        }
      }
    }
    if (plainLocalById.size === 0) { return; }
    tables[VNC_CLOUD_TABLE] = cloudRows.filter((row: Record<string, string>): boolean => {
      const cloudRec: VncRecord = vncRecordFromCloudRow(row);
      if (cloudRec.recordType !== 'secret' || !vncRecordHasActiveEncryptedCiphertext(cloudRec)) {
        return true;
      }
      const localPlain: VncRecord | undefined = plainLocalById.get(cloudRec.id);
      return !(localPlain !== undefined && vncRecordWins(localPlain, cloudRec));
    });
  }

  /** Same projection as the portable backup export (tables skip NULLs; local tables keep them). */
  private readImportRows(source: relationalStore.RdbStore, table: string, columns: string[],
    skipNulls: boolean): Array<Record<string, string>> {
    const result: Array<Record<string, string>> = [];
    const rows: relationalStore.ResultSet = source.querySync(new relationalStore.RdbPredicates(table));
    try {
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (deletedIndex >= 0 && rows.getLong(deletedIndex) !== 0) { continue; }
        const row: Record<string, string> = {};
        for (let c = 0; c < columns.length; c++) {
          const index: number = rows.getColumnIndex(columns[c]);
          if (index >= 0 && (!skipNulls || !rows.isColumnNull(index))) { row[columns[c]] = rows.getString(index); }
        }
        result.push(row);
      }
    } finally {
      rows.close();
    }
    return result;
  }

  private storeTableExists(source: relationalStore.RdbStore, table: string): boolean {
    const rows: relationalStore.ResultSet = source.querySqlSync(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?", [table]);
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  /**
   * Offline-import only: device-stored LAN/SSH hosts. They stay in
   * localextensions, never enter a mutation journal and are never uploaded.
   * Uses pre-transaction committed snapshots (`extensionPreRead`) plus in-tx
   * `mergedOwners` so ZERO querySync() calls occur inside the open transaction (I-01).
   */
  private insertImportedDynamicLanHosts(
    requireRestoreTransaction: () => void,
    rows: Array<Record<string, string>>,
    extensionPreRead: PortableExtensionPreRead,
    mergedOwners: Set<string>
  ): number {
    requireRestoreTransaction();
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) { throw new Error('portable restore store unavailable'); }
    const allowed: string[] = localBackupLocalExtensionColumns();
    let inserted: number = 0;
    for (let i = 0; i < rows.length; i++) {
      requireRestoreTransaction();
      const id: string = rows[i]['id'] || '';
      const recordId: string = rows[i]['recordid'] || '';
      if (rows[i]['tablename'] !== DYNAMIC_LAN_HOST_EXTENSION_TABLE ||
        id !== DYNAMIC_LAN_HOST_EXTENSION_TABLE + ':' + recordId) {
        throw new Error('offline import dynamic host identity invalid');
      }
      const payload: Record<string, string> =
        this.portableBackupStore.parsePortableExtensionPayload(rows[i]['payload'], DYNAMIC_LAN_HOST_EXTENSION_TABLE);
      if (payload['ownerid'] !== this.currentOwnerScopeId()) {
        throw new Error('offline import dynamic host owner mismatch');
      }
      if (extensionPreRead.existingPayloads.has(id) ||
        extensionPreRead.existingPhysicalHostIds.has(recordId) ||
        mergedOwners.has('remotehosts:' + recordId)) {
        continue;
      }
      const bucket: relationalStore.ValuesBucket = {};
      const keys: string[] = Object.keys(rows[i]);
      for (let k = 0; k < keys.length; k++) {
        if (allowed.indexOf(keys[k]) < 0) {
          throw new Error('offline import dynamic host unknown column: ' + keys[k]);
        }
        bucket[keys[k]] = keys[k] === 'updatedat' ? Number(rows[i][keys[k]]) || Date.now() : rows[i][keys[k]];
      }
      if (!rdbInsertSucceeded(store.insertSync('localextensions', bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_ABORT))) {
        throw new Error('offline import dynamic host insert failed');
      }
      extensionPreRead.existingPayloads.set(id, rows[i]['payload'] || '{}');
      inserted++;
    }
    return inserted;
  }

  private physicalRowExists(table: string, id: string): boolean {
    if (!this.store) { return false; }
    const predicates = new relationalStore.RdbPredicates(table);
    predicates.equalTo('id', id);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates, ['id']);
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  /** Every id physically present in the current store, for any owner or delete state. */
  private physicalRowIds(table: string): string[] {
    const ids: string[] = [];
    if (!this.store || !this.storeTableExists(this.store, table)) { return ids; }
    const rows: relationalStore.ResultSet =
      this.store.querySync(new relationalStore.RdbPredicates(table), ['id']);
    try {
      while (rows.goToNextRow()) { ids.push(rows.getString(rows.getColumnIndex('id'))); }
    } finally {
      rows.close();
    }
    return ids;
  }

  private portableOwnerTable(table: string): boolean {
    return [
      'usersettings', 'remotehosts', 'rdpcredentials',
      'rustdeskrelays', 'sshkeys', 'totpentries',
      VNC_CLOUD_TABLE, VNC_LOCAL_TABLE,
      MOONLIGHT_CLOUD_TABLE, MOONLIGHT_LOCAL_TABLE
    ].indexOf(table) >= 0;
  }

  private portableRowExists(
    table: string, id: string, store: relationalStore.RdbStore | null = this.store,
    owner: string = this.currentOwnerScopeId()
  ): boolean {
    if (store === null) { return false; }
    const predicates = new relationalStore.RdbPredicates(table);
    predicates.equalTo('id', id);
    if (this.portableOwnerTable(table)) {
      predicates.equalTo('userid', owner);
    }
    const rows: relationalStore.ResultSet =
      store.querySync(predicates);
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  private portableRemoteHostMergeUsesConnectTimeCredentials(
    hostId: string,
    incoming: Record<string, string>,
    extensionPreRead: PortableExtensionPreRead | null = null
  ): boolean {
    if (!this.store || hostId === '') { return false; }
    let existing: Record<string, string> = {};
    if (extensionPreRead !== null) {
      existing = extensionPreRead.existingHostMetadata.get(hostId) || {};
    } else {
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', hostId);
      this.addCurrentOwnerPredicate(predicates);
      const rows: relationalStore.ResultSet = this.store.querySync(predicates);
      try {
        if (rows.goToFirstRow()) {
          existing['protocol'] = rows.getString(rows.getColumnIndex('protocol'));
          existing['displayconfig'] = rows.getString(
            rows.getColumnIndex('displayconfig'));
        }
      } finally {
        rows.close();
      }
    }
    return remoteHostMergeUsesConnectTimeRdpCredentials(existing, incoming);
  }

  /**
   * Caller owns the portable-restore transaction.
   * P0-3: Only scrub when a pre-existing `remotehosts:<hostId>` extension row actually exists,
   * and update `extensionPreRead.existingPayloads` so `mergePortableExtensions` sees the written
   * row and uses `updateSync` instead of colliding on `ON_CONFLICT_ABORT`.
   */
  private scrubStoredRemoteHostExtensionCredentialReference(
    hostId: string,
    extensionPreRead: PortableExtensionPreRead | null = null
  ): void {
    const extId: string = 'remotehosts:' + hostId;
    let existing: Record<string, string> = {};
    if (extensionPreRead !== null) {
      const existingRaw: string | undefined = extensionPreRead.existingPayloads.get(extId);
      if (existingRaw === undefined) {
        return;
      }
      try {
        existing = JSON.parse(existingRaw || '{}') as Record<string, string>;
      } catch (_e) {
        existing = {};
      }
    } else {
      existing = this.loadLocalExtension('remotehosts', hostId);
    }
    const extensionRow: Record<string, string> = {};
    extensionRow['id'] = extId;
    extensionRow['tablename'] = 'remotehosts';
    extensionRow['recordid'] = hostId;
    extensionRow['payload'] = JSON.stringify(existing);
    const sanitized: RdpConnectTimeRowSanitization =
      sanitizeRemoteHostExtensionForRdpCredentialPolicy(
        extensionRow, [hostId]);
    const nextPayload: string = sanitized.row['payload'] || '{}';
    const values: Record<string, string> =
      JSON.parse(nextPayload) as Record<string, string>;
    if (!this.saveLocalExtension('remotehosts', hostId, values)) {
      throw new Error(
        'portable restore connect_time extension scrub failed: ' + hostId);
    }
    if (extensionPreRead !== null) {
      extensionPreRead.existingPayloads.set(extId, nextPayload);
    }
  }

  /**
   * With `inserted` (offline import) the merge is insert-only: an id already in
   * the table for any owner is left untouched, re-checked inside the transaction.
   */
  private mergePortableRows(
    requireRestoreTransaction: () => void,
    table: string, rows: Array<Record<string, string>>,
    inserted: Set<string> | null = null,
    mergedOwners: Set<string> | null = null,
    mergedConnectTimeHostIds: Set<string> | null = null,
    targetResetEpoch: number = 0,
    mergeableSettingIds: Set<string> | null = null,
    extensionPreRead: PortableExtensionPreRead | null = null,
    replaceDirectly: boolean = false
  ): number {
    requireRestoreTransaction();
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) {
      throw new Error('portable restore store unavailable');
    }
    const allowed: string[] =
      localBackupLocalTableNames().indexOf(table) >= 0
      ? localBackupLocalTableColumns(table)
      : localBackupColumnsForTable(table);
    let changed: number = 0;
    for (let i = 0; i < rows.length; i++) {
      requireRestoreTransaction();
      let source: Record<string, string> = table === 'remotehosts'
        ? sanitizeRemoteHostRowForRdpCredentialPolicy(rows[i]).row
        : rows[i];
      const id: string = source['id'] || '';
      if (id === '') {
        throw new Error('portable restore row identity missing: ' + table);
      }
      const allowMergedSettingUpdate: boolean = table === 'usersettings' &&
        mergeableSettingIds !== null && mergeableSettingIds.has(id);
      if (inserted !== null && !allowMergedSettingUpdate && !replaceDirectly && this.physicalRowExists(table, id)) { continue; }
      if (this.portableOwnerTable(table) &&
        source['userid'] !== this.currentOwnerScopeId()) {
        throw new Error('portable restore owner mismatch: ' + table);
      }
      const connectTimeRemoteHost: boolean = table === 'remotehosts' &&
        this.portableRemoteHostMergeUsesConnectTimeCredentials(id, source, extensionPreRead);
      if (table === MOONLIGHT_LOCAL_TABLE) {
        if (source['localonly'] !== '1' ||
            Object.keys(source).length !==
              MOONLIGHT_LOCAL_RECORD_COLUMNS.length) {
          throw new Error(
            'portable restore invalid Moonlight row: ' + id);
        }
        let candidate: MoonlightRecord =
          moonlightRecordFromCloudRow(source);
        if (!moonlightValidateRecord(candidate).valid) {
          throw new Error(
            'portable restore invalid Moonlight row: ' + id);
        }
        const lease: AccountSessionLease | null = this.currentAccountLease();
        if (lease === null || !this.isLeaseCurrent(lease)) {
          throw new Error('portable restore Moonlight lease unavailable');
        }
        let current: MoonlightRecord | null = null;
        let currentLocalOnly: number = -1;
        try {
          current = this.findMoonlightLocalRecordRaw(lease, id);
          if (current !== null) {
            currentLocalOnly = this.findMoonlightLocalOnlyFlag(lease, id);
          }
        } catch (_error) {
          // A valid portable row is a safe owner-scoped recovery source for an
          // unreadable prerelease row with the same identity. Preserve only a
          // redacted diagnostic marker, then let the normal transaction replace
          // that single damaged row without disturbing newer healthy records.
          if (current === null) {
            this.recordMoonlightQuarantine(lease, id,
              'restore_replaced_unreadable_current', '');
          }
        }
        const aliasFenceId: string =
          moonlightRestoreAliasFenceId(candidate);
        if (aliasFenceId !== '' && aliasFenceId !== candidate.id) {
          const aliasBoundary: MoonlightRecord | null =
            this.findMoonlightLocalRecordRaw(lease, aliasFenceId);
          if (aliasBoundary !== null &&
              moonlightValidateRecord(aliasBoundary).valid &&
              aliasBoundary.deletedAt > 0 &&
              aliasBoundary.resetEpoch >= candidate.resetEpoch) {
            this.recordMoonlightQuarantine(lease, candidate.id,
              'portable_restore_legacy_alias_blocked_by_tombstone',
              candidate.payloadHashSha256);
            continue;
          }
        }
        if (current !== null) {
          if (!moonlightValidateRecord(current).valid ||
              !moonlightLocalOnlyFlagIsValid(currentLocalOnly)) {
            this.recordMoonlightQuarantine(lease, current.id,
              !moonlightValidateRecord(current).valid ?
                'restore_replaced_invalid_current' :
                'restore_replaced_invalid_localonly',
              /^[0-9a-f]{64}$/.test(current.payloadHashSha256) ?
                current.payloadHashSha256 : '');
          } else {
            const decision = resolveMoonlightRecordConflict(
              current, candidate, null);
            if (decision.action === 'keep_current') {
              continue;
            }
            if (decision.action === 'quarantine_candidate' ||
                decision.action === 'quarantine_both' ||
                decision.record === null) {
              this.recordMoonlightQuarantine(lease, candidate.id,
                'portable_restore_' + decision.reason,
                candidate.payloadHashSha256);
              continue;
            }
            candidate = MoonlightRecord.fromJSON(decision.record.toJSON());
          }
        }
        source = moonlightRecordToCloudRow(candidate);
        source['localonly'] = '1';
      }
      const bucket: relationalStore.ValuesBucket = {};
      const keys: string[] = Object.keys(source);
      for (let k = 0; k < keys.length; k++) {
        if (allowed.indexOf(keys[k]) < 0) {
          throw new Error(
            'portable restore unknown column: ' + table + '/' +
            keys[k]);
        }
        bucket[keys[k]] = source[keys[k]];
      }
      if (connectTimeRemoteHost) {
        // Partial/redacted restore omits secret columns by design. Explicitly
        // overwrite any older saved-mode values left in the existing row once
        // the effective merged policy becomes connect_time.
        bucket['username'] = '';
        bucket['password'] = '';
        bucket['passward'] = '';
        bucket['rdpcredentialid'] = '';
      }
      if (table === 'cryptoparams' && source['key'] === 'vnc_reset_epoch') {
        const incomingEpochRaw: number = Number(source['value'] || '');
        const incomingEpoch: number = Number.isFinite(incomingEpochRaw) && incomingEpochRaw > 0
          ? Math.floor(incomingEpochRaw) : 0;
        const clampedEpoch: number = Math.max(targetResetEpoch, incomingEpoch);
        bucket['value'] = clampedEpoch.toString();
      }
      if (table === VNC_CLOUD_TABLE || table === VNC_LOCAL_TABLE) {
        bucket['resetepoch'] = targetResetEpoch;
        const validationRow: Record<string, string> = {};
        for (let k = 0; k < keys.length; k++) {
          validationRow[keys[k]] = source[keys[k]];
        }
        validationRow['resetepoch'] = targetResetEpoch.toString();
        if (!vncRecordIsValid(vncRecordFromCloudRow(validationRow))) {
          throw new Error('portable restore invalid VNC row: ' + id);
        }
      }
      if (table === MOONLIGHT_LOCAL_TABLE) {
        // Reassert the local-first boundary even if a caller constructed the
        // plan manually rather than through LocalBackupPolicy.
        bucket['localonly'] = 1;
      }
      requireRestoreTransaction();
      if (replaceDirectly) {
        // P0-2 / I-01: When adopting cryptoparams after clearCryptoSecretsInActiveTransaction(),
        // never call portableRowExists() (querySync) inside the same open transaction; replace directly.
        if (!rdbInsertSucceeded(
          store.insertSync(
            table, bucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error(
            'portable restore replace failed: ' + table + '/' + id);
        }
      } else {
        const exists: boolean = this.portableRowExists(table, id);
        requireRestoreTransaction();
        if (exists) {
          const predicates = new relationalStore.RdbPredicates(table);
          predicates.equalTo('id', id);
          if (this.portableOwnerTable(table)) {
            this.addCurrentOwnerPredicate(predicates);
          }
          if (!rdbSingleRowAffected(
            store.updateSync(bucket, predicates))) {
            throw new Error(
              'portable restore update failed: ' + table + '/' + id);
          }
        } else if (!rdbInsertSucceeded(
          store.insertSync(
            table, bucket,
            relationalStore.ConflictResolution.ON_CONFLICT_ABORT))) {
          throw new Error(
            'portable restore insert failed: ' + table + '/' + id);
        }
      }
      if (inserted !== null) { inserted.add(table + ':' + id); }
      if (mergedOwners !== null &&
        (table === 'remotehosts' || table === 'rdpcredentials' || table === 'sshkeys')) {
        mergedOwners.add(table + ':' + id);
      }
      if (connectTimeRemoteHost) {
        if (mergedConnectTimeHostIds !== null) { mergedConnectTimeHostIds.add(id); }
        // The extension section may be absent or omit this host. Clear an
        // already-durable local reference in this same atomic transaction;
        // startup cleanup is only a legacy fallback, never the correctness
        // boundary for a successful restore.
        requireRestoreTransaction();
        this.scrubStoredRemoteHostExtensionCredentialReference(id, extensionPreRead);
      }
      changed++;
    }
    return changed;
  }

  private preReadPortableExtensionContext(): PortableExtensionPreRead {
    const existingOwners: Set<string> = new Set<string>();
    const existingConnectTimeHostIds: Set<string> = new Set<string>();
    const existingPayloads: Map<string, string> = new Map<string, string>();
    const existingPhysicalHostIds: Set<string> = new Set<string>();
    const existingHostMetadata: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();
    if (!this.store) {
      return {
        existingOwners, existingConnectTimeHostIds, existingPayloads,
        existingPhysicalHostIds, existingHostMetadata
      };
    }
    const physHostRows: relationalStore.ResultSet =
      this.store.querySync(new relationalStore.RdbPredicates('remotehosts'), ['id']);
    try {
      const idIdx: number = physHostRows.getColumnIndex('id');
      while (physHostRows.goToNextRow()) {
        const id: string = idIdx >= 0 ? physHostRows.getString(idIdx) : '';
        if (id !== '') { existingPhysicalHostIds.add(id); }
      }
    } finally {
      physHostRows.close();
    }
    const ownerTables: string[] = ['remotehosts', 'rdpcredentials', 'sshkeys'];
    for (let t = 0; t < ownerTables.length; t++) {
      const table: string = ownerTables[t];
      const predicates = new relationalStore.RdbPredicates(table);
      this.addCurrentOwnerPredicate(predicates);
      const rows: relationalStore.ResultSet = this.store.querySync(predicates);
      try {
        const idIdx: number = rows.getColumnIndex('id');
        const protoIdx: number = table === 'remotehosts' ? rows.getColumnIndex('protocol') : -1;
        const dcIdx: number = table === 'remotehosts' ? rows.getColumnIndex('displayconfig') : -1;
        while (rows.goToNextRow()) {
          const id: string = idIdx >= 0 ? rows.getString(idIdx) : '';
          if (id === '') { continue; }
          existingOwners.add(table + ':' + id);
          if (table === 'remotehosts') {
            const source: Record<string, string> = {};
            source['id'] = id;
            source['protocol'] = protoIdx >= 0 ? rows.getString(protoIdx) : '';
            source['displayconfig'] = dcIdx >= 0 ? rows.getString(dcIdx) : '';
            existingHostMetadata.set(id, source);
            if (remoteHostRowUsesConnectTimeRdpCredentials(source)) {
              existingConnectTimeHostIds.add(id);
            }
          }
        }
      } finally {
        rows.close();
      }
    }
    const extRows: relationalStore.ResultSet =
      this.store.querySync(new relationalStore.RdbPredicates('localextensions'));
    try {
      const idIdx: number = extRows.getColumnIndex('id');
      const payloadIdx: number = extRows.getColumnIndex('payload');
      while (extRows.goToNextRow()) {
        const id: string = idIdx >= 0 ? extRows.getString(idIdx) : '';
        if (id === '') { continue; }
        existingPayloads.set(id, payloadIdx >= 0 ? extRows.getString(payloadIdx) : '{}');
      }
    } finally {
      extRows.close();
    }
    return {
      existingOwners, existingConnectTimeHostIds, existingPayloads,
      existingPhysicalHostIds, existingHostMetadata
    };
  }

  /**
   * P0-5 / I-01: Uses pre-transaction committed snapshots (`preRead`) combined with
   * owners merged inside this transaction (`mergedOwners`, `mergedConnectTimeHostIds`)
   * so ZERO querySync() calls occur inside the uncommitted transaction.
   */
  private mergePortableExtensions(
    requireRestoreTransaction: () => void,
    rows: Array<Record<string, string>>,
    connectTimeHostIds: string[],
    inserted: Set<string> | null = null,
    preRead: PortableExtensionPreRead | null = null,
    mergedOwners: Set<string> | null = null,
    mergedConnectTimeHostIds: Set<string> | null = null
  ): number {
    requireRestoreTransaction();
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) {
      throw new Error('portable extension restore store unavailable');
    }
    const allowed: string[] = localBackupLocalExtensionColumns();
    let changed: number = 0;
    for (let i = 0; i < rows.length; i++) {
      requireRestoreTransaction();
      const rawTable: string = rows[i]['tablename'] || '';
      const rawRecordId: string = rows[i]['recordid'] || '';
      const effectiveConnectTimeHostIds: string[] = connectTimeHostIds.slice();
      const storedConnectTime: boolean = rawTable === 'remotehosts' && rawRecordId !== '' &&
        ((preRead !== null && preRead.existingConnectTimeHostIds.has(rawRecordId)) ||
          (mergedConnectTimeHostIds !== null && mergedConnectTimeHostIds.has(rawRecordId)));
      if (storedConnectTime && effectiveConnectTimeHostIds.indexOf(rawRecordId) < 0) {
        effectiveConnectTimeHostIds.push(rawRecordId);
      }
      const source: Record<string, string> =
        sanitizeRemoteHostExtensionForRdpCredentialPolicy(
          rows[i], effectiveConnectTimeHostIds).row;
      const id: string = source['id'] || '';
      const table: string = source['tablename'] || '';
      const recordId: string = source['recordid'] || '';
      const extensionExistsBefore: boolean = preRead !== null ? preRead.existingPayloads.has(id) : false;
      // Insert-only: extensions follow only owner rows inserted by this merge.
      if (inserted !== null &&
        (!inserted.has(table + ':' + recordId) || extensionExistsBefore)) {
        continue;
      }
      const ownerTable: string = table === RDP_RESTRICTED_ADMIN_SECRET_TABLE ? 'remotehosts' : table;
      const ownerKey: string = ownerTable + ':' + recordId;
      const validOwnerTable: boolean =
        ownerTable === 'remotehosts' || ownerTable === 'rdpcredentials' || ownerTable === 'sshkeys';
      const ownerExists: boolean = validOwnerTable && (
        (preRead !== null && preRead.existingOwners.has(ownerKey)) ||
        (mergedOwners !== null && mergedOwners.has(ownerKey))
      );
      if (id !== table + ':' + recordId ||
        table === RDP_RESTRICTED_ADMIN_SECRET_TABLE ||
        !ownerExists) {
        hilog.warn(0x0001, 'CloudSync',
          'portable extension skipped (invalid owner/reference): ' + id);
        continue;
      }
      const incomingPayload: Record<string, string> =
        this.portableBackupStore.parsePortableExtensionPayload(source['payload'], table);
      const existingRaw: string | undefined = preRead !== null ? preRead.existingPayloads.get(id) : undefined;
      const exists: boolean = existingRaw !== undefined;
      let merged: Record<string, string> = {};
      if (table === 'remotehosts') {
        merged = this.portableBackupStore.parsePortableExtensionPayload(existingRaw, table);
      } else if (exists) {
        try {
          merged = this.portableBackupStore.parsePortableExtensionPayload(existingRaw, table);
        } catch (_error) {
          hilog.warn(0x0001, 'CloudSync', 'portable restore replacing unreadable display metadata');
        }
      }
      // Restored SSH/RDP trust arrives as candidates; it never replaces a
      // trust decision this device already made.
      const incoming: Record<string, string> = table === 'remotehosts'
        ? mergeRestoredRemoteHostDeviceTrust(merged, incomingPayload)
        : incomingPayload;
      const incomingKeys: string[] = Object.keys(incoming);
      for (let k = 0; k < incomingKeys.length; k++) {
        merged[incomingKeys[k]] = incoming[incomingKeys[k]];
      }
      const mergedRow: Record<string, string> = {};
      mergedRow['id'] = id;
      mergedRow['tablename'] = table;
      mergedRow['recordid'] = recordId;
      mergedRow['payload'] = JSON.stringify(merged);
      const safeMerged: Record<string, string> =
        sanitizeRemoteHostExtensionForRdpCredentialPolicy(
          mergedRow, effectiveConnectTimeHostIds).row;
      const bucket: relationalStore.ValuesBucket = {};
      const keys: string[] = Object.keys(source);
      for (let k = 0; k < keys.length; k++) {
        if (allowed.indexOf(keys[k]) < 0) {
          throw new Error(
            'portable extension unknown column: ' + keys[k]);
        }
        bucket[keys[k]] = source[keys[k]];
      }
      const finalPayload: string = safeMerged['payload'] || '{}';
      bucket['payload'] = finalPayload;
      const predicates = new relationalStore.RdbPredicates('localextensions');
      predicates.equalTo('id', id);
      if (exists) {
        if (!rdbSingleRowAffected(
          store.updateSync(bucket, predicates))) {
          throw new Error(
            'portable extension update failed: ' + id);
        }
      } else if (!rdbInsertSucceeded(
        store.insertSync(
          'localextensions', bucket,
          relationalStore.ConflictResolution.ON_CONFLICT_ABORT))) {
        throw new Error(
          'portable extension insert failed: ' + id);
      }
      if (preRead !== null) {
        preRead.existingPayloads.set(id, finalPayload);
      }
      changed++;
    }
    return changed;
  }

  /** This device's crypto contract (salt and verifier) for restore decisions. */
  private currentCryptoContract(): BackupCryptoContract {
    return backupCryptoContract(
      this.readCryptoParamForCurrentStore('crypto_salt'),
      this.readCryptoParamForCurrentStore('crypto_verifier'));
  }

  /**
   * What a restore of this full backup would do with its crypto data
   * (preview). It looks at the same adapted plan the restore applies, so
   * rows the plan quarantines cannot change the answer.
   */
  portableBackupCryptoRestoreDecision(
    document: LocalBackupDocument
  ): BackupCryptoRestoreDecision {
    const targetResetEpoch: number = this.readVncResetEpoch();
    const plan: PortableBackupRestorePlan | null = adaptLocalBackupDocumentForRestore(
      document, this.currentOwnerScopeId(), document.version < 3);
    if (plan !== null) {
      return planForTargetCryptoContract(plan, this.currentCryptoContract(), targetResetEpoch).decision;
    }
    return portableRestoreCryptoDecision({
      tables: document.tables,
      extensions: document.extensions || [],
      localTables: document.localTables || {}
    }, this.currentCryptoContract(), targetResetEpoch);
  }

  readPortableBackupRestoreReceipt(digest: string, lease: AccountSessionLease): CloudMetadataReadResult {
    return this.portableBackupStore.readRestoreReceipt(digest, lease);
  }

  storePortableBackupRestoreProgress(receipt: LocalBackupRestoreReceipt,
    previous: string, lease: AccountSessionLease): boolean {
    return this.portableBackupStore.storeRestoreProgress(receipt, previous, lease);
  }

  countPendingPortableBackupRestores(lease: AccountSessionLease): number {
    return this.portableBackupStore.countPendingRestores(lease);
  }

  /** Decision applied by the last successful portable restore ('' before any). */
  lastPortableRestoreCryptoDecision(): string {
    return this.lastPortableCryptoDecision;
  }

  /**
   * Apply a validated portable plan as a field-level merge. Missing sections
   * and missing columns are no-ops, so an old/redacted backup cannot clear a
   * newer table or overwrite an existing password with NULL. A device's own
   * master-password contract is never replaced (see BackupCryptoContractPolicy).
   */
  async mergePortableBackup(
    sourcePlan: PortableBackupRestorePlan,
    restoreLease: AccountSessionLease | null = null,
    receipt: LocalBackupRestoreReceipt | null = null,
    completedReceipt: string | null = null
  ): Promise<boolean> {
    if (!this.portableBackupStore.admitRestoreReceipt(receipt, restoreLease, completedReceipt)) {
      return false;
    }
    let plan: PortableBackupRestorePlan = sourcePlan;
    // Read before the crypto plan rebuilds the object without the optional fields.
    const inserted: Set<string> | null = sourcePlan.insertOnly === true ? new Set<string>() : null;
    const mergeableSettingIds: Set<string> | null =
      sourcePlan.mergeableSettingIds !== undefined && sourcePlan.mergeableSettingIds.length > 0
        ? new Set<string>(sourcePlan.mergeableSettingIds) : null;
    const fullBackup: boolean =
      plan.sensitivityMode === 'full';
    const restoreStore: relationalStore.RdbStore | null = this.store;
    if (restoreStore === null ||
      plan.restoreMode !== 'merge' ||
      plan.targetAccountScope !== this.currentOwnerScopeId() ||
      (!fullBackup &&
        plan.presentTables.indexOf('cryptoparams') >= 0)) {
      return false;
    }
    const transactionLease: AccountSessionLease | null = this.currentAccountLease();
    const ownsRestoreTransaction = (): boolean =>
      this.store === restoreStore && accountSessionLeaseEquals(this.currentLease, transactionLease) &&
      (restoreLease === null || this.isLeaseCurrent(restoreLease));
    const requireRestoreTransaction = (): void => {
      if (!ownsRestoreTransaction()) { throw new Error('portable restore lease expired'); }
    };
    this.setAutomaticPushSuppressed(true);
    this.localRestoreActive = true;
    let transactionStarted: boolean = false;
    let transactionCommitted: boolean = false;
    let cryptoDecision: BackupCryptoRestoreDecision = 'keep_target';
    try {
      // Pre-read committed target contract, reset epoch, and extension owners BEFORE
      // beginTransaction() so zero in-tx querySync() calls depend on uncommitted rows (P0-5 / I-01).
      const targetResetEpoch: number = this.readVncResetEpoch();
      if (fullBackup) {
        const resolved: PortableRestoreCryptoPlan =
          planForTargetCryptoContract(plan, this.currentCryptoContract(), targetResetEpoch);
        plan = resolved.plan;
        cryptoDecision = resolved.decision;
        if (cryptoDecision === 'adopt' && !this.externalCryptoContractWriteAllowed(this.currentLease)) {
          return false;
        }
        hilog.info(0x0001, 'CloudSync',
          'portable restore crypto decision=' + cryptoDecision);
      }
      // D2 P0-1: When adopting a backup's higher reset epoch, all merged VNC rows AND pre-existing
      // target non-secret VNC rows must align with the adopted effectiveResetEpoch so restored VNC
      // records are never hidden by loadVncRecordsFromTable (resetEpoch !== currentResetEpoch).
      const effectiveResetEpoch: number = cryptoDecision === 'adopt'
        ? Math.max(targetResetEpoch, backupResetEpochFromRows(plan.tables['cryptoparams'] || []))
        : targetResetEpoch;
      // P1-10 / P2-7 / P2-1: Seal plaintext secrets in memory BEFORE writing SQLite when target E2EE
      // is configured; fail closed if E2EE relocked (TOCTOU) while the plan carries unsealed secrets.
      const activeCrypto: DataCrypto = DataCrypto.getInstance();
      if (cryptoDecision === 'adopt' || (activeCrypto.isSetupComplete() && !activeCrypto.isReady())) {
        if (this.portableBackupStore.portablePlanHasUnsealedSecrets(plan)) {
          hilog.warn(0x0001, 'CloudSync', 'portable restore refused: unsealed or unreadable secrets');
          return false;
        }
      } else if (activeCrypto.isSetupComplete()) {
        plan = this.portableBackupStore.sealPortablePlanInMemory(
          plan, activeCrypto, this.currentOwnerScopeId(), effectiveResetEpoch);
      }
      // P1-1: Read dynamicLanHosts AFTER planForTargetCryptoContract() and sealPortablePlanInMemory()
      // so secrets are redacted when withheld and sealed in memory before touching SQLite.
      const dynamicLanHosts: Array<Record<string, string>> = plan.dynamicLanHosts ?? [];
      const extensionPreRead: PortableExtensionPreRead = this.preReadPortableExtensionContext();

      if (!ownsRestoreTransaction()) { return false; }
      restoreStore.beginTransaction();
      transactionStarted = true;
      const merged: PortablePrimaryRestoreMergeResult = this.portableBackupStore.applyPrimaryRestoreRows(plan, {
        requireRestoreTransaction, fullBackup, cryptoDecision, targetResetEpoch, effectiveResetEpoch,
        inserted, mergeableSettingIds, dynamicLanHosts, extensionPreRead
      });
      if (receipt !== null) {
        receipt.cryptoDecision = fullBackup ? cryptoDecision : '';
        receipt.sections[0].applied = merged.appliedRows;
        this.portableBackupStore.writePrimaryRestoreReceipt(restoreStore, restoreLease, receipt, completedReceipt);
      }
      requireRestoreTransaction();
      restoreStore.commit();
      transactionCommitted = true;
      // Successful RDB commit is the result even when the owner or the
      // best-effort state refresh changes before this call finishes.
      if (!ownsRestoreTransaction()) { return true; }
      this.lastPortableCryptoDecision = fullBackup ? cryptoDecision : '';
      // Release before callbacks so they can use the local mutation gate.
      this.localRestoreActive = false;
      try {
        this.confirmStagedCompatibilityMutations();
        if (fullBackup && cryptoDecision === 'adopt') {
          this.cryptoLifecycle.rememberStatus(this.getCryptoStatus());
        }
        if (merged.moonlightQuarantined) {
          this.syncSelection.setRuntimeTableAvailable(
            MOONLIGHT_CLOUD_TABLE, false);
        }
        if (fullBackup && cryptoDecision === 'adopt') {
          DataCrypto.getInstance().republishState();
        }
        this.notifyDataSnapshotChanged('portable_restore');
        hilog.info(0x0001, 'CloudSync',
          'portable backup merged rows=' + merged.appliedRows.toString() +
          ' quarantined=' + plan.quarantinedRows.toString());
      } catch (_postCommitError) {
        hilog.warn(0x0001, 'CloudSync', 'portable backup committed; post-commit refresh deferred');
      }
      return true;
    } catch (err) {
      if (transactionCommitted) {
        hilog.warn(0x0001, 'CloudSync', 'portable backup already committed; deferred refresh');
        return true;
      }
      let rollbackFailed: boolean = false;
      if (transactionStarted) {
        try {
          this.rollbackTrackedTransaction(restoreStore, transactionLease);
        } catch (_rollbackError) {
          rollbackFailed = true;
        }
      }
      let reason: string = transactionStarted ? 'E_BACKUP_WRITE_FAILED' : 'E_BACKUP_PREPARE_FAILED';
      if (err instanceof Error &&
        (err.message === PORTABLE_RESTORE_CORRUPT_PAYLOAD || err.message === PORTABLE_RESTORE_SEAL_FAILED)) {
        reason = err.message;
      }
      hilog.error(0x0001, 'CloudSync',
        'portable backup merge failed rollbackFailed=' + rollbackFailed.toString() + ' reason=' + reason);
      if (rollbackFailed) {
        // The RDB state is indeterminate. Throwing preserves the
        // coordinator's already-persisted restore quarantine; returning false
        // would incorrectly release it as if rollback had completed.
        throw new Error(
          'portable backup rollback failed; restore quarantine retained');
      }
      return false;
    } finally {
      this.localRestoreActive = false;
      this.setAutomaticPushSuppressed(false);
      if (transactionCommitted) {
        try {
          if (ownsRestoreTransaction()) { this.reconcileCryptoLifecycleWithCommittedParams(); }
        } catch (_refreshError) {
          hilog.warn(0x0001, 'CloudSync', 'portable backup committed; crypto lifecycle refresh deferred');
        }
      }
    }
  }

  /**
   * Local backup restore.  A successful restore is intentionally quarantined:
   * it cannot pull or upload automatically until the user explicitly chooses a
   * cloud direction, so a valid backup can never be overwritten on startup.
   */
  async replaceAllTableRows(snapshot: Record<string, Array<Record<string, string>>>,
    extensions: Array<Record<string, string>> = [],
    localTables?: Record<string, Array<Record<string, string>>>): Promise<boolean> {
    const restoreStartedAt: number = Date.now();
    recordDiagnosticEvent('data.local_store', 'local_backup_restore', 'started',
      0, this.currentScopeToken.generation);
    try {
      const restored: boolean = await this.replaceAllTableRowsInternal(
        snapshot, extensions, null, null, localTables, true, true);
      recordDiagnosticEvent('data.local_store', 'local_backup_restore',
        restored ? 'succeeded' : 'failed', 0, this.currentScopeToken.generation,
        restored ? 0 : -1, Math.max(0, Date.now() - restoreStartedAt));
      return restored;
    } catch (error) {
      recordDiagnosticEvent('data.local_store', 'local_backup_restore', 'failed',
        0, this.currentScopeToken.generation, -2,
        Math.max(0, Date.now() - restoreStartedAt));
      throw new Error(safeError(error));
    }
  }

  /** Manual cloud-download rollback restores every local state owner exactly. */
  private async restoreManualDownloadSnapshot(snapshot: Record<string, Array<Record<string, string>>>,
    extensions: Array<Record<string, string>>, metadata: Array<Record<string, string>>,
    journal: Array<Record<string, string>>,
    localTables: Record<string, Array<Record<string, string>>>): Promise<boolean> {
    return await this.replaceAllTableRowsInternal(snapshot, extensions, metadata, journal,
      localTables, false, false);
  }

  private async replaceAllTableRowsInternal(snapshot: Record<string, Array<Record<string, string>>>,
    extensions: Array<Record<string, string>>, metadata: Array<Record<string, string>> | null,
    journal: Array<Record<string, string>> | null,
    localTables: Record<string, Array<Record<string, string>>> | undefined,
    markRestoredNotUploaded: boolean,
    publishReload: boolean): Promise<boolean> {
    const manualRollback: boolean =
      metadata !== null && journal !== null;
    if (!this.store ||
      ((metadata === null) !== (journal === null)) ||
      (manualRollback
        ? !validateCloudDownloadRollbackSnapshot(
            snapshot, extensions, localTables)
        : !validateLocalBackupSnapshot(
            snapshot, extensions, localTables))) {
      return false;
    }
    if (metadata !== null && !this.deviceLocalRowsValid(metadata, LOCAL_METADATA_COLUMNS, 'key')) { return false; }
    if (journal !== null && !this.deviceLocalRowsValid(journal, LOCAL_MUTATION_JOURNAL_COLUMNS, 'id')) {
      return false;
    }
    // A local backup may predate a crypto reset. Preserve the current VNC
    // generation across restore so an old backup cannot make stale VNC rows
    // readable again. Compute snapshotVncResetEpoch in memory BEFORE beginTransaction()
    // so zero querySync() calls depend on uncommitted writes under API 23 snapshot isolation (D1 P1-1).
    const protectedVncResetEpoch: number = this.readVncResetEpoch();
    const snapshotVncResetEpoch: number = backupResetEpochFromRows(snapshot['cryptoparams'] || []);
    // D3 P0-1: Preserve any active D2 empty-cloud protection markers written during the
    // just-rolled-back download so rollback never erases D2 protection or hides the recovery UI.
    const preservedEmptySnapshotMarkers: Array<Array<string>> = [];
    if (metadata !== null) {
      for (let t = 0; t < TABLES.length; t++) {
        const key: string = EMPTY_SNAPSHOT_PROTECTED_PREFIX + TABLES[t];
        const val: string = this.readLocalMetadata(key);
        if (val !== '' && val !== '0') {
          preservedEmptySnapshotMarkers.push([key, val]);
        }
      }
    }
    const snapshotContainsMoonlight: boolean =
      Object.keys(snapshot).indexOf(
        MOONLIGHT_CLOUD_TABLE) >= 0;
    const quarantineUnavailableMoonlightRollback: boolean =
      manualRollback &&
      cloudRollbackRequiresOptionalQuarantine(
        snapshotContainsMoonlight,
        this.moonlightStorageReady);
    // P1-1 / I-01 / I-02: Pre-read current localextensions and bootstrap metadata BEFORE
    // opening the transaction so the transaction stays 100% synchronous and pure-write.
    const existingExtensionSummary: string[][] | null =
      this.readLocalExtensionSummaryForRestore();
    if (existingExtensionSummary === null) { return false; }
    let restoredBootstrapCompleted: boolean = false;
    if (metadata !== null) {
      for (let m = 0; m < metadata.length; m++) {
        if (metadata[m]['key'] === CLOUD_BOOTSTRAP_COMPLETED_KEY &&
            metadata[m]['value'] === '1') {
          restoredBootstrapCompleted = true;
          break;
        }
      }
    } else {
      const bootstrapMetadata: CloudMetadataReadResult =
        this.readLocalMetadataState(CLOUD_BOOTSTRAP_COMPLETED_KEY);
      if (!cloudMetadataBoundaryReadable(bootstrapMetadata)) {
        return false;
      }
      restoredBootstrapCompleted =
        bootstrapMetadata.state === 'present' &&
        bootstrapMetadata.value === '1';
    }
    this.setAutomaticPushSuppressed(true);
    this.localRestoreActive = true;
    let transactionStarted: boolean = false;
    let transactionCommitted: boolean = false;
    try {
      this.store.beginTransaction();
      transactionStarted = true;
      // A portable backup intentionally does not grant token handoff on this
      // device. Manual cloud-download rollback passes its metadata snapshot.
      if (metadata === null && !this.clearRustDeskRelayControlPlaneProfiles()) {
        throw new Error('clear device-local relay control-plane profiles failed');
      }
      // A checkpoint written by an older build has the original eight-table
      // inventory. Preserve the newly introduced optional table in that case;
      // current checkpoints include and restore all nine tables exactly.
      const restoreTables: string[] = manualRollback ?
        cloudRollbackRestoreTableNames(
          snapshotContainsMoonlight,
          this.moonlightStorageReady) :
        CORE_CLOUD_TABLES;
      for (let i = 0; i < restoreTables.length; i++) {
        const table: string = restoreTables[i];
        if (this.store.deleteSync(new relationalStore.RdbPredicates(table)) < 0) {
          throw new Error('restore clear failed table=' + table);
        }
        const rows: Array<Record<string, string>> = snapshot[table];
        for (let r = 0; r < rows.length; r++) {
          const bucket: relationalStore.ValuesBucket = {};
          const keys: string[] = Object.keys(rows[r]);
          const allowed: string[] = localBackupColumnsForTable(table);
          for (let k = 0; k < keys.length; k++) {
            if (allowed.indexOf(keys[k]) < 0) { throw new Error('restore unknown column table=' + table); }
            bucket[keys[k]] = rows[r][keys[k]];
          }
          if (!rdbInsertSucceeded(this.store.insertSync(table, bucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('restore insert failed table=' + table);
          }
        }
      }
      if (!this.restoreDeviceLocalRowsSync(
        'localextensions', localBackupLocalExtensionColumns(), extensions,
        existingExtensionSummary)) {
        throw new Error('restore local extensions failed');
      }
      const localTableNames: string[] = localBackupLocalTableNames();
      for (let i = 0; i < localTableNames.length; i++) {
        const localTable: string = localTableNames[i];
        // Legacy before-images predate the Moonlight local overlay. Absence is
        // not an instruction to erase data introduced by the upgraded build.
        if (localTable === MOONLIGHT_LOCAL_TABLE &&
          (localTables === undefined ||
            Object.keys(localTables).indexOf(localTable) < 0 ||
            quarantineUnavailableMoonlightRollback)) {
          continue;
        }
        const localRows: Array<Record<string, string>> = localTables === undefined
          ? [] : (localTables[localTable] || []);
        if (!this.restoreDeviceLocalRowsSync(localTable, localBackupLocalTableColumns(localTable), localRows)) {
          throw new Error('restore local table failed table=' + localTable);
        }
      }
      if (metadata !== null && !this.restoreDeviceLocalRowsSync(
        LOCAL_METADATA_TABLE, LOCAL_METADATA_COLUMNS, metadata)) {
        throw new Error('restore local metadata failed');
      }
      for (let p = 0; p < preservedEmptySnapshotMarkers.length; p++) {
        if (!this.writeLocalMetadata(
          preservedEmptySnapshotMarkers[p][0], preservedEmptySnapshotMarkers[p][1])) {
          throw new Error('preserve empty snapshot protection marker failed');
        }
      }
      if (journal !== null) {
        if (!this.restoreDeviceLocalRowsSync(
          LOCAL_MUTATION_JOURNAL_TABLE, LOCAL_MUTATION_JOURNAL_COLUMNS, journal)) {
          throw new Error('restore mutation journal failed');
        }
      } else if (!this.clearMutationJournal()) {
        throw new Error('clear mutation journal failed');
      }
      if (quarantineUnavailableMoonlightRollback &&
          !this.writeLocalMetadata(
            MOONLIGHT_RESTORE_QUARANTINE_KEY, '1')) {
        throw new Error(
          'quarantine unavailable Moonlight rollback failed');
      }
      if (protectedVncResetEpoch > snapshotVncResetEpoch) {
        const epochBucket: relationalStore.ValuesBucket =
          this.cryptoParamBucket(VNC_RESET_EPOCH_KEY, protectedVncResetEpoch.toString());
        if (!rdbInsertSucceeded(this.store.insertSync('cryptoparams', epochBucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
          !this.recordTableMutation('cryptoparams', 'preserve_vnc_reset_epoch')) {
          throw new Error('preserve VNC reset epoch failed');
        }
      }
      if (markRestoredNotUploaded &&
        !writeFullRestoreQuarantineMarkers(
          CORE_CLOUD_TABLES,
          (key: string,
            value: string): boolean =>
            this.writeLocalMetadata(
              key, value))) {
        throw new Error('set restored upload marker failed');
      }
      this.commitTrackedTransaction();
      transactionCommitted = true;
      if (quarantineUnavailableMoonlightRollback) {
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
      }
      this.cloudBootstrapCompleted =
        restoredBootstrapCompleted;
      this.localRestoreActive = false;
      if (publishReload) {
        // Clear the old DEK before any fallible status read or notification.
        const changedCryptoState: boolean = DataCrypto.getInstance().lock();
        this.cryptoLifecycle.rememberStatus(this.getCryptoStatus());
        if (!changedCryptoState) { this.notifyDataSnapshotChanged('portable_restore'); }
      }
      this.reconcileCryptoLifecycleWithCommittedParams();
      return true;
    } catch (_error) {
      if (transactionCommitted) {
        // A refresh failure cannot undo committed data or its quarantine.
        this.suspendCloudAfterStorageFailure('E_ATOMIC_RESTORE_REFRESH_DEFERRED');
        return true;
      }
      if (transactionStarted) {
        try {
          this.rollbackTrackedTransaction();
        } catch (_rollbackError) {
          this.suspendCloudAfterStorageFailure('E_ATOMIC_RESTORE_ROLLBACK_FAILED');
          throw new Error('atomic restore rollback failed; cloud quarantine retained');
        }
      }
      hilog.error(0x0001, 'CloudSync', 'E_ATOMIC_RESTORE_WRITE_FAILED');
      return false;
    } finally {
      this.localRestoreActive = false;
      this.setAutomaticPushSuppressed(false);
    }
  }

  /** Coordinator-only adapter for the Huawei one-table cloudSync API. */
  private async executeSyncTable(
    table: string, direction: CloudSyncDirection, label: string,
    resolvingEmptySnapshot: boolean = false
  ): Promise<boolean> {
    this.lastTableSyncDiagnosticsTable = table;
    this.lastTableSyncProgressCode = -1;
    this.lastTableSyncBusinessErrorCode = 0;
    this.lastSyncCryptoConflictDeferredTables.delete(table);
    if (!resolvingEmptySnapshot && this.emptySnapshotReceiptBlocks(table)) {
      this.lastSyncFailureKind = 'empty_snapshot_finalize';
      return false;
    }
    const cryptoTable: boolean = table === 'cryptoparams' || cloudTableDependsOnCryptoParams(table);
    if (this.readLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY) !== '') {
      // An exact decision cannot settle or transfer its crypto dependency.
      const unresolved: boolean = this.indeterminateCloudSyncOperation !== null;
      const restored: boolean = !resolvingEmptySnapshot && !unresolved && await this.settleCryptoContractGuard();
      if (!restored && cryptoTable) {
        this.lastSyncFailureKind = unresolved ? 'indeterminate' : 'unsafe_payload';
        this.lastError = label + ' ' + table + ': local crypto parameters are not settled';
        return false;
      }
    }
    if (this.cryptoContractConflictHolds(table)) {
      return this.holdForCryptoContractConflict(table, label);
    }
    if (direction === 'nativeFirst' && this.cryptoContractAdoptPending().indexOf(table) >= 0) {
      this.lastSyncFailureKind = 'crypto_waiting';
      this.lastError = label + ' ' + table + ': waiting for the cloud rows of the adopted password';
      return false;
    }
    if (SYNC_MERGE_TABLES.indexOf(table) >= 0 && !resolvingEmptySnapshot &&
      this.readLocalMetadata(SYNC_MERGE_PENDING_PREFIX + table) !== '') {
      // A merge was interrupted after saving this device's changes: finish it before anything else moves.
      await this.finishPendingSyncMerge(table);
    }
    let ok: boolean =
      table === 'cryptoparams' && direction === 'cloudFirst' && this.currentCryptoContract().configured
        ? await this.pullCryptoParamsGuarded(label)
        : await this.syncTableAsync(table, direction, label, resolvingEmptySnapshot);
    if (ok && direction === 'cloudFirst') { this.noteCryptoContractAdoptPulled(table); }
    if (!ok && direction === 'nativeFirst' && this.lastSyncFailureKind === 'version_conflict' &&
      SYNC_MERGE_TABLES.indexOf(table) >= 0 && !resolvingEmptySnapshot) {
      const outcome: SyncMergeOutcome = await this.mergeAfterVersionConflict(table);
      hilog.info(0x0001, 'CloudSync', 'version conflict merge table=' + table + ' outcome=' + outcome);
      if (outcome === 'merged') {
        ok = await this.syncTableAsync(table, 'nativeFirst', label);
      } else {
        // Same-field changes wait for the user; without a base the table is blocked as before.
        this.lastSyncFailureKind = 'version_conflict';
      }
    }
    return ok;
  }

  private syncMergeConflictsKey(table: string): string {
    return SYNC_MERGE_CONFLICTS_PREFIX + table;
  }

  /** Same-field changes waiting for the user's choice after a merge (DAT-06). */
  syncMergeConflicts(table: string): SyncMergeConflict[] {
    return SYNC_MERGE_TABLES.indexOf(table) < 0 ? [] :
      parseSyncConflicts(this.readLocalMetadata(this.syncMergeConflictsKey(table)));
  }

  /** The agreed state after a successful transfer: digests only, never values. Unresolved choices are settled by it. */
  private recordSyncMergeBase(table: string): void {
    if (SYNC_MERGE_TABLES.indexOf(table) < 0 || this.store === null) { return; }
    try {
      const base: SyncMergeBase = syncMergeBaseFromRows(this.exportTableRows(table), 'id',
        SYNC_MERGE_IGNORED_COLUMNS, syncFieldDigest, SYNC_MERGE_JSON_COLUMNS);
      const key: string = SYNC_MERGE_BASE_PREFIX + table;
      const value: string = JSON.stringify(base);
      if (!this.writeLocalMetadata(key, value) || !this.localMetadataValueMatches(key, value)) {
        // An unreadable base only means the next conflict blocks the table as it used to.
        this.writeLocalMetadata(key, '');
      }
    } catch (_error) {
      this.writeLocalMetadata(SYNC_MERGE_BASE_PREFIX + table, '');
    }
  }

  /**
   * DAT-06: a push refused with a version conflict. This device's changes (rows that differ from the base, and
   * which rows it still has) are saved durably with the base first; then the cloud's rows are pulled and the
   * three are merged in memory: a field changed on one side only is taken from that side, a field changed on
   * both is a conflict for the user. The merged rows and the conflicts commit in one transaction with the
   * pending record cleared. Any failure keeps the pending record, so the next sync of the table finishes it.
   */
  private async mergeAfterVersionConflict(table: string): Promise<SyncMergeOutcome> {
    if (SYNC_MERGE_TABLES.indexOf(table) < 0 || this.store === null) { return 'unsupported'; }
    const base: SyncMergeBase | null = parseSyncMergeBase(this.readLocalMetadata(SYNC_MERGE_BASE_PREFIX + table));
    if (base === null) { return 'no_base'; }
    const pendingKey: string = SYNC_MERGE_PENDING_PREFIX + table;
    if (this.readLocalMetadata(pendingKey) === '') {
      let pending: SyncMergePending;
      try {
        const local: Array<Record<string, string>> = this.exportTableRows(table);
        const current: SyncMergeBase = syncMergeBaseFromRows(local, 'id', SYNC_MERGE_IGNORED_COLUMNS,
          syncFieldDigest, SYNC_MERGE_JSON_COLUMNS);
        pending = {
          version: 1, base: base,
          localIds: local.map((row: Record<string, string>): string => row['id'] || ''),
          dirtyRows: local.filter((row: Record<string, string>): boolean =>
            JSON.stringify(current.rows[row['id'] || ''] ?? {}) !== JSON.stringify(base.rows[row['id'] || ''] ?? null))
        };
      } catch (_error) {
        return 'storage';
      }
      const text: string = JSON.stringify(pending);
      if (!this.writeLocalMetadata(pendingKey, text) || !this.localMetadataValueMatches(pendingKey, text)) {
        this.writeLocalMetadata(pendingKey, '');
        return 'storage';
      }
    }
    if (!(await this.syncTableAsync(table, 'cloudFirst', 'cloudEvent'))) { return 'pull_failed'; }
    return await this.finishPendingSyncMerge(table);
  }

  private async finishPendingSyncMerge(table: string): Promise<SyncMergeOutcome> {
    const pendingKey: string = SYNC_MERGE_PENDING_PREFIX + table;
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) { return 'storage'; }
    let pending: SyncMergePending;
    try {
      pending = JSON.parse(this.readLocalMetadata(pendingKey)) as SyncMergePending;
      if (pending === null || pending.version !== 1 || parseSyncMergeBase(JSON.stringify(pending.base)) === null ||
        !Array.isArray(pending.localIds) || !Array.isArray(pending.dirtyRows)) {
        throw new Error('pending merge unreadable');
      }
    } catch (_error) {
      // Nothing usable was saved: the table falls back to the old block, its rows are untouched.
      this.writeLocalMetadata(pendingKey, '');
      return 'storage';
    }
    let plan: SyncTableMerge;
    try {
      const remote: Array<Record<string, string>> = this.exportTableRows(table);
      const remoteById: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();
      remote.forEach((row: Record<string, string>): void => { remoteById.set(row['id'] || '', row); });
      const dirtyById: Map<string, Record<string, string>> = new Map<string, Record<string, string>>();
      pending.dirtyRows.forEach((row: Record<string, string>): void => { dirtyById.set(row['id'] || '', row); });
      // A row this device did not change equals the base, so the cloud's version of it is the merge result.
      const local: Array<Record<string, string>> = [];
      pending.localIds.forEach((id: string): void => {
        const row: Record<string, string> | undefined = dirtyById.get(id) ?? remoteById.get(id);
        if (row !== undefined) { local.push(row); }
      });
      plan = threeWayMergeTable(pending.base, local, remote, remote, 'id', SYNC_MERGE_IGNORED_COLUMNS,
        syncFieldDigest, SYNC_MERGE_JSON_COLUMNS);
    } catch (_error) {
      return 'storage';
    }
    const owner: string = this.currentOwnerScopeId();
    const previousConflicts: SyncMergeConflict[] = this.syncMergeConflicts(table);
    const conflictKeys: Set<string> = new Set<string>(plan.conflicts.map((c: SyncMergeConflict): string => syncConflictKey(c)));
    const conflicts: SyncMergeConflict[] = plan.conflicts.concat(previousConflicts.filter(
      (c: SyncMergeConflict): boolean => !conflictKeys.has(syncConflictKey(c))));
    try {
      store.beginTransaction();
      for (let i = 0; i < plan.upserts.length; i++) {
        if (!this.writeSyncMergeRowInTransaction(store, table, plan.upserts[i], owner)) {
          throw new Error('sync merge row write failed');
        }
      }
      for (let i = 0; i < plan.deletes.length; i++) {
        const predicates = new relationalStore.RdbPredicates(table);
        predicates.equalTo('id', plan.deletes[i]);
        predicates.equalTo('userid', owner);
        if (!rdbSingleRowAffected(store.deleteSync(predicates)) ||
          !this.recordLocalMutation(table, plan.deletes[i], 'sync_merge_delete')) {
          throw new Error('sync merge delete failed');
        }
      }
      const conflictText: string = conflicts.length === 0 ? '' : serializeSyncConflicts(conflicts);
      if (!this.writeLocalMetadata(this.syncMergeConflictsKey(table), conflictText) ||
        !this.writeLocalMetadata(pendingKey, '')) {
        throw new Error('sync merge metadata write failed');
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_rollback) {}
      hilog.error(0x0001, 'CloudSync', 'sync merge rolled back table=' + table + ' err=' + safeError(err));
      return 'storage';
    }
    if (plan.upserts.length > 0 || plan.deletes.length > 0) {
      this.notifyDataSnapshotChanged();
    }
    return conflicts.length > 0 ? 'conflicts' : 'merged';
  }

  /** Caller owns the transaction. Writes one merged row as text (column affinity converts), journaled for upload. */
  private writeSyncMergeRowInTransaction(store: relationalStore.RdbStore, table: string,
    row: Record<string, string>, owner: string): boolean {
    const id: string = row['id'] || '';
    if (id === '' || (row['userid'] || owner) !== owner) { return false; }
    const columns: string[] = localBackupColumnsForTable(table);
    const bucket: relationalStore.ValuesBucket = {};
    const keys: string[] = Object.keys(row);
    for (let k = 0; k < keys.length; k++) {
      if (columns.indexOf(keys[k]) < 0) { return false; }
      bucket[keys[k]] = row[keys[k]];
    }
    bucket['userid'] = owner;
    const predicates = new relationalStore.RdbPredicates(table);
    predicates.equalTo('id', id);
    predicates.equalTo('userid', owner);
    const updated: number = store.updateSync(bucket, predicates);
    if (updated === 0) {
      if (!rdbInsertSucceeded(store.insertSync(table, bucket, relationalStore.ConflictResolution.ON_CONFLICT_ABORT))) {
        return false;
      }
    } else if (!rdbSingleRowAffected(updated)) {
      return false;
    }
    return this.recordLocalMutation(table, id, 'sync_merge');
  }

  /**
   * The user's choice for one conflict: the row is rewritten (or deleted for a row-level choice) and journaled
   * in one transaction with the remaining conflicts. Returns the conflicts still open, or -1 on failure (nothing
   * changed). At 0 the caller releases the table's block and uploads.
   */
  resolveSyncMergeConflict(table: string, conflict: SyncMergeConflict, choice: SyncConflictChoice): number {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null || SYNC_MERGE_TABLES.indexOf(table) < 0) { return -1; }
    const open: SyncMergeConflict[] = this.syncMergeConflicts(table);
    const key: string = syncConflictKey(conflict);
    const match: SyncMergeConflict | undefined = open.find((c: SyncMergeConflict): boolean => syncConflictKey(c) === key);
    if (match === undefined) { return -1; }
    const owner: string = this.currentOwnerScopeId();
    try {
      const current: Record<string, string> | undefined = this.exportTableRows(table)
        .find((row: Record<string, string>): boolean => row['id'] === match.recordId);
      const next: Record<string, string> | null =
        applySyncConflictChoice(current ?? null, match, choice, SYNC_MERGE_JSON_COLUMNS);
      const remaining: SyncMergeConflict[] = open.filter((c: SyncMergeConflict): boolean => syncConflictKey(c) !== key);
      store.beginTransaction();
      try {
        if (next === null && current !== undefined) {
          const predicates = new relationalStore.RdbPredicates(table);
          predicates.equalTo('id', match.recordId);
          predicates.equalTo('userid', owner);
          if (!rdbSingleRowAffected(store.deleteSync(predicates)) ||
            !this.recordLocalMutation(table, match.recordId, 'sync_merge_delete')) {
            throw new Error('sync conflict delete failed');
          }
        } else if (next !== null && !this.writeSyncMergeRowInTransaction(store, table, next, owner)) {
          throw new Error('sync conflict write failed');
        }
        if (!this.writeLocalMetadata(this.syncMergeConflictsKey(table),
          remaining.length === 0 ? '' : serializeSyncConflicts(remaining))) {
          throw new Error('sync conflict metadata write failed');
        }
        this.commitTrackedTransaction();
      } catch (err) {
        try { this.rollbackTrackedTransaction(); } catch (_rollback) {}
        throw new Error(safeError(err));
      }
      this.notifyDataSnapshotChanged();
      return remaining.length;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'sync conflict choice failed table=' + table + ' err=' + safeError(err));
      return -1;
    }
  }

  private markCloudSyncIndeterminate(
    operationId: number,
    capturedStore: relationalStore.RdbStore,
    capturedLease: AccountSessionLease,
    table: string,
    direction: CloudSyncDirection,
    label: string,
    scopedEmptySnapshot: boolean = false
  ): boolean {
    if (this.store !== capturedStore || !this.isLeaseCurrent(capturedLease)) {
      return false;
    }
    if (this.indeterminateCloudSyncOperation !== null) {
      return this.indeterminateCloudSyncOperation.operationId === operationId &&
        this.indeterminateCloudSyncOperation.storeInstanceId ===
          capturedLease.storeInstanceId &&
        accountSessionLeaseEquals(
          this.indeterminateCloudSyncOperation.lease, capturedLease);
    }
    this.indeterminateCloudSyncOperation = {
      operationId,
      storeInstanceId: capturedLease.storeInstanceId,
      table,
      direction,
      label,
      lease: cloneAccountSessionLease(capturedLease),
      scopedEmptySnapshot,
      terminalObserved: false,
      terminalOutcome: 'unknown'
    };
    this.cloudDownloadActive = this.cloudDownloadActive ||
      direction === 'cloudFirst';
    return true;
  }

  private indeterminateCloudSyncMatches(
    operationId: number,
    capturedStore: relationalStore.RdbStore,
    capturedLease: AccountSessionLease
  ): boolean {
    const pending: IndeterminateCloudSyncOperation | null =
      this.indeterminateCloudSyncOperation;
    if (pending === null) { return false; }
    const expected: CloudSyncCallbackIdentity = {
      operationId: pending.operationId,
      storeInstanceId: pending.storeInstanceId,
      generation: pending.lease.generation
    };
    const candidate: CloudSyncCallbackIdentity = {
      operationId,
      storeInstanceId: capturedLease.storeInstanceId,
      generation: capturedLease.generation
    };
    return cloudSyncCallbackIdentityMatches(expected, candidate) &&
      this.store === capturedStore &&
      this.isLeaseCurrent(capturedLease) &&
      accountSessionLeaseEquals(pending.lease, capturedLease);
  }

  private settleLateCloudSyncTerminal(
    operationId: number,
    capturedStore: relationalStore.RdbStore,
    capturedLease: AccountSessionLease,
    terminalOutcome: EmptySnapshotTerminalOutcome
  ): void {
    if (!this.indeterminateCloudSyncMatches(
      operationId, capturedStore, capturedLease)) {
      return;
    }
    const pending: IndeterminateCloudSyncOperation | null =
      this.indeterminateCloudSyncOperation;
    if (pending === null) { return; }
    pending.terminalObserved = true;
    pending.terminalOutcome = terminalOutcome;
    setTimeout((): void => {
      this.trySettlePendingIndeterminate();
    }, 0);
  }

  private trySettlePendingIndeterminate(): void {
    const pending: IndeterminateCloudSyncOperation | null =
      this.indeterminateCloudSyncOperation;
    if (pending === null || !pending.terminalObserved ||
      !this.isLeaseCurrent(pending.lease)) {
      return;
    }
    if (pending.scopedEmptySnapshot) {
      try {
        const receipt: EmptySnapshotReceipt | null = this.readEmptySnapshotReceipt(pending.table, pending.lease);
        if (receipt !== null && receipt.phase === 'started' && receipt.direction === pending.direction) {
          if (pending.direction === 'cloudFirst') {
            if (this.recordEmptySnapshotRollbackGuard(pending.lease, receipt)) {
              this.rollbackEmptySnapshotDownload(pending.lease, receipt);
            }
          } else {
            this.recordEmptySnapshotTerminal(pending.lease, receipt, pending.terminalOutcome);
          }
        }
      } catch (_error) {
        // The matching native attempt has stopped. Preserve its durable
        // per-table barrier even when its receipt cannot be read now.
        hilog.warn(0x0001, 'CloudSync', 'E_EMPTY_SNAPSHOT_TERMINAL_SETTLEMENT_DEFERRED');
      }
    }
    const coordinator: CloudSyncCoordinator =
      CloudSyncCoordinator.getInstance();
    if (!coordinator.recoverIndeterminateTransfer(pending.lease) && !pending.scopedEmptySnapshot) {
      return;
    }
    this.indeterminateCloudSyncOperation = null;
    this.cloudDownloadActive = false;
    this.lastCloudFirstCompletedAtMs = Date.now();
    this.moonlightCloudApplyLease = null;
    this.moonlightRestoreActivationLease = null;
    this.cryptoLifecycle.settleDeferredGateReopen(pending.lease);
    hilog.warn(0x0001, 'CloudSync',
      '已接收匹配的迟到终态并解除物理库隔离 operation=' +
      pending.operationId.toString() + ' table=' + pending.table +
      ' terminalOutcome=' + pending.terminalOutcome);
    if (!pending.scopedEmptySnapshot && (pending.direction === 'cloudFirst' || pending.terminalOutcome === 'acknowledged')) {
      setTimeout((): void => {
        if (!this.isLeaseCurrent(pending.lease)) { return; }
        coordinator.requestCloudEventPull()
          .then((result: CloudSyncOperationResult): void => {
            if (!this.isLeaseCurrent(pending.lease)) { return; }
            if (!result.ok) {
              hilog.warn(0x0001, 'CloudSync',
                '迟到终态后的权威重核对未完成 failure=' +
                result.failureKind);
            }
          }, (): void => {
            hilog.warn(0x0001, 'CloudSync',
              '迟到终态后的权威重核对 Promise 被拒绝');
          });
      }, 0);
    }
  }

  private notifyCloudDataApplied(tables: string[], source?: CloudSyncSource): void {
    this.suppressCryptoStateSnapshot = true;
    let resetClearPending: boolean = false;
    try {
      if (tables.indexOf('cryptoparams') >= 0) {
        const migratedRelays: number = this.migrateLegacyRelayJson();
        if (!legacyRelayMigrationCloudAdmissionAllowed(migratedRelays)) {
          this.lastError =
            'legacy relay JSON failed validation and was quarantined';
          this.cloudRuntimeAdmissionReady = false;
          this.cloudAvailable = false;
        }
      }
      resetClearPending = this.checkCryptoStatusChange(tables.indexOf('cryptoparams') >= 0);
      if (!resetClearPending && tables.indexOf('usersettings') >= 0) {
        this.applyCloudUserSettingsToRuntime();
      }
    } finally {
      this.suppressCryptoStateSnapshot = false;
    }
    // A reset clears data asynchronously. Its completion publishes the first
    // valid empty snapshot; publishing here would expose stale rows first.
    if (!resetClearPending) {
      this.notifyDataSnapshotChanged(source === 'manualDownload' ? 'manual_download' : 'cloud_event');
    }
  }

  /**
   * A synced theme takes effect whole: 跟随系统 shows the system's mode, a manual theme also sets the app's colour
   * mode. Writing the synced `currentTheme` alone left the app's colours in one mode and the system's in the other.
   */
  private applySyncedTheme(syncedFollow: CloudUserSettingValue | undefined,
    syncedTheme: CloudUserSettingValue | undefined): void {
    const follow: boolean = typeof syncedFollow === 'boolean' ? syncedFollow :
      (AppStorage.get<boolean>('followSystem') ?? true);
    let dark: boolean;
    if (follow) {
      dark = AppStorage.get<number>('systemColorMode') === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } else if (syncedTheme === 'dark' || syncedTheme === 'light') {
      dark = syncedTheme === 'dark';
    } else {
      dark = AppStorage.get<string>('currentTheme') === 'dark';
    }
    AppStorage.setOrCreate<boolean>('followSystem', follow);
    AppStorage.setOrCreate<string>('currentTheme', dark ? 'dark' : 'light');
    try {
      if (!this.appContext) { return; }
      AppColorModeGate.apply(this.appContext.getApplicationContext(), follow ?
        ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
        (dark ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT));
    } catch (_e) {
      hilog.warn(0x0001, 'CloudSync', 'E_SYNCED_THEME_APPLY_FAILED');
    }
  }

  private applyCloudUserSettingsToRuntime(): void {
    if (!this.appContext) { return; }
    const settings: Record<string, CloudUserSettingValue> = this.loadUserSettings();
    const keys: string[] = Object.keys(settings);
    if (keys.length === 0) { return; }
    try {
      const prefs = preferences.getPreferencesSync(this.appContext, { name: 'RemoteDesktopAppPrefs' });
      const storedSshColor: Object = prefs.getSync(SSH_TERMINAL_FOREGROUND_COLOR_KEY, '') as Object;
      const storedLegacySshColor: Object = prefs.getSync(SSH_LEGACY_FOREGROUND_COLOR_KEY, '') as Object;
      const storedSshFontSize: Object = prefs.getSync(SSH_TERMINAL_FONT_SIZE_KEY, 0) as Object;
      const storedLegacySshFontSize: Object = prefs.getSync(SSH_LEGACY_FONT_SIZE_KEY, 0) as Object;
      const storedSshLineSpacing: Object = prefs.getSync(SSH_TERMINAL_LINE_SPACING_KEY, 0) as Object;
      const storedLegacySshLineSpacing: Object = prefs.getSync(SSH_LEGACY_LINE_SPACING_KEY, 0) as Object;
      const currentSshAppearance: SshTerminalAppearance = resolveSshTerminalAppearance(
        typeof storedSshColor === 'string' ? storedSshColor as string : '',
        typeof storedLegacySshColor === 'string' ? storedLegacySshColor as string : '',
        typeof storedSshFontSize === 'number' ? storedSshFontSize as number : 0,
        typeof storedLegacySshFontSize === 'number' ? storedLegacySshFontSize as number : 0,
        typeof storedSshLineSpacing === 'number' ? storedSshLineSpacing as number : 0,
        typeof storedLegacySshLineSpacing === 'number' ? storedLegacySshLineSpacing as number : 0
      );
      const hasSshSettings: boolean = hasSshTerminalAppearanceCloudSettings(settings);
      const nextSshAppearance: SshTerminalAppearance = hasSshSettings
        ? resolveSshTerminalAppearanceFromCloudSettings(settings, currentSshAppearance)
        : currentSshAppearance;
      for (let i = 0; i < keys.length; i++) {
        const key: string = keys[i];
        if (!cloudUserSettingIsRuntimePreference(key)) { continue; }
        if (isSshTerminalAppearanceKey(key)) { continue; }
        prefs.putSync(key, settings[key]);
        // The theme pair is applied below as one decision, together with the app's colour mode.
        if (key === 'currentTheme' || key === 'followSystem') { continue; }
        AppStorage.setOrCreate(key, settings[key]);
      }
      this.applySyncedTheme(settings['followSystem'], settings['currentTheme']);
      if (hasSshSettings) {
        prefs.putSync(SSH_TERMINAL_FOREGROUND_COLOR_KEY, nextSshAppearance.foregroundColor);
        prefs.putSync(SSH_TERMINAL_FONT_SIZE_KEY, nextSshAppearance.fontSize);
        prefs.putSync(SSH_TERMINAL_LINE_SPACING_KEY, nextSshAppearance.lineSpacing);
        prefs.putSync(SSH_LEGACY_FOREGROUND_COLOR_KEY, nextSshAppearance.foregroundColor);
        prefs.putSync(SSH_LEGACY_FONT_SIZE_KEY, nextSshAppearance.fontSize);
        prefs.putSync(SSH_LEGACY_LINE_SPACING_KEY, nextSshAppearance.lineSpacing);
        prefs.putSync(SSH_SETTINGS_SCHEMA_VERSION_KEY, SSH_SETTINGS_SCHEMA_VERSION);
        AppStorage.setOrCreate(SSH_TERMINAL_FOREGROUND_COLOR_KEY, nextSshAppearance.foregroundColor);
        AppStorage.setOrCreate(SSH_TERMINAL_FONT_SIZE_KEY, nextSshAppearance.fontSize);
        AppStorage.setOrCreate(SSH_TERMINAL_LINE_SPACING_KEY, nextSshAppearance.lineSpacing);
        AppStorage.setOrCreate(SSH_LEGACY_FOREGROUND_COLOR_KEY, nextSshAppearance.foregroundColor);
        AppStorage.setOrCreate(SSH_LEGACY_FONT_SIZE_KEY, nextSshAppearance.fontSize);
        AppStorage.setOrCreate(SSH_LEGACY_LINE_SPACING_KEY, nextSshAppearance.lineSpacing);
      }
      prefs.flushSync();
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] apply cloud settings failed: ' + safeError(err));
    }
  }

  /**
   * Remove active plain-v1 VNC secrets from the distributed cloud table. Plain storage is device-local consent and
   * must never sit in the cloud (builds from August 2026 could mirror it there). The physical cloud row is deleted
   * (the sync engine then deletes the cloud copy); the device-local row is kept, and on a device without data
   * encryption a missing local copy is restored from the cloud row first so this device keeps its password.
   */
  private purgePlainVncSecretsFromCloudTable(): number {
    if (!this.store) { return 0; }
    const purge: VncRecord[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(VNC_CLOUD_TABLE);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) { continue; }
        const record: VncRecord = this.vncRecordFromResult(rows);
        if (record.recordType === 'secret' && record.deletedAt <= 0 &&
          !vncRecordHasActiveEncryptedCiphertext(record) &&
          (record.envelopeVersion === VNC_PLAIN_SECRET_ENVELOPE_VERSION ||
            vncSecretStorageModeFromPayload(record.payload) === 'plain_explicit_v1')) {
          purge.push(record);
        }
      }
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'VNC plain secret scan failed: ' + safeError(err));
      return 0;
    } finally {
      if (rows !== null) { rows.close(); }
    }
    if (purge.length === 0) { return 0; }
    const keepLocalCopy: boolean = !DataCrypto.getInstance().isSetupComplete();
    const existingLocalIds: Set<string> = new Set<string>();
    if (keepLocalCopy) {
      for (let i = 0; i < purge.length; i++) {
        if (this.vncLocalRecordExists(purge[i].id)) {
          existingLocalIds.add(purge[i].id);
        }
      }
    }
    let purged: number = 0;
    try {
      this.store.beginTransaction();
      for (let i = 0; i < purge.length; i++) {
        const record: VncRecord = purge[i];
        if (keepLocalCopy && !existingLocalIds.has(record.id)) {
          if (!this.upsertVncRecordInternal(record, true)) {
            throw new Error('VNC local copy before purge failed');
          }
          existingLocalIds.add(record.id);
        }
        const target = new relationalStore.RdbPredicates(VNC_CLOUD_TABLE);
        target.equalTo('id', record.id);
        this.addCurrentOwnerPredicate(target);
        const deleted: number = this.store.deleteSync(target);
        if (deleted > 0) {
          if (!this.recordLocalMutation(VNC_CLOUD_TABLE, record.id, 'delete')) {
            throw new Error('VNC plain secret purge journal failed');
          }
          purged += deleted;
        }
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      hilog.error(0x0001, 'CloudSync', 'VNC plain secret purge failed: ' + safeError(err));
      return 0;
    }
    hilog.warn(0x0001, 'CloudSync', 'VNC plain secrets purged from cloud table count=' + purged.toString() +
      ' localCopyKept=' + (keepLocalCopy ? '1' : '0'));
    if (purged > 0) {
      CloudSyncCoordinator.getInstance().requestAutomaticPush(VNC_CLOUD_TABLE)
        .then((_result: CloudSyncOperationResult): void => {}, (): void => {});
    }
    return purged;
  }

  private vncLocalRecordExists(id: string): boolean {
    if (!this.store) { return false; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(VNC_LOCAL_TABLE);
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      return rows.rowCount > 0;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private vncCloudRowsAreUploadSafe(): boolean {
    if (!this.store) { return false; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const privateOwners: Set<string> = vncPrivateOwnerKeys(
        this.loadVncRecordsFromTable(
          VNC_LOCAL_TABLE, true, this.currentOwnerScopeId(), false));
      const epochState: CloudMetadataReadResult =
        this.readCryptoParamStateForCurrentStore(VNC_RESET_EPOCH_KEY);
      if (epochState.state === 'error') { return false; }
      const currentEpoch: number = this.readVncResetEpoch();
      const predicates =
        new relationalStore.RdbPredicates(VNC_CLOUD_TABLE);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const deletedIndex: number = rows.getColumnIndex(
        relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) {
          continue;
        }
        const record: VncRecord = this.vncRecordFromResult(rows);
        // Diagnostic only: which rule a row broke, never its address or secret.
        const reason: string = !vncRecordIsValid(record) ? 'invalid_record' :
          record.resetEpoch !== currentEpoch ? 'reset_epoch' :
          vncRecordContainsDevicePrivateEndpoint(record) ? 'device_private_endpoint' :
          vncRecordIsBoundToPrivateOwner(record, privateOwners) ? 'private_owner' :
          (record.recordType === 'secret' && record.deletedAt <= 0 &&
            !vncRecordHasActiveEncryptedCiphertext(record)) ? 'secret_without_ciphertext' : '';
        if (reason !== '') {
          hilog.warn(0x0001, 'CloudSync', 'VNC cloud row rejected reason=' + reason +
            ' type=' + record.recordType + ' idHash=' + hashForLog(record.id) +
            ' epoch=' + record.resetEpoch.toString() + '/' + currentEpoch.toString() +
            ' deleted=' + (record.deletedAt > 0 ? '1' : '0') +
            ' secretKind=' + record.secretKind + ' owner=' + record.ownerType +
            ' ct=' + (record.ciphertext.trim() === '' ? 'empty' : 'len' + record.ciphertext.length.toString()) +
            ' meta=' + record.envelopeVersion.toString() + '/' + record.cryptoVersion.toString() + '/' +
            record.keyVersion.toString() + '/' + record.aadVersion.toString() +
            ' crypto=' + (DataCrypto.getInstance().isSetupComplete() ? 'setup' : 'off') +
            ' updatedAt=' + record.updatedAt.toString());
          return false;
        }
      }
      return true;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        'VNC native-first safety scan failed: ' + safeError(err));
      return false;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private nativeFirstTableIsSafe(table: string): boolean {
    if (!this.store) { return false; }
    if (table === VNC_CLOUD_TABLE) {
      this.purgePlainVncSecretsFromCloudTable();
      return this.vncCloudRowsAreUploadSafe();
    }
    try {
      const crypto: DataCrypto = DataCrypto.getInstance();
      if (table === MOONLIGHT_CLOUD_TABLE) {
        const pendingPhysicalMutations: string[] | null =
          this.pendingMoonlightPhysicalMutationRecordIds();
        if (pendingPhysicalMutations === null) { return false; }
        return moonlightPhysicalCloudRowsAreUploadSafe(
          this.exportTableRows(table, true),
          this.currentOwnerScopeId(),
          crypto.isSetupComplete(),
          (value: string): boolean => crypto.isEncrypted(value),
          this.moonlightSyncSelection.selectedScopes(),
          pendingPhysicalMutations);
      }
      return cloudTableRowsAreUploadSafe(
        table,
        this.exportTableRows(table),
        crypto.isSetupComplete(),
        (value: string): boolean => crypto.isEncrypted(value));
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        'native-first safety scan failed table=' + table +
        ' err=' + safeError(err));
      return false;
    }
  }

  /**
   * Strict journal proof for whole-table Moonlight uploads. An empty array is
   * a readable proof that no physical Moonlight row is locally dirty; null
   * means the proof could not be established and native-first must stop.
   */
  private pendingMoonlightPhysicalMutationRecordIds(): string[] | null {
    if (!this.store) { return null; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(
        LOCAL_MUTATION_JOURNAL_TABLE);
      predicates.equalTo('tablename', MOONLIGHT_CLOUD_TABLE);
      rows = this.store.querySync(predicates);
      const result: string[] = [];
      while (rows.goToNextRow()) {
        const recordId: string = rows.getString(
          rows.getColumnIndex('recordid'));
        const revision: number = rows.getLong(
          rows.getColumnIndex('revision'));
        if (recordId.trim() !== recordId || recordId.length === 0 ||
            recordId.length > 128 || revision <= 0) {
          return null;
        }
        if (result.indexOf(recordId) < 0) { result.push(recordId); }
      }
      return result;
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync',
        'Moonlight physical mutation journal unreadable: ' +
        safeError(error));
      return null;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
  }

  private moonlightCloudGates(): MoonlightCloudSyncGateSnapshot {
    return {
      cloudSchemaReady: this.moonlightCloudAvailable,
      physicalTableSelected: this.syncSelection.selectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0,
      selectedScopes: this.moonlightSyncSelection.selectedScopes(),
      // Pairing identity and trust are device-bound and deliberately have no
      // cloud capability in the v1 product contract.
      identityCapabilityReady: false,
      cryptoConfigured: DataCrypto.getInstance().isSetupComplete()
    };
  }

  private moonlightCloudService(): MoonlightCloudSyncService {
    const crypto: DataCrypto = DataCrypto.getInstance();
    return new MoonlightCloudSyncService(
      this, (value: string): boolean => crypto.isEncrypted(value));
  }

  /**
   * A secret in the clear on an encrypted account has two honest outcomes: with
   * the key, encrypt it here and let the normal push repair the cloud; without
   * it, wait. Anything else about the rows, or a download replacing local
   * ciphertext with plaintext, stays unsafe.
   */
  private settlePlaintextSecrets(
    table: string,
    beforeRows: Array<Record<string, string>>
  ): CloudSyncFailureKind {
    try {
      const crypto: DataCrypto = DataCrypto.getInstance();
      const probe: (value: string) => boolean =
        (value: string): boolean => crypto.isEncrypted(value);
      const rows: Array<Record<string, string>> = this.exportTableRows(table);
      if (!crypto.isSetupComplete() ||
        !cloudRowsFailOnlyOnPlaintextSecrets(table, rows, probe) ||
        cloudDownloadDowngradesSecrets(table, beforeRows, rows, probe)) {
        return 'unsafe_payload';
      }
      if (!crypto.isReady()) { return 'crypto_waiting'; }
      const changed: number = this.encryptPlaintextSecretsInCloudTable(crypto, table);
      if (!cloudTableRowsAreDownloadCompatible(table, this.exportTableRows(table), true, probe)) {
        return 'unsafe_payload';
      }
      if (changed > 0) {
        const capturedLease: AccountSessionLease | null =
          this.currentLease === null ? null : cloneAccountSessionLease(this.currentLease);
        setTimeout((): void => {
          if (capturedLease !== null && this.isLeaseCurrent(capturedLease)) {
            CloudSyncCoordinator.getInstance().requestAutomaticPush(table)
              .then((_result: CloudSyncOperationResult): void => {}, (): void => {});
          }
        }, 0);
      }
      return 'none';
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'plaintext secret repair failed table=' + table +
        ' err=' + safeError(err));
      return 'unsafe_payload';
    }
  }

  private encryptPlaintextSecretsInCloudTable(crypto: DataCrypto, table: string): number {
    if (!this.store) { throw new Error('crypto repair store unavailable'); }
    const changedTables: string[] = [];
    this.store.beginTransaction();
    try {
      let count: number = 0;
      if (table === 'remotehosts') {
        count += this.migrateLegacyHostPasswordToScopedV3(crypto, changedTables);
        count += this.migrateScalarTableToScopedV3(crypto, table,
          ['passward', 'sshkeydata', 'sshkeypassphrase'], changedTables);
      } else if (table === 'rustdeskrelays') {
        count += this.migrateScalarTableToScopedV3(crypto, table, ['apipassword', 'key'], changedTables);
        count += this.migrateRelayAccountsToScopedV3(crypto, changedTables);
      } else if (table === 'rdpcredentials') {
        count += this.migrateScalarTableToScopedV3(crypto, table, ['password'], changedTables);
      } else if (table === 'sshkeys') {
        count += this.migrateScalarTableToScopedV3(crypto, table, ['privatekey'], changedTables);
      } else if (table === 'totpentries') {
        count += this.migrateScalarTableToScopedV3(crypto, table, ['secret'], changedTables);
      }
      this.commitTrackedTransaction();
      return count;
    } catch (err) {
      this.rollbackTrackedTransaction();
      throw new Error(safeError(err));
    }
  }

  private cryptoContractConflictHolds(table: string): boolean {
    return (table === 'cryptoparams' || cloudTableDependsOnCryptoParams(table)) &&
      this.cryptoContractInConflict();
  }

  /**
   * Automatic work simply does not touch these tables during a conflict, so the
   * rest of the account keeps syncing. Resolving the conflict pushes and pulls
   * all of them. Something the user asked for gets an honest failure instead.
   */
  private holdForCryptoContractConflict(table: string, label: string): boolean {
    if (cryptoConflictHoldIsQuiet(label)) {
      this.lastSyncCryptoConflictDeferredTables.add(table);
      this.lastSyncFailureKind = 'none';
      this.lastTableSyncProgressCode = -1;
      this.lastTableSyncBusinessErrorCode = 0;
      return true;
    }
    this.lastSyncFailureKind = 'crypto_waiting';
    this.lastError = label + ' ' + table + ': waiting for the crypto parameter conflict to be resolved';
    hilog.warn(0x0001, 'CloudSync', this.lastError);
    return false;
  }

  /**
   * The platform writes downloaded parameters straight into the table, so the
   * local ones are saved durably first: a crash or a failed sync at any point
   * still finds them, and data sealed with them stays openable.
   */
  private async pullCryptoParamsGuarded(label: string): Promise<boolean> {
    let saved: boolean = false;
    try {
      const rows: Array<Record<string, string>> = this.exportTableRows('cryptoparams', true);
      saved = rows.length > 0 && this.writeLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY, JSON.stringify(rows));
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'crypto parameter guard failed err=' + safeError(err));
    }
    if (!saved) {
      this.lastSyncFailureKind = 'unknown';
      this.lastError = label + ' cryptoparams: local parameters could not be saved before the pull';
      return false;
    }
    const ok: boolean = await this.syncTableAsync('cryptoparams', 'cloudFirst', label);
    const failure: CloudSyncFailureKind = this.lastSyncFailureKind;
    // The platform may still deliver rows after an indeterminate result; the guard stays until it settles.
    if (!ok && failure === 'indeterminate') { return false; }
    if (!(await this.settleCryptoContractGuard())) {
      this.lastSyncFailureKind = 'unsafe_payload';
      this.lastTableSyncProgressCode = -1;
      this.lastTableSyncBusinessErrorCode = 0;
      this.lastError = label + ' cryptoparams: local crypto parameters could not be restored';
      return false;
    }
    if (this.cryptoContractInConflict()) {
      return this.holdForCryptoContractConflict('cryptoparams', label);
    }
    this.lastSyncFailureKind = failure;
    return ok;
  }

  /** False only when the local parameters are still displaced; the guard then stays for the next try. */
  private async settleCryptoContractGuard(): Promise<boolean> {
    const saved: string = this.readLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY);
    if (saved === '') { return true; }
    try {
      const local: Array<Record<string, string>> = JSON.parse(saved) as Array<Record<string, string>>;
      const current: Array<Record<string, string>> = this.exportTableRows('cryptoparams', true);
      if (cloudCryptoContractDecision(backupCryptoContractFromRows(local),
        backupCryptoContractFromRows(current)) !== 'conflict') {
        this.writeLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY, '');
        return true;
      }
      // Set before the restore so nothing uploads in between, whatever the metadata write does.
      this.cryptoContractConflictUnsaved = true;
      if (this.writeLocalMetadata(CRYPTO_CONTRACT_CONFLICT_KEY, JSON.stringify(current))) {
        this.cryptoContractConflictUnsaved = false;
      }
      recordCryptoLifecycle('failed', this.cryptoLifecycle.phase(), 0, CRYPTO_REASON_CONTRACT_CONFLICT);
      if (!(await this.restoreProtectedTableRows('cryptoparams', local))) { return false; }
      this.writeLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY, '');
      if (this.initialized) { this.notifyDataSnapshotChanged(); }
      return true;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'crypto parameter guard settle failed err=' + safeError(err));
      return false;
    }
  }

  unreadableSecretFieldCount(): number {
    return this.unreadableSecretFields.size;
  }

  /** Why the last enable, disable or reset failed, for its message. */
  lastCryptoFailureReason(): number {
    return this.cryptoLifecycle.lastFailureReason();
  }

  /** Whether the cloud holds different parameters than the ones this device keeps. */
  cryptoContractInConflict(): boolean {
    return this.cryptoContractConflictUnsaved ||
      this.readLocalMetadata(CRYPTO_CONTRACT_CONFLICT_KEY) !== '';
  }

  resyncCloudAfterCryptoContractChange(pushFirst: boolean): void {
    CloudSyncCoordinator.getInstance().resyncAfterCryptoContractChange(pushFirst);
  }

  /** The withheld cloud parameters; null when the cloud has none to join. */
  cryptoContractConflictParams(): Record<string, string> | null {
    return cryptoContractParamsFromRows(this.withheldCryptoContractRows());
  }

  private withheldCryptoContractRows(): Array<Record<string, string>> {
    const saved: string = this.readLocalMetadata(CRYPTO_CONTRACT_CONFLICT_KEY);
    if (saved === '') { return []; }
    try {
      return JSON.parse(saved) as Array<Record<string, string>>;
    } catch (_e) {
      return [];
    }
  }

  /** Caller owns the transaction, so a conflict cannot outlive the state it was about. */
  private clearCryptoContractHoldInTransaction(): boolean {
    return this.writeLocalMetadata(CRYPTO_CONTRACT_CONFLICT_KEY, '') &&
      this.writeLocalMetadata(CRYPTO_CONTRACT_GUARD_KEY, '') &&
      this.writeLocalMetadata(CRYPTO_CONTRACT_ADOPT_PENDING_KEY, '');
  }

  private cryptoContractAdoptPending(): string[] {
    const saved: string = this.readLocalMetadata(CRYPTO_CONTRACT_ADOPT_PENDING_KEY);
    if (saved === '') { return []; }
    try {
      return JSON.parse(saved) as string[];
    } catch (_e) {
      return [];
    }
  }

  private noteCryptoContractAdoptPulled(table: string): void {
    const pending: string[] = this.cryptoContractAdoptPending();
    if (pending.indexOf(table) < 0) { return; }
    this.writeLocalMetadata(CRYPTO_CONTRACT_ADOPT_PENDING_KEY, JSON.stringify(
      pending.filter((name: string): boolean => name !== table)));
  }

  /** Caller owns the active RDB transaction. P0-2: clears stale local crypto params before replacing. */
  private writeWithheldCryptoContractRows(
    rows: Array<Record<string, string>>,
    targetResetEpoch: number = 0
  ): void {
    if (!this.store || rows.length === 0) { throw new Error('crypto contract rows unavailable'); }
    // P0-2: Remove stale local KDF/verifier/envelope parameters (e.g. v3 600k iterations)
    // before writing an incoming v1/v3 cloud contract so mixed params can never lock out the account.
    this.clearCryptoSecretsInActiveTransaction();
    let wroteEpoch: boolean = false;
    for (let i = 0; i < rows.length; i++) {
      const key: string = rows[i]['key'] || '';
      let value: string = rows[i]['value'] || '';
      if (key === 'vnc_reset_epoch') {
        const incomingRaw: number = Number(value);
        const incomingEpoch: number = Number.isFinite(incomingRaw) && incomingRaw > 0
          ? Math.floor(incomingRaw) : 0;
        value = Math.max(targetResetEpoch, incomingEpoch).toString();
        wroteEpoch = true;
      }
      const bucket: relationalStore.ValuesBucket = {
        id: rows[i]['id'], key, value
      };
      if (!rdbInsertSucceeded(this.store.insertSync('cryptoparams', bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto contract parameter write failed');
      }
    }
    if (!wroteEpoch && targetResetEpoch > 0) {
      const epochBucket: relationalStore.ValuesBucket =
        this.cryptoParamBucket('vnc_reset_epoch', targetResetEpoch.toString());
      if (!rdbInsertSucceeded(this.store.insertSync('cryptoparams', epochBucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('crypto contract epoch write failed');
      }
    }
    if (!this.recordTableMutation('cryptoparams', 'crypto_contract_adopt')) {
      throw new Error('crypto contract journal failed');
    }
  }

  /**
   * Caller owns the active RDB transaction. Keeps non-secret VNC records visible when
   * joining a cloud crypto contract whose vnc_reset_epoch is higher than localEpoch (P1-9).
   */
  private bumpNonSecretVncResetEpochInTransaction(localEpoch: number, targetEpoch: number,
    requireRestoreTransaction: (() => void) | null = null): void {
    if (!this.store || targetEpoch <= localEpoch) { return; }
    const vncTables: string[] = [VNC_CLOUD_TABLE, VNC_LOCAL_TABLE];
    for (let i = 0; i < vncTables.length; i++) {
      requireRestoreTransaction?.();
      const predicates = new relationalStore.RdbPredicates(vncTables[i]);
      this.addCurrentOwnerPredicate(predicates);
      predicates.notEqualTo('recordtype', 'secret');
      predicates.equalTo('resetepoch', localEpoch);
      const bucket: relationalStore.ValuesBucket = { resetepoch: targetEpoch };
      this.store.updateSync(bucket, predicates);
    }
  }

  /**
   * Keep this device's parameters and overwrite the cloud's. Other devices see
   * their own conflict afterwards. Journaled so a crash before the pushes still
   * publishes everything the hold kept back.
   */
  async resolveCryptoContractKeepLocal(lease: AccountSessionLease | null): Promise<boolean> {
    return await this.cryptoLifecycle.resolveCryptoContractKeepLocal(lease);
  }

  /**
   * Take the cloud's parameters and leave local rows untouched: what the cloud
   * also holds is replaced by the next pull, the rest reads as unreadable until
   * replaced. Local ciphertext must not reach the cloud before that pull, so
   * those tables wait for it.
   */
  adoptCloudCryptoContract(lease: AccountSessionLease | null, stageId: string = ''): boolean {
    return this.cryptoLifecycle.adoptCloudCryptoContract(lease, stageId);
  }

  private prepareCryptoContractReseal(
    crypto: DataCrypto, newKey: Uint8Array, localEpoch: number, targetEpoch: number, clearUndecryptable: boolean
  ): PreparedCryptoContractReseal {
    this.undecryptableRecords = 0;
    this.collectingUndecryptableRecords = true;
    try {
      const plan: CryptoContractResealPlan =
        this.buildCryptoContractResealPlan(crypto, newKey, localEpoch, targetEpoch, clearUndecryptable);
      return {
        resealedCount: plan.resealedCount,
        applyInTransaction: (): void => this.applyCryptoContractResealPlanInTransaction(plan)
      };
    } finally {
      this.collectingUndecryptableRecords = false;
    }
  }

  /**
   * P0-1 / I-01 / D5: Two-phase in-memory reseal planner that runs strictly BEFORE
   * beginTransaction(). Phase 1 reads committed RDB rows and decrypts every secret
   * using the currently installed old DEK (counting any undecryptable rows without
   * mutating SQLite). Phase 2 encrypts all secrets in memory under newKey + targetEpoch
   * (including remotehosts.sshkeypassphrase, vncrecordv2, and D5 local secrets:
   * rdprestrictedadminsecrets, rustdesktunnelsecrets).
   */
  private buildCryptoContractResealPlan(
    crypto: DataCrypto,
    newKey: Uint8Array,
    localEpoch: number,
    targetEpoch: number,
    clearUndecryptable: boolean
  ): CryptoContractResealPlan {
    if (!this.store) { throw new Error('crypto contract store unavailable'); }
    const owner: string = this.currentOwnerScopeId();
    const now: number = Date.now();
    const openOld = (table: string, recordId: string, field: string, value: string): string => {
      if (value === '' || !crypto.isEncrypted(value)) { return value; }
      try {
        return crypto.decryptScopedOrLegacy(owner, table, recordId, field, value, localEpoch);
      } catch (err) {
        // A row the target contract already sealed (pulled after another device changed the
        // password) is current, not damaged: it must not count as undecryptable or be cleared.
        try {
          return crypto.withTemporaryKey(newKey, (): string =>
            crypto.decryptScopedOrLegacy(owner, table, recordId, field, value, targetEpoch));
        } catch (_targetErr) {
          this.noteUndecryptableRecord(err as Object);
          return '';
        }
      }
    };

    // Phase 1: Collect decrypted plaintexts purely in memory (zero DB writes).
    const hostItems: Array<Record<string, string>> = [];
    const hostPred = new relationalStore.RdbPredicates('remotehosts');
    this.addCurrentOwnerPredicate(hostPred);
    const hostRs: relationalStore.ResultSet = this.store.querySync(hostPred);
    try {
      const idIdx: number = hostRs.getColumnIndex('id');
      const passwardIdx: number = hostRs.getColumnIndex('passward');
      const legacyPwdIdx: number = hostRs.getColumnIndex('password');
      const sshDataIdx: number = hostRs.getColumnIndex('sshkeydata');
      const sshPassIdx: number = hostRs.getColumnIndex('sshkeypassphrase');
      const delIdx: number = hostRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (hostRs.goToNextRow()) {
        if (delIdx >= 0 && hostRs.getLong(delIdx) === 1) { continue; }
        const id: string = idIdx >= 0 ? hostRs.getString(idIdx) : '';
        if (id === '') { continue; }
        const canonicalPwd: string = passwardIdx >= 0 && !hostRs.isColumnNull(passwardIdx) ? hostRs.getString(passwardIdx) : '';
        const legacyPwd: string = legacyPwdIdx >= 0 && !hostRs.isColumnNull(legacyPwdIdx) ? hostRs.getString(legacyPwdIdx) : '';
        const effectivePwd: string = canonicalPwd !== '' ? canonicalPwd : legacyPwd;
        const sshData: string = sshDataIdx >= 0 && !hostRs.isColumnNull(sshDataIdx) ? hostRs.getString(sshDataIdx) : '';
        const sshPass: string = sshPassIdx >= 0 && !hostRs.isColumnNull(sshPassIdx) ? hostRs.getString(sshPassIdx) : '';
        if (effectivePwd === '' && legacyPwd === '' && sshData === '' && sshPass === '') { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['hasLegacyPwd'] = legacyPwdIdx >= 0 && legacyPwd !== '' ? '1' : '0';
        entry['passward'] = openOld('remotehosts', id, 'passward', effectivePwd);
        entry['hasPassward'] = effectivePwd !== '' ? '1' : '0';
        entry['sshkeydata'] = openOld('remotehosts', id, 'sshkeydata', sshData);
        entry['hasSshData'] = sshData !== '' ? '1' : '0';
        entry['sshkeypassphrase'] = openOld('remotehosts', id, 'sshkeypassphrase', sshPass);
        entry['hasSshPass'] = sshPass !== '' ? '1' : '0';
        hostItems.push(entry);
      }
    } finally {
      hostRs.close();
    }

    const rdpItems: Array<Record<string, string>> = [];
    const rdpPred = new relationalStore.RdbPredicates('rdpcredentials');
    this.addCurrentOwnerPredicate(rdpPred);
    const rdpRs: relationalStore.ResultSet = this.store.querySync(rdpPred);
    try {
      const idIdx: number = rdpRs.getColumnIndex('id');
      const pwdIdx: number = rdpRs.getColumnIndex('password');
      const delIdx: number = rdpRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rdpRs.goToNextRow()) {
        if (delIdx >= 0 && rdpRs.getLong(delIdx) === 1) { continue; }
        const id: string = idIdx >= 0 ? rdpRs.getString(idIdx) : '';
        const pwd: string = pwdIdx >= 0 && !rdpRs.isColumnNull(pwdIdx) ? rdpRs.getString(pwdIdx) : '';
        if (id === '' || pwd === '') { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['password'] = openOld('rdpcredentials', id, 'password', pwd);
        rdpItems.push(entry);
      }
    } finally {
      rdpRs.close();
    }

    const sshKeyItems: Array<Record<string, string>> = [];
    const keyPred = new relationalStore.RdbPredicates('sshkeys');
    this.addCurrentOwnerPredicate(keyPred);
    const keyRs: relationalStore.ResultSet = this.store.querySync(keyPred);
    try {
      const idIdx: number = keyRs.getColumnIndex('id');
      const pkIdx: number = keyRs.getColumnIndex('privatekey');
      const delIdx: number = keyRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (keyRs.goToNextRow()) {
        if (delIdx >= 0 && keyRs.getLong(delIdx) === 1) { continue; }
        const id: string = idIdx >= 0 ? keyRs.getString(idIdx) : '';
        const pk: string = pkIdx >= 0 && !keyRs.isColumnNull(pkIdx) ? keyRs.getString(pkIdx) : '';
        if (id === '' || pk === '') { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['privatekey'] = openOld('sshkeys', id, 'privatekey', pk);
        sshKeyItems.push(entry);
      }
    } finally {
      keyRs.close();
    }

    const totpItems: Array<Record<string, string>> = [];
    const totpPred = new relationalStore.RdbPredicates('totpentries');
    this.addCurrentOwnerPredicate(totpPred);
    const totpRs: relationalStore.ResultSet = this.store.querySync(totpPred);
    try {
      const idIdx: number = totpRs.getColumnIndex('id');
      const secIdx: number = totpRs.getColumnIndex('secret');
      const delIdx: number = totpRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (totpRs.goToNextRow()) {
        if (delIdx >= 0 && totpRs.getLong(delIdx) === 1) { continue; }
        const id: string = idIdx >= 0 ? totpRs.getString(idIdx) : '';
        const sec: string = secIdx >= 0 && !totpRs.isColumnNull(secIdx) ? totpRs.getString(secIdx) : '';
        if (id === '' || sec === '') { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['secret'] = openOld('totpentries', id, 'secret', sec);
        totpItems.push(entry);
      }
    } finally {
      totpRs.close();
    }

    const relayItems: Array<Record<string, string>> = [];
    const relayPred = new relationalStore.RdbPredicates('rustdeskrelays');
    this.addCurrentOwnerPredicate(relayPred);
    const relayRs: relationalStore.ResultSet = this.store.querySync(relayPred);
    try {
      const idIdx: number = relayRs.getColumnIndex('id');
      const apiIdx: number = relayRs.getColumnIndex('apipassword');
      const keyIdx: number = relayRs.getColumnIndex('key');
      const accIdx: number = relayRs.getColumnIndex('accountsjson');
      const delIdx: number = relayRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (relayRs.goToNextRow()) {
        if (delIdx >= 0 && relayRs.getLong(delIdx) === 1) { continue; }
        const id: string = idIdx >= 0 ? relayRs.getString(idIdx) : '';
        if (id === '') { continue; }
        const apiPwd: string = apiIdx >= 0 && !relayRs.isColumnNull(apiIdx) ? relayRs.getString(apiIdx) : '';
        const serverKey: string = keyIdx >= 0 && !relayRs.isColumnNull(keyIdx) ? relayRs.getString(keyIdx) : '';
        const accJson: string = accIdx >= 0 && !relayRs.isColumnNull(accIdx) ? relayRs.getString(accIdx) : '';
        let openedAccJson: string = '';
        let hasAccounts: boolean = false;
        if (accJson !== '') {
          try {
            const accounts: Array<RustDeskAccountJSON | null> =
              JSON.parse(accJson) as Array<RustDeskAccountJSON | null>;
            if (!Array.isArray(accounts)) { throw new Error('invalid relay accounts'); }
            const validAccounts: RustDeskAccountJSON[] = [];
            for (let a = 0; a < accounts.length; a++) {
              const account: RustDeskAccountJSON | null = accounts[a];
              if (account === null || typeof account !== 'object' || Array.isArray(account)) {
                this.noteUndecryptableRecord(new Error('invalid relay account'));
                hasAccounts = true;
                continue;
              }
              if (typeof account.password === 'string' && account.password !== '') {
                if (!account.id) { account.id = util.generateRandomUUID(); }
                account.password = openOld(
                  'rustdeskrelays', id, 'accounts/' + account.id + '/password', account.password);
                hasAccounts = true;
              } else if (account.password !== undefined && typeof account.password !== 'string') {
                this.noteUndecryptableRecord(new Error('invalid relay account password'));
                account.password = '';
                hasAccounts = true;
              }
              validAccounts.push(account);
            }
            if (hasAccounts) { openedAccJson = JSON.stringify(validAccounts); }
          } catch (err) {
            this.noteUndecryptableRecord(err as Object);
            openedAccJson = '[]';
            hasAccounts = true;
          }
        }
        if (apiPwd === '' && serverKey === '' && !hasAccounts) { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['hasApi'] = apiPwd !== '' ? '1' : '0';
        entry['apipassword'] = openOld('rustdeskrelays', id, 'apipassword', apiPwd);
        entry['hasKey'] = serverKey !== '' ? '1' : '0';
        entry['key'] = openOld('rustdeskrelays', id, 'key', serverKey);
        entry['hasAccounts'] = hasAccounts ? '1' : '0';
        entry['accountsjson'] = openedAccJson;
        relayItems.push(entry);
      }
    } finally {
      relayRs.close();
    }

    // Local extensions (including D5 in-place re-encryption of RDP Restricted Admin NTLM hashes).
    const extItems: Array<Record<string, string>> = [];
    const extRs: relationalStore.ResultSet = this.store.querySync(new relationalStore.RdbPredicates('localextensions'));
    try {
      const idIdx: number = extRs.getColumnIndex('id');
      const tblIdx: number = extRs.getColumnIndex('tablename');
      const recIdx: number = extRs.getColumnIndex('recordid');
      const payIdx: number = extRs.getColumnIndex('payload');
      while (extRs.goToNextRow()) {
        const id: string = idIdx >= 0 ? extRs.getString(idIdx) : '';
        const table: string = tblIdx >= 0 ? extRs.getString(tblIdx) : '';
        const recordId: string = recIdx >= 0 ? extRs.getString(recIdx) : '';
        const payloadRaw: string = payIdx >= 0 ? extRs.getString(payIdx) : '';
        if (id === '' || recordId === '' || payloadRaw === '') { continue; }
        if (table !== 'remotehosts' && table !== DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
          table !== RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
          continue;
        }
        let source: Record<string, string> = {};
        try {
          const parsed: Object = JSON.parse(payloadRaw) as Object;
          if (!parsed || Array.isArray(parsed)) { throw new Error('invalid local extension payload JSON'); }
          source = parsed as Record<string, string>;
        } catch (err) {
          this.noteUndecryptableRecord(err as Object);
          const delEntry: Record<string, string> = {};
          delEntry['id'] = id;
          delEntry['deleteRow'] = '1';
          extItems.push(delEntry);
          continue;
        }
        if (!this.localExtensionInMigrationScope(table, recordId, source)) { continue; }
        const aadTable: string = table === 'remotehosts'
          ? 'localextensions/remotehosts'
          : (table === DYNAMIC_LAN_HOST_EXTENSION_TABLE ? DYNAMIC_LAN_HOST_AAD_TABLE : RDP_RESTRICTED_ADMIN_SECRET_TABLE);
        const opened: Record<string, string> = {};
        const keys: string[] = Object.keys(source);
        let touched: boolean = false;
        let restrictedAdminBroken: boolean = false;
        for (let k = 0; k < keys.length; k++) {
          const key: string = keys[k];
          const val: string = source[key];
          if (table === 'remotehosts' && key === 'password') { touched = true; continue; }
          if (localExtensionKeyIsSensitive(table, key) && val !== '') {
            let plain: string = '';
            if (table === 'remotehosts' && key === 'sshkeypassphrase' && val.startsWith('3:')) {
              try {
                plain = crypto.decryptScopedOrLegacy(
                  owner, aadTable, recordId, key, val, localEpoch);
              } catch (_extAadErr) {
                plain = openOld('remotehosts', recordId, key, val);
              }
            } else {
              plain = openOld(aadTable, recordId, key, val);
            }
            if (table === RDP_RESTRICTED_ADMIN_SECRET_TABLE && plain === '') {
              restrictedAdminBroken = true;
            }
            opened[key] = plain;
            touched = true;
          } else {
            opened[key] = val;
          }
        }
        if (!touched) { continue; }
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['table'] = table;
        entry['recordId'] = recordId;
        entry['aadTable'] = aadTable;
        entry['deleteRow'] = restrictedAdminBroken || Object.keys(opened).length === 0 ? '1' : '0';
        entry['payload'] = JSON.stringify(opened);
        extItems.push(entry);
      }
    } finally {
      extRs.close();
    }

    // VNC secret rows across ALL 3 tables (local mirror, vncrecordv2 cloud table, legacy vncrecords).
    const vncTables: string[] = [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE, LEGACY_VNC_CLOUD_TABLE];
    const vncRecordsToReseal: VncRecord[] = [];
    const vncTableNames: string[] = [];
    const vncPlaintexts: string[] = [];
    const vncDeleteFlags: boolean[] = [];
    for (let t = 0; t < vncTables.length; t++) {
      const table: string = vncTables[t];
      let rows: relationalStore.ResultSet | null = null;
      try {
        const pred = new relationalStore.RdbPredicates(table);
        this.addCurrentOwnerPredicate(pred);
        rows = this.store.querySync(pred);
      } catch (err) {
        if (table === LEGACY_VNC_CLOUD_TABLE) { continue; }
        throw new Error('VNC reseal read failed: ' + table + ' — ' + safeError(err));
      }
      try {
        const delIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (delIdx >= 0 && rows.getLong(delIdx) === 1) { continue; }
          const record: VncRecord = this.vncRecordFromResult(rows);
          if (record.recordType !== 'secret' || record.ciphertext === '' || record.deletedAt > 0) { continue; }
          const mode: string = vncSecretStorageModeFromPayload(record.payload);
          let plain: string = '';
          let deleteRow: boolean = false;
          try {
            if (!vncRecordIsValid(record)) { throw new Error('invalid VNC secret row'); }
            if (mode === 'encrypted_v3') {
              plain = crypto.decryptVncFieldV3(
                record.userId, VNC_CLOUD_TABLE, record.id, 'ciphertext',
                record.ciphertext, record.resetEpoch);
            } else if (mode === 'encrypted_v2') {
              plain = crypto.decryptLegacyVncFieldV2(
                'remotedesktop|vnc', VNC_CLOUD_TABLE, record.id, 'ciphertext', record.ciphertext);
            } else if (mode === 'plain_explicit_v1') {
              plain = decodePlainVncSecret(record.ciphertext) || '';
            } else {
              plain = crypto.decrypt(record.ciphertext);
            }
            if (plain === '') { throw new Error('VNC secret plaintext invalid'); }
          } catch (err) {
            plain = '';
            if (mode === 'encrypted_v3' && vncRecordIsValid(record)) {
              try {
                plain = crypto.withTemporaryKey(newKey, (): string => crypto.decryptVncFieldV3(
                  record.userId, VNC_CLOUD_TABLE, record.id, 'ciphertext', record.ciphertext, record.resetEpoch));
              } catch (_targetErr) {
                plain = '';
              }
            }
            if (plain === '') {
              this.noteUndecryptableRecord(err as Object);
              deleteRow = true;
            }
          }
          vncRecordsToReseal.push(record);
          vncTableNames.push(table);
          vncPlaintexts.push(plain);
          vncDeleteFlags.push(deleteRow);
        }
      } finally {
        rows.close();
      }
    }

    // D5: RustDesk Tunnel local secrets (in-place re-encryption under new cloud DEK).
    const tunnelItems: Array<Record<string, string>> = [];
    if (this.tableColumns(RUSTDESK_TUNNEL_SECRETS_TABLE).length > 0) {
      const tunPred = new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_SECRETS_TABLE);
      tunPred.equalTo('ownerid', owner);
      const tunRs: relationalStore.ResultSet = this.store.querySync(tunPred);
      try {
        const hostIdx: number = tunRs.getColumnIndex('hostid');
        const pwdIdx: number = tunRs.getColumnIndex('password');
        const passIdx: number = tunRs.getColumnIndex('passphrase');
        while (tunRs.goToNextRow()) {
          const hostId: string = hostIdx >= 0 ? tunRs.getString(hostIdx) : '';
          const pwd: string = pwdIdx >= 0 && !tunRs.isColumnNull(pwdIdx) ? tunRs.getString(pwdIdx) : '';
          const pass: string = passIdx >= 0 && !tunRs.isColumnNull(passIdx) ? tunRs.getString(passIdx) : '';
          if (hostId === '' || (pwd === '' && pass === '')) { continue; }
          const entry: Record<string, string> = {};
          entry['hostid'] = hostId;
          entry['password'] = openOld(RUSTDESK_TUNNEL_SECRETS_TABLE, hostId, 'password', pwd);
          entry['passphrase'] = openOld(RUSTDESK_TUNNEL_SECRETS_TABLE, hostId, 'passphrase', pass);
          tunnelItems.push(entry);
        }
      } finally {
        tunRs.close();
      }
    }

    // Check undecryptable consent BEFORE any encryption or DB writes.
    if (this.undecryptableRecords > 0 && !clearUndecryptable) {
      throw new Error('undecryptable records need consent');
    }

    // Phase 2: Encrypt every secret purely in memory using newKey + targetEpoch (zero DB mutation).
    const rowWrites: ResealRowWrite[] = [];
    const ownerWrites: ResealOwnerWrite[] = [];
    const extWrites: ResealLocalExtWrite[] = [];
    const vncWrites: ResealVncWrite[] = [];
    let resealedCount: number = 0;

    crypto.withTemporaryKey(newKey, (): void => {
      const seal = (table: string, recordId: string, field: string, plain: string): string => {
        if (plain === '') { return ''; }
        return crypto.encryptScoped(owner, table, recordId, field, plain, targetEpoch);
      };

      for (let i = 0; i < hostItems.length; i++) {
        const item: Record<string, string> = hostItems[i];
        const id: string = item['id'];
        const vb: relationalStore.ValuesBucket = {};
        if (item['hasPassward'] === '1') {
          vb['passward'] = seal('remotehosts', id, 'passward', item['passward']);
        }
        if (item['hasLegacyPwd'] === '1') {
          vb['password'] = '';
        }
        if (item['hasSshData'] === '1') {
          vb['sshkeydata'] = seal('remotehosts', id, 'sshkeydata', item['sshkeydata']);
        }
        if (item['hasSshPass'] === '1') {
          vb['sshkeypassphrase'] = seal('remotehosts', id, 'sshkeypassphrase', item['sshkeypassphrase']);
        }
        rowWrites.push({ table: 'remotehosts', id, bucket: vb, journal: true });
        resealedCount++;
      }

      for (let i = 0; i < rdpItems.length; i++) {
        const item: Record<string, string> = rdpItems[i];
        const vb: relationalStore.ValuesBucket = {
          password: seal('rdpcredentials', item['id'], 'password', item['password'])
        };
        rowWrites.push({ table: 'rdpcredentials', id: item['id'], bucket: vb, journal: true });
        resealedCount++;
      }

      for (let i = 0; i < sshKeyItems.length; i++) {
        const item: Record<string, string> = sshKeyItems[i];
        const vb: relationalStore.ValuesBucket = {
          privatekey: seal('sshkeys', item['id'], 'privatekey', item['privatekey'])
        };
        rowWrites.push({ table: 'sshkeys', id: item['id'], bucket: vb, journal: true });
        resealedCount++;
      }

      for (let i = 0; i < totpItems.length; i++) {
        const item: Record<string, string> = totpItems[i];
        const vb: relationalStore.ValuesBucket = {
          secret: seal('totpentries', item['id'], 'secret', item['secret'])
        };
        rowWrites.push({ table: 'totpentries', id: item['id'], bucket: vb, journal: true });
        resealedCount++;
      }

      for (let i = 0; i < relayItems.length; i++) {
        const item: Record<string, string> = relayItems[i];
        const id: string = item['id'];
        const vb: relationalStore.ValuesBucket = {};
        if (item['hasApi'] === '1') {
          vb['apipassword'] = seal('rustdeskrelays', id, 'apipassword', item['apipassword']);
        }
        if (item['hasKey'] === '1') {
          vb['key'] = seal('rustdeskrelays', id, 'key', item['key']);
        }
        if (item['hasAccounts'] === '1') {
          const accounts: RustDeskAccountJSON[] = JSON.parse(item['accountsjson']) as RustDeskAccountJSON[];
          for (let a = 0; a < accounts.length; a++) {
            if (accounts[a].password) {
              accounts[a].password = seal(
                'rustdeskrelays', id, 'accounts/' + accounts[a].id + '/password', accounts[a].password);
            }
          }
          vb['accountsjson'] = JSON.stringify(accounts);
          vb['updatedat'] = now;
        }
        rowWrites.push({ table: 'rustdeskrelays', id, bucket: vb, journal: true });
        resealedCount++;
      }

      for (let i = 0; i < extItems.length; i++) {
        const item: Record<string, string> = extItems[i];
        if (item['deleteRow'] === '1') {
          extWrites.push({ id: item['id'], deleteRow: true, payload: '' });
          resealedCount++;
          continue;
        }
        const table: string = item['table'];
        const recordId: string = item['recordId'];
        const aadTable: string = item['aadTable'];
        const parsed: Record<string, string> = JSON.parse(item['payload']) as Record<string, string>;
        const keys: string[] = Object.keys(parsed);
        for (let k = 0; k < keys.length; k++) {
          const key: string = keys[k];
          if (localExtensionKeyIsSensitive(table, key) && parsed[key] !== '') {
            parsed[key] = seal(aadTable, recordId, key, parsed[key]);
          }
        }
        extWrites.push({ id: item['id'], deleteRow: false, payload: JSON.stringify(parsed) });
        resealedCount++;
      }

      for (let i = 0; i < vncRecordsToReseal.length; i++) {
        const table: string = vncTableNames[i];
        const record: VncRecord = vncRecordsToReseal[i];
        if (vncDeleteFlags[i]) {
          vncWrites.push({
            table, id: record.id, userId: record.userId, deleteRow: true, bucket: {},
            journal: table === VNC_CLOUD_TABLE
          });
          resealedCount++;
          continue;
        }
        const metadata: Record<string, Object> | null = vncPayloadObject(record.payload);
        if (metadata === null) { throw new Error('VNC secret metadata invalid'); }
        metadata['storageMode'] = 'encrypted_v3';
        record.payload = vncCanonicalJson(metadata);
        record.resetEpoch = targetEpoch;
        record.ciphertext = crypto.encryptVncFieldV3(
          record.userId, VNC_CLOUD_TABLE, record.id, 'ciphertext', vncPlaintexts[i],
          targetEpoch, record.schemaVersion > 0 ? record.schemaVersion : 1);
        record.envelopeVersion = VNC_SECRET_ENVELOPE_VERSION;
        record.cryptoVersion = VNC_CRYPTO_VERSION;
        record.keyVersion = VNC_KEY_VERSION;
        record.aadVersion = VNC_AAD_VERSION;
        record.syncVersion = Math.max(0, record.syncVersion) + 1;
        record.updatedAt = now;
        record.payloadHashSha256 = vncPayloadHashSha256(record.payload);
        const bucket: relationalStore.ValuesBucket = this.vncRecordToBucket(record, table === VNC_LOCAL_TABLE);
        vncWrites.push({
          table, id: record.id, userId: record.userId, deleteRow: false, bucket,
          journal: table === VNC_CLOUD_TABLE
        });
        resealedCount++;
      }

      for (let i = 0; i < tunnelItems.length; i++) {
        const item: Record<string, string> = tunnelItems[i];
        const sealedPwd: string = seal(RUSTDESK_TUNNEL_SECRETS_TABLE, item['hostid'], 'password', item['password']);
        const sealedPass: string = seal(RUSTDESK_TUNNEL_SECRETS_TABLE, item['hostid'], 'passphrase', item['passphrase']);
        const vb: relationalStore.ValuesBucket = {
          password: sealedPwd,
          passphrase: sealedPass,
          updatedat: now
        };
        ownerWrites.push({
          table: RUSTDESK_TUNNEL_SECRETS_TABLE, pkColumn: 'hostid', pkValue: item['hostid'],
          ownerColumn: 'ownerid', ownerValue: owner, bucket: vb,
          deleteRow: sealedPwd === '' && sealedPass === ''
        });
        resealedCount++;
      }
    });

    return { rowWrites, ownerWrites, extWrites, vncWrites, resealedCount };
  }

  /**
   * Phase 3: Pure-write transaction executor for moveDataToCloudCryptoContract (zero querySync).
   */
  private applyCryptoContractResealPlanInTransaction(plan: CryptoContractResealPlan): void {
    if (!this.store) { throw new Error('crypto contract store unavailable'); }
    const now: number = Date.now();
    for (let i = 0; i < plan.rowWrites.length; i++) {
      const op: ResealRowWrite = plan.rowWrites[i];
      const pred = new relationalStore.RdbPredicates(op.table);
      pred.equalTo('id', op.id);
      this.addCurrentOwnerPredicate(pred);
      if (!rdbSingleRowAffected(this.store.updateSync(op.bucket, pred))) {
        throw new Error('crypto contract reseal update failed: ' + op.table + '/' + op.id);
      }
      if (op.journal && !this.recordLocalMutation(op.table, op.id, 'crypto_migrate_v3')) {
        throw new Error('crypto contract reseal journal failed: ' + op.table + '/' + op.id);
      }
    }
    for (let i = 0; i < plan.extWrites.length; i++) {
      const op: ResealLocalExtWrite = plan.extWrites[i];
      const pred = new relationalStore.RdbPredicates('localextensions');
      pred.equalTo('id', op.id);
      if (op.deleteRow) {
        if (!rdbSingleRowAffected(this.store.deleteSync(pred))) {
          throw new Error('crypto contract extension delete failed: ' + op.id);
        }
      } else {
        const vb: relationalStore.ValuesBucket = { payload: op.payload, updatedat: now };
        if (!rdbSingleRowAffected(this.store.updateSync(vb, pred))) {
          throw new Error('crypto contract extension update failed: ' + op.id);
        }
      }
    }
    for (let i = 0; i < plan.vncWrites.length; i++) {
      const op: ResealVncWrite = plan.vncWrites[i];
      const pred = new relationalStore.RdbPredicates(op.table);
      pred.equalTo('id', op.id);
      pred.equalTo('userid', op.userId);
      if (op.deleteRow) {
        if (!rdbSingleRowAffected(this.store.deleteSync(pred))) {
          throw new Error('crypto contract VNC delete failed: ' + op.table + '/' + op.id);
        }
      } else {
        if (!rdbSingleRowAffected(this.store.updateSync(op.bucket, pred))) {
          throw new Error('crypto contract VNC update failed: ' + op.table + '/' + op.id);
        }
      }
      if (op.journal && !this.recordLocalMutation(op.table, op.id, 'crypto_migrate_v3')) {
        throw new Error('crypto contract VNC journal failed: ' + op.table + '/' + op.id);
      }
    }
    for (let i = 0; i < plan.ownerWrites.length; i++) {
      const op: ResealOwnerWrite = plan.ownerWrites[i];
      const pred = new relationalStore.RdbPredicates(op.table);
      pred.equalTo(op.pkColumn, op.pkValue);
      pred.equalTo(op.ownerColumn, op.ownerValue);
      if (op.deleteRow === true) {
        if (!rdbSingleRowAffected(this.store.deleteSync(pred))) {
          throw new Error('crypto contract local secret delete failed: ' + op.table + '/' + op.pkValue);
        }
      } else if (!rdbSingleRowAffected(this.store.updateSync(op.bucket, pred))) {
        throw new Error('crypto contract local secret update failed: ' + op.table + '/' + op.pkValue);
      }
    }
  }

  /**
   * Reseal every secret under the cloud's key using three-phase in-memory planning
   * followed by a single pure-write transaction (zero in-tx querySync, zero plaintext
   * ever written to SQLite — P0-1 / I-01 / D5). installKey switches DataCrypto to
   * newKey only after commitTrackedTransaction() succeeds.
   */
  moveDataToCloudCryptoContract(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean,
    newKey: Uint8Array,
    installKey: () => void,
    stageId: string = ''
  ): number {
    return this.cryptoLifecycle.moveDataToCloudCryptoContract(
      crypto, lease, clearUndecryptable, newKey, installKey, stageId);
  }

  /**
   * Before setting a new password, look once for one this account already has,
   * so the second device joins instead of starting a conflict. Offline or slow
   * answers false and the later pull still protects both sides.
   */
  async cryptoConfiguredInCloudBeforeEnable(timeoutMs: number): Promise<boolean> {
    if (DataCrypto.getInstance().isSetupComplete()) { return true; }
    let timer: number = -1;
    const timeout: Promise<void> = new Promise<void>((resolve: () => void): void => {
      timer = setTimeout(resolve, timeoutMs);
    });
    const pull: Promise<void> = CloudSyncCoordinator.getInstance().requestCloudEventPull()
      .then((_result: CloudSyncOperationResult): void => {}, (): void => {});
    await Promise.race([pull, timeout]);
    clearTimeout(timer);
    return DataCrypto.getInstance().isSetupComplete();
  }

  private downloadedTableIsCompatible(table: string): boolean {
    if (cloudDownloadValidationMode(table) === 'record_isolation') {
      // MoonlightCloudSyncService has already validated every row and
      // atomically persisted valid rows plus redacted quarantine entries.
      // Never turn one rejected optional row into a whole-table pull failure.
      return true;
    }
    if (table === VNC_CLOUD_TABLE) {
      // VNC owns its record/envelope validator. A cloud physical row must not
      // bypass that validator merely because its logical scope is hidden.
      // Plaintext passwords that older builds mirrored to the cloud are purged
      // first: they are never valid cloud data, and keeping them failed every
      // cloud recovery (and held relay saves) on every foreground.
      this.purgePlainVncSecretsFromCloudTable();
      return this.vncCloudRowsAreUploadSafe();
    }
    try {
      const crypto: DataCrypto = DataCrypto.getInstance();
      return cloudTableRowsAreDownloadCompatible(
        table,
        this.exportTableRows(table),
        crypto.isSetupComplete(),
        (value: string): boolean => crypto.isEncrypted(value));
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        'cloud-first safety scan failed table=' + table +
        ' err=' + safeError(err));
      return false;
    }
  }

  /**
   * A cloud-first operation can materialize rows authored by a pre-1.1.0
   * client after startup migration has already committed its receipt. Claim
   * those rows before owner-filtered validation/readback, otherwise they would
   * remain physically present but invisible on the next device.
   */
  private normalizeLegacyOwnersAfterCloudPull(table: string): boolean {
    if (!this.store || this.currentScopeToken.kind !== 'huawei_account' ||
      this.currentVerifiedUnionId.length === 0) {
      return true;
    }
    const changed: number =
      LegacySharedStoreMigrator.getInstance()
        .normalizeLegacyRowsInPlace(
          this.store,
          this.currentScopeToken,
          this.currentVerifiedUnionId,
          table);
    if (changed < 0) { return false; }
    if (changed > 0) {
      hilog.info(0x0001, 'CloudSync',
        '云端拉取后规范化旧 owner 行 table=' + table +
        ' count=' + changed.toString());
    }
    return true;
  }

  private syncTableAsync(
    table: string, direction: CloudSyncDirection, label: string,
    resolvingEmptySnapshot: boolean = false
  ): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      this.lastTableSyncDiagnosticsTable = table;
      this.lastTableSyncProgressCode = -1;
      this.lastTableSyncBusinessErrorCode = 0;
      if (!this.store || !this.cloudAvailable || this.currentLease === null) {
        this.lastSyncFailureKind = 'cloud_service';
        resolve(false);
        return;
      }
      if (table === MOONLIGHT_CLOUD_TABLE &&
          !this.isMoonlightCloudAvailable()) {
        this.lastSyncFailureKind = 'cloud_service';
        this.lastError = label + ' ' + table +
          ': optional Moonlight cloud table unavailable';
        resolve(false);
        return;
      }
      if (table === 'cryptoparams' && direction === 'cloudFirst' &&
        !this.externalCryptoContractWriteAllowed(this.currentLease)) {
        this.lastSyncFailureKind = 'restore_pending';
        this.lastError = label + ': pending SSH store key transition';
        resolve(false);
        return;
      }
      let moonlightDeletionCheckpoint:
        MoonlightCloudDeletionCheckpoint | null = null;
      if (table === MOONLIGHT_CLOUD_TABLE) {
        const deletion: MoonlightCloudDeletionCheckpointSnapshot =
          this.readMoonlightCloudDeletionCheckpoint();
        if (!deletion.readable ||
            (deletion.checkpoint !== null &&
             !moonlightCloudDeletionCheckpointForLease(
               deletion.checkpoint, this.currentLease))) {
          this.lastSyncFailureKind = 'unsafe_payload';
          this.lastError = label + ' ' + table +
            ': Moonlight cloud deletion checkpoint unreadable or foreign';
          resolve(false);
          return;
        }
        moonlightDeletionCheckpoint = deletion.checkpoint;
        if ((direction === 'cloudFirst' || resolvingEmptySnapshot) &&
            moonlightDeletionCheckpoint !== null) {
          this.lastSyncFailureKind = 'restore_pending';
          this.lastError = label + ' ' + table +
            ': Moonlight cloud deletion upload must settle before pull';
          resolve(false);
          return;
        }
      }
      if (cloudSyncBlockedByLocalRestore(
        this.localRestoreActive,
        this.localRestorePending)) {
        this.lastSyncFailureKind = 'restore_pending';
        this.lastError = label + ' ' + table +
          ': blocked by exclusive local restore';
        resolve(false);
        return;
      }
      if (direction === 'nativeFirst' &&
          table === MOONLIGHT_CLOUD_TABLE &&
          moonlightDeletionCheckpoint === null) {
        const promoted: MoonlightCloudMaterializationResult =
          this.moonlightCloudService().promoteSelectedLocalRecords(
            this.currentLease, this.moonlightCloudGates());
        if (!promoted.ok) {
          this.lastSyncFailureKind = 'unsafe_payload';
          this.lastError = label + ' ' + table +
            ': Moonlight local promotion failed code=' + promoted.code;
          resolve(false);
          return;
        }
      }
      const allowResetRelease: boolean =
        this.activeManualReleaseResetUpload && label === 'manualUpload';
      if (direction === 'nativeFirst' && !allowResetRelease && this.cryptoResetUploadBlocked(table)) {
        this.lastSyncFailureKind = 'crypto_reset_pending';
        this.lastError = label + ' ' + table +
          ': upload blocked after a forgotten-password reset';
        hilog.warn(0x0001, 'CloudSync', this.lastError);
        resolve(false);
        return;
      }
      const uploadFailure: CloudSyncFailureKind =
        direction === 'nativeFirst' && !this.nativeFirstTableIsSafe(table)
          ? this.settlePlaintextSecrets(table, []) : 'none';
      if (uploadFailure !== 'none') {
        this.lastSyncFailureKind = uploadFailure;
        this.lastError = label + ' ' + table +
          ': UNSAFE_CLOUD_PAYLOAD native-first blocked';
        if (this.tableStatus[table]) {
          this.tableStatus[table].fail++;
        }
        hilog.error(0x0001, 'CloudSync', this.lastError);
        resolve(false);
        return;
      }
      if (this.indeterminateCloudSyncOperation !== null) {
        this.lastSyncFailureKind = 'indeterminate';
        this.lastError = label + ' ' + table +
          ': blocked by indeterminate operation=' +
          this.indeterminateCloudSyncOperation.operationId.toString();
        resolve(false);
        return;
      }
      const capturedStore: relationalStore.RdbStore = this.store;
      const capturedLease: AccountSessionLease =
        cloneAccountSessionLease(this.currentLease);
      const operationId: number = this.cloudSyncExecutor.nextOperationId();
      const operationIsCurrent = (): boolean =>
        this.store === capturedStore && this.isLeaseCurrent(capturedLease);
      this.lastSyncFailureKind = 'none';
      this.lastTableSyncProgressCode = -1;
      this.lastTableSyncBusinessErrorCode = 0;
      // Every automatic cloud-first read is an authoritative snapshot. A new
      // device must not publish its startup defaults merely because the first
      // cloud callback happens to report an empty table. Explicit manual
      // download is the only operation allowed to intentionally replace local
      // rows with an empty cloud snapshot.
      const protectsEmptySnapshot: boolean = direction === 'cloudFirst' &&
        (label === 'startup' || label === 'foreground' || label === 'cloudEvent' ||
          label === 'selectionReenable');
      const beforeVisibleRows: number = protectsEmptySnapshot ? this.countVisibleTableRows(table) : 0;
      if (protectsEmptySnapshot && beforeVisibleRows < 0) {
        this.lastSyncFailureKind = 'unknown';
        this.lastError = label + ' ' + table + ': VISIBLE_ROW_COUNT_UNAVAILABLE';
        resolve(false);
        return;
      }
      const protectedRows: Array<Record<string, string>> = protectsEmptySnapshot
        ? this.exportTableRows(table, true) : [];
      // What a download must not downgrade, whichever request brought it.
      const secretBaseline: Array<Record<string, string>> =
        !protectsEmptySnapshot && direction === 'cloudFirst' && table !== 'cryptoparams' &&
          cloudTableRequiresConfiguredCrypto(table) && DataCrypto.getInstance().isSetupComplete()
          ? this.exportTableRows(table, true) : protectedRows;
      if (protectsEmptySnapshot && beforeVisibleRows > 0 && protectedRows.length === 0) {
        this.lastSyncFailureKind = 'empty_snapshot';
        this.lastError = label + ' ' + table + ': EMPTY_CLOUD_SNAPSHOT safety snapshot unavailable';
        resolve(false);
        return;
      }
      const transfer: CloudSyncTableTransfer = this.cloudSyncExecutor.createTableTransfer({
        store: capturedStore, table, direction, label, resolvingEmptySnapshot
      });
      let conflictRecoveryStarted: boolean = false;
      let moonlightPushNeeded: boolean = false;
      const finishFailure = (message: string, kind: CloudSyncFailureKind): void => {
        if (!transfer.finish()) { return; }
        if (!operationIsCurrent()) {
          resolve(false);
          return;
        }
        this.lastSyncTime = Date.now();
        this.syncFailCount++;
        this.lastSyncFailureKind = kind;
        this.lastError = label + ' ' + table + ': ' + message;
        if (this.tableStatus[table]) { this.tableStatus[table].fail++; }
        hilog.error(0x0001, 'CloudSync', this.lastError);
        resolve(false);
      };
      const recordFailure = (message: string, forcedKind?: CloudSyncFailureKind): void => {
        if (transfer.isSettled()) { return; }
        const kind: CloudSyncFailureKind = forcedKind || classifyCloudSyncFailure(message);
        if (kind === 'version_conflict' && !conflictRecoveryStarted) {
          conflictRecoveryStarted = true;
          this.cleanCloudDeletedRows(table).then((cleaned: boolean): void => {
            finishFailure(message + ' tombstoneCleanup=' + cleaned.toString(), kind);
          }, (): void => {
            finishFailure(message + ' tombstoneCleanup=false', kind);
          });
          return;
        }
        finishFailure(message, kind);
      };
      const recordSuccess = (): void => {
        if (transfer.isSettled()) { return; }
        if (table === MOONLIGHT_CLOUD_TABLE &&
            direction === 'nativeFirst' &&
            moonlightDeletionCheckpoint !== null &&
            !this.markMoonlightCloudDeletionUploaded(
              capturedLease)) {
          finishFailure(
            'MOONLIGHT_CLOUD_DELETE_FINALIZE failed', 'unknown');
          return;
        }
        transfer.finish();
        if (!operationIsCurrent()) {
          resolve(false);
          return;
        }
        this.lastSyncTime = Date.now();
        this.syncSuccessCount++;
        this.lastSyncFailureKind = 'none';
        this.lastTableSyncProgressCode = -1;
        this.lastTableSyncBusinessErrorCode = 0;
        this.cloudServiceGuidanceNeeded = false;
        if (this.tableStatus[table]) {
          this.tableStatus[table].ok++;
          this.tableStatus[table].last = Date.now();
        }
        // P0-6 / D2: Track persisted non-empty watermark on every successful sync.
        // Legacy upgrades without a watermark initialize silently on non-empty sync.
        try {
          const syncedVisibleRows: number = this.countVisibleTableRows(table);
          if (!resolvingEmptySnapshot && (syncedVisibleRows > 0 ||
              (syncedVisibleRows === 0 && direction === 'cloudFirst' && label === 'manualDownload'))) {
            const watermarkKey: string = LAST_SYNCED_NONEMPTY_PREFIX + table;
            const value: string = syncedVisibleRows.toString();
            if (!this.writeLocalMetadata(watermarkKey, value) ||
              !this.localMetadataValueMatches(watermarkKey, value) ||
              !this.deleteLocalMetadata(EMPTY_SNAPSHOT_PROTECTED_PREFIX + table)) {
              throw new Error('cloud watermark reconciliation failed');
            }
          }
        } catch (_watermarkError) {
          hilog.warn(0x0001, 'CloudSync', 'E_CLOUD_WATERMARK_REFRESH_DEFERRED');
        }
        // DAT-06: both sides now agree on this table; that is the base of the next merge. A user-chosen upload
        // or download also settles choices still open for it.
        try {
          if (!resolvingEmptySnapshot && SYNC_MERGE_TABLES.indexOf(table) >= 0) {
            this.recordSyncMergeBase(table);
            if (label === 'manualUpload' || label === 'manualDownload') {
              this.writeLocalMetadata(this.syncMergeConflictsKey(table), '');
            }
          }
        } catch (_mergeBaseError) {
          // The transfer itself succeeded; a missing base only means the next conflict blocks as before.
          hilog.warn(0x0001, 'CloudSync', 'sync merge base not recorded table=' + table);
        }
        hilog.info(0x0001, 'CloudSync', label + ' transfer complete table=' + table);
        if (moonlightPushNeeded) {
          setTimeout((): void => {
            if (this.isLeaseCurrent(capturedLease) &&
                this.isMoonlightCloudAvailable()) {
              void CloudSyncCoordinator.getInstance()
                .requestAutomaticPush(MOONLIGHT_CLOUD_TABLE);
            }
          }, 0);
        }
        resolve(true);
      };
      const finishCloudFirstSuccess = (): void => {
        if (!operationIsCurrent()) {
          finishFailure('stale account lease', 'unknown');
          return;
        }
        if (!this.normalizeLegacyOwnersAfterCloudPull(table)) {
          finishFailure('legacy owner normalization failed', 'unknown');
          return;
        }
        const cloudVisibleRowsBeforeMaterialization: number =
          this.countVisibleTableRows(table);
        if (cloudVisibleRowsBeforeMaterialization < 0) {
          recordFailure('VISIBLE_ROW_COUNT_AFTER_PULL failed table=' + table, 'unknown');
          return;
        }
        if (resolvingEmptySnapshot && cloudVisibleRowsBeforeMaterialization !== 0) {
          recordFailure('EMPTY_CLOUD_SNAPSHOT changed before confirmation', 'empty_snapshot_changed');
          return;
        }
        if (table === MOONLIGHT_CLOUD_TABLE &&
            shouldProtectMoonlightBeforeEmptyCloudMaterialization(
              label, direction, beforeVisibleRows,
              cloudVisibleRowsBeforeMaterialization)) {
          // Stop before materialize/promote/reconcile. Restoring the protected
          // physical rows is deliberately local-only for this failed transfer;
          // recordSuccess() is never reached, so no automatic push can follow.
          this.writeLocalMetadata(
            EMPTY_SNAPSHOT_PROTECTED_PREFIX + table,
            beforeVisibleRows.toString() + '|' + util.generateRandomUUID());
          this.restoreProtectedTableRows(
            table, protectedRows).then((restored: boolean): void => {
              recordFailure(
                'EMPTY_CLOUD_SNAPSHOT before=' + beforeVisibleRows.toString() +
                ' after=' + cloudVisibleRowsBeforeMaterialization.toString() +
                ' restored=' + restored.toString(), 'empty_snapshot');
            }, (): void => {
              recordFailure(
                'EMPTY_CLOUD_SNAPSHOT before=' + beforeVisibleRows.toString() +
                ' after=' + cloudVisibleRowsBeforeMaterialization.toString() +
                ' restored=false', 'empty_snapshot');
            });
          return;
        }
        if (table === MOONLIGHT_CLOUD_TABLE) {
          if (!this.beginMoonlightCloudApply(capturedLease)) {
            recordFailure('MOONLIGHT_APPLY_LEASE unavailable', 'unknown');
            return;
          }
          try {
            const rows: Array<Record<string, string>> =
              this.exportTableRows(MOONLIGHT_CLOUD_TABLE);
            const service: MoonlightCloudSyncService =
              this.moonlightCloudService();
            const authoritativeMoonlightDownload: boolean =
              label === 'manualDownload';
            const materialized: MoonlightCloudMaterializationResult =
              service.materializeDownloadedRows(
                capturedLease, rows, this.moonlightCloudGates(),
                authoritativeMoonlightDownload);
            const safePartial: boolean =
              !authoritativeMoonlightDownload &&
              materialized.code === 'partial' &&
              materialized.failed === 0;
            if (!materialized.ok && !safePartial) {
              recordFailure(
                'MOONLIGHT_MATERIALIZATION code=' + materialized.code +
                ' failed=' + materialized.failed.toString(),
                'unsafe_payload');
              return;
            }
            if (materialized.code === 'partial' &&
                materialized.failed === 0) {
              hilog.warn(0x0001, 'CloudSync',
                'Moonlight cloud pull completed with per-record isolation' +
                ' accepted=' + materialized.accepted.toString() +
                ' quarantined=' + materialized.quarantined.toString());
            }
            let promotedCount: number = 0;
            let localRepairPending: boolean = false;
            if (!authoritativeMoonlightDownload &&
                !this.moonlightRestoreActivationAuthorized(
                  capturedLease)) {
              const promoted: MoonlightCloudMaterializationResult =
                service.promoteSelectedLocalRecords(
                  capturedLease, this.moonlightCloudGates());
              if (!promoted.ok) {
                if (promoted.code === 'stale_lease' ||
                    !this.isLeaseCurrent(capturedLease)) {
                  recordFailure(
                    'MOONLIGHT_PROMOTION code=' + promoted.code,
                    'unknown');
                  return;
                }
                // Cloud materialization is already one safe committed stage.
                // Promotion is a local-first follow-up; do not misreport the
                // downloaded snapshot as rolled back when that follow-up is
                // deferred. The queued native-first retry will either repair
                // it or persist the precise unsafe-payload failure.
                localRepairPending = true;
                hilog.warn(0x0001, 'CloudSync',
                  'Moonlight cloud-first materialized; local promotion ' +
                  'deferred code=' + promoted.code);
              } else {
                promotedCount = promoted.promoted;
              }
            }
            if (!this.moonlightSyncSelection.reconcileProjection(
              capturedLease)) {
              if (authoritativeMoonlightDownload ||
                  !this.isLeaseCurrent(capturedLease)) {
                recordFailure(
                  'MOONLIGHT_PROJECTION_RECONCILE failed', 'unknown');
                return;
              }
              // Reconciliation only clears localonly after an exact mirror is
              // proven. Leaving it pending is safe and restart-repairable.
              localRepairPending = true;
              hilog.warn(0x0001, 'CloudSync',
                'Moonlight cloud-first materialized; projection reconcile ' +
                'deferred');
            }
            moonlightPushNeeded =
              promotedCount > 0 || localRepairPending;
          } finally {
            this.endMoonlightCloudApply(capturedLease);
          }
        }
        const afterVisibleRows: number = this.countVisibleTableRows(table);
        if (afterVisibleRows < 0) {
          recordFailure('VISIBLE_ROW_COUNT_AFTER_PULL failed table=' + table, 'unknown');
          return;
        }
        // P0-6 / P2-4 / D2: API 23 gives no cryptographic "empty snapshot" proof token.
        // Never auto-trust an empty cloud snapshot for a legacy upgrade (no watermark yet),
        // a table with a non-empty synced watermark (> 0), an unverified identity binding,
        // or a table holding pending local mutations. Only an explicitly user-confirmed '0'
        // baseline with independent platform proof and zero dirty local edits is authoritative.
        const lastSyncedNonEmptyRaw: string =
          this.readLocalMetadata(LAST_SYNCED_NONEMPTY_PREFIX + table);
        const lastSyncedNonEmptyCount: number =
          this.readLastSyncedNonEmptyCount(table);
        const hasSyncedNonEmptyWatermark: boolean =
          lastSyncedNonEmptyCount > 0;
        const hasExplicitZeroBaseline: boolean =
          lastSyncedNonEmptyRaw === '0';
        const hasPlatformEmptyProof: boolean =
          this.cloudAccountBinding.identityVerification === 'platform';
        const hasPendingLocalEdit: boolean =
          (this.pendingMutationTableRevisions()[table] || 0) > 0;
        const authoritativeEmptyProof: boolean =
          !hasSyncedNonEmptyWatermark && hasExplicitZeroBaseline &&
          hasPlatformEmptyProof && !hasPendingLocalEdit;
        if (shouldRejectAutomaticEmptyCloudSnapshot(label, direction,
          beforeVisibleRows, afterVisibleRows,
          authoritativeEmptyProof)) {
          this.writeLocalMetadata(
            EMPTY_SNAPSHOT_PROTECTED_PREFIX + table,
            beforeVisibleRows.toString() + '|' + util.generateRandomUUID());
          this.restoreProtectedTableRows(table, protectedRows).then((restored: boolean): void => {
            recordFailure('EMPTY_CLOUD_SNAPSHOT before=' + beforeVisibleRows.toString() +
              ' after=' + afterVisibleRows.toString() + ' restored=' + restored.toString(), 'empty_snapshot');
          }, (): void => {
            recordFailure('EMPTY_CLOUD_SNAPSHOT before=' + beforeVisibleRows.toString() +
              ' after=' + afterVisibleRows.toString() + ' restored=false', 'empty_snapshot');
          });
          return;
        }
        if (table === 'cryptoparams') {
          try {
            const migrated: number =
              this.migrateCryptoParamIdentity();
            if (migrated > 0) {
              CloudSyncCoordinator.getInstance()
                .requestAutomaticPush('cryptoparams')
                .then((_result: CloudSyncOperationResult): void => {},
                  (): void => {});
            }
          } catch (err) {
            const message: string =
              'UNSAFE_CLOUD_PAYLOAD cryptoparams identity=' +
              safeError(err);
            if (!protectsEmptySnapshot) {
              recordFailure(message, 'unsafe_payload');
              return;
            }
            this.restoreProtectedTableRows(
              table, protectedRows).then((restored: boolean): void => {
                recordFailure(
                  message + ' restored=' + restored.toString(),
                  'unsafe_payload');
              }, (): void => {
                recordFailure(
                  message + ' restored=false',
                  'unsafe_payload');
              });
            return;
          }
        }
        const downloadFailure: CloudSyncFailureKind =
          this.downloadedTableIsCompatible(table)
            ? 'none' : this.settlePlaintextSecrets(table, secretBaseline);
        // P2-4: Persist crypto_waiting marker so unlocking E2EE later seals and pushes
        // these downloaded plaintext rows instead of leaving them unencrypted on disk.
        if (downloadFailure === 'crypto_waiting') {
          this.markTableCryptoWaiting(table);
        } else if (downloadFailure === 'none') {
          this.clearTableCryptoWaiting(table);
        }
        // crypto_waiting: the rows are stored and safe here. The upload gate holds
        // them until an unlock seals them, so this pull itself is complete.
        if (downloadFailure !== 'none' && downloadFailure !== 'crypto_waiting') {
          const message: string =
            'UNSAFE_CLOUD_PAYLOAD incompatible table=' + table;
          if (secretBaseline.length === 0 && !protectsEmptySnapshot) {
            recordFailure(message, downloadFailure);
            return;
          }
          this.restoreProtectedTableRows(
            table, secretBaseline).then((restored: boolean): void => {
              recordFailure(
                message + ' restored=' + restored.toString(),
                downloadFailure);
            }, (): void => {
              recordFailure(
                message + ' restored=false',
                downloadFailure);
            });
          return;
        }
        if (table === 'remotehosts') {
          const trustCleanup: number =
            this.stripRemoteHostDeviceTrustAfterCloudPull();
          if (trustCleanup < 0) {
            recordFailure(
              'DEVICE_TRUST_SANITIZE failed',
              'unknown');
            return;
          }
          const credentialCleanup: number =
            this.stripRemoteHostConnectTimeCredentialsFromStorage();
          if (credentialCleanup < 0) {
            recordFailure(
              'CONNECT_TIME_CREDENTIAL_SANITIZE failed',
              'unsafe_payload');
            return;
          }
          if (trustCleanup > 0 || credentialCleanup > 0) {
            // The cloud-first row may have been written by an old client.
            // Queue one native-first scrub after this serialized pull; never
            // adopt its trust decision into the current device overlay.
            CloudSyncCoordinator.getInstance()
              .requestAutomaticPush('remotehosts')
              .then((_result: CloudSyncOperationResult): void => {},
                (): void => {});
          }
        }
        const dirtyRows: number = this.countCloudDeletedRows(table);
        if (dirtyRows < 0) {
          recordFailure('TOMBSTONE_COUNT_FAILED table=' + table, 'tombstone_cleanup');
          return;
        }
        if (dirtyRows > 0) {
          this.cleanCloudDeletedRows(table).then((cleaned: boolean): void => {
            if (!cleaned) {
              recordFailure('TOMBSTONE_CLEANUP dirtyRows=' + dirtyRows.toString(), 'tombstone_cleanup');
              return;
            }
            recordSuccess();
          }, (): void => {
            recordFailure('TOMBSTONE_CLEANUP dirtyRows=' + dirtyRows.toString(), 'tombstone_cleanup');
          });
          return;
        }
        recordSuccess();
      };
      transfer.start({
        isCurrent: operationIsCurrent,
        markIndeterminate: (): boolean => this.markCloudSyncIndeterminate(
          operationId, capturedStore, capturedLease, table, direction, label, resolvingEmptySnapshot),
        lateTerminal: (outcome: EmptySnapshotTerminalOutcome): void => {
          this.settleLateCloudSyncTerminal(operationId, capturedStore, capturedLease, outcome);
        },
        finishFailure,
        recordFailure,
        recordSuccess: (): void => {
          if (direction === 'cloudFirst') { finishCloudFirstSuccess(); }
          else { recordSuccess(); }
        },
        reportProgressFailure: (code: number, blockedByNetworkStrategy: boolean): void => {
          this.lastTableSyncDiagnosticsTable = table;
          this.lastTableSyncProgressCode = code;
          this.lastSyncProgressCode = code;
          this.lastSyncProgressTable = table;
          if (blockedByNetworkStrategy && !this.cloudNetworkStrategyResetApplied) {
            void this.resetCloudNetworkStrategy();
          }
        },
        reportBusinessError: (code: number, acceptedError?: BusinessError): void => {
          if (code > 0) {
            this.lastTableSyncBusinessErrorCode = code;
            this.lastSyncBusinessErrorCode = code;
          }
          if (acceptedError !== undefined) {
            this.cloudServiceGuidanceNeeded =
              this.cloudServiceGuidanceNeeded || this.errorRequiresCloudServiceGuidance(acceptedError);
          }
        }
      });
    });
  }

  private tableColumns(table: string): string[] {
    return RdbScopeSchema.tableColumns(this.store, table);
  }

  private tableExists(table: string): boolean {
    return RdbScopeSchema.tableExists(this.store, table);
  }

  private writeMoonlightSchemaReceipt(): boolean {
    return this.moonlightStorageReady && RdbScopeSchema.writeMoonlightSchemaReceipt(this.store, this.currentLease);
  }

  private async createTables(): Promise<void> {
    const schema = new RdbScopeSchema(this.store, this.currentLease, this.currentScopeToken.generation);
    await schema.createTables({
      readLocalMetadataStrict: (key: string): string => this.readLocalMetadataStrict(key),
      writeLocalMetadata: (key: string, value: string): boolean => this.writeLocalMetadata(key, value)
    });
    if (this.store === null) { return; }
    this.moonlightStorageReady = schema.moonlightStorageReady;
    this.moonlightSchemaReceiptReady = schema.moonlightSchemaReceiptReady;
    this.moonlightCloudRegistrationError = schema.moonlightCloudRegistrationError;
    if (!this.moonlightStorageReady) { this.moonlightCloudAvailable = false; }
    if (schema.forwardCompatibleSchemaLocalOnly) {
      this.forwardCompatibleSchemaLocalOnly = true;
      this.rustDeskTunnelStorageReady = false;
      this.rustDeskTunnelTables = null;
      this.rustDeskTerminalPinStorageReady = false;
      this.rustDeskTerminalPins = null;
    } else {
      this.rustDeskTunnelStorageReady = schema.rustDeskTunnelStorageReady;
      this.rustDeskTerminalPinStorageReady = schema.rustDeskTerminalPinStorageReady;
    }
  }

  /**
   * Preserve data from the pre-rename local RDB table without treating the old
   * name as a cloud contract. The replacement `vncrecord` table is deliberately
   * left untouched until the user explicitly edits or uploads the migrated
   * records; this prevents a fresh device from native-first publishing stale
   * legacy rows during bootstrap.
   */
  private async migrateLegacyVncRecords(): Promise<void> {
    if (!this.store || this.readLocalMetadataStrict(VNC_LEGACY_MIGRATION_KEY) === '1') { return; }
    if (!this.tableExists(LEGACY_VNC_CLOUD_TABLE)) {
      if (!this.writeLocalMetadata(VNC_LEGACY_MIGRATION_KEY, '1')) {
        throw new Error('legacy VNC absent-table marker write failed');
      }
      return;
    }
    let legacyRows: relationalStore.ResultSet | null = null;
    try {
      legacyRows = this.store.querySync(
        new relationalStore.RdbPredicates(LEGACY_VNC_CLOUD_TABLE));
      const candidates: VncRecord[] = [];
      const quarantined: LegacyVncQuarantineItem[] = [];
      try {
        const localRows: VncRecord[] = this.loadVncRecordsFromTable(VNC_LOCAL_TABLE, true);
        const localByIdentity: Map<string, VncRecord> = new Map<string, VncRecord>();
        for (let i = 0; i < localRows.length; i++) {
          localByIdentity.set(vncRecordIdentity(localRows[i].userId, localRows[i].id), localRows[i]);
        }
        const deletedFlagIndex: number = legacyRows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        const currentResetEpoch: number = this.readVncResetEpoch();
        while (legacyRows.goToNextRow()) {
          if (deletedFlagIndex >= 0 && legacyRows.getLong(deletedFlagIndex) === 1) { continue; }
          const record: VncRecord = this.vncRecordFromResult(legacyRows);
          const decision: LegacyVncRowMigrationDecision =
            legacyVncRowMigrationDecision(
              record.userId,
              this.currentOwnerScopeId(),
              record.resetEpoch,
              currentResetEpoch,
              vncRecordIsValid(record));
          if (decision !== 'migrate') {
            quarantined.push({
              recordId: record.id,
              reason: decision,
              payloadHashSha256: vncPayloadHashSha256(record.payload)
            });
            continue;
          }
          const identity: string = vncRecordIdentity(record.userId, record.id);
          const local: VncRecord | undefined = localByIdentity.get(identity);
          if (local === undefined || vncRecordWins(record, local)) { candidates.push(record); }
        }
      } finally {
        if (legacyRows !== null) {
          legacyRows.close();
          legacyRows = null;
        }
      }
      this.store.beginTransaction();
      if (candidates.length > 0) {
        for (let i = 0; i < candidates.length; i++) {
          if (!this.upsertVncRecordInternal(candidates[i], true)) {
            throw new Error('legacy VNC local overlay insert failed id=' + candidates[i].id);
          }
        }
      }
      for (let i = 0; i < quarantined.length; i++) {
        if (!this.writeLegacyVncQuarantine(quarantined[i])) {
          throw new Error(
            'legacy VNC quarantine write failed id=' +
            quarantined[i].recordId);
        }
      }
      if (!this.writeLocalMetadata(VNC_LEGACY_MIGRATION_KEY, '1')) {
        throw new Error('legacy VNC migration marker write failed');
      }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync',
        '[CloudStore] legacy VNC migration preserved=' +
        candidates.length.toString() + ' quarantined=' +
        quarantined.length.toString());
    } catch (err) {
      if (legacyRows !== null) {
        try { legacyRows.close(); } catch (_ignored) {}
      }
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      throw new Error('legacy VNC migration failed: ' + safeError(err));
    }
  }

  private writeLegacyVncQuarantine(
    item: LegacyVncQuarantineItem
  ): boolean {
    if (!this.store || item.reason === 'migrate') { return false; }
    const recordId: string =
      item.recordId.trim() === '' ? '__missing_id__' : item.recordId.trim();
    const bucket: relationalStore.ValuesBucket = {
      id: LEGACY_VNC_MIGRATION_ID + ':' +
        this.currentOwnerScopeId() + ':' + recordId + ':' + item.reason,
      migrationid: LEGACY_VNC_MIGRATION_ID,
      tablename: LEGACY_VNC_CLOUD_TABLE,
      recordid: recordId,
      reason: item.reason,
      payloadhashsha256: item.payloadHashSha256,
      payloadciphertext: '',
      redactedsummary:
        'Legacy VNC row remains in the source table and requires repair',
      createdat: Date.now()
    };
    return rdbInsertSucceeded(this.store.insertSync(
      MIGRATION_QUARANTINE_TABLE,
      bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
  }

  getRdbStore(): relationalStore.RdbStore | null {
    return this.store;
  }

  isReady(): boolean {
    return this.initialized &&
      (this.store !== null ||
        this.startupRecoveryVerificationIo !==
          null);
  }

  async syncAllToCloud(): Promise<boolean> {
    return await this.uploadAllToCloud();
  }

  isCloudAvailable(): boolean {
    return AppCloneContext.getInstance().cloudSyncAllowed() &&
      this.initialized && this.store !== null && this.cloudAvailable &&
      cloudTransferAllowed(this.cloudAccountBinding);
  }

  isMoonlightCloudAvailable(): boolean {
    return this.isCloudAvailable() && this.moonlightCloudAvailable &&
      this.syncSelection.selectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
  }

  moonlightCloudSchemaReady(): boolean {
    return this.isCloudAvailable() && this.moonlightStorageReady &&
      moonlightCloudSchemaProvisioned() && this.moonlightCloudAvailable;
  }

  moonlightCloudRegistrationFailure(): string {
    return this.moonlightCloudRegistrationError;
  }

  moonlightRestoredDataActivationState():
    MoonlightRestoreActivationState {
    return resolveMoonlightRestoreActivationState(
      this.readLocalMetadataState(
        MOONLIGHT_RESTORE_QUARANTINE_KEY));
  }

  private moonlightRestoreTransferIsBlocked(): boolean {
    return moonlightRestoreTransferBlocked(
      this.readLocalMetadataState(
        MOONLIGHT_RESTORE_QUARANTINE_KEY));
  }

  private moonlightRestoreActivationAuthorized(
    lease: AccountSessionLease
  ): boolean {
    return accountSessionLeaseEquals(
      this.moonlightRestoreActivationLease, lease) &&
      this.isLeaseCurrent(lease) &&
      this.moonlightRestoredDataActivationState() === 'pending';
  }

  private moonlightRestoreRuntimeAdmissionAllowed(
    lease: AccountSessionLease
  ): boolean {
    return moonlightRestoreRuntimeAdmissionAllowed(
      this.readLocalMetadataState(
        MOONLIGHT_RESTORE_QUARANTINE_KEY),
      this.moonlightRestoreActivationAuthorized(lease));
  }

  moonlightSelectedCloudScopes(): MoonlightCloudSyncScope[] {
    return this.moonlightSyncSelection.selectedScopes();
  }

  moonlightCloudSelectionChangesAllowed(): boolean {
    const deletion: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    return moonlightCloudSelectionMutationAllowed(
      deletion.readable, deletion.checkpoint);
  }

  selectionSnapshot(
    lease: AccountSessionLease
  ): MoonlightDeletionSelectionSnapshot | null {
    if (!this.isLeaseCurrent(lease)) { return null; }
    return {
      physicalSelected:
        // Report durable participation separately from runtime availability.
        // The settings surface already shows registration health, while
        // destructive local cleanup must stop a selected table even if the
        // network/schema is temporarily unavailable.
        this.syncSelection.persistedSelectedBusinessTables()
          .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0,
      selectedScopes: this.moonlightSyncSelection.selectedScopes()
    };
  }

  cancelAllMoonlightSync(lease: AccountSessionLease): boolean {
    if (this.appContext === null || !this.isLeaseCurrent(lease)) {
      return false;
    }
    // Disabling the single physical Moonlight category must not recreate the
    // removed per-type preference model. Keep the canonical portable set in
    // Preferences so a future explicit re-enable always starts complete.
    const logical: MoonlightSelectionStoreResult =
      this.moonlightSyncSelection.replaceSelectedScopes(
        lease, moonlightForcedCloudSyncSelection(), false);
    if (!logical.ok) { return false; }
    if (!this.isLeaseCurrent(lease)) { return false; }
    if (!this.syncSelection.explicitlyDisableMoonlightCloudTable(
      this.appContext)) {
      return false;
    }
    if (!this.isLeaseCurrent(lease) ||
        !this.abortSelectionReenableBarrier(MOONLIGHT_CLOUD_TABLE)) {
      return false;
    }
    // Do not retire a cloud-wide deletion checkpoint on write-call truth
    // alone. Preferences, in-memory logical intent and the RDB barrier must
    // all read back as canonical/disabled for the same account lease. A false result is
    // restart-safe: local rows stay intact and the checkpoint retries later.
    const expectedScopes: MoonlightCloudSyncScope[] =
      moonlightForcedCloudSyncSelection();
    return this.isLeaseCurrent(lease) &&
      this.moonlightSyncSelection.selectedScopes().join(',') ===
        expectedScopes.join(',') &&
      this.syncSelection.persistedSelectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) < 0 &&
      this.selectionReenableBarrierPhase(MOONLIGHT_CLOUD_TABLE) === null;
  }

  async replaceMoonlightCloudScopes(
    _scopes: string[]
  ): Promise<MoonlightCloudScopeMutationResult> {
    const lease: AccountSessionLease | null = this.currentAccountLease();
    const previous: MoonlightCloudSyncScope[] =
      this.moonlightSyncSelection.selectedScopes();
    const next: MoonlightCloudSyncScope[] =
      moonlightForcedCloudSyncSelection();
    if (lease === null || !this.isLeaseCurrent(lease)) {
      return {
        ok: false, code: 'stale_lease', selected: previous,
        durableChanged: false, cloudFirstPending: false
      };
    }
    if (previous.join(',') === next.join(',')) {
      return {
        ok: true, code: 'unchanged', selected: previous,
        durableChanged: false,
        cloudFirstPending:
          this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE)
      };
    }
    if (!this.moonlightCloudSelectionChangesAllowed()) {
      return {
        ok: false, code: 'deletion_pending', selected: previous,
        durableChanged: false, cloudFirstPending: true
      };
    }
    const physicalSelected: boolean =
      this.syncSelection.selectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    const restoreActivation:
      MoonlightRestoreActivationState =
      this.moonlightRestoredDataActivationState();
    const added: boolean = moonlightCloudSyncSelectionExpands(
      previous, next, false);
    const requiresCloudFirst: boolean = physicalSelected &&
      restoreActivation === 'clear';
    // Turning a logical scope off is always a local consent reduction and
    // must remain possible while the optional table or network is unavailable.
    // Only scope expansion requires a live, registered physical table.
    if (physicalSelected && added && !this.moonlightCloudAvailable) {
      return {
        ok: false, code: 'registration_unavailable', selected: previous,
        durableChanged: false, cloudFirstPending: false
      };
    }
    if (physicalSelected && added && restoreActivation === 'blocked') {
      return {
        ok: false, code: 'registration_unavailable', selected: previous,
        durableChanged: false, cloudFirstPending: true
      };
    }
    const previousBarrier: CloudSelectionReenablePhase | null =
      this.selectionReenableBarrierPhase(MOONLIGHT_CLOUD_TABLE);
    if (requiresCloudFirst &&
        !this.beginSelectionReenableBarrier(MOONLIGHT_CLOUD_TABLE)) {
      return {
        ok: false, code: 'barrier_failed', selected: previous,
        durableChanged: false, cloudFirstPending: false
      };
    }
    const changed: MoonlightSelectionStoreResult =
      this.moonlightSyncSelection.replaceSelectedScopes(
        lease, next, false);
    if (!changed.ok) {
      if (changed.code === 'reconcile_pending') {
        // The account generation changed after at least one owner-scoped
        // surface committed. Preserve the pending cloud-first barrier and
        // report the durable truth; the next activation reloads Preferences
        // and reconciles the same owner's projection before upload admission.
        return {
          ok: false, code: 'reconcile_pending',
          selected: changed.selected,
          durableChanged: changed.durableChanged,
          cloudFirstPending: requiresCloudFirst
        };
      }
      if (requiresCloudFirst) {
        this.restoreSelectionReenableBarrier(
          MOONLIGHT_CLOUD_TABLE, previousBarrier);
      }
      return {
        ok: false, code: 'selection_failed', selected: changed.selected,
        durableChanged: changed.durableChanged,
        cloudFirstPending: false
      };
    }
    if (!physicalSelected) {
      return {
        ok: true, code: changed.code === 'unchanged' ?
          'unchanged' : 'ok', selected: changed.selected,
        durableChanged: changed.durableChanged,
        cloudFirstPending: false
      };
    }
    if (restoreActivation === 'pending') {
      return {
        ok: true, code: 'restore_activation_pending',
        selected: changed.selected,
        durableChanged: changed.durableChanged,
        cloudFirstPending: true
      };
    }
    // Both consent expansion and reduction cross a cloud-first barrier. A
    // reduction remains durably saveable offline, but an existing dirty row
    // from the removed scope must be reconciled before any later whole-table
    // native-first call can proceed.
    const pulled: CloudSyncOperationResult =
      await this.requestSelectionReenableCloudFirst(
        MOONLIGHT_CLOUD_TABLE);
    if (!pulled.ok) {
      // Keep both the durable user selection and pending_pull barrier. This is
      // fail-closed: local data remains available, while every Moonlight
      // native-first path stays blocked until a later cloud-first succeeds.
      return {
        ok: false, code: 'cloud_first_pending',
        selected: changed.selected,
        durableChanged: changed.durableChanged,
        cloudFirstPending: true
      };
    }
    return {
      ok: true, code: 'ok', selected: changed.selected,
      durableChanged: changed.durableChanged,
      cloudFirstPending: false
    };
  }

  /**
   * Explicitly activate portable-restored Moonlight rows. The optional table
   * first completes a current-account cloud-first pull while restored rows
   * remain local-only. Only after that barrier commits is the durable restore
   * marker removed and a native-first reconciliation queued. A crash before
   * marker removal leaves the rows quarantined; a crash afterwards is safe
   * because the user has already consented to their upload.
   */
  async activateMoonlightRestoredData():
    Promise<MoonlightRestoreActivationResult> {
    const state: MoonlightRestoreActivationState =
      this.moonlightRestoredDataActivationState();
    if (state === 'clear') {
      return {
        ok: false, code: 'not_pending', cloudFirstCompleted: false,
        uploadQueued: false
      };
    }
    if (state !== 'pending') {
      return {
        ok: false, code: 'metadata_blocked', cloudFirstCompleted: false,
        uploadQueued: false
      };
    }
    const lease: AccountSessionLease | null =
      this.currentAccountLease();
    if (lease === null || !this.isLeaseCurrent(lease)) {
      return {
        ok: false, code: 'stale_lease', cloudFirstCompleted: false,
        uploadQueued: false
      };
    }
    // P0-8: mergePortableBackup sets Moonlight runtime availability to false until
    // activation completes, so check persistedSelectedBusinessTables() to avoid deadlock.
    const physicalSelected: boolean =
      this.syncSelection.persistedSelectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    if (!physicalSelected) {
      return {
        ok: false, code: 'selection_required',
        cloudFirstCompleted: false, uploadQueued: false
      };
    }
    if (!this.cloudBootstrapCompleted || this.startupSyncPending) {
      return {
        ok: false, code: 'bootstrap_pending',
        cloudFirstCompleted: false, uploadQueued: false
      };
    }
    if (!this.beginSelectionReenableBarrier(
      MOONLIGHT_CLOUD_TABLE)) {
      return {
        ok: false, code: 'barrier_failed',
        cloudFirstCompleted: false, uploadQueued: false
      };
    }
    const captured: AccountSessionLease =
      cloneAccountSessionLease(lease);
    this.moonlightRestoreActivationLease =
      cloneAccountSessionLease(captured);
    let cloudFirstCompleted: boolean = false;
    try {
      // Establish the durable native-first barrier before optional table
      // registration can expose the physical table to the coordinator. The
      // generic retry helper is intentionally not used here: activation owns
      // this one cloud-first and must keep restored rows local-only throughout
      // its promotion phase.
      if (!this.moonlightCloudAvailable) {
        const candidateStore: relationalStore.RdbStore | null = this.store;
        if (candidateStore === null ||
            !await this.registerMoonlightDistributedTable(
              candidateStore, captured)) {
          return {
            ok: false, code: this.isLeaseCurrent(captured) ?
              'registration_unavailable' : 'stale_lease',
            cloudFirstCompleted: false, uploadQueued: false
          };
        }
      }
      if (!this.isLeaseCurrent(captured) ||
          !this.moonlightCloudAvailable ||
          !this.moonlightRestoreRuntimeAdmissionAllowed(captured)) {
        return {
          ok: false, code: this.isLeaseCurrent(captured) ?
            'registration_unavailable' : 'stale_lease',
          cloudFirstCompleted: false, uploadQueued: false
        };
      }
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, true);
      const pulled: CloudSyncOperationResult =
        await this.requestSelectionReenableCloudFirst(
          MOONLIGHT_CLOUD_TABLE);
      if (!pulled.ok || !this.isLeaseCurrent(captured)) {
        return {
          ok: false, code: this.isLeaseCurrent(captured) ?
            'cloud_first_failed' : 'stale_lease',
          cloudFirstCompleted: false, uploadQueued: false
        };
      }
      cloudFirstCompleted = true;
      if (this.moonlightRestoredDataActivationState() !== 'pending' ||
          !this.deleteLocalMetadata(
            MOONLIGHT_RESTORE_QUARANTINE_KEY) ||
          !cloudMetadataAbsentProven(
            this.readLocalMetadataState(
              MOONLIGHT_RESTORE_QUARANTINE_KEY))) {
        return {
          ok: false, code: 'marker_clear_failed',
          cloudFirstCompleted: true, uploadQueued: false
        };
      }
      if (!this.isLeaseCurrent(captured)) {
        return {
          ok: false, code: 'stale_lease',
          cloudFirstCompleted: true, uploadQueued: false
        };
      }
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, true);
      void CloudSyncCoordinator.getInstance()
        .requestAutomaticPush(MOONLIGHT_CLOUD_TABLE);
      this.notifyDataSnapshotChanged();
      return {
        ok: true, code: 'ok', cloudFirstCompleted: true,
        uploadQueued: true
      };
    } finally {
      if (accountSessionLeaseEquals(
        this.moonlightRestoreActivationLease, captured)) {
        this.moonlightRestoreActivationLease = null;
      }
      if (!cloudFirstCompleted || !this.isLeaseCurrent(captured) ||
          this.moonlightRestoreTransferIsBlocked()) {
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
      }
    }
  }

  private async registerMoonlightDistributedTable(
    candidateStore: relationalStore.RdbStore,
    lease: AccountSessionLease
  ): Promise<boolean> {
    if (!AppCloneContext.getInstance().cloudSyncAllowed()) {
      this.moonlightCloudAvailable = false;
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, false);
      return false;
    }
    if (!this.moonlightSchemaReceiptReady &&
        this.store === candidateStore && this.isLeaseCurrent(lease)) {
      this.moonlightSchemaReceiptReady =
        this.writeMoonlightSchemaReceipt();
    }
    if (!optionalCloudTableRegistrationAllowed(
      this.store === candidateStore,
      this.isLeaseCurrent(lease),
      this.cloudAvailable,
      this.moonlightSchemaReceiptReady,
      moonlightCloudSchemaProvisioned(),
      cloudTransferAllowed(this.cloudAccountBinding))) {
      if (this.store === candidateStore && this.isLeaseCurrent(lease)) {
        if (!moonlightCloudSchemaProvisioned()) {
          this.moonlightCloudRegistrationError =
            'Moonlight remote cloud schema deployment receipt unavailable';
        } else if (!this.moonlightSchemaReceiptReady &&
            this.moonlightStorageReady) {
          this.moonlightCloudRegistrationError =
            'Moonlight local schema receipt unavailable';
        }
        this.moonlightCloudAvailable = false;
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
      }
      return false;
    }
    const physicalSelected: boolean =
      this.syncSelection.persistedSelectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    if (physicalSelected &&
        this.selectionReenableBarrierPhase(
          MOONLIGHT_CLOUD_TABLE) === null &&
        !this.beginSelectionReenableBarrier(
          MOONLIGHT_CLOUD_TABLE)) {
      this.moonlightCloudAvailable = false;
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, false);
      this.moonlightCloudRegistrationError =
        'Moonlight cloud-first barrier persistence unavailable';
      hilog.warn(0x0001, 'CloudSync',
        'Moonlight 可选表已跳过：无法建立独立 cloud-first 屏障，旧八表继续可用');
      return false;
    }
    return this.cloudSyncExecutor.registerOptionalSuperset(candidateStore, {
      isCurrent: (): boolean => this.store === candidateStore && this.isLeaseCurrent(lease),
      accept: (): boolean => {
        if (this.store !== candidateStore || !this.isLeaseCurrent(lease) ||
            !this.cloudAvailable || !cloudTransferAllowed(this.cloudAccountBinding)) {
          return false;
        }
        this.moonlightCloudAvailable = true;
        this.moonlightCloudRegistrationError = '';
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, this.moonlightRestoreRuntimeAdmissionAllowed(lease));
        hilog.info(0x0001, 'CloudSync',
          'Moonlight 可选云表注册成功，旧版云表保持有效，恢复隔离=' +
          this.moonlightRestoreTransferIsBlocked().toString());
        return true;
      },
      optionalFailed: (code: number, message: string): void => {
        this.moonlightCloudAvailable = false;
        this.syncSelection.setRuntimeTableAvailable(MOONLIGHT_CLOUD_TABLE, false);
        this.moonlightCloudRegistrationError =
          'moonlight table registration: code=' + code.toString() + ' msg=' + message;
        // The deployed baseline is usable unless its compensating registration also fails.
        hilog.warn(0x0001, 'CloudSync', 'Moonlight 可选云表未就绪，已隔离且不影响旧版云同步');
      },
      baselineRecoveryFailed: (baselineError: Object): void => {
        if (this.store !== candidateStore || !this.isLeaseCurrent(lease)) {
          hilog.warn(0x0001, 'CloudSync', 'Moonlight 旧账号注册恢复迟到，忽略状态写回');
          return;
        }
        this.cloudAvailable = false;
        this.lastError = 'legacy table registration recovery: ' + safeError(baselineError);
        hilog.error(0x0001, 'CloudSync', 'Moonlight 可选表失败后的旧版云表恢复失败');
      }
    });
  }

  async retryMoonlightCloudRegistration(): Promise<boolean> {
    if (!AppCloneContext.getInstance().cloudSyncAllowed()) {
      this.moonlightCloudAvailable = false;
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, false);
      return false;
    }
    if (!cloudRuntimeRegistrationAdmissionAllowed(
      this.cloudRuntimeAdmissionReady,
      this.forwardCompatibleSchemaLocalOnly,
      this.localMutationAdmissionReady,
      CloudSyncCoordinator.getInstance()
        .isDurabilityDegradedLocalOnly())) {
      return false;
    }
    // Do not create a re-enable barrier, issue an AGC call or disturb the
    // deployed eight-table baseline before the production schema deployment
    // receipt is compiled into this build. Durable prerelease intent remains
    // stored and will be reconsidered after a future rollout revision.
    if (!moonlightCloudSchemaProvisioned()) {
      this.moonlightCloudAvailable = false;
      this.moonlightCloudRegistrationError =
        'Moonlight remote cloud schema deployment receipt unavailable';
      this.syncSelection.setRuntimeTableAvailable(
        MOONLIGHT_CLOUD_TABLE, false);
      return false;
    }
    if (this.moonlightCloudRegistrationRetryPromise !== null) {
      return await this.moonlightCloudRegistrationRetryPromise;
    }
    if (this.moonlightCloudAvailable) {
      if (this.moonlightRestoreTransferIsBlocked()) {
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
        return true;
      }
      const physicalSelected: boolean =
        this.syncSelection.persistedSelectedBusinessTables()
          .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
      if (physicalSelected && !this.startupSyncPending &&
          this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE)) {
        const retriedPull: CloudSyncOperationResult =
          await this.requestSelectionReenableCloudFirst(
            MOONLIGHT_CLOUD_TABLE);
        return retriedPull.ok;
      }
      return true;
    }
    const candidateStore: relationalStore.RdbStore | null = this.store;
    const candidateLease: AccountSessionLease | null =
      this.currentAccountLease();
    if (!this.isCloudAvailable() || candidateStore === null ||
        candidateLease === null) {
      return false;
    }
    const physicalSelected: boolean =
      this.syncSelection.persistedSelectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    const lateRegistration: boolean = physicalSelected &&
      !this.startupSyncPending;
    if (lateRegistration &&
        !this.beginSelectionReenableBarrier(MOONLIGHT_CLOUD_TABLE)) {
      return false;
    }
    const operation: Promise<boolean> = (async (): Promise<boolean> => {
      const registered: boolean =
        await this.registerMoonlightDistributedTable(
          candidateStore, candidateLease);
      if (!registered || !lateRegistration) { return registered; }
      const pulled: CloudSyncOperationResult =
        await this.requestSelectionReenableCloudFirst(
          MOONLIGHT_CLOUD_TABLE);
      return pulled.ok && this.isLeaseCurrent(candidateLease);
    })();
    this.moonlightCloudRegistrationRetryPromise = operation;
    try {
      const registered: boolean = await operation;
      if (registered) { this.notifyDataSnapshotChanged(); }
      return registered;
    } finally {
      if (this.moonlightCloudRegistrationRetryPromise === operation) {
        this.moonlightCloudRegistrationRetryPromise = null;
      }
    }
  }

  /**
   * Recover a transient platform registration failure without reopening the
   * account database. This only re-registers the same fenced physical store;
   * callers still run the normal coordinator-owned cloud-first bootstrap
   * before any upload is released.
   */
  async retryCloudRegistration(): Promise<boolean> {
    if (!AppCloneContext.getInstance().cloudSyncAllowed()) {
      return false;
    }
    if (!cloudRuntimeRegistrationAdmissionAllowed(
      this.cloudRuntimeAdmissionReady,
      this.forwardCompatibleSchemaLocalOnly,
      this.localMutationAdmissionReady,
      CloudSyncCoordinator.getInstance()
        .isDurabilityDegradedLocalOnly())) {
      hilog.warn(0x0001, 'CloudSync',
        'setDistributedTables 重试跳过：本地兼容/恢复门禁尚未解除');
      return false;
    }
    if (this.isCloudAvailable()) {
      if (!this.cloudNetworkStrategyResetApplied) {
        await this.resetCloudNetworkStrategy();
      }
      if (moonlightCloudSchemaProvisioned() &&
          !this.moonlightCloudAvailable &&
          this.syncSelection.persistedSelectedBusinessTables()
            .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0) {
        // The legacy baseline is already healthy. Retry the optional table,
        // but never report the eight-table cloud contract as failed merely
        // because Moonlight remains unavailable.
        await this.retryMoonlightCloudRegistration();
      }
      return true;
    }
    if (this.cloudRegistrationRetryPromise !== null) {
      return await this.cloudRegistrationRetryPromise;
    }
    const retryStore: relationalStore.RdbStore | null = this.store;
    const retryLease: AccountSessionLease | null = this.currentAccountLease();
    const nowMs: number = Date.now();
    if (!cloudRegistrationRetryAllowed(
      this.initialized,
      retryStore !== null,
      retryLease !== null,
      this.cloudAccountBinding,
      this.cloudAvailable,
      false,
      nowMs,
      this.lastCloudRegistrationRetryAtMs)) {
      return false;
    }
    if (retryStore === null || retryLease === null) { return false; }
    this.lastCloudRegistrationRetryAtMs = nowMs;
    const operation: Promise<boolean> = (async (): Promise<boolean> => {
      try {
        await this.cloudSyncExecutor.registerBaseline(retryStore);
        if (this.store !== retryStore ||
          !this.isLeaseCurrent(retryLease) ||
          !cloudTransferAllowed(this.cloudAccountBinding)) {
          hilog.warn(0x0001, 'CloudSync',
            'setDistributedTables 重试完成但账号作用域已变化，忽略迟到结果');
          return false;
        }
        this.cloudAvailable = true;
        this.cloudServiceGuidanceNeeded = false;
        this.lastError = '';
        await this.resetCloudNetworkStrategy();
        if (this.cloudChangeObserver === null) {
          this.subscribeCloudChanges();
        }
        if (moonlightCloudSchemaProvisioned() &&
            this.syncSelection.persistedSelectedBusinessTables()
          .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0) {
          const lateMoonlightRegistration: boolean =
            !this.startupSyncPending;
          if (!lateMoonlightRegistration ||
              this.beginSelectionReenableBarrier(
                MOONLIGHT_CLOUD_TABLE)) {
            const moonlightRegistered: boolean =
              await this.registerMoonlightDistributedTable(
                retryStore, retryLease);
            if (moonlightRegistered && lateMoonlightRegistration) {
              const moonlightPull: CloudSyncOperationResult =
                await this.requestSelectionReenableCloudFirst(
                  MOONLIGHT_CLOUD_TABLE);
              if (!moonlightPull.ok) {
                hilog.warn(0x0001, 'CloudSync',
                  '旧版云表已恢复；Moonlight 晚注册后的 cloud-first 未完成，' +
                  '仅 Moonlight 上传保持暂停');
              }
            }
          } else {
            hilog.warn(0x0001, 'CloudSync',
              '旧版云表已恢复；Moonlight 晚注册门禁无法落盘，已跳过可选表');
          }
        }
        // The optional registration path re-asserts the legacy eight-table
        // baseline after a superset failure. If that recovery also failed,
        // registerMoonlightDistributedTable() has deliberately revoked
        // cloudAvailable; never report this retry as successful merely
        // because the first core registration call completed.
        if (!cloudRegistrationRetrySucceeded(
          this.store === retryStore,
          this.isLeaseCurrent(retryLease),
          this.isCloudAvailable())) {
          return false;
        }
        this.notifyDataSnapshotChanged();
        hilog.info(0x0001, 'CloudSync',
          'setDistributedTables 重试成功 — 当前账号端云连接已恢复');
        return true;
      } catch (error) {
        if (this.store !== retryStore ||
            !this.isLeaseCurrent(retryLease)) {
          hilog.warn(0x0001, 'CloudSync',
            'setDistributedTables 旧账号重试迟到，忽略状态写回');
          return false;
        }
        const be: BusinessError = error as BusinessError;
        const code: number = be && typeof be.code === 'number' ? be.code : 0;
        const message: string = be && typeof be.message === 'string'
          ? be.message : safeError(error);
        this.cloudAvailable = false;
        this.moonlightCloudAvailable = false;
        this.syncSelection.setRuntimeTableAvailable(
          MOONLIGHT_CLOUD_TABLE, false);
        this.cloudServiceGuidanceNeeded =
          cloudServiceGuidanceRequiredForMessage(message);
        this.lastError = 'setDistributedTables retry: code=' +
          code.toString() + ' msg=' + message;
        hilog.warn(0x0001, 'CloudSync', this.lastError);
        this.notifyDataSnapshotChanged();
        return false;
      }
    })();
    this.cloudRegistrationRetryPromise = operation;
    try {
      return await operation;
    } finally {
      if (this.cloudRegistrationRetryPromise === operation) {
        this.cloudRegistrationRetryPromise = null;
      }
    }
  }

  /** Show the Huawei Cloud Space guidance after registration or explicit sync reports an unavailable service. */
  requiresCloudServiceGuidance(): boolean {
    return this.cloudServiceGuidanceNeeded;
  }

  private errorRequiresCloudServiceGuidance(error: BusinessError): boolean {
    return cloudServiceGuidanceRequiredForMessage(error.message);
  }

  private localExtensionId(table: string, recordId: string): string {
    return ExtensionRepo.recordId(table, recordId);
  }

  private setLastMutation(result: DataMutationResult): boolean {
    this.lastMutationResult = result;
    recordDiagnosticEvent('data.local_store', 'local_store_mutation',
      result.ok ? 'succeeded' : 'failed', 0, 0,
      diagnosticLocalMutationCode(result.code), 0,
      result.localCommitted ? 1 : 0);
    return result.ok;
  }

  private setLastSshKeyMutation(result: DataMutationResult,
    eventCode: 'ssh_key_store' | 'ssh_key_delete'): boolean {
    const ok: boolean = this.setLastMutation(result);
    recordDiagnosticEvent('security.ssh_key', eventCode,
      result.ok ? 'succeeded' : 'failed', 0, 0,
      diagnosticLocalMutationCode(result.code));
    return ok;
  }

  private nextMutationRevision(): number {
    const now: number = Date.now();
    this.lastMutationRevision = now > this.lastMutationRevision ? now : this.lastMutationRevision + 1;
    return this.lastMutationRevision;
  }

  private sensitiveWriteAllowed(recordId: string): boolean {
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (!this.cryptoLifecycle.sensitiveWriteAllowed(crypto)) {
      return this.setLastMutation(DataMutationResult.failure(
        recordId, 'crypto_lifecycle_blocked',
        '加密数据生命周期尚未就绪，请先解锁或完成恢复'));
    }
    if (!sensitiveWriteRequiresUnlock(crypto.isSetupComplete(), crypto.isReady())) { return true; }
    return this.setLastMutation(DataMutationResult.failure(recordId, 'unlock_required',
      '加密数据已锁定，请先解锁后再保存'));
  }

  readSharedSshStoreCryptoGate(lease: AccountSessionLease): SshStoreCryptoOrigin | null | undefined {
    if (this.appContext === null || !this.isLeaseCurrent(lease)) { return undefined; }
    return readSshStoreCryptoSharedGate(this.appContext, lease.ownerScopeId);
  }

  private sshStoreContractToken(lease: AccountSessionLease, verifyInstalledKey: boolean): string {
    const status: CloudMetadataReadResult = this.readCryptoParamState('crypto_status', lease);
    const verifier: CloudMetadataReadResult = this.readCryptoParamState('crypto_verifier', lease);
    const salt: CloudMetadataReadResult = this.readCryptoParamState('crypto_salt', lease);
    if (status.state === 'error' || verifier.state === 'error' || salt.state === 'error') { return ''; }
    const value: string = verifier.value;
    if ((status.value === 'active' || status.value === '') && value !== '' && salt.value !== '') {
      const crypto: DataCrypto = DataCrypto.getInstance();
      if (verifyInstalledKey && crypto.isReady() && !crypto.keyInstalledForVerifier(value)) { return ''; }
      return sshStoreCryptoSourceHash(value);
    }
    return (status.value === '' || status.value === 'disabled') && value === '' && salt.value === ''
      ? SSH_STORE_PLAIN_CONTRACT : '';
  }

  /** Resolve the contract for the requested store using the current physical lease and DEK. */
  sshStoreCryptoAccess(lease: AccountSessionLease, target: SshStoreContractTarget = 'both'): SshStoreCryptoAccess {
    if (this.appContext === null || this.readSharedSshStoreCryptoGate(lease) !== null ||
      this.readSshStoreCryptoTransition(lease) !== null) { return 'denied'; }
    const token: string = this.sshStoreContractToken(lease, true);
    if (token === '' || (token === SSH_STORE_PLAIN_CONTRACT && DataCrypto.getInstance().isReady())) { return 'denied'; }
    let effective: SshStoreEffectiveContracts | null | undefined =
      readSshStoreEffectiveContracts(this.appContext, lease.ownerScopeId);
    if (effective === undefined) { return 'denied'; }
    const pending: CloudMetadataReadResult = this.readLocalMetadataState(this.sshStoreContractPublicationKey(lease));
    if (pending.state === 'error') { return 'denied'; }
    if (pending.value !== '' && (effective !== null || this.sshLegacyStoreIsAuthoritative(lease))) {
      const publication: SshStoreContractPublication | undefined =
        parseSshStoreContractPublication(pending.value, lease.ownerScopeId);
      if (publication === undefined) { return 'denied'; }
      if (publication.storeIdentity === lease.storeIdentity && publication.contract === token &&
        (effective?.id !== publication.id || sshStoreContractWriteUncertain(lease.ownerScopeId)) &&
        publishSshStoreEffectiveContract(this.appContext, publication, publication.previousId, publication.target ?? 'both')) {
        effective = readSshStoreEffectiveContracts(this.appContext, lease.ownerScopeId);
      }
    }
    if (effective === undefined || sshStoreContractWriteUncertain(lease.ownerScopeId)) { return 'denied'; }
    const ownerAccess: SshStoreCryptoAccess = this.sshLegacyStoreIsAuthoritative(lease) ? 'allowed' : 'legacy';
    const commands: SshStoreCryptoAccess = this.sshEffectiveStoreAccess(effective?.commands ?? null, token, ownerAccess);
    const logs: SshStoreCryptoAccess = this.sshEffectiveStoreAccess(effective?.logs ?? null, token, ownerAccess);
    if (target === 'commands') { return commands; }
    if (target === 'logs') { return logs; }
    if (commands === 'denied' || logs === 'denied') { return 'denied'; }
    return commands === 'allowed' && logs === 'allowed' ? 'allowed' : 'legacy';
  }

  private sshEffectiveStoreAccess(effective: SshStoreEffectiveContract | null, token: string,
    ownerAccess: SshStoreCryptoAccess): SshStoreCryptoAccess {
    if (effective === null) { return ownerAccess; }
    return effective.contract === token ? 'allowed' : 'denied';
  }

  private sshLegacyStoreIsAuthoritative(lease: AccountSessionLease): boolean {
    return lease.storeIdentity === ACCOUNT_CLOUD_STORE_IDENTITY || lease.ownerScopeId === DEVICE_LOCAL_OWNER_SCOPE_ID;
  }

  sshStoreCryptoRecoveryPolicy(lease: AccountSessionLease, operationId: string): SshStoreCryptoRecovery {
    if (this.appContext === null || !this.isLeaseCurrent(lease)) { return 'blocked'; }
    const effective: SshStoreEffectiveContracts | null | undefined =
      readSshStoreEffectiveContracts(this.appContext, lease.ownerScopeId);
    if (effective === undefined) { return 'blocked'; }
    if (this.sshLegacyStoreIsAuthoritative(lease) ||
      (effective !== null && effective.commands !== null && effective.logs !== null)) { return 'normal'; }
    // An original partial publication can resume, but an unrelated one cannot authorize this stage.
    return effective === null || effective.id === operationId ? 'historical' : 'blocked';
  }

  private sshStoreContractPublicationKey(lease: AccountSessionLease): string {
    return 'ssh_store_crypto_publication_v1:' + lease.ownerScopeId;
  }

  private localSshStoreContractPublication(lease: AccountSessionLease, contract: string,
    reset: boolean): SshStoreContractPublication | null {
    if (this.appContext === null || !this.isLeaseCurrent(lease)) { return null; }
    const effective: SshStoreEffectiveContracts | null | undefined =
      readSshStoreEffectiveContracts(this.appContext, lease.ownerScopeId);
    const token: string = this.sshStoreContractToken(lease, false);
    if (effective === undefined || token === '') { return null; }
    const canChange = (prior: SshStoreEffectiveContract | null): boolean => prior === null
      ? this.sshLegacyStoreIsAuthoritative(lease)
      : prior.contract === token || (reset && prior.storeIdentity === lease.storeIdentity);
    const commands: boolean = canChange(effective?.commands ?? null);
    const logs: boolean = canChange(effective?.logs ?? null);
    if (!commands && !logs) { return null; }
    return {
      id: util.generateRandomUUID(), owner: lease.ownerScopeId, storeIdentity: lease.storeIdentity,
      contract: contract, previousId: effective?.id ?? '', target: commands && logs ? 'both' : commands ? 'commands' : 'logs'
    };
  }

  private saveLocalSshStoreContractPublication(lease: AccountSessionLease,
    publication: SshStoreContractPublication | null): boolean {
    // A local-only configure/reset cannot leave an earlier publication eligible under the new parameters.
    return this.writeLocalMetadata(this.sshStoreContractPublicationKey(lease),
      publication === null ? '' : JSON.stringify(publication));
  }

  /** undefined is an uncertain read. null is a settled, empty receipt slot. */
  readSshStoreCryptoTransition(lease: AccountSessionLease): SshStoreCryptoReceipt | null | undefined {
    if (!this.isLeaseCurrent(lease)) { return undefined; }
    const result: CloudMetadataReadResult = this.readLocalMetadataState(sshStoreCryptoReceiptKey(lease.ownerScopeId));
    if (result.state === 'error') { return undefined; }
    if (result.value === '') { return null; }
    const receipt: SshStoreCryptoReceipt | null = parseSshStoreCryptoReceipt(result.value, lease.ownerScopeId);
    // An archive copied with local metadata can contain the original store's receipt.
    return receipt === null ? undefined : receipt.storeIdentity === lease.storeIdentity ? receipt : null;
  }

  saveSshStoreCryptoPreparation(lease: AccountSessionLease, receipt: SshStoreCryptoReceipt): boolean {
    const current: SshStoreCryptoReceipt | null | undefined = this.readSshStoreCryptoTransition(lease);
    const raw: string = JSON.stringify(receipt);
    if (this.appContext === null ||
      parseSshStoreCryptoReceipt(raw, lease.ownerScopeId, lease.storeIdentity) === null) { return false; }
    if (receipt.phase === 'staging') {
      if (current !== null || !acquireSshStoreCryptoSharedGate(this.appContext, receipt)) {
        this.refreshSshCryptoRecoveryFence(lease);
        return false;
      }
      setSshStoreRecoveryPending(true, lease.ownerScopeId);
    } else if (receipt.phase !== 'prepared' || current === null || current === undefined ||
      current.phase !== 'staging' || !sameSshStoreCryptoOrigin(current, receipt) || current.mode !== receipt.mode ||
      !sameSshStoreCryptoOrigin(this.readSharedSshStoreCryptoGate(lease), receipt)) {
      return false;
    }
    const key: string = sshStoreCryptoReceiptKey(lease.ownerScopeId);
    return this.writeLocalMetadata(key, raw) && this.localMetadataValueMatches(key, raw);
  }

  finishSshStoreCryptoTransition(lease: AccountSessionLease, id: string,
    settlement: SshStoreCryptoSettlement = 'publish'): boolean {
    const current: SshStoreCryptoReceipt | null | undefined = this.readSshStoreCryptoTransition(lease);
    if (current === null || current === undefined || current.id !== id || current.phase !== 'committed' ||
      !sameSshStoreCryptoOrigin(this.readSharedSshStoreCryptoGate(lease), current) || this.appContext === null) {
      return false;
    }
    const effective: SshStoreEffectiveContracts | null | undefined =
      readSshStoreEffectiveContracts(this.appContext, current.owner);
    if (effective === undefined) { return false; }
    const historical: boolean = !this.sshLegacyStoreIsAuthoritative(lease) &&
      (effective === null || effective.commands === null || effective.logs === null);
    const skipPublication: boolean = settlement === 'leave_shared_unchanged';
    if (historical && effective !== null && effective.id !== current.id) { return false; }
    const commandsOnly: boolean = settlement === 'proved_commands_only' ||
      (historical && effective?.commands?.id === current.id && effective.logs === null);
    if (historical && (settlement === 'publish' ||
      (settlement === 'proved_historical' && current.rows === 0) ||
      (settlement === 'proved_commands_only' && current.rows !== 1) ||
      (settlement === 'leave_shared_unchanged' && current.rows !== 0))) { return false; }
    if (!historical && (skipPublication || settlement === 'proved_commands_only')) { return false; }
    if (!skipPublication && !publishSshStoreEffectiveContract(this.appContext, {
      id: current.id, owner: current.owner, storeIdentity: current.storeIdentity,
      contract: current.mode === 'disable' ? SSH_STORE_PLAIN_CONTRACT : sshStoreCryptoSourceHash(current.targetVerifier)
    }, effective?.id ?? '', commandsOnly ? 'commands' : 'both')) { return false; }
    const key: string = sshStoreCryptoReceiptKey(lease.ownerScopeId);
    const raw: string = JSON.stringify(sshStoreCryptoReceiptPhase(current, 'finalized'));
    return this.writeLocalMetadata(key, raw) && this.localMetadataValueMatches(key, raw);
  }

  clearSshStoreCryptoTransition(lease: AccountSessionLease, origin: SshStoreCryptoOrigin): boolean {
    if (this.appContext === null || origin.owner !== lease.ownerScopeId ||
      origin.storeIdentity !== lease.storeIdentity) { return false; }
    const gate: SshStoreCryptoOrigin | null | undefined = this.readSharedSshStoreCryptoGate(lease);
    const current: SshStoreCryptoReceipt | null | undefined = this.readSshStoreCryptoTransition(lease);
    if (gate === null && current === null) { return true; }
    if (!sameSshStoreCryptoOrigin(gate, origin) || current === undefined ||
      (current !== null && (!sameSshStoreCryptoOrigin(current, origin) || current.phase === 'committed'))) { return false; }
    const key: string = sshStoreCryptoReceiptKey(lease.ownerScopeId);
    if (current !== null && (!this.writeLocalMetadata(key, '') || !this.localMetadataValueMatches(key, ''))) {
      return false;
    }
    // The device-wide gate is the last thing removed. Only the original store may clear an orphan.
    const released: boolean = releaseSshStoreCryptoSharedGate(this.appContext, origin);
    this.refreshSshCryptoRecoveryFence(lease);
    return released;
  }

  private externalCryptoContractWriteAllowed(lease: AccountSessionLease | null): boolean {
    return lease !== null && this.isLeaseCurrent(lease) &&
      this.readSharedSshStoreCryptoGate(lease) === null && this.readSshStoreCryptoTransition(lease) === null;
  }

  private refreshSshCryptoRecoveryFence(lease: AccountSessionLease | null): void {
    if (lease === null || !this.isLeaseCurrent(lease)) { return; }
    const gate: SshStoreCryptoOrigin | null | undefined = this.readSharedSshStoreCryptoGate(lease);
    const current: SshStoreCryptoReceipt | null | undefined = this.readSshStoreCryptoTransition(lease);
    setSshStoreRecoveryPending(gate !== null || current !== null, lease.ownerScopeId);
  }

  private preparedSshStoreCryptoTransition(lease: AccountSessionLease | null, id: string,
    mode: SshStoreCryptoMode): SshStoreCryptoReceipt | null {
    if (lease === null || id === '') { return null; }
    const receipt: SshStoreCryptoReceipt | null | undefined = this.readSshStoreCryptoTransition(lease);
    return receipt?.phase === 'prepared' && receipt.id === id && receipt.mode === mode &&
      sameSshStoreCryptoOrigin(this.readSharedSshStoreCryptoGate(lease), receipt) ? receipt : null;
  }

  private commitSshStoreCryptoTransition(receipt: SshStoreCryptoReceipt, targetVerifier: string = ''): boolean {
    const lease: AccountSessionLease | null = this.currentAccountLease();
    if (lease === null || receipt.storeIdentity !== lease.storeIdentity ||
      !sameSshStoreCryptoOrigin(this.readSharedSshStoreCryptoGate(lease), receipt) ||
      (receipt.mode === 'rekey' && targetVerifier === '')) { return false; }
    return this.writeLocalMetadata(sshStoreCryptoReceiptKey(receipt.owner),
      JSON.stringify(sshStoreCryptoReceiptPhase(receipt, 'committed', targetVerifier)));
  }

  readLocalMetadataState(
    key: string
  ): CloudMetadataReadResult {
    return this.readLocalMetadataStateFromStore(this.store, key);
  }

  private readLocalMetadataStateFromStore(store: relationalStore.RdbStore | null,
    key: string): CloudMetadataReadResult {
    if (key === '') {
      return { state: 'error', value: '' };
    }
    const injected:
      CloudStoreMetadataQueryPort | null =
      this.wiringPorts !== null &&
      this.wiringPorts.metadataQuery !==
        undefined
        ? this.wiringPorts.metadataQuery
        : null;
    if (injected !== null) {
      return readCloudMetadataState(
        (): string | null =>
          injected.queryValue(key));
    }
    if (store === null) {
      return { state: 'error', value: '' };
    }
    return readCloudMetadataState(
      (): string | null => {
        let rows:
          relationalStore.ResultSet | null = null;
        try {
          const predicates =
            new relationalStore.RdbPredicates(
              LOCAL_METADATA_TABLE);
          predicates.equalTo('key', key);
          rows = store.querySync(predicates);
          if (!rows.goToFirstRow()) {
            return null;
          }
          return rows.getString(
            rows.getColumnIndex('value'));
        } finally {
          if (rows !== null) {
            rows.close();
          }
        }
      });
  }

  private readLocalMetadata(key: string): string {
    const result: CloudMetadataReadResult =
      this.readLocalMetadataState(key);
    return result.state === 'present'
      ? result.value : '';
  }

  private readLocalMetadataStrict(key: string): string {
    const result: CloudMetadataReadResult =
      this.readLocalMetadataState(key);
    if (!cloudMetadataBoundaryReadable(result)) {
      throw new Error(
        'metadata query failed key=' + key);
    }
    return result.state === 'present'
      ? result.value : '';
  }

  private localMetadataValueMatches(
    key: string,
    expected: string
  ): boolean {
    const result: CloudMetadataReadResult =
      this.readLocalMetadataState(key);
    return result.state === 'present' &&
      result.value === expected;
  }

  private verifyStoreIdentity(): boolean {
    if (!this.store || this.currentLease === null) {
      throw new Error('store identity verification unavailable');
    }
    const expectedOwner: string = this.currentLease.ownerScopeId;
    const expectedStore: string = this.currentLease.storeIdentity;
    const expectedPlatformIdentity: string =
      this.currentScopeToken.platformIdentityFingerprint;
    const canonicalAccountStore: boolean =
      this.currentScopeToken.kind === 'huawei_account' &&
      expectedStore === ACCOUNT_CLOUD_STORE_IDENTITY;
    const ownerMetadata: CloudMetadataReadResult =
      this.readLocalMetadataState(STORE_OWNER_SCOPE_KEY);
    const storeMetadata: CloudMetadataReadResult =
      this.readLocalMetadataState(STORE_IDENTITY_KEY);
    const platformMetadata: CloudMetadataReadResult =
      this.readLocalMetadataState(STORE_PLATFORM_IDENTITY_KEY);
    if (!cloudMetadataBoundaryReadable(ownerMetadata) ||
      !cloudMetadataBoundaryReadable(storeMetadata) ||
      !cloudMetadataBoundaryReadable(platformMetadata)) {
      if (canonicalAccountStore) {
        // The canonical filename can be reused by another Huawei account on
        // the same OS user. Unknown ownership must fall back to that account's
        // deterministic hashed store instead of exposing foreign rows.
        throw new Error('canonical store owner metadata unreadable');
      }
      hilog.warn(0x0001, 'CloudSync',
        '本地作用域身份元数据暂不可读；按物理库名继续本地模式');
      return false;
    }
    const storedOwner: string = ownerMetadata.state === 'present'
      ? ownerMetadata.value : '';
    const storedStore: string = storeMetadata.state === 'present'
      ? storeMetadata.value : '';
    const storedPlatformIdentity: string =
      platformMetadata.state === 'present'
        ? platformMetadata.value : '';
    // 平台分布式身份仅在“可独立证明”时参与校验 (指纹为 64 位十六进制)。
    // account-kit 绑定没有平台指纹，但仍由 Account Kit 的 owner/store/
    // generation 钉住并允许云同步；平台指纹为空时跳过该附加校验。
    const platformIdentityCheckable: boolean =
      expectedPlatformIdentity.length === 64;
    if ((storedOwner !== '' && storedOwner !== expectedOwner) ||
      (storedStore !== '' && storedStore !== expectedStore)) {
      throw new Error('physical database owner identity mismatch');
    }
    if (this.currentScopeToken.kind === 'huawei_account' &&
      platformIdentityCheckable && storedPlatformIdentity !== '' &&
      storedPlatformIdentity !== expectedPlatformIdentity) {
      if (canonicalAccountStore) {
        throw new Error('canonical store platform identity mismatch');
      }
      hilog.warn(0x0001, 'CloudSync',
        '本地作用域平台云身份已变化；保留本地数据并暂停云绑定');
      return false;
    }
    this.store.beginTransaction();
    try {
      if (!this.writeLocalMetadata(STORE_OWNER_SCOPE_KEY, expectedOwner) ||
        !this.writeLocalMetadata(STORE_IDENTITY_KEY, expectedStore) ||
        !this.writeLocalMetadata(STORE_SCHEMA_REVISION_KEY,
          this.store.version.toString()) ||
        (this.currentScopeToken.kind === 'huawei_account' &&
          platformIdentityCheckable &&
          !this.writeLocalMetadata(
            STORE_PLATFORM_IDENTITY_KEY,
            expectedPlatformIdentity))) {
        throw new Error('store identity metadata write failed');
      }
      this.commitTrackedTransaction();
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      if (canonicalAccountStore) {
        throw new Error(
          'store identity verification failed: ' + safeError(err));
      }
      hilog.warn(0x0001, 'CloudSync',
        '本地作用域身份元数据暂未写入；本地数据域继续可用 err=' +
        safeError(err));
      return false;
    }
  }

  private writeLocalMetadata(key: string, value: string): boolean {
    if (!this.store || key === '') { return false; }
    try {
      const bucket: relationalStore.ValuesBucket = { key, value, updatedat: Date.now() };
      return rdbInsertSucceeded(this.store.insertSync(LOCAL_METADATA_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
    } catch (err) {
      hilog.error(0x0001, 'CloudSync',
        '本地元数据写入异常 key=' + key + ' err=' + safeError(err));
      return false;
    }
  }

  private deleteLocalMetadata(key: string): boolean {
    if (!this.store || key === '') { return false; }
    try {
      const predicates = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
      predicates.equalTo('key', key);
      this.store.deleteSync(predicates);
      return true;
    } catch (_e) { return false; }
  }

  /**
   * cryptoparams is an existing three-column cloud contract. Account identity
   * is therefore encoded into its primary key instead of relying on an
   * unavailable userid column. The logical key remains stable for old clients,
   * while every read in this build requires the scoped primary key as well.
   */
  private cryptoParamId(key: string): string {
    return cryptoParamCloudRecordId(
      this.currentOwnerScopeId(), key);
  }

  private cryptoParamBucket(
    key: string, value: string
  ): relationalStore.ValuesBucket {
    const id: string = this.cryptoParamId(key);
    if (id === '') { throw new Error('crypto parameter identity unavailable'); }
    return { id, key: key.trim(), value };
  }

  /**
   * Re-key legacy rows only after the physical store owner has been verified.
   * Conflicting or foreign scoped rows block the store instead of guessing
   * which account owns portable encryption material.
   */
  private migrateCryptoParamIdentity(): number {
    if (!this.store) { throw new Error('crypto parameter store unavailable'); }
    const rows: relationalStore.ResultSet = this.store.querySync(
      new relationalStore.RdbPredicates('cryptoparams'));
    const ids: string[] = [];
    const keys: string[] = [];
    const values: string[] = [];
    const byId: Map<string, number> = new Map<string, number>();
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const idIdx: number = rows.getColumnIndex('id');
      const keyIdx: number = rows.getColumnIndex('key');
      const valIdx: number = rows.getColumnIndex('value');
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const id: string = idIdx >= 0 ? rows.getString(idIdx) : '';
        const key: string = keyIdx >= 0 ? rows.getString(keyIdx) : '';
        const value: string = valIdx >= 0 ? rows.getString(valIdx) : '';
        const idx: number = ids.length;
        ids.push(id);
        keys.push(key);
        values.push(value);
        if (id !== '') { byId.set(id, idx); }
      }
    } finally {
      rows.close();
    }
    let changed: number = 0;
    this.store.beginTransaction();
    try {
      for (let i = 0; i < ids.length; i++) {
        const expectedId: string = this.cryptoParamId(keys[i]);
        const previousScopedId: string =
          legacyScopedCryptoParamRecordId(
            this.currentOwnerScopeId(), keys[i]);
        if (expectedId === '' || ids[i] === '') {
          throw new Error('malformed cryptoparams identity');
        }
        if (ids[i] === expectedId) { continue; }
        const isV2HexId: boolean = /^[0-9a-f]{32}$/.test(ids[i]);
        if ((ids[i].indexOf('crypto-param|') === 0 &&
          ids[i] !== previousScopedId) ||
          (isV2HexId && ids[i] !== expectedId)) {
          throw new Error('foreign cryptoparams owner identity');
        }
        const existingIndex: number | undefined = byId.get(expectedId);
        const found: boolean = existingIndex !== undefined;
        const existingValue: string = existingIndex !== undefined
          ? values[existingIndex] : '';
        const existingKey: string = existingIndex !== undefined
          ? keys[existingIndex] : '';
        if (found &&
          (existingKey !== keys[i] || existingValue !== values[i])) {
          throw new Error('conflicting legacy cryptoparams row: ' + keys[i]);
        }
        if (!found) {
          if (!rdbInsertSucceeded(this.store.insertSync(
            'cryptoparams',
            this.cryptoParamBucket(keys[i], values[i]),
            relationalStore.ConflictResolution.ON_CONFLICT_ABORT))) {
            throw new Error('legacy cryptoparams re-key failed: ' + keys[i]);
          }
          byId.set(expectedId, i);
        }
        const oldPredicates =
          new relationalStore.RdbPredicates('cryptoparams');
        oldPredicates.equalTo('id', ids[i]);
        if (!rdbSingleRowAffected(
          this.store.deleteSync(oldPredicates))) {
          throw new Error('legacy cryptoparams cleanup failed: ' + ids[i]);
        }
        byId.delete(ids[i]);
        changed++;
      }
      if (changed > 0 &&
        !this.recordTableMutation(
          'cryptoparams', 'scope_identity_migrate')) {
        throw new Error('cryptoparams identity journal failed');
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      throw new Error(
        'cryptoparams account migration failed: ' + safeError(err));
    }
    return changed;
  }

  private readRustDeskRelayControlPlaneProfile(relayId: string) {
    const key: string = rustDeskControlPlaneProfileMetadataKey(relayId);
    return normalizeRustDeskControlPlaneProfile(key === '' ? undefined : this.readLocalMetadata(key));
  }

  private writeRustDeskRelayControlPlaneProfile(relay: RustDeskRelayConfig): boolean {
    const key: string = rustDeskControlPlaneProfileMetadataKey(relay.id);
    return key !== '' && this.writeLocalMetadata(key,
      normalizeRustDeskControlPlaneProfile(relay.controlPlaneProfile));
  }

  private deleteRustDeskRelayControlPlaneProfile(relayId: string): boolean {
    const key: string = rustDeskControlPlaneProfileMetadataKey(relayId);
    return key === '' || this.deleteLocalMetadata(key);
  }

  private clearRustDeskRelayControlPlaneProfiles(): boolean {
    if (!this.store) { return false; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE));
      const keys: string[] = [];
      const keyColumn: number = rows.getColumnIndex('key');
      while (rows.goToNextRow()) {
        if (keyColumn < 0) { continue; }
        const key: string = rows.getString(keyColumn);
        if (key.indexOf(RUSTDESK_CONTROL_PLANE_PROFILE_METADATA_PREFIX) === 0) { keys.push(key); }
      }
      rows.close();
      rows = null;
      for (let i = 0; i < keys.length; i++) {
        const predicates = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        predicates.equalTo('key', keys[i]);
        this.store.deleteSync(predicates);
      }
      return true;
    } catch (_e) {
      return false;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private compatibilityMutationPreferenceKey(): string {
    if (this.currentLease === null) { return ''; }
    return compatibilityMutationPreferenceKey(
      this.currentLease.ownerScopeId,
      this.currentLease.storeIdentity);
  }

  private compatibilityMutationMetadataKey(table: string): string {
    return table === '' ? '' :
      COMPATIBILITY_MUTATION_METADATA_PREFIX + table;
  }

  private compatibilityMetadataMutationRevisions():
    Record<string, number> {
    const result: Record<string, number> = {};
    if (!this.store) { return result; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(
        new relationalStore.RdbPredicates(
          LOCAL_METADATA_TABLE));
      while (rows.goToNextRow()) {
        const key: string =
          rows.getString(rows.getColumnIndex('key'));
        if (key.indexOf(
          COMPATIBILITY_MUTATION_METADATA_PREFIX) !== 0) {
          continue;
        }
        const table: string = key.substring(
          COMPATIBILITY_MUTATION_METADATA_PREFIX.length);
        const revision: number = Number(
          rows.getString(rows.getColumnIndex('value')));
        if (table !== '' && Number.isFinite(revision) &&
            revision > 0) {
          result[table] = Math.floor(revision);
          if (revision > this.lastMutationRevision) {
            this.lastMutationRevision = Math.floor(revision);
          }
        }
      }
      return result;
    } catch (error) {
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
      hilog.warn(0x0001, 'CloudSync',
        '兼容同步元数据不可读；本地保存继续，云传输暂停 err=' +
        safeError(error));
      return result;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
  }

  private loadCompatibilityMutationRevisions(): void {
    if (this.compatibilityMutationRevisionsLoaded) { return; }
    this.compatibilityMutationRevisionsLoaded = true;
    this.compatibilityMutationRevisions = {};
    const key: string = this.compatibilityMutationPreferenceKey();
    if (this.appContext === null || key === '') { return; }
    try {
      const prefs = preferences.getPreferencesSync(
        this.appContext,
        { name: COMPATIBILITY_MUTATION_PREFERENCES_NAME });
      const stored: Object = prefs.getSync(key, '') as Object;
      if (typeof stored !== 'string' || (stored as string) === '') { return; }
      const parsed: Record<string, Object> =
        JSON.parse(stored as string) as Record<string, Object>;
      const tables: string[] = Object.keys(parsed);
      const result: Record<string, number> = {};
      for (let i = 0; i < tables.length; i++) {
        const table: string = tables[i];
        const value: Object = parsed[table];
        if (table !== '' && typeof value === 'number' &&
          Number.isFinite(value as number) && (value as number) > 0) {
          const revision: number = Math.floor(value as number);
          result[table] = revision;
          if (revision > this.lastMutationRevision) {
            this.lastMutationRevision = revision;
          }
        }
      }
      this.compatibilityMutationRevisions = result;
    } catch (err) {
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
      hilog.warn(0x0001, 'CloudSync',
        '兼容同步标记读取失败；本地数据仍可保存，云传输暂停 err=' +
        safeError(err));
    }
  }

  private persistCompatibilityMutationRevisions(): boolean {
    const key: string = this.compatibilityMutationPreferenceKey();
    if (this.appContext === null || key === '') { return false; }
    try {
      const prefs = preferences.getPreferencesSync(
        this.appContext,
        { name: COMPATIBILITY_MUTATION_PREFERENCES_NAME });
      if (Object.keys(this.compatibilityMutationRevisions).length === 0) {
        prefs.deleteSync(key);
      } else {
        prefs.putSync(key,
          JSON.stringify(this.compatibilityMutationRevisions));
      }
      prefs.flushSync();
      return true;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        '兼容同步标记持久化失败；保留内存待上传状态 err=' + safeError(err));
      return false;
    }
  }

  private rememberCompatibilityMutation(
    table: string, revision: number
  ): void {
    this.loadCompatibilityMutationRevisions();
    if (table === '' || revision <= 0) { return; }
    if (revision > (this.compatibilityMutationRevisions[table] || 0)) {
      this.compatibilityMutationRevisions[table] = revision;
    }
    // Best effort by design. Losing sync metadata must never lose the user's
    // already valid business-row write; the in-memory marker still retries in
    // this process and a manual upload remains available after restart.
    if (!this.persistCompatibilityMutationRevisions()) {
      // Business rows are already committed. Never let a later foreground
      // retry interpret the missing durable dirty proof as permission to pull.
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
    }
  }

  private stageCompatibilityMutation(
    table: string, revision: number
  ): void {
    if (table === '' || revision <= 0) { return; }
    if (revision >
      (this.stagedCompatibilityMutationRevisions[table] || 0)) {
      this.stagedCompatibilityMutationRevisions[table] = revision;
    }
  }

  private confirmStagedCompatibilityMutations(): void {
    const staged: Record<string, number> =
      this.stagedCompatibilityMutationRevisions;
    this.stagedCompatibilityMutationRevisions = {};
    const tables: string[] = Object.keys(staged);
    for (let i = 0; i < tables.length; i++) {
      this.rememberCompatibilityMutation(
        tables[i], staged[tables[i]]);
    }
  }

  private discardStagedCompatibilityMutations(): void {
    this.stagedCompatibilityMutationRevisions = {};
  }

  /** Commit the business rows before publishing any out-of-RDB sync intent. */
  private commitTrackedTransaction(activeStore: relationalStore.RdbStore | null = this.store): void {
    if (activeStore === null) { throw new Error('transaction store unavailable'); }
    activeStore.commit();
    this.confirmStagedCompatibilityMutations();
  }

  private suspendCloudAfterStorageFailure(reason: string): void {
    this.cloudRuntimeAdmissionReady = false;
    this.cloudAvailable = false;
    hilog.error(0x0001, 'CloudSync', reason);
  }

  private rollbackTrackedTransaction(activeStore: relationalStore.RdbStore | null = this.store,
    activeLease: AccountSessionLease | null = this.currentLease): void {
    try {
      if (activeStore !== null) { activeStore.rollBack(); }
    } catch (_rollbackError) {
      // Callers select the outcome and preserve any operation-specific
      // receipt. Never propagate the platform error text from a data transaction.
      hilog.error(0x0001, 'CloudSync', 'E_RDB_ROLLBACK_FAILED');
      throw new Error('E_RDB_ROLLBACK_FAILED');
    } finally {
      if (activeStore === this.store && accountSessionLeaseEquals(activeLease, this.currentLease)) {
        this.discardStagedCompatibilityMutations();
      }
    }
  }

  private acknowledgeCompatibilityMutation(
    table: string, coveredRevision: number
  ): boolean {
    this.loadCompatibilityMutationRevisions();
    const next: Record<string, number> =
      mutationRevisionsAfterAcknowledgement(
        this.compatibilityMutationRevisions,
        table, coveredRevision);
    const changed: boolean =
      Object.keys(next).length !==
        Object.keys(this.compatibilityMutationRevisions).length;
    this.compatibilityMutationRevisions = next;
    if (!changed) { return true; }
    const persisted: boolean =
      this.persistCompatibilityMutationRevisions();
    if (!persisted) {
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
    }
    return persisted;
  }

  private acknowledgeCompatibilityMetadataMutation(
    table: string, coveredRevision: number
  ): boolean {
    const key: string = this.compatibilityMutationMetadataKey(table);
    if (key === '') { return false; }
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(key);
    if (metadata.state === 'absent') { return true; }
    if (metadata.state !== 'present') { return false; }
    const revision: number = Number(metadata.value);
    if (!Number.isFinite(revision) || revision <= 0) {
      return false;
    }
    return revision > coveredRevision ||
      this.deleteLocalMetadata(key);
  }

  private recordLocalMutation(table: string, recordId: string, operation: string,
    requireRestoreTransaction: (() => void) | null = null): boolean {
    if (!this.store || table === '' || recordId === '') { return false; }
    const revision: number = this.nextMutationRevision();
    try {
      const now: number = Date.now();
      const bucket: relationalStore.ValuesBucket = {
        id: this.localExtensionId(table, recordId),
        tablename: table,
        recordid: recordId,
        operation,
        revision,
        createdat: now,
        updatedat: now
      };
      const journalRecorded: boolean = rdbInsertSucceeded(this.store.insertSync(
        LOCAL_MUTATION_JOURNAL_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
      if (localMutationCommitAllowed(journalRecorded, false)) {
        return true;
      }
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        'RDB同步日志不可用，降级为兼容标记 table=' + table +
        ' err=' + safeError(err));
    }
    requireRestoreTransaction?.();
    const metadataKey: string =
      this.compatibilityMutationMetadataKey(table);
    const metadataRecorded: boolean = metadataKey !== '' &&
      this.writeLocalMetadata(metadataKey, revision.toString());
    requireRestoreTransaction?.();
    if (localMutationCommitAllowed(false, metadataRecorded)) {
      return true;
    }
    // Preferences cannot prove intent atomically with the business rows. If
    // both same-RDB marker paths fail, abort the caller's transaction so a
    // restart can never cloud-first overwrite an untracked local commit.
    this.cloudRuntimeAdmissionReady = false;
    this.cloudAvailable = false;
    return false;
  }

  /** A bulk transition still needs a durable table-level upload intention. */
  private recordTableMutation(table: string, operation: string,
    requireRestoreTransaction: (() => void) | null = null): boolean {
    return this.recordLocalMutation(table, TABLE_MUTATION_RECORD_ID, operation, requireRestoreTransaction);
  }

  /** Durable restart recovery input for CloudSyncCoordinator. */
  pendingMutationTableRevisions(): Record<string, number> {
    this.loadCompatibilityMutationRevisions();
    let result: Record<string, number> =
      mergeMutationRevisionMaps(
        this.compatibilityMetadataMutationRevisions(),
        this.compatibilityMutationRevisions);
    if (!this.store) { return result; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      rows = this.store.querySync(new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE));
      const tableIdx: number = rows.getColumnIndex('tablename');
      const revIdx: number = rows.getColumnIndex('revision');
      while (rows.goToNextRow()) {
        const table: string = tableIdx >= 0 ? rows.getString(tableIdx) : '';
        const revision: number = revIdx >= 0 ? rows.getLong(revIdx) : 0;
        if (table !== '' && revision > (result[table] || 0)) {
          result[table] = revision;
        }
        if (revision > this.lastMutationRevision) {
          this.lastMutationRevision = revision;
        }
      }
    } catch (err) {
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
      hilog.warn(0x0001, 'CloudSync',
        'RDB同步日志读取失败；保留兼容标记并暂停云传输 tableCount=' +
        Object.keys(result).length.toString() + ' err=' + safeError(err));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  private exportDeviceLocalRows(table: string, columns: string[],
    store: relationalStore.RdbStore | null = this.store,
    owner: string = this.currentOwnerScopeId()): Array<Record<string, string>> {
    const result: Array<Record<string, string>> = [];
    if (store === null) {
      throw new Error('local state export store unavailable');
    }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(table);
      // P2-8: Owner-scoped local tables (vnclocalrecords, moonlightlocalrecords)
      // must filter to the active account and skip soft-deleted rows.
      if (columns.indexOf('userid') >= 0) {
        predicates.equalTo('userid', owner);
      }
      rows = store.querySync(predicates);
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) { continue; }
        const row: Record<string, string> = {};
        for (let i = 0; i < columns.length; i++) {
          const index: number = rows.getColumnIndex(columns[i]);
          if (index >= 0) { row[columns[i]] = rows.getString(index); }
        }
        result.push(row);
      }
      result.sort((left: Record<string, string>, right: Record<string, string>): number =>
        (left['id'] || left['key'] || '').localeCompare(right['id'] || right['key'] || ''));
    } catch (err) {
      throw new Error(
        'local state export failed table=' + table +
        ' — ' + safeError(err));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  private exportLocalMetadataRows(): Array<Record<string, string>> {
    return this.exportDeviceLocalRows(LOCAL_METADATA_TABLE, LOCAL_METADATA_COLUMNS);
  }

  private exportMutationJournalRows(): Array<Record<string, string>> {
    return this.exportDeviceLocalRows(LOCAL_MUTATION_JOURNAL_TABLE, LOCAL_MUTATION_JOURNAL_COLUMNS);
  }

  private deviceLocalRowsValid(rows: Array<Record<string, string>>, columns: string[], idColumn: string): boolean {
    const ids: Set<string> = new Set<string>();
    for (let i = 0; i < rows.length; i++) {
      const row: Record<string, string> = rows[i];
      const id: string = row[idColumn] || '';
      if (id === '' || ids.has(id)) { return false; }
      const keys: string[] = Object.keys(row);
      for (let k = 0; k < keys.length; k++) {
        if (columns.indexOf(keys[k]) < 0 || typeof row[keys[k]] !== 'string') { return false; }
      }
      ids.add(id);
    }
    return true;
  }

  private readLocalExtensionSummaryForRestore(): string[][] | null {
    if (!this.store) { return null; }
    let current: relationalStore.ResultSet | null = null;
    try {
      current = this.store.querySync(
        new relationalStore.RdbPredicates('localextensions'), ['id', 'tablename', 'recordid']);
      const currentRows: string[][] = [];
      const idIdx: number = current.getColumnIndex('id');
      const tableIdx: number = current.getColumnIndex('tablename');
      const recIdx: number = current.getColumnIndex('recordid');
      while (current.goToNextRow()) {
        currentRows.push([
          idIdx >= 0 ? current.getString(idIdx) : '',
          tableIdx >= 0 ? current.getString(tableIdx) : '',
          recIdx >= 0 ? current.getString(recIdx) : ''
        ]);
      }
      return currentRows;
    } catch (_e) {
      return null;
    } finally {
      if (current !== null) { try { current.close(); } catch (_ignored) {} }
    }
  }

  /** P1-1 / I-02: Synchronous pure-write restore helper for use inside an open transaction. */
  private restoreDeviceLocalRowsSync(table: string, columns: string[],
    rows: Array<Record<string, string>>,
    preReadExtensionSummary: string[][] | null = null): boolean {
    if (!this.store) { return false; }
    if (table === 'localextensions') {
      return this.restoreLocalExtensionRowsKeepingDeviceHosts(
        columns, rows, preReadExtensionSummary);
    }
    try {
      if (this.store.deleteSync(new relationalStore.RdbPredicates(table)) < 0) {
        return false;
      }
      for (let i = 0; i < rows.length; i++) {
        const bucket: relationalStore.ValuesBucket = {};
        const keys: string[] = Object.keys(rows[i]);
        for (let k = 0; k < keys.length; k++) {
          if (columns.indexOf(keys[k]) < 0) { return false; }
          bucket[keys[k]] = rows[i][keys[k]];
        }
        if (!rdbInsertSucceeded(this.store.insertSync(table, bucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) { return false; }
      }
      return true;
    } catch (_e) { return false; }
  }

  /**
   * Like restoreDeviceLocalRowsSync, but the device-only dynamic LAN/SSH hosts (and
   * their Restricted Admin secrets) stay as they are: rollback and backup
   * snapshots never contain them, and replaying one used to delete every such host.
   */
  private restoreLocalExtensionRowsKeepingDeviceHosts(columns: string[],
    rows: Array<Record<string, string>>,
    preReadRows: string[][] | null = null): boolean {
    if (!this.store) { return false; }
    try {
      const currentRows: string[][] | null = preReadRows !== null
        ? preReadRows : this.readLocalExtensionSummaryForRestore();
      if (currentRows === null) { return false; }
      const dynamicHostIds: Set<string> = new Set<string>();
      for (let i = 0; i < currentRows.length; i++) {
        if (currentRows[i][1] === DYNAMIC_LAN_HOST_EXTENSION_TABLE) {
          dynamicHostIds.add(currentRows[i][2]);
        }
      }
      const kept: Set<string> = new Set<string>();
      for (let i = 0; i < currentRows.length; i++) {
        if (lanLocalExtensionSurvivesRestore(currentRows[i][1], currentRows[i][2], dynamicHostIds)) {
          kept.add(currentRows[i][0]);
          continue;
        }
        const predicates = new relationalStore.RdbPredicates('localextensions');
        predicates.equalTo('id', currentRows[i][0]);
        if (this.store.deleteSync(predicates) < 0) { return false; }
      }
      for (let i = 0; i < rows.length; i++) {
        if (kept.has(rows[i]['id'] || '') ||
          lanLocalExtensionSurvivesRestore(rows[i]['tablename'] || '', rows[i]['recordid'] || '', dynamicHostIds)) {
          continue;
        }
        const bucket: relationalStore.ValuesBucket = {};
        const keys: string[] = Object.keys(rows[i]);
        for (let k = 0; k < keys.length; k++) {
          if (columns.indexOf(keys[k]) < 0) { return false; }
          bucket[keys[k]] = rows[i][keys[k]];
        }
        if (!rdbInsertSucceeded(this.store.insertSync('localextensions', bucket,
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) { return false; }
      }
      return true;
    } catch (_e) { return false; }
  }

  private mutationJournalRevisionsFromRows(
    rows: Array<Record<string, string>>
  ): Record<string, number> {
    const result: Record<string, number> = {};
    for (let i = 0; i < rows.length; i++) {
      const table: string = rows[i]['tablename'] || '';
      const revision: number = Number(rows[i]['revision'] || '0');
      if (table !== '' && Number.isFinite(revision) &&
        revision > (result[table] || 0)) {
        result[table] = Math.floor(revision);
      }
    }
    return result;
  }

  private acknowledgeMutationJournalSnapshot(
    tables: string[],
    beforeRows: Array<Record<string, string>>,
    beforeRevisions: Record<string, number> = {}
  ): boolean {
    const covered: Record<string, number> = mergeMutationRevisionMaps(
      this.mutationJournalRevisionsFromRows(beforeRows),
      beforeRevisions);
    for (let i = 0; i < tables.length; i++) {
      const revision: number = covered[tables[i]] || 0;
      if (revision > 0 &&
        !this.acknowledgeMutationJournal(
          tables[i], revision)) {
        return false;
      }
    }
    return true;
  }

  /** Remove only entries known to be covered by a terminal successful upload. */
  acknowledgeMutationJournal(table: string, coveredRevision: number): boolean {
    if (!this.store || table === '' || coveredRevision <= 0) { return false; }
    try {
      const candidates: string[] = [];
      const predicates = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
      predicates.equalTo('tablename', table);
      const rows = this.store.querySync(predicates);
      try {
        const revIdx: number = rows.getColumnIndex('revision');
        const idIdx: number = rows.getColumnIndex('id');
        while (rows.goToNextRow()) {
          const revision: number = revIdx >= 0 ? rows.getLong(revIdx) : 0;
          if (revision <= coveredRevision && idIdx >= 0) { candidates.push(rows.getString(idIdx)); }
        }
      } finally {
        rows.close();
      }
      if (candidates.length === 0) {
        return this.acknowledgeCompatibilityMetadataMutation(
          table, coveredRevision) &&
          this.acknowledgeCompatibilityMutation(
            table, coveredRevision);
      }
      this.store.beginTransaction();
      for (let i = 0; i < candidates.length; i++) {
        const one = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
        one.equalTo('id', candidates[i]);
        this.store.deleteSync(one);
      }
      this.commitTrackedTransaction();
      return this.acknowledgeCompatibilityMetadataMutation(
        table, coveredRevision) &&
        this.acknowledgeCompatibilityMutation(
          table, coveredRevision);
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      // A terminal native transfer does not prove that every newer local
      // journal row was readable. Keep both dirty channels and stop further
      // cloud I/O until the journal can be read again; local CRUD remains
      // independent and continues through the Preferences fallback.
      this.cloudRuntimeAdmissionReady = false;
      this.cloudAvailable = false;
      hilog.warn(0x0001, 'CloudSync',
        '同步日志确认失败；保留RDB与兼容标记并暂停云传输 table=' +
        table + ' err=' + safeError(err));
      return false;
    }
  }

  /** An explicit cloud-first download intentionally discards local dirty intent. */
  discardMutationJournalForTables(tables: string[]): boolean {
    if (!this.store) { return false; }
    const distinctTables: string[] = [];
    for (let i = 0; i < tables.length; i++) {
      if (tables[i] !== '' && distinctTables.indexOf(tables[i]) < 0) { distinctTables.push(tables[i]); }
    }
    if (distinctTables.length === 0) { return true; }
    let transactionStarted: boolean = false;
    let transactionCommitted: boolean = false;
    try {
      this.store.beginTransaction();
      transactionStarted = true;
      for (let i = 0; i < distinctTables.length; i++) {
        const predicates = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
        predicates.equalTo('tablename', distinctTables[i]);
        if (this.store.deleteSync(predicates) < 0) {
          throw new Error('journal clear failed');
        }
      }
      this.commitTrackedTransaction();
      transactionCommitted = true;
      for (let i = 0; i < distinctTables.length; i++) {
        if (!this.acknowledgeCompatibilityMetadataMutation(
          distinctTables[i], 9007199254740991) ||
            !this.acknowledgeCompatibilityMutation(
              distinctTables[i], 9007199254740991)) {
          this.cloudRuntimeAdmissionReady = false;
          this.cloudAvailable = false;
        }
      }
      return true;
    } catch (_error) {
      if (transactionStarted && !transactionCommitted) {
        try {
          this.rollbackTrackedTransaction();
        } catch (_rollbackError) {
          this.suspendCloudAfterStorageFailure('E_JOURNAL_DISCARD_ROLLBACK_FAILED');
          return false;
        }
      }
      // Failed RDB cleanup does not authorize clearing compatibility intent.
      this.suspendCloudAfterStorageFailure('E_JOURNAL_DISCARD_FAILED');
      return false;
    }
  }

  private clearMutationJournal(): boolean {
    if (!this.store) { return false; }
    try {
      this.store.deleteSync(new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE));
      return true;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        '同步日志整体清理失败；恢复流程继续保留业务数据 err=' +
        safeError(err));
      return true;
    }
  }

  /**
   * Whether uploads of `table` are blocked by a forgotten-password reset. An
   * unreadable marker counts as blocked for the tables a reset can block.
   */
  cryptoResetUploadBlocked(table: string): boolean {
    if (cryptoResetUploadBlockTables(VNC_CLOUD_TABLE).indexOf(table) < 0) { return false; }
    const marker: CloudMetadataReadResult =
      this.readLocalMetadataState(CRYPTO_RESET_UPLOAD_BLOCK_PREFIX + table);
    return marker.state !== 'absent';
  }

  /** Tables whose uploads a reset currently blocks (for the sync sheet). */
  cryptoResetUploadBlockedTables(): string[] {
    return cryptoResetUploadBlockTables(VNC_CLOUD_TABLE).filter(
      (table: string): boolean => this.cryptoResetUploadBlocked(table));
  }

  /**
   * Explicit "make this device authoritative" after a reset. Later uploads
   * may replace the cloud copy (and other devices' data) with this device's.
   */
  releaseCryptoResetUploadBlock(): boolean {
    if (!this.store) { return false; }
    const tables: string[] = cryptoResetUploadBlockTables(VNC_CLOUD_TABLE);
    // All markers go together: a half-released set would let a sensitive
    // table upload while its cryptoparams stays paused.
    try {
      this.store.beginTransaction();
      for (let i = 0; i < tables.length; i++) {
        const predicates = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        predicates.equalTo('key', CRYPTO_RESET_UPLOAD_BLOCK_PREFIX + tables[i]);
        this.store.deleteSync(predicates);
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_rollbackError) {}
      hilog.error(0x0001, 'CloudSync',
        '[resetCryptoV3] upload block release failed: ' + safeError(err));
      return false;
    }
    hilog.warn(0x0001, 'CloudSync', '[resetCryptoV3] upload block released by the user');
    return true;
  }

  hasRestoredNotUploaded(): boolean {
    const pending: string[] | null =
      this.restoredTablesAwaitingDecision();
    // Any unreadable/malformed boundary, global legacy marker, or orphan
    // per-table marker keeps automatic sync closed. Only a proven empty set
    // may reopen transfer.
    return pending === null || pending.length > 0;
  }

  restoredTablesAwaitingDecision():
    string[] | null {
    return pendingRestoreResolutionTables(
      TABLES,
      (key: string):
        CloudMetadataReadResult =>
        this.readLocalMetadataState(key),
      CORE_CLOUD_TABLES);
  }

  requiresRestoreDirectionDecision(): boolean {
    return CloudSyncCoordinator.getInstance()
      .requiresRestoreDirectionDecision();
  }

  clearRestoredNotUploaded(): boolean {
    if (!this.deleteLocalMetadata(RESTORED_NOT_UPLOADED_KEY)) {
      return false;
    }
    for (let i = 0; i < TABLES.length; i++) {
      if (!this.deleteLocalMetadata(
        RESTORED_NOT_UPLOADED_TABLE_PREFIX + TABLES[i])) {
        return false;
      }
    }
    return true;
  }

  private cloudBucket(table: string, source: relationalStore.ValuesBucket): relationalStore.ValuesBucket {
    const result: relationalStore.ValuesBucket = {};
    const columns: string[] = cloudTableColumns(table);
    for (let i = 0; i < columns.length; i++) {
      const column: string = columns[i];
      if (source[column] !== undefined) { result[column] = source[column]; }
    }
    return result;
  }

  /** Most recent local persistence result, intentionally never contains secret material. */
  getLastMutationResult(): DataMutationResult {
    const result = new DataMutationResult();
    result.ok = this.lastMutationResult.ok;
    result.code = this.lastMutationResult.code;
    result.recordId = this.lastMutationResult.recordId;
    result.message = this.lastMutationResult.message;
    result.stage = this.lastMutationResult.stage;
    result.localCommitted = this.lastMutationResult.localCommitted;
    return result;
  }

  private rdpRestrictedAdminSecretBinding(host: RemoteHost): string {
    const authIdentityMode: number =
      rdpHostSessionNumber(host.id, RDP_HS_AUTH_IDENTITY, 'rdpAuthIdentityMode', 1);
    return rdpRestrictedAdminSecretBindingForHost(host, authIdentityMode);
  }

  private rdpRestrictedAdminSecretOwnedByCurrentScope(recordId: string): boolean {
    if (!this.store || recordId === '') { return false; }
    const ownerPredicates = new relationalStore.RdbPredicates('remotehosts');
    ownerPredicates.equalTo('id', recordId);
    this.addCurrentOwnerPredicate(ownerPredicates);
    const ownerRows: relationalStore.ResultSet = this.store.querySync(ownerPredicates);
    let remoteHostOwned: boolean = false;
    try {
      const dfIdx: number = ownerRows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (ownerRows.goToNextRow()) {
        if (!this.rowIsCloudDeleted(ownerRows, dfIdx)) {
          remoteHostOwned = true;
          break;
        }
      }
    } finally {
      ownerRows.close();
    }
    const dynamicOwner: Record<string, string> = remoteHostOwned ? {} :
      this.loadLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, recordId);
    return lanRestrictedAdminSecretOwnedByScope(
      remoteHostOwned, dynamicOwner['ownerid'] || '', this.currentOwnerScopeId());
  }

  /** Stores a user-provided NTLM hash on this device only. */
  saveRdpRestrictedAdminHash(host: RemoteHost, rawHash: string): boolean {
    if (!this.store || !this.localMutationAllowed()) { return false; }
    const mode: RdpAuthMode = normalizeRdpAuthMode(host.rdpAuthMode);
    const source: RdpRestrictedAdminSecretSource = normalizeRdpRestrictedAdminSecretSource(
      host.rdpRestrictedAdminSecretSource);
    const hash: string = normalizeRdpNtlmHash(rawHash);
    if (host.id === '' || host.protocol !== 'rdp' || mode !== 'restricted_admin' ||
      source !== 'ntlm_hash' || hash === '') {
      return false;
    }
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (!crypto.isReady()) { return false; }
    try {
      return this.saveLocalExtension(RDP_RESTRICTED_ADMIN_SECRET_TABLE, host.id, {
        'hash': crypto.encryptScoped(
          this.currentOwnerScopeId(), RDP_RESTRICTED_ADMIN_SECRET_TABLE,
          host.id, 'hash', hash, this.readVncResetEpoch()),
        'binding': crypto.encryptScoped(
          this.currentOwnerScopeId(), RDP_RESTRICTED_ADMIN_SECRET_TABLE,
          host.id, 'binding',
          this.rdpRestrictedAdminSecretBinding(host),
          this.readVncResetEpoch())
      });
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] save RDP restricted admin secret failed: ' + safeError(err));
      return false;
    }
  }

  clearRdpRestrictedAdminHash(hostId: string): boolean {
    return this.deleteLocalExtension(RDP_RESTRICTED_ADMIN_SECRET_TABLE, hostId);
  }

  /** Loads a locally encrypted NTLM hash and rejects stale, plaintext, or locked secrets. */
  loadRdpRestrictedAdminHash(host: RemoteHost): RdpRestrictedAdminSecretResult {
    const result = new RdpRestrictedAdminSecretResult();
    const mode: RdpAuthMode = normalizeRdpAuthMode(host.rdpAuthMode);
    const source: RdpRestrictedAdminSecretSource = normalizeRdpRestrictedAdminSecretSource(
      host.rdpRestrictedAdminSecretSource);
    if (host.protocol !== 'rdp' || mode !== 'restricted_admin') {
      result.status = 'not_applicable';
      return result;
    }
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (!crypto.isReady()) {
      result.status = 'crypto_locked';
      return result;
    }
    const values: Record<string, string> = this.loadLocalExtension(RDP_RESTRICTED_ADMIN_SECRET_TABLE, host.id);
    const encryptedHash: string = values['hash'] || '';
    const encryptedBinding: string = values['binding'] || '';
    if (encryptedHash === '' || encryptedBinding === '') {
      // Fail closed without mutating the database on a read path (P2-10).
      result.status = 'invalid';
      return result;
    }
    if (!crypto.isEncrypted(encryptedHash) || !crypto.isEncrypted(encryptedBinding)) {
      result.status = 'invalid';
      return result;
    }
    try {
      const binding: string = crypto.decryptScopedOrLegacy(
        this.currentOwnerScopeId(), RDP_RESTRICTED_ADMIN_SECRET_TABLE,
        host.id, 'binding', encryptedBinding,
        this.readVncResetEpoch());
      const hash: string = normalizeRdpNtlmHash(
        crypto.decryptScopedOrLegacy(
          this.currentOwnerScopeId(), RDP_RESTRICTED_ADMIN_SECRET_TABLE,
          host.id, 'hash', encryptedHash,
          this.readVncResetEpoch()));
      if (binding !== this.rdpRestrictedAdminSecretBinding(host)) {
        result.status = 'binding_mismatch';
        return result;
      }
      if (hash === '') {
        result.status = 'invalid';
        return result;
      }
      result.status = 'ready';
      result.hash = hash;
      return result;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] load RDP restricted admin secret failed: ' + safeError(err));
      result.status = 'invalid';
      return result;
    }
  }

  // ---------------------------------------------------------------------------
  // SSH over RustDesk local store (T-4)
  //
  // Two device-local physical tables in the account's own database; the behaviour (drafts, master-password
  // states, projection write-whitelist) is RustDeskTunnelTableStore, this block is its SQL and its gate. Nothing
  // here writes a sync journal entry: the tables are not distributed, not backed up, not exported. Every statement
  // carries the owner id. The password and passphrase columns are encryptScoped under the master password.
  // ---------------------------------------------------------------------------

  rustDeskTunnelStorageAvailable(): boolean {
    return this.store !== null && this.initialized && this.rustDeskTunnelStorageReady &&
      !this.forwardCompatibleSchemaLocalOnly;
  }

  /** The master-password state that decides whether saved tunnel SSH passwords may be read or written. */
  rustDeskTunnelSecretAccessState(): RustDeskTunnelSecretAccess {
    return rustDeskTunnelSecretAccess(this.rustDeskTunnelCryptoFacts());
  }

  private rustDeskTunnelCryptoFacts(): RustDeskTunnelCryptoFacts {
    const crypto: DataCrypto = DataCrypto.getInstance();
    return {
      contractInConflict: this.cryptoContractInConflict(),
      phase: this.cryptoLifecycle.phase(),
      configured: crypto.isSetupComplete(),
      unlocked: crypto.isReady(),
      exclusiveOperation: this.cryptoLifecycle.hasExclusiveOperation()
    };
  }

  private rustDeskTunnelWriteRefusal(): string {
    if (!this.rustDeskTunnelStorageAvailable() || this.currentLease === null) { return 'RustDesk SSH 数据暂时不可用'; }
    if (!this.mutationGateOpen || this.localRestoreActive || this.localRestorePending) {
      return '本机数据正在处理，请稍后再试';
    }
    return '';
  }

  private rustDeskTunnelTableStore(): RustDeskTunnelTableStore {
    if (this.rustDeskTunnelTables === null) {
      const crypto: DataCrypto = DataCrypto.getInstance();
      this.rustDeskTunnelTables = new RustDeskTunnelTableStore(
        new CloudStoreRustDeskTunnelPort({
          store: (): relationalStore.RdbStore | null => this.rustDeskTunnelStorageAvailable() ? this.store : null,
          begin: (): void => {
            if (!this.store) { throw new Error('RustDesk tunnel store unavailable'); }
            this.store.beginTransaction();
          },
          commit: (): void => { this.commitTrackedTransaction(); },
          rollback: (): void => { this.rollbackTrackedTransaction(); }
        }),
        {
          encrypt: (ownerId: string, hostId: string, field: RustDeskTunnelSecretField, plaintext: string): string =>
            crypto.encryptScoped(ownerId, RUSTDESK_TUNNEL_SECRETS_TABLE, hostId, field, plaintext,
              this.readVncResetEpoch()),
          decrypt: (ownerId: string, hostId: string, field: RustDeskTunnelSecretField, ciphertext: string): string =>
            crypto.decryptScopedOrLegacy(ownerId, RUSTDESK_TUNNEL_SECRETS_TABLE, hostId, field, ciphertext,
              this.readVncResetEpoch()),
          isEncrypted: (text: string): boolean => crypto.isEncrypted(text)
        },
        {
          ownerId: (): string => this.currentOwnerScopeId(),
          writeRefusal: (): string => this.rustDeskTunnelWriteRefusal(),
          facts: (): RustDeskTunnelCryptoFacts => this.rustDeskTunnelCryptoFacts()
        });
    }
    return this.rustDeskTunnelTables;
  }

  private rustDeskTunnelMutation(recordId: string, result: RustDeskTunnelStoreResult): DataMutationResult {
    if (result.ok) { return DataMutationResult.success(recordId); }
    let code: DataMutationCode = 'local_write_failed';
    if (result.code === 'not_ready') { code = 'not_ready'; }
    else if (result.code === 'invalid') { code = 'invalid_data'; }
    else if (result.code === 'not_found') { code = 'not_found'; }
    else if (result.code === 'unlock_required') { code = 'unlock_required'; }
    else if (result.code === 'blocked') { code = 'crypto_lifecycle_blocked'; }
    return DataMutationResult.failure(recordId, code, result.message);
  }

  loadRustDeskTunnelHosts(includeDrafts: boolean): RustDeskTunnelHostRecord[] {
    return this.rustDeskTunnelStorageAvailable() ? this.rustDeskTunnelTableStore().hosts(includeDrafts) : [];
  }

  /** Host record ids that have a saved SSH secret row. Nothing is decrypted to know this. */
  rustDeskTunnelSavedPasswordHostIds(): string[] {
    return this.rustDeskTunnelStorageAvailable() ? this.rustDeskTunnelTableStore().savedSecretHostIds() : [];
  }

  addRustDeskTunnelHost(record: RustDeskTunnelHostRecord): DataMutationResult {
    return this.rustDeskTunnelMutation(record.id, this.rustDeskTunnelTableStore().add(record));
  }

  promoteRustDeskTunnelHost(id: string, nowMs: number): DataMutationResult {
    return this.rustDeskTunnelMutation(id, this.rustDeskTunnelTableStore().promote(id, nowMs));
  }

  abandonRustDeskTunnelDraft(id: string): DataMutationResult {
    return this.rustDeskTunnelMutation(id, this.rustDeskTunnelTableStore().abandonDraft(id));
  }

  purgeRustDeskTunnelDrafts(): number {
    return this.rustDeskTunnelStorageAvailable() ? this.rustDeskTunnelTableStore().purgeDrafts() : 0;
  }

  updateRustDeskTunnelHost(record: RustDeskTunnelHostRecord): DataMutationResult {
    return this.rustDeskTunnelMutation(record.id, this.rustDeskTunnelTableStore().update(record));
  }

  applyRustDeskTunnelProjection(id: string, edited: RemoteHost, nowMs: number): DataMutationResult {
    return this.rustDeskTunnelMutation(id, this.rustDeskTunnelTableStore().applyProjection(edited, id, nowMs));
  }

  setRustDeskTunnelSecurity(id: string, lastSecure: RustDeskTunnelLastSecure, plainAck: boolean,
    nowMs: number): DataMutationResult {
    return this.rustDeskTunnelMutation(id,
      this.rustDeskTunnelTableStore().setSecurityObservation(id, lastSecure, plainAck, nowMs));
  }

  observeRustDeskTunnelHost(id: string, lastConnected: number, lastLatency: number, lastHealth: number): boolean {
    return this.rustDeskTunnelStorageAvailable() &&
      this.rustDeskTunnelTableStore().observe(id, lastConnected, lastLatency, lastHealth);
  }

  saveRustDeskTunnelSecret(id: string, password: string, passphrase: string): DataMutationResult {
    return this.rustDeskTunnelMutation(id,
      this.rustDeskTunnelTableStore().saveSecret(id, password, passphrase, Date.now()));
  }

  loadRustDeskTunnelSecret(id: string): RustDeskTunnelSecretLoad {
    return this.rustDeskTunnelStorageAvailable() ? this.rustDeskTunnelTableStore().loadSecret(id) :
      { status: 'none', password: '', passphrase: '' };
  }

  deleteRustDeskTunnelSecret(id: string): DataMutationResult {
    return this.rustDeskTunnelMutation(id, this.rustDeskTunnelTableStore().forgetSecret(id));
  }

  deleteRustDeskTunnelHosts(ids: string[]): DataMutationResult {
    return this.rustDeskTunnelMutation('', this.rustDeskTunnelTableStore().remove(ids));
  }

  /**
   * Master password turned off, or its key replaced by the cloud's (C2): every saved tunnel SSH password and
   * passphrase goes, never decrypted to plain text; hosts and pinned host keys stay. Runs in the caller's active
   * transaction and is not limited to one owner (C3: the forgotten-password reset could not read the key scope
   * either). The shared whitelist of CryptoResetDataPolicy deliberately does not name these tables.
   */
  private clearAllRustDeskTunnelSecretsInActiveTransaction(): void {
    if (!this.store) { throw new Error('RustDesk tunnel store unavailable'); }
    if (this.tableColumns(RUSTDESK_TUNNEL_SECRETS_TABLE).length === 0) { return; }
    this.store.deleteSync(new relationalStore.RdbPredicates(RUSTDESK_TUNNEL_SECRETS_TABLE));
  }

  /**
   * UI spec 10g: how many saved RustDesk-tunnel SSH passwords the current account has, i.e. what turning
   * the master password off, moving to the cloud's one or the forgotten-password reset is about to delete (C2, C3).
   * Read from the tables only: no Debug flag is consulted, because a Release build can inherit rows a Debug build left
   * behind. Nothing is decrypted and nothing is changed. A table that cannot be read is reported as unknown, never as
   * zero, and a failure here never blocks the operation it informs about.
   */
  savedLocalPasswordsAtRisk(): LocalSavedPasswordCounts {
    const otherTunnel: number = this.otherAccountsHaveRows(RUSTDESK_TUNNEL_SECRETS_TABLE, this.rustDeskTunnelStorageAvailable());
    return {
      otherAccounts: otherTunnel > 0 ? 1 : (otherTunnel < 0 ? LOCAL_SECRET_COUNT_UNKNOWN : 0),
      rustDeskTunnel: this.countSavedLocalPasswords(RUSTDESK_TUNNEL_SECRETS_TABLE, this.rustDeskTunnelStorageAvailable(),
        (): number => this.rustDeskTunnelTableStore().savedSecretHostIds().length)
    };
  }

  /**
   * Whether any row of another account is in `table`: 1, 0, or LOCAL_SECRET_COUNT_UNKNOWN. The clear on a master
   * password change is not limited to one account, so the confirmation must be able to say so. Only a yes/no leaves
   * this method: no count, id or value of another account's rows is read into memory.
   */
  private otherAccountsHaveRows(table: string, storageAvailable: boolean): number {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null || !this.initialized) { return LOCAL_SECRET_COUNT_UNKNOWN; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      if (!storageAvailable) {
        const tableExists: boolean = this.tableColumns(table).length > 0;
        return tableExists ? LOCAL_SECRET_COUNT_UNKNOWN : 0;
      }
      const owner: string = this.currentOwnerScopeId();
      if (owner === '') { return LOCAL_SECRET_COUNT_UNKNOWN; }
      const predicates = new relationalStore.RdbPredicates(table);
      predicates.notEqualTo('ownerid', owner);
      predicates.limitAs(1);
      rows = store.querySync(predicates, ['ownerid']);
      return rows.goToFirstRow() ? 1 : 0;
    } catch (_error) {
      return LOCAL_SECRET_COUNT_UNKNOWN;
    } finally {
      if (rows !== null) { try { rows.close(); } catch (_ignored) {} }
    }
  }

  private countSavedLocalPasswords(table: string, storageAvailable: boolean, count: () => number): number {
    if (!this.store || !this.initialized) { return LOCAL_SECRET_COUNT_UNKNOWN; }
    try {
      if (!storageAvailable) {
        // Storage that could not be set up has a table only if an earlier build made one; no table, nothing to delete.
        return this.tableColumns(table).length === 0 ? 0 : LOCAL_SECRET_COUNT_UNKNOWN;
      }
      return count();
    } catch (_error) {
      return LOCAL_SECRET_COUNT_UNKNOWN;
    }
  }

  // ---------------------------------------------------------------------------
  // RustDesk native terminal: device identity records (N-4)
  //
  // `rustdeskterminalpeers` holds the public Ed25519 key of each device a terminal opened on (TOFU, plan D7). It is
  // not a secret, so it is neither encrypted nor removed when the master password changes (C2, C3); it is device-local
  // like the tunnel tables; every statement carries the owner id; nothing here writes a sync journal entry.
  // ---------------------------------------------------------------------------

  rustDeskTerminalPinStorageAvailable(): boolean {
    return this.store !== null && this.initialized && this.rustDeskTerminalPinStorageReady &&
      !this.forwardCompatibleSchemaLocalOnly;
  }

  private rustDeskTerminalPinStore(): RustDeskTerminalPinStore {
    if (this.rustDeskTerminalPins === null) {
      this.rustDeskTerminalPins = new RustDeskTerminalPinStore(
        new CloudStoreRustDeskTerminalPinPort({
          store: (): relationalStore.RdbStore | null => this.rustDeskTerminalPinStorageAvailable() ? this.store : null
        }),
        {
          ownerId: (): string => this.currentOwnerScopeId(),
          writeRefusal: (): string => {
            if (!this.rustDeskTerminalPinStorageAvailable() || this.currentLease === null) {
              return '设备身份记录暂时不可用';
            }
            if (!this.mutationGateOpen || this.localRestoreActive || this.localRestorePending) {
              return '本机数据正在处理，请稍后再试';
            }
            return '';
          }
        });
    }
    return this.rustDeskTerminalPins;
  }

  /** Three answers: nothing recorded, a key, or "could not read" (never treated as nothing). */
  readRustDeskTerminalPin(source: string, peerId: string): RustDeskTerminalPinRead {
    const unreadable: RustDeskTerminalPinRead = new RustDeskTerminalPinRead();
    if (!this.rustDeskTerminalPinStorageAvailable()) { return unreadable; }
    return this.rustDeskTerminalPinStore().read(source, peerId);
  }

  listRustDeskTerminalPins(): RustDeskTerminalPinRow[] {
    return this.rustDeskTerminalPinStorageAvailable() ? this.rustDeskTerminalPinStore().list() : [];
  }

  recordRustDeskTerminalPin(source: string, peerId: string, key: string, nowMs: number): RustDeskTerminalPinWrite {
    return this.rustDeskTerminalPinStore().record(source, peerId, key, nowMs);
  }

  resetRustDeskTerminalPin(source: string, peerId: string): RustDeskTerminalPinWrite {
    return this.rustDeskTerminalPinStore().reset(source, peerId);
  }

  /** Last line of defence (plan 4.5): no ordinary host writer takes an `rdssh:` host, whatever its caller did. */
  private refuseRustDeskTunnelHost(hostId: string): boolean {
    return this.setLastMutation(DataMutationResult.failure(
      hostId, 'invalid_data', 'RustDesk SSH 主机只保存在本机专用存储中'));
  }

  private saveLocalExtension(table: string, recordId: string, values: Record<string, string>): boolean {
    return ExtensionRepo.save(this.store, table, recordId, values);
  }

  private loadLocalExtension(table: string, recordId: string,
    store: relationalStore.RdbStore | null = this.store): Record<string, string> {
    return ExtensionRepo.load(store, table, recordId);
  }

  private deleteLocalExtension(table: string, recordId: string, requireMatch: boolean = false): boolean {
    return ExtensionRepo.remove(this.store, table, recordId, requireMatch);
  }

  private hostExtensionFromResult(rs: relationalStore.ResultSet): Record<string, string> {
    const result: Record<string, string> = {};
    const columns: string[] = [
      'sshkeypassphrase', 'sshkeyid', 'sshhostkeyalgorithm',
      'sshhostkeyfingerprintsha256', 'sshhostkeyrawbase64', 'sshhostkeytrustedat',
      'sshhostkeytrustmode', 'rdpcertificatefingerprintsha256', 'rdpcertificatesubject',
      'rdpcertificateissuer', 'rdpcertificatecommonname', 'rdpcertificatenotbeforems',
      'rdpcertificatenotafterms', 'rdpcertificatetrustedat',
      'rdpcertificatetrustmode', 'rdpcertificateallowuntrustedroot',
      'rdpcertificateallowhostmismatch', 'rdpcertificaterouteidentity',
      'rdpgatewaycertificatefingerprintsha256', 'rdpgatewaycertificatesubject',
      'rdpgatewaycertificateissuer', 'rdpgatewaycertificatecommonname',
      'rdpgatewaycertificatenotbeforems', 'rdpgatewaycertificatenotafterms',
      'rdpgatewaycertificatetrustedat', 'rdpgatewaycertificatetrustmode',
      'rdpgatewaycertificateallowuntrustedroot',
      'rdpgatewaycertificateallowhostmismatch',
      'rdpgatewaycertificaterouteidentity', 'rustdeskrelayid', 'rustdeskaccountid',
      'rustdeskpasswordmode', 'rustdeskauthmode', 'rustdeskdirectenabled',
      'rustdeskdirecthost', 'rustdeskdirectport', 'rdpcredentialid', 'rdpauthmode',
      'rdprestrictedadminsecretsource', 'rdpclienthostname', 'sourcetype',
      'rustdeskproaccountid', 'rustdeskpropeerid', 'rustdeskproplatform',
      'rustdeskpromanaged', 'rustdeskprolastseenat', 'rustdeskprosyncerror',
      'rustdesktargetdevice', 'rustdeskadaptiveorientation'
    ];
    for (let i = 0; i < columns.length; i++) {
      const index: number = rs.getColumnIndex(columns[i]);
      if (index >= 0) { result[columns[i]] = rs.getString(index); }
    }
    return result;
  }

  private mergeHostExtension(host: RemoteHost, scope: ScopedRdbRead): RemoteHost {
    const values: Record<string, string> = this.loadLocalExtension('remotehosts', host.id, scope.store);
    scope.requireCurrent();
    const legacyExtension: Record<string, string> = {};
    legacyExtension['id'] = 'remotehosts:' + host.id;
    legacyExtension['tablename'] = 'remotehosts';
    legacyExtension['recordid'] = host.id;
    legacyExtension['payload'] = JSON.stringify(values);
    legacyExtension['updatedat'] = '0';
    const legacyRows: Array<Record<string, string>> = [];
    const legacyExtensions: Array<Record<string, string>> =
      new Array<Record<string, string>>();
    legacyExtensions.push(legacyExtension);
    const legacyCandidates: RustDeskPeerTwoFactorLegacyCandidate[] =
      decodeRustDeskPeerTwoFactorLegacyBackupRows(
        legacyRows, legacyExtensions, host.userId);
    const get = (key: string, fallback: string): string => values[key] !== undefined ? values[key] : fallback;
    const crypto: DataCrypto = DataCrypto.getInstance();
    // D1 P1-4: Never let an empty localextension string shadow a valid passphrase from remotehosts,
    // and accept fallback AAD 'remotehosts' if a pre-1.3.2 migration copied a 3: envelope verbatim.
    const extSshKeyPassphrase: string = values['sshkeypassphrase'] || '';
    const storedSshKeyPassphrase: string = extSshKeyPassphrase.length > 0
      ? extSshKeyPassphrase : host.sshKeyPassphrase;
    host.sshKeyPassphraseConfigured = host.sshKeyPassphraseConfigured ||
      storedSshKeyPassphrase.length > 0;
    if (extSshKeyPassphrase.length > 0) {
      host.sshKeyPassphrase = this.decryptIfReady(
        crypto, 'localextensions/remotehosts', host.id,
        'sshkeypassphrase', storedSshKeyPassphrase, 'remotehosts', scope);
    }
    const storedSshProxyPassword: string = get(
      'sshproxypassword', host.sshProxyPassword);
    host.sshProxyPasswordConfigured = host.sshProxyPasswordConfigured ||
      storedSshProxyPassword.length > 0;
    host.sshProxyPassword = this.decryptIfReady(
      crypto, 'localextensions/remotehosts', host.id,
      'sshproxypassword', storedSshProxyPassword, '', scope);
    const storedSshProxyKeyPassphrase: string = get(
      'sshproxykeypassphrase', host.sshProxyKeyPassphrase);
    host.sshProxyKeyPassphraseConfigured = host.sshProxyKeyPassphraseConfigured ||
      storedSshProxyKeyPassphrase.length > 0;
    host.sshProxyKeyPassphrase = this.decryptIfReady(
      crypto, 'localextensions/remotehosts', host.id,
      'sshproxykeypassphrase', storedSshProxyKeyPassphrase, '', scope);
    host.sshHostKeyAlgorithm =
      get('sshhostkeyalgorithm', host.sshHostKeyAlgorithm);
    host.sshHostKeyFingerprintSha256 =
      get('sshhostkeyfingerprintsha256',
        host.sshHostKeyFingerprintSha256);
    host.sshHostKeyRawBase64 =
      get('sshhostkeyrawbase64', host.sshHostKeyRawBase64);
    host.sshHostKeyTrustedAt = Number(
      get('sshhostkeytrustedat',
        host.sshHostKeyTrustedAt.toString()));
    host.sshHostKeyTrustMode = Number(
      get('sshhostkeytrustmode',
        host.sshHostKeyTrustMode.toString()));
    host.sshHostKeyRouteIdentity =
      get('sshhostkeyrouteidentity', host.sshHostKeyRouteIdentity);
    host.sshJumpHostKeyAlgorithm =
      get('sshjumphostkeyalgorithm', host.sshJumpHostKeyAlgorithm);
    host.sshJumpHostKeyFingerprintSha256 =
      get('sshjumphostkeyfingerprintsha256', host.sshJumpHostKeyFingerprintSha256);
    host.sshJumpHostKeyRawBase64 =
      get('sshjumphostkeyrawbase64', host.sshJumpHostKeyRawBase64);
    host.sshJumpHostKeyTrustedAt = Number(
      get('sshjumphostkeytrustedat', host.sshJumpHostKeyTrustedAt.toString()));
    host.sshJumpHostKeyTrustMode = Number(
      get('sshjumphostkeytrustmode', host.sshJumpHostKeyTrustMode.toString()));
    host.rdpCertificateFingerprintSha256 =
      get('rdpcertificatefingerprintsha256',
        host.rdpCertificateFingerprintSha256);
    host.rdpCertificateSubject =
      get('rdpcertificatesubject',
        host.rdpCertificateSubject);
    host.rdpCertificateIssuer =
      get('rdpcertificateissuer',
        host.rdpCertificateIssuer);
    host.rdpCertificateCommonName =
      get('rdpcertificatecommonname',
        host.rdpCertificateCommonName);
    host.rdpCertificateNotBeforeMs = Number(
      get('rdpcertificatenotbeforems', host.rdpCertificateNotBeforeMs.toString()));
    host.rdpCertificateNotAfterMs = Number(
      get('rdpcertificatenotafterms', host.rdpCertificateNotAfterMs.toString()));
    host.rdpCertificateTrustedAt = Number(
      get('rdpcertificatetrustedat',
        host.rdpCertificateTrustedAt.toString()));
    host.rdpCertificateTrustMode = Number(
      get('rdpcertificatetrustmode',
        host.rdpCertificateTrustMode.toString()));
    host.rdpCertificateAllowUntrustedRoot =
      get('rdpcertificateallowuntrustedroot',
        host.rdpCertificateAllowUntrustedRoot ? '1' : '0') === '1';
    host.rdpCertificateAllowHostMismatch =
      get('rdpcertificateallowhostmismatch',
        host.rdpCertificateAllowHostMismatch ? '1' : '0') === '1';
    host.rdpCertificateRouteIdentity =
      get('rdpcertificaterouteidentity', host.rdpCertificateRouteIdentity);
    host.rdpGatewayCertificateFingerprintSha256 =
      get('rdpgatewaycertificatefingerprintsha256',
        host.rdpGatewayCertificateFingerprintSha256);
    host.rdpGatewayCertificateSubject =
      get('rdpgatewaycertificatesubject', host.rdpGatewayCertificateSubject);
    host.rdpGatewayCertificateIssuer =
      get('rdpgatewaycertificateissuer', host.rdpGatewayCertificateIssuer);
    host.rdpGatewayCertificateCommonName =
      get('rdpgatewaycertificatecommonname', host.rdpGatewayCertificateCommonName);
    host.rdpGatewayCertificateNotBeforeMs = Number(
      get('rdpgatewaycertificatenotbeforems', host.rdpGatewayCertificateNotBeforeMs.toString()));
    host.rdpGatewayCertificateNotAfterMs = Number(
      get('rdpgatewaycertificatenotafterms', host.rdpGatewayCertificateNotAfterMs.toString()));
    host.rdpGatewayCertificateTrustedAt = Number(
      get('rdpgatewaycertificatetrustedat',
        host.rdpGatewayCertificateTrustedAt.toString()));
    host.rdpGatewayCertificateTrustMode = Number(
      get('rdpgatewaycertificatetrustmode',
        host.rdpGatewayCertificateTrustMode.toString()));
    host.rdpGatewayCertificateAllowUntrustedRoot =
      get('rdpgatewaycertificateallowuntrustedroot',
        host.rdpGatewayCertificateAllowUntrustedRoot ? '1' : '0') === '1';
    host.rdpGatewayCertificateAllowHostMismatch =
      get('rdpgatewaycertificateallowhostmismatch',
        host.rdpGatewayCertificateAllowHostMismatch ? '1' : '0') === '1';
    host.rdpGatewayCertificateRouteIdentity =
      get('rdpgatewaycertificaterouteidentity',
        host.rdpGatewayCertificateRouteIdentity);
    host.meshProfileHint = get('meshprofilehint', host.meshProfileHint);
    // Old rows have no envelope and simply keep using their decoded cloud
    // value. The first local save creates the envelope; reads never perform a
    // migration write or become a login/startup gate.
    const merged: RemoteHost = applyRemoteHostLocalPersonalization(host, values);
    if (legacyCandidates.length > 0) {
      merged.rustdeskTotpEntryId = legacyCandidates[0].entryId;
      merged.rustdeskTotpAutoSubmit = false;
      merged.rustdeskTotpLegacyDeviceId = legacyCandidates[0].sourceDeviceId;
      merged.rustdeskTotpLegacySource = 'local_backup';
    }
    return merged;
  }

  /** Apply only the portable extension decoded from the cloud row. Never persist from a decoder. */
  private applyCloudHostExtension(host: RemoteHost, values: Record<string, string>): RemoteHost {
    const get = (key: string, fallback: string): string => values[key] !== undefined ? values[key] : fallback;
    host.sshKeyId = get('sshkeyid', host.sshKeyId);
    const sshProxyAuthMethod: string = get('sshproxyauthmethod', host.sshProxyAuthMethod);
    if (sshProxyAuthMethod === 'password' || sshProxyAuthMethod === 'publickey' ||
      sshProxyAuthMethod === 'kbd-interactive') {
      host.sshProxyAuthMethod = sshProxyAuthMethod;
    }
    host.sshProxyKeyId = get('sshproxykeyid', host.sshProxyKeyId);
    const sshProxyType: string = get('sshproxytype', host.sshProxyType);
    if (sshProxyType === 'http_connect' || sshProxyType === 'socks5' ||
      sshProxyType === 'frp_tcp' || sshProxyType === 'frp_visitor' ||
      sshProxyType === 'frp_stcp' || sshProxyType === 'frp_sudp' ||
      sshProxyType === 'frp_xtcp' || sshProxyType === 'ssh_jump' ||
      sshProxyType === 'legacy_gateway' || sshProxyType === 'direct') {
      host.sshProxyType = sshProxyType;
    }
    host.rustdeskRelayId = get('rustdeskrelayid', host.rustdeskRelayId);
    host.rustdeskAccountId = get('rustdeskaccountid', host.rustdeskAccountId);
    host.rustdeskDirectHost = get('rustdeskdirecthost', host.rustdeskDirectHost);
    host.rustdeskTargetDevice = get('rustdesktargetdevice', host.rustdeskTargetDevice) === 'phone' ?
      'phone' : 'computer';
    host.rustdeskAdaptiveOrientation = get('rustdeskadaptiveorientation',
      host.rustdeskAdaptiveOrientation ? '1' : '0') === '1';
    host.rdpCredentialId = get('rdpcredentialid', host.rdpCredentialId);
    const gatewayCredentialId: string = get('rdpgatewaycredentialid', host.rdpGatewayCredentialId).trim();
    host.rdpGatewayCredentialId = gatewayCredentialId.length <= 128 ? gatewayCredentialId : '';
    host.rdpAuthMode = normalizeRdpAuthMode(get('rdpauthmode', host.rdpAuthMode));
    host.rdpCredentialStorageMode = normalizeRdpCredentialStorageMode(
      get('rdpcredentialstoragemode', host.rdpCredentialStorageMode));
    host.rdpRestrictedAdminSecretSource = normalizeRdpRestrictedAdminSecretSource(
      get('rdprestrictedadminsecretsource', host.rdpRestrictedAdminSecretSource));
    host.rdpEndpointMode = get('rdpendpointmode', host.rdpEndpointMode);
    host.rdpGatewayTransport = get('rdpgatewaytransport', host.rdpGatewayTransport) || 'auto';
    host.rdpGatewayServerName = get('rdpgatewayservername', host.rdpGatewayServerName);
    host.rdpClientHostname = get('rdpclienthostname', host.rdpClientHostname);
    host.rustdeskPasswordMode = Number(get('rustdeskpasswordmode', host.rustdeskPasswordMode.toString()));
    host.rustdeskAuthMode = get('rustdeskauthmode', host.rustdeskAuthMode) === 'request_approval' ? 'request_approval' : 'password';
    host.rustdeskDirectEnabled = get('rustdeskdirectenabled', host.rustdeskDirectEnabled ? '1' : '0') === '1';
    host.rustdeskDirectPort = Number(get('rustdeskdirectport', host.rustdeskDirectPort.toString()));
    host.sourceType = get('sourcetype', host.sourceType);
    host.rustdeskProAccountId = get('rustdeskproaccountid', host.rustdeskProAccountId);
    host.rustdeskProPeerId = get('rustdeskpropeerid', host.rustdeskProPeerId);
    host.rustdeskProPlatform = get('rustdeskproplatform', host.rustdeskProPlatform);
    host.rustdeskProManaged = get('rustdeskpromanaged', host.rustdeskProManaged ? '1' : '0') === '1';
    host.rustdeskProLastSeenAt = Number(get('rustdeskprolastseenat', host.rustdeskProLastSeenAt.toString()));
    host.rustdeskProSyncError = get('rustdeskprosyncerror', host.rustdeskProSyncError);
    // A cloud row can only describe a manual or LAN-static host. Dynamic LAN
    // rows are never serialized into this extension.
    host.lanAddressMode = get('lanaddressmode', host.lanAddressMode) === 'static'
      ? 'static' : 'manual';
    host.lanDiscoveryIdentity = get('landiscoveryidentity', host.lanDiscoveryIdentity);
    const lanLastResolvedAt: number = Number(
      get('lanlastresolvedat', host.lanLastResolvedAt.toString()));
    host.lanLastResolvedAt = Number.isFinite(lanLastResolvedAt) && lanLastResolvedAt >= 0
      ? lanLastResolvedAt : 0;
    host.meshLinkKind = normalizeMeshLinkKind(get('meshlinkkind', host.meshLinkKind));
    host.meshPeerId = get('meshpeerid', host.meshPeerId);
    host.meshAddress = get('meshaddress', host.meshAddress);
    host.meshPeerName = get('meshpeername', host.meshPeerName);
    host.meshRoutePreference = normalizeMeshRoutePreference(get('meshroutepreference', host.meshRoutePreference));
    host.meshTargetMode = get('meshtargetmode', host.meshTargetMode) === 'subnet' ? 'subnet' : 'peer';
    host.meshSubnetCidr = get('meshsubnetcidr', host.meshSubnetCidr);
    host.proxyProfileId = get('proxyprofileid', host.proxyProfileId);
    host.hmlinkPeerId = get('hmlinkpeerid', host.hmlinkPeerId);
    const hlOpen = get('hmlinkopenlevel', host.hmlinkOpenLevel);
    host.hmlinkOpenLevel = hlOpen === 'view' ? 'view' : 'control';
    const hlPic = get('hmlinkpicturemode', host.hmlinkPictureMode);
    host.hmlinkPictureMode = hlPic === 'sharp' || hlPic === 'smooth' ? hlPic : 'auto';
    host.hmlinkAddresses = sanitizeHmlinkAddressesJson(get('hmlinkaddresses', host.hmlinkAddresses));
    const hlRoute = get('hmlinkroutemode', host.hmlinkRouteMode);
    host.hmlinkRouteMode = hlRoute === 'lan_only' || hlRoute === 'pinned' ? hlRoute : 'auto';
    host.hmlinkPinnedAddress = get('hmlinkpinnedaddress', host.hmlinkPinnedAddress);
    const hlWan = Number(get('hmlinkwanlimitkbps', host.hmlinkWanLimitKbps.toString()));
    host.hmlinkWanLimitKbps = Number.isFinite(hlWan) ? Math.trunc(hlWan) : -1;
    const wake: string = get('wakeonlan', host.wakeOnLan);
    host.wakeOnLan = wake.length <= 2048 ? wake : '';
    host.normalizeRdpAuthentication();
    return host;
  }

  private hostExtensionValues(
    host: RemoteHost,
    explicitClearFields?: Set<string>
  ): Record<string, string> {
    const crypto: DataCrypto = DataCrypto.getInstance();
    const values: Record<string, string> = {};
    host.normalizeRdpAuthentication();
    values['sshkeypassphrase'] = this.encryptIfReady(
      crypto, 'localextensions/remotehosts', host.id,
      'sshkeypassphrase', host.sshKeyPassphrase,
      explicitClearFields?.has('sshkeypassphrase') === true);
    values['sshproxypassword'] = this.encryptIfReady(
      crypto, 'localextensions/remotehosts', host.id,
      'sshproxypassword', host.sshProxyPassword,
      explicitClearFields?.has('sshproxypassword') === true);
    values['sshproxykeypassphrase'] = this.encryptIfReady(
      crypto, 'localextensions/remotehosts', host.id,
      'sshproxykeypassphrase', host.sshProxyKeyPassphrase,
      explicitClearFields?.has('sshproxykeypassphrase') === true);
    values['sshhostkeyalgorithm'] =
      host.sshHostKeyAlgorithm;
    values['sshhostkeyfingerprintsha256'] =
      host.sshHostKeyFingerprintSha256;
    values['sshhostkeyrawbase64'] =
      host.sshHostKeyRawBase64;
    values['sshhostkeytrustedat'] =
      host.sshHostKeyTrustedAt.toString();
    values['sshhostkeytrustmode'] =
      host.sshHostKeyTrustMode.toString();
    values['sshhostkeyrouteidentity'] =
      host.sshHostKeyRouteIdentity;
    values['sshjumphostkeyalgorithm'] =
      host.sshJumpHostKeyAlgorithm;
    values['sshjumphostkeyfingerprintsha256'] =
      host.sshJumpHostKeyFingerprintSha256;
    values['sshjumphostkeyrawbase64'] =
      host.sshJumpHostKeyRawBase64;
    values['sshjumphostkeytrustedat'] =
      host.sshJumpHostKeyTrustedAt.toString();
    values['sshjumphostkeytrustmode'] =
      host.sshJumpHostKeyTrustMode.toString();
    values['rdpcertificatefingerprintsha256'] =
      host.rdpCertificateFingerprintSha256;
    values['rdpcertificatesubject'] =
      host.rdpCertificateSubject;
    values['rdpcertificateissuer'] =
      host.rdpCertificateIssuer;
    values['rdpcertificatecommonname'] =
      host.rdpCertificateCommonName;
    values['rdpcertificatenotbeforems'] =
      host.rdpCertificateNotBeforeMs.toString();
    values['rdpcertificatenotafterms'] =
      host.rdpCertificateNotAfterMs.toString();
    values['rdpcertificatetrustedat'] =
      host.rdpCertificateTrustedAt.toString();
    values['rdpcertificatetrustmode'] =
      host.rdpCertificateTrustMode.toString();
    values['rdpcertificateallowuntrustedroot'] =
      host.rdpCertificateAllowUntrustedRoot ? '1' : '0';
    values['rdpcertificateallowhostmismatch'] =
      host.rdpCertificateAllowHostMismatch ? '1' : '0';
    values['rdpcertificaterouteidentity'] =
      host.rdpCertificateRouteIdentity;
    values['rdpgatewaycertificatefingerprintsha256'] =
      host.rdpGatewayCertificateFingerprintSha256;
    values['rdpgatewaycertificatesubject'] =
      host.rdpGatewayCertificateSubject;
    values['rdpgatewaycertificateissuer'] =
      host.rdpGatewayCertificateIssuer;
    values['rdpgatewaycertificatecommonname'] =
      host.rdpGatewayCertificateCommonName;
    values['rdpgatewaycertificatenotbeforems'] =
      host.rdpGatewayCertificateNotBeforeMs.toString();
    values['rdpgatewaycertificatenotafterms'] =
      host.rdpGatewayCertificateNotAfterMs.toString();
    values['rdpgatewaycertificatetrustedat'] =
      host.rdpGatewayCertificateTrustedAt.toString();
    values['rdpgatewaycertificatetrustmode'] =
      host.rdpGatewayCertificateTrustMode.toString();
    values['rdpgatewaycertificateallowuntrustedroot'] =
      host.rdpGatewayCertificateAllowUntrustedRoot ? '1' : '0';
    values['rdpgatewaycertificateallowhostmismatch'] =
      host.rdpGatewayCertificateAllowHostMismatch ? '1' : '0';
    values['rdpgatewaycertificaterouteidentity'] =
      host.rdpGatewayCertificateRouteIdentity;
    values['rdpclienthostname'] = host.rdpClientHostname;
    values['meshprofilehint'] = host.meshProfileHint;
    const personalization: Record<string, string> = remoteHostLocalPersonalizationValues(host);
    const personalizationKeys: string[] = Object.keys(personalization);
    for (let i = 0; i < personalizationKeys.length; i++) {
      values[personalizationKeys[i]] = personalization[personalizationKeys[i]];
    }
    return values;
  }

  /** Values that travel in displayconfig's backward-compatible cloud extension. */
  private hostCloudExtensionValues(host: RemoteHost): Record<string, string> {
    const values: Record<string, string> = {};
    host.normalizeRdpAuthentication();
    values['sshkeyid'] = host.sshKeyId;
    values['sshproxytype'] = host.sshProxyType;
    values['sshproxyauthmethod'] = host.sshProxyAuthMethod;
    values['sshproxykeyid'] = host.sshProxyKeyId;
    values['rustdeskrelayid'] = host.rustdeskRelayId;
    values['rustdeskaccountid'] = host.rustdeskAccountId;
    values['rustdeskpasswordmode'] = host.rustdeskPasswordMode.toString();
    values['rustdeskauthmode'] = host.rustdeskAuthMode;
    values['rustdeskdirectenabled'] = host.rustdeskDirectEnabled ? '1' : '0';
    values['rustdeskdirecthost'] = host.rustdeskDirectHost;
    values['rustdeskdirectport'] = host.rustdeskDirectPort.toString();
    values['rustdesktargetdevice'] = host.rustdeskTargetDevice;
    values['rustdeskadaptiveorientation'] = host.rustdeskAdaptiveOrientation ? '1' : '0';
    values['rdpcredentialid'] = host.rdpCredentialId;
    values['rdpgatewaycredentialid'] = host.rdpGatewayCredentialId;
    values['rdpauthmode'] = host.rdpAuthMode;
    values['rdpcredentialstoragemode'] = host.rdpCredentialStorageMode;
    values['rdprestrictedadminsecretsource'] = host.rdpRestrictedAdminSecretSource;
    values['rdpendpointmode'] = host.rdpEndpointMode;
    values['rdpgatewaytransport'] = host.rdpGatewayTransport;
    values['rdpgatewayservername'] = host.rdpGatewayServerName;
    values['rdpclienthostname'] = host.rdpClientHostname;
    values['sourcetype'] = host.sourceType;
    values['rustdeskproaccountid'] = host.rustdeskProAccountId;
    values['rustdeskpropeerid'] = host.rustdeskProPeerId;
    values['rustdeskproplatform'] = host.rustdeskProPlatform;
    values['rustdeskpromanaged'] = host.rustdeskProManaged ? '1' : '0';
    values['rustdeskprolastseenat'] = host.rustdeskProLastSeenAt.toString();
    values['rustdeskprosyncerror'] = host.rustdeskProSyncError;
    values['lanaddressmode'] = host.lanAddressMode === 'static' ? 'static' : 'manual';
    values['landiscoveryidentity'] = host.lanDiscoveryIdentity;
    values['lanlastresolvedat'] = host.lanLastResolvedAt.toString();
    values['meshlinkkind'] = host.meshLinkKind;
    values['meshpeerid'] = host.meshPeerId;
    values['meshaddress'] = host.meshAddress;
    values['meshpeername'] = host.meshPeerName;
    values['meshroutepreference'] = host.meshRoutePreference;
    if (host.meshTargetMode === 'subnet') { values['meshtargetmode'] = 'subnet'; }
    if (host.meshSubnetCidr !== '') { values['meshsubnetcidr'] = host.meshSubnetCidr; }
    values['proxyprofileid'] = host.proxyProfileId;
    values['hmlinkpeerid'] = host.hmlinkPeerId;
    values['hmlinkopenlevel'] = host.hmlinkOpenLevel;
    values['hmlinkpicturemode'] = host.hmlinkPictureMode;
    values['hmlinkaddresses'] = host.hmlinkAddresses;
    values['hmlinkroutemode'] = host.hmlinkRouteMode;
    values['hmlinkpinnedaddress'] = host.hmlinkPinnedAddress;
    values['hmlinkwanlimitkbps'] = host.hmlinkWanLimitKbps.toString();
    values['wakeonlan'] = host.wakeOnLan;
    values['rdpgatewaycredentialid'] = host.rdpGatewayCredentialId;
    return values;
  }

  private saveHostExtension(
    host: RemoteHost,
    explicitClearFields?: Set<string>
  ): boolean {
    if (host.protocol !== 'rdp' || normalizeRdpAuthMode(host.rdpAuthMode) !== 'restricted_admin' ||
      normalizeRdpRestrictedAdminSecretSource(host.rdpRestrictedAdminSecretSource) !== 'ntlm_hash') {
      if (!this.clearRdpRestrictedAdminHash(host.id)) { return false; }
    }
    const values: Record<string, string> = this.hostExtensionValues(host, explicitClearFields);
    const preserveSshKeyPassphrase: boolean =
      explicitClearFields?.has('sshkeypassphrase') !== true &&
      host.sshKeyPassphraseConfigured && host.sshKeyPassphrase === '';
    const preserveSshProxyPassword: boolean =
      explicitClearFields?.has('sshproxypassword') !== true &&
      host.sshProxyPasswordConfigured && host.sshProxyPassword === '';
    const preserveSshProxyKeyPassphrase: boolean =
      explicitClearFields?.has('sshproxykeypassphrase') !== true &&
      host.sshProxyKeyPassphraseConfigured && host.sshProxyKeyPassphrase === '';
    if (preserveSshKeyPassphrase || preserveSshProxyPassword ||
      preserveSshProxyKeyPassphrase) {
      const existing: Record<string, string> = this.loadLocalExtension('remotehosts', host.id);
      if (preserveSshKeyPassphrase && (existing['sshkeypassphrase'] || '').length > 0) {
        values['sshkeypassphrase'] = existing['sshkeypassphrase'];
      }
      if (preserveSshProxyPassword && (existing['sshproxypassword'] || '').length > 0) {
        values['sshproxypassword'] = existing['sshproxypassword'];
      }
      if (preserveSshProxyKeyPassphrase &&
        (existing['sshproxykeypassphrase'] || '').length > 0) {
        values['sshproxykeypassphrase'] = existing['sshproxykeypassphrase'];
      }
    }
    return this.saveLocalExtension('remotehosts', host.id, values);
  }

  private saveSshKeyExtension(key: SshKey): boolean {
    const values: Record<string, string> = {};
    values['formatversion'] = key.formatVersion.toString();
    values['privatekeyencrypted'] = key.privateKeyEncrypted ? '1' : '0';
    return this.saveLocalExtension('sshkeys', key.id, values);
  }

  private async migrateLocalExtensions(): Promise<void> {
    if (!this.store) { return; }
    if (this.readLocalMetadataStrict(CANONICAL_SECRET_STORAGE_VERSION_KEY) ===
      CANONICAL_SECRET_STORAGE_VERSION) { return; }
    // P1-4 / I-01 / I-03: Pre-read host & RDP rows outside the transaction and preserve
    // all unrelated localextension keys (personalization, trust, meshprofilehint, etc.)
    // as well as existing/forward displayconfig._remoteDeskExtensionV1 keys.
    const hostUpdates: Array<Record<string, Object>> = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const hostPredicates = new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(hostPredicates);
      rows = this.store.querySync(hostPredicates);
      const idIndex: number = rows.getColumnIndex('id');
      const passwardIndex: number = rows.getColumnIndex('passward');
      const passwordIndex: number = rows.getColumnIndex('password');
      const sshKeyPassphraseIndex: number = rows.getColumnIndex('sshkeypassphrase');
      const displayConfigIndex: number = rows.getColumnIndex('displayconfig');
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (deletedIndex >= 0 && rows.getLong(deletedIndex) === 1) { continue; }
        if (idIndex < 0) { continue; }
        const id: string = rows.getString(idIndex);
        if (id === '') { continue; }
        const localValues: Record<string, string> = this.loadLocalExtension('remotehosts', id);
        const legacyValues: Record<string, string> = this.hostExtensionFromResult(rows);
        const legacyKeys: string[] = Object.keys(legacyValues);
        const legacyRawSshPassphrase: string = sshKeyPassphraseIndex >= 0
          ? rows.getString(sshKeyPassphraseIndex) : '';
        const keepLegacyV3PassphraseInHostRow: boolean =
          legacyRawSshPassphrase !== '' && legacyRawSshPassphrase.startsWith('3:');
        for (let i = 0; i < legacyKeys.length; i++) {
          const key: string = legacyKeys[i];
          if (key === 'sshkeypassphrase' && keepLegacyV3PassphraseInHostRow) {
            // D1 P1-4: Never copy a 3: envelope bound to AAD 'remotehosts' verbatim into
            // localextensions (which decrypts with 'localextensions/remotehosts'). Keep it
            // in remotehosts.sshkeypassphrase until unlocked re-encryption moves it cleanly.
            continue;
          }
          if (localValues[key] === undefined && legacyValues[key] !== '') {
            localValues[key] = legacyValues[key];
          }
        }
        const canonical: string = passwardIndex >= 0 ? rows.getString(passwardIndex) : '';
        const legacyMain: string = passwordIndex >= 0 ? rows.getString(passwordIndex) : '';
        const decision = canonicalHostPassword(canonical, legacyMain, localValues['password'] || '');
        const bucket: relationalStore.ValuesBucket = {};
        if (decision.writeCanonical || decision.clearLegacyMain) {
          if (decision.writeCanonical) { bucket['passward'] = decision.value; }
          if (decision.clearLegacyMain) { bucket['password'] = ''; }
        }
        const migratedValues: Record<string, string> = {};
        const localKeys: string[] = Object.keys(localValues);
        for (let i = 0; i < localKeys.length; i++) {
          const key: string = localKeys[i];
          if (key !== 'password') { migratedValues[key] = localValues[key]; }
        }
        const cloudExtension: Record<string, string> = projectRemoteHostCloudExtension(migratedValues);
        if (Object.keys(cloudExtension).length > 0) {
          const displayConfig: string = displayConfigIndex >= 0 ? rows.getString(displayConfigIndex) : '{}';
          const existingPayload: RemoteHostDisplayPayload = decodeRemoteHostDisplayPayload(displayConfig);
          const mergedCloudExt: Record<string, string> = {};
          const existingExtKeys: string[] = Object.keys(existingPayload.extension);
          for (let i = 0; i < existingExtKeys.length; i++) {
            mergedCloudExt[existingExtKeys[i]] = existingPayload.extension[existingExtKeys[i]];
          }
          const newExtKeys: string[] = Object.keys(cloudExtension);
          for (let i = 0; i < newExtKeys.length; i++) {
            if (mergedCloudExt[newExtKeys[i]] === undefined || mergedCloudExt[newExtKeys[i]] === '') {
              mergedCloudExt[newExtKeys[i]] = cloudExtension[newExtKeys[i]];
            }
          }
          bucket['displayconfig'] = remoteHostDisplayConfigWithForwardFields(
            displayConfig,
            encodeRemoteHostDisplayPayload(existingPayload.displayConfigJson, mergedCloudExt));
        }
        if (legacyRawSshPassphrase !== '' && !keepLegacyV3PassphraseInHostRow) {
          bucket['sshkeypassphrase'] = '';
        }
        // Preserve ALL existing device-local extension keys except retired `password`
        // and keys migrated into the cloud extension.
        const cloudExtKeys: string[] = Object.keys(cloudExtension);
        const deviceLocal: Record<string, string> = {};
        for (let i = 0; i < localKeys.length; i++) {
          const key: string = localKeys[i];
          if (key === 'password' || cloudExtKeys.indexOf(key) >= 0) { continue; }
          deviceLocal[key] = localValues[key];
        }
        const item: Record<string, Object> = {};
        item['id'] = id;
        item['bucket'] = bucket;
        item['deviceLocal'] = deviceLocal;
        hostUpdates.push(item);
      }
    } finally {
      if (rows !== null) { rows.close(); }
    }

    const rdpUpdates: Array<Record<string, string>> = [];
    let rdpRows: relationalStore.ResultSet | null = null;
    try {
      const rdpPredicates = new relationalStore.RdbPredicates('rdpcredentials');
      this.addCurrentOwnerPredicate(rdpPredicates);
      rdpRows = this.store.querySync(rdpPredicates);
      const rdpIdIndex: number = rdpRows.getColumnIndex('id');
      const rdpUsernameIndex: number = rdpRows.getColumnIndex('username');
      const rdpDelIndex: number = rdpRows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rdpRows.goToNextRow()) {
        if (rdpDelIndex >= 0 && rdpRows.getLong(rdpDelIndex) === 1) { continue; }
        const id: string = rdpIdIndex >= 0 ? rdpRows.getString(rdpIdIndex) : '';
        if (id.length === 0) { continue; }
        const extension: Record<string, string> =
          this.loadLocalExtension('rdpcredentials', id);
        const currentUsername: string = rdpUsernameIndex >= 0
          ? rdpRows.getString(rdpUsernameIndex) : '';
        const legacyUsername: string = extension['username'] || '';
        const entry: Record<string, string> = {};
        entry['id'] = id;
        entry['writeUsername'] = currentUsername.length === 0 && legacyUsername.length > 0 ? legacyUsername : '';
        rdpUpdates.push(entry);
      }
    } finally {
      if (rdpRows !== null) { rdpRows.close(); }
    }

    try {
      this.store.beginTransaction();
      let remoteHostsChanged: boolean = false;
      let rdpCredentialsChanged: boolean = false;
      for (let i = 0; i < hostUpdates.length; i++) {
        const id: string = hostUpdates[i]['id'] as string;
        const bucket: relationalStore.ValuesBucket = hostUpdates[i]['bucket'] as relationalStore.ValuesBucket;
        const deviceLocal: Record<string, string> = hostUpdates[i]['deviceLocal'] as Record<string, string>;
        if (Object.keys(bucket).length > 0) {
          const predicates = new relationalStore.RdbPredicates('remotehosts');
          predicates.equalTo('id', id);
          this.addCurrentOwnerPredicate(predicates);
          if (!rdbSingleRowAffected(this.store.updateSync(bucket, predicates))) {
            throw new Error('canonical host migration failed id=' + id);
          }
          remoteHostsChanged = true;
        }
        if (Object.keys(deviceLocal).length > 0) {
          if (!this.saveLocalExtension('remotehosts', id, deviceLocal)) {
            throw new Error('local extension migration failed id=' + id);
          }
        } else if (!this.deleteLocalExtension('remotehosts', id)) {
          throw new Error('local extension cleanup failed id=' + id);
        }
      }
      for (let i = 0; i < rdpUpdates.length; i++) {
        const id: string = rdpUpdates[i]['id'];
        const legacyUsername: string = rdpUpdates[i]['writeUsername'];
        if (legacyUsername.length > 0) {
          const usernameBucket: relationalStore.ValuesBucket = {
            username: legacyUsername,
            updatedat: Date.now()
          };
          const updatePredicates =
            new relationalStore.RdbPredicates('rdpcredentials');
          updatePredicates.equalTo('id', id);
          this.addCurrentOwnerPredicate(updatePredicates);
          if (!rdbSingleRowAffected(
            this.store.updateSync(usernameBucket, updatePredicates))) {
            throw new Error('canonical RDP username migration failed id=' + id);
          }
          rdpCredentialsChanged = true;
        }
        if (!this.deleteLocalExtension('rdpcredentials', id)) {
          throw new Error('RDP username extension cleanup failed id=' + id);
        }
      }
      if (remoteHostsChanged && !this.recordTableMutation(
        'remotehosts', 'canonical_secret_storage_migration')) {
        throw new Error('canonical host migration journal failed');
      }
      if (rdpCredentialsChanged && !this.recordTableMutation(
        'rdpcredentials', 'canonical_username_migration')) {
        throw new Error('canonical RDP migration journal failed');
      }
      if (!this.writeLocalMetadata(CANONICAL_SECRET_STORAGE_VERSION_KEY, CANONICAL_SECRET_STORAGE_VERSION)) {
        throw new Error('canonical password migration marker failed');
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      throw new Error('local extension migration failed: ' + safeError(err));
    }
  }

  /**
   * One-time upgrade bridge. Existing installs previously stored SSH host-key
   * and RDP certificate trust inside the distributed host row. Capture the
   * current device's last local decision, then remove every cloud-visible and
   * duplicate physical-column copy in one pure-write transaction while preserving
   * all unrelated localextension keys and displayconfig forward fields (P1-4).
   */
  private async migrateDeviceLocalHostTrust(): Promise<void> {
    if (!this.store) { return; }
    if (this.readLocalMetadataStrict(
      DEVICE_LOCAL_HOST_TRUST_MIGRATION_KEY) === '1') {
      return;
    }
    const trustUpdates: Array<Record<string, Object>> = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates =
        new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const idIndex: number = rows.getColumnIndex('id');
      const displayIndex: number =
        rows.getColumnIndex('displayconfig');
      const deletedIndex: number = rows.getColumnIndex(
        relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (deletedIndex >= 0 &&
          rows.getLong(deletedIndex) === 1) {
          continue;
        }
        const id: string = idIndex >= 0
          ? rows.getString(idIndex) : '';
        if (id === '') { continue; }
        const rawDisplay: string = displayIndex >= 0
          ? rows.getString(displayIndex) : '{}';
        const local: Record<string, string> =
          this.loadLocalExtension('remotehosts', id);
        const physical: Record<string, string> =
          projectRemoteHostDeviceTrust(
            this.hostExtensionFromResult(rows));
        const historical: Record<string, string> =
          extractLegacyRemoteHostDeviceTrust(rawDisplay);
        const trust: Record<string, string> =
          mergeRemoteHostDeviceTrust(
            physical, historical, local);
        // P1-4: Preserve ALL existing local extension keys (personalization, meshprofilehint,
        // peer TOTP binding, secrets, etc.) and overlay merged trust keys incrementally.
        const nextLocal: Record<string, string> = {};
        const existingLocalKeys: string[] = Object.keys(local);
        for (let keyIndex = 0; keyIndex < existingLocalKeys.length; keyIndex++) {
          const key: string = existingLocalKeys[keyIndex];
          nextLocal[key] = local[key];
        }
        if (remoteHostDeviceTrustIsMeaningful(trust)) {
          const trustKeys: string[] = Object.keys(trust);
          for (let i = 0; i < trustKeys.length; i++) {
            nextLocal[trustKeys[i]] =
              trust[trustKeys[i]];
          }
        }
        const displayPayload: RemoteHostDisplayPayload =
          decodeRemoteHostDisplayPayload(rawDisplay);
        const sanitizedDisplay: string = remoteHostDisplayConfigWithForwardFields(
          rawDisplay,
          encodeRemoteHostDisplayPayload(
            displayPayload.displayConfigJson,
            displayPayload.extension));
        const needsDisplayCleanup: boolean =
          Object.keys(historical).length > 0 &&
          sanitizedDisplay !== rawDisplay;
        const needsPhysicalCleanup: boolean =
          remoteHostDeviceTrustIsMeaningful(physical);
        const entry: Record<string, Object> = {};
        entry['id'] = id;
        entry['nextLocal'] = nextLocal;
        entry['needsCleanup'] = needsDisplayCleanup || needsPhysicalCleanup;
        entry['needsDisplayCleanup'] = needsDisplayCleanup;
        entry['sanitizedDisplay'] = sanitizedDisplay;
        trustUpdates.push(entry);
      }
    } finally {
      if (rows !== null) { rows.close(); }
    }
    try {
      this.store.beginTransaction();
      let changedRows: number = 0;
      for (let i = 0; i < trustUpdates.length; i++) {
        const id: string = trustUpdates[i]['id'] as string;
        const nextLocal: Record<string, string> = trustUpdates[i]['nextLocal'] as Record<string, string>;
        const localSaved: boolean =
          Object.keys(nextLocal).length > 0
            ? this.saveLocalExtension('remotehosts', id, nextLocal)
            : this.deleteLocalExtension('remotehosts', id);
        if (!localSaved) {
          throw new Error('device trust overlay migration failed id=' + id);
        }
        if (!(trustUpdates[i]['needsCleanup'] as boolean)) { continue; }
        const bucket: relationalStore.ValuesBucket =
          this.clearedRemoteHostDeviceTrustBucket();
        if (trustUpdates[i]['needsDisplayCleanup'] as boolean) {
          bucket['displayconfig'] = trustUpdates[i]['sanitizedDisplay'] as string;
          bucket['updatedat'] = Date.now();
        }
        const updatePredicates =
          new relationalStore.RdbPredicates('remotehosts');
        updatePredicates.equalTo('id', id);
        this.addCurrentOwnerPredicate(updatePredicates);
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, updatePredicates))) {
          throw new Error('device trust row cleanup failed id=' + id);
        }
        changedRows++;
      }
      if (changedRows > 0 &&
        !this.recordTableMutation(
          'remotehosts', 'device_trust_migration')) {
        throw new Error(
          'device trust scrub journal failed');
      }
      if (!this.writeLocalMetadata(
        DEVICE_LOCAL_HOST_TRUST_MIGRATION_KEY, '1')) {
        throw new Error(
          'device trust migration marker failed');
      }
      this.commitTrackedTransaction();
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      throw new Error(
        'device-local host trust migration failed: ' +
        safeError(err));
    }
  }

  private clearedRemoteHostDeviceTrustBucket():
    relationalStore.ValuesBucket {
    return {
      sshhostkeyalgorithm: '',
      sshhostkeyfingerprintsha256: '',
      sshhostkeyrawbase64: '',
      sshhostkeytrustedat: 0,
      sshhostkeytrustmode: 0,
      rdpcertificatefingerprintsha256: '',
      rdpcertificatesubject: '',
      rdpcertificateissuer: '',
      rdpcertificatecommonname: '',
      rdpcertificatenotbeforems: 0,
      rdpcertificatenotafterms: 0,
      rdpcertificatetrustedat: 0,
      rdpcertificatetrustmode: 0,
      rdpcertificateallowuntrustedroot: 0,
      rdpcertificateallowhostmismatch: 0,
      rdpcertificaterouteidentity: '',
      rdpgatewaycertificatefingerprintsha256: '',
      rdpgatewaycertificatesubject: '',
      rdpgatewaycertificateissuer: '',
      rdpgatewaycertificatecommonname: '',
      rdpgatewaycertificatenotbeforems: 0,
      rdpgatewaycertificatenotafterms: 0,
      rdpgatewaycertificatetrustedat: 0,
      rdpgatewaycertificatetrustmode: 0,
      rdpgatewaycertificateallowuntrustedroot: 0,
      rdpgatewaycertificateallowhostmismatch: 0,
      rdpgatewaycertificaterouteidentity: ''
    };
  }

  /**
   * Old clients can reintroduce trust fields after the one-time migration.
   * Strip those fields after every remote-host pull, but never copy them into
   * localextensions on a new device.
   *
   * @returns -1 on rollback, 0 when unchanged, or the changed row count.
   */
  private stripRemoteHostDeviceTrustAfterCloudPull(): number {
    if (!this.store) { return -1; }
    try {
      this.store.beginTransaction();
      const predicates =
        new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(predicates);
      const rows: relationalStore.ResultSet =
        this.store.querySync(predicates);
      let changedRows: number = 0;
      try {
        const idIndex: number = rows.getColumnIndex('id');
        const displayIndex: number =
          rows.getColumnIndex('displayconfig');
        const deletedIndex: number = rows.getColumnIndex(
          relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (this.rowIsCloudDeleted(rows, deletedIndex)) {
            continue;
          }
          const id: string = idIndex >= 0
            ? rows.getString(idIndex) : '';
          if (id === '') { continue; }
          const rawDisplay: string = displayIndex >= 0
            ? rows.getString(displayIndex) : '{}';
          const historical: Record<string, string> =
            extractLegacyRemoteHostDeviceTrust(rawDisplay);
          const physical: Record<string, string> =
            projectRemoteHostDeviceTrust(
              this.hostExtensionFromResult(rows));
          const displayPayload: RemoteHostDisplayPayload =
            decodeRemoteHostDisplayPayload(rawDisplay);
          const sanitizedDisplay: string =
            encodeRemoteHostDisplayPayload(
              displayPayload.displayConfigJson,
              displayPayload.extension);
          const needsDisplayCleanup: boolean =
            Object.keys(historical).length > 0 &&
            sanitizedDisplay !== rawDisplay;
          const needsPhysicalCleanup: boolean =
            remoteHostDeviceTrustIsMeaningful(physical);
          if (!needsDisplayCleanup && !needsPhysicalCleanup) {
            continue;
          }
          const bucket: relationalStore.ValuesBucket =
            this.clearedRemoteHostDeviceTrustBucket();
          if (needsDisplayCleanup) {
            bucket['displayconfig'] = sanitizedDisplay;
          }
          bucket['updatedat'] = Date.now();
          const updatePredicates =
            new relationalStore.RdbPredicates('remotehosts');
          updatePredicates.equalTo('id', id);
          this.addCurrentOwnerPredicate(updatePredicates);
          if (!rdbSingleRowAffected(
            this.store.updateSync(bucket, updatePredicates))) {
            throw new Error(
              'pulled device trust cleanup failed id=' + id);
          }
          changedRows++;
        }
      } finally {
        rows.close();
      }
      if (changedRows > 0 &&
        !this.recordTableMutation(
          'remotehosts', 'strip_remote_device_trust')) {
        throw new Error(
          'pulled device trust cleanup journal failed');
      }
      this.commitTrackedTransaction();
      return changedRows;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] pulled device trust cleanup failed: ' +
        safeError(err));
      return -1;
    }
  }

  /**
   * Old or malformed cloud rows may combine connect_time policy with stored
   * credentials. Scrub their raw columns before rowToHost can decrypt them.
   */
  private stripRemoteHostConnectTimeCredentialsFromStorage(): number {
    if (!this.store) { return -1; }
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(predicates);
      const rows: relationalStore.ResultSet = this.store.querySync(predicates);
      let changedRows: number = 0;
      const connectTimeHostIds: string[] = [];
      try {
        const idIndex: number = rows.getColumnIndex('id');
        const protocolIndex: number = rows.getColumnIndex('protocol');
        const usernameIndex: number = rows.getColumnIndex('username');
        const passwordIndex: number = rows.getColumnIndex('password');
        const passwardIndex: number = rows.getColumnIndex('passward');
        const credentialIdIndex: number = rows.getColumnIndex('rdpcredentialid');
        const displayIndex: number = rows.getColumnIndex('displayconfig');
        const deletedIndex: number = rows.getColumnIndex(
          relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (this.rowIsCloudDeleted(rows, deletedIndex)) { continue; }
          const id: string = idIndex >= 0 ? rows.getString(idIndex) : '';
          if (id === '') { continue; }
          const source: Record<string, string> = {};
          source['id'] = id;
          source['protocol'] = protocolIndex >= 0 ? rows.getString(protocolIndex) : '';
          source['username'] = usernameIndex >= 0 ? rows.getString(usernameIndex) : '';
          source['password'] = passwordIndex >= 0 ? rows.getString(passwordIndex) : '';
          source['passward'] = passwardIndex >= 0 ? rows.getString(passwardIndex) : '';
          source['rdpcredentialid'] = credentialIdIndex >= 0 ?
            rows.getString(credentialIdIndex) : '';
          source['displayconfig'] = displayIndex >= 0 ?
            rows.getString(displayIndex) : '{}';
          const sanitized: RdpConnectTimeRowSanitization =
            sanitizeRemoteHostRowForRdpCredentialPolicy(source);
          if (sanitized.connectTime && connectTimeHostIds.indexOf(id) < 0) {
            connectTimeHostIds.push(id);
          }
          if (!sanitized.changed) { continue; }
          const bucket: relationalStore.ValuesBucket = {
            username: '', password: '', passward: '', rdpcredentialid: '',
            displayconfig: sanitized.row['displayconfig'] || source['displayconfig'],
            updatedat: Date.now()
          };
          const updatePredicates = new relationalStore.RdbPredicates('remotehosts');
          updatePredicates.equalTo('id', id);
          this.addCurrentOwnerPredicate(updatePredicates);
          if (!rdbSingleRowAffected(this.store.updateSync(bucket, updatePredicates))) {
            throw new Error('connect_time credential scrub failed id=' + id);
          }
          changedRows++;
        }
      } finally {
        rows.close();
      }
      if (connectTimeHostIds.length > 0) {
        const extensionPredicates =
          new relationalStore.RdbPredicates('localextensions');
        extensionPredicates.equalTo('tablename', 'remotehosts');
        const extensionRows: relationalStore.ResultSet =
          this.store.querySync(extensionPredicates);
        try {
          const extensionIdIndex: number = extensionRows.getColumnIndex('id');
          const extensionRecordIdIndex: number =
            extensionRows.getColumnIndex('recordid');
          const extensionPayloadIndex: number =
            extensionRows.getColumnIndex('payload');
          while (extensionRows.goToNextRow()) {
            const extensionId: string = extensionIdIndex >= 0 ?
              extensionRows.getString(extensionIdIndex) : '';
            const recordId: string = extensionRecordIdIndex >= 0 ?
              extensionRows.getString(extensionRecordIdIndex) : '';
            if (extensionId === '' ||
              connectTimeHostIds.indexOf(recordId) < 0) {
              continue;
            }
            const extensionSource: Record<string, string> = {};
            extensionSource['id'] = extensionId;
            extensionSource['tablename'] = 'remotehosts';
            extensionSource['recordid'] = recordId;
            extensionSource['payload'] = extensionPayloadIndex >= 0 ?
              extensionRows.getString(extensionPayloadIndex) : '{}';
            const safeExtension: RdpConnectTimeRowSanitization =
              sanitizeRemoteHostExtensionForRdpCredentialPolicy(
                extensionSource, connectTimeHostIds);
            if (!safeExtension.changed) { continue; }
            const extensionBucket: relationalStore.ValuesBucket = {
              payload: safeExtension.row['payload'] || '{}',
              updatedat: Date.now()
            };
            const updateExtension =
              new relationalStore.RdbPredicates('localextensions');
            updateExtension.equalTo('id', extensionId);
            if (!rdbSingleRowAffected(
              this.store.updateSync(extensionBucket, updateExtension))) {
              throw new Error(
                'connect_time extension credential scrub failed id=' + recordId);
            }
            changedRows++;
          }
        } finally {
          extensionRows.close();
        }
      }
      if (changedRows > 0 && !this.recordTableMutation(
        'remotehosts', 'strip_connect_time_credentials')) {
        throw new Error('connect_time credential scrub journal failed');
      }
      this.commitTrackedTransaction();
      return changedRows;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] connect_time credential scrub failed: ' + safeError(err));
      return -1;
    }
  }

  /** 写入一项允许跨设备使用的个性化设置，并在本地写成功后立即推送独立云表。 */
  upsertUserSetting(key: string, value: CloudUserSettingValue): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(key, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(key, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!cloudUserSettingIsSyncable(key)) {
      return this.setLastMutation(DataMutationResult.failure(key, 'unchanged', '该设置不参与云同步'));
    }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const bucket: relationalStore.ValuesBucket = {};
      bucket['id'] = 'setting:' + key;
      bucket['userid'] = this.currentOwnerScopeId();
      bucket['key'] = key;
      bucket['value'] = JSON.stringify(value);
      const settingRow: Record<string, string> = {};
      settingRow['id'] = 'setting:' + key;
      settingRow['key'] = key;
      settingRow['value'] = JSON.stringify(value);
      settingRow['updatedat'] = Date.now().toString();
      bucket['payload'] = encodeUserSettingsPayload([settingRow]);
      bucket['schemaversion'] = 1;
      bucket['updatedat'] = Date.now();
      if (!rdbInsertSucceeded(this.store.insertSync('usersettings', this.cloudBucket('usersettings', bucket),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        code = 'local_write_failed'; throw new Error('usersettings upsert failed');
      }
      if (!this.recordLocalMutation('usersettings', key, 'upsert')) {
        code = 'journal_write_failed'; throw new Error('usersettings journal failed');
      }
      this.commitTrackedTransaction();
      this.setLastMutation(DataMutationResult.success(key));
      this.pushTable('usersettings');
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] upsertUserSetting 失败: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(key, code as 'local_write_failed' |
        'journal_write_failed', '设置保存未完成'));
    }
  }

  /**
   * Atomically writes multiple syncable `usersettings` keys in a single SQLite transaction (P2-12).
   * Several keys commit together.
   */
  upsertUserSettingsBatch(entries: Array<[string, CloudUserSettingValue]>): boolean {
    if (entries.length === 0) { return true; }
    const firstKey: string = entries[0][0];
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(firstKey, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(firstKey, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    for (let i = 0; i < entries.length; i++) {
      if (!cloudUserSettingIsSyncable(entries[i][0])) {
        return this.setLastMutation(DataMutationResult.failure(entries[i][0], 'unchanged', '该设置不参与云同步'));
      }
    }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const failure = this.writeUserSettingsBatchRows(this.store, this.currentOwnerScopeId(), entries);
      if (failure !== '') { code = failure; throw new Error('usersettings batch write failed'); }
      this.commitTrackedTransaction();
      this.setLastMutation(DataMutationResult.success(firstKey));
      this.pushTable('usersettings');
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] upsertUserSettingsBatch 失败: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(firstKey, code as 'local_write_failed' |
        'journal_write_failed', '设置保存未完成'));
    }
  }

  private writeUserSettingsBatchRows(store: relationalStore.RdbStore, owner: string,
    entries: Array<[string, CloudUserSettingValue]>): '' | 'local_write_failed' | 'journal_write_failed' {
    const now: number = Date.now();
    for (let i = 0; i < entries.length; i++) {
      const key: string = entries[i][0];
      const value: CloudUserSettingValue = entries[i][1];
      const serializedValue: string = JSON.stringify(value);
      const bucket: relationalStore.ValuesBucket = {};
      bucket['id'] = 'setting:' + key;
      bucket['userid'] = owner;
      bucket['key'] = key;
      bucket['value'] = serializedValue;
      const settingRow: Record<string, string> = {};
      settingRow['id'] = 'setting:' + key;
      settingRow['key'] = key;
      settingRow['value'] = serializedValue;
      settingRow['updatedat'] = now.toString();
      bucket['payload'] = encodeUserSettingsPayload([settingRow]);
      bucket['schemaversion'] = 1;
      bucket['updatedat'] = now;
      if (!rdbInsertSucceeded(store.insertSync('usersettings', this.cloudBucket('usersettings', bucket),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        return 'local_write_failed';
      }
      if (!this.recordLocalMutation('usersettings', key, 'upsert')) {
        return 'journal_write_failed';
      }
    }
    return '';
  }

  /** 获取已由云端同步到本地 RDB 的可信个性化设置。 */
  loadUserSettings(): Record<string, CloudUserSettingValue> {
    const result: Record<string, CloudUserSettingValue> = {};
    if (!this.store) { return result; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('usersettings');
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const payloadIndex: number = rows.getColumnIndex('payload');
      const idIndex: number = rows.getColumnIndex('id');
      const userIdIndex: number = rows.getColumnIndex('userid');
      const updatedAtIndex: number = rows.getColumnIndex('updatedat');
      const keyIndex: number = rows.getColumnIndex('key');
      const valueIndex: number = rows.getColumnIndex('value');
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) { continue; }
        // P1-5: Cloud-synced payload is authoritative over legacy key/value columns
        // so cloud updates are never shadowed by stale pre-migration column values.
        const rawPayload: string = payloadIndex >= 0 && !rows.isColumnNull(payloadIndex)
          ? rows.getString(payloadIndex).trim() : '';
        let payloadHandled: boolean = false;
        if (rawPayload !== '') {
          const cloudSettingRow: Record<string, string> = {};
          cloudSettingRow['id'] = idIndex >= 0 && !rows.isColumnNull(idIndex) ? rows.getString(idIndex) : '';
          cloudSettingRow['userid'] = userIdIndex >= 0 && !rows.isColumnNull(userIdIndex) ? rows.getString(userIdIndex) : '';
          cloudSettingRow['payload'] = rawPayload;
          cloudSettingRow['updatedat'] = updatedAtIndex >= 0 && !rows.isColumnNull(updatedAtIndex)
            ? rows.getString(updatedAtIndex) : '0';
          let cloudRows: Array<Record<string, string>> = [];
          try {
            cloudRows = decodeUserSettingsPayload(cloudSettingRow);
          } catch (_rowError) {
            hilog.warn(0x0001, 'CloudSync', '[CloudStore] ignored malformed settings payload id=' + cloudSettingRow['id']);
            continue;
          }
          if (cloudRows.length > 0) {
            payloadHandled = true;
            for (let i = 0; i < cloudRows.length; i++) {
              const payloadKey: string = cloudRows[i]['key'] || '';
              if (!cloudUserSettingIsSyncable(payloadKey)) { continue; }
              try {
                const payloadValue: CloudUserSettingValue = JSON.parse(cloudRows[i]['value']) as CloudUserSettingValue;
                if (typeof payloadValue === 'string' || typeof payloadValue === 'number' || typeof payloadValue === 'boolean') {
                  result[payloadKey] = payloadValue;
                }
              } catch (_rowError) {
                hilog.warn(0x0001, 'CloudSync', '[CloudStore] ignored malformed settings payload key=' + payloadKey);
              }
            }
          }
        }
        if (payloadHandled) { continue; }
        const key: string = keyIndex >= 0 && !rows.isColumnNull(keyIndex) ? rows.getString(keyIndex) : '';
        if (key !== '' && cloudUserSettingIsSyncable(key) && valueIndex >= 0) {
          try {
            if (!rows.isColumnNull(valueIndex)) {
              const parsed: CloudUserSettingValue = JSON.parse(rows.getString(valueIndex)) as CloudUserSettingValue;
              if (typeof parsed === 'string' || typeof parsed === 'number' || typeof parsed === 'boolean') {
                result[key] = parsed;
              }
            }
          } catch (_rowError) {
            hilog.warn(0x0001, 'CloudSync', '[CloudStore] ignored malformed legacy setting row key=' + key);
          }
        }
      }
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] loadUserSettings 失败: ' + safeError(err));
    } finally {
      if (rows !== null) { rows.close(); }
    }
    return result;
  }

  /** 暴露 RDB 实例 (供 DataCrypto 使用) */
  getStore(): relationalStore.RdbStore | null {
    return this.store;
  }

  // ==================== Crypto Params (加密参数存储) ====================

  /** 获取密码学参数 (盐值 + 验证器) */
  getCryptoParams(): Record<string, string> | null {
    return DataCrypto.getInstance().getCryptoParams();
  }

  private readCryptoParamStateForCurrentStore(key: string): CloudMetadataReadResult {
    return this.readCryptoParamStateFromStore(this.store, this.currentOwnerScopeId(), key);
  }

  private readCryptoParamStateFromStore(store: relationalStore.RdbStore | null,
    ownerScopeId: string, key: string): CloudMetadataReadResult {
    if (store === null) { return { state: 'error', value: '' }; }
    const id: string = cryptoParamCloudRecordId(ownerScopeId, key);
    if (id === '') { return { state: 'error', value: '' }; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('cryptoparams');
      predicates.equalTo('id', id);
      predicates.equalTo('key', key);
      rows = store.querySync(predicates);
      const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const valueIndex: number = rows.getColumnIndex('value');
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, deletedIndex)) { continue; }
        return { state: 'present', value: valueIndex >= 0 ? rows.getString(valueIndex) : '' };
      }
      return { state: 'absent', value: '' };
    } catch (_e) {
      return { state: 'error', value: '' };
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private readCryptoParamForCurrentStore(key: string): string {
    const read: CloudMetadataReadResult = this.readCryptoParamStateForCurrentStore(key);
    return read.state === 'present' ? read.value : '';
  }

  readCryptoParamState(
    key: string, lease: AccountSessionLease | null
  ): CloudMetadataReadResult {
    if (lease === null || !this.isLeaseCurrent(lease)) {
      return { state: 'error', value: '' };
    }
    return this.readCryptoParamStateForCurrentStore(key);
  }

  readCryptoParam(
    key: string, lease: AccountSessionLease | null
  ): string {
    if (lease === null || !this.isLeaseCurrent(lease)) { return ''; }
    return this.readCryptoParamForCurrentStore(key);
  }

  private cryptoLeaseIsCurrent(
    lease: AccountSessionLease | null
  ): boolean {
    return lease !== null && this.isLeaseCurrent(lease);
  }

  /**
   * Crypto lifecycle transitions own the physical account store exclusively.
   * API 23 has no cloud-sync cancellation primitive, so the only safe entry is
   * to stop accepting work and wait for the current queue to reach a terminal
   * state before permitting the matching lease to mutate encrypted rows.
   */
  async beginExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null,
    timeoutMs: number = 15000
  ): Promise<boolean> {
    return await this.cryptoLifecycle.beginExclusiveCryptoLifecycle(lease, timeoutMs);
  }

  endExclusiveCryptoLifecycle(
    lease: AccountSessionLease | null
  ): boolean {
    return this.cryptoLifecycle.endExclusiveCryptoLifecycle(lease);
  }

  /** Lets a pending migration start after queued sync work, without refusing any of it. */
  async waitForCloudSyncIdle(
    lease: AccountSessionLease | null, timeoutMs: number
  ): Promise<boolean> {
    if (lease === null) { return false; }
    return await CloudSyncCoordinator.getInstance().waitForIdle(lease, timeoutMs);
  }

  beginCryptoConfiguration(
    lease: AccountSessionLease | null
  ): string {
    return this.cryptoLifecycle.beginCryptoConfiguration(lease);
  }

  abortCryptoLifecycle(
    transactionId: string,
    lease: AccountSessionLease | null,
    failure: string
  ): void {
    this.cryptoLifecycle.abortCryptoLifecycle(transactionId, lease, failure);
  }

  markCryptoUnlocked(lease: AccountSessionLease | null): boolean {
    return this.cryptoLifecycle.markCryptoUnlocked(lease);
  }

  markCryptoLocked(lease: AccountSessionLease | null): boolean {
    return this.cryptoLifecycle.markCryptoLocked(lease);
  }

  /** Current VNC generation. Missing legacy markers intentionally mean epoch 0. */
  getVncResetEpoch(): number {
    return this.readVncResetEpoch();
  }

  private readVncResetEpoch(readScope: ScopedRdbRead | null = null): number {
    const value: string = readScope === null ? this.readCryptoParamForCurrentStore(VNC_RESET_EPOCH_KEY) :
      this.readCryptoParamStateFromStore(readScope.store, readScope.ownerScopeId, VNC_RESET_EPOCH_KEY).value;
    return vncRecordReadResetEpoch(value);
  }

  private ensureVncResetEpochAtLeast(minimum: number): boolean {
    if (!this.store) { return false; }
    const epochRead: CloudMetadataReadResult =
      this.readCryptoParamStateForCurrentStore(VNC_RESET_EPOCH_KEY);
    if (epochRead.state === 'error') { return false; }
    const current: number = this.readVncResetEpoch();
    if (current >= minimum) { return true; }
    const bucket: relationalStore.ValuesBucket =
      this.cryptoParamBucket(VNC_RESET_EPOCH_KEY, minimum.toString());
    if (!rdbInsertSucceeded(this.store.insertSync('cryptoparams', bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
      return false;
    }
    return this.recordTableMutation('cryptoparams', 'preserve_vnc_reset_epoch');
  }

  /** 读取当前加密状态 */
  getCryptoStatus(): string {
    return this.cryptoLifecycle.getCryptoStatus();
  }

  /**
   * Upgrades every account-owned sensitive value in one RDB transaction.
   * Unknown/damaged envelopes, context mismatches and journal failures abort
   * the entire migration; no partially encrypted account is committed.
   */
  migrateAllDataToScopedV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null
  ): number {
    return this.cryptoLifecycle.migrateAllDataToScopedV3(crypto, lease);
  }

  /**
   * Commits KDF metadata and every encrypted business row together. The
   * candidate DEK exists only in DataCrypto memory and is discarded if this
   * transaction rolls back.
   */
  /** DataCrypto.changeMasterPassword's single transaction (DAT-08); see CryptoLifecycleExecutor. */
  changeMasterPasswordCryptoV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    rotation: CryptoPasswordRotation,
    newKey: Uint8Array,
    clearUndecryptable: boolean,
    installKey: () => void,
    stageId: string
  ): number {
    return this.cryptoLifecycle.changeMasterPasswordV3(
      crypto, lease, rotation, newKey, clearUndecryptable, installKey, stageId);
  }

  /** True once when this start found a master password change that never committed. */
  consumeInterruptedMasterPasswordChange(): boolean {
    return this.cryptoLifecycle.consumeInterruptedPasswordChange();
  }

  /** How the held cloud parameters relate to this device's; 'unrelated' when nothing is held. */
  cryptoContractConflictRelation(): CryptoContractRotationRelation {
    const remote: Array<Record<string, string>> = this.withheldCryptoContractRows();
    if (remote.length === 0) { return 'unrelated'; }
    try {
      return cryptoContractRotationRelation(this.exportTableRows('cryptoparams', true), remote);
    } catch (_error) {
      return 'unrelated';
    }
  }

  configureCryptoV3(
    salt: string,
    verifier: string,
    kdfVersion: number,
    kdfIterations: number,
    keyVersion: number,
    verifierVersion: number,
    crypto: DataCrypto,
    transactionId: string,
    lease: AccountSessionLease | null
  ): number {
    return this.cryptoLifecycle.configureCryptoV3(salt, verifier, kdfVersion, kdfIterations,
      keyVersion, verifierVersion, crypto, transactionId, lease);
  }

  private remoteHostOwnedByCurrentScope(recordId: string): boolean {
    if (!this.store || recordId === '') { return false; }
    const predicates = new relationalStore.RdbPredicates('remotehosts');
    predicates.equalTo('id', recordId);
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    try {
      return rows.goToFirstRow();
    } finally {
      rows.close();
    }
  }

  /** Caller owns the active RDB transaction. P2-6: strictly scopes remotehosts extensions to current owner. */
  private localExtensionInMigrationScope(table: string, recordId: string,
    source: Record<string, string>): boolean {
    if (table === DYNAMIC_LAN_HOST_EXTENSION_TABLE) {
      return source['ownerid'] === this.currentOwnerScopeId();
    }
    if (table === RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
      return this.rdpRestrictedAdminSecretOwnedByCurrentScope(recordId);
    }
    if (table === 'remotehosts') {
      return this.remoteHostOwnedByCurrentScope(recordId);
    }
    return false;
  }

  /**
   * Read-only: whether migrateAllDataToScopedV3 would rewrite anything, so an
   * ordinary unlock leaves cloud sync alone. A failed scan answers true because
   * the migration itself decides safely.
   */
  cryptoMigrationPending(lease: AccountSessionLease | null): boolean {
    this.cryptoMigrationSkippedRecords = 0;
    if (!this.store || !this.cryptoLeaseIsCurrent(lease)) { return false; }
    try {
      return this.legacyHostPasswordsNeedCryptoMigration() ||
        this.scalarFieldsNeedCryptoMigration('remotehosts',
          ['passward', 'sshkeydata', 'sshkeypassphrase']) ||
        this.scalarFieldsNeedCryptoMigration('rdpcredentials', ['password']) ||
        this.scalarFieldsNeedCryptoMigration('sshkeys', ['privatekey']) ||
        this.scalarFieldsNeedCryptoMigration('totpentries', ['secret']) ||
        this.scalarFieldsNeedCryptoMigration('rustdeskrelays', ['apipassword', 'key']) ||
        this.relayAccountsNeedCryptoMigration() ||
        this.localExtensionsNeedCryptoMigration() ||
        this.vncSecretsNeedCryptoMigration();
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        '[cryptoMigrationPending] scan failed: ' + safeError(err));
      return true;
    }
  }

  /** Unreadable values are skipped by the migration, so they are never pending. */
  private cryptoValueIsMigratable(value: string): boolean {
    if (!cryptoEnvelopeNeedsMigrationToV3(value)) { return false; }
    if (!DataCrypto.getInstance().isEncrypted(value)) { return true; }
    try {
      DataCrypto.getInstance().decrypt(value);
      return true;
    } catch (_e) {
      return false;
    }
  }

  private legacyHostPasswordsNeedCryptoMigration(): boolean {
    if (!this.store) { return false; }
    const predicates = new relationalStore.RdbPredicates('remotehosts');
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const index: number = rows.getColumnIndex('password');
        if (index < 0 || rows.isColumnNull(index) || rows.getString(index) === '') {
          continue;
        }
        const canonicalIndex: number = rows.getColumnIndex('passward');
        try {
          this.migratedHostPassword(DataCrypto.getInstance(),
            rows.getString(rows.getColumnIndex('id')),
            canonicalIndex >= 0 && !rows.isColumnNull(canonicalIndex)
              ? rows.getString(canonicalIndex) : '',
            rows.getString(index));
          return true;
        } catch (_e) {
          continue; // The migration skips it too; retrying every unlock changes nothing.
        }
      }
    } finally {
      rows.close();
    }
    return false;
  }

  private scalarFieldsNeedCryptoMigration(table: string, fields: string[]): boolean {
    if (!this.store) { return false; }
    const predicates = new relationalStore.RdbPredicates(table);
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        for (let i = 0; i < fields.length; i++) {
          const index: number = rows.getColumnIndex(fields[i]);
          if (index >= 0 && !rows.isColumnNull(index) &&
            this.cryptoValueIsMigratable(rows.getString(index))) {
            return true;
          }
        }
      }
    } finally {
      rows.close();
    }
    return false;
  }

  private relayAccountsNeedCryptoMigration(): boolean {
    if (!this.store) { return false; }
    const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const index: number = rows.getColumnIndex('accountsjson');
        if (index < 0 || rows.isColumnNull(index)) { continue; }
        const value: string = rows.getString(index);
        if (value === '') { continue; }
        let accounts: Array<RustDeskAccountJSON | null> = [];
        try {
          accounts = JSON.parse(value) as Array<RustDeskAccountJSON | null>;
        } catch (_e) {
          continue; // The migration skips it too; retrying every unlock changes nothing.
        }
        if (!Array.isArray(accounts)) { continue; }
        for (let i = 0; i < accounts.length; i++) {
          const account: RustDeskAccountJSON | null = accounts[i];
          const password: string | undefined = account?.password;
          if (typeof password === 'string' && this.cryptoValueIsMigratable(password)) {
            return true;
          }
        }
      }
    } finally {
      rows.close();
    }
    return false;
  }

  private localExtensionsNeedCryptoMigration(): boolean {
    if (!this.store) { return false; }
    const rows: relationalStore.ResultSet = this.store.querySync(
      new relationalStore.RdbPredicates('localextensions'));
    try {
      while (rows.goToNextRow()) {
        const table: string = rows.getString(rows.getColumnIndex('tablename'));
        const recordId: string = rows.getString(rows.getColumnIndex('recordid'));
        const payload: string = rows.getString(rows.getColumnIndex('payload'));
        if (recordId === '' || payload === '') { continue; }
        if (table !== 'remotehosts' && table !== DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
          table !== RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
          continue;
        }
        let source: Record<string, string> = {};
        try {
          source = JSON.parse(payload) as Record<string, string>;
        } catch (_e) {
          continue; // The migration skips it too; retrying every unlock changes nothing.
        }
        if (!this.localExtensionInMigrationScope(table, recordId, source)) {
          continue;
        }
        const keys: string[] = Object.keys(source);
        for (let i = 0; i < keys.length; i++) {
          if (table === 'remotehosts' && keys[i] === 'password') { return true; }
          if (localExtensionKeyIsSensitive(table, keys[i]) &&
            this.cryptoValueIsMigratable(source[keys[i]])) {
            return true;
          }
        }
      }
    } finally {
      rows.close();
    }
    return false;
  }

  private vncSecretIsMigratable(record: VncRecord): boolean {
    const crypto: DataCrypto = DataCrypto.getInstance();
    const storageMode: string = vncSecretStorageModeFromPayload(record.payload);
    try {
      let plaintext: string;
      if (storageMode === 'encrypted_v2') {
        plaintext = crypto.decryptLegacyVncFieldV2('remotedesktop|vnc',
          VNC_CLOUD_TABLE, record.id, 'ciphertext', record.ciphertext);
      } else if (storageMode === 'plain_explicit_v1') {
        plaintext = decodePlainVncSecret(record.ciphertext) || '';
      } else {
        plaintext = crypto.decrypt(record.ciphertext);
      }
      return plaintext !== '' && vncPayloadObject(record.payload) !== null;
    } catch (_e) {
      return false;
    }
  }

  private vncSecretsNeedCryptoMigration(): boolean {
    if (!this.store) { return false; }
    const tables: string[] =
      [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE, LEGACY_VNC_CLOUD_TABLE];
    for (let t = 0; t < tables.length; t++) {
      let rows: relationalStore.ResultSet;
      try {
        const predicates = new relationalStore.RdbPredicates(tables[t]);
        this.addCurrentOwnerPredicate(predicates);
        rows = this.store.querySync(predicates);
      } catch (err) {
        if (tables[t] === LEGACY_VNC_CLOUD_TABLE) { continue; }
        throw new Error('VNC scan table unavailable: ' + safeError(err));
      }
      try {
        const deletedIndex: number =
          rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (deletedIndex >= 0 && rows.getLong(deletedIndex) === 1) { continue; }
          const record: VncRecord = this.vncRecordFromResult(rows);
          if (record.recordType === 'secret' && record.ciphertext !== '' &&
            vncSecretStorageModeFromPayload(record.payload) !== 'encrypted_v3' &&
            this.vncSecretIsMigratable(record)) {
            return true;
          }
        }
      } finally {
        rows.close();
      }
    }
    return false;
  }

  private migrateAllDataToScopedV3InTransaction(
    crypto: DataCrypto, changedTables: string[]
  ): number {
    this.cryptoMigrationSkippedRecords = 0;
    let count: number = 0;
    count += this.migrateLegacyHostPasswordToScopedV3(
      crypto, changedTables);
    count += this.migrateScalarTableToScopedV3(
      crypto, 'remotehosts',
      ['passward', 'sshkeydata', 'sshkeypassphrase'],
      changedTables);
    count += this.migrateScalarTableToScopedV3(
      crypto, 'rdpcredentials', ['password'], changedTables);
    count += this.migrateScalarTableToScopedV3(
      crypto, 'sshkeys', ['privatekey'], changedTables);
    count += this.migrateScalarTableToScopedV3(
      crypto, 'totpentries', ['secret'], changedTables);
    count += this.migrateScalarTableToScopedV3(
      crypto, 'rustdeskrelays', ['apipassword', 'key'], changedTables);
    count += this.migrateRelayAccountsToScopedV3(crypto, changedTables);
    count += this.migrateLocalExtensionSecretsToScopedV3(crypto);
    count += this.migrateVncSecretsToV3(crypto, changedTables);
    return count;
  }

  /**
   * The canonical value when the retired shadow may go; throws when the value
   * that would replace the shadow cannot be read, so the only good copy survives.
   */
  private migratedHostPassword(crypto: DataCrypto, id: string,
    canonical: string, legacy: string): string {
    return crypto.migrateValueToScopedV3(
      this.currentOwnerScopeId(), 'remotehosts', id, 'passward',
      canonical !== '' ? canonical : legacy, this.readVncResetEpoch());
  }

  /** Records the latest migration left untouched because they cannot be read. */
  lastCryptoMigrationSkippedRecords(): number {
    return this.cryptoMigrationSkippedRecords;
  }

  /**
   * One unreadable record must not hold back the others or the transaction: its
   * bytes stay as they are. Only conversion is covered; a failed database write
   * still rolls everything back.
   */
  private skipCryptoMigrationRecord(table: string, err: Object): void {
    this.cryptoMigrationSkippedRecords++;
    hilog.warn(0x0001, 'CloudSync', '[cryptoMigration] skipped record table=' + table +
      ' reason=' + cryptoFailureReason(safeError(err)).toString());
  }

  /** Runs only inside migrateAllDataToScopedV3's active transaction. */
  private migrateLegacyHostPasswordToScopedV3(
    crypto: DataCrypto, changedTables: string[]
  ): number {
    if (!this.store) { throw new Error('host migration store unavailable'); }
    const predicates = new relationalStore.RdbPredicates('remotehosts');
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    let count: number = 0;
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const id: string = rows.getString(rows.getColumnIndex('id'));
        const canonicalIndex: number = rows.getColumnIndex('passward');
        const legacyIndex: number = rows.getColumnIndex('password');
        if (id === '' || legacyIndex < 0 || rows.isColumnNull(legacyIndex)) {
          continue;
        }
        const legacy: string = rows.getString(legacyIndex);
        if (legacy === '') { continue; }
        const canonical: string = canonicalIndex >= 0 &&
          !rows.isColumnNull(canonicalIndex)
          ? rows.getString(canonicalIndex) : '';
        const bucket: relationalStore.ValuesBucket = { password: '' };
        try {
          const migrated: string =
            this.migratedHostPassword(crypto, id, canonical, legacy);
          if (canonical === '') { bucket['passward'] = migrated; }
        } catch (err) {
          this.skipCryptoMigrationRecord('remotehosts', err as Object);
          continue;
        }
        const updatePredicates =
          new relationalStore.RdbPredicates('remotehosts');
        updatePredicates.equalTo('id', id);
        this.addCurrentOwnerPredicate(updatePredicates);
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, updatePredicates))) {
          throw new Error('legacy host password migration failed: ' + id);
        }
        if (!this.recordLocalMutation(
          'remotehosts', id, 'crypto_migrate_v3')) {
          throw new Error(
            'legacy host password migration journal failed: ' + id);
        }
        this.rememberChangedTable(changedTables, 'remotehosts');
        count++;
      }
    } finally {
      rows.close();
    }
    return count;
  }

  private rememberChangedTable(tables: string[], table: string): void {
    if (tables.indexOf(table) < 0) { tables.push(table); }
  }

  /** Runs only inside migrateAllDataToScopedV3's active transaction. */
  private migrateScalarTableToScopedV3(crypto: DataCrypto, table: string,
    fields: string[], changedTables: string[]): number {
    if (!this.store) { throw new Error('crypto migration store unavailable'); }
    const predicates = new relationalStore.RdbPredicates(table);
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    let count: number = 0;
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const id: string = rows.getString(rows.getColumnIndex('id'));
        if (id === '') {
          this.skipCryptoMigrationRecord(table, new Error('record identity'));
          continue;
        }
        const bucket: relationalStore.ValuesBucket = {};
        let changed: boolean = false;
        for (let i = 0; i < fields.length; i++) {
          const field: string = fields[i];
          const index: number = rows.getColumnIndex(field);
          if (index < 0 || rows.isColumnNull(index)) { continue; }
          const value: string = rows.getString(index);
          if (value === '') { continue; }
          // Per field: plaintext beside a damaged value must not stay in the clear.
          try {
            const next: string = crypto.migrateValueToScopedV3(
              this.currentOwnerScopeId(), table, id, field, value,
              this.readVncResetEpoch());
            if (next !== value) {
              bucket[field] = next;
              changed = true;
            }
          } catch (err) {
            this.skipCryptoMigrationRecord(table, err as Object);
          }
        }
        if (!changed) { continue; }
        const updatePredicates = new relationalStore.RdbPredicates(table);
        updatePredicates.equalTo('id', id);
        this.addCurrentOwnerPredicate(updatePredicates);
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, updatePredicates))) {
          throw new Error('crypto migration update failed: ' + table + '/' + id);
        }
        if (!this.recordLocalMutation(table, id, 'crypto_migrate_v3')) {
          throw new Error('crypto migration journal failed: ' + table + '/' + id);
        }
        this.rememberChangedTable(changedTables, table);
        count++;
      }
    } finally {
      rows.close();
    }
    return count;
  }

  /** Runs only inside migrateAllDataToScopedV3's active transaction. */
  private migrateRelayAccountsToScopedV3(
    crypto: DataCrypto, changedTables: string[]): number {
    if (!this.store) { throw new Error('relay migration store unavailable'); }
    const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    let count: number = 0;
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const id: string = rows.getString(rows.getColumnIndex('id'));
        const index: number = rows.getColumnIndex('accountsjson');
        if (id === '' || index < 0 || rows.isColumnNull(index)) { continue; }
        const value: string = rows.getString(index);
        if (value === '') { continue; }
        let accounts: Array<RustDeskAccountJSON | null> = [];
        let changed: boolean = false;
        try {
          accounts = JSON.parse(value) as Array<RustDeskAccountJSON | null>;
        } catch (err) {
          this.skipCryptoMigrationRecord('rustdeskrelays', err as Object);
          continue;
        }
        if (!Array.isArray(accounts)) {
          this.skipCryptoMigrationRecord('rustdeskrelays', new Error('invalid relay accounts'));
          continue;
        }
        for (let i = 0; i < accounts.length; i++) {
          const account: RustDeskAccountJSON | null = accounts[i];
          if (account === null || typeof account !== 'object' || Array.isArray(account)) {
            this.skipCryptoMigrationRecord('rustdeskrelays', new Error('invalid relay account'));
            continue;
          }
          const password: string = account.password;
          if (typeof password !== 'string') {
            if (password !== undefined) {
              this.skipCryptoMigrationRecord('rustdeskrelays', new Error('invalid relay account password'));
            }
            continue;
          }
          if (password === '') { continue; }
          const accountId: string = account.id || util.generateRandomUUID();
          try {
            const next: string = crypto.migrateValueToScopedV3(
              this.currentOwnerScopeId(), 'rustdeskrelays', id, 'accounts/' + accountId + '/password',
              password, this.readVncResetEpoch());
            if (next !== password) {
              account.id = accountId;
              account.password = next;
              changed = true;
            }
          } catch (err) {
            this.skipCryptoMigrationRecord('rustdeskrelays', err as Object);
          }
        }
        if (!changed) { continue; }
        const bucket: relationalStore.ValuesBucket = {
          accountsjson: JSON.stringify(accounts),
          updatedat: Date.now()
        };
        const updatePredicates =
          new relationalStore.RdbPredicates('rustdeskrelays');
        updatePredicates.equalTo('id', id);
        this.addCurrentOwnerPredicate(updatePredicates);
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, updatePredicates))) {
          throw new Error('relay accounts migration update failed: ' + id);
        }
        if (!this.recordLocalMutation(
          'rustdeskrelays', id, 'crypto_migrate_v3')) {
          throw new Error('relay accounts migration journal failed: ' + id);
        }
        this.rememberChangedTable(changedTables, 'rustdeskrelays');
        count++;
      }
    } finally {
      rows.close();
    }
    return count;
  }

  /** Runs only inside migrateAllDataToScopedV3's active transaction. */
  private migrateLocalExtensionSecretsToScopedV3(
    crypto: DataCrypto
  ): number {
    if (!this.store) {
      throw new Error('local extension migration store unavailable');
    }
    const rows: relationalStore.ResultSet = this.store.querySync(
      new relationalStore.RdbPredicates('localextensions'));
    let count: number = 0;
    try {
      while (rows.goToNextRow()) {
        const id: string = rows.getString(rows.getColumnIndex('id'));
        const table: string =
          rows.getString(rows.getColumnIndex('tablename'));
        const recordId: string =
          rows.getString(rows.getColumnIndex('recordid'));
        const payload: string =
          rows.getString(rows.getColumnIndex('payload'));
        if (id === '' || recordId === '' || payload === '') { continue; }
        if (table !== 'remotehosts' && table !== DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
          table !== RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
          continue;
        }
        const next: Record<string, string> = {};
        let changed: boolean = false;
        try {
          const source: Record<string, string> =
            JSON.parse(payload) as Record<string, string>;
          if (!this.localExtensionInMigrationScope(table, recordId, source)) {
            continue;
          }
          const keys: string[] = Object.keys(source);
          for (let i = 0; i < keys.length; i++) {
            const key: string = keys[i];
            const value: string = source[key];
            if (table === 'remotehosts' && key === 'password') {
              changed = true;
              continue;
            }
            const sensitive: boolean = localExtensionKeyIsSensitive(table, key);
            if (!sensitive || value === '') {
              next[key] = value;
              continue;
            }
            let aadTable: string = RDP_RESTRICTED_ADMIN_SECRET_TABLE;
            if (table === 'remotehosts') { aadTable = 'localextensions/remotehosts'; }
            if (table === DYNAMIC_LAN_HOST_EXTENSION_TABLE) {
              aadTable = DYNAMIC_LAN_HOST_AAD_TABLE;
            }
            try {
              next[key] = crypto.migrateValueToScopedV3(
                this.currentOwnerScopeId(), aadTable, recordId, key, value,
                this.readVncResetEpoch());
              changed = changed || next[key] !== value;
            } catch (err) {
              if (table === 'remotehosts' && key === 'sshkeypassphrase' && value.startsWith('3:')) {
                try {
                  const plainPass: string = crypto.decryptScopedOrLegacy(
                    this.currentOwnerScopeId(), 'remotehosts', recordId, key, value,
                    this.readVncResetEpoch());
                  next[key] = crypto.encryptScoped(
                    this.currentOwnerScopeId(), aadTable, recordId, key, plainPass,
                    this.readVncResetEpoch());
                  changed = true;
                  continue;
                } catch (_fallbackError) {
                  // The canonical failure below controls migration; never
                  // overwrite the original value when the fallback fails.
                  hilog.warn(0x0001, 'CloudSync', 'E_LEGACY_EXTENSION_SECRET_CONTEXT_UNREADABLE');
                }
              }
              next[key] = value;
              this.skipCryptoMigrationRecord('localextensions', err as Object);
            }
          }
        } catch (err) {
          this.skipCryptoMigrationRecord('localextensions', err as Object);
          continue;
        }
        if (!changed) { continue; }
        const bucket: relationalStore.ValuesBucket = {
          payload: JSON.stringify(next),
          updatedat: Date.now()
        };
        const updatePredicates =
          new relationalStore.RdbPredicates('localextensions');
        updatePredicates.equalTo('id', id);
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, updatePredicates))) {
          throw new Error('local extension migration failed: ' + id);
        }
        count++;
      }
    } finally {
      rows.close();
    }
    return count;
  }

  /** Runs only inside migrateAllDataToScopedV3's active transaction. */
  private migrateVncSecretsToV3(
    crypto: DataCrypto, changedTables: string[]
  ): number {
    if (!this.store) { throw new Error('VNC migration store unavailable'); }
    const tables: string[] =
      [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE, LEGACY_VNC_CLOUD_TABLE];
    let count: number = 0;
    for (let tableIndex = 0; tableIndex < tables.length; tableIndex++) {
      const table: string = tables[tableIndex];
      let rows: relationalStore.ResultSet | null = null;
      try {
        const predicates = new relationalStore.RdbPredicates(table);
        this.addCurrentOwnerPredicate(predicates);
        rows = this.store.querySync(predicates);
      } catch (err) {
        if (table === LEGACY_VNC_CLOUD_TABLE) { continue; }
        throw new Error('VNC migration table unavailable: ' +
          table + ' — ' + safeError(err));
      }
      try {
        while (rows.goToNextRow()) {
          const deletedIndex: number =
            rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
          if (deletedIndex >= 0 && rows.getLong(deletedIndex) === 1) {
            continue;
          }
          const record: VncRecord = this.vncRecordFromResult(rows);
          if (record.recordType !== 'secret' ||
            record.ciphertext === '') { continue; }
          const storageMode: string =
            vncSecretStorageModeFromPayload(record.payload);
          try {
            if (storageMode === 'encrypted_v3') {
              crypto.decryptVncFieldV3(
                record.userId, VNC_CLOUD_TABLE, record.id, 'ciphertext',
                record.ciphertext, record.resetEpoch);
              continue;
            }
            let plaintext: string = '';
            if (storageMode === 'encrypted_v2') {
              plaintext = crypto.decryptLegacyVncFieldV2(
                'remotedesktop|vnc', VNC_CLOUD_TABLE, record.id,
                'ciphertext', record.ciphertext);
            } else if (storageMode === 'plain_explicit_v1') {
              plaintext = decodePlainVncSecret(record.ciphertext) || '';
            } else {
              plaintext = crypto.decrypt(record.ciphertext);
            }
            if (plaintext === '') {
              throw new Error('VNC secret plaintext invalid');
            }
            const metadata = vncPayloadObject(record.payload);
            if (metadata === null) {
              throw new Error('VNC secret metadata invalid');
            }
            metadata['storageMode'] = 'encrypted_v3';
            record.payload = vncCanonicalJson(metadata);
            record.ciphertext = crypto.encryptVncFieldV3(
              record.userId, VNC_CLOUD_TABLE, record.id,
              'ciphertext', plaintext, record.resetEpoch,
              record.schemaVersion > 0 ? record.schemaVersion : 1);
          } catch (err) {
            this.skipCryptoMigrationRecord(table, err as Object);
            continue;
          }
          record.envelopeVersion = VNC_SECRET_ENVELOPE_VERSION;
          record.cryptoVersion = VNC_CRYPTO_VERSION;
          record.keyVersion = VNC_KEY_VERSION;
          record.aadVersion = VNC_AAD_VERSION;
          record.syncVersion = Math.max(0, record.syncVersion) + 1;
          record.updatedAt = Date.now();
          record.payloadHashSha256 =
            vncPayloadHashSha256(record.payload);
          // P1-2: Only VNC_LOCAL_TABLE has a `localonly` column; legacy `vncrecords` does not.
          const bucket: relationalStore.ValuesBucket =
            this.vncRecordToBucket(record, table === VNC_LOCAL_TABLE);
          const updatePredicates =
            new relationalStore.RdbPredicates(table);
          updatePredicates.equalTo('id', record.id);
          updatePredicates.equalTo('userid', this.currentOwnerScopeId());
          if (!rdbSingleRowAffected(
            this.store.updateSync(bucket, updatePredicates))) {
            throw new Error(
              'VNC crypto migration failed: ' + table + '/' + record.id);
          }
          if (table === VNC_CLOUD_TABLE) {
            if (!this.recordLocalMutation(
              VNC_CLOUD_TABLE, record.id, 'crypto_migrate_v3')) {
              throw new Error(
                'VNC crypto migration journal failed: ' + record.id);
            }
            this.rememberChangedTable(
              changedTables, VNC_CLOUD_TABLE);
          }
          count++;
        }
      } finally {
        rows.close();
      }
    }
    return count;
  }

  /**
   * Caller owns the active transaction and the account physical store.
   * Forgotten-password reset (user decision 2026-10-04): clear only the
   * encrypted secrets, which no key can open any more. Rows, non-secret
   * columns, device-local LAN hosts, key/credential/relay links and device
   * trust stay; VNC secret records are removed and the remaining VNC records
   * move to the new reset generation so they stay visible.
   */
  private clearEncryptedSecretsInActiveTransaction(
    currentEpoch: number, nextEpoch: number
  ): void {
    if (!this.store) {
      throw new Error('sensitive data store unavailable');
    }
    const now: number = Date.now();
    const tables: string[] = cryptoResetSecretTables();
    for (let i = 0; i < tables.length; i++) {
      const table: string = tables[i];
      const bucket: relationalStore.ValuesBucket = {};
      const columns: string[] = cryptoResetSecretColumns(table);
      for (let c = 0; c < columns.length; c++) { bucket[columns[c]] = ''; }
      const predicates = new relationalStore.RdbPredicates(table);
      this.addCurrentOwnerPredicate(predicates);
      this.store.updateSync(bucket, predicates);
      if (table === 'rustdeskrelays') {
        this.clearRelayAccountPasswordsInActiveTransaction();
      }
    }
    this.clearLocalExtensionSecretsInActiveTransaction(now);
    this.clearAllRustDeskTunnelSecretsInActiveTransaction();
    if (!this.clearRustDeskRelayControlPlaneProfiles()) {
      throw new Error('relay profile metadata clear failed');
    }
    // P1-2: Clear legacy vncrecords table secrets alongside current VNC_CLOUD_TABLE/VNC_LOCAL_TABLE.
    const vncTables: string[] = [VNC_CLOUD_TABLE, VNC_LOCAL_TABLE, LEGACY_VNC_CLOUD_TABLE];
    for (let i = 0; i < vncTables.length; i++) {
      const tableName: string = vncTables[i];
      try {
        const secrets = new relationalStore.RdbPredicates(tableName);
        this.addCurrentOwnerPredicate(secrets);
        secrets.equalTo('recordtype', 'secret');
        this.store.deleteSync(secrets);
        // Only the visible generation moves forward; rows hidden by an earlier
        // reset must stay hidden.
        const kept = new relationalStore.RdbPredicates(tableName);
        this.addCurrentOwnerPredicate(kept);
        kept.equalTo('resetepoch', currentEpoch);
        const epochBucket: relationalStore.ValuesBucket = { resetepoch: nextEpoch };
        this.store.updateSync(epochBucket, kept);
      } catch (vncClearErr) {
        if (tableName === LEGACY_VNC_CLOUD_TABLE) { continue; }
        throw new Error('VNC secret reset failed table=' + tableName + ' err=' + safeError(vncClearErr));
      }
    }
    // The reset is local: none of its changes becomes a pending upload, so a
    // re-enabled table's cloud-first download wins (see cryptoResetJournalTables).
    const journalTables: string[] = cryptoResetJournalTables(VNC_CLOUD_TABLE, VNC_LOCAL_TABLE);
    for (let i = 0; i < journalTables.length; i++) {
      const journal = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
      journal.equalTo('tablename', journalTables[i]);
      this.store.deleteSync(journal);
    }
    // The platform tracks local changes of distributed tables by itself; keep
    // every upload of these tables blocked until the user explicitly makes
    // this device authoritative (releaseCryptoResetUploadBlock).
    const blockedTables: string[] = cryptoResetUploadBlockTables(VNC_CLOUD_TABLE);
    for (let i = 0; i < blockedTables.length; i++) {
      if (!this.writeLocalMetadata(CRYPTO_RESET_UPLOAD_BLOCK_PREFIX + blockedTables[i], '1')) {
        throw new Error('reset upload block write failed table=' + blockedTables[i]);
      }
    }
    hilog.info(0x0001, 'CloudSync',
      '[resetCryptoV3] encrypted fields cleared; rows kept, VNC epoch ' +
      currentEpoch.toString() + ' -> ' + nextEpoch.toString());
  }

  private clearRelayAccountPasswordsInActiveTransaction(): void {
    if (!this.store) { throw new Error('relay store unavailable'); }
    const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
    this.addCurrentOwnerPredicate(predicates);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    const updates: Array<Record<string, string>> = [];
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const idIndex: number = rows.getColumnIndex('id');
      const accountsIndex: number = rows.getColumnIndex('accountsjson');
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        const raw: string = accountsIndex >= 0 && !rows.isColumnNull(accountsIndex) ?
          rows.getString(accountsIndex) : '';
        const cleared: string = cryptoResetRelayAccountsJson(raw);
        if (cleared !== raw) {
          const update: Record<string, string> = {};
          update['id'] = rows.getString(idIndex);
          update['accountsjson'] = cleared;
          updates.push(update);
        }
      }
    } finally {
      rows.close();
    }
    for (let i = 0; i < updates.length; i++) {
      const bucket: relationalStore.ValuesBucket = { accountsjson: updates[i]['accountsjson'] };
      const target = new relationalStore.RdbPredicates('rustdeskrelays');
      target.equalTo('id', updates[i]['id']);
      this.addCurrentOwnerPredicate(target);
      this.store.updateSync(bucket, target);
    }
  }

  private clearLocalExtensionSecretsInActiveTransaction(now: number): void {
    if (!this.store) { throw new Error('local extension store unavailable'); }
    const rows: relationalStore.ResultSet =
      this.store.querySync(new relationalStore.RdbPredicates('localextensions'));
    const removed: string[] = [];
    const rewritten: Array<Record<string, string>> = [];
    try {
      const idIndex: number = rows.getColumnIndex('id');
      const tableIndex: number = rows.getColumnIndex('tablename');
      const recordIdIndex: number = rows.getColumnIndex('recordid');
      const payloadIndex: number = rows.getColumnIndex('payload');
      while (rows.goToNextRow()) {
        const id: string = rows.getString(idIndex);
        const table: string = rows.getString(tableIndex);
        const recordId: string = recordIdIndex >= 0 ? rows.getString(recordIdIndex) : '';
        let payload: Record<string, string> | null = null;
        try {
          const parsed: Object = JSON.parse(rows.getString(payloadIndex)) as Object;
          payload = parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed) ?
            parsed as Record<string, string> : null;
        } catch (_e) {
          payload = null;
        }
        // P2-6: Never wipe another account's extension rows in a shared legacy DB.
        if (payload !== null &&
          (table === 'remotehosts' || table === DYNAMIC_LAN_HOST_EXTENSION_TABLE ||
            table === RDP_RESTRICTED_ADMIN_SECRET_TABLE) &&
          !this.localExtensionInMigrationScope(table, recordId, payload)) {
          continue;
        }
        // An unreadable payload cannot be cleared selectively; drop it as
        // the previous whole-table reset did.
        const cleared: Record<string, string> | null = payload === null ? null :
          cryptoResetExtensionPayload(table, payload);
        if (cleared === null) {
          removed.push(id);
        } else if (JSON.stringify(cleared) !== JSON.stringify(payload)) {
          const update: Record<string, string> = {};
          update['id'] = id;
          update['payload'] = JSON.stringify(cleared);
          rewritten.push(update);
        }
      }
    } finally {
      rows.close();
    }
    for (let i = 0; i < removed.length; i++) {
      const predicates = new relationalStore.RdbPredicates('localextensions');
      predicates.equalTo('id', removed[i]);
      this.store.deleteSync(predicates);
    }
    for (let i = 0; i < rewritten.length; i++) {
      const bucket: relationalStore.ValuesBucket = {
        payload: rewritten[i]['payload'],
        updatedat: now
      };
      const predicates = new relationalStore.RdbPredicates('localextensions');
      predicates.equalTo('id', rewritten[i]['id']);
      this.store.updateSync(bucket, predicates);
    }
  }

  /** Decryption accounting belongs to the row conversion running in the caller's transaction. */
  private decryptSensitiveRowsForDisable(
    crypto: DataCrypto, lease: AccountSessionLease | null
  ): CryptoDisableRowsResult {
    this.undecryptableRecords = 0;
    this.collectingUndecryptableRecords = true;
    try {
      const count: number = this.decryptAllData(crypto, false, false, lease);
      return { count, undecryptableRecords: this.undecryptableRecords };
    } finally {
      this.collectingUndecryptableRecords = false;
    }
  }

  /**
   * 批量解密敏感业务表；返回 -1 表示任何本地写入失败且本次事务已回滚。
   * 调用方绝不能在 -1 后删除密码学参数或发布 disabled 信令。
   */
  decryptAllData(
    crypto: DataCrypto,
    pushChanges: boolean = true,
    manageTransaction: boolean = true,
    lease: AccountSessionLease | null = null
  ): number {
    const mutationAllowed: boolean = lease === null
      ? this.localMutationAllowed()
      : this.cryptoLifecycleMutationAllowed(lease);
    if (!mutationAllowed || !this.store) { return -1; }
    let count: number = 0;
    let hostsChanged: boolean = false;
    let rdpCredentialsChanged: boolean = false;
    let relaysChanged: boolean = false;
    let sshKeysChanged: boolean = false;
    let totpEntriesChanged: boolean = false;
    let vncRecordsChanged: boolean = false;
    try {
      if (manageTransaction) { this.store.beginTransaction(); }
      // 1. remotehosts: the canonical password lives in `passward`.
      const hostPredicates = new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(hostPredicates);
      const hostRs = this.store.querySync(hostPredicates);
      try {
        const hostDfIdx: number = hostRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (hostRs.goToNextRow()) {
          if (this.rowIsCloudDeleted(hostRs, hostDfIdx)) { continue; }
          const id: string = hostRs.getString(hostRs.getColumnIndex('id'));
          const passwardIndex: number = hostRs.getColumnIndex('passward');
          const legacyPasswordIndex: number = hostRs.getColumnIndex('password');
          const canonicalPassword: string = passwardIndex >= 0 ? hostRs.getString(passwardIndex) : '';
          const legacyPassword: string = legacyPasswordIndex >= 0 ? hostRs.getString(legacyPasswordIndex) : '';
          const pwd: string = canonicalPassword !== '' ? canonicalPassword : legacyPassword;
          const sshData: string = hostRs.getString(hostRs.getColumnIndex('sshkeydata'));
          const sshPassIdx: number = hostRs.getColumnIndex('sshkeypassphrase');
          const sshPassphrase: string = sshPassIdx >= 0 && !hostRs.isColumnNull(sshPassIdx)
            ? hostRs.getString(sshPassIdx) : '';
          let changed: boolean = false;
          const vb: relationalStore.ValuesBucket = {};
          if (crypto.isEncrypted(pwd)) {
            vb['passward'] = this.decryptFieldForCryptoDisable(
              crypto, 'remotehosts', id, 'passward',
              pwd);
            if (legacyPasswordIndex >= 0) { vb['password'] = ''; }
            changed = true;
          } else if (legacyPassword !== '') {
            if (pwd === '' && !crypto.isEncrypted(legacyPassword)) { vb['passward'] = legacyPassword; }
            vb['password'] = '';
            changed = true;
          }
          if (crypto.isEncrypted(sshData)) {
            vb['sshkeydata'] = this.decryptFieldForCryptoDisable(
              crypto, 'remotehosts', id,
              'sshkeydata', sshData);
            changed = true;
          }
          // P1-8: Also decrypt physical remotehosts.sshkeypassphrase column.
          if (crypto.isEncrypted(sshPassphrase)) {
            vb['sshkeypassphrase'] = this.decryptFieldForCryptoDisable(
              crypto, 'remotehosts', id,
              'sshkeypassphrase', sshPassphrase);
            changed = true;
          }
          if (changed) {
            const predicates = new relationalStore.RdbPredicates('remotehosts');
            predicates.equalTo('id', id);
            this.addCurrentOwnerPredicate(predicates);
            if (rdbSingleRowAffected(this.store.updateSync(vb, predicates))) {
              if (!this.recordLocalMutation('remotehosts', id, 'crypto_decrypt')) {
                throw new Error('decrypt remotehosts journal failed id=' + id);
              }
              count++;
              hostsChanged = true;
            } else {
              throw new Error('decrypt remotehosts update failed id=' + id);
            }
          }
        }
      } finally {
        hostRs.close();
      }

      // 2. rdpcredentials: 解密 password
      const rdpPredicates = new relationalStore.RdbPredicates('rdpcredentials');
      this.addCurrentOwnerPredicate(rdpPredicates);
      const rdpRs = this.store.querySync(rdpPredicates);
      try {
        const rdpDfIdx: number = rdpRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rdpRs.goToNextRow()) {
          if (this.rowIsCloudDeleted(rdpRs, rdpDfIdx)) { continue; }
          const id: string = rdpRs.getString(rdpRs.getColumnIndex('id'));
          const pwd: string = rdpRs.getString(rdpRs.getColumnIndex('password'));
          const vb: relationalStore.ValuesBucket = {};
          if (crypto.isEncrypted(pwd)) {
            vb['password'] = this.decryptFieldForCryptoDisable(
              crypto, 'rdpcredentials', id,
              'password', pwd);
            const predicates = new relationalStore.RdbPredicates('rdpcredentials');
            predicates.equalTo('id', id);
            this.addCurrentOwnerPredicate(predicates);
            if (rdbSingleRowAffected(this.store.updateSync(vb, predicates))) {
              if (!this.recordLocalMutation('rdpcredentials', id, 'crypto_decrypt')) {
                throw new Error('decrypt rdpcredentials journal failed id=' + id);
              }
              count++;
              rdpCredentialsChanged = true;
            } else {
              throw new Error('decrypt rdpcredentials update failed id=' + id);
            }
          }
        }
      } finally {
        rdpRs.close();
      }

      // 3. sshkeys: 解密 privatekey
      const keyPredicates = new relationalStore.RdbPredicates('sshkeys');
      this.addCurrentOwnerPredicate(keyPredicates);
      const keyRs = this.store.querySync(keyPredicates);
      try {
        const keyDfIdx: number = keyRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (keyRs.goToNextRow()) {
          if (this.rowIsCloudDeleted(keyRs, keyDfIdx)) { continue; }
          const id: string = keyRs.getString(keyRs.getColumnIndex('id'));
          const pk: string = keyRs.getString(keyRs.getColumnIndex('privatekey'));
          if (crypto.isEncrypted(pk)) {
            const vb: relationalStore.ValuesBucket = {};
            vb['privatekey'] = this.decryptFieldForCryptoDisable(
              crypto, 'sshkeys', id,
              'privatekey', pk);
            const predicates = new relationalStore.RdbPredicates('sshkeys');
            predicates.equalTo('id', id);
            this.addCurrentOwnerPredicate(predicates);
            if (rdbSingleRowAffected(this.store.updateSync(vb, predicates))) {
              if (!this.recordLocalMutation('sshkeys', id, 'crypto_decrypt')) {
                throw new Error('decrypt sshkeys journal failed id=' + id);
              }
              count++;
              sshKeysChanged = true;
            } else {
              throw new Error('decrypt sshkeys update failed id=' + id);
            }
          }
        }
      } finally {
        keyRs.close();
      }

      // 4. totpentries: 解密 secret
      const totpPredicates = new relationalStore.RdbPredicates('totpentries');
      this.addCurrentOwnerPredicate(totpPredicates);
      const totpRs = this.store.querySync(totpPredicates);
      try {
        const totpDfIdx: number = totpRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (totpRs.goToNextRow()) {
          if (this.rowIsCloudDeleted(totpRs, totpDfIdx)) { continue; }
          const id: string = totpRs.getString(totpRs.getColumnIndex('id'));
          const sec: string = totpRs.getString(totpRs.getColumnIndex('secret'));
          if (crypto.isEncrypted(sec)) {
            const vb: relationalStore.ValuesBucket = {};
            vb['secret'] = this.decryptFieldForCryptoDisable(
              crypto, 'totpentries', id,
              'secret', sec);
            const predicates = new relationalStore.RdbPredicates('totpentries');
            predicates.equalTo('id', id);
            this.addCurrentOwnerPredicate(predicates);
            if (rdbSingleRowAffected(this.store.updateSync(vb, predicates))) {
              if (!this.recordLocalMutation('totpentries', id, 'crypto_decrypt')) {
                throw new Error('decrypt totpentries journal failed id=' + id);
              }
              count++;
              totpEntriesChanged = true;
            } else {
              throw new Error('decrypt totpentries update failed id=' + id);
            }
          }
        }
      } finally {
        totpRs.close();
      }

      // 5. rustdeskrelays: 解密 API 密码、server key 和 accountsjson 内的账户密码
      const relayPredicates = new relationalStore.RdbPredicates('rustdeskrelays');
      this.addCurrentOwnerPredicate(relayPredicates);
      const relayRs = this.store.querySync(relayPredicates);
      try {
        const relayDfIdx: number = relayRs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (relayRs.goToNextRow()) {
          if (this.rowIsCloudDeleted(relayRs, relayDfIdx)) { continue; }
          const id: string = relayRs.getString(relayRs.getColumnIndex('id'));
          let changed: boolean = false;
          const vb: relationalStore.ValuesBucket = {};
          const apiPassword: string = relayRs.getString(relayRs.getColumnIndex('apipassword'));
          const key: string = relayRs.getString(relayRs.getColumnIndex('key'));
          if (crypto.isEncrypted(apiPassword)) {
            vb['apipassword'] = this.decryptFieldForCryptoDisable(
              crypto, 'rustdeskrelays', id,
              'apipassword', apiPassword);
            changed = true;
          }
          if (crypto.isEncrypted(key)) {
            vb['key'] = this.decryptFieldForCryptoDisable(
              crypto, 'rustdeskrelays', id, 'key',
              key);
            changed = true;
          }
          const accountsIdx: number = relayRs.getColumnIndex('accountsjson');
          if (accountsIdx >= 0) {
            const accountsJson: string = relayRs.getString(accountsIdx);
            if (accountsJson !== '') {
              try {
                const accounts: RustDeskAccountJSON[] = JSON.parse(accountsJson) as RustDeskAccountJSON[];
                for (let i = 0; i < accounts.length; i++) {
                  if (accounts[i].password && crypto.isEncrypted(accounts[i].password)) {
                    accounts[i].password = this.decryptFieldForCryptoDisable(
                      crypto, 'rustdeskrelays', id,
                      'accounts/' + accounts[i].id + '/password',
                      accounts[i].password);
                    changed = true;
                  }
                }
                if (changed) {
                  vb['accountsjson'] = JSON.stringify(accounts);
                }
              } catch (err) {
                this.noteUndecryptableRecord(err as Object);
                vb['accountsjson'] = '[]';
                changed = true;
              }
            }
          }
          if (changed) {
            const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
            predicates.equalTo('id', id);
            this.addCurrentOwnerPredicate(predicates);
            if (rdbSingleRowAffected(this.store.updateSync(vb, predicates))) {
              if (!this.recordLocalMutation('rustdeskrelays', id, 'crypto_decrypt')) {
                throw new Error('decrypt rustdeskrelays journal failed id=' + id);
              }
              count++;
              relaysChanged = true;
            } else {
              throw new Error('decrypt rustdeskrelays update failed id=' + id);
            }
          }
        }
      } finally {
        relayRs.close();
      }

      // 6. VNC secret owner: convert encrypted_v2/v3 to the explicitly
      // confirmed plain-v1 envelope before the global DEK is removed. This is a
      // transactional migration; a single undecryptable row aborts the whole
      // status transition instead of leaving an unreadable half-migrated set.
      const vncDecrypted: number = this.decryptVncSecretsForDisable(crypto);
      count += vncDecrypted;
      vncRecordsChanged = vncDecrypted > 0;

      // Device-local extension secrets are not represented by a cloud column.
      // When encryption is disabled, convert the SSH passphrase in place and
      // wipe restricted-admin material instead of leaving inaccessible cipher
      // text (or a plaintext NTLM hash) behind.
      count += this.decryptSensitiveLocalExtensions(crypto);
      // SSH-over-RustDesk passwords (C2): removed, never decrypted to plain text, never carried
      // to the cloud's key; the hosts and their pinned host keys stay.
      this.clearAllRustDeskTunnelSecretsInActiveTransaction();

      if (manageTransaction) { this.commitTrackedTransaction(); }
      if (pushChanges && manageTransaction) {
        if (hostsChanged) { this.pushTable('remotehosts'); }
        if (rdpCredentialsChanged) { this.pushTable('rdpcredentials'); }
        if (relaysChanged) { this.pushTable('rustdeskrelays'); }
        if (sshKeysChanged) { this.pushTable('sshkeys'); }
        if (totpEntriesChanged) { this.pushTable('totpentries'); }
        if (vncRecordsChanged) { this.pushTable(VNC_CLOUD_TABLE); }
      }

      hilog.info(0x0001, 'CloudSync', "[decryptAllData] 已解密 " + count.toString() + " 条记录");
    } catch (e) {
      if (!manageTransaction) {
        throw new Error(
          '[decryptAllData] active transaction failed: ' +
          DataCrypto.errDetail(e));
      }
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', "[decryptAllData] 失败: " + DataCrypto.errDetail(e));
      return -1;
    }
    return count;
  }

  /**
   * Convert active VNC encrypted_v2/v3 rows into device-local plain_explicit_v1 mirrors.
   * The distributed cloud mirror (vncrecordv2) never receives plain-v1, so for each secret id
   * we select the winning record across VNC_LOCAL_TABLE and VNC_CLOUD_TABLE via vncRecordWins()
   * (P1-3), decrypt the winning ciphertext, and materialize it into VNC_LOCAL_TABLE with
   * syncVersion = max(local, cloud) + 1 so disabling encryption never leaves VNC passwords
   * permanently stuck in 'locked' or reverts newer cloud passwords to stale local ones.
   */
  private decryptVncSecretsForDisable(crypto: DataCrypto): number {
    if (!this.store) { throw new Error('VNC store unavailable'); }
    const loadSecretsById = (table: string): Map<string, VncRecord> => {
      const map: Map<string, VncRecord> = new Map<string, VncRecord>();
      if (!this.store) { return map; }
      const pred = new relationalStore.RdbPredicates(table);
      this.addCurrentOwnerPredicate(pred);
      const rs: relationalStore.ResultSet = this.store.querySync(pred);
      try {
        const delIdx: number = rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rs.goToNextRow()) {
          if (delIdx >= 0 && rs.getLong(delIdx) === 1) { continue; }
          const rec: VncRecord = this.vncRecordFromResult(rs);
          if (rec.recordType !== 'secret') { continue; }
          const existing: VncRecord | undefined = map.get(rec.id);
          if (existing === undefined || vncRecordWins(rec, existing)) {
            map.set(rec.id, rec);
          }
        }
      } finally {
        rs.close();
      }
      return map;
    };

    const decryptEncryptedVncSecret = (record: VncRecord): string => {
      if (!vncRecordIsValid(record)) { throw new Error('invalid VNC secret row'); }
      const storageMode: string = vncSecretStorageModeFromPayload(record.payload);
      if (storageMode === 'encrypted_v3') {
        return crypto.decryptVncFieldV3(
          record.userId, VNC_CLOUD_TABLE, record.id, 'ciphertext',
          record.ciphertext, record.resetEpoch);
      }
      if (storageMode === 'encrypted_v2') {
        return crypto.decryptLegacyVncFieldV2(
          'remotedesktop|vnc', VNC_CLOUD_TABLE, record.id,
          'ciphertext', record.ciphertext);
      }
      throw new Error('unsupported encrypted VNC storage mode');
    };

    let cloudSecrets: Map<string, VncRecord>;
    let localSecrets: Map<string, VncRecord>;
    try {
      cloudSecrets = loadSecretsById(VNC_CLOUD_TABLE);
      localSecrets = loadSecretsById(VNC_LOCAL_TABLE);
    } catch (err) {
      throw new Error('VNC secret tables read failed: ' + safeError(err));
    }

    const allSecretIds: Set<string> = new Set<string>();
    localSecrets.forEach((_rec: VncRecord, id: string): void => { allSecretIds.add(id); });
    cloudSecrets.forEach((_rec: VncRecord, id: string): void => { allSecretIds.add(id); });

    let changedCount: number = 0;
    const secretIdList: string[] = Array.from(allSecretIds);
    for (let idx = 0; idx < secretIdList.length; idx++) {
      const id: string = secretIdList[idx];
      const localRec: VncRecord | undefined = localSecrets.get(id);
      const cloudRec: VncRecord | undefined = cloudSecrets.get(id);
      const winner: VncRecord | undefined = localRec !== undefined && cloudRec !== undefined
        ? (vncRecordWins(cloudRec, localRec) ? cloudRec : localRec)
        : (localRec ?? cloudRec);
      if (winner === undefined) { continue; }
      const maxSyncVersion: number = Math.max(
        0,
        localRec !== undefined ? localRec.syncVersion : 0,
        cloudRec !== undefined ? cloudRec.syncVersion : 0);
      const maxResetEpoch: number = Math.max(
        0,
        localRec !== undefined ? localRec.resetEpoch : 0,
        cloudRec !== undefined ? cloudRec.resetEpoch : 0);

      if (!vncRecordHasActiveEncryptedCiphertext(winner)) {
        // If a newer cloud plain/tombstone row beat a stale encrypted local row,
        // replace the local row so no obsolete ciphertext remains in VNC_LOCAL_TABLE.
        if (localRec !== undefined && vncRecordHasActiveEncryptedCiphertext(localRec)) {
          const replacement: VncRecord = VncRecord.fromJSON(winner.toJSON());
          replacement.syncVersion = maxSyncVersion + 1;
          replacement.resetEpoch = maxResetEpoch;
          replacement.updatedAt = Date.now();
          const replaceBucket: relationalStore.ValuesBucket = this.vncRecordToBucket(replacement, true);
          if (!rdbInsertSucceeded(this.store.insertSync(VNC_LOCAL_TABLE, replaceBucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('VNC stale local secret replace failed: ' + id);
          }
          if (!this.recordLocalMutation(VNC_LOCAL_TABLE, id, 'crypto_decrypt')) {
            throw new Error('VNC secret journal failed: ' + VNC_LOCAL_TABLE + '/' + id);
          }
          changedCount++;
        }
        // D2 P0-2: Also remove any superseded active encrypted row left in VNC_CLOUD_TABLE
        // without journaling a destructive remote wipe (cloud sensitive sync is paused on disable).
        if (cloudRec !== undefined && vncRecordHasActiveEncryptedCiphertext(cloudRec)) {
          const staleCloudPred = new relationalStore.RdbPredicates(VNC_CLOUD_TABLE);
          staleCloudPred.equalTo('id', cloudRec.id);
          staleCloudPred.equalTo('userid', cloudRec.userId);
          if (this.store.deleteSync(staleCloudPred) < 0) {
            throw new Error('VNC superseded cloud secret clear failed: ' + cloudRec.id);
          }
          changedCount++;
        }
        continue;
      }

      let metadata: Record<string, Object> | null = null;
      let plaintext: string = '';
      try {
        metadata = vncPayloadObject(winner.payload);
        if (metadata === null) { throw new Error('invalid VNC secret metadata'); }
        plaintext = decryptEncryptedVncSecret(winner);
      } catch (err) {
        this.noteUndecryptableRecord(err as Object);
        if (cloudRec !== undefined && vncRecordHasActiveEncryptedCiphertext(cloudRec)) {
          // Track A P2-1: When the user explicitly consents to clearing undecryptable records
          // (`clearUndecryptable = true`), write a higher-version tombstone into BOTH
          // VNC_LOCAL_TABLE and VNC_CLOUD_TABLE so neither mergeVncRecords() nor
          // hasEncryptedVncSecrets() retains an active undecryptable ciphertext.
          const now: number = Date.now();
          const tombstone: VncRecord = VncRecord.fromJSON(winner.toJSON());
          tombstone.deletedAt = now;
          tombstone.updatedAt = now;
          tombstone.syncVersion = maxSyncVersion + 1;
          tombstone.resetEpoch = maxResetEpoch;
          tombstone.ciphertext = '';
          tombstone.envelopeVersion = VNC_LEGACY_SECRET_ENVELOPE_VERSION;
          tombstone.cryptoVersion = VNC_LEGACY_CRYPTO_VERSION;
          tombstone.keyVersion = VNC_LEGACY_KEY_VERSION;
          tombstone.aadVersion = VNC_LEGACY_AAD_VERSION;
          tombstone.payload = '{}';
          tombstone.payloadHashSha256 = vncPayloadHashSha256(tombstone.payload);
          const localTombBucket: relationalStore.ValuesBucket = this.vncRecordToBucket(tombstone, true);
          if (!rdbInsertSucceeded(this.store.insertSync(VNC_LOCAL_TABLE, localTombBucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('VNC unreadable local tombstone write failed: ' + tombstone.id);
          }
          const cloudTombBucket: relationalStore.ValuesBucket = this.vncRecordToBucket(tombstone, false);
          if (!rdbInsertSucceeded(this.store.insertSync(VNC_CLOUD_TABLE, cloudTombBucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
            throw new Error('VNC unreadable cloud tombstone write failed: ' + tombstone.id);
          }
          if (!this.recordLocalMutation(VNC_LOCAL_TABLE, tombstone.id, 'crypto_decrypt') ||
            !this.recordLocalMutation(VNC_CLOUD_TABLE, tombstone.id, 'crypto_decrypt')) {
            throw new Error('VNC unreadable tombstone journal failed: ' + tombstone.id);
          }
        } else if (localRec !== undefined) {
          const unreadable = new relationalStore.RdbPredicates(VNC_LOCAL_TABLE);
          unreadable.equalTo('id', localRec.id);
          unreadable.equalTo('userid', localRec.userId);
          if (!rdbSingleRowAffected(this.store.deleteSync(unreadable))) {
            throw new Error('VNC secret clear failed: ' + VNC_LOCAL_TABLE);
          }
          if (!this.recordLocalMutation(VNC_LOCAL_TABLE, localRec.id, 'crypto_decrypt')) {
            throw new Error('VNC secret clear journal failed: ' + localRec.id);
          }
        }
        changedCount++;
        continue;
      }
      const encoded: string = encodePlainVncSecret(plaintext);
      if (encoded === '') { throw new Error('VNC secret cannot be represented as plain-v1: ' + winner.id); }
      const plainRecord: VncRecord = VncRecord.fromJSON(winner.toJSON());
      metadata['storageMode'] = 'plain_explicit_v1';
      plainRecord.payload = vncCanonicalJson(metadata);
      plainRecord.ciphertext = encoded;
      plainRecord.envelopeVersion = VNC_PLAIN_SECRET_ENVELOPE_VERSION;
      plainRecord.cryptoVersion = 0;
      plainRecord.keyVersion = 0;
      plainRecord.aadVersion = 0;
      plainRecord.syncVersion = maxSyncVersion + 1;
      plainRecord.resetEpoch = maxResetEpoch;
      plainRecord.updatedAt = Date.now();
      plainRecord.payloadHashSha256 = vncPayloadHashSha256(plainRecord.payload);
      const bucket: relationalStore.ValuesBucket = this.vncRecordToBucket(plainRecord, true);
      if (!rdbInsertSucceeded(this.store.insertSync(VNC_LOCAL_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        throw new Error('VNC local secret plain mirror write failed: ' + plainRecord.id);
      }
      if (!this.recordLocalMutation(VNC_LOCAL_TABLE, plainRecord.id, 'crypto_decrypt')) {
        throw new Error('VNC secret journal failed: ' + VNC_LOCAL_TABLE + '/' + plainRecord.id);
      }
      // D2 P0-2: Remove the superseded active encrypted row from VNC_CLOUD_TABLE locally so
      // hasEncryptedVncSecrets(), full local backups, and offline-to-account import never see
      // an orphaned encrypted_v3 row after E2EE is disabled. Do NOT record a cloud mutation
      // journal entry so other cloud devices are not wiped while sensitive sync is paused.
      if (cloudRec !== undefined && vncRecordHasActiveEncryptedCiphertext(cloudRec)) {
        const cloudPred = new relationalStore.RdbPredicates(VNC_CLOUD_TABLE);
        cloudPred.equalTo('id', cloudRec.id);
        cloudPred.equalTo('userid', cloudRec.userId);
        if (this.store.deleteSync(cloudPred) < 0) {
          throw new Error('VNC superseded cloud secret clear failed: ' + cloudRec.id);
        }
      }
      changedCount++;
    }

    // Legacy compatibility table (vncrecords): decrypt in place without adding `localonly`.
    let legacyRows: relationalStore.ResultSet | null = null;
    try {
      const legacyPred = new relationalStore.RdbPredicates(LEGACY_VNC_CLOUD_TABLE);
      this.addCurrentOwnerPredicate(legacyPred);
      legacyRows = this.store.querySync(legacyPred);
    } catch (_e) {
      return changedCount;
    }
    try {
      const deletedFlagIndex: number = legacyRows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (legacyRows.goToNextRow()) {
        if (deletedFlagIndex >= 0 && legacyRows.getLong(deletedFlagIndex) === 1) { continue; }
        const record: VncRecord = this.vncRecordFromResult(legacyRows);
        if (!vncRecordHasActiveEncryptedCiphertext(record)) { continue; }
        let metadata: Record<string, Object> | null = null;
        let plaintext: string = '';
        try {
          metadata = vncPayloadObject(record.payload);
          if (metadata === null) { throw new Error('invalid VNC legacy secret metadata'); }
          plaintext = decryptEncryptedVncSecret(record);
        } catch (err) {
          this.noteUndecryptableRecord(err as Object);
          const unreadable = new relationalStore.RdbPredicates(LEGACY_VNC_CLOUD_TABLE);
          unreadable.equalTo('id', record.id);
          unreadable.equalTo('userid', record.userId);
          if (!rdbSingleRowAffected(this.store.deleteSync(unreadable))) {
            throw new Error('VNC secret clear failed: ' + LEGACY_VNC_CLOUD_TABLE);
          }
          changedCount++;
          continue;
        }
        const encoded: string = encodePlainVncSecret(plaintext);
        if (encoded === '') { throw new Error('VNC legacy secret cannot be represented as plain-v1: ' + record.id); }
        metadata['storageMode'] = 'plain_explicit_v1';
        record.payload = vncCanonicalJson(metadata);
        record.ciphertext = encoded;
        record.envelopeVersion = VNC_PLAIN_SECRET_ENVELOPE_VERSION;
        record.cryptoVersion = 0;
        record.keyVersion = 0;
        record.aadVersion = 0;
        const cloudRec: VncRecord | undefined = cloudSecrets.get(record.id);
        record.syncVersion = Math.max(0, record.syncVersion, cloudRec !== undefined ? cloudRec.syncVersion : 0) + 1;
        record.updatedAt = Date.now();
        record.payloadHashSha256 = vncPayloadHashSha256(record.payload);
        const bucket: relationalStore.ValuesBucket = this.vncRecordToBucket(record, false);
        const predicates = new relationalStore.RdbPredicates(LEGACY_VNC_CLOUD_TABLE);
        predicates.equalTo('id', record.id);
        predicates.equalTo('userid', record.userId);
        if (!rdbSingleRowAffected(this.store.updateSync(bucket, predicates))) {
          throw new Error('VNC legacy secret update failed: ' + record.id);
        }
        if (!this.recordLocalMutation(LEGACY_VNC_CLOUD_TABLE, record.id, 'crypto_decrypt')) {
          throw new Error('VNC legacy secret journal failed: ' + record.id);
        }
        changedCount++;
      }
    } finally {
      legacyRows.close();
    }
    return changedCount;
  }

  /**
   * While disabling, an unreadable value is counted and clears to empty. Without
   * the user's consent the transaction then rolls back, so nothing is lost.
   */
  private noteUndecryptableRecord(err: Object): void {
    if (!this.collectingUndecryptableRecords ||
      !DataCrypto.getInstance().isReady() ||
      // A failing cipher or store would otherwise make every healthy record look damaged.
      (this.undecryptableRecords === 0 && !DataCrypto.getInstance().cipherIsHealthy()) ||
      !this.cryptoLifecycle.committedCryptoState().configured) {
      throw new Error(safeError(err));
    }
    this.undecryptableRecords++;
  }

  private decryptFieldForCryptoDisable(crypto: DataCrypto, table: string,
    recordId: string, fieldName: string, value: string, fallbackTable: string = ''): string {
    try {
      return crypto.decryptScopedOrLegacy(this.currentOwnerScopeId(), table,
        recordId, fieldName, value, this.readVncResetEpoch());
    } catch (err) {
      if (fallbackTable !== '' && value.startsWith('3:')) {
        try {
          return crypto.decryptScopedOrLegacy(this.currentOwnerScopeId(), fallbackTable,
            recordId, fieldName, value, this.readVncResetEpoch());
        } catch (_fallbackError) {
          this.noteUndecryptableRecord(err as Object);
          return '';
        }
      }
      this.noteUndecryptableRecord(err as Object);
      return '';
    }
  }

  /** How many records the last refused disable would have cleared. */
  lastUndecryptableRecords(): number {
    return this.undecryptableRecords;
  }

  /** Runs inside decryptAllData's active RDB transaction. */
  private decryptSensitiveLocalExtensions(crypto: DataCrypto): number {
    if (!this.store) { throw new Error('local extension store unavailable'); }
    let changedCount: number = 0;
    const rows = this.store.querySync(new relationalStore.RdbPredicates('localextensions'));
    try {
      while (rows.goToNextRow()) {
        const id: string = rows.getString(rows.getColumnIndex('id'));
        const table: string = rows.getString(rows.getColumnIndex('tablename'));
        const recordId: string = rows.getString(rows.getColumnIndex('recordid'));
        if (id === '' || recordId === '') { continue; }
        if (table === RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
          if (!this.rdpRestrictedAdminSecretOwnedByCurrentScope(recordId)) { continue; }
        } else if (table === 'remotehosts') {
          const ownerPredicates = new relationalStore.RdbPredicates('remotehosts');
          ownerPredicates.equalTo('id', recordId);
          this.addCurrentOwnerPredicate(ownerPredicates);
          const ownerRows: relationalStore.ResultSet = this.store.querySync(ownerPredicates);
          let owned: boolean = false;
          try {
            const dfIdx: number = ownerRows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
            while (ownerRows.goToNextRow()) {
              if (!this.rowIsCloudDeleted(ownerRows, dfIdx)) {
                owned = true;
                break;
              }
            }
          } finally {
            ownerRows.close();
          }
          if (!owned) { continue; }
        }
        const predicates = new relationalStore.RdbPredicates('localextensions');
        predicates.equalTo('id', id);
        if (table === RDP_RESTRICTED_ADMIN_SECRET_TABLE) {
          if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) {
            throw new Error('restricted admin extension wipe failed id=' + id);
          }
          changedCount++;
          continue;
        }
        if (table !== 'remotehosts' && table !== DYNAMIC_LAN_HOST_EXTENSION_TABLE) { continue; }
        const payload: string = rows.getString(rows.getColumnIndex('payload'));
        let source: Record<string, string> = {};
        try {
          const parsed: Object = JSON.parse(payload) as Object;
          if (!parsed || Array.isArray(parsed)) {
            throw new Error('invalid local extension payload JSON');
          }
          source = parsed as Record<string, string>;
        } catch (err) {
          this.noteUndecryptableRecord(err as Object);
          if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) {
            throw new Error('unreadable host extension clear failed id=' + id);
          }
          changedCount++;
          continue;
        }
        if (table === DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
          source['ownerid'] !== this.currentOwnerScopeId()) {
          continue;
        }
        const next: Record<string, string> = {};
        const keys: string[] = Object.keys(source);
        let changed: boolean = false;
        for (let i = 0; i < keys.length; i++) {
          const key: string = keys[i];
          const value: string = source[key];
          // This retired shadow must never survive an encryption transition.
          if (table === 'remotehosts' && key === 'password') { changed = true; continue; }
          const remoteHostSecret: boolean = table === 'remotehosts' &&
            (key === 'sshkeypassphrase' || key === 'sshproxypassword' ||
              key === 'sshproxykeypassphrase');
          const dynamicHostSecret: boolean = table === DYNAMIC_LAN_HOST_EXTENSION_TABLE &&
            DEVICE_LOCAL_HOST_SECRET_KEYS.indexOf(key) >= 0;
          if ((remoteHostSecret || dynamicHostSecret) && crypto.isEncrypted(value)) {
            const aadTable: string = dynamicHostSecret
              ? DYNAMIC_LAN_HOST_AAD_TABLE : 'localextensions/remotehosts';
            const fallbackTable: string = (table === 'remotehosts' && key === 'sshkeypassphrase')
              ? 'remotehosts' : '';
            next[key] = this.decryptFieldForCryptoDisable(
              crypto, aadTable, recordId, key, value, fallbackTable);
            changed = true;
          } else {
            next[key] = value;
          }
        }
        if (!changed) { continue; }
        if (Object.keys(next).length === 0) {
          if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) {
            throw new Error('empty host extension cleanup failed id=' + id);
          }
        } else {
          const bucket: relationalStore.ValuesBucket = {
            payload: JSON.stringify(next), updatedat: Date.now()
          };
          if (!rdbSingleRowAffected(this.store.updateSync(bucket, predicates))) {
            throw new Error('host extension decrypt failed id=' + id);
          }
        }
        changedCount++;
      }
    } finally {
      rows.close();
    }
    return changedCount;
  }

  /** Caller owns the active transaction. The reset epoch and status survive. */
  private clearCryptoSecretsInActiveTransaction(requireRestoreTransaction: (() => void) | null = null): void {
    if (!this.store) {
      throw new Error('crypto parameter store unavailable');
    }
    for (let i = 0; i < CRYPTO_SECRET_PARAM_KEYS.length; i++) {
      requireRestoreTransaction?.();
      const predicates =
        new relationalStore.RdbPredicates('cryptoparams');
      predicates.equalTo(
        'id', this.cryptoParamId(CRYPTO_SECRET_PARAM_KEYS[i]));
      predicates.equalTo('key', CRYPTO_SECRET_PARAM_KEYS[i]);
      this.store.deleteSync(predicates);
    }
  }

  private pauseCloudSelectionForLocalCryptoTransition(
    reset: boolean
  ): CryptoCloudSelectionSnapshot | null {
    if (this.appContext === null) { return null; }
    const snapshot: CryptoCloudSelectionSnapshot = {
      // Preserve durable optional-table intent even when its runtime schema is
      // temporarily unavailable. A crypto transition must never silently
      // erase a user's Moonlight selection while editing the legacy tables.
      ordinary: this.syncSelection.persistedSelectedBusinessTables(),
      vnc: this.vncSyncSelection.selectedScopes()
    };
    const nextOrdinary: string[] =
      cloudSelectionAfterLocalCryptoTransition(
        snapshot.ordinary, reset);
    const nextVnc: string[] =
      vncSelectionAfterLocalCryptoTransition(
        snapshot.vnc, reset);
    if (!this.syncSelection.replaceSelectedBusinessTables(
      this.appContext, nextOrdinary)) {
      return null;
    }
    if (!this.vncSyncSelection.replaceSelectedScopes(
      this.appContext, nextVnc)) {
      this.syncSelection.replaceSelectedBusinessTables(
        this.appContext, snapshot.ordinary);
      return null;
    }
    return snapshot;
  }

  private restoreCloudSelectionAfterFailedCryptoTransition(
    snapshot: CryptoCloudSelectionSnapshot
  ): void {
    if (this.appContext === null) { return; }
    this.syncSelection.replaceSelectedBusinessTables(
      this.appContext, snapshot.ordinary);
    this.vncSyncSelection.replaceSelectedScopes(
      this.appContext, snapshot.vnc);
  }

  private pushCryptoTransitionTables(
    includeVncReset: boolean = false
  ): void {
    if (!remoteCryptoLifecycleMutationAllowed()) {
      hilog.warn(0x0001, 'CloudSync',
        '远端加密生命周期协议未启用；本机原子变更不会发布为跨设备破坏性操作');
      return;
    }
    this.pushTable('cryptoparams');
    this.pushTable('remotehosts');
    this.pushTable('rdpcredentials');
    this.pushTable('rustdeskrelays');
    this.pushTable('sshkeys');
    this.pushTable('totpentries');
    if (includeVncReset) { this.pushVncResetTable(); }
    else { this.pushTable(VNC_CLOUD_TABLE); }
  }

  /** Decrypt and disable in one store-scoped transaction. */
  async disableCryptoV3(
    crypto: DataCrypto,
    lease: AccountSessionLease | null,
    clearUndecryptable: boolean = false, stageId: string = '',
    interactionGeneration: number = crypto.stateGeneration()
  ): Promise<number> {
    return await this.cryptoLifecycle.disableCryptoV3(crypto, lease, clearUndecryptable, stageId, interactionGeneration);
  }

  /** Local forgotten-password reset of encrypted secrets and KDF material. */
  async resetCryptoV3(
    lease: AccountSessionLease | null,
    interactionGeneration: number = DataCrypto.getInstance().stateGeneration()
  ): Promise<boolean> {
    return await this.cryptoLifecycle.resetCryptoV3(lease, interactionGeneration);
  }

  /** Called wherever cryptoparams change outside a crypto operation: restore, cloud download. */
  private reconcileCryptoLifecycleWithCommittedParams(): void {
    this.cryptoLifecycle.reconcileCryptoLifecycleWithCommittedParams();
  }

  /** A key verified against other parameters would seal new data unreadably. */
  /** 检测加密状态变更并执行对应的本地联动操作 (跨设备同步) */
  checkCryptoStatusChange(_allowRemoteReset: boolean = false): boolean {
    return this.cryptoLifecycle.checkCryptoStatusChange();
  }

  // ==================== Raw CRUD (不解密, 供迁移使用) ====================

  /**
   * Encryption migration changes business rows outside ordinary CRUD. Treat
   * each successful raw write as a normal durable mutation so a process death
   * between the local transformation and cloud upload cannot lose it.
   */
  private runRawMigrationMutation(table: string, recordId: string, operation: string,
    write: () => boolean): boolean {
    if (!this.store || !this.localMutationAllowed()) { return false; }
    try {
      this.store.beginTransaction();
      if (!write()) { throw new Error('raw migration write failed'); }
      if (!this.recordLocalMutation(table, recordId, operation)) {
        throw new Error('raw migration journal failed');
      }
      this.commitTrackedTransaction();
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] raw migration mutation failed table=' +
        table + ' err=' + safeError(err));
      return false;
    }
  }

  loadAllHostsRaw(): RemoteHost[] {
    return this.remoteHostRepo.loadSnapshot(false).hosts;
  }

  loadAllRdpCredentialsRaw(): RdpCredential[] {
    return this.loadAllRdpCredentialsInternal(false);
  }

  loadAllRelaysRaw(): RustDeskRelayConfig[] {
    return this.loadAllRelaysLocalInternal(false);
  }

  loadAllSshKeysRaw(): SshKey[] {
    return this.keyVaultRepo.loadKeys(false).keys;
  }

  loadAllTotpEntriesRaw(): TotpEntry[] {
    return this.keyVaultRepo.loadTotpEntries(false).entries;
  }

  updateHostRaw(host: RemoteHost): boolean {
    if (!this.recordOwnerWriteAllowed(host.userId)) { return false; }
    host.userId = this.currentOwnerScopeId();
    return this.runRawMigrationMutation('remotehosts', host.id, 'crypto_encrypt',
      (): boolean => this.updateHostInternal(host, false));
  }

  updateRdpCredentialRaw(credential: RdpCredential): boolean {
    if (!this.recordOwnerWriteAllowed(credential.userId)) { return false; }
    credential.userId = this.currentOwnerScopeId();
    return this.runRawMigrationMutation('rdpcredentials', credential.id, 'crypto_encrypt',
      (): boolean => this.updateRdpCredentialInternal(credential, false));
  }

  upsertRelayLocalRaw(relay: RustDeskRelayConfig): boolean {
    if (!this.recordOwnerWriteAllowed(relay.userId)) { return false; }
    relay.userId = this.currentOwnerScopeId();
    return this.runRawMigrationMutation('rustdeskrelays', relay.id, 'crypto_encrypt',
      (): boolean => this.upsertRelayLocalInternal(relay, false));
  }

  updateSshKeyRaw(key: SshKey): boolean {
    if (!this.recordOwnerWriteAllowed(key.userId)) { return false; }
    key.userId = this.currentOwnerScopeId();
    return this.runRawMigrationMutation('sshkeys', key.id, 'crypto_encrypt',
      (): boolean => this.updateSshKeyInternal(key, false));
  }

  updateTotpEntryRaw(entry: TotpEntry): boolean {
    if (!this.recordOwnerWriteAllowed(entry.userId)) { return false; }
    entry.userId = this.currentOwnerScopeId();
    return this.runRawMigrationMutation('totpentries', entry.id, 'crypto_encrypt',
      (): boolean => this.updateTotpEntryInternal(entry, false));
  }

  // ==================== RemoteHost CRUD ====================

  /** Prove the primary SSH host is gone before replaying its local log cleanup. */
  committedSshLogDeletions(lease: AccountSessionLease): SshLogDeletionReceipt[] {
    return this.store !== null && this.isLeaseCurrent(lease) ? readSshLogDeletions(this.store, lease) : [];
  }

  acknowledgeSshLogDeletion(lease: AccountSessionLease, receipt: SshLogDeletionReceipt): boolean {
    return this.store !== null && this.isLeaseCurrent(lease) && acknowledgeSshLogDeletion(this.store, lease, receipt);
  }

  remoteHostAbsentForDeletionCleanup(lease: AccountSessionLease, hostId: string): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null || !this.isLeaseCurrent(lease) || hostId.trim() === '') { return false; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const cloud = new relationalStore.RdbPredicates('remotehosts');
      cloud.equalTo('id', hostId);
      this.addCurrentOwnerPredicate(cloud);
      rows = store.querySync(cloud);
      const rowCount: number = rows.rowCount;
      if (rowCount < 0) { return false; }
      if (rowCount > 0) {
        const deletedIndex: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        let visited: number = 0;
        while (rows.goToNextRow()) {
          visited++;
          if (!this.rowIsCloudDeleted(rows, deletedIndex)) { return false; }
        }
        if (visited !== rowCount) { return false; }
      }
      rows.close();
      rows = null;
      const local = new relationalStore.RdbPredicates('localextensions');
      local.equalTo('id', this.localExtensionId(DYNAMIC_LAN_HOST_EXTENSION_TABLE, hostId));
      rows = store.querySync(local, ['id']);
      return rows.rowCount === 0 && this.isLeaseCurrent(lease);
    } catch (_error) {
      return false;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  loadAllHosts(): RemoteHost[] {
    return this.remoteHostRepo.loadSnapshot(true).hosts;
  }

  loadHostsSnapshot(): HostsSnapshotLoadResult {
    return this.remoteHostRepo.loadSnapshot(true);
  }

  /**
   * Load LAN-discovered dynamic hosts from the device-local extension table.
   * These rows deliberately never enter `remotehosts`, its mutation journal,
   * or any CloudDB push path.
   */
  loadAllDynamicLanHosts(): RemoteHost[] {
    return this.loadDynamicLanHostsSnapshot().hosts;
  }

  loadDynamicLanHostsSnapshot(): HostsSnapshotLoadResult {
    const result: RemoteHost[] = [];
    if (!this.store) { return { ok: false, hosts: result }; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('localextensions');
      predicates.equalTo('tablename', DYNAMIC_LAN_HOST_EXTENSION_TABLE);
      rows = this.store.querySync(predicates);
      while (rows.goToNextRow()) {
        const recordId: string = rows.getString(rows.getColumnIndex('recordid'));
        const payload: string = rows.getString(rows.getColumnIndex('payload'));
        if (recordId === '' || payload === '') { continue; }
        try {
          const values: Record<string, string> =
            JSON.parse(payload) as Record<string, string>;
          if (values['ownerid'] !== this.currentOwnerScopeId() ||
            values['schemaversion'] !== '1' || values['hostjson'] === undefined) {
            continue;
          }
          const json: RemoteHostJSON = JSON.parse(values['hostjson']) as RemoteHostJSON;
          const host: RemoteHost = RemoteHost.fromJSON(json);
          if (host.id !== recordId || host.userId !== this.currentOwnerScopeId() ||
            !lanHostUsesLocalOnlyStorage(host) ||
            !lanHostLocalOnlyStorageIsValid(host)) {
            continue;
          }
          const storedPassword: string = values['password'] ?? '';
          const persistentPasswordAllowed: boolean =
            remoteHostPersistentPasswordAllowed(host);
          host.passwordConfigured = persistentPasswordAllowed &&
            storedPassword.length > 0;
          host.password = persistentPasswordAllowed ? this.decryptIfReady(
            DataCrypto.getInstance(), DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
            'password', storedPassword) : '';
          const storedSshKeyData: string = values['sshkeydata'] ?? '';
          host.sshKeyDataConfigured = storedSshKeyData.length > 0;
          host.sshKeyData = this.decryptIfReady(
            DataCrypto.getInstance(), DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
            'sshkeydata', storedSshKeyData);
          const storedSshKeyPassphrase: string = values['sshkeypassphrase'] ?? '';
          host.sshKeyPassphraseConfigured = storedSshKeyPassphrase.length > 0;
          host.sshKeyPassphrase = this.decryptIfReady(
            DataCrypto.getInstance(), DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
            'sshkeypassphrase', storedSshKeyPassphrase);
          const storedProxyPassword: string = values['sshproxypassword'] ?? '';
          host.sshProxyPasswordConfigured = storedProxyPassword.length > 0;
          host.sshProxyPassword = this.decryptIfReady(
            DataCrypto.getInstance(), DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
            'sshproxypassword', storedProxyPassword);
          const storedProxyPassphrase: string = values['sshproxykeypassphrase'] ?? '';
          host.sshProxyKeyPassphraseConfigured = storedProxyPassphrase.length > 0;
          host.sshProxyKeyPassphrase = this.decryptIfReady(
            DataCrypto.getInstance(), DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
            'sshproxykeypassphrase', storedProxyPassphrase);
          restoreLocalRustDeskPhoneChoice(host, values['localrustdeskphonechoice']);
          result.push(host);
        } catch (rowError) {
          hilog.warn(0x0001, 'CloudSync',
            '[CloudStore] invalid dynamic LAN host skipped: ' + safeError(rowError));
        }
      }
      return { ok: true, hosts: result };
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] load dynamic LAN hosts failed: ' + safeError(err));
      return { ok: false, hosts: [] };
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  insertDynamicLanHost(host: RemoteHost): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (Object.keys(this.loadLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id)).length > 0) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '本机动态主机已存在'));
    }
    return this.saveDynamicLanHost(host, false);
  }

  updateDynamicLanHost(host: RemoteHost, explicitClearFields?: Set<string>): boolean {
    if (Object.keys(this.loadLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id)).length === 0) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_found', '未找到本机动态主机'));
    }
    return this.saveDynamicLanHost(host, true, explicitClearFields);
  }

  /**
   * Persist only a discovery-authoritative DHCP address update.
   *
   * This path preserves the existing encrypted password only while the stored
   * host policy permits persistence, and is safe while the crypto key is
   * locked. All non-address configuration comes from the already persisted
   * record rather than from the caller.
   */
  updateDynamicLanHostAddress(host: RemoteHost): boolean {
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'restore_in_progress', '恢复进行中，暂不能更新地址'));
    }
    const values: Record<string, string> =
      this.loadLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id);
    if (values['ownerid'] !== this.currentOwnerScopeId() ||
      values['schemaversion'] !== '1' || values['hostjson'] === undefined) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_found', '未找到本机动态主机'));
    }
    try {
      const current: RemoteHost = RemoteHost.fromJSON(
        JSON.parse(values['hostjson']) as RemoteHostJSON);
      if (current.id !== host.id || current.userId !== this.currentOwnerScopeId() ||
        !lanHostUsesDynamicAddressStorage(current) ||
        !lanHostUsesDynamicAddressStorage(host) || current.protocol !== host.protocol ||
        current.lanDiscoveryIdentity !== host.lanDiscoveryIdentity ||
        host.host.trim() === '' || host.port <= 0 || host.port > 65535 ||
        !Number.isFinite(host.lanLastResolvedAt) || host.lanLastResolvedAt <= 0) {
        return this.setLastMutation(DataMutationResult.failure(
          host.id, 'invalid_data', '动态地址更新与发现身份不匹配'));
      }
      current.host = host.host.trim();
      current.port = host.port;
      current.lanLastResolvedAt = host.lanLastResolvedAt;
      if (current.protocol === 'rustdesk') {
        current.rustdeskDirectHost = current.host;
        current.rustdeskDirectPort = current.port;
      } else {
        current.rdpCertificateRouteIdentity = host.rdpCertificateRouteIdentity;
      }
      values['hostjson'] = JSON.stringify(this.dynamicLanHostJSON(current));
      const safeValues: Record<string, string> =
        sanitizeDynamicLanHostCredentialPayload(current, values).values;
      this.store.beginTransaction();
      if (!this.saveLocalExtension(
        DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id, safeValues)) {
        throw new Error('dynamic LAN address extension update failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] update dynamic LAN address failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'extension_write_failed', '动态地址更新未完成'));
    }
  }

  deleteDynamicLanHost(id: string, sshDeletedAt: number = 0): boolean {
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    try {
      this.store.beginTransaction();
      if (!this.deleteLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, id, sshDeletedAt !== 0) ||
        !this.clearRdpRestrictedAdminHash(id)) {
        throw new Error('dynamic LAN host extension delete failed');
      }
      if (sshDeletedAt !== 0 && !writeSshLogDeletion(this.store, this.currentLease, id, sshDeletedAt)) {
        throw new Error('SSH log deletion receipt failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] delete dynamic LAN host failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        id, 'extension_write_failed', '本机动态主机删除未完成'));
    }
  }

  /** Atomically retract a portable SSH row and replace it with one local-only row. */
  moveSshHostToDeviceLocal(host: RemoteHost, explicitClearFields?: Set<string>): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'restore_in_progress', '恢复进行中，暂不能切换存储范围'));
    }
    if (host.protocol !== 'ssh' || !this.recordOwnerWriteAllowed(host.userId) ||
      !lanHostUsesLocalOnlyStorage(host) || !lanHostLocalOnlyStorageIsValid(host) ||
      Object.keys(this.loadLocalExtension(
        DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id)).length > 0) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', 'SSH 主机不能切换为本机存储'));
    }
    host.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(host.id)) { return false; }
    let code: 'local_write_failed' | 'not_found' |
      'extension_write_failed' | 'journal_write_failed' = 'local_write_failed';
    try {
      const values: Record<string, string> = this.deviceLocalHostValues(host, explicitClearFields);
      this.store.beginTransaction();
      if (!this.saveLocalExtension(
        DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id, values)) {
        code = 'extension_write_failed';
        throw new Error('device-local SSH extension insert failed');
      }
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', host.id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) {
        code = 'not_found';
        throw new Error('portable SSH source row missing');
      }
      if (!this.deleteLocalExtension('remotehosts', host.id)) {
        code = 'extension_write_failed';
        throw new Error('portable SSH extension cleanup failed');
      }
      if (!this.recordLocalMutation('remotehosts', host.id, 'delete')) {
        code = 'journal_write_failed';
        throw new Error('portable SSH deletion journal failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] move SSH host to device-local failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        host.id, code, 'SSH 主机存储范围切换未完成'));
    }
  }

  /** Atomically replace one scoped device-local SSH row with a portable row. */
  moveSshHostToCloud(host: RemoteHost, explicitClearFields?: Set<string>): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'restore_in_progress', '恢复进行中，暂不能切换存储范围'));
    }
    const sourceValues: Record<string, string> =
      this.loadLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id);
    let sourceHost: RemoteHost | null = null;
    try {
      sourceHost = sourceValues['hostjson'] === undefined ? null : RemoteHost.fromJSON(
        JSON.parse(sourceValues['hostjson']) as RemoteHostJSON);
    } catch (_error) {
      sourceHost = null;
    }
    if (host.protocol !== 'ssh' || !this.recordOwnerWriteAllowed(host.userId) ||
      lanHostUsesLocalOnlyStorage(host) || sourceValues['ownerid'] !== this.currentOwnerScopeId() ||
      sourceHost === null || sourceHost.id !== host.id || sourceHost.protocol !== 'ssh') {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', 'SSH 主机不能切换为云同步存储'));
    }
    host.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(host.id)) { return false; }
    let code: 'local_write_failed' | 'extension_write_failed' |
      'journal_write_failed' = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const bucket: relationalStore.ValuesBucket = this.hostToBucket(host, null, explicitClearFields);
      bucket['updatedat'] = Date.now();
      if (!rdbInsertSucceeded(this.store.insertSync('remotehosts', bucket))) {
        throw new Error('portable SSH destination insert failed');
      }
      if (!this.saveHostExtension(host, explicitClearFields) || !this.deleteLocalExtension(
        DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id)) {
        code = 'extension_write_failed';
        throw new Error('device-local SSH extension transition failed');
      }
      if (!this.recordLocalMutation('remotehosts', host.id, 'add')) {
        code = 'journal_write_failed';
        throw new Error('portable SSH insertion journal failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] move SSH host to cloud failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        host.id, code, 'SSH 主机存储范围切换未完成'));
    }
  }

  private dynamicLanHostJSON(host: RemoteHost): RemoteHostJSON {
    const json: RemoteHostJSON = host.toJSON();
    // Dynamic records are complete local rows, but secret material must still
    // live only in its dedicated encrypted payload columns.
    json.password = '';
    json.sshKeyData = '';
    json.sshKeyPassphrase = '';
    json.sshProxyPassword = '';
    json.sshProxyKeyPassphrase = '';
    return json;
  }

  private deviceLocalHostValues(
    host: RemoteHost,
    explicitClearFields?: Set<string>
  ): Record<string, string> {
    const crypto: DataCrypto = DataCrypto.getInstance();
    const values: Record<string, string> = {};
    values['schemaversion'] = '1';
    values['ownerid'] = this.currentOwnerScopeId();
    values['hostjson'] = JSON.stringify(this.dynamicLanHostJSON(host));
    if (hasExplicitRustDeskPhoneChoice(host)) {
      values['localrustdeskphonechoice'] = '1';
    }
    const allowClearPassword: boolean =
      explicitClearFields?.has('password') === true ||
      explicitClearFields?.has('passward') === true ||
      !remoteHostPersistentPasswordAllowed(host);
    values['password'] = this.encryptIfReady(
      crypto, DYNAMIC_LAN_HOST_AAD_TABLE, host.id, 'password',
      remoteHostPersistentPasswordAllowed(host) ? host.password : '',
      allowClearPassword);
    values['sshkeydata'] = this.encryptIfReady(
      crypto, DYNAMIC_LAN_HOST_AAD_TABLE, host.id, 'sshkeydata', host.sshKeyData,
      explicitClearFields?.has('sshkeydata') === true);
    values['sshkeypassphrase'] = this.encryptIfReady(
      crypto, DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
      'sshkeypassphrase', host.sshKeyPassphrase,
      explicitClearFields?.has('sshkeypassphrase') === true);
    values['sshproxypassword'] = this.encryptIfReady(
      crypto, DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
      'sshproxypassword', host.sshProxyPassword,
      explicitClearFields?.has('sshproxypassword') === true);
    values['sshproxykeypassphrase'] = this.encryptIfReady(
      crypto, DYNAMIC_LAN_HOST_AAD_TABLE, host.id,
      'sshproxykeypassphrase', host.sshProxyKeyPassphrase,
      explicitClearFields?.has('sshproxykeypassphrase') === true);
    return values;
  }

  private saveDynamicLanHost(
    host: RemoteHost,
    _updating: boolean,
    explicitClearFields?: Set<string>
  ): boolean {
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(host.userId) ||
      !lanHostUsesLocalOnlyStorage(host) ||
      !lanHostLocalOnlyStorageIsValid(host) ||
      !dynamicLanHostCredentialStateIsPersistable(host)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '本机主机缺少可信的设备私有路由身份'));
    }
    host.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(host.id)) { return false; }
    try {
      const values: Record<string, string> = this.deviceLocalHostValues(host, explicitClearFields);
      this.store.beginTransaction();
      if (!this.saveLocalExtension(DYNAMIC_LAN_HOST_EXTENSION_TABLE, host.id, values) ||
        ((host.protocol !== 'rdp' || normalizeRdpAuthMode(host.rdpAuthMode) !== 'restricted_admin' ||
          normalizeRdpRestrictedAdminSecretSource(host.rdpRestrictedAdminSecretSource) !== 'ntlm_hash') &&
          !this.clearRdpRestrictedAdminHash(host.id))) {
        throw new Error('dynamic LAN host extension save failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] save dynamic LAN host failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'extension_write_failed', '本机动态主机保存未完成'));
    }
  }

  insertHost(host: RemoteHost): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(host.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(host.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(host.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '主机属于其他账号，已拒绝保存'));
    }
    if (lanHostUsesLocalOnlyStorage(host) ||
      remoteHostEndpointIsDevicePrivateForTransfer(
        host.protocol, host.host, host.proxyHost)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '设备私有路由不能写入云同步表'));
    }
    host.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(host.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const failure = this.writeNewHostRows(this.store, host);
      if (failure !== '') { code = failure; throw new Error('host insert failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "insertHost: " + host.label + " (" + host.id + ")");
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] insertHost 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(host.id, code as 'local_write_failed' |
        'extension_write_failed' | 'journal_write_failed', '主机保存未完成'));
    }
  }

  private writeNewHostRows(store: relationalStore.RdbStore, host: RemoteHost):
    '' | 'local_write_failed' | 'extension_write_failed' | 'journal_write_failed' {
    const bucket = this.hostToBucket(host);
    bucket['createdat'] = Date.now();
    bucket['updatedat'] = Date.now();
    if (!rdbInsertSucceeded(store.insertSync('remotehosts', bucket))) { return 'local_write_failed'; }
    if (!this.saveHostExtension(host)) { return 'extension_write_failed'; }
    if (!this.recordLocalMutation('remotehosts', host.id, 'add')) { return 'journal_write_failed'; }
    return '';
  }

  updateHost(host: RemoteHost, explicitClearFields?: Set<string>): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(host.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(host.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(host.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '主机属于其他账号，已拒绝更新'));
    }
    if (lanHostUsesLocalOnlyStorage(host) ||
      remoteHostEndpointIsDevicePrivateForTransfer(
        host.protocol, host.host, host.proxyHost)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '设备私有路由不能写入云同步表'));
    }
    host.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(host.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const legacyPersonalization: RemoteHostLegacyPersonalization | null =
        this.loadRemoteHostLegacyPersonalization(host.id);
      const vb = this.hostToBucket(host, legacyPersonalization, explicitClearFields);
      // D1 P2-A: Always clear legacy physical remotehosts.sshkeypassphrase when saving or
      // explicitly clearing passphrase so an older 3: column value cannot resurrect on reload.
      if (explicitClearFields?.has('sshkeypassphrase') === true || host.sshKeyPassphrase !== '') {
        vb['sshkeypassphrase'] = '';
      }
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', host.id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.updateSync(vb, predicates))) { code = 'not_found'; throw new Error('host update failed'); }
      if (!this.saveHostExtension(host, explicitClearFields)) { code = 'extension_write_failed'; throw new Error('host extension update failed'); }
      if (!this.recordLocalMutation('remotehosts', host.id, 'update')) { code = 'journal_write_failed'; throw new Error('host journal update failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "updateHost: " + host.label + " (" + host.id + ")");
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] updateHost 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(host.id, code as 'local_write_failed' |
        'not_found' | 'extension_write_failed' | 'journal_write_failed', '主机更新未完成'));
    }
  }

  /** Persist only per-device host state; never journal or push a cloud row. */
  updateHostLocalPersonalization(host: RemoteHost): boolean {
    if (isRustDeskTunnelHostId(host.id)) { return this.refuseRustDeskTunnelHost(host.id); }
    if (!this.store) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'not_ready', '本地数据库未就绪'));
    }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(host.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'invalid_data', '主机属于其他账号，已拒绝更新'));
    }
    try {
      this.store.beginTransaction();
      if (!this.saveHostExtension(host)) {
        throw new Error('host local personalization update failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(host.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync',
        '[CloudStore] update local host personalization failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(
        host.id, 'extension_write_failed', '本机主机设置保存未完成'));
    }
  }

  deleteHost(id: string, sshDeletedAt: number = 0): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) { code = 'not_found'; throw new Error('host delete failed'); }
      if (!this.deleteLocalExtension('remotehosts', id) || !this.clearRdpRestrictedAdminHash(id)) {
        code = 'extension_write_failed'; throw new Error('host extension delete failed');
      }
      if (!this.recordLocalMutation('remotehosts', id, 'delete')) { code = 'journal_write_failed'; throw new Error('host journal delete failed'); }
      if (sshDeletedAt !== 0 && !writeSshLogDeletion(this.store, this.currentLease, id, sshDeletedAt)) {
        throw new Error('SSH log deletion receipt failed');
      }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "deleteHost: " + id);
      return this.setLastMutation(DataMutationResult.success(id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteHost 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(id, code as 'local_write_failed' |
        'not_found' | 'extension_write_failed' | 'journal_write_failed', '主机删除未完成'));
    }
  }

  // ==================== RDP Credential CRUD ====================

  loadAllRdpCredentials(): RdpCredential[] {
    return this.loadAllRdpCredentialsSnapshotInternal(true).credentials;
  }

  loadRdpCredentialsSnapshot(): RdpCredentialsSnapshotLoadResult {
    return this.loadAllRdpCredentialsSnapshotInternal(true);
  }

  private loadAllRdpCredentialsInternal(decrypt: boolean): RdpCredential[] {
    return this.loadAllRdpCredentialsSnapshotInternal(decrypt).credentials;
  }

  private loadAllRdpCredentialsSnapshotInternal(decrypt: boolean): RdpCredentialsSnapshotLoadResult {
    const result: RdpCredential[] = [];
    if (!this.store) { return { ok: false, credentials: result }; }
    let rs: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('rdpcredentials');
      predicates.equalTo('userid', this.currentScopeToken.ownerScopeId);
      rs = this.store.querySync(predicates);
      const dfIdx: number = rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rs.goToNextRow()) {
        if (this.rowIsCloudDeleted(rs, dfIdx)) { continue; }
        const credential: RdpCredential = decrypt ? this.rowToRdpCredential(rs) : this.rowToRdpCredentialRaw(rs);
        result.push(credential);
      }
      return { ok: true, credentials: result };
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] loadAllRdpCredentials 失败: ' + JSON.stringify(err));
      return { ok: false, credentials: [] };
    } finally {
      if (rs !== null) { rs.close(); }
    }
  }

  insertRdpCredential(credential: RdpCredential): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(credential.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(credential.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(credential.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        credential.id, 'invalid_data', 'Windows 凭据属于其他账号，已拒绝保存'));
    }
    credential.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(credential.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.rdpCredentialToBucket(credential);
      vb['updatedat'] = Date.now();
      if (!rdbInsertSucceeded(this.store.insertSync('rdpcredentials', vb, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
        code = 'local_write_failed'; throw new Error('rdp credential insert failed');
      }
      if (!this.deleteLocalExtension('rdpcredentials', credential.id)) {
        code = 'extension_write_failed'; throw new Error('rdp credential extension cleanup failed');
      }
      if (!this.recordLocalMutation('rdpcredentials', credential.id, 'add')) {
        code = 'journal_write_failed'; throw new Error('rdp credential journal insert failed');
      }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', 'insertRdpCredential: idHash=' + hashForLog(credential.id));
      return this.setLastMutation(DataMutationResult.success(credential.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] insertRdpCredential 失败: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(credential.id, code as 'local_write_failed' |
        'extension_write_failed' | 'journal_write_failed', 'Windows 凭据保存未完成'));
    }
  }

  updateRdpCredential(credential: RdpCredential, allowExplicitClearPassword: boolean = false): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(credential.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(credential.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(credential.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        credential.id, 'invalid_data', 'Windows 凭据属于其他账号，已拒绝更新'));
    }
    credential.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(credential.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.rdpCredentialToBucket(credential, allowExplicitClearPassword);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('rdpcredentials');
      predicates.equalTo('id', credential.id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.updateSync(vb, predicates))) { code = 'not_found'; throw new Error('rdp credential update failed'); }
      if (!this.deleteLocalExtension('rdpcredentials', credential.id)) {
        code = 'extension_write_failed'; throw new Error('rdp credential extension cleanup failed');
      }
      if (!this.recordLocalMutation('rdpcredentials', credential.id, 'update')) {
        code = 'journal_write_failed'; throw new Error('rdp credential journal update failed');
      }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(credential.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] updateRdpCredential 失败: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(credential.id, code as 'local_write_failed' |
        'not_found' | 'extension_write_failed' | 'journal_write_failed', 'Windows 凭据更新未完成'));
    }
  }

  private updateRdpCredentialInternal(credential: RdpCredential, encrypt: boolean): boolean {
    if (!this.store) { return false; }
    try {
      const vb = encrypt ? this.rdpCredentialToBucket(credential) : this.rdpCredentialToBucketRaw(credential);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('rdpcredentials');
      predicates.equalTo('id', credential.id);
      this.addCurrentOwnerPredicate(predicates);
      const updated: boolean = rdbSingleRowAffected(this.store.updateSync(vb, predicates));
      if (!updated) { return false; }
      return this.deleteLocalExtension('rdpcredentials', credential.id);
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] updateRdpCredential 失败: ' + safeError(err));
      return false;
    }
  }

  deleteRdpCredential(id: string): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('rdpcredentials');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      const deleted: boolean = rdbSingleRowAffected(this.store.deleteSync(predicates));
      if (!deleted) { code = 'not_found'; throw new Error('rdp credential delete failed'); }
      if (!this.deleteLocalExtension('rdpcredentials', id)) { code = 'extension_write_failed'; throw new Error('rdp credential extension delete failed'); }
      if (!this.recordLocalMutation('rdpcredentials', id, 'delete')) { code = 'journal_write_failed'; throw new Error('rdp credential journal delete failed'); }
      this.commitTrackedTransaction();
      return this.setLastMutation(DataMutationResult.success(id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteRdpCredential 失败: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(id, code as 'local_write_failed' |
        'not_found' | 'extension_write_failed' | 'journal_write_failed', 'Windows 凭据删除未完成'));
    }
  }

  // ==================== RustDesk Relay 云同步 ====================

  /** 中继使用独立的 rustdeskrelays 云表；不再把整表 JSON 塞入 cryptoparams。 */
  rustDeskRelayCloudSyncInitialState(): RustDeskRelayCloudSyncState {
    return this.isCloudAvailable() &&
      this.syncableTables().indexOf('rustdeskrelays') >= 0
      ? 'pending' : 'not_configured';
  }

  async syncRelaysToCloudAsync(): Promise<RustDeskRelayCloudSyncOutcome> {
    const outcome = new RustDeskRelayCloudSyncOutcome();
    outcome.state = this.rustDeskRelayCloudSyncInitialState();
    if (outcome.state === 'not_configured') { return outcome; }
    try {
      const result: CloudSyncOperationResult =
        await CloudSyncCoordinator.getInstance()
          .requestAutomaticPush('rustdeskrelays');
      if (!result.ok) {
        outcome.state = 'failed';
        outcome.failureKind = result.failureKind;
      } else if (result.tables.indexOf('rustdeskrelays') >= 0) {
        outcome.state = 'completed';
      } else {
        // Deferred/coalesced work remains represented by the durable local
        // mutation journal and must not be called completed.
        outcome.state = 'pending';
      }
    } catch (_err) {
      outcome.state = 'failed';
      outcome.failureKind = 'unknown';
    }
    return outcome;
  }

  syncRelaysToCloud(): void {
    void this.syncRelaysToCloudAsync();
  }

  /**
   * Compatibility read. Production migration is executed only during account
   * store initialization or after a complete cloud-first apply.
   */
  syncRelaysFromCloud(): RustDeskRelayConfig[] {
    return this.loadAllRelaysLocal();
  }

  // ==================== RustDesk Relay CRUD (本地) ====================

  /**
   * Converts the retired whole-table JSON container without overwriting rows
   * already owned by the current independent relay table. The source value is
   * retained; malformed data receives only a hash and redacted quarantine
   * record so secrets are not duplicated into diagnostics.
   */
  private migrateLegacyRelayJson(): number {
    if (!this.store ||
      this.readLocalMetadataStrict(
        LEGACY_RELAY_JSON_MIGRATION_KEY) === '1') {
      return 0;
    }
    const predicates =
      new relationalStore.RdbPredicates('cryptoparams');
    predicates.equalTo(
      'id', this.cryptoParamId('rustdesk_relays'));
    predicates.equalTo('key', 'rustdesk_relays');
    let found: boolean = false;
    let raw: string = '';
    const rows: relationalStore.ResultSet =
      this.store.querySync(predicates);
    try {
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const valIdx: number = rows.getColumnIndex('value');
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        found = true;
        raw = valIdx >= 0 ? rows.getString(valIdx) : '';
        break;
      }
    } finally {
      rows.close();
    }
    // Do not mark an absent source as complete. A new device can receive the
    // legacy row only after its first cloud-first cryptoparams transfer.
    if (!found) { return 0; }
    const legacyRows: RustDeskRelayJSON[] | null =
      parseLegacyRelayJson(raw);
    if (legacyRows === null) {
      this.quarantineLegacyRelayJson(raw);
      return -1;
    }
    const existingIds: Set<string> = new Set<string>();
    const existingPredicates =
      new relationalStore.RdbPredicates('rustdeskrelays');
    this.addCurrentOwnerPredicate(existingPredicates);
    const existing: relationalStore.ResultSet =
      this.store.querySync(existingPredicates);
    try {
      const dfIdx: number = existing.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      const idIdx: number = existing.getColumnIndex('id');
      while (existing.goToNextRow()) {
        if (this.rowIsCloudDeleted(existing, dfIdx)) { continue; }
        const id: string = idIdx >= 0 ? existing.getString(idIdx) : '';
        if (id !== '') { existingIds.add(id); }
      }
    } finally {
      existing.close();
    }
    let migrated: number = 0;
    let transactionStarted: boolean = false;
    try {
      this.store.beginTransaction();
      transactionStarted = true;
      for (let i = 0; i < legacyRows.length; i++) {
        const legacy: RustDeskRelayConfig =
          RustDeskRelayConfig.fromJSON(legacyRows[i]);
        legacy.userId = this.currentOwnerScopeId();
        if (existingIds.has(legacy.id)) { continue; }
        const bucket: relationalStore.ValuesBucket =
          this.relayToBucketRaw(legacy);
        bucket['createdat'] =
          legacy.createdAt > 0 ? legacy.createdAt : Date.now();
        bucket['updatedat'] =
          legacy.updatedAt > 0 ? legacy.updatedAt : Date.now();
        if (!rdbInsertSucceeded(
          this.store.insertSync('rustdeskrelays', bucket))) {
          throw new Error('legacy relay insert failed');
        }
        existingIds.add(legacy.id);
        migrated++;
      }
      if (migrated > 0 &&
        !this.recordTableMutation(
          'rustdeskrelays', 'legacy_json_migration')) {
        throw new Error('legacy relay journal failed');
      }
      if (!this.writeLocalMetadata(
        LEGACY_RELAY_JSON_MIGRATION_KEY, '1')) {
        throw new Error('legacy relay marker failed');
      }
      this.commitTrackedTransaction();
      return migrated;
    } catch (_error) {
      if (transactionStarted) {
        try {
          this.rollbackTrackedTransaction();
        } catch (_rollbackError) {
          this.suspendCloudAfterStorageFailure('E_LEGACY_RELAY_MIGRATION_ROLLBACK_FAILED');
          return -1;
        }
      }
      // The parsed source is valid. A transient storage failure should leave
      // it eligible for the same migration, with no malformed-data marker.
      hilog.warn(0x0001, 'CloudSync', 'E_LEGACY_RELAY_MIGRATION_DEFERRED');
      return -1;
    }
  }

  private quarantineLegacyRelayJson(raw: string): void {
    if (!this.store) { return; }
    try {
      const bucket: relationalStore.ValuesBucket = {
        id: LEGACY_RELAY_JSON_MIGRATION_ID + ':' +
          this.currentOwnerScopeId(),
        migrationid: LEGACY_RELAY_JSON_MIGRATION_ID,
        tablename: 'cryptoparams',
        recordid: 'rustdesk_relays',
        reason: 'invalid_legacy_relay_json',
        payloadhashsha256: vncPayloadHashSha256(raw),
        payloadciphertext: '',
        redactedsummary:
          'Legacy relay data remains in cryptoparams and requires repair',
        createdat: Date.now()
      };
      this.store.insertSync(
        MIGRATION_QUARANTINE_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
    } catch (_e) {
      hilog.error(0x0001, 'CloudSync',
        '[migrateLegacyRelayJson] 隔离记录写入失败');
    }
  }

  private relayAccountsToJson(relay: RustDeskRelayConfig): string {
    const crypto = DataCrypto.getInstance();
    const items: RustDeskAccountJSON[] = [];
    for (let i = 0; i < relay.accounts.length; i++) {
      const item: RustDeskAccountJSON = relay.accounts[i].toJSON();
      if (item.password !== '') {
        item.password = this.encryptIfReady(
          crypto, 'rustdeskrelays', relay.id,
          'accounts/' + item.id + '/password', item.password);
      }
      items.push(item);
    }
    return JSON.stringify(items);
  }

  private relayAccountsFromJson(json: string, relayId: string): RustDeskAccount[] {
    const accounts: RustDeskAccount[] = [];
    if (json === '') { return accounts; }
    try {
      const crypto = DataCrypto.getInstance();
      const parsed: Array<RustDeskAccountJSON | null> = JSON.parse(json) as Array<RustDeskAccountJSON | null>;
      if (!Array.isArray(parsed)) { return accounts; }
      for (let i = 0; i < parsed.length; i++) {
        const item: RustDeskAccountJSON | null = parsed[i];
        if (item === null || typeof item !== 'object' || Array.isArray(item)) { continue; }
        const account: RustDeskAccount = RustDeskAccount.fromJSON(item);
        if (typeof account.password !== 'string') { account.password = ''; }
        if (account.password !== '') {
          account.password = this.decryptIfReady(
            crypto, 'rustdeskrelays', relayId,
            'accounts/' + account.id + '/password', account.password);
        }
        accounts.push(account);
      }
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] relay accounts JSON 解析失败: ' + JSON.stringify(err));
    }
    return accounts;
  }

  private relayAccountsFromJsonRaw(json: string): RustDeskAccount[] {
    const accounts: RustDeskAccount[] = [];
    if (json === '') { return accounts; }
    try {
      const parsed: RustDeskAccountJSON[] = JSON.parse(json) as RustDeskAccountJSON[];
      for (let i = 0; i < parsed.length; i++) {
        accounts.push(RustDeskAccount.fromJSON(parsed[i]));
      }
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] relay raw accounts JSON 解析失败: ' + JSON.stringify(err));
    }
    return accounts;
  }

  private relayToBucket(
    relay: RustDeskRelayConfig,
    explicitClearFields?: Set<string>
  ): relationalStore.ValuesBucket {
    const crypto = DataCrypto.getInstance();
    const vb: relationalStore.ValuesBucket = {} as relationalStore.ValuesBucket;
    vb['id'] = relay.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['idserver'] = relay.idServer;
    vb['idserverport'] = relay.idServerPort;
    vb['relayserver'] = relay.relayServer;
    vb['relayport'] = relay.relayPort;
    vb['apiserver'] = relay.apiServer;
    vb['apiusername'] = relay.apiUsername;
    vb['apipassword'] = this.encryptIfReady(
      crypto, 'rustdeskrelays', relay.id, 'apipassword', relay.apiPassword,
      explicitClearFields?.has('apipassword') === true);
    vb['key'] = this.encryptIfReady(
      crypto, 'rustdeskrelays', relay.id, 'key',
      rustDeskRelayKeyForStorage(relay.key, relay.keyMode),
      explicitClearFields?.has('key') === true);
    vb['healthstatus'] = relay.healthStatus;
    vb['healthlatency'] = relay.healthLatency;
    vb['healthcheckedat'] = relay.healthCheckedAt;
    vb['apiloginstatus'] = relay.apiLoginStatus;
    vb['accountsjson'] = this.relayAccountsToJson(relay);
    vb['syncversion'] = relay.syncVersion;
    vb['updatedat'] = relay.updatedAt;
    return vb;
  }

  private relayToBucketRaw(relay: RustDeskRelayConfig): relationalStore.ValuesBucket {
    const items: RustDeskAccountJSON[] = [];
    for (let i = 0; i < relay.accounts.length; i++) {
      items.push(relay.accounts[i].toJSON());
    }
    const vb: relationalStore.ValuesBucket = {} as relationalStore.ValuesBucket;
    vb['id'] = relay.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['idserver'] = relay.idServer;
    vb['idserverport'] = relay.idServerPort;
    vb['relayserver'] = relay.relayServer;
    vb['relayport'] = relay.relayPort;
    vb['apiserver'] = relay.apiServer;
    vb['apiusername'] = relay.apiUsername;
    vb['apipassword'] = relay.apiPassword;
    vb['key'] = relay.key;
    vb['healthstatus'] = relay.healthStatus;
    vb['healthlatency'] = relay.healthLatency;
    vb['healthcheckedat'] = relay.healthCheckedAt;
    vb['apiloginstatus'] = relay.apiLoginStatus;
    vb['accountsjson'] = JSON.stringify(items);
    vb['syncversion'] = relay.syncVersion;
    vb['updatedat'] = relay.updatedAt;
    return vb;
  }

  private rustDeskRelayPersistencePort(
    relay: RustDeskRelayConfig
  ): RustDeskRelayPersistencePort {
    return {
      beginTransaction: (): void => {
        if (!this.store) { throw new Error('relay store unavailable'); }
        this.store.beginTransaction();
      },
      upsertRelay: (): boolean =>
        this.upsertRelayLocalInternal(relay, true),
      writeControlPlaneProfile: (): boolean =>
        this.writeRustDeskRelayControlPlaneProfile(relay),
      recordMutationJournal: (): boolean =>
        this.recordLocalMutation(
          'rustdeskrelays', relay.id, 'upsert'),
      commit: (): void => {
        if (!this.store) { throw new Error('relay store unavailable'); }
        this.commitTrackedTransaction();
      },
      rollback: (): void => {
        if (!this.store) { throw new Error('relay store unavailable'); }
        this.rollbackTrackedTransaction();
      },
      readback: (): RustDeskRelayConfig | null =>
        this.loadRelayById(relay.id)
    };
  }

  private commitRelayPersistenceResult(
    relay: RustDeskRelayConfig,
    attemptId: string
  ): DataMutationResult {
    const relayFingerprint: string = rustDeskRelayIdFingerprint(relay.id);
    hilog.info(0x0001, 'RustDeskSave', 'attempt=' + attemptId + ' relay=' +
      relayFingerprint + ' stage=waiting_gate');
    const storeReady: boolean = this.store !== null;
    const mutationAllowed: boolean =
      storeReady && this.localMutationAllowed();
    const ownerAllowed: boolean = mutationAllowed &&
      this.recordOwnerWriteAllowed(relay.userId);
    const sensitiveAllowed: boolean = ownerAllowed &&
      this.sensitiveWriteAllowed(relay.id);
    const gate: RustDeskRelayPersistenceGate = {
      storeReady,
      localMutationAllowed: mutationAllowed,
      ownerAllowed,
      sensitiveWriteAllowed: sensitiveAllowed,
      sensitiveFailure: sensitiveAllowed
        ? null : this.getLastMutationResult()
    };
    const blocked: DataMutationResult | null =
      rustDeskRelayPersistenceGateResult(relay.id, gate);
    if (blocked !== null) {
      this.setLastMutation(blocked);
      return this.getLastMutationResult();
    }
    relay.userId = this.currentOwnerScopeId();
    hilog.info(0x0001, 'RustDeskSave', 'attempt=' + attemptId +
      ' relay=' + relayFingerprint + ' stage=committing');
    const result: DataMutationResult =
      commitRustDeskRelayPersistence(
        relay, this.rustDeskRelayPersistencePort(relay));
    if (!result.ok) {
      hilog.error(0x0001, 'RustDeskSave', 'attempt=' + attemptId + ' relay=' +
        relayFingerprint + ' stage=committing code=' +
        result.code + ' committed=false rolled_back=true');
      this.setLastMutation(result);
      return this.getLastMutationResult();
    }
    this.setLastMutation(result);
    return this.getLastMutationResult();
  }

  private verifyRelayPersistenceResult(
    relay: RustDeskRelayConfig,
    attemptId: string
  ): DataMutationResult {
    const relayFingerprint: string =
      rustDeskRelayIdFingerprint(relay.id);
    hilog.info(0x0001, 'RustDeskSave', 'attempt=' + attemptId + ' relay=' +
      relayFingerprint + ' stage=verifying');
    const result: DataMutationResult =
      verifyRustDeskRelayPersistence(
        relay, this.rustDeskRelayPersistencePort(relay));
    this.setLastMutation(result);
    if (!result.ok) {
      hilog.error(0x0001, 'RustDeskSave', 'attempt=' + attemptId + ' relay=' +
        relayFingerprint + ' stage=verifying code=' +
        result.code + ' committed=true');
      return this.getLastMutationResult();
    }
    hilog.info(0x0001, 'RustDeskSave', 'attempt=' + attemptId + ' relay=' +
      relayFingerprint + ' stage=completed code=ok committed=true');
    return this.getLastMutationResult();
  }

  upsertRelayResult(
    relay: RustDeskRelayConfig,
    attemptId: string = ''
  ): DataMutationResult {
    const committed: DataMutationResult =
      this.commitRelayPersistenceResult(relay, attemptId);
    return committed.ok
      ? this.verifyRelayPersistenceResult(relay, attemptId)
      : committed;
  }

  async upsertRelayResultAsync(
    relay: RustDeskRelayConfig,
    attemptId: string = '',
    onStage: ((stage: DataMutationStage) => void) | null = null
  ): Promise<DataMutationResult> {
    if (onStage !== null) { onStage('waiting_gate'); }
    await new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 0);
    });
    if (onStage !== null) { onStage('committing'); }
    await new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 0);
    });
    const committed: DataMutationResult =
      this.commitRelayPersistenceResult(relay, attemptId);
    if (!committed.ok) { return committed; }
    if (onStage !== null) { onStage('verifying'); }
    await new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, 0);
    });
    return this.verifyRelayPersistenceResult(relay, attemptId);
  }

  upsertRelay(relay: RustDeskRelayConfig): boolean {
    const result: DataMutationResult =
      this.upsertRelayResult(relay);
    if (result.ok) { this.syncRelaysToCloud(); }
    return result.ok;
  }

  deleteRelay(id: string): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) { code = 'not_found'; throw new Error('relay delete failed'); }
      if (!this.deleteRustDeskRelayControlPlaneProfile(id)) {
        code = 'metadata_write_failed'; throw new Error('relay profile metadata delete failed');
      }
      if (!this.recordLocalMutation('rustdeskrelays', id, 'delete')) {
        code = 'journal_write_failed'; throw new Error('relay journal failed');
      }
      this.commitTrackedTransaction();
      this.setLastMutation(DataMutationResult.success(id));
      this.syncRelaysToCloud();
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteRelay transaction failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(id, code as 'local_write_failed' |
        'not_found' | 'metadata_write_failed' | 'journal_write_failed', 'RustDesk 中继删除未完成'));
    }
  }

  loadAllRelays(): RustDeskRelayConfig[] {
    // 分布式表已完成端云合并；读取时绝不再把旧 JSON 反向写回云端。
    return this.loadAllRelaysLocal();
  }

  loadRelaysSnapshot(): RelaysSnapshotLoadResult {
    return this.loadAllRelaysLocalSnapshotInternal(true);
  }

  private relayFromCurrentRow(
    rows: relationalStore.ResultSet,
    decrypt: boolean
  ): RustDeskRelayConfig {
    const crypto = DataCrypto.getInstance();
    const relay = new RustDeskRelayConfig();
    relay.id = rows.getString(rows.getColumnIndex('id'));
    relay.userId = rows.getString(
      rows.getColumnIndex('userid'));
    relay.idServer = rows.getString(
      rows.getColumnIndex('idserver'));
    relay.idServerPort = rows.getLong(
      rows.getColumnIndex('idserverport'));
    relay.relayServer = rows.getString(
      rows.getColumnIndex('relayserver'));
    relay.relayPort = rows.getLong(
      rows.getColumnIndex('relayport'));
    relay.apiServer = rows.getString(
      rows.getColumnIndex('apiserver'));
    relay.apiUsername = rows.getString(
      rows.getColumnIndex('apiusername'));
    const apiPassword: string = rows.getString(
      rows.getColumnIndex('apipassword'));
    const key: string = rows.getString(
      rows.getColumnIndex('key'));
    relay.apiPassword = decrypt ? this.decryptIfReady(
      crypto, 'rustdeskrelays', relay.id,
      'apipassword', apiPassword) : apiPassword;
    if (decrypt) {
      const storedKey = rustDeskRelayKeyFromStorage(
        this.decryptIfReady(
          crypto, 'rustdeskrelays', relay.id, 'key', key));
      relay.key = storedKey.key;
      relay.keyMode = storedKey.mode;
    } else {
      relay.key = key;
    }
    relay.healthStatus = rows.getString(
      rows.getColumnIndex('healthstatus'));
    relay.healthLatency = rows.getLong(
      rows.getColumnIndex('healthlatency'));
    relay.healthCheckedAt = rows.getLong(
      rows.getColumnIndex('healthcheckedat'));
    relay.apiLoginStatus = rows.getString(
      rows.getColumnIndex('apiloginstatus'));
    const accountsColumn: number =
      rows.getColumnIndex('accountsjson');
    if (accountsColumn >= 0) {
      relay.accounts = decrypt
        ? this.relayAccountsFromJson(
          rows.getString(accountsColumn), relay.id)
        : this.relayAccountsFromJsonRaw(
          rows.getString(accountsColumn));
    }
    relay.controlPlaneProfile =
      this.readRustDeskRelayControlPlaneProfile(relay.id);
    relay.syncVersion = rows.getLong(
      rows.getColumnIndex('syncversion'));
    relay.createdAt = rows.getLong(
      rows.getColumnIndex('createdat'));
    const updatedAtColumn: number =
      rows.getColumnIndex('updatedat');
    relay.updatedAt = updatedAtColumn >= 0
      ? rows.getLong(updatedAtColumn) : 0;
    return relay;
  }

  loadRelayById(id: string): RustDeskRelayConfig | null {
    const normalized: string = id.trim();
    if (!this.store || normalized === '') { return null; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates =
        new relationalStore.RdbPredicates('rustdeskrelays');
      predicates.equalTo('id', normalized);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        return this.relayFromCurrentRow(rows, true);
      }
      return null;
    } catch (err) {
      hilog.error(0x0001, 'RustDeskSave',
        'stable-id readback failed relay=' +
        rustDeskRelayIdFingerprint(normalized) +
        ' error=' + safeError(err));
      return null;
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  // ---- 本地 CRUD (不触发云同步, 供内部和 sync 方法使用) ----

  upsertRelayLocal(relay: RustDeskRelayConfig): boolean {
    if (!this.localMutationAllowed()) { return false; }
    if (!this.recordOwnerWriteAllowed(relay.userId)) { return false; }
    relay.userId = this.currentOwnerScopeId();
    return this.upsertRelayLocalInternal(relay, true);
  }

  private upsertRelayLocalInternal(relay: RustDeskRelayConfig, encrypt: boolean): boolean {
    if (!this.store) { return false; }
    if (!this.recordOwnerWriteAllowed(relay.userId)) { return false; }
    relay.userId = this.currentOwnerScopeId();
    try {
      const updatedAt: number = Date.now();
      relay.updatedAt = updatedAt;
      const vb = encrypt ? this.relayToBucket(relay) : this.relayToBucketRaw(relay);
      vb['updatedat'] = updatedAt;
      const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
      predicates.equalTo('id', relay.id);
      this.addCurrentOwnerPredicate(predicates);
      let exists: boolean = false;
      const rs = this.store.querySync(predicates);
      try {
        exists = rs.rowCount > 0;
      } finally {
        rs.close();
      }
      if (exists) {
        return rdbSingleRowAffected(this.store.updateSync(vb, predicates));
      } else {
        vb['createdat'] = Date.now();
        return rdbInsertSucceeded(this.store.insertSync('rustdeskrelays', vb));
      }
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] upsertRelay 失败: ' + JSON.stringify(err));
      return false;
    }
  }

  deleteRelayLocal(id: string): boolean {
    if (!this.localMutationAllowed() || !this.store) { return false; }
    try {
      const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      return rdbSingleRowAffected(this.store.deleteSync(predicates));
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteRelay 失败: ' + JSON.stringify(err));
      return false;
    }
  }

  loadAllRelaysLocal(): RustDeskRelayConfig[] {
    return this.loadAllRelaysLocalSnapshotInternal(true).relays;
  }

  private loadAllRelaysLocalInternal(decrypt: boolean): RustDeskRelayConfig[] {
    return this.loadAllRelaysLocalSnapshotInternal(decrypt).relays;
  }

  private loadAllRelaysLocalSnapshotInternal(decrypt: boolean): RelaysSnapshotLoadResult {
    const result: RustDeskRelayConfig[] = [];
    if (!this.store) { return { ok: false, relays: result }; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('rustdeskrelays');
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        result.push(
          this.relayFromCurrentRow(rows, decrypt));
      }
      return { ok: true, relays: result };
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', '[CloudStore] loadAllRelays 失败: ' + JSON.stringify(err));
      return { ok: false, relays: [] };
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  /** @deprecated Compatibility entry point; still uses the sole coordinator. */
  syncHosts(_userId: string, callback?: () => void): void {
    CloudSyncCoordinator.getInstance().requestAutomaticPush('remotehosts')
      .then((result): void => { if (result.ok && callback) { callback(); } });
  }

  private loadRemoteHostLegacyPersonalization(
    id: string
  ): RemoteHostLegacyPersonalization | null {
    if (!this.store || id === '') { return null; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates);
      const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      let foundRow: boolean = false;
      while (rows.goToNextRow()) {
        if (this.rowIsCloudDeleted(rows, dfIdx)) { continue; }
        foundRow = true;
        break;
      }
      if (!foundRow) { return null; }
      const displayIndex: number = rows.getColumnIndex('displayconfig');
      const rawDisplay: string = displayIndex >= 0 ? rows.getString(displayIndex) : '{}';
      const displayPayload: RemoteHostDisplayPayload = decodeRemoteHostDisplayPayload(rawDisplay);
      const adaptiveColumnIndex: number = rows.getColumnIndex('rustdeskadaptiveorientation');
      const adaptiveExtension: string =
        displayPayload.extension['rustdeskadaptiveorientation'] || '';
      const adaptive: boolean = adaptiveExtension === '1' ||
        (adaptiveExtension === '' && adaptiveColumnIndex >= 0 &&
          rows.getString(adaptiveColumnIndex) === '1');
      const connectedIndex: number = rows.getColumnIndex('lastconnected');
      const healthIndex: number = rows.getColumnIndex('lasthealth');
      const latencyIndex: number = rows.getColumnIndex('lastlatency');
      const proLastSeenIndex: number = rows.getColumnIndex('rustdeskprolastseenat');
      const proSyncErrorIndex: number = rows.getColumnIndex('rustdeskprosyncerror');
      const result: RemoteHostLegacyPersonalization = {
        displayConfigJson: displayPayload.displayConfigJson || '{}',
        lastConnected: connectedIndex >= 0 ? rows.getLong(connectedIndex) : 0,
        lastHealth: healthIndex >= 0 ? rows.getLong(healthIndex) : 0,
        lastLatency: latencyIndex >= 0 ? rows.getLong(latencyIndex) : 0,
        rustdeskAdaptiveOrientation: adaptive,
        rustdeskProLastSeenAt: proLastSeenIndex >= 0 ? rows.getLong(proLastSeenIndex) : 0,
        rustdeskProSyncError: proSyncErrorIndex >= 0 ? rows.getString(proSyncErrorIndex) : ''
      };
      return result;
    } catch (err) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] read legacy host personalization failed: ' + safeError(err));
      return null;
    } finally {
      if (rows !== null) { try { rows.close(); } catch (_ignored) {} }
    }
  }

  /**
   * Stored displayconfig of an existing host row ('' for a new host), so a
   * save can keep fields a newer version wrote (F6).
   */
  private storedRemoteHostDisplayConfig(hostId: string): string {
    if (!this.store || hostId === '') { return ''; }
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', hostId);
      this.addCurrentOwnerPredicate(predicates);
      rows = this.store.querySync(predicates, ['displayconfig']);
      if (!rows.goToFirstRow()) { return ''; }
      const index: number = rows.getColumnIndex('displayconfig');
      return index >= 0 && !rows.isColumnNull(index) ? rows.getString(index) : '';
    } catch (_e) {
      return '';
    } finally {
      if (rows !== null) { rows.close(); }
    }
  }

  private hostToBucket(
    h: RemoteHost,
    legacyPersonalization: RemoteHostLegacyPersonalization | null = null,
    explicitClearFields?: Set<string>
  ): relationalStore.ValuesBucket {
    h.normalizeRdpAuthentication();
    const crypto = DataCrypto.getInstance();
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = h.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['label'] = h.label;
    vb['protocol'] = h.protocol;
    vb['host'] = h.host;
    vb['port'] = h.port;
    vb['username'] = h.username;
    // `passward` is the immutable existing cloud contract. `password` is a
    // retired local shadow and must never be populated again.
    const allowClearPassward: boolean =
      explicitClearFields?.has('passward') === true ||
      explicitClearFields?.has('password') === true ||
      !remoteHostPersistentPasswordAllowed(h);
    vb['passward'] = this.encryptIfReady(
      crypto, 'remotehosts', h.id, 'passward', h.password, allowClearPassward);
    vb['customhostname'] = h.customHostname;
    vb['sshusekey'] = h.sshUseKey ? 1 : 0;
    vb['sshkeypath'] = h.sshKeyPath;
    vb['sshkeydata'] = this.encryptIfReady(
      crypto, 'remotehosts', h.id, 'sshkeydata', h.sshKeyData,
      explicitClearFields?.has('sshkeydata') === true);
    vb['sshkeypassphrase'] = this.encryptIfReady(
      crypto, 'remotehosts', h.id, 'sshkeypassphrase', h.sshKeyPassphrase,
      explicitClearFields?.has('sshkeypassphrase') === true);
    vb['sshkeyid'] = h.sshKeyId;
    const clearedTrust: relationalStore.ValuesBucket =
      this.clearedRemoteHostDeviceTrustBucket();
    const clearedTrustKeys: string[] = Object.keys(clearedTrust);
    for (let i = 0; i < clearedTrustKeys.length; i++) {
      vb[clearedTrustKeys[i]] = clearedTrust[clearedTrustKeys[i]];
    }
    vb['proxyhost'] = h.proxyHost;
    vb['proxyport'] = h.proxyPort;
    vb['proxyusername'] = h.proxyUsername;
    vb['gatewayhost'] = h.gatewayHost;
    vb['gatewayport'] = h.gatewayPort;
    const cloudExtensionValues: Record<string, string> = this.hostCloudExtensionValues(h);
    if (legacyPersonalization !== null) {
      cloudExtensionValues['rustdeskadaptiveorientation'] =
        legacyPersonalization.rustdeskAdaptiveOrientation ? '1' : '0';
      cloudExtensionValues['rustdeskprolastseenat'] =
        legacyPersonalization.rustdeskProLastSeenAt.toString();
      cloudExtensionValues['rustdeskprosyncerror'] =
        legacyPersonalization.rustdeskProSyncError;
    }
    vb['displayconfig'] = remoteHostDisplayConfigWithForwardFields(
      this.storedRemoteHostDisplayConfig(h.id),
      encodeRemoteHostDisplayPayload(
        legacyPersonalization === null ? JSON.stringify(h.displayConfig.toJSON()) :
          legacyPersonalization.displayConfigJson,
        projectRemoteHostCloudExtension(cloudExtensionValues)
      ));
    vb['locked'] = h.locked ? 1 : 0;
    vb['locktype'] = h.lockType;
    vb['groupid'] = h.groupId;
    vb['sortorder'] = h.sortOrder;
    vb['icon'] = h.icon;
    vb['lastconnected'] = legacyPersonalization === null ? h.lastConnected :
      legacyPersonalization.lastConnected;
    vb['lasthealth'] = legacyPersonalization === null ? h.lastHealth :
      legacyPersonalization.lastHealth;
    vb['lastlatency'] = legacyPersonalization === null ? h.lastLatency :
      legacyPersonalization.lastLatency;
    vb['rustdeskrelayid'] = h.rustdeskRelayId;
    vb['rustdeskaccountid'] = h.rustdeskAccountId;
    vb['rustdeskpasswordmode'] = h.rustdeskPasswordMode;
    vb['rustdeskauthmode'] = h.rustdeskAuthMode;
    vb['rustdeskdirectenabled'] = h.rustdeskDirectEnabled ? 1 : 0;
    vb['rustdeskdirecthost'] = h.rustdeskDirectHost;
    vb['rustdeskdirectport'] = h.rustdeskDirectPort;
    vb['rdpcredentialid'] = h.rdpCredentialId;
    vb['sourcetype'] = h.sourceType;
    vb['syncversion'] = h.syncVersion;
    vb['createdat'] = h.createdAt;
    return this.cloudBucket('remotehosts', vb);
  }

  private rowToHost(rs: relationalStore.ResultSet, scope: ScopedRdbRead): RemoteHost {
    const crypto = DataCrypto.getInstance();
    // 安全读取: 列不存在时返回空字符串, 不抛异常
    const getStr = (col: string): string => {
      const idx: number = rs.getColumnIndex(col);
      return idx >= 0 ? rs.getString(idx) : '';
    };
    const h = new RemoteHost();
    h.id = getStr('id');
    h.userId = getStr('userid');
    h.label = getStr('label');
    h.protocol = getStr('protocol');
    h.host = getStr('host');
    h.port = rs.getLong(rs.getColumnIndex('port'));
    const dcJson: string = getStr('displayconfig') || '{}';
    const displayPayload: RemoteHostDisplayPayload = decodeRemoteHostDisplayPayload(dcJson);
    const credentialPolicyRow: Record<string, string> = {};
    credentialPolicyRow['protocol'] = h.protocol;
    credentialPolicyRow['displayconfig'] = dcJson;
    const connectTimeRdp: boolean =
      remoteHostRowUsesConnectTimeRdpCredentials(credentialPolicyRow);
    h.username = connectTimeRdp ? '' : getStr('username');
    const storedPassword: string = getStr('passward') || getStr('password');
    h.passwordConfigured = !connectTimeRdp && storedPassword.length > 0;
    h.password = connectTimeRdp ? '' : this.decryptIfReady(
      crypto, 'remotehosts', h.id, 'passward', storedPassword, '', scope);
    h.customHostname = getStr('customhostname');
    h.sshUseKey = rs.getLong(rs.getColumnIndex('sshusekey')) !== 0;
    h.sshKeyPath = getStr('sshkeypath');
    const storedSshKeyData: string = getStr('sshkeydata');
    h.sshKeyDataConfigured = storedSshKeyData.length > 0;
    h.sshKeyData = this.decryptIfReady(
      crypto, 'remotehosts', h.id, 'sshkeydata', storedSshKeyData, '', scope);
    const storedSshKeyPassphrase: string = getStr('sshkeypassphrase');
    h.sshKeyPassphraseConfigured = storedSshKeyPassphrase.length > 0;
    h.sshKeyPassphrase = this.decryptIfReady(
      crypto, 'remotehosts', h.id, 'sshkeypassphrase', storedSshKeyPassphrase, '', scope);
    h.sshKeyId = getStr('sshkeyid');
    h.sshHostKeyAlgorithm = getStr('sshhostkeyalgorithm');
    h.sshHostKeyFingerprintSha256 = getStr('sshhostkeyfingerprintsha256');
    h.sshHostKeyRawBase64 = getStr('sshhostkeyrawbase64');
    h.sshHostKeyTrustedAt = rs.getLong(rs.getColumnIndex('sshhostkeytrustedat'));
    const hkTrustIdx: number = rs.getColumnIndex('sshhostkeytrustmode');
    h.sshHostKeyTrustMode = hkTrustIdx >= 0 ? rs.getLong(hkTrustIdx) : 0;
    h.rdpCertificateFingerprintSha256 = getStr('rdpcertificatefingerprintsha256');
    h.rdpCertificateSubject = getStr('rdpcertificatesubject');
    h.rdpCertificateIssuer = getStr('rdpcertificateissuer');
    h.rdpCertificateCommonName = getStr('rdpcertificatecommonname');
    const rdpCertNotBeforeIdx: number = rs.getColumnIndex('rdpcertificatenotbeforems');
    h.rdpCertificateNotBeforeMs = rdpCertNotBeforeIdx >= 0 ? rs.getLong(rdpCertNotBeforeIdx) : 0;
    const rdpCertNotAfterIdx: number = rs.getColumnIndex('rdpcertificatenotafterms');
    h.rdpCertificateNotAfterMs = rdpCertNotAfterIdx >= 0 ? rs.getLong(rdpCertNotAfterIdx) : 0;
    const rdpCertTrustedAtIdx: number = rs.getColumnIndex('rdpcertificatetrustedat');
    h.rdpCertificateTrustedAt = rdpCertTrustedAtIdx >= 0 ? rs.getLong(rdpCertTrustedAtIdx) : 0;
    const rdpCertTrustModeIdx: number = rs.getColumnIndex('rdpcertificatetrustmode');
    h.rdpCertificateTrustMode = rdpCertTrustModeIdx >= 0 ? rs.getLong(rdpCertTrustModeIdx) : 0;
    const allowRootIdx: number = rs.getColumnIndex('rdpcertificateallowuntrustedroot');
    h.rdpCertificateAllowUntrustedRoot = allowRootIdx >= 0 && rs.getLong(allowRootIdx) === 1;
    const allowMismatchIdx: number = rs.getColumnIndex('rdpcertificateallowhostmismatch');
    h.rdpCertificateAllowHostMismatch = allowMismatchIdx >= 0 && rs.getLong(allowMismatchIdx) === 1;
    const rdpGatewayCertNotBeforeIdx: number = rs.getColumnIndex('rdpgatewaycertificatenotbeforems');
    h.rdpGatewayCertificateNotBeforeMs = rdpGatewayCertNotBeforeIdx >= 0 ?
      rs.getLong(rdpGatewayCertNotBeforeIdx) : 0;
    const rdpGatewayCertNotAfterIdx: number = rs.getColumnIndex('rdpgatewaycertificatenotafterms');
    h.rdpGatewayCertificateNotAfterMs = rdpGatewayCertNotAfterIdx >= 0 ?
      rs.getLong(rdpGatewayCertNotAfterIdx) : 0;
    const rdpGatewayCertTrustModeIdx: number = rs.getColumnIndex('rdpgatewaycertificatetrustmode');
    h.rdpGatewayCertificateTrustMode = rdpGatewayCertTrustModeIdx >= 0 ?
      rs.getLong(rdpGatewayCertTrustModeIdx) : 0;
    const rdpGatewayAllowRootIdx: number = rs.getColumnIndex('rdpgatewaycertificateallowuntrustedroot');
    h.rdpGatewayCertificateAllowUntrustedRoot = rdpGatewayAllowRootIdx >= 0 &&
      rs.getLong(rdpGatewayAllowRootIdx) === 1;
    const rdpGatewayAllowMismatchIdx: number = rs.getColumnIndex('rdpgatewaycertificateallowhostmismatch');
    h.rdpGatewayCertificateAllowHostMismatch = rdpGatewayAllowMismatchIdx >= 0 &&
      rs.getLong(rdpGatewayAllowMismatchIdx) === 1;
    h.rdpGatewayCertificateFingerprintSha256 = getStr('rdpgatewaycertificatefingerprintsha256');
    h.rdpGatewayCertificateSubject = getStr('rdpgatewaycertificatesubject');
    h.rdpGatewayCertificateIssuer = getStr('rdpgatewaycertificateissuer');
    h.rdpGatewayCertificateCommonName = getStr('rdpgatewaycertificatecommonname');
    h.rdpGatewayCertificateRouteIdentity = getStr('rdpgatewaycertificaterouteidentity');
    h.proxyHost = rs.getString(rs.getColumnIndex('proxyhost'));
    h.proxyPort = rs.getLong(rs.getColumnIndex('proxyport'));
    h.proxyUsername = rs.getString(rs.getColumnIndex('proxyusername'));
    h.gatewayHost = rs.getString(rs.getColumnIndex('gatewayhost'));
    h.gatewayPort = rs.getLong(rs.getColumnIndex('gatewayport'));
    h.rdpEndpointMode = getStr('rdpendpointmode');
    h.rdpGatewayTransport = getStr('rdpgatewaytransport') || 'auto';
    h.rdpGatewayServerName = getStr('rdpgatewayservername');
    if (displayPayload.displayConfigJson) {
      try {
        h.displayConfig = DisplayConfig.fromJSON(
          JSON.parse(displayPayload.displayConfigJson) as DisplayConfigJSON);
      }
      catch (_displayError) {
        // Display metadata may recover from defaults independently of secrets.
        hilog.warn(0x0001, 'CloudSync', 'E_HOST_DISPLAY_METADATA_INVALID');
      }
    }
    h.locked = rs.getLong(rs.getColumnIndex('locked')) !== 0;
    h.lockType = rs.getLong(rs.getColumnIndex('locktype'));
    h.groupId = rs.getString(rs.getColumnIndex('groupid'));
    h.sortOrder = rs.getLong(rs.getColumnIndex('sortorder'));
    h.icon = rs.getString(rs.getColumnIndex('icon'));
    h.lastConnected = rs.getLong(rs.getColumnIndex('lastconnected'));
    h.lastHealth = rs.getLong(rs.getColumnIndex('lasthealth'));
    h.lastLatency = rs.getLong(rs.getColumnIndex('lastlatency'));
    h.rustdeskRelayId = getStr('rustdeskrelayid');
    h.rustdeskAccountId = getStr('rustdeskaccountid');
    const rdPwdModeIdx: number = rs.getColumnIndex('rustdeskpasswordmode');
    h.rustdeskPasswordMode = rdPwdModeIdx >= 0 && rs.getLong(rdPwdModeIdx) === 1 ? 1 : 0;
    const rdAuthModeIdx: number = rs.getColumnIndex('rustdeskauthmode');
    h.rustdeskAuthMode = rdAuthModeIdx >= 0 && rs.getString(rdAuthModeIdx) === 'request_approval' ?
      'request_approval' : 'password';
    const rdDirectEnabledIdx: number = rs.getColumnIndex('rustdeskdirectenabled');
    h.rustdeskDirectEnabled = rdDirectEnabledIdx >= 0 && rs.getLong(rdDirectEnabledIdx) === 1;
    h.rustdeskDirectHost = getStr('rustdeskdirecthost');
    const rdDirectPortIdx: number = rs.getColumnIndex('rustdeskdirectport');
    h.rustdeskDirectPort = rdDirectPortIdx >= 0 ? rs.getLong(rdDirectPortIdx) : 21118;
    h.rdpCredentialId = connectTimeRdp ? '' : getStr('rdpcredentialid');
    h.sourceType = getStr('sourcetype') || 'manual';
    h.rustdeskProAccountId = getStr('rustdeskproaccountid');
    h.rustdeskProPeerId = getStr('rustdeskpropeerid');
    h.rustdeskProPlatform = getStr('rustdeskproplatform');
    const rdProManagedIdx: number = rs.getColumnIndex('rustdeskpromanaged');
    h.rustdeskProManaged = rdProManagedIdx >= 0 && rs.getLong(rdProManagedIdx) === 1;
    const rdProLastSeenIdx: number = rs.getColumnIndex('rustdeskprolastseenat');
    h.rustdeskProLastSeenAt = rdProLastSeenIdx >= 0 ? rs.getLong(rdProLastSeenIdx) : 0;
    h.rustdeskProSyncError = getStr('rustdeskprosyncerror');
    h.syncVersion = rs.getLong(rs.getColumnIndex('syncversion'));
    h.createdAt = rs.getLong(rs.getColumnIndex('createdat'));
    this.applyCloudHostExtension(h, displayPayload.extension);
    const legacyPeerTwoFactor: RustDeskPeerTwoFactorLegacyCandidate | null =
      decodeRustDeskPeerTwoFactorLegacyDisplayConfig(dcJson, h.userId, h.id);
    if (legacyPeerTwoFactor !== null) {
      h.rustdeskTotpEntryId = legacyPeerTwoFactor.entryId;
      h.rustdeskTotpAutoSubmit = legacyPeerTwoFactor.autoSubmit;
      h.rustdeskTotpLegacyDeviceId = legacyPeerTwoFactor.sourceDeviceId;
      h.rustdeskTotpLegacySource = legacyPeerTwoFactor.source;
    }
    return h;
  }

  private rdpCredentialToBucket(
    credential: RdpCredential,
    allowExplicitClearPassword: boolean = false
  ): relationalStore.ValuesBucket {
    const crypto = DataCrypto.getInstance();
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = credential.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['label'] = credential.label;
    vb['username'] = credential.username;
    vb['password'] = this.encryptIfReady(
      crypto, 'rdpcredentials', credential.id, 'password',
      credential.password, allowExplicitClearPassword);
    vb['createdat'] = credential.createdAt;
    return this.cloudBucket('rdpcredentials', vb);
  }

  private relayToCloudJson(
    relay: RustDeskRelayConfig,
    explicitClearFields?: Set<string>
  ): RustDeskRelayCloudJSON {
    const crypto = DataCrypto.getInstance();
    const json: RustDeskRelayCloudJSON = relay.toCloudJSON();
    json.apiPassword = this.encryptIfReady(
      crypto, 'rustdeskrelays', json.id, 'apipassword', json.apiPassword,
      explicitClearFields?.has('apipassword') === true);
    json.key = this.encryptIfReady(
      crypto, 'rustdeskrelays', json.id, 'key',
      rustDeskRelayKeyForStorage(json.key, relay.keyMode),
      explicitClearFields?.has('key') === true);
    for (let i = 0; i < json.accounts.length; i++) {
      json.accounts[i].password = this.encryptIfReady(
        crypto, 'rustdeskrelays', json.id,
        'accounts/' + json.accounts[i].id + '/password',
        json.accounts[i].password);
    }
    return json;
  }

  private relayFromCloudJson(json: RustDeskRelayCloudJSON): RustDeskRelayConfig {
    const crypto = DataCrypto.getInstance();
    const copied: RustDeskRelayJSON = {
      id: json.id,
      userId: json.userId,
      idServer: json.idServer,
      idServerPort: json.idServerPort,
      relayServer: json.relayServer,
      relayPort: json.relayPort,
      apiServer: json.apiServer,
      apiUsername: json.apiUsername,
      apiPassword: this.decryptIfReady(
        crypto, 'rustdeskrelays', json.id, 'apipassword', json.apiPassword),
      key: this.decryptIfReady(
        crypto, 'rustdeskrelays', json.id, 'key', json.key),
      keyMode: json.keyMode,
      healthStatus: json.healthStatus,
      healthLatency: json.healthLatency,
      healthCheckedAt: json.healthCheckedAt,
      apiLoginStatus: json.apiLoginStatus,
      accounts: [],
      controlPlaneProfile: this.readRustDeskRelayControlPlaneProfile(json.id),
      syncVersion: json.syncVersion,
      createdAt: json.createdAt,
      updatedAt: json.updatedAt ?? 0
    };
    if (json.accounts) {
      for (let i = 0; i < json.accounts.length; i++) {
        const account: RustDeskAccountJSON = {
          id: json.accounts[i].id,
          relayId: json.accounts[i].relayId,
          username: json.accounts[i].username,
          password: this.decryptIfReady(
            crypto, 'rustdeskrelays', json.id,
            'accounts/' + json.accounts[i].id + '/password',
            json.accounts[i].password),
          loginStatus: json.accounts[i].loginStatus,
          lastLoginAt: json.accounts[i].lastLoginAt,
          createdAt: json.accounts[i].createdAt
        };
        copied.accounts.push(account);
      }
    }
    return RustDeskRelayConfig.fromJSON(copied);
  }

  private encryptIfReady(crypto: DataCrypto, table: string,
    recordId: string, fieldName: string, value: string, allowExplicitClear: boolean = false): string {
    if (value === '') {
      const key: string = this.secretFieldKey(table, recordId, fieldName);
      if (allowExplicitClear) {
        this.unreadableSecretFields.delete(key);
        return '';
      }
      const unreadable: UnreadableSecretField | undefined =
        this.unreadableSecretFields.get(key);
      return unreadable !== undefined ? unreadable.stored : value;
    }
    if (sensitiveWriteRequiresUnlock(crypto.isSetupComplete(), crypto.isReady())) {
      throw new Error('unlock_required');
    }
    return crypto.isReady()
      ? crypto.migrateValueToScopedV3(
        this.currentOwnerScopeId(), table, recordId, fieldName, value,
        this.readVncResetEpoch())
      : value;
  }

  /** P2-6: Allows an explicit user edit to clear an unreadable/damaged secret field. */
  clearUnreadableSecretField(table: string, recordId: string, fieldName: string): void {
    this.unreadableSecretFields.delete(this.secretFieldKey(table, recordId, fieldName));
  }

  private decryptIfReady(crypto: DataCrypto, table: string,
    recordId: string, fieldName: string, value: string, fallbackTable: string = '',
    readScope: ScopedRdbRead | null = null): string {
    readScope?.requireCurrent();
    const key: string = this.secretFieldKey(table, recordId, fieldName);
    if (value === '') {
      this.unreadableSecretFields.delete(key);
      return value;
    }
    // A locked configured store must never expose ciphertext as though it were
    // usable plaintext. Redact both envelopes and legacy clear values until
    // the user supplies the master password.
    if (shouldRedactLockedCiphertext(crypto.isSetupComplete(), crypto.isReady(), crypto.isEncrypted(value)) ||
      (crypto.isSetupComplete() && !crypto.isReady())) {
      return '';
    }
    if (!crypto.isReady()) {
      // Ciphertext arriving before this device knows the password is not a password.
      const encrypted: boolean = crypto.isEncrypted(value);
      readScope?.requireCurrent();
      if (encrypted) {
        this.rememberUnreadableSecret(key, table, 'awaiting_contract', value);
        return '';
      }
      this.unreadableSecretFields.delete(key);
      return value;
    }
    try {
      const ownerScopeId: string = readScope?.ownerScopeId ?? this.currentOwnerScopeId();
      const epoch: number = this.readVncResetEpoch(readScope);
      readScope?.requireCurrent();
      const plaintext: string = crypto.decryptScopedOrLegacy(ownerScopeId, table, recordId, fieldName, value, epoch);
      readScope?.requireCurrent();
      this.unreadableSecretFields.delete(key);
      return plaintext;
    } catch (err) {
      readScope?.requireCurrent();
      if (fallbackTable !== '' && value.startsWith('3:')) {
        try {
          const ownerScopeId: string = readScope?.ownerScopeId ?? this.currentOwnerScopeId();
          const epoch: number = this.readVncResetEpoch(readScope);
          readScope?.requireCurrent();
          const fallbackPlain: string =
            crypto.decryptScopedOrLegacy(ownerScopeId, fallbackTable, recordId, fieldName, value, epoch);
          readScope?.requireCurrent();
          this.unreadableSecretFields.delete(key);
          return fallbackPlain;
        } catch (_fallbackError) {
          readScope?.requireCurrent();
          this.rememberUnreadableSecret(key, table, 'damaged', value);
          return '';
        }
      }
      this.rememberUnreadableSecret(key, table, 'damaged', value);
      return '';
    }
  }

  private secretFieldKey(table: string, recordId: string, fieldName: string): string {
    return JSON.stringify([this.currentOwnerScopeId(), table, recordId, fieldName]);
  }

  private rememberUnreadableSecret(key: string, table: string,
    state: SecretFieldState, stored: string): void {
    if (!this.unreadableSecretFields.has(key)) {
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] unreadable secret table=' + table + ' state=' + state);
    }
    this.unreadableSecretFields.set(key, new UnreadableSecretField(state, stored));
  }

  /** Why a secret loaded from this store reads as empty. */
  secretFieldState(table: string, recordId: string, fieldName: string): SecretFieldState {
    const crypto: DataCrypto = DataCrypto.getInstance();
    if (crypto.isSetupComplete() && !crypto.isReady()) { return 'locked'; }
    const unreadable: UnreadableSecretField | undefined =
      this.unreadableSecretFields.get(this.secretFieldKey(table, recordId, fieldName));
    return unreadable !== undefined ? unreadable.state : 'ok';
  }

  private rdpCredentialToBucketRaw(credential: RdpCredential): relationalStore.ValuesBucket {
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = credential.id;
    vb['userid'] = this.currentScopeToken.ownerScopeId;
    vb['label'] = credential.label;
    vb['username'] = credential.username;
    vb['password'] = credential.password;
    vb['createdat'] = credential.createdAt;
    return this.cloudBucket('rdpcredentials', vb);
  }

  private rowToRdpCredential(rs: relationalStore.ResultSet): RdpCredential {
    const crypto = DataCrypto.getInstance();
    const getStr = (col: string): string => {
      const idx: number = rs.getColumnIndex(col);
      return idx >= 0 ? rs.getString(idx) : '';
    };
    const getLong = (col: string): number => {
      const idx: number = rs.getColumnIndex(col);
      return idx >= 0 ? rs.getLong(idx) : 0;
    };
    const credential = new RdpCredential();
    credential.id = getStr('id');
    credential.userId = getStr('userid');
    credential.label = getStr('label');
    credential.username = getStr('username');
    const storedPassword: string = getStr('password');
    credential.passwordConfigured = storedPassword.length > 0;
    credential.password = this.decryptIfReady(
      crypto, 'rdpcredentials', credential.id, 'password', storedPassword);
    credential.createdAt = getLong('createdat');
    return credential;
  }

  private rowToRdpCredentialRaw(rs: relationalStore.ResultSet): RdpCredential {
    const getStr = (col: string): string => {
      const idx: number = rs.getColumnIndex(col);
      return idx >= 0 ? rs.getString(idx) : '';
    };
    const getLong = (col: string): number => {
      const idx: number = rs.getColumnIndex(col);
      return idx >= 0 ? rs.getLong(idx) : 0;
    };
    const credential = new RdpCredential();
    credential.id = getStr('id');
    credential.userId = getStr('userid');
    credential.label = getStr('label');
    credential.username = getStr('username');
    credential.password = getStr('password');
    credential.createdAt = getLong('createdat');
    return credential;
  }

  // ==================== SshKey CRUD ====================

  loadAllSshKeys(): SshKey[] {
    return this.loadSshKeysSnapshot().keys;
  }

  loadSshKeysSnapshot(): SshKeysSnapshotLoadResult {
    return this.keyVaultRepo.loadKeys(true);
  }

  insertSshKey(key: SshKey): boolean {
    if (!this.store) { return this.setLastSshKeyMutation(
      DataMutationResult.failure(key.id, 'not_ready', '本地数据库未就绪'), 'ssh_key_store'); }
    if (!this.localMutationAllowed()) {
      return this.setLastSshKeyMutation(DataMutationResult.failure(
        key.id, 'restore_in_progress', '恢复进行中，暂不能保存'), 'ssh_key_store');
    }
    if (!this.recordOwnerWriteAllowed(key.userId)) {
      return this.setLastSshKeyMutation(DataMutationResult.failure(
        key.id, 'invalid_data', 'SSH 密钥属于其他账号，已拒绝保存'), 'ssh_key_store');
    }
    key.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(key.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.sshKeyToBucket(key);
      vb['createdat'] = Date.now();
      vb['updatedat'] = Date.now();
      if (!rdbInsertSucceeded(this.store.insertSync('sshkeys', vb))) { code = 'local_write_failed'; throw new Error('ssh key insert failed'); }
      if (!this.saveSshKeyExtension(key)) { code = 'extension_write_failed'; throw new Error('ssh key extension insert failed'); }
      if (!this.recordLocalMutation('sshkeys', key.id, 'add')) { code = 'journal_write_failed'; throw new Error('ssh key journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "insertSshKey: " + key.label + " (" + key.id + ")");
      return this.setLastSshKeyMutation(DataMutationResult.success(key.id), 'ssh_key_store');
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] insertSshKey 未完成 code=' + code);
      return this.setLastSshKeyMutation(DataMutationResult.failure(key.id,
        code as 'local_write_failed' | 'extension_write_failed' | 'journal_write_failed',
        'SSH 密钥保存未完成'), 'ssh_key_store');
    }
  }

  updateSshKey(key: SshKey, allowExplicitClearPrivateKey: boolean = false): boolean {
    if (!this.store) { return this.setLastSshKeyMutation(
      DataMutationResult.failure(key.id, 'not_ready', '本地数据库未就绪'), 'ssh_key_store'); }
    if (!this.localMutationAllowed()) {
      return this.setLastSshKeyMutation(DataMutationResult.failure(
        key.id, 'restore_in_progress', '恢复进行中，暂不能保存'), 'ssh_key_store');
    }
    if (!this.recordOwnerWriteAllowed(key.userId)) {
      return this.setLastSshKeyMutation(DataMutationResult.failure(
        key.id, 'invalid_data', 'SSH 密钥属于其他账号，已拒绝更新'), 'ssh_key_store');
    }
    key.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(key.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.sshKeyToBucket(key, allowExplicitClearPrivateKey);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('sshkeys');
      predicates.equalTo('id', key.id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.updateSync(vb, predicates))) { code = 'not_found'; throw new Error('ssh key update failed'); }
      if (!this.saveSshKeyExtension(key)) { code = 'extension_write_failed'; throw new Error('ssh key extension update failed'); }
      if (!this.recordLocalMutation('sshkeys', key.id, 'update')) { code = 'journal_write_failed'; throw new Error('ssh key journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "updateSshKey: " + key.label + " (" + key.id + ")");
      return this.setLastSshKeyMutation(DataMutationResult.success(key.id), 'ssh_key_store');
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] updateSshKey 未完成 code=' + code);
      return this.setLastSshKeyMutation(DataMutationResult.failure(key.id,
        code as 'local_write_failed' | 'not_found' | 'extension_write_failed' |
          'journal_write_failed', 'SSH 密钥更新未完成'), 'ssh_key_store');
    }
  }

  deleteSshKey(id: string): boolean {
    if (!this.store) { return this.setLastSshKeyMutation(
      DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪'), 'ssh_key_delete'); }
    if (!this.localMutationAllowed()) {
      return this.setLastSshKeyMutation(DataMutationResult.failure(
        id, 'restore_in_progress', '恢复进行中，暂不能删除'), 'ssh_key_delete');
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('sshkeys');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) { code = 'not_found'; throw new Error('ssh key delete failed'); }
      if (!this.deleteLocalExtension('sshkeys', id)) { code = 'extension_write_failed'; throw new Error('ssh key extension delete failed'); }
      if (!this.recordLocalMutation('sshkeys', id, 'delete')) { code = 'journal_write_failed'; throw new Error('ssh key journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "deleteSshKey: " + id);
      return this.setLastSshKeyMutation(DataMutationResult.success(id), 'ssh_key_delete');
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteSshKey 未完成 code=' + code);
      return this.setLastSshKeyMutation(DataMutationResult.failure(id,
        code as 'local_write_failed' | 'not_found' | 'extension_write_failed' |
          'journal_write_failed', 'SSH 密钥删除未完成'), 'ssh_key_delete');
    }
  }

  /** @deprecated Compatibility entry point; still uses the sole coordinator. */
  syncSshKeys(_userId: string): void {
    CloudSyncCoordinator.getInstance().requestAutomaticPush('sshkeys');
  }

  private sshKeyToBucket(
    k: SshKey,
    allowExplicitClearPrivateKey: boolean = false
  ): relationalStore.ValuesBucket {
    const crypto = DataCrypto.getInstance();
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = k.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['label'] = k.label;
    vb['keytype'] = k.keyType;
    vb['publickey'] = k.publicKey;
    vb['privatekey'] = this.encryptIfReady(
      crypto, 'sshkeys', k.id, 'privatekey', k.privateKey, allowExplicitClearPrivateKey);
    vb['fingerprint'] = k.fingerprint;
    vb['comment'] = k.comment;
    vb['locked'] = k.locked ? 1 : 0;
    vb['locktype'] = k.lockType;
    vb['syncversion'] = k.syncVersion;
    vb['createdat'] = k.createdAt;
    vb['formatversion'] = k.formatVersion;
    vb['privatekeyencrypted'] = k.privateKeyEncrypted ? 1 : 0;
    return this.cloudBucket('sshkeys', vb);
  }

  // ==================== Internal CRUD (for raw access) ====================

  /**
   * Read one cloud-table host back by id without decrypting secrets, so a
   * caller can verify that just-written endpoint columns persisted exactly.
   */
  readBackHostRaw(id: string): RemoteHost | undefined {
    if (!this.store || id === '') { return undefined; }
    let rs: relationalStore.ResultSet | undefined = undefined;
    try {
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      this.addCurrentOwnerPredicate(predicates);
      predicates.equalTo('id', id);
      rs = this.store.querySync(predicates);
      const dfIdx: number = rs.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
      while (rs.goToNextRow()) {
        if (this.rowIsCloudDeleted(rs, dfIdx)) { continue; }
        return this.rowToHostRaw(rs);
      }
      return undefined;
    } catch (err) {
      hilog.error(0x0001, 'CloudSync', 'readBackHostRaw 失败: ' + DataCrypto.errDetail(err));
      return undefined;
    } finally {
      if (rs !== undefined) { rs.close(); }
    }
  }

  private rowToHostRaw(rs: relationalStore.ResultSet): RemoteHost {
    const h = new RemoteHost();
    h.id = rs.getString(rs.getColumnIndex('id'));
    h.userId = rs.getString(rs.getColumnIndex('userid'));
    h.label = rs.getString(rs.getColumnIndex('label'));
    h.protocol = rs.getString(rs.getColumnIndex('protocol'));
    h.host = rs.getString(rs.getColumnIndex('host'));
    h.port = rs.getLong(rs.getColumnIndex('port'));
    h.username = rs.getString(rs.getColumnIndex('username'));
    const passwardIndex: number = rs.getColumnIndex('passward');
    const passwordIndex: number = rs.getColumnIndex('password');
    const canonicalPassword: string = passwardIndex >= 0 ? rs.getString(passwardIndex) : '';
    h.password = canonicalPassword !== '' ? canonicalPassword :
      (passwordIndex >= 0 ? rs.getString(passwordIndex) : ''); // raw
    h.customHostname = rs.getString(rs.getColumnIndex('customhostname'));
    h.sshUseKey = rs.getLong(rs.getColumnIndex('sshusekey')) !== 0;
    h.sshKeyPath = rs.getString(rs.getColumnIndex('sshkeypath'));
    h.sshKeyData = rs.getString(rs.getColumnIndex('sshkeydata')); // raw
    h.sshKeyPassphrase = rs.getString(rs.getColumnIndex('sshkeypassphrase')); // raw
    h.sshKeyId = rs.getString(rs.getColumnIndex('sshkeyid')); // raw
    h.proxyHost = rs.getString(rs.getColumnIndex('proxyhost'));
    h.proxyPort = rs.getLong(rs.getColumnIndex('proxyport'));
    h.proxyUsername = rs.getString(rs.getColumnIndex('proxyusername'));
    h.gatewayHost = rs.getString(rs.getColumnIndex('gatewayhost'));
    h.gatewayPort = rs.getLong(rs.getColumnIndex('gatewayport'));
    const rawRdpCertNotBeforeIdx: number = rs.getColumnIndex('rdpcertificatenotbeforems');
    h.rdpCertificateNotBeforeMs = rawRdpCertNotBeforeIdx >= 0 ?
      rs.getLong(rawRdpCertNotBeforeIdx) : 0;
    const rawRdpCertNotAfterIdx: number = rs.getColumnIndex('rdpcertificatenotafterms');
    h.rdpCertificateNotAfterMs = rawRdpCertNotAfterIdx >= 0 ?
      rs.getLong(rawRdpCertNotAfterIdx) : 0;
    const rawGatewayCertNotBeforeIdx: number = rs.getColumnIndex('rdpgatewaycertificatenotbeforems');
    h.rdpGatewayCertificateNotBeforeMs = rawGatewayCertNotBeforeIdx >= 0 ?
      rs.getLong(rawGatewayCertNotBeforeIdx) : 0;
    const rawGatewayCertNotAfterIdx: number = rs.getColumnIndex('rdpgatewaycertificatenotafterms');
    h.rdpGatewayCertificateNotAfterMs = rawGatewayCertNotAfterIdx >= 0 ?
      rs.getLong(rawGatewayCertNotAfterIdx) : 0;
    const endpointModeIndex: number = rs.getColumnIndex('rdpendpointmode');
    const gatewayTransportIndex: number = rs.getColumnIndex('rdpgatewaytransport');
    const gatewayServerNameIndex: number = rs.getColumnIndex('rdpgatewayservername');
    h.rdpEndpointMode = endpointModeIndex >= 0 ? rs.getString(endpointModeIndex) : '';
    h.rdpGatewayTransport = gatewayTransportIndex >= 0 ?
      (rs.getString(gatewayTransportIndex) || 'auto') : 'auto';
    h.rdpGatewayServerName = gatewayServerNameIndex >= 0 ?
      rs.getString(gatewayServerNameIndex) : '';
    const dcJson = rs.getString(rs.getColumnIndex('displayconfig'));
    const displayPayload: RemoteHostDisplayPayload = decodeRemoteHostDisplayPayload(dcJson);
    if (displayPayload.displayConfigJson) {
      try {
        h.displayConfig = DisplayConfig.fromJSON(
          JSON.parse(displayPayload.displayConfigJson) as DisplayConfigJSON);
      }
      catch (_displayError) {
        // Display metadata may recover from defaults independently of secrets.
        hilog.warn(0x0001, 'CloudSync', 'E_HOST_DISPLAY_METADATA_INVALID');
      }
    }
    h.locked = rs.getLong(rs.getColumnIndex('locked')) !== 0;
    h.lockType = rs.getLong(rs.getColumnIndex('locktype'));
    h.groupId = rs.getString(rs.getColumnIndex('groupid'));
    h.sortOrder = rs.getLong(rs.getColumnIndex('sortorder'));
    h.icon = rs.getString(rs.getColumnIndex('icon'));
    h.lastConnected = rs.getLong(rs.getColumnIndex('lastconnected'));
    h.lastHealth = rs.getLong(rs.getColumnIndex('lasthealth'));
    h.lastLatency = rs.getLong(rs.getColumnIndex('lastlatency'));
    // RustDesk 字段 (列可能不存在 — 安全读取)
    const rdRelayIdx: number = rs.getColumnIndex('rustdeskrelayid');
    const rdAcctIdx: number = rs.getColumnIndex('rustdeskaccountid');
    const rdPwdModeIdx: number = rs.getColumnIndex('rustdeskpasswordmode');
    const rdpCredIdx: number = rs.getColumnIndex('rdpcredentialid');
    const rdDirectEnabledIdx2: number = rs.getColumnIndex('rustdeskdirectenabled');
    const rdDirectHostIdx2: number = rs.getColumnIndex('rustdeskdirecthost');
    const rdDirectPortIdx2: number = rs.getColumnIndex('rustdeskdirectport');
    h.rustdeskRelayId = rdRelayIdx >= 0 ? rs.getString(rdRelayIdx) : '';
    h.rustdeskAccountId = rdAcctIdx >= 0 ? rs.getString(rdAcctIdx) : '';
    h.rustdeskPasswordMode = rdPwdModeIdx >= 0 && rs.getLong(rdPwdModeIdx) === 1 ? 1 : 0;
    const rdAuthModeIdx: number = rs.getColumnIndex('rustdeskauthmode');
    h.rustdeskAuthMode = rdAuthModeIdx >= 0 && rs.getString(rdAuthModeIdx) === 'request_approval' ?
      'request_approval' : 'password';
    h.rustdeskDirectEnabled = rdDirectEnabledIdx2 >= 0 && rs.getLong(rdDirectEnabledIdx2) === 1;
    h.rustdeskDirectHost = rdDirectHostIdx2 >= 0 ? rs.getString(rdDirectHostIdx2) : '';
    h.rustdeskDirectPort = rdDirectPortIdx2 >= 0 ? rs.getLong(rdDirectPortIdx2) : 21118;
    h.rdpCredentialId = rdpCredIdx >= 0 ? rs.getString(rdpCredIdx) : '';
    const rdSourceTypeIdx: number = rs.getColumnIndex('sourcetype');
    const rdProAccountIdx: number = rs.getColumnIndex('rustdeskproaccountid');
    const rdProPeerIdx: number = rs.getColumnIndex('rustdeskpropeerid');
    const rdProPlatformIdx: number = rs.getColumnIndex('rustdeskproplatform');
    const rdProManagedIdx2: number = rs.getColumnIndex('rustdeskpromanaged');
    const rdProLastSeenIdx2: number = rs.getColumnIndex('rustdeskprolastseenat');
    const rdProSyncErrorIdx: number = rs.getColumnIndex('rustdeskprosyncerror');
    h.sourceType = rdSourceTypeIdx >= 0 ? rs.getString(rdSourceTypeIdx) || 'manual' : 'manual';
    h.rustdeskProAccountId = rdProAccountIdx >= 0 ? rs.getString(rdProAccountIdx) : '';
    h.rustdeskProPeerId = rdProPeerIdx >= 0 ? rs.getString(rdProPeerIdx) : '';
    h.rustdeskProPlatform = rdProPlatformIdx >= 0 ? rs.getString(rdProPlatformIdx) : '';
    h.rustdeskProManaged = rdProManagedIdx2 >= 0 && rs.getLong(rdProManagedIdx2) === 1;
    h.rustdeskProLastSeenAt = rdProLastSeenIdx2 >= 0 ? rs.getLong(rdProLastSeenIdx2) : 0;
    h.rustdeskProSyncError = rdProSyncErrorIdx >= 0 ? rs.getString(rdProSyncErrorIdx) : '';
    h.syncVersion = rs.getLong(rs.getColumnIndex('syncversion'));
    h.createdAt = rs.getLong(rs.getColumnIndex('createdat'));
    this.applyCloudHostExtension(h, displayPayload.extension);
    const legacyPeerTwoFactor: RustDeskPeerTwoFactorLegacyCandidate | null =
      decodeRustDeskPeerTwoFactorLegacyDisplayConfig(dcJson, h.userId, h.id);
    if (legacyPeerTwoFactor !== null) {
      h.rustdeskTotpEntryId = legacyPeerTwoFactor.entryId;
      h.rustdeskTotpAutoSubmit = legacyPeerTwoFactor.autoSubmit;
      h.rustdeskTotpLegacyDeviceId = legacyPeerTwoFactor.sourceDeviceId;
      h.rustdeskTotpLegacySource = legacyPeerTwoFactor.source;
    }
    return h;
  }

  private updateHostInternal(host: RemoteHost, encrypt: boolean): boolean {
    if (!this.store) { return false; }
    if (!this.recordOwnerWriteAllowed(host.userId)) { return false; }
    if (lanHostUsesLocalOnlyStorage(host) ||
      remoteHostEndpointIsDevicePrivateForTransfer(
        host.protocol, host.host, host.proxyHost)) { return false; }
    host.userId = this.currentOwnerScopeId();
    try {
      let vb: relationalStore.ValuesBucket;
      if (encrypt) {
        vb = this.hostToBucket(host);
      } else {
        vb = this.hostToBucketRaw(host);
      }
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('remotehosts');
      predicates.equalTo('id', host.id);
      this.addCurrentOwnerPredicate(predicates);
      const updated: boolean = rdbSingleRowAffected(this.store.updateSync(vb, predicates));
      if (!updated) { return false; }
      return this.saveHostExtension(host);
    } catch (err) {
      hilog.error(0x0006, 'CloudStore', "updateHost 失败: " + JSON.stringify(err));
      return false;
    }
  }

  private hostToBucketRaw(h: RemoteHost): relationalStore.ValuesBucket {
    h.normalizeRdpAuthentication();
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = h.id; vb['userid'] = this.currentOwnerScopeId(); vb['label'] = h.label;
    vb['protocol'] = h.protocol; vb['host'] = h.host; vb['port'] = h.port;
    vb['username'] = h.username; vb['passward'] = h.password;
    vb['customhostname'] = h.customHostname;
    vb['sshusekey'] = h.sshUseKey ? 1 : 0;
    vb['sshkeypath'] = h.sshKeyPath; vb['sshkeydata'] = h.sshKeyData;
    vb['sshkeypassphrase'] = h.sshKeyPassphrase;
    vb['sshkeyid'] = h.sshKeyId;
    const clearedTrust: relationalStore.ValuesBucket =
      this.clearedRemoteHostDeviceTrustBucket();
    const clearedTrustKeys: string[] = Object.keys(clearedTrust);
    for (let i = 0; i < clearedTrustKeys.length; i++) {
      vb[clearedTrustKeys[i]] = clearedTrust[clearedTrustKeys[i]];
    }
    vb['proxyhost'] = h.proxyHost; vb['proxyport'] = h.proxyPort;
    vb['proxyusername'] = h.proxyUsername;
    vb['gatewayhost'] = h.gatewayHost; vb['gatewayport'] = h.gatewayPort;
    vb['displayconfig'] = remoteHostDisplayConfigWithForwardFields(
      this.storedRemoteHostDisplayConfig(h.id),
      encodeRemoteHostDisplayPayload(
        JSON.stringify(h.displayConfig.toJSON()),
        projectRemoteHostCloudExtension(this.hostCloudExtensionValues(h))
      ));
    vb['locked'] = h.locked ? 1 : 0; vb['locktype'] = h.lockType;
    vb['groupid'] = h.groupId;
    vb['sortorder'] = h.sortOrder; vb['icon'] = h.icon;
    vb['lastconnected'] = h.lastConnected; vb['lasthealth'] = h.lastHealth;
    vb['lastlatency'] = h.lastLatency;
    vb['rustdeskrelayid'] = h.rustdeskRelayId;
    vb['rustdeskaccountid'] = h.rustdeskAccountId;
    vb['rustdeskpasswordmode'] = h.rustdeskPasswordMode;
    vb['rustdeskauthmode'] = h.rustdeskAuthMode;
    vb['rustdeskdirectenabled'] = h.rustdeskDirectEnabled ? 1 : 0;
    vb['rustdeskdirecthost'] = h.rustdeskDirectHost;
    vb['rustdeskdirectport'] = h.rustdeskDirectPort;
    vb['rdpcredentialid'] = h.rdpCredentialId;
    vb['sourcetype'] = h.sourceType;
    vb['syncversion'] = h.syncVersion;
    vb['createdat'] = h.createdAt;
    return this.cloudBucket('remotehosts', vb);
  }

  private updateSshKeyInternal(key: SshKey, encrypt: boolean): boolean {
    if (!this.store) { return false; }
    if (!this.recordOwnerWriteAllowed(key.userId)) { return false; }
    key.userId = this.currentOwnerScopeId();
    try {
      const vb = encrypt ? this.sshKeyToBucket(key) : this.sshKeyToBucketRaw(key);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('sshkeys');
      predicates.equalTo('id', key.id);
      this.addCurrentOwnerPredicate(predicates);
      const updated: boolean = rdbSingleRowAffected(this.store.updateSync(vb, predicates));
      if (!updated) { return false; }
      return this.saveSshKeyExtension(key);
    } catch (err) {
      hilog.error(0x0006, 'CloudStore', "updateSshKey 失败: " + JSON.stringify(err));
      return false;
    }
  }

  private sshKeyToBucketRaw(k: SshKey): relationalStore.ValuesBucket {
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = k.id; vb['userid'] = this.currentOwnerScopeId(); vb['label'] = k.label;
    vb['keytype'] = k.keyType; vb['publickey'] = k.publicKey;
    vb['privatekey'] = k.privateKey; vb['fingerprint'] = k.fingerprint;
    vb['comment'] = k.comment; vb['locked'] = k.locked ? 1 : 0;
    vb['locktype'] = k.lockType; vb['syncversion'] = k.syncVersion;
    vb['createdat'] = k.createdAt;
    vb['formatversion'] = k.formatVersion;
    vb['privatekeyencrypted'] = k.privateKeyEncrypted ? 1 : 0;
    return this.cloudBucket('sshkeys', vb);
  }

  private updateTotpEntryInternal(entry: TotpEntry, encrypt: boolean): boolean {
    if (!this.store) { return false; }
    if (!this.recordOwnerWriteAllowed(entry.userId)) { return false; }
    entry.userId = this.currentOwnerScopeId();
    try {
      const vb = encrypt ? this.totpToBucket(entry) : this.totpToBucketRaw(entry);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('totpentries');
      predicates.equalTo('id', entry.id);
      this.addCurrentOwnerPredicate(predicates);
      return rdbSingleRowAffected(this.store.updateSync(vb, predicates));
    } catch (err) {
      hilog.error(0x0006, 'CloudStore', "updateTotpEntry 失败: " + JSON.stringify(err));
      return false;
    }
  }

  private totpToBucketRaw(e: TotpEntry): relationalStore.ValuesBucket {
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = e.id; vb['userid'] = this.currentOwnerScopeId(); vb['issuer'] = e.issuer;
    vb['account'] = e.account; vb['displayname'] = e.displayName; vb['secret'] = e.secret;
    vb['algorithm'] = e.algorithm; vb['digits'] = e.digits; vb['period'] = e.period;
    vb['iconurl'] = e.iconUrl; vb['locked'] = e.locked ? 1 : 0;
    vb['locktype'] = e.lockType; vb['syncversion'] = e.syncVersion;
    vb['createdat'] = e.createdAt;
    return vb;
  }

  // ==================== TotpEntry CRUD ====================

  loadAllTotpEntries(): TotpEntry[] {
    return this.loadTotpEntriesSnapshot().entries;
  }

  loadTotpEntriesSnapshot(): TotpSnapshotLoadResult {
    return this.keyVaultRepo.loadTotpEntries(true);
  }

  insertTotpEntry(entry: TotpEntry): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(entry.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(entry.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(entry.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        entry.id, 'invalid_data', '动态口令属于其他账号，已拒绝保存'));
    }
    entry.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(entry.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.totpToBucket(entry);
      vb['createdat'] = Date.now();
      vb['updatedat'] = Date.now();
      if (!rdbInsertSucceeded(this.store.insertSync('totpentries', vb))) { code = 'local_write_failed'; throw new Error('totp insert failed'); }
      if (!this.recordLocalMutation('totpentries', entry.id, 'add')) { code = 'journal_write_failed'; throw new Error('totp journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "insertTotpEntry: " + entry.issuer + " (" + entry.id + ")");
      return this.setLastMutation(DataMutationResult.success(entry.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] insertTotpEntry 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(entry.id, code as 'local_write_failed' |
        'journal_write_failed', '动态口令保存未完成'));
    }
  }

  /** WP-7 (P2-16): Single-transaction batch insert for bulk TOTP imports. */
  insertTotpEntriesBatch(entries: TotpEntry[]): string[] {
    if (entries.length === 0) { return []; }
    if (!this.store) {
      this.setLastMutation(DataMutationResult.failure(entries[0].id, 'not_ready', '本地数据库未就绪'));
      return [];
    }
    if (!this.localMutationAllowed()) {
      this.setLastMutation(DataMutationResult.failure(entries[0].id, 'restore_in_progress', '恢复进行中，暂不能保存'));
      return [];
    }
    if (!this.sensitiveWriteAllowed(entries[0].id)) { return []; }
    const owner: string = this.currentOwnerScopeId();
    const validEntries: TotpEntry[] = [];
    for (let i = 0; i < entries.length; i++) {
      const entry: TotpEntry = entries[i];
      if (!entry || entry.id === '' || !this.recordOwnerWriteAllowed(entry.userId)) { continue; }
      entry.userId = owner;
      validEntries.push(entry);
    }
    if (validEntries.length === 0) { return []; }
    const savedIds: string[] = [];
    let code: 'local_write_failed' | 'journal_write_failed' = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const now: number = Date.now();
      for (let i = 0; i < validEntries.length; i++) {
        const entry: TotpEntry = validEntries[i];
        const vb = this.totpToBucket(entry);
        vb['createdat'] = entry.createdAt > 0 ? entry.createdAt : now;
        vb['updatedat'] = now;
        if (!rdbInsertSucceeded(this.store.insertSync('totpentries', vb))) {
          code = 'local_write_failed';
          throw new Error('totp batch insert failed id=' + entry.id);
        }
        savedIds.push(entry.id);
      }
      if (!this.recordTableMutation('totpentries', 'batch_add')) {
        code = 'journal_write_failed';
        throw new Error('totp batch journal failed');
      }
      this.commitTrackedTransaction();
      this.setLastMutation(DataMutationResult.success(savedIds[0]));
      hilog.info(0x0001, 'CloudSync', 'insertTotpEntriesBatch count=' + savedIds.length.toString());
      return savedIds;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] insertTotpEntriesBatch 失败: ' + safeError(err));
      this.setLastMutation(DataMutationResult.failure(validEntries[0].id, code, '批量动态口令保存未完成'));
      return [];
    }
  }

  updateTotpEntry(entry: TotpEntry, allowExplicitClearSecret: boolean = false): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(entry.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(entry.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(entry.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        entry.id, 'invalid_data', '动态口令属于其他账号，已拒绝更新'));
    }
    entry.userId = this.currentOwnerScopeId();
    if (!this.sensitiveWriteAllowed(entry.id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const vb = this.totpToBucket(entry, allowExplicitClearSecret);
      vb['updatedat'] = Date.now();
      const predicates = new relationalStore.RdbPredicates('totpentries');
      predicates.equalTo('id', entry.id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.updateSync(vb, predicates))) { code = 'not_found'; throw new Error('totp update failed'); }
      if (!this.recordLocalMutation('totpentries', entry.id, 'update')) { code = 'journal_write_failed'; throw new Error('totp journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "updateTotpEntry: " + entry.issuer + " (" + entry.id + ")");
      return this.setLastMutation(DataMutationResult.success(entry.id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] updateTotpEntry 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(entry.id, code as 'local_write_failed' |
        'not_found' | 'journal_write_failed', '动态口令更新未完成'));
    }
  }

  deleteTotpEntry(id: string): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    if (!this.sensitiveWriteAllowed(id)) { return false; }
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      const predicates = new relationalStore.RdbPredicates('totpentries');
      predicates.equalTo('id', id);
      this.addCurrentOwnerPredicate(predicates);
      if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) { code = 'not_found'; throw new Error('totp delete failed'); }
      if (!this.recordLocalMutation('totpentries', id, 'delete')) { code = 'journal_write_failed'; throw new Error('totp journal failed'); }
      this.commitTrackedTransaction();
      hilog.info(0x0001, 'CloudSync', "deleteTotpEntry: " + id);
      return this.setLastMutation(DataMutationResult.success(id));
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] deleteTotpEntry 未完成 code=' + code);
      return this.setLastMutation(DataMutationResult.failure(id, code as 'local_write_failed' |
        'not_found' | 'journal_write_failed', '动态口令删除未完成'));
    }
  }

  /** @deprecated Compatibility entry point; still uses the sole coordinator. */
  syncTotpEntries(_userId: string): void {
    CloudSyncCoordinator.getInstance().requestAutomaticPush('totpentries');
  }

  private totpToBucket(
    e: TotpEntry,
    allowExplicitClearSecret: boolean = false
  ): relationalStore.ValuesBucket {
    const crypto = DataCrypto.getInstance();
    const vb: relationalStore.ValuesBucket = {};
    vb['id'] = e.id;
    vb['userid'] = this.currentOwnerScopeId();
    vb['issuer'] = e.issuer;
    vb['account'] = e.account;
    vb['displayname'] = e.displayName;
    vb['secret'] = this.encryptIfReady(
      crypto, 'totpentries', e.id, 'secret', e.secret, allowExplicitClearSecret);
    vb['algorithm'] = e.algorithm;
    vb['digits'] = e.digits;
    vb['period'] = e.period;
    vb['iconurl'] = e.iconUrl;
    vb['locked'] = e.locked ? 1 : 0;
    vb['locktype'] = e.lockType;
    vb['syncversion'] = e.syncVersion;
    vb['createdat'] = e.createdAt;
    return vb;
  }

  // ==================== Isolated VNC record domain ====================

  /** Local-only VNC host override; this namespace is never a distributed table. */
  loadVncHostLocalPersonalization(id: string): string {
    return id === '' ? '' :
      this.readLocalMetadata(VNC_HOST_LOCAL_PERSONALIZATION_PREFIX + id);
  }

  saveVncHostLocalPersonalization(id: string, payload: string): boolean {
    if (!this.store || !this.localMutationAllowed()) { return false; }
    return id !== '' && this.writeLocalMetadata(
      VNC_HOST_LOCAL_PERSONALIZATION_PREFIX + id, payload);
  }

  deleteVncHostLocalPersonalization(id: string): boolean {
    if (!this.store || !this.localMutationAllowed()) { return false; }
    return id === '' || this.deleteLocalMetadata(
      VNC_HOST_LOCAL_PERSONALIZATION_PREFIX + id);
  }

  loadAllVncRecordsRaw(includeDeleted: boolean = false): VncRecord[] {
    // DataCrypto migration must inspect both selected and deselected logical
    // scopes. This is a raw owner read, not a runtime projection.
    return this.mergeVncRecords(includeDeleted, this.currentOwnerScopeId(), false);
  }

  loadAllVncLocalRecordsRaw(includeDeleted: boolean = false): VncRecord[] {
    return this.loadVncRecordsFromTable(
      VNC_LOCAL_TABLE, includeDeleted, this.currentOwnerScopeId(), false);
  }

  loadVncRecords(userId: string, includeDeleted: boolean = false): VncRecord[] {
    const normalizedUserId: string = userId.trim();
    if (normalizedUserId !== this.currentOwnerScopeId()) { return []; }
    return this.mergeVncRecords(includeDeleted, normalizedUserId);
  }

  /** Point lookup of an active host or gateway using the same scoped merge as the VNC directory. */
  findVncRouteRecord(userId: string, id: string): VncRecord | null {
    const owner: string = userId.trim();
    if (id === '' || owner !== this.currentOwnerScopeId()) { return null; }
    const rows: VncRecord[] = this.mergeVncRecords(false, owner, true, id);
    if (rows.length !== 1 || (rows[0].recordType !== 'host' && rows[0].recordType !== 'gateway')) { return null; }
    return rows[0];
  }

  loadVncLocalRecords(userId: string, includeDeleted: boolean = false): VncRecord[] {
    const normalizedUserId: string = userId.trim();
    if (normalizedUserId !== this.currentOwnerScopeId()) { return []; }
    return this.loadVncRecordsFromTable(VNC_LOCAL_TABLE, includeDeleted, normalizedUserId);
  }

  upsertVncRecord(record: VncRecord, localOnly: boolean = false, forceCloud: boolean = false): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(record.id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(record.id, 'restore_in_progress', '恢复进行中，暂不能保存'));
    }
    if (!this.recordOwnerWriteAllowed(record.userId)) {
      return this.setLastMutation(DataMutationResult.failure(
        record.id, 'invalid_data', 'VNC 数据属于其他账号，已拒绝保存'));
    }
    record.userId = this.currentOwnerScopeId();
    if (!this.prepareVncRecordEpoch(record)) {
      return this.setLastMutation(DataMutationResult.failure(record.id, 'invalid_data',
        'VNC 数据属于旧的加密重置 epoch，已拒绝写入'));
    }
    if (!vncRecordIsValid(record)) {
      return this.setLastMutation(DataMutationResult.failure(record.id, 'invalid_data', 'VNC 数据格式无效'));
    }
    if (record.recordType === 'secret' && record.deletedAt <= 0 &&
      !this.sensitiveWriteAllowed(record.id)) { return false; }
    // A VNC row may enter the single cloud table only when its independent
    // logical scope is selected. Crypto readiness controls whether a secret
    // can be materialized or replaced, not whether an opaque row can be
    // mirrored or preserved.
    const physicalTableSelected: boolean =
      this.syncSelection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0;
    const scopeSelected: boolean = this.vncSyncSelection.isRecordTypeSelected(record.recordType);
    const secretAllowed: boolean = record.recordType !== 'secret' ||
      this.vncSyncSelection.secretsAllowed();
    const plainSecret: boolean = record.recordType === 'secret' &&
      record.deletedAt <= 0 &&
      vncSecretStorageModeFromPayload(record.payload) ===
        'plain_explicit_v1';
    // Explicit plaintext consent is device-local. It never authorizes a
    // portable/cloud copy, even when the VNC secret scope is selected.
    const effectiveLocalOnly: boolean = localOnly || plainSecret ||
      vncRecordContainsDevicePrivateEndpoint(record) ||
      this.selectionReenableBlocked(VNC_CLOUD_TABLE) ||
      (!forceCloud &&
      (!physicalTableSelected || !scopeSelected || !secretAllowed));
    let code = 'local_write_failed';
    try {
      this.store.beginTransaction();
      // The device-local row is the canonical VNC overlay. It exists even for
      // records whose cloud mirror is selected, so a locked device or a
      // temporarily disabled scope never loses its local connection data.
      if (!this.upsertVncRecordInternal(record, true)) {
        throw new Error('VNC local record upsert failed');
      }
      if (effectiveLocalOnly) {
        // A disabled scope is a local projection decision, not permission to
        // mutate the shared cloud row. In particular, a device with locked
        // crypto must never turn another device's secret into a cloud
        // tombstone merely because this device cannot project it.
        if (!this.recordLocalMutation(VNC_LOCAL_TABLE, record.id, 'upsert')) {
          code = 'journal_write_failed';
          throw new Error('VNC local record journal failed');
        }
      } else {
        if (!this.upsertVncRecordInternal(record, false)) {
          throw new Error('VNC cloud record upsert failed');
        }
        if (!this.recordLocalMutation(VNC_CLOUD_TABLE, record.id, 'upsert')) {
          code = 'journal_write_failed';
          throw new Error('VNC cloud record journal failed');
        }
      }
      this.commitTrackedTransaction();
      this.setLastMutation(DataMutationResult.success(record.id));
      if (!effectiveLocalOnly) {
        VncCloudSyncService.getInstance().requestAutomaticPush(record.recordType);
      }
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] upsertVncRecord failed: ' + safeError(err));
      return this.setLastMutation(DataMutationResult.failure(record.id, code as 'local_write_failed' |
        'journal_write_failed', 'VNC 数据保存未完成'));
    }
  }

  deleteVncRecord(userId: string, id: string, localOnly: boolean = false): boolean {
    if (!this.store) { return this.setLastMutation(DataMutationResult.failure(id, 'not_ready', '本地数据库未就绪')); }
    if (!this.localMutationAllowed()) {
      return this.setLastMutation(DataMutationResult.failure(id, 'restore_in_progress', '恢复进行中，暂不能删除'));
    }
    const owner: string = userId.trim();
    if (owner !== this.currentOwnerScopeId()) {
      return this.setLastMutation(DataMutationResult.failure(
        id, 'invalid_data', 'VNC 数据属于其他账号，已拒绝删除'));
    }
    let merged: VncRecord[] = this.loadVncRecords(owner, true);
    // Explicit secret deletion is an owner operation, not a scope projection.
    // If the current scope hides the row, recover it from the raw VNC owner
    // view so a user can still forget a locked or deselected credential.
    if (merged.every((record: VncRecord): boolean => record.id !== id)) {
      merged = this.mergeVncRecords(true, owner, false);
    }
    let current: VncRecord | null = null;
    for (let i = 0; i < merged.length; i++) {
      if (merged[i].id === id) { current = merged[i]; break; }
    }
    if (current === null) {
      return this.setLastMutation(DataMutationResult.failure(id, 'not_found', 'VNC 数据不存在'));
    }
    // Deletion only writes a metadata tombstone and clears the opaque
    // envelope; it never needs to decrypt the secret, so crypto lock must not
    // make an existing VNC credential impossible to forget.
    const now: number = Date.now();
    current.deletedAt = now;
    current.updatedAt = now;
    current.syncVersion = current.syncVersion + 1;
    if (current.recordType === 'secret') {
      current.ciphertext = '';
      // A tombstone has no secret material. Keep the v2 wire marker so an old
      // client can still observe the deletion after newer clients write v3
      // live envelopes.
      current.envelopeVersion = VNC_LEGACY_SECRET_ENVELOPE_VERSION;
      current.cryptoVersion = VNC_LEGACY_CRYPTO_VERSION;
      current.keyVersion = VNC_LEGACY_KEY_VERSION;
      current.aadVersion = VNC_LEGACY_AAD_VERSION;
      current.payload = '{}';
      current.payloadHashSha256 = vncPayloadHashSha256(current.payload);
    }
    const physicalTableSelected: boolean =
      this.syncSelection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0;
    const cloudSecretExists: boolean = current.recordType === 'secret' && physicalTableSelected &&
      this.findVncRecord(VNC_CLOUD_TABLE, owner, id) !== null;
    return this.upsertVncRecord(current, localOnly, cloudSecretExists);
  }

  /**
   * Roll back a newly-created VNC owner row without manufacturing a user
   * deletion tombstone. This is used only when the host/gateway payload was
   * written first and its companion secret could not be stored. Existing
   * records always use the normal restore path and are never physically
   * removed here.
   */
  discardVncRecordAfterFailedCreate(userId: string, id: string): boolean {
    const owner: string = userId.trim();
    if (!this.store || owner !== this.currentOwnerScopeId() ||
      id.trim() === '') { return false; }
    let cloudDeleted: boolean = false;
    try {
      this.store.beginTransaction();
      const tables: string[] = [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE];
      for (let i = 0; i < tables.length; i++) {
        const table: string = tables[i];
        const predicates = new relationalStore.RdbPredicates(table);
        predicates.equalTo('id', id);
        predicates.equalTo('userid', owner);
        const affected: number = this.store.deleteSync(predicates);
        if (table === VNC_CLOUD_TABLE && affected > 0) { cloudDeleted = true; }
        const journal = new relationalStore.RdbPredicates(LOCAL_MUTATION_JOURNAL_TABLE);
        journal.equalTo('id', this.localExtensionId(table, id));
        this.store.deleteSync(journal);
      }
      if (cloudDeleted && !this.recordLocalMutation(VNC_CLOUD_TABLE, id, 'rollback_delete')) {
        throw new Error('VNC rollback journal failed');
      }
      this.commitTrackedTransaction();
      if (cloudDeleted) { CloudSyncCoordinator.getInstance().requestVncTableAutomaticPush(); }
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync', '[CloudStore] discard VNC create failed: ' + safeError(err));
      return false;
    }
  }

  /** Raw migration entry point used only by DataCrypto; it never decrypts a row. */
  updateVncRecordRaw(record: VncRecord): boolean {
    if (!this.recordOwnerWriteAllowed(record.userId)) { return false; }
    record.userId = this.currentOwnerScopeId();
    const physicalTableSelected: boolean =
      this.syncSelection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0;
    const selected: boolean = this.vncSyncSelection.isRecordTypeSelected(record.recordType);
    const secretAllowed: boolean = record.recordType !== 'secret' ||
      this.vncSyncSelection.secretsAllowed();
    const localOnly: boolean = !physicalTableSelected || !selected || !secretAllowed;
    return this.runRawMigrationMutation(localOnly ? VNC_LOCAL_TABLE : VNC_CLOUD_TABLE, record.id,
      'crypto_encrypt', (): boolean => {
        if (!this.upsertVncRecordInternal(record, true)) { return false; }
        // A migration pass must not turn a hidden cloud-only row into a
        // reverse cloud tombstone. The physical cloud row remains intact and
        // can be projected when this scope is explicitly enabled later.
        if (localOnly) { return true; }
        return this.upsertVncRecordInternal(record, false);
      });
  }

  syncVncRecords(_userId: string): void {
    CloudSyncCoordinator.getInstance().requestAutomaticPush(VNC_CLOUD_TABLE);
  }

  /**
   * Reconcile the single cloud mirror after a VNC logical scope changes.
   * Turning a scope off never deletes the local owner or mutates the shared
   * cloud row. Turning it on promotes the local winner to the same physical
   * `vncrecord` table.
   */
  reconcileVncSyncSelection(
    allowBarrierPromotion: boolean = false
  ): boolean {
    if (!this.store ||
      !cloudSelectionLocalPromotionAllowed(
        allowBarrierPromotion,
        this.localMutationAllowed())) {
      return false;
    }
    const physicalTableSelected: boolean =
      this.syncSelection.selectedBusinessTables().indexOf(VNC_CLOUD_TABLE) >= 0;
    const records: VncRecord[] =
      this.mergeVncRecords(true, this.currentOwnerScopeId(), false);
    const privateOwners: Set<string> = vncPrivateOwnerKeys(records);
    let cloudChanged: boolean = false;
    try {
      this.store.beginTransaction();
      for (let i = 0; i < records.length; i++) {
        const record: VncRecord = records[i];
        const selected: boolean = this.vncSyncSelection.isRecordTypeSelected(record.recordType);
        const secretAllowed: boolean = record.recordType !== 'secret' ||
          this.vncSyncSelection.secretsAllowed();
        // A secret without encrypted ciphertext (explicit plaintext consent) is device-local and never promoted:
        // the cloud table rejects it, and a promoted copy failed every later cloud recovery.
        const plainSecret: boolean = record.recordType === 'secret' && record.deletedAt <= 0 &&
          !vncRecordHasActiveEncryptedCiphertext(record);
        const portable: boolean = !plainSecret && !vncRecordContainsDevicePrivateEndpoint(record) &&
          !vncRecordIsBoundToPrivateOwner(record, privateOwners);
        if (physicalTableSelected && selected && portable &&
          secretAllowed &&
          (allowBarrierPromotion ||
            !this.selectionReenableBlocked(
              VNC_CLOUD_TABLE))) {
          if (!this.upsertVncRecordInternal(record, false)) { throw new Error('VNC promote failed'); }
          if (!this.upsertVncRecordInternal(record, true)) { throw new Error('VNC local mirror failed'); }
          if (!this.recordLocalMutation(VNC_CLOUD_TABLE, record.id, 'scope_promote')) {
            throw new Error('VNC promote journal failed');
          }
          cloudChanged = true;
        } else {
          if (!this.upsertVncRecordInternal(record, true)) { throw new Error('VNC local preserve failed'); }
          // Selection changes only alter this device's projection. Leave the
          // single shared cloud row untouched; a different device may still
          // have the same scope enabled, and an encrypted secret must never
          // be retracted from the cloud by a locked/unselected device.
        }
      }
      this.commitTrackedTransaction();
      if (cloudChanged) { VncCloudSyncService.getInstance().requestAutomaticPush('settings'); }
      return true;
    } catch (err) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.error(0x0001, 'CloudSync', '[CloudStore] reconcile VNC selection failed: ' + safeError(err));
      return false;
    }
  }

  private loadVncRecordsFromTable(table: string, includeDeleted: boolean,
    userId: string = '', applySelection: boolean = true, id: string = ''): VncRecord[] {
    return this.vncRepo.loadTable(table, includeDeleted, userId, applySelection, id);
  }

  private mergeVncRecords(includeDeleted: boolean, userId: string = '', applySelection: boolean = true,
    id: string = ''): VncRecord[] {
    return this.vncRepo.mergeRecords(includeDeleted, userId, applySelection, id);
  }

  private findVncRecord(table: string, userId: string, id: string): VncRecord | null {
    return this.vncRepo.findRecord(table, userId, id);
  }

  /** Bind new rows to the current generation and reject stale row rewrites. */
  private prepareVncRecordEpoch(record: VncRecord): boolean {
    const stored: CloudMetadataReadResult = this.readCryptoParamStateForCurrentStore(VNC_RESET_EPOCH_KEY);
    const decoded: VncTrustResetEpochRead = decodeVncTrustResetEpoch(stored.state === 'present', stored.value);
    if (stored.state === 'error' || !decoded.ok) {
      hilog.warn(0x0001, 'CloudSync', 'E_VNC_CURRENT_EPOCH_UNREADABLE');
      return false;
    }
    const current: number = decoded.epoch;
    if (record.resetEpoch === current) { return true; }
    if (record.resetEpoch < 0 || record.resetEpoch > current) { return false; }
    // New VNC model instances default to epoch 0. Bind those only when their
    // identity does not already exist as an old local/cloud row; otherwise a
    // stale record could be resurrected under the new generation.
    if (record.resetEpoch === 0 && current > 0 &&
      this.vncRecordIdentityKnownAbsent(record.userId, record.id)) {
      record.resetEpoch = current;
      return true;
    }
    return false;
  }

  private vncRecordIdentityKnownAbsent(userId: string, id: string): boolean {
    if (!this.store || userId.trim() !== this.currentOwnerScopeId() ||
      id.trim() === '') { return false; }
    const tables: string[] = [VNC_LOCAL_TABLE, VNC_CLOUD_TABLE];
    for (let i = 0; i < tables.length; i++) {
      let rows: relationalStore.ResultSet | null = null;
      try {
        const predicates = new relationalStore.RdbPredicates(tables[i]);
        predicates.equalTo('id', id);
        predicates.equalTo('userid', userId);
        rows = this.store.querySync(predicates);
        const dfIdx: number = rows.getColumnIndex(relationalStore.Field.DELETED_FLAG_FIELD);
        while (rows.goToNextRow()) {
          if (!this.rowIsCloudDeleted(rows, dfIdx)) { return false; }
        }
      } catch (_queryError) {
        // An unreadable mirror may still own a pre-reset identity.
        hilog.warn(0x0001, 'CloudSync', 'E_VNC_EXISTING_EPOCH_UNREADABLE');
        return false;
      } finally {
        if (rows !== null) { rows.close(); }
      }
    }
    return true;
  }

  private upsertVncRecordInternal(record: VncRecord, localOnly: boolean): boolean {
    const store: relationalStore.RdbStore | null = this.store;
    if (store === null) { return false; }
    return VncRepo.writeRecordBucket(store, localOnly, this.vncRecordToBucket(record, localOnly));
  }

  private vncRecordToBucket(record: VncRecord, localOnly: boolean): relationalStore.ValuesBucket {
    const bucket: relationalStore.ValuesBucket = VncRepo.recordBucket(record, localOnly);
    return localOnly ? bucket : this.cloudBucket(VNC_CLOUD_TABLE, bucket);
  }

  private vncRecordFromResult(rows: relationalStore.ResultSet): VncRecord {
    // Column positions are fixed for one result set: look them up on its first row only.
    if (this.vncColumnIndexRows !== rows) {
      this.vncColumnIndexRows = rows;
      this.vncColumnIndexes = vncResultColumnIndexes(rows);
    }
    return vncRecordFromIndexedResult(rows, this.vncColumnIndexes);
  }

  private vncColumnIndexRows: relationalStore.ResultSet | null = null;
  private vncColumnIndexes: number[] = [];

  // ==================== Moonlight local-first domain ====================

  readSelectionPreference(
    lease: AccountSessionLease, key: string
  ): string | null {
    if (this.appContext === null || !this.isLeaseCurrent(lease) ||
        key !== moonlightCloudSyncSelectionPreferenceKey(
          lease.ownerScopeId)) {
      return null;
    }
    try {
      const prefs = preferences.getPreferencesSync(
        this.appContext,
        { name: MOONLIGHT_CLOUD_SYNC_PREFERENCES_NAME });
      const value: Object = prefs.getSync(key, '') as Object;
      if (!this.isLeaseCurrent(lease) || typeof value !== 'string') {
        return null;
      }
      return value as string;
    } catch (_error) {
      return null;
    }
  }

  writeSelectionPreference(
    lease: AccountSessionLease, key: string, value: string
  ): boolean {
    if (this.appContext === null || !this.isLeaseCurrent(lease) ||
        key !== moonlightCloudSyncSelectionPreferenceKey(
          lease.ownerScopeId)) {
      return false;
    }
    try {
      const prefs = preferences.getPreferencesSync(
        this.appContext,
        { name: MOONLIGHT_CLOUD_SYNC_PREFERENCES_NAME });
      prefs.putSync(key, value);
      prefs.flushSync();
      const stored: Object = prefs.getSync(key, '') as Object;
      return this.isLeaseCurrent(lease) &&
        typeof stored === 'string' && (stored as string) === value;
    } catch (_error) {
      return false;
    }
  }

  replaceMoonlightProjection(
    lease: AccountSessionLease,
    previous: MoonlightCloudSyncScope[],
    next: MoonlightCloudSyncScope[]
  ): boolean {
    const normalizedPrevious: MoonlightCloudSyncScope[] =
      normalizeMoonlightCloudSyncSelection(previous, false);
    const normalizedNext: MoonlightCloudSyncScope[] =
      normalizeMoonlightCloudSyncSelection(next, false);
    if (!this.store || !this.isLeaseCurrent(lease) ||
        !this.moonlightProjectionMutationAllowed(lease) ||
        normalizedPrevious.join(',') !== previous.join(',') ||
        normalizedNext.join(',') !== next.join(',')) {
      return false;
    }
    const physicalSelected: boolean = this.moonlightCloudAvailable &&
      this.syncSelection.selectedBusinessTables()
        .indexOf(MOONLIGHT_CLOUD_TABLE) >= 0;
    const records: MoonlightRecord[] | null =
      this.loadMoonlightLocalRecords(lease, true);
    if (records === null) { return false; }
    const expectedFlags: Record<string, number> = {};
    try {
      this.store.beginTransaction();
      for (let i = 0; i < records.length; i++) {
        const record: MoonlightRecord = records[i];
        const selected: boolean = physicalSelected &&
          isMoonlightRecordTypeSelected(
            record.recordType, normalizedNext, false);
        const cloud: MoonlightRecord | null = selected ?
          this.findMoonlightCloudRecordRaw(lease, record.id) : null;
        const currentFlag: number = this.findMoonlightLocalOnlyFlag(
          lease, record.id);
        const expected: number =
          moonlightProjectionLocalOnlyAfterReconcile(
            currentFlag, selected,
            cloud !== null && this.moonlightRecordsEqual(cloud, record));
        if (expected < 0) {
          throw new Error('Moonlight projection localonly is invalid');
        }
        expectedFlags[record.id] = expected;
        if (currentFlag === expected) {
          continue;
        }
        const predicates = new relationalStore.RdbPredicates(
          MOONLIGHT_LOCAL_TABLE);
        predicates.equalTo('id', record.id);
        predicates.equalTo('userid', lease.ownerScopeId);
        const bucket: relationalStore.ValuesBucket = {
          localonly: expected
        };
        if (!rdbSingleRowAffected(
          this.store.updateSync(bucket, predicates))) {
          throw new Error('Moonlight projection update failed');
        }
      }
      if (!this.isLeaseCurrent(lease)) {
        throw new Error('Moonlight projection lease changed');
      }
      this.commitTrackedTransaction();
      if (!this.isLeaseCurrent(lease)) { return false; }
      const ids: string[] = Object.keys(expectedFlags);
      for (let i = 0; i < ids.length; i++) {
        if (this.findMoonlightLocalOnlyFlag(
          lease, ids[i]) !== expectedFlags[ids[i]]) {
          return false;
        }
      }
      return true;
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight projection replace failed: ' +
        safeError(error));
      return false;
    }
  }

  promoteMoonlightLocalRecords(
    lease: AccountSessionLease, records: MoonlightRecord[]
  ): number {
    const deletion: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    if (!deletion.readable ||
        (deletion.checkpoint !== null &&
         !moonlightCloudDeletionCheckpointForLease(
           deletion.checkpoint, lease))) {
      return -1;
    }
    // A valid pending delete owns the physical projection. Returning zero is
    // an intentional no-op; the native-first transfer must upload the already
    // committed platform delete markers instead of recreating live rows.
    if (deletion.checkpoint !== null) { return 0; }
    if (!this.store || !this.isLeaseCurrent(lease) ||
        !this.moonlightProjectionMutationAllowed(lease) ||
        this.moonlightRestoreTransferIsBlocked() ||
        !this.moonlightCloudAvailable ||
        this.syncSelection.selectedBusinessTables()
          .indexOf(MOONLIGHT_CLOUD_TABLE) < 0) {
      return -1;
    }
    const selected: MoonlightCloudSyncScope[] =
      this.moonlightSyncSelection.selectedScopes();
    const ids: string[] = [];
    for (let i = 0; i < records.length; i++) {
      if (records[i].userId !== lease.ownerScopeId ||
          !moonlightValidateRecord(records[i]).valid ||
          !isMoonlightRecordTypeSelected(
            records[i].recordType, selected, false) ||
          ids.indexOf(records[i].id) >= 0) {
        return -1;
      }
      ids.push(records[i].id);
    }
    let cloudChanged: number = 0;
    try {
      this.store.beginTransaction();
      for (let i = 0; i < records.length; i++) {
        const candidate: MoonlightRecord = records[i];
        const current: MoonlightRecord | null =
          this.findMoonlightLocalRecordRaw(lease, candidate.id);
        if (current === null ||
            !this.moonlightRecordsEqual(current, candidate) ||
            this.findMoonlightLocalOnlyFlag(lease, candidate.id) !== 1) {
          throw new Error('Moonlight promotion source changed');
        }
        const cloud: MoonlightRecord | null =
          this.findMoonlightCloudRecordRaw(lease, candidate.id);
        if (cloud === null ||
            !this.moonlightRecordsEqual(cloud, candidate)) {
          const cloudBucket: relationalStore.ValuesBucket =
            this.cloudBucket(
              MOONLIGHT_CLOUD_TABLE,
              this.moonlightRecordToBucket(candidate, 0));
          if (!rdbInsertSucceeded(this.store.insertSync(
            MOONLIGHT_CLOUD_TABLE, cloudBucket,
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
              !this.recordLocalMutation(
                MOONLIGHT_CLOUD_TABLE, candidate.id,
                candidate.deletedAt > 0 ?
                  'tombstone' : 'scope_promote')) {
            throw new Error('Moonlight cloud promotion failed');
          }
          cloudChanged++;
        }
        if (this.findMoonlightLocalOnlyFlag(
          lease, candidate.id) !== 0 &&
          !rdbInsertSucceeded(this.store.insertSync(
            MOONLIGHT_LOCAL_TABLE,
            this.moonlightRecordToBucket(candidate, 0),
            relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('Moonlight local projection promotion failed');
        }
      }
      if (!this.isLeaseCurrent(lease)) {
        throw new Error('Moonlight promotion lease changed');
      }
      this.commitTrackedTransaction();
      if (!this.isLeaseCurrent(lease)) { return -1; }
      for (let i = 0; i < records.length; i++) {
        const local: MoonlightRecord | null =
          this.findMoonlightLocalRecordRaw(lease, records[i].id);
        const cloud: MoonlightRecord | null =
          this.findMoonlightCloudRecordRaw(lease, records[i].id);
        if (local === null || cloud === null ||
            this.findMoonlightLocalOnlyFlag(lease, records[i].id) !== 0 ||
            !this.moonlightRecordsEqual(local, records[i]) ||
            !this.moonlightRecordsEqual(cloud, records[i])) {
          return -1;
        }
      }
      return cloudChanged;
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight promotion failed: ' + safeError(error));
      return -1;
    }
  }

  readMoonlightLocalRecord(
    lease: AccountSessionLease, id: string
  ): MoonlightRepositoryReadResult {
    return this.moonlightRepo.readLocalRecord(lease, id);
  }

  loadMoonlightLocalRecords(
    lease: AccountSessionLease,
    includeDeleted: boolean = false
  ): MoonlightRecord[] | null {
    const snapshot: MoonlightLocalReadSnapshot | null = this.moonlightRepo.loadLocalRecords(lease, includeDeleted);
    if (snapshot === null) { return null; }
    for (let i = 0; i < snapshot.quarantines.length; i++) {
      if (!snapshot.isCurrent()) { return null; }
      const quarantine = snapshot.quarantines[i];
      this.recordMoonlightQuarantine(snapshot.lease, quarantine.recordId, quarantine.reason, quarantine.payloadHashSha256);
    }
    return snapshot.isCurrent() ? snapshot.records : null;
  }

  commitMoonlightCloudMaterialization(
    lease: AccountSessionLease,
    mutations: MoonlightCloudLocalMutation[],
    quarantines: MoonlightCloudQuarantineMutation[]
  ): boolean {
    if (!this.store || !this.isLeaseCurrent(lease) ||
        !this.moonlightProjectionMutationAllowed(lease)) {
      return false;
    }
    const ids: string[] = [];
    for (let i = 0; i < mutations.length; i++) {
      const mutation: MoonlightCloudLocalMutation = mutations[i];
      if (mutation.record.userId !== lease.ownerScopeId ||
          !moonlightValidateRecord(mutation.record).valid ||
          !moonlightLocalOnlyFlagIsValid(mutation.localOnly) ||
          mutation.operation !==
            (mutation.record.deletedAt > 0 ? 'tombstone' : 'upsert') ||
          ids.indexOf(mutation.record.id) >= 0) {
        return false;
      }
      ids.push(mutation.record.id);
    }
    try {
      this.store.beginTransaction();
      for (let i = 0; i < mutations.length; i++) {
        const mutation: MoonlightCloudLocalMutation = mutations[i];
        if (!rdbInsertSucceeded(this.store.insertSync(
          MOONLIGHT_LOCAL_TABLE,
          this.moonlightRecordToBucket(
            mutation.record, mutation.localOnly),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
            !this.recordLocalMutation(
              MOONLIGHT_LOCAL_TABLE, mutation.record.id,
              mutation.operation)) {
          throw new Error('Moonlight materialization mutation failed');
        }
      }
      for (let i = 0; i < quarantines.length; i++) {
        const quarantine: MoonlightCloudQuarantineMutation =
          quarantines[i];
        if (!this.recordMoonlightQuarantine(
          lease, quarantine.recordId, quarantine.reason,
          quarantine.payloadHashSha256)) {
          throw new Error('Moonlight materialization quarantine failed');
        }
      }
      if (!this.isLeaseCurrent(lease)) {
        throw new Error('Moonlight materialization lease changed');
      }
      this.commitTrackedTransaction();
      return this.isLeaseCurrent(lease);
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight materialization rolled back: ' +
        safeError(error));
      return false;
    }
  }

  replaceMoonlightLocalRecordsFromCloud(
    lease: AccountSessionLease,
    records: MoonlightRecord[],
    selectedScopes: MoonlightCloudSyncScope[]
  ): boolean {
    const selected: MoonlightCloudSyncScope[] =
      normalizeMoonlightCloudSyncSelection(selectedScopes, false);
    if (!this.store || !this.isLeaseCurrent(lease) ||
        !this.moonlightProjectionMutationAllowed(lease) ||
        selected.join(',') !== selectedScopes.join(',')) {
      return false;
    }
    const incomingIds: string[] = [];
    for (let i = 0; i < records.length; i++) {
      if (records[i].userId !== lease.ownerScopeId ||
          !moonlightValidateRecord(records[i]).valid ||
          !moonlightRecordTypeIsPublicCloudData(records[i]) ||
          !isMoonlightRecordTypeSelected(
            records[i].recordType, selected, false) ||
          incomingIds.indexOf(records[i].id) >= 0) {
        return false;
      }
      incomingIds.push(records[i].id);
    }
    const local: MoonlightRecord[] | null =
      this.loadMoonlightLocalRecords(lease, true);
    if (local === null) { return false; }
    const selectedLocal: MoonlightRecord[] = [];
    for (let i = 0; i < local.length; i++) {
      const localSelected: boolean = isMoonlightRecordTypeSelected(
        local[i].recordType, selected, false);
      if (localSelected) {
        selectedLocal.push(local[i]);
      } else if (incomingIds.indexOf(local[i].id) >= 0) {
        // A cloud row must never replace a device-local record of another
        // logical type merely because an untrusted id collides.
        return false;
      }
    }
    const journalIds: string[] = incomingIds.slice();
    for (let i = 0; i < selectedLocal.length; i++) {
      if (journalIds.indexOf(selectedLocal[i].id) < 0) {
        journalIds.push(selectedLocal[i].id);
      }
    }
    try {
      this.store.beginTransaction();
      for (let i = 0; i < selectedLocal.length; i++) {
        const predicates = new relationalStore.RdbPredicates(
          MOONLIGHT_LOCAL_TABLE);
        predicates.equalTo('id', selectedLocal[i].id);
        predicates.equalTo('userid', lease.ownerScopeId);
        if (!rdbSingleRowAffected(this.store.deleteSync(predicates))) {
          throw new Error('Moonlight authoritative local delete changed');
        }
      }
      for (let i = 0; i < records.length; i++) {
        if (!rdbInsertSucceeded(this.store.insertSync(
          MOONLIGHT_LOCAL_TABLE,
          this.moonlightRecordToBucket(records[i], 0),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('Moonlight authoritative local insert failed');
        }
      }
      for (let i = 0; i < journalIds.length; i++) {
        const journal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        journal.equalTo('id', this.localExtensionId(
          MOONLIGHT_LOCAL_TABLE, journalIds[i]));
        this.store.deleteSync(journal);
      }
      if (!this.isLeaseCurrent(lease)) {
        throw new Error('Moonlight authoritative local lease changed');
      }
      this.commitTrackedTransaction();
      if (!this.isLeaseCurrent(lease)) { return false; }
      const verified: MoonlightRecord[] | null =
        this.loadMoonlightLocalRecords(lease, true);
      if (verified === null) { return false; }
      let verifiedSelected: number = 0;
      for (let i = 0; i < verified.length; i++) {
        if (!isMoonlightRecordTypeSelected(
          verified[i].recordType, selected, false)) {
          continue;
        }
        verifiedSelected++;
        const expectedIndex: number = incomingIds.indexOf(verified[i].id);
        if (expectedIndex < 0 ||
            !this.moonlightRecordsEqual(
              verified[i], records[expectedIndex]) ||
            this.findMoonlightLocalOnlyFlag(
              lease, verified[i].id) !== 0) {
          return false;
        }
      }
      return verifiedSelected === records.length;
    } catch (error) {
      try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight authoritative local replace failed: ' +
        safeError(error));
      return false;
    }
  }

  commitMoonlightLocalRecord(
    lease: AccountSessionLease, record: MoonlightRecord,
    localOnly: number, operation: string
  ): boolean {
    return this.commitMoonlightLocalRecords(lease, [{
      record: record,
      localOnly: localOnly,
      operation: operation
    }]);
  }

  commitMoonlightLocalRecords(
    lease: AccountSessionLease,
    commits: MoonlightRepositoryCommit[],
    cleanupHostId: string = ''
  ): boolean {
    const activeStore: relationalStore.RdbStore | null = this.store;
    const storeReady: boolean = activeStore !== null;
    const leaseCurrent: boolean = this.isLeaseCurrent(lease);
    const projectionAllowed: boolean = leaseCurrent &&
      this.moonlightProjectionMutationAllowed(lease);
    let localOnlyValid: boolean = commits.length > 0;
    let ownerMatches: boolean = commits.length > 0;
    let recordValid: boolean = commits.length > 0;
    let operationValid: boolean = commits.length > 0;
    const ids: string[] = [];
    for (let i = 0; i < commits.length; i++) {
      localOnlyValid = localOnlyValid &&
        moonlightLocalOnlyFlagIsValid(commits[i].localOnly);
      ownerMatches = ownerMatches &&
        commits[i].record.userId === lease.ownerScopeId;
      recordValid = recordValid &&
        moonlightValidateRecord(commits[i].record).valid &&
        ids.indexOf(commits[i].record.id) < 0;
      operationValid = operationValid &&
        commits[i].operation ===
          (commits[i].record.deletedAt > 0 ? 'tombstone' : 'upsert');
      ids.push(commits[i].record.id);
    }
    if (activeStore === null || !leaseCurrent || !projectionAllowed ||
        !localOnlyValid || !ownerMatches || !recordValid ||
        !operationValid) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight local commit rejected before transaction' +
        ' storeReady=' + storeReady.toString() +
        ' leaseCurrent=' + leaseCurrent.toString() +
        ' projectionAllowed=' + projectionAllowed.toString() +
        ' mutationGateOpen=' + this.mutationGateOpen.toString() +
        ' cloudDownloadActive=' + this.cloudDownloadActive.toString() +
        ' localRestoreActive=' +
          (this.localRestoreActive || this.localRestorePending).toString() +
        ' indeterminateTransfer=' +
          (this.indeterminateCloudSyncOperation !== null).toString() +
        ' localOnlyValid=' + localOnlyValid.toString() +
        ' ownerMatches=' + ownerMatches.toString() +
        ' recordValid=' + recordValid.toString() +
        ' operationValid=' + operationValid.toString());
      return false;
    }
    const deletedHost: MoonlightRepositoryCommit | undefined = cleanupHostId === '' ? undefined :
      commits.find((commit: MoonlightRepositoryCommit): boolean =>
        commit.record.id === cleanupHostId && commit.record.recordType === 'host' && commit.record.deletedAt > 0);
    if (cleanupHostId !== '' && deletedHost === undefined) { return false; }
    const deletedHostCache: MoonlightAppCacheEntry[] | null = deletedHost === undefined ? [] :
      this.loadMoonlightAppCacheEntries(lease, cleanupHostId);
    if (deletedHostCache === null || !this.isLeaseCurrent(lease)) { return false; }
    const cleanup: MoonlightAuxDeletionReceipt | null = deletedHost === undefined ? null :
      this.prepareMoonlightAuxDeletion(lease, [cleanupHostId], deletedHostCache, deletedHost.record.deletedAt);
    let transactionStarted: boolean = false;
    let transactionCommitted: boolean = false;
    try {
      activeStore.beginTransaction();
      transactionStarted = true;
      for (let i = 0; i < commits.length; i++) {
        const commit: MoonlightRepositoryCommit = commits[i];
        const inserted: boolean = rdbInsertSucceeded(activeStore.insertSync(
          MOONLIGHT_LOCAL_TABLE,
          this.moonlightRecordToBucket(commit.record, commit.localOnly),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
        if (!inserted || !this.recordLocalMutation(
          MOONLIGHT_LOCAL_TABLE, commit.record.id, commit.operation)) {
          throw new Error('Moonlight local row or journal write failed');
        }
      }
      for (const entry of deletedHostCache) {
        const cache = new relationalStore.RdbPredicates(MOONLIGHT_APP_CACHE_TABLE);
        cache.equalTo('id', entry.id);
        cache.equalTo('userid', lease.ownerScopeId);
        cache.equalTo('hostid', cleanupHostId);
        if (!rdbSingleRowAffected(activeStore.deleteSync(cache))) {
          throw new Error('Moonlight local cache changed');
        }
      }
      if (cleanup !== null) {
        const link = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        link.equalTo('key', MOONLIGHT_HOST_MESH_LINK_PREFIX + cleanupHostId);
        if (activeStore.deleteSync(link) < 0 || !this.storeMoonlightAuxDeletion(lease, cleanup)) {
          throw new Error('Moonlight local cleanup receipt failed');
        }
      }
      if (!this.isLeaseCurrent(lease)) { throw new Error('Moonlight local lease changed'); }
      activeStore.commit();
      transactionCommitted = true;
      this.confirmStagedCompatibilityMutations();
    } catch (_error) {
      if (transactionCommitted) {
        this.suspendCloudAfterStorageFailure('E_MOONLIGHT_LOCAL_COMMIT_REFRESH_DEFERRED');
      } else {
        if (transactionStarted) {
          try { activeStore.rollBack(); } catch (_rollbackError) {
            if (this.isLeaseCurrent(lease)) {
              this.suspendCloudAfterStorageFailure('E_MOONLIGHT_LOCAL_COMMIT_ROLLBACK_FAILED');
            } else {
              hilog.warn(0x0001, 'CloudSync', 'E_MOONLIGHT_LOCAL_COMMIT_ROLLBACK_FAILED');
            }
          }
          this.discardStagedCompatibilityMutations();
        }
        hilog.warn(0x0001, 'CloudSync', 'E_MOONLIGHT_LOCAL_COMMIT_FAILED');
        return false;
      }
    }
    // From this point transaction truth is immutable. Optional notification,
    // selection reads and cloud scheduling must never turn a durable local
    // commit into a false failure result.
    try {
      if (cleanup !== null) { notifyMoonlightHostDeleted(); }
      const notificationLease: AccountSessionLease =
        cloneAccountSessionLease(lease);
      setTimeout((): void => {
        try {
          if (this.isLeaseCurrent(notificationLease)) {
            this.notifyDataSnapshotChanged();
          }
        } catch (error) {
          hilog.warn(0x0001, 'CloudSync',
            '[CloudStore] Moonlight commit notification failed: ' +
            safeError(error));
        }
      }, 0);
      const promotable: MoonlightRecord[] = [];
      for (let i = 0; i < commits.length; i++) {
        if (commits[i].localOnly === 1) {
          promotable.push(MoonlightRecord.fromJSON(
            commits[i].record.toJSON()));
        }
      }
      if (promotable.length > 0) {
        const capturedLease: AccountSessionLease =
          cloneAccountSessionLease(lease);
        setTimeout((): void => {
          try {
            if (!this.isLeaseCurrent(capturedLease) ||
                !this.isMoonlightCloudAvailable() ||
                this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE) ||
                this.moonlightRestoreTransferIsBlocked() ||
                this.moonlightCloudDeletionBlocksPromotion(
                  capturedLease)) {
              return;
            }
            const selected: MoonlightCloudSyncScope[] =
              this.moonlightSyncSelection.selectedScopes();
            const eligible: MoonlightRecord[] = [];
            for (let i = 0; i < promotable.length; i++) {
              if (isMoonlightRecordTypeSelected(
                promotable[i].recordType, selected, false)) {
                eligible.push(promotable[i]);
              }
            }
            const promoted: number = eligible.length === 0 ? 0 :
              this.promoteMoonlightLocalRecords(capturedLease, eligible);
            if (promoted > 0) {
              void CloudSyncCoordinator.getInstance()
                .requestAutomaticPush(MOONLIGHT_CLOUD_TABLE)
                .catch((error: Error): void => {
                  hilog.warn(0x0001, 'CloudSync',
                    '[CloudStore] Moonlight automatic push request failed: ' +
                    safeError(error));
                });
            }
          } catch (error) {
            hilog.warn(0x0001, 'CloudSync',
              '[CloudStore] Moonlight deferred promotion failed: ' +
              safeError(error));
          }
        }, 0);
      }
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight post-commit scheduling failed: ' +
        safeError(error));
    }
    return true;
  }

  recordMoonlightQuarantine(
    lease: AccountSessionLease, recordId: string, reason: string,
    payloadHashSha256: string
  ): boolean {
    if (!this.store || !this.isLeaseCurrent(lease) ||
        recordId.trim() === '' || reason.trim() === '' ||
        reason.length > 128 ||
        (payloadHashSha256 !== '' &&
         !/^[0-9a-f]{64}$/.test(payloadHashSha256))) {
      return false;
    }
    const now: number = Date.now();
    const bucket: relationalStore.ValuesBucket = {
      id: 'moonlight-runtime-v1:' + lease.ownerScopeId + ':' +
        recordId + ':' + reason,
      migrationid: 'moonlight-runtime-v1',
      tablename: MOONLIGHT_LOCAL_TABLE,
      recordid: recordId,
      reason: reason,
      payloadhashsha256: payloadHashSha256,
      // Runtime quarantine is deliberately redacted. Untrusted payload and
      // ciphertext are never copied into a second persistence surface.
      payloadciphertext: '',
      // ON_CONFLICT_REPLACE plus the stable owner/record/reason identity keeps
      // repeated reads of one permanently damaged row bounded to one redacted
      // diagnostic entry instead of growing the table on every UI refresh.
      redactedsummary: 'Moonlight record rejected; current local row preserved',
      createdat: now
    };
    try {
      return rdbInsertSucceeded(this.store.insertSync(
        MIGRATION_QUARANTINE_TABLE, bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
    } catch (_error) {
      return false;
    }
  }

  loadMoonlightAppCacheEntries(
    lease: AccountSessionLease, hostId: string = ''
  ): MoonlightAppCacheEntry[] | null {
    if (!this.store || !this.isLeaseCurrent(lease)) { return null; }
    const result: MoonlightAppCacheEntry[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(
        MOONLIGHT_APP_CACHE_TABLE);
      predicates.equalTo('userid', lease.ownerScopeId);
      if (hostId.trim() !== '') { predicates.equalTo('hostid', hostId); }
      predicates.orderByAsc('sortorder');
      rows = this.store.querySync(predicates);
      while (rows.goToNextRow()) {
        try {
          const entry: MoonlightAppCacheEntry =
            this.moonlightAppCacheEntryFromResult(rows);
          if (!moonlightAppCacheEntryIsValid(entry) ||
              entry.userId !== lease.ownerScopeId ||
              (hostId.trim() !== '' && entry.hostId !== hostId)) {
            hilog.warn(0x0001, 'CloudSync',
              '[CloudStore] ignored invalid rebuildable Moonlight cache row id=' +
              hashForLog(entry.id));
            continue;
          }
          result.push(entry);
        } catch (error) {
          hilog.warn(0x0001, 'CloudSync',
            '[CloudStore] ignored unreadable rebuildable Moonlight cache row: ' +
            safeError(error));
        }
      }
      return this.isLeaseCurrent(lease) ? result : null;
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight app cache read failed: ' + safeError(error));
      return null;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }
  }

  commitMoonlightAppCacheRefresh(
    lease: AccountSessionLease, hostId: string,
    hostRows: MoonlightAppCacheEntry[], evictedIds: string[]
  ): boolean {
    if (!this.store || !this.isLeaseCurrent(lease) ||
        !this.localMutationAllowed() || hostId.trim() === '') {
      return false;
    }
    const rowIds: string[] = [];
    for (let i = 0; i < hostRows.length; i++) {
      if (!moonlightAppCacheEntryIsValid(hostRows[i]) ||
          hostRows[i].userId !== lease.ownerScopeId ||
          hostRows[i].hostId !== hostId ||
          rowIds.indexOf(hostRows[i].id) >= 0) {
        return false;
      }
      rowIds.push(hostRows[i].id);
    }
    const uniqueEvictions: string[] = [];
    for (let i = 0; i < evictedIds.length; i++) {
      if (!/^[0-9a-f]{64}$/.test(evictedIds[i]) ||
          uniqueEvictions.indexOf(evictedIds[i]) >= 0) {
        return false;
      }
      uniqueEvictions.push(evictedIds[i]);
    }
    let transactionCommitted: boolean = false;
    try {
      this.store.beginTransaction();
      const oldHostRows = new relationalStore.RdbPredicates(
        MOONLIGHT_APP_CACHE_TABLE);
      oldHostRows.equalTo('userid', lease.ownerScopeId);
      oldHostRows.equalTo('hostid', hostId);
      this.store.deleteSync(oldHostRows);
      for (let i = 0; i < hostRows.length; i++) {
        if (!rdbInsertSucceeded(this.store.insertSync(
          MOONLIGHT_APP_CACHE_TABLE,
          this.moonlightAppCacheEntryToBucket(hostRows[i]),
          relationalStore.ConflictResolution.ON_CONFLICT_REPLACE))) {
          throw new Error('Moonlight app cache row insert failed');
        }
      }
      for (let i = 0; i < uniqueEvictions.length; i++) {
        const eviction = new relationalStore.RdbPredicates(
          MOONLIGHT_APP_CACHE_TABLE);
        eviction.equalTo('id', uniqueEvictions[i]);
        eviction.equalTo('userid', lease.ownerScopeId);
        this.store.deleteSync(eviction);
      }
      if (!this.isLeaseCurrent(lease)) {
        throw new Error('Moonlight app cache lease changed');
      }
      this.commitTrackedTransaction();
      transactionCommitted = true;
    } catch (error) {
      if (!transactionCommitted) {
        try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      }
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight app cache commit failed: ' + safeError(error));
      return false;
    }
    // Cache rows are rebuildable, but the return value still reports durable
    // transaction truth. Lease/UI checks happen in the service after commit.
    try {
      const notificationLease: AccountSessionLease =
        cloneAccountSessionLease(lease);
      setTimeout((): void => {
        try {
          if (this.isLeaseCurrent(notificationLease)) {
            this.notifyDataSnapshotChanged();
          }
        } catch (error) {
          hilog.warn(0x0001, 'CloudSync',
            '[CloudStore] Moonlight cache notification failed: ' +
            safeError(error));
        }
      }, 0);
    } catch (error) {
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight cache post-commit scheduling failed: ' +
        safeError(error));
    }
    return true;
  }

  private readMoonlightCloudDeletionCheckpoint():
    MoonlightCloudDeletionCheckpointSnapshot {
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(
        MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY);
    if (!cloudMetadataBoundaryReadable(metadata)) {
      return { readable: false, checkpoint: null };
    }
    if (metadata.state === 'absent') {
      return { readable: true, checkpoint: null };
    }
    const checkpoint: MoonlightCloudDeletionCheckpoint | null =
      parseMoonlightCloudDeletionCheckpoint(metadata.value);
    return checkpoint === null ?
      { readable: false, checkpoint: null } :
      { readable: true, checkpoint };
  }

  private recoverMalformedMoonlightCloudDeletionCheckpoint(
    lease: AccountSessionLease
  ): void {
    if (!this.store || !this.isLeaseCurrent(lease)) { return; }
    const metadata: CloudMetadataReadResult =
      this.readLocalMetadataState(
        MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY);
    if (metadata.state !== 'present' ||
        parseMoonlightCloudDeletionCheckpoint(metadata.value) !== null) {
      return;
    }
    const nowMs: number = Date.now();
    const recovered: MoonlightCloudDeletionCheckpoint | null =
      recoverMoonlightCloudDeletionCheckpoint(
        metadata.value, lease, nowMs);
    if (recovered === null) { return; }
    // Repair the active checkpoint rather than deleting it. The valid pending
    // fence keeps local-to-cloud promotion closed, while ordinary local CRUD
    // remains independent and the normal restart path can resume the upload.
    const quarantineKey: string =
      MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY + ':invalid';
    const recoveredEncoded: string =
      encodeMoonlightCloudDeletionCheckpoint(recovered);
    let transactionCommitted: boolean = false;
    try {
      this.store.beginTransaction();
      if (!this.writeLocalMetadata(
        quarantineKey, metadata.value.substring(0, 4096)) ||
          recoveredEncoded === '' ||
          !this.writeLocalMetadata(
            MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY,
            recoveredEncoded)) {
        throw new Error('Moonlight deletion checkpoint repair write failed');
      }
      this.commitTrackedTransaction();
      transactionCommitted = true;
      if (!this.localMetadataValueMatches(
        MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY, recoveredEncoded)) {
        hilog.warn(0x0001, 'CloudSync',
          '[CloudStore] repaired Moonlight deletion checkpoint awaits readback');
        return;
      }
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] repaired an unreadable legacy Moonlight deletion checkpoint');
      this.resumeMoonlightCloudDeletion(lease);
    } catch (error) {
      if (!transactionCommitted) {
        try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      }
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight deletion checkpoint repair deferred: ' +
        safeError(error));
    }
  }

  private moonlightCloudDeletionBlocksPromotion(
    lease: AccountSessionLease
  ): boolean {
    const snapshot: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    return moonlightCloudPromotionBlocked(
      snapshot.readable, snapshot.checkpoint, lease);
  }

  private persistMoonlightCloudDeletionCheckpoint(
    checkpoint: MoonlightCloudDeletionCheckpoint
  ): boolean {
    const encoded: string =
      encodeMoonlightCloudDeletionCheckpoint(checkpoint);
    return encoded !== '' && this.writeLocalMetadata(
      MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY, encoded);
  }

  private verifyMoonlightCloudDeletionCheckpoint(
    checkpoint: MoonlightCloudDeletionCheckpoint
  ): boolean {
    const encoded: string =
      encodeMoonlightCloudDeletionCheckpoint(checkpoint);
    return encoded !== '' && this.localMetadataValueMatches(
      MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY, encoded);
  }

  private completeMoonlightCloudDeletion(
    lease: AccountSessionLease
  ): boolean {
    if (!this.isLeaseCurrent(lease)) { return false; }
    const snapshot: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    if (!snapshot.readable || snapshot.checkpoint === null ||
        !moonlightCloudDeletionCheckpointForLease(
          snapshot.checkpoint, lease) ||
        snapshot.checkpoint.phase !== 'uploaded') {
      return false;
    }
    if (snapshot.checkpoint.disableSyncAfterUpload &&
        !this.cancelAllMoonlightSync(lease)) {
      return false;
    }
    if (!this.deleteLocalMetadata(
      MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY)) {
      return false;
    }
    const deleted: boolean = cloudMetadataAbsentProven(
      this.readLocalMetadataState(
        MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY));
    if (deleted) {
      this.notifyDataSnapshotChanged();
      // Compatibility with targeted checkpoints written by older builds:
      // ordinary local-first tombstones may have accumulated while that
      // checkpoint owned the cloud projection. Once it is terminal, promote
      // every eligible pending row without waiting for another app restart.
      if (!snapshot.checkpoint.disableSyncAfterUpload) {
        this.scheduleMoonlightDeletionCloudReconciliation(lease);
      }
    }
    return deleted && this.isLeaseCurrent(lease);
  }

  private markMoonlightCloudDeletionUploaded(
    lease: AccountSessionLease
  ): boolean {
    const snapshot: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    if (!snapshot.readable || snapshot.checkpoint === null ||
        !moonlightCloudDeletionCheckpointForLease(
          snapshot.checkpoint, lease)) {
      return false;
    }
    if (snapshot.checkpoint.phase === 'uploaded') {
      return this.completeMoonlightCloudDeletion(lease);
    }
    const uploaded: MoonlightCloudDeletionCheckpoint | null =
      moonlightCloudDeletionCheckpointUploaded(
        snapshot.checkpoint, Date.now());
    if (uploaded === null ||
        !this.persistMoonlightCloudDeletionCheckpoint(uploaded) ||
        !this.verifyMoonlightCloudDeletionCheckpoint(uploaded)) {
      return false;
    }
    return this.completeMoonlightCloudDeletion(lease);
  }

  private resumeMoonlightCloudDeletion(
    lease: AccountSessionLease
  ): void {
    if (!this.isLeaseCurrent(lease)) { return; }
    const snapshot: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    if (!snapshot.readable || snapshot.checkpoint === null ||
        !moonlightCloudDeletionCheckpointForLease(
          snapshot.checkpoint, lease)) {
      return;
    }
    if (snapshot.checkpoint.phase === 'uploaded') {
      this.completeMoonlightCloudDeletion(lease);
      return;
    }
    if (!this.isMoonlightCloudAvailable()) { return; }
    void CloudSyncCoordinator.getInstance()
      .requestAutomaticPush(MOONLIGHT_CLOUD_TABLE);
  }

  async prepareMoonlightCloudDeletion(
    lease: AccountSessionLease
  ): Promise<boolean> {
    if (!this.moonlightCloudDeletionReady(lease)) { return false; }
    const result: CloudSyncOperationResult =
      await this.requestSelectionReenableCloudFirst(
        MOONLIGHT_CLOUD_TABLE);
    return this.isLeaseCurrent(lease) && result.ok &&
      result.tables.indexOf(MOONLIGHT_CLOUD_TABLE) >= 0 &&
      this.moonlightCloudDeletionReady(lease);
  }

  /**
   * Cloud deletion opens only after an authoritative bootstrap, optional table
   * registration and every durable checkpoint boundary are all healthy.
   */
  moonlightCloudDeletionReady(
    lease: AccountSessionLease
  ): boolean {
    const checkpoint: MoonlightCloudDeletionCheckpointSnapshot =
      this.readMoonlightCloudDeletionCheckpoint();
    return this.isLeaseCurrent(lease) && this.localMutationAllowed() &&
      this.isMoonlightCloudAvailable() &&
      this.cloudBootstrapCompleted &&
      !this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE) &&
      checkpoint.readable && checkpoint.checkpoint === null;
  }

  moonlightOwnerRuntimeStateCount(
    lease: AccountSessionLease,
    recordIds: string[],
    includeOwnerMarker: boolean
  ): number {
    if (!this.store || !this.isLeaseCurrent(lease)) { return -1; }
    let count: number = 0;
    let journal: relationalStore.ResultSet | null = null;
    let quarantine: relationalStore.ResultSet | null = null;
    let marker: relationalStore.ResultSet | null = null;
    try {
      const journalPredicates = new relationalStore.RdbPredicates(
        LOCAL_MUTATION_JOURNAL_TABLE);
      journalPredicates.equalTo('tablename', MOONLIGHT_LOCAL_TABLE);
      journal = this.store.querySync(journalPredicates);
      const journalRecordIdColumn: number =
        journal.getColumnIndex('recordid');
      while (journal.goToNextRow()) {
        const recordId: string = journal.getString(journalRecordIdColumn);
        if (includeOwnerMarker || recordIds.indexOf(recordId) >= 0) {
          count++;
        }
      }

      const quarantinePredicates = new relationalStore.RdbPredicates(
        MIGRATION_QUARANTINE_TABLE);
      quarantinePredicates.equalTo('migrationid', 'moonlight-runtime-v1');
      quarantine = this.store.querySync(quarantinePredicates);
      const idColumn: number = quarantine.getColumnIndex('id');
      const ownerPrefix: string = 'moonlight-runtime-v1:' +
        lease.ownerScopeId + ':';
      while (quarantine.goToNextRow()) {
        const recordIdColumn: number =
          quarantine.getColumnIndex('recordid');
        const recordId: string = quarantine.getString(recordIdColumn);
        if (quarantine.getString(idColumn).indexOf(ownerPrefix) === 0 &&
            (includeOwnerMarker || recordIds.indexOf(recordId) >= 0)) {
          count++;
        }
      }

      if (includeOwnerMarker) {
        const markerPredicates = new relationalStore.RdbPredicates(
          LOCAL_METADATA_TABLE);
        markerPredicates.equalTo('key', MOONLIGHT_RESTORE_QUARANTINE_KEY);
        marker = this.store.querySync(markerPredicates);
        if (marker.goToFirstRow()) { count++; }
      }
      return this.isLeaseCurrent(lease) ? count : -1;
    } catch (_error) {
      return -1;
    } finally {
      if (journal !== null) {
        try { journal.close(); } catch (_ignored) {}
      }
      if (quarantine !== null) {
        try { quarantine.close(); } catch (_ignored) {}
      }
      if (marker !== null) {
        try { marker.close(); } catch (_ignored) {}
      }
    }
  }

  /** Resolve the exact, previewed owner-local set before atomic deletion. */
  private moonlightDeletionRequestRecords(
    lease: AccountSessionLease, recordIds: string[]
  ): MoonlightRecord[] | null {
    const records: MoonlightRecord[] = [];
    for (let i = 0; i < recordIds.length; i++) {
      const record: MoonlightRecord | null =
        this.findMoonlightLocalRecordRaw(lease, recordIds[i]);
      if (record === null || record.userId !== lease.ownerScopeId ||
          !moonlightValidateRecord(record).valid) {
        return null;
      }
      records.push(record);
    }
    return records;
  }

  private writeMoonlightCloudTombstone(record: MoonlightRecord): boolean {
    if (!this.store || !moonlightValidateRecord(record).valid ||
        record.deletedAt <= 0 ||
        !moonlightRecordTypeIsPublicCloudData(record)) {
      return false;
    }
    const bucket: relationalStore.ValuesBucket = this.cloudBucket(
      MOONLIGHT_CLOUD_TABLE,
      this.moonlightRecordToBucket(record, 0));
    return rdbInsertSucceeded(this.store.insertSync(
      MOONLIGHT_CLOUD_TABLE, bucket,
      relationalStore.ConflictResolution.ON_CONFLICT_REPLACE));
  }

  private tombstoneAllMoonlightCloudRowsForOwner(
    lease: AccountSessionLease, nowMs: number
  ): MoonlightCloudDeletionProjection | null {
    if (!this.store || !this.isLeaseCurrent(lease)) { return null; }
    const records: MoonlightRecord[] = [];
    const platformDeletedIds: string[] = [];
    let rows: relationalStore.ResultSet | null = null;
    try {
      const predicates = new relationalStore.RdbPredicates(
        MOONLIGHT_CLOUD_TABLE);
      predicates.equalTo('userid', lease.ownerScopeId);
      rows = this.store.querySync(predicates);
      const deletedFlagIndex: number = rows.getColumnIndex(
        relationalStore.Field.DELETED_FLAG_FIELD);
      const idIndex: number = rows.getColumnIndex('id');
      while (rows.goToNextRow()) {
        const id: string = idIndex < 0 || rows.isColumnNull(idIndex) ?
          '' : rows.getString(idIndex);
        if (deletedFlagIndex >= 0 &&
            rows.getLong(deletedFlagIndex) !== 0) {
          platformDeletedIds.push(id);
        } else {
          records.push(this.moonlightRecordFromResult(rows));
        }
      }
    } catch (_error) {
      return null;
    } finally {
      if (rows !== null) {
        try { rows.close(); } catch (_ignored) {}
      }
    }

    const projection: MoonlightCloudDeletionProjection = {
      affectedRows: platformDeletedIds.length,
      tombstones: new Map<string, MoonlightRecord>(),
      physicallyDeletedIds: platformDeletedIds.slice()
    };
    for (let i = 0; i < records.length; i++) {
      const cloud: MoonlightRecord = records[i];
      const validPublic: boolean = moonlightValidateRecord(cloud).valid &&
        moonlightRecordTypeIsPublicCloudData(cloud);
      const local: MoonlightRecord | null = validPublic ?
        this.findMoonlightLocalRecordRaw(lease, cloud.id) : null;
      const tombstone: MoonlightRecord | null = validPublic ?
        moonlightCloudDeletionTombstone(local, cloud, nowMs) : null;
      if (tombstone !== null) {
        projection.tombstones.set(
          tombstone.id, MoonlightRecord.fromJSON(tombstone.toJSON()));
        if (!this.moonlightRecordsEqual(cloud, tombstone)) {
          if (!this.writeMoonlightCloudTombstone(tombstone)) { return null; }
          projection.affectedRows++;
        }
        continue;
      }

      // Trust, client identities and malformed pre-release rows are forbidden
      // in the distributed table. An explicit cloud-wide delete is the only
      // path that physically removes them; local trust/identity rows remain.
      const physical = new relationalStore.RdbPredicates(
        MOONLIGHT_CLOUD_TABLE);
      physical.equalTo('id', cloud.id);
      physical.equalTo('userid', lease.ownerScopeId);
      const affected: number = this.store.deleteSync(physical);
      if (!Number.isSafeInteger(affected) || affected !== 1) { return null; }
      projection.physicallyDeletedIds.push(cloud.id);
      projection.affectedRows++;
    }
    if (projection.affectedRows > 0 &&
        !this.recordTableMutation(
          MOONLIGHT_CLOUD_TABLE, 'moonlight_cloud_tombstones')) {
      return null;
    }
    return projection;
  }

  private preserveMoonlightLocalRowsAfterCloudDelete(
    lease: AccountSessionLease,
    records: MoonlightRecord[],
    tombstones: Map<string, MoonlightRecord>,
    nowMs: number
  ): MoonlightRecord[] | null {
    if (!this.store || !this.isLeaseCurrent(lease)) { return null; }
    const preserved: MoonlightRecord[] = [];
    for (let i = 0; i < records.length; i++) {
      const snapshot: MoonlightRecord = records[i];
      if (snapshot.deletedAt > 0 ||
          !moonlightRecordTypeIsPublicCloudData(snapshot)) {
        continue;
      }
      const current: MoonlightRecord | null =
        this.findMoonlightLocalRecordRaw(lease, snapshot.id);
      if (current === null ||
          !this.moonlightRecordsEqual(current, snapshot)) {
        return null;
      }
      const boundary: MoonlightRecord | undefined =
        tombstones.get(snapshot.id);
      const next: MoonlightRecord | null =
        moonlightPreservedLocalAfterCloudDelete(
          current, boundary === undefined ? null : boundary,
          lease, nowMs, i);
      if (next === null || !rdbInsertSucceeded(this.store.insertSync(
        MOONLIGHT_LOCAL_TABLE,
        this.moonlightRecordToBucket(next, 1),
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
          !this.recordLocalMutation(
            MOONLIGHT_LOCAL_TABLE, next.id,
            'cloud_delete_preserve')) {
        return null;
      }
      preserved.push(next);
    }
    return preserved;
  }

  private verifyMoonlightCloudDeletionProjection(
    lease: AccountSessionLease,
    projection: MoonlightCloudDeletionProjection
  ): boolean {
    if (!this.isLeaseCurrent(lease)) { return false; }
    let valid: boolean = true;
    projection.tombstones.forEach(
      (expected: MoonlightRecord, id: string): void => {
        if (!valid) { return; }
        const actual: MoonlightRecord | null =
          this.findMoonlightCloudRecordRaw(lease, id);
        valid = actual !== null &&
          this.moonlightRecordsEqual(actual, expected);
      });
    for (let i = 0; valid &&
        i < projection.physicallyDeletedIds.length; i++) {
      valid = this.findMoonlightCloudRecordRaw(
        lease, projection.physicallyDeletedIds[i]) === null;
    }
    return valid && this.isLeaseCurrent(lease);
  }

  private verifyMoonlightPreservedLocalRows(
    lease: AccountSessionLease,
    records: MoonlightRecord[]
  ): boolean {
    if (!this.isLeaseCurrent(lease)) { return false; }
    for (let i = 0; i < records.length; i++) {
      const actual: MoonlightRecord | null =
        this.findMoonlightLocalRecordRaw(lease, records[i].id);
      if (actual === null ||
          this.findMoonlightLocalOnlyFlag(lease, records[i].id) !== 1 ||
          !this.moonlightRecordsEqual(actual, records[i])) {
        return false;
      }
    }
    return this.isLeaseCurrent(lease);
  }

  private prepareMoonlightAuxDeletion(lease: AccountSessionLease, hostIds: string[],
    rows: MoonlightAppCacheEntry[], deletedAt: number): MoonlightAuxDeletionReceipt | null {
    const artwork: MoonlightAuxArtwork[] = [];
    const context: common.Context | null = this.appContext;
    if (context !== null) {
      const seen: Set<string> = new Set<string>();
      for (const row of rows) {
        const path: string = row.artworkLocalPath;
        if (path === '' || seen.has(path)) { continue; }
        seen.add(path);
        try {
          const stamp: string | null = moonlightAuxArtworkStamp(context, path);
          if (stamp !== null) { artwork.push({ path, stamp }); }
        } catch (_error) {
          // A file with no identity at deletion time is unsafe to unlink later.
          hilog.warn(0x0001, 'CloudSync', 'Moonlight artwork identity unavailable during delete');
        }
      }
    }
    if (hostIds.length === 0 && artwork.length === 0) { return null; }
    return { version: 1, operationId: util.generateRandomUUID(), ownerScopeId: lease.ownerScopeId,
      storeIdentity: lease.storeIdentity, deletedAt, hostIds, artwork };
  }

  /** Called only in the transaction that removes the host or cache records. */
  private storeMoonlightAuxDeletion(lease: AccountSessionLease, receipt: MoonlightAuxDeletionReceipt): boolean {
    return this.isLeaseCurrent(lease) && this.writeLocalMetadata(MOONLIGHT_AUX_DELETION_PREFIX + receipt.operationId,
      JSON.stringify(receipt));
  }

  pendingMoonlightAuxDeletions(lease: AccountSessionLease): MoonlightAuxDeletionEntry[] {
    const pending: MoonlightAuxDeletionEntry[] = [];
    if (!this.store || !this.isLeaseCurrent(lease)) { return pending; }
    const match = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
    match.beginsWith('key', MOONLIGHT_AUX_DELETION_PREFIX);
    try {
      const rows: relationalStore.ResultSet = this.store.querySync(match, ['key', 'value']);
      try {
        while (rows.goToNextRow()) {
          const key: string = rows.getString(0);
          const value: string = rows.getString(1);
          const receipt: MoonlightAuxDeletionReceipt | null =
            parseMoonlightAuxDeletionReceipt(value, key.slice(MOONLIGHT_AUX_DELETION_PREFIX.length), lease);
          if (receipt !== null) { pending.push({ receipt, value }); }
        }
      } finally { rows.close(); }
    } catch (_error) {
      hilog.warn(0x0001, 'CloudSync', 'E_MOONLIGHT_AUX_DELETION_READ_FAILED');
    }
    return this.isLeaseCurrent(lease) ? pending : [];
  }

  finishMoonlightAuxDeletion(lease: AccountSessionLease, entry: MoonlightAuxDeletionEntry): boolean {
    if (!this.store || !this.isLeaseCurrent(lease) ||
      parseMoonlightAuxDeletionReceipt(entry.value, entry.receipt.operationId, lease) === null) { return false; }
    try {
      const match = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
      match.equalTo('key', MOONLIGHT_AUX_DELETION_PREFIX + entry.receipt.operationId);
      match.equalTo('value', entry.value);
      return rdbSingleRowAffected(this.store.deleteSync(match));
    } catch (_error) { return false; }
  }

  moonlightAuxCleanupEligibility(lease: AccountSessionLease, hostId: string): 'clear' | 'preserve' | 'retry' {
    const host: MoonlightRepositoryReadResult = this.readMoonlightLocalRecord(lease, hostId);
    if (!host.ok || !this.isLeaseCurrent(lease)) { return 'retry'; }
    return host.record !== null && host.record.deletedAt === 0 ? 'preserve' : 'clear';
  }

  moonlightArtworkIsReferenced(lease: AccountSessionLease, path: string): boolean | null {
    if (!this.store || !this.isLeaseCurrent(lease)) { return null; }
    try {
      const reference = new relationalStore.RdbPredicates(MOONLIGHT_APP_CACHE_TABLE);
      reference.equalTo('artworklocalpath', path);
      const rows: relationalStore.ResultSet = this.store.querySync(reference, ['id']);
      try {
        const count: number = rows.rowCount;
        return Number.isSafeInteger(count) && count >= 0 ? count > 0 : null;
      } finally { rows.close(); }
    } catch (_error) { return null; }
  }

  commitMoonlightDeletion(
    lease: AccountSessionLease,
    request: MoonlightDeletionMutationRequest
  ): MoonlightDeletionMutationResult {
    const failure = (code: 'stale_lease' | 'invalid_request' |
      'cloud_unavailable' | 'write_failed',
      localCommitted: boolean = false): MoonlightDeletionMutationResult => {
      return {
        ok: false,
        code,
        localCommitted,
        cloudAttempted: false,
        cloudTerminal: false
      };
    };
    const pendingVerification = (
      cloudAttempted: boolean
    ): MoonlightDeletionMutationResult => {
      return {
        ok: true,
        code: 'local_verification_pending',
        localCommitted: true,
        cloudAttempted,
        cloudTerminal: false
      };
    };
    if (!this.store || !this.isLeaseCurrent(lease)) {
      return failure('stale_lease');
    }
    if (!this.localMutationAllowed()) { return failure('write_failed'); }
    const cloudDeleteCommand: boolean =
      request.command === 'delete_cloud_data';
    if (cloudDeleteCommand && request.persistCloudDeletionIntent &&
        !this.moonlightCloudDeletionReady(lease)) {
      return failure('cloud_unavailable');
    }
    const localCommands: MoonlightDeletionCommandType[] = [
      'delete_local_data', 'forget_host', 'unpair_host', 'delete_profile'
    ];
    const cloudCapableCommand: boolean = cloudDeleteCommand ||
      request.command === 'forget_host' ||
      request.command === 'delete_profile';
    if ((localCommands.indexOf(request.command) < 0 &&
         !cloudDeleteCommand) ||
        (request.persistCloudDeletionIntent && !cloudCapableCommand) ||
        (cloudDeleteCommand && !request.persistCloudDeletionIntent) ||
        request.clearOwnerRuntimeState !==
          (request.command === 'delete_local_data') ||
        !Number.isSafeInteger(request.expectedRuntimeStateCount) ||
        request.expectedRuntimeStateCount < 0 ||
        !Number.isSafeInteger(request.nowMs) || request.nowMs <= 0) {
      return failure('invalid_request');
    }
    const recordIds: string[] = [];
    const cacheIds: string[] = [];
    for (let i = 0; i < request.recordIds.length; i++) {
      const id: string = request.recordIds[i];
      if (id.trim() !== id || id.length === 0 || id.length > 128 ||
          recordIds.indexOf(id) >= 0) {
        return failure('invalid_request');
      }
      recordIds.push(id);
    }
    for (let i = 0; i < request.cacheIds.length; i++) {
      const id: string = request.cacheIds[i];
      if (!/^[0-9a-f]{64}$/.test(id) || cacheIds.indexOf(id) >= 0) {
        return failure('invalid_request');
      }
      cacheIds.push(id);
    }
    if (!cloudDeleteCommand && recordIds.length === 0 &&
        cacheIds.length === 0 &&
        !request.clearOwnerRuntimeState) {
      return {
        ok: true,
        code: 'ok',
        localCommitted: false,
        cloudAttempted: false,
        cloudTerminal: false
      };
    }
    const requestRecords: MoonlightRecord[] | null =
      this.moonlightDeletionRequestRecords(lease, recordIds);
    if (requestRecords === null) { return failure('invalid_request'); }
    const localRecordsToPreserve: MoonlightRecord[] | null =
      cloudDeleteCommand ?
        this.loadMoonlightLocalRecords(lease, true) : [];
    if (localRecordsToPreserve === null) {
      return failure('write_failed');
    }
    const cleanupHostIds: string[] = request.command === 'forget_host' || request.command === 'delete_local_data' ?
      requestRecords.filter((record: MoonlightRecord): boolean => record.recordType === 'host')
        .map((record: MoonlightRecord): string => record.id) : [];
    const allCache: MoonlightAppCacheEntry[] | null = cacheIds.length === 0 ? [] : this.loadMoonlightAppCacheEntries(lease);
    if (allCache === null) { return failure('write_failed'); }
    const selectedIds: Set<string> = new Set<string>(cacheIds);
    const cleanupCache: MoonlightAppCacheEntry[] = allCache.filter((entry: MoonlightAppCacheEntry): boolean =>
      selectedIds.has(entry.id) && entry.userId === lease.ownerScopeId);
    if (cleanupCache.length !== cacheIds.length) { return failure('invalid_request'); }
    const cleanup: MoonlightAuxDeletionReceipt | null =
      this.prepareMoonlightAuxDeletion(lease, cleanupHostIds, cleanupCache, request.nowMs);
    let checkpoint: MoonlightCloudDeletionCheckpoint | null = null;
    let cloudProjection: MoonlightCloudDeletionProjection | null = null;
    let preservedLocalRows: MoonlightRecord[] = [];
    const stagedLocalTombstones: MoonlightRecord[] = [];
    let cloudRowsAffected: number = 0;
    let transactionCommitted: boolean = false;
    try {
      this.store.beginTransaction();
      const runtimeStateCount: number = cloudDeleteCommand ? 0 :
        this.moonlightOwnerRuntimeStateCount(
          lease, recordIds, request.clearOwnerRuntimeState);
      if (runtimeStateCount !== request.expectedRuntimeStateCount) {
        throw new Error('Moonlight runtime deletion preview changed');
      }
      if (cloudDeleteCommand && request.persistCloudDeletionIntent) {
        cloudProjection = this.tombstoneAllMoonlightCloudRowsForOwner(
          lease, request.nowMs);
        if (cloudProjection === null) {
          throw new Error('Moonlight cloud tombstone projection failed');
        }
        cloudRowsAffected = cloudProjection.affectedRows;
        if (cloudDeleteCommand) {
          const preserved: MoonlightRecord[] | null =
            this.preserveMoonlightLocalRowsAfterCloudDelete(
              lease, localRecordsToPreserve,
              cloudProjection.tombstones, request.nowMs);
          if (preserved === null) {
            throw new Error('Moonlight local preservation failed');
          }
          preservedLocalRows = preserved;
        }
        if (cloudDeleteCommand || cloudRowsAffected > 0) {
          checkpoint = newMoonlightCloudDeletionCheckpoint(
            lease, request.command, cloudRowsAffected, request.nowMs);
          if (checkpoint === null ||
              !this.persistMoonlightCloudDeletionCheckpoint(
                checkpoint)) {
            throw new Error('Moonlight cloud deletion checkpoint failed');
          }
        }
      }
      for (let i = 0; !cloudDeleteCommand && i < recordIds.length; i++) {
        const current: MoonlightRecord = requestRecords[i];
        const deviceLocalDeletionBoundary: boolean =
          (request.command === 'forget_host' ||
           request.command === 'unpair_host') &&
          (current.recordType === 'trust' ||
           current.recordType === 'secret');
        if ((request.persistCloudDeletionIntent &&
             moonlightRecordTypeIsPublicCloudData(current)) ||
            deviceLocalDeletionBoundary) {
          const tombstone: MoonlightRecord | null =
            moonlightLocalDeletionTombstone(current, request.nowMs);
          if (tombstone === null || !rdbInsertSucceeded(
            this.store.insertSync(
              MOONLIGHT_LOCAL_TABLE,
              this.moonlightRecordToBucket(tombstone, 1),
              relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
              !this.recordLocalMutation(
                MOONLIGHT_LOCAL_TABLE, tombstone.id, 'tombstone')) {
            throw new Error('Moonlight local tombstone write failed');
          }
          stagedLocalTombstones.push(tombstone);
          let canonicalBoundary: MoonlightRecord | null =
            moonlightCanonicalAliasTombstone(current, tombstone);
          if (canonicalBoundary !== null) {
            const existingCanonical: MoonlightRecord | null =
              this.findMoonlightLocalRecordRaw(
                lease, canonicalBoundary.id);
            if (existingCanonical !== null &&
                moonlightValidateRecord(existingCanonical).valid) {
              if (existingCanonical.deletedAt === 0) {
                canonicalBoundary = moonlightLocalDeletionTombstone(
                  existingCanonical, request.nowMs);
              } else {
                const decision = resolveMoonlightRecordConflict(
                  existingCanonical, canonicalBoundary);
                canonicalBoundary = decision.record !== null &&
                  decision.record.deletedAt > 0 ? decision.record : null;
              }
            }
            if (canonicalBoundary === null || !rdbInsertSucceeded(
              this.store.insertSync(
                MOONLIGHT_LOCAL_TABLE,
                this.moonlightRecordToBucket(canonicalBoundary, 1),
                relationalStore.ConflictResolution.ON_CONFLICT_REPLACE)) ||
                !this.recordLocalMutation(
                  MOONLIGHT_LOCAL_TABLE, canonicalBoundary.id,
                  'tombstone')) {
              throw new Error(
                'Moonlight canonical alias tombstone write failed');
            }
            stagedLocalTombstones.push(canonicalBoundary);
          }
          continue;
        }
        const row = new relationalStore.RdbPredicates(
          MOONLIGHT_LOCAL_TABLE);
        row.equalTo('id', recordIds[i]);
        row.equalTo('userid', lease.ownerScopeId);
        if (!rdbSingleRowAffected(this.store.deleteSync(row))) {
          throw new Error('Moonlight local deletion preview changed');
        }
        const journal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        journal.equalTo('id', this.localExtensionId(
          MOONLIGHT_LOCAL_TABLE, recordIds[i]));
        this.store.deleteSync(journal);
      }
      for (let i = 0; !cloudDeleteCommand && i < cacheIds.length; i++) {
        const cache = new relationalStore.RdbPredicates(
          MOONLIGHT_APP_CACHE_TABLE);
        cache.equalTo('id', cacheIds[i]);
        cache.equalTo('userid', lease.ownerScopeId);
        if (!rdbSingleRowAffected(this.store.deleteSync(cache))) {
          throw new Error('Moonlight cache deletion preview changed');
        }
      }
      try {
        const runtimeQuarantineIds: string[] = [];
        const runtimeQuarantine = new relationalStore.RdbPredicates(
          MIGRATION_QUARANTINE_TABLE);
        runtimeQuarantine.equalTo('migrationid', 'moonlight-runtime-v1');
        const quarantined: relationalStore.ResultSet =
          this.store.querySync(runtimeQuarantine);
        try {
          const idColumn: number = quarantined.getColumnIndex('id');
          const recordIdColumn: number =
            quarantined.getColumnIndex('recordid');
          const ownerPrefix: string = 'moonlight-runtime-v1:' +
            lease.ownerScopeId + ':';
          while (quarantined.goToNextRow()) {
            const quarantineId: string = quarantined.getString(idColumn);
            const recordId: string = quarantined.getString(recordIdColumn);
            if (!cloudDeleteCommand &&
                quarantineId.indexOf(ownerPrefix) === 0 &&
                (request.clearOwnerRuntimeState ||
                 recordIds.indexOf(recordId) >= 0)) {
              runtimeQuarantineIds.push(quarantineId);
            }
          }
        } finally {
          quarantined.close();
        }
        for (let i = 0; i < runtimeQuarantineIds.length; i++) {
          const quarantine = new relationalStore.RdbPredicates(
            MIGRATION_QUARANTINE_TABLE);
          quarantine.equalTo('id', runtimeQuarantineIds[i]);
          this.store.deleteSync(quarantine);
        }
      } catch (error) {
        // Quarantine is diagnostic-only. A damaged or unavailable diagnostic
        // table must never veto the authoritative user deletion transaction.
        hilog.warn(0x0001, 'CloudSync',
          '[CloudStore] Moonlight quarantine cleanup deferred: ' +
          safeError(error));
      }
      if (!cloudDeleteCommand && request.command === 'forget_host') {
        // D1 P2-4: Remove orphaned Moonlight mesh-link metadata in the same deletion transaction.
        const deletedHostIds: Set<string> = new Set<string>();
        for (let i = 0; i < requestRecords.length; i++) {
          if (requestRecords[i].recordType === 'host' && requestRecords[i].id !== '') {
            deletedHostIds.add(requestRecords[i].id);
          } else if (requestRecords[i].ownerId !== '') {
            deletedHostIds.add(requestRecords[i].ownerId);
          }
        }
        deletedHostIds.forEach((hostId: string): void => {
          const linkPred = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
          linkPred.equalTo('key', MOONLIGHT_HOST_MESH_LINK_PREFIX + hostId);
          this.store?.deleteSync(linkPred);
        });
      }
      if (!cloudDeleteCommand && request.clearOwnerRuntimeState) {
        // D1 P2-4: Clear all Moonlight host mesh-link metadata on delete_local_data.
        const allMeshLinks = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        allMeshLinks.beginsWith('key', MOONLIGHT_HOST_MESH_LINK_PREFIX);
        this.store.deleteSync(allMeshLinks);
        const portableReceipts = new relationalStore.RdbPredicates(LOCAL_METADATA_TABLE);
        portableReceipts.beginsWith('key', localBackupRestoreReceiptPrefix(lease.ownerScopeId));
        this.store.deleteSync(portableReceipts);
        // Owner-wide local deletion is also the recovery path for malformed
        // legacy rows that normal typed loaders deliberately isolate. Delete
        // by owner after the validated targets so hidden/corrupt leftovers
        // cannot silently survive an explicit "clear local data" request.
        const allMoonlightRows = new relationalStore.RdbPredicates(
          MOONLIGHT_LOCAL_TABLE);
        allMoonlightRows.equalTo('userid', lease.ownerScopeId);
        this.store.deleteSync(allMoonlightRows);
        const allMoonlightCache = new relationalStore.RdbPredicates(
          MOONLIGHT_APP_CACHE_TABLE);
        allMoonlightCache.equalTo('userid', lease.ownerScopeId);
        this.store.deleteSync(allMoonlightCache);
        const moonlightJournal = new relationalStore.RdbPredicates(
          LOCAL_MUTATION_JOURNAL_TABLE);
        moonlightJournal.equalTo('tablename', MOONLIGHT_LOCAL_TABLE);
        this.store.deleteSync(moonlightJournal);
        const restoreMarker = new relationalStore.RdbPredicates(
          LOCAL_METADATA_TABLE);
        restoreMarker.equalTo('key', MOONLIGHT_RESTORE_QUARANTINE_KEY);
        this.store.deleteSync(restoreMarker);
        const deletionCheckpoint = new relationalStore.RdbPredicates(
          LOCAL_METADATA_TABLE);
        deletionCheckpoint.equalTo(
          'key', MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY);
        this.store.deleteSync(deletionCheckpoint);
        const invalidDeletionCheckpoint = new relationalStore.RdbPredicates(
          LOCAL_METADATA_TABLE);
        invalidDeletionCheckpoint.equalTo(
          'key', MOONLIGHT_CLOUD_DELETION_CHECKPOINT_KEY + ':invalid');
        this.store.deleteSync(invalidDeletionCheckpoint);
      }
      if (!this.isLeaseCurrent(lease) || (cleanup !== null && !this.storeMoonlightAuxDeletion(lease, cleanup))) {
        throw new Error('Moonlight deletion lease or cleanup receipt failed');
      }
      this.commitTrackedTransaction();
      transactionCommitted = true;
      if (cleanup !== null) { notifyMoonlightHostDeleted(); }
      if (!this.isLeaseCurrent(lease)) {
        return failure('stale_lease', true);
      }
      // From this point the ordinary local-first transaction is durable.
      // Notify and request best-effort convergence before readback so a
      // transient verification failure cannot strand the tombstone or make
      // the user repeat an already committed delete.
      if (stagedLocalTombstones.length > 0) {
        const notificationLease: AccountSessionLease =
          cloneAccountSessionLease(lease);
        setTimeout((): void => {
          if (this.isLeaseCurrent(notificationLease)) {
            this.notifyDataSnapshotChanged();
          }
        }, 0);
        this.scheduleMoonlightDeletionCloudReconciliation(lease);
      }
      if (checkpoint !== null) {
        // A durable checkpoint owns recovery immediately after commit. Schedule
        // it before optional readback so a provider exception cannot strand the
        // deletion until the next app restart.
        this.resumeMoonlightCloudDeletion(lease);
      }
      if (cloudProjection !== null &&
          !this.verifyMoonlightCloudDeletionProjection(
            lease, cloudProjection)) {
        return pendingVerification(checkpoint !== null);
      }
      if (!this.verifyMoonlightPreservedLocalRows(
        lease, preservedLocalRows)) {
        return pendingVerification(checkpoint !== null);
      }
      if (!this.verifyMoonlightPreservedLocalRows(
        lease, stagedLocalTombstones)) {
        return this.isLeaseCurrent(lease) ?
          pendingVerification(checkpoint !== null) :
          failure('stale_lease', true);
      }
      if (checkpoint !== null &&
          !this.verifyMoonlightCloudDeletionCheckpoint(
            checkpoint)) {
        return pendingVerification(true);
      }
      if (checkpoint !== null && checkpoint.phase === 'uploaded') {
        const completed: boolean =
          this.completeMoonlightCloudDeletion(lease);
        return completed ? {
          ok: true,
          code: 'ok',
          localCommitted: true,
          cloudAttempted: false,
          cloudTerminal: true
        } : pendingVerification(true);
      }
      if (stagedLocalTombstones.length === 0) {
        const notificationLease: AccountSessionLease =
          cloneAccountSessionLease(lease);
        setTimeout((): void => {
          if (this.isLeaseCurrent(notificationLease)) {
            this.notifyDataSnapshotChanged();
          }
        }, 0);
      }
      return {
        ok: true,
        code: 'ok',
        localCommitted: true,
        cloudAttempted: checkpoint !== null,
        cloudTerminal: cloudDeleteCommand &&
          request.persistCloudDeletionIntent && checkpoint === null
      };
    } catch (error) {
      if (!transactionCommitted) {
        try { this.rollbackTrackedTransaction(); } catch (_ignored) {}
      }
      hilog.warn(0x0001, 'CloudSync',
        '[CloudStore] Moonlight local deletion failed: ' + safeError(error));
      if (transactionCommitted && this.isLeaseCurrent(lease)) {
        // A readback/provider exception after commit has the same meaning as
        // a negative verification result: the durable local delete stands,
        // and the already scheduled fenced reconciliation owns recovery.
        if (checkpoint !== null) {
          try { this.resumeMoonlightCloudDeletion(lease); } catch (_resumeError) {
            hilog.warn(0x0001, 'CloudSync', 'E_MOONLIGHT_DELETION_RESUME_DEFERRED');
          }
        }
        return pendingVerification(checkpoint !== null);
      }
      return failure(this.isLeaseCurrent(lease) ?
        'write_failed' : 'stale_lease', transactionCommitted);
    }
  }

  /**
   * Best-effort fast path only. Reconcile cloud-first so a remote explicit
   * revival in a higher reset epoch is observed before the local tombstone is
   * promoted. If any runtime gate is closed, the durable localonly tombstones
   * remain available to the normal bootstrap/recovery path.
   */
  private scheduleMoonlightDeletionCloudReconciliation(
    lease: AccountSessionLease
  ): void {
    const capturedLease: AccountSessionLease =
      cloneAccountSessionLease(lease);
    setTimeout((): void => {
      try {
        if (!this.isLeaseCurrent(capturedLease) ||
            !this.isMoonlightCloudAvailable() ||
            this.syncSelection.selectedBusinessTables()
              .indexOf(MOONLIGHT_CLOUD_TABLE) < 0 ||
            this.selectionReenableBlocked(MOONLIGHT_CLOUD_TABLE) ||
            this.moonlightRestoreTransferIsBlocked() ||
            this.moonlightCloudDeletionBlocksPromotion(capturedLease)) {
          return;
        }
        CloudSyncCoordinator.getInstance().requestCloudEventPull()
          .then((result: CloudSyncOperationResult): void => {
            if (this.isLeaseCurrent(capturedLease) && !result.ok) {
              hilog.warn(0x0001, 'CloudSync',
                '[CloudStore] deferred Moonlight deletion reconciliation' +
                ' did not complete failure=' + result.failureKind);
            }
          }, (error: Object): void => {
            hilog.warn(0x0001, 'CloudSync',
              '[CloudStore] deferred Moonlight deletion reconciliation' +
              ' rejected: ' + safeError(error));
          });
      } catch (error) {
        hilog.warn(0x0001, 'CloudSync',
          '[CloudStore] deferred Moonlight deletion reconciliation' +
          ' setup failed: ' + safeError(error));
      }
    }, 0);
  }

  private findMoonlightLocalRecordRaw(
    lease: AccountSessionLease, id: string
  ): MoonlightRecord | null {
    return this.moonlightRepo.findLocalRecordRaw(lease, id);
  }

  private findMoonlightCloudRecordRaw(
    lease: AccountSessionLease, id: string
  ): MoonlightRecord | null {
    if (!this.store || !this.isLeaseCurrent(lease)) { return null; }
    const predicates = new relationalStore.RdbPredicates(
      MOONLIGHT_CLOUD_TABLE);
    predicates.equalTo('id', id);
    predicates.equalTo('userid', lease.ownerScopeId);
    const rows: relationalStore.ResultSet = this.store.querySync(predicates);
    try {
      if (!rows.goToFirstRow()) { return null; }
      const deletedIndex: number = rows.getColumnIndex(
        relationalStore.Field.DELETED_FLAG_FIELD);
      if (deletedIndex >= 0 && rows.getLong(deletedIndex) !== 0) {
        return null;
      }
      const record: MoonlightRecord = this.moonlightRecordFromResult(rows);
      return record.userId === lease.ownerScopeId &&
        moonlightValidateRecord(record).valid ? record : null;
    } finally {
      rows.close();
    }
  }

  private moonlightRecordsEqual(
    left: MoonlightRecord, right: MoonlightRecord
  ): boolean {
    const leftRow: Record<string, string> =
      moonlightRecordToCloudRow(left);
    const rightRow: Record<string, string> =
      moonlightRecordToCloudRow(right);
    for (let i = 0; i < MOONLIGHT_RECORD_COLUMNS.length; i++) {
      const key: string = MOONLIGHT_RECORD_COLUMNS[i];
      if (leftRow[key] !== rightRow[key]) { return false; }
    }
    return true;
  }

  private findMoonlightLocalOnlyFlag(
    lease: AccountSessionLease, id: string
  ): number {
    return this.moonlightRepo.findLocalOnlyFlag(lease, id);
  }

  private moonlightRecordToBucket(
    record: MoonlightRecord, localOnly: number
  ): relationalStore.ValuesBucket {
    const source: Record<string, string> =
      moonlightRecordToCloudRow(record);
    const bucket: relationalStore.ValuesBucket = {};
    for (let i = 0; i < MOONLIGHT_RECORD_COLUMNS.length; i++) {
      const key: string = MOONLIGHT_RECORD_COLUMNS[i];
      bucket[key] = MOONLIGHT_RECORD_INTEGER_COLUMNS.indexOf(key) >= 0 ?
        Number(source[key]) : source[key];
    }
    bucket['localonly'] = localOnly;
    return bucket;
  }

  private moonlightRecordFromResult(
    rows: relationalStore.ResultSet
  ): MoonlightRecord {
    return moonlightRecordFromStoredRow(rows);
  }

  private moonlightAppCacheEntryToBucket(
    entry: MoonlightAppCacheEntry
  ): relationalStore.ValuesBucket {
    return {
      id: entry.id,
      userid: entry.userId,
      hostid: entry.hostId,
      appid: entry.appId,
      title: entry.title,
      iconetag: entry.iconEtag,
      iconhashsha256: entry.iconHashSha256,
      artworklocalpath: entry.artworkLocalPath,
      catalogetag: entry.catalogEtag,
      cataloghashsha256: entry.catalogHashSha256,
      available: entry.available ? 1 : 0,
      sortorder: entry.sortOrder,
      lastcatalogat: entry.lastCatalogAt,
      expiresat: entry.expiresAt,
      lastaccessedat: entry.lastAccessedAt,
      sizebytes: entry.sizeBytes
    };
  }

  private moonlightAppCacheEntryFromResult(
    rows: relationalStore.ResultSet
  ): MoonlightAppCacheEntry {
    const entry = new MoonlightAppCacheEntry();
    for (let i = 0; i < MOONLIGHT_APP_CACHE_COLUMNS.length; i++) {
      const key: string = MOONLIGHT_APP_CACHE_COLUMNS[i];
      const index: number = rows.getColumnIndex(key);
      if (index < 0 || rows.isColumnNull(index)) { continue; }
      if (MOONLIGHT_CACHE_INTEGER_COLUMNS.indexOf(key) >= 0) {
        const value: number = rows.getLong(index);
        if (key === 'available') { entry.available = value !== 0; }
        else if (key === 'sortorder') { entry.sortOrder = value; }
        else if (key === 'lastcatalogat') { entry.lastCatalogAt = value; }
        else if (key === 'expiresat') { entry.expiresAt = value; }
        else if (key === 'lastaccessedat') { entry.lastAccessedAt = value; }
        else if (key === 'sizebytes') { entry.sizeBytes = value; }
      } else {
        const value: string = rows.getString(index);
        if (key === 'id') { entry.id = value; }
        else if (key === 'userid') { entry.userId = value; }
        else if (key === 'hostid') { entry.hostId = value; }
        else if (key === 'appid') { entry.appId = value; }
        else if (key === 'title') { entry.title = value; }
        else if (key === 'iconetag') { entry.iconEtag = value; }
        else if (key === 'iconhashsha256') { entry.iconHashSha256 = value; }
        else if (key === 'artworklocalpath') { entry.artworkLocalPath = value; }
        else if (key === 'catalogetag') { entry.catalogEtag = value; }
        else if (key === 'cataloghashsha256') {
          entry.catalogHashSha256 = value;
        }
      }
    }
    return entry;
  }
}
