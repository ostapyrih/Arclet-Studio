#include <arclet/runtime_instances.h>
#include <arclet/services.h>

extern "C" int game_main(const ArcSys *) {
  if (arc::openCanvas() != 0) return 1;
  arc::frameRate(30);
  arc::font(ARC_FONT_SMALL);
  arc::RuntimeInstances instances;
  arc::Services rpc;
  ArcLocal msg{};
  const unsigned char one = 1;
  enum Step { Prepare, Join, Call, Retry, First, Denied, StillHere, Transfer, Second, Done };
  Step step = Prepare;
  const char *labels[] = {"Prepare", "Join A", "RPC", "Retry", "World A",
                          "Denied", "Still in A", "Transfer", "World B", "Passed"};
  if (!instances.prepare("zone", "a")) return 2;
  for (int frame = 0; arc::running() && frame < 360; ++frame) {
    arc::nextFrame();
    arc::clear(0);
    arc::text(labels[step], arc::width()/2, 24, 1, ARC_ALIGN_CENTER);
    arc::endFrame();
    if (step == Done) return 0;
    if (instances.busy()) {
      int status = instances.poll();
      if (!status) continue;
      if (step == Denied) {
        if (status != 403) return 3;
        step = StillHere;
      } else if (status != 200) return 4;
      else if (step == Prepare) {
        if (!instances.join("zone", "a")) return 5;
        step = Join;
      } else if (step == Join) {
        if (!rpc.rpc("increment", "demo0001", &one, 1)) return 6;
        step = Call;
      } else step = Second;
    } else if (rpc.busy()) {
      int status = rpc.poll();
      if (!status) continue;
      if (status != 200 || rpc.result.count != 1 || rpc.value()[0] != 1) return 7;
      if (step == Call) {
        if (!rpc.rpc("increment", "demo0001", &one, 1)) return 8;
        step = Retry;
      } else step = First;
    } else {
      if (arc::match::poll(msg) < 0 || msg.state == ARC_LOCAL_LOST) return 9;
      unsigned char input = step == First ? 10 : step == StillHere ? 20 : 30;
      if (msg.size == 2 && msg.sender == 255 && msg.data[1] == input+1) {
        if (msg.data[0] != (step == Second ? 'b' : 'a')) return 10;
        if (step == Second) step = Done;
        else {
          if (!instances.transfer("zone", step == First ? "x" : "b")) return 11;
          step = step == First ? Denied : Transfer;
        }
      } else if (frame % 3 == 0) {
        msg.size = 1;
        msg.data[0] = input;
        arc::match::send(msg);
      }
    }
  }
  return 12;
}
