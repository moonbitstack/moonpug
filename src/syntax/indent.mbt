///|
/// A token of the indentation syntax. Expressions stay as source text with
/// their position and are read with the expression parser once the
/// structure is known.
priv enum PugTok {
  Indent
  Outdent
  Newline
  Eos
  Tag(String)
  InterpTag(Src)
  /// A shorthand attribute: its name, then the value written after the
  /// prefix.
  Shortcut(String, String)
  Attrs(Array[PugAttr])
  AttrBlock(Src)
  Dot
  Colon
  Slash
  Text(String)
  TextHtml(String)
  Interp(Src, Bool)
  StartTagInterp
  EndTagInterp
  Code(Src, Bool)
  Comment(String, Bool)
  StartPipeless
  EndPipeless
  Doctype(String)
  Case(Src)
  When(Src)
  Default
  Extends(String)
  Include(String)
  Filter(String)
  Block(String, Placement)
  MixinBlock
  Mixin(String, Src?)
  Call(String, Src?)
  If(Src, Bool)
  ElseIf(Src)
  Else
  Each(String, String?, Src)
  Stmt(Src)
  Lang(String, Bool?, Bool?, Src)
  Yield
}

///|
/// Source text of an expression and where it starts.
priv struct Src {
  text : String
  line : Int32
  column : Int32
}

///|
priv struct PugAttr {
  name : String
  value : Src?
  escape : Bool
}

///|
priv struct PugToken {
  tok : PugTok
  line : Int32
  column : Int32
  end_line : Int32
  end_col : Int32
}

///|
priv struct PugLexer {
  src : String
  template : String
  mut pos : Int32
  mut line : Int32
  mut column : Int32
  tokens : Array[PugToken]
  indents : Array[Int32]
  mut tabs : Bool?
  interpolated : Bool
  mut interpolation : Bool
  mut ended : Bool
  reading : Reading?
}

///|
fn PugLexer::new(
  src : String,
  template : String,
  line~ : Int32 = 1,
  column~ : Int32 = 1,
  interpolated~ : Bool = false,
  reading? : Reading,
) -> PugLexer {
  {
    src,
    template,
    pos: 0,
    line,
    column,
    tokens: [],
    indents: [0],
    tabs: None,
    interpolated,
    interpolation: true,
    ended: false,
    reading,
  }
}

///|
fn PugLexer::fail(self : PugLexer, reason : String) -> @spec.Refused {
  Syntax(template=self.template, line=self.line, column=self.column, reason~)
}

///|
fn PugLexer::rest(self : PugLexer) -> StringView {
  self.src[self.pos:]
}

///|
fn PugLexer::unit(self : PugLexer, ahead~ : Int32 = 0) -> Int32 {
  let i = self.pos + ahead
  if i < self.src.length() {
    self.src.code_unit_at(i).to_int()
  } else {
    -1
  }
}

///|
fn PugLexer::starts(self : PugLexer, word : String) -> Bool {
  starts_at(self.src, word, self.pos)
}

///|
/// The tag delimiters this stretch reads; the usual ones when the lexer
/// has no reading to ask.
fn PugLexer::delimiters(self : PugLexer) -> Delimiters {
  match self.reading {
    Some(r) => r.options.delimiters
    None => delimiters
  }
}

///|
/// Move on `n` code units, counting lines and columns.
fn PugLexer::consume(self : PugLexer, n : Int32) -> Unit {
  for i in self.pos..<(self.pos + n) {
    if self.src.code_unit_at(i) == '\n' {
      self.line += 1
      self.column = 1
    } else {
      self.column += 1
    }
  }
  self.pos += n
}

///|
fn PugLexer::push(
  self : PugLexer,
  tok : PugTok,
  line? : Int32,
  column? : Int32,
) -> Unit {
  self.tokens.push({
    tok,
    line: line.unwrap_or(self.line),
    column: column.unwrap_or(self.column),
    end_line: self.line,
    end_col: self.column,
  })
}

///|
fn PugLexer::src_here(self : PugLexer, text : String) -> Src {
  { text, line: self.line, column: self.column, }
}

///|
/// The tokens of a template in the indentation syntax.
fn lex_pug(
  source : String,
  template : String,
  reading : Reading,
  line~ : Int32 = 1,
) -> Array[PugToken] raise @spec.Refused {
  let src = source
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  let src = if src.has_prefix("\u{FEFF}") { src[1:].to_owned() } else { src }
  let lexer = PugLexer::new(src, template, line~, reading~)
  lexer.run()
  lexer.tokens
}

///|
fn PugLexer::run(self : PugLexer) -> Unit raise @spec.Refused {
  while !self.ended {
    self.advance()
  }
}

///|
fn PugLexer::advance(self : PugLexer) -> Unit raise @spec.Refused {
  if self.blank() ||
    self.eos() ||
    self.end_interpolation() ||
    self.statement() ||
    self.doctype() ||
    self.interpolation() ||
    self.case_() ||
    self.when_() ||
    self.default_() ||
    self.extends_() ||
    self.yield_() ||
    self.append_or_prepend() ||
    self.block_() ||
    self.mixin_block() ||
    self.include_() ||
    self.mixin_() ||
    self.call_() ||
    self.conditional() ||
    self.each_() ||
    self.tag() ||
    self.filter(false) ||
    self.code() ||
    self.dot() ||
    self.shortcut() ||
    self.attrs() ||
    self.attribute_block() ||
    self.indent() ||
    self.text() ||
    self.text_html() ||
    self.comment() ||
    self.slash() ||
    self.colon() {
    return
  }
  let near = self.rest()
  raise self.fail(
    "unexpected text \{near[:if near.length() > 5 { 5 } else { near.length() }]}",
  )
}

///|
fn PugLexer::blank(self : PugLexer) -> Bool {
  if self.unit() != '\n' {
    return false
  }
  let mut i = self.pos + 1
  while i < self.src.length() && self.src.code_unit_at(i) is (' ' | '\t') {
    i += 1
  }
  if i < self.src.length() && self.src.code_unit_at(i) == '\n' {
    self.consume(i - self.pos)
    true
  } else {
    false
  }
}

///|
fn PugLexer::eos(self : PugLexer) -> Bool raise @spec.Refused {
  if self.pos < self.src.length() {
    return false
  }
  if self.interpolated {
    raise self.fail(
      "the end of the line came with no ] closing the interpolation",
    )
  }
  for level in self.indents {
    if level > 0 {
      self.push(Outdent)
    }
  }
  self.push(Eos)
  self.ended = true
  true
}

///|
fn PugLexer::end_interpolation(self : PugLexer) -> Bool {
  if self.interpolated && self.unit() == ']' {
    self.consume(1)
    self.ended = true
    true
  } else {
    false
  }
}

///|
/// A keyword followed by the end of the line, a `:`, or nothing; on a match
/// returns the captured rest and leaves the cursor after trailing blanks.
fn PugLexer::end_of_line(self : PugLexer, word : String) -> String? {
  if !self.starts(word) {
    return None
  }
  let after = self.pos + word.length()
  if after < self.src.length() &&
    is_name_part(self.src.code_unit_at(after).to_int()) {
    return None
  }
  let mut i = after
  if i < self.src.length() && self.src.code_unit_at(i) == ':' {
    self.consume(word.length())
    return Some("")
  }
  while i < self.src.length() && self.src.code_unit_at(i) is (' ' | '\t') {
    i += 1
  }
  if i >= self.src.length() || self.src.code_unit_at(i) == '\n' {
    self.consume(i - self.pos)
    Some("")
  } else {
    None
  }
}

///|
/// The rest of the line after the cursor.
fn PugLexer::line_rest(self : PugLexer, from : Int32) -> String {
  let mut i = from
  while i < self.src.length() && self.src.code_unit_at(i) != '\n' {
    i += 1
  }
  self.src[from:i].to_owned()
}
