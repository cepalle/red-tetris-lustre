import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleeunit
import red_tetris/protocol

pub fn main() {
  gleeunit.main()
}

pub fn parses_and_rejects_names_test() {
  let bad = ["a", "Alice Bob", "élan", "abcdefghijklmnopq", ""]
  list.each(bad, fn(name) {
    assert protocol.parse_name(name) == Error(Nil)
  })
  assert protocol.parse_name(" ab ") == Ok("ab")
  assert protocol.parse_name("abcdefghijklmnop") == Ok("abcdefghijklmnop")
  assert protocol.parse_name("Al-1_") == Ok("Al-1_")
}

pub fn encodes_requests_like_v3_test() {
  let r1 =
    protocol.Join(room: "arena", player: "Al", spectate: True)
    |> protocol.encode_client_message
    |> json.to_string
  assert r1 == "{\"type\":\"join\",\"room\":\"arena\",\"player\":\"Al\",\"spectate\":true}"

  let r2 =
    protocol.SetOptions(protocol.OptionsPatch(
      ..protocol.empty_options_patch(),
      mode: Some(protocol.Sprint),
      garbage: Some(protocol.Off),
    ))
    |> protocol.encode_client_message
    |> json.to_string
  assert r2 == "{\"type\":\"options\",\"mode\":\"sprint\",\"garbage\":\"off\"}"

  let r3 =
    protocol.AddBot(difficulty: protocol.Hard)
    |> protocol.encode_client_message
    |> json.to_string
  assert r3 == "{\"type\":\"addBot\",\"difficulty\":\"hard\"}"

  let r4 =
    protocol.Move(action: protocol.RotateHalf)
    |> protocol.encode_client_message
    |> json.to_string
  assert r4 == "{\"type\":\"move\",\"action\":\"180\"}"
}

pub fn decodes_join_default_spectate_and_rejects_bad_name_test() {
  assert protocol.decode_client_message(
    "{\"type\":\"join\",\"room\":\"arena\",\"player\":\"Alice\"}",
  )
  == Ok(protocol.Join(room: "arena", player: "Alice", spectate: False))

  assert case protocol.decode_client_message(
    "{\"type\":\"join\",\"room\":\"a\",\"player\":\"Alice\"}",
  ) {
    Error(_) -> True
    Ok(_) -> False
  }
}

pub fn decodes_recorded_v3_state_test() {
  let recorded =
    "{
      \"countdown\": 0,
      \"elapsed\": 3000,
      \"name\": \"cap\",
      \"options\": {
        \"garbage\": \"holes\",
        \"groundResizer\": false,
        \"mode\": \"battle\",
        \"startLevel\": 1,
        \"targeting\": \"all\"
      },
      \"phase\": \"playing\",
      \"players\": [
        {
          \"bot\": null,
          \"fx\": { \"events\": [], \"serial\": 0 },
          \"game\": {
            \"attackPerMinute\": 0,
            \"backToBack\": false,
            \"board\": [\"..........\",\"..........\",\"..........\",\"..........\"],
            \"canHold\": true,
            \"cells\": [[4,2],[5,2],[4,3],[5,3]],
            \"combo\": 0,
            \"finishedAt\": null,
            \"ghost\": [[4,18],[5,18],[4,19],[5,19]],
            \"hold\": null,
            \"incoming\": [{ \"delay\": 500, \"lines\": 2 }],
            \"level\": 1,
            \"lines\": 0,
            \"next\": \"JIZTL\",
            \"piece\": \"O\",
            \"piecesPerSecond\": 0,
            \"score\": 0,
            \"spectrum\": [0,0,0,0,0,0,0,0,0,0]
          },
          \"host\": true,
          \"id\": \"player-5\",
          \"name\": \"Cap\",
          \"status\": \"playing\",
          \"wins\": 0
        },
        {
          \"bot\": \"master\",
          \"fx\": {
            \"events\": [
              {
                \"attack\": 2,
                \"backToBack\": false,
                \"combo\": 0,
                \"label\": \"TRIPLE\",
                \"lines\": 3,
                \"rows\": [17,18,19],
                \"style\": \"plain\",
                \"type\": \"clear\"
              }
            ],
            \"serial\": 17
          },
          \"game\": {
            \"attackPerMinute\": 40,
            \"backToBack\": false,
            \"board\": [\"....SZZ...\",\"..OOSSLLL.\",\"..OOTSLOO.\",\"IZZTTTJOO.\"],
            \"canHold\": true,
            \"cells\": [],
            \"combo\": 0,
            \"finishedAt\": null,
            \"ghost\": [[4,13],[3,14],[4,14],[5,14]],
            \"hold\": \"Z\",
            \"incoming\": [],
            \"level\": 1,
            \"lines\": 4,
            \"next\": \"LJSZO\",
            \"piece\": \"T\",
            \"piecesPerSecond\": 5.67,
            \"score\": 1192,
            \"spectrum\": [1,1,3,3,5,5,4,3,3,0]
          },
          \"host\": false,
          \"id\": \"bot-2\",
          \"name\": \"BOT-MAS-1\",
          \"status\": \"playing\",
          \"wins\": 0
        }
      ],
      \"rows\": 20,
      \"type\": \"state\",
      \"winner\": null
    }"

  let assert Ok(protocol.State(room)) = protocol.decode_server_message(recorded)
  assert room.name == "cap"
  assert protocol.phase_view(room) == protocol.PlayingPhase
  assert room.options == protocol.default_options()
  let assert [p1, p2] = room.players
  assert p1.bot == None
  assert p2.bot == Some(protocol.Master)
  assert p1.status == protocol.InPlay
  assert p2.status == protocol.InPlay
  assert list.length(p2.fx.events) == 1
  let assert Some(g1) = p1.game
  assert list.length(g1.incoming) == 1
  assert g1.pieces_per_second == 0.0
  let assert Some(g2) = p2.game
  assert g2.attack_per_minute == 40.0
  assert g2.pieces_per_second == 5.67
}

pub fn server_message_roundtrip_test() {
  let msg =
    protocol.ServerError(code: "NOT_HOST", message: "Only the room host can do that")
  let encoded = protocol.encode_server_message(msg) |> json.to_string
  assert protocol.decode_server_message(encoded) == Ok(msg)

  let welcome = protocol.Welcome(id: "player-1")
  assert protocol.decode_server_message(
    protocol.encode_server_message(welcome) |> json.to_string,
  )
  == Ok(welcome)
}
