#include "rdp_file_clipboard_bridge.h"

#ifdef USE_REAL_FREERDP

#include <freerdp/settings_types.h>
#include <freerdp/utils/cliprdr_utils.h>
#include <algorithm>
#include <limits>
#include <new>
#include <utility>

namespace {

constexpr char kMimeUriList[] = "text/uri-list";
constexpr char kFileGroupDescriptorW[] = "FileGroupDescriptorW";
// The native UI interface exposes requestedBytes as a signed 64-bit number.
constexpr uint64_t kMaxProgressBytes = std::numeric_limits<int64_t>::max();
static_assert(std::atomic<uint64_t>::is_always_lock_free &&
              std::atomic<int64_t>::is_always_lock_free &&
              std::atomic<uint32_t>::is_always_lock_free);

int64_t steadyMilliseconds(std::chrono::steady_clock::time_point time) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(time.time_since_epoch()).count();
}

template <auto Callback, typename Message>
UINT sendViaCarrier(CliprdrClientContext* helper, const Message* message) {
    auto* channel = static_cast<CliprdrClientContext*>(helper->handle);
    const auto send = channel ? channel->*Callback : nullptr;
    return send ? send(channel, message) : ERROR_INVALID_PARAMETER;
}

} // namespace

RdpFileClipboardBridge::RdpFileClipboardBridge(void* owner) {
    clipboard_ = ClipboardCreate();
    fileContext_ = cliprdr_file_context_new(owner);
    if (!clipboard_ || !fileContext_ || !initializeClipboardFormats()) {
        if (fileContext_) {
            cliprdr_file_context_free(fileContext_);
            fileContext_ = nullptr;
        }
        if (clipboard_) {
            ClipboardDestroy(clipboard_);
            clipboard_ = nullptr;
        }
    }
}

RdpFileClipboardBridge::~RdpFileClipboardBridge() {
    detach();
    if (fileContext_) {
        cliprdr_file_context_free(fileContext_);
    }
    if (clipboard_) {
        ClipboardDestroy(clipboard_);
    }
}

bool RdpFileClipboardBridge::initializeClipboardFormats() {
    uriListFormatId_ = ClipboardRegisterFormat(clipboard_, kMimeUriList);
    fileDescriptorFormatId_ = ClipboardRegisterFormat(clipboard_, kFileGroupDescriptorW);
    return uriListFormatId_ != 0 && fileDescriptorFormatId_ != 0 &&
           cliprdr_file_context_set_locally_available(fileContext_, TRUE) == TRUE;
}

bool RdpFileClipboardBridge::initializeHelpersLocked() {
    if (!uninitializeHelpersLocked()) return false;

    // FreeRDP init installs its callbacks even if it returns FALSE. Use a
    // private context so reinit never publishes helpers over the live channel's
    // owner-lease wrappers. Admitted helper responses still use the real channel.
    helperChannel_.handle = channel_;
    helperChannel_.rdpcontext = channel_->rdpcontext;
    helperChannel_.ClientFileContentsResponse =
        sendViaCarrier<&CliprdrClientContext::ClientFileContentsResponse, CLIPRDR_FILE_CONTENTS_RESPONSE>;
    helperChannel_.ClientFileContentsRequest =
        sendViaCarrier<&CliprdrClientContext::ClientFileContentsRequest, CLIPRDR_FILE_CONTENTS_REQUEST>;
    helperChannel_.ClientLockClipboardData =
        sendViaCarrier<&CliprdrClientContext::ClientLockClipboardData, CLIPRDR_LOCK_CLIPBOARD_DATA>;
    helperChannel_.ClientUnlockClipboardData =
        sendViaCarrier<&CliprdrClientContext::ClientUnlockClipboardData, CLIPRDR_UNLOCK_CLIPBOARD_DATA>;

    helperNeedsUninit_ = true;
    helpersReady_ = cliprdr_file_context_init(fileContext_, &helperChannel_) == TRUE &&
        helperChannel_.ServerFileContentsRequest != nullptr;
    if (!helpersReady_) uninitializeHelpersLocked();
    return helpersReady_;
}

bool RdpFileClipboardBridge::uninitializeHelpersLocked() {
    helpersReady_ = false;
    if (helperNeedsUninit_ && cliprdr_file_context_uninit(fileContext_, &helperChannel_) != TRUE) {
        return false;
    }
    helperNeedsUninit_ = false;
    helperChannel_ = {};
    return true;
}

bool RdpFileClipboardBridge::attach(CliprdrClientContext* channel) {
    if (!channel || !available()) {
        return false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    if (channel_ == channel) {
        return true;
    }
    detachLocked(true);
    channel_ = channel;
    if (!initializeHelpersLocked()) {
        detachLocked(true);
        return false;
    }
    enabled_ = true;
    cliprdr_file_context_remote_set_flags(fileContext_, 0);
    return true;
}

void RdpFileClipboardBridge::detachLocked(bool carrierLive) {
    if (!carrierLive) {
        helperChannel_.handle = nullptr;
        helperChannel_.rdpcontext = nullptr;
    }
    clearLocalFilesLocked();
    uninitializeHelpersLocked();
    helperChannel_.handle = nullptr;
    helperChannel_.rdpcontext = nullptr;
    channel_ = nullptr;
}

void RdpFileClipboardBridge::detach() {
    std::lock_guard<std::mutex> lock(mutex_);
    detachLocked(true);
}

void RdpFileClipboardBridge::abandonChannel() {
    std::lock_guard<std::mutex> lock(mutex_);
    detachLocked(false);
}

bool RdpFileClipboardBridge::available() const {
    return clipboard_ && fileContext_ && uriListFormatId_ != 0 &&
           fileDescriptorFormatId_ != 0;
}

bool RdpFileClipboardBridge::attached() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return channel_ != nullptr;
}

RdpFileClipboardOfferResult RdpFileClipboardBridge::publishLocalFiles(
    const std::vector<std::string>& paths, bool* formatListAttempted) {
    if (formatListAttempted) *formatListAttempted = false;
    std::lock_guard<std::mutex> lock(mutex_);
    if (!enabled_ || !channel_ || !helpersReady_) return RdpFileClipboardOfferResult::InvalidPath;
    const auto result = offer_.replace(paths);
    if (result != RdpFileClipboardOfferResult::Ready) {
        return result;
    }
    const auto snapshot = offer_.snapshot();
    // WinPR descriptor synthesis and the FreeRDP file helper both decode
    // their input. Use the same encoded list to keep their file indices aligned.
    ClipboardEmpty(clipboard_);
    if (ClipboardSetData(clipboard_, uriListFormatId_, snapshot.uriList.data(),
                         static_cast<UINT32>(snapshot.uriList.size())) != TRUE ||
        cliprdr_file_context_update_client_data(fileContext_, snapshot.uriList.data(),
                                                snapshot.uriList.size()) != TRUE) {
        clearLocalFilesLocked();
        return RdpFileClipboardOfferResult::InvalidPath;
    }
    if (formatListAttempted) *formatListAttempted = true;
    if (sendCurrentFormatListLocked(false) != CHANNEL_RC_OK) {
        clearLocalFilesLocked();
        return RdpFileClipboardOfferResult::InvalidPath;
    }
    resetReadProgressLocked(snapshot.generation);
    return RdpFileClipboardOfferResult::Ready;
}

void RdpFileClipboardBridge::resetReadProgressLocked(uint64_t generation) {
    readGeneration_ = generation;
    offeredDescriptors_.reset();
    requestedEndByIndex_.clear();
    readBytes_ = 0;
    readRequests_ = 0;
    lastReadRequest_ = {};
    publishReadProgressLocked();
}

void RdpFileClipboardBridge::publishReadProgressLocked() {
    // Writers are already serialized. Publish into the inactive slot so a
    // suspended writer never blocks the UI. SC loads/stores let readers detect
    // slot reuse by checking the full version before and after the fields.
    const auto next = publishedReadVersion_.load() + 1;
    auto& slot = readProgressSlots_[next % readProgressSlots_.size()];
    slot.generation.store(readGeneration_);
    slot.bytes.store(readBytes_);
    slot.requests.store(readRequests_);
    slot.lastRequestMs.store(steadyMilliseconds(lastReadRequest_));
    publishedReadVersion_.store(next);
}

RdpFileOfferReadProgress RdpFileClipboardBridge::readProgress() const {
    for (;;) {
        const auto version = publishedReadVersion_.load();
        const auto& slot = readProgressSlots_[version % readProgressSlots_.size()];
        RdpFileOfferReadProgress progress;
        progress.generation = slot.generation.load();
        progress.requestedBytes = slot.bytes.load();
        progress.requests = slot.requests.load();
        const auto lastRequestMs = slot.lastRequestMs.load();
        if (publishedReadVersion_.load() != version) continue;
        if (progress.requests != 0) {
            progress.lastRequestAgoMs = steadyMilliseconds(std::chrono::steady_clock::now()) - lastRequestMs;
        }
        return progress;
    }
}

void RdpFileClipboardBridge::recordReadRequestLocked(const CLIPRDR_FILE_CONTENTS_REQUEST& request) {
    // This client advertises an unpinned file list. A request with an explicit
    // pin may address an older list and cannot be attributed to this offer.
    if (request.haveClipDataId || request.listIndex >= requestedEndByIndex_.size() ||
        (request.dwFlags != FILECONTENTS_SIZE && request.dwFlags != FILECONTENTS_RANGE)) {
        return;
    }
    const auto& descriptor = offeredDescriptors_.get()[request.listIndex];
    if ((descriptor.dwFlags & FD_ATTRIBUTES) != 0 &&
        (descriptor.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        return;
    }
    if (readRequests_ < std::numeric_limits<uint32_t>::max()) ++readRequests_;
    lastReadRequest_ = std::chrono::steady_clock::now();
    if (request.dwFlags == FILECONTENTS_RANGE && (descriptor.dwFlags & FD_FILESIZE) != 0) {
        const uint64_t size = (static_cast<uint64_t>(descriptor.nFileSizeHigh) << 32) |
            descriptor.nFileSizeLow;
        const uint64_t offset = (static_cast<uint64_t>(request.nPositionHigh) << 32) |
            request.nPositionLow;
        if (offset < size && request.cbRequested != 0) {
            const uint64_t end = offset + std::min<uint64_t>(request.cbRequested, size - offset);
            auto& furthest = requestedEndByIndex_[request.listIndex];
            if (end > furthest) {
                readBytes_ += std::min(end - furthest, kMaxProgressBytes - readBytes_);
                furthest = end;
            }
        }
    }
    publishReadProgressLocked();
}

bool RdpFileClipboardBridge::readActiveLocked(std::chrono::milliseconds window) const {
    return readRequests_ > 0 && std::chrono::steady_clock::now() - lastReadRequest_ < window;
}

void RdpFileClipboardBridge::releaseLocalFiles(std::chrono::milliseconds activeWindow) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (readActiveLocked(activeWindow)) {
        offer_.clear();
        if (clipboard_) ClipboardEmpty(clipboard_);
    } else {
        clearLocalFilesLocked();
    }
}

void RdpFileClipboardBridge::clearLocalFilesLocked() {
    offer_.clear();
    if (helpersReady_) cliprdr_file_context_clear(fileContext_);
    if (clipboard_) ClipboardEmpty(clipboard_);
    resetReadProgressLocked(0);
}

void RdpFileClipboardBridge::clearLocalFiles() {
    std::lock_guard<std::mutex> lock(mutex_);
    clearLocalFilesLocked();
}

// This mutex is the admission/drain barrier for every helper callback. Disable
// waits for admitted synchronous I/O to finish, then destroys even locked streams.
// Keeping only cliprdr_file_context_clear() would retain locked source handles.
void RdpFileClipboardBridge::setEnabled(bool enabled) {
    std::lock_guard<std::mutex> lock(mutex_);
    enabled_ = enabled;
    if (enabled) {
        if (channel_ && !helpersReady_) initializeHelpersLocked();
        return;
    }
    clearLocalFilesLocked();
    if (channel_) initializeHelpersLocked();
}

UINT RdpFileClipboardBridge::handleFileContentsRequest(
    CliprdrClientContext* context, const CLIPRDR_FILE_CONTENTS_REQUEST* request) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!context || context != channel_ || !request) return ERROR_INVALID_PARAMETER;
    if (!enabled_ || !helpersReady_) {
        if (!context->ClientFileContentsResponse) return ERROR_INVALID_PARAMETER;
        CLIPRDR_FILE_CONTENTS_RESPONSE response {};
        response.common.msgType = CB_FILECONTENTS_RESPONSE;
        response.common.msgFlags = CB_RESPONSE_FAIL;
        response.streamId = request->streamId;
        return context->ClientFileContentsResponse(context, &response);
    }
    recordReadRequestLocked(*request);
    return helperChannel_.ServerFileContentsRequest(&helperChannel_, request);
}

UINT RdpFileClipboardBridge::handleLock(
    CliprdrClientContext* context, const CLIPRDR_LOCK_CLIPBOARD_DATA* request) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!context || context != channel_ || !request) return ERROR_INVALID_PARAMETER;
    return enabled_ && helpersReady_ && helperChannel_.ServerLockClipboardData ?
        helperChannel_.ServerLockClipboardData(&helperChannel_, request) : CHANNEL_RC_OK;
}

UINT RdpFileClipboardBridge::handleUnlock(
    CliprdrClientContext* context, const CLIPRDR_UNLOCK_CLIPBOARD_DATA* request) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!context || context != channel_ || !request) return ERROR_INVALID_PARAMETER;
    return enabled_ && helpersReady_ && helperChannel_.ServerUnlockClipboardData ?
        helperChannel_.ServerUnlockClipboardData(&helperChannel_, request) : CHANNEL_RC_OK;
}

UINT RdpFileClipboardBridge::handleFileContentsResponse(
    CliprdrClientContext* context, const CLIPRDR_FILE_CONTENTS_RESPONSE* response) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!context || context != channel_ || !response) return ERROR_INVALID_PARAMETER;
    return enabled_ && helpersReady_ && helperChannel_.ServerFileContentsResponse ?
        helperChannel_.ServerFileContentsResponse(&helperChannel_, response) : CHANNEL_RC_OK;
}

UINT RdpFileClipboardBridge::updateServerCapabilities(
    const CLIPRDR_CAPABILITIES* capabilities) {
    if (!capabilities || !capabilities->capabilitySets || !available()) {
        return ERROR_INVALID_PARAMETER;
    }
    UINT32 flags = 0;
    const BYTE* cursor = reinterpret_cast<const BYTE*>(capabilities->capabilitySets);
    for (UINT32 index = 0; index < capabilities->cCapabilitiesSets; ++index) {
        const auto* capability = reinterpret_cast<const CLIPRDR_CAPABILITY_SET*>(cursor);
        if (capability->capabilitySetLength < sizeof(CLIPRDR_CAPABILITY_SET)) {
            return ERROR_INVALID_DATA;
        }
        if (capability->capabilitySetType == CB_CAPSTYPE_GENERAL &&
            capability->capabilitySetLength >= sizeof(CLIPRDR_GENERAL_CAPABILITY_SET)) {
            const auto* general =
                reinterpret_cast<const CLIPRDR_GENERAL_CAPABILITY_SET*>(capability);
            flags = general->generalFlags;
        }
        cursor += capability->capabilitySetLength;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    return cliprdr_file_context_remote_set_flags(fileContext_, flags) == TRUE ?
        CHANNEL_RC_OK : ERROR_INTERNAL_ERROR;
}

UINT RdpFileClipboardBridge::sendClientCapabilities() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!channel_ || !channel_->ClientCapabilities) {
        return ERROR_INVALID_PARAMETER;
    }
    CLIPRDR_GENERAL_CAPABILITY_SET general {
        CB_CAPSTYPE_GENERAL,
        sizeof(CLIPRDR_GENERAL_CAPABILITY_SET),
        CB_CAPS_VERSION_2,
        // MonitorReady advertises support for the lifetime of the carrier.
        // Enablement and helper readiness gate individual offers and requests.
        CB_USE_LONG_FORMAT_NAMES | CB_STREAM_FILECLIP_ENABLED |
            CB_FILECLIP_NO_FILE_PATHS | CB_HUGE_FILE_SUPPORT_ENABLED
    };
    CLIPRDR_CAPABILITIES capabilities {};
    capabilities.common.msgType = CB_CLIP_CAPS;
    capabilities.cCapabilitiesSets = 1;
    capabilities.capabilitySets =
        reinterpret_cast<CLIPRDR_CAPABILITY_SET*>(&general);
    return channel_->ClientCapabilities(channel_, &capabilities);
}

UINT RdpFileClipboardBridge::notifyServerFormatList() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!channel_) {
        return ERROR_INVALID_PARAMETER;
    }
    return helpersReady_ ? cliprdr_file_context_notify_new_server_format_list(fileContext_) : CHANNEL_RC_OK;
}

UINT32 RdpFileClipboardBridge::registerContentFormat(const std::string& name) {
    std::lock_guard<std::mutex> lock(mutex_);
    return clipboard_ ? ClipboardRegisterFormat(clipboard_, name.c_str()) : 0;
}
UINT RdpFileClipboardBridge::sendContentFormatList(const RdpClipboardWireContent& content) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!enabled_ || !channel_ || !channel_->ClientFormatList || content.items.empty()) return ERROR_INVALID_PARAMETER;
    std::vector<CLIPRDR_FORMAT> formats;
    for (const auto& item:content.items) {
        if (!item.formatId) return ERROR_INVALID_DATA;
        formats.push_back({item.formatId,item.name.empty()?nullptr:const_cast<char*>(item.name.c_str())});
    }
    const UINT notified = helpersReady_ ?
        cliprdr_file_context_notify_new_client_format_list(fileContext_) : CHANNEL_RC_OK;
    if (notified!=CHANNEL_RC_OK) return notified;
    CLIPRDR_FORMAT_LIST list {}; list.common.msgType=CB_FORMAT_LIST;
    list.numFormats=static_cast<UINT32>(formats.size()); list.formats=formats.data();
    return channel_->ClientFormatList(channel_,&list);
}

UINT RdpFileClipboardBridge::sendCurrentFormatList(bool includeText) {
    std::lock_guard<std::mutex> lock(mutex_);
    return sendCurrentFormatListLocked(includeText);
}

UINT RdpFileClipboardBridge::sendCurrentFormatListLocked(bool includeText) {
    if (!enabled_ || !channel_ || !channel_->ClientFormatList) {
        return ERROR_INVALID_PARAMETER;
    }
    std::vector<CLIPRDR_FORMAT> formats;
    if (includeText) {
        formats.push_back({CF_UNICODETEXT, nullptr});
    }
    const auto snapshot = offer_.snapshot();
    const bool fileStreamingNegotiated = helpersReady_ &&
        (cliprdr_file_context_current_flags(fileContext_) & CB_STREAM_FILECLIP_ENABLED) != 0;
    if (snapshot.ready() && fileStreamingNegotiated) {
        formats.push_back({fileDescriptorFormatId_, const_cast<char*>(kFileGroupDescriptorW)});
    }
    if (formats.empty()) {
        return ERROR_INVALID_DATA;
    }
    const UINT notifyResult = helpersReady_ ?
        cliprdr_file_context_notify_new_client_format_list(fileContext_) : CHANNEL_RC_OK;
    if (notifyResult != CHANNEL_RC_OK) {
        return notifyResult;
    }
    CLIPRDR_FORMAT_LIST list {};
    list.common.msgType = CB_FORMAT_LIST;
    list.numFormats = static_cast<UINT32>(formats.size());
    list.formats = formats.data();
    return channel_->ClientFormatList(channel_, &list);
}

UINT32 RdpFileClipboardBridge::remoteFlags() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return helpersReady_ ? cliprdr_file_context_remote_get_flags(fileContext_) : 0;
}

bool RdpFileClipboardBridge::isFileFormat(UINT32 formatId) const {
    return formatId != 0 && formatId == fileDescriptorFormatId_;
}

UINT RdpFileClipboardBridge::respondToFileFormatRequest(
    const CLIPRDR_FORMAT_DATA_REQUEST* request) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!enabled_ || !helpersReady_ || !request || !channel_ || !channel_->ClientFormatDataResponse ||
        !isFileFormat(request->requestedFormatId) || !offer_.snapshot().ready()) {
        return ERROR_INVALID_PARAMETER;
    }
    DescriptorList newDescriptors {nullptr, &std::free};
    auto* descriptors = offeredDescriptors_.get();
    auto count = static_cast<UINT32>(requestedEndByIndex_.size());
    std::vector<uint64_t> newEnds;
    if (!descriptors) {
        UINT32 bytes = 0;
        newDescriptors.reset(static_cast<FILEDESCRIPTORW*>(
            ClipboardGetData(clipboard_, fileDescriptorFormatId_, &bytes)));
        if (!newDescriptors || bytes == 0 || bytes % sizeof(FILEDESCRIPTORW) != 0) {
            return ERROR_INVALID_DATA;
        }
        descriptors = newDescriptors.get();
        count = bytes / sizeof(FILEDESCRIPTORW);
        try {
            newEnds.resize(count);
        } catch (const std::bad_alloc&) {
            return ERROR_NOT_ENOUGH_MEMORY;
        }
    }
    BYTE* packed = nullptr;
    UINT32 packedSize = 0;
    const UINT serializeResult = cliprdr_serialize_file_list_ex(
        cliprdr_file_context_remote_get_flags(fileContext_), descriptors, count, &packed, &packedSize);
    std::unique_ptr<BYTE, decltype(&std::free)> wire {packed, &std::free};
    if (serializeResult != CHANNEL_RC_OK || !wire || packedSize == 0) {
        return serializeResult == CHANNEL_RC_OK ? ERROR_INVALID_DATA : serializeResult;
    }
    CLIPRDR_FORMAT_DATA_RESPONSE response {};
    response.common.msgType = CB_FORMAT_DATA_RESPONSE;
    response.common.msgFlags = CB_RESPONSE_OK;
    response.common.dataLen = packedSize;
    response.requestedFormatData = wire.get();
    const UINT result = channel_->ClientFormatDataResponse(channel_, &response);
    if (result == CHANNEL_RC_OK && newDescriptors) {
        // Keep the successfully advertised list order for every subsequent
        // response and range request in the same offer.
        offeredDescriptors_ = std::move(newDescriptors);
        requestedEndByIndex_ = std::move(newEnds);
    }
    return result;
}

#endif // USE_REAL_FREERDP
