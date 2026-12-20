// Display adapter for Studio Core mmap-v1. No simulator or SDK logic here.
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <cstdint>
#include <cstring>

struct Mapping {
  const uint32_t* words;
  size_t size;
  size_t pixels;
};

#define EXPORT extern "C" __attribute__((visibility("default")))
EXPORT Mapping* studio_map(const char* path, int pixels) {
  if (pixels <= 0 || pixels > 320 * 240) return nullptr;
  const size_t size = 8 + 2 * (8 + 2 * pixels + 8192);
  int fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) return nullptr;
  struct stat st{};
  void* data = MAP_FAILED;
  if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && size_t(st.st_size) == size)
    data = mmap(nullptr, size, PROT_READ, MAP_SHARED, fd, 0);
  close(fd);
  if (data == MAP_FAILED) return nullptr;
  return new Mapping{static_cast<const uint32_t*>(data), size, size_t(pixels)};
}

EXPORT void studio_unmap(Mapping* m) {
  munmap(const_cast<uint32_t*>(m->words), m->size);
  delete m;
}

// The destination belongs to Dart. Never retain a pointer into a live slot.
EXPORT uint32_t studio_frame(Mapping* m, uint32_t last, uint8_t* out) {
  const auto seq = __atomic_load_n(m->words, __ATOMIC_ACQUIRE);
  if (!seq || seq == last) return 0;
  auto slot = reinterpret_cast<const uint8_t*>(m->words + 2) +
              (seq & 1) * (8 + 2 * m->pixels + 8192);
  auto src = reinterpret_cast<const uint16_t*>(slot + 8);
  memcpy(out, slot, 8);
  out += 8;
  for (size_t i = 0; i < m->pixels; ++i) {
    const uint16_t p = src[i];
    const uint8_t r = p >> 11, g = (p >> 5) & 63, b = p & 31;
    *out++ = (r << 3) | (r >> 2);
    *out++ = (g << 2) | (g >> 4);
    *out++ = (b << 3) | (b >> 2);
    *out++ = 255;
  }
  __atomic_thread_fence(__ATOMIC_ACQUIRE);
  return seq == __atomic_load_n(m->words, __ATOMIC_RELAXED) ? seq : 0;
}
