// Display adapter for Studio Core mmap-v2. No simulator or SDK logic here.
#include <atomic>
#ifdef _WIN32
#include <windows.h>
#include <mmsystem.h>
#include <filesystem>
#include <cwchar>
#define EXPORT extern "C" __declspec(dllexport)
#else
#ifdef __APPLE__  // compiled as Objective-C++
#include <AudioToolbox/AudioToolbox.h>
#include <Cocoa/Cocoa.h>
#else
#include <dlfcn.h>
#include <gtk/gtk.h>
#endif
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#define EXPORT extern "C" __attribute__((visibility("default"), used))
#endif
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>

// Sound of the console in front: 22050 Hz stereo, on a thread of its own so that a slow
// device never holds the picture. A computer without a sound device just stays silent.
class Speaker {
 public:
  // Never destroyed: its thread plays until the process ends.
  static Speaker& shared() {
    static auto* speaker = new Speaker;
    return *speaker;
  }

  // A recording heard over the console, in place of the one before it. Nothing stops it.
  void hear(const int16_t* data, size_t count) {
    std::lock_guard<std::mutex> hold(lock_);
    record_.assign(data, data + count);
    heard_ = 0;
    if (count) start();
  }

  void play(const int16_t* data, size_t count) {
    std::lock_guard<std::mutex> hold(lock_);
    // Sound that waits longer than this would lag behind the picture.
    if (queue_.size() > kLimit) queue_.clear();
    queue_.insert(queue_.end(), data, data + count);
    start();
  }

 private:
  void start() {
    if (!started_) {
      started_ = true;
      std::thread([this] { run(); }).detach();
    }
    wake_.notify_one();
  }

  static constexpr unsigned kRate = 22050;
  static constexpr size_t kBlock = 441 * 2, kLimit = 2 * kRate / 5;  // values: two in a frame
  std::mutex lock_;
  std::condition_variable wake_;
  std::vector<int16_t> queue_, record_;
  size_t heard_ = 0;
  bool started_ = false;

  // One block to play. After silence a little is collected first, against gaps.
  void take(std::vector<int16_t>& out) {
    std::unique_lock<std::mutex> hold(lock_);
    if (queue_.size() < kBlock) {
      wake_.wait(hold, [this] { return queue_.size() >= 3 * kBlock || heard_ < record_.size(); });
    }
    out.assign(kBlock, 0);
    if (queue_.size() >= kBlock) {
      std::copy_n(queue_.begin(), kBlock, out.begin());
      queue_.erase(queue_.begin(), queue_.begin() + kBlock);
    }
    for (size_t i = 0; i < kBlock && heard_ < record_.size(); ++i, ++heard_)
      out[i] = static_cast<int16_t>(std::clamp(out[i] + record_[heard_], -32768, 32767));
  }

#ifdef _WIN32
  void run() {
    WAVEFORMATEX format{WAVE_FORMAT_PCM, 2, kRate, kRate * 4, 4, 16, 0};
    HWAVEOUT device = nullptr;
    HANDLE done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    bool open = waveOutOpen(&device, WAVE_MAPPER, &format, reinterpret_cast<DWORD_PTR>(done), 0,
                            CALLBACK_EVENT) == MMSYSERR_NOERROR;
    constexpr int kBuffers = 6;
    std::vector<int16_t> data[kBuffers];
    WAVEHDR headers[kBuffers]{};
    for (int i = 0;; i = (i + 1) % kBuffers) {
      WAVEHDR& header = headers[i];
      while (open && (header.dwFlags & WHDR_INQUEUE)) WaitForSingleObject(done, 100);
      if (open && (header.dwFlags & WHDR_PREPARED)) waveOutUnprepareHeader(device, &header, sizeof header);
      take(data[i]);
      if (!open) continue;
      header = {};
      header.lpData = reinterpret_cast<char*>(data[i].data());
      header.dwBufferLength = static_cast<DWORD>(data[i].size() * 2);
      if (waveOutPrepareHeader(device, &header, sizeof header) != MMSYSERR_NOERROR ||
          waveOutWrite(device, &header, sizeof header) != MMSYSERR_NOERROR)
        header.dwFlags = 0;
    }
  }
#elif defined(__APPLE__)
  // The queue hands back each buffer it has played; this thread fills it again.
  struct Free {
    std::mutex lock;
    std::condition_variable wake;
    std::vector<AudioQueueBufferRef> buffers;
  };

  static void played(void* user, AudioQueueRef, AudioQueueBufferRef buffer) {
    auto* free = static_cast<Free*>(user);
    std::lock_guard<std::mutex> hold(free->lock);
    free->buffers.push_back(buffer);
    free->wake.notify_one();
  }

  void run() {
    AudioStreamBasicDescription format{};
    format.mSampleRate = kRate;
    format.mFormatID = kAudioFormatLinearPCM;
    format.mFormatFlags = kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked;
    format.mBytesPerPacket = format.mBytesPerFrame = 4;
    format.mFramesPerPacket = 1;
    format.mChannelsPerFrame = 2;
    format.mBitsPerChannel = 16;
    constexpr UInt32 kBytes = kBlock * 2;
    Free free;
    AudioQueueRef queue = nullptr;
    bool open = AudioQueueNewOutput(&format, played, &free, nullptr, nullptr, 0, &queue) == noErr;
    for (int i = 0; open && i < 6; ++i) {
      AudioQueueBufferRef buffer;
      open = AudioQueueAllocateBuffer(queue, kBytes, &buffer) == noErr;
      if (open) free.buffers.push_back(buffer);
    }
    open = open && AudioQueueStart(queue, nullptr) == noErr;
    std::vector<int16_t> block;
    for (;;) {
      take(block);
      if (!open) continue;
      AudioQueueBufferRef buffer;
      {
        std::unique_lock<std::mutex> hold(free.lock);
        // A device that was unplugged may never give its buffers back.
        if (!free.wake.wait_for(hold, std::chrono::seconds(1), [&] { return !free.buffers.empty(); })) continue;
        buffer = free.buffers.back();
        free.buffers.pop_back();
      }
      memcpy(buffer->mAudioData, block.data(), kBytes);
      buffer->mAudioDataByteSize = kBytes;
      if (AudioQueueEnqueueBuffer(queue, buffer, 0, nullptr) != noErr) played(&free, queue, buffer);
    }
  }
#else
  // PulseAudio, or PipeWire in its place, is there on every desktop; without it nothing plays.
  void run() {
    struct Format { int format; uint32_t rate; uint8_t channels; };
    struct Buffering { uint32_t max, target, prebuffer, minimum, fragment; };
    using Open = void* (*)(const char*, const char*, int, const char*, const char*, const Format*,
                           const void*, const Buffering*, int*);
    using Write = int (*)(void*, const void*, size_t, int*);
    void* library = dlopen("libpulse-simple.so.0", RTLD_NOW | RTLD_LOCAL);
    auto open = library ? reinterpret_cast<Open>(dlsym(library, "pa_simple_new")) : nullptr;
    auto write = library ? reinterpret_cast<Write>(dlsym(library, "pa_simple_write")) : nullptr;
    const Format format{3 /* S16LE */, kRate, 2};
    const Buffering buffering{~0u, kBlock * 2 * 4, ~0u, ~0u, ~0u};
    void* stream = open && write ? open(nullptr, "Arclet Studio", 1 /* playback */, nullptr, "Game",
                                        &format, nullptr, &buffering, nullptr) : nullptr;
    std::vector<int16_t> block;
    for (;;) {
      take(block);
      if (stream && write(stream, block.data(), block.size() * 2, nullptr) < 0) stream = nullptr;
    }
  }
#endif
};

// Sound of one picture: up to 4096 frames of left and right.
constexpr size_t kFrames = 4096, kSound = kFrames * 4;

struct Mapping {
  const uint32_t* words;
  size_t size;
  size_t pixels;
};

EXPORT Mapping* studio_map(const char* path, int pixels) {
  if (pixels <= 0 || pixels > 320 * 240) return nullptr;
  const size_t size = 8 + 2 * (8 + 2 * pixels + kSound);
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
EXPORT uint32_t studio_frame(Mapping* m, uint32_t last, uint8_t* out, int loud) {
  static_assert(std::atomic<uint32_t>::is_always_lock_free);
  const auto* counter = reinterpret_cast<const std::atomic<uint32_t>*>(m->words);
  const auto seq = counter->load(std::memory_order_acquire);
  if (!seq || seq == last) return 0;
  auto slot = reinterpret_cast<const uint8_t*>(m->words + 2) +
              (seq & 1) * (8 + 2 * m->pixels + kSound);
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
  static int16_t sound[2 * kFrames * 2];
  uint32_t samples = 0;
  if (loud) {
    // The frame before this one is still in the other slot: a reader that missed its
    // picture must not miss its sound.
    const uint8_t* slots[] = {reinterpret_cast<const uint8_t*>(m->words + 2) +
                                  ((seq - 1) & 1) * (8 + 2 * m->pixels + kSound),
                              slot};
    for (int i = last && seq - last > 1 ? 0 : 1; i < 2; ++i) {
      uint32_t count;
      memcpy(&count, slots[i] + 4, 4);
      count = std::min<uint32_t>(count, kFrames);
      memcpy(sound + samples, slots[i] + 8 + 2 * m->pixels, count * 4);
      samples += count * 2;
    }
  }
  std::atomic_thread_fence(std::memory_order_acquire);
  if (seq != counter->load(std::memory_order_relaxed)) return 0;
  if (samples) Speaker::shared().play(sound, samples);
  return seq;
}

// Left and right in turn at 22050 Hz; count 0 stops the recording that plays.
EXPORT void studio_hear(const int16_t* data, int count) {
  Speaker::shared().hear(data, count > 0 ? size_t(count) : 0);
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
#elif defined(__APPLE__)
// Since macOS 14 a program comes forward only when the one in front lets it.
EXPORT void studio_allow_front(uint32_t process) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (@available(macOS 14.0, *)) {
      NSRunningApplication* other =
          [NSRunningApplication runningApplicationWithProcessIdentifier:static_cast<pid_t>(process)];
      if (other) [NSApp yieldActivationToApplication:other];
    }
  });
}

EXPORT void studio_show() {
  dispatch_async(dispatch_get_main_queue(), ^{
    [NSApp activateIgnoringOtherApps:YES];
    for (NSWindow* window in NSApp.windows) {
      if (!window.canBecomeMainWindow) continue;
      if (window.miniaturized) [window deminiaturize:nil];
      [window makeKeyAndOrderFront:nil];
    }
  });
}
#else
static gboolean show_own(gpointer) {
  GApplication* app = g_application_get_default();
  GtkWindow* window = app ? gtk_application_get_active_window(GTK_APPLICATION(app)) : nullptr;
  if (window) gtk_window_present_with_time(window, GDK_CURRENT_TIME);
  return G_SOURCE_REMOVE;
}

EXPORT void studio_show() { g_idle_add(show_own, nullptr); }
#endif
