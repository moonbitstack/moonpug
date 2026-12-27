///|
/// The parts of a format spec: `[[fill]align][sign][z][#][0][width][,_][.precision][type]`.
priv struct Spec {
  fill : Char
  align : Char?
  sign : Char
  coerce : Bool
  alternate : Bool
  width : Int32
  grouping : Char?
  precision : Int32?
  kind : Char?
}

///|
fn parse_spec(text : String) -> Spec raise @spec.Refused {
  let cs = text.iter().collect()
  let mut i = 0
  let mut fill = ' '
  let mut align : Char? = None
  if cs.length() >= 2 && cs[1] is ('<' | '>' | '=' | '^') {
    fill = cs[0]
    align = Some(cs[1])
    i = 2
  } else if cs.length() >= 1 && cs[0] is ('<' | '>' | '=' | '^') {
    align = Some(cs[0])
    i = 1
  }
  let mut sign = '-'
  if i < cs.length() && cs[i] is ('+' | '-' | ' ') {
    sign = cs[i]
    i += 1
  }
  let mut coerce = false
  if i < cs.length() && cs[i] == 'z' {
    coerce = true
    i += 1
  }
  let mut alternate = false
  if i < cs.length() && cs[i] == '#' {
    alternate = true
    i += 1
  }
  if i < cs.length() && cs[i] == '0' {
    if align is None {
      fill = '0'
      align = Some('=')
    }
    i += 1
  }
  let mut width = 0
  while i < cs.length() && cs[i].is_ascii_digit() {
    width = width * 10 + (cs[i].to_int() - '0'.to_int())
    i += 1
  }
  let mut grouping : Char? = None
  if i < cs.length() && cs[i] is (',' | '_') {
    grouping = Some(cs[i])
    i += 1
  }
  let mut precision : Int32? = None
  if i < cs.length() && cs[i] == '.' {
    i += 1
    let start = i
    let mut p = 0
    while i < cs.length() && cs[i].is_ascii_digit() {
      p = p * 10 + (cs[i].to_int() - '0'.to_int())
      i += 1
    }
    if i == start {
      raise @spec.invalid("format specifier missing precision")
    }
    precision = Some(p)
  }
  let kind = if i < cs.length() { Some(cs[i]) } else { None }
  if i + 1 < cs.length() {
    raise @spec.invalid("invalid format specifier")
  }
  { fill, align, sign, coerce, alternate, width, grouping, precision, kind, }
}

///|
/// `format(value, spec)`.
fn format_value(
  call : @spec.Call,
  value : @spec.Value,
  spec_text : String,
) -> String raise @spec.Refused {
  if spec_text.is_empty() {
    return call.text(value)
  }
  let spec = parse_spec(spec_text)
  match value {
    Text(s) | Markup(s) => {
      if spec.kind is Some(k) && k != 's' {
        raise @spec.invalid("unknown format code \{k} for object of type 'str'")
      }
      if spec.sign != '-' || spec.alternate || spec.grouping is Some(_) {
        raise @spec.invalid(
          "this option is not allowed in string format specifier",
        )
      }
      let body = match spec.precision {
        Some(p) => chars_slice(s, 0, p)
        None => s
      }
      pad(body, spec, '<', "")
    }
    Int(_) | Bool(_) =>
      match spec.kind {
        Some('e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%') =>
          format_float(value.number().unwrap(), spec)
        _ => format_int(integer_of(value), spec)
      }
    Double(d) => format_float(d, spec)
    _ =>
      raise @spec.invalid("unsupported format string passed to \{value.kind()}")
  }
}

///|
fn group_digits(digits : String, sep : Char, every : Int32) -> String {
  let cs = digits.iter().collect()
  let out = []
  for i, c in cs {
    if i > 0 && (cs.length() - i) % every == 0 {
      out.push(sep)
    }
    out.push(c)
  }
  String::from_array(out)
}

///|
fn format_int(n : Int64, spec : Spec) -> String raise @spec.Refused {
  if spec.precision is Some(_) {
    raise @spec.invalid("precision not allowed in integer format specifier")
  }
  let magnitude = if n < 0 { -n } else { n }
  let (digits, prefix) = match spec.kind {
    None | Some('d') | Some('n') => (magnitude.to_string(), "")
    Some('b') => (magnitude.to_string(radix=2), "0b")
    Some('o') => (magnitude.to_string(radix=8), "0o")
    Some('x') => (magnitude.to_string(radix=16), "0x")
    Some('X') => (magnitude.to_string(radix=16).to_upper(), "0X")
    Some('c') => return pad(code_point(n).to_string(), spec, '<', "")
    Some(k) =>
      raise @spec.invalid("unknown format code \{k} for object of type 'int'")
  }
  let sign = if n < 0 {
    "-"
  } else if spec.sign == '+' {
    "+"
  } else if spec.sign == ' ' {
    " "
  } else {
    ""
  }
  let lead = sign + (if spec.alternate { prefix } else { "" })
  let grouped = match spec.grouping {
    Some(sep) => {
      let every = if spec.kind is Some('b' | 'o' | 'x' | 'X') { 4 } else { 3 }
      grouped_digits(digits, sep, every, spec, spec.width - char_count(lead))
    }
    None => digits
  }
  pad(grouped, spec, '>', lead)
}

///|
fn format_float(d : Double, spec : Spec) -> String raise @spec.Refused {
  let negative = d < 0.0 || (d == 0.0 && 1.0 / d < 0.0)
  let magnitude = d.abs()
  let mut body = match spec.kind {
    Some('f' | 'F') => fixed(magnitude, spec.precision.unwrap_or(6))
    Some('e' | 'E') =>
      scientific(magnitude, spec.precision.unwrap_or(6), spec.kind == Some('E'))
    Some('g' | 'G' | 'n') =>
      general(
        magnitude,
        spec.precision.unwrap_or(6),
        spec.kind == Some('G'),
        spec.alternate,
      )
    Some('%') => fixed(magnitude * 100.0, spec.precision.unwrap_or(6)) + "%"
    None =>
      match spec.precision {
        Some(p) => {
          let g = general(magnitude, p, false, spec.alternate)
          if g.contains(".") ||
            g.contains("e") ||
            g.contains("n") ||
            g.contains("i") {
            g
          } else {
            g + ".0"
          }
        }
        None => @spec.python_float(magnitude)
      }
    Some(k) =>
      raise @spec.invalid("unknown format code \{k} for object of type 'float'")
  }
  if spec.kind is Some('F') {
    body = body.to_upper()
  }
  if spec.alternate &&
    !body.contains(".") &&
    body.iter().all(c => c.is_ascii_digit()) {
    body = body + "."
  }
  let negative = negative &&
    !(spec.coerce &&
    body.iter().all(c => c is ('0' | '.' | '%' | 'e' | 'E' | '+')))
  let sign = if negative && !d.is_nan() {
    "-"
  } else if spec.sign == '+' {
    "+"
  } else if spec.sign == ' ' {
    " "
  } else {
    ""
  }
  match spec.grouping {
    Some(sep) => {
      let cut = first_index(body.iter().collect()[:], c => !c.is_ascii_digit()).unwrap_or(
        char_count(body),
      )
      let rest = chars_slice(body, cut, char_count(body))
      body = grouped_digits(
          chars_slice(body, 0, cut),
          sep,
          3,
          spec,
          spec.width - char_count(sign) - char_count(rest),
        ) +
        rest
    }
    None => ()
  }
  pad(body, spec, '>', sign)
}

///|
/// Digits with separators every `every`. Zero padding after the sign goes
/// into the digits, separators and all, up to `width`, as Python fills
/// `0,` and `0_` widths; it never starts with a separator.
fn grouped_digits(
  digits : String,
  sep : Char,
  every : Int32,
  spec : Spec,
  width : Int32,
) -> String {
  let mut grouped = group_digits(digits, sep, every)
  if spec.fill != '0' || spec.align != Some('=') {
    return grouped
  }
  let mut padded = digits
  while char_count(grouped) < width {
    padded = "0" + padded
    grouped = group_digits(padded, sep, every)
  }
  if grouped.has_prefix(sep.to_string()) {
    "0" + grouped
  } else {
    grouped
  }
}

///|
/// Fill to the width: `<` `>` `^` place the text, `=` puts the fill after
/// the sign.
fn pad(body : String, spec : Spec, default : Char, sign : String) -> String {
  let len = char_count(body) + char_count(sign)
  if len >= spec.width {
    return sign + body
  }
  let gap = spec.width - len
  let fill = spec.fill.to_string()
  match spec.align.unwrap_or(default) {
    '<' => sign + body + fill.repeat(gap)
    '^' => fill.repeat(gap / 2) + sign + body + fill.repeat(gap - gap / 2)
    '=' => sign + fill.repeat(gap) + body
    _ => fill.repeat(gap) + sign + body
  }
}
