#include "test_runner.h"
#include "rdp/rdp_gfx_wire_evidence.h"

#include <cstring>
#include <string>

RDP_TEST_CASE(rdp_gfx_wire_evidence_names_wire_codecs_without_guessing) {
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x0003u), "remotefx") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x000Bu), "avc420") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x000Eu), "avc444") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x000Au), "planar") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x0002u), "unknown") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxWireCodecName(0x0100u), "unknown") == 0);
}

RDP_TEST_CASE(rdp_gfx_caps_avc_rules_follow_capability_version) {
    RDP_ASSERT(!RdpGfxCapsAllowAvc(kRdpGfxCapsVersion8, 0));
    RDP_ASSERT(!RdpGfxCapsAllowAvc(kRdpGfxCapsVersion81, 0));
    RDP_ASSERT(RdpGfxCapsAllowAvc(kRdpGfxCapsVersion81, kRdpGfxCapsFlagAvc420Enabled));
    RDP_ASSERT(RdpGfxCapsAllowAvc(kRdpGfxCapsVersion10, 0));
    RDP_ASSERT(!RdpGfxCapsAllowAvc(kRdpGfxCapsVersion10, kRdpGfxCapsFlagAvcDisabled));
    RDP_ASSERT(!RdpGfxCapsAllowAvc(0x000A0701u, kRdpGfxCapsFlagAvcDisabled | 0x80u));
    RDP_ASSERT(std::strcmp(RdpGfxCapsVersionName(0x000A0701u), "10.7") == 0);
    RDP_ASSERT(std::strcmp(RdpGfxCapsVersionName(0x12345678u), "unknown") == 0);
}

RDP_TEST_CASE(rdp_gfx_wire_evidence_separates_requested_and_observed_codecs) {
    RdpGfxWireEvidence evidence;
    RdpGfxRequestedSettings requested;
    requested.applied = true;
    requested.compiledGfx = true;
    requested.compiledH264 = true;
    requested.supportGraphicsPipeline = true;
    requested.remoteFxCodec = true;
    requested.gfxH264 = false;
    evidence.reset(requested);

    RdpGfxWireEvidenceSnapshot empty = evidence.snapshot();
    RDP_ASSERT(empty.requested.applied);
    RDP_ASSERT(!empty.requested.gfxH264);
    RDP_ASSERT(!empty.capsConfirmed);
    RDP_ASSERT_EQ(empty.surfaceCommands, 0ULL);
    RDP_ASSERT_EQ(empty.dominantCodecId, kRdpGfxCodecSlots);

    evidence.recordCapsAdvertise(6, 0x000A0701u, false);
    evidence.recordCapsConfirm(0x000A0701u, kRdpGfxCapsFlagAvcDisabled);
    evidence.recordSurfaceCommand(0x0003u, 1000);
    evidence.recordSurfaceCommand(0x0003u, 500);
    evidence.recordSurfaceCommand(0x000Au, 200);
    evidence.recordSurfaceCommand(0x7777u, 10);

    const RdpGfxWireEvidenceSnapshot snapshot = evidence.snapshot();
    RDP_ASSERT(snapshot.capsConfirmed);
    RDP_ASSERT(!snapshot.capsConfirmedAvc);
    RDP_ASSERT(!snapshot.capsAdvertisedAvc);
    RDP_ASSERT_EQ(snapshot.capsAdvertisedCount, 6U);
    RDP_ASSERT_EQ(snapshot.surfaceCommands, 4ULL);
    RDP_ASSERT_EQ(snapshot.unknownCodecCommands, 1ULL);
    RDP_ASSERT_EQ(snapshot.surfaceCommandBytes, 1710ULL);
    RDP_ASSERT_EQ(snapshot.avcSurfaceCommands, 0ULL);
    RDP_ASSERT_EQ(snapshot.dominantCodecId, 0x0003U);
    RDP_ASSERT_EQ(snapshot.dominantCodecCommands, 2ULL);
    RDP_ASSERT_EQ(snapshot.codecMask, (1U << 0x3) | (1U << 0xA));
}

RDP_TEST_CASE(rdp_gfx_wire_evidence_counts_avc_and_resets_per_connection) {
    RdpGfxWireEvidence evidence;
    RdpGfxRequestedSettings requested;
    requested.applied = true;
    requested.gfxH264 = true;
    evidence.reset(requested);
    evidence.recordCapsConfirm(kRdpGfxCapsVersion81, kRdpGfxCapsFlagAvc420Enabled);
    evidence.recordSurfaceCommand(0x000Bu, 4096);
    evidence.recordSurfaceCommand(0x000Eu, 4096);
    RdpGfxWireEvidenceSnapshot first = evidence.snapshot();
    RDP_ASSERT(first.capsConfirmedAvc);
    RDP_ASSERT_EQ(first.avcSurfaceCommands, 2ULL);

    evidence.reset(RdpGfxRequestedSettings());
    RdpGfxWireEvidenceSnapshot second = evidence.snapshot();
    RDP_ASSERT(!second.requested.applied);
    RDP_ASSERT(!second.capsConfirmed);
    RDP_ASSERT_EQ(second.surfaceCommands, 0ULL);
    RDP_ASSERT_EQ(second.codecMask, 0U);
    RDP_ASSERT_EQ(second.surfaceCommandBytes, 0ULL);
}

namespace {
const RdpGfxCodecEntry* FindEntry(const RdpGfxWireEvidenceSnapshot& snapshot, const char* name) {
    for (const RdpGfxCodecEntry& entry : snapshot.codecs) {
        if (std::strcmp(entry.name, name) == 0) {
            return &entry;
        }
    }
    return nullptr;
}
}  // namespace

RDP_TEST_CASE(rdp_gfx_wire_evidence_keeps_per_codec_bytes_decode_time_and_failures) {
    RdpGfxWireEvidence evidence;
    evidence.reset(RdpGfxRequestedSettings());
    evidence.recordSurfaceCommand(0x0009u, 4000, 1200, true);
    evidence.recordSurfaceCommand(0x0009u, 6000, 3000, true);
    evidence.recordSurfaceCommand(0x0009u, 100, 50, false);
    evidence.recordSurfaceCommand(0x0008u, 300, 40, true);
    evidence.recordSurfaceCommand(0x0002u, 7, 1, true);
    evidence.recordSurfaceCommand(0x7777u, 9, 2, false);

    const RdpGfxWireEvidenceSnapshot snapshot = evidence.snapshot();
    RDP_ASSERT_EQ(snapshot.surfaceCommands, 6ULL);
    RDP_ASSERT_EQ(snapshot.surfaceCommandBytes, 10416ULL);
    const RdpGfxCodecEntry* progressive = FindEntry(snapshot, "progressive");
    RDP_ASSERT(progressive != nullptr);
    RDP_ASSERT_EQ(progressive->counters.commands, 3ULL);
    RDP_ASSERT_EQ(progressive->counters.bytes, 10100ULL);
    RDP_ASSERT_EQ(progressive->counters.decodeUs, 4250ULL);
    RDP_ASSERT_EQ(progressive->counters.decodeMaxUs, 3000ULL);
    RDP_ASSERT_EQ(progressive->counters.failures, 1ULL);
    const RdpGfxCodecEntry* clear = FindEntry(snapshot, "clearcodec");
    RDP_ASSERT(clear != nullptr);
    RDP_ASSERT_EQ(clear->counters.failures, 0ULL);
    // An unnamed id below the table and an id beyond it share one row.
    const RdpGfxCodecEntry* unknown = FindEntry(snapshot, "unknown");
    RDP_ASSERT(unknown != nullptr);
    RDP_ASSERT_EQ(unknown->counters.commands, 2ULL);
    RDP_ASSERT_EQ(unknown->counters.bytes, 16ULL);
    RDP_ASSERT_EQ(unknown->counters.failures, 1ULL);
    size_t unknownRows = 0;
    for (const RdpGfxCodecEntry& entry : snapshot.codecs) {
        unknownRows += std::strcmp(entry.name, "unknown") == 0 ? 1 : 0;
    }
    RDP_ASSERT_EQ(unknownRows, static_cast<size_t>(1));
    RDP_ASSERT_EQ(snapshot.decodeFailures, 2ULL);
    RDP_ASSERT_EQ(snapshot.decodeUs, 4293ULL);
    RDP_ASSERT_EQ(snapshot.decodeMaxUs, 3000ULL);
    RDP_ASSERT(std::strcmp(RdpGfxDominantWireCodecName(snapshot), "progressive") == 0);
}

RDP_TEST_CASE(rdp_gfx_wire_evidence_counts_progressive_v2_instead_of_hiding_it) {
    RdpGfxWireEvidence evidence;
    evidence.reset(RdpGfxRequestedSettings());
    RDP_ASSERT_EQ(evidence.snapshot().progressiveV2Commands, 0ULL);
    evidence.recordSurfaceCommand(0x000Du, 2048, 5, true);
    evidence.recordSurfaceCommand(0x000Du, 1024, 5, true);
    evidence.recordSurfaceCommand(0x0008u, 10, 5, true);
    const RdpGfxWireEvidenceSnapshot snapshot = evidence.snapshot();
    RDP_ASSERT_EQ(snapshot.progressiveV2Commands, 2ULL);
    RDP_ASSERT(FindEntry(snapshot, "progressive_v2") != nullptr);
    RDP_ASSERT(std::strcmp(RdpGfxDominantWireCodecName(snapshot), "progressive_v2") == 0);
    RDP_ASSERT_EQ(snapshot.codecMask, (1U << 0xD) | (1U << 0x8));
}

RDP_TEST_CASE(rdp_surface_bits_classifies_only_decoder_handled_remotefx_ids) {
    RDP_ASSERT(RdpSurfaceBitsIsClassicRemoteFx(0x03u));
    RDP_ASSERT(RdpSurfaceBitsIsClassicRemoteFx(0x04u));
    RDP_ASSERT(!RdpSurfaceBitsIsClassicRemoteFx(0x00u));
    RDP_ASSERT(!RdpSurfaceBitsIsClassicRemoteFx(0x01u));
    RDP_ASSERT(!RdpSurfaceBitsIsClassicRemoteFx(0x02u));
    RDP_ASSERT(!RdpSurfaceBitsIsClassicRemoteFx(0x0003u + 0x100u));
}

RDP_TEST_CASE(rdp_gfx_wire_evidence_records_classic_remotefx_from_surface_bits) {
    RdpGfxWireEvidence evidence;
    evidence.reset(RdpGfxRequestedSettings());
    const RdpGfxWireEvidenceSnapshot empty = evidence.snapshot();
    RDP_ASSERT(std::strcmp(RdpGfxDominantWireCodecName(empty), "none") == 0);
    RDP_ASSERT_EQ(empty.classicRemoteFx.commands, 0ULL);

    evidence.recordSurfaceBits(true, 5000, 800, true);
    evidence.recordSurfaceBits(true, 7000, 1600, false);
    evidence.recordSurfaceBits(false, 3000, 10, true);
    const RdpGfxWireEvidenceSnapshot snapshot = evidence.snapshot();
    // Classic RemoteFX is not an RDPGFX surface command.
    RDP_ASSERT_EQ(snapshot.surfaceCommands, 0ULL);
    RDP_ASSERT_EQ(snapshot.surfaceCommandBytes, 0ULL);
    RDP_ASSERT_EQ(snapshot.classicRemoteFx.commands, 2ULL);
    RDP_ASSERT_EQ(snapshot.classicRemoteFx.bytes, 12000ULL);
    RDP_ASSERT_EQ(snapshot.classicRemoteFx.decodeUs, 2400ULL);
    RDP_ASSERT_EQ(snapshot.classicRemoteFx.decodeMaxUs, 1600ULL);
    RDP_ASSERT_EQ(snapshot.classicRemoteFx.failures, 1ULL);
    RDP_ASSERT_EQ(snapshot.surfaceBitsOtherCommands, 1ULL);
    RDP_ASSERT_EQ(snapshot.codecMask, kRdpWireMaskClassicRemoteFx);
    RDP_ASSERT_EQ(snapshot.decodeFailures, 1ULL);
    RDP_ASSERT(std::strcmp(RdpGfxDominantWireCodecName(snapshot), "classic_remotefx") == 0);
    const RdpGfxCodecEntry* classic = FindEntry(snapshot, "classic_remotefx");
    RDP_ASSERT(classic != nullptr);
    RDP_ASSERT_EQ(classic->counters.bytes, 12000ULL);

    // GFX wins ties, and a session with real GFX frames keeps its GFX label.
    evidence.recordSurfaceCommand(0x0009u, 100, 1, true);
    evidence.recordSurfaceCommand(0x0009u, 100, 1, true);
    RDP_ASSERT(std::strcmp(RdpGfxDominantWireCodecName(evidence.snapshot()), "progressive") == 0);

    evidence.reset(RdpGfxRequestedSettings());
    const RdpGfxWireEvidenceSnapshot cleared = evidence.snapshot();
    RDP_ASSERT_EQ(cleared.classicRemoteFx.commands, 0ULL);
    RDP_ASSERT_EQ(cleared.surfaceBitsOtherCommands, 0ULL);
    RDP_ASSERT(cleared.codecs.empty());
    RDP_ASSERT_EQ(cleared.decodeUs, 0ULL);
}

RDP_TEST_CASE(rdp_scoped_gfx_fallback_does_not_cross_hosts) {
    RdpScopedGfxFallback fallback;
    const std::string hostA = RdpGfxFallbackScopeKey("Host-A.example", 3389);
    const std::string hostB = RdpGfxFallbackScopeKey("host-b.example", 3389);
    RDP_ASSERT(hostA != hostB);
    RDP_ASSERT(RdpGfxFallbackScopeKey("HOST-A.EXAMPLE", 3389) == hostA);
    RDP_ASSERT(RdpGfxFallbackScopeKey("host-a.example", 3390) != hostA);
    RDP_ASSERT(RdpGfxFallbackScopeKey(nullptr, 3389).empty());

    fallback.mark(hostA, "gfx-init");
    RDP_ASSERT(fallback.pending(hostA));
    RDP_ASSERT(!fallback.pending(hostB));
    RDP_ASSERT(!fallback.consume(hostB));

    std::string reason;
    RDP_ASSERT(fallback.consume(hostA, &reason));
    RDP_ASSERT(reason == "gfx-init");
    RDP_ASSERT(!fallback.consume(hostA));
    fallback.mark(std::string(), "ignored");
    RDP_ASSERT_EQ(fallback.size(), static_cast<size_t>(0));
}

RDP_TEST_CASE(rdp_scoped_gfx_fallback_is_bounded_and_keeps_latest_reason) {
    RdpScopedGfxFallback fallback;
    for (int index = 0; index < 40; ++index) {
        fallback.mark("scope-" + std::to_string(index), "resize-failed");
    }
    RDP_ASSERT_EQ(fallback.size(), RdpScopedGfxFallback::kMaxScopes);
    RDP_ASSERT(!fallback.pending("scope-0"));
    RDP_ASSERT(fallback.pending("scope-39"));

    fallback.mark("scope-39", "gfx-conflict");
    RDP_ASSERT_EQ(fallback.size(), RdpScopedGfxFallback::kMaxScopes);
    std::string reason;
    RDP_ASSERT(fallback.consume("scope-39", &reason));
    RDP_ASSERT(reason == "gfx-conflict");
}
