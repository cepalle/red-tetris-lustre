//// Particles, floating captions and screen shake. Positions are in board
//// squares, so nothing here depends on how large the board is drawn.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/protocol.{
  type ClearStyle, type FxEvent, ClearEvent, GarbageEvent, HardDropEvent,
  KnockoutEvent, LevelUpEvent, Perfect, Plain, Spin, Tetris, VictoryEvent,
}

const spark_colors = [
  "#67e8f9", "#fde047", "#f87171", "#c084fc", "#4ade80", "#ffffff",
]

pub type Particle {
  Particle(
    x: Float,
    y: Float,
    dx: Float,
    dy: Float,
    size: Float,
    color: String,
    age: Float,
    lifetime: Float,
  )
}

pub type Callout {
  Callout(
    id: Int,
    title: String,
    details: List(String),
    color: String,
    age: Float,
  )
}

pub type Effects {
  Effects(
    particles: List(Particle),
    callouts: List(Callout),
    shakes: Int,
    next_id: Int,
    rng_state: Int,
  )
}

pub fn init(seed: Int) -> Effects {
  Effects(
    particles: [],
    callouts: [],
    shakes: 0,
    next_id: 0,
    rng_state: u32(seed),
  )
}

pub fn is_active(effects: Effects) -> Bool {
  !list.is_empty(effects.particles) || !list.is_empty(effects.callouts)
}

pub fn advance(milliseconds: Float, effects: Effects) -> Effects {
  let seconds = milliseconds /. 1000.0
  let particles =
    effects.particles
    |> list.filter_map(fn(p) {
      let next_age = p.age +. seconds
      case next_age <. p.lifetime {
        True ->
          Ok(Particle(
            ..p,
            x: p.x +. p.dx *. seconds,
            y: p.y +. p.dy *. seconds,
            dy: p.dy +. 13.0 *. seconds,
            age: next_age,
          ))
        False -> Error(Nil)
      }
    })
  let callouts =
    effects.callouts
    |> list.filter_map(fn(c) {
      let next_age = c.age +. seconds
      case next_age <. 1.15 {
        True -> Ok(Callout(..c, age: next_age))
        False -> Error(Nil)
      }
    })
  Effects(..effects, particles: particles, callouts: callouts)
}

pub fn trigger(
  rows: Int,
  shake: Bool,
  events: List(FxEvent),
  effects: Effects,
) -> Effects {
  let #(spawned, callouts_rev, next_id, rng_state) =
    list.fold(
      events,
      #([], list.reverse(effects.callouts), effects.next_id, effects.rng_state),
      fn(acc, fx) {
        let #(parts, calls, nid, st) = acc
        let #(more_parts, st) = case fx {
          ClearEvent(_, _, cleared, _, _, _, _) -> spawn_sparks(cleared, st, [])
          HardDropEvent -> spawn_dust(rows, st)
          _ -> #([], st)
        }
        let #(calls, nid) = case callout_for(fx) {
          Some(#(color, title, details)) -> #(
            [Callout(id: nid, title: title, details: details, color: color, age: 0.0), ..calls],
            nid + 1,
          )
          None -> #(calls, nid)
        }
        #(list.append(parts, more_parts), calls, nid, st)
      },
    )

  let shakes = case shake && list.any(events, is_heavy) {
    True -> effects.shakes + 1
    False -> effects.shakes
  }

  Effects(
    particles: list.append(spawned, effects.particles),
    callouts: list.reverse(callouts_rev),
    shakes: shakes,
    next_id: next_id,
    rng_state: rng_state,
  )
}

fn spawn_sparks(
  rows: List(Int),
  state: Int,
  acc: List(Particle),
) -> #(List(Particle), Int) {
  case rows {
    [] -> #(acc, state)
    [row, ..rest] -> {
      let y = int.to_float(row) +. 0.5
      let #(row_parts, next_state) = spawn_row_sparks(18, y, state, [])
      spawn_sparks(rest, next_state, list.append(acc, row_parts))
    }
  }
}

fn spawn_row_sparks(
  left: Int,
  y: Float,
  state: Int,
  acc: List(Particle),
) -> #(List(Particle), Int) {
  case left <= 0 {
    True -> #(acc, state)
    False -> {
      let #(x, s) = range(state, 0.0, 10.0)
      let #(dx, s) = range(s, -3.75, 3.75)
      let #(dy, s) = range(s, -7.5, -1.7)
      let #(size, s) = range(s, 0.12, 0.26)
      let #(color_idx, s) = next_int(s, list.length(spark_colors))
      let #(lifetime, s) = range(s, 0.45, 0.8)
      let color = pick_color(spark_colors, color_idx)
      let p = Particle(x:, y:, dx:, dy:, size:, color:, age: 0.0, lifetime:)
      spawn_row_sparks(left - 1, y, s, [p, ..acc])
    }
  }
}

fn spawn_dust(rows: Int, state: Int) -> #(List(Particle), Int) {
  let y = int.to_float(rows) *. 0.75
  spawn_dust_loop(6, y, state, [])
}

fn spawn_dust_loop(
  left: Int,
  y: Float,
  state: Int,
  acc: List(Particle),
) -> #(List(Particle), Int) {
  case left <= 0 {
    True -> #(acc, state)
    False -> {
      let #(x, s) = range(state, 2.5, 7.5)
      let #(dx, s) = range(s, -1.5, 1.5)
      let #(dy, s) = range(s, -2.5, -0.8)
      let p =
        Particle(
          x:,
          y:,
          dx:,
          dy:,
          size: 0.12,
          color: "#cbd5e1",
          age: 0.0,
          lifetime: 0.28,
        )
      spawn_dust_loop(left - 1, y, s, [p, ..acc])
    }
  }
}

fn pick_color(colors: List(String), index: Int) -> String {
  case colors, index {
    [head, ..], 0 -> head
    [_, ..tail], n if n > 0 -> pick_color(tail, n - 1)
    _, _ -> "#ffffff"
  }
}

fn is_heavy(fx: FxEvent) -> Bool {
  case fx {
    HardDropEvent | GarbageEvent(_) -> True
    ClearEvent(_, style, _, _, _, _, _) -> style != Plain
    _ -> False
  }
}

fn callout_for(fx: FxEvent) -> Option(#(String, String, List(String))) {
  case fx {
    ClearEvent(label, style, _, _, combo, back_to_back, attack) -> {
      let details =
        []
        |> append_if(back_to_back, "BACK-TO-BACK")
        |> append_if(combo > 0, "COMBO x" <> int.to_string(combo))
        |> append_if(attack > 0, "+" <> int.to_string(attack) <> " GARBAGE")
      Some(#(clear_color(style), label, details))
    }
    HardDropEvent -> None
    GarbageEvent(lines) ->
      Some(#("#f87171", "+" <> int.to_string(lines) <> " GARBAGE", []))
    LevelUpEvent(level) ->
      Some(#("#4ade80", "LEVEL " <> int.to_string(level), []))
    KnockoutEvent(label) | VictoryEvent(label) -> Some(#("#f8fafc", label, []))
  }
}

fn append_if(items: List(a), cond: Bool, value: a) -> List(a) {
  case cond {
    True -> list.append(items, [value])
    False -> items
  }
}

fn clear_color(style: ClearStyle) -> String {
  case style {
    Plain -> "#f8fafc"
    Tetris -> "#22d3ee"
    Spin -> "#c084fc"
    Perfect -> "#fde047"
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
