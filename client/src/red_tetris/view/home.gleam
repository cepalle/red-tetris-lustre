//// Home / lobby screen.

import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/result
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/event
import red_tetris/model.{
  type Form, type Model, type Msg, Form, FormChanged, FormSubmitted, Open,
  PanelChanged, ProblemDismissed, QuickPlay, RoomPicked,
}
import red_tetris/protocol.{type RoomSummary, Battle, Marathon, Sprint}
import red_tetris/view/board
import red_tetris/view/ui.{Cyan, Green, Neutral}

pub fn view(model: Model) -> Element(Msg) {
  html.div([attribute.class("home")], [
    marquee(),
    ui.problem(ProblemDismissed, model.problem),
    html.div([attribute.class("home-columns")], [
      html.div([attribute.class("panel stack")], [
        html.h2([attribute.class("arcade cyan-text")], [
          element.text("ENTER ARENA"),
        ]),
        entrance(model.form),
        quick_play(),
      ]),
      html.div([attribute.class("panel stack")], room_browser(model.rooms)),
    ]),
  ])
}

fn marquee() -> Element(Msg) {
  html.div([attribute.class("panel marquee")], [
    html.div([attribute.class("marquee-line")], [
      board.preview(13, Some("T")),
      html.h1([attribute.class("arcade")], [element.text("RED TETRIS LUSTRE")]),
      board.preview(13, Some("I")),
    ]),
    html.div([attribute.class("marquee-line")], [
      ui.badge("red", "LUSTRE + GLEAM"),
      ui.badge("blue", "SRS + T-SPIN + 7-BAG"),
      ui.badge("gold", "MULTIPLAYER & AI BOTS"),
      ui.small_button(Neutral, PanelChanged(Open), "⚙ SETTINGS"),
    ]),
  ])
}

fn entrance(fields: Form) -> Element(Msg) {
  let valid =
    result.is_ok(protocol.parse_name(fields.room))
    && result.is_ok(protocol.parse_name(fields.player))

  html.form(
    [
      attribute.class("stack tight"),
      event.on_submit(fn(_) { FormSubmitted }),
    ],
    [
      html.div([], [
        html.label([attribute.class("caption"), attribute.for("room")], [
          element.text("# ROOM NAME"),
        ]),
        html.input([
          attribute.id("room"),
          attribute.class("field"),
          attribute.maxlength(16),
          attribute.placeholder("arena"),
          attribute.value(fields.room),
          event.on_input(fn(room) { FormChanged(Form(..fields, room: room)) }),
        ]),
      ]),
      html.div([], [
        html.label([attribute.class("caption"), attribute.for("player")], [
          element.text("[ PLAYER NAME ]"),
        ]),
        html.input([
          attribute.id("player"),
          attribute.class("field"),
          attribute.maxlength(16),
          attribute.placeholder("Your handle (2-16 chars)"),
          attribute.autocomplete("nickname"),
          attribute.autofocus(True),
          attribute.value(fields.player),
          event.on_input(fn(player) {
            FormChanged(Form(..fields, player: player))
          }),
        ]),
      ]),
      ui.checkbox(
        fields.spectate,
        True,
        fn(spectate) { FormChanged(Form(..fields, spectate: spectate)) },
        "Join as Spectator (watch only)",
      ),
      case valid {
        True -> element.none()
        False ->
          html.p([attribute.class("hint warning")], [
            element.text("Names require 2–16 chars: letters, digits, "),
            html.code([], [element.text("_")]),
            element.text(" or "),
            html.code([], [element.text("-")]),
            element.text("."),
          ])
      },
      html.button(
        [
          attribute.type_("submit"),
          attribute.class("button red wide"),
          attribute.disabled(!valid),
        ],
        [
          element.text(case fields.spectate {
            True -> "WATCH ROOM"
            False -> "JOIN / CREATE ROOM"
          }),
        ],
      ),
    ],
  )
}

fn quick_play() -> Element(Msg) {
  html.div([attribute.class("subpanel stack tight")], [
    html.div([attribute.class("arcade heading gold-text")], [
      element.text("QUICK PLAY (INSTANT START)"),
    ]),
    html.div([attribute.class("thirds")], [
      ui.small_button(Cyan, QuickPlay(Battle), "SOLO VS BOT"),
      ui.small_button(Green, QuickPlay(Sprint), "SPRINT 40L"),
      ui.small_button(Neutral, QuickPlay(Marathon), "MARATHON"),
    ]),
  ])
}

fn room_browser(rooms: List(RoomSummary)) -> List(Element(Msg)) {
  [
    html.div([attribute.class("spread")], [
      html.h2([attribute.class("arcade red-text")], [
        element.text("ACTIVE ROOMS (" <> int.to_string(list.length(rooms)) <> ")"),
      ]),
      html.span([attribute.class("hint")], [element.text("LIVE")]),
    ]),
    case rooms {
      [] ->
        html.div([attribute.class("subpanel no-rooms")], [
          html.p([], [element.text("No active rooms right now.")]),
          html.p([], [
            element.text("Create one on the left or hit "),
            html.strong([], [element.text("SOLO VS BOT")]),
            element.text("!"),
          ]),
        ])
      _ ->
        keyed.div(
          [attribute.class("stack tight room-list")],
          list.map(rooms, fn(room) { #(room.name, listed_room(room)) }),
        )
    },
    html.p([attribute.class("hint bottom")], [
      element.text("Tip: Share direct URLs like "),
      html.code([], [element.text("/#arena[Player1]")]),
      element.text(" to jump straight into a room."),
    ]),
  ]
}

fn listed_room(room: RoomSummary) -> Element(Msg) {
  let busy = room.phase == "playing" || room.phase == "countdown"
  let bots = int.max(0, list.length(room.players) - room.humans)
  let counts = case bots > 0 {
    True ->
      int.to_string(room.humans) <> "H + " <> int.to_string(bots) <> "BOT"
    False -> int.to_string(room.humans) <> "H"
  }
  html.div([attribute.class("subpanel stack tight")], [
    html.div([attribute.class("spread")], [
      html.div([attribute.class("inline")], [
        html.span([attribute.class("arcade heading")], [
          element.text("#" <> room.name),
        ]),
        ui.badge("blue", protocol.mode_display_name(room.mode)),
        html.span(
          [attribute.classes([#("badge", True), #("red", busy), #("green", !busy)])],
          [element.text(room.phase)],
        ),
      ]),
      html.span([attribute.class("hint")], [element.text(counts)]),
    ]),
    html.div(
      [attribute.class("inline")],
      list.map(room.players, fn(name) {
        html.span([attribute.class("chip")], [element.text(name)])
      }),
    ),
    html.div([attribute.class("inline end")], [
      ui.small_button(Neutral, RoomPicked(room.name, True), "SPECTATE"),
      ui.small_button(Cyan, RoomPicked(room.name, False), "JOIN"),
    ]),
  ])
}
