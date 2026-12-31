# Studio Core protocol 1.0

Launch one `arclet-studio serve --stdio` process per trusted local workspace.
The matching CLI exposes the same server through `arclet serve --stdio`.
The process can run native code, edit projects and use local credentials.
Do not expose stdio to untrusted clients or forward it directly to the web.

## Wire format

Send one UTF-8 JSON-RPC 2.0 object or batch per line. Continuously drain stdout.
Only protocol messages appear on stdout. Server diagnostics belong on stderr.
Omit the ID for notifications. Use distinct integer or string IDs for requests.
Read `core.info` first. Read the installed Core package version from `version`.
Check [Desktop compatibility](desktop/compatibility.json), ignore unfamiliar
fields and check advertised capabilities before using optional operations.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"core.info"}
{"jsonrpc":"2.0","id":2,"method":"project.open","params":{"path":"/work/beacon-step"}}
{"jsonrpc":"2.0","id":3,"method":"project.validate"}
{"jsonrpc":"2.0","id":4,"method":"session.start","params":{"display":"mono"}}
```

A long operation returns an operation number scoped to this process. Events can
interleave with replies. Correlate by operation number, independent of request ID.

```jsonl
{"jsonrpc":"2.0","id":4,"result":{"operation":1,"environment":"Local","player":1}}
{"jsonrpc":"2.0","method":"studio.event","params":{"operation":1,"environment":"Local","player":1,"event":"running","media":"/tmp/example/media","width":128,"height":64}}
{"jsonrpc":"2.0","id":5,"method":"session.input","params":{"operation":1,"buttons":16}}
{"jsonrpc":"2.0","id":6,"method":"session.stop","params":{"operation":1}}
```

## Commands

| Method | Named parameters and behavior |
| --- | --- |
| `core.info`, `core.state` | Protocol, methods, sync, USB, Development launch and media capabilities. State reports current environment, players and operation. |
| `project.open` | `path` to a game directory. Reads the ID and pin even if the SDK is missing. `features` lists declared `services`, `achievements`, `runtime`, `scenes`, `space` (3D) and `pair` (two players). |
| `project.create` | Make a game in a new absolute `path`, whose last part is the game ID, and open it. Optional `title`, `sdk`, `template` and `display`. `template` is `2d` (one scene), `platformer` (two levels), `3d` (a small world of models, for color displays only) or `code` (default: the SDK's own C++ template). The first three need an SDK whose catalog row has `scenes`. `display` lists `color`, `mono` or both (default). Without `sdk` use the newest installed compatible version. A failure leaves no folder. |
| `project.files` | `entries` of the game sources, folders first, each with a `path` and a `kind`: `folder`, `scene`, `prefab`, `script`, `image`, `model`, `sound`, `text` or `file`. Scenes and prefabs also have an `id`. `scenes` tells whether the game uses them, `start` is the start scene, `problem` says why the scenes cannot be read. `changed` marks an imported file whose original is newer. Build output, hidden files, links and `game.json`, `studio.json` and `assets.json` are left out. `undo` and `redo` count the steps of the history below. |
| `project.add` | Create an entry of a `kind` in an existing `folder` (empty for the project itself) and return its `path`. `folder` and `scene` take a `name`. `script` also registers its type when the game has scenes; with `object` it is attached to that object of the draft. `asset` copies the absolute `source`; a PNG, OBJ model, tile map, font, sound, song or text table also becomes an asset of the game, and a file that does not convert is refused. The path of the original is kept on this computer only. In a game with scenes, scenes live under `scenes` and scripts under `scripts`. The scene changes are saved at once, so unsaved editor changes are refused. |
| `file.read`, `file.write` | One source file by `path`: `text`, or base64 `data` when it is not UTF-8, up to 4 MiB. Writing replaces the whole file in an existing folder. With `was`, the text the change began from, a file that was changed or deleted since is refused and stays as it is; with `create: true` only a new file is made. `game.json` is validated first. Scenes, `studio.json` and `assets.json` change only through `editor.*` and `asset.*`. Build output, hidden files and keys are refused. |
| `sdk.docs` | The guides of the SDK the game uses; with `name`, the `text` of one. |
| `file.move` | Renames or moves the file or folder `path` to `to`; both can be arrays of the same length. Scenes, `studio.json`, `assets.json` and the Store page follow. An error changes nothing. |
| `file.remove` | Takes `path`, one or an array, out of the game and returns its place in `trash`. The asset made of a file leaves the game with it, and instances of a prefab become ordinary objects. What objects, other assets or the start scene still use is refused with the place that uses it. |
| `file.duplicate` | Copies the file `path`, or an array of files, next to itself under the next free name and returns the new names in `path`. A scene, prefab, script or asset gets its own ID and name. |
| `file.restore` | Puts back what `file.remove` took, with the instances and settings it changed; `trash` is the value it returned. |
| `project.search` | Finds `text` in the project's text files: up to 200 `lines` with `path`, `line` and `text`; `more` when there are others. |
| `agents.guide` | Adds `AGENTS.md` and `CLAUDE.md` with rules for agents to the game and returns the names `created`. `.claude/settings.json` keeps Claude Code from editing the files Studio keeps. Existing files stay as they are, but an `AGENTS.md` that an earlier Studio wrote and nobody changed is renewed, also by `project.open`. |
| `agent.listen`, `agent.answer`, `agent.connect` | For the window of an open project, see [Agents](#agents-mcp). |
| `sdk.catalog` | Installed and published SDKs, newest first, with `installed`, `published` and `compatible` flags and the installed size in `bytes`. With `projects`, a list of game folders, each row names those pinned to it. No network access. |
| `sdk.remove` | Delete one installed `version`. Projects are not changed: a game pinned to it needs `sdk.install` again. |
| `tools.check` | `compiler`: whether the C++ compiler of the simulator is on PATH. `packages`: the tools Studio looks after, `emulator` (virtual consoles), `device` (the compiler for consoles) and `server` (Zig and Node.js for server code). Each has `ready`, `installed` by Studio, `outdated` when only an older version is here, the `bytes` it takes, and the `download` and `disk` sizes when `available` for this computer. |
| `cache.clear` | Delete the compiled files kept between builds. `tools.check` reports their size in `cache`; they never take much more than 1 GB. |
| `tools.install` | Async. Download the pinned archives of a tool `name`, check their digests, start each program once and replace an older version. Reports `progress` events with `done` and `total` bytes. A tool of the system comes first: programs on PATH or named by `ARCLET_QEMU`, `ARCLET_TOOLCHAIN`, `ARCLET_ZIG` and `ARCLET_NODE`. |
| `tools.remove` | Delete what Studio installed of a tool `name`, in every version. Refused while an operation runs or a program is in use. |
| `sdk.list`, `sdk.select` | List installed versions. Select an exact `version` after validating the proposed manifest, then replace game.json atomically. |
| `sdk.install` | Start an operation for the exact published SDK pinned by the open project, or for an explicit catalog `version`, which needs no project. Reject unknown versions. Wait for the operation to finish before validating. Leaves game.json unchanged. |
| `project.validate` | Check the pinned SDK, host ABI and SDK manifest rules. A build also checks sources and assets. |
| `project.sync` | Async. Explicit two-way draft sync using the optional Arclet CLI Network adapter and existing login. Optional `network` origin and `prefer` of `local` or `remote` to resolve conflicts. Development requires an explicit origin. Never send credentials in RPC. |
| `project.build` | Async. Build with the SDK and return `package` and `compatibility` on completion. |
| `project.bundle` | Write the project's sources as one `.arcb` with the SDK and return `package`, `source_digest`, `id`, `version`, `sdk`, `files` and `bytes`. The same bytes as `arclet bundle`. A console cannot install it. |
| `account.state` | `signedIn`, `waiting` for a sign-in in progress, and `unavailable` with the reason when this system cannot keep a sign-in. |
| `account.login`, `account.cancel`, `account.logout` | Return at once and report with `account` events: first `url` and `code` to show, then `signedIn` with the `account` nick, or `reason`. The credential is the one of `arclet login`. It stays in the system's store and is never sent over the protocol. |
| `account.projects` | Return at once, then report with one `projects` event: the `nick`, the `projects` of the account with `game`, `title`, `owned` and `review_status`, and its `consoles` in developer mode with `number`, `name`, `online` and `allowed` (Development access), or `reason`. |
| `release.status` | Return at once, then report with one `release` event: `game`, `version`, `page`, `nick`, `project` and `targets`. `project` is null when the account has none for this game, otherwise `title`, `owned`, `published` and the last `reviews` with `kind` (`build`, `listing`), `status` (`review`, `changes`, `approved`, `published`), `version` and `comment`. Each target has `target`, `status` (`queued`, `building`, `built`, `failed`), `waited` (seconds in the present step while it is `queued` or `building`), `bytes`, `sha512` and `error`; none means this version was not uploaded. `changed` is true when the project's sources differ from the uploaded ones. |
| `release.create`, `release.link`, `release.compare`, `release.sync`, `release.upload`, `release.rebuild`, `release.submit` | One step on the server for the open game: create its project, tie it to the existing project `game` by taking its Game ID, compare game.json with the server, send the Store page (`prefer` is `local` or `remote` for every conflict, or an object with a side for each `field`), upload the sources of this version, build its failed targets again, send it to review. Return at once, then report with a `release` event that also has the `action` and either `done` or `reason`. One request runs at a time. A reviewer approves and publishes on the website. |
| | `release.compare` changes nothing. Its event has `differences`: `field`, `local`, `remote` and `change` of `send`, `take` or `conflict`. |
| `release.fetch` | Download the server's build of this version, for `target` `usb` (`esp32`, the default) or `qemu` (`esp32s3`), check its size and SHA-512 and keep it as `build/<id>.development.arc` for a Development session. Reports like the steps above; `changed` tells that the sources differ from the uploaded ones. |
| `services.read` | Without parameters: the `environment` and every service with `declared` and the `environments` a run can use it in. With `service`, Local only, what it holds: `collections` with rules and up to 200 `items` each (documents for `database`, sizes for `storage`), `achievements` of the selected player or `sessions`. Server code keeps its data in `database` and `storage`. Leaves no trace in the inspector. |
| `settings.read`, `settings.write` | What the game needs: `display`, `features` and `buttons` (each name with `no`, `uses` or `requires`), `hosts`, `ram`, `ram_wanted`, `sessions`, `server` and `achievements`. `other` is the rest of game.json, only to read. Writing takes `values` with only the fields to change, validates the game with its SDK and returns the settings. |
| `listing.read`, `listing.write` | The Store page in game.json: `name`, `description`, `genre`, `author`, `version`, `icon`, `cover`, `screenshots`, the known `genres` and what is `missing` for a review. Writing takes `values` with only the fields to change; an empty one removes the field. Pictures are paths in the project. |
| `listing.image`, `listing.capture` | Copy a PNG or JPEG `source` into `store` for a `slot` of `icon`, `cover` or `screenshot`, or add what the running simulator `operation` shows now as a screenshot. Both return the page. |
| `devices.list` | `ports`: boards on USB cables, each with its `port`, `board` and `name`. Both are null until the console has answered once, for example to `console.games`; other serial ports of the computer are left out. USB requires the pyserial extra. `consoles`: virtual consoles with `id`, `name`, `hardware`, `title`, `display`, `width`, `height`, `audio`, `running` (in any window) and the `system` version last seen. `hardware`: the kinds that can be created. |
| `console.games`, `console.install`, `console.remove` | Async, for a real console in developer mode on `port`. `games` finishes with its developer games and drivers: `id`, `version`, `bytes`, `saves` and `kind`. `install` puts the open game's last package there to stay, `remove` erases the developer game `id` with its saves. A failure has a `code`: `mode_off`, `silent`, `old_system` or `refused`. |
| `devices.create`, `devices.rename`, `devices.account`, `devices.reset`, `devices.remove` | A virtual console of a `hardware` with an optional `name` keeps its own Arclet OS, games and saves. Reset makes it new again, remove deletes it; both are refused while it runs. `account` is `test`, the default, or `own`: who plays on it in Development, a test player or the Arclet ID signed in on the console itself. Every change sends a `devices` event. |
| `session.start` | Async. Default `target` is `host`. Optional `display` is `mono` or `color`, optional `language` is `en` or `uk`, optional `frames` defaults to 0 for unlimited. For `qemu` pass a virtual `device`, for `usb` a detected `port`. These use the last built project package; in Development both take the one of `release.fetch`. `pair` names a second virtual console, or in Local a USB port: both start the game together as players 1 and 2, `running` lists them in `clients` with their own `media`, `width` and `height` (a console on USB has `port` and no picture), and the session ends when one leaves the game. ESP-NOW packets travel between all running virtual consoles of this computer. With `home` a virtual console starts at its home screen, which needs no project. |
| `session.input` | `operation` and host `buttons` as a held 16-bit SDK mask, 0 releases all. With them the simulator of a color console takes `touch`, a finger held at `[x, y]` of its panel; a call without it lifts the finger. A virtual console takes `buttons` too. It and a console on USB accept a single `key` from U D L R A B Q. Q requests HOME; with two consoles it needs no `player` and ends the game on both. When the console is reset, the session finishes. |
| `session.stop`, `operation.cancel` | `operation` to interrupt and join before replying. Cancellation cannot undo remote writes or an already published local package. |
| `environment.set` | `name` is `Local` or `Development`. Switches stop existing work and clear the log. Development runs the server's build on a virtual console or on Breadboard Mono by USB. |
| `players.reset` | Erase what Player 1 and Player 2 of virtual consoles saved on Arclet Network. Returns at once and reports with a `players` event that has `done` or `reason`. In Development a virtual console plays as Player 1, the one of `pair` as Player 2; they belong to the signed-in developer and work only in Development of the own projects. |
| `player.add`, `player.select`, `data.reset` | Local only, while idle. Select by integer `player`. Reset clears temporary host saves for all test players and the event log. Player 1 exists by default. Opening another project or closing Core discards temporary data. Physical console profiles and saves remain independent. |
| `performance.read` | How the running or last game performed, see [Game performance](#game-performance). Optional `player` of a paired session and `last` seconds, 600 by default. |
| `logs.list` | Up to 1000 records of the current environment: how operations went and `log` lines of host games. No serial logs or credential data. |

One operation can run at a time. A session emits `running` when ready and
emits `profile` once a second with numbers in `metrics`, raw as the simulator or Arclet OS reports them.
Each operation ends with `finished` (game `exitCode`, build result or sync
settings), `failed` with `reason` (and the compiler's messages as a list of lines in
`output` when a build failed), or `cancelled`. After a compiler error `problems` lists `file`,
`line`, `column`, `severity` and `message`; `project` tells whether the file belongs to the game.
A host game emits `log` with `text` and a `source`: `game` for its own `log()`, `studio` for the
simulator. More than 100 lines a second are cut. Release mappings on terminal
events. Closing stdin cancels work and releases session resources.

Standard errors include parse (-32700), invalid request (-32600), method
(-32601), parameters (-32602) and internal error (-32603). Core uses -32000
for rejected actions and -32001 for busy or unready sessions.

## Service inspector

Use the same session through `arclet serve --stdio` or `arclet-studio serve --stdio`.
Check `core.info.methods` for availability. Subscribe before starting work.
A notification can arrive before the operation reply.

```jsonl
{"jsonrpc":"2.0","id":10,"method":"inspector.subscribe","params":{"enabled":true}}
{"jsonrpc":"2.0","id":11,"method":"inspector.list","params":{"service":"project"}}
{"jsonrpc":"2.0","id":12,"method":"inspector.export","params":{"player":"Player 1"}}
{"jsonrpc":"2.0","id":13,"method":"inspector.subscribe","params":{"enabled":false}}
```

- Live events use `studio.event` with `event: "inspector"`. Match phases
  `started` and `finished` by `requestId` within one Core process. The parent
  `operation` is the job ID. Only the ordinary job event ends the job.
- Both phases carry UTC `startedAt`, environment, player alias, build target,
  optional numeric `buildVersion`, service and action. The terminal phase adds
  monotonic `durationUs`, `ok`, `source`, `code` and a fixed `reason` or null.
  Sources are local, server, sdk, transport, cancelled and adapter (older CLI without status).
- `inspector.list` returns the last 256 completed summaries plus pending
  requests. `inspector.export` returns the same rows as `{schema: 1, requests: [...]}`.
  Both accept optional exact player and service filters. Unsubscribing stops
  notifications. Changing project or environment and Local reset clear the history.
- The first producer is explicit `project.sync` (service `project`, action `sync`).
  One draft sync can make several HTTP requests. `sentBytes` and `receivedBytes`
  count body bytes across JSON and image exchanges. Unknown sizes are null,
  including unread HTTP error bodies. No headers, URLs, real user IDs,
  exception text, paths or document contents enter the inspector.
  Development draft sync uses the alias Developer. It does not launch a game.

For Linux acceptance install matching CLI and Core source builds, install the
project SDK, then run `python tests/inspector_smoke.py /path/to/beacon-step`.
It copies the project, uses a disposable credential fixture and a loopback
HTTP server, and checks success, denial, conflict, disconnect and cancellation.

## Local on consoles

A game in 3D needs the console's 3D driver. A virtual console gets the signed one of Arclet Store from Core
before the first such game; the last download serves without internet. On a console on USB the person installs it
from Store > Drivers.

In Local a virtual console and a console on USB use the services of Core instead of Arclet Network: Database, Files,
server code and matches (achievements only in the simulator). No account and no internet is needed; the console plays as Player 1 and the one of
`pair` as Player 2. The OS must announce `local-v1` (0.2.26 or newer). Requests and match packets travel over the
developer link (`link.py`, `os/kernel/studio_link.h`), so developer mode must be on. Data is temporary, as in the
simulator, and the console's own profile, saves and account are not used. At 115200 baud the link carries about
11 KB/s, shared with the log. `python tests/link_smoke.py` checks it on virtual consoles.

## Development Cloud Database

Use a trusted Breadboard Mono with the Database USB protocol, Wi-Fi and a
linked profile. Network needs migration 070 and the game Cloud Data routes.
Use the same Network origin as the firmware for login, upload and grants.
Install the USB extra for Core and close other serial monitors.

1. Copy SDK 0.2.11 `database-demo` to an owned developer project. Set the
   project ID and send it with `arclet upload .` or the Store page. When the
   `esp32` target is built, `release.fetch` brings that exact file. Enable Database in Development and
   create a private `diagnostics` collection with owner
   read/create/update/delete. Create a shared `notice` collection with
   signed-in read and server-only writes, and add a `news` record to it.
2. Select Development, subscribe and use the port returned by `devices.list`.
   Send each line separately and wait for its response.

```json
{"jsonrpc":"2.0","id":20,"method":"environment.set","params":{"name":"Development"}}
{"jsonrpc":"2.0","id":21,"method":"inspector.subscribe","params":{"enabled":true}}
{"jsonrpc":"2.0","id":22,"method":"devices.list"}
{"jsonrpc":"2.0","id":24,"method":"release.fetch"}
{"jsonrpc":"2.0","id":23,"method":"session.start","params":{"target":"usb","port":"/dev/ttyUSB0"}}
```

3. Wait for `running`. Press A on Mono for the private sequence. Expect
   204, 200, 204, 409, 200, 204 and 404 in this order, as in Local. Inspect `inspector.list` for the same operation, USB build
   version, slot alias (slot zero is Player 1), status and payload sizes.
4. Stop with HOME. Switch to a second linked profile. Verify denial, then
   run `arclet cloud-data grant-player --project my-game --env development --player GardenTester`
   with the real nickname. Repeat the launch and press B for the
   shared record: 200, 403, 200. A 403 on the write comes from the collection
   rule. A refused build never reaches `running`. Use
   `revoke-player` with the same arguments while the game is open. Subsequent
   requests and launches must fail. Disconnect Wi-Fi and verify failure.
   Local data and the Testers and Store environments remain separate.

Core checks project, version, signature envelope and USB capability before
upload. Mono verifies the signature and the SHA-512 of the received package,
then requests a Development lease using the active console profile. Core
accepts only the matching project, version, digest and slot response.
Credentials stay on Mono. A virtual console starts Development the same way with
`target: "qemu"`: it plays as a test player, unless its `account` is `own`. The host
simulator cannot.
A launch failure emits `failed` and leaves Development selected.

## Cloud Storage

Declare `cloud-files` in `requires.features` or `uses.features`. For an
offline run, open SDK `files-demo` in Local, start the host session and press
A. Core gives each player a private `diagnostics` collection. The first run
reads a missing file (404), writes it (204) and reads the bytes back (200).
Press B during a transfer to cancel. A write already committed can survive
cancellation. Repeat as Player 2. Filter the inspector by `service: "storage"`.
It records raw byte counts and status without file names or content.

Other projects use `studio/storage.json` with the same collection layout
as [the bundled example](arclet_studio/files-demo.json). Database and Files
have separate rules, revisions and data. Local accepts private or shared
collections, access expressions and `validate.file.maxBytes`. MIME restrictions
and file seeds are rejected. Only Network performs content inspection.
The streaming SDK accepts 1 byte to 8 MiB per file. Set a smaller
`validate.file.maxBytes` in the collection policy when needed. Local enforces
the Network volume: 2 GiB per game and 128 MiB of private files per player, 256
bytes added for each file. Database has 2 GiB and 64 MiB. Cloud Database keeps its separate 4096-byte document limit.

Use `arc::Files::beginPut` with the total length, then `write` with reusable
buffers until all bytes have been supplied. Poll for completion. On download
use `get`, poll, then call `read` repeatedly. Studio transfers the bytes through
a file-backed mapping and stores blocks in SQLite. On console, transfers
above 4096 bytes require a streaming firmware build and enough temporary
space on SD or internal storage. Earlier builds support small files only.
See the [SDK API](https://github.com/ostapyrih/Arclet-SDK/blob/main/sdk/docs/en/api.md#cloud-files-streams).

`storage.request` is a Local-only diagnostic for an idle project. Use
`action` (`get`, `put`, `delete`), `collection` and `key`. Include `schema`
and `revision` for writes and deletes. Revision 0 creates a file. Use
the returned revision for updates and deletes. Only `put` takes `data`
(base64). The response contains `code`, `schema`, `revision` and `data`.
`data.reset` clears both local services.

```json
{"jsonrpc":"2.0","id":30,"method":"storage.request","params":{"action":"put","collection":"diagnostics","key":"check","schema":1,"revision":0,"data":"AP8="}}
{"jsonrpc":"2.0","id":31,"method":"storage.request","params":{"action":"get","collection":"diagnostics","key":"check"}}
```

For Development, use the [USB flow](#development-cloud-database) with
`files-demo`, a linked project owner and firmware advertising `files-v1`.
Enable Files and allow the project to read and write a private `diagnostics`
collection in Development. Network applies its built-in content policy or a configured filter.
Select `service: "storage"` in `session.start`. A project with both services
must select either `database` or `storage` for each USB launch. A Database
player grant gives no access to Files.

Run `python tests/storage_smoke.py /path/to/files-demo` with Core installed
to check the original demo and an isolated copy with an 8 MiB binary
round trip, cancellation, oversize rejection, deletion and a final 404.

## Local Achievements

Open the SDK `achievements` project in Local. Each `game.json` achievement
has a stable ID, an optional positive goal (default 1) and a title. The host
reports absolute progress through the SDK. Core keeps each player's highest
progress in project-local SQLite and returns 1 for the first unlock only.
The Local replica simulates reconnection without account credentials. Network
Development currently supports achievement drafts only. Core rejects these
diagnostic methods in Development.

| Method | Result |
| --- | --- |
| `achievements.list` | Read the current player's declared items in manifest order, with `id`, `goal`, `progress`, `unlocked`, `synced` and `pending`. |
| `achievements.connection` | Set boolean `online` for this Local player, including during play. Reconnecting applies outstanding changes. |
| `achievements.sync` | Retry pending progress. `applied` counts changed items. An offline retry returns code -96. |

Set `online` to false before starting the game. Press A five times, stop and
restart. The game reports both unlocks again. The inspector filter
`service: "achievements"` shows progress, unlocks and repeat submissions
by zero-based declaration index. Repeated reports set `duplicate` and leave
the highest progress intact. Titles and IDs stay out of the inspector.
Reconnect and check that `applied` is 2. A following sync returns 0. Switch
players to verify isolation. `data.reset` clears the Local replica, progress
and offline state. To replay automatically, run
`python tests/achievements_smoke.py /path/to/sdk/examples/achievements`.

## Local Cloud Database

Declare `cloud-database` in `requires.features` or `uses.features` of
`game.json`. Open the project in Local. Core prepares two player aliases and
a temporary SQLite file per project path and game ID. Data survives stopping
a game and switching projects in this Core process. Closing Core discards it.
The Local host worker exposes `arc::Database` through a private mailbox.
No account, network access or changes to the game are required.

The stock `database-demo` receives [sample data](arclet_studio/database-demo.json)
unless it provides its own configuration. Subscribe to the inspector, start a host session and press A. The game
creates a private document, reads it, updates it, repeats a write with the
old revision, reads the last version, deletes it and gets 404. Stop the
session, select player 2 and press B. The shared record can be read, its
update returns 403 and the record stays the same. Each SDK operation
produces one summary across all chunks.

### Project configuration

Create `studio/database.json` in the project. Without explicit configuration
other projects have no collections and receive 403. The worker imports
version 1 Database rules on session start. Use inline rules or a path to
the JSON output of `arclet rules export` under the same studio directory.

```json
{
  "collections": {
    "inventory": {
      "scope": "private",
      "schema": 1,
      "rules": {
        "version": 1,
        "read": "isOwner",
        "create": "isOwner",
        "update": "isOwner",
        "validate": {"fields":{"coins":{"type":"integer","required":true,"min":0}}}
      },
      "seed": [{"player":1,"key":"wallet","document":{"coins":5}}]
    },
    "news": {"scope":"shared","rules":"news.rules.json"}
  }
}
```

Private rows are partitioned by player. Shared seeds omit `player`.
Local players have `signedIn` and have `isOwner` only for private rows. Rules
guard players only; the game's own [server code](#local-runtime) bypasses them here as on Arclet Network. Omitted actions deny access. Rules support `and`, `or`, `not`
and field constraints. Seeds are trusted initial data, validated against
the collection fields. Changing seeds takes effect on `data.reset`, which
also clears this project's temporary saves and inspector history. Reset
and direct requests require an idle Local workspace.

### Direct requests

For repeatable tests, send `database.request` to the same Core session.
`document` is JSON text. A direct reply contains `code`, `schema`, `revision`
and the requested `document` text. Only the direct caller receives content.
Inspector rows and exports omit collection names, keys and bodies.

```jsonl
{"jsonrpc":"2.0","id":20,"method":"database.request","params":{"action":"get","collection":"inventory","key":"wallet"}}
{"jsonrpc":"2.0","id":21,"method":"database.request","params":{"action":"put","collection":"inventory","key":"wallet","schema":1,"revision":0,"document":"{\"coins\":6}"}}
{"jsonrpc":"2.0","id":22,"method":"inspector.list","params":{"service":"database","player":"Player 1"}}
```

The seeded wallet already exists, so revision zero returns 409. Use the
exact revision from the read to update or delete. A missing delete rule
returns 403. A document must be an object with unique keys, at most 4096
UTF-8 bytes before and after normalization. The SDK rejects oversized input
with -98. Request cancellation can discard a reply after a committed write.

The [same cases](tests/parity/cases.json) run in Python and against the
pinned Network HTTP handler with disposable PostgreSQL in CI. A synthetic
launch supplies test identity. No credentials or live deployment are involved.

## Host media v2

Map the private file in the `running` event read-only. It lasts for this session.
Use native byte order from `core.info`. Two 32-bit words contain the published
sequence and input mask. Two slots follow. Each occupies
`8 + width * height * 2 + 16384` bytes.

1. Acquire-load sequence S. Zero means no frame yet. Select slot `S & 1`.
2. Read a uint32 timestamp in ms, uint32 count of sound frames, tightly packed
   RGB565 pixels in row order, then up to 4096 frames of sound at 22050 Hz: signed 16-bit
   left and right in turn. A console with one speaker has the same sound on both sides.
3. Copy the data before rechecking S with a read barrier. Retry if S changed.
   Consume each sequence once. A slow reader can miss frames and audio blocks.

The producer never waits for a renderer. A virtual console publishes
its real screen and sound the same way, and `running` names its `device`. A console on
USB has controls and numeric telemetry only: its picture is on its own screen.

## Reproduce

From the repository with matching installed packages and the SDK pinned locally,
run `python tests/rpc_smoke.py ../Arclet-SDK/sdk/examples/beacon-step`.
Append `--native` with an Xtensa toolchain, Espressif QEMU and a local H1
developer image to exercise build, native launch and HOME.

## Local matchmaking

Run `python tests/matchmaking_smoke.py` with Core on PATH and SDK 0.2.11 installed.
The [queue demo](https://github.com/ostapyrih/Arclet-SDK/tree/main/sdk/examples/queue-demo) uses `arc::Matchmaking`, `arc::match` and
`arc::Sessions::leave`. Core builds once and runs two game processes with
separate screens, inputs and temporary saves. Each pair gets a private UDP
relay on loopback. No Network account or remote queue is involved.

Open the demo in Local and start a paired host operation.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"project.open","params":{"path":"/path/to/installed-sdk/sdk/examples/queue-demo"}}
{"jsonrpc":"2.0","id":2,"method":"session.start","params":{"players":[1,2]}}
```

Wait for `running`. Its `clients` array has one `{player, media}` entry per
player. Map each file using [Host media v1](#host-media-v1). Use the returned
operation number and specify the player on every input, including releases.

```jsonl
{"jsonrpc":"2.0","id":3,"method":"session.input","params":{"operation":1,"player":1,"buttons":16}}
{"jsonrpc":"2.0","id":4,"method":"session.input","params":{"operation":1,"player":1,"buttons":0}}
{"jsonrpc":"2.0","id":5,"method":"inspector.list","params":{"service":"matchmaking","player":"Player 1"}}
```

Hold each button for several frames. Press A (16) to join and B (32) to
cancel while waiting. Rejoin, then press A on player 2. Look for `matched`,
a single `create`, both `connect` events and the first `relay` in each
direction. B leaves once the demo confirms a round trip. The peer sees
`disconnect`. A late cancellation after assignment returns `assigned`.
Refresh the ticket to obtain admission. Queue tickets, room codes, UDP keys
and packets stay outside inspector records.

The pair requires two distinct Local players and a project with
`sessions.relay` enabled and `sessions.max_players` of at least two.
Queue assignment works with `player_create` disabled. The Local transport
handles queue join, poll, cancel and session leave. It does not run WASM or
implement manual room creation. Stopping the operation or exiting either
process closes both clients and discards the queue.

## Local Runtime

Run `python tests/runtime_smoke.py` from the Studio checkout with Core,
SDK 0.2.11, a wasm32-capable `clang++`, `wasm-ld` and Node.js on PATH.
The [demo](https://github.com/ostapyrih/Arclet-SDK/tree/main/sdk/examples/runtime-demo) runs automatically. The C++ client verifies
both servers' replies and exits with code zero on success.

For your own project, set `server` to a C++ source inside `server/` and
declare a WASM Sessions policy in `game.json`. Check `core.info.localRuntime`
for protocol support. Select the Local player before launch.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"project.open","params":{"path":"/path/to/installed-sdk/sdk/examples/runtime-demo"}}
{"jsonrpc":"2.0","id":2,"method":"session.start","params":{"service":"runtime"}}
{"jsonrpc":"2.0","id":3,"method":"inspector.list","params":{"service":"runtime","player":"Player 1"}}
```

Wait for the operation to finish before reading the complete history or
subscribe to the inspector before launch. The worker compiles the project's
server against the pinned SDK. Node runs the import-free WASM in a separate
process. Each template and key pair gets its own memory. One or two Local players
can run up to eight instances per operation. The host uses the declared
seat capacity, starts instances on demand and ticks them every 100 ms.
The host terminates the WASM process if a call exceeds one second.
Local does not read remote templates, deploy code or access any Network lane.

The inspector groups numeric instance IDs by operation. In the demo:

1. `prepare` starts A. `join` requests admission and `connect` confirms UDP.
2. `arc::Services::rpc` calls the compiled `ARC_SERVER_CALL` handler in a fresh VM.
   A retry with the same nonce and input within an hour returns the saved reply with
   `replay: true`.
3. The source hook denies one transfer (403). The client verifies that A
   still serves packets. A second transfer starts B. Once its UDP welcome
   arrives, `transfer` links `fromInstance` to the destination `instance`.
4. The inspector records the first tick and packet per instance. The game
   verifies B's reply. Closing the operation stops all remaining instances.

Server code that includes `<arclet/cloud_server.h>` reads and writes Local Database and
Files with full rights, in calls and in instances, as on Arclet Network. The writes of a
call are saved together, or not at all without a reply. An instance is asked for its
requests after every event, and ending the run gives it `ARC_FINISH` and up to three
seconds to save. `data.reset` clears this data. Local needs no access to be opened first;
Network does, so a call before the first Database or Files request logs a hint.

Use `operation`, `buildVersion`, `player` and `instance` to correlate events.
The inspector omits keys, credentials, RPC names, nonces and payloads.
RPC duration includes the Local worker round trip. Lifecycle entries mark
events on the timeline and do not measure WASM CPU time.

## Game performance

`performance.read` returns `samples`, one for each second, oldest first, with their `summary`
(`min`, `mean`, `max`). `source` is the target that measured them: `host`, `qemu` or `usb`.
Times are in microseconds, memory in bytes.

| Value | Meaning |
| --- | --- |
| `fps`, `frameUs` | Frames shown and the mean time between them |
| `busy`, `workUs`, `longestUs` | Share of the second in percent the game did not wait for its next frame, that time per frame, and its longest stretch without a wait |
| `heapUsed`, `heapPeak`, `heapLimit` | Memory of the game itself |
| `drawUs` | Sending the last frame to the display, console only |
| `ramFree`, `ramBlock`, `stackFree` | Free internal memory, its largest block and the least free stack the game has had, console only |
| `cores` | Load of each core in percent, developer firmware only |

A value nobody measured is absent, never zero. `missing` names the reason: `simulator` (only a
console measures it), `system` (this Arclet OS does not report it), `developer` (needs the
developer firmware) or `frames` (nothing was drawn). Times of the simulator are those of this
computer; an emulated console does not keep the speed of a real one either.

## Runtime profiler

Open [profile-demo](https://github.com/ostapyrih/Arclet-SDK/tree/main/sdk/examples/profile-demo) in Local with the tools listed under
[Local Runtime](#local-runtime). The same methods work over the CLI and the
Core stdio server. The GUI can render the returned series without reading
a process, database or API directly.

```jsonl
{"jsonrpc":"2.0","id":1,"method":"project.open","params":{"path":"/path/to/installed-sdk/sdk/examples/profile-demo"}}
{"jsonrpc":"2.0","id":2,"method":"profile.start"}
{"jsonrpc":"2.0","id":3,"method":"session.start","params":{"service":"runtime","players":[1,2]}}
{"jsonrpc":"2.0","id":4,"method":"profile.read","params":{"run":1}}
{"jsonrpc":"2.0","id":5,"method":"profile.read","params":{"run":1,"instance":1,"rpc":"step","startMs":0,"endMs":1000}}
{"jsonrpc":"2.0","id":6,"method":"profile.export","params":{"run":1}}
```

Wait for `finished` for the complete capture. Both clients use the same
worker with independent UDP seats. In the demo, Player 1 performs one
expensive call on A and transfers to B after eight requests. Player 2
stays on A. The inspector and RPC sample share a `requestId`. Run
`python tests/profile_smoke.py` for automatic verification. To measure
overhead on Linux, run `python tests/profile_benchmark.py`. This compares
six runs of the worker with identical game inputs. It measures the worker,
Node and both simulators from readiness to the final pump, including
serialization, excluding compilation and UI. Peak RSS sums process RSS,
so shared pages can count more than once. Traffic counts UDP payloads
including Arclet headers. Heartbeats can vary with scheduling.

- `profile.list` returns the captures Core still holds, oldest first: `run`, `environment`,
  `operation`, `buildVersion`, `paused`, `stopped`, `calls` and `durationMs`.
- `profile.pause` suspends recording while gameplay continues. `profile.resume`
  continues the same run. `profile.stop` finalizes the recording. A Local
  operation also finalizes on exit. Start the next capture before launching
  the next operation. The demo uses fresh RPC nonces for each run to avoid replaying cached receipts.
- `profile.read` selects a run, defaulting to the latest. Optional filters
  select an instance, RPC name and the half-open interval [startMs, endMs).
  `series` contains one-second buckets by instance and generation.
  Each bucket summarizes calls, errors, byte counts, connected players,
  memory, maximum tick time and ticks exceeding 5000 µs. `samples` contains
  exact event times. `methods` uses nearest-rank percentiles. Missing values
  are null. A cached reply has no WASM execution time.
- `clientUs` measures submission through the game's response poll,
  `queueUs` measures Local dispatch wait and `serverUs` measures WASM
  execution. Scheduling, IPC, SQLite, admission and VM setup can account
  for the remaining time. CPU scope is the Node process during Local WASM
  calls or the Development WASM thread. Linear memory is in bytes.
- `profile.compare` takes `before` and `after` run numbers plus the same
  filters. Deltas are after minus before. `profile.export` replaces instance
  IDs and method names with aliases and removes player and request IDs.
  The last four captures each retain 4096 samples. Check `lost` before
  interpreting percentiles. Project and environment switches clear history.

### Development captures

Sign in with Arclet CLI as the project owner. Open the corresponding
project and select `Development` with `environment.set`. After `release.status`
found this version on the server, `profile.start` needs no parameters. For another
server call it with `network` set to the canonical HTTPS origin and
`buildSHA512` set to the uploaded build digest. Core uses the exact version
from the project and the CLI credential for that origin. No token belongs
in JSON-RPC. Use `profile.read` during live play and `profile.stop` within
five minutes. Unavailable or unauthorized lanes return an error.

`profile.probe` accepts a method name in `rpc`. This runs an isolated
zero-input call on that build, with no persistent state or live player.
The returned inspector request ID identifies the call. Instance 0 denotes
a probe. Its client time covers the Core request and its queue time is
unavailable. The live instance stream measures server events and packet
queue waits. See [Network profiling](https://github.com/ostapyrih/Arclet-Network/blob/main/docs/runtime-instances.md#studio-development-profiler).

## Scene authoring v1

Check for `scene.initialize` in `core.info.methods`. [Orbit](examples/orbit)
is a small game made of scenes. Run `python tests/scene_smoke.py`
with CLI 0.2.15, this Core and SDK 0.2.11 installed. A game is
made of scenes when it has `studio.json`, else of its own code with `game_main`. Both
at once are an error, and `scene.initialize` refuses a game with its own `game_main`.

| File | Required fields |
| --- | --- |
| `studio.json` | `schema` (integer 1), `start` (scene ID), `runtime` (object), `assets` (stable asset IDs mapped to unique SDK sprite or image names in `assets.json`) |
| `scenes/**/*.scene.json`, `prefabs/**/*.prefab.json` | `schema` (integer 1), `id`, `name` (string), `objects` (array) |
| Object | `id`, `name` (string), `components` (array). Optional `parent` points inside the same document. Optional `prefab` points to a prefab ID. |
| Component | `id`, `type` plus exactly the fields for that type |

- `scene.components` returns every component type with its fields, the allowed
  values and the value of a new one. See [Scene games](https://github.com/ostapyrih/Arclet-SDK/blob/main/sdk/docs/en/scenes.md)
  for what each does in the game.
- `Position2D` has integer `x` and `y`. `Sprite` has an `asset` ID.
- `Event` has `when` and a list `do` of actions; `scene.components` returns the `actions` with
  their fields, `who` they may be done to, and which of them are for the `whole` game.
- A component may be off with `"enabled": false`. An object may have several `Script` and `Event`.
- A script field of the kind `spot` holds the ID of an object in any scene: `world.go()` arrives there.
- `editor.open` and `editor.apply` return `problems`: what a build would refuse in the scenes, each
  with `file`, `object`, `component` and `reason`. Such a draft can still be saved.
- IDs match `[A-Za-z_][A-Za-z0-9_-]*` and are unique across the project.
  Keep them when moving files or renaming labels. Update the SDK manifest
  when moving an asset file. Keep its ID and update its binding if renaming
  the SDK symbol. Parent and prefab graphs must be acyclic.
- Studio works with SDK 0.2.11 or newer. Unknown fields and
  duplicate JSON keys in scene documents are rejected. Keep UI preferences
  and caches outside the graph. The SDK owns game.json and assets.json.

After `project.open`, call `project.validate` for the item index. Call
`scene.references` with `id` before removal to get the definition and incoming
graph paths. It cannot find C++ references. For an existing native project, `scene.initialize`
previews files and directories without writing. Review and repeat with
`confirm` set to the returned digest. New files are created exclusively.
Reopen the preview after changing the manifest. This operation never
modifies existing C++ or SDK files.

## Local scene editor

Use `project.open` first. All operations below are shared Core methods. See
[the CLI acceptance test](tests/editor_smoke.py) for a complete example.

| Method | Parameters and result |
| --- | --- |
| `editor.open` | Returns `files` keyed by relative path, dirty file names, undo/redo counts and a recovery flag. |
| `editor.apply` | Pass a nonempty `changes` array. The entire group is validated before commit. Check `applied` before using the ordered `ids`. Validation failures can return a `diagnostic` with file, field, reason and the enclosing scene and object IDs when available. |
| `editor.undo`, `editor.redo` | Move a group through the in-memory history (up to 50). A new edit clears redo. `file.move`, `file.remove`, `file.restore` and `file.duplicate` are steps of the same history, also in a game without scenes; undoing one saves the draft first and adds `file` to the state: `action`, `path` and, for a move, `from`. |
| `scene.space` | Let the game have objects in 3D: adds `3d` to the `requires.features` of `game.json`, leaves only the color display and asks for the memory. Returns the new `features`. A build refuses 3D objects without it. |
| `editor.references` | Like `scene.references`, using draft contents. |
| `scene.layout` | Pass a scene or prefab `id`. Returns its `objects` in drawing order with `name`, parent `depth`, absolute `x` and `y`, `visible` (also false under a hidden parent), `prefab`, `scripts`, the `anchor` of a Screen, the `layer` with its draw order and parallax, and what it draws, also from prefabs: `sprites`, `tiles`, `texts` in both languages, `shapes`, `boxes` and `marks` such as a camera. An object in 3D has its `place` in the world: `[x, y, z, yaw, pitch, roll]`, else null; its `models` (`asset`, `place`, `scale` in percent, `shadow`) and `blocks` (the Box3D). `cameras` lists every camera: `id`, `space` for one in 3D (with its `horizon`) and `first` for the one the scene begins with. `light` is that of the scene, or null. Uses the draft when there is one. |
| `asset.inspect` | Pass the `path` of a game file. Returns `assets` made from it, each with its `entry` of `assets.json`, scene `id` and `result` or `error`; the `types` it can be; the `size` of a PNG; the names of all `sprites` and `textures`; and `original`: the imported file's `source` and whether it is `missing` or `changed`, or the game's copy was `edited`. |
| `asset.propose` | Usual settings for a file `path`, or null when it is not an asset or a map needs a choice of tiles. |
| `asset.preview` | Convert an `entry` that is not saved. Pass the current `name` when it replaces an asset. Returns the same `result` as `asset.inspect`. |
| `asset.listen` | Play the sound or song `name` with the console's mixer and return the path of a WAV file: 22050 Hz, stereo, up to 30 seconds. Optional: an `entry` that is not saved, `volume` 0 to 15, `pan` -100 to 100. The first call compiles, which takes a few seconds. |
| `asset.apply` | Save an `entry` to `assets.json`: new, or in place of `name`. A new sprite or image also gets an ID for scenes. Refused while scene changes are unsaved. |
| `asset.remove` | Remove the asset `name`. Its file stays. Refused while a scene, map or song uses it. |
| `asset.reimport` | Copy the changed original over the file at `path`. A file that does not convert is refused and the old one stays. |
| `editor.preview` | Pass the asset `id`. Returns converted sprite variants, dimensions, bit depth, frame count, transparency index, base64 packed SDK pixels and a custom RGB565 palette or null for the SDK default. For a model: `model` and its `textures`, as in `asset.inspect`. |
| `editor.run` | Pass `scene`, optional `display`, `language` and `frames` as for host sessions. Wait for running and use the standard media, session.input and session.stop methods. |
| `editor.save`, `editor.compare` | Save writes only dirty authoring files. External JSON changes block saving and return unified diffs. Compare requests the diffs without writing. |
| `editor.recover`, `editor.reload` | Recover autosaved files before editing, or reload the project with `discard: true` to explicitly discard a draft. Preserve any edits you want to reapply before discarding. |

An asset `result` has `bytes` (its own data in the package), the SDK's `warnings` and `palette`
(RGB565, null for the default one). By type it adds: `variants.color` and for an image `variants.mono`
(`width`, `height`, `bpp`, `transparent`, `frames`, base64 `data`); `columns`, `rows` and base64 `cells` of
a map (255 is empty) with its tiles in `variants.color`; `width`, `height`, `codes`, `advances` and base64
`bits` of a font; `rate`, `seconds` and up to about 400 `peaks` (0 to 128) of a sound; `channels`, `rows`,
`seconds` and `loop` of a song; `strings` with `key`, `en` and `uk` (null where English is used).

Each edit has an `op` and `id`. Use `create` with a new scene ID and `name`,
`start` with a scene ID, `add` with a document or object ID and a complete
child in `value`, `remove` with an object or component ID, and `set` with
`field` and `value`. IDs and type tags are immutable. Removing an object also
removes its children. `duplicate` copies an object with its children and puts
the copy after them. `copy` takes the destination `scene` and detaches the copy
from its parent; a link to an object that is not copied becomes null. With `ids`,
more objects of the same scene, they are copied together and the result is a list
of IDs. Both allocate fresh IDs, retain asset and prefab links, and
make links among the copies follow them. `move` puts an object with its
children under `parent` (none without it), `before` or `after` another object
in drawing order, or last under that parent. The object keeps its place on the
screen: its own position is recalculated. `value` sets a number of the whole
game by its name: `value` is `{start, save}`, or null to remove a number that
nothing uses; `renamed` also changes every place that uses it. An object can have
`visible`; a hidden one still runs its script. Use `import` with a new binding ID and an
SDK sprite or image entry in `asset`. Place PNG sources inside the project
first. Conversions use the pinned SDK and cache results by source, settings,
palette and converter content. Source files are never moved by undo.

A `Script` component has an ID and a `source` pointing to an existing
`scripts/*.cpp` file. The temporary host preview shows the selected scene
ID, transforms, sprites, prefab instances and button transitions. It uses
isolated saves and leaves the author's game entry point untouched. Without
`studio.json.runtime` the preview is visual only. With it, the SDK generates
the entry point for the simulator and native builds. Use a trusted project.
The editor stages the draft in a temporary project and selects the requested
start scene there. The SDK compiles the project's C++ sources, including
`scripts/*.cpp`. Do not define another game_main in this mode.

These operations edit levels and prefabs:

| `op` | Fields |
| --- | --- |
| `paint` | `id` of a Tiles component and `cells`: `[column, row, tile]` each, -1 erases. The layer grows as needed. |
| `prefab` | `id` of an object, the new `prefab` ID and `name`. The object with its children becomes a prefab and an instance of it. |
| `override` | `id` of an instance, `component` of its prefab, `field` and `value`: changes this instance only. |
| `reset` | `id` of an instance, optional `component` and `field`: drops its changes. |
| `promote` | The same fields: moves the changes into the prefab. |
| `unpack` | `id` of an instance: it becomes an ordinary object with everything its prefab has. |

Each accepted group updates the recovery journal under
`ARCLET_HOME/studio/editor`. Saves replace individual files atomically. If a
process stops mid-save, recover before continuing. Undo history is local to
the current process. The journal and conversion cache stay outside the game.


## Executable scenes

Use [Scene Run](https://github.com/ostapyrih/Arclet-SDK/tree/4fc994e/sdk/examples/scene-run).
The project opts in with `studio.json.runtime`. Each entry in `runtime.scripts`
maps a source path to a C++ type and a map of field names to `int`, `bool`,
`object`, `sprite`, `sound`, `music` or `scene`. A Script component's `values` must match that declaration.
`project.validate` returns the declarations under `scenes.scripts` for the
Inspector. Use these changes in `editor.apply` to register a new type in a
runtime-enabled project or change a value in Scene Run, respectively.

```jsonl
{"op":"register","id":"Coin","source":"scripts/coin.cpp","fields":{"points":"int"}}
{"op":"field","id":"control","field":"speed","value":2}
```

`fields` with the same `id`, `source` and a new `fields` map changes a registered
script. Objects keep the values that still fit; others start empty.

Object references must stay inside the same scene or prefab. Use
`editor.references` to locate incoming field links. For the installed SDK
and Core pair, run `python tests/scene_game_smoke.py` from the checkout.
Add `--qemu h1` for a developer emulator configured with ARCLET_QEMU and
ARCLET_STUDIO_FIRMWARE. The test replays A, A, B, A, B and checks the
score, fresh level, memory counter recovery and HOME exit.

`script.hints` returns the names a script can use: `sdk` rows from the headers of the
pinned SDK with their comments, `game` words and the `fields` of each script.

## Play Mode

A running simulator session of a game with scenes can be paused, inspected and changed.
The scene draft does not change until `play.keep`. Pass `player` in a paired session.

| Method | Parameters and result |
| --- | --- |
| `play.control` | `operation` and `action`: `pause`, `step` (one frame) or `resume`. Pauses both players together. Works for games without scenes too. |
| `play.state` | `operation`. Returns `paused`, the `scene` ID and the `numbers` of the game and its `objects` with slot, place, state, clip and script values. |
| `play.change` | `operation`, `slot`, `field` (`x`, `y`, in 3D also `z`, `yaw`, `pitch` and `roll`, `state`, `visible` or a script value) and `value`. With `slot` -1, `field` names a number of the game; such a change is not listed in `play.changes`. Works from the next frame. |
| `play.changes` | What was changed since the start. Stays after the session until the next one. |
| `play.keep` | Puts the changes, or only the places in `changes`, into the draft as one undo group. Copies made by the game and `state` cannot be kept. |

The event `play` reports each `action`, also when an agent made it.

## Git

Core runs the `git` program of the computer in the project folder. Git signs in with its credential
helper or SSH, and a question in a terminal is refused. For `github.read` and `git.publish` Core asks git, or GitHub CLI,
for the token of github.com, sends it only to api.github.com and forgets it. It is in no file, log, event or answer. A game may be a folder of a larger repository; then only its files are shown
and changed. History is never rewritten and nothing is pushed by force.

| Method | Meaning |
| --- | --- |
| `git.state` | `installed`, `repository`, `branch`, `upstream`, `ahead`, `behind`, `remote`, `identity`, `busy` (an unfinished merge or other operation), `files` with `path`, `status` (`changed`, `added`, `deleted`, `renamed`, `conflict`) and `old`; `outside` counts changes beyond the game |
| `git.log`, `git.show` | Commits, 50 at a time after `skip`, of one `path` if given; the files and message of a `commit` |
| `git.compare` | One `path` since the last commit or in `commit`: `rows` of text, `images` before and after, and for JSON `changes` by object and field |
| `git.branches`, `git.switch`, `git.merge`, `git.abort` | Local and remote names; go to `name` (`create` makes it); join `name`; give the merge up |
| `git.conflict`, `git.resolve` | `parts` both sides changed, each with `where`, `mine`, `theirs`; `picks` answers them in order with `mine`, `theirs` or, when `both` is true, `both` |
| `git.init`, `git.identity`, `git.remote` | Start a repository with `.gitignore`, `.gitattributes` and the first commit; the author's `name` and `email`, kept in git's own settings for all projects; its server `url` |
| `git.commit`, `git.discard`, `git.restore` | Commit only `paths` with `message` (a merge takes every file); return `paths` to the last commit; return one `path` to a `commit` |
| `github.read` | Returns at once and answers with a `github` event: `login`, `owners` (the person and their organizations), `identity` for commits with the no-reply address, and `repositories` they can push to (`name`, `url`, `private`, `description`, `pushed`), or `reason` and `code`. `signIn` lets the helper open the browser. Not for agents |
| `git.publish` | An operation. Creates the repository `name` on GitHub for `owner`, `private` by default, with `description`, starts the history when there is none, then pushes. Codes: `github` (sign in), `github_rights`, `github_exists`, `linked` |
| `git.link` | An operation. Ties the project to the repository at `url`. An empty one gets the commits (`pushed`). One with another history is refused with the code `unrelated`, unless `join` is true: then both are merged and `conflicts` counts the files to resolve. After a failure the old server stays |
| `git.fetch`, `git.pull`, `git.push`, `git.clone` | Operations with events. A failure has a `code`: `missing` (no access), `behind`, `offline`, `overwrite`, `host`, `identity`, `upstream` |

Methods that change files refuse unsaved scenes and a running build. Scenes, prefabs, `studio.json` and `assets.json` are never joined by
lines, which can silently give one object the values of another. Core joins them by IDs: different objects, components
and fields, and cells of a tile layer, come together; only the same field changed on both sides is a conflict.

## Agents (MCP)

`arclet-studio mcp [folder]` (also `arclet mcp`) is a Model Context Protocol server
on stdio for one game. Its tools only call the methods above. `arclet_studio/agent.py`
lists every method as allowed, confirmed by a person, or private with the reason.
A new method must be added there and, unless private, to a tool in `arclet_studio/mcp.py`.
`tests/test_mcp.py` fails otherwise.

An editor window calls `agent.listen` after `project.open`. Core then opens a port on
127.0.0.1 and writes its number and a random key to `ARCLET_HOME/studio/agents`, in a file
only this user can read. The MCP server of the same game joins that Core and shares
its draft, undo history and running game. Without a window it starts a Core of its own.
`agent.listen` with `enabled` false disconnects the agents and keeps them out.

The window receives these events:

| Event | Meaning |
| --- | --- |
| `agent` | `enabled` and the names of the connected `agents` |
| `changed` | An agent called `method`, which changes the project, players or SDKs. Read the state again. |
| `confirm` | `agent` wants to call `method` with `params`. Answer with `agent.answer`, the `question` number and a boolean `allow`. With `expired` the question is over: nobody answered for 120 seconds. |

Removing an asset or an SDK, resetting data, discarding the draft, importing a file from
outside the project and starting a USB console need that answer. Without a window
they are refused. Signing in, Development and server drafts are never open to agents.

`agent.connect` returns the `command` and `config` an MCP client needs. With `python`, an
interpreter that stays in place, it writes a launcher that finds the Core in use after updates.
