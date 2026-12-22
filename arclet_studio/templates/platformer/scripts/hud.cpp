// Drawn last, over the level: keep this object at the end of the scene.
#include "scene_data.h"
#include <stdio.h>

namespace {
void draw(arc::scene::World &w, arc::scene::Actor &a) {
  const auto *player = w.reference(a, "player");
  char line[16];
  snprintf(line, sizeof line, "COINS %d", player ? int(player->state) : 0);
  arc::camera(0, 0);
  arc::text(line, 2, 2, 7);
}
}  // namespace

const arc::scene::Behaviour game_scripts::Hud = {nullptr, nullptr, nullptr, draw};
