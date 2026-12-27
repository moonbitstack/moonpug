///|
/// The shorthand prefixes this stretch reads; the usual two when the lexer
/// has no reading to ask.
fn PugLexer::shortcuts(self : PugLexer) -> Map[String, String] {
  match self.reading {
    Some(r) => r.shortcuts
    None => default_shortcuts
  }
}

///|
/// `.` and `#` unless a setting says otherwise.
let default_shortcuts : Map[String, String] = Map([(".", "class"), ("#", "id")])

///|
/// A prefix that names an attribute, and the name written after it: `.card`
/// writes a class, `#main` an id, and a prefix of your own whatever
/// attribute the settings give it.
fn PugLexer::shortcut(self : PugLexer) -> Bool raise @spec.Refused {
  if self.pos >= self.src.length() {
    return false
  }
  let prefix = self.src.code_unit_at(self.pos).to_int().unsafe_to_char()
  let mark = String::from_array([prefix])
  let attr = match self.shortcuts().get(mark) {
    Some(attr) => attr
    None => return false
  }
  let mut i = self.pos + 1
  if attr == "id" {
    while i < self.src.length() &&
          (
            is_word(self.src.code_unit_at(i).to_int()) ||
            self.src.code_unit_at(i) == '-'
          ) {
      i += 1
    }
    if i == self.pos + 1 {
      raise self.fail("an id needs a name after \{mark}")
    }
  } else {
    let mut letter = false
    while i < self.src.length() {
      let unit = self.src.code_unit_at(i).to_int()
      if (unit >= 'a' && unit <= 'z') ||
        (unit >= 'A' && unit <= 'Z') ||
        unit == '_' {
        letter = true
      } else if !((unit >= '0' && unit <= '9') || unit == '-') {
        break
      }
      i += 1
    }
    if i == self.pos + 1 {
      raise self.fail("a \{attr} needs a name after \{mark}")
    }
    if !letter {
      raise self.fail(
        "\{attr} names must contain at least one letter or underscore",
      )
    }
  }
  let line = self.line
  let column = self.column
  let name = self.src[self.pos + 1:i].to_owned()
  self.consume(i - self.pos)
  self.push(Shortcut(attr, name), line~, column~)
  true
}

///|
fn PugLexer::dot(self : PugLexer) -> Bool raise @spec.Refused {
  if self.unit() != '.' {
    return false
  }
  let mut i = self.pos + 1
  while i < self.src.length() && self.src.code_unit_at(i) is (' ' | '\t') {
    i += 1
  }
  if i < self.src.length() && self.src.code_unit_at(i) != '\n' {
    return false
  }
  let line = self.line
  let column = self.column
  self.consume(i - self.pos)
  self.push(Dot, line~, column~)
  ignore(self.pipeless())
  true
}

///|
/// An attribute section: `( … )`, or right after an element `[ … ]` or
/// `{ … }`, whichever reads best when the section wraps.
fn PugLexer::attrs(self : PugLexer) -> Bool raise @spec.Refused {
  let after_element = match self.tokens.last() {
    Some(
      {
        tok: Tag(_)
        | InterpTag(_)
        | Shortcut(_, _)
        | Attrs(_)
        | Call(_, _),
        ..
      },
    ) => true
    _ => false
  }
  if !(self.unit() == '(' || (after_element && self.unit() is ('[' | '{'))) {
    return false
  }
  let line = self.line
  let column = self.column
  let close = self.bracket(self.pos)
  self.consume(1)
  let out = []
  while self.pos < close {
    match self.attribute(close) {
      Some(attr) => out.push(attr)
      None => break
    }
  }
  self.consume(close + 1 - self.pos)
  self.push(Attrs(out), line~, column~)
  true
}

///|
/// One attribute inside `( … )`, `[ … ]` or `{ … }`, which ends at `close`.
fn PugLexer::attribute(self : PugLexer, close : Int32) -> PugAttr? {
  while self.pos < close && is_space(self.unit()) {
    self.consume(1)
  }
  if self.pos >= close {
    return None
  }
  let key = StringBuilder()
  let quote = self.unit()
  if quote is ('\'' | '"') {
    self.consume(1)
    while self.pos < close && self.unit() != quote {
      key.write_char(self.unit().unsafe_to_char())
      self.consume(1)
    }
    self.consume(1)
  } else {
    while self.pos < close &&
          !(is_space(self.unit()) || self.unit() is ('!' | '=' | ',')) {
      key.write_char(self.unit().unsafe_to_char())
      self.consume(1)
    }
  }
  let name = key.to_string()
  let mut i = self.pos
  while i < close && is_space(self.src.code_unit_at(i).to_int()) {
    i += 1
  }
  let mut escape = true
  let mut value = None
  let has_value = if i < close &&
    self.src.code_unit_at(i) == '!' &&
    i + 1 < close &&
    self.src.code_unit_at(i + 1) == '=' {
    escape = false
    i += 2
    true
  } else if i < close && self.src.code_unit_at(i) == '=' {
    i += 1
    true
  } else {
    false
  }
  if has_value {
    while i < close && is_space(self.src.code_unit_at(i).to_int()) {
      i += 1
    }
    self.consume(i - self.pos)
    let line = self.line
    let column = self.column
    let end = attribute_value_end(self.src, self.pos, close, self.template)
    value = Some({ text: self.src[self.pos:end].to_owned(), line, column, })
    self.consume(end - self.pos)
  }
  while self.pos < close && is_space(self.unit()) {
    self.consume(1)
  }
  if self.pos < close && self.unit() == ',' {
    self.consume(1)
  }
  Some({ name, value, escape, })
}

///|
/// Where an attribute's value ends: at a comma, or at whitespace once what
/// came before is a whole expression and what follows does not continue it.
fn attribute_value_end(
  src : String,
  start : Int32,
  close : Int32,
  template : String,
) -> Int32 {
  let stack = []
  let mut quote = -1
  let mut i = start
  while i < close {
    let unit = src.code_unit_at(i).to_int()
    if quote >= 0 {
      if unit == '\\' {
        i += 2
        continue
      }
      if unit == quote {
        quote = -1
      }
      i += 1
      continue
    }
    if stack.is_empty() {
      if is_space(unit) {
        let mut x = i
        while x < close && is_space(src.code_unit_at(x).to_int()) {
          x += 1
        }
        if x >= close {
          return i
        }
        let next = src.code_unit_at(x).to_int()
        let continues = is_punctuator(next) &&
          !(next is ('\'' | '"' | ':')) &&
          !starts_at(src, "...", x)
        if !continues && whole_expression(src[start:i].to_owned(), template) {
          return i
        }
      }
      if unit == ',' && whole_expression(src[start:i].to_owned(), template) {
        return i
      }
    }
    match unit {
      '\'' | '"' | '`' => quote = unit
      '(' | '[' | '{' => stack.push(unit)
      ')' | ']' | '}' => ignore(stack.pop())
      _ => ()
    }
    i += 1
  }
  close
}

///|
fn is_punctuator(unit : Int32) -> Bool {
  unit
  is ('.'
  | ','
  | ';'
  | ':'
  | '?'
  | '('
  | ')'
  | '['
  | ']'
  | '{'
  | '}'
  | '+'
  | '-'
  | '*'
  | '/'
  | '%'
  | '&'
  | '|'
  | '^'
  | '!'
  | '~'
  | '<'
  | '>'
  | '=')
}

///|
fn whole_expression(text : String, template : String) -> Bool {
  let parsed = try {
    let tokens = lex_expression(text, template)
    let parser : Parser = {
      template,
      tokens,
      at: 0,
      body: no_body,
      tags: _ => None,
    }
    ignore(parser.parse_expression())
    parser.current().tok is Eof
  } catch {
    _ => false
  }
  parsed
}

///|
fn no_body(
  parser : Parser,
  _ends : Array[String],
) -> Array[Node] raise @spec.Refused {
  raise parser.fail("a statement body does not belong here")
}

///|
fn PugLexer::attribute_block(self : PugLexer) -> Bool raise @spec.Refused {
  if !self.starts("&attributes") {
    return false
  }
  let line = self.line
  let column = self.column
  self.consume(11)
  if self.unit() != '(' {
    raise self.fail("&attributes takes its value in parentheses")
  }
  let close = self.bracket(self.pos)
  self.consume(1)
  let src = self.src_here(self.src[self.pos:close].to_owned())
  self.consume(close + 1 - self.pos)
  self.push(AttrBlock(src), line~, column~)
  true
}

///|
fn PugLexer::comment(self : PugLexer) -> Bool raise @spec.Refused {
  if !self.starts("//") {
    return false
  }
  let line = self.line
  let column = self.column
  let buffer = !self.starts("//-")
  let text = self.line_rest(self.pos + (if buffer { 2 } else { 3 }))
  self.consume(self.line_rest(self.pos).length())
  self.push(Comment(text, buffer), line~, column~)
  self.interpolation = buffer
  ignore(self.pipeless())
  true
}

///|
fn PugLexer::slash(self : PugLexer) -> Bool {
  if self.unit() == '/' {
    self.push(Slash)
    self.consume(1)
    true
  } else {
    false
  }
}

///|
fn PugLexer::colon(self : PugLexer) -> Bool {
  if self.unit() == ':' && self.unit(ahead=1) == ' ' {
    self.push(Colon)
    let mut i = self.pos + 1
    while i < self.src.length() && self.src.code_unit_at(i) == ' ' {
      i += 1
    }
    self.consume(i - self.pos)
    true
  } else {
    false
  }
}
