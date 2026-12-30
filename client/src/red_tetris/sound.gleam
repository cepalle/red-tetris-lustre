//// Every sound in the game, as data. The browser FFI only knows how to play a
//// `Tone` and how to loop a `Voice`.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/protocol.{
  type Action, type FxEvent, ClearEvent, GarbageEvent, HardDrop, HardDropEvent,
  Hold, KnockoutEvent, LevelUpEvent, MoveLeft, MoveRight, Perfect, SoftDrop,
  Spin, VictoryEvent,
}

pub type Tone {
  Tone(
    frequency: Float,
    glide_to: Option(Float),
    wave: String,
    volume: Float,
    /// In seconds.
    delay: Float,
    duration: Float,
  )
}

/// One instrument's part. Notes are pairs of a frequency (0 for a rest) and a
/// length in beats; `gate` is the fraction of that length that actually sounds.
pub type Voice {
  Voice(
    wave: String,
    volume: Float,
    gate: Float,
    notes: List(#(Float, Float)),
  )
}

fn tone(wave: String, volume: Float, duration: Float, frequency: Float) -> Tone {
  Tone(
    frequency: frequency,
    glide_to: None,
    wave: wave,
    volume: volume,
    delay: 0.0,
    duration: duration,
  )
}

fn glide(from: Tone, target: Float) -> Tone {
  Tone(..from, glide_to: Some(target))
}

fn arpeggio(
  gap: Float,
  instrument: fn(Float) -> Tone,
  frequencies: List(Float),
) -> List(Tone) {
  list.index_map(frequencies, fn(freq, idx) {
    let note = instrument(freq)
    Tone(..note, delay: int.to_float(idx) *. gap)
  })
}

pub fn scaled(factor: Float, tones: List(Tone)) -> List(Tone) {
  list.map(tones, fn(t) { Tone(..t, volume: t.volume *. factor) })
}

pub fn for_action(action: Action) -> List(Tone) {
  case action {
    MoveLeft | MoveRight -> [tone("square", 0.14, 0.035, 260.0) |> glide(290.0)]
    SoftDrop -> [tone("triangle", 0.08, 0.025, 170.0)]
    HardDrop -> [tone("sawtooth", 0.25, 0.075, 190.0) |> glide(75.0)]
    Hold -> arpeggio(0.045, tone("square", 0.18, 0.05, _), [330.0, 495.0])
    _ -> [tone("triangle", 0.18, 0.055, 440.0) |> glide(580.0)]
  }
}

pub fn for_fx(fx: FxEvent) -> List(Tone) {
  case fx {
    ClearEvent(_, style, _, lines, combo, _, _) ->
      case style {
        Spin ->
          arpeggio(
            0.04,
            tone("sawtooth", 0.22, 0.09, _),
            [587.33, 739.99, 880.0, 1174.66],
          )
        Perfect ->
          arpeggio(
            0.06,
            tone("square", 0.28, 0.14, _),
            [523.25, 659.25, 783.99, 1046.5, 1318.5],
          )
        _ -> {
          let mult = float.min(1.6, 1.0 +. int.to_float(combo) *. 0.08)
          chord_for(lines)
          |> list.map(fn(f) { f *. mult })
          |> arpeggio(0.055, tone("square", 0.24, 0.11, _), _)
        }
      }
    HardDropEvent -> []
    GarbageEvent(_) -> [tone("sawtooth", 0.26, 0.14, 140.0) |> glide(58.0)]
    LevelUpEvent(_) ->
      arpeggio(
        0.05,
        tone("triangle", 0.22, 0.08, _),
        [440.0, 554.37, 659.25, 880.0],
      )
    KnockoutEvent(_) ->
      arpeggio(
        0.1,
        tone("sawtooth", 0.25, 0.16, _),
        [392.0, 349.23, 311.13, 261.63],
      )
    VictoryEvent(_) ->
      arpeggio(
        0.09,
        tone("square", 0.26, 0.14, _),
        [523.25, 659.25, 783.99, 1046.5, 783.99, 1046.5],
      )
  }
}

fn chord_for(lines: Int) -> List(Float) {
  case lines {
    1 -> [392.0, 523.25]
    2 -> [440.0, 659.25]
    3 -> [493.88, 659.25, 880.0]
    _ -> [523.25, 659.25, 783.99, 1046.5]
  }
}

pub fn countdown() -> List(Tone) {
  [tone("square", 0.24, 0.1, 440.0)]
}

pub fn go() -> List(Tone) {
  [tone("square", 0.24, 0.22, 880.0)]
}

/// The tune everybody knows, for two voices.
pub fn korobeiniki() -> List(Voice) {
  [
    Voice(wave: "square", volume: 0.12, gate: 0.86, notes: lead()),
    Voice(wave: "triangle", volume: 0.16, gate: 0.78, notes: bass()),
  ]
}

fn lead() -> List(#(Float, Float)) {
  let a4 = 440.0
  let b4 = 493.88
  let c5 = 523.25
  let d5 = 587.33
  let e5 = 659.25
  let f5 = 698.46
  let g5 = 783.99
  let a5 = 880.0
  let rest = 0.0
  [
    #(e5, 1.0),
    #(b4, 0.5),
    #(c5, 0.5),
    #(d5, 1.0),
    #(c5, 0.5),
    #(b4, 0.5),
    #(a4, 1.0),
    #(a4, 0.5),
    #(c5, 0.5),
    #(e5, 1.0),
    #(d5, 0.5),
    #(c5, 0.5),
    #(b4, 1.5),
    #(c5, 0.5),
    #(d5, 1.0),
    #(e5, 1.0),
    #(c5, 1.0),
    #(a4, 1.0),
    #(a4, 2.0),
    #(rest, 0.5),
    #(d5, 1.0),
    #(f5, 0.5),
    #(a5, 1.0),
    #(g5, 0.5),
    #(f5, 0.5),
    #(e5, 1.5),
    #(c5, 0.5),
    #(e5, 1.0),
    #(d5, 0.5),
    #(c5, 0.5),
    #(b4, 1.0),
    #(b4, 0.5),
    #(c5, 0.5),
    #(d5, 1.0),
    #(e5, 1.0),
    #(c5, 1.0),
    #(a4, 1.0),
    #(a4, 2.0),
  ]
}

fn bass() -> List(#(Float, Float)) {
  let half = fn(root: Float) {
    [#(root, 0.5), #(root *. 2.0, 0.5), #(root, 0.5), #(root *. 2.0, 0.5)]
  }
  let a2 = 110.0
  let c3 = 130.81
  let d3 = 146.83
  let e3 = 164.81
  [e3, e3, a2, a2, e3, a2, d3]
  |> list.flat_map(half)
  |> list.append(list.take(half(c3), 2))
  |> list.append(list.take(half(a2), 2))
  |> list.append(list.flat_map([e3, a2, e3, a2], half))
}
