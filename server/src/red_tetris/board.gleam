//// The playing field. Row 0 is the top; the first `hidden_rows` rows are above
//// the visible area.

import gleam/list
import gleam/string
import red_tetris/piece.{type Piece, type Placement}

pub const width = 10

pub const hidden_rows = 4

pub type Cell {
  Empty
  Filled(Piece)
  /// A garbage block that clears like any other.
  Garbage
  /// A garbage block that never clears.
  Steel
}

pub fn cell_letter(cell: Cell) -> String {
  case cell {
    Empty -> "."
    Filled(p) -> piece.letter(p)
    Garbage -> "G"
    Steel -> "X"
  }
}

pub fn cell_from_letter(ch: String) -> Result(Cell, Nil) {
  case ch {
    "." -> Ok(Empty)
    "G" -> Ok(Garbage)
    "X" -> Ok(Steel)
    other ->
      case piece.from_letter(other) {
        Ok(p) -> Ok(Filled(p))
        Error(_) -> Error(Nil)
      }
  }
}

/// Fixed 10-column row for O(1) column access and allocation-free checks.
pub type Row {
  Row(
    c0: Cell,
    c1: Cell,
    c2: Cell,
    c3: Cell,
    c4: Cell,
    c5: Cell,
    c6: Cell,
    c7: Cell,
    c8: Cell,
    c9: Cell,
  )
}

pub const empty_row = Row(
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
  Empty,
)

pub const steel_row = Row(
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
  Steel,
)

pub fn row_get(row: Row, x: Int) -> Cell {
  case x {
    0 -> row.c0
    1 -> row.c1
    2 -> row.c2
    3 -> row.c3
    4 -> row.c4
    5 -> row.c5
    6 -> row.c6
    7 -> row.c7
    8 -> row.c8
    9 -> row.c9
    _ -> Empty
  }
}

pub fn row_set(row: Row, x: Int, cell: Cell) -> Row {
  case x {
    0 -> Row(..row, c0: cell)
    1 -> Row(..row, c1: cell)
    2 -> Row(..row, c2: cell)
    3 -> Row(..row, c3: cell)
    4 -> Row(..row, c4: cell)
    5 -> Row(..row, c5: cell)
    6 -> Row(..row, c6: cell)
    7 -> Row(..row, c7: cell)
    8 -> Row(..row, c8: cell)
    9 -> Row(..row, c9: cell)
    _ -> row
  }
}

pub fn row_to_string(row: Row) -> String {
  cell_letter(row.c0)
  <> cell_letter(row.c1)
  <> cell_letter(row.c2)
  <> cell_letter(row.c3)
  <> cell_letter(row.c4)
  <> cell_letter(row.c5)
  <> cell_letter(row.c6)
  <> cell_letter(row.c7)
  <> cell_letter(row.c8)
  <> cell_letter(row.c9)
}

pub fn row_from_string(text: String) -> Result(Row, Nil) {
  case string.to_graphemes(text) {
    [g0, g1, g2, g3, g4, g5, g6, g7, g8, g9] -> {
      case
        cell_from_letter(g0),
        cell_from_letter(g1),
        cell_from_letter(g2),
        cell_from_letter(g3),
        cell_from_letter(g4),
        cell_from_letter(g5),
        cell_from_letter(g6),
        cell_from_letter(g7),
        cell_from_letter(g8),
        cell_from_letter(g9)
      {
        Ok(c0),
          Ok(c1),
          Ok(c2),
          Ok(c3),
          Ok(c4),
          Ok(c5),
          Ok(c6),
          Ok(c7),
          Ok(c8),
          Ok(c9)
        -> Ok(Row(c0, c1, c2, c3, c4, c5, c6, c7, c8, c9))
        _, _, _, _, _, _, _, _, _, _ -> Error(Nil)
      }
    }
    _ -> Error(Nil)
  }
}

pub fn row_is_empty(row: Row) -> Bool {
  row == empty_row
}

fn cell_blocks_clear(c: Cell) -> Bool {
  case c {
    Empty | Steel -> True
    Filled(_) | Garbage -> False
  }
}

pub fn row_is_full(row: Row) -> Bool {
  !cell_blocks_clear(row.c0)
  && !cell_blocks_clear(row.c1)
  && !cell_blocks_clear(row.c2)
  && !cell_blocks_clear(row.c3)
  && !cell_blocks_clear(row.c4)
  && !cell_blocks_clear(row.c5)
  && !cell_blocks_clear(row.c6)
  && !cell_blocks_clear(row.c7)
  && !cell_blocks_clear(row.c8)
  && !cell_blocks_clear(row.c9)
}

pub type GarbageRow {
  /// Clearable, with a gap in this column.
  WithHole(Int)
  SolidSteel
}

pub type Board {
  Board(rows: List(Row))
}

/// An empty board with this many visible rows.
pub fn empty(visible_rows: Int) -> Board {
  Board(rows: list.repeat(empty_row, hidden_rows + visible_rows))
}

pub fn from_rows(rows: List(Row)) -> Board {
  Board(rows: rows)
}

pub fn visible(board: Board) -> List(Row) {
  list.drop(board.rows, hidden_rows)
}

pub fn height(board: Board) -> Int {
  list.length(board.rows)
}

pub fn visible_rows(board: Board) -> Int {
  let h = height(board)
  case h > hidden_rows {
    True -> h - hidden_rows
    False -> 0
  }
}

pub fn get_row(board: Board, y: Int) -> Result(Row, Nil) {
  get_row_loop(board.rows, y)
}

fn get_row_loop(rows: List(Row), y: Int) -> Result(Row, Nil) {
  case rows, y {
    [head, ..], 0 -> Ok(head)
    [_, ..tail], n if n > 0 -> get_row_loop(tail, n - 1)
    _, _ -> Error(Nil)
  }
}

pub fn get(board: Board, x: Int, y: Int) -> Cell {
  case get_row(board, y) {
    Ok(row) -> row_get(row, x)
    Error(_) -> Empty
  }
}

/// Whether a square blocks movement. Walls and floor do; the open sky doesn't.
pub fn solid_at(board: Board, coord: #(Int, Int)) -> Bool {
  let #(x, y) = coord
  case x < 0 || x >= width {
    True -> True
    False ->
      case y < 0 {
        True -> False
        False ->
          case get_row(board, y) {
            Ok(row) -> row_get(row, x) != Empty
            Error(_) -> True
          }
      }
  }
}

pub fn fits(board: Board, at: Placement) -> Bool {
  piece.cells_of(at)
  |> list.all(fn(sq) { !solid_at(board, sq) })
}

/// Where a placement ends up when dropped straight down.
pub fn landing(board: Board, at: Placement) -> Placement {
  let lower = piece.shift(at, 0, 1)
  case fits(board, lower) {
    True -> landing(board, lower)
    False -> at
  }
}

/// Whether a placement lies entirely above the visible area.
pub fn only_hidden(at: Placement) -> Bool {
  piece.cells_of(at)
  |> list.all(fn(sq) { sq.1 < hidden_rows })
}

/// Write a placement into the board, returning a new board.
pub fn stamp(board: Board, at: Placement) -> Board {
  let cells = piece.cells_of(at)
  let fill = Filled(at.piece)
  let next_rows =
    list.index_map(board.rows, fn(row, y) {
      list.fold(cells, row, fn(acc, sq) {
        case sq.1 == y && sq.0 >= 0 && sq.0 < width {
          True -> row_set(acc, sq.0, fill)
          False -> acc
        }
      })
    })
  Board(rows: next_rows)
}

/// Remove complete rows, returning the new board and their indices from top to bottom.
pub fn clear_full_rows(board: Board) -> #(Board, List(Int)) {
  let #(full_rev, kept_rev) =
    clear_loop(board.rows, 0, [], [])
  case full_rev {
    [] -> #(board, [])
    _ -> {
      let full = list.reverse(full_rev)
      let pad = list.repeat(empty_row, list.length(full))
      #(Board(rows: list.append(pad, list.reverse(kept_rev))), full)
    }
  }
}

fn clear_loop(
  rows: List(Row),
  y: Int,
  full_rev: List(Int),
  kept_rev: List(Row),
) -> #(List(Int), List(Row)) {
  case rows {
    [] -> #(full_rev, kept_rev)
    [head, ..tail] ->
      case row_is_full(head) {
        True -> clear_loop(tail, y + 1, [y, ..full_rev], kept_rev)
        False -> clear_loop(tail, y + 1, full_rev, [head, ..kept_rev])
      }
  }
}

fn garbage_row(kind: GarbageRow) -> Row {
  case kind {
    SolidSteel -> steel_row
    WithHole(hole) -> {
      let solid =
        Row(
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
          Garbage,
        )
      case hole >= 0 && hole < width {
        True -> row_set(solid, hole, Empty)
        False -> solid
      }
    }
  }
}

/// Push garbage in from below. The flag tells whether blocks were pushed off
/// the top of the board.
pub fn push_up(board: Board, count: Int, kind: GarbageRow) -> #(Board, Bool) {
  let total = list.length(board.rows)
  let split = case count < total {
    True -> count
    False -> total
  }
  let #(dropped, kept) = list.split(board.rows, split)
  let lost = list.any(dropped, fn(row) { !row_is_empty(row) })
  let added = list.repeat(garbage_row(kind), count)
  let next_rows = list.take(list.append(kept, added), total)
  #(Board(rows: next_rows), lost)
}

pub fn is_clean(board: Board) -> Bool {
  list.all(board.rows, row_is_empty)
}

/// Height of the stack in each column, hidden rows included.
pub fn column_heights(board: Board) -> List(Int) {
  column_heights_of(board.rows)
}

/// The skyline opponents see: column heights within the visible area.
pub fn spectrum(board: Board) -> List(Int) {
  column_heights_of(visible(board))
}

fn column_heights_of(rows: List(Row)) -> List(Int) {
  let h = list.length(rows)
  [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
  |> list.map(fn(x) { first_filled_height(rows, x, 0, h) })
}

fn first_filled_height(rows: List(Row), x: Int, y: Int, h: Int) -> Int {
  case rows {
    [] -> 0
    [head, ..tail] ->
      case row_get(head, x) != Empty {
        True -> h - y
        False -> first_filled_height(tail, x, y + 1, h)
      }
  }
}
