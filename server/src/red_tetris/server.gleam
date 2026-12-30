//// HTTP and WebSocket front end built on Mist.

import filepath
import gleam/bit_array
import gleam/bytes_tree
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/json
import gleam/list
import gleam/option.{Some}
import gleam/string
import mist.{type Connection, type ResponseData, type WebsocketConnection}
import red_tetris/hub
import red_tetris/outbox
import red_tetris/protocol.{ServerError}
import simplifile

const max_ws_bytes = 4096

type WsState {
  WsState(
    client_id: String,
    box: Subject(outbox.Msg),
    hub_subject: Subject(hub.Msg),
  )
}

pub fn make_handler(
  client_dir: String,
  hub_subject: Subject(hub.Msg),
) -> fn(Request(Connection)) -> Response(ResponseData) {
  fn(req) {
    case request.path_segments(req) {
      ["ws"] -> ws_upgrade(req, hub_subject)
      ["api", "health"] -> health(hub_subject)
      ["api", ..] -> not_found()
      _ -> serve_static(client_dir, req)
    }
  }
}

fn ws_upgrade(
  req: Request(Connection),
  hub_subject: Subject(hub.Msg),
) -> Response(ResponseData) {
  mist.websocket(
    request: req,
    on_init: fn(_conn) {
      let ws_target = process.new_subject()
      let assert Ok(box_started) = outbox.start(ws_target)
      let box = box_started.data
      let client_id = hub.connect(hub_subject, box)
      let selector = process.new_selector() |> process.select(for: ws_target)
      #(WsState(client_id:, box:, hub_subject:), Some(selector))
    },
    handler: handle_ws,
    on_close: fn(state) {
      outbox.stop(state.box)
      hub.disconnect(state.hub_subject, state.client_id)
    },
  )
}

fn handle_ws(
  state: WsState,
  message: mist.WebsocketMessage(String),
  conn: WebsocketConnection,
) -> mist.Next(WsState, String) {
  case message {
    mist.Text(text) -> {
      case bit_array.byte_size(bit_array.from_string(text)) > max_ws_bytes {
        True -> send_bad_message(state.box, "Message too large")
        False ->
          case protocol.decode_client_message(text) {
            Ok(cmd) -> hub.send_command(state.hub_subject, state.client_id, cmd)
            Error(err) -> send_bad_message(state.box, err)
          }
      }
      mist.continue(state)
    }
    mist.Custom(frame) -> {
      let _ = mist.send_text_frame(conn, frame)
      outbox.ack(state.box)
      mist.continue(state)
    }
    mist.Binary(_) -> mist.continue(state)
    mist.Closed | mist.Shutdown -> mist.stop()
  }
}

fn send_bad_message(box: Subject(outbox.Msg), detail: String) -> Nil {
  let payload =
    ServerError(code: "BAD_MESSAGE", message: detail)
    |> protocol.encode_server_message
    |> json.to_string
  outbox.push(box, payload)
}

fn health(hub_subject: Subject(hub.Msg)) -> Response(ResponseData) {
  let #(room_count, player_count) = hub.stats(hub_subject)
  let body =
    json.object([
      #("status", json.string("ok")),
      #("rooms", json.int(room_count)),
      #("players", json.int(player_count)),
    ])
    |> json.to_string
  response.new(200)
  |> response.set_header("content-type", "application/json")
  |> response.set_header("cache-control", "no-cache")
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}

fn not_found() -> Response(ResponseData) {
  response.new(404)
  |> response.set_header("content-type", "text/plain; charset=utf-8")
  |> response.set_body(mist.Bytes(bytes_tree.from_string("Not found")))
}

fn serve_static(
  client_dir: String,
  req: Request(Connection),
) -> Response(ResponseData) {
  case simplifile.read_directory(client_dir) {
    Error(_) -> not_found()
    Ok(entries) -> {
      let files =
        list.filter(entries, fn(name) {
          let full = filepath.join(client_dir, name)
          case simplifile.is_file(full) {
            Ok(True) -> True
            _ -> False
          }
        })
      let raw = trim_leading_slashes(req.path)
      let wanted = case
        !string.is_empty(raw)
        && !string.contains(raw, "/")
        && !string.contains(raw, "\\")
        && list.contains(files, raw)
      {
        True -> Ok(raw)
        False ->
          case list.contains(files, "index.html") {
            True -> Ok("index.html")
            False -> Error(Nil)
          }
      }
      case wanted {
        Error(_) -> not_found()
        Ok(name) -> {
          let full = filepath.join(client_dir, name)
          case simplifile.read_bits(full) {
            Error(_) -> not_found()
            Ok(bits) ->
              response.new(200)
              |> response.set_header("content-type", mime_type(name))
              |> response.set_header("cache-control", "no-cache")
              |> response.set_body(mist.Bytes(bytes_tree.from_bit_array(bits)))
          }
        }
      }
    }
  }
}

fn trim_leading_slashes(path: String) -> String {
  case string.starts_with(path, "/") {
    True -> trim_leading_slashes(string.drop_start(path, 1))
    False -> path
  }
}

fn mime_type(filename: String) -> String {
  case filepath.extension(filename) {
    Ok("html") -> "text/html; charset=utf-8"
    Ok("js") | Ok("mjs") -> "text/javascript; charset=utf-8"
    Ok("wasm") -> "application/wasm"
    Ok("css") -> "text/css; charset=utf-8"
    Ok("svg") -> "image/svg+xml"
    Ok("woff2") -> "font/woff2"
    _ -> "application/octet-stream"
  }
}
