//// The arcade look: small building blocks shared by every screen.

import gleam/int
import gleam/list
import gleam/option
import lustre/attribute.{type Attribute}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

pub type Look {
  Neutral
  Red
  Cyan
  Green
}

fn look_class(look: Look) -> String {
  case look {
    Neutral -> ""
    Red -> "red"
    Cyan -> "cyan"
    Green -> "green"
  }
}

pub fn button(
  attrs: List(Attribute(msg)),
  look: Look,
  msg: msg,
  caption: String,
) -> Element(msg) {
  let base = [
    attribute.type_("button"),
    attribute.class("button " <> look_class(look)),
    event.on_click(msg),
  ]
  html.button(list.append(base, attrs), [element.text(caption)])
}

pub fn small_button(
  look: Look,
  msg: msg,
  caption: String,
) -> Element(msg) {
  button([attribute.class("small")], look, msg, caption)
}

pub fn badge(kind: String, caption: String) -> Element(msg) {
  html.span([attribute.class("badge " <> kind)], [element.text(caption)])
}

pub fn checkbox(
  on: Bool,
  enabled: Bool,
  toggle: fn(Bool) -> msg,
  caption: String,
) -> Element(msg) {
  html.label([attribute.class("checkbox")], [
    html.input([
      attribute.type_("checkbox"),
      attribute.checked(on),
      attribute.disabled(!enabled),
      event.on_check(toggle),
    ]),
    element.text(caption),
  ])
}

/// A drop-down list for picking one of a few values.
pub fn choice(
  current: a,
  options: List(#(a, String)),
  enabled: Bool,
  pick: fn(a) -> msg,
) -> Element(msg) {
  let on_pick = fn(text: String) {
    let selected = case list.find(options, fn(pair) { pair.1 == text }) {
      Ok(#(val, _)) -> val
      Error(_) -> current
    }
    pick(selected)
  }
  html.select(
    [
      attribute.class("field"),
      attribute.disabled(!enabled),
      event.on_input(on_pick),
    ],
    list.map(options, fn(pair) {
      let #(candidate, caption) = pair
      html.option(
        [
          attribute.value(caption),
          attribute.selected(candidate == current),
        ],
        caption,
      )
    }),
  )
}

pub fn slider(
  value: String,
  min: String,
  max: String,
  step: String,
  enabled: Bool,
  slide: fn(String) -> msg,
) -> Element(msg) {
  html.input([
    attribute.type_("range"),
    attribute.min(min),
    attribute.max(max),
    attribute.step(step),
    attribute.value(value),
    attribute.disabled(!enabled),
    event.on_input(slide),
  ])
}

pub fn problem(dismiss: msg, message: option.Option(String)) -> Element(msg) {
  case message {
    option.Some(reason) ->
      html.div([attribute.class("problem panel")], [
        html.span([], [element.text("⚠ " <> reason)]),
        small_button(Neutral, dismiss, "OK"),
      ])
    option.None -> element.none()
  }
}

/// Milliseconds as mm:ss.t
pub fn duration(milliseconds: Int) -> String {
  let tenths = int.max(0, milliseconds) / 100
  let mins = tenths / 600
  let secs = { tenths / 10 } % 60
  let rem = tenths % 10
  pad2(mins) <> ":" <> pad2(secs) <> "." <> int.to_string(rem)
}

fn pad2(n: Int) -> String {
  case n < 10 {
    True -> "0" <> int.to_string(n)
    False -> int.to_string(n)
  }
}

fn pad3(n: Int) -> String {
  case n < 10 {
    True -> "00" <> int.to_string(n)
    False ->
      case n < 100 {
        True -> "0" <> int.to_string(n)
        False -> int.to_string(n)
      }
  }
}

/// A number with its thousands separated.
pub fn grouped(number: Int) -> String {
  case number < 1000 {
    True -> int.to_string(number)
    False -> grouped(number / 1000) <> "," <> pad3(number % 1000)
  }
}

