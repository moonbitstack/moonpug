///|
/// Evaluate a side-effect-free constant expression at compile time, returning
/// `None` if it depends on runtime context, filters, tests, or calls.
fn eval_const(expr : @syntax.Expr) -> @spec.Value? {
  match expr.unwrap_span() {
    Lit(v) =>
      match v {
        Null | Bool(_) | Int(_) | Double(_) | Text(_) | Markup(_) => Some(v)
        _ => None
      }
    Not(inner) =>
      match eval_const(inner) {
        Some(v) => Some(Bool(!v.truthy()))
        None => None
      }
    Neg(inner) =>
      match eval_const(inner) {
        Some(Int(n)) if n != -9223372036854775807L - 1L => Some(Int(-n))
        Some(Double(d)) => Some(Double(-d))
        _ => None
      }
    Pos(inner) =>
      match eval_const(inner) {
        Some(Int(_) | Double(_) as v) => Some(v)
        _ => None
      }
    Binary(op, l, r) =>
      match (eval_const(l), eval_const(r)) {
        (Some(lv), Some(rv)) =>
          match (op, lv, rv) {
            (Add, Text(a), Text(b)) => Some(Text(a + b))
            (Add, Markup(_), Text(_) | Markup(_)) | (Add, Text(_), Markup(_)) =>
              Some(Markup(lv.markup() + rv.markup()))
            (Add, Int(a), Int(b)) => {
              let sum = a + b
              if !((a >= 0L) == (b >= 0L) && (sum >= 0L) != (a >= 0L)) {
                Some(Int(sum))
              } else {
                None
              }
            }
            (Sub, Int(a), Int(b)) => {
              let diff = a - b
              if !((a >= 0L) != (b >= 0L) && (diff >= 0L) != (a >= 0L)) {
                Some(Int(diff))
              } else {
                None
              }
            }
            (Mul, Int(a), Int(b)) => {
              let prod = a * b
              if a == 0L ||
                (
                  prod / a == b &&
                  !(a == -1L && b == -9223372036854775807L - 1L)
                ) {
                Some(Int(prod))
              } else {
                None
              }
            }
            (And, _, _) => Some(if lv.truthy() { rv } else { lv })
            (Or, _, _) => Some(if lv.truthy() { lv } else { rv })
            _ => None
          }
        _ => None
      }
    Concat(parts) => {
      let values : Array[@spec.Value] = []
      let mut has_markup = false
      for p in parts {
        guard eval_const(p) is Some(v) else { return None }
        if v is Markup(_) {
          has_markup = true
        }
        values.push(v)
      }
      let out = StringBuilder()
      for v in values {
        match v {
          Markup(s) => out.write_string(s)
          other => {
            let s = other.to_string()
            out.write_string(if has_markup { @spec.escape(s) } else { s })
          }
        }
      }
      Some(
        if has_markup {
          Markup(out.to_string())
        } else {
          Text(out.to_string())
        },
      )
    }
    Cond(c, t, e) =>
      match eval_const(c) {
        Some(v) =>
          if v.truthy() {
            eval_const(t)
          } else {
            match e {
              Some(alt) => eval_const(alt)
              None => None
            }
          }
        None => None
      }
    _ => None
  }
}

///|
fn has_structural_directive(nodes : Array[@syntax.Node]) -> Bool {
  for node in nodes {
    match node.unwrap_span() {
      Extends(_) | BlockDef(_) | Yield | Include(_, ..) => return true
      Element(el) => if has_structural_directive(el.body) { return true }
      For(body~, otherwise~, ..) =>
        if has_structural_directive(body) || has_structural_directive(otherwise) {
          return true
        }
      If(branches, otherwise) => {
        for b in branches {
          if has_structural_directive(b.1) {
            return true
          }
        }
        if has_structural_directive(otherwise) {
          return true
        }
      }
      Stretch(_, body)
      | With(_, body)
      | Autoescape(_, body)
      | Show(_, body)
      | Once(_, body)
      | Comment(body) => if has_structural_directive(body) { return true }
      Case(_, arms, otherwise) => {
        for arm in arms {
          if has_structural_directive(arm.1) {
            return true
          }
        }
        if has_structural_directive(otherwise) {
          return true
        }
      }
      _ => ()
    }
  }
  false
}
