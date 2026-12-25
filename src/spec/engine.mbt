// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Custom template tag handler invoked for user-registered `{% name ... %}`
/// inline or block tags. Receives the render `Call`, positional arguments,
/// keyword arguments, and rendered inner body (empty for inline tags).
pub type Tag = (Call, Array[Value], Map[String, Value], String) -> String raise Refused

///|
/// Open template engine contract allowing upper frameworks to swap template engines without changing call sites.
pub(open) trait TemplateEngine {
  fn render_values(Self, String, Map[String, Value]) -> String raise Refused
  fn render_source(Self, StringView, Map[String, Value]) -> String raise Refused
  fn has_template(Self, String) -> Bool
}

///|
/// Renders a named template through any `TemplateEngine` using a `ToJson` context.
pub fn[E : TemplateEngine, C : @json.ToJson] render_with(
  engine : E,
  name : String,
  context : C,
) -> String raise Refused {
  let values : Map[String, Value] = match context.to_json() {
    Object(entries) => {
      let out : Map[String, Value] = Map([])
      for k, v in entries {
        out[k] = Value::of_json(v)
      }
      out
    }
    _ => Map([])
  }
  engine.render_values(name, values)
}
