//// Elm/Lustre application state, messages, declarative commands, and pure update logic.

import gleam/float
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import red_tetris/effects.{type Effects}
import red_tetris/input.{type Handling, type Held, Handling}
import red_tetris/protocol.{
  type Action, type ChatLine, type ClientMessage, type Mode, type PlayerState,
  type RoomState, type RoomSummary, type ServerMessage, AddBot, Battle, Chat,
  ChatSaid, CountdownPhase, InPlay, Join, Joined, Left, Marathon, Medium, Move,
  Off, OptionsPatch, PlayingPhase, Rooms, ServerError, SetOptions, Sprint, Start,
  State, Welcome,
}
import red_tetris/settings.{type Settings}
import red_tetris/sound.{type Tone}

pub type Flags {
  Flags(
    settings_json: Option(String),
    hash: String,
    origin: String,
    width: Int,
    height: Int,
    seed: Int,
  )
}

pub type Place {
  Offline
  InLobby(me: String)
  InRoom(Visit)
}

pub type Visit {
  Visit(
    me: String,
    name: String,
    chat: List(ChatLine),
    state: Option(RoomState),
  )
}

pub type Window {
  Window(width: Int, height: Int)
}

pub type Form {
  Form(room: String, player: String, spectate: Bool)
}

pub type Panel {
  Closed
  Open
  Rebinding(Action)
}

pub type KeyPress {
  KeyPress(code: String, repeat: Bool, meant_elsewhere: Bool)
}

pub type Tempo {
  Tempo(beats_per_minute: Float, volume: Float)
}

pub type Invitation {
  Invitation(room: String, player: Option(String))
}

pub type Model {
  Model(
    place: Place,
    rooms: List(RoomSummary),
    form: Form,
    invited: Bool,
    problem: Option(String),
    settings: Settings,
    panel: Panel,
    held: Held,
    effects: Effects,
    draft: String,
    copied: Bool,
    origin: String,
    window: Window,
    tempo: Option(Tempo),
    captured: List(String),
    animating: Bool,
    rng_state: Int,
  )
}

pub type Msg {
  Received(ServerMessage)
  DecodeError
  SocketClosed
  Ask(ClientMessage)
  AskAll(List(ClientMessage))
  FormChanged(Form)
  FormSubmitted
  RoomPicked(name: String, spectate: Bool)
  QuickPlay(Mode)
  DraftChanged(String)
  DraftSubmitted
  InviteCopied
  InviteForgotten
  ProblemDismissed
  PanelChanged(Panel)
  SettingsChanged(Settings)
  KeyPressed(KeyPress)
  KeyReleased(String)
  Blurred
  Perform(Action)
  Frame(Float)
  Resized(Window)
  Noop
}

pub type Cmd {
  Send(List(ClientMessage))
  UnlockAudio
  PlayTones(List(Tone))
  SetMusic(Option(Tempo))
  CaptureKeys(List(String))
  SetAnimating(Bool)
  SaveSettings(String)
  SetHash(String)
  CopyText(String)
  ScheduleInviteForget
  ScrollChatBottom
  BlurChatInput
}

pub fn parse_invitation(hash: String) -> Option(Invitation) {
  let stripped = case string.starts_with(hash, "#") {
    True -> string.drop_start(hash, 1)
    False -> hash
  }
  case string.is_empty(stripped) {
    True -> None
    False ->
      case string.split(stripped, "[") {
        [room] ->
          case protocol.parse_name(room) {
            Ok(name) -> Some(Invitation(room: name, player: None))
            Error(_) -> None
          }
        [room, rest] ->
          case string.ends_with(rest, "]") {
            True ->
              case
                protocol.parse_name(room),
                protocol.parse_name(string.drop_end(rest, 1))
              {
                Ok(r), Ok(p) -> Some(Invitation(room: r, player: Some(p)))
                _, _ -> None
              }
            False -> None
          }
        _ -> None
      }
  }
}

pub fn init(flags: Flags) -> Model {
  let invitation = parse_invitation(flags.hash)
  let room = case invitation {
    Some(inv) -> inv.room
    None -> "arena"
  }
  let player = case invitation {
    Some(Invitation(_, Some(p))) -> p
    _ -> ""
  }
  let invited = case invitation {
    Some(Invitation(_, Some(_))) -> True
    _ -> False
  }
  let prefs = case flags.settings_json {
    Some(raw) -> settings.from_json_string(raw)
    None -> settings.default_settings()
  }
  Model(
    place: Offline,
    rooms: [],
    form: Form(room: room, player: player, spectate: False),
    invited: invited,
    problem: None,
    settings: prefs,
    panel: Closed,
    held: input.nothing_held(),
    effects: effects.init(flags.seed),
    draft: "",
    copied: False,
    origin: flags.origin,
    window: Window(width: flags.width, height: flags.height),
    tempo: None,
    captured: [],
    animating: False,
    rng_state: u32(flags.seed + 0x9e37_79b9),
  )
}

pub fn handling(model: Model) -> Handling {
  Handling(
    delayed_shift: model.settings.delayed_shift,
    repeat_rate: model.settings.repeat_rate,
    soft_drop_rate: model.settings.soft_drop_rate,
  )
}

pub fn self_player(me: String, room: RoomState) -> Option(PlayerState) {
  case list.find(room.players, fn(p) { p.id == me }) {
    Ok(player) -> Some(player)
    Error(_) -> None
  }
}

pub fn is_playing(model: Model) -> Bool {
  case model.place {
    InRoom(Visit(me, _, _, Some(room))) ->
      protocol.phase_view(room) == PlayingPhase
      && option.map(self_player(me, room), fn(p) { p.status }) == Some(InPlay)
    _ -> False
  }
}

pub fn needs_animation(model: Model) -> Bool {
  effects.is_active(model.effects)
  || { input.is_holding(model.held) && is_playing(model) }
}

pub fn update(model: Model, msg: Msg) -> #(Model, List(Cmd)) {
  let #(next, cmds) = step(model, msg)
  synchronise(next, cmds)
}

fn step(model: Model, msg: Msg) -> #(Model, List(Cmd)) {
  case msg {
    Received(message) -> receive(model, message)
    DecodeError -> #(
      Model(
        ..model,
        problem: Some(
          "The server sent something this page doesn't understand. Try reloading.",
        ),
      ),
      [],
    )
    SocketClosed -> #(Model(..model, place: Offline, rooms: []), [])
    Ask(request) -> #(model, ask([request]))
    AskAll(requests) -> #(
      Model(..model, problem: None),
      [UnlockAudio, ..ask(requests)],
    )
    FormChanged(form) -> #(Model(..model, form: form), [])
    FormSubmitted -> submit(model)
    RoomPicked(name, spectate) -> {
      let #(player, next) = player_name_or(model, "Pilot")
      #(
        Model(..next, problem: None),
        [UnlockAudio, ..ask([Join(room: name, player: player, spectate: spectate)])],
      )
    }
    QuickPlay(mode) -> {
      let #(suffix, next) = random_suffix(model)
      let #(player, next) = player_name_or(next, "Player")
      let requests = quick_play_requests(mode, suffix, player)
      #(Model(..next, problem: None), [UnlockAudio, ..ask(requests)])
    }
    DraftChanged(draft) -> #(Model(..model, draft: draft), [])
    DraftSubmitted ->
      case string.is_empty(string.trim(model.draft)) {
        True -> #(model, [])
        False -> #(Model(..model, draft: ""), ask([Chat(model.draft)]))
      }
    InviteCopied ->
      case model.place {
        InRoom(visit) -> #(
          Model(..model, copied: True),
          [
            CopyText(model.origin <> "/#" <> visit.name),
            ScheduleInviteForget,
          ],
        )
        _ -> #(model, [])
      }
    InviteForgotten -> #(Model(..model, copied: False), [])
    ProblemDismissed -> #(Model(..model, problem: None), [])
    PanelChanged(panel) -> #(
      Model(..model, panel: panel, held: input.nothing_held()),
      [],
    )
    SettingsChanged(prefs) -> change_settings(model, prefs)
    KeyPressed(key) -> press_key(model, key)
    KeyReleased(code) ->
      case settings.action_for(model.settings, code) {
        Some(action) -> #(
          Model(..model, held: input.release(handling(model), action, model.held)),
          [],
        )
        None -> #(model, [])
      }
    Blurred -> #(Model(..model, held: input.nothing_held()), [])
    Perform(action) -> #(model, perform(model.settings, [action]))
    Frame(elapsed) -> {
      let delta = float.min(50.0, float.max(0.0, elapsed))
      let #(next_held, actions) = case is_playing(model) {
        True -> input.advance(handling(model), delta, model.held)
        False -> #(model.held, [])
      }
      let next_fx = effects.advance(delta, model.effects)
      #(
        Model(..model, held: next_held, effects: next_fx),
        perform(model.settings, actions),
      )
    }
    Resized(window) -> #(Model(..model, window: window), [])
    Noop -> #(model, [])
  }
}

fn receive(model: Model, message: ServerMessage) -> #(Model, List(Cmd)) {
  case message, model.place {
    Welcome(id), _ -> {
      let greeted = Model(..model, place: InLobby(me: id), invited: False)
      case model.invited {
        True -> submit(greeted)
        False -> #(greeted, [])
      }
    }
    Rooms(rooms), _ -> #(Model(..model, rooms: rooms), [])
    Joined(room, chat), place -> #(
      Model(
        ..model,
        place: InRoom(Visit(me: id_in(place), name: room, chat: chat, state: None)),
        problem: None,
      ),
      [ScrollChatBottom],
    )
    State(room), InRoom(visit) -> enter_state(model, visit, room)
    ChatSaid(line), InRoom(visit) -> {
      let keep = list.length(visit.chat) - 49
      let next_chat =
        case keep > 0 {
          True -> list.drop(visit.chat, keep)
          False -> visit.chat
        }
        |> list.append([line])
      #(
        Model(..model, place: InRoom(Visit(..visit, chat: next_chat))),
        [ScrollChatBottom],
      )
    }
    Left(reason), place -> #(
      Model(..model, place: InLobby(me: id_in(place)), problem: reason),
      [SetHash("")],
    )
    ServerError(_, msg), _ -> #(Model(..model, problem: Some(msg)), [])
    _, _ -> #(model, [])
  }
}

fn id_in(place: Place) -> String {
  case place {
    InLobby(me) -> me
    InRoom(Visit(me, _, _, _)) -> me
    Offline -> ""
  }
}

fn enter_state(
  model: Model,
  visit: Visit,
  room: RoomState,
) -> #(Model, List(Cmd)) {
  let before = option.map(visit.state, protocol.phase_view)
  let next_phase = protocol.phase_view(room)
  let player = self_player(visit.me, room)
  let seen = case visit.state {
    Some(prev) ->
      case self_player(visit.me, prev) {
        Some(p) -> p.fx.serial
        None -> 0
      }
    None -> 0
  }
  let news = case player {
    Some(p) if p.fx.serial != seen -> p.fx.events
    _ -> []
  }
  let beep = case before, next_phase {
    Some(CountdownPhase(_)), PlayingPhase -> sound.go()
    previous, CountdownPhase(_) if previous != Some(next_phase) ->
      sound.countdown()
    _, _ -> []
  }
  let match_begins = case before, next_phase {
    Some(CountdownPhase(_)), CountdownPhase(_) -> False
    _, CountdownPhase(_) -> True
    _, _ -> False
  }
  let next_effects = case news {
    [] -> model.effects
    _ ->
      effects.trigger(room.rows, model.settings.shake, news, model.effects)
  }
  let tones = list.append(beep, list.flat_map(news, sound.for_fx))
  let cmds =
    play(model.settings, tones)
    |> append_if(visit.state == None, {
      let suffix = case player {
        Some(p) -> "[" <> p.name <> "]"
        None -> ""
      }
      SetHash(visit.name <> suffix)
    })
    |> append_if(match_begins, BlurChatInput)

  #(
    Model(
      ..model,
      place: InRoom(Visit(..visit, state: Some(room))),
      effects: next_effects,
    ),
    cmds,
  )
}

fn submit(model: Model) -> #(Model, List(Cmd)) {
  case
    protocol.parse_name(model.form.room),
    protocol.parse_name(model.form.player)
  {
    Ok(room), Ok(player) -> #(
      Model(..model, problem: None),
      [
        UnlockAudio,
        ..ask([Join(room: room, player: player, spectate: model.form.spectate)])
      ],
    )
    _, _ -> #(
      Model(
        ..model,
        problem: Some(
          "Use 2-16 letters, numbers, _ or - for both Room and Player name.",
        ),
      ),
      [],
    )
  }
}

fn quick_play_requests(
  mode: Mode,
  suffix: String,
  player: String,
) -> List(ClientMessage) {
  let empty = protocol.empty_options_patch()
  case mode {
    Battle -> [
      Join(room: "VS-" <> suffix, player: player, spectate: False),
      AddBot(difficulty: Medium),
      Start,
    ]
    Sprint -> [
      Join(room: "40L-" <> suffix, player: player, spectate: False),
      SetOptions(OptionsPatch(..empty, mode: Some(Sprint), garbage: Some(Off))),
      Start,
    ]
    Marathon -> [
      Join(room: "MAR-" <> suffix, player: player, spectate: False),
      SetOptions(OptionsPatch(..empty, mode: Some(Marathon), garbage: Some(Off))),
      Start,
    ]
  }
}

fn change_settings(model: Model, prefs: Settings) -> #(Model, List(Cmd)) {
  #(
    Model(..model, settings: prefs),
    [SaveSettings(settings.encode_to_json(prefs))],
  )
}

fn press_key(model: Model, key: KeyPress) -> #(Model, List(Cmd)) {
  case model.panel {
    Rebinding(action) ->
      case key.code == "Escape" {
        True -> #(Model(..model, panel: Open), [])
        False ->
          change_settings(
            Model(..model, panel: Open),
            settings.bind(model.settings, action, key.code),
          )
      }
    Open ->
      case key.code == "Escape" {
        True -> #(Model(..model, panel: Closed), [])
        False -> #(model, [])
      }
    Closed ->
      case settings.action_for(model.settings, key.code) {
        Some(action) ->
          case key.repeat || key.meant_elsewhere || !is_playing(model) {
            True -> #(model, [])
            False -> #(
              Model(
                ..model,
                held: input.press(handling(model), action, model.held),
              ),
              perform(model.settings, [action]),
            )
          }
        None -> #(model, [])
      }
  }
}

fn ask(requests: List(ClientMessage)) -> List(Cmd) {
  case requests {
    [] -> []
    _ -> [Send(requests)]
  }
}

fn perform(prefs: Settings, actions: List(Action)) -> List(Cmd) {
  case actions {
    [] -> []
    _ -> {
      let distinct = list.unique(actions)
      let moves = list.map(actions, Move)
      let tones = list.flat_map(distinct, sound.for_action)
      list.append(ask(moves), play(prefs, tones))
    }
  }
}

fn play(prefs: Settings, tones: List(Tone)) -> List(Cmd) {
  case prefs.sound && prefs.sound_volume >. 0.0 && !list.is_empty(tones) {
    True -> [PlayTones(sound.scaled(prefs.sound_volume, tones))]
    False -> []
  }
}

fn synchronise(model: Model, cmds: List(Cmd)) -> #(Model, List(Cmd)) {
  let tempo = tempo_for(model)
  let captured = case model.panel {
    Rebinding(_) -> ["*"]
    Open -> []
    Closed ->
      case is_playing(model) {
        True -> settings.codes(model.settings)
        False -> []
      }
  }
  let animating = needs_animation(model)
  let extra =
    []
    |> append_if(tempo != model.tempo, SetMusic(tempo))
    |> append_if(captured != model.captured, CaptureKeys(captured))
    |> append_if(animating != model.animating, SetAnimating(animating))
  #(
    Model(..model, tempo: tempo, captured: captured, animating: animating),
    list.append(cmds, extra),
  )
}

fn tempo_for(model: Model) -> Option(Tempo) {
  case model.place {
    InRoom(Visit(me, _, _, Some(room))) ->
      case
        model.settings.music
        && model.settings.music_volume >. 0.0
        && is_under_way(protocol.phase_view(room))
      {
        True -> {
          let bpm = case stack_height(self_player(me, room)) >= int.max(12, room.rows - 6) {
            True -> 164.0
            False -> 144.0
          }
          Some(Tempo(beats_per_minute: bpm, volume: model.settings.music_volume))
        }
        False -> None
      }
    _ -> None
  }
}

fn is_under_way(phase: protocol.PhaseView) -> Bool {
  case phase {
    CountdownPhase(_) | PlayingPhase -> True
    _ -> False
  }
}

fn stack_height(player: Option(PlayerState)) -> Int {
  case player {
    Some(p) ->
      case p.game {
        Some(g) -> list.fold(g.spectrum, 0, int.max)
        None -> 0
      }
    None -> 0
  }
}

pub fn player_name_or(model: Model, prefix: String) -> #(String, Model) {
  case protocol.parse_name(model.form.player) {
    Ok(name) -> #(name, model)
    Error(_) -> {
      let #(n, next) = next_int(model, 90)
      #(prefix <> int.to_string(10 + n), next)
    }
  }
}

fn random_suffix(model: Model) -> #(String, Model) {
  let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  let chars = string.to_graphemes(alphabet)
  random_suffix_loop(chars, 4, [], model)
}

fn random_suffix_loop(
  chars: List(String),
  left: Int,
  out: List(String),
  model: Model,
) -> #(String, Model) {
  case left <= 0 {
    True -> #(string.concat(list.reverse(out)), model)
    False -> {
      let #(idx, m2) = next_int(model, 36)
      let ch = pick_char(chars, idx)
      random_suffix_loop(chars, left - 1, [ch, ..out], m2)
    }
  }
}

fn pick_char(chars: List(String), index: Int) -> String {
  case chars, index {
    [head, ..], 0 -> head
    [_, ..tail], n if n > 0 -> pick_char(tail, n - 1)
    _, _ -> "A"
  }
}

fn append_if(items: List(a), cond: Bool, value: a) -> List(a) {
  case cond {
    True -> list.append(items, [value])
    False -> items
  }
}

const mask32 = 0xffff_ffff

const mask16 = 0xffff

fn u32(x: Int) -> Int {
  int.bitwise_and(x, mask32)
}

fn mul32(a: Int, b: Int) -> Int {
  let a_lo = int.bitwise_and(a, mask16)
  let a_hi = int.bitwise_and(int.bitwise_shift_right(a, 16), mask16)
  let b_lo = int.bitwise_and(b, mask16)
  let b_hi = int.bitwise_and(int.bitwise_shift_right(b, 16), mask16)
  let mid = int.bitwise_and(a_hi * b_lo + a_lo * b_hi, mask16)
  u32(int.bitwise_shift_left(mid, 16) + a_lo * b_lo)
}

fn next_int(model: Model, max: Int) -> #(Int, Model) {
  let s = u32(model.rng_state + 0x6d2b_79f5)
  let t1 =
    mul32(
      int.bitwise_exclusive_or(s, int.bitwise_shift_right(s, 15)),
      int.bitwise_or(1, s),
    )
  let t2 =
    u32(int.bitwise_exclusive_or(
      u32(
        t1
        + mul32(
          int.bitwise_exclusive_or(t1, int.bitwise_shift_right(t1, 7)),
          int.bitwise_or(61, t1),
        ),
      ),
      t1,
    ))
  let value = u32(int.bitwise_exclusive_or(t2, int.bitwise_shift_right(t2, 14)))
  let u = int.to_float(value) /. 4_294_967_296.0
  let n = float.round(float.floor(u *. int.to_float(max)))
  #(n, Model(..model, rng_state: s))
}

