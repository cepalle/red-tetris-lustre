//// The night sky: three layers of stars drifting at different speeds, and the
//// odd shooting star. Drawn once; CSS animations do the rest.

import gleam/float
import gleam/int
import gleam/list
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html

const tints = ["#f8fafc", "#bae6fd", "#fde68a", "#fca5a5", "#c4b5fd"]

pub fn view() -> Element(msg) {
  html.div([attribute.class("sky")], [
    layer("far", 1),
    layer("middle", 2),
    layer("near", 3),
    html.i([attribute.class("shooting-star")], []),
    html.i([attribute.class("shooting-star late")], []),
  ])
}

fn layer(name: String, seed: Int) -> Element(msg) {
  let #(groups, _) = build_groups(3, seed, [])
  html.div(
    [attribute.class("stars " <> name)],
    list.map(groups, fn(stars) {
      html.div([attribute.class("twinkling")], list.flat_map(stars, twice))
    }),
  )
}

type Star {
  Star(x: Float, y: Float, tint: String, alpha: Float)
}

fn build_groups(
  left: Int,
  state: Int,
  acc: List(List(Star)),
) -> #(List(List(Star)), Int) {
  case left <= 0 {
    True -> #(list.reverse(acc), state)
    False -> {
      let #(stars, next_state) = build_stars(14, state, [])
      build_groups(left - 1, next_state, [stars, ..acc])
    }
  }
}

fn build_stars(left: Int, state: Int, acc: List(Star)) -> #(List(Star), Int) {
  case left <= 0 {
    True -> #(list.reverse(acc), state)
    False -> {
      let #(x, s) = range(state, 0.0, 100.0)
      let #(y, s) = range(s, 0.0, 100.0)
      let #(tint_idx, s) = next_int(s, 5)
      let #(alpha, s) = range(s, 0.35, 0.95)
      let tint = pick_tint(tints, tint_idx)
      build_stars(left - 1, s, [Star(x:, y:, tint:, alpha:), ..acc])
    }
  }
}

fn twice(s: Star) -> List(Element(msg)) {
  let at = fn(y: Float) {
    html.i(
      [
        attribute.styles([
          #("left", float.to_string(s.x) <> "%"),
          #("top", float.to_string(y) <> "%"),
          #("background", s.tint),
          #("opacity", float.to_string(s.alpha)),
        ]),
      ],
      [],
    )
  }
  [at(s.y /. 2.0), at(50.0 +. s.y /. 2.0)]
}

fn pick_tint(items: List(String), idx: Int) -> String {
  case items, idx {
    [head, ..], 0 -> head
    [_, ..tail], n if n > 0 -> pick_tint(tail, n - 1)
    _, _ -> "#f8fafc"
  }
}

const mask32 = 0xffff_ffff

const mask16 = 0xffff

fn u32(x: Int) -> Int {
  int.bitwise_and(x, mask32)
}

fn mul32(a: Int, b: Int) -> Int {
  let a_lo = int.bitwise_and(a, mask16)
  let a_hi = int.bitwise_and(int.bitwise_shift_right(a, 16), mask16)
  let b_lo = int.bitwise_and(b, mask16)
  let b_hi = int.bitwise_and(int.bitwise_shift_right(b, 16), mask16)
  let mid = int.bitwise_and(a_hi * b_lo + a_lo * b_hi, mask16)
  u32(int.bitwise_shift_left(mid, 16) + a_lo * b_lo)
}

fn next_u32(state: Int) -> #(Int, Int) {
  let s = u32(state + 0x6d2b_79f5)
  let t1 =
    mul32(
      int.bitwise_exclusive_or(s, int.bitwise_shift_right(s, 15)),
      int.bitwise_or(1, s),
    )
  let t2 =
    u32(int.bitwise_exclusive_or(
      u32(
        t1
        + mul32(
          int.bitwise_exclusive_or(t1, int.bitwise_shift_right(t1, 7)),
          int.bitwise_or(61, t1),
        ),
      ),
      t1,
    ))
  let value = u32(int.bitwise_exclusive_or(t2, int.bitwise_shift_right(t2, 14)))
  #(value, s)
}

fn unit(state: Int) -> #(Float, Int) {
  let #(value, next) = next_u32(state)
  #(int.to_float(value) /. 4_294_967_296.0, next)
}

fn range(state: Int, lo: Float, hi: Float) -> #(Float, Int) {
  let #(u, next) = unit(state)
  #(lo +. { hi -. lo } *. u, next)
}

fn next_int(state: Int, max: Int) -> #(Int, Int) {
  let #(u, next) = unit(state)
  #(float.round(float.floor(u *. int.to_float(max))), next)
}
