#ifndef VNC_ENGINE_FACTORY_H
#define VNC_ENGINE_FACTORY_H
#include "vnc_engine.h"
#include <memory>
struct VncEngineCreation {
    std::shared_ptr<VncEngine> engine;
    VncOperationResult result;
};
namespace VncEngineFactory {
// Explicit kind; no auto-probing, credential submission or cross-engine fallback.
VncEngineCreation create(VncEngineKind kind, const ConnectionConfig& config,
                         VncEngineCallbacks callbacks, uint64_t networkGeneration = 0);
}
#endif
