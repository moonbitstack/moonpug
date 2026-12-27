///|
/// A method of a string, list or mapping, bound to the value, as Python
/// offers it to a template: `d.items()`, `s.split(",")`, `l.append(x)`.
/// `None` when the value has no method of that name.
pub fn attr(value : @spec.Value, name : String) -> @spec.Value? {
  let bound = fn(run : @spec.Func) -> @spec.Value? {
    Some(@spec.Value::func(name, run))
  }
  match value {
    Text(s) | Markup(s) =>
      match string_method(value, s, name) {
        Some(run) => bound(run)
        None => None
      }
    Seq(items) =>
      match list_method(items, name) {
        Some(run) => bound(run)
        None => None
      }
    Tuple(items) =>
      match name {
        "count" => bound((_, args, _) => Int(count_items(items, args)))
        "index" => bound((_, args, _) => Int(index_items(items, args, "tuple")))
        _ => None
      }
    Dict(fields) =>
      match dict_method(fields, name) {
        Some(run) => bound(run)
        None => None
      }
    Int(_) | Double(_) | Bool(_) =>
      match (name, value) {
        ("real" | "numerator", Bool(b)) => Some(Int(if b { 1 } else { 0 }))
        ("real", _) | ("numerator", Int(_)) => Some(value)
        ("imag", Double(_)) => Some(Double(0.0))
        ("imag", _) => Some(Int(0))
        ("denominator", Int(_) | Bool(_)) => Some(Int(1))
        _ =>
          match number_method(value, name) {
            Some(run) => bound(run)
            None => None
          }
      }
    _ => None
  }
}

///|
/// The methods of a number a template reaches for: `is_integer`,
/// `as_integer_ratio`, `bit_length`, `conjugate` and a float's `hex`.
fn number_method(value : @spec.Value, name : String) -> @spec.Func? {
  let value = match value {
    Bool(b) => @spec.Value::Int(if b { 1 } else { 0 })
    v => v
  }
  let run : @spec.Func = match (name, value) {
    ("is_integer", Int(_)) =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(true)
      }
    ("is_integer", Double(d)) =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!d.is_inf() && d == d.floor())
      }
    ("conjugate", _) =>
      (_, a, n) => {
        none_args(a, n, name)
        value
      }
    ("bit_length", Int(i)) =>
      (_, a, n) => {
        none_args(a, n, name)
        let m = if i < 0L { -i } else { i }
        Int((64 - m.clz()).to_int64())
      }
    ("as_integer_ratio", Int(_)) =>
      (_, a, n) => {
        none_args(a, n, name)
        Tuple([value, Int(1)])
      }
    ("as_integer_ratio", Double(d)) =>
      (_, a, n) => {
        none_args(a, n, name)
        if d.is_nan() || d.is_inf() {
          raise @spec.invalid(
            "cannot convert \{@spec.python_float(d)} to integer ratio",
          )
        }
        let (negative, mantissa, exponent) = exact(d)
        let (num, den) = if exponent >= 0 {
          (mantissa * (1N << exponent), 1N)
        } else {
          let den = 1N << -exponent
          let g = gcd(mantissa, den)
          (mantissa / g, den / g)
        }
        let top = @bigint.BigInt::from_int64(9223372036854775807L)
        if num > top || den > top {
          raise @spec.invalid(
            "\{@spec.python_float(d)} does not fit in a 64-bit integer ratio",
          )
        }
        let num = if negative { -num } else { num }
        Tuple([Int(num.to_int64()), Int(den.to_int64())])
      }
    ("hex", Double(d)) =>
      (_, a, n) => {
        none_args(a, n, name)
        Text(float_hex(d))
      }
    _ => return None
  }
  Some(run)
}

///|
fn gcd(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  if b == 0N {
    a
  } else {
    gcd(b, a % b)
  }
}

///|
/// Python's `float.hex()`: `0x1.8000000000000p+1`, thirteen hex digits of
/// fraction.
fn float_hex(d : Double) -> String {
  if d.is_nan() {
    return "nan"
  }
  if d.is_inf() {
    return if d > 0.0 { "inf" } else { "-inf" }
  }
  let bits = d.reinterpret_as_uint64()
  let sign = if bits >> 63 == 1UL { "-" } else { "" }
  let biased = ((bits >> 52) & 0x7FFUL).to_int()
  let fraction = bits & 0xFFFFFFFFFFFFFUL
  if biased == 0 && fraction == 0UL {
    return sign + "0x0.0p+0"
  }
  let (lead, exponent) = if biased == 0 {
    ("0", -1022)
  } else {
    ("1", biased - 1023)
  }
  let mut digits = fraction.to_string(radix=16)
  digits = "0".repeat(13 - digits.length()) + digits
  let e = if exponent >= 0 {
    "+" + exponent.to_string()
  } else {
    exponent.to_string()
  }
  "\{sign}0x\{lead}.\{digits}p\{e}"
}

///|
fn one(
  args : Array[@spec.Value],
  who : String,
) -> @spec.Value raise @spec.Refused {
  match args {
    [a] => a
    _ =>
      raise @spec.invalid(
        "\{who} takes exactly one argument (\{args.length()} given)",
      )
  }
}

///|
fn none_args(
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  who : String,
) -> Unit raise @spec.Refused {
  if !args.is_empty() || !named.is_empty() {
    raise @spec.invalid("\{who} takes no arguments")
  }
}

///|
fn count_items(
  items : Array[@spec.Value],
  args : Array[@spec.Value],
) -> Int64 raise @spec.Refused {
  let x = one(args, "count")
  items.iter().filter(v => v == x).count().to_int64()
}

///|
fn index_items(
  items : Array[@spec.Value],
  args : Array[@spec.Value],
  who : String,
) -> Int64 raise @spec.Refused {
  let x = one(args, "index")
  match items.search(x) {
    Some(i) => i.to_int64()
    None => raise @spec.invalid("\{who}.index(x): x not in \{who}")
  }
}

///|
fn text_arg(
  call : @spec.Call,
  args : Array[@spec.Value],
  i : Int32,
  who : String,
) -> String raise @spec.Refused {
  match args.get(i) {
    Some(Text(s) | Markup(s)) => s
    Some(v) => raise @spec.invalid("\{who} wants a string, not \{v.kind()}")
    None => {
      ignore(call)
      raise @spec.invalid("\{who} is missing an argument")
    }
  }
}

///|
/// A prefix test against a string or a tuple of strings, from `start` to
/// `end`, as `startswith` and `endswith` take them.
fn bounds(
  args : Array[@spec.Value],
  n : Int32,
  who : String,
) -> (Int32, Int32) raise @spec.Refused {
  let norm = (v : Int64) => {
    let v = v.to_int()
    if v < 0 {
      (v + n).max(0)
    } else {
      v.min(n)
    }
  }
  let at = (i : Int32, default : Int32) => {
    match args.get(i) {
      None | Some(Null) => Ok(default)
      Some(Int(v)) => Ok(norm(v))
      Some(Bool(b)) => Ok(norm(if b { 1L } else { 0L }))
      Some(_) => Err(())
    }
  }
  match (at(1, 0), at(2, n)) {
    (Ok(start), Ok(end)) => (start, end)
    _ => raise @spec.invalid("\{who}: slice indices must be integers or None")
  }
}

///|
fn affix(
  call : @spec.Call,
  s : String,
  args : Array[@spec.Value],
  who : String,
  suffix : Bool,
) -> Bool raise @spec.Refused {
  if args.is_empty() || args.length() > 3 {
    raise @spec.invalid("\{who} takes one to three arguments")
  }
  let n = char_count(s)
  let norm = fn(v : Int32) { if v < 0 { (v + n).max(0) } else { v.min(n) } }
  let start = match args.get(1) {
    Some(Int(v)) => norm(v.to_int())
    _ => 0
  }
  let end = match args.get(2) {
    Some(Int(v)) => norm(v.to_int())
    _ => n
  }
  let part = chars_slice(s, start, end)
  let candidates = match args[0] {
    Tuple(items) | Seq(items) => items
    other => [other]
  }
  for c in candidates {
    let t = match c {
      Text(t) | Markup(t) => t
      _ => raise @spec.invalid("\{who} first arg must be str or a tuple of str")
    }
    if start > end && !t.is_empty() {
      continue
    }
    if (if suffix { part.has_suffix(t) } else { part.has_prefix(t) }) {
      return true
    }
  }
  ignore(call)
  false
}
