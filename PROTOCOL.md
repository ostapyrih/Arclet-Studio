# Studio Core protocol 1.0

Launch one `arclet-studio serve --stdio` process per trusted local workspace.
The matching CLI exposes the same server through `arclet serve --stdio`.
The process can run native code, edit projects and use local credentials.
Do not expose stdio to untrusted clients or forward it directly to the web.

## Wire format

Send one UTF-8 JSON-RPC 2.0 object or batch per line. Continuously drain stdout.
Only protocol messages appear on stdout. Server diagnostics belong on stderr.
Omit the ID for notifications. Use distinct integer or string IDs for requests.
Read `core.info` first. Read the installed Core package version from `version` (optional before 0.2.3).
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
| `project.open` | `path` to a game directory. Reads the ID and pin even if the SDK is missing. |
| `sdk.list`, `sdk.select` | List installed versions. Select an exact `version` after validating the proposed manifest, then replace game.json atomically. |
| `project.validate` | Check the pinned SDK, host ABI and SDK manifest rules. A build also checks sources and assets. |
| `project.sync` | Async. Explicit two-way draft sync using the optional Arclet CLI Network adapter and existing login. Optional `network` origin and `prefer` of `local` or `remote` to resolve conflicts. Development requires an explicit origin. Never send credentials in RPC. |
| `project.build` | Async. Build with the SDK and return `package` and `compatibility` on completion. |
| `profiles.list`, `devices.list` | QEMU board profiles and detected serial port candidates. USB requires the pyserial extra. Verify board identity before selecting a port. |
| `session.start` | Async. Default `target` is `host`. Optional `display` is `mono` or `color`, optional `frames` defaults to 0 for unlimited. For `qemu` pass a `profile`, for `usb` a detected `port`. These use the last built project package. Only isolated QEMU strips the signing envelope. |
| `session.input` | `operation` and host `buttons` as a held 16-bit SDK mask, 0 releases all. Native sessions accept a single `key` from U D L R A B Q. Q requests HOME. |
| `session.stop`, `operation.cancel` | `operation` to interrupt and join before replying. Cancellation cannot undo remote writes or an already published local package. |
| `environment.set` | `name` is `Local` or `Development`. Switches stop existing work and clear the log. Development launch is unavailable until verified builds are supported. |
| `player.add`, `player.select`, `data.reset` | Local only, while idle. Select by integer `player`. Reset clears temporary host saves for all test players and the event log. Player 1 exists by default. Opening another project or closing Core discards temporary data. Physical console profiles and saves remain independent. |
| `logs.list` | Up to 256 lifecycle and numeric profiling records for the current environment. No raw game output, serial logs or credential data. |

One operation can run at a time. A session emits `running` when ready and
may emit `profile` with numerical fields in `metrics` from the native profiler.
Each operation ends with `finished` (game `exitCode`, build result or sync
settings), `failed` with `reason`, or `cancelled`. Release mappings on terminal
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
  Sources are server, sdk, transport, cancelled and adapter (older CLI without status).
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

## Host media v1

Map the private file in the `running` event read-only. It lasts for this session.
Use native byte order from `core.info`. Two 32-bit words contain the published
sequence and input mask. Two slots follow. Each occupies
`8 + width * height * 2 + 8192` bytes.

1. Acquire-load sequence S. Zero means no frame yet. Select slot `S & 1`.
2. Read a uint32 timestamp in ms, uint32 sample count, tightly packed RGB565
   pixels in row order, then up to 4096 signed 16-bit mono samples at 22050 Hz.
3. Copy the data before rechecking S with a read barrier. Retry if S changed.
   Consume each sequence once. A slow reader can miss frames and audio blocks.

The producer never waits for a renderer. QEMU and USB currently expose controls
and numeric telemetry through this API. Their panel streams remain separate.

## Reproduce

From the repository with matching installed packages and the SDK pinned locally,
run `python tests/rpc_smoke.py ../Arclet-SDK/sdk/examples/beacon-step`.
Append `--native` with an Xtensa toolchain, Espressif QEMU and a local H1
developer image to exercise build, native launch and HOME.
