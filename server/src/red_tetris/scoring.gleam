//// Points and attack power awarded for locking a piece.

import gleam/option.{type Option, None, Some}
import red_tetris/board.{type Board}
import red_tetris/piece.{type Placement, East, South, Spawn, T, West}

pub type Spin {
  NoSpin
  Mini
  Full
}

/// Three-corner T-spin detection.
///
/// `last_kick` is the index of the wall kick that got the piece there, if its
/// last move was a rotation.
pub fn detect_spin(board: Board, last_kick: Option(Int), at: Placement) -> Spin {
  case last_kick, at.piece {
    None, _ -> NoSpin
    Some(kick), T -> {
      let corner = fn(dx: Int, dy: Int) {
        board.solid_at(board, #(at.x + 1 + dx, at.y + 1 + dy))
      }
      let top_left = corner(-1, -1)
      let top_right = corner(1, -1)
      let bottom_left = corner(-1, 1)
      let bottom_right = corner(1, 1)

      let filled =
        bool_int(top_left)
        + bool_int(top_right)
        + bool_int(bottom_left)
        + bool_int(bottom_right)
      case filled < 3 {
        True -> NoSpin
        False -> {
          let front_filled = case at.facing {
            Spawn -> top_left && top_right
            East -> top_right && bottom_right
            South -> bottom_left && bottom_right
            West -> top_left && bottom_left
          }
          case front_filled || kick == 4 {
            True -> Full
            False -> Mini
          }
        }
      }
    }
    _, _ -> NoSpin
  }
}

fn bool_int(b: Bool) -> Int {
  case b {
    True -> 1
    False -> 0
  }
}

/// What happened when a piece locked.
pub type Lock {
  Lock(
    cleared: Int,
    spin: Spin,
    level: Int,
    /// Line-clearing locks in a row before this one; 0 for the first.
    combo: Int,
    back_to_back: Bool,
    perfect: Bool,
  )
}

pub type Award {
  Award(points: Int, attack: Int, back_to_back: Bool, label: String)
}

pub fn award(lock: Lock) -> Award {
  let #(name, base_points, base_attack) = base(lock.spin, lock.cleared)
  case lock.cleared == 0 {
    True ->
      Award(
        points: base_points * lock.level,
        attack: 0,
        back_to_back: lock.back_to_back,
        label: name,
      )
    False -> {
      let difficult = lock.spin != NoSpin || lock.cleared >= 4
      let streak = lock.back_to_back && difficult
      let streak_points = case streak {
        True -> base_points * lock.level * 3 / 2
        False -> base_points * lock.level
      }
      let perfect_points = case lock.perfect {
        True -> 3000 * lock.level
        False -> 0
      }
      let perfect_attack = case lock.perfect {
        True -> 6
        False -> 0
      }
      Award(
        points: streak_points + 50 * lock.combo * lock.level + perfect_points,
        attack: base_attack
          + bool_int(streak)
          + combo_attack(lock.combo)
          + perfect_attack,
        back_to_back: difficult,
        label: case lock.perfect {
          True -> "PERFECT CLEAR"
          False -> name
        },
      )
    }
  }
}

fn combo_attack(combo: Int) -> Int {
  case combo {
    c if c >= 7 -> 4
    c if c >= 5 -> 3
    c if c >= 3 -> 2
    c if c >= 1 -> 1
    _ -> 0
  }
}

fn base(spin: Spin, cleared: Int) -> #(String, Int, Int) {
  case spin {
    Full ->
      case cleared {
        0 -> #("T-SPIN", 400, 0)
        1 -> #("T-SPIN SINGLE", 800, 2)
        2 -> #("T-SPIN DOUBLE", 1200, 4)
        _ -> #("T-SPIN TRIPLE", 1600, 6)
      }
    Mini ->
      case cleared {
        0 -> #("T-SPIN MINI", 100, 0)
        1 -> #("T-SPIN MINI SINGLE", 200, 0)
        _ -> #("T-SPIN MINI DOUBLE", 400, 1)
      }
    NoSpin ->
      case cleared {
        0 -> #("", 0, 0)
        1 -> #("SINGLE", 100, 0)
        2 -> #("DOUBLE", 300, 1)
        3 -> #("TRIPLE", 500, 2)
        _ -> #("TETRIS", 800, 4)
      }
  }
}
