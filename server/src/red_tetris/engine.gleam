//// Pure single-player game engine.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/board.{type Board, SolidSteel, WithHole}
import red_tetris/piece.{type Piece, type Placement, type Turn}
import red_tetris/protocol.{
  type Action, type GarbageStyle, type Options, HardDrop, Hold, Holes,
  Indestructible, MoveLeft, MoveRight, Off, RotateClockwise,
  RotateCounterClockwise, RotateHalf, SoftDrop, Sprint,
}
import red_tetris/rng.{type PieceStream}
import red_tetris/rules
import red_tetris/scoring.{type Spin, Lock, NoSpin}

/// Garbage on its way to a player.
pub type Attack {
  Attack(lines: Int, hole: Int, delay: Int)
}

pub type Game {
  Game(
    board: Board,
    active: Option(Placement),
    upcoming: PieceStream,
    /// Pieces taken from the sequence so far.
    drawn: Int,
    held: Option(Piece),
    can_hold: Bool,
    incoming: List(Attack),
    score: Int,
    level: Int,
    lines: Int,
    /// Line-clearing locks in a row, minus one; -1 when there is no streak.
    combo: Int,
    back_to_back: Bool,
    placed: Int,
    sent: Int,
    gravity_clock: Int,
    /// Time spent on the ground; always 0 while the piece can still fall.
    lock_clock: Int,
    lock_resets: Int,
    /// Index of the wall kick used, if the last move was a rotation.
    last_kick: Option(Int),
  )
}

pub type Clear {
  Clear(
    label: String,
    spin: Spin,
    /// Cleared rows, as indices into the whole board.
    rows: List(Int),
    combo: Int,
    back_to_back: Bool,
    perfect: Bool,
    attack: Int,
  )
}

/// Noteworthy moments, for the client to dramatise.
pub type Fx {
  Cleared(Clear)
  HardDropped
  GarbageLanded(Int)
  LevelUp(Int)
  KnockedOut(String)
  Victory(String)
}

pub type Outcome {
  StillPlaying
  ToppedOut
  SprintCompleted
}

pub type Step {
  Step(
    game: Game,
    /// Garbage lines sent to opponents, after cancelling incoming ones.
    attack: Int,
    fx: List(Fx),
    outcome: Outcome,
  )
}

fn quietly(game: Game) -> Step {
  Step(game: game, attack: 0, fx: [], outcome: StillPlaying)
}

/// A fresh game with its first piece in play.
pub fn new_game(
  options: Options,
  shown_rows: Int,
  upcoming: PieceStream,
) -> Game {
  let b = board.empty(shown_rows)
  let #(first, rest) = rng.next_piece(upcoming)
  let active = enter(b, first)
  Game(
    board: b,
    active: active,
    upcoming: rest,
    drawn: 1,
    held: None,
    can_hold: True,
    incoming: [],
    score: 0,
    level: options.start_level,
    lines: 0,
    combo: -1,
    back_to_back: False,
    placed: 0,
    sent: 0,
    gravity_clock: 0,
    lock_clock: 0,
    lock_resets: 0,
    last_kick: None,
  )
}

/// Where a new piece appears, one row higher than usual if need be.
pub fn enter(b: Board, p: Piece) -> Option(Placement) {
  let spawn = piece.spawn_at(board.hidden_rows, p)
  case board.fits(b, spawn) {
    True -> Some(spawn)
    False -> {
      let higher = piece.shift(spawn, 0, -1)
      case board.fits(b, higher) {
        True -> Some(higher)
        False -> None
      }
    }
  }
}

/// Queue incoming garbage.
pub fn receive(attack: Attack, game: Game) -> Game {
  Game(..game, incoming: list.append(game.incoming, [attack]))
}

/// Apply a player's action. `None` means it had no effect.
pub fn act(options: Options, action: Action, game: Game) -> Option(Step) {
  case game.active {
    None -> None
    Some(at) ->
      case action {
        MoveLeft -> option.map(slide(-1, at, game), quietly)
        MoveRight -> option.map(slide(1, at, game), quietly)
        SoftDrop -> option.map(soft_drop(at, game), quietly)
        HardDrop -> Some(hard_drop(options, at, game))
        RotateClockwise -> option.map(rotate(piece.Clockwise, at, game), quietly)
        RotateCounterClockwise ->
          option.map(rotate(piece.CounterClockwise, at, game), quietly)
        RotateHalf -> option.map(rotate(piece.HalfTurn, at, game), quietly)
        Hold -> hold(at.piece, game)
      }
  }
}

fn slide(dx: Int, at: Placement, game: Game) -> Option(Game) {
  let moved = piece.shift(at, dx, 0)
  case board.fits(game.board, moved) {
    True -> Some(settle(at, moved, Game(..game, last_kick: None)))
    False -> None
  }
}

fn soft_drop(at: Placement, game: Game) -> Option(Game) {
  case resting(game.board, at) {
    True -> None
    False ->
      Some(
        Game(
          ..game,
          active: Some(piece.shift(at, 0, 1)),
          score: game.score + 1,
          gravity_clock: 0,
          last_kick: None,
        ),
      )
  }
}

fn hard_drop(options: Options, at: Placement, game: Game) -> Step {
  let target = board.landing(game.board, at)
  // Keep last_kick intact so T-spins survive hard drop.
  let next = Game(..game, score: game.score + 2 * { target.y - at.y })
  lock(options, Dropped, target, next)
}

/// The placement reached by turning a piece, with the index of the wall kick
/// that made it fit.
pub fn turned(
  b: Board,
  turn: Turn,
  at: Placement,
) -> Option(#(Int, Placement)) {
  let next_facing = piece.turn_facing(turn, at.facing)
  find_kick(b, at, next_facing, piece.kicks(at.piece, at.facing, turn), 0)
}

fn find_kick(
  b: Board,
  at: Placement,
  next_facing: piece.Facing,
  ks: List(#(Int, Int)),
  idx: Int,
) -> Option(#(Int, Placement)) {
  case ks {
    [] -> None
    [#(dx, dy), ..rest] -> {
      let candidate =
        piece.Placement(..piece.shift(at, dx, dy), facing: next_facing)
      case board.fits(b, candidate) {
        True -> Some(#(idx, candidate))
        False -> find_kick(b, at, next_facing, rest, idx + 1)
      }
    }
  }
}

fn rotate(turn: Turn, at: Placement, game: Game) -> Option(Game) {
  case turned(game.board, turn, at) {
    None -> None
    Some(#(kick, moved)) ->
      Some(settle(at, moved, Game(..game, last_kick: Some(kick))))
  }
}

fn hold(p: Piece, game: Game) -> Option(Step) {
  case game.can_hold {
    False -> None
    True -> {
      let stowed = Game(..game, held: Some(p), can_hold: False)
      case game.held {
        Some(swapped) -> Some(deploy(swapped, stowed))
        None -> Some(deploy_next(stowed))
      }
    }
  }
}

fn resting(b: Board, at: Placement) -> Bool {
  !board.fits(b, piece.shift(at, 0, 1))
}

/// Commit a sideways or rotating move. Moving a piece that is already on the
/// ground restarts its lock delay, a limited number of times.
fn settle(from: Placement, to: Placement, game: Game) -> Game {
  let updated = Game(..game, active: Some(to))
  case !resting(updated.board, to) {
    True -> Game(..updated, lock_clock: 0)
    False ->
      case
        resting(updated.board, from)
        && updated.lock_resets < rules.max_lock_resets
      {
        True ->
          Game(..updated, lock_clock: 0, lock_resets: updated.lock_resets + 1)
        False -> updated
      }
  }
}

/// Let time pass: attacks get closer, and the piece falls or locks.
pub fn tick(options: Options, elapsed: Int, game: Game) -> Step {
  case game.active {
    None -> quietly(game)
    Some(at) -> {
      let waited =
        Game(
          ..game,
          incoming: list.map(game.incoming, fn(attack) {
            Attack(..attack, delay: int.max(0, attack.delay - elapsed))
          }),
        )
      case !resting(waited.board, at) {
        True -> quietly(fall(elapsed, at, waited))
        False ->
          case waited.lock_clock + elapsed >= rules.lock_delay {
            True -> lock(options, Settled, at, waited)
            False -> quietly(Game(..waited, lock_clock: waited.lock_clock + elapsed))
          }
      }
    }
  }
}

fn fall(elapsed: Int, start: Placement, game: Game) -> Game {
  let interval = rules.gravity_interval(game.level)
  let #(at, clock) =
    fall_loop(game.board, interval, start, game.gravity_clock + elapsed)
  let next_kick = case at != start {
    True -> None
    False -> game.last_kick
  }
  Game(..game, active: Some(at), gravity_clock: clock, last_kick: next_kick)
}

fn fall_loop(
  b: Board,
  interval: Int,
  at: Placement,
  clock: Int,
) -> #(Placement, Int) {
  case resting(b, at) {
    True -> #(at, 0)
    False ->
      case clock >= interval {
        True -> fall_loop(b, interval, piece.shift(at, 0, 1), clock - interval)
        False -> #(at, clock)
      }
  }
}

fn deploy(p: Piece, game: Game) -> Step {
  let reset =
    Game(
      ..game,
      gravity_clock: 0,
      lock_clock: 0,
      lock_resets: 0,
      last_kick: None,
    )
  case enter(reset.board, p) {
    Some(at) -> quietly(Game(..reset, active: Some(at)))
    None ->
      Step(
        game: Game(..reset, active: None),
        attack: 0,
        fx: [KnockedOut("BLOCK OUT")],
        outcome: ToppedOut,
      )
  }
}

fn deploy_next(game: Game) -> Step {
  let #(p, rest) = rng.next_piece(game.upcoming)
  deploy(p, Game(..game, upcoming: rest, drawn: game.drawn + 1))
}

type Landing {
  Dropped
  Settled
}

fn lock(options: Options, how: Landing, at: Placement, game: Game) -> Step {
  let stamped = board.stamp(game.board, at)
  case board.only_hidden(at) {
    True ->
      Step(
        game: Game(..game, board: stamped, active: None),
        attack: 0,
        fx: [KnockedOut("TOP OUT")],
        outcome: ToppedOut,
      )
    False -> {
      let #(cleared, full_rows) = board.clear_full_rows(stamped)
      let count = list.length(full_rows)
      // Detect T-spin against the board before stamping.
      let spin = scoring.detect_spin(game.board, game.last_kick, at)
      let combo = case count > 0 {
        True -> game.combo + 1
        False -> -1
      }
      let perfect = count > 0 && board.is_clean(cleared)
      let prize =
        scoring.award(Lock(
          cleared: count,
          spin: spin,
          level: game.level,
          combo: int.max(0, combo),
          back_to_back: game.back_to_back,
          perfect: perfect,
        ))
      let #(pending, outgoing) = cancel(prize.attack, game.incoming)
      // Clearing a line holds garbage back for another piece.
      let #(next_board, buried, next_incoming, landed) = case count > 0 {
        True -> #(cleared, False, pending, 0)
        False -> land(options.garbage, pending, cleared)
      }
      let prev_level = game.level
      let level = case options.mode == Sprint {
        True -> prev_level
        False -> rules.level_for(options, game.lines + count)
      }
      let settled =
        Game(
          ..game,
          board: next_board,
          active: None,
          incoming: next_incoming,
          score: game.score + prize.points,
          level: level,
          lines: game.lines + count,
          combo: combo,
          back_to_back: prize.back_to_back,
          placed: game.placed + 1,
          sent: game.sent + outgoing,
        )

      let fx =
        []
        |> append_if(level > prev_level, LevelUp(level))
        |> append_if(
          how == Dropped && count == 0 && spin == NoSpin,
          HardDropped,
        )
        |> append_if(
          count > 0 || spin != NoSpin,
          Cleared(Clear(
            label: prize.label,
            spin: spin,
            rows: full_rows,
            combo: int.max(0, combo),
            back_to_back: count > 0 && game.back_to_back && prize.back_to_back,
            perfect: perfect,
            attack: prize.attack,
          )),
        )
        |> append_if(landed > 0, GarbageLanded(landed))

      case options.mode == Sprint && settled.lines >= rules.sprint_goal {
        True ->
          Step(
            game: settled,
            attack: outgoing,
            fx: list.append(fx, [Victory("40L COMPLETE!")]),
            outcome: SprintCompleted,
          )
        False ->
          case buried {
            True ->
              Step(
                game: settled,
                attack: outgoing,
                fx: list.append(fx, [KnockedOut("TOP OUT")]),
                outcome: ToppedOut,
              )
            False -> {
              let next = deploy_next(Game(..settled, can_hold: True))
              Step(
                game: next.game,
                attack: outgoing,
                fx: list.append(fx, next.fx),
                outcome: next.outcome,
              )
            }
          }
      }
    }
  }
}

fn append_if(items: List(a), cond: Bool, value: a) -> List(a) {
  case cond {
    True -> list.append(items, [value])
    False -> items
  }
}

/// Spend an attack on cancelling incoming garbage, oldest first.
fn cancel(power: Int, incoming: List(Attack)) -> #(List(Attack), Int) {
  cancel_loop(power, incoming, [])
}

fn cancel_loop(
  power: Int,
  incoming: List(Attack),
  pending_rev: List(Attack),
) -> #(List(Attack), Int) {
  case incoming {
    [] -> #(list.reverse(pending_rev), power)
    [attack, ..rest] ->
      case power >= attack.lines {
        True -> cancel_loop(power - attack.lines, rest, pending_rev)
        False ->
          case power > 0 {
            True -> {
              let weakened = Attack(..attack, lines: attack.lines - power)
              #(list.append(list.reverse(pending_rev), [weakened, ..rest]), 0)
            }
            False -> #(
              list.append(list.reverse(pending_rev), [attack, ..rest]),
              0,
            )
          }
      }
  }
}

/// Let garbage whose delay has run out land, up to the per-drop limit.
fn land(
  style: GarbageStyle,
  pending: List(Attack),
  b0: Board,
) -> #(Board, Bool, List(Attack), Int) {
  case style {
    Off -> #(b0, False, pending, 0)
    Holes | Indestructible -> land_loop(style, pending, b0, False, [], 0)
  }
}

fn land_loop(
  style: GarbageStyle,
  pending: List(Attack),
  b: Board,
  buried: Bool,
  waiting_rev: List(Attack),
  landed: Int,
) -> #(Board, Bool, List(Attack), Int) {
  case pending {
    [] -> #(b, buried, list.reverse(waiting_rev), landed)
    [attack, ..rest] -> {
      let n = int.min(attack.lines, rules.max_garbage_per_drop - landed)
      case attack.delay > 0 || n == 0 {
        True ->
          land_loop(style, rest, b, buried, [attack, ..waiting_rev], landed)
        False -> {
          let kind = case style {
            Holes -> WithHole(attack.hole)
            Indestructible -> SolidSteel
            Off -> SolidSteel
          }
          let #(raised, overflowed) = board.push_up(b, n, kind)
          let next_waiting = case n < attack.lines {
            True -> [Attack(..attack, lines: attack.lines - n), ..waiting_rev]
            False -> waiting_rev
          }
          land_loop(
            style,
            rest,
            raised,
            buried || overflowed,
            next_waiting,
            landed + n,
          )
        }
      }
    }
  }
}
