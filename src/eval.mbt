///|
/// Refuse using an undefined value, naming it.
fn undefined_use(name : String) -> @spec.Refused {
  @spec.unknown("name", name)
}

///|
fn Run::eval(
  self : Run,
  expr : @syntax.Expr,
) -> @spec.Value raise @spec.Refused {
  match expr {
    Spanned(span, inner) => {
      self.line = span.line
      self.column = span.col
      self.eval(inner)
    }
    Lit(v) => v
    Name(n) => self.lookup(n)
    List(items) => Seq(items.map(e => self.eval(e)))
    Tuple(items) => Tuple(items.map(e => self.eval(e)))
    Dict(pairs) => {
      let out = Map([])
      for pair in pairs {
        let key = self.eval(pair.0)
        out[self.call.text(key)] = self.eval(pair.1)
      }
      Dict(out)
    }
    Attr(target, name) => self.get_attr(self.eval(target), name)
    Item(target, key_expr) =>
      match key_expr.unwrap_span() {
        Slice(a, b, c) => {
          let base = self.eval(target)
          let start = self.eval_opt(a)
          let stop = self.eval_opt(b)
          let step = self.eval_opt(c)
          slice(base, start, stop, step)
        }
        _ => self.get_item(self.eval(target), self.eval(key_expr))
      }
    Slice(_, _, _) => raise @spec.invalid("a slice belongs inside brackets")
    Call(target, args) => {
      let callee = self.eval(target)
      let (pos, named) = self.eval_args(args)
      self.invoke(callee, pos, named)
    }
    Not(e) => Bool(!self.call.truthy(self.eval(e)))
    Neg(e) =>
      match self.eval(e) {
        Int(n) => Int(-n)
        Double(d) => Double(-d)
        Bool(b) => Int(if b { -1 } else { 0 })
        Undefined(name) => raise undefined_use(name)
        v => raise @spec.invalid("bad operand type for unary -: \{v.kind()}")
      }
    Pos(e) =>
      match self.eval(e) {
        Int(_) | Double(_) as v => v
        Bool(b) => Int(if b { 1 } else { 0 })
        Undefined(name) => raise undefined_use(name)
        v => raise @spec.invalid("bad operand type for unary +: \{v.kind()}")
      }
    Binary(And, l, r) => {
      let left = self.eval(l)
      if self.call.truthy(left) {
        self.eval(r)
      } else {
        left
      }
    }
    Binary(Or, l, r) => {
      let left = self.eval(l)
      if self.call.truthy(left) {
        left
      } else {
        self.eval(r)
      }
    }
    Binary(op, l, r) => self.arith(op, self.eval(l), self.eval(r))
    Compare(first, ops) => {
      let mut left = self.eval(first)
      for pair in ops {
        let right = self.eval(pair.1)
        if !self.compare(pair.0, left, right) {
          return Bool(false)
        }
        left = right
      }
      Bool(true)
    }
    Concat(parts) => {
      let buf = StringBuilder()
      let mut markup = false
      let values = parts.map(p => self.eval(p))
      for v in values {
        if v is Markup(_) {
          markup = true
        }
      }
      for v in values {
        match v {
          Markup(s) => buf.write_string(s)
          other => {
            let t = self.call.text(other)
            buf.write_string(if markup { @spec.escape(t) } else { t })
          }
        }
      }
      if markup {
        Markup(buf.to_string())
      } else {
        Text(buf.to_string())
      }
    }
    Cond(c, then, otherwise) =>
      if self.call.truthy(self.eval(c)) {
        self.eval(then)
      } else {
        match otherwise {
          Some(e) => self.eval(e)
          None => Undefined("")
        }
      }
    Filter(input, name, args) => {
      let value = match input {
        Some(e) => self.eval(e)
        None => raise @spec.invalid("a filter needs a value")
      }
      let (pos, named) = self.eval_args(args)
      self.call.filter(name, value, pos, named)
    }
    Test(target, name, args) => {
      let value = self.eval(target)
      let (pos, named) = self.eval_args(args)
      if !named.is_empty() {
        raise @spec.invalid("tests take no named arguments")
      }
      Bool(self.call.check(name, value, pos))
    }
    Attributes(attrs, splats) => {
      let merged = Map([])
      for attr in attrs {
        let value = match attr.value {
          Some(e) => self.eval(e)
          None => Bool(true)
        }
        merge_attr(merged, attr.name, value)
      }
      for splat in splats {
        match self.eval(splat) {
          Dict(fields) =>
            for k, v in fields {
              merge_attr(merged, k, v)
            }
          Undefined(name) => raise undefined_use(name)
          v =>
            raise @spec.invalid("&attributes takes a mapping, not \{v.kind()}")
        }
      }
      Dict(merged)
    }
  }
}

///|
fn Run::eval_opt(
  self : Run,
  expr : @syntax.Expr?,
) -> @spec.Value? raise @spec.Refused {
  match expr {
    Some(e) => Some(self.eval(e))
    None => None
  }
}

///|
fn Run::eval_args(
  self : Run,
  args : Array[@syntax.Arg],
) -> (Array[@spec.Value], Map[String, @spec.Value]) raise @spec.Refused {
  let pos = []
  let named = Map([])
  for arg in args {
    match arg {
      Pos(e) => pos.push(self.eval(e))
      Named(k, e) => named[k] = self.eval(e)
      Spread(e) =>
        for v in self.call.items(self.eval(e)) {
          pos.push(v)
        }
      SpreadNamed(e) =>
        match self.eval(e) {
          Dict(fields) =>
            for k, v in fields {
              named[k] = v
            }
          v =>
            raise @spec.invalid(
              "argument after ** must be a mapping, not \{v.kind()}",
            )
        }
    }
  }
  (pos, named)
}

///|
/// `value.name`: a method of a string, list or mapping, an object's
/// attribute, else the item of that name; missing is undefined.
fn Run::get_attr(
  self : Run,
  value : @spec.Value,
  name : String,
) -> @spec.Value raise @spec.Refused {
  match value {
    Undefined(outer) =>
      match self.call.undefined {
        Chainable => Undefined(outer + "." + name)
        _ => raise undefined_use(outer)
      }
    Object(obj) =>
      match obj.attr(name) {
        Some(v) => v
        None => Undefined(name)
      }
    _ =>
      match @defaults.attr(value, name) {
        Some(m) => m
        None =>
          match value.item(Text(name)) {
            Some(v) => v
            None => Undefined(name)
          }
      }
  }
}

///|
/// `value[key]`: the item, else the attribute of that name; missing is
/// undefined.
fn Run::get_item(
  self : Run,
  value : @spec.Value,
  key : @spec.Value,
) -> @spec.Value raise @spec.Refused {
  match value {
    Undefined(outer) =>
      match self.call.undefined {
        Chainable => Undefined(outer)
        _ => raise undefined_use(outer)
      }
    _ =>
      match value.item(key) {
        Some(v) => v
        None =>
          match key {
            Text(name) => self.get_attr(value, name)
            _ => Undefined(key.to_string())
          }
      }
  }
}

///|
/// Call a value: objects take the call; anything else is refused.
fn Run::invoke(
  self : Run,
  callee : @spec.Value,
  pos : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  match callee {
    Object(obj) => obj.call(self.call, pos, named)
    Undefined(name) => raise undefined_use(name)
    v => raise @spec.invalid("\{v.kind()} is not callable")
  }
}
