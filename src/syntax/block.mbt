///|
fn PugParser::filter_args(self : PugParser) -> Array[Arg] raise @spec.Refused {
  match self.peek().tok {
    Attrs(list) => {
      self.skip()
      let args = []
      for attr in list {
        let value = match attr.value {
          Some(src) => self.expression(src)
          None => Lit(Bool(true))
        }
        args.push(Named(attr.name, value))
      }
      args
    }
    _ => []
  }
}

///|
/// `:name(options)` with inline text, a nested filter, or a text block.
fn PugParser::filter(self : PugParser) -> Node raise @spec.Refused {
  let name = match self.advance().tok {
    Filter(n) => n
    _ => raise self.fail("expected a filter")
  }
  let args = self.filter_args()
  let body : Array[Node] = match self.peek().tok {
    Text(t) => {
      self.skip()
      [Text(t)]
    }
    Filter(_) => [self.filter()]
    _ => [Text(self.raw_text())]
  }
  FilterBlock(Filter(None, name, args), body)
}

///|
/// A `{% … %}` line: the statement reads its body from the indented lines
/// under it, closed by its end tag at the same level or by the indentation
/// coming back.
fn PugParser::statement(
  self : PugParser,
  src : Src,
) -> Array[Node] raise @spec.Refused {
  self.skip()
  let head = src.text.trim(chars=" \t")
  let width = self.reading.options.delimiters.block_start.length()
  let word = head[width:].trim_start(chars=" -+")
  if word.has_prefix("trans") {
    return self.trans(src)
  }
  if word.has_prefix("raw") {
    let text = self.raw_text()
    self.closing("endraw")
    return [Line(src.line), Text(text)]
  }
  let tokens = lex_line(src, self.template, self.reading.options.delimiters)
  let parser : Parser = {
    template: self.template,
    tokens,
    at: 1,
    body: (p, ends) => self.statement_body(p, ends),
    tags: self.reading.tags,
  }
  let nodes = parser.parse_statement()
  parser.expect(BlockEnd)
  nodes
}

///|
fn lex_line(
  src : Src,
  template : String,
  delimiters : Delimiters,
) -> Array[Token] raise @spec.Refused {
  let lexer = Lexer::new(
    src.text,
    template,
    line=src.line,
    line_start=1 - src.column,
  )
  let out : Array[Token] = []
  lexer.skip_space()
  if !lexer.starts(delimiters.block_start) {
    raise lexer.fail("expected \{delimiters.block_start}")
  }
  let b_line = lexer.line
  let b_col = lexer.column()
  lexer.advance(lexer.pos + delimiters.block_start.length())
  if lexer.starts("-") || lexer.starts("+") {
    lexer.advance(lexer.pos + 1)
  }
  out.push(Token::{
    tok: BlockBegin,
    line: b_line,
    column: b_col,
    end_line: lexer.line,
    end_col: lexer.column(),
  })
  let (line, column) = lexer.tag(out, l => l.close_block(delimiters, false))
  out.push(Token::{
    tok: BlockEnd,
    line,
    column,
    end_line: lexer.line,
    end_col: lexer.column(),
  })
  lexer.skip_space()
  if !lexer.at_end() {
    raise lexer.fail("a statement line holds one tag")
  }
  out.push(Token::{
    tok: Eof,
    line: lexer.line,
    column: lexer.column(),
    end_line: lexer.line,
    end_col: lexer.column(),
  })
  out
}

///|
/// The body of a statement line: its indented block; then either the next
/// line at the same level is one of `ends` and its tokens take over, or the
/// statement closes where the indentation ended.
fn PugParser::statement_body(
  self : PugParser,
  p : Parser,
  ends : Array[String],
) -> Array[Node] raise @spec.Refused {
  let nodes = if self.peek().tok is Indent { self.block() } else { [] }
  while self.peek().tok is Newline {
    self.skip()
  }
  match self.peek().tok {
    Stmt(next) => {
      let tokens = lex_line(
        next,
        self.template,
        self.reading.options.delimiters,
      )
      if tokens.length() > 1 &&
        tokens[1].tok is Name(word) &&
        ends.contains(word) {
        self.skip()
        p.tokens = tokens
        p.at = 1
        return nodes
      }
    }
    _ => ()
  }
  let closing = ends
    .iter()
    .find_first(w => w.has_prefix("end"))
    .unwrap_or(ends[0])
  let line = self.peek().line
  p.tokens = [
    Token::{ tok: BlockBegin, line, column: 1, end_line: line, end_col: 1, },
    { tok: Name(closing), line, column: 1, end_line: line, end_col: 1, },
    { tok: BlockEnd, line, column: 1, end_line: line, end_col: 1, },
    { tok: Eof, line, column: 1, end_line: line, end_col: 1, },
  ]
  p.at = 1
  nodes
}

///|
/// An optional `{% word %}` closing line.
fn PugParser::closing(
  self : PugParser,
  word : String,
) -> Unit raise @spec.Refused {
  while self.peek().tok is Newline {
    self.skip()
  }
  if self.peek().tok is Stmt(next) {
    let tokens = lex_line(next, self.template, self.reading.options.delimiters)
    if tokens.length() > 1 && tokens[1].tok is Name(w) && w == word {
      self.skip()
    }
  }
}

///|
/// `{% trans %}` with its text in the indented lines, `{% pluralize %}` and
/// `{% endtrans %}` at the same level; read the way the brace syntax reads
/// it.
fn PugParser::trans(
  self : PugParser,
  head : Src,
) -> Array[Node] raise @spec.Refused {
  let source = StringBuilder()
  source.write_string(head.text.trim(chars=" \t").to_owned())
  source.write_string(self.raw_text())
  while self.peek().tok is Newline {
    self.skip()
  }
  if self.peek().tok is Stmt(next) && next.text.contains("pluralize") {
    self.skip()
    source.write_string(next.text.trim(chars=" \t").to_owned())
    source.write_string(self.raw_text())
  }
  self.closing("endtrans")
  source.write_string("{% endtrans %}")
  let options = {
    trim_blocks: false,
    lstrip_blocks: false,
    keep_trailing_newline: true,
    line_statement: None,
    line_comment: None,
    delimiters: self.reading.options.delimiters,
  }
  let tokens = lex_template(source.to_string(), options, self.template)
  for i, token in tokens {
    tokens[i] = {
      ..token,
      line: token.line + head.line - 1,
      end_line: token.end_line + head.line - 1,
    }
  }
  let parser : Parser = {
    template: self.template,
    tokens,
    at: 1,
    body: no_body,
    tags: self.reading.tags,
  }
  let nodes = parser.parse_statement()
  parser.expect(BlockEnd)
  nodes
}

///|
/// A path the indentation syntax names, relative to the template naming it
/// unless it starts with `/`; `.pug` is added when there is no extension.
pub fn resolve(
  template : String,
  path : String,
  line~ : Int32 = 0,
) -> String raise @spec.Refused {
  let path = path.trim(chars=" \t").to_owned()
  let joined = if path.has_prefix("/") {
    path[1:].to_owned()
  } else {
    match template.rev_find("/") {
      Some(at) => template[:at + 1].to_owned() + path
      None => path
    }
  }
  let parts : Array[String] = []
  for part in joined.split("/") {
    match part {
      "" | "." => ()
      ".." =>
        if parts.pop() is None {
          raise Unknown(template~, line~, kind="template", name=path)
        }
      p => parts.push(p.to_owned())
    }
  }
  let name = parts.join("/")
  let base = match name.rev_find("/") {
    Some(at) => name[at + 1:]
    None => name[:]
  }
  if base.contains(".") {
    name
  } else {
    name + ".pug"
  }
}
