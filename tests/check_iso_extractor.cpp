#include "iso_extractor.h"

#include <cassert>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

namespace {

void WriteSyntheticGdfxIso(const std::filesystem::path& path) {
  // Minimal 128-sector GDFX image at offset 0 with default.xex, XMediaFacade_default.xex, media/
  constexpr size_t kSector = 2048;
  std::vector<uint8_t> img(128 * kSector, 0);

  auto write_u16 = [&](size_t off, uint16_t v) {
    img[off + 0] = static_cast<uint8_t>(v & 0xFF);
    img[off + 1] = static_cast<uint8_t>((v >> 8) & 0xFF);
  };
  auto write_u32 = [&](size_t off, uint32_t v) {
    img[off + 0] = static_cast<uint8_t>(v & 0xFF);
    img[off + 1] = static_cast<uint8_t>((v >> 8) & 0xFF);
    img[off + 2] = static_cast<uint8_t>((v >> 16) & 0xFF);
    img[off + 3] = static_cast<uint8_t>((v >> 24) & 0xFF);
  };

  const size_t vol = 32 * kSector;
  std::memcpy(img.data() + vol, "MICROSOFT*XBOX*MEDIA", 20);
  write_u32(vol + 20, 33);   // root sector
  write_u32(vol + 24, 128);  // root table size

  // Root table at sector 33: 3 entries linked as BST (0 -> right=7 -> right=19)
  const size_t t = 33 * kSector;
  // Entry 0 (offset 0): default.xex (11 chars -> 14+11=25 -> padded to 28 = 7*4)
  write_u16(t + 0, 0);
  write_u16(t + 2, 7);
  write_u32(t + 4, 40);
  write_u32(t + 8, 5);
  img[t + 12] = 0x20;
  img[t + 13] = 11;
  std::memcpy(img.data() + t + 14, "default.xex", 11);
  std::memcpy(img.data() + 40 * kSector, "XEX2!", 5);

  // Entry 1 (offset 28 = 7*4): media dir (5 chars -> 14+5=19 -> padded to 20 -> next at 48 = 12*4)
  const size_t e1 = t + 28;
  write_u16(e1 + 0, 0);
  write_u16(e1 + 2, 12);
  write_u32(e1 + 4, 34);  // media dir sector
  write_u32(e1 + 8, 28);  // media dir size
  img[e1 + 12] = 0x10;
  img[e1 + 13] = 5;
  std::memcpy(img.data() + e1 + 14, "media", 5);

  // Entry 2 (offset 48 = 12*4): XMediaFacade_default.xex (24 chars)
  const size_t e2 = t + 48;
  write_u16(e2 + 0, 0);
  write_u16(e2 + 2, 0);
  write_u32(e2 + 4, 41);
  write_u32(e2 + 8, 4);
  img[e2 + 12] = 0x20;
  img[e2 + 13] = 24;
  std::memcpy(img.data() + e2 + 14, "XMediaFacade_default.xex", 24);
  std::memcpy(img.data() + 41 * kSector, "XMED", 4);

  // media dir at sector 34: test.txt
  const size_t mt = 34 * kSector;
  write_u16(mt + 0, 0);
  write_u16(mt + 2, 0);
  write_u32(mt + 4, 42);
  write_u32(mt + 8, 6);
  img[mt + 12] = 0x20;
  img[mt + 13] = 8;
  std::memcpy(img.data() + mt + 14, "test.txt", 8);
  std::memcpy(img.data() + 42 * kSector, "forza!", 6);

  std::ofstream out(path, std::ios::binary | std::ios::trunc);
  out.write(reinterpret_cast<const char*>(img.data()), static_cast<std::streamsize>(img.size()));
}

}  // namespace

int main(int argc, char** argv) {
  const auto tmp = std::filesystem::temp_directory_path() / "forza_iso_check";
  std::filesystem::remove_all(tmp);
  std::filesystem::create_directories(tmp);

  // 1. Synthetic valid GDFX extraction + validation
  const auto syn_iso = tmp / "syn.iso";
  const auto syn_out = tmp / "extracted";
  WriteSyntheticGdfxIso(syn_iso);

  const auto probe = forza::engine::ProbeXboxIso(syn_iso);
  assert(probe.valid);
  assert(probe.is_forza_horizon);
  assert(probe.total_files == 3);
  assert(probe.total_bytes == 15);

  std::atomic<bool> cancel{false};
  std::string err;
  const bool extracted = forza::engine::ExtractXboxIso(syn_iso, syn_out, nullptr, cancel, err);
  assert(extracted && err.empty());
  assert(forza::engine::ValidateGameDirectory(syn_out, err));
  assert(std::filesystem::exists(syn_out / "media/test.txt"));

  // 2. Invalid file rejection
  const auto bad_iso = tmp / "bad.iso";
  {
    std::ofstream bad(bad_iso, std::ios::binary);
    std::vector<char> zeros(200000, 0);
    bad.write(zeros.data(), static_cast<std::streamsize>(zeros.size()));
  }
  const auto bad_probe = forza::engine::ProbeXboxIso(bad_iso);
  assert(!bad_probe.valid);

  // 3. Optional real ISO probe passed on command line
  if (argc > 1) {
    const auto real_probe = forza::engine::ProbeXboxIso(argv[1]);
    std::cout << "Real ISO valid=" << real_probe.valid
              << " forza=" << real_probe.is_forza_horizon
              << " offset=0x" << std::hex << real_probe.game_offset << std::dec
              << " files=" << real_probe.total_files
              << " bytes=" << real_probe.total_bytes << "\n";
    assert(real_probe.valid && real_probe.is_forza_horizon);
  }

  std::filesystem::remove_all(tmp);
  std::cout << "All ISO extractor checks passed.\n";
  return 0;
}
