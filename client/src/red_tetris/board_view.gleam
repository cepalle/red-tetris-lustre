//// Pure board presentation helpers.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import red_tetris/protocol.{type GameView}

pub fn empty(rows: Int) -> List(String) {
  list.repeat("..........", rows)
}

/// The board in colour, with the falling piece and optionally its ghost.
pub fn colored(show_ghost: Bool, game: GameView) -> List(String) {
  case game.piece {
    None -> game.board
    Some(piece) -> {
      let with_ghost = case show_ghost {
        True -> overlay(string.lowercase(piece), game.ghost, game.board)
        False -> game.board
      }
      overlay(piece, game.cells, with_ghost)
    }
  }
}

fn overlay(
  mark: String,
  squares: List(#(Int, Int)),
  rows: List(String),
) -> List(String) {
  list.index_map(rows, fn(line, y) {
    let here = list.filter(squares, fn(sq) { sq.1 == y })
    case here {
      [] -> line
      _ ->
        string.to_graphemes(line)
        |> list.index_map(fn(ch, x) {
          case list.any(here, fn(sq) { sq.0 == x }) {
            True -> mark
            False -> ch
          }
        })
        |> string.concat
    }
  })
}

/// What opponents get to see: only how high each column is.
pub fn silhouette(game: GameView) -> List(String) {
  let rows = list.length(game.board)
  silhouette_rows(1, rows, game.spectrum, [])
}

fn silhouette_rows(
  y: Int,
  rows: Int,
  spectrum: List(Int),
  acc: List(String),
) -> List(String) {
  case y > rows {
    True -> list.reverse(acc)
    False -> {
      let line =
        spectrum
        |> list.map(fn(height) {
          case height > rows - y {
            True -> "R"
            False -> "."
          }
        })
        |> string.concat
      silhouette_rows(y + 1, rows, spectrum, [line, ..acc])
    }
  }
}

pub fn preview_shape(piece: String) -> List(String) {
  case piece {
    "I" -> ["IIII"]
    "J" -> ["J  ", "JJJ"]
    "L" -> ["  L", "LLL"]
    "O" -> ["OO", "OO"]
    "S" -> [" SS", "SS "]
    "T" -> [" T ", "TTT"]
    _ -> ["ZZ ", " ZZ"]
  }
}
