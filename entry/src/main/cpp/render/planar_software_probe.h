#pragma once
#include <atomic>
#include <string>
// Synthetic Debug entry into the shared class, no network/user input.
std::string runOwnedPlanarSoftwareProbe(const std::atomic<bool>& cancelled);
