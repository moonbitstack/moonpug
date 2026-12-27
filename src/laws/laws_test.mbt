// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "template depth, loop, macro, write, escape, and url laws" {
  assert_true(@laws.law_nest_depth_bounded(0, 32))
  assert_true(@laws.law_nest_depth_bounded(31, 32))
  assert_true(@laws.law_dedent_non_negative(1))
  assert_true(@laws.law_dedent_non_negative(4))
  assert_true(@laws.law_loop_iters_bounded(0, 100))
  assert_true(@laws.law_loop_iters_bounded(99, 100))
  assert_true(@laws.law_macro_calls_bounded(0, 50))
  assert_true(@laws.law_write_budget_bounded(10, 5, 20))
  assert_true(@laws.law_write_budget_bounded(10, 15, 20))
  assert_true(@laws.law_markup_escape_idempotent(0))
  assert_true(@laws.law_markup_escape_idempotent(1))
  assert_true(@laws.law_url_scheme_whitelist_safe(0))
  assert_true(@laws.law_url_scheme_whitelist_safe(2))
  assert_true(@laws.law_url_scheme_whitelist_safe(7))
  assert_true(@laws.law_url_scheme_whitelist_safe(8))
  assert_true(@laws.law_url_scheme_whitelist_safe(9))
}
