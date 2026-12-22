// Text over the level. Objects lower in the hierarchy are drawn above it.
#include "view.h"
#include <stdio.h>

namespace {
void draw(arc::scene::World &w, arc::scene::Actor &a) {
  const auto *player = w.reference(a, "player");
  char line[16];
  snprintf(line, sizeof line, "COINS %d", player ? int(player->state) : 0);
  arc::camera(0, 0);
  arc::text(line, 2, 2, 7);
  if (player) follow(*player);  // the rest of the level is drawn where it was
}
}  // namespace

const arc::scene::Behaviour game_scripts::Hud = {nullptr, nullptr, nullptr, draw};
