# Project files of Arclet Studio

Use the tools (`scene_enable`, `scene_edit`, `script_add`, the asset tools) to change these files.
This page is for reading them and for repairing one that was written by hand.

| File | What it holds |
| --- | --- |
| `game.json` | name, version, SDK, displays, buttons, services |
| `studio.json` | the start scene, IDs of assets for scenes, registered scripts |
| `assets.json` | a **list** of what the converter makes: `type`, `name`, `file` and settings |
| `scenes/*.scene.json`, `prefabs/*.prefab.json` | objects with components |
| `scripts/*.cpp` | behaviour of objects |

## studio.json

Only these fields: `schema` (1), `start` (ID of a scene), `assets` (ID used in scenes to `name` in
`assets.json`) and `runtime`, `{}` when there is nothing to set. There is no list of scenes: Studio
finds the files. `runtime.scripts` names each `scripts/*.cpp` with its C++ `type` and `fields`.
Only a game made of scenes has this file. A game with its own `game_main` has no `studio.json`.

## Repair

- Keep a copy of the wrong file, then bring it to the form of the example below.
- `studio.json: unknown [...]`: remove these fields.
- A game of its own code that got a `studio.json` by mistake: remove `studio.json` and its scenes.
- `assets.json: expected a list`: the file must begin with `[`, also when there is one asset.
- Call `project_info` again: `sceneProblem` is gone when Studio can open the scenes.

## A complete small game with scenes
