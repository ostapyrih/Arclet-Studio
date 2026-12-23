# Working on this Arclet game

An Arclet game is C++ on the Arclet SDK, for small consoles. Arclet Studio gives agents an MCP
server named `arclet`: use its tools here. If it is missing, ask the person to add it in Studio
(Settings, AI agents) and do not work around it.

**Never write or patch these files: `game.json`, `studio.json`, `assets.json`, `*.scene.json`,
`*.prefab.json`.** Studio keeps them, and one wrong field stops the game. Each has a tool:

| To change | Use |
| --- | --- |
| displays, buttons, features, online players, memory, achievements | `game_settings` |
| name, description, version, author, pictures of the Store page | `store_page` |
| the SDK version | `sdk_versions` |
| scenes, objects, prefabs, numbers of the game | `scene_edit`, `scene_enable` |
| pictures, sounds, models | `asset_add` (also changes their settings), `asset_remove` |
| scripts of objects | `script_add`, then edit the `.cpp` |
| the project on the server, its services and versions | `server_release`; the person has the Developer Console |

Your own tools are for C++ and for drawing pictures.

1. Call `project_info` first. It tells how this game is made and what is wrong with it now.
2. Read `sdk_docs`: `scenes` or `2d`, then `api`.
3. Use `run` to compile, start the game and see its screen. It also reports scene errors. A game
   that starts is not proof that its scenes are right.
4. After a change of the SDK a component may be unknown. `scene_read` lists it in `problems` with
   what does its work now: add that, then remove the old one.

A game is made in **one of two ways**, never both. Both are current. `project_info` says which:

- **Scenes**: the SDK generates `game_main` from the scenes; you write behaviour in
  `scripts/*.cpp`. Do not add a `game_main`. Look for a component first: movement, platforms and
  events need no script.
- **Own code**: `game_main` in C++ draws everything. The scene tools are not for this game.

Do not change one kind into the other unless the person asks for it.
