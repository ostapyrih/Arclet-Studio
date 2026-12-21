// Reference gameplay for the scene graph. SDK 0.2.1 runs this author-owned entry point.
#include <arclet/arclet_2d.h>
#include "assets.h"

extern "C" int game_main(const ArcSys *sys) {
  const bool uk = sys->core->language() == ARC_LANG_UK;
  if (arc::openCanvas() != 0) return 1;
  sys->gfx->palette(0, colors_count, colors);
  arc::frameRate(30);
  bool playing = false;
  int x = 10;
  while (arc::running()) {
    arc::nextFrame();
    if (!playing && arc::pressed(ARC_BTN_A)) {
      playing = true;
      x = 10;
    } else if (playing && arc::pressed(ARC_BTN_B)) {
      playing = false;
    }
    arc::clear(0);
    if (!playing) {
      arc::draw(badge, 0, 58, 12);
      arc::text(uk ? "A  СТАРТ" : "A  PLAY", 64, 34, 7, ARC_ALIGN_CENTER);
    } else {
      if (x < 96) {
        if (arc::held(ARC_BTN_RIGHT)) ++x;
        if (arc::held(ARC_BTN_LEFT) && x > 2) --x;
      }
      arc::rect(2, 42, 114, 1, 7);
      arc::rect(x, 32, 6, 8, 7);
      if (x < 96) arc::draw(badge, 0, 96, 30);
      else arc::text(uk ? "Є!" : "GOT IT!", 52, 18, 7);
      arc::text(uk ? "B  МЕНЮ" : "B  MENU", 4, 4, 7);
    }
    arc::endFrame();
  }
  return 0;
}
