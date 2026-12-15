/**
 * rdp_negotiation_parser_test.cpp - RDP TPKT/X.224 negotiation tests.
 */

#include "test_runner.h"
#include "rdp/rdp_negotiation_parser.h"

#include <memory>
#include <string>
#include <vector>

namespace {

std::vector<uint8_t> responseFrame(uint32_t selectedProtocol) {
    return {
        0x03, 0x00, 0x00, 0x13,
        0x0e, 0xd0, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x02, 0x00, 0x08, 0x00,
        static_cast<uint8_t>(selectedProtocol & 0xff),
        static_cast<uint8_t>((selectedProtocol >> 8) & 0xff),
        static_cast<uint8_t>((selectedProtocol >> 16) & 0xff),
        static_cast<uint8_t>((selectedProtocol >> 24) & 0xff),
    };
}

std::vector<uint8_t> failureFrame(uint32_t failureCode) {
    return {
        0x03, 0x00, 0x00, 0x13,
        0x0e, 0xd0, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x03, 0x00, 0x08, 0x00,
        static_cast<uint8_t>(failureCode & 0xff),
        static_cast<uint8_t>((failureCode >> 8) & 0xff),
        static_cast<uint8_t>((failureCode >> 16) & 0xff),
        static_cast<uint8_t>((failureCode >> 24) & 0xff),
    };
}

RdpNegotiation::ParseResult parseFragmented(const std::vector<uint8_t>& frame) {
    RdpNegotiation::RdpTpktAccumulator accumulator;
    for (const uint8_t byte : frame) {
        RDP_ASSERT(accumulator.append(&byte, 1));
    }
    return accumulator.parse();
}

} // namespace

RDP_TEST_CASE(rdp_negotiation_parser_accepts_tls_protocols) {
    const uint32_t protocols[] = {
        RdpNegotiation::kProtocolSsl,
        RdpNegotiation::kProtocolHybrid,
        RdpNegotiation::kProtocolRdsTls,
    };
    for (const uint32_t protocol : protocols) {
        const auto result = parseFragmented(responseFrame(protocol));
        RDP_ASSERT_EQ(static_cast<int>(result.status),
                      static_cast<int>(RdpNegotiation::ParseStatus::Complete));
        RDP_ASSERT_EQ(static_cast<int>(result.kind),
                      static_cast<int>(RdpNegotiation::ResponseKind::NegotiationResponse));
        RDP_ASSERT(result.selectedProtocol == protocol);
        RDP_ASSERT(RdpNegotiation::isTlsProtocol(result.selectedProtocol));
    }
}

RDP_TEST_CASE(rdp_negotiation_parser_handles_tpkt_and_pdu_fragmentation) {
    const auto frame = responseFrame(RdpNegotiation::kProtocolHybrid);
    for (size_t split = 0; split <= frame.size(); ++split) {
        RdpNegotiation::RdpTpktAccumulator accumulator;
        RDP_ASSERT(accumulator.append(frame.data(), split));
        RDP_ASSERT(accumulator.append(frame.data() + split, frame.size() - split));
        const auto result = accumulator.parse();
        RDP_ASSERT_EQ(static_cast<int>(result.status),
                      static_cast<int>(RdpNegotiation::ParseStatus::Complete));
        RDP_ASSERT(result.selectedProtocol == RdpNegotiation::kProtocolHybrid);
    }
}

RDP_TEST_CASE(rdp_negotiation_parser_reports_server_failure) {
    const auto result = parseFragmented(failureFrame(0x00000005));
    RDP_ASSERT_EQ(static_cast<int>(result.status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Complete));
    RDP_ASSERT_EQ(static_cast<int>(result.kind),
                  static_cast<int>(RdpNegotiation::ResponseKind::NegotiationFailure));
    RDP_ASSERT(result.failureCode == 0x00000005);
    RDP_ASSERT(std::string(RdpNegotiation::failureCodeName(result.failureCode)) ==
               "HYBRID_REQUIRED_BY_SERVER");
    RDP_ASSERT(!RdpNegotiation::failureRequiresStandardSecurity(result.failureCode));
}

RDP_TEST_CASE(rdp_negotiation_parser_reads_tls_refusal_as_standard_security) {
    const auto result = parseFragmented(failureFrame(0x00000002));
    RDP_ASSERT_EQ(static_cast<int>(result.kind),
                  static_cast<int>(RdpNegotiation::ResponseKind::NegotiationFailure));
    RDP_ASSERT(std::string(RdpNegotiation::failureCodeName(result.failureCode)) ==
               "SSL_NOT_ALLOWED_BY_SERVER");
    RDP_ASSERT(RdpNegotiation::failureRequiresStandardSecurity(result.failureCode));
    RDP_ASSERT(!RdpNegotiation::failureRequiresStandardSecurity(0x00000001));
    // SSL_CERT_NOT_ON_SERVER: TLS has no certificate; mstsc falls back to the old layer.
    RDP_ASSERT(RdpNegotiation::failureRequiresStandardSecurity(0x00000003));
    RDP_ASSERT(!RdpNegotiation::failureRequiresStandardSecurity(0x00000005));
}

RDP_TEST_CASE(rdp_connection_request_without_cookie_is_the_original_probe_frame) {
    const std::vector<uint8_t> expected = {
        0x03, 0x00, 0x00, 0x13,
        0x0e, 0xe0, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x01, 0x00, 0x08, 0x00,
        0x03, 0x00, 0x00, 0x00,
    };
    RDP_ASSERT(RdpNegotiation::buildConnectionRequest(nullptr, 0x00000003) == expected);
}

RDP_TEST_CASE(rdp_connection_request_carries_the_mstshash_cookie_like_freerdp) {
    const std::string cookie = "alice";
    const std::vector<uint8_t> frame = RdpNegotiation::buildConnectionRequest(&cookie, 0x00000003);
    const std::string text = "Cookie: mstshash=alice\r\n";
    // TPKT 4 + LI 1 + fixed 6 + cookie 24 + RDP_NEG_REQ 8.
    RDP_ASSERT(frame.size() == 4u + 1u + 6u + text.size() + 8u);
    RDP_ASSERT(frame[2] == 0x00 && frame[3] == frame.size());
    RDP_ASSERT(frame[4] == frame.size() - 5u);
    RDP_ASSERT(std::string(frame.begin() + 11, frame.begin() + 11 + static_cast<long>(text.size())) == text);
    RDP_ASSERT(frame[11 + text.size()] == 0x01 && frame[frame.size() - 4] == 0x03);
    // An empty user name still sends the cookie, as FreeRDP does for an empty Username.
    const std::string empty;
    RDP_ASSERT(RdpNegotiation::buildConnectionRequest(&empty, 3).size() == 19u + 19u);
    // An over-long name is cut so the length indicator stays one byte.
    const std::string longName(400, 'x');
    const std::vector<uint8_t> capped = RdpNegotiation::buildConnectionRequest(&longName, 3);
    RDP_ASSERT(capped[4] <= 0xFE);
    RDP_ASSERT(capped.size() == 4u + 1u + 6u + 17u + RdpNegotiation::kMaxCookieBytes + 2u + 8u);
}

RDP_TEST_CASE(rdp_connection_request_and_freerdp_settings_use_the_same_utf8_cookie_limit) {
    std::string username = "ab";
    for (int i = 0; i < 76; ++i) {
        username += u8"桌";
    }
    username += "@example.invalid";
    RDP_ASSERT(username.size() > RdpNegotiation::kMaxCookieBytes);
    const auto frame = RdpNegotiation::buildConnectionRequest(&username, 3);
    const auto cookie = "Cookie: mstshash=" + username.substr(0, RdpNegotiation::kMaxCookieBytes) + "\r\n";
    RDP_ASSERT_EQ(static_cast<size_t>(frame[2]) << 8 | frame[3], frame.size());
    RDP_ASSERT_EQ(frame[4], frame.size() - 5U);
    RDP_ASSERT(std::string(frame.begin() + 11, frame.end() - 8) == cookie);

#ifdef USE_REAL_FREERDP
    std::unique_ptr<rdpSettings, decltype(&freerdp_settings_free)> settings(
        freerdp_settings_new(0), &freerdp_settings_free);
    RDP_ASSERT(settings != nullptr);
    RDP_ASSERT(freerdp_settings_set_string(settings.get(), FreeRDP_Username, username.c_str()));
    RDP_ASSERT(!freerdp_settings_get_bool(settings.get(), FreeRDP_MstscCookieMode));
    RDP_ASSERT(RdpNegotiation::configureFreeRdpCookieLimit(settings.get()));
    RDP_ASSERT_EQ(freerdp_settings_get_uint32(settings.get(), FreeRDP_CookieMaxLength),
                  RdpNegotiation::kMaxCookieBytes);
    RDP_ASSERT(username == freerdp_settings_get_string(settings.get(), FreeRDP_Username));
#endif
}

RDP_TEST_CASE(rdp_negotiation_parser_classifies_standard_security) {
    const std::vector<uint8_t> frame = {
        0x03, 0x00, 0x00, 0x0b,
        0x06, 0xd0, 0x00, 0x00, 0x00, 0x00, 0x00,
    };
    const auto result = parseFragmented(frame);
    RDP_ASSERT_EQ(static_cast<int>(result.status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Complete));
    RDP_ASSERT_EQ(static_cast<int>(result.kind),
                  static_cast<int>(RdpNegotiation::ResponseKind::NoNegotiationData));

    const auto explicitRdpSelection = parseFragmented(
        responseFrame(RdpNegotiation::kProtocolRdp));
    RDP_ASSERT_EQ(static_cast<int>(explicitRdpSelection.status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Complete));
    RDP_ASSERT_EQ(static_cast<int>(explicitRdpSelection.kind),
                  static_cast<int>(RdpNegotiation::ResponseKind::NegotiationResponse));
    RDP_ASSERT(!RdpNegotiation::isTlsProtocol(explicitRdpSelection.selectedProtocol));
}

RDP_TEST_CASE(rdp_negotiation_parser_rejects_invalid_and_unknown_pdus) {
    auto badVersion = responseFrame(RdpNegotiation::kProtocolSsl);
    badVersion[0] = 0x02;
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(badVersion).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    auto badLength = responseFrame(RdpNegotiation::kProtocolSsl);
    badLength[2] = 0x00;
    badLength[3] = 0x06;
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(badLength).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    auto unknownPdu = responseFrame(RdpNegotiation::kProtocolSsl);
    unknownPdu[11] = 0x06;
    const auto unknownResult = RdpNegotiation::parseRdpNegotiationResponse(unknownPdu);
    RDP_ASSERT_EQ(static_cast<int>(unknownResult.status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    auto badFailureFlags = failureFrame(0x00000001);
    badFailureFlags[12] = 0x01;
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(badFailureFlags).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    auto badNegotiationLength = responseFrame(RdpNegotiation::kProtocolSsl);
    badNegotiationLength[13] = 0x07;
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(badNegotiationLength).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    auto trailingBytes = responseFrame(RdpNegotiation::kProtocolSsl);
    trailingBytes.push_back(0x00);
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(trailingBytes).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Invalid));

    const std::vector<uint8_t> incompleteHeader = {0x03, 0x00, 0x00};
    RDP_ASSERT_EQ(static_cast<int>(RdpNegotiation::parseRdpNegotiationResponse(incompleteHeader).status),
                  static_cast<int>(RdpNegotiation::ParseStatus::NeedMoreData));
}

RDP_TEST_CASE(rdp_negotiation_parser_keeps_unknown_protocol_non_tls) {
    const auto result = parseFragmented(responseFrame(0x00000020));
    RDP_ASSERT_EQ(static_cast<int>(result.status),
                  static_cast<int>(RdpNegotiation::ParseStatus::Complete));
    RDP_ASSERT(!RdpNegotiation::isTlsProtocol(result.selectedProtocol));
    RDP_ASSERT(std::string(RdpNegotiation::selectedProtocolName(result.selectedProtocol)) ==
               "UNKNOWN");
}
