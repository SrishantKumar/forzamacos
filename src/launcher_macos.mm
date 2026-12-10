#include "launcher_macos.h"
#include "iso_extractor.h"

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <WebKit/WebKit.h>

#include <atomic>
#include <cstdlib>
#include <fstream>
#include <mutex>
#include <sstream>
#include <thread>

namespace forza::engine {
namespace {

std::filesystem::path DefaultAppSupportDir() {
  if (const char* home = std::getenv("HOME")) {
    return std::filesystem::path(home) / "Library/Application Support/ForzaHorizon";
  }
  return std::filesystem::current_path() / "ForzaHorizonData";
}

std::filesystem::path ConfigPath(const std::filesystem::path& app_support) {
  return app_support / "engine_config.cfg";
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

NSString* DictToJsonString(NSDictionary* dict) {
  NSError* err = nil;
  NSData* data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&err];
  if (!data || err) return @"{}";
  return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

}  // namespace

EngineLaunchConfig LoadEngineConfig() {
  EngineLaunchConfig cfg;
  cfg.app_support_dir = DefaultAppSupportDir();
  cfg.game_root = cfg.app_support_dir / "game";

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
  out << "game_root=" << config.game_root.string() << "\n";
  out << "source_label=" << config.source_label << "\n";
  out << "resolution=" << config.resolution << "\n";
  out << "fullscreen=" << (config.fullscreen ? "true" : "false") << "\n";
}

}  // namespace forza::engine

@class ForzaDropView;

@interface ForzaLauncherHost : NSObject <NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate> {
 @public
  forza::engine::EngineLaunchConfig* config_;
  NSWindow* window_;
  WKWebView* webView_;
  bool loopDone_;
  bool shouldLaunch_;
  std::atomic<bool> extracting_;
  std::atomic<bool> cancelExtract_;
  std::thread worker_;
  std::string lastError_;
}
- (void)pushState;
- (void)handleDroppedPath:(NSString*)path;
- (void)startIsoImport:(const std::filesystem::path&)isoPath;
- (void)importFolder:(const std::filesystem::path&)folderPath;
@end

@interface ForzaDropView : NSView
@property(nonatomic, weak) ForzaLauncherHost* host;
@end

@implementation ForzaDropView

- (instancetype)initWithFrame:(NSRect)frameRect {
  self = [super initWithFrame:frameRect];
  if (self) {
    [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
  }
  return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
  NSPasteboard* pb = [sender draggingPasteboard];
  if ([pb canReadObjectForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}]) {
    return NSDragOperationCopy;
  }
  return NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
  NSPasteboard* pb = [sender draggingPasteboard];
  NSArray<NSURL*>* urls = [pb readObjectsForClasses:@[[NSURL class]]
                                            options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
  if (urls.count > 0 && self.host) {
    [self.host handleDroppedPath:urls.firstObject.path];
    return YES;
  }
  return NO;
}

@end

@implementation ForzaLauncherHost

- (void)dealloc {
  cancelExtract_.store(true);
  if (worker_.joinable()) worker_.join();
}

- (void)evalJS:(NSString*)script {
  if (!webView_) return;
  [webView_ evaluateJavaScript:script completionHandler:nil];
}

- (void)pushState {
  std::string err;
  const bool hasGame = forza::engine::ValidateGameDirectory(config_->game_root, err);
  NSString* sourceLabel = config_->source_label.empty()
                              ? @"Forza Horizon"
                              : [NSString stringWithUTF8String:config_->source_label.c_str()];
  if (!sourceLabel) sourceLabel = @"Forza Horizon";
  NSString* resStr = [NSString stringWithUTF8String:config_->resolution.c_str()];
  NSString* errStr = lastError_.empty() ? @"" : [NSString stringWithUTF8String:lastError_.c_str()];

  NSDictionary* state = @{
    @"hasGame": @(hasGame),
    @"extracting": @(extracting_.load()),
    @"sourceLabel": sourceLabel,
    @"resolution": resStr ?: @"960x540",
    @"fullscreen": @(config_->fullscreen),
    @"error": errStr ?: @""
  };
  [self evalJS:[NSString stringWithFormat:@"window.onEngineState(%@);",
                                          forza::engine::DictToJsonString(state)]];
}

- (void)handleDroppedPath:(NSString*)path {
  if (!path || extracting_.load()) return;
  std::filesystem::path p([path UTF8String]);
  std::error_code ec;
  if (std::filesystem::is_directory(p, ec)) {
    [self importFolder:p];
  } else {
    [self startIsoImport:p];
  }
}

- (void)importFolder:(const std::filesystem::path&)folderPath {
  if (extracting_.load()) return;
  std::string err;
  if (!forza::engine::ValidateGameDirectory(folderPath, err)) {
    lastError_ = err;
    [self pushState];
    return;
  }
  lastError_.clear();
  config_->game_root = folderPath;
  config_->source_label = folderPath.filename().string() + " (Folder)";
  forza::engine::SaveEngineConfig(*config_);
  [self pushState];
}

- (void)startIsoImport:(const std::filesystem::path&)isoPath {
  if (extracting_.load()) return;

  const auto probe = forza::engine::ProbeXboxIso(isoPath);
  if (!probe.valid || !probe.is_forza_horizon) {
    lastError_ = probe.error;
    [self pushState];
    return;
  }

  lastError_.clear();
  if (worker_.joinable()) worker_.join();
  extracting_.store(true);
  cancelExtract_.store(false);
  [self pushState];

  const std::filesystem::path dest = config_->app_support_dir / "game";
  const std::string isoName = isoPath.filename().string();

  worker_ = std::thread([self, isoPath, dest, isoName]() {
    std::string err;
    const bool ok = forza::engine::ExtractXboxIso(
        isoPath, dest,
        [self](const forza::engine::IsoExtractProgress& p) {
          NSString* cur = [NSString stringWithUTF8String:p.current_file.c_str()];
          NSDictionary* payload = @{
            @"filesDone": @(p.files_done),
            @"totalFiles": @(p.total_files),
            @"bytesDone": @(p.bytes_done),
            @"totalBytes": @(p.total_bytes),
            @"speedMbps": @(p.speed_mbps),
            @"currentFile": cur ?: @"",
            @"statusText": @"Importing Xbox 360 Disc Image..."
          };
          NSString* json = forza::engine::DictToJsonString(payload);
          dispatch_async(dispatch_get_main_queue(), ^{
            [self evalJS:[NSString stringWithFormat:@"window.onExtractProgress(%@);", json]];
          });
        },
        cancelExtract_, err);

    dispatch_async(dispatch_get_main_queue(), ^{
      extracting_.store(false);
      if (ok) {
        config_->game_root = dest;
        config_->source_label = isoName;
        forza::engine::SaveEngineConfig(*config_);
        NSDictionary* donePayload = @{
          @"filesDone": @(1),
          @"totalFiles": @(1),
          @"bytesDone": @(100),
          @"totalBytes": @(100),
          @"speedMbps": @(0),
          @"currentFile": @"Forza Horizon verified — starting engine...",
          @"statusText": @"Disc Verified — Launching Game!"
        };
        [self evalJS:[NSString stringWithFormat:@"window.onExtractProgress(%@);",
                                                forza::engine::DictToJsonString(donePayload)]];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(650 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
          shouldLaunch_ = true;
          loopDone_ = true;
        });
      } else {
        lastError_ = err;
        [self pushState];
      }
    });
  });
}

- (void)userContentController:(WKUserContentController*)userContentController
      didReceiveScriptMessage:(WKScriptMessage*)message {
  if (![message.body isKindOfClass:[NSDictionary class]]) return;
  NSDictionary* body = (NSDictionary*)message.body;
  NSString* action = body[@"action"];
  if (![action isKindOfClass:[NSString class]]) return;

  if ([action isEqualToString:@"ready"]) {
    [self pushState];
  } else if ([action isEqualToString:@"pickIso"]) {
    if (extracting_.load()) return;
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    panel.title = @"Choose Forza Horizon Xbox 360 ISO";
    panel.prompt = @"Select ISO";
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    if (@available(macOS 11.0, *)) {
      UTType* isoType = [UTType typeWithFilenameExtension:@"iso"];
      UTType* xisoType = [UTType typeWithFilenameExtension:@"xiso"];
      NSMutableArray* types = [NSMutableArray array];
      if (isoType) [types addObject:isoType];
      if (xisoType) [types addObject:xisoType];
      if (types.count > 0) panel.allowedContentTypes = types;
    }
    [panel beginSheetModalForWindow:window_ completionHandler:^(NSModalResponse resp) {
      if (resp == NSModalResponseOK && panel.URL) {
        [self startIsoImport:std::filesystem::path([panel.URL.path UTF8String])];
      }
    }];
  } else if ([action isEqualToString:@"pickFolder"]) {
    if (extracting_.load()) return;
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    panel.title = @"Choose Extracted Forza Horizon Game Folder";
    panel.prompt = @"Select Folder";
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    [panel beginSheetModalForWindow:window_ completionHandler:^(NSModalResponse resp) {
      if (resp == NSModalResponseOK && panel.URL) {
        [self importFolder:std::filesystem::path([panel.URL.path UTF8String])];
      }
    }];
  } else if ([action isEqualToString:@"cancelExtract"]) {
    cancelExtract_.store(true);
  } else if ([action isEqualToString:@"saveSettings"]) {
    NSString* res = body[@"resolution"];
    NSNumber* fs = body[@"fullscreen"];
    if ([res isKindOfClass:[NSString class]]) {
      config_->resolution = [res UTF8String];
    }
    if ([fs isKindOfClass:[NSNumber class]]) {
      config_->fullscreen = [fs boolValue];
    }
    forza::engine::SaveEngineConfig(*config_);
  } else if ([action isEqualToString:@"launchGame"]) {
    std::string err;
    if (!forza::engine::ValidateGameDirectory(config_->game_root, err)) {
      lastError_ = err;
      [self pushState];
      return;
    }
    forza::engine::SaveEngineConfig(*config_);
    shouldLaunch_ = true;
    loopDone_ = true;
  } else if ([action isEqualToString:@"openGithub"]) {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://github.com/SrishantKumar"]];
  } else if ([action isEqualToString:@"openDataFolder"]) {
    std::error_code ec;
    std::filesystem::create_directories(config_->app_support_dir, ec);
    NSString* path = [NSString stringWithUTF8String:config_->app_support_dir.c_str()];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:path]];
  }
}

- (void)webView:(WKWebView*)webView didFinishNavigation:(WKNavigation*)navigation {
  [self pushState];
}

- (void)webView:(WKWebView*)webView
    didFailNavigation:(WKNavigation*)navigation
            withError:(NSError*)error {
  NSLog(@"WKWebView didFailNavigation: %@", error);
}

- (void)webView:(WKWebView*)webView
    didFailProvisionalNavigation:(WKNavigation*)navigation
                       withError:(NSError*)error {
  NSLog(@"WKWebView didFailProvisionalNavigation: %@", error);
}

- (void)windowWillClose:(NSNotification*)notification {
  cancelExtract_.store(true);
  loopDone_ = true;
}

@end

namespace forza::engine {

bool RunForzaLauncher(EngineLaunchConfig& config) {
  @autoreleasepool {
    NSApplication* app = [NSApplication sharedApplication];
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];

    NSBundle* bundle = [NSBundle mainBundle];
    NSString* resPath = [bundle resourcePath];
    NSString* iconPath = [resPath stringByAppendingPathComponent:@"ForzaHorizon.icns"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:iconPath]) {
      NSImage* icon = [[NSImage alloc] initWithContentsOfFile:iconPath];
      if (icon) [app setApplicationIconImage:icon];
    }

    NSString* launcherDir = [resPath stringByAppendingPathComponent:@"launcher"];
    NSString* htmlPath = [launcherDir stringByAppendingPathComponent:@"index.html"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:htmlPath]) {
      // Fallback if launched unbundled during development.
      return true;
    }

    ForzaLauncherHost* host = [[ForzaLauncherHost alloc] init];
    host->config_ = &config;
    host->loopDone_ = false;
    host->shouldLaunch_ = false;
    host->extracting_.store(false);
    host->cancelExtract_.store(false);

    const NSRect frame = NSMakeRect(0, 0, 1080, 660);
    const NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                    NSWindowStyleMaskMiniaturizable |
                                    NSWindowStyleMaskFullSizeContentView;
    NSWindow* window = [[NSWindow alloc] initWithContentRect:frame
                                                   styleMask:style
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"Forza Horizon — Mac Engine";
    window.titleVisibility = NSWindowTitleHidden;
    window.titlebarAppearsTransparent = YES;
    window.movableByWindowBackground = YES;
    window.releasedWhenClosed = NO;
    window.backgroundColor = [NSColor colorWithRed:0.027 green:0.035 blue:0.055 alpha:1.0];
    [window center];
    window.delegate = host;
    host->window_ = window;

    ForzaDropView* rootView = [[ForzaDropView alloc] initWithFrame:frame];
    rootView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    rootView.host = host;

    WKWebViewConfiguration* wkConfig = [[WKWebViewConfiguration alloc] init];
    [wkConfig.userContentController addScriptMessageHandler:host name:@"forza"];

    WKWebView* webView = [[WKWebView alloc] initWithFrame:frame configuration:wkConfig];
    webView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    webView.navigationDelegate = host;
    host->webView_ = webView;

    [rootView addSubview:webView];
    window.contentView = rootView;

    [app finishLaunching];

    NSURL* htmlURL = [NSURL fileURLWithPath:htmlPath];
    NSURL* dirURL = [NSURL fileURLWithPath:launcherDir isDirectory:YES];
    [webView loadFileURL:htmlURL allowingReadAccessToURL:dirURL];

    [window makeKeyAndOrderFront:nil];
    [app activateIgnoringOtherApps:YES];

    while (!host->loopDone_) {
      @autoreleasepool {
        NSEvent* event = [app nextEventMatchingMask:NSEventMaskAny
                                          untilDate:[NSDate dateWithTimeIntervalSinceNow:0.03]
                                             inMode:NSDefaultRunLoopMode
                                            dequeue:YES];
        if (event) {
          [app sendEvent:event];
          [app updateWindows];
        }
      }
    }

    host->cancelExtract_.store(true);
    if (host->worker_.joinable()) host->worker_.join();

    [wkConfig.userContentController removeScriptMessageHandlerForName:@"forza"];
    window.delegate = nil;
    [window orderOut:nil];
    [window close];
    host->window_ = nil;
    host->webView_ = nil;

    // Drain any pending close events before handing Cocoa over to SDL3.
    for (int i = 0; i < 8; ++i) {
      NSEvent* event = [app nextEventMatchingMask:NSEventMaskAny
                                        untilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]
                                           inMode:NSDefaultRunLoopMode
                                          dequeue:YES];
      if (!event) break;
      [app sendEvent:event];
    }

    return host->shouldLaunch_;
  }
}

}  // namespace forza::engine
