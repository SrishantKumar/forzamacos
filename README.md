<div align="center">
  <img src="docs/icon.png" alt="Forza Horizon Mac Engine Icon" width="140" />
  <h1>Forza Horizon — Mac Engine</h1>
  <p>
    <strong>Unofficial, fan-made Apple Silicon (ARM64) static recompilation game engine for Forza Horizon (Xbox 360)</strong>
  </p>
  <p>
    Port by <a href="https://github.com/SrishantKumar"><strong>Srishant Kumar</strong></a> •
    Powered by <strong>ReXGlue SDK 0.13.1</strong>, <strong>SDL3</strong>, <strong>Vulkan</strong> &amp; <strong>MoltenVK</strong>
  </p>
  <p>
    <a href="https://github.com/SrishantKumar/forzamacos/releases">
      <img src="https://img.shields.io/badge/Download-macOS%20Engine%20(.dmg)-FF5A1F?style=for-the-badge&logo=apple&logoColor=white" alt="Download macOS Engine DMG" />
    </a>
    <a href="https://github.com/SrishantKumar">
      <img src="https://img.shields.io/badge/GitHub-SrishantKumar-181717?style=for-the-badge&logo=github" alt="Srishant Kumar GitHub" />
    </a>
  </p>
</div>

<p align="center">
  <img src="resources/launcher/festival_cars.jpg" alt="Forza Horizon Mac Engine Showcase" width="100%" />
</p>

---

## Engine-Only Distribution (Bring Your Own Xbox 360 ISO)

**Forza Horizon — Mac Engine** ships as a lightweight **~45 MB `.dmg` (~134 MB `.app`)** with **zero copyrighted game assets bundled inside**.

1. Download **`Forza Horizon Engine-macOS.dmg`** from [**Releases**](https://github.com/SrishantKumar/forzamacos/releases).
2. Drag **`Forza Horizon.app`** to **Applications** and open it (if macOS Gatekeeper warns on an ad-hoc build, right-click → **Open**, or run `xattr -cr "/Applications/Forza Horizon.app"`).
3. Select or drag-and-drop your legally dumped retail **Xbox 360 Forza Horizon `.iso`** (or an already-extracted game folder).
4. The built-in C++ GDFX importer verifies and stages your disc into `~/Library/Application Support/ForzaHorizon/game` and launches straight into the game.

---

## Screenshots

### 1. Select Your Xbox 360 ISO
<p align="center">
  <img src="docs/launcher-iso.png" alt="Forza Horizon Mac Engine ISO Picker" width="90%" />
</p>

### 2. Disc Ready, Display & Resolution Controls
<p align="center">
  <img src="docs/launcher-ready.png" alt="Forza Horizon Mac Engine Ready Dashboard" width="90%" />
</p>

### 3. Running Natively on Apple Silicon (M1 • Vulkan / MoltenVK)
<p align="center">
  <img src="docs/gameplay-viper.jpg" alt="Forza Horizon running on Apple Silicon Mac" width="90%" />
</p>

---

## Features

- **Native Apple Silicon Execution**: Statically recompiled PowerPC (`default.xex`, `XMediaFacade_default.xex`, `SpeechFacade_default.xex`) via ReXGlue `0.13.1` with patched Xenos-to-Vulkan/MoltenVK rendering.
- **Built-In Xbox 360 GDFX ISO Importer**: Native C++ parser supporting standard XGD1/XGD2/XGD3 disc offsets (`0x0`, `0xFB20`, `0x20600`, `0x2080000`, `0xFD90000`) with atomic staging, live transfer speed/progress, and Forza Horizon title verification.
- **Forza Horizon Mac Launcher UI**: Custom macOS Cocoa + WebKit launcher with drag-and-drop ISO import, resolution selector (`960×540` up to `1920×1080`), windowed/fullscreen toggle, and `--no-launcher` CLI bypass for direct launching.
- **Controls**: Plug-and-play Xbox / PlayStation gamepads + keyboard/mouse support (`WASD` / Arrow keys, `Space` handbrake, `Enter` start).
- **Persistent Saves & Cache**: Stored locally in `~/Library/Application Support/ForzaHorizon/`.

---

## Building from Source (macOS Apple Silicon)

Requires **macOS (ARM64)**, **CMake ≥ 3.25**, **Xcode Command Line Tools**, **ReXGlue SDK `0.13.1`** (placed at `build/sdk/mac-arm64`), and your own Xbox 360 Forza Horizon `.xex` files under `assets/` for initial ReXGlue codegen.

```bash
cmake -S . -B build/m1 \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_PREFIX_PATH="$PWD/build/sdk/mac-arm64"

cmake --build build/m1 --target ForzaHorizon --parallel 4

# Optional: package distributable engine-only DMG
./tools/package.sh
```

Run the ISO extractor self-check:

```bash
clang++ -std=c++23 -O2 -Isrc src/iso_extractor.cpp tests/check_iso_extractor.cpp -o /tmp/check_iso_extractor
/tmp/check_iso_extractor
```

---

## Repository Structure

- [`CMakeLists.txt`](CMakeLists.txt) — Engine-only macOS `.app` bundle configuration (Cocoa, WebKit, ReXGlue SDK, patched runtime dylibs).
- [`ForzaHorizon_manifest.toml`](ForzaHorizon_manifest.toml) & [`hints/`](hints/) — ReXGlue recompilation manifest, switch tables, indirect entries, and tail targets.
- [`src/`](src/) — Engine entry point (`main.cpp`), native Xbox 360 GDFX ISO parser/extractor (`iso_extractor.cpp`), and Cocoa/WKWebView launcher (`launcher_macos.mm`).
- [`resources/`](resources/) — Custom `.icns` app icon and Forza Horizon launcher UI (`resources/launcher/`).
- [`patches/`](patches/) — ReXGlue `0.13.1` Xenos/Vulkan/Metal/SDL3 patches.
- [`runtime/mac-arm64/`](runtime/mac-arm64/) — Patched ReXGlue runtime dylibs (`librexgpu-xenos-vulkan.dylib`, `librexkernel.dylib`, `librexui-sdl3.dylib`).
- [`tools/package.sh`](tools/package.sh) — Codesigns and builds the distributable `Forza Horizon Engine-macOS.dmg`.
- [`tests/check_iso_extractor.cpp`](tests/check_iso_extractor.cpp) — Self-check for Xbox 360 GDFX ISO probing and extraction.

---

> **Disclaimer:** This is an unofficial, non-commercial, fan-made preservation and compatibility engine created by [**Srishant Kumar**](https://github.com/SrishantKumar). It is not affiliated with or endorsed by Microsoft, Playground Games, or Turn 10 Studios. No copyrighted game assets, disc images, or binaries are distributed in this repository or release; users must provide their own legally owned Xbox 360 copy of Forza Horizon.
