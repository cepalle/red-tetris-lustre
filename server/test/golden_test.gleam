//// Exact parity tests against the recorded Red Tetris V2 / V3 / V4 golden fixtures.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import red_tetris/board.{type Board}
import red_tetris/bot
import red_tetris/engine.{type Attack, type Fx, type Game, type Step}
import red_tetris/piece.{type Facing, type Piece, type Turn, Placement}
import red_tetris/protocol.{
  type Action, type Difficulty, type GarbageStyle, type Mode, type Options,
  Battle, Easy, Hard, HardDrop, Hold, Holes, Indestructible, Marathon, Master,
  Medium, MoveLeft, MoveRight, Off, Options, RotateClockwise,
  RotateCounterClockwise, RotateHalf, SoftDrop, Sprint,
}
import red_tetris/rng
import red_tetris/scoring
import simplifile

fn read_fixture(name: String) -> String {
  let path = "test/fixtures/" <> name <> ".json"
  let assert Ok(text) = simplifile.read(path)
  text
}

fn parse_action(raw: String) -> Action {
  case raw {
    "left" -> MoveLeft
    "right" -> MoveRight
    "down" -> SoftDrop
    "drop" -> HardDrop
    "cw" -> RotateClockwise
    "ccw" -> RotateCounterClockwise
    "180" -> RotateHalf
    "hold" -> Hold
    _ -> panic as { "unknown action: " <> raw }
  }
}

fn parse_turn(raw: String) -> Turn {
  case raw {
    "cw" -> piece.Clockwise
    "ccw" -> piece.CounterClockwise
    "180" -> piece.HalfTurn
    _ -> panic as { "unknown turn: " <> raw }
  }
}

fn parse_piece(raw: String) -> Piece {
  let assert Ok(p) = piece.from_letter(raw)
  p
}

fn parse_facing(idx: Int) -> Facing {
  let assert Ok(f) = piece.facing_from_index(idx)
  f
}

fn parse_mode(raw: String) -> Mode {
  case raw {
    "battle" -> Battle
    "marathon" -> Marathon
    "sprint" -> Sprint
    _ -> panic as { "unknown mode: " <> raw }
  }
}

fn parse_garbage(raw: String) -> GarbageStyle {
  case raw {
    "holes" -> Holes
    "indestructible" -> Indestructible
    "off" -> Off
    _ -> panic as { "unknown garbage: " <> raw }
  }
}

fn parse_difficulty(raw: String) -> Difficulty {
  case raw {
    "easy" -> Easy
    "medium" -> Medium
    "hard" -> Hard
    "master" -> Master
    _ -> panic as { "unknown difficulty: " <> raw }
  }
}

fn board_from(text: String) -> Board {
  let rows =
    string.split(text, "/")
    |> list.map(fn(line) {
      let assert Ok(row) = board.row_from_string(line)
      row
    })
  board.from_rows(rows)
}

fn board_to_string(b: Board) -> String {
  b.rows
  |> list.map(board.row_to_string)
  |> string.join("/")
}

type ActiveTuple {
  ActiveTuple(piece: String, facing: Int, x: Int, y: Int)
}

type GameSnapshot {
  GameSnapshot(
    board: String,
    active: Option(ActiveTuple),
    drawn: Int,
    hold: Option(String),
    can_hold: Bool,
    incoming: List(#(Int, Int, Int)),
    score: Int,
    level: Int,
    lines: Int,
    combo: Int,
    b2b: Bool,
    placed: Int,
    sent: Int,
    clocks: #(Int, Int, Int),
    kick: Option(Int),
  )
}

type GamePatch {
  GamePatch(
    board: Option(String),
    active: Option(Option(ActiveTuple)),
    drawn: Option(Int),
    hold: Option(Option(String)),
    can_hold: Option(Bool),
    incoming: Option(List(#(Int, Int, Int))),
    score: Option(Int),
    level: Option(Int),
    lines: Option(Int),
    combo: Option(Int),
    b2b: Option(Bool),
    placed: Option(Int),
    sent: Option(Int),
    clocks: Option(#(Int, Int, Int)),
    kick: Option(Option(Int)),
  )
}

fn active_decoder() -> decode.Decoder(ActiveTuple) {
  use items <- decode.then(decode.list(decode.dynamic))
  case items {
    [p_dyn, f_dyn, x_dyn, y_dyn] -> {
      let assert Ok(p) = decode.run(p_dyn, decode.string)
      let assert Ok(f) = decode.run(f_dyn, decode.int)
      let assert Ok(x) = decode.run(x_dyn, decode.int)
      let assert Ok(y) = decode.run(y_dyn, decode.int)
      decode.success(ActiveTuple(p, f, x, y))
    }
    _ -> decode.failure(ActiveTuple("I", 0, 0, 0), "ActiveTuple")
  }
}

fn triple_int_decoder() -> decode.Decoder(#(Int, Int, Int)) {
  use items <- decode.then(decode.list(decode.int))
  case items {
    [a, b, c] -> decode.success(#(a, b, c))
    _ -> decode.failure(#(0, 0, 0), "TripleInt")
  }
}

fn snapshot_decoder() -> decode.Decoder(GameSnapshot) {
  use b <- decode.field("board", decode.string)
  use active <- decode.field("active", decode.optional(active_decoder()))
  use drawn <- decode.field("drawn", decode.int)
  use hold <- decode.field("hold", decode.optional(decode.string))
  use can_hold <- decode.field("canHold", decode.bool)
  use incoming <- decode.field("incoming", decode.list(triple_int_decoder()))
  use score <- decode.field("score", decode.int)
  use level <- decode.field("level", decode.int)
  use lines <- decode.field("lines", decode.int)
  use combo <- decode.field("combo", decode.int)
  use b2b <- decode.field("b2b", decode.bool)
  use placed <- decode.field("placed", decode.int)
  use sent <- decode.field("sent", decode.int)
  use clocks <- decode.field("clocks", triple_int_decoder())
  use kick <- decode.field("kick", decode.optional(decode.int))
  decode.success(GameSnapshot(
    board: b,
    active: active,
    drawn: drawn,
    hold: hold,
    can_hold: can_hold,
    incoming: incoming,
    score: score,
    level: level,
    lines: lines,
    combo: combo,
    b2b: b2b,
    placed: placed,
    sent: sent,
    clocks: clocks,
    kick: kick,
  ))
}

fn optional_nullable(
  key: String,
  inner: decode.Decoder(a),
) -> decode.Decoder(Option(Option(a))) {
  decode.optional_field(
    key,
    None,
    decode.optional(inner) |> decode.map(Some),
    decode.success,
  )
}

fn patch_decoder() -> decode.Decoder(GamePatch) {
  use b <- decode.optional_field("board", None, decode.optional(decode.string))
  use active <- decode.then(optional_nullable("active", active_decoder()))
  use drawn <- decode.optional_field("drawn", None, decode.optional(decode.int))
  use hold <- decode.then(optional_nullable("hold", decode.string))
  use can_hold <- decode.optional_field(
    "canHold",
    None,
    decode.optional(decode.bool),
  )
  use incoming <- decode.optional_field(
    "incoming",
    None,
    decode.optional(decode.list(triple_int_decoder())),
  )
  use score <- decode.optional_field("score", None, decode.optional(decode.int))
  use level <- decode.optional_field("level", None, decode.optional(decode.int))
  use lines <- decode.optional_field("lines", None, decode.optional(decode.int))
  use combo <- decode.optional_field("combo", None, decode.optional(decode.int))
  use b2b <- decode.optional_field("b2b", None, decode.optional(decode.bool))
  use placed <- decode.optional_field("placed", None, decode.optional(decode.int))
  use sent <- decode.optional_field("sent", None, decode.optional(decode.int))
  use clocks <- decode.optional_field(
    "clocks",
    None,
    decode.optional(triple_int_decoder()),
  )
  use kick <- decode.then(optional_nullable("kick", decode.int))
  decode.success(GamePatch(
    board: b,
    active: active,
    drawn: drawn,
    hold: hold,
    can_hold: can_hold,
    incoming: incoming,
    score: score,
    level: level,
    lines: lines,
    combo: combo,
    b2b: b2b,
    placed: placed,
    sent: sent,
    clocks: clocks,
    kick: kick,
  ))
}

fn apply_patch(s: GameSnapshot, p: GamePatch) -> GameSnapshot {
  GameSnapshot(
    board: option.unwrap(p.board, s.board),
    active: option.unwrap(p.active, s.active),
    drawn: option.unwrap(p.drawn, s.drawn),
    hold: option.unwrap(p.hold, s.hold),
    can_hold: option.unwrap(p.can_hold, s.can_hold),
    incoming: option.unwrap(p.incoming, s.incoming),
    score: option.unwrap(p.score, s.score),
    level: option.unwrap(p.level, s.level),
    lines: option.unwrap(p.lines, s.lines),
    combo: option.unwrap(p.combo, s.combo),
    b2b: option.unwrap(p.b2b, s.b2b),
    placed: option.unwrap(p.placed, s.placed),
    sent: option.unwrap(p.sent, s.sent),
    clocks: option.unwrap(p.clocks, s.clocks),
    kick: option.unwrap(p.kick, s.kick),
  )
}

fn game_from_snapshot(snap: GameSnapshot, dealt: String) -> Game {
  let preset =
    string.to_graphemes(dealt)
    |> list.drop(snap.drawn)
    |> list.map(parse_piece)
  let active =
    option.map(snap.active, fn(a) {
      Placement(
        piece: parse_piece(a.piece),
        facing: parse_facing(a.facing),
        x: a.x,
        y: a.y,
      )
    })
  let incoming =
    list.map(snap.incoming, fn(a) {
      engine.Attack(lines: a.0, hole: a.1, delay: a.2)
    })
  engine.Game(
    board: board_from(snap.board),
    active: active,
    upcoming: rng.stream_from_preset(preset, 0),
    drawn: snap.drawn,
    held: option.map(snap.hold, parse_piece),
    can_hold: snap.can_hold,
    incoming: incoming,
    score: snap.score,
    level: snap.level,
    lines: snap.lines,
    combo: snap.combo,
    back_to_back: snap.b2b,
    placed: snap.placed,
    sent: snap.sent,
    gravity_clock: snap.clocks.0,
    lock_clock: snap.clocks.1,
    lock_resets: snap.clocks.2,
    last_kick: snap.kick,
  )
}

fn snapshot_of_game(game: Game) -> GameSnapshot {
  GameSnapshot(
    board: board_to_string(game.board),
    active: option.map(game.active, fn(at) {
      ActiveTuple(
        piece.letter(at.piece),
        piece.facing_index(at.facing),
        at.x,
        at.y,
      )
    }),
    drawn: game.drawn,
    hold: option.map(game.held, piece.letter),
    can_hold: game.can_hold,
    incoming: list.map(game.incoming, fn(a) { #(a.lines, a.hole, a.delay) }),
    score: game.score,
    level: game.level,
    lines: game.lines,
    combo: game.combo,
    b2b: game.back_to_back,
    placed: game.placed,
    sent: game.sent,
    clocks: #(game.gravity_clock, game.lock_clock, game.lock_resets),
    kick: game.last_kick,
  )
}

fn view_fx(fx: Fx) -> String {
  case fx {
    engine.HardDropped -> json.array(["hard_drop"], json.string) |> json.to_string
    engine.GarbageLanded(n) -> "[\"garbage_in\"," <> int.to_string(n) <> "]"
    engine.LevelUp(l) -> "[\"level_up\"," <> int.to_string(l) <> "]"
    engine.KnockedOut(label) ->
      "[\"ko\"," <> json.to_string(json.string(label)) <> "]"
    engine.Victory(label) ->
      "[\"win\"," <> json.to_string(json.string(label)) <> "]"
    engine.Cleared(c) -> {
      let kind = case c.perfect {
        True -> "perfect_clear"
        False ->
          case c.spin != scoring.NoSpin {
            True -> "tspin"
            False ->
              case list.length(c.rows) >= 4 {
                True -> "tetris"
                False -> "clear"
              }
          }
      }
      "["
      <> json.to_string(json.string(kind))
      <> ","
      <> json.to_string(json.string(c.label))
      <> ","
      <> json.to_string(json.array(c.rows, json.int))
      <> ","
      <> int.to_string(c.combo)
      <> ","
      <> case c.back_to_back {
        True -> "true"
        False -> "false"
      }
      <> ","
      <> int.to_string(c.attack)
      <> ","
      <> case c.spin == scoring.Mini {
        True -> "true"
        False -> "false"
      }
      <> "]"
    }
  }
}

fn view_step(step: Option(Step)) -> #(Int, String, List(String)) {
  case step {
    None -> #(0, "playing", [])
    Some(s) -> #(
      s.attack,
      case s.outcome {
        engine.StillPlaying -> "playing"
        engine.ToppedOut -> "toppedOut"
        engine.SprintCompleted -> "sprint"
      },
      list.map(s.fx, view_fx),
    )
  }
}

fn decode_expected_fx(raw: decode.Dynamic) -> String {
  let assert Ok(items) = decode.run(raw, decode.list(decode.dynamic))
  items
  |> list.map(encode_dynamic_compact)
  |> string.join(",")
  |> fn(body) { "[" <> body <> "]" }
}

fn encode_dynamic_compact(d: decode.Dynamic) -> String {
  decode.run(
    d,
    decode.one_of(decode.string |> decode.map(fn(s) { json.to_string(json.string(s)) }), or: [
      decode.bool
        |> decode.map(fn(b) {
          case b {
            True -> "true"
            False -> "false"
          }
        }),
      decode.int |> decode.map(int.to_string),
      decode.list(decode.int)
        |> decode.map(fn(xs) { json.to_string(json.array(xs, json.int)) }),
    ]),
  )
  |> fn(r) {
    let assert Ok(s) = r
    s
  }
}

fn options_decoder() -> decode.Decoder(Options) {
  use mode <- decode.field("mode", decode.string)
  use start_level <- decode.field("startLevel", decode.int)
  use garbage <- decode.field("garbage", decode.string)
  decode.success(Options(
    ..protocol.default_options(),
    mode: parse_mode(mode),
    start_level: start_level,
    garbage: parse_garbage(garbage),
  ))
}

fn trace_decoder() -> decode.Decoder(#(Options, String, GameSnapshot, List(decode.Dynamic))) {
  use opts <- decode.field("options", options_decoder())
  use pieces <- decode.field("pieces", decode.string)
  use start <- decode.field("start", snapshot_decoder())
  use steps <- decode.field("steps", decode.list(decode.dynamic))
  decode.success(#(opts, pieces, start, steps))
}

fn step_result_decoder() -> decode.Decoder(#(Int, String, List(String))) {
  use attack <- decode.field("attack", decode.int)
  use outcome <- decode.field("outcome", decode.string)
  use fx <- decode.field("fx", decode.list(decode.dynamic))
  decode.success(#(attack, outcome, list.map(fx, decode_expected_fx)))
}

fn replay_all(name: String) {
  let assert Ok(traces) =
    json.parse(read_fixture(name), decode.list(trace_decoder()))
  list.index_map(traces, fn(trace, trace_idx) {
    let #(opts, dealt, start, steps) = trace
    let game0 = game_from_snapshot(start, dealt)
    assert snapshot_of_game(game0) == start
    let _ = trace_idx
    replay_steps(opts, steps, game0, start)
  })
}

fn replay_steps(
  opts: Options,
  steps: List(decode.Dynamic),
  game: Game,
  expected: GameSnapshot,
) {
  case steps {
    [] -> Nil
    [raw, ..rest] -> {
      let assert Ok(fields) = decode.run(raw, decode.list(decode.dynamic))
      case fields {
        [input_dyn] -> {
          let assert Ok(arr) = decode.run(input_dyn, decode.list(decode.dynamic))
          let assert [kind_dyn, lines_dyn, hole_dyn, delay_dyn] = arr
          let assert Ok("garbage") = decode.run(kind_dyn, decode.string)
          let assert Ok(lines) = decode.run(lines_dyn, decode.int)
          let assert Ok(hole) = decode.run(hole_dyn, decode.int)
          let assert Ok(delay) = decode.run(delay_dyn, decode.int)
          let attack: Attack = engine.Attack(lines:, hole:, delay:)
          let next_game = engine.receive(attack, game)
          let next_expected =
            GameSnapshot(..expected, incoming: snapshot_of_game(next_game).incoming)
          replay_steps(opts, rest, next_game, next_expected)
        }
        [input_dyn, patch_dyn, res_dyn] -> {
          let step = case decode.run(input_dyn, decode.string) {
            Ok(action) -> engine.act(opts, parse_action(action), game)
            Error(_) -> {
              let assert Ok(arr) =
                decode.run(input_dyn, decode.list(decode.dynamic))
              let assert [kind_dyn, ms_dyn] = arr
              let assert Ok("tick") = decode.run(kind_dyn, decode.string)
              let assert Ok(ms) = decode.run(ms_dyn, decode.int)
              Some(engine.tick(opts, ms, game))
            }
          }
          let next_game = case step {
            Some(s) -> s.game
            None -> game
          }
          let assert Ok(patch) = decode.run(patch_dyn, patch_decoder())
          let next_expected = apply_patch(expected, patch)
          let assert Ok(expected_res) =
            decode.run(res_dyn, step_result_decoder())
          assert snapshot_of_game(next_game) == next_expected
          assert view_step(step) == expected_res
          replay_steps(opts, rest, next_game, next_expected)
        }
        _ -> panic as "unexpected step shape"
      }
    }
  }
}

pub fn basics_parity_test() {
  let raw = read_fixture("basics")

  let rng_decoder = {
    use seed <- decode.field("seed", decode.int)
    use values <- decode.field("values", decode.list(decode.int))
    decode.success(#(seed, values))
  }
  let bag_decoder = {
    use seed <- decode.field("seed", decode.int)
    use pieces <- decode.field("pieces", decode.string)
    decode.success(#(seed, pieces))
  }
  let pair_decoder = {
    use xs <- decode.then(decode.list(decode.int))
    let assert [x, y] = xs
    decode.success(#(x, y))
  }
  let shape_decoder = {
    use xs <- decode.then(decode.list(decode.dynamic))
    let assert [p_d, f_d, cells_d] = xs
    let assert Ok(p) = decode.run(p_d, decode.string)
    let assert Ok(f) = decode.run(f_d, decode.int)
    let assert Ok(cells) = decode.run(cells_d, decode.list(pair_decoder))
    decode.success(#(p, f, cells))
  }
  let kick_decoder = {
    use xs <- decode.then(decode.list(decode.dynamic))
    let assert [p_d, f_d, t_d, ks_d] = xs
    let assert Ok(p) = decode.run(p_d, decode.string)
    let assert Ok(f) = decode.run(f_d, decode.int)
    let assert Ok(t) = decode.run(t_d, decode.string)
    let assert Ok(ks) = decode.run(ks_d, decode.list(pair_decoder))
    decode.success(#(p, f, t, ks))
  }

  let basics_decoder = {
    use rngs <- decode.field("rng", decode.list(rng_decoder))
    use bags <- decode.field("bags", decode.list(bag_decoder))
    use shapes <- decode.field("shapes", decode.list(shape_decoder))
    use kicks <- decode.field("kicks", decode.list(kick_decoder))
    decode.success(#(rngs, bags, shapes, kicks))
  }

  let assert Ok(#(rngs, bags, shapes, kicks)) = json.parse(raw, basics_decoder)

  list.each(rngs, fn(entry) {
    let #(seed, expected) = entry
    let #(actual_rev, _) =
      list.fold(expected, #([], rng.from_seed(seed)), fn(acc, _) {
        let #(vals, g) = acc
        let #(v, ng) = rng.next_u32(g)
        #([v, ..vals], ng)
      })
    assert list.reverse(actual_rev) == expected
  })

  list.each(bags, fn(entry) {
    let #(seed, expected) = entry
    let stream = rng.stream_from_seed(seed)
    let actual =
      rng.peek(stream, string.length(expected))
      |> list.map(piece.letter)
      |> string.concat
    assert actual == expected
  })

  list.each(shapes, fn(entry) {
    let #(p_s, f_i, expected) = entry
    let actual =
      piece.cells_of(Placement(
        piece: parse_piece(p_s),
        facing: parse_facing(f_i),
        x: 0,
        y: 0,
      ))
    assert list.all(expected, fn(sq) { list.contains(actual, sq) })
    assert list.all(actual, fn(sq) { list.contains(expected, sq) })
  })

  list.each(kicks, fn(entry) {
    let #(p_s, f_i, t_s, expected) = entry
    let actual =
      piece.kicks(parse_piece(p_s), parse_facing(f_i), parse_turn(t_s))
      |> list.map(fn(k) { #(k.0, -k.1) })
    assert actual == expected
  })
}

pub fn games_parity_test() {
  replay_all("games")
  Nil
}

pub fn situations_parity_test() {
  replay_all("situations")
  Nil
}

pub fn bots_parity_test() {
  let choice_decoder = {
    use difficulty <- decode.field("difficulty", decode.string)
    use seed <- decode.field("seed", decode.int)
    use pieces <- decode.field("pieces", decode.string)
    use state <- decode.field("state", snapshot_decoder())
    use expected_plan <- decode.field("plan", decode.list(decode.string))
    decode.success(#(difficulty, seed, pieces, state, expected_plan))
  }
  let assert Ok(choices) =
    json.parse(read_fixture("bots"), decode.list(choice_decoder))
  list.each(choices, fn(entry) {
    let #(diff_s, seed, pieces, state_snap, expected_s) = entry
    let diff = parse_difficulty(diff_s)
    let state = game_from_snapshot(state_snap, pieces)
    let expected = list.map(expected_s, parse_action)
    let #(actual, _) = bot.plan(diff, state, rng.from_seed(seed))
    assert actual == expected
  })
}
