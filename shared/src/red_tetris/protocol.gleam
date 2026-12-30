//// Shared JSON wire protocol for Red Tetris Lustre.
////
//// Wire-compatible with Red Tetris V2, V3 (Haskell/Elm), and V4 (Rust/WASM).

import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// Validate and trim a room or player name.
///
/// Names must be 2-16 ASCII characters consisting of letters, digits, `_`, or `-`.
pub fn parse_name(raw: String) -> Result(String, Nil) {
  let trimmed = string.trim(raw)
  let codepoints = string.to_utf_codepoints(trimmed)
  let len = list.length(codepoints)
  case len >= 2 && len <= 16 && list.all(codepoints, is_name_codepoint) {
    True -> Ok(trimmed)
    False -> Error(Nil)
  }
}

fn is_name_codepoint(cp: UtfCodepoint) -> Bool {
  let n = string.utf_codepoint_to_int(cp)
  { n >= 48 && n <= 57 }
  || { n >= 65 && n <= 90 }
  || { n >= 97 && n <= 122 }
  || n == 95
  || n == 45
}

pub type Mode {
  Battle
  Marathon
  Sprint
}

pub const all_modes = [Battle, Sprint, Marathon]

pub fn mode_to_string(mode: Mode) -> String {
  case mode {
    Battle -> "battle"
    Marathon -> "marathon"
    Sprint -> "sprint"
  }
}

pub fn mode_display_name(mode: Mode) -> String {
  case mode {
    Battle -> "BATTLE"
    Marathon -> "MARATHON"
    Sprint -> "SPRINT 40L"
  }
}

pub fn mode_decoder() -> decode.Decoder(Mode) {
  use raw <- decode.then(decode.string)
  case raw {
    "battle" -> decode.success(Battle)
    "marathon" -> decode.success(Marathon)
    "sprint" -> decode.success(Sprint)
    _ -> decode.failure(Battle, "Mode")
  }
}

pub fn encode_mode(mode: Mode) -> json.Json {
  json.string(mode_to_string(mode))
}

pub type GarbageStyle {
  Holes
  Indestructible
  Off
}

pub const all_garbage_styles = [Holes, Indestructible, Off]

pub fn garbage_style_to_string(style: GarbageStyle) -> String {
  case style {
    Holes -> "holes"
    Indestructible -> "indestructible"
    Off -> "off"
  }
}

pub fn garbage_style_decoder() -> decode.Decoder(GarbageStyle) {
  use raw <- decode.then(decode.string)
  case raw {
    "holes" -> decode.success(Holes)
    "indestructible" -> decode.success(Indestructible)
    "off" -> decode.success(Off)
    _ -> decode.failure(Holes, "GarbageStyle")
  }
}

pub fn encode_garbage_style(style: GarbageStyle) -> json.Json {
  json.string(garbage_style_to_string(style))
}

pub type Targeting {
  Everyone
  Random
  Leader
}

pub const all_targetings = [Everyone, Random, Leader]

pub fn targeting_to_string(targeting: Targeting) -> String {
  case targeting {
    Everyone -> "all"
    Random -> "random"
    Leader -> "leader"
  }
}

pub fn targeting_decoder() -> decode.Decoder(Targeting) {
  use raw <- decode.then(decode.string)
  case raw {
    "all" -> decode.success(Everyone)
    "random" -> decode.success(Random)
    "leader" -> decode.success(Leader)
    _ -> decode.failure(Everyone, "Targeting")
  }
}

pub fn encode_targeting(targeting: Targeting) -> json.Json {
  json.string(targeting_to_string(targeting))
}

pub type Difficulty {
  Easy
  Medium
  Hard
  Master
}

pub const all_difficulties = [Easy, Medium, Hard, Master]

pub fn difficulty_to_string(difficulty: Difficulty) -> String {
  case difficulty {
    Easy -> "easy"
    Medium -> "medium"
    Hard -> "hard"
    Master -> "master"
  }
}

pub fn difficulty_display_name(difficulty: Difficulty) -> String {
  case difficulty {
    Easy -> "EASY"
    Medium -> "MED"
    Hard -> "HARD"
    Master -> "MASTER"
  }
}

pub fn difficulty_decoder() -> decode.Decoder(Difficulty) {
  use raw <- decode.then(decode.string)
  case raw {
    "easy" -> decode.success(Easy)
    "medium" -> decode.success(Medium)
    "hard" -> decode.success(Hard)
    "master" -> decode.success(Master)
    _ -> decode.failure(Easy, "Difficulty")
  }
}

pub fn encode_difficulty(difficulty: Difficulty) -> json.Json {
  json.string(difficulty_to_string(difficulty))
}

pub type Action {
  MoveLeft
  MoveRight
  SoftDrop
  HardDrop
  RotateClockwise
  RotateCounterClockwise
  RotateHalf
  Hold
}

pub const all_actions = [
  MoveLeft,
  MoveRight,
  SoftDrop,
  HardDrop,
  RotateClockwise,
  RotateCounterClockwise,
  RotateHalf,
  Hold,
]

pub fn action_to_string(action: Action) -> String {
  case action {
    MoveLeft -> "left"
    MoveRight -> "right"
    SoftDrop -> "down"
    HardDrop -> "drop"
    RotateClockwise -> "cw"
    RotateCounterClockwise -> "ccw"
    RotateHalf -> "180"
    Hold -> "hold"
  }
}

pub fn action_decoder() -> decode.Decoder(Action) {
  use raw <- decode.then(decode.string)
  case raw {
    "left" -> decode.success(MoveLeft)
    "right" -> decode.success(MoveRight)
    "down" -> decode.success(SoftDrop)
    "drop" -> decode.success(HardDrop)
    "cw" -> decode.success(RotateClockwise)
    "ccw" -> decode.success(RotateCounterClockwise)
    "180" -> decode.success(RotateHalf)
    "hold" -> decode.success(Hold)
    _ -> decode.failure(MoveLeft, "Action")
  }
}

pub fn encode_action(action: Action) -> json.Json {
  json.string(action_to_string(action))
}

pub type Options {
  Options(
    mode: Mode,
    start_level: Int,
    garbage: GarbageStyle,
    targeting: Targeting,
    ground_resizer: Bool,
  )
}

pub fn default_options() -> Options {
  Options(
    mode: Battle,
    start_level: 1,
    garbage: Holes,
    targeting: Everyone,
    ground_resizer: False,
  )
}

pub fn encode_options(options: Options) -> json.Json {
  json.object([
    #("mode", encode_mode(options.mode)),
    #("startLevel", json.int(options.start_level)),
    #("garbage", encode_garbage_style(options.garbage)),
    #("targeting", encode_targeting(options.targeting)),
    #("groundResizer", json.bool(options.ground_resizer)),
  ])
}

pub fn options_decoder() -> decode.Decoder(Options) {
  use mode <- decode.field("mode", mode_decoder())
  use start_level <- decode.field("startLevel", decode.int)
  use garbage <- decode.field("garbage", garbage_style_decoder())
  use targeting <- decode.field("targeting", targeting_decoder())
  use ground_resizer <- decode.field("groundResizer", decode.bool)
  decode.success(Options(mode:, start_level:, garbage:, targeting:, ground_resizer:))
}

pub type OptionsPatch {
  OptionsPatch(
    mode: Option(Mode),
    start_level: Option(Int),
    garbage: Option(GarbageStyle),
    targeting: Option(Targeting),
    ground_resizer: Option(Bool),
  )
}

pub fn empty_options_patch() -> OptionsPatch {
  OptionsPatch(
    mode: None,
    start_level: None,
    garbage: None,
    targeting: None,
    ground_resizer: None,
  )
}

fn push_optional(
  fields: List(#(String, json.Json)),
  key: String,
  value: Option(a),
  encoder: fn(a) -> json.Json,
) -> List(#(String, json.Json)) {
  case value {
    Some(v) -> [#(key, encoder(v)), ..fields]
    None -> fields
  }
}

pub fn encode_options_patch_fields(patch: OptionsPatch) -> List(#(String, json.Json)) {
  []
  |> push_optional("groundResizer", patch.ground_resizer, json.bool)
  |> push_optional("targeting", patch.targeting, encode_targeting)
  |> push_optional("garbage", patch.garbage, encode_garbage_style)
  |> push_optional("startLevel", patch.start_level, json.int)
  |> push_optional("mode", patch.mode, encode_mode)
}

pub fn options_patch_decoder() -> decode.Decoder(OptionsPatch) {
  use mode <- decode.optional_field("mode", None, decode.optional(mode_decoder()))
  use start_level <- decode.optional_field(
    "startLevel",
    None,
    decode.optional(decode.int),
  )
  use garbage <- decode.optional_field(
    "garbage",
    None,
    decode.optional(garbage_style_decoder()),
  )
  use targeting <- decode.optional_field(
    "targeting",
    None,
    decode.optional(targeting_decoder()),
  )
  use ground_resizer <- decode.optional_field(
    "groundResizer",
    None,
    decode.optional(decode.bool),
  )
  decode.success(OptionsPatch(
    mode:,
    start_level:,
    garbage:,
    targeting:,
    ground_resizer:,
  ))
}

pub type ClientMessage {
  Join(room: String, player: String, spectate: Bool)
  Leave
  SetOptions(OptionsPatch)
  ToggleSpectate
  AddBot(difficulty: Difficulty)
  Kick(id: String)
  Start
  Move(action: Action)
  Chat(text: String)
}

pub fn encode_client_message(msg: ClientMessage) -> json.Json {
  case msg {
    Join(room, player, spectate) ->
      json.object([
        #("type", json.string("join")),
        #("room", json.string(room)),
        #("player", json.string(player)),
        #("spectate", json.bool(spectate)),
      ])
    Leave -> json.object([#("type", json.string("leave"))])
    SetOptions(patch) ->
      json.object([
        #("type", json.string("options")),
        ..encode_options_patch_fields(patch)
      ])
    ToggleSpectate -> json.object([#("type", json.string("toggleSpectate"))])
    AddBot(difficulty) ->
      json.object([
        #("type", json.string("addBot")),
        #("difficulty", encode_difficulty(difficulty)),
      ])
    Kick(id) ->
      json.object([
        #("type", json.string("kick")),
        #("id", json.string(id)),
      ])
    Start -> json.object([#("type", json.string("start"))])
    Move(action) ->
      json.object([
        #("type", json.string("move")),
        #("action", encode_action(action)),
      ])
    Chat(text) ->
      json.object([
        #("type", json.string("chat")),
        #("text", json.string(text)),
      ])
  }
}

fn name_decoder() -> decode.Decoder(String) {
  use raw <- decode.then(decode.string)
  case parse_name(raw) {
    Ok(name) -> decode.success(name)
    Error(_) ->
      decode.failure(
        "",
        "Room and player names must be 2-16 characters (letters, numbers, _ or -).",
      )
  }
}

pub fn client_message_decoder() -> decode.Decoder(ClientMessage) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "join" -> {
      use room <- decode.field("room", name_decoder())
      use player <- decode.field("player", name_decoder())
      use spectate <- decode.optional_field("spectate", False, decode.bool)
      decode.success(Join(room:, player:, spectate:))
    }
    "leave" -> decode.success(Leave)
    "options" -> {
      use patch <- decode.then(options_patch_decoder())
      decode.success(SetOptions(patch))
    }
    "toggleSpectate" -> decode.success(ToggleSpectate)
    "addBot" -> {
      use difficulty <- decode.field("difficulty", difficulty_decoder())
      decode.success(AddBot(difficulty:))
    }
    "kick" -> {
      use id <- decode.field("id", decode.string)
      decode.success(Kick(id:))
    }
    "start" -> decode.success(Start)
    "move" -> {
      use action <- decode.field("action", action_decoder())
      decode.success(Move(action:))
    }
    "chat" -> {
      use text <- decode.field("text", decode.string)
      decode.success(Chat(text:))
    }
    _ -> decode.failure(Leave, "ClientMessage")
  }
}

pub fn decode_client_message(raw: String) -> Result(ClientMessage, String) {
  json.parse(raw, client_message_decoder())
  |> result.map_error(fn(_) { "Invalid client message" })
}

pub type RoomSummary {
  RoomSummary(
    name: String,
    phase: String,
    mode: Mode,
    humans: Int,
    players: List(String),
  )
}

pub fn encode_room_summary(summary: RoomSummary) -> json.Json {
  json.object([
    #("name", json.string(summary.name)),
    #("phase", json.string(summary.phase)),
    #("mode", encode_mode(summary.mode)),
    #("humans", json.int(summary.humans)),
    #("players", json.array(summary.players, json.string)),
  ])
}

pub fn room_summary_decoder() -> decode.Decoder(RoomSummary) {
  use name <- decode.field("name", decode.string)
  use phase <- decode.field("phase", decode.string)
  use mode <- decode.field("mode", mode_decoder())
  use humans <- decode.field("humans", decode.int)
  use players <- decode.field("players", decode.list(decode.string))
  decode.success(RoomSummary(name:, phase:, mode:, humans:, players:))
}

pub type ChatLine {
  ChatLine(id: Int, sender: Option(String), text: String)
}

pub fn encode_chat_line(line: ChatLine) -> json.Json {
  json.object([
    #("id", json.int(line.id)),
    #("sender", json.nullable(line.sender, json.string)),
    #("text", json.string(line.text)),
  ])
}

pub fn chat_line_decoder() -> decode.Decoder(ChatLine) {
  use id <- decode.field("id", decode.int)
  use sender <- decode.field("sender", decode.optional(decode.string))
  use text <- decode.field("text", decode.string)
  decode.success(ChatLine(id:, sender:, text:))
}

pub type PhaseView {
  LobbyPhase
  CountdownPhase(Int)
  PlayingPhase
  FinishedPhase(Option(String))
}

pub type RoomState {
  RoomState(
    name: String,
    phase: String,
    countdown: Int,
    winner: Option(String),
    elapsed: Int,
    rows: Int,
    options: Options,
    players: List(PlayerState),
  )
}

pub fn phase_view(state: RoomState) -> PhaseView {
  case state.phase {
    "countdown" -> CountdownPhase(state.countdown)
    "playing" -> PlayingPhase
    "finished" -> FinishedPhase(state.winner)
    _ -> LobbyPhase
  }
}

pub type PlayerStatus {
  Spectating
  Ready
  InPlay
  Won
  Lost
}

pub fn player_status_to_string(status: PlayerStatus) -> String {
  case status {
    Spectating -> "spectator"
    Ready -> "ready"
    InPlay -> "playing"
    Won -> "won"
    Lost -> "lost"
  }
}

pub fn encode_player_status(status: PlayerStatus) -> json.Json {
  json.string(player_status_to_string(status))
}

pub fn player_status_decoder() -> decode.Decoder(PlayerStatus) {
  use raw <- decode.then(decode.string)
  case raw {
    "spectator" -> decode.success(Spectating)
    "ready" -> decode.success(Ready)
    "playing" -> decode.success(InPlay)
    "won" -> decode.success(Won)
    "lost" -> decode.success(Lost)
    _ -> decode.failure(Ready, "PlayerStatus")
  }
}

pub type ClearStyle {
  Plain
  Tetris
  Spin
  Perfect
}

pub fn clear_style_to_string(style: ClearStyle) -> String {
  case style {
    Plain -> "plain"
    Tetris -> "tetris"
    Spin -> "spin"
    Perfect -> "perfect"
  }
}

pub fn encode_clear_style(style: ClearStyle) -> json.Json {
  json.string(clear_style_to_string(style))
}

pub fn clear_style_decoder() -> decode.Decoder(ClearStyle) {
  use raw <- decode.then(decode.string)
  case raw {
    "plain" -> decode.success(Plain)
    "tetris" -> decode.success(Tetris)
    "spin" -> decode.success(Spin)
    "perfect" -> decode.success(Perfect)
    _ -> decode.failure(Plain, "ClearStyle")
  }
}

pub type FxEvent {
  ClearEvent(
    label: String,
    style: ClearStyle,
    rows: List(Int),
    lines: Int,
    combo: Int,
    back_to_back: Bool,
    attack: Int,
  )
  HardDropEvent
  GarbageEvent(lines: Int)
  LevelUpEvent(level: Int)
  KnockoutEvent(label: String)
  VictoryEvent(label: String)
}

pub fn encode_fx_event(fx: FxEvent) -> json.Json {
  case fx {
    ClearEvent(label, style, rows, lines, combo, back_to_back, attack) ->
      json.object([
        #("type", json.string("clear")),
        #("label", json.string(label)),
        #("style", encode_clear_style(style)),
        #("rows", json.array(rows, json.int)),
        #("lines", json.int(lines)),
        #("combo", json.int(combo)),
        #("backToBack", json.bool(back_to_back)),
        #("attack", json.int(attack)),
      ])
    HardDropEvent -> json.object([#("type", json.string("hardDrop"))])
    GarbageEvent(lines) ->
      json.object([
        #("type", json.string("garbage")),
        #("lines", json.int(lines)),
      ])
    LevelUpEvent(level) ->
      json.object([
        #("type", json.string("levelUp")),
        #("level", json.int(level)),
      ])
    KnockoutEvent(label) ->
      json.object([
        #("type", json.string("knockout")),
        #("label", json.string(label)),
      ])
    VictoryEvent(label) ->
      json.object([
        #("type", json.string("victory")),
        #("label", json.string(label)),
      ])
  }
}

pub fn fx_event_decoder() -> decode.Decoder(FxEvent) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "clear" -> {
      use label <- decode.field("label", decode.string)
      use style <- decode.field("style", clear_style_decoder())
      use rows <- decode.field("rows", decode.list(decode.int))
      use lines <- decode.field("lines", decode.int)
      use combo <- decode.field("combo", decode.int)
      use back_to_back <- decode.field("backToBack", decode.bool)
      use attack <- decode.field("attack", decode.int)
      decode.success(ClearEvent(
        label:,
        style:,
        rows:,
        lines:,
        combo:,
        back_to_back:,
        attack:,
      ))
    }
    "hardDrop" -> decode.success(HardDropEvent)
    "garbage" -> {
      use lines <- decode.field("lines", decode.int)
      decode.success(GarbageEvent(lines:))
    }
    "levelUp" -> {
      use level <- decode.field("level", decode.int)
      decode.success(LevelUpEvent(level:))
    }
    "knockout" -> {
      use label <- decode.field("label", decode.string)
      decode.success(KnockoutEvent(label:))
    }
    "victory" -> {
      use label <- decode.field("label", decode.string)
      decode.success(VictoryEvent(label:))
    }
    _ -> decode.failure(HardDropEvent, "FxEvent")
  }
}

pub type FxEnvelope {
  FxEnvelope(serial: Int, events: List(FxEvent))
}

pub fn encode_fx_envelope(fx: FxEnvelope) -> json.Json {
  json.object([
    #("serial", json.int(fx.serial)),
    #("events", json.array(fx.events, encode_fx_event)),
  ])
}

pub fn fx_envelope_decoder() -> decode.Decoder(FxEnvelope) {
  use serial <- decode.field("serial", decode.int)
  use events <- decode.field("events", decode.list(fx_event_decoder()))
  decode.success(FxEnvelope(serial:, events:))
}

pub type IncomingAttack {
  IncomingAttack(lines: Int, delay: Int)
}

pub fn encode_incoming_attack(attack: IncomingAttack) -> json.Json {
  json.object([
    #("lines", json.int(attack.lines)),
    #("delay", json.int(attack.delay)),
  ])
}

pub fn incoming_attack_decoder() -> decode.Decoder(IncomingAttack) {
  use lines <- decode.field("lines", decode.int)
  use delay <- decode.field("delay", decode.int)
  decode.success(IncomingAttack(lines:, delay:))
}

pub type GameView {
  GameView(
    board: List(String),
    piece: Option(String),
    cells: List(#(Int, Int)),
    ghost: List(#(Int, Int)),
    hold: Option(String),
    can_hold: Bool,
    next: String,
    incoming: List(IncomingAttack),
    score: Int,
    level: Int,
    lines: Int,
    combo: Int,
    back_to_back: Bool,
    pieces_per_second: Float,
    attack_per_minute: Float,
    spectrum: List(Int),
    finished_at: Option(Int),
  )
}

fn encode_coord(coord: #(Int, Int)) -> json.Json {
  json.array([coord.0, coord.1], json.int)
}

fn coord_decoder() -> decode.Decoder(#(Int, Int)) {
  use items <- decode.then(decode.list(decode.int))
  case items {
    [x, y] -> decode.success(#(x, y))
    _ -> decode.failure(#(0, 0), "Coord")
  }
}

/// On Erlang, JSON integers like `0` or `40` do not match `decode.float`.
fn number_decoder() -> decode.Decoder(Float) {
  decode.one_of(decode.float, or: [decode.int |> decode.map(int.to_float)])
}

pub fn encode_game_view(game: GameView) -> json.Json {
  json.object([
    #("board", json.array(game.board, json.string)),
    #("piece", json.nullable(game.piece, json.string)),
    #("cells", json.array(game.cells, encode_coord)),
    #("ghost", json.array(game.ghost, encode_coord)),
    #("hold", json.nullable(game.hold, json.string)),
    #("canHold", json.bool(game.can_hold)),
    #("next", json.string(game.next)),
    #("incoming", json.array(game.incoming, encode_incoming_attack)),
    #("score", json.int(game.score)),
    #("level", json.int(game.level)),
    #("lines", json.int(game.lines)),
    #("combo", json.int(game.combo)),
    #("backToBack", json.bool(game.back_to_back)),
    #("piecesPerSecond", json.float(game.pieces_per_second)),
    #("attackPerMinute", json.float(game.attack_per_minute)),
    #("spectrum", json.array(game.spectrum, json.int)),
    #("finishedAt", json.nullable(game.finished_at, json.int)),
  ])
}

pub fn game_view_decoder() -> decode.Decoder(GameView) {
  use board <- decode.field("board", decode.list(decode.string))
  use piece <- decode.field("piece", decode.optional(decode.string))
  use cells <- decode.field("cells", decode.list(coord_decoder()))
  use ghost <- decode.field("ghost", decode.list(coord_decoder()))
  use hold <- decode.field("hold", decode.optional(decode.string))
  use can_hold <- decode.field("canHold", decode.bool)
  use next <- decode.field("next", decode.string)
  use incoming <- decode.field("incoming", decode.list(incoming_attack_decoder()))
  use score <- decode.field("score", decode.int)
  use level <- decode.field("level", decode.int)
  use lines <- decode.field("lines", decode.int)
  use combo <- decode.field("combo", decode.int)
  use back_to_back <- decode.field("backToBack", decode.bool)
  use pieces_per_second <- decode.field("piecesPerSecond", number_decoder())
  use attack_per_minute <- decode.field("attackPerMinute", number_decoder())
  use spectrum <- decode.field("spectrum", decode.list(decode.int))
  use finished_at <- decode.field("finishedAt", decode.optional(decode.int))
  decode.success(GameView(
    board:,
    piece:,
    cells:,
    ghost:,
    hold:,
    can_hold:,
    next:,
    incoming:,
    score:,
    level:,
    lines:,
    combo:,
    back_to_back:,
    pieces_per_second:,
    attack_per_minute:,
    spectrum:,
    finished_at:,
  ))
}

pub type PlayerState {
  PlayerState(
    id: String,
    name: String,
    host: Bool,
    bot: Option(Difficulty),
    status: PlayerStatus,
    wins: Int,
    fx: FxEnvelope,
    game: Option(GameView),
  )
}

pub fn encode_player_state(player: PlayerState) -> json.Json {
  json.object([
    #("id", json.string(player.id)),
    #("name", json.string(player.name)),
    #("host", json.bool(player.host)),
    #("bot", json.nullable(player.bot, encode_difficulty)),
    #("status", encode_player_status(player.status)),
    #("wins", json.int(player.wins)),
    #("fx", encode_fx_envelope(player.fx)),
    #("game", json.nullable(player.game, encode_game_view)),
  ])
}

pub fn player_state_decoder() -> decode.Decoder(PlayerState) {
  use id <- decode.field("id", decode.string)
  use name <- decode.field("name", decode.string)
  use host <- decode.field("host", decode.bool)
  use bot <- decode.field("bot", decode.optional(difficulty_decoder()))
  use status <- decode.field("status", player_status_decoder())
  use wins <- decode.field("wins", decode.int)
  use fx <- decode.field("fx", fx_envelope_decoder())
  use game <- decode.field("game", decode.optional(game_view_decoder()))
  decode.success(PlayerState(id:, name:, host:, bot:, status:, wins:, fx:, game:))
}

pub fn encode_room_state_fields(state: RoomState) -> List(#(String, json.Json)) {
  [
    #("name", json.string(state.name)),
    #("phase", json.string(state.phase)),
    #("countdown", json.int(state.countdown)),
    #("winner", json.nullable(state.winner, json.string)),
    #("elapsed", json.int(state.elapsed)),
    #("rows", json.int(state.rows)),
    #("options", encode_options(state.options)),
    #("players", json.array(state.players, encode_player_state)),
  ]
}

pub fn room_state_decoder() -> decode.Decoder(RoomState) {
  use name <- decode.field("name", decode.string)
  use phase <- decode.field("phase", decode.string)
  use countdown <- decode.field("countdown", decode.int)
  use winner <- decode.field("winner", decode.optional(decode.string))
  use elapsed <- decode.field("elapsed", decode.int)
  use rows <- decode.field("rows", decode.int)
  use options <- decode.field("options", options_decoder())
  use players <- decode.field("players", decode.list(player_state_decoder()))
  decode.success(RoomState(
    name:,
    phase:,
    countdown:,
    winner:,
    elapsed:,
    rows:,
    options:,
    players:,
  ))
}

pub type ServerMessage {
  Welcome(id: String)
  Rooms(rooms: List(RoomSummary))
  Joined(room: String, chat: List(ChatLine))
  State(RoomState)
  ChatSaid(line: ChatLine)
  Left(reason: Option(String))
  ServerError(code: String, message: String)
}

pub fn encode_server_message(msg: ServerMessage) -> json.Json {
  case msg {
    Welcome(id) ->
      json.object([
        #("type", json.string("welcome")),
        #("id", json.string(id)),
      ])
    Rooms(rooms) ->
      json.object([
        #("type", json.string("rooms")),
        #("rooms", json.array(rooms, encode_room_summary)),
      ])
    Joined(room, chat) ->
      json.object([
        #("type", json.string("joined")),
        #("room", json.string(room)),
        #("chat", json.array(chat, encode_chat_line)),
      ])
    State(state) ->
      json.object([
        #("type", json.string("state")),
        ..encode_room_state_fields(state)
      ])
    ChatSaid(line) ->
      json.object([
        #("type", json.string("chat")),
        #("line", encode_chat_line(line)),
      ])
    Left(reason) ->
      json.object([
        #("type", json.string("left")),
        #("reason", json.nullable(reason, json.string)),
      ])
    ServerError(code, message) ->
      json.object([
        #("type", json.string("error")),
        #("code", json.string(code)),
        #("message", json.string(message)),
      ])
  }
}

pub fn server_message_decoder() -> decode.Decoder(ServerMessage) {
  use kind <- decode.field("type", decode.string)
  case kind {
    "welcome" -> {
      use id <- decode.field("id", decode.string)
      decode.success(Welcome(id:))
    }
    "rooms" -> {
      use rooms <- decode.field("rooms", decode.list(room_summary_decoder()))
      decode.success(Rooms(rooms:))
    }
    "joined" -> {
      use room <- decode.field("room", decode.string)
      use chat <- decode.field("chat", decode.list(chat_line_decoder()))
      decode.success(Joined(room:, chat:))
    }
    "state" -> {
      use state <- decode.then(room_state_decoder())
      decode.success(State(state))
    }
    "chat" -> {
      use line <- decode.field("line", chat_line_decoder())
      decode.success(ChatSaid(line:))
    }
    "left" -> {
      use reason <- decode.field("reason", decode.optional(decode.string))
      decode.success(Left(reason:))
    }
    "error" -> {
      use code <- decode.field("code", decode.string)
      use message <- decode.field("message", decode.string)
      decode.success(ServerError(code:, message:))
    }
    _ -> decode.failure(Left(None), "ServerMessage")
  }
}

pub fn decode_server_message(raw: String) -> Result(ServerMessage, String) {
  json.parse(raw, server_message_decoder())
  |> result.map_error(fn(_) { "Invalid server message" })
}
