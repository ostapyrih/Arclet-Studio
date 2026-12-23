// The robot on the flat map. B changes the camera: the map is 2D, the island 3D, in one scene.
#include <arclet/scene3d.h>
#include "scene_data.h"

namespace {
using namespace arc::scene;

void update(World &w, Actor &a) {
  Actor *robot = w.reference(a, "robot"), *map = w.reference(a, "map"), *world = w.reference(a, "world");
  if (!robot || !map || !world) return;
  a.x = robot->place->x * 2 / 5 - 2;  // the map shows 5 units as 2 pixels
  a.y = -robot->place->z * 2 / 5 - 2;
  if (arc::pressed(ARC_BTN_B)) {
    w.look(w.deep ? *map : *world);
    w.awake3d = w.deep;  // the island waits while the map is open
  }
}
}  // namespace

const Behaviour game_scripts::Map = {nullptr, update};
