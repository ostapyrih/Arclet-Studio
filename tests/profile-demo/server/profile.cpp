#include <arclet/runtime_server.h>
#include <arclet/rpc.h>
static unsigned char zone;
static unsigned mask;
static unsigned char replies[2];
ARC_INSTANCE_KEY(n) {
  zone = packet[0];
  return n == 1 && (zone == 'a' || zone == 'b');
}
ARC_SESSION_ACCEPT(unsigned long long account, unsigned seat) { return seat < 2; }
ARC_INSTANCE_TRANSFER_ALLOWED(account, n) {
  return account == 1 && zone == 'a' && n == 6 && packet[5] == 'b';
}
int arc_event(int kind, int seat, int size) {
  if (kind == ARC_JOIN) mask |= 1u << seat;
  if (kind == ARC_LEAVE) mask &= ~(1u << seat);
  if (kind == ARC_PACKET && size == 1 && seat < 2) replies[seat] = packet[0];
  if (kind != ARC_TICK) return 0;
  packet[0] = zone;
  packet[1] = mask;
  packet[2] = replies[0];
  packet[3] = replies[1];
  return 4;
}
static int work(const arc::Rpc &r) {
  if (!r.is("step") || r.size != 1) return -1;
  volatile unsigned hash = 1;
  // One deliberately expensive invocation, before the move.
  unsigned loops = r.account == 1 && r.input[0] == 5 ? 5000000 : 50;
  for (unsigned i = 0; i < loops; ++i) hash = hash * 33u + i;
  unsigned char result[2] = {(unsigned char)r.account, r.input[0]};
  return r.commit(result);
}
ARC_RPC(work)
