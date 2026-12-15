#ifndef REMOTEDESK_RDP_DRIVE_ASYNC_NAPI_H
#define REMOTEDESK_RDP_DRIVE_ASYNC_NAPI_H

#include <memory>
#include <napi/native_api.h>

class RdpDriveRemovalResult;

namespace RdpDriveAsyncNapi {
napi_value WaitForRemoval(napi_env env, bool accepted, std::shared_ptr<RdpDriveRemovalResult> removal);
}

#endif // REMOTEDESK_RDP_DRIVE_ASYNC_NAPI_H
