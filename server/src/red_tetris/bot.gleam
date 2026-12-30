//// Computer players: one-ply search over every reachable hard drop.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/board.{type Board}
import red_tetris/engine.{type Game}
import red_tetris/piece.{type Placement, type Turn, O, Spawn}
import red_tetris/protocol.{
  type Action, type Difficulty, Easy, Hard, HardDrop, Hold, Master, Medium,
  MoveLeft, MoveRight, RotateClockwise, RotateCounterClockwise, RotateHalf,
}
import red_tetris/rng.{type Rng}

/// Time between two actions (ms).
pub fn action_interval(difficulty: Difficulty) -> Int {
  case difficulty {
    Easy -> 260
    Medium -> 145
    Hard -> 85
    Master -> 50
  }
}

/// How far off the judgement of a position may be.
fn noise(difficulty: Difficulty) -> Float {
  case difficulty {
    Easy -> 3.5
    Medium -> 0.9
    Hard -> 0.2
    Master -> 0.0
  }
}

/// Whether the bot keeps the right-hand column open to score Tetrises.
fn builds_well(difficulty: Difficulty) -> Bool {
  case difficulty {
    Hard | Master -> True
    Easy | Medium -> False
  }
}

/// The actions that place the current piece, ending in a hard drop.
pub fn plan(
  difficulty: Difficulty,
  game: Game,
  gen: Rng,
) -> #(List(Action), Rng) {
  let candidates = case game.active {
    None -> []
    Some(active) -> {
      let base = drops(game.board, [], active)
      case difficulty != Easy && game.can_hold {
        False -> base
        True -> {
          let swapped = case game.held {
            Some(p) -> Some(p)
            None ->
              case rng.peek(game.upcoming, 1) {
                [first, ..] -> Some(first)
                [] -> None
              }
          }
          case swapped {
            Some(p) if p != active.piece -> {
              let entry = piece.spawn_at(board.hidden_rows, p)
              case board.fits(game.board, entry) {
                True -> list.append(base, drops(game.board, [Hold], entry))
                False -> base
              }
            }
            _ -> base
          }
        }
      }
    }
  }

  case candidates {
    [] -> #([HardDrop], gen)
    _ -> pick_best(difficulty, noise(difficulty), candidates, gen, None)
  }
}

fn pick_best(
  difficulty: Difficulty,
  n: Float,
  candidates: List(#(Board, List(Action))),
  gen: Rng,
  best: Option(#(Float, List(Action))),
) -> #(List(Action), Rng) {
  case candidates {
    [] ->
      case best {
        Some(#(_, actions)) -> #(actions, gen)
        None -> #([HardDrop], gen)
      }
    [#(b, actions), ..rest] -> {
      let #(after, cleared) = board.clear_full_rows(b)
      let #(offset, next_gen) = case n >. 0.0 {
        True -> {
          let #(u, g) = rng.unit(gen)
          #({ u *. 2.0 -. 1.0 } *. n, g)
        }
        False -> #(0.0, gen)
      }
      let score = evaluate(difficulty, list.length(cleared), after) +. offset
      // Strict greater ensures the earliest of equal scores wins.
      let next_best = case best {
        None -> Some(#(score, actions))
        Some(#(best_score, _)) if score >. best_score -> Some(#(score, actions))
        Some(_) -> best
      }
      pick_best(difficulty, n, rest, next_gen, next_best)
    }
  }
}

/// Every board reachable by turning, sliding and dropping a piece from where
/// it is, with the actions that lead there.
fn drops(
  b: Board,
  prefix: List(Action),
  start: Placement,
) -> List(#(Board, List(Action))) {
  let targets = case start.piece {
    O -> [Spawn]
    _ -> piece.all_facings
  }
  list.flat_map(targets, fn(target) {
    let turn_options: List(#(Option(Action), Placement)) = case
      target == start.facing
    {
      True -> [#(None, start)]
      False ->
        piece.all_turns
        |> list.filter(fn(turn) { piece.turn_facing(turn, start.facing) == target })
        |> list.filter_map(fn(turn) {
          case engine.turned(b, turn, start) {
            Some(#(_, at)) -> Ok(#(Some(turn_action(turn)), at))
            None -> Error(Nil)
          }
        })
    }

    list.flat_map(turn_options, fn(opt) {
      let #(turn_act, at) = opt
      let left_reaches = reach(b, at, -1, MoveLeft, 1, [])
      let right_reaches =
        reach(b, at, 1, MoveRight, 1, [])
        |> list.reverse
      let sideways =
        list.append(left_reaches, [#(MoveLeft, 0, at), ..right_reaches])

      list.filter_map(sideways, fn(slide) {
        let #(slide_action, count, moved) = slide
        let landed = board.landing(b, moved)
        case board.only_hidden(landed) {
          True -> Error(Nil)
          False -> {
            let with_turn = case turn_act {
              Some(a) -> list.append(prefix, [a])
              None -> prefix
            }
            let actions =
              with_turn
              |> list.append(list.repeat(slide_action, count))
              |> list.append([HardDrop])
            Ok(#(board.stamp(b, landed), actions))
          }
        }
      })
    })
  })
}

/// Returns reaches prepended in reverse (so furthest comes first for left).
fn reach(
  b: Board,
  at: Placement,
  dir: Int,
  action: Action,
  n: Int,
  acc: List(#(Action, Int, Placement)),
) -> List(#(Action, Int, Placement)) {
  let moved = piece.shift(at, dir * n, 0)
  case board.fits(b, moved) {
    True -> reach(b, at, dir, action, n + 1, [#(action, n, moved), ..acc])
    False -> acc
  }
}

fn turn_action(turn: Turn) -> Action {
  case turn {
    piece.Clockwise -> RotateClockwise
    piece.CounterClockwise -> RotateCounterClockwise
    piece.HalfTurn -> RotateHalf
  }
}

/// How good a board looks; higher is better.
fn evaluate(difficulty: Difficulty, cleared: Int, b: Board) -> Float {
  let heights = board.column_heights(b)
  let tallest = list.fold(heights, 0, int.max)
  let #(holes, covered_cells) = buried_cells(b)

  let keeps_well = builds_well(difficulty) && tallest <= 11
  let surface = case keeps_well {
    True -> list.take(heights, board.width - 1)
    False -> heights
  }
  let bumpiness = calc_bumpiness(surface, 0)

  let clear_reward = case !builds_well(difficulty) {
    True -> int.to_float(cleared) *. 3.5
    False ->
      case tallest > 12 {
        True -> int.to_float(cleared) *. 7.5
        False ->
          case cleared {
            0 -> 0.0
            1 -> 1.4
            2 -> 3.8
            3 -> 7.2
            _ -> 16.5
          }
      }
  }

  let well_bonus = case keeps_well {
    True ->
      case list.drop(heights, board.width - 2) {
        [edge, well] -> {
          let diff = int.min(4, int.max(0, edge - well))
          int.to_float(diff) *. 0.55
        }
        _ -> 0.0
      }
    False -> 0.0
  }

  let danger_penalty = case tallest > 12 {
    True -> int.to_float(tallest - 12) *. 2.4
    False -> 0.0
  }

  let total_height = list.fold(heights, 0, int.add)

  clear_reward
  +. well_bonus
  -. int.to_float(total_height) *. 0.52
  -. int.to_float(holes) *. 6.8
  -. int.to_float(covered_cells) *. 0.25
  -. int.to_float(bumpiness) *. 0.36
  -. danger_penalty
}

fn calc_bumpiness(heights: List(Int), acc: Int) -> Int {
  case heights {
    [a, b, ..rest] -> calc_bumpiness([b, ..rest], acc + int.absolute_value(a - b))
    _ -> acc
  }
}

/// The number of empty cells with something above them, and the total number
/// of blocks sitting above such cells.
fn buried_cells(b: Board) -> #(Int, Int) {
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
  |> list.fold(#(0, 0), fn(acc, x) {
    let #(h, c, _) =
      list.fold(b.rows, #(acc.0, acc.1, 0), fn(state, row) {
        let #(holes, covered, above) = state
        case board.row_get(row, x) != board.Empty {
          True -> #(holes, covered, above + 1)
          False ->
            case above > 0 {
              True -> #(holes + 1, covered + above, above)
              False -> state
            }
        }
      })
    #(h, c)
  })
}
