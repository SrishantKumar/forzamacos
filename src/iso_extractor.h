#pragma once

#include <atomic>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>

namespace forza::engine {

struct IsoProbeResult {
  bool valid = false;
  bool is_forza_horizon = false;
  uint64_t game_offset = 0;
  uint64_t total_files = 0;
  uint64_t total_bytes = 0;
  std::string error;
};

struct IsoExtractProgress {
  uint64_t files_done = 0;
  uint64_t total_files = 0;
  uint64_t bytes_done = 0;
  uint64_t total_bytes = 0;
  double speed_mbps = 0.0;
  std::string current_file;
};

using IsoProgressCallback = std::function<void(const IsoExtractProgress&)>;

// Validates an Xbox 360 GDFX .iso image and collects file/byte totals without extracting.
IsoProbeResult ProbeXboxIso(const std::filesystem::path& iso_path);

// Extracts an Xbox 360 GDFX .iso image into `destination_dir` (atomically marked ready).
bool ExtractXboxIso(const std::filesystem::path& iso_path,
                    const std::filesystem::path& destination_dir,
                    const IsoProgressCallback& on_progress,
                    const std::atomic<bool>& cancel_flag,
                    std::string& error_out);

// Checks whether a directory holds a complete extracted Forza Horizon disc tree.
bool ValidateGameDirectory(const std::filesystem::path& game_dir, std::string& error_out);

}  // namespace forza::engine
