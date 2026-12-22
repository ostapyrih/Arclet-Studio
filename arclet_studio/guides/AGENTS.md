# Working on this Arclet game

An Arclet game is C++ on the Arclet SDK, for small consoles. `game.json` is its manifest and
names the SDK version. Arclet Studio gives agents an MCP server named `arclet`: prefer its tools
to your own file and shell tools here. If it is missing, the person can add it in Studio:
Project page, "Connect an agent".

1. Call `project_info` first. It tells how this game is made and what is wrong with it now.
2. Read `sdk_docs` with `studio-files` for the project files, then `scenes` or `2d` and `api`.
3. Change scenes, `studio.json`, `assets.json` and prefabs only with `scene_edit`, `script_add`,
   `scene_enable` and the asset tools. Do not write these files yourself: one wrong field stops
   Studio from opening every scene. Your own tools are fine for C++, `game.json` and pictures.
4. Use `run` to compile, start the game and see its screen. It also reports scene errors. A game
   that starts is not proof that its scenes are right.

A game is made in **one of two ways**, never both. Both are current. `project_info` says which:

- **Scenes** (`studio.json` exists): the SDK generates `game_main` from the scenes; you write behaviour
  in `scripts/*.cpp`. Do not add a `game_main`. Look for a component first: movement, platforms,
  spawning, counters and conditions need no script.
- **Own code** (no `studio.json`): `game_main` in C++ draws everything. Do not add scenes or
  `studio.json`; the scene tools are not for this game.

Do not change one kind into the other unless the person asks for it.
