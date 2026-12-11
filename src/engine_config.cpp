#include "launcher.h"

#include <TargetConditionals.h>
#include <cstdlib>
#include <fstream>
#include <system_error>

namespace forza::engine {
namespace {

std::filesystem::path DefaultAppSupportDir() {
  if (const char* home = std::getenv("HOME")) {
#if TARGET_OS_IOS
    return std::filesystem::path(home) / "Documents";
#else
    return std::filesystem::path(home) / "Library/Application Support/ForzaHorizon";
#endif
  }
  return std::filesystem::current_path() / "ForzaHorizonData";
}

std::filesystem::path ConfigPath(const std::filesystem::path& dir) {
  return dir / "engine_config.cfg";
}

std::string Trim(std::string s) {
  while (!s.empty() && (s.back() == '\r' || s.back() == '\n' || s.back() == ' ')) s.pop_back();
  size_t i = 0;
  while (i < s.size() && s[i] == ' ') ++i;
  return s.substr(i);
}

bool IsValidResolution(const std::string& res) {
  return res == "960x540" || res == "1280x720" || res == "1600x900" || res == "1920x1080";
}

}  // namespace

EngineLaunchConfig LoadEngineConfig() {
  EngineLaunchConfig cfg;
  cfg.app_support_dir = DefaultAppSupportDir();
  cfg.game_root = cfg.app_support_dir / "game";
#if TARGET_OS_IOS
  cfg.fullscreen = true;
#endif

  std::ifstream in(ConfigPath(cfg.app_support_dir));
  if (!in.is_open()) return cfg;

  std::string line;
  while (std::getline(in, line)) {
    const auto eq = line.find('=');
    if (eq == std::string::npos) continue;
    const std::string key = Trim(line.substr(0, eq));
    const std::string val = Trim(line.substr(eq + 1));
    if (key == "game_root" && !val.empty()) {
      cfg.game_root = val;
#if TARGET_OS_IOS
      // iPadOS can relocate Documents when an app is updated.
      if (val == "game" ||
          (val.starts_with("/private/var/mobile/Containers/Data/Application/") &&
           val.ends_with("/Documents/game"))) {
        cfg.game_root = cfg.app_support_dir / "game";
      }
#endif
    } else if (key == "source_label") {
      cfg.source_label = val;
    } else if (key == "resolution" && IsValidResolution(val)) {
      cfg.resolution = val;
    } else if (key == "fullscreen") {
      cfg.fullscreen = (val == "true" || val == "1");
    }
  }
  return cfg;
}

void SaveEngineConfig(const EngineLaunchConfig& config) {
  std::error_code ec;
  std::filesystem::create_directories(config.app_support_dir, ec);
  std::ofstream out(ConfigPath(config.app_support_dir), std::ios::trunc);
  if (!out.is_open()) return;
  auto game_root = config.game_root;
#if TARGET_OS_IOS
  if (game_root == config.app_support_dir / "game") game_root = "game";
#endif
  out << "game_root=" << game_root.string() << "\n";
  out << "source_label=" << config.source_label << "\n";
  out << "resolution=" << config.resolution << "\n";
  out << "fullscreen=" << (config.fullscreen ? "true" : "false") << "\n";
}

}  // namespace forza::engine
