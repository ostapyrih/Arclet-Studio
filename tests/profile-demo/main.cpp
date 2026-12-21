#include <arclet/runtime_instances.h>
#include <arclet/services.h>
#include <stdio.h>

extern "C" int game_main(const ArcSys *) {
  if (arc::openCanvas() != 0) return 1;
  arc::frameRate(30);
  arc::RuntimeInstances server;
  arc::Services rpc;
  ArcLocal msg{};
  unsigned run = 0;
  arc::saveRead("run", run);
  ++run;
  if (!arc::saveWrite("run", run)) return 10;
  unsigned char step = 0, player = 0;
  bool ready = false, moved = false;
  if (!server.join("zone", "a")) return 2;
  for (int frame=0; arc::running() && frame<450; ++frame) {
    arc::nextFrame();
    arc::clear(0);
    arc::text(moved ? "B" : "A", 40, 20, 1);
    arc::endFrame();
    if (server.busy()) {
      int status = server.poll();
      if (!status) continue;
      if (status != 200) return 3;
      if (step) moved = true;
    }
    if (arc::match::poll(msg)<0 || msg.state==ARC_LOCAL_LOST) return 4;
    if (msg.size==4 && msg.sender==255) {
      if (msg.data[0]=='a' && msg.data[1]==3) ready=true;
      if (step==16 && !rpc.busy() && msg.data[2+msg.slot]==16 &&
          ((player==1 && msg.data[0]=='b') || (player==2 && msg.data[0]=='a' && msg.data[1]!=3))) return 0;
    }
    if (!ready) continue;
    if (rpc.busy()) {
      int status = rpc.poll();
      if (!status) continue;
      if (status!=200 || rpc.result.count!=2 || rpc.value()[1]!=step) return 5;
      player=rpc.value()[0];
      msg.size=1;
      msg.data[0]=step;
      if (arc::match::send(msg)<0) return 6;
      if (player==1 && step==8) {
        if (!server.transfer("zone","b")) return 7;
        continue;
      }
    }
    if (step<16 && frame%3==0) {
      char nonce[13];
      snprintf(nonce,sizeof nonce,"p%08x%02x",run,unsigned(++step));
      if (!rpc.rpc("step",nonce,&step,1)) return 8;
    }
  }
  return 9;
}
