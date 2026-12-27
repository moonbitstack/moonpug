///|
/// `{% … %}` on a line of its own: a statement of the brace syntax. The
/// bodies of `trans`, `pluralize` and `raw` are text, read as it stands.
fn PugLexer::statement(self : PugLexer) -> Bool raise @spec.Refused {
  let delimiters = self.delimiters()
  if !self.starts(delimiters.block_start) {
    return false
  }
  let width = delimiters.block_start.length()
  let contents = self.pos +
    width +
    (if self.unit(ahead=width) is ('-' | '+') { 1 } else { 0 })
  match
    lang_block(
      self.src,
      contents,
      self.template,
      self.line - line_of(self.src, self.pos) + 1,
      delimiters,
    ) {
    Some(block) => {
      let line = self.line
      let column = self.column
      let lang = match self.reading {
        Some(r) => r.admit(block)
        None => None
      }
      match lang {
        Some(l) => {
          let start = self.pos
          self.consume(block.body_at - start)
          self.push(
            Lang(l.name, block.force, block.safe, self.src_here(block.body)),
            line~,
            column~,
          )
        }
        None =>
          self.push(
            Text(self.src[self.pos:block.after].to_owned()),
            line~,
            column~,
          )
      }
      self.consume(block.after - self.pos)
      let rest = self.line_rest(self.pos)
      if rest.iter().all(ch => ch == ' ' || ch == '\t') {
        self.consume(rest.length())
      }
      return true
    }
    None => ()
  }
  let text = self.line_rest(self.pos)
  let src = self.src_here(text)
  self.push(Stmt(src))
  self.consume(text.length())
  let word = text[2:].trim_start(chars=" \t-+")
  if word.has_prefix("trans") ||
    word.has_prefix("pluralize") ||
    word.has_prefix("raw") {
    self.interpolation = false
    ignore(self.pipeless())
  }
  true
}

///|
fn PugLexer::doctype(self : PugLexer) -> Bool {
  if !self.starts("doctype") ||
    (self.unit(ahead=7) != -1 && !(self.unit(ahead=7) is (' ' | '\n'))) {
    return false
  }
  let line = self.line
  let column = self.column
  let text = self.line_rest(self.pos + 7).trim(chars=" ").to_owned()
  self.consume(self.line_rest(self.pos).length())
  self.push(Doctype(text), line~, column~)
  true
}

///|
/// `#{expr}` where a tag name belongs.
fn PugLexer::interpolation(self : PugLexer) -> Bool raise @spec.Refused {
  if !self.starts("#{") {
    return false
  }
  let line = self.line
  let column = self.column
  let close = self.bracket(self.pos + 1)
  self.consume(2)
  let src = self.src_here(self.src[self.pos:close].to_owned())
  self.consume(close + 1 - self.pos)
  self.push(InterpTag(src), line~, column~)
  true
}

///|
/// Where the bracket at `open` closes, skipping strings and nested
/// brackets.
fn PugLexer::bracket(
  self : PugLexer,
  open : Int32,
) -> Int32 raise @spec.Refused {
  match matching_bracket(self.src, open) {
    Some(close) => close
    None => raise self.fail("no closing bracket for \{self.src[open:open + 1]}")
  }
}

///|
fn matching_bracket(src : String, open : Int32) -> Int32? {
  let stack : Array[Int32] = []
  let mut quote = -1
  let mut i = open
  while i < src.length() {
    let unit = src.code_unit_at(i).to_int()
    if quote >= 0 {
      if unit == '\\' {
        i += 2
        continue
      }
      if unit == quote {
        quote = -1
      }
    } else {
      match unit {
        '\'' | '"' | '`' => quote = unit
        '(' => stack.push(')')
        '[' => stack.push(']')
        '{' => stack.push('}')
        ')' | ']' | '}' =>
          match stack.pop() {
            Some(want) if want == unit => if stack.is_empty() { return Some(i) }
            _ => return None
          }
        _ => ()
      }
    }
    i += 1
  }
  None
}

///|
fn PugLexer::keyword_rest(self : PugLexer, word : String) -> String? {
  if !self.starts(word) {
    return None
  }
  let mut i = self.pos + word.length()
  if i >= self.src.length() || self.src.code_unit_at(i) != ' ' {
    return None
  }
  while i < self.src.length() && self.src.code_unit_at(i) == ' ' {
    i += 1
  }
  let rest = self.line_rest(i)
  if rest.is_empty() {
    None
  } else {
    Some(rest)
  }
}

///|
fn PugLexer::case_(self : PugLexer) -> Bool {
  match self.keyword_rest("case") {
    Some(text) => {
      let line = self.line
      let column = self.column
      let at = self.line_rest(self.pos).length() - text.length()
      self.consume(at)
      let src = self.src_here(text.trim_end(chars=" \t").to_owned())
      self.consume(text.length())
      self.push(Case(src), line~, column~)
      true
    }
    None => false
  }
}

///|
fn PugLexer::when_(self : PugLexer) -> Bool {
  if !self.starts("when ") {
    return false
  }
  let line = self.line
  let column = self.column
  let mut i = self.pos + 5
  while i < self.src.length() && self.src.code_unit_at(i) == ' ' {
    i += 1
  }
  let start = i
  let stack = []
  let mut quote = -1
  while i < self.src.length() {
    let unit = self.src.code_unit_at(i).to_int()
    if unit == '\n' {
      break
    }
    if quote >= 0 {
      if unit == '\\' {
        i += 2
        continue
      }
      if unit == quote {
        quote = -1
      }
    } else if unit is ('\'' | '"') {
      quote = unit
    } else if unit is ('(' | '[' | '{') {
      stack.push(unit)
    } else if unit is (')' | ']' | '}') {
      ignore(stack.pop())
    } else if unit == ':' && stack.is_empty() {
      break
    }
    i += 1
  }
  self.consume(start - self.pos)
  let src = self.src_here(self.src[start:i].trim_end(chars=" \t").to_owned())
  self.consume(i - self.pos)
  self.push(When(src), line~, column~)
  true
}

///|
fn PugLexer::default_(self : PugLexer) -> Bool {
  let line = self.line
  let column = self.column
  match self.end_of_line("default") {
    Some(_) => {
      self.push(Default, line~, column~)
      true
    }
    None => false
  }
}

///|
fn PugLexer::extends_(self : PugLexer) -> Bool raise @spec.Refused {
  for word in ["extends", "extend"] {
    if self.starts(word) &&
      (
        self.unit(ahead=word.length()) is (' ' | '\n') ||
        self.unit(ahead=word.length()) == -1
      ) {
      let line = self.line
      let column = self.column
      let path = self
        .line_rest(self.pos + word.length())
        .trim(chars=" \t")
        .to_owned()
      if path.is_empty() {
        raise self.fail("missing path for extends")
      }
      self.consume(self.line_rest(self.pos).length())
      self.push(Extends(path), line~, column~)
      return true
    }
  }
  false
}

///|
/// `yield` on a line of its own.
fn PugLexer::yield_(self : PugLexer) -> Bool {
  if !self.starts("yield") {
    return false
  }
  let rest = self.line_rest(self.pos + 5)
  if !rest.iter().all(ch => ch == ' ' || ch == '\t') {
    return false
  }
  self.push(Yield)
  self.consume(5 + rest.length())
  true
}

///|
/// `block append name`, `append name` and the `prepend` pair.
fn PugLexer::append_or_prepend(self : PugLexer) -> Bool {
  for mode in [("append", Append), ("prepend", Prepend)] {
    let (word, placement) = mode
    for prefix in ["block " + word + " ", word + " "] {
      if self.starts(prefix) {
        match self.block_name(self.pos + prefix.length()) {
          Some(name) => {
            self.push(Block(name, placement))
            self.consume(self.line_rest(self.pos).length())
            return true
          }
          None => ()
        }
      }
    }
  }
  false
}

///|
fn PugLexer::block_(self : PugLexer) -> Bool {
  if !self.starts("block ") {
    return false
  }
  match self.block_name(self.pos + 6) {
    Some(name) => {
      self.push(Block(name, Replace))
      self.consume(self.line_rest(self.pos).length())
      true
    }
    None => false
  }
}

///|
/// A block's name: the rest of the line, a trailing `//` comment dropped.
fn PugLexer::block_name(self : PugLexer, from : Int32) -> String? {
  let rest = self.line_rest(from)
  let name = match rest.find("//") {
    Some(at) => rest[:at].to_owned()
    None => rest
  }
  let name = name.trim(chars=" \t").to_owned()
  if name.is_empty() {
    None
  } else {
    Some(name)
  }
}

///|
fn PugLexer::mixin_block(self : PugLexer) -> Bool {
  let line = self.line
  let column = self.column
  match self.end_of_line("block") {
    Some(_) => {
      self.push(MixinBlock, line~, column~)
      true
    }
    None => false
  }
}
