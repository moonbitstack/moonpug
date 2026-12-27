///|
/// An integer or float literal in Python's spelling: `0x`, `0o`, `0b`
/// prefixes and `_` between digits.
fn Lexer::read_number(self : Lexer) -> Tok raise @spec.Refused {
  let start = self.pos
  let src = self.src
  let n = src.length()
  let unit = self.peek()
  let next = self.peek(ahead=1)
  if unit == '0' && next >= 0 {
    let radix = match next {
      'x' | 'X' => 16
      'o' | 'O' => 8
      'b' | 'B' => 2
      _ => 0
    }
    if radix > 0 {
      let mut i = start + 2
      while i < n &&
            (
              is_digit_in(src.code_unit_at(i).to_int(), radix) ||
              src.code_unit_at(i) == '_'
            ) {
        i += 1
      }
      self.advance(i)
      let digits = src[start + 2:i].to_owned().replace_all(old="_", new="")
      return Int(@string.parse_int64(digits, radix~)) catch {
        _ => raise self.fail("malformed number \{src[start:i]}")
      }
    }
  }
  let mut i = start
  while i < n &&
        (is_digit(src.code_unit_at(i).to_int()) || src.code_unit_at(i) == '_') {
    i += 1
  }
  let mut float = false
  let after_dot = start > 0 && src.code_unit_at(start - 1) == '.'
  if !after_dot &&
    i < n &&
    src.code_unit_at(i) == '.' &&
    i + 1 < n &&
    is_digit(src.code_unit_at(i + 1).to_int()) {
    float = true
    i += 1
    while i < n &&
          (is_digit(src.code_unit_at(i).to_int()) || src.code_unit_at(i) == '_') {
      i += 1
    }
  }
  if !after_dot &&
    i < n &&
    (src.code_unit_at(i) == 'e' || src.code_unit_at(i) == 'E') {
    let mut j = i + 1
    if j < n && (src.code_unit_at(j) == '+' || src.code_unit_at(j) == '-') {
      j += 1
    }
    if j < n && is_digit(src.code_unit_at(j).to_int()) {
      float = true
      while j < n &&
            (
              is_digit(src.code_unit_at(j).to_int()) ||
              src.code_unit_at(j) == '_'
            ) {
        j += 1
      }
      i = j
    }
  }
  let text = src[start:i].to_owned().replace_all(old="_", new="")
  if !float &&
    text.length() > 1 &&
    text.has_prefix("0") &&
    text.iter().any(ch => ch != '0') {
    raise self.fail("leading zeros are not allowed in \{text}")
  }
  let number = if float {
    Float(@string.parse_double(text)) catch {
      _ => raise self.fail("malformed number \{text}")
    }
  } else {
    Int(@string.parse_int64(text)) catch {
      _ => raise self.fail("integer out of range: \{text}")
    }
  }
  self.advance(i)
  number
}

///|
fn is_digit_in(unit : Int32, radix : Int32) -> Bool {
  match radix {
    16 =>
      is_digit(unit) ||
      (unit >= 'a' && unit <= 'f') ||
      (unit >= 'A' && unit <= 'F')
    8 => unit >= '0' && unit <= '7'
    _ => unit == '0' || unit == '1'
  }
}

///|
/// A quoted string with Python's escapes. It may span lines.
fn Lexer::read_string(self : Lexer) -> String raise @spec.Refused {
  let quote = self.peek()
  let line = self.line
  let column = self.column()
  let src = self.src
  let n = src.length()
  let out = StringBuilder()
  let mut i = self.pos + 1
  let mut run = i
  while i < n {
    let unit = src.code_unit_at(i).to_int()
    if unit == quote {
      out.write_string(src[run:i].to_owned())
      self.advance(i + 1)
      return out.to_string()
    }
    if unit == '\\' && i + 1 < n {
      out.write_string(src[run:i].to_owned())
      i = read_escape(src, i + 1, out)
      run = i
    } else {
      i += 1
    }
  }
  raise Syntax(
    template=self.template,
    line~,
    column~,
    reason="the string is never closed",
  )
}

///|
/// One escape after a backslash, written to `out`; returns where reading
/// continues. Unknown escapes keep their backslash, as Python does.
fn read_escape(src : String, at : Int32, out : StringBuilder) -> Int32 {
  let unit = src.code_unit_at(at).to_int()
  match unit {
    'n' => out.write_char('\n')
    't' => out.write_char('\t')
    'r' => out.write_char('\r')
    'a' => out.write_char('\u{07}')
    'b' => out.write_char('\u{08}')
    'f' => out.write_char('\u{0C}')
    'v' => out.write_char('\u{0B}')
    '\\' => out.write_char('\\')
    '\'' => out.write_char('\'')
    '"' => out.write_char('"')
    '\n' => ()
    'x' | 'u' | 'U' => {
      let width = match unit {
        'x' => 2
        'u' => 4
        _ => 8
      }
      match hex_value(src, at + 1, width) {
        Some(code) => {
          out.write_char(code.unsafe_to_char())
          return at + 1 + width
        }
        None => {
          out.write_char('\\')
          out.write_char(unit.unsafe_to_char())
        }
      }
    }
    _ if unit >= '0' && unit <= '7' => {
      let mut value = 0
      let mut i = at
      while i < at + 3 && i < src.length() {
        let d = src.code_unit_at(i).to_int()
        if d < '0' || d > '7' {
          break
        }
        value = value * 8 + (d - '0')
        i += 1
      }
      out.write_char(value.unsafe_to_char())
      return i
    }
    _ => {
      out.write_char('\\')
      out.write_char(unit.unsafe_to_char())
    }
  }
  at + 1
}

///|
fn hex_value(src : String, at : Int32, width : Int32) -> Int32? {
  if at + width > src.length() {
    return None
  }
  let mut value = 0
  for i in at..<(at + width) {
    let d = src.code_unit_at(i).to_int()
    let digit = if is_digit(d) {
      d - '0'
    } else if d >= 'a' && d <= 'f' {
      d - 'a' + 10
    } else if d >= 'A' && d <= 'F' {
      d - 'A' + 10
    } else {
      return None
    }
    value = value * 16 + digit
  }
  if value > 0x10FFFF {
    None
  } else {
    Some(value)
  }
}
