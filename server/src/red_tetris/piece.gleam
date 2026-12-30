//// Tetrominoes and the Super Rotation System (SRS + 180° kicks).

import gleam/list

pub type Piece {
  I
  J
  L
  O
  S
  T
  Z
}

pub const all_pieces = [I, J, L, O, S, T, Z]

pub fn letter(piece: Piece) -> String {
  case piece {
    I -> "I"
    J -> "J"
    L -> "L"
    O -> "O"
    S -> "S"
    T -> "T"
    Z -> "Z"
  }
}

pub fn from_letter(ch: String) -> Result(Piece, Nil) {
  case ch {
    "I" -> Ok(I)
    "J" -> Ok(J)
    "L" -> Ok(L)
    "O" -> Ok(O)
    "S" -> Ok(S)
    "T" -> Ok(T)
    "Z" -> Ok(Z)
    _ -> Error(Nil)
  }
}

pub fn box_size(piece: Piece) -> Int {
  case piece {
    I | O -> 4
    _ -> 3
  }
}

fn spawn_shape(piece: Piece) -> List(#(Int, Int)) {
  case piece {
    I -> [#(0, 1), #(1, 1), #(2, 1), #(3, 1)]
    J -> [#(0, 0), #(0, 1), #(1, 1), #(2, 1)]
    L -> [#(2, 0), #(0, 1), #(1, 1), #(2, 1)]
    O -> [#(1, 0), #(2, 0), #(1, 1), #(2, 1)]
    S -> [#(1, 0), #(2, 0), #(0, 1), #(1, 1)]
    T -> [#(1, 0), #(0, 1), #(1, 1), #(2, 1)]
    Z -> [#(0, 0), #(1, 0), #(1, 1), #(2, 1)]
  }
}

/// Orientation in clockwise order from spawn.
pub type Facing {
  Spawn
  East
  South
  West
}

pub const all_facings = [Spawn, East, South, West]

pub fn facing_index(facing: Facing) -> Int {
  case facing {
    Spawn -> 0
    East -> 1
    South -> 2
    West -> 3
  }
}

pub fn facing_from_index(index: Int) -> Result(Facing, Nil) {
  case index {
    0 -> Ok(Spawn)
    1 -> Ok(East)
    2 -> Ok(South)
    3 -> Ok(West)
    _ -> Error(Nil)
  }
}

pub type Turn {
  Clockwise
  CounterClockwise
  HalfTurn
}

pub const all_turns = [Clockwise, CounterClockwise, HalfTurn]

/// A piece on the board. `(x, y)` is the top-left corner of its bounding box,
/// with `y` growing downwards.
pub type Placement {
  Placement(piece: Piece, facing: Facing, x: Int, y: Int)
}

pub fn shift(at: Placement, dx: Int, dy: Int) -> Placement {
  Placement(..at, x: at.x + dx, y: at.y + dy)
}

fn rotate_shape_cw(size: Int, cells: List(#(Int, Int))) -> List(#(Int, Int)) {
  list.map(cells, fn(cell) {
    let #(cx, cy) = cell
    #(size - 1 - cy, cx)
  })
}

fn shape_of(piece: Piece, facing: Facing) -> List(#(Int, Int)) {
  let base = spawn_shape(piece)
  case piece {
    O -> base
    _ -> {
      let size = box_size(piece)
      case facing {
        Spawn -> base
        East -> rotate_shape_cw(size, base)
        South ->
          base
          |> rotate_shape_cw(size, _)
          |> rotate_shape_cw(size, _)
        West ->
          base
          |> rotate_shape_cw(size, _)
          |> rotate_shape_cw(size, _)
          |> rotate_shape_cw(size, _)
      }
    }
  }
}

/// The four board squares a placement occupies.
pub fn cells_of(at: Placement) -> List(#(Int, Int)) {
  shape_of(at.piece, at.facing)
  |> list.map(fn(cell) {
    let #(cx, cy) = cell
    #(at.x + cx, at.y + cy)
  })
}

/// Where a piece enters: centred, straddling the edge of the visible field.
pub fn spawn_at(hidden_rows: Int, piece: Piece) -> Placement {
  Placement(piece: piece, facing: Spawn, x: 3, y: hidden_rows - 2)
}

pub fn turn_facing(turn: Turn, from: Facing) -> Facing {
  let quarters = case turn {
    Clockwise -> 1
    HalfTurn -> 2
    CounterClockwise -> 3
  }
  case { facing_index(from) + quarters } % 4 {
    0 -> Spawn
    1 -> East
    2 -> South
    _ -> West
  }
}

/// Displacements to try, in order, when turning a piece.
/// Board coordinates: a negative `dy` moves the piece up.
pub fn kicks(piece: Piece, from: Facing, turn: Turn) -> List(#(Int, Int)) {
  case piece, turn {
    O, _ -> [#(0, 0)]
    _, HalfTurn ->
      half_turn_kicks(from)
      |> list.map(fn(k) { #(k.0, -k.1) })
    _, _ -> {
      let a = case piece {
        I -> offsets_i(from)
        _ -> offsets_jlstz(from)
      }
      let next = turn_facing(turn, from)
      let b = case piece {
        I -> offsets_i(next)
        _ -> offsets_jlstz(next)
      }
      let displacements =
        list.zip(a, b)
        |> list.map(fn(pair) {
          let #(p, q) = pair
          #(p.0 - q.0, p.1 - q.1)
        })
      case displacements {
        [#(ux, uy), ..] ->
          list.map(displacements, fn(d) { #(d.0 - ux, -{ d.1 - uy }) })
        [] -> []
      }
    }
  }
}

// SRS offset data, with y pointing up as it is usually published.

fn offsets_jlstz(facing: Facing) -> List(#(Int, Int)) {
  case facing {
    East -> [#(0, 0), #(1, 0), #(1, -1), #(0, 2), #(1, 2)]
    West -> [#(0, 0), #(-1, 0), #(-1, -1), #(0, 2), #(-1, 2)]
    Spawn | South -> [#(0, 0), #(0, 0), #(0, 0), #(0, 0), #(0, 0)]
  }
}

fn offsets_i(facing: Facing) -> List(#(Int, Int)) {
  case facing {
    Spawn -> [#(0, 0), #(-1, 0), #(2, 0), #(-1, 0), #(2, 0)]
    East -> [#(-1, 0), #(0, 0), #(0, 0), #(0, 1), #(0, -2)]
    South -> [#(-1, 1), #(1, 1), #(-2, 1), #(1, 0), #(-2, 0)]
    West -> [#(0, 1), #(0, 1), #(0, 1), #(0, -1), #(0, 2)]
  }
}

fn half_turn_kicks(facing: Facing) -> List(#(Int, Int)) {
  case facing {
    Spawn -> [#(0, 0), #(0, 1), #(1, 1), #(-1, 1), #(1, 0), #(-1, 0)]
    South -> [#(0, 0), #(0, -1), #(-1, -1), #(1, -1), #(-1, 0), #(1, 0)]
    East -> [#(0, 0), #(1, 0), #(1, 2), #(1, 1), #(0, 2), #(0, 1)]
    West -> [#(0, 0), #(-1, 0), #(-1, 2), #(-1, 1), #(0, 2), #(0, 1)]
  }
}
