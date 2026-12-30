//// Personal preferences, kept in the browser.

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import red_tetris/protocol.{
  type Action, HardDrop, Hold, MoveLeft, MoveRight, RotateClockwise,
  RotateCounterClockwise, RotateHalf, SoftDrop,
}

pub type OpponentView {
  Spectrum
  Boards
}

pub type Settings {
  Settings(
    delayed_shift: Int,
    repeat_rate: Int,
    soft_drop_rate: Int,
    ghost: Bool,
    opponents: OpponentView,
    scanlines: Bool,
    shake: Bool,
    music: Bool,
    sound: Bool,
    music_volume: Float,
    sound_volume: Float,
    keys: List(#(Action, String)),
  )
}

pub fn default_settings() -> Settings {
  Settings(
    delayed_shift: 145,
    repeat_rate: 32,
    soft_drop_rate: 30,
    ghost: True,
    opponents: Spectrum,
    scanlines: False,
    shake: True,
    music: True,
    sound: True,
    music_volume: 0.35,
    sound_volume: 0.65,
    keys: [
      #(MoveLeft, "ArrowLeft"),
      #(MoveRight, "ArrowRight"),
      #(SoftDrop, "ArrowDown"),
      #(HardDrop, "Space"),
      #(RotateClockwise, "ArrowUp"),
      #(RotateCounterClockwise, "KeyZ"),
      #(RotateHalf, "KeyA"),
      #(Hold, "KeyC"),
    ],
  )
}

/// Alternatives that always work, unless bound to something else.
const extra_keys = [
  #(RotateClockwise, "KeyX"),
  #(Hold, "KeyS"),
  #(Hold, "ShiftLeft"),
]

pub fn action_for(settings: Settings, code: String) -> Option(Action) {
  let all = list.append(settings.keys, extra_keys)
  case list.find(all, fn(pair) { pair.1 == code }) {
    Ok(#(action, _)) -> Some(action)
    Error(_) -> None
  }
}

/// Every key that does something in the game.
pub fn codes(settings: Settings) -> List(String) {
  list.append(settings.keys, extra_keys)
  |> list.map(fn(pair) { pair.1 })
}

pub fn code_for(settings: Settings, action: Action) -> String {
  case list.find(settings.keys, fn(pair) { pair.0 == action }) {
    Ok(#(_, code)) -> code
    Error(_) -> ""
  }
}

/// Bind a key to an action. If another action had that key, the two swap, so
/// that nothing is ever left without a key.
pub fn bind(settings: Settings, action: Action, code: String) -> Settings {
  let previous = code_for(settings, action)
  let next_keys =
    list.map(settings.keys, fn(pair) {
      let #(candidate, bound) = pair
      case candidate == action {
        True -> #(candidate, code)
        False ->
          case bound == code {
            True -> #(candidate, previous)
            False -> #(candidate, bound)
          }
      }
    })
  Settings(..settings, keys: next_keys)
}

pub fn key_field(action: Action) -> String {
  case action {
    MoveLeft -> "keyLeft"
    MoveRight -> "keyRight"
    SoftDrop -> "keySoftDrop"
    HardDrop -> "keyHardDrop"
    RotateClockwise -> "keyClockwise"
    RotateCounterClockwise -> "keyCounterClockwise"
    RotateHalf -> "keyHalfTurn"
    Hold -> "keyHold"
  }
}

pub fn encode_to_json(settings: Settings) -> String {
  let base = [
    #("delayedShift", json.int(settings.delayed_shift)),
    #("repeatRate", json.int(settings.repeat_rate)),
    #("softDropRate", json.int(settings.soft_drop_rate)),
    #("ghost", json.bool(settings.ghost)),
    #("boards", json.bool(settings.opponents == Boards)),
    #("scanlines", json.bool(settings.scanlines)),
    #("shake", json.bool(settings.shake)),
    #("music", json.bool(settings.music)),
    #("sound", json.bool(settings.sound)),
    #("musicVolume", json.float(settings.music_volume)),
    #("soundVolume", json.float(settings.sound_volume)),
  ]
  let key_entries =
    list.map(settings.keys, fn(pair) {
      #(key_field(pair.0), json.string(pair.1))
    })
  json.object(list.append(base, key_entries))
  |> json.to_string
}

fn number_decoder() -> decode.Decoder(Float) {
  decode.one_of(decode.float, or: [decode.int |> decode.map(int.to_float)])
}

fn field_or(
  name: String,
  inner: decode.Decoder(a),
  fallback: a,
) -> decode.Decoder(a) {
  decode.optional_field(
    name,
    fallback,
    decode.one_of(inner, or: [decode.success(fallback)]),
    decode.success,
  )
}

/// Never fails: anything missing or unreadable gets its default.
pub fn from_json_string(raw: String) -> Settings {
  let d = default_settings()
  let decoder = {
    use delayed_shift <- decode.then(field_or(
      "delayedShift",
      decode.int,
      d.delayed_shift,
    ))
    use repeat_rate <- decode.then(field_or(
      "repeatRate",
      decode.int,
      d.repeat_rate,
    ))
    use soft_drop_rate <- decode.then(field_or(
      "softDropRate",
      decode.int,
      d.soft_drop_rate,
    ))
    use ghost <- decode.then(field_or("ghost", decode.bool, d.ghost))
    use boards <- decode.then(field_or("boards", decode.bool, False))
    use scanlines <- decode.then(field_or(
      "scanlines",
      decode.bool,
      d.scanlines,
    ))
    use shake <- decode.then(field_or("shake", decode.bool, d.shake))
    use music <- decode.then(field_or("music", decode.bool, d.music))
    use sound <- decode.then(field_or("sound", decode.bool, d.sound))
    use music_volume <- decode.then(field_or(
      "musicVolume",
      number_decoder(),
      d.music_volume,
    ))
    use sound_volume <- decode.then(field_or(
      "soundVolume",
      number_decoder(),
      d.sound_volume,
    ))
    use k_left <- decode.then(field_or(
      key_field(MoveLeft),
      decode.string,
      code_for(d, MoveLeft),
    ))
    use k_right <- decode.then(field_or(
      key_field(MoveRight),
      decode.string,
      code_for(d, MoveRight),
    ))
    use k_down <- decode.then(field_or(
      key_field(SoftDrop),
      decode.string,
      code_for(d, SoftDrop),
    ))
    use k_drop <- decode.then(field_or(
      key_field(HardDrop),
      decode.string,
      code_for(d, HardDrop),
    ))
    use k_cw <- decode.then(field_or(
      key_field(RotateClockwise),
      decode.string,
      code_for(d, RotateClockwise),
    ))
    use k_ccw <- decode.then(field_or(
      key_field(RotateCounterClockwise),
      decode.string,
      code_for(d, RotateCounterClockwise),
    ))
    use k_180 <- decode.then(field_or(
      key_field(RotateHalf),
      decode.string,
      code_for(d, RotateHalf),
    ))
    use k_hold <- decode.then(field_or(
      key_field(Hold),
      decode.string,
      code_for(d, Hold),
    ))
    decode.success(Settings(
      delayed_shift: delayed_shift,
      repeat_rate: repeat_rate,
      soft_drop_rate: soft_drop_rate,
      ghost: ghost,
      opponents: case boards {
        True -> Boards
        False -> Spectrum
      },
      scanlines: scanlines,
      shake: shake,
      music: music,
      sound: sound,
      music_volume: music_volume,
      sound_volume: sound_volume,
      keys: [
        #(MoveLeft, k_left),
        #(MoveRight, k_right),
        #(SoftDrop, k_down),
        #(HardDrop, k_drop),
        #(RotateClockwise, k_cw),
        #(RotateCounterClockwise, k_ccw),
        #(RotateHalf, k_180),
        #(Hold, k_hold),
      ],
    ))
  }
  case json.parse(raw, decoder) {
    Ok(settings) -> settings
    Error(_) -> d
  }
}
