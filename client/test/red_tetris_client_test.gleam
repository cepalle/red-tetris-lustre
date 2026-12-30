import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import lustre/element
import red_tetris/board_view
import red_tetris/effects
import red_tetris/input.{type Handling, Handling}
import red_tetris/model.{
  Flags, InLobby, Invitation, Offline, Open, PanelChanged, Received, Send,
}
import red_tetris/protocol.{
  type GameView, ClearEvent, GameView, HardDrop, Hold, MoveLeft, MoveRight,
  RotateClockwise, Tetris, Welcome,
}
import red_tetris/settings.{Boards, Settings}
import red_tetris/sound
import red_tetris/view/board
import red_tetris/view/home
import red_tetris/view/settings as settings_view

pub fn main() {
  gleeunit.main()
}

fn sample_game() -> GameView {
  GameView(
    board: ["....", "....", "Z..G"],
    piece: Some("O"),
    cells: [#(1, 0), #(2, 0)],
    ghost: [#(1, 2), #(2, 2)],
    hold: None,
    can_hold: True,
    next: "",
    incoming: [],
    score: 0,
    level: 1,
    lines: 0,
    combo: 0,
    back_to_back: False,
    pieces_per_second: 0.0,
    attack_per_minute: 0.0,
    spectrum: [1, 0, 0, 3],
    finished_at: None,
  )
}

pub fn board_overlay_and_silhouette_test() {
  let game = sample_game()
  assert board_view.colored(True, game) == [".OO.", "....", "ZooG"]
  assert board_view.colored(False, game) == [".OO.", "....", "Z..G"]

  let covered = GameView(..game, ghost: [#(1, 0), #(2, 0)])
  assert board_view.colored(True, covered) == [".OO.", "....", "Z..G"]

  assert board_view.silhouette(game) == ["...R", "...R", "R..R"]
}

pub fn input_das_arr_and_direction_priority_test() {
  let handling =
    Handling(delayed_shift: 150, repeat_rate: 30, soft_drop_rate: 50)
  let after = fn(h: Handling, steps: List(Float), held: input.Held) {
    let #(_, moves_rev) =
      list.fold(steps, #(held, []), fn(acc, step) {
        let #(cur, out) = acc
        let #(next, acts) = input.advance(h, step, cur)
        #(next, list.append(out, acts))
      })
    moves_rev
  }

  let left = input.press(handling, MoveLeft, input.nothing_held())
  assert after(handling, [149.0], left) == []
  assert after(handling, [150.0], left) == [MoveLeft]
  assert after(handling, [150.0, 30.0, 30.0], left)
    == [MoveLeft, MoveLeft, MoveLeft]

  let both =
    input.nothing_held()
    |> input.press(handling, MoveLeft, _)
    |> input.press(handling, MoveRight, _)
  assert after(handling, [150.0], both) == [MoveRight]
  let released = input.release(handling, MoveRight, both)
  assert after(handling, [149.0], released) == []
  assert after(handling, [150.0], released) == [MoveLeft]

  let instant = Handling(..handling, repeat_rate: 0)
  let inst_left = input.press(instant, MoveLeft, input.nothing_held())
  assert after(instant, [150.0], inst_left) == list.repeat(MoveLeft, 9)

  let non_repeat =
    input.nothing_held()
    |> input.press(handling, RotateClockwise, _)
    |> input.press(handling, HardDrop, _)
    |> input.press(handling, Hold, _)
  assert !input.is_holding(non_repeat)
}

pub fn settings_roundtrip_fallback_and_swap_test() {
  let d = settings.default_settings()
  let custom =
    Settings(
      ..d,
      delayed_shift: 90,
      repeat_rate: 0,
      opponents: Boards,
      scanlines: True,
      music: False,
      sound_volume: 0.1,
    )
    |> settings.bind(Hold, "KeyV")
  assert settings.from_json_string(settings.encode_to_json(custom)) == custom

  let partial =
    settings.from_json_string("{\"delayedShift\":\"soon\",\"music\":false}")
  assert partial.delayed_shift == d.delayed_shift
  assert !partial.music

  let swapped = settings.bind(d, MoveLeft, "Space")
  assert settings.code_for(swapped, MoveLeft) == "Space"
  assert settings.code_for(swapped, HardDrop) == "ArrowLeft"
  assert settings.action_for(swapped, "Space") == Some(MoveLeft)

  assert settings.action_for(d, "ShiftLeft") == Some(Hold)
  let rebound = settings.bind(d, MoveLeft, "KeyS")
  assert settings.action_for(rebound, "KeyS") == Some(MoveLeft)
}

pub fn effects_and_sound_basics_test() {
  let fx =
    effects.init(42)
    |> effects.trigger(
      20,
      True,
      [
        ClearEvent(
          label: "TETRIS",
          style: Tetris,
          rows: [16, 17, 18, 19],
          lines: 4,
          combo: 2,
          back_to_back: True,
          attack: 5,
        ),
      ],
      _,
    )
  assert list.length(fx.particles) == 72
  assert list.length(fx.callouts) == 1
  assert fx.shakes == 1
  assert effects.is_active(fx)

  let after = effects.advance(2000.0, fx)
  assert !effects.is_active(after)

  assert list.length(sound.korobeiniki()) == 2
  assert !list.is_empty(sound.for_action(HardDrop))
}

pub fn model_invitation_and_lifecycle_test() {
  assert model.parse_invitation("#arena[Player1]")
    == Some(Invitation(room: "arena", player: Some("Player1")))
  assert model.parse_invitation("#solo")
    == Some(Invitation(room: "solo", player: None))
  assert model.parse_invitation("#a") == None

  let m0 =
    model.init(Flags(
      settings_json: None,
      hash: "#duel[Alice]",
      origin: "http://localhost:4433",
      width: 1280,
      height: 800,
      seed: 7,
    ))
  assert m0.invited
  assert m0.place == Offline

  let #(m1, cmds) = model.update(m0, Received(Welcome(id: "player-1")))
  assert !m1.invited
  assert case m1.place {
    InLobby(_) -> True
    _ -> False
  }
  assert list.any(cmds, fn(c) {
    case c {
      Send(_) -> True
      _ -> False
    }
  })

  let #(m2, _) = model.update(m1, PanelChanged(Open))
  assert m2.panel == Open

  let grid_html = board.grid(10, ["Zo. "]) |> element.to_string
  assert string.contains(grid_html, "block block-Z")
  assert string.contains(grid_html, "ghost ghost-o")
  assert string.contains(grid_html, "square")
  assert string.contains(grid_html, "--square:10px")

  let home_html = home.view(m1) |> element.to_string
  assert string.contains(home_html, "RED TETRIS LUSTRE")
  assert string.contains(home_html, "LUSTRE + GLEAM")

  let settings_html =
    settings_view.view(m2.panel, m2.settings) |> element.to_string
  assert string.contains(settings_html, "SETTINGS &amp; CONTROLS")
}
