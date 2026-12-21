#include <arclet/runtime_server.h>
#include <arclet/rpc.h>

static unsigned char zone;
static unsigned char player;
static unsigned char value;

ARC_INSTANCE_KEY(n) {
  if (n != 1 || (packet[0] != 'a' && packet[0] != 'b')) return 0;
  zone = packet[0];
  return 1;
}

ARC_SESSION_INIT(unsigned seats) { return seats == 4 && zone != 0; }
ARC_SESSION_ACCEPT(unsigned long long account, unsigned seat) { return account && seat == 0; }
ARC_INSTANCE_TRANSFER_ALLOWED(account, n) {
  return account == player && zone == 'a' && n == 6 &&
         packet[0]=='z' && packet[1]=='o' && packet[2]=='n' && packet[3]=='e' && !packet[4] && packet[5]=='b';
}

int arc_event(int kind, int seat, int size) {
  if (kind == ARC_JOIN && size == 8) player = packet[0];
  if (kind == ARC_LEAVE) player = 0;
  if (kind == ARC_PACKET && size == 1 && player) value = packet[0] + 1;
  if (kind != ARC_TICK || !player || !value) return 0;
  packet[0] = zone;
  packet[1] = value;
  return 2;
}

static int increment(const arc::Rpc &r) {
  if (!r.is("increment") || r.size != 1 || r.storedSize > 1) return -1;
  unsigned char count = (r.storedSize ? r.stored[0] : 0) + r.input[0];
  return r.commit(count);
}
ARC_RPC(increment)
