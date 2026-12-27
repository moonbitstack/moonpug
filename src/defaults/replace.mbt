///|
fn filter_wordwrap(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind(
    "wordwrap",
    ["width", "break_long_words", "wrapstring", "break_on_hyphens"],
    args,
    named,
  )
  let width = b.int("width", 79)
  let break_long = b.flag("break_long_words", true)
  let hyphens = b.flag("break_on_hyphens", true)
  let wrapstring = match b.get("wrapstring") {
    Some(Null) | None => "\n"
    Some(v) => call.text(v)
  }
  let paragraphs = py_splitlines(soft(call, value), false)
  Text(
    paragraphs
    .map(line => wrap(line, width, break_long, hyphens).join(wrapstring))
    .join(wrapstring),
  )
}

///|
fn filter_format(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  if !args.is_empty() && !named.is_empty() {
    raise @spec.invalid(
      "format cannot handle positional and named arguments at the same time",
    )
  }
  let template = soft(call, value)
  let result = if named.is_empty() {
    percent_format(call, template, Positional(args))
  } else {
    percent_format(call, template, Named(named))
  }
  same_kind(value, result)
}

///|
fn filter_striptags(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("striptags", [], args, named))
  Text(strip_tags(soft(call, value)))
}

///|
/// markupsafe's `striptags`: comments, then tags, removed; whitespace
/// collapsed; entities decoded.
fn strip_tags(text : String) -> String {
  let mut value = text
  for pair in [("<!--", "-->"), ("<", ">")] {
    let (open, close) = pair
    for ;; {
      match value.find(open) {
        Some(start) =>
          match value[start + open.length():].find(close) {
            Some(at) =>
              value = value[:start].to_owned() +
                value[start + open.length() + at + close.length():].to_owned()
            None => break
          }
        None => break
      }
    }
  }
  html_unescape(py_split_ws(value).join(" "))
}

///|
fn filter_abs(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("abs", [], args, named))
  ignore(call)
  match value {
    Int(n) => Int(if n < 0 { -n } else { n })
    Double(d) => Double(d.abs())
    Bool(b) => Int(if b { 1 } else { 0 })
    _ => raise @spec.invalid("abs wants a number, not \{value.kind()}")
  }
}

///|
fn filter_int(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("int", ["default", "base"], args, named)
  let default = b.get("default").unwrap_or(Int(0))
  let base = b.int("base", 10)
  ignore(call)
  match value {
    Int(_) => value
    Bool(flag) => Int(if flag { 1 } else { 0 })
    Double(d) =>
      if d.is_nan() || d.is_inf() {
        default
      } else {
        Int(truncate_int(d))
      }
    Text(s) | Markup(s) =>
      match parse_int(s, base) {
        Some(n) => Int(n)
        None =>
          match parse_float(s) {
            Some(d) if !d.is_nan() && !d.is_inf() => Int(truncate_int(d))
            _ => default
          }
      }
    _ => default
  }
}

///|
fn filter_float(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("float", ["default"], args, named)
  ignore(call)
  match to_float(value) {
    Some(d) => Double(d)
    None => b.get("default").unwrap_or(Double(0.0))
  }
}

///|
fn filter_round(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("round", ["precision", "method"], args, named)
  let precision = b.int("precision", 0)
  let mode = b.text(call, "method", "common")
  let number = match to_float(value) {
    Some(d) if !(value is (Text(_) | Markup(_))) => d
    _ => raise @spec.invalid("round wants a number, not \{value.kind()}")
  }
  match (mode, value) {
    ("common", Int(_) | Bool(_)) =>
      Int(round_int(value.number().unwrap().to_int64(), precision))
    ("common", _) => Double(python_round(number, precision))
    ("ceil" | "floor", _) => {
      let scale = @math.pow(10.0, precision.to_double())
      let scaled = number * scale
      let r = if mode == "ceil" { scaled.ceil() } else { scaled.floor() }
      Double(r / scale)
    }
    _ => raise @spec.invalid("method must be common, ceil or floor")
  }
}

///|
/// Python's `round` of an integer: unchanged for places at or past the
/// point, else to the nearest ten, hundred and so on, half to even.
fn round_int(n : Int64, places : Int32) -> Int64 {
  if places >= 0 {
    return n
  }
  if places < -18 {
    return 0L
  }
  let unit = @math.pow(10.0, (-places).to_double()).to_int64()
  let negative = n < 0L
  let m = if negative { -n } else { n }
  let q = m / unit
  let r = m % unit
  let q = if r * 2L > unit || (r * 2L == unit && q % 2L == 1L) {
    q + 1L
  } else {
    q
  }
  if negative {
    -(q * unit)
  } else {
    q * unit
  }
}

///|
fn filter_filesizeformat(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("filesizeformat", ["binary"], args, named)
  ignore(call)
  let bytes = match to_float(value) {
    Some(d) => d
    None =>
      raise @spec.invalid("filesizeformat wants a number, not \{value.kind()}")
  }
  let binary = b.flag("binary", false)
  let base = if binary { 1024.0 } else { 1000.0 }
  let prefixes = if binary {
    ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB", "ZiB", "YiB"]
  } else {
    ["kB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"]
  }
  if bytes == 1.0 {
    return Text("1 Byte")
  }
  if bytes < base {
    return Text("\{bytes.to_int64()} Bytes")
  }
  let mut unit = 0.0
  for i, prefix in prefixes {
    unit = @math.pow(base, (i + 2).to_double())
    if bytes < unit {
      return Text(fixed(base * bytes / unit, 1) + " " + prefix)
    }
  }
  Text(fixed(base * bytes / unit, 1) + " " + prefixes[prefixes.length() - 1])
}
