// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn is_string_type(ty : String) -> Bool {
  let t = ty.trim(chars=" ").to_owned()
  t == "String" || t == "StringView"
}

///|
fn is_bool_type(ty : String) -> Bool {
  ty.trim(chars=" ") == "Bool"
}

///|
fn EmitState::is_local(self : EmitState, name : String) -> Bool {
  for i = self.locals.length() - 1; i >= 0; i = i - 1 {
    if self.locals[i].contains(name) {
      return true
    }
  }
  false
}

///|
fn EmitState::local_type(self : EmitState, name : String) -> String? {
  for i = self.locals.length() - 1; i >= 0; i = i - 1 {
    if self.locals[i].get(name) is Some(t) {
      return Some(t)
    }
  }
  None
}

///|
fn EmitState::var_expr(
  self : EmitState,
  name : String,
) -> (String, String) raise {
  if self.is_local(name) {
    return (name, self.local_type(name).unwrap_or("String"))
  }
  match self.fields.get(name) {
    Some(ty) => ("self.\{name}", ty)
    None => fail("unknown field `\{name}` in #pug.template")
  }
}

///|
fn EmitState::expr_to_string(
  self : EmitState,
  expr : @syntax.Expr,
) -> (String, Bool) raise {
  match expr.unwrap_span() {
    Lit(Text(s)) => (qstr(s), false)
    Lit(Markup(s)) => (qstr(s), true)
    Lit(Int(n)) => (qstr(n.to_string()), false)
    Lit(Double(d)) => (qstr(d.to_string()), false)
    Lit(Bool(b)) => (qstr(if b { "True" } else { "False" }), false)
    Lit(Null) => (qstr("None"), false)
    Name(n) => {
      let (code, ty) = self.var_expr(n)
      if is_string_type(ty) {
        (code, false)
      } else {
        ("(\{code}).to_string()", false)
      }
    }
    Attr(base, field) => {
      let (bcode, _) = self.expr_raw(base)
      ("(\{bcode}.\{field}).to_string()", false)
    }
    Filter(Some(inner), name, args) => {
      let (ic, is_safe) = self.expr_to_string(inner)
      match name {
        "safe" => (ic, true)
        "escape" | "e" => ("@spec.escape(\{ic})", true)
        "upper" => ("(\{ic}).to_upper()", is_safe)
        "lower" => ("(\{ic}).to_lower()", is_safe)
        "trim" => ("(\{ic}).trim(chars=\" \\t\\r\\n\").to_owned()", is_safe)
        "length" | "count" => {
          let (raw, _) = self.expr_raw(inner)
          ("(\{raw}).length().to_string()", false)
        }
        "join" => {
          let sep = match args {
            [Pos(e)] => self.expr_to_string(e).0
            _ => qstr("")
          }
          let (raw, _) = self.expr_raw(inner)
          ("(\{raw}).join(\{sep})", false)
        }
        "replace" =>
          match args {
            [Pos(a), Pos(b)] =>
              (
                "(\{ic}).replace_all(old=\{self.expr_to_string(a).0}, new=\{self.expr_to_string(b).0})",
                is_safe,
              )
            _ => fail("filter `replace` expects two arguments")
          }
        other =>
          fail("unsupported compile-time filter `\{other}` in #pug.template")
      }
    }
    Concat(parts) => {
      let pieces : Array[String] = []
      for p in parts {
        pieces.push(self.expr_to_string(p).0)
      }
      ("(\{pieces.join(" + ")})", false)
    }
    Cond(c, t, e) => {
      let cond = self.expr_bool(c)
      let (tc, ts) = self.expr_to_string(t)
      let (ec, es) = match e {
        Some(alt) => self.expr_to_string(alt)
        None => (qstr(""), false)
      }
      ("(if \{cond} { \{tc} } else { \{ec} })", ts && es)
    }
    _ => {
      let (code, ty) = self.expr_raw(expr)
      if is_string_type(ty) {
        (code, false)
      } else {
        ("(\{code}).to_string()", false)
      }
    }
  }
}

///|
fn EmitState::expr_raw(
  self : EmitState,
  expr : @syntax.Expr,
) -> (String, String) raise {
  match expr.unwrap_span() {
    Lit(Int(n)) => ("\{n}", "Int")
    Lit(Double(d)) => ("\{d}", "Double")
    Lit(Bool(b)) => (if b { "true" } else { "false" }, "Bool")
    Lit(Text(s)) | Lit(Markup(s)) => (qstr(s), "String")
    Name(n) => self.var_expr(n)
    Attr(base, field) => {
      let (b, _) = self.expr_raw(base)
      ("\{b}.\{field}", "String")
    }
    Not(inner) => ("!(\{self.expr_bool(inner)})", "Bool")
    Neg(inner) => ("-(\{self.expr_raw(inner).0})", "Int")
    Pos(inner) => (self.expr_raw(inner).0, "Int")
    Binary(op, l, r) => {
      let (lc, lt) = self.expr_raw(l)
      let (rc, _) = self.expr_raw(r)
      let sym = match op {
        Add => "+"
        Sub => "-"
        Mul => "*"
        Div => "/"
        Mod => "%"
        And => "&&"
        Or => "||"
        _ => fail("unsupported binary operator in #pug.template")
      }
      ("(\{lc} \{sym} \{rc})", if op is (And | Or) { "Bool" } else { lt })
    }
    Compare(first, ops) => {
      let (fc, _) = self.expr_raw(first)
      let parts : Array[String] = []
      let mut prev = fc
      for pair in ops {
        let (rc, _) = self.expr_raw(pair.1)
        let sym = match pair.0 {
          Eq => "=="
          Ne => "!="
          Lt => "<"
          Gt => ">"
          Le => "<="
          Ge => ">="
          _ => fail("unsupported comparison operator in #pug.template")
        }
        parts.push("(\{prev} \{sym} \{rc})")
        prev = rc
      }
      (parts.join(" && "), "Bool")
    }
    _ => fail("unsupported expression in #pug.template")
  }
}

///|
fn EmitState::expr_bool(self : EmitState, expr : @syntax.Expr) -> String raise {
  match expr.unwrap_span() {
    Lit(Bool(b)) => if b { "true" } else { "false" }
    Not(inner) => "!(\{self.expr_bool(inner)})"
    Binary(And, l, r) => "(\{self.expr_bool(l)} && \{self.expr_bool(r)})"
    Binary(Or, l, r) => "(\{self.expr_bool(l)} || \{self.expr_bool(r)})"
    Compare(_, _) => self.expr_raw(expr).0
    Name(n) => {
      let (code, ty) = self.var_expr(n)
      if is_bool_type(ty) {
        code
      } else if is_string_type(ty) || ty.has_prefix("Array[") {
        "!(\{code}).is_empty()"
      } else {
        "(\{code}) != 0"
      }
    }
    _ => self.expr_raw(expr).0
  }
}
