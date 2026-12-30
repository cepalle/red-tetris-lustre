//// Per-client outbound message box (OTP actor).
////
//// Reliable messages (welcome, joined, chat, left, error) are queued in FIFO
//// order (capacity 256). State snapshots and lobby room lists overwrite their
//// respective slots so slow clients skip stale frames instead of falling behind.

import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor

const queue_capacity = 256

pub type Msg {
  Push(String)
  PutFrame(String)
  PutLobby(String)
  ClearFrame
  ClearLobby
  Ack
  Stop
}

type State {
  State(
    queue: List(String),
    frame: Option(String),
    lobby: Option(String),
    ws_target: Subject(String),
    in_flight: Bool,
  )
}

pub fn start(
  ws_target: Subject(String),
) -> Result(actor.Started(Subject(Msg)), actor.StartError) {
  let initial =
    State(
      queue: [],
      frame: None,
      lobby: None,
      ws_target: ws_target,
      in_flight: False,
    )
  actor.new(initial)
  |> actor.on_message(handle)
  |> actor.start
}

pub fn push(box: Subject(Msg), message: String) -> Nil {
  process.send(box, Push(message))
}

pub fn put_frame(box: Subject(Msg), frame: String) -> Nil {
  process.send(box, PutFrame(frame))
}

pub fn put_lobby(box: Subject(Msg), lobby: String) -> Nil {
  process.send(box, PutLobby(lobby))
}

pub fn clear_frame(box: Subject(Msg)) -> Nil {
  process.send(box, ClearFrame)
}

pub fn clear_lobby(box: Subject(Msg)) -> Nil {
  process.send(box, ClearLobby)
}

pub fn ack(box: Subject(Msg)) -> Nil {
  process.send(box, Ack)
}

pub fn stop(box: Subject(Msg)) -> Nil {
  process.send(box, Stop)
}

fn handle(state: State, msg: Msg) -> actor.Next(State, Msg) {
  case msg {
    Push(text) -> {
      let next_queue = case list.length(state.queue) < queue_capacity {
        True -> list.append(state.queue, [text])
        False -> state.queue
      }
      flush(State(..state, queue: next_queue)) |> actor.continue
    }
    PutFrame(frame) -> flush(State(..state, frame: Some(frame))) |> actor.continue
    PutLobby(lobby) -> flush(State(..state, lobby: Some(lobby))) |> actor.continue
    ClearFrame -> actor.continue(State(..state, frame: None))
    ClearLobby -> actor.continue(State(..state, lobby: None))
    Ack -> flush(State(..state, in_flight: False)) |> actor.continue
    Stop -> actor.stop()
  }
}

fn flush(state: State) -> State {
  case state.in_flight {
    True -> state
    False ->
      case state.queue {
        [head, ..rest] -> {
          process.send(state.ws_target, head)
          State(..state, queue: rest, in_flight: True)
        }
        [] ->
          case state.frame {
            Some(frame) -> {
              process.send(state.ws_target, frame)
              State(..state, frame: None, in_flight: True)
            }
            None ->
              case state.lobby {
                Some(lobby) -> {
                  process.send(state.ws_target, lobby)
                  State(..state, lobby: None, in_flight: True)
                }
                None -> state
              }
          }
      }
  }
}
