//// Red Tetris Lustre — Authoritative BEAM/OTP + Mist server entrypoint.

import envoy
import gleam/erlang/process
import gleam/int
import gleam/io
import gleam/result
import mist
import red_tetris/hub
import red_tetris/server

pub fn main() {
  let port =
    envoy.get("PORT")
    |> result.try(int.parse)
    |> result.unwrap(4433)

  let client_dir =
    envoy.get("CLIENT_DIR")
    |> result.unwrap("client/dist")

  let assert Ok(hub_started) = hub.start()
  let handler = server.make_handler(client_dir, hub_started.data)

  let assert Ok(_) =
    handler
    |> mist.new
    |> mist.bind("0.0.0.0")
    |> mist.port(port)
    |> mist.start

  io.println("Red Tetris Lustre listening on http://localhost:" <> int.to_string(port))
  process.sleep_forever()
}
