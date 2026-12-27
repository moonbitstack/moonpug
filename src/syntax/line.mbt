///|
/// `-}}` with the whitespace after it, or `}}`.
fn Lexer::close_var(self : Lexer, delimiters : Delimiters) -> Bool {
  if self.starts("-" + delimiters.variable_end) {
    self.advance(self.pos + 1 + delimiters.variable_end.length())
    self.skip_space()
    true
  } else if self.starts(delimiters.variable_end) {
    self.advance(self.pos + delimiters.variable_end.length())
    true
  } else {
    false
  }
}

///|
/// `+%}`, `-%}` with the whitespace after it, or `%}` with one newline when
/// `trim_blocks` is on.
fn Lexer::close_block(
  self : Lexer,
  delimiters : Delimiters,
  trim_blocks : Bool,
) -> Bool {
  let end = delimiters.block_end
  if self.starts("+" + end) {
    self.advance(self.pos + 1 + end.length())
    true
  } else if self.starts("-" + end) {
    self.advance(self.pos + 1 + end.length())
    self.skip_space()
    true
  } else if self.starts(end) {
    self.advance(self.pos + end.length())
    if trim_blocks && self.starts("\n") {
      self.advance(self.pos + 1)
    }
    true
  } else {
    false
  }
}

///|
/// The end of a line statement: whitespace up to the last newline before
/// the next text, or to the end; blank lines after it are dropped.
fn Lexer::close_line(self : Lexer) -> Bool {
  let src = self.src
  let mut end = self.pos
  let mut newline = -1
  while end < src.length() && is_space(src.code_unit_at(end).to_int()) {
    if src.code_unit_at(end) == '\n' {
      newline = end
    }
    end += 1
  }
  if end >= src.length() {
    self.advance(end)
    true
  } else if newline >= 0 {
    self.advance(newline + 1)
    true
  } else {
    false
  }
}

///|
fn Lexer::close_comment(
  self : Lexer,
  delimiters : Delimiters,
  trim_blocks : Bool,
) -> Unit raise @spec.Refused {
  let src = self.src
  for i in self.pos..<src.length() {
    guard delimiters.close_comment_at(src, i) is Some((after, sign)) else {
      continue
    }
    self.advance(after)
    if sign == Some('-') {
      self.skip_space()
      return
    }
    if sign is None && trim_blocks && self.starts("\n") {
      self.advance(self.pos + 1)
    }
    return
  }
  raise self.fail("missing end of comment tag")
}

///|
/// The body of a `raw` or `comment` block up to its end tag: the text, the
/// end tag's sign, where the end tag starts, and where reading continues.
fn Lexer::verbatim(
  self : Lexer,
  delimiters : Delimiters,
  word : String,
  trim_blocks : Bool,
) -> (String, Char?, Int32, Int32) raise @spec.Refused {
  let src = self.src
  let n = src.length()
  for i in self.pos..<n {
    if !starts_at(src, delimiters.block_start, i) {
      continue
    }
    let mut j = i + delimiters.block_start.length()
    let sign = if j < n && src.code_unit_at(j) is ('-' | '+') {
      j += 1
      src.code_unit_at(j - 1).to_int().to_char()
    } else {
      None
    }
    while j < n && is_space(src.code_unit_at(j).to_int()) {
      j += 1
    }
    if !starts_at(src, word, j) {
      continue
    }
    j += word.length()
    while j < n && is_space(src.code_unit_at(j).to_int()) {
      j += 1
    }
    let after = if starts_at(src, "+" + delimiters.block_end, j) {
      j + 1 + delimiters.block_end.length()
    } else if starts_at(src, "-" + delimiters.block_end, j) {
      let mut k = j + 1 + delimiters.block_end.length()
      while k < n && is_space(src.code_unit_at(k).to_int()) {
        k += 1
      }
      k
    } else if starts_at(src, delimiters.block_end, j) {
      let end = j + delimiters.block_end.length()
      if trim_blocks && starts_at(src, "\n", end) {
        end + 1
      } else {
        end
      }
    } else {
      continue
    }
    return (src[self.pos:i].to_owned(), sign, i, after)
  }
  raise self.fail("missing \{word}")
}

///|
/// A source in the brace syntax, read into the tree: the reader of `html`
/// and `md`.
pub fn read_braces(
  source : String,
  reading : Reading,
) -> Array[Node] raise @spec.Refused {
  let template = reading.template
  let parser : Parser = {
    template,
    tokens: lex_template(
      source,
      reading.options,
      template,
      reading~,
      first_line=reading.line,
    ),
    at: 0,
    body: (p, ends) => brace_body(p, ends, reading),
    tags: reading.tags,
  }
  let nodes = brace_body(parser, [], reading)
  if !(parser.current().tok is Eof) {
    raise parser.fail("unexpected end tag \{describe(parser.current().tok)}")
  }
  nodes
}

///|
/// Template text, outputs and statements up to one of `ends`, as Jinja's
/// `subparse` reads them. With no ends, up to the end of the template.
fn brace_body(
  parser : Parser,
  ends : Array[String],
  reading : Reading,
) -> Array[Node] raise @spec.Refused {
  let nodes = []
  for ;; {
    let token = parser.current()
    match token.tok {
      Data(text) => {
        ignore(parser.next())
        nodes.push(Line(token.line))
        nodes.push(Spanned(token.span(), Text(text)))
      }
      VarBegin => {
        ignore(parser.next())
        let expr = parser.parse_tuple()
        let end_tok = parser.current()
        parser.expect(VarEnd)
        nodes.push(Line(token.line))
        nodes.push(Spanned(token.span().merge(end_tok.span()), Out(expr)))
      }
      BlockBegin => {
        ignore(parser.next())
        if parser.current().tok is Name(word) && ends.contains(word) {
          return nodes
        }
        nodes.append(parser.parse_statement())
        parser.expect(BlockEnd)
      }
      Lang(name, force, safe, body) => {
        ignore(parser.next())
        nodes.push(Line(token.line))
        nodes.push(
          Spanned(
            token.span(),
            reading.stretch(body, name, force, safe, token.line),
          ),
        )
      }
      Eof => {
        if !ends.is_empty() {
          raise parser.fail(
            "unexpected end of template; expected \{ends.join(" or ")}",
          )
        }
        return nodes
      }
      tok => raise parser.fail("unexpected \{describe(tok)}")
    }
  }
}
