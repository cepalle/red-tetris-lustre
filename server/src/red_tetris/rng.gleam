//// Deterministic randomness: Mulberry32 PRNG and the 7-bag piece sequence.
////
//// Bit-for-bit compatible with Red Tetris V2, V3, and V4.

import gleam/float
import gleam/int
import gleam/list
import red_tetris/piece.{type Piece}

pub opaque type Rng {
  Rng(state: Int)
}

const mask32 = 0xffff_ffff

const mask16 = 0xffff

fn u32(x: Int) -> Int {
  int.bitwise_and(x, mask32)
}

/// Exact unsigned 32-bit multiplication via 16-bit split (safe on both Erlang and JS).
fn mul32(a: Int, b: Int) -> Int {
  let a_lo = int.bitwise_and(a, mask16)
  let a_hi = int.bitwise_and(int.bitwise_shift_right(a, 16), mask16)
  let b_lo = int.bitwise_and(b, mask16)
  let b_hi = int.bitwise_and(int.bitwise_shift_right(b, 16), mask16)
  let mid = int.bitwise_and(a_hi * b_lo + a_lo * b_hi, mask16)
  u32(int.bitwise_shift_left(mid, 16) + a_lo * b_lo)
}

pub fn from_seed(seed: Int) -> Rng {
  Rng(state: u32(seed))
}

pub fn next_u32(rng: Rng) -> #(Int, Rng) {
  let state = u32(rng.state + 0x6d2b_79f5)
  let t1 =
    mul32(
      int.bitwise_exclusive_or(state, int.bitwise_shift_right(state, 15)),
      int.bitwise_or(1, state),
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
  #(value, Rng(state: state))
}

/// A number in `[0, 1)`.
pub fn unit(rng: Rng) -> #(Float, Rng) {
  let #(value, next) = next_u32(rng)
  #(int.to_float(value) /. 4_294_967_296.0, next)
}

/// A whole number in `[0, n)`.
pub fn below(rng: Rng, n: Int) -> #(Int, Rng) {
  let #(u, next) = unit(rng)
  #(float.round(float.floor(u *. int.to_float(n))), next)
}

/// One of each piece, in Fisher-Yates order matching V2/V3/V4.
pub fn bag(rng: Rng) -> #(List(Piece), Rng) {
  shuffle_loop(piece.all_pieces, 6, rng)
}

fn shuffle_loop(items: List(Piece), i: Int, rng: Rng) -> #(List(Piece), Rng) {
  case i <= 0 {
    True -> #(items, rng)
    False -> {
      let #(j, next_rng) = below(rng, i + 1)
      let swapped = swap_at(items, i, j)
      shuffle_loop(swapped, i - 1, next_rng)
    }
  }
}

fn swap_at(items: List(a), i: Int, j: Int) -> List(a) {
  case i == j {
    True -> items
    False ->
      case get_at(items, i), get_at(items, j) {
        Ok(vi), Ok(vj) ->
          list.index_map(items, fn(x, idx) {
            case idx {
              k if k == i -> vj
              k if k == j -> vi
              _ -> x
            }
          })
        _, _ -> items
      }
  }
}

fn get_at(items: List(a), index: Int) -> Result(a, Nil) {
  case items, index {
    [head, ..], 0 -> Ok(head)
    [_, ..tail], n if n > 0 -> get_at(tail, n - 1)
    _, _ -> Error(Nil)
  }
}

/// Endless piece sequence supporting both seeded 7-bag generation and preset
/// prefixes (for golden fixture replays).
pub type PieceStream {
  PieceStream(buffer: List(Piece), rng: Rng)
}

pub fn stream_from_seed(seed: Int) -> PieceStream {
  PieceStream(buffer: [], rng: from_seed(seed))
}

pub fn stream_from_preset(
  preset: List(Piece),
  fallback_seed: Int,
) -> PieceStream {
  PieceStream(buffer: preset, rng: from_seed(fallback_seed))
}

pub fn next_piece(stream: PieceStream) -> #(Piece, PieceStream) {
  case stream.buffer {
    [first, ..rest] -> #(first, PieceStream(..stream, buffer: rest))
    [] -> {
      let #(dealt, next_rng) = bag(stream.rng)
      let assert [first, ..rest] = dealt
      #(first, PieceStream(buffer: rest, rng: next_rng))
    }
  }
}

pub fn peek(stream: PieceStream, count: Int) -> List(Piece) {
  let prefix = list.take(stream.buffer, count)
  let missing = count - list.length(prefix)
  case missing <= 0 {
    True -> prefix
    False -> list.append(prefix, take_from_rng(stream.rng, missing, []))
  }
}

fn take_from_rng(rng: Rng, remaining: Int, acc: List(Piece)) -> List(Piece) {
  case remaining <= 0 {
    True -> acc
    False -> {
      let #(dealt, next_rng) = bag(rng)
      let taken = list.take(dealt, remaining)
      take_from_rng(
        next_rng,
        remaining - list.length(taken),
        list.append(acc, taken),
      )
    }
  }
}
