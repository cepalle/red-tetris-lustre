//// Settings & Controls modal dialog.

import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import red_tetris/model.{
  type Msg, type Panel, Closed, Open, PanelChanged, Rebinding, SettingsChanged,
}
import red_tetris/protocol.{
  type Action, HardDrop, Hold, MoveLeft, MoveRight, RotateClockwise,
  RotateCounterClockwise, RotateHalf, SoftDrop,
}
import red_tetris/settings.{type Settings, Boards, Settings, Spectrum}
import red_tetris/view/ui.{Cyan, Neutral, Red}

pub fn view(panel: Panel, prefs: Settings) -> Element(Msg) {
  case panel {
    Closed -> element.none()
    Open -> dialog(None, prefs)
    Rebinding(action) -> dialog(Some(action), prefs)
  }
}

fn backdrop_click(msg: Msg) -> attribute.Attribute(Msg) {
  event.on("click", {
    use cls <- decode.subfield(["target", "className"], decode.string)
    case cls == "backdrop" {
      True -> decode.success(msg)
      False -> decode.failure(msg, "not backdrop")
    }
  })
}

fn dialog(rebinding: Option(Action), prefs: Settings) -> Element(Msg) {
  let toggle = fn(on: Bool, change: fn(Bool) -> Settings, caption: String) {
    ui.checkbox(on, True, fn(v) { SettingsChanged(change(v)) }, caption)
  }
  html.div([attribute.class("backdrop"), backdrop_click(PanelChanged(Closed))], [
    html.div([attribute.class("panel stack dialog")], [
      html.div([attribute.class("spread")], [
        html.h2([attribute.class("arcade cyan-text")], [
          element.text("SETTINGS & CONTROLS"),
        ]),
        ui.small_button(Neutral, PanelChanged(Closed), "CLOSE"),
      ]),
      section("HANDLING (DAS / ARR / SDF)", [
        rate(
          "DAS (Auto-Shift Delay): " <> int.to_string(prefs.delayed_shift) <> " ms",
          prefs.delayed_shift,
          "60",
          "300",
          "5",
          fn(v) { Settings(..prefs, delayed_shift: v) },
        ),
        rate(
          "ARR (Auto-Repeat Rate): "
            <> case prefs.repeat_rate == 0 {
            True -> "INSTANT"
            False -> int.to_string(prefs.repeat_rate) <> " ms"
          },
          prefs.repeat_rate,
          "0",
          "80",
          "2",
          fn(v) { Settings(..prefs, repeat_rate: v) },
        ),
        rate(
          "SDF (Soft Drop Interval): "
            <> int.to_string(prefs.soft_drop_rate)
            <> " ms",
          prefs.soft_drop_rate,
          "15",
          "90",
          "5",
          fn(v) { Settings(..prefs, soft_drop_rate: v) },
        ),
      ]),
      section("AUDIO & VISUALS", [
        html.div([attribute.class("halves")], [
          toggle(prefs.music, fn(on) { Settings(..prefs, music: on) }, "Chiptune Music"),
          toggle(prefs.sound, fn(on) { Settings(..prefs, sound: on) }, "Sound FX"),
          toggle(prefs.ghost, fn(on) { Settings(..prefs, ghost: on) }, "Ghost Piece"),
          toggle(prefs.shake, fn(on) { Settings(..prefs, shake: on) }, "Screen Shake"),
          toggle(prefs.scanlines, fn(on) { Settings(..prefs, scanlines: on) }, "CRT Scanlines"),
          html.label([attribute.class("inline nowrap")], [
            element.text("Opponents:"),
            ui.choice(
              prefs.opponents,
              [#(Spectrum, "Red Spectrum"), #(Boards, "Color Boards")],
              True,
              fn(v) { SettingsChanged(Settings(..prefs, opponents: v)) },
            ),
          ]),
        ]),
        volume("Music Volume", prefs.music_volume, fn(v) {
          Settings(..prefs, music_volume: v)
        }),
        volume("SFX Volume", prefs.sound_volume, fn(v) {
          Settings(..prefs, sound_volume: v)
        }),
      ]),
      html.div([attribute.class("subpanel stack tight")], [
        html.div([attribute.class("spread")], [
          html.span([attribute.class("arcade heading gold-text")], [
            element.text("KEY BINDINGS"),
          ]),
          html.span([attribute.class("hint")], [
            element.text("Also active: X=CW, S/Shift=Hold"),
          ]),
        ]),
        html.div(
          [attribute.class("halves")],
          list.map(key_actions(), fn(pair) {
            key_binding(rebinding, prefs, pair.0, pair.1)
          }),
        ),
      ]),
      html.div([attribute.class("spread")], [
        ui.small_button(
          Neutral,
          SettingsChanged(settings.default_settings()),
          "RESET DEFAULTS",
        ),
        ui.button([], Cyan, PanelChanged(Closed), "DONE"),
      ]),
    ]),
  ])
}

fn section(title: String, content: List(Element(Msg))) -> Element(Msg) {
  html.div(
    [attribute.class("subpanel stack tight")],
    [
      html.div([attribute.class("arcade heading gold-text")], [
        element.text(title),
      ]),
      ..content
    ],
  )
}

fn rate(
  caption: String,
  current: Int,
  min: String,
  max: String,
  step: String,
  change: fn(Int) -> Settings,
) -> Element(Msg) {
  html.label([attribute.class("spread")], [
    html.span([], [element.text(caption)]),
    ui.slider(int.to_string(current), min, max, step, True, fn(raw) {
      let next = case int.parse(raw) {
        Ok(n) -> n
        Error(_) -> current
      }
      SettingsChanged(change(next))
    }),
  ])
}

fn volume(
  caption: String,
  current: Float,
  change: fn(Float) -> Settings,
) -> Element(Msg) {
  html.label([attribute.class("spread")], [
    html.span([], [
      element.text(
        caption <> ": " <> int.to_string(float.round(current *. 100.0)) <> "%",
      ),
    ]),
    ui.slider(float.to_string(current), "0", "1", "0.05", True, fn(raw) {
      let next = case float.parse(raw) {
        Ok(v) -> v
        Error(_) ->
          case int.parse(raw) {
            Ok(i) -> int.to_float(i)
            Error(_) -> current
          }
      }
      SettingsChanged(change(next))
    }),
  ])
}

fn key_binding(
  rebinding: Option(Action),
  prefs: Settings,
  action: Action,
  caption: String,
) -> Element(Msg) {
  html.div([attribute.class("key-binding")], [
    html.span([], [element.text(caption)]),
    case rebinding == Some(action) {
      True -> ui.small_button(Red, PanelChanged(Open), "PRESS KEY...")
      False ->
        ui.small_button(
          Neutral,
          PanelChanged(Rebinding(action)),
          settings.code_for(prefs, action),
        )
    },
  ])
}

fn key_actions() -> List(#(Action, String)) {
  [
    #(MoveLeft, "Move Left"),
    #(MoveRight, "Move Right"),
    #(SoftDrop, "Soft Drop"),
    #(HardDrop, "Hard Drop"),
    #(RotateClockwise, "Rotate CW"),
    #(RotateCounterClockwise, "Rotate CCW"),
    #(RotateHalf, "Rotate 180°"),
    #(Hold, "Hold Piece"),
  ]
}
