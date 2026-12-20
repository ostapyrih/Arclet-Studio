// Headless acceptance game, compiled against the installed SDK.
#include <arclet/files.h>
#include <cstring>

extern "C" int game_main(const ArcSys *) {
  if (arc::openCanvas()) return 1;
  arc::Files files;
  if (!files.available()) return 2;
  static unsigned char payload[4096], readback[4096];
  for (size_t i = 0; i < sizeof payload; ++i) payload[i] = uint8_t(i);
  const char *name = "diagnostics", *key = "binary";
  auto wait = [&]() {
    for (int i = 0; i < 120 && arc::running(); ++i) {
      arc::nextFrame();
      int code = files.poll();
      arc::endFrame();
      if (code) return code;
    }
    return 0;
  };
  if (files.put(name,key,1,0,payload,4097) != ARC_DATABASE_INVALID) return 3;
  if (files.put(name,key,1,0,payload,sizeof payload) || wait() != 204) return 4;
  const auto revision = files.result.revision;
  if (files.get(name,key) || !files.cancel() || files.busy()) return 5;
  if (files.get(name,key) || wait() != 200 || files.result.length != sizeof payload ||
      files.result.revision != revision) return 6;
  size_t offset = 0;
  while (files.busy()) {
    int n = files.read(readback + offset, sizeof readback - offset);
    if (n <= 0) return 7;
    offset += size_t(n);
  }
  if (offset != sizeof payload || memcmp(payload,readback,sizeof payload)) return 8;
  if (files.erase(name,key,1,revision) || wait() != 204) return 9;
  if (files.get(name,key) || wait() != 404) return 10;
  return 0;
}
