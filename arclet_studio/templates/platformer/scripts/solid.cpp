// Ground and platforms: as large as the sprite.
#include "scene_data.h"

namespace {
void create(arc::scene::World &, arc::scene::Actor &a) {
  a.width = a.def->color->w;
  a.height = a.def->color->h;
}
}  // namespace

const arc::scene::Behaviour game_scripts::Solid = {create};
