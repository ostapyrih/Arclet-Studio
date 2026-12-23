// Walks, turns and jumps in 3D. The camera follows by itself, gems count themselves.
#include <arclet/scene3d.h>
#include "scene_data.h"

namespace {
using namespace arc::scene;

void create(World &w, Actor &) { w.value("gems") = 0; }

void update(World &w, Actor &a) {
  turn(w, a, (int(arc::held(ARC_BTN_RIGHT)) - int(arc::held(ARC_BTN_LEFT))) * 150);
  walk(w, a, (int(arc::held(ARC_BTN_UP)) - int(arc::held(ARC_BTN_DOWN))) * a.integer("speed"));
  if (arc::pressed(ARC_BTN_A) && grounded(w, a)) {
    a.vy = a.integer("jump");
    play(a.sound("jump_sound"));
  }
  fall(w, a, 320);
  if (a.place->y < -200) w.restart();  // over the edge
  if (Actor *won = w.reference(a, "won")) won->visible = w.value("gems") >= a.integer("gems");
}
}  // namespace

const Behaviour game_scripts::Robot = {create, update};
