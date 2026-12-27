///|
/// A language block found in the source: the name it gives, its force and
/// safety if any, its body, the line of its head, and the offsets of the
/// body and of the end of the closing tag.
priv struct LangBlock {
  name : String
  force : Bool?
  safe : Bool?
  body : String
  line : Int32
  body_at : Int32
  after : Int32
  close_sign : Char?
}

///|
/// The language a found block is read in, or `None` when the stretch is
/// forced and the block stays text. A name no language answers to is
/// refused.
fn Reading::admit(
  self : Reading,
  block : LangBlock,
) -> Lang? raise @spec.Refused {
  match (self.langs)(block.name) {
    Some(lang) => if self.allows(lang) { Some(lang) } else { None }
    None =>
      raise Unknown(
        template=self.template,
        line=block.line,
        kind="language",
        name=block.name,
      )
  }
}

///|
fn skip_blanks(src : String, at : Int32) -> Int32 {
  let mut i = at
  while i < src.length() && is_space(src.code_unit_at(i).to_int()) {
    i += 1
  }
  i
}

///|
fn word_at(src : String, at : Int32) -> (String, Int32) {
  let mut i = at
  while i < src.length() && is_name_part(src.code_unit_at(i).to_int()) {
    i += 1
  }
  (src[at:i].to_owned(), i)
}

///|
/// Where the tag whose contents end at `at` closes: past the block
/// delimiter, with the sign before it.
fn tag_close(
  src : String,
  at : Int32,
  delimiters : Delimiters,
) -> (Int32, Char?)? {
  delimiters.close_block_at(src, at)
}

///|
/// `{% block lang=… force=… %}` whose contents begin at `at`, through its
/// matching `{% endblock %}`; inheritance blocks inside are counted so their
/// end tags stay theirs. `None` when the tag is not a language block.
fn lang_block(
  src : String,
  at : Int32,
  template : String,
  first_line : Int32,
  delimiters : Delimiters,
) -> LangBlock? raise @spec.Refused {
  let (word, i) = word_at(src, skip_blanks(src, at))
  if word != "block" {
    return None
  }
  let i = skip_blanks(src, i)
  if !starts_at(src, "lang=", i) {
    return None
  }
  let (name, i) = word_at(src, i + 5)
  if name.is_empty() {
    raise lang_syntax(src, i, template, first_line, "lang= names no language")
  }
  let mut i = skip_blanks(src, i)
  let mut force = None
  if starts_at(src, "force=", i) {
    let (value, j) = word_at(src, i + 6)
    force = match value {
      "true" => Some(true)
      "false" => Some(false)
      _ =>
        raise lang_syntax(
          src,
          i,
          template,
          first_line,
          "force takes true or false, not \{value}",
        )
    }
    i = skip_blanks(src, j)
  }
  let mut safe = None
  if starts_at(src, "safe=", i) {
    let (value, j) = word_at(src, i + 5)
    safe = match value {
      "true" => Some(true)
      "false" => Some(false)
      _ =>
        raise lang_syntax(
          src,
          i,
          template,
          first_line,
          "safe takes true or false, not \{value}",
        )
    }
    i = skip_blanks(src, j)
  }
  guard tag_close(src, i, delimiters) is Some((body_at, open_sign)) else {
    raise lang_syntax(
      src,
      i,
      template,
      first_line,
      "expected \{delimiters.block_end} after the language block's head",
    )
  }
  let mut depth = 1
  let mut k = body_at
  while k < src.length() {
    if !starts_at(src, delimiters.block_start, k) {
      k += 1
      continue
    }
    let mut j = k + delimiters.block_start.length()
    let sign = if j < src.length() && src.code_unit_at(j) is ('-' | '+') {
      j += 1
      src.code_unit_at(j - 1).to_int().to_char()
    } else {
      None
    }
    let (inner, j) = word_at(src, skip_blanks(src, j))
    match inner {
      "block" => depth += 1
      "endblock" => {
        depth -= 1
        if depth == 0 {
          let mut end = skip_blanks(src, j)
          while end < src.length() && tag_close(src, end, delimiters) is None {
            end += 1
          }
          guard tag_close(src, end, delimiters) is Some((after, close_sign)) else {
            break
          }
          let mut body = src[body_at:k].to_owned()
          if open_sign == Some('-') {
            body = body.trim_start(chars=" \t\n\r\u{0B}\u{0C}").to_owned()
          }
          if sign == Some('-') {
            body = body.trim_end(chars=" \t\n\r\u{0B}\u{0C}").to_owned()
          }
          let line = line_of(src, at) + first_line - 1
          return Some({
            name,
            force,
            safe,
            body,
            line,
            body_at,
            after,
            close_sign,
          })
        }
      }
      _ => ()
    }
    k = j
  }
  raise lang_syntax(
    src,
    at,
    template,
    first_line,
    "the \{name} block is never closed with endblock",
  )
}

///|
fn line_of(src : String, at : Int32) -> Int32 {
  let mut line = 1
  for i in 0..<at {
    if src.code_unit_at(i) == '\n' {
      line += 1
    }
  }
  line
}

///|
fn lang_syntax(
  src : String,
  at : Int32,
  template : String,
  first_line : Int32,
  reason : String,
) -> @spec.Refused {
  let line = line_of(src, at) + first_line - 1
  let start = match src[:at].rev_find("\n") {
    Some(n) => n + 1
    None => 0
  }
  Syntax(template~, line~, column=at - start + 1, reason~)
}
