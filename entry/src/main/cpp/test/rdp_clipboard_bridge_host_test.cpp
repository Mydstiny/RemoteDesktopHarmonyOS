// Standalone host integration test: compile with RDP_CLIPBOARD_BRIDGE_HOST_TEST
// and the production bridge/offer sources, using real FreeRDP headers. Stubs only
// replace external WinPR/helper I/O; admission/drain/publication code is real.
#ifdef RDP_CLIPBOARD_BRIDGE_HOST_TEST
#include "rdp/rdp_file_clipboard_bridge.h"
#include "rdp/rdp_clipboard_features.h"
#include "rdp/rdp_clipboard_state.h"
#include <freerdp/utils/cliprdr_utils.h>
#include "test_runner.h"
#include <cstring>
#include <future>
#include <limits>

struct cliprdr_file_context {
    CliprdrClientContext* context = nullptr;
    bool locked = false;
    UINT32 flags = 0;
};
namespace {
CliprdrFileContext* active = nullptr;
std::string uriBytes;
std::string helperBytes;
std::mutex ioMutex;
std::condition_variable ioCv;
bool blockRead = false;
bool enteredRead = false;
bool releaseRead = false;
int reads = 0;
int failures = 0;
UINT32 advertisedFlags = 0;
unsigned failInit = 0;
unsigned failUninit = 0;
unsigned failFormatList = 0;
unsigned failDescriptorResponse = 0;
std::vector<FILEDESCRIPTORW> fileDescriptors;
std::vector<FILEDESCRIPTORW> sentDescriptors;
CliprdrClientContext* responseCarrier = nullptr;
UINT32 responseStreamId = 0;
UINT sendCapabilities(CliprdrClientContext*, const CLIPRDR_CAPABILITIES* caps) {
    advertisedFlags = reinterpret_cast<const CLIPRDR_GENERAL_CAPABILITY_SET*>(caps->capabilitySets)->generalFlags;
    return CHANNEL_RC_OK;
}
UINT helperRead(CliprdrClientContext* context, const CLIPRDR_FILE_CONTENTS_REQUEST* request) {
    if (context->custom != active || active->context != context) return ERROR_INVALID_PARAMETER;
    {
        std::unique_lock<std::mutex> lock(ioMutex);
        ++reads;
        enteredRead = true;
        ioCv.notify_all();
        if (blockRead) ioCv.wait(lock, [] { return releaseRead; });
    }
    CLIPRDR_FILE_CONTENTS_RESPONSE response {};
    response.common.msgFlags = CB_RESPONSE_OK;
    response.streamId = request->streamId;
    return context->ClientFileContentsResponse(context, &response);
}
UINT helperLock(CliprdrClientContext*, const CLIPRDR_LOCK_CLIPBOARD_DATA*) {
    active->locked = true; return CHANNEL_RC_OK;
}
UINT helperUnlock(CliprdrClientContext*, const CLIPRDR_UNLOCK_CLIPBOARD_DATA*) {
    active->locked = false; return CHANNEL_RC_OK;
}
UINT wrapperSentinel(CliprdrClientContext*, const CLIPRDR_FILE_CONTENTS_REQUEST*) {
    return ERROR_INTERNAL_ERROR;
}
UINT sendFormats(CliprdrClientContext*, const CLIPRDR_FORMAT_LIST*) {
    if (failFormatList == 0) return CHANNEL_RC_OK;
    --failFormatList;
    return ERROR_INTERNAL_ERROR;
}
UINT sendContent(CliprdrClientContext* channel, const CLIPRDR_FILE_CONTENTS_RESPONSE* response) {
    if (response->common.msgFlags == CB_RESPONSE_FAIL) ++failures;
    responseCarrier = channel;
    responseStreamId = response->streamId;
    return CHANNEL_RC_OK;
}
UINT sendDescriptors(CliprdrClientContext*, const CLIPRDR_FORMAT_DATA_RESPONSE* response) {
    if (failDescriptorResponse != 0) {
        --failDescriptorResponse;
        return ERROR_INTERNAL_ERROR;
    }
    if (response->common.msgFlags != CB_RESPONSE_OK ||
        response->common.dataLen % sizeof(FILEDESCRIPTORW) != 0) {
        return ERROR_INVALID_PARAMETER;
    }
    // The mock serializer copies records so the send seam can check the same indices.
    sentDescriptors.resize(response->common.dataLen / sizeof(FILEDESCRIPTORW));
    std::memcpy(sentDescriptors.data(), response->requestedFormatData, response->common.dataLen);
    return CHANNEL_RC_OK;
}

CliprdrClientContext fileCarrier() {
    CliprdrClientContext channel {};
    channel.ClientCapabilities = sendCapabilities;
    channel.ClientFormatList = sendFormats;
    channel.ClientFormatDataResponse = sendDescriptors;
    channel.ClientFileContentsResponse = sendContent;
    return channel;
}

FILEDESCRIPTORW fileDescriptor(const char* name, uint64_t size) {
    FILEDESCRIPTORW descriptor {};
    descriptor.dwFlags = FD_ATTRIBUTES | FD_FILESIZE;
    descriptor.nFileSizeHigh = static_cast<UINT32>(size >> 32);
    descriptor.nFileSizeLow = static_cast<UINT32>(size);
    for (size_t i = 0; name[i] != '\0'; ++i) descriptor.cFileName[i] = name[i];
    return descriptor;
}

UINT requestDescriptors(RdpFileClipboardBridge& bridge) {
    CLIPRDR_FORMAT_DATA_REQUEST request {};
    request.requestedFormatId = 101;
    return bridge.respondToFileFormatRequest(&request);
}

CLIPRDR_FILE_CONTENTS_REQUEST requestBytes(UINT32 index, uint64_t offset, UINT32 bytes) {
    CLIPRDR_FILE_CONTENTS_REQUEST request {};
    request.streamId = index + 1;
    request.listIndex = index;
    request.dwFlags = FILECONTENTS_RANGE;
    request.nPositionHigh = static_cast<UINT32>(offset >> 32);
    request.nPositionLow = static_cast<UINT32>(offset);
    request.cbRequested = bytes;
    return request;
}

void blockNextRead() {
    std::lock_guard<std::mutex> guard(ioMutex);
    blockRead = true;
    releaseRead = false;
    enteredRead = false;
}

void waitForBlockedRead() {
    std::unique_lock<std::mutex> guard(ioMutex);
    ioCv.wait(guard, [] { return enteredRead; });
}

void releaseBlockedRead() {
    {
        std::lock_guard<std::mutex> guard(ioMutex);
        releaseRead = true;
        blockRead = false;
    }
    ioCv.notify_all();
}
}
extern "C" {
wClipboard* ClipboardCreate() { return reinterpret_cast<wClipboard*>(new int(1)); }
void ClipboardDestroy(wClipboard* p) { delete reinterpret_cast<int*>(p); }
BOOL ClipboardEmpty(wClipboard*) { return TRUE; }
UINT32 ClipboardRegisterFormat(wClipboard*, const char* name) {
    return std::string(name) == "text/uri-list" ? 100 : 101;
}
BOOL ClipboardSetData(wClipboard*, UINT32, const void* data, UINT32 size) {
    uriBytes.assign(static_cast<const char*>(data), size); return TRUE;
}
void* ClipboardGetData(wClipboard*, UINT32 format, UINT32* size) {
    *size = 0;
    if (format != 101 || fileDescriptors.empty()) return nullptr;
    const size_t bytes = fileDescriptors.size() * sizeof(FILEDESCRIPTORW);
    void* result = std::malloc(bytes);
    if (!result) return nullptr;
    std::memcpy(result, fileDescriptors.data(), bytes);
    *size = static_cast<UINT32>(bytes);
    return result;
}
CliprdrFileContext* cliprdr_file_context_new(void*) {
    active = new cliprdr_file_context;
    return active;
}
void cliprdr_file_context_free(CliprdrFileContext* file) { delete file; active = nullptr; }
BOOL cliprdr_file_context_set_locally_available(CliprdrFileContext*, BOOL) { return TRUE; }
BOOL cliprdr_file_context_init(CliprdrFileContext* file, CliprdrClientContext* channel) {
    file->context = channel;
    channel->custom = file;
    channel->ServerFileContentsRequest = helperRead;
    channel->ServerLockClipboardData = helperLock;
    channel->ServerUnlockClipboardData = helperUnlock;
    if (failInit == 0) return TRUE;
    --failInit;
    return FALSE;
}
BOOL cliprdr_file_context_uninit(CliprdrFileContext* file, CliprdrClientContext* context) {
    if (file->context != context) return FALSE;
    if (failUninit != 0) {
        --failUninit;
        return FALSE;
    }
    file->context = nullptr;
    file->locked = false;
    return TRUE;
}
BOOL cliprdr_file_context_clear(CliprdrFileContext*) { return TRUE; } // locked state deliberately retained
BOOL cliprdr_file_context_update_client_data(CliprdrFileContext* file, const char* data, size_t size) {
    if (!file->context) return FALSE;
    helperBytes.assign(data, size);
    return TRUE;
}
BOOL cliprdr_file_context_remote_set_flags(CliprdrFileContext* file, UINT32 flags) {
    file->flags = flags; return TRUE;
}
UINT32 cliprdr_file_context_remote_get_flags(CliprdrFileContext* file) { return file->flags; }
UINT32 cliprdr_file_context_current_flags(CliprdrFileContext* file) {
    return (file->flags & CB_STREAM_FILECLIP_ENABLED) ?
        CB_STREAM_FILECLIP_ENABLED | CB_FILECLIP_NO_FILE_PATHS | CB_HUGE_FILE_SUPPORT_ENABLED : 0;
}
UINT cliprdr_file_context_notify_new_server_format_list(CliprdrFileContext* file) {
    return file->context ? CHANNEL_RC_OK : ERROR_INVALID_PARAMETER;
}
UINT cliprdr_file_context_notify_new_client_format_list(CliprdrFileContext* file) {
    return file->context ? CHANNEL_RC_OK : ERROR_INVALID_PARAMETER;
}
UINT cliprdr_serialize_file_list_ex(UINT32 flags, const FILEDESCRIPTORW* descriptors, UINT32 count,
                                   BYTE** packed, UINT32* size) {
    if ((flags & CB_STREAM_FILECLIP_ENABLED) == 0 || !descriptors || count == 0) {
        return ERROR_INVALID_PARAMETER;
    }
    const auto bytes = count * sizeof(FILEDESCRIPTORW);
    *packed = static_cast<BYTE*>(std::malloc(bytes));
    if (!*packed) return ERROR_NOT_ENOUGH_MEMORY;
    std::memcpy(*packed, descriptors, bytes);
    *size = static_cast<UINT32>(bytes);
    return CHANNEL_RC_OK;
}
}
RDP_TEST_CASE(rdp_bridge_disable_destroys_locked_stream_and_preserves_wrapper) {
    CliprdrClientContext channel {};
    channel.ClientFileContentsResponse = sendContent;
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    channel.ServerFileContentsRequest = wrapperSentinel;
    CLIPRDR_LOCK_CLIPBOARD_DATA lock {};
    RDP_ASSERT_EQ(bridge.handleLock(&channel, &lock), CHANNEL_RC_OK);
    RDP_ASSERT(active->locked);
    bridge.setEnabled(false);
    RDP_ASSERT(!active->locked);
    RDP_ASSERT(channel.ServerFileContentsRequest == wrapperSentinel);
    const int previous = reads;
    CLIPRDR_FILE_CONTENTS_REQUEST request {};
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &request), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(reads, previous);
    RDP_ASSERT(failures > 0);
    bridge.handleLock(&channel, &lock);
    RDP_ASSERT(!active->locked);
}
RDP_TEST_CASE(rdp_bridge_disable_drains_admitted_read_before_returning) {
    CliprdrClientContext channel {};
    channel.ClientFileContentsResponse = sendContent;
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    blockNextRead();
    CLIPRDR_FILE_CONTENTS_REQUEST request {};
    auto reader = std::async(std::launch::async, [&] { return bridge.handleFileContentsRequest(&channel, &request); });
    waitForBlockedRead();
    auto disable = std::async(std::launch::async, [&] { bridge.setEnabled(false); });
    const bool waited = disable.wait_for(std::chrono::milliseconds(30)) == std::future_status::timeout;
    releaseBlockedRead();
    const UINT readResult = reader.get(); disable.get();
    RDP_ASSERT_EQ(readResult, CHANNEL_RC_OK);
    RDP_ASSERT(waited);
    const int previous = reads;
    bridge.handleFileContentsRequest(&channel, &request);
    RDP_ASSERT_EQ(reads, previous);
}
RDP_TEST_CASE(rdp_bridge_uses_the_same_encoded_paths_for_descriptors_and_reads) {
    CliprdrClientContext channel {};
    channel.ClientFormatList = sendFormats;
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/Annual report (100%).txt"}) == RdpFileClipboardOfferResult::Ready);
    RDP_ASSERT(uriBytes == "file:///tmp/Annual%20report%20%28100%25%29.txt\r\n");
    RDP_ASSERT(helperBytes == uriBytes);
}
RDP_TEST_CASE(rdp_bridge_advertises_carrier_file_support_and_can_resume_after_disable) {
    auto channel = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    RDP_ASSERT_EQ(bridge.remoteFlags(), 0U);
    RDP_ASSERT_EQ(cliprdr_file_context_current_flags(active), 0U);
    RDP_ASSERT_EQ(bridge.sendClientCapabilities(), CHANNEL_RC_OK);
    constexpr UINT32 expected = CB_USE_LONG_FORMAT_NAMES | CB_STREAM_FILECLIP_ENABLED |
        CB_FILECLIP_NO_FILE_PATHS | CB_HUGE_FILE_SUPPORT_ENABLED;
    RDP_ASSERT_EQ(advertisedFlags, expected);

    bridge.setEnabled(false);
    RDP_ASSERT_EQ(bridge.sendClientCapabilities(), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(advertisedFlags, expected);
    CLIPRDR_GENERAL_CAPABILITY_SET peer {CB_CAPSTYPE_GENERAL, sizeof(peer), CB_CAPS_VERSION_2,
                                        CB_STREAM_FILECLIP_ENABLED};
    CLIPRDR_CAPABILITIES capabilities {};
    capabilities.cCapabilitiesSets = 1;
    capabilities.capabilitySets = reinterpret_cast<CLIPRDR_CAPABILITY_SET*>(&peer);
    RDP_ASSERT_EQ(bridge.updateServerCapabilities(&capabilities), CHANNEL_RC_OK);
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/resumed.txt"}) == RdpFileClipboardOfferResult::InvalidPath);
    bridge.setEnabled(true);
    fileDescriptors = {fileDescriptor("resumed.txt", 3)};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/resumed.txt"}) == RdpFileClipboardOfferResult::Ready);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
}

RDP_TEST_CASE(rdp_bridge_progress_uses_advertised_indices_and_retains_active_paste) {
    auto channel = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    auto folder = fileDescriptor("folder", 320);
    folder.dwFileAttributes = FILE_ATTRIBUTE_DIRECTORY;
    auto unknown = fileDescriptor("unknown.txt", 0);
    unknown.dwFlags &= ~FD_FILESIZE;
    fileDescriptors = {fileDescriptor("empty.txt", 0), folder, fileDescriptor("folder/file.txt", 18),
                       fileDescriptor("next.txt", 7), unknown};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/empty.txt", "/tmp/folder", "/tmp/next.txt", "/tmp/unknown.txt"}) ==
               RdpFileClipboardOfferResult::Ready);
    const auto generation = bridge.readProgress().generation;
    RDP_ASSERT(generation != 0);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(sentDescriptors.size(), 5U);
    RDP_ASSERT_EQ(sentDescriptors[2].cFileName[0], 'f');
    RDP_ASSERT_EQ(sentDescriptors[3].nFileSizeLow, 7U);

    auto emptySize = requestBytes(0, 0, sizeof(uint64_t));
    emptySize.dwFlags = FILECONTENTS_SIZE;
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &emptySize), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requests, 1U);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 0U);
    auto directorySize = emptySize;
    directorySize.listIndex = 1;
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &directorySize), CHANNEL_RC_OK);
    auto nestedRange = requestBytes(2, 12, 16);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &nestedRange), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 18U);
    fileDescriptors = {fileDescriptor("changed.txt", 30)};
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(sentDescriptors.size(), 5U); // The same offer retains its advertised index order.
    auto laterRange = requestBytes(3, 0, 4);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &laterRange), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 22U);
    auto unknownRange = requestBytes(4, 0, 4);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &unknownRange), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requests, 4U);

    bridge.releaseLocalFiles(std::chrono::hours(1));
    RDP_ASSERT_EQ(bridge.readProgress().generation, generation);
    RDP_ASSERT_EQ(requestDescriptors(bridge), ERROR_INVALID_PARAMETER);
    laterRange = requestBytes(3, 4, 12);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &laterRange), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 25U);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &laterRange), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 25U);

    bridge.clearLocalFiles();
    const auto cleared = bridge.readProgress();
    RDP_ASSERT_EQ(cleared.generation, 0U);
    RDP_ASSERT_EQ(cleared.requests, 0U);
    RDP_ASSERT_EQ(cleared.requestedBytes, 0U);
    RDP_ASSERT_EQ(cleared.lastRequestAgoMs, -1);
}

RDP_TEST_CASE(rdp_bridge_read_progress_remains_available_during_admitted_io) {
    auto channel = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    fileDescriptors = {fileDescriptor("synthetic.txt", 10)};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/synthetic.txt"}) == RdpFileClipboardOfferResult::Ready);
    const auto generation = bridge.readProgress().generation;
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);

    blockNextRead();
    const auto range = requestBytes(0, 0, 7);
    auto admitted = std::async(std::launch::async, [&] { return bridge.handleFileContentsRequest(&channel, &range); });
    waitForBlockedRead();
    auto uiPoll = std::async(std::launch::async, [&] { return bridge.readProgress(); });
    const bool returnedBeforeIo = uiPoll.wait_for(std::chrono::seconds(1)) == std::future_status::ready;
    releaseBlockedRead();
    RDP_ASSERT_EQ(admitted.get(), CHANNEL_RC_OK);
    const auto sampled = uiPoll.get();
    RDP_ASSERT(returnedBeforeIo);
    RDP_ASSERT_EQ(sampled.generation, generation);
    RDP_ASSERT_EQ(sampled.requestedBytes, 7U);
    RDP_ASSERT_EQ(sampled.requests, 1U);
    RDP_ASSERT(sampled.lastRequestAgoMs >= 0);
}

RDP_TEST_CASE(rdp_bridge_progress_fields_move_together_across_offers) {
    auto channel = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    std::atomic<bool> finished {false};
    auto reader = std::async(std::launch::async, [&] {
        do {
            const auto progress = bridge.readProgress();
            if (progress.requests == 0) {
                if (progress.requestedBytes != 0 || progress.lastRequestAgoMs != -1) return false;
            } else if (progress.generation == 0 || progress.requests != 1 ||
                       progress.requestedBytes != progress.generation || progress.lastRequestAgoMs < 0) {
                return false;
            }
        } while (!finished.load());
        return true;
    });
    bool published = true;
    for (unsigned i = 0; i < 300 && published; ++i) {
        published = bridge.publishLocalFiles({"/tmp/alternating.txt"}) == RdpFileClipboardOfferResult::Ready;
        const auto generation = bridge.readProgress().generation;
        fileDescriptors = {fileDescriptor("alternating.txt", generation)};
        const auto range = requestBytes(0, 0, static_cast<UINT32>(generation));
        published = published && requestDescriptors(bridge) == CHANNEL_RC_OK &&
            bridge.handleFileContentsRequest(&channel, &range) == CHANNEL_RC_OK;
    }
    finished.store(true);
    RDP_ASSERT(reader.get());
    RDP_ASSERT(published);
}

RDP_TEST_CASE(rdp_bridge_saturates_totals_and_ignores_requests_until_descriptors_are_sent) {
    auto channel = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED | CB_HUGE_FILE_SUPPORT_ENABLED);
    constexpr uint64_t signedMax = std::numeric_limits<int64_t>::max();
    fileDescriptors = {fileDescriptor("sparse-one.img", signedMax - 4), fileDescriptor("sparse-two.img", 10)};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/sparse-one.img", "/tmp/sparse-two.img"}) ==
               RdpFileClipboardOfferResult::Ready);
    failDescriptorResponse = 1;
    RDP_ASSERT_EQ(requestDescriptors(bridge), ERROR_INTERNAL_ERROR);
    auto first = requestBytes(0, signedMax - 12, 16);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &first), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requests, 0U);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &first), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, signedMax - 4);
    auto second = requestBytes(1, 0, 10);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &second), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, signedMax);
    RDP_ASSERT_EQ(bridge.readProgress().requests, 2U);

    failFormatList = 1;
    bool attempted = false;
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/replaced.txt"}, &attempted) == RdpFileClipboardOfferResult::InvalidPath);
    RDP_ASSERT(attempted);
    const auto cleared = bridge.readProgress();
    RDP_ASSERT_EQ(cleared.generation, 0U);
    RDP_ASSERT_EQ(cleared.requestedBytes, 0U);
    RDP_ASSERT_EQ(cleared.requests, 0U);
}

RDP_TEST_CASE(rdp_bridge_partial_helper_init_keeps_carrier_wrappers_and_recovers) {
    auto channel = fileCarrier();
    int liveOwner = 0;
    channel.custom = &liveOwner;
    channel.ServerFileContentsRequest = wrapperSentinel;
    channel.ServerFileContentsResponse = [](CliprdrClientContext*, const CLIPRDR_FILE_CONTENTS_RESPONSE*) -> UINT {
        return ERROR_INTERNAL_ERROR;
    };
    channel.ServerLockClipboardData = [](CliprdrClientContext*, const CLIPRDR_LOCK_CLIPBOARD_DATA*) -> UINT {
        return ERROR_INTERNAL_ERROR;
    };
    channel.ServerUnlockClipboardData = [](CliprdrClientContext*, const CLIPRDR_UNLOCK_CLIPBOARD_DATA*) -> UINT {
        return ERROR_INTERNAL_ERROR;
    };
    const auto callbacks = channel;
    RdpFileClipboardBridge bridge(nullptr);

    failInit = 1;
    RDP_ASSERT(!bridge.attach(&channel));
    RDP_ASSERT(active->context == nullptr);
    RDP_ASSERT(!bridge.attached());
    RDP_ASSERT(bridge.attach(&channel));
    RDP_ASSERT(active->context != &channel);
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    failInit = 1;
    bridge.setEnabled(false);
    RDP_ASSERT(active->context == nullptr);
    failInit = 1;
    bridge.setEnabled(true);
    RDP_ASSERT(channel.custom == &liveOwner);
    RDP_ASSERT(channel.ServerFileContentsRequest == callbacks.ServerFileContentsRequest);
    RDP_ASSERT(channel.ServerFileContentsResponse == callbacks.ServerFileContentsResponse);
    RDP_ASSERT(channel.ServerLockClipboardData == callbacks.ServerLockClipboardData);
    RDP_ASSERT(channel.ServerUnlockClipboardData == callbacks.ServerUnlockClipboardData);

    auto range = requestBytes(0, 0, 1);
    const auto readsBefore = reads;
    const auto failuresBefore = failures;
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &range), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(reads, readsBefore);
    RDP_ASSERT_EQ(failures, failuresBefore + 1);
    RDP_ASSERT(responseCarrier == &channel);
    RDP_ASSERT_EQ(responseStreamId, range.streamId);
    RDP_ASSERT_EQ(bridge.sendClientCapabilities(), CHANNEL_RC_OK);
    RDP_ASSERT((advertisedFlags & CB_STREAM_FILECLIP_ENABLED) != 0);
    RDP_ASSERT_EQ(bridge.remoteFlags(), 0U);
    RDP_ASSERT_EQ(bridge.notifyServerFormatList(), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.sendCurrentFormatList(true), CHANNEL_RC_OK);

    bridge.setEnabled(true);
    RDP_ASSERT_EQ(bridge.sendClientCapabilities(), CHANNEL_RC_OK);
    RDP_ASSERT((advertisedFlags & CB_STREAM_FILECLIP_ENABLED) != 0);
    fileDescriptors = {fileDescriptor("recovered.txt", 1)};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/recovered.txt"}) == RdpFileClipboardOfferResult::Ready);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &range), CHANNEL_RC_OK);
    RDP_ASSERT(responseCarrier == &channel);
    RDP_ASSERT_EQ(responseStreamId, range.streamId);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 1U);
}

RDP_TEST_CASE(rdp_bridge_reinit_waits_for_cleanup_and_replacement_retires_progress) {
    auto channel = fileCarrier();
    auto nextCarrier = fileCarrier();
    RdpFileClipboardBridge bridge(nullptr);
    RDP_ASSERT(bridge.attach(&channel));
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    fileDescriptors = {fileDescriptor("first.txt", 3)};
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/first.txt"}) == RdpFileClipboardOfferResult::Ready);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    auto range = requestBytes(0, 0, 2);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &range), CHANNEL_RC_OK);
    const auto first = bridge.readProgress();
    RDP_ASSERT(first.generation != 0);
    RDP_ASSERT_EQ(first.requestedBytes, 2U);

    failUninit = 1;
    bridge.setEnabled(false);
    RDP_ASSERT(active->context != nullptr);
    RDP_ASSERT_EQ(bridge.readProgress().generation, 0U);
    bridge.setEnabled(true);
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/recovered.txt"}) == RdpFileClipboardOfferResult::Ready);
    RDP_ASSERT_EQ(requestDescriptors(bridge), CHANNEL_RC_OK);
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &range), CHANNEL_RC_OK);

    RDP_ASSERT(bridge.attach(&nextCarrier));
    RDP_ASSERT_EQ(bridge.handleFileContentsRequest(&channel, &range), ERROR_INVALID_PARAMETER);
    RDP_ASSERT_EQ(bridge.readProgress().generation, 0U);
    RDP_ASSERT_EQ(bridge.readProgress().requestedBytes, 0U);
    RDP_ASSERT_EQ(bridge.remoteFlags(), 0U);
    cliprdr_file_context_remote_set_flags(active, CB_STREAM_FILECLIP_ENABLED);
    RDP_ASSERT(bridge.publishLocalFiles({"/tmp/new-carrier.txt"}) == RdpFileClipboardOfferResult::Ready);
    const auto next = bridge.readProgress();
    RDP_ASSERT(next.generation > first.generation);
    RDP_ASSERT_EQ(next.requests, 0U);
    bridge.abandonChannel();
    RDP_ASSERT(!bridge.attached());
    RDP_ASSERT_EQ(bridge.readProgress().generation, 0U);
}

RDP_TEST_CASE(rdp_file_offer_mask_preserves_source_without_requesting_contents) {
    const UINT32 mask = rdpClipboardFeatureMask(true);
    RDP_ASSERT((mask & CLIPRDR_FLAG_REMOTE_TO_LOCAL_FILES) != 0);
    RDP_ASSERT_EQ(rdpClipboardFeatureMask(false), 0U);
    RdpClipboardState state;
    RDP_ASSERT_EQ(state.formatList(true, true, false), 0U);
    RDP_ASSERT(state.snapshot().kind == "files");
}
RDP_TEST_CASE(rdp_file_preview_lock_releases_rejected_ticket_and_next_preview_succeeds) {
    struct Peer {
        RdpClipboardState state;
        std::vector<uint32_t> locks;
        std::vector<uint32_t> unlocks;
        bool newOfferDuringLock = true;
    } peer;
    CliprdrClientContext channel {};
    channel.custom = &peer;
    channel.ClientLockClipboardData = [](CliprdrClientContext* context, const CLIPRDR_LOCK_CLIPBOARD_DATA* request) {
        auto& mock = *static_cast<Peer*>(context->custom);
        mock.locks.push_back(request->clipDataId);
        if (mock.newOfferDuringLock) mock.state.formatList(false, true, false);
        return static_cast<UINT>(CHANNEL_RC_OK);
    };
    channel.ClientUnlockClipboardData = [](CliprdrClientContext* context, const CLIPRDR_UNLOCK_CLIPBOARD_DATA* request) {
        static_cast<Peer*>(context->custom)->unlocks.push_back(request->clipDataId);
        return static_cast<UINT>(CHANNEL_RC_OK);
    };
    const auto release = [&](uint32_t id) {
        CLIPRDR_UNLOCK_CLIPBOARD_DATA request {};
        request.common.msgType = CB_UNLOCK_CLIPDATA;
        request.clipDataId = id;
        RDP_ASSERT_EQ(channel.ClientUnlockClipboardData(&channel, &request), CHANNEL_RC_OK);
    };
    peer.state.formatList(false, true, false);
    const auto tryPreview = [&](uint32_t id) -> uint32_t {
        const auto sequence = peer.state.snapshot().sequence;
        RDP_ASSERT(peer.state.requestFiles(sequence, 901));
        const auto pending = peer.state.readyToSubmit();
        CLIPRDR_LOCK_CLIPBOARD_DATA request {};
        request.common.msgType = CB_LOCK_CLIPDATA;
        request.clipDataId = id;
        RDP_ASSERT_EQ(channel.ClientLockClipboardData(&channel, &request), CHANNEL_RC_OK);
        RdpClipboardPreviewLock lock(id, release);
        if (!peer.state.beginSubmission(pending.ticket)) return 0;
        RDP_ASSERT(peer.state.finishSubmission(pending.ticket, RdpClipboardFormatSubmission::Submitted));
        return lock.transfer();
    };

    RDP_ASSERT_EQ(tryPreview(11), 0U);
    RDP_ASSERT_EQ(peer.locks.size(), 1U);
    RDP_ASSERT_EQ(peer.unlocks.size(), 1U);
    RDP_ASSERT_EQ(peer.unlocks.front(), 11U);
    peer.newOfferDuringLock = false;
    const auto accepted = tryPreview(12);
    RDP_ASSERT_EQ(accepted, 12U);
    RDP_ASSERT_EQ(peer.state.waitingForResponse().formatId, 901U);
    RDP_ASSERT_EQ(peer.unlocks.size(), 1U);
    peer.state.response(false, "");
    release(accepted);
    RDP_ASSERT(peer.locks == peer.unlocks);
}

RDP_TEST_CASE(rdp_file_preview_pin_retries_explicit_rejection_on_same_carrier) {
    struct Peer {
        std::vector<uint32_t> unlocks;
    } peer;
    CliprdrClientContext channel {};
    channel.custom = &peer;
    channel.ClientUnlockClipboardData = [](CliprdrClientContext* context, const CLIPRDR_UNLOCK_CLIPBOARD_DATA* request) {
        auto& mock = *static_cast<Peer*>(context->custom);
        mock.unlocks.push_back(request->clipDataId);
        return mock.unlocks.size() == 1 ? static_cast<UINT>(CHANNEL_RC_NO_MEMORY) : static_cast<UINT>(CHANNEL_RC_OK);
    };
    RdpClipboardPreviewPins pins;
    const auto start = RdpClipboardPreviewPins::Clock::time_point {};
    RDP_ASSERT(pins.reserve(42));
    pins.queueRelease(42);
    const auto release = [&](RdpClipboardPreviewPins::Clock::time_point now) {
        const auto id = pins.dueRelease(now);
        if (!id) return;
        CLIPRDR_UNLOCK_CLIPBOARD_DATA request {};
        request.common.msgType = CB_UNLOCK_CLIPDATA;
        request.clipDataId = id;
        const UINT result = channel.ClientUnlockClipboardData(&channel, &request);
        RDP_ASSERT(!pins.completeRelease(id, result == CHANNEL_RC_OK, now));
    };
    release(start);
    release(start + std::chrono::milliseconds(49));
    RDP_ASSERT_EQ(peer.unlocks.size(), 1U);
    release(start + std::chrono::milliseconds(50));
    release(start + std::chrono::seconds(1));
    RDP_ASSERT_EQ(peer.unlocks.size(), 2U);
    RDP_ASSERT_EQ(peer.unlocks.front(), 42U);
    RDP_ASSERT_EQ(peer.unlocks.back(), 42U);
}

RDP_TEST_CASE(rdp_file_preview_ledger_bounds_unreleased_pins_until_carrier_retirement) {
    RdpClipboardPreviewPins pins;
    const auto start = RdpClipboardPreviewPins::Clock::time_point {};
    for (uint32_t id = 1; id <= RdpClipboardPreviewPins::kMaximumPins; ++id) {
        RDP_ASSERT(pins.reserve(id));
    }
    RDP_ASSERT(!pins.reserve(100));
    pins.queueRelease(1);
    auto now = start;
    for (unsigned attempt = 1; attempt <= RdpClipboardPreviewPins::kMaximumAttempts; ++attempt) {
        RDP_ASSERT_EQ(pins.dueRelease(now), 1U);
        RDP_ASSERT_EQ(pins.completeRelease(1, false, now), attempt == RdpClipboardPreviewPins::kMaximumAttempts);
        now += std::chrono::seconds(1);
    }
    RDP_ASSERT_EQ(pins.dueRelease(now), 0U);
    RDP_ASSERT(!pins.reserve(100));

    pins.clear();
    RDP_ASSERT(pins.reserve(100));
    pins.queueRelease(1); // The previous callback must not affect new pins.
    RDP_ASSERT(!pins.completeRelease(1, true, now));
    RDP_ASSERT_EQ(pins.dueRelease(now), 0U);
    pins.queueRelease(100);
    RDP_ASSERT_EQ(pins.dueRelease(now), 100U);
}

int main() { return runAllTests(); }
#endif
