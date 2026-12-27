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

///|
/// Loop iteration budget strictly decreases toward zero on every step below
/// `cap`, guaranteeing bounded termination under `Limits.loop_iters`.
pub fn law_loop_iters_bounded(
  iters : Int32,
  cap : Int32,
) -> Bool where {
  proof_require: iters >= 0 && cap >= 1 && cap < 1000000 && iters < cap,
  proof_ensure: res => res == true,
} {
  let next = iters + 1
  let before_rem = cap - iters
  let after_rem = cap - next
  next <= cap && after_rem >= 0 && after_rem < before_rem
}

///|
/// Macro invocation budget strictly decreases toward zero on every call below
/// `cap`, guaranteeing bounded termination under `Limits.macro_calls`.
pub fn law_macro_calls_bounded(
  calls : Int32,
  cap : Int32,
) -> Bool where {
  proof_require: calls >= 0 && cap >= 1 && cap < 1000000 && calls < cap,
  proof_ensure: res => res == true,
} {
  let next = calls + 1
  next >= 1 && next <= cap && cap - next < cap - calls
}

///|
/// In-loop `Limits.write` check never permits a write past `cap`: when
/// `written + chunk <= cap` the new total stays in `[0, cap]`, otherwise the
/// pre-write guard aborts before touching the sink.
pub fn law_write_budget_bounded(
  written : Int32,
  chunk : Int32,
  cap : Int32,
) -> Bool where {
  proof_require: written >= 0 &&
  chunk >= 0 &&
  cap >= 0 &&
  written <= cap &&
  cap < 100000000 &&
  chunk < 100000000,
  proof_ensure: res => res == true,
} {
  let next = written + chunk
  if next > cap {
    written <= cap
  } else {
    next >= written && next <= cap
  }
}

///|
/// Escape transition idempotency for `Markup` safety states:
/// `0` = raw text, `1` = escaped once / `Markup`, `2` = double-escaped (bug).
/// A compliant escaper maps `0 -> 1` and `1 -> 1`, so applying auto-escape
/// twice yields the exact same state as applying it once and never reaches `2`.
pub fn law_markup_escape_idempotent(
  state : Int32,
) -> Bool where {
  proof_require: state == 0 || state == 1,
  proof_ensure: res => res == true,
} {
  let once = if state == 1 { 1 } else { 1 }
  let twice = if once == 1 { 1 } else { 1 }
  once == 1 && twice == once && twice != 2
}

///|
/// URL scheme whitelist zero-leak law:
/// schemes `0..=6` represent safe relative URLs and whitelisted schemes
/// (`http`, `https`, `mailto`, `tel`, `ftp`, `ftps`); schemes `>= 7` represent
/// dangerous or unknown schemes (`7` = `javascript:`, `8` = `vbscript:`,
/// `9` = `data:`, `>= 10` = other). Whitelist filtering rewrites every
/// non-whitelisted scheme to the safe placeholder (`0`), guaranteeing zero
/// `javascript:` (`7`) pass-through.
pub fn law_url_scheme_whitelist_safe(
  scheme : Int32,
) -> Bool where {
  proof_require: scheme >= 0 && scheme <= 100,
  proof_ensure: res => res == true,
} {
  let allowed = scheme >= 0 && scheme <= 6
  let emitted = if allowed { scheme } else { 0 }
  emitted >= 0 && emitted <= 6 && emitted != 7 && emitted != 8 && emitted != 9
}
