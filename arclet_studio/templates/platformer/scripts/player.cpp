// Runs, jumps, collects coins and reaches the flag.
#include "scene_data.h"

namespace {
using namespace arc::scene;

int fall = 0;  // vertical speed, pixels per frame

bool blocked(World &w, const Actor &a, int x, int y) {
  for (unsigned i = 0; i < w.capacity; ++i) {
    const Actor &b = w.actors[i];
    if (b.alive() && b.def->script == &game_scripts::Solid && x < b.x + b.width && b.x < x + a.width &&
        y < b.y + b.height && b.y < y + a.height)
      return true;
  }
  return false;
}

void create(World &w, Actor &a) {
  a.width = 10;
  a.height = 12;
  a.state = w.carry;  // coins from the previous level
  fall = 0;
}

void update(World &w, Actor &a) {
  const int right = a.integer("width") - a.width;
  const int step = int(arc::held(ARC_BTN_RIGHT)) - int(arc::held(ARC_BTN_LEFT));
  for (int i = a.integer("speed"); i > 0 && step; --i) {
    const int x = a.x + step;
    if (x < 0 || x > right || blocked(w, a, x, a.y)) break;
    a.x = x;
  }

  if (arc::pressed(ARC_BTN_A) && blocked(w, a, a.x, a.y + 1)) {
    fall = -a.integer("jump");
    arc::note(0, ARC_WAVE_SQUARE, 520, 8, 60);
  }
  const int way = fall < 0 ? -1 : 1;
  for (int i = fall * way; i > 0; --i) {
    if (blocked(w, a, a.x, a.y + way)) {
      fall = 0;
      break;
    }
    a.y += way;
  }
  if (fall < 6) ++fall;
  if (a.y > 80) w.go(w.level->id, w.carry);  // fell: the level again

  // Levels are 64 pixels high. A taller screen shows more sky.
  int x = a.x + a.width / 2 - arc::width() / 2;
  const int last = a.integer("width") - arc::width();
  if (x > last) x = last;
  if (x < 0) x = 0;
  arc::camera(x, 64 - arc::height());
}

void contact(World &w, Actor &a, Actor &other) {
  if (other.def->script == &game_scripts::Coin) {
    ++a.state;
    w.remove(other);
    arc::note(0, ARC_WAVE_TRIANGLE, 990, 10, 80);
  } else if (other.def->script == &game_scripts::Goal) {
    const unsigned next = unsigned(w.level - w.levels) + 1;
    w.go(w.levels[next < w.count ? next : 0].id, a.state);
  }
}
}  // namespace

const arc::scene::Behaviour game_scripts::Player = {create, update, contact};
