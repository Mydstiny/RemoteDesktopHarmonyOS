#ifndef REMOTEDESK_MOONLIGHT_PRODUCT_HTTP_TRANSPORT_H
#define REMOTEDESK_MOONLIGHT_PRODUCT_HTTP_TRANSPORT_H

#include "moonlight/core/MoonlightHostApi.h"
#include "moonlight/security/MoonlightSecureIdentity.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>

namespace remotedesk::moonlight {

// Trust material for one HTTPS request. Pairing borrows the identity lease for
// the duration of the manager call; Host Control owns a shared lease instead.
struct MoonlightHttpsRequestBinding final {
    std::string certificateSha256;
    MoonlightIdentityLease* borrowedIdentity = nullptr;
    std::shared_ptr<MoonlightIdentityLease> ownedIdentity;
};

using MoonlightHttpsBindingLookup = std::function<
    std::optional<MoonlightHttpsRequestBinding>(const MoonlightHostRequestKey&)>;

// Sockets-and-OpenSSL Host API transport. A pinned request fails with
// TrustConflict during the handshake, before the client certificate is sent.
std::shared_ptr<MoonlightHostTransport> createMoonlightProductHttpTransport(
    MoonlightHttpsBindingLookup bindings);

} // namespace remotedesk::moonlight

#endif // REMOTEDESK_MOONLIGHT_PRODUCT_HTTP_TRANSPORT_H
