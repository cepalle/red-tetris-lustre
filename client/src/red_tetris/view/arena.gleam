//// Inside a room: player board in the middle, hold/telemetry/chat on the left,
//// opponents and room controls on the right.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/element/svg
import lustre/event
import red_tetris/board_view
import red_tetris/effects.{type Callout, type Effects, type Particle}
import red_tetris/model.{
  type Model, type Msg, type Visit, Ask, AskAll, DraftChanged, DraftSubmitted,
  InviteCopied, Open, PanelChanged, Perform, ProblemDismissed, SettingsChanged,
}
import red_tetris/protocol.{
  type ChatLine, type GameView, type PlayerState, type PlayerStatus,
  type RoomState, AddBot, Battle, Chat, CountdownPhase, Easy, Everyone,
  FinishedPhase, Hard, HardDrop, Hold, Holes, InPlay, Indestructible, Kick,
  Leader, Leave, LobbyPhase, Lost, Marathon, Master, Medium, MoveLeft,
  MoveRight, Off, OptionsPatch, PlayingPhase, Random, RotateClockwise,
  RotateCounterClockwise, SetOptions, SoftDrop, Spectating, Sprint, Start,
  ToggleSpectate, Won,
}
import red_tetris/settings.{type OpponentView, type Settings, Boards, Settings, Spectrum}
import red_tetris/view/board
import red_tetris/view/ui.{Cyan, Neutral, Red}

pub const chat_input_id = "chat-input"

pub const chat_log_id = "chat-log"

pub fn view(model: Model, visit: Visit) -> Element(Msg) {
  let pair = case visit.state {
    Some(room) ->
      case model.self_player(visit.me, room) {
        Some(me) -> Some(#(room, me))
        None -> None
      }
    None -> None
  }
  case pair {
    Some(#(room, me)) ->
      html.div([attribute.class("arena")], [
        top_bar(model, room),
        ui.problem(ProblemDismissed, model.problem),
        html.div([attribute.class("arena-columns")], [
          html.aside([attribute.class("side stack")], [
            hold_box(model.settings, me),
            telemetry(room, me),
            comms(visit.chat, model.draft),
          ]),
          stage(model, room, me),
          html.aside([attribute.class("side stack")], [
            opponents(
              model.settings,
              room.rows,
              list.filter(room.players, fn(p) { p.id != me.id }),
            ),
            controls(room, me),
          ]),
        ]),
      ])
    None ->
      html.div([attribute.class("offline panel arcade")], [
        element.text("LOADING ROOM..."),
      ])
  }
}

fn top_bar(model: Model, room: RoomState) -> Element(Msg) {
  let prefs = model.settings
  let toggle = fn(on: Bool, look: ui.Look, caption: String, changed: Settings) {
    ui.small_button(
      case on {
        True -> look
        False -> Neutral
      },
      SettingsChanged(changed),
      caption,
    )
  }
  let on_off = fn(on: Bool) {
    case on {
      True -> "ON"
      False -> "OFF"
    }
  }
  html.header([attribute.class("panel spread top-bar")], [
    html.div([attribute.class("inline")], [
      ui.small_button(Neutral, Ask(Leave), "← LOBBY"),
      html.span([attribute.class("arcade red-text")], [
        element.text("#" <> room.name),
      ]),
      ui.small_button(
        Neutral,
        InviteCopied,
        case model.copied {
          True -> "COPIED!"
          False -> "INVITE LINK"
        },
      ),
      ui.badge("blue", protocol.mode_display_name(room.options.mode)),
      html.span([attribute.class("hint clock")], [
        element.text(ui.duration(room.elapsed)),
      ]),
    ]),
    html.div([attribute.class("inline")], [
      toggle(
        prefs.music,
        Cyan,
        "MUSIC: " <> on_off(prefs.music),
        Settings(..prefs, music: !prefs.music),
      ),
      toggle(
        prefs.sound,
        Cyan,
        "SFX: " <> on_off(prefs.sound),
        Settings(..prefs, sound: !prefs.sound),
      ),
      toggle(
        prefs.scanlines,
        Red,
        "CRT",
        Settings(..prefs, scanlines: !prefs.scanlines),
      ),
      ui.small_button(Neutral, PanelChanged(Open), "⚙ SETTINGS"),
    ]),
  ])
}

fn hold_box(prefs: Settings, me: PlayerState) -> Element(Msg) {
  let dimmed = case me.game {
    Some(g) -> !g.can_hold
    None -> False
  }
  let held = case me.game {
    Some(g) -> g.hold
    None -> None
  }
  html.div([attribute.class("panel stack tight")], [
    html.div([attribute.class("spread")], [
      html.span([attribute.class("arcade heading cyan-text")], [
        element.text("HOLD"),
      ]),
      html.span([attribute.class("hint")], [
        element.text(settings.code_for(prefs, Hold)),
      ]),
    ]),
    html.div(
      [attribute.classes([#("subpanel piece-box", True), #("dimmed", dimmed)])],
      [board.preview(16, held)],
    ),
  ])
}

fn telemetry(room: RoomState, me: PlayerState) -> Element(Msg) {
  let score = case me.game {
    Some(g) -> g.score
    None -> 0
  }
  let level = case me.game {
    Some(g) -> g.level
    None -> room.options.start_level
  }
  let lines = case me.game {
    Some(g) -> g.lines
    None -> 0
  }
  let pps = case me.game {
    Some(g) -> g.pieces_per_second
    None -> 0.0
  }
  let apm = case me.game {
    Some(g) -> g.attack_per_minute
    None -> 0.0
  }
  let combo = case me.game {
    Some(g) -> g.combo
    None -> 0
  }
  let b2b = case me.game {
    Some(g) -> g.back_to_back
    None -> False
  }
  let line = fn(caption: String, content: String) {
    [
      html.span([attribute.class("caption")], [element.text(caption)]),
      html.strong([], [element.text(content)]),
    ]
  }
  let third_line = case room.options.mode == Sprint {
    True -> line("LEFT", int.to_string(int.max(0, 40 - lines)))
    False -> line("LINES", int.to_string(lines))
  }
  html.div([attribute.class("panel stack tight")], [
    html.span([attribute.class("arcade heading gold-text")], [
      element.text("TELEMETRY"),
    ]),
    html.div(
      [attribute.class("telemetry")],
      list.flatten([
        line("SCORE", ui.grouped(score)),
        line("LEVEL", int.to_string(level)),
        third_line,
        line("PPS / APM", fixed1(pps) <> " / " <> fixed0(apm)),
        line("WINS", int.to_string(me.wins)),
      ]),
    ),
    case combo > 0 || b2b {
      True ->
        html.div([attribute.class("inline")], [
          case combo > 0 {
            True -> ui.badge("gold", "COMBO x" <> int.to_string(combo))
            False -> element.none()
          },
          case b2b {
            True -> ui.badge("blue", "BACK-TO-BACK")
            False -> element.none()
          },
        ])
      False -> element.none()
    },
  ])
}

fn fixed0(number: Float) -> String {
  int.to_string(float.round(number))
}

fn fixed1(number: Float) -> String {
  let tenths = float.round(number *. 10.0)
  int.to_string(tenths / 10) <> "." <> int.to_string(int.absolute_value(tenths % 10))
}

fn comms(chat: List(ChatLine), draft: String) -> Element(Msg) {
  html.div([attribute.class("panel stack tight")], [
    html.span([attribute.class("arcade heading")], [element.text("COMMS")]),
    keyed.div(
      [attribute.class("subpanel chat-log"), attribute.id(chat_log_id)],
      list.map(chat, fn(line) { #(int.to_string(line.id), chat_line(line)) }),
    ),
    html.div(
      [attribute.class("inline reactions")],
      list.map(["GG!", "NICE!", "OOPS!", "REMATCH!"], fn(pill) {
        ui.small_button(Neutral, Ask(Chat(pill)), pill)
      }),
    ),
    html.form(
      [
        attribute.class("inline nowrap"),
        event.on_submit(fn(_) { DraftSubmitted }),
      ],
      [
        html.input([
          attribute.id(chat_input_id),
          attribute.class("field"),
          attribute.maxlength(140),
          attribute.placeholder("Message..."),
          attribute.value(draft),
          event.on_input(DraftChanged),
        ]),
        html.button([attribute.type_("submit"), attribute.class("button small")], [
          element.text("SEND"),
        ]),
      ],
    ),
  ])
}

fn chat_line(line: ChatLine) -> Element(msg) {
  case line.sender {
    Some(sender) ->
      html.div([], [
        html.strong([], [element.text(sender <> ": ")]),
        element.text(line.text),
      ])
    None ->
      html.div([attribute.class("announcement")], [
        html.em([], [element.text("* " <> line.text)]),
      ])
  }
}

fn stage(model: Model, room: RoomState, me: PlayerState) -> Element(Msg) {
  let by_h = int.clamp({ model.window.height - 195 } / room.rows, 16, 27)
  let by_w = int.max(12, { model.window.width - 180 } / 10)
  let square_size = int.min(by_h, by_w)

  let rows = case me.game {
    Some(g) -> board_view.colored(model.settings.ghost, g)
    None -> board_view.empty(room.rows)
  }

  let in_danger =
    me.status == InPlay && stack_height(me.game) >= room.rows - 5

  html.section([attribute.class("centre")], [
    garbage_meter(square_size * room.rows, square_size, me.game),
    html.div([attribute.class("stack tight centred")], [
      html.div(
        [
          attribute.classes([
            #("frame", True),
            #("won", me.status == Won),
            #("lost", me.status == Lost),
            #("danger", in_danger),
            #(
              "shake",
              model.effects.shakes > 0 && model.effects.shakes % 2 == 0,
            ),
            #("shake-again", model.effects.shakes % 2 == 1),
          ]),
        ],
        [
          board.grid(square_size, rows),
          fireworks(room.rows, model.effects),
          overlay(room, me),
        ],
      ),
      nameplate(me),
      touch_controls(),
    ]),
    queue(case me.game {
      Some(g) -> g.next
      None -> ""
    }),
  ])
}

fn stack_height(game: Option(GameView)) -> Int {
  case game {
    Some(g) -> list.fold(g.spectrum, 0, int.max)
    None -> 0
  }
}

fn garbage_meter(
  height: Int,
  square_size: Int,
  game: Option(GameView),
) -> Element(msg) {
  let pips = case game {
    Some(g) ->
      list.flat_map(g.incoming, fn(attack) {
        list.repeat(attack.delay <= 120, attack.lines)
      })
    None -> []
  }
  html.div(
    [
      attribute.class("garbage-meter"),
      attribute.style("height", int.to_string(height + 8) <> "px"),
      attribute.title(
        "Incoming garbage: " <> int.to_string(list.length(pips)) <> " lines",
      ),
    ],
    list.map(pips, fn(imminent) {
      html.div(
        [
          attribute.classes([#("pip", True), #("imminent", imminent)]),
          attribute.style("height", int.to_string(square_size - 2) <> "px"),
        ],
        [],
      )
    }),
  )
}

fn fireworks(rows: Int, fx: Effects) -> Element(msg) {
  html.div([attribute.class("effects")], [
    svg.svg(
      [attribute.attribute("viewBox", "0 0 10 " <> int.to_string(rows))],
      list.map(fx.particles, particle),
    ),
    keyed.div(
      [attribute.class("callouts")],
      list.map(fx.callouts, fn(c) { #(int.to_string(c.id), callout(c)) }),
    ),
  ])
}

fn particle(p: Particle) -> Element(msg) {
  svg.rect([
    attribute.attribute("x", float.to_string(p.x)),
    attribute.attribute("y", float.to_string(p.y)),
    attribute.attribute("width", float.to_string(p.size)),
    attribute.attribute("height", float.to_string(p.size)),
    attribute.attribute("fill", p.color),
    attribute.attribute(
      "opacity",
      float.to_string(float.max(0.0, 1.0 -. p.age /. p.lifetime)),
    ),
  ])
}

fn callout(c: Callout) -> Element(msg) {
  html.div([attribute.class("callout arcade")], [
    html.div([attribute.style("color", c.color)], [element.text(c.title)]),
    case c.details {
      [] -> element.none()
      _ ->
        html.div([attribute.class("details")], [
          element.text(string.join(c.details, " · ")),
        ])
    },
  ])
}

fn overlay(room: RoomState, me: PlayerState) -> Element(Msg) {
  let cover = fn(children) { html.div([attribute.class("overlay")], children) }
  let heading = fn(color: String, caption: String) {
    html.div([attribute.class("arcade " <> color)], [element.text(caption)])
  }
  let start_button = fn(caption: String) {
    case me.host && has_players(room) {
      True -> ui.button([], Red, AskAll([Start]), caption)
      False -> element.none()
    }
  }
  case protocol.phase_view(room), me.status {
    CountdownPhase(value), _ ->
      cover([
        html.div([attribute.class("arcade countdown")], [
          element.text(int.to_string(value)),
        ]),
        html.div([attribute.class("arcade heading")], [
          element.text("GET READY!"),
        ]),
      ])
    LobbyPhase, status ->
      cover([
        heading(
          "cyan-text",
          case status == Spectating {
            True -> "SPECTATOR MODE"
            False -> "READY IN LOBBY"
          },
        ),
        html.div([], [
          element.text(case me.host {
            True ->
              "Configure options or add bots on the right, then press PLAY!"
            False -> "Waiting for the room host to start the match..."
          }),
        ]),
        start_button("PLAY!"),
      ])
    FinishedPhase(winner), status ->
      cover([
        heading(
          case status == Won {
            True -> "big green-text"
            False -> "big gold-text"
          },
          case winner, status {
            Some(name), _ -> name <> " WINS!"
            None, Lost -> "GAME OVER"
            _, _ -> "MATCH COMPLETE"
          },
        ),
        case me.game {
          Some(g) ->
            html.div([], [
              element.text("Score: "),
              html.strong([], [element.text(ui.grouped(g.score))]),
              element.text(" · Lines: "),
              html.strong([], [element.text(int.to_string(g.lines))]),
              element.text(" · Time: "),
              html.strong([], [
                element.text(
                  ui.duration(option.unwrap(g.finished_at, room.elapsed)),
                ),
              ]),
            ])
          None -> element.none()
        },
        start_button("PLAY AGAIN!"),
      ])
    PlayingPhase, InPlay -> element.none()
    PlayingPhase, Lost ->
      cover([
        heading("big red-text", "KNOCKED OUT"),
        html.div([], [element.text("Watching remaining players...")]),
      ])
    PlayingPhase, _ ->
      cover([heading("purple-text", "SPECTATING MATCH")])
  }
}

fn has_players(room: RoomState) -> Bool {
  list.any(room.players, fn(p) { p.status != Spectating })
}

fn nameplate(me: PlayerState) -> Element(msg) {
  html.div([attribute.class("inline")], [
    html.span([attribute.class("arcade heading")], [element.text(me.name)]),
    host_badge(me),
    status_badge("VIEWER", me.status),
  ])
}

fn host_badge(player: PlayerState) -> Element(msg) {
  case player.host {
    True -> ui.badge("gold", "HOST")
    False -> element.none()
  }
}

fn status_badge(spectator: String, status: PlayerStatus) -> Element(msg) {
  case status {
    Won -> ui.badge("green", "WIN")
    Lost -> ui.badge("red", "KO")
    Spectating -> ui.badge("purple", spectator)
    _ -> element.none()
  }
}

fn touch_controls() -> Element(Msg) {
  let key = fn(look, action, caption) {
    ui.small_button(look, Perform(action), caption)
  }
  html.div([attribute.class("touch-controls")], [
    key(Neutral, MoveLeft, "◀"),
    key(Neutral, SoftDrop, "▼"),
    key(Neutral, MoveRight, "▶"),
    key(Cyan, RotateClockwise, "↻"),
    key(Neutral, RotateCounterClockwise, "↺"),
    key(Neutral, Hold, "HOLD"),
    key(Red, HardDrop, "HARD DROP"),
  ])
}

fn queue(next: String) -> Element(msg) {
  let slots = case string.is_empty(next) {
    True -> list.repeat(None, 5)
    False -> string.to_graphemes(next) |> list.map(Some)
  }
  html.div(
    [attribute.class("panel stack tight queue")],
    [
      html.span([attribute.class("arcade heading cyan-text")], [
        element.text("NEXT"),
      ]),
      ..list.index_map(slots, fn(piece, idx) {
        let sz = case idx == 0 {
          True -> 15
          False -> 12
        }
        html.div([attribute.class("subpanel piece-box")], [
          board.preview(sz, piece),
        ])
      })
    ],
  )
}

fn opponents(
  prefs: Settings,
  rows: Int,
  players: List(PlayerState),
) -> Element(Msg) {
  case players {
    [] -> element.none()
    _ -> {
      let pick = fn(look: ui.Look, opp_view: OpponentView, caption: String) {
        ui.small_button(
          case prefs.opponents == opp_view {
            True -> look
            False -> Neutral
          },
          SettingsChanged(Settings(..prefs, opponents: opp_view)),
          caption,
        )
      }
      let sz = case list.length(players) > 4 {
        True -> 7
        False -> 9
      }
      html.div([attribute.class("panel stack tight")], [
        html.div([attribute.class("spread")], [
          html.span([attribute.class("arcade heading red-text")], [
            element.text(
              "OPPONENTS (" <> int.to_string(list.length(players)) <> ")",
            ),
          ]),
          html.div([attribute.class("inline")], [
            pick(Red, Spectrum, "RED SPECTRUM"),
            pick(Cyan, Boards, "COLOR BOARDS"),
          ]),
        ]),
        keyed.div(
          [attribute.class("opponents")],
          list.map(players, fn(p) {
            #(p.id, opponent(sz, prefs.opponents, rows, p))
          }),
        ),
      ])
    }
  }
}

fn opponent(
  square_size: Int,
  opp_view: OpponentView,
  rows: Int,
  player: PlayerState,
) -> Element(msg) {
  let grid_rows = case player.game, opp_view {
    Some(g), Spectrum -> board_view.silhouette(g)
    Some(g), Boards -> board_view.colored(False, g)
    None, _ -> board_view.empty(rows)
  }
  let score = case player.game {
    Some(g) -> int.to_string(g.score)
    None -> "0"
  }
  let lines = case player.game {
    Some(g) -> int.to_string(g.lines)
    None -> "0"
  }
  let incoming = case player.game {
    Some(g) -> list.fold(g.incoming, 0, fn(acc, a) { acc + a.lines })
    None -> 0
  }
  html.div(
    [
      attribute.classes([
        #("subpanel stack tight centred", True),
        #("faded", player.status == Lost),
      ]),
    ],
    [
      html.div([attribute.class("inline")], [
        html.strong([], [element.text(player.name)]),
        bot_badge(player),
        host_badge(player),
        status_badge("VIEW", player.status),
      ]),
      html.div(
        [
          attribute.classes([
            #("frame", True),
            #("won", player.status == Won),
            #("lost", player.status == Lost),
          ]),
        ],
        [board.grid(square_size, grid_rows)],
      ),
      html.div([attribute.class("spread wide hint")], [
        html.span([], [element.text("SCR " <> score)]),
        html.span([], [element.text("L " <> lines)]),
      ]),
      case incoming > 0 {
        True ->
          html.strong([attribute.class("red-text hint")], [
            element.text("⚠ +" <> int.to_string(incoming) <> " INCOMING"),
          ])
        False -> element.none()
      },
    ],
  )
}

fn bot_badge(player: PlayerState) -> Element(msg) {
  case player.bot {
    Some(diff) -> ui.badge("blue", protocol.difficulty_display_name(diff))
    None -> element.none()
  }
}

fn controls(room: RoomState, me: PlayerState) -> Element(Msg) {
  let idle = case protocol.phase_view(room) {
    LobbyPhase | FinishedPhase(_) -> True
    _ -> False
  }
  let may_change = me.host && idle
  let empty = protocol.empty_options_patch()
  let patch = fn(p) { Ask(SetOptions(p)) }

  html.div([attribute.class("panel stack tight")], [
    html.div([attribute.class("spread")], [
      html.span([attribute.class("arcade heading gold-text")], [
        element.text(
          "ROOM CONTROLS (" <> int.to_string(list.length(room.players)) <> ")",
        ),
      ]),
      case idle {
        True ->
          ui.small_button(
            Neutral,
            Ask(ToggleSpectate),
            case me.status == Spectating {
              True -> "SWITCH TO PLAYER"
              False -> "GO SPECTATOR"
            },
          )
        False -> element.none()
      },
    ]),
    html.div([attribute.class("subpanel stack tight")], [
      html.div([attribute.class("halves")], [
        html.label([attribute.class("stack caption")], [
          element.text("MODE"),
          ui.choice(
            room.options.mode,
            [
              #(Battle, "Battle Royale"),
              #(Sprint, "Sprint 40L"),
              #(Marathon, "Marathon"),
            ],
            may_change,
            fn(m) { patch(OptionsPatch(..empty, mode: Some(m))) },
          ),
        ]),
        html.label([attribute.class("stack caption")], [
          element.text(
            "START LVL (" <> int.to_string(room.options.start_level) <> ")",
          ),
          ui.slider(
            int.to_string(room.options.start_level),
            "1",
            "15",
            "1",
            may_change,
            fn(raw) {
              let lvl = case int.parse(raw) {
                Ok(n) -> n
                Error(_) -> room.options.start_level
              }
              patch(OptionsPatch(..empty, start_level: Some(lvl)))
            },
          ),
        ]),
        html.label([attribute.class("stack caption")], [
          element.text("GARBAGE"),
          ui.choice(
            room.options.garbage,
            [
              #(Holes, "Clearable Holes"),
              #(Indestructible, "Steel (Classic V1)"),
              #(Off, "Off"),
            ],
            may_change,
            fn(g) { patch(OptionsPatch(..empty, garbage: Some(g))) },
          ),
        ]),
        html.label([attribute.class("stack caption")], [
          element.text("TARGET"),
          ui.choice(
            room.options.targeting,
            [
              #(Everyone, "All Opponents"),
              #(Random, "Random"),
              #(Leader, "Leader"),
            ],
            may_change,
            fn(t) { patch(OptionsPatch(..empty, targeting: Some(t))) },
          ),
        ]),
      ]),
      ui.checkbox(
        room.options.ground_resizer,
        may_change,
        fn(on) { patch(OptionsPatch(..empty, ground_resizer: Some(on))) },
        "Ground Resizer (+2 rows/opponent)",
      ),
    ]),
    case may_change {
      True ->
        html.div([attribute.class("subpanel stack tight")], [
          html.span([attribute.class("caption")], [element.text("ADD AI BOT")]),
          html.div(
            [attribute.class("quarters")],
            list.map([Easy, Medium, Hard, Master], fn(diff) {
              ui.small_button(
                Neutral,
                Ask(AddBot(diff)),
                "+" <> protocol.difficulty_display_name(diff),
              )
            }),
          ),
        ])
      False -> element.none()
    },
    keyed.div(
      [attribute.class("roster")],
      list.map(room.players, fn(p) {
        #(p.id, roster_entry(may_change, me, p))
      }),
    ),
    case may_change && has_players(room) {
      True ->
        ui.button(
          [attribute.class("wide")],
          Red,
          AskAll([Start]),
          case protocol.phase_view(room) {
            LobbyPhase -> "START MATCH!"
            _ -> "PLAY AGAIN!"
          },
        )
      False -> element.none()
    },
  ])
}

fn roster_entry(
  may_remove: Bool,
  me: PlayerState,
  player: PlayerState,
) -> Element(Msg) {
  html.div([attribute.class("roster-entry")], [
    html.div([attribute.class("inline")], [
      case player.id == me.id {
        True -> html.strong([], [element.text(player.name)])
        False -> element.text(player.name)
      },
      host_badge(player),
      bot_badge(player),
      case player.status == Spectating {
        True -> ui.badge("purple", "SPEC")
        False -> element.none()
      },
    ]),
    case may_remove && player.id != me.id {
      True ->
        ui.small_button(
          Neutral,
          Ask(Kick(player.id)),
          case player.bot {
            None -> "KICK"
            Some(_) -> "DEL"
          },
        )
      False -> element.none()
    },
  ])
}
