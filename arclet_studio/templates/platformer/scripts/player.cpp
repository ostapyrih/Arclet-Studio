// Runs and jumps. Its Body in the scene falls and stops at walls; coins count
// themselves, slimes walk by themselves and door.cpp opens the next level.
#include "scene_data.h"

namespace {
using namespace arc::scene;

void create(World &w, Actor &a) {
  w.arrive(a);                 // at the object a door named
  a.state = w.value("coins");  // what the hero came to this level with
}

// The level again, or the menu after the last life.
void lose(World &w, Actor &a) {
  if (w.pending >= 0) return;  // already on the way
  w.value("coins") = a.state;
  if (--w.value("lives") > 0) w.restart();
  else w.go("menu");
}

void update(World &w, Actor &a) {
  a.vx = (int(arc::held(ARC_BTN_RIGHT)) - int(arc::held(ARC_BTN_LEFT))) * a.integer("speed");
  if (arc::pressed(ARC_BTN_A) && w.grounded(a)) {
    a.vy = -a.integer("jump");
    play(a.sound("jump_sound"));
  }
  int &best = w.value("best");
  if (w.value("coins") > best) best = w.value("coins");
  if (a.y > w.level->height + 20) lose(w, a);
}

void touch(World &w, Actor &a, Actor &other) {
  if (!other.tagged("enemy")) return;
  if (a.vy > 0 && a.y + a.height < other.y + other.height) {  // came down on it
    a.vy = -a.integer("jump") / 2;
    w.shake(2, 150);
    w.remove(other);
  } else {
    lose(w, a);
  }
}
}  // namespace

const Behaviour game_scripts::Player = {create, update, touch};
