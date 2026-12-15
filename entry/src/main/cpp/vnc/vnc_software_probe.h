#pragma once
#include <atomic>
#include <string>
// Only fixed original fixtures are accepted; no user/network input or output lease escapes.
std::string runVncSoftwareFormatProbe(const std::atomic<bool>& cancelled);
