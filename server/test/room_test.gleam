import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import red_tetris/bot
import red_tetris/engine.{type Game}
import red_tetris/protocol.{
  type OptionsPatch, Easy, HardDrop, Holes, Indestructible, Marathon, Master,
  Medium, Off, OptionsPatch, SoftDrop,
}
import red_tetris/rng
import red_tetris/room.{
  type Room, Done, DuplicateName, Evicted, Finished, MatchInProgress, MatchLost,
  MatchWon, NoPlayers, NotHost, Playing, RoomFull, StageInPlay, StageReady,
  TooManyBots, Watching,
}

const alice = "a"

const bob = "b"

const carol = "c"

fn times(acc: a, count: Int, f: fn(a) -> a) -> a {
  case count <= 0 {
    True -> acc
    False -> times(f(acc), count - 1, f)
  }
}

fn countdown(r: Room) -> Room {
  let steps = 3 * room.countdown_step / room.tick_length
  times(r, steps, fn(acc) { room.tick(acc).0 })
}

fn duel(patch: OptionsPatch) -> Room {
  let r = room.new("arena", 1)
  let assert Ok(#(r, _)) = room.join(r, alice, "Alice", False)
  let assert Ok(#(r, _)) = room.join(r, bob, "Bob", False)
  let assert Ok(#(r, _)) = room.set_options(r, alice, patch)
  let assert Ok(#(r, _)) = room.start(r, 7, alice)
  countdown(r)
}

fn games(r: Room) -> List(Game) {
  list.filter_map(r.seats, fn(s) {
    case s.stage {
      StageInPlay(g) | Done(_, _, g) -> Ok(g)
      _ -> Error(Nil)
    }
  })
}

fn statuses(r: Room) -> List(#(String, String)) {
  list.map(r.seats, fn(s) {
    let status = case s.stage {
      Watching -> "watching"
      StageReady -> "ready"
      StageInPlay(_) -> "playing"
      Done(MatchWon, _, _) -> "Won"
      Done(MatchLost, _, _) -> "Lost"
    }
    #(s.name, status)
  })
}

fn said(r: Room) -> List(String) {
  r.chat_log |> list.map(fn(l) { l.text })
}

fn hard_drop_times(r: Room, actor: String, count: Int) -> Room {
  times(r, count, fn(acc) { room.move_piece(acc, actor, HardDrop).0 })
}

fn until_attack(r: Room, left: Int) -> Room {
  case left <= 0 {
    True -> panic as "nobody attacked"
    False ->
      case list.any(games(r), fn(g) { g.sent > 0 }) {
        True -> r
        False -> {
          let plan = case list.find(r.seats, fn(s) { s.id == alice }) {
            Ok(seat) ->
              case seat.stage {
                StageInPlay(g) -> bot.plan(Master, g, rng.from_seed(0)).0
                _ -> []
              }
            Error(_) -> []
          }
          let next =
            list.fold(plan, r, fn(acc, action) {
              room.move_piece(acc, alice, action).0
            })
          until_attack(next, left - 1)
        }
      }
  }
}

pub fn membership_rules_test() {
  let r = room.new("arena", 1)
  let assert Ok(#(r, _)) = room.join(r, alice, "Alice", False)
  let assert Ok(#(r, _)) = room.join(r, bob, "Bob", False)
  assert r.host == alice

  let dup = room.new("arena", 1)
  let assert Ok(#(dup, _)) = room.join(dup, alice, "Alice", False)
  assert room.join(dup, bob, "aLICE", False) == Error(DuplicateName)

  let full =
    times_idx(room.new("arena", 1), 1, 12, fn(acc, n) {
      let name = "p" <> int.to_string(n)
      let assert Ok(#(next, _)) = room.join(acc, name, name, False)
      next
    })
  assert room.join(full, alice, "Alice", False) == Error(RoomFull)

  let transfer = room.new("arena", 1)
  let assert Ok(#(transfer, _)) = room.join(transfer, alice, "Alice", False)
  let assert Ok(#(transfer, _)) = room.add_bot(transfer, alice, Easy)
  let assert Ok(#(transfer, _)) = room.join(transfer, bob, "Bob", False)
  let #(transfer, _) = room.leave(transfer, alice)
  assert transfer.host == bob
  assert list.contains(said(transfer), "Bob is now room host")

  let bots_only = room.new("arena", 1)
  let assert Ok(#(bots_only, _)) = room.join(bots_only, alice, "Alice", False)
  let assert Ok(#(bots_only, _)) = room.add_bot(bots_only, alice, Easy)
  assert !room.deserted(bots_only)
  let #(bots_only, _) = room.leave(bots_only, alice)
  assert room.deserted(bots_only)
}

pub fn host_privileges_test() {
  let r = room.new("arena", 1)
  let assert Ok(#(r, _)) = room.join(r, alice, "Alice", False)
  let assert Ok(#(r, _)) = room.join(r, bob, "Bob", False)

  assert room.start(r, 1, bob) == Error(NotHost)
  assert room.add_bot(r, bob, Easy) == Error(NotHost)
  assert room.kick(r, bob, alice) == Error(NotHost)
  assert room.set_options(r, bob, protocol.empty_options_patch())
    == Error(NotHost)

  let assert Ok(#(r, signals)) = room.kick(r, alice, bob)
  assert list.contains(signals, Evicted(bob, "Removed from room by host"))
  assert list.map(r.seats, fn(s) { s.name }) == ["Alice"]

  let active = duel(protocol.empty_options_patch())
  assert room.add_bot(active, alice, Easy) == Error(MatchInProgress)
  assert room.set_options(active, alice, protocol.empty_options_patch())
    == Error(MatchInProgress)
  assert room.toggle_spectate(active, alice) == Error(MatchInProgress)
}

pub fn bot_naming_and_limit_test() {
  let r = room.new("arena", 1)
  let assert Ok(#(r, _)) = room.join(r, alice, "Alice", False)
  let assert Ok(#(r, _)) = room.add_bot(r, alice, Master)
  let assert Ok(#(r, _)) = room.add_bot(r, alice, Master)
  assert list.map(r.seats, fn(s) { s.name })
    == ["Alice", "BOT-MAS-1", "BOT-MAS-2"]

  let assert [_, first_bot, _] = r.seats
  let assert Ok(#(r, _)) = room.kick(r, alice, first_bot.id)
  let assert Ok(#(r, _)) = room.add_bot(r, alice, Master)
  assert list.map(r.seats, fn(s) { s.name })
    == ["Alice", "BOT-MAS-2", "BOT-MAS-1"]
  assert list.unique(list.map(r.seats, fn(s) { s.id })) |> list.length == 3

  let capped = room.new("arena", 1)
  let assert Ok(#(capped, _)) = room.join(capped, alice, "Alice", False)
  let capped =
    times(capped, 7, fn(acc) {
      let assert Ok(#(next, _)) = room.add_bot(acc, alice, Easy)
      next
    })
  assert room.add_bot(capped, alice, Easy) == Error(TooManyBots)
}

pub fn match_lifecycle_test() {
  let empty = room.new("arena", 1)
  let assert Ok(#(empty, _)) = room.join(empty, alice, "Alice", True)
  assert room.start(empty, 1, alice) == Error(NoPlayers)

  let cd = room.new("arena", 1)
  let assert Ok(#(cd, _)) = room.join(cd, alice, "Alice", False)
  let assert Ok(#(cd, _)) = room.start(cd, 7, alice)
  assert cd.phase == room.Countdown(room.countdown_length)
  let assert [g0] = games(cd)
  let #(cd, _) = room.move_piece(cd, alice, protocol.MoveLeft)
  let assert [g1] = games(cd)
  assert g1.active == g0.active
  let cd = countdown(cd)
  assert cd.phase == Playing

  let shared = room.new("arena", 1)
  let assert Ok(#(shared, _)) = room.join(shared, alice, "Alice", False)
  let assert Ok(#(shared, _)) = room.join(shared, bob, "Bob", False)
  let assert Ok(#(shared, _)) = room.add_bot(shared, alice, Easy)
  let assert Ok(#(shared, _)) = room.start(shared, 7, alice)
  let dealt =
    list.map(games(shared), fn(g) {
      #(option.map(g.active, fn(a) { a.piece }), rng.peek(g.upcoming, 30))
    })
  assert list.length(dealt) == 3
  let assert [first_d, ..rest_d] = dealt
  assert list.all(rest_d, fn(d) { d == first_d })

  let spec = room.new("arena", 1)
  let assert Ok(#(spec, _)) = room.join(spec, carol, "Carol", True)
  let assert Ok(#(spec, _)) = room.toggle_spectate(spec, carol)
  let assert Ok(#(spec, _)) = room.toggle_spectate(spec, carol)
  assert statuses(spec) == [#("Carol", "watching")]

  let late = duel(protocol.empty_options_patch())
  let assert Ok(#(late, _)) = room.join(late, carol, "Carol", False)
  assert statuses(late)
    == [#("Alice", "playing"), #("Bob", "playing"), #("Carol", "watching")]

  let last_standing =
    duel(protocol.empty_options_patch())
    |> hard_drop_times(bob, 30)
  assert statuses(last_standing) == [#("Alice", "Won"), #("Bob", "Lost")]
  assert last_standing.phase == Finished(Some("Alice"))
  assert list.map(last_standing.seats, fn(s) { s.wins }) == [1, 0]

  let #(forfeited, _) = room.leave(duel(protocol.empty_options_patch()), bob)
  assert forfeited.phase == Finished(Some("Alice"))

  let solo = room.new("arena", 1)
  let assert Ok(#(solo, _)) = room.join(solo, alice, "Alice", False)
  let assert Ok(#(solo, _)) = room.start(solo, 7, alice)
  let solo = countdown(solo)
  let #(solo, _) = room.tick(solo)
  assert solo.phase == Playing
  let solo = hard_drop_times(solo, alice, 30)
  assert solo.phase == Finished(None)

  let marathon =
    duel(OptionsPatch(..protocol.empty_options_patch(), mode: Some(Marathon)))
  let marathon =
    times(marathon, 5, fn(acc) {
      room.move_piece(acc, bob, SoftDrop).0
    })
  let marathon = hard_drop_times(marathon, alice, 30)
  assert marathon.phase == Playing
  let marathon = hard_drop_times(marathon, bob, 30)
  assert marathon.phase == Finished(Some("Alice"))

  let assert Ok(#(restarted, _)) = room.start(forfeited, 8, alice)
  assert statuses(restarted) == [#("Alice", "playing")]
}

pub fn attacks_and_chat_test() {
  let r = duel(protocol.empty_options_patch())
  let assert Ok(#(r, _)) = room.join(r, carol, "Carol", True)
  let r = until_attack(r, 400)
  assert list.contains(statuses(r), #("Carol", "watching"))

  let incoming_of = fn(id) {
    case list.find(r.seats, fn(s) { s.id == id }) {
      Ok(seat) ->
        case seat.stage {
          StageInPlay(g) -> list.fold(g.incoming, 0, fn(acc, a) { acc + a.lines })
          _ -> 0
        }
      Error(_) -> 0
    }
  }
  assert incoming_of(bob) > 0
  assert incoming_of(alice) == 0

  let quiet =
    duel(OptionsPatch(..protocol.empty_options_patch(), garbage: Some(Off)))
    |> until_attack(400)
  assert list.fold(games(quiet), 0, fn(acc, g) { acc + g.sent }) > 0
  assert list.all(games(quiet), fn(g) { g.incoming == [] })

  let chat_room = room.new("arena", 1)
  let assert Ok(#(chat_room, _)) = room.join(chat_room, alice, "Alice", False)
  let #(chat_room, _) =
    room.chat(chat_room, alice, " " <> string.repeat("x", 200) <> " ")
  let #(chat_room, _) = room.chat(chat_room, alice, "  ")
  let lines = said(chat_room)
  assert list.length(lines) == 2
  let assert [_, msg] = lines
  assert string.length(msg) == 140

  let capped = room.new("arena", 1)
  let assert Ok(#(capped, _)) = room.join(capped, alice, "Alice", False)
  let capped =
    times_idx(capped, 1, 60, fn(acc, n) {
      room.chat(acc, alice, int.to_string(n)).0
    })
  assert list.length(capped.chat_log) == 50
  let assert [first, ..] = said(capped)
  assert first == "11"
  let _ = Holes
}

pub fn bot_match_always_ends_with_one_winner_test() {
  list.each([1, 7, 42, 1337, 2026, 98_765], fn(seed) {
    let r = room.new("arena", 1)
    let assert Ok(#(r, _)) = room.join(r, alice, "Alice", True)
    let assert Ok(#(r, _)) = room.add_bot(r, alice, Easy)
    let assert Ok(#(r, _)) = room.add_bot(r, alice, Easy)
    let assert Ok(#(r, _)) = room.add_bot(r, alice, Medium)
    let assert Ok(#(r, _)) =
      room.set_options(
        r,
        alice,
        OptionsPatch(
          ..protocol.empty_options_patch(),
          start_level: Some(18),
          garbage: Some(Indestructible),
        ),
      )
    let assert Ok(#(r, _)) = room.start(r, seed, alice)
    let final = run_to_end(r, 20_000)
    let results = statuses(final) |> list.map(fn(s) { s.1 })
    assert list.count(results, fn(s) { s == "Won" }) == 1
    assert list.count(results, fn(s) { s == "Lost" }) == 2
    assert list.first(results) == Ok("watching")
    assert case final.phase {
      Finished(Some(_)) -> True
      _ -> False
    }
  })
}

fn times_idx(acc: a, current: Int, last: Int, f: fn(a, Int) -> a) -> a {
  case current > last {
    True -> acc
    False -> times_idx(f(acc, current), current + 1, last, f)
  }
}

fn run_to_end(r: Room, guard: Int) -> Room {
  case room.running(r) && guard > 0 {
    True -> run_to_end(room.tick(r).0, guard - 1)
    False -> r
  }
}
