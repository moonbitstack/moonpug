///|
fn PugLexer::include_(self : PugLexer) -> Bool raise @spec.Refused {
  if !self.starts("include") {
    return false
  }
  let next = self.unit(ahead=7)
  if !(next is (':' | ' ' | '\n') || next == -1) {
    return false
  }
  self.push(Include(""))
  self.consume(7)
  while self.filter(true) {

  }
  if self.unit() == ' ' {
    let path = self.line_rest(self.pos).trim(chars=" \t").to_owned()
    if !path.is_empty() {
      self.push(Include(path))
      self.consume(self.line_rest(self.pos).length())
      return true
    }
  }
  raise self.fail("missing path for include")
}

///|
fn PugLexer::mixin_(self : PugLexer) -> Bool raise @spec.Refused {
  if !self.starts("mixin ") {
    return false
  }
  let line = self.line
  let column = self.column
  let mut i = self.pos + 6
  while i < self.src.length() && self.src.code_unit_at(i) == ' ' {
    i += 1
  }
  let start = i
  while i < self.src.length() &&
        (
          is_name_part(self.src.code_unit_at(i).to_int()) ||
          self.src.code_unit_at(i) == '-'
        ) {
    i += 1
  }
  if i == start {
    return false
  }
  let name = self.src[start:i].to_owned()
  let mut j = i
  while j < self.src.length() && self.src.code_unit_at(j) == ' ' {
    j += 1
  }
  self.consume(j - self.pos)
  let args = if self.unit() == '(' {
    let close = self.bracket(self.pos)
    let src = {
      text: self.src[self.pos:close + 1].to_owned(),
      line: self.line,
      column: self.column,
    }
    self.consume(close + 1 - self.pos)
    Some(src)
  } else {
    None
  }
  while self.unit() == ' ' {
    self.consume(1)
  }
  self.push(Mixin(name, args), line~, column~)
  true
}

///|
/// `+name`, `+name(args)`; attributes after the arguments are read by the
/// tag rules that follow.
fn PugLexer::call_(self : PugLexer) -> Bool raise @spec.Refused {
  if self.unit() != '+' {
    return false
  }
  let line = self.line
  let column = self.column
  let mut i = self.pos + 1
  while i < self.src.length() &&
        is_space(self.src.code_unit_at(i).to_int()) &&
        self.src.code_unit_at(i) != '\n' {
    i += 1
  }
  let start = i
  while i < self.src.length() &&
        (
          is_name_part(self.src.code_unit_at(i).to_int()) ||
          self.src.code_unit_at(i) == '-'
        ) {
    i += 1
  }
  if i == start {
    return false
  }
  let name = self.src[start:i].to_owned()
  self.consume(i - self.pos)
  let mut args = None
  let mut j = self.pos
  while j < self.src.length() && self.src.code_unit_at(j) == ' ' {
    j += 1
  }
  if j < self.src.length() && self.src.code_unit_at(j) == '(' {
    let close = self.bracket(j)
    let inner = self.src[j + 1:close].to_owned()
    if !looks_like_attributes(inner) {
      self.consume(j - self.pos)
      args = Some({
        text: "(" + inner + ")",
        line: self.line,
        column: self.column,
      })
      self.consume(close + 1 - self.pos)
    }
  }
  self.push(Call(name, args), line~, column~)
  true
}

///|
/// `(href='/')` after a mixin's name is attributes, not arguments.
fn looks_like_attributes(inner : String) -> Bool {
  let text = inner.trim_start(chars=" \t\n")
  let mut i = 0
  while i < text.length() &&
        (
          is_name_part(text.code_unit_at(i).to_int()) ||
          text.code_unit_at(i) == '-'
        ) {
    i += 1
  }
  if i == 0 {
    return false
  }
  while i < text.length() && text.code_unit_at(i) == ' ' {
    i += 1
  }
  i < text.length() &&
  text.code_unit_at(i) == '=' &&
  !(i + 1 < text.length() && text.code_unit_at(i + 1) == '=')
}

///|
fn PugLexer::conditional(self : PugLexer) -> Bool raise @spec.Refused {
  let line = self.line
  let column = self.column
  for word in ["else if", "if", "unless", "else"] {
    if !self.starts(word) {
      continue
    }
    let after = self.pos + word.length()
    if after < self.src.length() &&
      is_name_part(self.src.code_unit_at(after).to_int()) {
      continue
    }
    let rest = self.line_rest(after)
    let cond = rest.trim(chars=" \t").to_owned()
    let lead = rest.length() - rest.trim_start(chars=" \t").length()
    self.consume(word.length() + lead)
    let src = self.src_here(cond)
    self.consume(rest.length() - lead)
    let tok : PugTok = match word {
      "if" => If(src, false)
      "unless" => If(src, true)
      "else if" => ElseIf(src)
      _ => {
        if !cond.is_empty() {
          raise self.fail(
            "else cannot have a condition; perhaps you meant else if",
          )
        }
        Else
      }
    }
    if word != "else" && cond.is_empty() {
      raise self.fail("\{word} needs a condition")
    }
    self.push(tok, line~, column~)
    return true
  }
  false
}

///|
/// `each value, key in items` (also `for`, and `of` for `in`).
fn PugLexer::each_(self : PugLexer) -> Bool raise @spec.Refused {
  let word = if self.starts("each ") {
    "each"
  } else if self.starts("for ") {
    "for"
  } else {
    return false
  }
  let line = self.line
  let column = self.column
  let rest = self.line_rest(self.pos + word.length())
  let lx = Lexer::new(rest, self.template)
  let names = []
  let mut key = None
  let tokens = []
  ignore(lx.tag(tokens, l => l.at_end()))
  let mut at = 0
  fn name_at(i : Int32) -> String? {
    if i < tokens.length() && tokens[i].tok is Name(n) {
      Some(n)
    } else {
      None
    }
  }
  match name_at(at) {
    Some(n) => {
      names.push(n)
      at += 1
    }
    None => raise self.fail("\{word} wants a name, then in and the items")
  }
  if at < tokens.length() && tokens[at].tok is Op(",") {
    match name_at(at + 1) {
      Some(n) => {
        key = Some(n)
        at += 2
      }
      None => raise self.fail("\{word} wants a name after the comma")
    }
  }
  if !(name_at(at) is Some("in" | "of")) {
    raise self.fail("\{word} statements take the form \{word} VALUE in ITEMS")
  }
  let iter_start = tokens[at].column + 2
  let code = rest[iter_start:].trim(chars=" \t").to_owned()
  let lead = rest[iter_start:].length() -
    rest[iter_start:].trim_start(chars=" \t").length()
  self.consume(word.length() + iter_start + lead)
  let src = self.src_here(code)
  self.consume(code.length())
  while self.unit() is (' ' | '\t') {
    self.consume(1)
  }
  self.push(Each(names[0], key, src), line~, column~)
  true
}

///|
fn PugLexer::tag(self : PugLexer) -> Bool {
  let start = self.pos
  if !is_word(self.unit()) {
    return false
  }
  let mut i = start + 1
  let mut last_word = i
  while i < self.src.length() {
    let unit = self.src.code_unit_at(i).to_int()
    if is_word(unit) {
      i += 1
      last_word = i
    } else if unit is ('-' | ':') {
      i += 1
    } else {
      break
    }
  }
  let name = self.src[start:last_word].to_owned()
  let line = self.line
  let column = self.column
  self.consume(last_word - start)
  self.push(Tag(name), line~, column~)
  true
}

///|
fn is_word(unit : Int32) -> Bool {
  (unit >= 'a' && unit <= 'z') ||
  (unit >= 'A' && unit <= 'Z') ||
  (unit >= '0' && unit <= '9') ||
  unit == '_'
}

///|
fn PugLexer::filter(
  self : PugLexer,
  in_include : Bool,
) -> Bool raise @spec.Refused {
  if self.unit() != ':' ||
    !(is_word(self.unit(ahead=1)) || self.unit(ahead=1) == '-') {
    return false
  }
  let line = self.line
  let column = self.column
  let mut i = self.pos + 1
  while i < self.src.length() &&
        (
          is_word(self.src.code_unit_at(i).to_int()) ||
          self.src.code_unit_at(i) == '-'
        ) {
    i += 1
  }
  let name = self.src[self.pos + 1:i].to_owned()
  self.consume(i - self.pos)
  self.push(Filter(name), line~, column~)
  ignore(self.attrs())
  if !in_include {
    self.interpolation = false
    ignore(self.pipeless())
  }
  true
}

///|
/// `=`, `!=` with an expression; a bare `-` line is refused, its code
/// being the host language's.
fn PugLexer::code(self : PugLexer) -> Bool raise @spec.Refused {
  let (width, escape) = if self.starts("!=") {
    (2, false)
  } else if self.unit() == '=' {
    (1, true)
  } else if self.unit() == '-' {
    raise self.fail(
      "- lines run host code; write the statement as {% … %} and the output as {{ … }}",
    )
  } else {
    return false
  }
  let line = self.line
  let column = self.column
  let mut i = self.pos + width
  while i < self.src.length() && self.src.code_unit_at(i) is (' ' | '\t') {
    i += 1
  }
  if self.tokens.is_empty() ||
    self.tokens[self.tokens.length() - 1].tok is (Newline | Indent | Outdent) {
    raise self.fail(
      "a line of its own starting with = is written {{ … }} in this syntax",
    )
  }
  let text = if self.interpolated {
    let rest = self.line_rest(i)
    match rest.find("]") {
      Some(at) => rest[:at].to_owned()
      None => rest
    }
  } else {
    self.line_rest(i)
  }
  self.consume(i - self.pos)
  let src = self.src_here(text)
  self.consume(text.length())
  self.push(Code(src, escape), line~, column~)
  true
}
