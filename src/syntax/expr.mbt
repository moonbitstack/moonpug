///|
pub fn Parser::parse_expression(self : Parser) -> Expr raise @spec.Refused {
  let start = self.current()
  let mut expr = self.parse_or()
  while self.skip_name("if") {
    let cond = self.parse_or()
    let otherwise = if self.skip_name("else") {
      Some(self.parse_expression())
    } else {
      None
    }
    expr = Cond(cond, expr, otherwise)
  }
  wrap_expr(expr, self.span_from(start))
}

///|
fn Parser::parse_or(self : Parser) -> Expr raise @spec.Refused {
  let mut left = self.parse_and()
  while self.skip_name("or") {
    left = Binary(Or, left, self.parse_and())
  }
  left
}

///|
fn Parser::parse_and(self : Parser) -> Expr raise @spec.Refused {
  let mut left = self.parse_not()
  while self.skip_name("and") {
    left = Binary(And, left, self.parse_not())
  }
  left
}

///|
fn Parser::parse_not(self : Parser) -> Expr raise @spec.Refused {
  if self.skip_name("not") {
    return Not(self.parse_not())
  }
  self.parse_compare()
}

///|
fn Parser::parse_compare(self : Parser) -> Expr raise @spec.Refused {
  let first = self.parse_math1()
  let ops = []
  for ;; {
    let op : Op? = match self.current().tok {
      Op("==") => Some(Eq)
      Op("!=") => Some(Ne)
      Op("<") => Some(Lt)
      Op(">") => Some(Gt)
      Op("<=") => Some(Le)
      Op(">=") => Some(Ge)
      Name("in") => Some(In)
      Name("not") if self.look().tok is Name("in") => {
        ignore(self.next())
        Some(NotIn)
      }
      _ => None
    }
    match op {
      Some(op) => {
        ignore(self.next())
        ops.push((op, self.parse_math1()))
      }
      None => break
    }
  }
  if ops.is_empty() {
    first
  } else {
    Compare(first, ops)
  }
}

///|
fn Parser::parse_math1(self : Parser) -> Expr raise @spec.Refused {
  let mut left = self.parse_concat()
  for ;; {
    let op : Op = match self.current().tok {
      Op("+") => Add
      Op("-") => Sub
      _ => break
    }
    ignore(self.next())
    left = Binary(op, left, self.parse_concat())
  }
  left
}

///|
fn Parser::parse_concat(self : Parser) -> Expr raise @spec.Refused {
  let parts = [self.parse_math2()]
  while self.skip_op("~") {
    parts.push(self.parse_math2())
  }
  if parts.length() == 1 {
    parts[0]
  } else {
    Concat(parts)
  }
}

///|
fn Parser::parse_math2(self : Parser) -> Expr raise @spec.Refused {
  let mut left = self.parse_pow()
  for ;; {
    let op : Op = match self.current().tok {
      Op("*") => Mul
      Op("/") => Div
      Op("//") => FloorDiv
      Op("%") => Mod
      _ => break
    }
    ignore(self.next())
    left = Binary(op, left, self.parse_pow())
  }
  left
}

///|
fn Parser::parse_pow(self : Parser) -> Expr raise @spec.Refused {
  let mut left = self.parse_unary()
  while self.skip_op("**") {
    left = Binary(Pow, left, self.parse_unary())
  }
  left
}

///|
fn Parser::parse_unary(
  self : Parser,
  filters~ : Bool = true,
) -> Expr raise @spec.Refused {
  let node = if self.skip_op("-") {
    Neg(self.parse_unary(filters=false))
  } else if self.skip_op("+") {
    Pos(self.parse_unary(filters=false))
  } else {
    self.parse_primary()
  }
  let node = self.parse_postfix(node)
  if filters {
    self.parse_filter_expr(node)
  } else {
    node
  }
}

///|
fn Parser::parse_primary(self : Parser) -> Expr raise @spec.Refused {
  let token = self.current()
  match token.tok {
    Name(n) => {
      ignore(self.next())
      match n {
        "true" | "True" => Lit(Bool(true))
        "false" | "False" => Lit(Bool(false))
        "none" | "None" => Lit(Null)
        _ => Name(n)
      }
    }
    Str(s) => {
      ignore(self.next())
      let buf = StringBuilder()
      buf.write_string(s)
      while self.current().tok is Str(more) {
        buf.write_string(more)
        ignore(self.next())
      }
      Lit(Text(buf.to_string()))
    }
    Int(n) => {
      ignore(self.next())
      Lit(Int(n))
    }
    Float(d) => {
      ignore(self.next())
      Lit(Double(d))
    }
    Op("(") => {
      ignore(self.next())
      let inner = self.parse_tuple(parenthesised=true)
      self.expect_op(")")
      inner
    }
    Op("[") => {
      ignore(self.next())
      let items = []
      while !self.is_op("]") {
        if !items.is_empty() {
          self.expect_op(",")
        }
        if self.is_op("]") {
          break
        }
        items.push(self.parse_expression())
      }
      self.expect_op("]")
      List(items)
    }
    Op("{") => {
      ignore(self.next())
      let pairs = []
      while !self.is_op("}") {
        if !pairs.is_empty() {
          self.expect_op(",")
        }
        if self.is_op("}") {
          break
        }
        let key = self.parse_expression()
        self.expect_op(":")
        pairs.push((key, self.parse_expression()))
      }
      self.expect_op("}")
      Dict(pairs)
    }
    tok => raise self.fail("unexpected \{describe(tok)}")
  }
}

///|
fn Parser::parse_postfix(
  self : Parser,
  node : Expr,
) -> Expr raise @spec.Refused {
  let mut node = node
  for ;; {
    match self.current().tok {
      Op("." | "[") => node = self.parse_subscript(node)
      Op("(") => node = Call(node, self.parse_call_args())
      _ => break
    }
  }
  node
}

///|
fn Parser::parse_filter_expr(
  self : Parser,
  node : Expr,
) -> Expr raise @spec.Refused {
  let mut node = node
  for ;; {
    match self.current().tok {
      Op("|") => node = self.parse_filter(Some(node))
      Name("is") => node = self.parse_test(node)
      Op("(") => node = Call(node, self.parse_call_args())
      _ => break
    }
  }
  node
}

///|
fn Parser::parse_subscript(
  self : Parser,
  node : Expr,
) -> Expr raise @spec.Refused {
  if self.skip_op(".") {
    let token = self.next()
    return match token.tok {
      Name(n) => Attr(node, n)
      Int(n) => Item(node, Lit(Int(n)))
      _ => raise self.fail("expected a name or a number after the dot")
    }
  }
  self.expect_op("[")
  let args = []
  while !self.is_op("]") {
    if !args.is_empty() {
      self.expect_op(",")
    }
    args.push(self.parse_subscribed())
  }
  self.expect_op("]")
  Item(node, if args.length() == 1 { args[0] } else { Tuple(args) })
}

///|
fn Parser::parse_subscribed(self : Parser) -> Expr raise @spec.Refused {
  let start = if self.skip_op(":") {
    None
  } else {
    let node = self.parse_expression()
    if !self.skip_op(":") {
      return node
    }
    Some(node)
  }
  let stop = if self.is_op(":") || self.is_op("]") || self.is_op(",") {
    None
  } else {
    Some(self.parse_expression())
  }
  let step = if self.skip_op(":") {
    if self.is_op("]") || self.is_op(",") {
      None
    } else {
      Some(self.parse_expression())
    }
  } else {
    None
  }
  Slice(start, stop, step)
}
