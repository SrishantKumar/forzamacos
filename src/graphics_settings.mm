#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <cstdlib>
#include "mobile_settings.h"

namespace forza::engine {
NSDictionary* DeviceRecommendation() {
  static NSDictionary* recommendation;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    NSString* chip = gpu.name ?: @"Unknown GPU";
    double ram = NSProcessInfo.processInfo.physicalMemory / 1073741824.0;
    BOOL high = ([chip containsString:@"Apple M"] || [gpu supportsFamily:MTLGPUFamilyApple9]) && ram >= 7.0;
#if TARGET_OS_OSX
    high = ram >= 15 && ([chip containsString:@"Pro"] || [chip containsString:@"Max"] ||
                         [chip containsString:@"Ultra"] || [gpu supportsFamily:MTLGPUFamilyApple9]);
#endif
    recommendation = @{@"device": [NSString stringWithFormat:@"%@ · %.1f GiB RAM", chip, ram],
                       @"resolution": high ? @"1280x720" : @"854x480",
                       @"graphics": high ? @"balanced" : @"low", @"async": @YES};
  });
  return recommendation;
}

NSDictionary* MobileOptions() {
  NSDictionary* saved = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"ForzaGraphics"];
  NSMutableDictionary* options = [DeviceRecommendation() mutableCopy];
  options[@"fps"] = @NO;
  if (saved) [options addEntriesFromDictionary:saved];
  return options;
}

bool SaveGraphicsOptions(NSDictionary* body) {
    if (![@[@"640x360", @"854x480", @"960x540", @"1280x720", @"1600x900", @"1920x1080"] containsObject:body[@"resolution"]] ||
        ![@[@"low", @"balanced", @"high"] containsObject:body[@"graphics"]] ||
        ![body[@"async"] isKindOfClass:NSNumber.class] || ![body[@"fps"] isKindOfClass:NSNumber.class]) return false;
    [NSUserDefaults.standardUserDefaults setObject:
        @{@"resolution":body[@"resolution"], @"graphics":body[@"graphics"],
          @"async":body[@"async"], @"fps":body[@"fps"]} forKey:@"ForzaGraphics"];
  return true;
}

// Keep the user's extracted disc intact. Mirror only the ancestors of the
// replacement XML; every other file or directory is a link to the original.
std::filesystem::path MobileGameRoot(const std::filesystem::path& source, const std::string& graphics) {
  if (graphics == "high" || source.empty()) return source;
  namespace fs = std::filesystem;
  const fs::path relative = "media/tracks/colorado/TrackSettings.xml";
  NSString* input = [NSString stringWithUTF8String:(source / relative).c_str()];
  NSMutableString* xml = [[NSString stringWithContentsOfFile:input
      encoding:NSUTF8StringEncoding error:nil] mutableCopy];
  if (!xml) return source;
  const bool low = graphics == "low";
  NSDictionary* changes = @{
    @"FacesPerFrame": low ? @"1" : @"2", @"MeshLimit": low ? @"45" : @"140",
    @"DynamicCubemap": low ? @"0" : @"1", @"NonFocusCarProjectedShadows": @"0",
    @"FocusCarProjectedShadows": low ? @"0" : @"1", @"CrowdSize": low ? @"32" : @"256",
    @"InGameShadowEnd": low ? @"55" : @"115", @"mainScene": low ? @"170" : @"255"
  };
  for (NSString* key in changes) {
    NSString* pattern = [NSString stringWithFormat:@"\\b%@=\"[0-9.]+\"", key];
    NSString* replacement = [NSString stringWithFormat:@"%@=\"%@\"", key, changes[key]];
    [xml replaceOccurrencesOfString:pattern withString:replacement options:NSRegularExpressionSearch
                              range:NSMakeRange(0, xml.length)];
  }
  struct TemporaryProfile {
    fs::path path;
    ~TemporaryProfile() {
      std::error_code ec;
      if (!path.empty()) fs::remove_all(path, ec);
    }
  };
  static TemporaryProfile profile;
  try {
    auto pattern = (fs::path(NSTemporaryDirectory().fileSystemRepresentation) /
                    "ForzaTrackProfile-XXXXXX").string();
    if (!mkdtemp(pattern.data())) return source;
    profile.path = pattern;
    const auto& root = profile.path;
    fs::path prefix;
    for (const auto& part : relative) {
      fs::create_directory(root / prefix);
      for (const auto& entry : fs::directory_iterator(source / prefix)) {
        auto name = entry.path().filename();
        if (name == part) continue;
        fs::create_symlink(entry.path(), root / prefix / name);
      }
      prefix /= part;
    }
    NSString* output = [NSString stringWithUTF8String:(root / relative).c_str()];
    if ([xml writeToFile:output atomically:YES encoding:NSUTF8StringEncoding error:nil]) return root;
  } catch (const fs::filesystem_error& error) {
    NSLog(@"Track profile unavailable: %s", error.what());
  }
  return source;
}

MobileSettings LoadMobileSettings() {
  NSDictionary* options = MobileOptions();
  return {[options[@"resolution"] UTF8String], [options[@"graphics"] UTF8String],
          [options[@"async"] boolValue] != NO, [options[@"fps"] boolValue] != NO};
}
}
