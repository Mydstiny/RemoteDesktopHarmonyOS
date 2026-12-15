#ifndef VNC_ENGINE_LIFECYCLE_H
#define VNC_ENGINE_LIFECYCLE_H
#include "vnc_engine.h"
#include <memory>
namespace VncEngineLifecycle {
void deferStopAndJoin(std::shared_ptr<VncEngine> engine);
bool drainDeferredJoinsWithin(std::chrono::milliseconds timeout);
bool shutdownDeferredJoinsWithin(std::chrono::milliseconds timeout);
std::size_t deferredJoinRemaining();
}
#endif
