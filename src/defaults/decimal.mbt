///|
/// A number written as Python's `Decimal` reads it: sign, digits and
/// exponent; `None` for anything else, the infinities and NaN included.
fn decimal_of(text : String) -> (Bool, String, Int32)? {
  let s = text
    .trim(chars=" \t\n\r\u{0B}\u{0C}")
    .to_owned()
    .replace_all(old="_", new="")
  let cs = s.iter().collect()
  let mut i = 0
  let negative = if i < cs.length() && (cs[i] == '-' || cs[i] == '+') {
    i += 1
    cs[i - 1] == '-'
  } else {
    false
  }
  let digits = StringBuilder()
  let mut seen = false
  let mut exponent = 0
  while i < cs.length() && cs[i].is_ascii_digit() {
    digits.write_char(cs[i])
    seen = true
    i += 1
  }
  if i < cs.length() && cs[i] == '.' {
    i += 1
    while i < cs.length() && cs[i].is_ascii_digit() {
      digits.write_char(cs[i])
      exponent -= 1
      seen = true
      i += 1
    }
  }
  if !seen {
    return None
  }
  if i < cs.length() && (cs[i] == 'e' || cs[i] == 'E') {
    i += 1
    let sign = if i < cs.length() && (cs[i] == '-' || cs[i] == '+') {
      i += 1
      if cs[i - 1] == '-' {
        -1
      } else {
        1
      }
    } else {
      1
    }
    let start = i
    let mut e = 0
    while i < cs.length() && cs[i].is_ascii_digit() {
      e = e * 10 + (cs[i].to_int() - '0'.to_int())
      i += 1
    }
    if i == start {
      return None
    }
    exponent += sign * e
  }
  if i != cs.length() {
    return None
  }
  let d = digits.to_string().trim_start(chars="0").to_owned()
  Some((negative, if d.is_empty() { "0" } else { d }, exponent))
}

///|
/// Thousands grouped by commas, the integer part of `number` only.
fn group_thousands(number : String) -> String {
  let (sign, rest) = if number.has_prefix("-") {
    ("-", number[1:].to_owned())
  } else {
    ("", number)
  }
  let (int_part, dec_part) = match rest.find(".") {
    Some(at) => (rest[:at].to_owned(), rest[at:].to_owned())
    None => (rest, "")
  }
  sign + group_digits(int_part, ',', 3) + dec_part
}

///|
fn filter_floatformat(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("floatformat", ["arg"], args, named)
  let mut arg = match b.get("arg") {
    Some(Int(n)) => n.to_string()
    Some(v) => call.text(v)
    None => "-1"
  }
  let mut grouping = false
  if arg.has_suffix("gu") || arg.has_suffix("ug") {
    grouping = false
    arg = arg[:arg.length() - 2].to_owned()
  } else if arg.has_suffix("g") {
    grouping = true
    arg = arg[:arg.length() - 1].to_owned()
  } else if arg.has_suffix("u") {
    arg = arg[:arg.length() - 1].to_owned()
  }
  if arg.is_empty() {
    arg = "-1"
  }
  let input = match value {
    Double(d) => @spec.python_float(d)
    _ => soft(call, value)
  }
  let parsed = match decimal_of(input) {
    Some(d) => Some(d)
    None =>
      match parse_float(input) {
        Some(f) if !f.is_nan() && !f.is_inf() =>
          decimal_of(@spec.python_float(f))
        Some(_) => return Text(input)
        None => None
      }
  }
  guard parsed is Some((negative, digits, exponent)) else { return Text("") }
  guard parse_int(arg, 10) is Some(p64) else { return Text(input) }
  if digits.length() + exponent.abs() > 200 {
    return Text(input)
  }
  let p = p64.to_int()
  let fraction = exponent < 0 &&
    digits.length() > 0 &&
    digits[(digits.length() + exponent).max(0):].iter().any(c => c != '0')
  let finish = (number : String) => {
    @spec.Value::Markup(if grouping { group_thousands(number) } else { number })
  }
  if !fraction && p <= 0 {
    let whole = if exponent >= 0 {
      digits + "0".repeat(exponent)
    } else if digits.length() + exponent > 0 {
      digits[:digits.length() + exponent].to_owned()
    } else {
      "0"
    }
    let whole = whole.trim_start(chars="0").to_owned()
    let whole = if whole.is_empty() { "0" } else { whole }
    return finish(if negative && whole != "0" { "-" + whole } else { whole })
  }
  let places = p.abs()
  let coefficient = @string.parse_bigint(digits) catch { _ => return Text("") }
  let scaled = if exponent >= -places {
    coefficient * ten_to(exponent + places)
  } else {
    let unit = ten_to(-places - exponent)
    let q = coefficient / unit
    let r = coefficient % unit
    if r * 2N >= unit {
      q + 1N
    } else {
      q
    }
  }
  let mut text = scaled.to_string()
  while text.length() <= places {
    text = "0" + text
  }
  let number = if places == 0 {
    text
  } else {
    text[:text.length() - places].to_owned() +
    "." +
    text[text.length() - places:].to_owned()
  }
  finish(if negative && scaled != 0N { "-" + number } else { number })
}
