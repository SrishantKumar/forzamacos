#pragma once

#include <filesystem>
#include <string>

namespace rex::gpu { class IGraphicsSystem; }

namespace forza::engine {

struct EngineLaunchConfig {
  std::filesystem::path app_support_dir;
  std::filesystem::path game_root;
  std::string source_label;
  std::string resolution = "960x540";
  bool fullscreen = false;
};

EngineLaunchConfig LoadEngineConfig();
void SaveEngineConfig(const EngineLaunchConfig& config);

void ShowMacFrameRate(void* window, rex::gpu::IGraphicsSystem& graphics);
void HideMacFrameRate();

// Shows the Forza Horizon Engine launcher UI.
// Returns true if the user is ready to launch the game, false if closed.
bool RunForzaLauncher(EngineLaunchConfig& config);

}  // namespace forza::engine
