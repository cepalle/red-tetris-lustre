//// Shared server registry (OTP actor): connected clients, active rooms,
//// health stats, and lobby room list publishing.
////
//// Strict one-way call DAG: Mist -> Hub -> RoomActor.
//// Upward/outbound notifications are strictly asynchronous sends.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import red_tetris/outbox
import red_tetris/protocol.{
  type ClientMessage, type RoomSummary, AddBot, Chat, Join, Kick, Leave, Left,
  Move, Rooms, ServerError, SetOptions, Start, ToggleSpectate, Welcome,
}
import red_tetris/room
import red_tetris/room_actor

const call_timeout = 5000

@external(erlang, "rand", "uniform")
fn rand_uniform(n: Int) -> Int

fn random_seed() -> Int {
  rand_uniform(4_294_967_295)
}

pub type Msg {
  Connect(box: Subject(outbox.Msg), reply: Subject(String))
  Disconnect(client_id: String)
  Handle(client_id: String, message: ClientMessage)
  RoomSummaryChanged(name: String, summary: RoomSummary)
  GetStats(reply: Subject(#(Int, Int)))
}

type RoomEntry {
  RoomEntry(actor: Subject(room_actor.Msg), summary: RoomSummary)
}

type ClientEntry {
  ClientEntry(box: Subject(outbox.Msg), room: Option(String))
}

type State {
  State(
    rooms: Dict(String, RoomEntry),
    clients: Dict(String, ClientEntry),
    last_client: Int,
    self_subject: Subject(Msg),
  )
}

pub fn start() -> Result(actor.Started(Subject(Msg)), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self_subject) {
    let initial =
      State(
        rooms: dict.new(),
        clients: dict.new(),
        last_client: 0,
        self_subject: self_subject,
      )
    actor.initialised(initial)
    |> actor.returning(self_subject)
    |> Ok
  })
  |> actor.on_message(handle)
  |> actor.start
}

pub fn connect(hub: Subject(Msg), box: Subject(outbox.Msg)) -> String {
  actor.call(hub, waiting: call_timeout, sending: fn(reply) {
    Connect(box:, reply:)
  })
}

pub fn disconnect(hub: Subject(Msg), client_id: String) -> Nil {
  process.send(hub, Disconnect(client_id:))
}

pub fn send_command(
  hub: Subject(Msg),
  client_id: String,
  message: ClientMessage,
) -> Nil {
  process.send(hub, Handle(client_id:, message:))
}

pub fn stats(hub: Subject(Msg)) -> #(Int, Int) {
  actor.call(hub, waiting: call_timeout, sending: fn(reply) {
    GetStats(reply:)
  })
}

fn handle(state: State, msg: Msg) -> actor.Next(State, Msg) {
  case msg {
    Connect(box, reply) -> {
      let n = state.last_client + 1
      let id = "player-" <> int.to_string(n)
      let clients =
        dict.insert(state.clients, id, ClientEntry(box: box, room: None))
      let welcome =
        Welcome(id:) |> protocol.encode_server_message |> json.to_string
      outbox.push(box, welcome)
      let next = State(..state, clients: clients, last_client: n)
      publish_lobby(next)
      process.send(reply, id)
      actor.continue(next)
    }

    Disconnect(client_id) -> {
      let next = case dict.get(state.clients, client_id) {
        Error(_) -> state
        Ok(entry) -> {
          let clients = dict.delete(state.clients, client_id)
          let base = State(..state, clients: clients)
          case entry.room {
            Some(room_name) -> leave_room(base, client_id, room_name)
            None -> base
          }
        }
      }
      actor.continue(next)
    }

    Handle(client_id, command) ->
      handle_command(state, client_id, command) |> actor.continue

    RoomSummaryChanged(name, summary) ->
      case dict.get(state.rooms, name) {
        Error(_) -> actor.continue(state)
        Ok(entry) -> {
          let rooms =
            dict.insert(state.rooms, name, RoomEntry(..entry, summary: summary))
          let next = State(..state, rooms: rooms)
          publish_lobby(next)
          actor.continue(next)
        }
      }

    GetStats(reply) -> {
      let room_count = dict.size(state.rooms)
      let player_count =
        dict.values(state.rooms)
        |> list.fold(0, fn(acc, entry) { acc + entry.summary.humans })
      process.send(reply, #(room_count, player_count))
      actor.continue(state)
    }
  }
}

fn handle_command(
  state: State,
  client_id: String,
  command: ClientMessage,
) -> State {
  case dict.get(state.clients, client_id) {
    Error(_) -> state
    Ok(client) ->
      case command {
        Join(room_name, player, spectate) ->
          enter_room(state, client_id, client, room_name, player, spectate)

        Leave -> {
          let state = case client.room {
            Some(room_name) -> leave_room(state, client_id, room_name)
            None -> state
          }
          return_to_lobby(state, client_id, None)
        }

        Kick(target_id) ->
          case client.room {
            None -> state
            Some(room_name) ->
              case dict.get(state.rooms, room_name) {
                Error(_) -> state
                Ok(entry) ->
                  case room_actor.kick_sync(entry.actor, client_id, target_id) {
                    Ok(#(summary, evicted)) -> {
                      let rooms =
                        dict.insert(
                          state.rooms,
                          room_name,
                          RoomEntry(..entry, summary: summary),
                        )
                      let state = State(..state, rooms: rooms)
                      let state = case evicted {
                        Some(#(evicted_id, reason)) ->
                          return_to_lobby(state, evicted_id, Some(reason))
                        None -> state
                      }
                      publish_lobby(state)
                      state
                    }
                    Error(reason) -> {
                      send_error(client.box, reason)
                      state
                    }
                  }
              }
          }

        Start ->
          forward(state, client.room, room_actor.Start(random_seed(), client_id))

        SetOptions(patch) ->
          forward(state, client.room, room_actor.SetOptions(client_id, patch))

        ToggleSpectate ->
          forward(state, client.room, room_actor.ToggleSpectate(client_id))

        AddBot(difficulty) ->
          forward(state, client.room, room_actor.AddBot(client_id, difficulty))

        Move(action) ->
          forward(state, client.room, room_actor.Move(client_id, action))

        Chat(text) ->
          forward(state, client.room, room_actor.Chat(client_id, text))
      }
  }
}

fn forward(
  state: State,
  place: Option(String),
  msg: room_actor.Msg,
) -> State {
  case place {
    None -> state
    Some(room_name) -> {
      case dict.get(state.rooms, room_name) {
        Ok(entry) -> process.send(entry.actor, msg)
        Error(_) -> Nil
      }
      state
    }
  }
}

fn enter_room(
  state: State,
  client_id: String,
  client: ClientEntry,
  room_name: String,
  player: String,
  spectate: Bool,
) -> State {
  case client.room == Some(room_name) {
    True -> state
    False -> {
      let #(target_entry, existed, state) =
        get_or_spawn_room(state, room_name)
      case
        room_actor.try_join(
          target_entry.actor,
          client_id,
          client.box,
          player,
          spectate,
        )
      {
        Error(reason) -> {
          send_error(client.box, reason)
          case existed {
            True -> state
            False -> {
              process.send(target_entry.actor, room_actor.Stop)
              State(..state, rooms: dict.delete(state.rooms, room_name))
            }
          }
        }
        Ok(summary) -> {
          let state = case client.room {
            Some(old_name) -> leave_room(state, client_id, old_name)
            None -> state
          }
          let rooms =
            dict.insert(
              state.rooms,
              room_name,
              RoomEntry(..target_entry, summary: summary),
            )
          let clients =
            dict.insert(
              state.clients,
              client_id,
              ClientEntry(..client, room: Some(room_name)),
            )
          let next = State(..state, rooms: rooms, clients: clients)
          publish_lobby(next)
          next
        }
      }
    }
  }
}

fn get_or_spawn_room(
  state: State,
  room_name: String,
) -> #(RoomEntry, Bool, State) {
  case dict.get(state.rooms, room_name) {
    Ok(entry) -> #(entry, True, state)
    Error(_) -> {
      let hub_subject = state.self_subject
      let assert Ok(started) =
        room_actor.start(room_name, random_seed(), fn(name, summary) {
          process.send(hub_subject, RoomSummaryChanged(name:, summary:))
        })
      let empty_summary =
        protocol.RoomSummary(
          name: room_name,
          phase: "lobby",
          mode: protocol.Battle,
          humans: 0,
          players: [],
        )
      let entry = RoomEntry(actor: started.data, summary: empty_summary)
      let rooms = dict.insert(state.rooms, room_name, entry)
      #(entry, False, State(..state, rooms: rooms))
    }
  }
}

fn leave_room(state: State, client_id: String, room_name: String) -> State {
  case dict.get(state.rooms, room_name) {
    Error(_) -> state
    Ok(entry) -> {
      let #(summary, deserted) = room_actor.leave_sync(entry.actor, client_id)
      let rooms = case deserted {
        True -> {
          process.send(entry.actor, room_actor.Stop)
          dict.delete(state.rooms, room_name)
        }
        False ->
          dict.insert(state.rooms, room_name, RoomEntry(..entry, summary:))
      }
      let next = State(..state, rooms: rooms)
      publish_lobby(next)
      next
    }
  }
}

fn return_to_lobby(
  state: State,
  client_id: String,
  reason: Option(String),
) -> State {
  case dict.get(state.clients, client_id) {
    Error(_) -> state
    Ok(entry) -> {
      outbox.clear_frame(entry.box)
      let payload =
        Left(reason:) |> protocol.encode_server_message |> json.to_string
      outbox.push(entry.box, payload)
      let clients =
        dict.insert(state.clients, client_id, ClientEntry(..entry, room: None))
      let next = State(..state, clients: clients)
      publish_lobby(next)
      next
    }
  }
}

fn send_error(box: Subject(outbox.Msg), reason: room.Refusal) -> Nil {
  let #(code, message) = room.explain_refusal(reason)
  let payload =
    ServerError(code:, message:)
    |> protocol.encode_server_message
    |> json.to_string
  outbox.push(box, payload)
}

fn publish_lobby(state: State) -> Nil {
  let summaries =
    dict.values(state.rooms) |> list.map(fn(entry) { entry.summary })
  let payload =
    Rooms(rooms: summaries) |> protocol.encode_server_message |> json.to_string
  dict.values(state.clients)
  |> list.each(fn(entry) {
    case entry.room {
      None -> outbox.put_lobby(entry.box, payload)
      Some(_) -> Nil
    }
  })
}
