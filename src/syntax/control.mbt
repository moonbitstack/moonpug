///|
/// The statements both syntaxes share. The current token is the name after
/// `{%`; on return it is the end of the tag.
pub fn Parser::parse_statement(
  self : Parser,
) -> Array[Node] raise @spec.Refused {
  let token = self.current()
  let word = match token.tok {
    Name(n) => n
    _ => raise self.fail("a statement starts with its name")
  }
  ignore(self.next())
  let node : Node = match word {
    "for" => self.parse_for()
    "if" => self.parse_if()
    "set" => self.parse_set()
    "block" => self.parse_block()
    "extends" => Extends(self.parse_expression())
    "include" => {
      let target = self.parse_expression()
      let missing = if self.is_name("ignore") &&
        self.look().tok is Name("missing") {
        ignore(self.next())
        ignore(self.next())
        true
      } else {
        false
      }
      Include(
        target,
        missing~,
        context=self.parse_context(true),
        raw=false,
        inline=false,
        block=[],
      )
    }
    "import" => {
      let target = self.parse_expression()
      ignore(self.expect_name(name="as"))
      let name = self.expect_name()
      Import(target, name, context=self.parse_context(false))
    }
    "from" => self.parse_from()
    "macro" => {
      let name = self.expect_name()
      let params = self.parse_signature()
      MacroDef({
        name,
        params,
        body: self.statements(["endmacro"], drop=true),
        pug: false,
      })
    }
    "call" => {
      let params = if self.is_op("(") { self.parse_signature() } else { [] }
      let call = self.parse_expression()
      if !(call.unwrap_span() is Call(_, _)) {
        raise self.fail("a call block ends in a call")
      }
      CallBlock(params, call, self.statements(["endcall"], drop=true))
    }
    "filter" => {
      let chain = self.parse_filter(None)
      FilterBlock(chain, self.statements(["endfilter"], drop=true))
    }
    "with" => {
      let pairs = []
      while self.current().tok != BlockEnd {
        if !pairs.is_empty() {
          self.expect_op(",")
        }
        let target = self.parse_target()
        self.expect_op("=")
        pairs.push((target, self.parse_expression()))
      }
      With(pairs, self.statements(["endwith"], drop=true))
    }
    "autoescape" => {
      let setting = self.parse_expression()
      Autoescape(setting, self.statements(["endautoescape"], drop=true))
    }
    "print" => {
      let items = []
      while self.current().tok != BlockEnd {
        if !items.is_empty() {
          self.expect_op(",")
        }
        items.push(self.parse_expression())
      }
      return [Line(token.line), ..items.map(item => Node::Out(item))]
    }
    "do" => Do(self.parse_tuple())
    "debug" => Debug
    "break" => Break
    "continue" => Continue
    "show" => {
      let cond = self.parse_expression()
      Show(cond, self.statements(["endshow"], drop=true))
    }
    "once" => {
      let key = if self.current().tok == BlockEnd {
        None
      } else {
        Some(self.parse_expression())
      }
      Once(key, self.statements(["endonce"], drop=true))
    }
    "trans" => self.parse_trans()
    _ =>
      match (self.tags)(word) {
        Some(is_block) => {
          let args : Array[Arg] = []
          while self.current().tok != BlockEnd && !self.is_op(":") {
            if !args.is_empty() {
              self.expect_op(",")
              if self.current().tok == BlockEnd || self.is_op(":") {
                break
              }
            }
            if self.current().tok is Name(k) && self.look().tok is Op("=") {
              ignore(self.next())
              ignore(self.next())
              args.push(Named(k, self.parse_expression()))
            } else {
              args.push(Pos(self.parse_expression()))
            }
          }
          let body = if is_block {
            self.statements(["end" + word], drop=true)
          } else {
            []
          }
          CustomTag(word, args, body)
        }
        None =>
          raise Syntax(
            template=self.template,
            line=token.line,
            column=token.column,
            reason="unknown statement \{word}",
          )
      }
  }
  let span = self.span_from(token)
  [Line(token.line), Spanned(span, node)]
}

///|
/// `with context` or `without context`, else the default.
fn Parser::parse_context(self : Parser, default : Bool) -> Bool {
  if (self.is_name("with") || self.is_name("without")) &&
    self.look().tok is Name("context") {
    let with_ = self.next().tok is Name("with")
    ignore(self.next())
    with_
  } else {
    default
  }
}

///|
/// The body of a statement: the end of the head, then nodes up to one of
/// `ends`. With `drop`, the end tag's name is consumed.
pub fn Parser::statements(
  self : Parser,
  ends : Array[String],
  drop~ : Bool = false,
) -> Array[Node] raise @spec.Refused {
  ignore(self.skip_op(":"))
  self.expect(BlockEnd)
  let body = (self.body)(self, ends)
  if drop {
    ignore(self.next())
  }
  body
}

///|
fn Parser::parse_for(self : Parser) -> Node raise @spec.Refused {
  let target = self.parse_target(extra=["in"])
  ignore(self.expect_name(name="in"))
  let iter = self.parse_tuple(condexpr=false, extra=["recursive"])
  let cond = if self.skip_name("if") {
    Some(self.parse_expression())
  } else {
    None
  }
  let recursive = self.skip_name("recursive")
  let body = self.statements(["endfor", "else"])
  let otherwise = if self.next().tok is Name("endfor") {
    []
  } else {
    self.statements(["endfor"], drop=true)
  }
  For(target~, iter~, cond~, recursive~, each=false, body~, otherwise~)
}

///|
fn Parser::parse_if(self : Parser) -> Node raise @spec.Refused {
  let branches = []
  let mut otherwise = []
  for ;; {
    let cond = self.parse_tuple(condexpr=false)
    branches.push((cond, self.statements(["elif", "else", "endif"])))
    match self.next().tok {
      Name("elif") => continue
      Name("else") => {
        otherwise = self.statements(["endif"], drop=true)
        break
      }
      _ => break
    }
  }
  If(branches, otherwise)
}

///|
fn Parser::parse_set(self : Parser) -> Node raise @spec.Refused {
  let target = self.parse_target(field=true)
  if self.skip_op("=") {
    return Set(target, self.parse_tuple())
  }
  let filter = if self.skip_op("|") {
    Some(self.parse_filter(None))
  } else {
    None
  }
  SetBlock(target, filter, self.statements(["endset"], drop=true))
}

///|
fn Parser::parse_block(self : Parser) -> Node raise @spec.Refused {
  let name = self.expect_name()
  let scoped = self.skip_name("scoped")
  let required = self.skip_name("required")
  let placement = if self.skip_name("append") {
    Append
  } else if self.skip_name("prepend") {
    Prepend
  } else {
    Replace
  }
  if self.is_op("-") {
    raise self.fail(
      "block names have to be valid identifiers and may not contain hyphens",
    )
  }
  let body = self.statements(["endblock"], drop=true)
  if required && !body.iter().all(only_space) {
    raise self.fail("required blocks can only contain comments or whitespace")
  }
  ignore(self.skip_name(name))
  BlockDef({ name, body, scoped, required, placement, })
}

///|
fn only_space(node : Node) -> Bool {
  match node {
    Line(_) => true
    Spanned(_, inner) => only_space(inner)
    Text(t) => t.iter().all(ch => ch is (' ' | '\t' | '\n' | '\r'))
    _ => false
  }
}

///|
fn Parser::parse_from(self : Parser) -> Node raise @spec.Refused {
  let target = self.parse_expression()
  ignore(self.expect_name(name="import"))
  let names = []
  let mut context = false
  fn take_context() {
    if (self.is_name("with") || self.is_name("without")) &&
      self.look().tok is Name("context") {
      context = self.next().tok is Name("with")
      ignore(self.next())
      true
    } else {
      false
    }
  }
  for ;; {
    if !names.is_empty() {
      self.expect_op(",")
    }
    if take_context() {
      break
    }
    let name = self.expect_name()
    if name.has_prefix("_") {
      raise self.fail("names starting with an underscore cannot be imported")
    }
    let renamed = if self.skip_name("as") {
      Some(self.expect_name())
    } else {
      None
    }
    names.push((name, renamed))
    if take_context() || !self.is_op(",") {
      break
    }
  }
  FromImport(target, names, context~)
}

///|
/// `(a, b=1, ...rest)`; the rest parameter is the indentation syntax's.
pub fn Parser::parse_signature(
  self : Parser,
) -> Array[Param] raise @spec.Refused {
  self.expect_op("(")
  let params = []
  let mut defaults = false
  while !self.is_op(")") {
    if !params.is_empty() {
      self.expect_op(",")
      if self.is_op(")") {
        break
      }
    }
    if self.is_op(".") {
      for _ in 0..<3 {
        self.expect_op(".")
      }
      params.push({ name: self.expect_name(), default: None, rest: true, })
      continue
    }
    let name = self.expect_name()
    if params.iter().any(p => p.name == name) {
      raise self.fail("duplicate parameter \{name}")
    }
    let default = if self.skip_op("=") {
      defaults = true
      Some(self.parse_expression())
    } else if defaults {
      raise self.fail(
        "a parameter without a default follows one with a default",
      )
    } else {
      None
    }
    params.push({ name, default, rest: false, })
  }
  self.expect_op(")")
  params
}
