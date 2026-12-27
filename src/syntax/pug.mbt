///|
priv struct PugParser {
  tokens : Array[PugToken]
  mut at : Int32
  template : String
  mut mixins : Int32
  reading : Reading
}

///|
/// A source in the indentation syntax, read into the tree: the reader of
/// `pug`.
pub fn read_indent(
  source : String,
  reading : Reading,
) -> Array[Node] raise @spec.Refused {
  let template = reading.template
  let parser : PugParser = {
    tokens: lex_pug(source, template, reading, line=reading.line),
    at: 0,
    template,
    mixins: 0,
    reading,
  }
  let nodes : Array[Node] = []
  while !(parser.peek().tok is Eos) {
    match parser.peek().tok {
      Newline => parser.skip()
      TextHtml(_) => nodes.append(parser.text_html())
      _ => nodes.append(parser.expr())
    }
  }
  nodes
}

///|
fn PugParser::peek(self : PugParser) -> PugToken {
  self.tokens[self.at]
}

///|
fn PugParser::skip(self : PugParser) -> Unit {
  if self.at + 1 < self.tokens.length() {
    self.at += 1
  }
}

///|
fn PugParser::advance(self : PugParser) -> PugToken {
  let token = self.peek()
  self.skip()
  token
}

///|
fn PugParser::fail(self : PugParser, reason : String) -> @spec.Refused {
  let token = self.peek()
  Syntax(template=self.template, line=token.line, column=token.column, reason~)
}

///|
fn PugParser::src(self : PugParser, src : Src) -> Parser raise @spec.Refused {
  {
    template: self.template,
    tokens: lex_expression(
      src.text,
      self.template,
      line=src.line,
      column=src.column,
    ),
    at: 0,
    body: no_body,
    tags: self.reading.tags,
  }
}

///|
/// An expression written in a line of the indentation syntax.
fn PugParser::expression(
  self : PugParser,
  src : Src,
) -> Expr raise @spec.Refused {
  let p = self.src(src)
  let expr = p.parse_expression()
  if !(p.current().tok is Eof) {
    raise p.fail("unexpected \{describe(p.current().tok)} after the expression")
  }
  expr
}

///|
fn PugParser::expr(self : PugParser) -> Array[Node] raise @spec.Refused {
  let token = self.peek()
  let line = Node::Line(token.line)
  let node : Node = match token.tok {
    Tag(name) => {
      self.skip()
      self.tag(Lit(Text(name)))
    }
    InterpTag(src) => {
      self.skip()
      self.tag(self.expression(src))
    }
    Shortcut(_, _) => self.tag(Lit(Text("div")))
    Mixin(name, args) => {
      self.skip()
      self.mixin_def(name, args)
    }
    Call(name, args) => {
      self.skip()
      self.call(name, args)
    }
    Block(name, placement) => {
      self.skip()
      let body = if self.peek().tok is Indent { self.block() } else { [] }
      BlockDef({ name, body, scoped: false, required: false, placement, })
    }
    MixinBlock => {
      self.skip()
      if self.mixins == 0 {
        raise Syntax(
          template=self.template,
          line=token.line,
          column=token.column,
          reason="an anonymous block belongs inside a mixin",
        )
      }
      If([(Name("block"), [Out(Call(Name("block"), []))])], [])
    }
    Case(src) => {
      self.skip()
      self.case_(src)
    }
    Extends(path) => {
      self.skip()
      Extends(Lit(Text(resolve(self.template, path, line=token.line))))
    }
    Include(_) => self.include_file()
    Doctype(name) => {
      self.skip()
      Doctype(name)
    }
    Filter(_) => self.filter()
    Comment(text, buffer) => {
      self.skip()
      let block = self.text_block()
      if !buffer {
        return []
      }
      match block {
        Some(nodes) => Comment([Text(text), ..nodes])
        None => Comment([Text(text)])
      }
    }
    Text(_) | Interp(_, _) | StartTagInterp =>
      return [line, ..self.text(block=true)]
    TextHtml(_) => return self.text_html()
    Dot => {
      self.skip()
      return [line, ..self.text_block().unwrap_or([])]
    }
    Each(value, key, src) => {
      self.skip()
      let target : Target = match key {
        Some(k) => Tuple([Name(value), Name(k)])
        None => Name(value)
      }
      let iter = self.expression(src)
      let body = if self.peek().tok is Indent { self.block() } else { [] }
      let otherwise = if self.peek().tok is Else {
        self.skip()
        if self.peek().tok is Indent {
          self.block()
        } else {
          []
        }
      } else {
        []
      }
      For(
        target~,
        iter~,
        cond=None,
        recursive=false,
        each=true,
        body~,
        otherwise~,
      )
    }
    If(src, negate) => {
      self.skip()
      self.conditional(src, negate)
    }
    Stmt(src) => return self.statement(src)
    Yield => {
      self.skip()
      return [Yield]
    }
    Lang(name, force, safe, src) => {
      self.skip()
      return [
        Line(src.line),
        self.reading.stretch(src.text, name, force, safe, src.line),
      ]
    }
    Code(_, _) => raise self.fail("an output line needs a tag before =")
    Else | ElseIf(_) => raise self.fail("else follows an if")
    When(_) | Default =>
      raise self.fail("when and default belong inside a case")
    tok => raise self.fail("unexpected \{describe_pug(tok)}")
  }
  let last = if self.at > 0 { self.tokens[self.at - 1] } else { token }
  let span = Span::new(token.line, token.column, last.end_line, last.end_col)
  [line, Spanned(span, node)]
}

///|
fn describe_pug(tok : PugTok) -> String {
  match tok {
    Indent => "indentation"
    Outdent => "the end of the indented block"
    Newline => "a new line"
    Eos => "the end of the template"
    Colon => ":"
    Slash => "/"
    Attrs(_) => "attributes"
    _ => "this token"
  }
}

///|
/// `indent node* outdent`.
fn PugParser::block(self : PugParser) -> Array[Node] raise @spec.Refused {
  if !(self.advance().tok is Indent) {
    raise self.fail("expected an indented block")
  }
  let nodes : Array[Node] = []
  while !(self.peek().tok is Outdent) {
    match self.peek().tok {
      Newline => self.skip()
      TextHtml(_) => nodes.append(self.text_html())
      Eos => raise self.fail("unexpected end of the template")
      _ => nodes.append(self.expr())
    }
  }
  self.skip()
  nodes
}

///|
/// The rest of a tag: shorthand, attributes, then text, an output, a `:`
/// expansion or `/`, then the indented block.
fn PugParser::tag(self : PugParser, tag : Expr) -> Node raise @spec.Refused {
  let (attrs, splats) = self.attributes()
  let mut text_only = false
  if self.peek().tok is Dot {
    text_only = true
    self.skip()
  }
  let body = []
  let mut self_close = false
  match self.peek().tok {
    Text(_) | Interp(_, _) | StartTagInterp =>
      body.append(self.text(block=false))
    Code(src, escape) => {
      self.skip()
      let expr = self.expression(src)
      body.push(if escape { Out(expr) } else { Raw(expr) })
    }
    Colon => {
      self.skip()
      body.append(self.expr())
    }
    Slash => {
      self.skip()
      self_close = true
    }
    Newline | Indent | Outdent | Eos | StartPipeless | EndTagInterp => ()
    tok => raise self.fail("unexpected \{describe_pug(tok)} after a tag")
  }
  while self.peek().tok is Newline {
    self.skip()
  }
  if text_only {
    body.append(self.text_block().unwrap_or([]))
  } else if self.peek().tok is Indent {
    body.append(self.block())
  }
  Element({ tag, attrs, splats, self_close, body, })
}

///|
/// Shorthand ids and classes, attribute lists and `&attributes`, in the
/// order written.
fn PugParser::attributes(
  self : PugParser,
) -> (Array[Attr], Array[Expr]) raise @spec.Refused {
  let attrs : Array[Attr] = []
  let splats : Array[Expr] = []
  let mut seen_id = false
  for ;; {
    match self.peek().tok {
      Shortcut(attr, name) => {
        if attr == "id" {
          if seen_id {
            raise self.fail("a duplicate id attribute is not allowed")
          }
          seen_id = true
        }
        self.skip()
        attrs.push(Attr::{
          name: attr,
          value: Some(Lit(Text(name))),
          escape: false,
        })
      }
      Attrs(list) => {
        self.skip()
        for attr in list {
          if attr.name == "id" {
            if seen_id {
              raise self.fail("a duplicate id attribute is not allowed")
            }
            seen_id = true
          }
          let name = if attr.name == ":key" { "data-key" } else { attr.name }
          let value = match attr.value {
            Some(src) => Some(self.expression(src))
            None => None
          }
          attrs.push(Attr::{ name, value, escape: attr.escape, })
        }
      }
      AttrBlock(src) => {
        self.skip()
        splats.push(self.expression(src))
      }
      _ => break
    }
  }
  (attrs, splats)
}
