#pragma once

#include <rex/gpu/graphics_system.h>

namespace forza::engine {

// Attaches the Xbox 360 touchscreen controller overlay and virtual SDL3 gamepad on iOS.
// Safe to call multiple times; attaches once the SDL3 UIWindow is available.
void AttachXboxTouchController(void* ui_window, rex::gpu::IGraphicsSystem* graphics);
void PreviewXboxLayout(void* parent);
void DetachXboxTouchController();

}  // namespace forza::engine
