///|
/// Text, interpolations and tag interpolations on one line; in a block,
/// consecutive text lines join with a newline.
fn PugParser::text(
  self : PugParser,
  block~ : Bool,
) -> Array[Node] raise @spec.Refused {
  let nodes : Array[Node] = []
  for ;; {
    let token = self.peek()
    match token.tok {
      Text(t) => {
        self.skip()
        nodes.push(Text(t))
      }
      Interp(src, escape) => {
        self.skip()
        let expr = self.expression(src)
        nodes.push(if escape { Out(expr) } else { Raw(expr) })
      }
      StartTagInterp => {
        self.skip()
        nodes.append(self.expr())
        if !(self.advance().tok is EndTagInterp) {
          raise self.fail("expected ] closing the tag interpolation")
        }
      }
      Newline if block => {
        self.skip()
        if self.peek().tok is (Text(_) | Interp(_, _)) {
          nodes.push(Text("\n"))
        }
      }
      _ => break
    }
  }
  nodes
}

///|
/// Consecutive HTML lines, joined with newlines, and the blocks indented
/// under them.
fn PugParser::text_html(self : PugParser) -> Array[Node] raise @spec.Refused {
  let nodes : Array[Node] = []
  let mut html_open = false
  for ;; {
    let token = self.peek()
    match token.tok {
      TextHtml(t) => {
        self.skip()
        if html_open {
          nodes.push(Text("\n"))
        }
        nodes.push(Text(t))
        html_open = true
        while self.peek().tok is (Interp(_, _) | TextHtml(_)) &&
              self.peek().line == token.line {
          match self.advance().tok {
            Interp(src, escape) => {
              let expr = self.expression(src)
              nodes.push(if escape { Out(expr) } else { Raw(expr) })
            }
            TextHtml(more) => nodes.push(Text(more))
            _ => ()
          }
        }
      }
      Interp(src, escape) => {
        self.skip()
        let expr = self.expression(src)
        nodes.push(if escape { Out(expr) } else { Raw(expr) })
      }
      Indent => {
        let inner = self.block()
        if inner.iter().any(n => n is Text(_)) && html_open {
          nodes.push(Text("\n"))
        }
        nodes.append(inner)
      }
      Newline => self.skip()
      _ => break
    }
  }
  nodes
}

///|
/// The text block of a `.`, a comment or a filter.
fn PugParser::text_block(self : PugParser) -> Array[Node]? raise @spec.Refused {
  if !(self.peek().tok is StartPipeless) {
    return None
  }
  self.skip()
  let nodes : Array[Node] = []
  for ;; {
    let token = self.advance()
    match token.tok {
      EndPipeless => break
      Text(t) => nodes.push(Text(t))
      Newline => nodes.push(Text("\n"))
      Interp(src, escape) => {
        let expr = self.expression(src)
        nodes.push(if escape { Out(expr) } else { Raw(expr) })
      }
      StartTagInterp => {
        nodes.append(self.expr())
        if !(self.advance().tok is EndTagInterp) {
          raise self.fail("expected ] closing the tag interpolation")
        }
      }
      Eos => raise self.fail("the text block is never closed")
      tok => raise self.fail("unexpected \{describe_pug(tok)} in a text block")
    }
  }
  Some(nodes)
}

///|
fn PugParser::raw_text(self : PugParser) -> String raise @spec.Refused {
  match self.text_block() {
    Some(nodes) => {
      let buf = StringBuilder()
      for node in nodes {
        if node is Text(t) {
          buf.write_string(t)
        }
      }
      buf.to_string()
    }
    None => ""
  }
}

///|
fn PugParser::conditional(
  self : PugParser,
  src : Src,
  negate : Bool,
) -> Node raise @spec.Refused {
  let first = self.expression(src)
  let cond = if negate { Not(first) } else { first }
  let branches = [
    (cond, if self.peek().tok is Indent { self.block() } else { [] }),
  ]
  let mut otherwise = []
  for ;; {
    match self.peek().tok {
      Newline => self.skip()
      ElseIf(src) => {
        self.skip()
        let cond = self.expression(src)
        branches.push(
          (cond, if self.peek().tok is Indent { self.block() } else { [] }),
        )
      }
      Else => {
        self.skip()
        if self.peek().tok is Indent {
          otherwise = self.block()
        }
        break
      }
      _ => break
    }
  }
  If(branches, otherwise)
}

///|
/// `case`: arms with `when` and `default`; a `when` with no block falls
/// through to the next.
fn PugParser::case_(self : PugParser, src : Src) -> Node raise @spec.Refused {
  let subject = self.expression(src)
  if !(self.advance().tok is Indent) {
    raise self.fail("case needs an indented block of when and default")
  }
  let arms = []
  let mut pending = []
  let mut otherwise = []
  while !(self.peek().tok is Outdent) {
    match self.peek().tok {
      Newline | Comment(_, _) => {
        self.skip()
        ignore(self.text_block())
      }
      When(src) => {
        self.skip()
        let p = self.src(src)
        for ;; {
          pending.push(p.parse_expression())
          if !p.skip_op(",") {
            break
          }
        }
        if !(p.current().tok is Eof) {
          raise p.fail(
            "unexpected \{describe(p.current().tok)} after the expression",
          )
        }
        if !(self.peek().tok is Newline) {
          let body = self.expansion()
          arms.push((pending, body))
          pending = []
        }
      }
      Default => {
        self.skip()
        otherwise = self.expansion()
      }
      _ => raise self.fail("expected when, default or a new line")
    }
  }
  self.skip()
  if !pending.is_empty() {
    arms.push((pending, []))
  }
  Case(subject, arms, otherwise)
}

///|
/// `: node` on the same line, or an indented block.
fn PugParser::expansion(self : PugParser) -> Array[Node] raise @spec.Refused {
  if self.peek().tok is Colon {
    self.skip()
    self.expr()
  } else if self.peek().tok is Indent {
    self.block()
  } else {
    []
  }
}

///|
fn PugParser::mixin_def(
  self : PugParser,
  name : String,
  args : Src?,
) -> Node raise @spec.Refused {
  let params = match args {
    Some(src) => self.src(src).parse_signature()
    None => []
  }
  if !(self.peek().tok is Indent) {
    raise self.fail("mixin \{name} is declared without a body")
  }
  self.mixins += 1
  let body = self.block()
  self.mixins -= 1
  MacroDef({ name, params, body, pug: true, })
}

///|
/// `+name(args)(attributes)`: a call, with the attributes passed as
/// `attributes` and an indented block passed as the caller.
fn PugParser::call(
  self : PugParser,
  name : String,
  args : Src?,
) -> Node raise @spec.Refused {
  let call_args = match args {
    Some(src) => self.src(src).parse_call_args()
    None => []
  }
  let (attrs, splats) = self.attributes()
  if !attrs.is_empty() || !splats.is_empty() {
    call_args.push(Named("attributes", Attributes(attrs, splats)))
  }
  let call = Expr::Call(Name(name), call_args)
  let body = []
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
    Dot => {
      self.skip()
      body.append(self.text_block().unwrap_or([]))
    }
    _ => ()
  }
  while self.peek().tok is Newline {
    self.skip()
  }
  if self.peek().tok is Indent {
    body.append(self.block())
  }
  if body.is_empty() {
    Out(call)
  } else {
    CallBlock([], call, body)
  }
}

///|
/// `include path` and `include:filter path`. A template file is read as a
/// template; anything else, or a filtered include, as text.
fn PugParser::include_file(self : PugParser) -> Node raise @spec.Refused {
  self.skip()
  let filters = []
  while self.peek().tok is Filter(name) {
    self.skip()
    filters.push((name, self.filter_args()))
  }
  let path = match self.advance().tok {
    Include(path) => path
    _ => raise self.fail("missing path for include")
  }
  let name = resolve(self.template, path, line=self.peek().line)
  let raw = !filters.is_empty() || !name.has_suffix(".pug")
  let block = if !raw && self.peek().tok is Indent { self.block() } else { [] }
  let mut node : Node = Include(
    Lit(Text(name)),
    missing=false,
    context=true,
    raw~,
    inline=true,
    block~,
  )
  for i = filters.length() - 1; i >= 0; i = i - 1 {
    let (fname, args) = filters[i]
    node = FilterBlock(Filter(None, fname, args), [node])
  }
  if self.peek().tok is Indent {
    raise self.fail("an include cannot carry a block")
  }
  node
}
