//// Red Tetris Lustre — Lustre v5 browser application entrypoint.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import red_tetris/model.{
  type Cmd, type Model, type Msg, BlurChatInput, Blurred, CaptureKeys, CopyText,
  DecodeError, Flags, Frame, InLobby, InRoom, InviteForgotten, KeyPress,
  KeyPressed, KeyReleased, Offline, PlayTones, Received, Resized, SaveSettings,
  ScheduleInviteForget, ScrollChatBottom, Send, SetAnimating, SetHash, SetMusic,
  SocketClosed, UnlockAudio, Window,
}
import red_tetris/protocol
import red_tetris/sound.{type Tone, type Voice}
import red_tetris/view/arena
import red_tetris/view/home
import red_tetris/view/settings as settings_view
import red_tetris/view/starfield

@external(javascript, "./client_ffi.mjs", "read_settings_json")
fn read_settings_json() -> String

@external(javascript, "./client_ffi.mjs", "save_settings")
fn save_settings_ffi(data: String) -> Nil

@external(javascript, "./client_ffi.mjs", "read_hash")
fn read_hash() -> String

@external(javascript, "./client_ffi.mjs", "set_hash")
fn set_hash_ffi(hash: String) -> Nil

@external(javascript, "./client_ffi.mjs", "read_origin")
fn read_origin() -> String

@external(javascript, "./client_ffi.mjs", "read_window_width")
fn read_window_width() -> Int

@external(javascript, "./client_ffi.mjs", "read_window_height")
fn read_window_height() -> Int

@external(javascript, "./client_ffi.mjs", "read_seed")
fn read_seed() -> Int

@external(javascript, "./client_ffi.mjs", "copy_text")
fn copy_text_ffi(text: String) -> Nil

@external(javascript, "./client_ffi.mjs", "scroll_to_bottom")
fn scroll_to_bottom_ffi(id: String) -> Nil

@external(javascript, "./client_ffi.mjs", "blur_element")
fn blur_element_ffi(id: String) -> Nil

@external(javascript, "./client_ffi.mjs", "schedule_after")
fn schedule_after_ffi(ms: Int, cb: fn() -> Nil) -> Nil

@external(javascript, "./client_ffi.mjs", "setup_runtime")
fn setup_runtime_ffi(
  on_message: fn(String) -> Nil,
  on_close: fn() -> Nil,
  on_key_down: fn(String, Bool, Bool) -> Nil,
  on_key_up: fn(String) -> Nil,
  on_blur: fn() -> Nil,
  on_resize: fn(Int, Int) -> Nil,
  on_frame: fn(Float) -> Nil,
) -> Nil

@external(javascript, "./client_ffi.mjs", "ws_send")
fn ws_send_ffi(data: String) -> Nil

@external(javascript, "./client_ffi.mjs", "set_captured_keys")
fn set_captured_keys_ffi(codes: List(String)) -> Nil

@external(javascript, "./client_ffi.mjs", "set_animating")
fn set_animating_ffi(active: Bool) -> Nil

@external(javascript, "./client_ffi.mjs", "unlock_audio")
fn unlock_audio_ffi() -> Nil

@external(javascript, "./client_ffi.mjs", "play_tone_js")
fn play_tone_ffi(
  wave: String,
  frequency: Float,
  has_glide: Bool,
  glide_to: Float,
  volume: Float,
  delay: Float,
  duration: Float,
) -> Nil

@external(javascript, "./client_ffi.mjs", "start_music_js")
fn start_music_ffi(bpm: Float, volume: Float, voices_json: String) -> Nil

@external(javascript, "./client_ffi.mjs", "stop_music_js")
fn stop_music_ffi() -> Nil

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}

fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let raw_settings = read_settings_json()
  let settings_opt = case raw_settings {
    "" -> None
    s -> Some(s)
  }
  let m =
    model.init(Flags(
      settings_json: settings_opt,
      hash: read_hash(),
      origin: read_origin(),
      width: read_window_width(),
      height: read_window_height(),
      seed: read_seed(),
    ))
  let setup =
    effect.from(fn(dispatch) {
      setup_runtime_ffi(
        fn(raw) {
          case protocol.decode_server_message(raw) {
            Ok(msg) -> dispatch(Received(msg))
            Error(_) -> dispatch(DecodeError)
          }
        },
        fn() { dispatch(SocketClosed) },
        fn(code, repeat, meant_elsewhere) {
          dispatch(KeyPressed(KeyPress(code:, repeat:, meant_elsewhere:)))
        },
        fn(code) { dispatch(KeyReleased(code)) },
        fn() { dispatch(Blurred) },
        fn(w, h) { dispatch(Resized(Window(w, h))) },
        fn(delta) { dispatch(Frame(delta)) },
      )
    })
  #(m, setup)
}

fn update(m: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  let #(next, cmds) = model.update(m, msg)
  #(next, effect.batch(list.map(cmds, run_cmd)))
}

fn run_cmd(cmd: Cmd) -> Effect(Msg) {
  case cmd {
    Send(requests) ->
      effect.from(fn(_) {
        list.each(requests, fn(req) {
          req |> protocol.encode_client_message |> json.to_string |> ws_send_ffi
        })
      })
    UnlockAudio -> effect.from(fn(_) { unlock_audio_ffi() })
    PlayTones(tones) ->
      effect.from(fn(_) { list.each(tones, play_tone) })
    SetMusic(tempo) ->
      effect.from(fn(_) {
        case tempo {
          Some(t) ->
            start_music_ffi(
              t.beats_per_minute,
              t.volume,
              encode_voices(sound.korobeiniki()),
            )
          None -> stop_music_ffi()
        }
      })
    CaptureKeys(codes) ->
      effect.from(fn(_) { set_captured_keys_ffi(codes) })
    SetAnimating(active) ->
      effect.from(fn(_) { set_animating_ffi(active) })
    SaveSettings(data) ->
      effect.from(fn(_) { save_settings_ffi(data) })
    SetHash(hash) ->
      effect.from(fn(_) { set_hash_ffi(hash) })
    CopyText(text) ->
      effect.from(fn(_) { copy_text_ffi(text) })
    ScheduleInviteForget ->
      effect.from(fn(dispatch) {
        schedule_after_ffi(1800, fn() { dispatch(InviteForgotten) })
      })
    ScrollChatBottom ->
      effect.after_paint(fn(_, _) { scroll_to_bottom_ffi(arena.chat_log_id) })
    BlurChatInput ->
      effect.after_paint(fn(_, _) { blur_element_ffi(arena.chat_input_id) })
  }
}

fn play_tone(t: Tone) -> Nil {
  let #(has_glide, glide_to) = case t.glide_to {
    Some(g) -> #(True, g)
    None -> #(False, 0.0)
  }
  play_tone_ffi(
    t.wave,
    t.frequency,
    has_glide,
    glide_to,
    t.volume,
    t.delay,
    t.duration,
  )
}

fn encode_voices(voices: List(Voice)) -> String {
  json.array(voices, fn(v) {
    json.object([
      #("wave", json.string(v.wave)),
      #("volume", json.float(v.volume)),
      #("gate", json.float(v.gate)),
      #(
        "notes",
        json.array(v.notes, fn(pair) {
          json.array([pair.0, pair.1], json.float)
        }),
      ),
    ])
  })
  |> json.to_string
}

fn view(m: Model) -> Element(Msg) {
  html.div([], [
    starfield.view(),
    case m.settings.scanlines {
      True -> html.div([attribute.class("scanlines")], [])
      False -> element.none()
    },
    html.div([attribute.class("app")], [
      case m.place {
        Offline ->
          html.div([attribute.class("offline panel")], [
            html.h1([attribute.class("arcade")], [
              element.text("CONNECTING TO SERVER..."),
            ]),
            html.p([], [
              element.text(
                "Waiting for WebSocket link to Red Tetris Lustre server.",
              ),
            ]),
          ])
        InLobby(_) -> home.view(m)
        InRoom(visit) -> arena.view(m, visit)
      },
    ]),
    settings_view.view(m.panel, m.settings),
  ])
}
