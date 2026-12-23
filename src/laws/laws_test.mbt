// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "template depth and indent laws" {
  assert_true(@laws.law_nest_depth_bounded(0, 32))
  assert_true(@laws.law_nest_depth_bounded(31, 32))
  assert_true(@laws.law_dedent_non_negative(1))
  assert_true(@laws.law_dedent_non_negative(4))
}
