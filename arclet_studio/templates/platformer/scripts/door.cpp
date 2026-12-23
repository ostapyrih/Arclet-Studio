// While the hero stands in the door, up opens the scene of the object `to`.
#include "scene_data.h"

namespace {
using namespace arc::scene;

void stay(World &w, Actor &a, Actor &) {
  if (arc::pressed(ARC_BTN_UP)) w.go(a.spot("to"));
}
}  // namespace

const Behaviour game_scripts::Door = {nullptr, nullptr, nullptr, stay};
