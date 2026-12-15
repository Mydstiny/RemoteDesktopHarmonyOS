#pragma once

// Native RustDesk terminal sessions (N-2): the N-API surface the ArkTS terminal page drives.
//
//   rustDeskTerminalOpen(config, onEvent) -> sessionId (> 0) | negative channel code
//   rustDeskTerminalSubmitAuth(sessionId, challengeId, kind, value) -> boolean
//   rustDeskTerminalWrite(sessionId, text) -> 0 | negative channel code
//   rustDeskTerminalResize(sessionId, rows, cols) -> 0 | negative channel code
//   rustDeskTerminalClose(sessionId) -> boolean        (asynchronous; the page learns of the end by its event)
//   rustDeskTerminalCloseAll() -> number of sessions asked to close
//
// The page receives events through one callback (see rustdesk_terminal_policy.h for the event names). Exactly one of
// `failed` (the open did not succeed) or `ended` (the terminal ran and finished) is the last event of a session.
//
// A build that does not offer the terminal purpose (see rustdesk_channel_policy.h; a release build by default)
// refuses every open with channel_unavailable before anything is read or started.

#include <napi/native_api.h>

namespace RustDeskTerminalSession {

/** Adds the six functions to `exports`. */
void Register(napi_env env, napi_value exports);

}  // namespace RustDeskTerminalSession
