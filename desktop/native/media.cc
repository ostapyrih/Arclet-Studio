// Display adapter for Studio Core mmap-v1. No simulator or SDK logic here.
#include <atomic>
#ifdef _WIN32
#include <windows.h>
#include <filesystem>
#include <cwchar>
#define EXPORT extern "C" __declspec(dllexport)
#else
#include <fcntl.h>
#include <gtk/gtk.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif
#include <cstdint>
#include <cstring>

struct Mapping {
  const uint32_t* words;
  size_t size;
  size_t pixels;
};

EXPORT Mapping* studio_map(const char* path, int pixels) {
  if (pixels <= 0 || pixels > 320 * 240) return nullptr;
  const size_t size = 8 + 2 * (8 + 2 * pixels + 8192);
#ifdef _WIN32
  const auto file = std::filesystem::u8path(path);
  HANDLE fd = CreateFileW(file.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
  if (fd == INVALID_HANDLE_VALUE) return nullptr;
  BY_HANDLE_FILE_INFORMATION info{};
  HANDLE mapping = nullptr;
  if (GetFileInformationByHandle(fd, &info) &&
      !(info.dwFileAttributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) &&
      !info.nFileSizeHigh && info.nFileSizeLow == size)
    mapping = CreateFileMappingW(fd, nullptr, PAGE_READONLY, 0, 0, nullptr);
  CloseHandle(fd);
  if (!mapping) return nullptr;
  void* data = MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, size);
  CloseHandle(mapping);
  if (!data) return nullptr;
#else
  int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) return nullptr;
  struct stat st{};
  void* data = MAP_FAILED;
  if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && size_t(st.st_size) == size)
    data = mmap(nullptr, size, PROT_READ, MAP_SHARED, fd, 0);
  close(fd);
  if (data == MAP_FAILED) return nullptr;
#endif
  return new Mapping{static_cast<const uint32_t*>(data), size, size_t(pixels)};
}

EXPORT void studio_unmap(Mapping* m) {
#ifdef _WIN32
  UnmapViewOfFile(m->words);
#else
  munmap(const_cast<uint32_t*>(m->words), m->size);
#endif
  delete m;
}

// The destination belongs to Dart. Never retain a pointer into a live slot.
EXPORT uint32_t studio_frame(Mapping* m, uint32_t last, uint8_t* out) {
  static_assert(std::atomic<uint32_t>::is_always_lock_free);
  const auto* counter = reinterpret_cast<const std::atomic<uint32_t>*>(m->words);
  const auto seq = counter->load(std::memory_order_acquire);
  if (!seq || seq == last) return 0;
  auto slot = reinterpret_cast<const uint8_t*>(m->words + 2) +
              (seq & 1) * (8 + 2 * m->pixels + 8192);
  auto src = reinterpret_cast<const uint16_t*>(slot + 8);
  memcpy(out, slot, 8);
  out += 8;
  for (size_t i = 0; i < m->pixels; ++i) {
    const uint16_t p = src[i];
    const unsigned r = p >> 11, g = (p >> 5) & 63, b = p & 31;
    *out++ = static_cast<uint8_t>((r << 3) | (r >> 2));
    *out++ = static_cast<uint8_t>((g << 2) | (g >> 4));
    *out++ = static_cast<uint8_t>((b << 3) | (b >> 2));
    *out++ = 255;
  }
  std::atomic_thread_fence(std::memory_order_acquire);
  return seq == counter->load(std::memory_order_relaxed) ? seq : 0;
}

// Brings this process's window forward. Called from the Dart thread.
#ifdef _WIN32
EXPORT void studio_allow_front(uint32_t process) { AllowSetForegroundWindow(process); }

static BOOL CALLBACK show_own(HWND window, LPARAM) {
  DWORD process = 0;
  wchar_t name[64] = L"";
  GetWindowThreadProcessId(window, &process);
  GetClassNameW(window, name, 64);
  if (process != GetCurrentProcessId() || wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW"))
    return TRUE;
  if (IsIconic(window)) ShowWindowAsync(window, SW_RESTORE);
  SetForegroundWindow(window);
  return FALSE;
}

EXPORT void studio_show() { EnumWindows(show_own, 0); }
#else
static gboolean show_own(gpointer) {
  GApplication* app = g_application_get_default();
  GtkWindow* window = app ? gtk_application_get_active_window(GTK_APPLICATION(app)) : nullptr;
  if (window) gtk_window_present_with_time(window, GDK_CURRENT_TIME);
  return G_SOURCE_REMOVE;
}

EXPORT void studio_show() { g_idle_add(show_own, nullptr); }
#endif
