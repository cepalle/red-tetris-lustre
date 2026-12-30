import gleam/list
import gleam/option.{None, Some}
import gleam/string
import red_tetris/board.{type Board, Empty, Garbage, SolidSteel}
import red_tetris/engine.{type Attack, type Game, Attack, KnockedOut, ToppedOut}
import red_tetris/piece.{Placement, Spawn}
import red_tetris/protocol.{
  type Action, type Options, HardDrop, Hold, MoveLeft, MoveRight, Options,
  RotateClockwise, RotateCounterClockwise, RotateHalf, SoftDrop,
}
import red_tetris/rng
import red_tetris/rules

fn dealing(letters: String) -> rng.PieceStream {
  let preset =
    letters
    |> to_pieces
  rng.stream_from_preset(preset, 0)
}

fn to_pieces(letters: String) -> List(piece.Piece) {
  let assert Ok(pieces) =
    letters
    |> string_to_chars
    |> list.try_map(piece.from_letter)
  pieces
}

fn string_to_chars(s: String) -> List(String) {
  string.to_graphemes(s)
}

fn board_with(bottom: List(String)) -> Board {
  let pad = list.repeat(board.empty_row, board.hidden_rows + 20 - list.length(bottom))
  let tail =
    list.map(bottom, fn(line) {
      let assert Ok(row) =
        line
        |> string.to_graphemes
        |> list.map(fn(ch) {
          case ch {
            "." -> "."
            _ -> "G"
          }
        })
        |> string.concat
        |> board.row_from_string
      row
    })
  board.from_rows(list.append(pad, tail))
}

fn game_with(bottom: List(String), dealt: String) -> Game {
  let opts = protocol.default_options()
  let g = engine.new_game(opts, 20, dealing(dealt))
  engine.Game(..g, board: board_with(bottom))
}

fn run(opts: Options, actions: List(Action), game: Game) -> Game {
  list.fold(actions, game, fn(g, action) {
    case engine.act(opts, action, g) {
      Some(step) -> step.game
      None -> g
    }
  })
}

fn row_strings(b: Board) -> List(String) {
  list.map(b.rows, board.row_to_string)
}

fn attack_of(count: Int) -> Attack {
  Attack(lines: count, hole: 0, delay: 0)
}

pub fn lock_delay_restarts_up_to_fifteen_times_test() {
  let opts = protocol.default_options()
  let grounded =
    engine.Game(
      ..game_with([], "OIJ"),
      active: Some(Placement(piece: piece.O, facing: Spawn, x: 4, y: 22)),
    )

  let wiggle = fn(n: Int) {
    repeat_fold(grounded, 0, n, fn(g, i) {
      let side = case i % 2 == 0 {
        True -> MoveLeft
        False -> MoveRight
      }
      let g = engine.tick(opts, 200, g).game
      run(opts, [side], g)
    })
  }

  let at_max = wiggle(rules.max_lock_resets)
  assert at_max.lock_clock == 0
  assert at_max.placed == 0

  let past_max = wiggle(rules.max_lock_resets + 1)
  assert past_max.lock_clock == 200
  assert engine.tick(opts, 300, past_max).game.placed == 1
}

fn repeat_fold(acc: a, i: Int, count: Int, f: fn(a, Int) -> a) -> a {
  case i >= count {
    True -> acc
    False -> repeat_fold(f(acc, i), i + 1, count, f)
  }
}

pub fn garbage_rules_test() {
  let opts = protocol.default_options()
  let drop_with = fn(attacks: List(Attack), game: Game) {
    let assert Some(step) =
      engine.act(opts, HardDrop, engine.Game(..game, incoming: attacks))
    step
  }

  let delayed =
    drop_with([Attack(lines: 2, hole: 0, delay: 50)], game_with([], "OIJ"))
  assert delayed.game.incoming == [Attack(lines: 2, hole: 0, delay: 50)]
  assert !list.any(row_strings(delayed.game.board), fn(r) {
    string.contains(r, "GG")
  })

  let capped = drop_with([attack_of(5), attack_of(6)], game_with([], "OIJ"))
  assert list.count(row_strings(capped.game.board), fn(r) {
    r == ".GGGGGGGGG"
  })
  == 8
  assert list.map(capped.game.incoming, fn(a) { a.lines }) == [3]

  let held_back =
    drop_with(
      [attack_of(4)],
      game_with(["GGGG..GGGG", "GGGG..GGGG"], "OIJ"),
    )
  assert held_back.game.lines == 2
  assert held_back.attack == 3
  assert held_back.game.incoming == []

  let tower = list.repeat("GG........", 18)
  let topped = drop_with([attack_of(8)], game_with(tower, "OIJ"))
  assert topped.outcome == ToppedOut
  assert list.last(topped.fx) == Ok(KnockedOut("TOP OUT"))
}

pub fn steel_never_clears_test() {
  let #(b, _) = board.push_up(board.empty(20), 2, SolidSteel)
  assert board.clear_full_rows(b).1 == []
}

pub fn allows_one_hold_per_piece_test() {
  let opts = protocol.default_options()
  let first = run(opts, [Hold], game_with([], "ITOJ"))
  assert first.held == Some(piece.I)
  assert option.map(first.active, fn(a) { a.piece }) == Some(piece.T)
  assert engine.act(opts, Hold, first) == None

  let second = run(opts, [HardDrop, Hold], first)
  assert second.held == Some(piece.O)
  assert option.map(second.active, fn(a) { a.piece }) == Some(piece.I)
}

pub fn ground_resizer_grows_boards_test() {
  let resized =
    Options(..protocol.default_options(), ground_resizer: True)
  assert list.map([1, 3, 10], fn(n) { rules.visible_rows_for(resized, n) })
    == [20, 24, 28]
  assert rules.visible_rows_for(protocol.default_options(), 5) == 20
}

pub fn game_invariants_fuzz_test() {
  let opts = Options(..protocol.default_options(), start_level: 12)
  list.each([1, 42, 1337, 2026, 9999, 314_159], fn(seed) {
    let gen = rng.from_seed(seed)
    let game = engine.new_game(opts, 20, rng.stream_from_seed(seed))
    let final = fuzz_steps(opts, game, gen, 80)
    assert list.length(final.board.rows) == 24
    assert case final.active {
      Some(at) -> board.fits(final.board, at)
      None -> True
    }
    assert final.lock_resets <= rules.max_lock_resets && final.score >= 0
    assert board.clear_full_rows(final.board).1 == []
    assert final.active != None || final.placed > 0
  })
}

fn fuzz_steps(opts: Options, game: Game, gen: rng.Rng, left: Int) -> Game {
  case left <= 0 {
    True -> game
    False -> {
      let #(roll, gen) = rng.below(gen, 12)
      let #(next_game, next_gen) = case roll {
        0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 -> {
          let #(act_idx, g) = rng.below(gen, 8)
          let action = case act_idx {
            0 -> MoveLeft
            1 -> MoveRight
            2 -> SoftDrop
            3 -> HardDrop
            4 -> Hold
            5 -> RotateClockwise
            6 -> RotateCounterClockwise
            _ -> RotateHalf
          }
          #(run(opts, [action], game), g)
        }
        8 | 9 | 10 -> {
          let #(ms, g) = rng.below(gen, 400)
          #(engine.tick(opts, ms + 1, game).game, g)
        }
        _ -> {
          let #(lines, g) = rng.below(gen, 10)
          #(engine.receive(attack_of(lines + 1), game), g)
        }
      }
      let _ = Garbage
      let _ = Empty
      fuzz_steps(opts, next_game, next_gen, left - 1)
    }
  }
}
