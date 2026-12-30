//// What holding a key down does (DAS / ARR / SDF).
////
//// A direction key moves once when pressed, then repeats after a delay (DAS) at a
//// fixed rate (ARR). Soft drop repeats right away. All times are in milliseconds.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/protocol.{type Action, MoveLeft, MoveRight, SoftDrop}

pub type Handling {
  Handling(delayed_shift: Int, repeat_rate: Int, soft_drop_rate: Int)
}

pub type Held {
  Held(sideways: List(#(Action, Float)), down: Option(Float))
}

pub fn nothing_held() -> Held {
  Held(sideways: [], down: None)
}

pub fn is_holding(held: Held) -> Bool {
  held != nothing_held()
}

pub fn press(handling: Handling, action: Action, held: Held) -> Held {
  case is_sideways(action) {
    True ->
      Held(
        ..held,
        sideways: [
          #(action, int.to_float(handling.delayed_shift)),
          ..without(action, held.sideways)
        ],
      )
    False ->
      case action == SoftDrop {
        True -> Held(..held, down: Some(interval(handling.soft_drop_rate)))
        False -> held
      }
  }
}

/// Releasing one direction gives way to the other if that is still held, with
/// its delay starting over.
pub fn release(handling: Handling, action: Action, held: Held) -> Held {
  case is_sideways(action) {
    True ->
      Held(
        ..held,
        sideways: without(action, held.sideways)
          |> list.map(fn(pair) {
            #(pair.0, int.to_float(handling.delayed_shift))
          }),
      )
    False ->
      case action == SoftDrop {
        True -> Held(..held, down: None)
        False -> held
      }
  }
}

/// Let time pass, and find out which actions repeat.
pub fn advance(
  handling: Handling,
  elapsed: Float,
  held: Held,
) -> #(Held, List(Action)) {
  let #(sideways, slides) = case held.sideways {
    [#(action, wait), ..others] ->
      case handling.repeat_rate == 0 {
        True -> {
          // Instant: enough to cross the board, again and again in case blocked.
          let #(left, bursts) = countdown(50.0, wait -. elapsed, 0)
          let count = 9 * int.min(1, bursts)
          #([#(action, left), ..others], list.repeat(action, count))
        }
        False -> {
          let #(left, count) =
            countdown(int.to_float(handling.repeat_rate), wait -. elapsed, 0)
          #([#(action, left), ..others], list.repeat(action, count))
        }
      }
    [] -> #([], [])
  }

  let #(down, drops) = case held.down {
    Some(wait) -> {
      let #(left, count) =
        countdown(interval(handling.soft_drop_rate), wait -. elapsed, 0)
      #(Some(left), list.repeat(SoftDrop, count))
    }
    None -> #(None, [])
  }

  #(Held(sideways: sideways, down: down), list.append(slides, drops))
}

fn countdown(every: Float, left: Float, count: Int) -> #(Float, Int) {
  case left >. 0.0 {
    True -> #(left, count)
    False -> countdown(every, left +. every, count + 1)
  }
}

fn interval(ms: Int) -> Float {
  float.max(12.0, int.to_float(ms))
}

fn is_sideways(action: Action) -> Bool {
  action == MoveLeft || action == MoveRight
}

fn without(action: Action, items: List(#(Action, a))) -> List(#(Action, a)) {
  list.filter(items, fn(pair) { pair.0 != action })
}
