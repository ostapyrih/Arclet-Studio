// What part of the level the screen shows.
#pragma once
#include "scene_data.h"

// Levels are 64 pixels high. A taller screen shows more sky.
inline void follow(const arc::scene::Actor &player) {
  int x = player.x + player.width / 2 - arc::width() / 2;
  const int last = player.integer("width") - arc::width();
  if (x > last) x = last;
  if (x < 0) x = 0;
  arc::camera(x, 64 - arc::height());
}
