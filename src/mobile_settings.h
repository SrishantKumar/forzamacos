#pragma once

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif
#include <string>
#include <filesystem>

namespace forza::engine {
#ifdef __OBJC__
NSDictionary* DeviceRecommendation();
NSDictionary* MobileOptions();
bool SaveGraphicsOptions(NSDictionary* options);
#endif
struct MobileSettings {
  std::string resolution;
  std::string graphics;
  bool async_shaders;
  bool show_fps;
};
MobileSettings LoadMobileSettings();
std::filesystem::path MobileGameRoot(const std::filesystem::path& source, const std::string& graphics);
}
