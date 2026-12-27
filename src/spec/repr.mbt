///|
/// A float the way Python writes it: the shortest digits that read back the
/// same, fixed between `1e-4` and `1e16`, scientific outside.
pub fn python_float(d : Double) -> String {
  if d.is_nan() {
    return "nan"
  }
  if d.is_inf() {
    return if d > 0.0 { "inf" } else { "-inf" }
  }
  let sign = if d < 0.0 || (d == 0.0 && 1.0 / d < 0.0) { "-" } else { "" }
  let (digits, exponent) = shortest_digits(d.abs())
  let body = if exponent >= -4 && exponent < 16 {
    if exponent >= 0 {
      let whole = exponent + 1
      if digits.length() <= whole {
        digits + "0".repeat(whole - digits.length()) + ".0"
      } else {
        digits[:whole].to_owned() + "." + digits[whole:].to_owned()
      }
    } else {
      "0." + "0".repeat(-exponent - 1) + digits
    }
  } else {
    let mantissa = if digits.length() == 1 {
      digits
    } else {
      digits[:1].to_owned() + "." + digits[1:].to_owned()
    }
    let sign_e = if exponent < 0 { "-" } else { "+" }
    let e = exponent.abs()
    mantissa + "e" + sign_e + (if e < 10 { "0" } else { "" }) + e.to_string()
  }
  sign + body
}

///|
/// The shortest decimal digits of a non-negative finite double and the
/// exponent of the first digit, read off `Double::to_string`, which already
/// prints the shortest round trip.
fn shortest_digits(d : Double) -> (String, Int32) {
  if d == 0.0 {
    return ("0", 0)
  }
  let text = d.to_string()
  let (mantissa, shift) = match text.find("e") {
    Some(at) => {
      let e = @string.parse_int(text[at + 1:]) catch { _ => 0 }
      (text[:at].to_owned(), e)
    }
    None => (text, 0)
  }
  let (whole, fraction) = match mantissa.find(".") {
    Some(at) => (mantissa[:at].to_owned(), mantissa[at + 1:].to_owned())
    None => (mantissa, "")
  }
  let all = whole + fraction
  let mut lead = 0
  while lead < all.length() - 1 && all[lead] == '0' {
    lead += 1
  }
  let mut tail = all.length()
  while tail > lead + 1 && all[tail - 1] == '0' {
    tail -= 1
  }
  let digits = all[lead:tail].to_owned()
  (digits, whole.length() - 1 - lead + shift)
}

///|
/// Python's `repr` of a string: single quotes unless the text holds one and
/// no double quote, with the escapes Python writes.
pub fn repr_text(s : String) -> String {
  let quote = if s.contains("'") && !s.contains("\"") { '"' } else { '\'' }
  let out = StringBuilder()
  out.write_char(quote)
  for ch in s {
    match ch {
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      c if c == quote => {
        out.write_char('\\')
        out.write_char(c)
      }
      c if c.to_int() < 0x20 || c.to_int() == 0x7F => {
        let hex = c.to_int().to_string(radix=16)
        out.write_string(
          "\\x" + (if hex.length() < 2 { "0" } else { "" }) + hex,
        )
      }
      c => out.write_char(c)
    }
  }
  out.write_char(quote)
  out.to_string()
}
