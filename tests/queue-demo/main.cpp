#include <arclet/matchmaking.h>
#include <arclet/sessions.h>

extern "C" int game_main(const ArcSys *) {
  if (arc::openCanvas() != 0) return -1;
  arc::frameRate(30);
  arc::font(ARC_FONT_SMALL);
  arc::Matchmaking queue;
  arc::Sessions sessions;
  ArcLocal packet{};
  int tick = 0;
  bool received = false, confirmed = false, cancel = false;
  while (arc::running()) {
    arc::nextFrame();
    ++tick;
    if (sessions.busy() && sessions.poll() == 200) queue = {};
    if (queue.busy()) {
      const int status = queue.poll();
      if (status && status != 200) queue = {};
      else if (status == 200 && cancel && queue.result.state == ARC_QUEUE_ASSIGNED) {
        cancel = false;
        queue.refresh();
      }
    }
    const char *label = "A Join";
    if (queue.result.state == ARC_QUEUE_WAITING) {
      label = "Waiting / B Cancel";
      cancel |= arc::pressed(ARC_BTN_B);
      if (!queue.busy()) {
        if (cancel) queue.cancel();
        else if (tick % 6 == 0) queue.refresh();
      }
    } else if (queue.result.state == ARC_QUEUE_ASSIGNED) {
      label = "Connecting";
      if (!sessions.busy() && !queue.busy()) {
        if (arc::match::poll(packet) < 0 || packet.state == ARC_LOCAL_LOST) queue = {};
        else if (confirmed && arc::pressed(ARC_BTN_B)) sessions.leave(queue.result.code);
        else if (packet.state == ARC_LOCAL_PLAYING) {
          if (packet.size == 1) {
            received |= packet.data[0] == 42 || packet.data[0] == 43;
            confirmed |= packet.data[0] == 43;
          }
          label = confirmed ? "Playing / B Leave" : "Connected";
          if (tick % 3 == 0) {
            packet.size = 1;
            packet.data[0] = received ? 43 : 42;
            arc::match::send(packet);
          }
        }
      }
    } else if (arc::pressed(ARC_BTN_A)) {
      cancel = confirmed = received = false;
      queue.join();
    }
    arc::clear(0);
    arc::text(label, arc::width()/2, 24, 1, ARC_ALIGN_CENTER);
    arc::endFrame();
  }
  return 0;
}
