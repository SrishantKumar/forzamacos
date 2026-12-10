#include "iso_extractor.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cstring>
#include <set>
#include <system_error>
#include <utility>
#include <vector>

namespace forza::engine {
namespace {

constexpr uint64_t kSectorSize = 2048ULL;
constexpr uint64_t kMagicSector = 32ULL;
constexpr uint32_t kMinRootSize = 13U;
constexpr uint32_t kMaxRootSize = 32U * 1024U * 1024U;
constexpr size_t kEntryHeaderSize = 14;
constexpr size_t kCopyChunkSize = 4U * 1024U * 1024U;
constexpr const char kGdfxMagic[] = "MICROSOFT*XBOX*MEDIA";
constexpr size_t kGdfxMagicLen = 20;

constexpr std::array<uint64_t, 5> kGameOffsets = {
    0x00000000ULL, 0x0000FB20ULL, 0x00020600ULL, 0x02080000ULL, 0x0FD90000ULL,
};

struct PlannedFile {
  std::filesystem::path rel_path;
  uint64_t data_offset = 0;
  uint32_t length = 0;
};

struct PlannedTree {
  uint64_t game_offset = 0;
  std::vector<std::filesystem::path> directories;
  std::vector<PlannedFile> files;
  uint64_t total_bytes = 0;
  bool has_default_xex = false;
  bool has_xmedia_facade = false;
  bool has_media_dir = false;
};

uint16_t ReadU16LE(const uint8_t* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

uint32_t ReadU32LE(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

bool EqualsIgnoreCase(std::string_view a, std::string_view b) {
  if (a.size() != b.size()) return false;
  for (size_t i = 0; i < a.size(); ++i) {
    if (std::tolower(static_cast<unsigned char>(a[i])) !=
        std::tolower(static_cast<unsigned char>(b[i]))) {
      return false;
    }
  }
  return true;
}

class ScopedFd {
 public:
  explicit ScopedFd(int fd = -1) : fd_(fd) {}
  ~ScopedFd() { Reset(); }
  ScopedFd(const ScopedFd&) = delete;
  ScopedFd& operator=(const ScopedFd&) = delete;
  int Get() const { return fd_; }
  bool Valid() const { return fd_ >= 0; }
  void Reset(int fd = -1) {
    if (fd_ >= 0) ::close(fd_);
    fd_ = fd;
  }

 private:
  int fd_ = -1;
};

bool PreadExact(int fd, uint64_t offset, void* dst, size_t size) {
  auto* out = static_cast<uint8_t*>(dst);
  size_t done = 0;
  while (done < size) {
    ssize_t n = ::pread(fd, out + done, size - done, static_cast<off_t>(offset + done));
    if (n <= 0) return false;
    done += static_cast<size_t>(n);
  }
  return true;
}

bool WriteExact(int fd, const void* src, size_t size) {
  const auto* in = static_cast<const uint8_t*>(src);
  size_t done = 0;
  while (done < size) {
    ssize_t n = ::write(fd, in + done, size - done);
    if (n <= 0) return false;
    done += static_cast<size_t>(n);
  }
  return true;
}

bool ParseGdfxTree(int fd, uint64_t file_size, PlannedTree& tree, std::string& error_out) {
  std::array<uint8_t, 28> header{};
  bool found = false;
  for (uint64_t offset : kGameOffsets) {
    const uint64_t vol_offset = offset + (kMagicSector * kSectorSize);
    if (vol_offset + header.size() > file_size) continue;
    if (!PreadExact(fd, vol_offset, header.data(), header.size())) continue;
    if (std::memcmp(header.data(), kGdfxMagic, kGdfxMagicLen) == 0) {
      tree.game_offset = offset;
      found = true;
      break;
    }
  }
  if (!found) {
    error_out = "Not a valid Xbox 360 ISO image (MICROSOFT*XBOX*MEDIA header not found).";
    return false;
  }

  const uint32_t root_sector = ReadU32LE(header.data() + 20);
  const uint32_t root_size = ReadU32LE(header.data() + 24);
  if (root_size < kMinRootSize || root_size > kMaxRootSize) {
    error_out = "Corrupt Xbox 360 ISO root directory size.";
    return false;
  }

  struct DirTask {
    uint64_t sector = 0;
    uint32_t size = 0;
    std::filesystem::path rel_dir;
    bool is_root = false;
  };

  std::set<uint64_t> seen_sectors;
  std::vector<DirTask> dir_stack;
  dir_stack.push_back({root_sector, root_size, {}, true});

  while (!dir_stack.empty()) {
    DirTask task = std::move(dir_stack.back());
    dir_stack.pop_back();

    if (task.size == 0) continue;
    if (task.size > kMaxRootSize) {
      error_out = "Invalid directory table size in Xbox 360 ISO.";
      return false;
    }
    if (!seen_sectors.insert(task.sector).second) {
      error_out = "Cyclic directory table in Xbox 360 ISO.";
      return false;
    }

    const uint64_t table_offset = tree.game_offset + (task.sector * kSectorSize);
    if (table_offset + task.size > file_size) {
      error_out = "Xbox 360 ISO directory table extends past end of file.";
      return false;
    }

    std::vector<uint8_t> table(task.size);
    if (!PreadExact(fd, table_offset, table.data(), table.size())) {
      error_out = "Failed to read directory table from Xbox 360 ISO.";
      return false;
    }

    std::vector<uint32_t> node_stack;
    std::set<uint32_t> seen_nodes;
    node_stack.push_back(0);

    while (!node_stack.empty()) {
      const uint32_t pos = node_stack.back();
      node_stack.pop_back();
      if (!seen_nodes.insert(pos).second) {
        error_out = "Invalid binary tree loop in Xbox 360 ISO directory.";
        return false;
      }
      if (static_cast<uint64_t>(pos) + kEntryHeaderSize > table.size()) {
        error_out = "Truncated directory entry in Xbox 360 ISO.";
        return false;
      }

      const uint8_t* p = table.data() + pos;
      const uint16_t left = ReadU16LE(p + 0);
      const uint16_t right = ReadU16LE(p + 2);
      const uint32_t entry_sector = ReadU32LE(p + 4);
      const uint32_t entry_length = ReadU32LE(p + 8);
      const uint8_t attrs = p[12];
      const uint8_t name_len = p[13];

      if (static_cast<uint64_t>(pos) + kEntryHeaderSize + name_len > table.size()) {
        error_out = "Truncated filename in Xbox 360 ISO.";
        return false;
      }

      std::string name(reinterpret_cast<const char*>(p + kEntryHeaderSize), name_len);
      if (name.empty() || name == "." || name == ".." ||
          name.find('/') != std::string::npos || name.find('\\') != std::string::npos) {
        error_out = "Unsafe or invalid filename inside Xbox 360 ISO.";
        return false;
      }

      const std::filesystem::path rel = task.rel_dir.empty() ? std::filesystem::path(name)
                                                            : (task.rel_dir / name);
      if (attrs & 0x10U) {
        if (task.is_root && EqualsIgnoreCase(name, "media")) {
          tree.has_media_dir = true;
        }
        tree.directories.push_back(rel);
        if (entry_length > 0) {
          dir_stack.push_back({entry_sector, entry_length, rel, false});
        }
      } else {
        const uint64_t data_offset =
            tree.game_offset + (static_cast<uint64_t>(entry_sector) * kSectorSize);
        if (data_offset + entry_length > file_size) {
          error_out = "File data in Xbox 360 ISO extends past end of image.";
          return false;
        }
        if (task.is_root) {
          if (EqualsIgnoreCase(name, "default.xex")) tree.has_default_xex = true;
          if (EqualsIgnoreCase(name, "XMediaFacade_default.xex")) tree.has_xmedia_facade = true;
        }
        tree.files.push_back({rel, data_offset, entry_length});
        tree.total_bytes += entry_length;
      }

      if (right) node_stack.push_back(static_cast<uint32_t>(right) * 4U);
      if (left) node_stack.push_back(static_cast<uint32_t>(left) * 4U);
    }
  }

  return true;
}

bool OpenIso(const std::filesystem::path& iso_path, ScopedFd& fd_out, uint64_t& size_out,
             std::string& error_out) {
  std::error_code ec;
  if (!std::filesystem::is_regular_file(iso_path, ec)) {
    error_out = "Selected ISO path does not exist or is not a file.";
    return false;
  }
  const uint64_t sz = std::filesystem::file_size(iso_path, ec);
  if (ec || sz < 64ULL * kSectorSize) {
    error_out = "Selected file is too small to be an Xbox 360 ISO image.";
    return false;
  }
  const int fd = ::open(iso_path.c_str(), O_RDONLY);
  if (fd < 0) {
    error_out = "Unable to open the selected ISO file for reading.";
    return false;
  }
  fd_out.Reset(fd);
  size_out = sz;
  return true;
}

}  // namespace

IsoProbeResult ProbeXboxIso(const std::filesystem::path& iso_path) {
  IsoProbeResult result;
  ScopedFd fd;
  uint64_t file_size = 0;
  if (!OpenIso(iso_path, fd, file_size, result.error)) {
    return result;
  }

  PlannedTree tree;
  if (!ParseGdfxTree(fd.Get(), file_size, tree, result.error)) {
    return result;
  }

  result.valid = true;
  result.game_offset = tree.game_offset;
  result.total_files = tree.files.size();
  result.total_bytes = tree.total_bytes;
  result.is_forza_horizon = tree.has_default_xex && tree.has_media_dir && tree.has_xmedia_facade;
  if (!result.is_forza_horizon) {
    result.error =
        "This Xbox 360 ISO is missing Forza Horizon files (default.xex / XMediaFacade_default.xex / media).";
  }
  return result;
}

bool ExtractXboxIso(const std::filesystem::path& iso_path,
                    const std::filesystem::path& destination_dir,
                    const IsoProgressCallback& on_progress,
                    const std::atomic<bool>& cancel_flag,
                    std::string& error_out) {
  ScopedFd iso_fd;
  uint64_t file_size = 0;
  if (!OpenIso(iso_path, iso_fd, file_size, error_out)) {
    return false;
  }

  PlannedTree tree;
  if (!ParseGdfxTree(iso_fd.Get(), file_size, tree, error_out)) {
    return false;
  }
  if (!tree.has_default_xex || !tree.has_media_dir || !tree.has_xmedia_facade) {
    error_out =
        "Selected ISO does not appear to be a Forza Horizon (Xbox 360) retail disc image.";
    return false;
  }

  std::error_code ec;
  const std::filesystem::path staging_dir =
      destination_dir.parent_path() / (destination_dir.filename().string() + ".staging");
  std::filesystem::remove_all(staging_dir, ec);
  std::filesystem::create_directories(staging_dir, ec);
  if (ec) {
    error_out = "Could not create staging directory: " + ec.message();
    return false;
  }

  auto cleanup_staging = [&]() {
    std::error_code clean_ec;
    std::filesystem::remove_all(staging_dir, clean_ec);
  };

  for (const auto& rel_dir : tree.directories) {
    if (cancel_flag.load(std::memory_order_relaxed)) {
      cleanup_staging();
      error_out = "ISO import was cancelled.";
      return false;
    }
    std::filesystem::create_directories(staging_dir / rel_dir, ec);
    if (ec) {
      cleanup_staging();
      error_out = "Failed to create folder: " + ec.message();
      return false;
    }
  }

  std::vector<uint8_t> buffer(kCopyChunkSize);
  uint64_t bytes_done = 0;
  uint64_t files_done = 0;
  const auto start_time = std::chrono::steady_clock::now();
  auto last_emit = start_time - std::chrono::milliseconds(200);

  auto emit_progress = [&](const std::string& current, bool force) {
    if (!on_progress) return;
    const auto now = std::chrono::steady_clock::now();
    if (!force && (now - last_emit) < std::chrono::milliseconds(60)) return;
    last_emit = now;
    const double elapsed =
        std::max(0.001, std::chrono::duration<double>(now - start_time).count());
    IsoExtractProgress progress;
    progress.files_done = files_done;
    progress.total_files = tree.files.size();
    progress.bytes_done = bytes_done;
    progress.total_bytes = tree.total_bytes;
    progress.speed_mbps = static_cast<double>(bytes_done) / (1024.0 * 1024.0) / elapsed;
    progress.current_file = current;
    on_progress(progress);
  };

  for (const auto& entry : tree.files) {
    if (cancel_flag.load(std::memory_order_relaxed)) {
      cleanup_staging();
      error_out = "ISO import was cancelled.";
      return false;
    }

    const std::filesystem::path out_path = staging_dir / entry.rel_path;
    std::filesystem::create_directories(out_path.parent_path(), ec);
    ScopedFd out_fd(::open(out_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644));
    if (!out_fd.Valid()) {
      cleanup_staging();
      error_out = "Failed to write file: " + entry.rel_path.string();
      return false;
    }

    uint64_t remaining = entry.length;
    uint64_t file_offset = 0;
    const std::string rel_str = entry.rel_path.generic_string();
    while (remaining > 0) {
      if (cancel_flag.load(std::memory_order_relaxed)) {
        out_fd.Reset();
        cleanup_staging();
        error_out = "ISO import was cancelled.";
        return false;
      }
      const size_t chunk = static_cast<size_t>(std::min<uint64_t>(remaining, buffer.size()));
      if (!PreadExact(iso_fd.Get(), entry.data_offset + file_offset, buffer.data(), chunk)) {
        out_fd.Reset();
        cleanup_staging();
        error_out = "Failed reading ISO data for " + rel_str;
        return false;
      }
      if (!WriteExact(out_fd.Get(), buffer.data(), chunk)) {
        out_fd.Reset();
        cleanup_staging();
        error_out = "Disk write failed for " + rel_str + " (check available disk space).";
        return false;
      }
      remaining -= chunk;
      file_offset += chunk;
      bytes_done += chunk;
      emit_progress(rel_str, false);
    }

    ++files_done;
    emit_progress(rel_str, files_done == tree.files.size());
  }

  // Write completion marker before swapping staging into place.
  {
    const std::filesystem::path marker = staging_dir / ".forza_engine_ready";
    ScopedFd marker_fd(::open(marker.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644));
    if (marker_fd.Valid()) {
      constexpr char kOk[] = "ready\n";
      (void)WriteExact(marker_fd.Get(), kOk, sizeof(kOk) - 1);
    }
  }

  std::filesystem::remove_all(destination_dir, ec);
  if (ec) {
    cleanup_staging();
    error_out = "Could not replace previous game folder: " + ec.message();
    return false;
  }
  std::filesystem::create_directories(destination_dir.parent_path(), ec);
  std::filesystem::rename(staging_dir, destination_dir, ec);
  if (ec) {
    cleanup_staging();
    error_out = "Could not finalize extracted game folder: " + ec.message();
    return false;
  }

  return true;
}

bool ValidateGameDirectory(const std::filesystem::path& game_dir, std::string& error_out) {
  std::error_code ec;
  if (game_dir.empty() || !std::filesystem::is_directory(game_dir, ec)) {
    error_out = "Selected folder does not exist.";
    return false;
  }
  if (!std::filesystem::is_regular_file(game_dir / "default.xex", ec)) {
    error_out = "Missing default.xex in selected game folder.";
    return false;
  }
  if (!std::filesystem::is_regular_file(game_dir / "XMediaFacade_default.xex", ec) ||
      !std::filesystem::is_directory(game_dir / "media", ec)) {
    error_out = "Folder does not appear to contain extracted Forza Horizon assets.";
    return false;
  }
  return true;
}

}  // namespace forza::engine
