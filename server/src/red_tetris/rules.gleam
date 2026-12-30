//// Match options and tunable constants of Red Tetris Lustre.

import gleam/int
import red_tetris/protocol.{type Options}

/// How long a grounded piece may still be moved (ms).
pub const lock_delay = 500

/// How many moves may restart the lock delay of one piece.
pub const max_lock_resets = 15

/// How long an attack is announced before it can land (ms).
pub const garbage_delay = 500

pub const max_garbage_per_drop = 8

pub const sprint_goal = 40

pub const preview_length = 5

/// Boards grow by two rows per extra player when the ground resizer is on.
pub fn visible_rows_for(options: Options, players: Int) -> Int {
  case options.ground_resizer {
    True -> 20 + int.min(2 * int.max(0, players - 1), 8)
    False -> 20
  }
}

pub fn level_for(options: Options, cleared_lines: Int) -> Int {
  let base = int.max(1, options.start_level)
  case int.floor_divide(cleared_lines, 10) {
    Ok(q) -> base + q
    Error(_) -> base
  }
}

/// Time a piece takes to fall one row (ms).
pub fn gravity_interval(level: Int) -> Int {
  case level {
    l if l <= 1 -> 750
    2 -> 640
    3 -> 540
    4 -> 450
    5 -> 370
    6 -> 300
    7 -> 240
    8 -> 190
    9 -> 150
    10 -> 120
    11 -> 95
    12 -> 75
    13 -> 60
    14 -> 50
    15 -> 45
    16 -> 38
    17 -> 32
    18 -> 27
    19 -> 23
    _ -> 20
  }
}
