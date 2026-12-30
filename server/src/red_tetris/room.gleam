//// Pure room state machine.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import red_tetris/board
import red_tetris/bot
import red_tetris/engine.{type Attack, type Clear, type Fx, type Game, type Step}
import red_tetris/piece.{type Placement}
import red_tetris/protocol.{
  type Action, type ChatLine, type ClearStyle, type Difficulty, type FxEvent,
  type GameView, type Options, type OptionsPatch, type PlayerState,
  type PlayerStatus, type RoomState, type RoomSummary, Battle, ChatLine,
  ClearEvent, Everyone, FxEnvelope, GameView, GarbageEvent, HardDropEvent, InPlay,
  IncomingAttack, KnockoutEvent, Leader, LevelUpEvent, Lost, Marathon, Off,
  Options, Perfect, Plain, PlayerState, Random, Ready, RoomState, RoomSummary,
  Spectating, Spin, Sprint, Tetris, VictoryEvent, Won,
}
import red_tetris/rng.{type Rng}
import red_tetris/rules
import red_tetris/scoring

pub const tick_length = 50

pub const countdown_step = 800

pub const countdown_length = 2400

pub const max_seats = 12

pub const max_bots = 7

pub const max_chat_lines = 50

pub const max_chat_length = 140

pub type Phase {
  Lobby
  Countdown(Int)
  Playing
  Finished(Option(String))
}

pub fn phase_to_string(phase: Phase) -> String {
  case phase {
    Lobby -> "lobby"
    Countdown(_) -> "countdown"
    Playing -> "playing"
    Finished(_) -> "finished"
  }
}

pub type Mind {
  Mind(actions: List(Action), planned_for: Int, charge: Int)
}

pub type Control {
  Human
  Bot(difficulty: Difficulty, mind: Mind)
}

pub type MatchResult {
  MatchWon
  MatchLost
}

pub type Stage {
  Watching
  StageReady
  StageInPlay(Game)
  Done(MatchResult, Int, Game)
}

pub type Seat {
  Seat(
    id: String,
    name: String,
    control: Control,
    stage: Stage,
    wins: Int,
    fx_serial: Int,
    fx: List(Fx),
  )
}

pub fn is_watching(seat: Seat) -> Bool {
  case seat.stage {
    Watching -> True
    _ -> False
  }
}

pub fn is_bot(seat: Seat) -> Bool {
  case seat.control {
    Bot(_, _) -> True
    Human -> False
  }
}

fn record_fx(seat: Seat, events: List(Fx)) -> Seat {
  case events {
    [] -> seat
    _ -> Seat(..seat, fx: events, fx_serial: seat.fx_serial + 1)
  }
}

pub type Refusal {
  RoomFull
  DuplicateName
  NotHost
  MatchInProgress
  NoPlayers
  TooManyBots
}

pub fn explain_refusal(refusal: Refusal) -> #(String, String) {
  case refusal {
    RoomFull -> #("ROOM_FULL", "Room is full")
    DuplicateName -> #(
      "DUPLICATE_NAME",
      "A player with this name is already in the room",
    )
    NotHost -> #("NOT_HOST", "Only the room host can do that")
    MatchInProgress -> #(
      "MATCH_IN_PROGRESS",
      "Wait for the current game to finish",
    )
    NoPlayers -> #("NO_PLAYERS", "At least one active player is required")
    TooManyBots -> #("TOO_MANY_BOTS", "Bot limit reached")
  }
}

pub type Signal {
  Changed
  Relisted
  Said(ChatLine)
  Evicted(String, String)
}

pub type Room {
  Room(
    name: String,
    options: Options,
    phase: Phase,
    elapsed: Int,
    seats: List(Seat),
    host: String,
    contenders: Int,
    chat_log: List(ChatLine),
    rng: Rng,
    last_serial: Int,
  )
}

pub fn new(name: String, seed: Int) -> Room {
  Room(
    name: name,
    options: protocol.default_options(),
    phase: Lobby,
    elapsed: 0,
    seats: [],
    host: "",
    contenders: 0,
    chat_log: [],
    rng: rng.from_seed(seed),
    last_serial: 0,
  )
}

pub fn humans(room: Room) -> List(String) {
  room.seats
  |> list.filter(fn(s) { !is_bot(s) })
  |> list.map(fn(s) { s.id })
}

pub fn deserted(room: Room) -> Bool {
  list.all(room.seats, is_bot)
}

pub fn running(room: Room) -> Bool {
  case room.phase {
    Countdown(_) | Playing -> True
    Lobby | Finished(_) -> False
  }
}

pub fn shown_rows(room: Room) -> Int {
  let players = case running(room) {
    True -> room.contenders
    False -> list.count(room.seats, fn(s) { !is_watching(s) })
  }
  rules.visible_rows_for(room.options, players)
}

pub fn can_join(room: Room, name: String) -> Result(Nil, Refusal) {
  case list.length(room.seats) >= max_seats {
    True -> Error(RoomFull)
    False ->
      case name_taken(room, name) {
        True -> Error(DuplicateName)
        False -> Ok(Nil)
      }
  }
}

pub fn join(
  room: Room,
  id: String,
  name: String,
  spectate: Bool,
) -> Result(#(Room, List(Signal)), Refusal) {
  case can_join(room, name) {
    Error(reason) -> Error(reason)
    Ok(_) -> {
      let room = case deserted(room) {
        True -> Room(..room, host: id)
        False -> room
      }
      let stage = case spectate || running(room) {
        True -> Watching
        False -> StageReady
      }
      let seat =
        Seat(
          id: id,
          name: name,
          control: Human,
          stage: stage,
          wins: 0,
          fx_serial: 0,
          fx: [],
        )
      let #(room, s1) = add_seat(room, seat, [])
      let #(room, s2) = announce(room, name <> " joined the room", s1)
      Ok(#(room, s2))
    }
  }
}

pub fn leave(room: Room, id: String) -> #(Room, List(Signal)) {
  case find_seat(room.seats, id) {
    None -> #(room, [])
    Some(seat) -> {
      let #(room, s1) = remove_seat(room, id, [])
      announce(room, seat.name <> " left the room", s1)
    }
  }
}

pub fn kick(
  room: Room,
  actor: String,
  target: String,
) -> Result(#(Room, List(Signal)), Refusal) {
  case host_only(room, actor) {
    Error(reason) -> Error(reason)
    Ok(_) ->
      case actor == target {
        True -> Ok(#(room, []))
        False ->
          case find_seat(room.seats, target) {
            None -> Ok(#(room, []))
            Some(seat) -> {
              let #(room, s1) = remove_seat(room, target, [])
              case is_bot(seat) {
                True -> Ok(announce(room, seat.name <> " left the room", s1))
                False -> {
                  let #(room, s2) =
                    announce(room, seat.name <> " was kicked", s1)
                  Ok(#(
                    room,
                    list.append(s2, [
                      Evicted(target, "Removed from room by host"),
                    ]),
                  ))
                }
              }
            }
          }
      }
  }
}

pub fn set_options(
  room: Room,
  actor: String,
  patch: OptionsPatch,
) -> Result(#(Room, List(Signal)), Refusal) {
  case host_only(room, actor), between_matches(room) {
    Error(r), _ -> Error(r)
    _, Error(r) -> Error(r)
    Ok(_), Ok(_) -> {
      let opts = room.options
      let next_opts =
        Options(
          mode: option.unwrap(patch.mode, opts.mode),
          start_level: case patch.start_level {
            Some(level) -> int.clamp(level, 1, 20)
            None -> opts.start_level
          },
          garbage: option.unwrap(patch.garbage, opts.garbage),
          targeting: option.unwrap(patch.targeting, opts.targeting),
          ground_resizer: option.unwrap(
            patch.ground_resizer,
            opts.ground_resizer,
          ),
        )
      Ok(#(Room(..room, options: next_opts), [Changed, Relisted]))
    }
  }
}

pub fn toggle_spectate(
  room: Room,
  actor: String,
) -> Result(#(Room, List(Signal)), Refusal) {
  case find_seat(room.seats, actor) {
    None -> Ok(#(room, []))
    Some(_) ->
      case between_matches(room) {
        Error(r) -> Error(r)
        Ok(_) -> {
          let seats =
            list.map(room.seats, fn(seat) {
              case seat.id == actor {
                True ->
                  Seat(
                    ..seat,
                    stage: case is_watching(seat) {
                      True -> StageReady
                      False -> Watching
                    },
                  )
                False -> seat
              }
            })
          Ok(#(Room(..room, seats: seats), [Changed]))
        }
      }
  }
}

pub fn add_bot(
  room: Room,
  actor: String,
  difficulty: Difficulty,
) -> Result(#(Room, List(Signal)), Refusal) {
  case host_only(room, actor), between_matches(room) {
    Error(r), _ -> Error(r)
    _, Error(r) -> Error(r)
    Ok(_), Ok(_) ->
      case list.length(room.seats) >= max_seats {
        True -> Error(RoomFull)
        False ->
          case list.count(room.seats, is_bot) >= max_bots {
            True -> Error(TooManyBots)
            False -> {
              let #(serial, room) = next_serial(room)
              let label = protocol.difficulty_to_string(difficulty)
              let prefix =
                label
                |> string.slice(0, 3)
                |> string.uppercase
              let name = first_free_bot_name(room, prefix, 1)
              let bot_seat =
                Seat(
                  id: "bot-" <> int.to_string(serial),
                  name: name,
                  control: Bot(
                    difficulty: difficulty,
                    mind: Mind(actions: [], planned_for: 0, charge: 0),
                  ),
                  stage: StageReady,
                  wins: 0,
                  fx_serial: 0,
                  fx: [],
                )
              let #(room, s1) = add_seat(room, bot_seat, [])
              let #(room, s2) =
                announce(room, name <> " (" <> label <> ") added", s1)
              Ok(#(room, s2))
            }
          }
      }
  }
}

fn first_free_bot_name(room: Room, prefix: String, number: Int) -> String {
  let candidate = "BOT-" <> prefix <> "-" <> int.to_string(number)
  case name_taken(room, candidate) {
    True -> first_free_bot_name(room, prefix, number + 1)
    False -> candidate
  }
}

pub fn start(
  room: Room,
  seed: Int,
  actor: String,
) -> Result(#(Room, List(Signal)), Refusal) {
  case host_only(room, actor) {
    Error(r) -> Error(r)
    Ok(_) ->
      case running(room) {
        True -> Ok(#(room, []))
        False -> {
          let players = list.count(room.seats, fn(s) { !is_watching(s) })
          case players == 0 {
            True -> Error(NoPlayers)
            False -> {
              let shown = rules.visible_rows_for(room.options, players)
              let template =
                engine.new_game(room.options, shown, rng.stream_from_seed(seed))
              let seats =
                list.map(room.seats, fn(seat) {
                  case is_watching(seat) {
                    True -> seat
                    False ->
                      Seat(
                        ..seat,
                        stage: StageInPlay(template),
                        control: case seat.control {
                          Bot(difficulty, _) ->
                            Bot(
                              difficulty: difficulty,
                              mind: Mind(actions: [], planned_for: 0, charge: 0),
                            )
                          Human -> Human
                        },
                        fx: [],
                      )
                  }
                })
              Ok(#(
                Room(
                  ..room,
                  seats: seats,
                  phase: Countdown(countdown_length),
                  elapsed: 0,
                  contenders: players,
                ),
                [Changed, Relisted],
              ))
            }
          }
        }
      }
  }
}

pub fn chat(room: Room, actor: String, message: String) -> #(Room, List(Signal)) {
  case find_seat(room.seats, actor) {
    None -> #(room, [])
    Some(seat) -> {
      let text =
        message
        |> string.trim
        |> string.to_graphemes
        |> list.take(max_chat_length)
        |> string.concat
      case string.is_empty(text) {
        True -> #(room, [])
        False -> say(room, Some(seat.name), text, [])
      }
    }
  }
}

pub fn move_piece(
  room: Room,
  actor: String,
  action: Action,
) -> #(Room, List(Signal)) {
  case room.phase {
    Playing ->
      case find_seat(room.seats, actor) {
        Some(Seat(stage: StageInPlay(game), ..)) ->
          case engine.act(room.options, action, game) {
            None -> #(room, [])
            Some(step) -> {
              let #(room, s1) = record(room, actor, step, [])
              check_match_end(room, s1)
            }
          }
        _ -> #(room, [])
      }
    _ -> #(room, [])
  }
}

pub fn tick(room: Room) -> #(Room, List(Signal)) {
  case room.phase {
    Countdown(left) ->
      case left <= tick_length {
        True -> #(Room(..room, phase: Playing), [Changed, Relisted])
        False -> {
          let next_left = left - tick_length
          let next_room = Room(..room, phase: Countdown(next_left))
          case countdown_value(left) != countdown_value(next_left) {
            True -> #(next_room, [Changed])
            False -> #(next_room, [])
          }
        }
      }
    Playing -> {
      let room = Room(..room, elapsed: room.elapsed + tick_length)
      let ids = list.map(room.seats, fn(s) { s.id })
      let #(room, s1) =
        list.fold(ids, #(room, []), fn(acc, id) {
          let #(r, sigs) = acc
          let #(r, sigs) = case active_game(r, id) {
            Some(game) -> {
              let step = engine.tick(r.options, tick_length, game)
              record(r, id, step, sigs)
            }
            None -> #(r, sigs)
          }
          think(r, id, sigs)
        })
      let #(room, s2) = check_match_end(room, s1)
      #(room, list.append(s2, [Changed]))
    }
    Lobby | Finished(_) -> #(room, [])
  }
}

pub fn summary(room: Room) -> RoomSummary {
  RoomSummary(
    name: room.name,
    phase: phase_to_string(room.phase),
    mode: room.options.mode,
    humans: list.count(room.seats, fn(s) { !is_bot(s) }),
    players: list.map(room.seats, fn(s) { s.name }),
  )
}

pub fn to_state(room: Room) -> RoomState {
  let #(countdown, winner) = case room.phase {
    Countdown(left) -> #(countdown_value(left), None)
    Finished(w) -> #(0, w)
    Lobby | Playing -> #(0, None)
  }
  RoomState(
    name: room.name,
    phase: phase_to_string(room.phase),
    countdown: countdown,
    winner: winner,
    elapsed: room.elapsed,
    rows: shown_rows(room),
    options: room.options,
    players: list.map(room.seats, fn(seat) { seat_state(room, seat) }),
  )
}

fn seat_state(room: Room, seat: Seat) -> PlayerState {
  let #(status, game): #(PlayerStatus, Option(GameView)) = case seat.stage {
    Watching -> #(Spectating, None)
    StageReady -> #(Ready, None)
    StageInPlay(g) -> #(InPlay, Some(game_view(room.elapsed, None, g)))
    Done(MatchWon, at, g) -> #(Won, Some(game_view(at, Some(at), g)))
    Done(MatchLost, at, g) -> #(Lost, Some(game_view(at, Some(at), g)))
  }
  PlayerState(
    id: seat.id,
    name: seat.name,
    host: room.host == seat.id,
    bot: case seat.control {
      Bot(difficulty, _) -> Some(difficulty)
      Human -> None
    },
    status: status,
    wins: seat.wins,
    fx: FxEnvelope(
      serial: seat.fx_serial,
      events: list.map(seat.fx, fx_event),
    ),
    game: game,
  )
}

fn think(
  room: Room,
  id: String,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  case find_seat(room.seats, id) {
    Some(Seat(control: Bot(difficulty, mind), stage: StageInPlay(game), ..)) -> {
      let stale = mind.actions == [] || mind.planned_for != game.drawn
      let charged = mind.charge + tick_length
      let #(planned, next_rng) = case stale {
        True -> bot.plan(difficulty, game, room.rng)
        False -> #(mind.actions, room.rng)
      }
      let interval = bot.action_interval(difficulty)
      let room = Room(..room, rng: next_rng)
      case planned {
        [action, ..rest] if charged >= interval -> {
          let next_mind =
            Mind(
              actions: rest,
              planned_for: game.drawn,
              charge: charged - interval,
            )
          let room =
            update_seat(room, id, fn(seat) {
              Seat(..seat, control: Bot(difficulty, next_mind))
            })
          case engine.act(room.options, action, game) {
            Some(step) -> record(room, id, step, signals)
            None -> #(room, signals)
          }
        }
        _ -> {
          let next_mind =
            Mind(actions: planned, planned_for: game.drawn, charge: charged)
          let room =
            update_seat(room, id, fn(seat) {
              Seat(..seat, control: Bot(difficulty, next_mind))
            })
          #(room, signals)
        }
      }
    }
    _ -> #(room, signals)
  }
}

fn record(
  room: Room,
  id: String,
  step: Step,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  let now = room.elapsed
  let room =
    update_seat(room, id, fn(seat) {
      let seat = record_fx(seat, step.fx)
      case step.outcome {
        engine.StillPlaying -> Seat(..seat, stage: StageInPlay(step.game))
        engine.ToppedOut ->
          Seat(..seat, stage: Done(MatchLost, now, step.game))
        engine.SprintCompleted ->
          Seat(
            ..seat,
            stage: Done(MatchWon, now, step.game),
            wins: seat.wins + 1,
          )
      }
    })
  let room = case step.attack > 0 {
    True -> route(room, id, step.attack)
    False -> room
  }
  #(room, list.append(signals, [Changed]))
}

fn route(room: Room, attacker: String, power: Int) -> Room {
  case room.options.garbage {
    Off -> room
    _ -> {
      let rivals =
        list.filter_map(room.seats, fn(seat) {
          case seat.id == attacker, seat.stage {
            False, StageInPlay(game) -> Ok(#(seat.id, game.score))
            _, _ -> Error(Nil)
          }
        })
      case rivals {
        [] -> room
        _ -> {
          let #(targets, next_rng) = case room.options.targeting {
            Everyone -> #(list.map(rivals, fn(r) { r.0 }), room.rng)
            Random -> {
              let #(idx, g) = rng.below(room.rng, list.length(rivals))
              let picked = case list_get(rivals, idx) {
                Ok(#(id, _)) -> [id]
                Error(_) -> []
              }
              #(picked, g)
            }
            Leader -> {
              let sorted =
                list.sort(rivals, fn(a, b) { int.compare(b.1, a.1) })
              let picked = case sorted {
                [#(id, _), ..] -> [id]
                [] -> []
              }
              #(picked, room.rng)
            }
          }
          let room = Room(..room, rng: next_rng)
          list.fold(targets, room, fn(r, target) {
            let #(hole, g) = rng.below(r.rng, board.width)
            let r = Room(..r, rng: g)
            update_seat(r, target, fn(seat) {
              case seat.stage {
                StageInPlay(game) -> {
                  let attack: Attack =
                    engine.Attack(
                      lines: power,
                      hole: hole,
                      delay: rules.garbage_delay,
                    )
                  Seat(..seat, stage: StageInPlay(engine.receive(attack, game)))
                }
                _ -> seat
              }
            })
          })
        }
      }
    }
  }
}

fn check_match_end(room: Room, signals: List(Signal)) -> #(Room, List(Signal)) {
  case running(room) {
    False -> #(room, signals)
    True -> {
      let survivors =
        list.filter_map(room.seats, fn(seat) {
          case seat.stage {
            StageInPlay(_) -> Ok(seat.id)
            _ -> Error(Nil)
          }
        })
      case room.options.mode {
        Sprint -> {
          let winner =
            list.find(room.seats, fn(seat) {
              case seat.stage {
                Done(MatchWon, _, _) -> True
                _ -> False
              }
            })
          case winner {
            Ok(seat) -> {
              let #(r, s1) = finish(room, Some(seat.name), signals)
              announce(r, seat.name <> " cleared 40 lines!", s1)
            }
            Error(_) ->
              case survivors {
                [] -> finish(room, None, signals)
                _ -> #(room, signals)
              }
          }
        }
        Marathon ->
          case survivors {
            [] ->
              case room.contenders > 1 {
                True -> {
                  let finished =
                    list.filter_map(room.seats, fn(seat) {
                      case seat.stage {
                        Done(_, _, game) -> Ok(#(seat.id, game.score))
                        _ -> Error(Nil)
                      }
                    })
                    |> list.sort(fn(a, b) { int.compare(b.1, a.1) })
                  case finished {
                    [#(best, _), ..] -> crown(room, "HIGH SCORE!", best, signals)
                    [] -> finish(room, None, signals)
                  }
                }
                False -> finish(room, None, signals)
              }
            _ -> #(room, signals)
          }
        Battle ->
          case room.contenders > 1, survivors {
            True, [survivor] -> {
              let #(r, s1) = crown(room, "VICTORY!", survivor, signals)
              case find_seat(r.seats, survivor) {
                Some(seat) ->
                  announce(r, seat.name <> " wins the match!", s1)
                None -> #(r, s1)
              }
            }
            _, [] -> finish(room, None, signals)
            _, _ -> #(room, signals)
          }
      }
    }
  }
}

fn finish(
  room: Room,
  winner: Option(String),
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  #(
    Room(..room, phase: Finished(winner)),
    list.append(signals, [Changed, Relisted]),
  )
}

fn crown(
  room: Room,
  title: String,
  id: String,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  let now = room.elapsed
  case find_seat(room.seats, id) {
    None -> #(room, signals)
    Some(target) -> {
      let room =
        update_seat(room, id, fn(seat) {
          let next_stage = case seat.stage {
            StageInPlay(game) -> Done(MatchWon, now, game)
            Done(_, at, game) -> Done(MatchWon, at, game)
            other -> other
          }
          Seat(..seat, stage: next_stage, wins: seat.wins + 1)
          |> record_fx([engine.Victory(title)])
        })
      finish(room, Some(target.name), signals)
    }
  }
}

fn host_only(room: Room, actor: String) -> Result(Nil, Refusal) {
  case room.host == actor {
    True -> Ok(Nil)
    False -> Error(NotHost)
  }
}

fn between_matches(room: Room) -> Result(Nil, Refusal) {
  case running(room) {
    True -> Error(MatchInProgress)
    False -> Ok(Nil)
  }
}

fn name_taken(room: Room, wanted: String) -> Bool {
  let lower = string.lowercase(wanted)
  list.any(room.seats, fn(seat) { string.lowercase(seat.name) == lower })
}

fn add_seat(
  room: Room,
  seat: Seat,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  #(
    Room(..room, seats: list.append(room.seats, [seat])),
    list.append(signals, [Changed, Relisted]),
  )
}

fn remove_seat(
  room: Room,
  id: String,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  let was_host = room.host == id
  let remaining = list.filter(room.seats, fn(s) { s.id != id })
  let room = Room(..room, seats: remaining)
  let #(room, signals) = case was_host {
    False -> #(room, signals)
    True ->
      case list.find(remaining, fn(s) { !is_bot(s) }) {
        Ok(heir) ->
          announce(
            Room(..room, host: heir.id),
            heir.name <> " is now room host",
            signals,
          )
        Error(_) -> #(room, signals)
      }
  }
  let #(room, signals) = check_match_end(room, signals)
  #(room, list.append(signals, [Changed, Relisted]))
}

fn active_game(room: Room, id: String) -> Option(Game) {
  case find_seat(room.seats, id) {
    Some(Seat(stage: StageInPlay(game), ..)) -> Some(game)
    _ -> None
  }
}

fn announce(
  room: Room,
  text: String,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  say(room, None, text, signals)
}

fn say(
  room: Room,
  sender: Option(String),
  text: String,
  signals: List(Signal),
) -> #(Room, List(Signal)) {
  let #(id, room) = next_serial(room)
  let line = ChatLine(id: id, sender: sender, text: text)
  let trimmed = trim_chat(room.chat_log, max_chat_lines - 1)
  let next_log = list.append(trimmed, [line])
  #(Room(..room, chat_log: next_log), list.append(signals, [Said(line)]))
}

fn trim_chat(log: List(ChatLine), max_len: Int) -> List(ChatLine) {
  let drop = list.length(log) - max_len
  case drop > 0 {
    True -> list.drop(log, drop)
    False -> log
  }
}

fn next_serial(room: Room) -> #(Int, Room) {
  let n = room.last_serial + 1
  #(n, Room(..room, last_serial: n))
}

fn find_seat(seats: List(Seat), id: String) -> Option(Seat) {
  case list.find(seats, fn(s) { s.id == id }) {
    Ok(seat) -> Some(seat)
    Error(_) -> None
  }
}

fn update_seat(room: Room, id: String, f: fn(Seat) -> Seat) -> Room {
  Room(
    ..room,
    seats: list.map(room.seats, fn(seat) {
      case seat.id == id {
        True -> f(seat)
        False -> seat
      }
    }),
  )
}

fn list_get(items: List(a), idx: Int) -> Result(a, Nil) {
  case items, idx {
    [head, ..], 0 -> Ok(head)
    [_, ..tail], n if n > 0 -> list_get(tail, n - 1)
    _, _ -> Error(Nil)
  }
}

fn countdown_value(left: Int) -> Int {
  { left + countdown_step - 1 } / countdown_step
}

fn game_view(played: Int, finished_at: Option(Int), game: Game) -> GameView {
  let active = case finished_at {
    None -> game.active
    Some(_) -> None
  }
  let seconds = float.max(int.to_float(played) /. 1000.0, 0.5)
  GameView(
    board: board.visible(game.board) |> list.map(board.row_to_string),
    piece: option.map(active, fn(at) { piece.letter(at.piece) }),
    cells: case active {
      Some(at) -> on_screen(at)
      None -> []
    },
    ghost: case active {
      Some(at) -> on_screen(board.landing(game.board, at))
      None -> []
    },
    hold: option.map(game.held, piece.letter),
    can_hold: game.can_hold,
    next: rng.peek(game.upcoming, rules.preview_length)
      |> list.map(piece.letter)
      |> string.concat,
    incoming: list.map(game.incoming, fn(a) {
      IncomingAttack(lines: a.lines, delay: a.delay)
    }),
    score: game.score,
    level: game.level,
    lines: game.lines,
    combo: int.max(0, game.combo),
    back_to_back: game.back_to_back,
    pieces_per_second: round_ties_even(
      2,
      int.to_float(game.placed) /. seconds,
    ),
    attack_per_minute: round_ties_even(
      1,
      int.to_float(game.sent) *. 60.0 /. seconds,
    ),
    spectrum: board.spectrum(game.board),
    finished_at: finished_at,
  )
}

fn on_screen(at: Placement) -> List(#(Int, Int)) {
  piece.cells_of(at)
  |> list.filter_map(fn(sq) {
    case sq.1 >= board.hidden_rows {
      True -> Ok(#(sq.0, sq.1 - board.hidden_rows))
      False -> Error(Nil)
    }
  })
}

fn pow10(digits: Int) -> Float {
  case digits <= 0 {
    True -> 1.0
    False -> 10.0 *. pow10(digits - 1)
  }
}

fn round_ties_even(digits: Int, value: Float) -> Float {
  let scale = pow10(digits)
  let scaled = value *. scale
  let floored = float.floor(scaled)
  let frac = scaled -. floored
  let rounded_int = case frac <. 0.5 {
    True -> float.round(floored)
    False ->
      case frac >. 0.5 {
        True -> float.round(floored) + 1
        False -> {
          let f = float.round(floored)
          case f % 2 == 0 {
            True -> f
            False -> f + 1
          }
        }
      }
  }
  int.to_float(rounded_int) /. scale
}

fn fx_event(fx: Fx) -> FxEvent {
  case fx {
    engine.Cleared(clear) ->
      ClearEvent(
        label: clear.label,
        style: clear_style(clear),
        rows: list.filter_map(clear.rows, fn(y) {
          case y >= board.hidden_rows {
            True -> Ok(y - board.hidden_rows)
            False -> Error(Nil)
          }
        }),
        lines: list.length(clear.rows),
        combo: clear.combo,
        back_to_back: clear.back_to_back,
        attack: clear.attack,
      )
    engine.HardDropped -> HardDropEvent
    engine.GarbageLanded(lines) -> GarbageEvent(lines: lines)
    engine.LevelUp(level) -> LevelUpEvent(level: level)
    engine.KnockedOut(label) -> KnockoutEvent(label: label)
    engine.Victory(label) -> VictoryEvent(label: label)
  }
}

fn clear_style(clear: Clear) -> ClearStyle {
  case clear.perfect {
    True -> Perfect
    False ->
      case clear.spin != scoring.NoSpin {
        True -> Spin
        False ->
          case list.length(clear.rows) >= 4 {
            True -> Tetris
            False -> Plain
          }
      }
  }
}
