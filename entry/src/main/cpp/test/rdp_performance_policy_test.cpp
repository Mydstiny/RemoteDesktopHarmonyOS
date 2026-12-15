/**
 * rdp_performance_policy_test.cpp - RDP graphics and LAN performance policy tests
 */

#include "test_runner.h"
#include "rdp/rdp_performance_policy.h"

RDP_TEST_CASE(rdp_performance_policy_prefers_gfx_h264_when_available) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(true, true);
    RDP_ASSERT(settings.networkAutoDetect);
    RDP_ASSERT_EQ(settings.connectionType, 6U);
    RDP_ASSERT(settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT(settings.remoteFxCodec);
    RDP_ASSERT(settings.gfxH264);
    RDP_ASSERT_EQ(settings.frameAcknowledge, 2U);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, true),
                  RdpPerformancePolicy::GraphicsMode::GfxH264);
}

RDP_TEST_CASE(rdp_performance_policy_falls_back_when_h264_missing) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(true, false);
    RDP_ASSERT(settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT(settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, false),
                  RdpPerformancePolicy::GraphicsMode::Gfx);
}

RDP_TEST_CASE(rdp_performance_policy_keeps_gdi_fallback_when_gfx_missing) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(false, false);
    RDP_ASSERT(settings.networkAutoDetect);
    RDP_ASSERT_EQ(settings.connectionType, 6U);
    RDP_ASSERT(!settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT(!settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(false, false),
                  RdpPerformancePolicy::GraphicsMode::GdiFallback);
}

RDP_TEST_CASE(rdp_performance_policy_requires_gfx_consumer_before_advertising_gfx) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(true, true, false);
    RDP_ASSERT(!settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT(!settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, true, false),
                  RdpPerformancePolicy::GraphicsMode::GdiFallback);
}

RDP_TEST_CASE(rdp_performance_policy_keeps_gdi_when_gfx_reset_path_is_not_safe) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(true, true, true, false);
    RDP_ASSERT(!settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT(!settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, true, true, false),
                  RdpPerformancePolicy::GraphicsMode::GdiFallback);
}

RDP_TEST_CASE(rdp_performance_policy_keeps_gfx_but_blocks_unproven_h264_path) {
    RdpPerformancePolicy::Settings settings =
        RdpPerformancePolicy::RecommendedLanSettings(true, true, true, true, false);
    RDP_ASSERT(settings.supportGraphicsPipeline);
    RDP_ASSERT(settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, true, true, true, false),
                  RdpPerformancePolicy::GraphicsMode::Gfx);
}

RDP_TEST_CASE(rdp_performance_policy_user_mode_names_are_a_closed_set) {
    using RdpPerformancePolicy::IsKnownUserGraphicsModeName;
    using RdpPerformancePolicy::ParseUserGraphicsMode;
    using RdpPerformancePolicy::UserGraphicsMode;
    RDP_ASSERT(IsKnownUserGraphicsModeName("auto"));
    RDP_ASSERT(IsKnownUserGraphicsModeName("classic"));
    RDP_ASSERT(IsKnownUserGraphicsModeName("compat"));
    RDP_ASSERT(!IsKnownUserGraphicsModeName(""));
    RDP_ASSERT(!IsKnownUserGraphicsModeName("Auto"));
    RDP_ASSERT(!IsKnownUserGraphicsModeName("gfx"));
    RDP_ASSERT(!IsKnownUserGraphicsModeName("remotefx"));
    RDP_ASSERT(ParseUserGraphicsMode("classic") == UserGraphicsMode::Classic);
    RDP_ASSERT(ParseUserGraphicsMode("compat") == UserGraphicsMode::Compat);
    RDP_ASSERT(ParseUserGraphicsMode("auto") == UserGraphicsMode::Auto);
    // Unknown names never select an explicit mode.
    RDP_ASSERT(ParseUserGraphicsMode("gfx") == UserGraphicsMode::Auto);
    RDP_ASSERT(ParseUserGraphicsMode("") == UserGraphicsMode::Auto);
    RDP_ASSERT(std::string(RdpPerformancePolicy::UserGraphicsModeName(UserGraphicsMode::Classic)) == "classic");
    RDP_ASSERT(std::string(RdpPerformancePolicy::UserGraphicsModeName(UserGraphicsMode::Compat)) == "compat");
    RDP_ASSERT(std::string(RdpPerformancePolicy::UserGraphicsModeName(UserGraphicsMode::Auto)) == "auto");
}

RDP_TEST_CASE(rdp_performance_policy_release_builds_treat_user_modes_as_auto) {
    using RdpPerformancePolicy::EffectiveUserGraphicsMode;
    using RdpPerformancePolicy::UserGraphicsMode;
    RDP_ASSERT(EffectiveUserGraphicsMode(UserGraphicsMode::Classic, false) == UserGraphicsMode::Auto);
    RDP_ASSERT(EffectiveUserGraphicsMode(UserGraphicsMode::Compat, false) == UserGraphicsMode::Auto);
    RDP_ASSERT(EffectiveUserGraphicsMode(UserGraphicsMode::Auto, false) == UserGraphicsMode::Auto);
    RDP_ASSERT(EffectiveUserGraphicsMode(UserGraphicsMode::Classic, true) == UserGraphicsMode::Classic);
    RDP_ASSERT(EffectiveUserGraphicsMode(UserGraphicsMode::Compat, true) == UserGraphicsMode::Compat);
}

RDP_TEST_CASE(rdp_performance_policy_explicit_auto_matches_the_default) {
    using RdpPerformancePolicy::UserGraphicsMode;
    const RdpPerformancePolicy::Settings implicit = RdpPerformancePolicy::RecommendedLanSettings(true, true);
    const RdpPerformancePolicy::Settings autoMode = RdpPerformancePolicy::RecommendedLanSettings(
        true, true, true, true, true, UserGraphicsMode::Auto);
    RDP_ASSERT(implicit.supportGraphicsPipeline == autoMode.supportGraphicsPipeline);
    RDP_ASSERT(implicit.remoteFxCodec == autoMode.remoteFxCodec);
    RDP_ASSERT(implicit.gfxH264 == autoMode.gfxH264);
    // Auto keeps the fallback priority: a failed GFX endpoint turns GFX and RemoteFX off.
    const RdpPerformancePolicy::Settings fallback = RdpPerformancePolicy::RecommendedLanSettings(
        false, true, true, true, true, UserGraphicsMode::Auto);
    RDP_ASSERT(!fallback.supportGraphicsPipeline);
    RDP_ASSERT(!fallback.remoteFxCodec);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(false, true, true, true, true, UserGraphicsMode::Auto),
                  RdpPerformancePolicy::GraphicsMode::GdiFallback);
}

RDP_TEST_CASE(rdp_performance_policy_classic_mode_is_gfx_off_remotefx_on) {
    using RdpPerformancePolicy::UserGraphicsMode;
    // Whatever the negotiated defaults or a pending fallback say, Classic is the user's choice.
    for (int gfxAvailable = 0; gfxAvailable < 2; ++gfxAvailable) {
        const RdpPerformancePolicy::Settings settings = RdpPerformancePolicy::RecommendedLanSettings(
            gfxAvailable != 0, true, true, true, true, UserGraphicsMode::Classic);
        RDP_ASSERT(!settings.supportGraphicsPipeline);
        RDP_ASSERT(settings.remoteFxCodec);
        RDP_ASSERT(!settings.gfxH264);
        RDP_ASSERT(settings.supportDynamicChannels);
        RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(
                          gfxAvailable != 0, true, true, true, true, UserGraphicsMode::Classic),
                      RdpPerformancePolicy::GraphicsMode::ClassicRemoteFx);
    }
    RDP_ASSERT(std::string(RdpPerformancePolicy::GraphicsModeName(
        RdpPerformancePolicy::GraphicsMode::ClassicRemoteFx)) == "classic-remotefx");
}

RDP_TEST_CASE(rdp_performance_policy_compat_mode_turns_gfx_and_remotefx_off) {
    using RdpPerformancePolicy::UserGraphicsMode;
    const RdpPerformancePolicy::Settings settings = RdpPerformancePolicy::RecommendedLanSettings(
        true, true, true, true, true, UserGraphicsMode::Compat);
    RDP_ASSERT(!settings.supportGraphicsPipeline);
    RDP_ASSERT(!settings.remoteFxCodec);
    RDP_ASSERT(!settings.gfxH264);
    RDP_ASSERT(settings.supportDynamicChannels);
    RDP_ASSERT_EQ(RdpPerformancePolicy::SelectGraphicsMode(true, true, true, true, true, UserGraphicsMode::Compat),
                  RdpPerformancePolicy::GraphicsMode::GdiFallback);
}

RDP_TEST_CASE(rdp_performance_policy_user_modes_never_enable_h264) {
    using RdpPerformancePolicy::UserGraphicsMode;
    // The H.264 gate (rdpGfxH264PathSafe) is unchanged: no user mode can open AVC.
    for (int mode = 0; mode < 3; ++mode) {
        const RdpPerformancePolicy::Settings settings = RdpPerformancePolicy::RecommendedLanSettings(
            true, true, true, true, false, static_cast<UserGraphicsMode>(mode));
        RDP_ASSERT(!settings.gfxH264);
    }
}

RDP_TEST_CASE(rdp_performance_policy_only_auto_consumes_the_scoped_gfx_fallback) {
    using RdpPerformancePolicy::ShouldConsumeScopedGfxFallback;
    using RdpPerformancePolicy::UserGraphicsMode;
    RDP_ASSERT(ShouldConsumeScopedGfxFallback(UserGraphicsMode::Auto));
    RDP_ASSERT(!ShouldConsumeScopedGfxFallback(UserGraphicsMode::Classic));
    RDP_ASSERT(!ShouldConsumeScopedGfxFallback(UserGraphicsMode::Compat));
}
