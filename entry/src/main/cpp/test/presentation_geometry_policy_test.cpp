#include "test_runner.h"
#include "render/presentation_geometry_policy.h"
#include "render/decoder_output_policy.h"

RDP_TEST_CASE(presentation_geometry_policy_prefers_current_raw_frame_size) {
    const auto selected = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::RawBgra,
        2560, 1600,
        1280, 720,
        1600, 900,
        1920, 1080);
    RDP_ASSERT_EQ(selected.width, 1280);
    RDP_ASSERT_EQ(selected.height, 720);
}

RDP_TEST_CASE(presentation_geometry_policy_keeps_oes_logical_size) {
    const auto selected = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::Oes,
        2560, 1440,
        1600, 900,
        1600, 900,
        1920, 1080);
    RDP_ASSERT_EQ(selected.width, 2560);
    RDP_ASSERT_EQ(selected.height, 1440);
}

RDP_TEST_CASE(presentation_geometry_policy_uses_path_fallback_before_first_frame) {
    const auto raw = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::RawBgra,
        0, 0,
        0, 0,
        1600, 900,
        1920, 1080);
    RDP_ASSERT_EQ(raw.width, 1600);
    RDP_ASSERT_EQ(raw.height, 900);

    const auto oes = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::Oes,
        0, 0,
        0, 0,
        1600, 900,
        1920, 1080);
    RDP_ASSERT_EQ(oes.width, 1920);
    RDP_ASSERT_EQ(oes.height, 1080);
}

RDP_TEST_CASE(presentation_geometry_policy_raw_uses_logical_only_before_texture) {
    const auto selected = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::RawBgra,
        2560, 1600,
        0, 0,
        0, 0,
        1920, 1080);
    RDP_ASSERT_EQ(selected.width, 2560);
    RDP_ASSERT_EQ(selected.height, 1600);
}

RDP_TEST_CASE(presentation_geometry_policy_does_not_cross_contaminate_paths) {
    const auto raw = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::RawBgra,
        0, 0,
        1600, 900,
        1600, 900,
        1920, 1080);
    const auto oes = Render::SelectPresentationGeometry(
        Render::PresentationPathKind::Oes,
        0, 0,
        1600, 900,
        1600, 900,
        1920, 1080);
    RDP_ASSERT(raw.width != oes.width);
    RDP_ASSERT(raw.height != oes.height);
}

RDP_TEST_CASE(decoder_output_policy_uses_the_visible_picture_from_the_padded_hevc_sample) {
    const auto picture = Render::ResolveDecoderPicture({128, 128}, {256, 128}, 0, 0, 255, 127);
    RDP_ASSERT_EQ(picture.width, 128);
    RDP_ASSERT_EQ(picture.height, 128);
}

RDP_TEST_CASE(decoder_output_policy_falls_back_to_complete_crop_before_configured_size) {
    auto picture = Render::ResolveDecoderPicture({128, 0}, {256, 256}, 4, 6, 131, 165);
    RDP_ASSERT_EQ(picture.width, 128);
    RDP_ASSERT_EQ(picture.height, 160);
    picture = Render::ResolveDecoderPicture({0, 0}, {256, 256}, 0, 0, INT32_MAX, 165);
    RDP_ASSERT_EQ(picture.width, 256);
    RDP_ASSERT_EQ(picture.height, 256);
    picture = Render::ResolveDecoderPicture({0, 65536}, {0, 12}, -1, -1, -1, -1);
    RDP_ASSERT_EQ(picture.width, 0);
    RDP_ASSERT_EQ(picture.height, 0);
}

RDP_TEST_CASE(decoder_output_policy_reserves_large_input_by_area_for_landscape_or_portrait) {
    constexpr int kMiB = 1024 * 1024;
    RDP_ASSERT_EQ(Render::DecoderInputCapacityHint({3840, 2160}), 8 * kMiB);
    RDP_ASSERT_EQ(Render::DecoderInputCapacityHint({2160, 3840}), 8 * kMiB);
    RDP_ASSERT_EQ(Render::DecoderInputCapacityHint({2560, 1440}), 4 * kMiB);
    RDP_ASSERT_EQ(Render::DecoderInputCapacityHint({1920, 1080}), 0);
    RDP_ASSERT_EQ(Render::DecoderInputCapacityHint({INT32_MAX, INT32_MAX}), 0);
}

RDP_TEST_CASE(decoder_output_policy_reports_one_error_per_run_of_three_truncations) {
    Render::DecoderInputTruncationRun run;
    RDP_ASSERT(!run.RecordTruncation());
    RDP_ASSERT(!run.RecordTruncation());
    run.RecordAcceptedInput();
    RDP_ASSERT(!run.RecordTruncation());
    RDP_ASSERT(!run.RecordTruncation());
    RDP_ASSERT(run.RecordTruncation());
    RDP_ASSERT(!run.RecordTruncation());
    run.RecordAcceptedInput();
    RDP_ASSERT(!run.RecordTruncation());
    RDP_ASSERT(!run.RecordTruncation());
    RDP_ASSERT(run.RecordTruncation());
}
