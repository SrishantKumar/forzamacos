#include "launcher.h"
#include "iso_extractor.h"
#include "mobile_settings.h"
#include "touch_controller_ios.h"
#import <Metal/Metal.h>

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <WebKit/WebKit.h>

#include <atomic>
#include <thread>



namespace forza::engine {
namespace {

NSString* DictToJsonString(NSDictionary* dict) {
  NSError* err = nil;
  NSData* data = [NSJSONSerialization dataWithJSONObject:dict options:0 error:&err];
  if (!data || err) return @"{}";
  return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

}  // namespace
}  // namespace forza::engine

@interface ForzaIOSLauncherVC
    : UIViewController <WKScriptMessageHandler, WKNavigationDelegate, UIDocumentPickerDelegate> {
 @public
  forza::engine::EngineLaunchConfig* config_;
  WKWebView* webView_;
  bool loopDone_;
  bool shouldLaunch_;
  bool pickingFolder_;
  std::atomic<bool> extracting_;
  std::atomic<bool> cancelExtract_;
  std::thread worker_;
  std::string lastError_;
}
- (void)pushState;
- (void)startIsoImport:(const std::filesystem::path&)isoPath
         securityScoped:(NSURL*)scopedURL;
- (void)importFolder:(const std::filesystem::path&)folderPath;
@end

@implementation ForzaIOSLauncherVC

- (void)dealloc {
  cancelExtract_.store(true);
  if (worker_.joinable()) worker_.join();
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
  return UIInterfaceOrientationMaskLandscape;
}

- (BOOL)prefersStatusBarHidden {
  return YES;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = [UIColor colorWithRed:0.027 green:0.035 blue:0.055 alpha:1.0];

  WKWebViewConfiguration* wkConfig = [[WKWebViewConfiguration alloc] init];
  [wkConfig.userContentController addScriptMessageHandler:self name:@"forza"];

  webView_ = [[WKWebView alloc] initWithFrame:self.view.bounds configuration:wkConfig];
  webView_.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  webView_.opaque = NO;
  webView_.backgroundColor = self.view.backgroundColor;
  webView_.scrollView.bounces = NO;
  webView_.scrollView.alwaysBounceVertical = NO;
  webView_.scrollView.alwaysBounceHorizontal = NO;
  webView_.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  webView_.navigationDelegate = self;
  [self.view addSubview:webView_];

  NSString* resPath = [[NSBundle mainBundle] resourcePath];
  NSString* launcherDir = [resPath stringByAppendingPathComponent:@"launcher"];
  NSString* htmlPath = [launcherDir stringByAppendingPathComponent:@"index.html"];
  NSURL* htmlURL = [NSURL fileURLWithPath:htmlPath];
  NSURL* dirURL = [NSURL fileURLWithPath:launcherDir isDirectory:YES];
  [webView_ loadFileURL:htmlURL allowingReadAccessToURL:dirURL];
}

- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  if (webView_) webView_.frame = self.view.bounds;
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
    @"fullscreen": @(true),
    @"isMobile": @(true),
    @"isPhone": @(UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone),
    @"mobileOptions": forza::engine::MobileOptions(),
    @"recommendation": forza::engine::DeviceRecommendation(),
    @"error": errStr ?: @""
  };
  [self evalJS:[NSString stringWithFormat:@"window.onEngineState(%@);",
                                          forza::engine::DictToJsonString(state)]];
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

- (void)startIsoImport:(const std::filesystem::path&)isoPath
         securityScoped:(NSURL*)scopedURL {
  if (extracting_.load()) {
    if (scopedURL) [scopedURL stopAccessingSecurityScopedResource];
    return;
  }

  const auto probe = forza::engine::ProbeXboxIso(isoPath);
  if (!probe.valid || !probe.is_forza_horizon) {
    if (scopedURL) [scopedURL stopAccessingSecurityScopedResource];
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

  worker_ = std::thread([self, isoPath, dest, isoName, scopedURL]() {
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

    if (scopedURL) [scopedURL stopAccessingSecurityScopedResource];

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
    pickingFolder_ = false;
    UTType* isoType = [UTType typeWithFilenameExtension:@"iso"];
    NSMutableArray<UTType*>* types = [NSMutableArray arrayWithObject:UTTypeData];
    if (isoType) [types insertObject:isoType atIndex:0];
    UIDocumentPickerViewController* picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
  } else if ([action isEqualToString:@"pickFolder"]) {
    if (extracting_.load()) return;
    pickingFolder_ = true;
    UIDocumentPickerViewController* picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
  } else if ([action isEqualToString:@"cancelExtract"]) {
    cancelExtract_.store(true);
  } else if ([action isEqualToString:@"editControls"]) {
    forza::engine::PreviewXboxLayout((__bridge void*)self.view);
  } else if ([action isEqualToString:@"mobileSettings"]) {
    if (!forza::engine::SaveGraphicsOptions(body)) return;
    [self pushState];
  } else if ([action isEqualToString:@"saveSettings"]) {
    NSString* res = body[@"resolution"];
    if ([res isKindOfClass:[NSString class]]) {
      config_->resolution = [res UTF8String];
    }
    config_->fullscreen = true;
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
    [[UIApplication sharedApplication]
                  openURL:[NSURL URLWithString:@"https://github.com/SrishantKumar"]
                  options:@{}
        completionHandler:nil];
  }
}

- (void)documentPicker:(UIDocumentPickerViewController*)controller
    didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
  if (urls.count == 0) return;
  NSURL* url = urls.firstObject;
  const BOOL scoped = [url startAccessingSecurityScopedResource];
  std::filesystem::path p([url.path UTF8String]);
  if (pickingFolder_) {
    [self importFolder:p];
    if (scoped) [url stopAccessingSecurityScopedResource];
  } else {
    [self startIsoImport:p securityScoped:(scoped ? url : nil)];
  }
}

- (void)webView:(WKWebView*)webView didFinishNavigation:(WKNavigation*)navigation {
  [self pushState];
}

@end

namespace forza::engine {

bool RunForzaLauncher(EngineLaunchConfig& config) {
  @autoreleasepool {
    NSString* resPath = [[NSBundle mainBundle] resourcePath];
    NSString* htmlPath = [[resPath stringByAppendingPathComponent:@"launcher"]
        stringByAppendingPathComponent:@"index.html"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:htmlPath]) {
      return true;
    }

    UIWindowScene* activeScene = nil;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
      if ([scene isKindOfClass:[UIWindowScene class]]) {
        activeScene = (UIWindowScene*)scene;
        break;
      }
    }

    UIWindow* window = activeScene ? [[UIWindow alloc] initWithWindowScene:activeScene]
                                   : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    if (activeScene) {
      window.frame = activeScene.coordinateSpace.bounds;
    }
    ForzaIOSLauncherVC* vc = [[ForzaIOSLauncherVC alloc] init];
    vc->config_ = &config;
    vc->loopDone_ = false;
    vc->shouldLaunch_ = false;
    vc->pickingFolder_ = false;
    vc->extracting_.store(false);
    vc->cancelExtract_.store(false);

    window.rootViewController = vc;
    [window makeKeyAndVisible];

    while (!vc->loopDone_) {
      @autoreleasepool {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.03, true);
      }
    }

    vc->cancelExtract_.store(true);
    if (vc->worker_.joinable()) vc->worker_.join();

    [vc->webView_.configuration.userContentController removeScriptMessageHandlerForName:@"forza"];
    window.hidden = YES;
    window.rootViewController = nil;
    window = nil;

    for (int i = 0; i < 4; ++i) {
      CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    }

    return vc->shouldLaunch_;
  }
}

}  // namespace forza::engine
