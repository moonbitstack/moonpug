///|
/// A token stream and the way its syntax reads a statement's body. The
/// brace syntax reads on through the same stream; the indentation syntax
/// reads the indented lines and swaps in the tokens of the closing line.
pub(all) struct Parser {
  template : String
  mut tokens : Array[Token]
  mut at : Int32
  /// Read nodes until one of the end tags; on return the current token is
  /// the end tag's name.
  body : (Parser, Array[String]) -> Array[Node] raise @spec.Refused
  /// Lookup custom registered tags: `Some(true)` for block tag (`end<name>`),
  /// `Some(false)` for inline tag, `None` for unknown statement.
  tags : (String) -> Bool?
}

///|
pub fn Parser::current(self : Parser) -> Token {
  self.tokens[self.at]
}

///|
fn Parser::look(self : Parser) -> Token {
  if self.at + 1 < self.tokens.length() {
    self.tokens[self.at + 1]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
pub fn Parser::next(self : Parser) -> Token {
  let token = self.tokens[self.at]
  if self.at + 1 < self.tokens.length() {
    self.at += 1
  }
  token
}

///|
fn Parser::span_from(self : Parser, start : Token) -> Span {
  let last = if self.at > 0 { self.tokens[self.at - 1] } else { start }
  Span::new(start.line, start.column, last.end_line, last.end_col)
}

///|
fn wrap_expr(expr : Expr, span : Span) -> Expr {
  match expr {
    Spanned(_, inner) => Spanned(span, inner)
    other => Spanned(span, other)
  }
}

///|
pub fn Parser::fail(self : Parser, reason : String) -> @spec.Refused {
  let token = self.current()
  Syntax(template=self.template, line=token.line, column=token.column, reason~)
}

///|
fn Parser::is_op(self : Parser, op : String) -> Bool {
  self.current().tok is Op(o) && o == op
}

///|
fn Parser::is_name(self : Parser, name : String) -> Bool {
  self.current().tok is Name(n) && n == name
}

///|
fn Parser::skip_op(self : Parser, op : String) -> Bool {
  if self.is_op(op) {
    ignore(self.next())
    true
  } else {
    false
  }
}

///|
fn Parser::skip_name(self : Parser, name : String) -> Bool {
  if self.is_name(name) {
    ignore(self.next())
    true
  } else {
    false
  }
}

///|
fn Parser::expect_op(self : Parser, op : String) -> Unit raise @spec.Refused {
  if !self.skip_op(op) {
    raise self.fail("expected \{op}, found \{describe(self.current().tok)}")
  }
}

///|
fn Parser::expect_name(
  self : Parser,
  name? : String,
) -> String raise @spec.Refused {
  match (self.current().tok, name) {
    (Name(n), None) => {
      ignore(self.next())
      n
    }
    (Name(n), Some(want)) if n == want => {
      ignore(self.next())
      n
    }
    (tok, Some(want)) =>
      raise self.fail("expected \{want}, found \{describe(tok)}")
    (tok, None) => raise self.fail("expected a name, found \{describe(tok)}")
  }
}

///|
pub fn Parser::expect(self : Parser, tok : Tok) -> Unit raise @spec.Refused {
  if self.current().tok != tok {
    raise self.fail(
      "expected \{describe(tok)}, found \{describe(self.current().tok)}",
    )
  }
  ignore(self.next())
}

///|
fn describe(tok : Tok) -> String {
  match tok {
    Data(_) => "template text"
    VarBegin => "{{"
    VarEnd => "}}"
    BlockBegin => "{%"
    BlockEnd => "the end of the tag"
    Name(n) => n
    Str(s) => @spec.repr_text(s)
    Int(n) => n.to_string()
    Float(d) => @spec.python_float(d)
    Op(o) => o
    Lang(name, _, _, _) => "a \{name} block"
    Eof => "the end of the template"
  }
}

///|
/// The end of a tuple: the end of a tag, a closing parenthesis, or one of
/// the words a statement reserves after it (`in` after a loop's names).
fn Parser::tuple_end(self : Parser, extra : Array[String]) -> Bool {
  match self.current().tok {
    VarEnd | BlockEnd | Eof | Op(")") => true
    Name(n) => extra.contains(n)
    _ => false
  }
}

///|
/// An expression, or several separated by commas as a tuple.
pub fn Parser::parse_tuple(
  self : Parser,
  simplified~ : Bool = false,
  condexpr~ : Bool = true,
  extra~ : Array[String] = [],
  parenthesised~ : Bool = false,
) -> Expr raise @spec.Refused {
  let items = []
  let mut tuple = false
  for ;; {
    if !items.is_empty() {
      self.expect_op(",")
    }
    if self.tuple_end(extra) {
      break
    }
    items.push(
      if simplified {
        self.parse_primary()
      } else if condexpr {
        self.parse_expression()
      } else {
        self.parse_or()
      },
    )
    if self.is_op(",") {
      tuple = true
    } else {
      break
    }
  }
  if !tuple {
    if items.length() == 1 {
      return items[0]
    }
    if !parenthesised {
      raise self.fail(
        "expected an expression, found \{describe(self.current().tok)}",
      )
    }
  }
  Tuple(items)
}

///|
fn Parser::parse_call_args(self : Parser) -> Array[Arg] raise @spec.Refused {
  self.expect_op("(")
  let args = []
  let mut named = false
  let mut spread = false
  let mut spread_named = false
  while !self.is_op(")") {
    if !args.is_empty() {
      self.expect_op(",")
      if self.is_op(")") {
        break
      }
    }
    if self.skip_op("*") {
      if spread || spread_named {
        raise self.fail("invalid syntax for a call")
      }
      spread = true
      args.push(Spread(self.parse_expression()))
    } else if self.skip_op("**") {
      if spread_named {
        raise self.fail("invalid syntax for a call")
      }
      spread_named = true
      args.push(SpreadNamed(self.parse_expression()))
    } else if self.current().tok is Name(key) && self.look().tok is Op("=") {
      if spread_named {
        raise self.fail("invalid syntax for a call")
      }
      ignore(self.next())
      ignore(self.next())
      named = true
      args.push(Named(key, self.parse_expression()))
    } else {
      if spread || spread_named || named {
        raise self.fail("a positional argument follows a named one")
      }
      args.push(Pos(self.parse_expression()))
    }
  }
  self.expect_op(")")
  args
}

///|
/// `|name(args)`, chained; `input` is `None` for a filter block's head.
pub fn Parser::parse_filter(
  self : Parser,
  input : Expr?,
) -> Expr raise @spec.Refused {
  let mut node = input
  let mut first = input is None
  while self.is_op("|") || first {
    if !first {
      ignore(self.next())
    }
    first = false
    if self.is_op(":") {
      raise self.fail("filter arguments take parentheses, as in |truncate(3)")
    }
    let mut name = self.expect_name()
    while self.skip_op(".") {
      name = name + "." + self.expect_name()
    }
    if self.is_op(":") {
      raise self.fail("filter arguments take parentheses, as in |\{name}(…)")
    }
    let args = if self.is_op("(") { self.parse_call_args() } else { [] }
    node = Some(Filter(node, name, args))
  }
  node.unwrap()
}

///|
fn Parser::parse_test(self : Parser, node : Expr) -> Expr raise @spec.Refused {
  ignore(self.next())
  let negated = self.skip_name("not")
  let mut name = self.expect_name()
  while self.skip_op(".") {
    name = name + "." + self.expect_name()
  }
  let args = match self.current().tok {
    Op("(") => self.parse_call_args()
    Name("else" | "or" | "and") => []
    Name("is") => raise self.fail("tests cannot be chained with is")
    Name(_) | Str(_) | Int(_) | Float(_) | Op("[" | "{") => {
      let arg = self.parse_postfix(self.parse_primary())
      [Pos(arg)]
    }
    _ => []
  }
  let check = Test(node, name, args)
  if negated {
    Not(check)
  } else {
    check
  }
}

///|
/// Where a statement binds: a name, a tuple of targets, or `ns.attr`.
fn Parser::parse_target(
  self : Parser,
  extra~ : Array[String] = [],
  field~ : Bool = false,
) -> Target raise @spec.Refused {
  let items = []
  let mut tuple = false
  for ;; {
    if !items.is_empty() {
      self.expect_op(",")
    }
    if self.tuple_end(extra) {
      break
    }
    items.push(self.parse_target_atom(field~))
    if self.is_op(",") {
      tuple = true
    } else {
      break
    }
  }
  if !tuple && items.length() == 1 {
    return items[0]
  }
  if items.is_empty() {
    raise self.fail("expected a name to assign to")
  }
  Tuple(items)
}

///|
fn Parser::parse_target_atom(
  self : Parser,
  field~ : Bool,
) -> Target raise @spec.Refused {
  if self.skip_op("(") {
    let inner = self.parse_target(field~)
    self.expect_op(")")
    return inner
  }
  let name = self.expect_name()
  if name is ("true" | "false" | "none" | "True" | "False" | "None") {
    raise self.fail("cannot assign to \{name}")
  }
  if field && self.skip_op(".") {
    return Field(name, self.expect_name())
  }
  Name(name)
}
