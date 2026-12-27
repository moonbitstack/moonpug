///|
/// One token. Template text and the delimiters of the brace syntax sit in
/// the same stream as the tokens inside tags, as in Jinja's lexer.
#derive(Eq)
pub(all) enum Tok {
  Data(String)
  VarBegin
  VarEnd
  BlockBegin
  BlockEnd
  Name(String)
  Str(String)
  Int(Int64)
  Float(Double)
  Op(String)
  /// A language block's language, its force and its safety if given, and
  /// its body.
  Lang(String, Bool?, Bool?, String)
  Eof
}

///|
pub extend Tok with Eq::{equal, not_equal}

///|
pub(all) struct Token {
  tok : Tok
  line : Int32
  column : Int32
  end_line : Int32
  end_col : Int32
}

///|
/// Source span covered by this token.
pub fn Token::span(self : Token) -> Span {
  Span::new(self.line, self.column, self.end_line, self.end_col)
}

///|
/// How the brace syntax reads whitespace, line-oriented tags and the
/// strings that make a tag.
pub(all) struct Options {
  trim_blocks : Bool
  lstrip_blocks : Bool
  keep_trailing_newline : Bool
  line_statement : String?
  line_comment : String?
  delimiters : Delimiters
}

///|
/// The operators a tag may hold, longest first so `//` wins over `/`.
let operators : Array[String] = [
  "**", "//", "==", "!=", ">=", "<=", "+", "-", "/", "*", "%", "~", "[", "]", "(",
  ")", "{", "}", ">", "<", "=", ".", ":", "|", ",", ";",
]

///|
/// A cursor over source text that knows its line and column.
pub(all) struct Lexer {
  src : String
  template : String
  mut pos : Int32
  mut line : Int32
  mut line_start : Int32
}

///|
pub fn Lexer::new(
  src : String,
  template : String,
  pos~ : Int32 = 0,
  line~ : Int32 = 1,
  line_start~ : Int32 = 0,
) -> Lexer {
  { src, template, pos, line, line_start, }
}

///|
pub fn Lexer::column(self : Lexer) -> Int32 {
  self.pos - self.line_start + 1
}

///|
pub fn Lexer::fail(self : Lexer, reason : String) -> @spec.Refused {
  Syntax(template=self.template, line=self.line, column=self.column(), reason~)
}

///|
fn Lexer::at_end(self : Lexer) -> Bool {
  self.pos >= self.src.length()
}

///|
fn Lexer::peek(self : Lexer, ahead~ : Int32 = 0) -> Int32 {
  let i = self.pos + ahead
  if i < self.src.length() {
    self.src.code_unit_at(i).to_int()
  } else {
    -1
  }
}

///|
fn Lexer::starts(self : Lexer, word : String) -> Bool {
  starts_at(self.src, word, self.pos)
}

///|
/// Whether `word` occurs in `src` at `at`.
fn starts_at(src : String, word : String, at : Int32) -> Bool {
  at >= 0 &&
  at + word.length() <= src.length() &&
  src[at:at + word.length()] == word
}

///|
/// Move to `to`, counting the newlines passed.
fn Lexer::advance(self : Lexer, to : Int32) -> Unit {
  for i in self.pos..<to {
    if self.src.code_unit_at(i) == '\n' {
      self.line += 1
      self.line_start = i + 1
    }
  }
  self.pos = to
}

///|
fn is_space(unit : Int32) -> Bool {
  unit == ' ' ||
  unit == '\t' ||
  unit == '\n' ||
  unit == '\r' ||
  unit == 0x0B ||
  unit == 0x0C
}

///|
fn is_digit(unit : Int32) -> Bool {
  unit >= '0' && unit <= '9'
}

///|
fn is_name_start(unit : Int32) -> Bool {
  (unit >= 'a' && unit <= 'z') ||
  (unit >= 'A' && unit <= 'Z') ||
  unit == '_' ||
  (unit >= 0x80 && !is_space(unit))
}

///|
fn is_name_part(unit : Int32) -> Bool {
  is_name_start(unit) || is_digit(unit)
}

///|
fn Lexer::skip_space(self : Lexer) -> Unit {
  let mut i = self.pos
  while i < self.src.length() && is_space(self.src.code_unit_at(i).to_int()) {
    i += 1
  }
  self.advance(i)
}

///|
/// The next token inside a tag. Whitespace between tokens is skipped; `Eof`
/// at the end of the text.
pub fn Lexer::token(self : Lexer) -> Token raise @spec.Refused {
  self.skip_space()
  let line = self.line
  let column = self.column()
  let tok = self.read_token()
  { tok, line, column, end_line: self.line, end_col: self.column(), }
}

///|
fn Lexer::read_token(self : Lexer) -> Tok raise @spec.Refused {
  if self.at_end() {
    return Eof
  }
  let unit = self.peek()
  if is_digit(unit) {
    return self.read_number()
  }
  if is_name_start(unit) {
    let start = self.pos
    let mut i = start
    while i < self.src.length() &&
          is_name_part(self.src.code_unit_at(i).to_int()) {
      i += 1
    }
    self.advance(i)
    return Name(self.src[start:i].to_owned())
  }
  if unit == '\'' || unit == '"' {
    return Str(self.read_string())
  }
  for op in operators {
    if self.starts(op) {
      self.advance(self.pos + op.length())
      return Op(op)
    }
  }
  raise self.fail("unexpected character \{self.src[self.pos:self.pos + 1]}")
}

///|
/// The tokens of one tag, up to the closer `ends` names: brackets must be
/// balanced before a closer counts, so `{{ {'a': 1} }}` reads as one
/// expression.
fn Lexer::tag(
  self : Lexer,
  out : Array[Token],
  ends : (Lexer) -> Bool,
) -> (Int32, Int32) raise @spec.Refused {
  let open : Array[String] = []
  for ;; {
    let (line, column) = (self.line, self.column())
    if open.is_empty() && ends(self) {
      return (line, column)
    }
    self.skip_space()
    let (line, column) = (self.line, self.column())
    if open.is_empty() && ends(self) {
      return (line, column)
    }
    let token = self.token()
    match token.tok {
      Eof => raise self.fail("the tag is never closed")
      Op("(") => open.push(")")
      Op("[") => open.push("]")
      Op("{") => open.push("}")
      Op(")" | "]" | "}" as close) =>
        match open.pop() {
          Some(want) if want == close => ()
          Some(want) =>
            raise Syntax(
              template=self.template,
              line=token.line,
              column=token.column,
              reason="unexpected \{close}, expected \{want}",
            )
          None =>
            raise Syntax(
              template=self.template,
              line=token.line,
              column=token.column,
              reason="unexpected \{close}",
            )
        }
      _ => ()
    }
    out.push(token)
  }
}

///|
/// The tokens of a bare expression, as the indentation syntax and
/// interpolation read them: everything to the end of the text.
pub fn lex_expression(
  src : String,
  template : String,
  line~ : Int32 = 1,
  column~ : Int32 = 1,
) -> Array[Token] raise @spec.Refused {
  let lexer = Lexer::new(src, template, line~, line_start=1 - column)
  let out = []
  ignore(lexer.tag(out, l => l.at_end()))
  out.push({
    tok: Eof,
    line: lexer.line,
    column: lexer.column(),
    end_line: lexer.line,
    end_col: lexer.column(),
  })
  out
}
