//// Per-room OTP actor with a self-scheduled, drift-free 50ms monotonic clock.

import gleam/dict.{type Dict}
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import red_tetris/outbox
import red_tetris/protocol.{
  type Action, type Difficulty, type OptionsPatch, type RoomSummary, ChatSaid,
  Joined, ServerError, State as StateMsg,
}
import red_tetris/room.{type Refusal, type Room, type Signal}

const call_timeout = 5000

pub type Msg {
  TryJoin(
    client_id: String,
    box: Subject(outbox.Msg),
    player: String,
    spectate: Bool,
    reply: Subject(Result(RoomSummary, Refusal)),
  )
  LeaveSync(
    client_id: String,
    reply: Subject(#(RoomSummary, Bool)),
  )
  KickSync(
    actor_id: String,
    target_id: String,
    reply: Subject(Result(#(RoomSummary, Option(#(String, String))), Refusal)),
  )
  Start(seed: Int, actor_id: String)
  SetOptions(actor_id: String, patch: OptionsPatch)
  ToggleSpectate(actor_id: String)
  AddBot(actor_id: String, difficulty: Difficulty)
  Move(actor_id: String, action: Action)
  Chat(actor_id: String, text: String)
  Tick
  Stop
}

type State {
  State(
    room: Room,
    humans: Dict(String, Subject(outbox.Msg)),
    self_subject: Subject(Msg),
    on_relist: fn(String, RoomSummary) -> Nil,
    clock_active: Bool,
    next_due_ms: Int,
  )
}

@external(erlang, "erlang", "monotonic_time")
fn erlang_monotonic_time(unit: MonotonicUnit) -> Int

type MonotonicUnit {
  Millisecond
}

fn monotonic_ms() -> Int {
  erlang_monotonic_time(Millisecond)
}

pub fn start(
  name: String,
  seed: Int,
  on_relist: fn(String, RoomSummary) -> Nil,
) -> Result(actor.Started(Subject(Msg)), actor.StartError) {
  actor.new_with_initialiser(1000, fn(self_subject) {
    let initial =
      State(
        room: room.new(name, seed),
        humans: dict.new(),
        self_subject: self_subject,
        on_relist: on_relist,
        clock_active: False,
        next_due_ms: 0,
      )
    actor.initialised(initial)
    |> actor.returning(self_subject)
    |> Ok
  })
  |> actor.on_message(handle)
  |> actor.start
}

pub fn try_join(
  target: Subject(Msg),
  client_id: String,
  box: Subject(outbox.Msg),
  player: String,
  spectate: Bool,
) -> Result(RoomSummary, Refusal) {
  actor.call(target, waiting: call_timeout, sending: fn(reply) {
    TryJoin(client_id:, box:, player:, spectate:, reply:)
  })
}

pub fn leave_sync(
  target: Subject(Msg),
  client_id: String,
) -> #(RoomSummary, Bool) {
  actor.call(target, waiting: call_timeout, sending: fn(reply) {
    LeaveSync(client_id:, reply:)
  })
}

pub fn kick_sync(
  target: Subject(Msg),
  actor_id: String,
  target_id: String,
) -> Result(#(RoomSummary, Option(#(String, String))), Refusal) {
  actor.call(target, waiting: call_timeout, sending: fn(reply) {
    KickSync(actor_id:, target_id:, reply:)
  })
}

fn handle(state: State, msg: Msg) -> actor.Next(State, Msg) {
  case msg {
    TryJoin(client_id, box, player, spectate, reply) ->
      case room.can_join(state.room, player) {
        Error(reason) -> {
          process.send(reply, Error(reason))
          actor.continue(state)
        }
        Ok(_) -> {
          outbox.clear_lobby(box)
          let joined_json =
            Joined(room: state.room.name, chat: state.room.chat_log)
            |> protocol.encode_server_message
            |> json.to_string
          outbox.push(box, joined_json)
          case room.join(state.room, client_id, player, spectate) {
            Ok(#(next_room, signals)) -> {
              let next_humans = dict.insert(state.humans, client_id, box)
              let next =
                State(..state, room: next_room, humans: next_humans)
                |> deliver(signals)
                |> ensure_clock
              process.send(reply, Ok(room.summary(next_room)))
              actor.continue(next)
            }
            Error(reason) -> {
              process.send(reply, Error(reason))
              actor.continue(state)
            }
          }
        }
      }

    LeaveSync(client_id, reply) -> {
      let next_humans = dict.delete(state.humans, client_id)
      let #(next_room, signals) = room.leave(state.room, client_id)
      let next =
        State(..state, room: next_room, humans: next_humans)
        |> deliver(signals)
      let deserted = room.deserted(next_room)
      process.send(reply, #(room.summary(next_room), deserted))
      actor.continue(next)
    }

    KickSync(actor_id, target_id, reply) ->
      case room.kick(state.room, actor_id, target_id) {
        Error(reason) -> {
          process.send(reply, Error(reason))
          actor.continue(state)
        }
        Ok(#(next_room, signals)) -> {
          let evicted =
            list.find_map(signals, fn(sig) {
              case sig {
                room.Evicted(id, reason) -> Ok(#(id, reason))
                _ -> Error(Nil)
              }
            })
            |> option.from_result
          let next_humans = case evicted {
            Some(#(id, _)) -> dict.delete(state.humans, id)
            None -> state.humans
          }
          let next =
            State(..state, room: next_room, humans: next_humans)
            |> deliver(signals)
          process.send(reply, Ok(#(room.summary(next_room), evicted)))
          actor.continue(next)
        }
      }

    Start(seed, actor_id) ->
      apply_result(state, actor_id, room.start(state.room, seed, actor_id))
      |> ensure_clock
      |> actor.continue

    SetOptions(actor_id, patch) ->
      apply_result(
        state,
        actor_id,
        room.set_options(state.room, actor_id, patch),
      )
      |> actor.continue

    ToggleSpectate(actor_id) ->
      apply_result(
        state,
        actor_id,
        room.toggle_spectate(state.room, actor_id),
      )
      |> actor.continue

    AddBot(actor_id, difficulty) ->
      apply_result(
        state,
        actor_id,
        room.add_bot(state.room, actor_id, difficulty),
      )
      |> actor.continue

    Move(actor_id, action) -> {
      let #(next_room, signals) = room.move_piece(state.room, actor_id, action)
      State(..state, room: next_room)
      |> deliver(signals)
      |> actor.continue
    }

    Chat(actor_id, text) -> {
      let #(next_room, signals) = room.chat(state.room, actor_id, text)
      State(..state, room: next_room)
      |> deliver(signals)
      |> actor.continue
    }

    Tick ->
      case room.running(state.room) && !room.deserted(state.room) {
        False -> actor.continue(State(..state, clock_active: False))
        True -> {
          let #(next_room, signals) = room.tick(state.room)
          let next = deliver(State(..state, room: next_room), signals)
          case room.running(next_room) && !room.deserted(next_room) {
            False -> actor.continue(State(..next, clock_active: False))
            True -> {
              let now = monotonic_ms()
              let target_due = int.max(now, state.next_due_ms + room.tick_length)
              let delay = int.max(1, target_due - now)
              let _ = process.send_after(state.self_subject, delay, Tick)
              actor.continue(State(..next, clock_active: True, next_due_ms: target_due))
            }
          }
        }
      }

    Stop -> actor.stop()
  }
}

fn apply_result(
  state: State,
  actor_id: String,
  result: Result(#(Room, List(Signal)), Refusal),
) -> State {
  case result {
    Ok(#(next_room, signals)) ->
      State(..state, room: next_room) |> deliver(signals)
    Error(reason) -> {
      let #(code, message) = room.explain_refusal(reason)
      case dict.get(state.humans, actor_id) {
        Ok(box) ->
          outbox.push(
            box,
            ServerError(code:, message:)
              |> protocol.encode_server_message
              |> json.to_string,
          )
        Error(_) -> Nil
      }
      state
    }
  }
}

fn ensure_clock(state: State) -> State {
  case
    !state.clock_active
    && room.running(state.room)
    && !room.deserted(state.room)
  {
    True -> {
      let due = monotonic_ms() + room.tick_length
      let _ = process.send_after(state.self_subject, room.tick_length, Tick)
      State(..state, clock_active: True, next_due_ms: due)
    }
    False -> state
  }
}

fn deliver(state: State, signals: List(Signal)) -> State {
  let audience = dict.values(state.humans)
  let #(changed, relist) =
    list.fold(signals, #(False, False), fn(acc, signal) {
      let #(c, r) = acc
      case signal {
        room.Said(line) -> {
          let payload =
            ChatSaid(line:)
            |> protocol.encode_server_message
            |> json.to_string
          list.each(audience, fn(box) { outbox.push(box, payload) })
          #(c, r)
        }
        room.Evicted(_, _) -> #(c, r)
        room.Changed -> #(True, r)
        room.Relisted -> #(c, True)
      }
    })

  case changed && !list.is_empty(audience) {
    True -> {
      let frame =
        StateMsg(room.to_state(state.room))
        |> protocol.encode_server_message
        |> json.to_string
      list.each(audience, fn(box) { outbox.put_frame(box, frame) })
    }
    False -> Nil
  }

  case relist {
    True -> state.on_relist(state.room.name, room.summary(state.room))
    False -> Nil
  }

  state
}
