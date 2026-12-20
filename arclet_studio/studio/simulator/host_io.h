#pragma once

#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <io.h>
#include <fcntl.h>
#else
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#endif

namespace host {
// This mapping lives until the single game process exits.
inline uint32_t *mapMedia(const char *path, size_t size) {
#ifdef _WIN32
  HANDLE file = CreateFileA(path, GENERIC_READ | GENERIC_WRITE,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return nullptr;
  LARGE_INTEGER length{};
  HANDLE mapping = nullptr;
  if (GetFileSizeEx(file, &length) && length.QuadPart == static_cast<LONGLONG>(size))
    mapping = CreateFileMappingW(file, nullptr, PAGE_READWRITE, 0, 0, nullptr);
  CloseHandle(file);
  if (!mapping) return nullptr;
  void *p = MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, size);
  CloseHandle(mapping);
#else
  int fd = open(path, O_RDWR);
  if (fd < 0) return nullptr;
  struct stat st{};
  void *p = MAP_FAILED;
  if (!fstat(fd, &st) && size_t(st.st_size) == size)
    p = mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  close(fd);
  if (p == MAP_FAILED) return nullptr;
#endif
  return static_cast<uint32_t *>(p);
}

inline FILE *stageSave(std::string &path) {
#ifdef _WIN32
  if (_mktemp_s(path.data(), path.size() + 1)) return nullptr;
  int fd = _open(path.c_str(), _O_CREAT | _O_EXCL | _O_WRONLY | _O_BINARY, 0600);
#else
  int fd = mkstemp(path.data());
#endif
  if (fd < 0) return nullptr;
  FILE *out = fdopen(fd, "wb");
  if (!out) {
    close(fd);
    remove(path.c_str());
  }
  return out;
}

inline bool sync(FILE *f) {
  if (fflush(f)) return false;
#ifdef _WIN32
  return _commit(_fileno(f)) == 0;
#else
  return fsync(fileno(f)) == 0;
#endif
}

inline bool replace(const char *from, const char *to) {
#ifdef _WIN32
  return MoveFileExA(from, to, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
#else
  return rename(from, to) == 0;
#endif
}

inline void clearEnv(const char *name) {
#ifdef _WIN32
  _putenv_s(name, "");
#else
  unsetenv(name);
#endif
}
}
