// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Template nesting depth incremented below `cap` stays within `[1, cap]`.
pub fn law_nest_depth_bounded(
  depth : Int32,
  cap : Int32,
) -> Bool where {
  proof_require: depth >= 0 && cap >= 1 && cap < 100000 && depth < cap,
  proof_ensure: res => res == true,
} {
  let next = depth + 1
  next >= 1 && next <= cap
}

///|
/// Dedenting by one two-space level never produces a negative indent width.
pub fn law_dedent_non_negative(
  indent : Int32,
) -> Bool where {
  proof_require: indent >= 0 && indent <= 100000,
  proof_ensure: res => res == true,
} {
  let out = if indent >= 2 { indent - 2 } else { 0 }
  out >= 0
}
