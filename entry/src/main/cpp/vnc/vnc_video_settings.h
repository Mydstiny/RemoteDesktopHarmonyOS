/** VNC request validation shared by every native entry (including reconnect). */
#ifndef VNC_VIDEO_SETTINGS_H
#define VNC_VIDEO_SETTINGS_H
#include "extensions/protocol_adapter.h"
#include <string>
namespace VncVideoSettings {
inline bool validate(const ConnectionConfig& config, std::string& error) {
    error.clear();
    const auto& quality = config.vncImageQualityPreset;
    const auto& encoding = config.vncPreferredEncoding;
    const auto& depth = config.vncColorDepth;
    if ((quality != "speed" && quality != "balanced" && quality != "quality" && quality != "custom") ||
        (encoding != "auto" && encoding != "zrle" && encoding != "hextile" &&
         encoding != "tight" && encoding != "raw") ||
        (depth != "auto" && depth != "32" && depth != "16" && depth != "8") ||
        (config.vncFrameRateLimit != 0 && config.vncFrameRateLimit != 15 &&
         config.vncFrameRateLimit != 30 && config.vncFrameRateLimit != 60) ||
        config.vncJpegQuality < 0 || config.vncJpegQuality > 9) {
        error = "VNC 画质配置无效 [E-VNC-VIDEO-CONFIG]";
        return false;
    }
    return true;
}
} // namespace VncVideoSettings
#endif
