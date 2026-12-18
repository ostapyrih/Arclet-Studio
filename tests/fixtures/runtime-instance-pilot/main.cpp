#include <arclet/runtime_instances.h>
#include <stdio.h>
extern "C" int game_main(const SystemApi *sys) {
  if (sys->gfx_begin(ARC_GFX_MONO)) return 1;
  arc::frameRate(30);
  arc::RuntimeInstances runtime;
  unsigned phase=0;
  bool seenA=false,transferStarted=false,timeoutTested=false;
  unsigned long long first=0;
  int failure=0;
  while (arc::running()) {
    arc::nextFrame();
    arc::clear(0);
    ArcLocal frame{};
    sys->local(ARC_MATCH_POLL,0,&frame);
    if (!phase) {
      if (!runtime.join("sector","-128:-128")) return 2;
      phase=1;
    }
    if (runtime.busy()) {
      int status=runtime.poll();
      if (status==200) {
        if (phase==1) {
          phase=2;first=runtime.result.id;
          printf("INSTANCE_ONLINE %llu\n",first);
        } else if (phase==3 && runtime.result.id!=first) {
          phase=4;
          printf("INSTANCE_TRANSFERRED %llu\n",(unsigned long long)runtime.result.id);
        } else if (phase==5) {
          phase=6;failure=5;
        }
      } else if (status!=0) {
        if (phase==3 && !timeoutTested) {
          phase=2; transferStarted=false; timeoutTested=true;
          if (frame.state==ARC_LOCAL_PLAYING && runtime.activeCode()[0]) printf("INSTANCE_TIMEOUT_RETAINED\n");
          else failure=10;
        } else if (phase==5) {
          phase=6;
          if (frame.state==ARC_LOCAL_PLAYING) printf("INSTANCE_OLD_CONNECTION_RETAINED\n");
          else failure=7;
        } else {
          printf("INSTANCE_ERROR %d\n",status);failure=4;phase=7;
        }
      }
    }
    if (arc::pressed(ARC_BTN_A)) seenA=true;
    if (seenA&&phase==2&&!runtime.busy()&&!transferStarted) {
      transferStarted=true;
      if (!runtime.transfer("sector","β/zone")) return 3;
      phase=3;
    }
    if (phase==4&&!runtime.busy()) {
      if (!runtime.transfer("sector","quota should reject")) return 9;
      phase=5;
    }
    arc::endFrame();
  }
  return !first|| (seenA&&phase!=6) ? 8:failure;
}
