///|
/// Python's `str.format`: `{}` and `{0}` take positional values in turn or
/// by index, `{name}` named ones; `.attr` and `[key]` reach inside; `!r`,
/// `!s` and `!a` convert; `:spec` formats, with nested `{}` in the spec.
/// `escape` is markup's `format`: each field escaped unless it is markup.
fn str_format(
  call : @spec.Call,
  template : String,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  escape~ : Bool = false,
) -> String raise @spec.Refused {
  let cs = template.iter().collect()
  let out = StringBuilder()
  let auto = Ref(0)
  let mut i = 0
  while i < cs.length() {
    let ch = cs[i]
    if ch == '{' && i + 1 < cs.length() && cs[i + 1] == '{' {
      out.write_char('{')
      i += 2
      continue
    }
    if ch == '}' && i + 1 < cs.length() && cs[i + 1] == '}' {
      out.write_char('}')
      i += 2
      continue
    }
    if ch == '}' {
      raise @spec.invalid("single '}' encountered in format string")
    }
    if ch != '{' {
      out.write_char(ch)
      i += 1
      continue
    }
    let mut depth = 1
    let start = i + 1
    i += 1
    while i < cs.length() && depth > 0 {
      if cs[i] == '{' {
        depth += 1
      } else if cs[i] == '}' {
        depth -= 1
      }
      i += 1
    }
    if depth > 0 {
      raise @spec.invalid("expected '}' before end of string")
    }
    let field = String::from_array(cs[start:i - 1])
    out.write_string(replacement(call, field, args, named, auto, escape))
  }
  out.to_string()
}

///|
fn replacement(
  call : @spec.Call,
  field : String,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  auto : Ref[Int32],
  escape : Bool,
) -> String raise @spec.Refused {
  let cs = field.iter().collect()
  let mut i = 0
  let mut bracket = 0
  while i < cs.length() && (bracket > 0 || !(cs[i] is ('!' | ':'))) {
    if cs[i] == '[' {
      bracket += 1
    } else if cs[i] == ']' {
      bracket -= 1
    }
    i += 1
  }
  let name = String::from_array(cs[:i])
  let mut conversion : Char? = None
  if i < cs.length() && cs[i] == '!' {
    if i + 1 >= cs.length() {
      raise @spec.invalid(
        "end of string while looking for conversion specifier",
      )
    }
    conversion = Some(cs[i + 1])
    i += 2
  }
  let spec = if i < cs.length() && cs[i] == ':' {
    str_format(call, String::from_array(cs[i + 1:]), args, named)
  } else if i < cs.length() {
    raise @spec.invalid("expected ':' after conversion specifier")
  } else {
    ""
  }
  let value = field_value(call, name, args, named, auto)
  let converted = match conversion {
    None => value
    Some('s') => Text(call.text(value))
    Some('r') => Text(value.repr())
    Some('a') => Text(ascii_of(value.repr()))
    Some(c) => raise @spec.invalid("unknown conversion specifier \{c}")
  }
  let text = format_value(call, converted, spec)
  if escape && !(converted is Markup(_)) {
    @spec.escape(text)
  } else {
    text
  }
}

///|
fn field_value(
  call : @spec.Call,
  name : String,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  auto : Ref[Int32],
) -> @spec.Value raise @spec.Refused {
  let cs = name.iter().collect()
  let mut i = 0
  while i < cs.length() && !(cs[i] is ('.' | '[')) {
    i += 1
  }
  let first = String::from_array(cs[:i])
  let mut value = if first.is_empty() {
    if auto.val < 0 {
      raise @spec.invalid(
        "cannot switch from manual field specification to automatic field numbering",
      )
    }
    let k = auto.val
    auto.val += 1
    match args.get(k) {
      Some(v) => v
      None =>
        raise @spec.invalid(
          "replacement index \{k} out of range for positional args tuple",
        )
    }
  } else if first.iter().all(c => c.is_ascii_digit()) {
    if auto.val > 0 {
      raise @spec.invalid(
        "cannot switch from automatic field numbering to manual field specification",
      )
    }
    auto.val = -1
    let k = @string.parse_int(first) catch { _ => -1 }
    match args.get(k) {
      Some(v) => v
      None =>
        raise @spec.invalid(
          "replacement index \{k} out of range for positional args tuple",
        )
    }
  } else {
    match named.get(first) {
      Some(v) => v
      None => raise @spec.unknown("name", first)
    }
  }
  while i < cs.length() {
    if cs[i] == '.' {
      let start = i + 1
      i = start
      while i < cs.length() && !(cs[i] is ('.' | '[')) {
        i += 1
      }
      let name = String::from_array(cs[start:i])
      value = match value.field(name) {
        Some(v) => v
        None =>
          match attr(value, name) {
            Some(m) => m
            None => raise @spec.unknown("attribute", name)
          }
      }
    } else if cs[i] == '[' {
      let start = i + 1
      while i < cs.length() && cs[i] != ']' {
        i += 1
      }
      if i >= cs.length() {
        raise @spec.invalid("missing ']' in format string")
      }
      let key = String::from_array(cs[start:i])
      i += 1
      let k : @spec.Value = if !key.is_empty() &&
        key.iter().all(c => c.is_ascii_digit()) {
        Int(@string.parse_int64(key) catch { _ => 0L })
      } else {
        Text(key)
      }
      value = match value.item(k) {
        Some(v) => v
        None => raise @spec.unknown("name", key)
      }
    } else {
      raise @spec.invalid(
        "only '.' or '[' may follow ']' in format field specifier",
      )
    }
  }
  ignore(call)
  value
}
