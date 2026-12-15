#include "rdp/rdp_gfx_wire_evidence.h"

#include <algorithm>
#include <cctype>
#include <cstring>

const char* RdpGfxWireCodecName(uint32_t codecId) {
    switch (static_cast<RdpGfxWireCodecId>(codecId)) {
        case RdpGfxWireCodecId::Uncompressed: return "uncompressed";
        case RdpGfxWireCodecId::Av1: return "av1";
        case RdpGfxWireCodecId::CaVideo: return "remotefx";
        case RdpGfxWireCodecId::ClearCodec: return "clearcodec";
        case RdpGfxWireCodecId::CaProgressive: return "progressive";
        case RdpGfxWireCodecId::Planar: return "planar";
        case RdpGfxWireCodecId::Avc420: return "avc420";
        case RdpGfxWireCodecId::Alpha: return "alpha";
        case RdpGfxWireCodecId::CaProgressiveV2: return "progressive_v2";
        case RdpGfxWireCodecId::Avc444: return "avc444";
        case RdpGfxWireCodecId::Avc444v2: return "avc444v2";
        default: return "unknown";
    }
}

bool RdpSurfaceBitsIsClassicRemoteFx(uint32_t codecId) {
    return codecId == kRdpSurfaceBitsCodecRemoteFx || codecId == kRdpSurfaceBitsCodecImageRemoteFx;
}

bool RdpGfxCapsAllowAvc(uint32_t version, uint32_t flags) {
    if (version == kRdpGfxCapsVersion8) {
        return false;
    }
    if (version == kRdpGfxCapsVersion81) {
        return (flags & kRdpGfxCapsFlagAvc420Enabled) != 0;
    }
    if (version >= kRdpGfxCapsVersion10 || version == kRdpGfxCapsVersionFreeRdp1) {
        return (flags & kRdpGfxCapsFlagAvcDisabled) == 0;
    }
    return false;
}

const char* RdpGfxCapsVersionName(uint32_t version) {
    switch (version) {
        case 0x00080004u: return "8.0";
        case 0x00080105u: return "8.1";
        case 0x000A0002u: return "10.0";
        case 0x000A0100u: return "10.1";
        case 0x000A0200u: return "10.2";
        case 0x000A0301u: return "10.3";
        case 0x000A0400u: return "10.4";
        case 0x000A0502u: return "10.5";
        case 0x000A0600u: return "10.6";
        case 0x000A0601u: return "10.6-err";
        case 0x000A0701u: return "10.7";
        case 0x000B0101u: return "11.1";
        case 0x000B0200u: return "11.2";
        case 0x000B0300u: return "11.3";
        case kRdpGfxCapsVersionFreeRdp1: return "freerdp-1";
        default: return "unknown";
    }
}

void RdpGfxWireEvidence::AtomicCounters::clear() {
    commands.store(0, std::memory_order_relaxed);
    bytes.store(0, std::memory_order_relaxed);
    decodeUs.store(0, std::memory_order_relaxed);
    decodeMaxUs.store(0, std::memory_order_relaxed);
    failures.store(0, std::memory_order_relaxed);
}

void RdpGfxWireEvidence::AtomicCounters::add(uint32_t payloadBytes, uint64_t elapsedUs, bool ok) {
    commands.fetch_add(1, std::memory_order_relaxed);
    bytes.fetch_add(payloadBytes, std::memory_order_relaxed);
    decodeUs.fetch_add(elapsedUs, std::memory_order_relaxed);
    uint64_t seen = decodeMaxUs.load(std::memory_order_relaxed);
    while (elapsedUs > seen &&
           !decodeMaxUs.compare_exchange_weak(seen, elapsedUs, std::memory_order_relaxed)) {
    }
    if (!ok) {
        failures.fetch_add(1, std::memory_order_relaxed);
    }
}

RdpGfxCodecCounters RdpGfxWireEvidence::AtomicCounters::load() const {
    RdpGfxCodecCounters result;
    result.commands = commands.load(std::memory_order_relaxed);
    result.bytes = bytes.load(std::memory_order_relaxed);
    result.decodeUs = decodeUs.load(std::memory_order_relaxed);
    result.decodeMaxUs = decodeMaxUs.load(std::memory_order_relaxed);
    result.failures = failures.load(std::memory_order_relaxed);
    return result;
}

RdpGfxWireEvidence::RdpGfxWireEvidence() = default;

void RdpGfxWireEvidence::reset(const RdpGfxRequestedSettings& requested) {
    {
        std::lock_guard<std::mutex> lock(settingsMutex_);
        requested_ = requested;
    }
    capsAdvertisedCount_.store(0, std::memory_order_relaxed);
    capsAdvertisedMaxVersion_.store(0, std::memory_order_relaxed);
    capsAdvertisedAvc_.store(false, std::memory_order_relaxed);
    capsConfirmedVersion_.store(0, std::memory_order_relaxed);
    capsConfirmedFlags_.store(0, std::memory_order_relaxed);
    surfaceCommandBytes_.store(0, std::memory_order_relaxed);
    surfaceBitsOtherCommands_.store(0, std::memory_order_relaxed);
    unknown_.clear();
    classic_.clear();
    for (auto& slot : codecs_) {
        slot.clear();
    }
    capsConfirmed_.store(false, std::memory_order_release);
}

void RdpGfxWireEvidence::recordCapsAdvertise(uint32_t count, uint32_t maxVersion, bool anyAvc) {
    capsAdvertisedCount_.store(count, std::memory_order_relaxed);
    capsAdvertisedMaxVersion_.store(maxVersion, std::memory_order_relaxed);
    capsAdvertisedAvc_.store(anyAvc, std::memory_order_release);
}

void RdpGfxWireEvidence::recordCapsConfirm(uint32_t version, uint32_t flags) {
    capsConfirmedVersion_.store(version, std::memory_order_relaxed);
    capsConfirmedFlags_.store(flags, std::memory_order_relaxed);
    capsConfirmed_.store(true, std::memory_order_release);
}

void RdpGfxWireEvidence::recordSurfaceCommand(uint32_t codecId, uint32_t payloadBytes,
                                              uint64_t decodeUs, bool ok) {
    surfaceCommandBytes_.fetch_add(payloadBytes, std::memory_order_relaxed);
    if (codecId < kRdpGfxCodecSlots) {
        codecs_[codecId].add(payloadBytes, decodeUs, ok);
    } else {
        unknown_.add(payloadBytes, decodeUs, ok);
    }
}

void RdpGfxWireEvidence::recordSurfaceBits(bool remoteFx, uint32_t payloadBytes,
                                           uint64_t decodeUs, bool ok) {
    if (remoteFx) {
        classic_.add(payloadBytes, decodeUs, ok);
    } else {
        surfaceBitsOtherCommands_.fetch_add(1, std::memory_order_relaxed);
    }
}

RdpGfxWireEvidenceSnapshot RdpGfxWireEvidence::snapshot() const {
    RdpGfxWireEvidenceSnapshot result;
    {
        std::lock_guard<std::mutex> lock(settingsMutex_);
        result.requested = requested_;
    }
    result.capsConfirmed = capsConfirmed_.load(std::memory_order_acquire);
    result.capsConfirmedVersion = capsConfirmedVersion_.load(std::memory_order_relaxed);
    result.capsConfirmedFlags = capsConfirmedFlags_.load(std::memory_order_relaxed);
    result.capsConfirmedAvc = result.capsConfirmed &&
        RdpGfxCapsAllowAvc(result.capsConfirmedVersion, result.capsConfirmedFlags);
    result.capsAdvertisedAvc = capsAdvertisedAvc_.load(std::memory_order_acquire);
    result.capsAdvertisedCount = capsAdvertisedCount_.load(std::memory_order_relaxed);
    result.capsAdvertisedMaxVersion = capsAdvertisedMaxVersion_.load(std::memory_order_relaxed);
    result.surfaceCommandBytes = surfaceCommandBytes_.load(std::memory_order_relaxed);
    result.surfaceBitsOtherCommands = surfaceBitsOtherCommands_.load(std::memory_order_relaxed);

    auto accumulate = [&result](const RdpGfxCodecCounters& counters) {
        result.decodeUs += counters.decodeUs;
        result.decodeFailures += counters.failures;
        if (counters.decodeMaxUs > result.decodeMaxUs) {
            result.decodeMaxUs = counters.decodeMaxUs;
        }
    };
    // Ids without a catalog name and ids beyond the table share one "unknown"
    // row, so exported names never repeat.
    RdpGfxCodecEntry unknownEntry;
    unknownEntry.counters = unknown_.load();
    result.unknownCodecCommands = unknownEntry.counters.commands;
    result.surfaceCommands = unknownEntry.counters.commands;
    accumulate(unknownEntry.counters);
    for (uint32_t codec = 0; codec < kRdpGfxCodecSlots; ++codec) {
        const RdpGfxCodecCounters counters = codecs_[codec].load();
        if (counters.commands == 0) {
            continue;
        }
        result.surfaceCommands += counters.commands;
        result.codecMask |= (1u << codec);
        accumulate(counters);
        if (codec == static_cast<uint32_t>(RdpGfxWireCodecId::Avc420) ||
            codec == static_cast<uint32_t>(RdpGfxWireCodecId::Avc444) ||
            codec == static_cast<uint32_t>(RdpGfxWireCodecId::Avc444v2)) {
            result.avcSurfaceCommands += counters.commands;
        }
        if (codec == static_cast<uint32_t>(RdpGfxWireCodecId::CaProgressiveV2)) {
            result.progressiveV2Commands = counters.commands;
        }
        if (counters.commands > result.dominantCodecCommands) {
            result.dominantCodecCommands = counters.commands;
            result.dominantCodecId = codec;
        }
        const char* name = RdpGfxWireCodecName(codec);
        if (std::strcmp(name, "unknown") == 0) {
            unknownEntry.counters.commands += counters.commands;
            unknownEntry.counters.bytes += counters.bytes;
            unknownEntry.counters.decodeUs += counters.decodeUs;
            unknownEntry.counters.failures += counters.failures;
            if (counters.decodeMaxUs > unknownEntry.counters.decodeMaxUs) {
                unknownEntry.counters.decodeMaxUs = counters.decodeMaxUs;
            }
            continue;
        }
        RdpGfxCodecEntry entry;
        entry.name = name;
        entry.counters = counters;
        result.codecs.push_back(entry);
    }
    if (unknownEntry.counters.commands > 0) {
        result.codecs.push_back(unknownEntry);
    }

    result.classicRemoteFx = classic_.load();
    if (result.classicRemoteFx.commands > 0) {
        result.codecMask |= kRdpWireMaskClassicRemoteFx;
        accumulate(result.classicRemoteFx);
        RdpGfxCodecEntry entry;
        entry.name = kRdpClassicRemoteFxName;
        entry.counters = result.classicRemoteFx;
        result.codecs.push_back(entry);
    }
    return result;
}

const char* RdpGfxDominantWireCodecName(const RdpGfxWireEvidenceSnapshot& snapshot) {
    if (snapshot.classicRemoteFx.commands > snapshot.dominantCodecCommands) {
        return kRdpClassicRemoteFxName;
    }
    return snapshot.dominantCodecId < kRdpGfxCodecSlots ?
        RdpGfxWireCodecName(snapshot.dominantCodecId) : "none";
}

void RdpScopedGfxFallback::mark(const std::string& scope, const char* reason) {
    if (scope.empty()) {
        return;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    entries_.erase(std::remove_if(entries_.begin(), entries_.end(),
        [&scope](const Entry& entry) { return entry.scope == scope; }), entries_.end());
    entries_.push_back({scope, reason != nullptr ? reason : "unknown"});
    while (entries_.size() > kMaxScopes) {
        entries_.pop_front();
    }
}

bool RdpScopedGfxFallback::consume(const std::string& scope, std::string* reason) {
    std::lock_guard<std::mutex> lock(mutex_);
    for (auto it = entries_.begin(); it != entries_.end(); ++it) {
        if (it->scope == scope) {
            if (reason != nullptr) {
                *reason = it->reason;
            }
            entries_.erase(it);
            return true;
        }
    }
    return false;
}

bool RdpScopedGfxFallback::pending(const std::string& scope) const {
    std::lock_guard<std::mutex> lock(mutex_);
    for (const Entry& entry : entries_) {
        if (entry.scope == scope) {
            return true;
        }
    }
    return false;
}

size_t RdpScopedGfxFallback::size() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return entries_.size();
}

std::string RdpGfxFallbackScopeKey(const char* hostname, uint32_t port) {
    std::string key = hostname != nullptr ? hostname : "";
    std::transform(key.begin(), key.end(), key.begin(),
        [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
    if (key.empty()) {
        return std::string();
    }
    return key + "#" + std::to_string(port);
}
