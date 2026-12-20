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
  constexpr size_t length = 8u << 20;
  if (files.beginPut(name,key,1,0,length+1) != ARC_DATABASE_INVALID) return 3;
  if (files.beginPut(name,key,1,0,length) || files.write(payload,100) || !files.cancel()) return 11;
  if (files.beginPut(name,key,1,0,length)) return 12;
  for (size_t i=0; i<length; i+=sizeof payload) {
    payload[0] = uint8_t(i >> 12);
    if (files.write(payload,sizeof payload)) return 13;
  }
  if (wait()!=204) return 4;
  const auto revision = files.result.revision;
  if (files.get(name,key) || !files.cancel() || files.busy()) return 5;
  if (files.get(name,key) || wait() != 200 || files.result.length != length ||
      files.result.revision != revision) return 6;
  size_t offset = 0;
  while (files.busy()) {
    size_t page = offset % sizeof readback;
    int n = files.read(readback + page, sizeof readback - page);
    if (n <= 0) return 7;
    payload[0] = uint8_t(offset >> 12);
    if (memcmp(payload + page, readback + page, n)) return 14;
    offset += size_t(n);
  }
  if (offset != length) return 8;
  if (files.erase(name,key,1,revision) || wait() != 204) return 9;
  if (files.get(name,key) || wait() != 404) return 10;
  return 0;
}
