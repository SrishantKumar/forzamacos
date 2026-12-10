#include <cstdlib>
#include <filesystem>
#include <string_view>

#include <rex/app/title_app.h>
#include <rex/filesystem/file_system.h>
#include <rex/platform/file.h>
#include <rex/settings_registry.h>

#include "generated/default/ForzaHorizon_init.h"
#include "iso_extractor.h"
#include "launcher_macos.h"

class ForzaHorizonApp final : public rex::app::TitleApp {
 public:
  ForzaHorizonApp() : TitleApp("ForzaHorizon", kPPCImageConfig) {}

  void SetEngineConfig(forza::engine::EngineLaunchConfig cfg) {
    engine_config_ = std::move(cfg);
  }

 protected:
  rex::Result<void> OnConfigure(rex::SettingsRegistry& settings) override {
    auto result = TitleApp::OnConfigure(settings);
    if (!result) return result;
    constexpr auto layer = rex::SettingLayer::kTitle;
    if (!engine_config_.app_support_dir.empty()) {
      if (auto r = settings.SetText(layer, "app.root", engine_config_.app_support_dir.string()); !r) {
        return r;
      }
    } else if (const char* home = std::getenv("HOME")) {
      auto data = std::filesystem::path(home) / "Library/Application Support/ForzaHorizon";
      if (auto r = settings.SetText(layer, "app.root", data.string()); !r) return r;
    }
    if (auto r = settings.SetText(layer, "hid.mnk_mode", "true"); !r) return r;
    if (auto r = settings.SetText(layer, "ui.fullscreen",
                                  engine_config_.fullscreen ? "true" : "false");
        !r) {
      return r;
    }
    if (auto r = settings.SetText(layer, "ui.resolution",
                                  engine_config_.resolution.empty() ? "960x540"
                                                                    : engine_config_.resolution);
        !r) {
      return r;
    }
#ifdef FORZA_DIRECT_METAL
    if (auto r = settings.SetText(layer, "gpu.driver", "metal"); !r) return r;
    if (auto r = settings.SetText(layer, "gpu.metal.gpu_allow_invalid_fetch_constants", "true");
        !r) {
      return r;
    }
#else
    // The opening drive exceeds the SDK's default 480 MiB accounting cap.
    if (auto r = settings.SetText(layer, "runtime.title_memory_mb", "0"); !r) return r;
    if (auto r = settings.SetText(layer, "gpu.xenos.readback_memexport", "false"); !r) return r;
    if (auto r = settings.SetText(layer, "gpu.xenos.clear_memory_page_state", "false"); !r) {
      return r;
    }
    if (auto r = settings.SetText(layer, "gpu.vulkan.async_skip_incomplete_frames", "false"); !r) {
      return r;
    }
    if (auto r = settings.SetText(layer, "gpu.xenos.allow_invalid_fetch_constants", "true"); !r) {
      return r;
    }
#endif
    std::filesystem::path game_root = engine_config_.game_root;
    if (game_root.empty()) {
      auto resources = rex::platform::GetExecutableFolder().parent_path() / "Resources";
      game_root = resources / "game";
    }
    return settings.SetText(layer, "title.game_root", game_root.string());
  }

  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    auto configured = TitleApp::OnTitleLaunch(title);
    if (!configured) return configured;
    auto cache = root.Get() / "cache" / "utility";
    std::error_code error;
    std::filesystem::create_directories(cache, error);
    if (error) return rex::Err(rex::ErrorCategory::kIO, error.message());
    auto& fs = title.GetFileSystem();
    using namespace rex::filesystem;
    if (auto mounted = fs.Mount(
            {R"(\Device\ForzaUtility)", ProviderType::kHostDirectory, cache, MountFlags::kWritable,
             {}});
        !mounted) {
      return mounted;
    }
    return fs.Link("cache:", R"(\Device\ForzaUtility)");
  }

 private:
  forza::engine::EngineLaunchConfig engine_config_;
};

static int ForzaEngineMain(ForzaHorizonApp& app, const rex::CLIArgList& args) {
  bool skip_launcher = false;
  for (std::string_view arg : args.GetAll()) {
    if (arg == "--no-launcher" || arg == "--skip-launcher") {
      skip_launcher = true;
      break;
    }
  }

  auto cfg = forza::engine::LoadEngineConfig();
  if (!skip_launcher) {
    if (!forza::engine::RunForzaLauncher(cfg)) {
      return 0;
    }
  } else {
    std::string err;
    if (!forza::engine::ValidateGameDirectory(cfg.game_root, err)) {
      auto bundled = rex::platform::GetExecutableFolder().parent_path() / "Resources/game";
      if (forza::engine::ValidateGameDirectory(bundled, err)) {
        cfg.game_root = bundled;
      }
    }
  }

  app.SetEngineConfig(std::move(cfg));
  if (app.Init(args) && app.LaunchTitle()) {
    app.Run();
  }
  return app.Shutdown();
}

REX_TITLE_APP_MAIN(ForzaHorizonApp, ForzaEngineMain)
