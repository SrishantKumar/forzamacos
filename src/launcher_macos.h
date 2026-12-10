#pragma once

#include <filesystem>
#include <string>

namespace forza::engine {

struct EngineLaunchConfig {
  std::filesystem::path app_support_dir;
  std::filesystem::path game_root;
  std::string source_label;
  std::string resolution = "960x540";
  bool fullscreen = false;
};

// Loads persisted engine configuration from Application Support.
EngineLaunchConfig LoadEngineConfig();

// Saves engine configuration to Application Support.
void SaveEngineConfig(const EngineLaunchConfig& config);

// Shows the Forza Horizon Mac Engine launcher window.
// Returns true if the user is ready to launch the game, false if they closed the launcher.
bool RunForzaLauncher(EngineLaunchConfig& config);

}  // namespace forza::engine
