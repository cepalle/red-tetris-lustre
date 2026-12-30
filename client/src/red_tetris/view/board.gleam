//// Drawing boards with memoized rows using Lustre v5 `element.memo`.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import red_tetris/board_view

pub fn grid(square_size: Int, rows: List(String)) -> Element(msg) {
  html.div(
    [
      attribute.class("grid"),
      attribute.style("--square", int.to_string(square_size) <> "px"),
    ],
    list.map(rows, fn(line) {
      element.memo([element.ref(line)], fn() { row(line) })
    }),
  )
}

fn row(squares: String) -> Element(msg) {
  html.div(
    [attribute.class("row")],
    string.to_graphemes(squares) |> list.map(square),
  )
}

fn square(kind: String) -> Element(msg) {
  let cls = case kind {
    " " -> ""
    "." -> "square"
    "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j" | "k" | "l" | "m" | "n" | "o" | "p" | "q" | "r" | "s" | "t" | "u" | "v" | "w" | "x" | "y" | "z" ->
      "ghost ghost-" <> kind
    _ -> "block block-" <> kind
  }
  case cls {
    "" -> html.i([], [])
    _ -> html.i([attribute.class(cls)], [])
  }
}

pub fn preview(square_size: Int, piece: Option(String)) -> Element(msg) {
  case piece {
    Some(p) -> grid(square_size, board_view.preview_shape(p))
    None -> html.div([attribute.class("no-piece")], [element.text("—")])
  }
}
