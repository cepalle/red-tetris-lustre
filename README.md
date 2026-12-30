# Red Tetris Lustre — Gleam & Lustre Edition

[`cepalle/red-tetris-rust-wasm`](https://github.com/cepalle/red-tetris-rust-wasm) (and [`red-tetris-elm-haskell`](https://github.com/cepalle/red-tetris-elm-haskell)) rewritten end-to-end in **Gleam** and **Lustre v5** — BEAM/OTP actors on the server, a type-safe Lustre virtual DOM client in the browser, and a shared wire protocol compiled to both Erlang and JavaScript.

## What's New in Red Tetris Lustre

- **Shared Gleam protocol (`shared/`)**: single source of truth for all wire types, name validation, and JSON encoders/decoders, tested on both `--target erlang` and `--target javascript`.
- **BEAM/OTP + Mist server (`server/`)**: pure game engine and room state machine wrapped in lightweight OTP actors (`hub`, `room_actor`, per-client coalescing `outbox`) with a self-scheduled, drift-free 50 ms monotonic clock and Mist HTTP/WebSocket serving.
- **Lustre v5 client (`client/`)**: Elm-style MVU architecture with `element.memo` board rows, keyed lists, SVG fireworks, DAS/ARR/SDF keyboard handling, lookahead Web Audio Korobeiniki synthesizer, `localStorage` preferences, and invite hashes (`/#room[player]`).
- **100% V2/V3/V4 parity**: replays all four recorded golden fixtures (`basics.json`, `games.json`, `situations.json`, `bots.json`) — same Mulberry32 PRNG, 7-bag sequence, SRS + 180° kicks, T-spins, scoring, garbage rules, and bot decisions.
- **Wire compatible**: preserves the exact JSON WebSocket protocol from V3/V4.

## Docker

```bash
docker build -t red-tetris-lustre .
docker run --rm -p 4433:4433 red-tetris-lustre   # http://localhost:4433
```

| Variable | Default | Description |
| --- | --- | --- |
| `PORT` | `4433` | Port to listen on |
| `CLIENT_DIR` | `client/dist` | Directory containing the built Lustre client |

## Tests & Builds

```bash
# Shared protocol on both targets
cd shared
gleam build --target erlang --warnings-as-errors
gleam build --target javascript --warnings-as-errors
gleam test --target erlang
gleam test --target javascript

# Server (engine, V2/V3/V4 golden parity, room, OTP actors & Mist)
cd ../server
gleam build --warnings-as-errors
gleam test

# Client (unit tests & minified Lustre bundle)
cd ../client
gleam build --warnings-as-errors
gleam test
gleam run -m lustre/dev build --minify --outdir=dist
cp static/index.html static/style.css dist/
```

## Default Controls

| Key | Action |
| --- | --- |
| `ArrowLeft` / `ArrowRight` | Move left / right |
| `ArrowDown` | Soft drop |
| `Space` | Hard drop |
| `ArrowUp` / `X` | Rotate clockwise |
| `Z` | Rotate counterclockwise |
| `A` | Rotate 180° |
| `C` / `S` / `Shift` | Hold |

## Architecture

```
shared/src/red_tetris/
  protocol.gleam         Wire types, parse_name, JSON encoders/decoders (Erlang + JS)

server/src/
  red_tetris_server.gleam Entrypoint (PORT, CLIENT_DIR, Mist listener)
  red_tetris/
    rules  piece  rng  board  scoring  engine  bot  room   Pure game & room logic
    outbox  room_actor  hub                                OTP actor concurrency layer
    server                                                 Mist HTTP + WebSocket handler

client/src/
  red_tetris_client.gleam Lustre v5 application & effect runner
  client_ffi.mjs          Thin browser FFI (WebSocket, Web Audio, keyboard capture, rAF, storage)
  red_tetris/
    model  settings  input  sound  effects  board_view     Pure client logic
    view/ (ui, starfield, board, home, arena, settings)    Lustre v5 views
client/static/            index.html, style.css
```
