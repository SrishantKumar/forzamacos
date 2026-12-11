#include "touch_controller_ios.h"
#include "mobile_settings.h"

#import <SDL3/SDL.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace {

constexpr int kNumButtons = 15;
constexpr int kNumAxes = 6;

struct VirtualPadState {
  SDL_JoystickID joy_id = 0;
  SDL_Joystick* joystick = nullptr;
};

VirtualPadState g_pad;
__weak UIView* g_overlay_view = nil;

void EnsureVirtualJoystick() {
  if (g_pad.joystick) return;
  SDL_VirtualJoystickDesc desc;
  SDL_INIT_INTERFACE(&desc);
  desc.type = SDL_JOYSTICK_TYPE_GAMEPAD;
  desc.naxes = kNumAxes;
  desc.nbuttons = kNumButtons;
  desc.button_mask = (1u << kNumButtons) - 1u;
  desc.axis_mask = (1u << kNumAxes) - 1u;
  desc.name = "Forza Touch Xbox Controller";

  g_pad.joy_id = SDL_AttachVirtualJoystick(&desc);
  if (g_pad.joy_id != 0) {
    g_pad.joystick = SDL_OpenJoystick(g_pad.joy_id);
  }
}

void DestroyVirtualJoystick() {
  if (g_pad.joystick) {
    SDL_CloseJoystick(g_pad.joystick);
    g_pad.joystick = nullptr;
  }
  if (g_pad.joy_id != 0) {
    SDL_DetachVirtualJoystick(g_pad.joy_id);
    g_pad.joy_id = 0;
  }
}

void SendButton(SDL_GamepadButton btn, bool down) {
  EnsureVirtualJoystick();
  if (g_pad.joystick) {
    SDL_SetJoystickVirtualButton(g_pad.joystick, static_cast<int>(btn), down);
  }
}

void SendAxis(SDL_GamepadAxis axis, Sint16 val) {
  EnsureVirtualJoystick();
  if (g_pad.joystick) {
    SDL_SetJoystickVirtualAxis(g_pad.joystick, static_cast<int>(axis), val);
  }
}

}  // namespace

@interface ForzaTouchButton : UIView
@property(nonatomic, assign) SDL_GamepadButton button;
@property(nonatomic, assign) BOOL isTrigger;
@property(nonatomic, assign) SDL_GamepadAxis triggerAxis;
@property(nonatomic, strong) UIColor* accentColor;
@property(nonatomic, strong) UILabel* titleLabel;
@property(nonatomic, assign) BOOL pressed;
- (instancetype)initWithFrame:(CGRect)frame
                        title:(NSString*)title
                       accent:(UIColor*)accent
                       button:(SDL_GamepadButton)btn
                        round:(BOOL)isRound;
- (instancetype)initTriggerWithFrame:(CGRect)frame
                               title:(NSString*)title
                              accent:(UIColor*)accent
                                axis:(SDL_GamepadAxis)axis;
@end

@implementation ForzaTouchButton

- (instancetype)initWithFrame:(CGRect)frame
                        title:(NSString*)title
                       accent:(UIColor*)accent
                       button:(SDL_GamepadButton)btn
                        round:(BOOL)isRound {
  self = [super initWithFrame:frame];
  if (self) {
    _button = btn;
    _accentColor = accent;
    _isTrigger = NO;
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.54];
    self.layer.cornerRadius = isRound ? frame.size.width * 0.5 : 12.0;
    self.layer.borderWidth = 1.6;
    self.layer.borderColor = [accent colorWithAlphaComponent:0.78].CGColor;

    _titleLabel = [[UILabel alloc] initWithFrame:self.bounds];
    _titleLabel.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _titleLabel.text = title;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.textColor = [UIColor colorWithWhite:0.98 alpha:0.95];
    _titleLabel.font = [UIFont systemFontOfSize:(frame.size.height < 40 ? 12 : 16)
                                         weight:UIFontWeightBold];
    [self addSubview:_titleLabel];
  }
  return self;
}

- (instancetype)initTriggerWithFrame:(CGRect)frame
                               title:(NSString*)title
                              accent:(UIColor*)accent
                                axis:(SDL_GamepadAxis)axis {
  self = [self initWithFrame:frame
                       title:title
                      accent:accent
                      button:SDL_GAMEPAD_BUTTON_INVALID
                       round:NO];
  if (self) {
    _isTrigger = YES;
    _triggerAxis = axis;
  }
  return self;
}

- (void)setActive:(BOOL)active {
  if (_pressed == active) return;
  _pressed = active;
  if (active) {
    self.backgroundColor = [_accentColor colorWithAlphaComponent:0.55];
    self.transform = CGAffineTransformMakeScale(0.94, 0.94);
    UIImpactFeedbackGenerator* h =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [h impactOccurred];
  } else {
    self.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.54];
    self.transform = CGAffineTransformIdentity;
  }
  if (_isTrigger) {
    SendAxis(_triggerAxis, active ? 32767 : 0);
  } else if (_button != SDL_GAMEPAD_BUTTON_INVALID) {
    SendButton(_button, active);
  }
}

@end

@interface ForzaAnalogStick : UIView
@property(nonatomic, assign) SDL_GamepadAxis axisX;
@property(nonatomic, assign) SDL_GamepadAxis axisY;
@property(nonatomic, strong) UIView* knob;
@property(nonatomic, strong) UILabel* tagLabel;
- (instancetype)initWithFrame:(CGRect)frame
                        label:(NSString*)label
                        axisX:(SDL_GamepadAxis)ax
                        axisY:(SDL_GamepadAxis)ay;
- (void)updateWithPoint:(CGPoint)pt;
- (void)resetStick;
@end

@implementation ForzaAnalogStick

- (instancetype)initWithFrame:(CGRect)frame
                        label:(NSString*)label
                        axisX:(SDL_GamepadAxis)ax
                        axisY:(SDL_GamepadAxis)ay {
  self = [super initWithFrame:frame];
  if (self) {
    _axisX = ax;
    _axisY = ay;
    self.userInteractionEnabled = NO;
    self.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.46];
    self.layer.cornerRadius = frame.size.width * 0.5;
    self.layer.borderWidth = 1.6;
    self.layer.borderColor =
        [UIColor colorWithRed:1.0 green:0.45 blue:0.15 alpha:0.65].CGColor;

    CGFloat knobSize = frame.size.width * 0.44;
    _knob = [[UIView alloc]
        initWithFrame:CGRectMake((frame.size.width - knobSize) * 0.5,
                                 (frame.size.height - knobSize) * 0.5, knobSize, knobSize)];
    _knob.layer.cornerRadius = knobSize * 0.5;
    _knob.backgroundColor = [UIColor colorWithRed:1.0 green:0.35 blue:0.18 alpha:0.68];
    _knob.layer.borderWidth = 1.5;
    _knob.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.8].CGColor;
    [self addSubview:_knob];

    _tagLabel = [[UILabel alloc] initWithFrame:_knob.bounds];
    _tagLabel.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tagLabel.text = label;
    _tagLabel.textAlignment = NSTextAlignmentCenter;
    _tagLabel.textColor = [UIColor whiteColor];
    _tagLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy];
    [_knob addSubview:_tagLabel];
  }
  return self;
}

- (void)updateWithPoint:(CGPoint)pt {
  CGPoint center = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
  CGFloat maxR = (self.bounds.size.width - _knob.bounds.size.width) * 0.5;
  CGFloat dx = pt.x - center.x;
  CGFloat dy = pt.y - center.y;
  CGFloat dist = std::hypot(dx, dy);
  if (dist > maxR && dist > 0.001) {
    dx = dx * (maxR / dist);
    dy = dy * (maxR / dist);
  }
  _knob.center = CGPointMake(center.x + dx, center.y + dy);

  const double nx = std::clamp(static_cast<double>(dx / maxR), -1.0, 1.0);
  const double ny = std::clamp(static_cast<double>(dy / maxR), -1.0, 1.0);
  SendAxis(_axisX, static_cast<Sint16>(nx * 32767.0));
  SendAxis(_axisY, static_cast<Sint16>(ny * 32767.0));
}

- (void)resetStick {
  _knob.center = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
  SendAxis(_axisX, 0);
  SendAxis(_axisY, 0);
}

@end

@interface ForzaXboxTouchView : UIView {
  NSMutableArray<ForzaTouchButton*>* _buttons;
  ForzaAnalogStick* _leftStick;
  ForzaAnalogStick* _rightStick;
  UIButton* _hudToggle;
  UIView* _controlsContainer;
  NSMapTable<UITouch*, UIView*>* _activeTouches;
  BOOL _controlsHidden, _editing, _preview;
  NSMutableDictionary* _layout;
  UIView* _selected;
  UITouch* _dragTouch;
  CGPoint _dragOffset;
  CGSize _lastSize;
  UIEdgeInsets _lastInsets;
  UIButton* _edit;
  UIStackView* _tray;
  UILabel* _status;
  UISlider* _size;
  UISlider* _opacity;
  UILabel* _fpsLabel;
  NSTimer* _fpsTimer;
  rex::gpu::IGraphicsSystem* _graphics;
}
@end

@implementation ForzaXboxTouchView

- (instancetype)initWithFrame:(CGRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.multipleTouchEnabled = YES;
    self.userInteractionEnabled = YES;
    self.backgroundColor = [UIColor clearColor];
    _buttons = [NSMutableArray array];
    _activeTouches = [NSMapTable strongToWeakObjectsMapTable];
    _controlsHidden = NO;

    _controlsContainer = [[UIView alloc] initWithFrame:self.bounds];
    _controlsContainer.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _controlsContainer.userInteractionEnabled = NO;
    [self addSubview:_controlsContainer];

    _hudToggle = [UIButton buttonWithType:UIButtonTypeSystem];
    [_hudToggle setTitle:@"PAD ON" forState:UIControlStateNormal];
    _hudToggle.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    [_hudToggle setTitleColor:[UIColor colorWithRed:1.0 green:0.72 blue:0.0 alpha:1.0]
                     forState:UIControlStateNormal];
    _hudToggle.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.65];
    _hudToggle.layer.cornerRadius = 12.0;
    _hudToggle.layer.borderWidth = 1.0;
    _hudToggle.layer.borderColor =
        [UIColor colorWithRed:1.0 green:0.45 blue:0.15 alpha:0.6].CGColor;
    [_hudToggle addTarget:self
                   action:@selector(togglePadVisibility)
         forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_hudToggle];

    [self setupEditor];
  }
  return self;
}

- (NSString*)keyForControl:(UIView*)v {
  if (v == _leftStick) return @"LS";
  if (v == _rightStick) return @"RS";
  return ((ForzaTouchButton*)v).titleLabel.text;
}

- (void)applyLayout:(UIView*)control {
  NSDictionary* values = _layout[[self keyForControl:control]];
  if (!values) return;
  CGFloat scale = std::clamp<CGFloat>([values[@"size"] doubleValue], 0.55, 1.8);
  control.transform = CGAffineTransformMakeScale(scale, scale);
  control.alpha = std::clamp<CGFloat>([values[@"opacity"] doubleValue], 0.15, 1);
  CGFloat halfW = CGRectGetWidth(control.frame) / 2, halfH = CGRectGetHeight(control.frame) / 2;
  control.center = CGPointMake(std::clamp<CGFloat>([values[@"x"] doubleValue] * self.bounds.size.width,
                                                   halfW, MAX(halfW,self.bounds.size.width-halfW)),
                               std::clamp<CGFloat>([values[@"y"] doubleValue] * self.bounds.size.height,
                                                   halfH, MAX(halfH,self.bounds.size.height-halfH)));
}

- (void)recordControl:(UIView*)v {
  _layout[[self keyForControl:v]] = @{@"x":@(v.center.x / self.bounds.size.width),
    @"y":@(v.center.y / self.bounds.size.height), @"size":@(v.transform.a), @"opacity":@(v.alpha)};
}

- (UIButton*)toolButton:(NSString*)text action:(SEL)action {
  UIButton* button = [UIButton buttonWithType:UIButtonTypeSystem];
  [button setTitle:text forState:UIControlStateNormal];
  [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
  button.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.9];
  button.layer.cornerRadius = 8;
  button.titleLabel.font = [UIFont boldSystemFontOfSize:13];
  [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  return button;
}

- (void)setEditingLayout:(BOOL)editing {
  [self endTouches:[NSSet setWithArray:_activeTouches.keyEnumerator.allObjects]];
  _editing = editing;
  _tray.hidden = !editing;
  _edit.hidden = editing;
  _hudToggle.hidden = editing;
  _selected = nil;
  _controlsContainer.alpha = editing || !_controlsHidden ? 1 : 0;
  _status.text = @"Drag a control to position it";
  _size.enabled = _opacity.enabled = NO;
  self.backgroundColor = editing ? [UIColor colorWithWhite:0.04 alpha:(_preview ? 0.97 : 0.65)] : UIColor.clearColor;
}

- (void)beginEditing { [self setEditingLayout:YES]; }
- (void)finishEditing {
  [NSUserDefaults.standardUserDefaults setObject:_layout forKey:@"ForzaTouchLayout"];
  [self setEditingLayout:NO];
  if (_preview) [self removeFromSuperview];
}
- (void)resetLayout {
  [_layout removeAllObjects];
  _selected = nil;
  _lastSize = CGSizeZero;
  [self setNeedsLayout];
  [self setEditingLayout:YES];
}

- (void)adjustControl {
  if (!_selected) return;
  _selected.transform = CGAffineTransformMakeScale(_size.value, _size.value);
  _selected.alpha = _opacity.value;
  [self recordControl:_selected];
  [self applyLayout:_selected];
  [self recordControl:_selected];
}

- (void)moveEditor:(UIPanGestureRecognizer*)gesture {
  CGPoint delta = [gesture translationInView:self];
  CGFloat w = CGRectGetWidth(_tray.bounds)/2, h = CGRectGetHeight(_tray.bounds)/2;
  _tray.center = CGPointMake(std::clamp(_tray.center.x+delta.x, w, self.bounds.size.width-w),
                             std::clamp(_tray.center.y+delta.y, h, self.bounds.size.height-h));
  [gesture setTranslation:CGPointZero inView:self];
}

- (void)setupEditor {
  _layout = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"ForzaTouchLayout"] mutableCopy]
              ?: [NSMutableDictionary dictionary];
  _edit = [self toolButton:@"EDIT" action:@selector(beginEditing)];
  [self addSubview:_edit];
  _tray = [[UIStackView alloc] init];
  _tray.axis = UILayoutConstraintAxisVertical;
  _tray.spacing = 3;
  _tray.layoutMargins = UIEdgeInsetsMake(6,10,6,10);
  _tray.layoutMarginsRelativeArrangement = YES;
  _tray.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.92];
  _tray.layer.cornerRadius = 8;
  _status = [UILabel new];
  _status.textAlignment = NSTextAlignmentCenter;
  _status.textColor = UIColor.whiteColor;
  _status.font = [UIFont boldSystemFontOfSize:13];
  _status.userInteractionEnabled = YES;
  [_status addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveEditor:)]];
  [_tray addArrangedSubview:_status];
  for (NSString* title in @[@"Size", @"Opacity"]) {
    UIStackView* row = [UIStackView new];
    row.spacing = 6;
    UILabel* label = [UILabel new]; label.text = title; label.textColor = UIColor.whiteColor;
    label.font = [UIFont systemFontOfSize:12];
    [row addArrangedSubview:label];
    UISlider* slider = [UISlider new];
    slider.accessibilityLabel = title;
    if ([title isEqualToString:@"Size"]) { _size = slider; slider.minimumValue = .55; slider.maximumValue = 1.8; }
    else { _opacity = slider; slider.minimumValue = .15; slider.maximumValue = 1; }
    [slider addTarget:self action:@selector(adjustControl) forControlEvents:UIControlEventValueChanged];
    [row addArrangedSubview:slider]; [_tray addArrangedSubview:row];
  }
  UIStackView* actions = [UIStackView new]; actions.distribution = UIStackViewDistributionFillEqually;
  [actions addArrangedSubview:[self toolButton:@"Reset layout" action:@selector(resetLayout)]];
  [actions addArrangedSubview:[self toolButton:@"Done" action:@selector(finishEditing)]];
  [_tray addArrangedSubview:actions];
  [self addSubview:_tray]; _tray.hidden = YES;
}

- (void)updateFPS {
  if (_graphics && self.window) {
    _fpsLabel.text = [NSString stringWithFormat:@"%.0f FPS", _graphics->GetFrameStats().fps];
  }
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (!self.window) { [_fpsTimer invalidate]; _fpsTimer = nil; _graphics = nullptr; }
}

- (void)useGraphics:(rex::gpu::IGraphicsSystem*)graphics {
  _graphics = graphics;
  if (!forza::engine::LoadMobileSettings().show_fps) return;
  _fpsLabel = [[UILabel alloc] initWithFrame:CGRectMake(self.safeAreaInsets.left+18, self.safeAreaInsets.top+120,84,26)];
  _fpsLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:.7];
  _fpsLabel.textColor = UIColor.whiteColor;
  _fpsLabel.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
  _fpsLabel.textAlignment = NSTextAlignmentCenter;
  [self addSubview:_fpsLabel];
  __weak ForzaXboxTouchView* weakSelf = self;
  _fpsTimer = [NSTimer scheduledTimerWithTimeInterval:.5 repeats:YES block:^(NSTimer*) { [weakSelf updateFPS]; }];
  [self updateFPS];
}

- (void)startPreview { _preview = YES; [self beginEditing]; }

- (void)togglePadVisibility {
  _controlsHidden = !_controlsHidden;
  _controlsContainer.alpha = _controlsHidden ? 0.0 : 1.0;
  [_hudToggle setTitle:(_controlsHidden ? @"PAD OFF" : @"PAD ON")
              forState:UIControlStateNormal];
}

- (void)addPadButton:(ForzaTouchButton*)btn {
  [_buttons addObject:btn];
  [_controlsContainer addSubview:btn];
}

- (void)buildControls {
  for (UIView* v in _controlsContainer.subviews) [v removeFromSuperview];
  [_buttons removeAllObjects];

  const CGFloat w = self.bounds.size.width;
  const CGFloat h = self.bounds.size.height;
  if (w < 100 || h < 100) return;

  UIEdgeInsets safe = UIEdgeInsetsZero;
  if (@available(iOS 11.0, *)) safe = self.safeAreaInsets;
  const CGFloat padL = MAX(18.0, safe.left + 12.0);
  const CGFloat padR = MAX(18.0, safe.right + 12.0);
  const CGFloat padB = MAX(16.0, safe.bottom + 8.0);
  const CGFloat padT = MAX(14.0, safe.top + 8.0);

  const BOOL compact = (h < 500.0);
  const CGFloat stickSz = compact ? 96.0 : 138.0;
  const CGFloat faceSz = compact ? 42.0 : 54.0;
  const CGFloat dpadSz = compact ? 34.0 : 44.0;
  const CGFloat trigW = compact ? 86.0 : 112.0;
  const CGFloat trigH = compact ? 36.0 : 46.0;

  UIColor* coral = [UIColor colorWithRed:1.0 green:0.30 blue:0.18 alpha:1.0];
  UIColor* amber = [UIColor colorWithRed:1.0 green:0.72 blue:0.0 alpha:1.0];
  UIColor* neutral = [UIColor colorWithWhite:0.85 alpha:1.0];

  // Center top: Back / HUD Toggle / Start
  const CGFloat centerX = w * 0.5;
  _hudToggle.frame = CGRectMake(centerX - 38.0, padT, 76.0, 26.0);
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(centerX - 114.0, padT, 64.0, 26.0)
                                                       title:@"BACK"
                                                      accent:neutral
                                                      button:SDL_GAMEPAD_BUTTON_BACK
                                                       round:NO]];
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(centerX + 50.0, padT, 64.0, 26.0)
                                                       title:@"START"
                                                      accent:amber
                                                      button:SDL_GAMEPAD_BUTTON_START
                                                       round:NO]];

  // Top-left: LT (Brake) & LB
  [self addPadButton:[[ForzaTouchButton alloc]
                         initTriggerWithFrame:CGRectMake(padL, padT + 4.0, trigW, trigH)
                                        title:@"LT  BRAKE"
                                       accent:coral
                                         axis:SDL_GAMEPAD_AXIS_LEFT_TRIGGER]];
  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(padL, padT + trigH + 12.0, trigW * 0.85, 32.0)
                                 title:@"LB"
                                accent:neutral
                                button:SDL_GAMEPAD_BUTTON_LEFT_SHOULDER
                                 round:NO]];

  // Top-right: RT (Gas) & RB
  [self addPadButton:[[ForzaTouchButton alloc]
                         initTriggerWithFrame:CGRectMake(w - padR - trigW, padT + 4.0, trigW, trigH)
                                        title:@"RT  GAS"
                                       accent:[UIColor colorWithRed:0.18 green:0.88 blue:0.46 alpha:1.0]
                                         axis:SDL_GAMEPAD_AXIS_RIGHT_TRIGGER]];
  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(w - padR - trigW * 0.85, padT + trigH + 12.0, trigW * 0.85, 32.0)
                                 title:@"RB"
                                accent:neutral
                                button:SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER
                                 round:NO]];

  // Bottom-left: Left Analog Stick (Steer) + D-Pad
  const CGFloat lsY = h - padB - stickSz - (compact ? 12.0 : 28.0);
  _leftStick = [[ForzaAnalogStick alloc]
      initWithFrame:CGRectMake(padL + 6.0, lsY, stickSz, stickSz)
              label:@"LS"
              axisX:SDL_GAMEPAD_AXIS_LEFTX
              axisY:SDL_GAMEPAD_AXIS_LEFTY];
  [_controlsContainer addSubview:_leftStick];

  const CGFloat dpX = padL + stickSz + (compact ? 46.0 : 42.0);
  const CGFloat dpY = h - padB - dpadSz * 2.0 - 8.0;
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(dpX, dpY - dpadSz, dpadSz, dpadSz)
                                                       title:@"▲" accent:neutral
                                                      button:SDL_GAMEPAD_BUTTON_DPAD_UP round:NO]];
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(dpX, dpY + dpadSz, dpadSz, dpadSz)
                                                       title:@"▼" accent:neutral
                                                      button:SDL_GAMEPAD_BUTTON_DPAD_DOWN round:NO]];
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(dpX - dpadSz, dpY, dpadSz, dpadSz)
                                                       title:@"◀" accent:neutral
                                                      button:SDL_GAMEPAD_BUTTON_DPAD_LEFT round:NO]];
  [self addPadButton:[[ForzaTouchButton alloc] initWithFrame:CGRectMake(dpX + dpadSz, dpY, dpadSz, dpadSz)
                                                       title:@"▶" accent:neutral
                                                      button:SDL_GAMEPAD_BUTTON_DPAD_RIGHT round:NO]];

  // Bottom-right: Xbox A/B/X/Y Diamond + Right Stick (Camera)
  const CGFloat dCenterX = w - padR - faceSz * 1.65;
  const CGFloat dCenterY = h - padB - faceSz * 1.85 - (compact ? 10.0 : 22.0);
  const CGFloat spread = faceSz * 0.96;

  UIColor* xboxA = [UIColor colorWithRed:0.13 green:0.77 blue:0.37 alpha:1.0];
  UIColor* xboxB = [UIColor colorWithRed:0.94 green:0.27 blue:0.27 alpha:1.0];
  UIColor* xboxX = [UIColor colorWithRed:0.23 green:0.51 blue:0.96 alpha:1.0];
  UIColor* xboxY = [UIColor colorWithRed:0.96 green:0.65 blue:0.06 alpha:1.0];

  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(dCenterX - faceSz * 0.5, dCenterY + spread - faceSz * 0.5, faceSz, faceSz)
                                 title:@"A" accent:xboxA button:SDL_GAMEPAD_BUTTON_SOUTH round:YES]];
  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(dCenterX + spread - faceSz * 0.5, dCenterY - faceSz * 0.5, faceSz, faceSz)
                                 title:@"B" accent:xboxB button:SDL_GAMEPAD_BUTTON_EAST round:YES]];
  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(dCenterX - spread - faceSz * 0.5, dCenterY - faceSz * 0.5, faceSz, faceSz)
                                 title:@"X" accent:xboxX button:SDL_GAMEPAD_BUTTON_WEST round:YES]];
  [self addPadButton:[[ForzaTouchButton alloc]
                         initWithFrame:CGRectMake(dCenterX - faceSz * 0.5, dCenterY - spread - faceSz * 0.5, faceSz, faceSz)
                                 title:@"Y" accent:xboxY button:SDL_GAMEPAD_BUTTON_NORTH round:YES]];

  const CGFloat rsSz = compact ? 74.0 : 102.0;
  const CGFloat rsX = dCenterX - spread - faceSz * 0.5 - rsSz - (compact ? 14.0 : 28.0);
  _rightStick = [[ForzaAnalogStick alloc]
      initWithFrame:CGRectMake(rsX,
                               h - padB - rsSz - 6.0, rsSz, rsSz)
              label:@"RS"
              axisX:SDL_GAMEPAD_AXIS_RIGHTX
              axisY:SDL_GAMEPAD_AXIS_RIGHTY];
  [_controlsContainer addSubview:_rightStick];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  if (CGSizeEqualToSize(size, _lastSize) && UIEdgeInsetsEqualToEdgeInsets(_lastInsets, self.safeAreaInsets)) return;
  _lastSize = size;
  _lastInsets = self.safeAreaInsets;
  [self endTouches:[NSSet setWithArray:_activeTouches.keyEnumerator.allObjects]];
  _selected = nil;
  _size.enabled = _opacity.enabled = NO;
  [self buildControls];
  for (UIView* v in _controlsContainer.subviews) [self applyLayout:v];
  _edit.frame = CGRectMake(CGRectGetMidX(self.bounds)-28, CGRectGetMaxY(_hudToggle.frame)+6, 56,30);
  _tray.frame = CGRectMake((size.width-252)/2,(size.height-140)/2,252,140);
  if (_fpsLabel) {
    const CGFloat padL = MAX(18.0, self.safeAreaInsets.left + 12.0);
    const CGFloat padT = MAX(14.0, self.safeAreaInsets.top + 8.0);
    const CGFloat trigH = (size.height < 500.0) ? 36.0 : 46.0;
    _fpsLabel.frame = CGRectMake(padL, padT + trigH + 52.0, 84.0, 26.0);
  }
}

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
  if (_editing) {
    if (CGRectContainsPoint(_tray.frame,point)) return [_tray hitTest:[self convertPoint:point toView:_tray] withEvent:event];
    return self;
  }
  if (CGRectContainsPoint(_edit.frame,point)) return _edit;
  if (CGRectContainsPoint(_hudToggle.frame, point)) return _hudToggle;
  if (_controlsHidden) return nil;
  if (_leftStick && CGRectContainsPoint(CGRectInset(_leftStick.frame, -16, -16), point)) return self;
  if (_rightStick && CGRectContainsPoint(CGRectInset(_rightStick.frame, -16, -16), point)) return self;
  for (ForzaTouchButton* btn in _buttons) {
    if (CGRectContainsPoint(CGRectInset(btn.frame, -10, -10), point)) return self;
  }
  return nil;
}

- (void)touchesBegan:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  if (_editing) {
    if (_dragTouch) return;
    UITouch* t = touches.anyObject; CGPoint p = [t locationInView:self];
    for (UIView* v in _controlsContainer.subviews.reverseObjectEnumerator) {
      if (!CGRectContainsPoint(v.frame,p)) continue;
      _selected = v; _dragTouch = t;
      _dragOffset = CGPointMake(v.center.x-p.x,v.center.y-p.y);
      _status.text = [self keyForControl:v];
      _size.enabled = _opacity.enabled = YES;
      _size.value = v.transform.a; _opacity.value = v.alpha;
      break;
    }
    return;
  }
  for (UITouch* t in touches) {
    CGPoint pt = [t locationInView:self];
    if (_leftStick && CGRectContainsPoint(CGRectInset(_leftStick.frame, -18, -18), pt)) {
      [_activeTouches setObject:_leftStick forKey:t];
      [_leftStick updateWithPoint:[self convertPoint:pt toView:_leftStick]];
      continue;
    }
    if (_rightStick && CGRectContainsPoint(CGRectInset(_rightStick.frame, -18, -18), pt)) {
      [_activeTouches setObject:_rightStick forKey:t];
      [_rightStick updateWithPoint:[self convertPoint:pt toView:_rightStick]];
      continue;
    }
    for (ForzaTouchButton* btn in _buttons) {
      if (CGRectContainsPoint(CGRectInset(btn.frame, -10, -10), pt)) {
        [_activeTouches setObject:btn forKey:t];
        [btn setActive:YES];
        break;
      }
    }
  }
}

- (void)touchesMoved:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  if (_editing) {
    if (_dragTouch && _selected && [touches containsObject:_dragTouch]) {
      CGPoint p = [_dragTouch locationInView:self];
      _selected.center = CGPointMake(p.x+_dragOffset.x,p.y+_dragOffset.y);
      [self recordControl:_selected];
      [self applyLayout:_selected];
      [self recordControl:_selected];
    }
    return;
  }
  for (UITouch* t in touches) {
    UIView* target = [_activeTouches objectForKey:t];
    if (target == _leftStick || target == _rightStick) {
      CGPoint pt = [t locationInView:target];
      [(ForzaAnalogStick*)target updateWithPoint:pt];
    }
  }
}

- (void)endTouches:(NSSet<UITouch*>*)touches {
  if (_dragTouch && [touches containsObject:_dragTouch]) _dragTouch = nil;
  for (UITouch* t in touches) {
    UIView* target = [_activeTouches objectForKey:t];
    if (target == _leftStick || target == _rightStick) {
      [(ForzaAnalogStick*)target resetStick];
    } else if ([target isKindOfClass:[ForzaTouchButton class]]) {
      [(ForzaTouchButton*)target setActive:NO];
    }
    [_activeTouches removeObjectForKey:t];
  }
}

- (void)touchesEnded:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self endTouches:touches];
}

- (void)touchesCancelled:(NSSet<UITouch*>*)touches withEvent:(UIEvent*)event {
  [self endTouches:touches];
}

@end

namespace forza::engine {

void PreviewXboxLayout(void* parentPointer) {
  UIView* parent = (__bridge UIView*)parentPointer;
  ForzaXboxTouchView* view = [[ForzaXboxTouchView alloc] initWithFrame:parent.bounds];
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [parent addSubview:view]; [view startPreview];
}

void AttachXboxTouchController(void* ui_window, rex::gpu::IGraphicsSystem* graphics) {
  if (!ui_window) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    EnsureVirtualJoystick();
    if (g_overlay_view) return;
    UIWindow* window = (__bridge UIWindow*)ui_window;
    if (UIWindowScene* scene = window.windowScene) {
      window.frame = scene.coordinateSpace.bounds;
      window.rootViewController.view.frame = window.bounds;
      [window layoutIfNeeded];
    }
    UIView* parent = window.rootViewController ? window.rootViewController.view : window;
    if (!parent) return;
    ForzaXboxTouchView* overlay = [[ForzaXboxTouchView alloc] initWithFrame:parent.bounds];
    overlay.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [parent addSubview:overlay];
    [overlay useGraphics:graphics];
    g_overlay_view = overlay;
  });
}

void DetachXboxTouchController() {
  dispatch_block_t detach = ^{
    if (g_overlay_view) {
      [g_overlay_view removeFromSuperview];
      g_overlay_view = nil;
    }
    DestroyVirtualJoystick();
  };
  if (NSThread.isMainThread) detach();
  else dispatch_sync(dispatch_get_main_queue(), detach);
}

}  // namespace forza::engine
