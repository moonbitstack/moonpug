///|
fn bind_target(target : Target, scope : Map[String, Bool]) -> Unit {
  match target {
    Name(n) => scope[n] = true
    Tuple(items) => items.each(t => bind_target(t, scope))
    Field(_, _) => ()
  }
}

///|
fn visit_target_reads(
  target : Target,
  scopes : Array[Map[String, Bool]],
  free : Map[String, Bool],
) -> Unit {
  match target {
    Field(name, _) => record_free(name, scopes, free)
    Tuple(items) => items.each(t => visit_target_reads(t, scopes, free))
    Name(_) => ()
  }
}

///|
fn is_bound(name : String, scopes : Array[Map[String, Bool]]) -> Bool {
  if name is ("self" | "true" | "false" | "none" | "True" | "False" | "None") {
    return true
  }
  for i = scopes.length() - 1; i >= 0; i = i - 1 {
    if scopes[i].contains(name) {
      return true
    }
  }
  false
}

///|
fn record_free(
  name : String,
  scopes : Array[Map[String, Bool]],
  free : Map[String, Bool],
) -> Unit {
  if !is_bound(name, scopes) {
    free[name] = true
  }
}

///|
fn walk_arg(
  arg : Arg,
  scopes : Array[Map[String, Bool]],
  free : Map[String, Bool],
) -> Unit {
  match arg {
    Pos(e) | Named(_, e) | Spread(e) | SpreadNamed(e) =>
      walk_expr(e, scopes, free)
  }
}

///|
fn walk_expr(
  expr : Expr,
  scopes : Array[Map[String, Bool]],
  free : Map[String, Bool],
) -> Unit {
  match expr {
    Spanned(_, inner) => walk_expr(inner, scopes, free)
    Lit(_) => ()
    Name(n) => record_free(n, scopes, free)
    List(xs) | Tuple(xs) | Concat(xs) =>
      xs.each(x => walk_expr(x, scopes, free))
    Dict(ps) =>
      ps.each(p => {
        walk_expr(p.0, scopes, free)
        walk_expr(p.1, scopes, free)
      })
    Attr(t, _) | Not(t) | Neg(t) | Pos(t) => walk_expr(t, scopes, free)
    Item(t, k) => {
      walk_expr(t, scopes, free)
      walk_expr(k, scopes, free)
    }
    Slice(a, b, c) =>
      [a, b, c].each(o => if o is Some(x) { walk_expr(x, scopes, free) })
    Call(t, args) | Test(t, _, args) => {
      walk_expr(t, scopes, free)
      args.each(a => walk_arg(a, scopes, free))
    }
    Filter(t, _, args) => {
      if t is Some(x) {
        walk_expr(x, scopes, free)
      }
      args.each(a => walk_arg(a, scopes, free))
    }
    Binary(_, l, r) => {
      walk_expr(l, scopes, free)
      walk_expr(r, scopes, free)
    }
    Compare(f, ops) => {
      walk_expr(f, scopes, free)
      ops.each(p => walk_expr(p.1, scopes, free))
    }
    Cond(c, t, e) => {
      walk_expr(c, scopes, free)
      walk_expr(t, scopes, free)
      if e is Some(x) {
        walk_expr(x, scopes, free)
      }
    }
    Attributes(attrs, splats) => {
      attrs.each(a => if a.value is Some(x) { walk_expr(x, scopes, free) })
      splats.each(s => walk_expr(s, scopes, free))
    }
  }
}

///|
fn walk_nodes_vars(
  nodes : Array[Node],
  scopes : Array[Map[String, Bool]],
  free : Map[String, Bool],
) -> Unit {
  for node in nodes {
    match node {
      Spanned(_, inner) => walk_nodes_vars([inner], scopes, free)
      Line(_) | Text(_) | Debug | Break | Continue | Doctype(_) | Yield => ()
      Stretch(_, body) | Comment(body) => walk_nodes_vars(body, scopes, free)
      Out(e) | Raw(e) | Extends(e) | Do(e) => walk_expr(e, scopes, free)
      For(target~, iter~, cond~, body~, otherwise~, ..) => {
        walk_expr(iter, scopes, free)
        let inner : Map[String, Bool] = Map([("loop", true)])
        bind_target(target, inner)
        scopes.push(inner)
        if cond is Some(c) {
          walk_expr(c, scopes, free)
        }
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
        walk_nodes_vars(otherwise, scopes, free)
      }
      If(branches, otherwise) => {
        for b in branches {
          walk_expr(b.0, scopes, free)
          scopes.push(Map([]))
          walk_nodes_vars(b.1, scopes, free)
          ignore(scopes.pop())
        }
        scopes.push(Map([]))
        walk_nodes_vars(otherwise, scopes, free)
        ignore(scopes.pop())
      }
      Set(target, e) => {
        walk_expr(e, scopes, free)
        visit_target_reads(target, scopes, free)
        bind_target(target, scopes[scopes.length() - 1])
      }
      SetBlock(target, filter, body) => {
        if filter is Some(f) {
          walk_expr(f, scopes, free)
        }
        scopes.push(Map([]))
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
        visit_target_reads(target, scopes, free)
        bind_target(target, scopes[scopes.length() - 1])
      }
      MacroDef(m) => {
        scopes[scopes.length() - 1][m.name] = true
        for p in m.params {
          if p.default is Some(d) {
            walk_expr(d, scopes, free)
          }
        }
        let inner : Map[String, Bool] = Map([
          ("varargs", true),
          ("kwargs", true),
          ("caller", true),
        ])
        if m.pug {
          inner["attributes"] = true
          inner["block"] = true
        }
        for p in m.params {
          inner[p.name] = true
        }
        scopes.push(inner)
        walk_nodes_vars(m.body, scopes, free)
        ignore(scopes.pop())
      }
      CallBlock(params, call, body) => {
        walk_expr(call, scopes, free)
        let inner : Map[String, Bool] = Map([
          ("varargs", true),
          ("kwargs", true),
          ("caller", true),
        ])
        for p in params {
          if p.default is Some(d) {
            walk_expr(d, scopes, free)
          }
          inner[p.name] = true
        }
        scopes.push(inner)
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      FilterBlock(chain, body) => {
        walk_expr(chain, scopes, free)
        scopes.push(Map([]))
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      BlockDef(b) => {
        scopes.push(Map([("super", true)]))
        walk_nodes_vars(b.body, scopes, free)
        ignore(scopes.pop())
      }
      Include(e, block~, ..) => {
        walk_expr(e, scopes, free)
        scopes.push(Map([]))
        walk_nodes_vars(block, scopes, free)
        ignore(scopes.pop())
      }
      Import(e, name, ..) => {
        walk_expr(e, scopes, free)
        scopes[scopes.length() - 1][name] = true
      }
      FromImport(e, names, ..) => {
        walk_expr(e, scopes, free)
        for pair in names {
          scopes[scopes.length() - 1][pair.1.unwrap_or(pair.0)] = true
        }
      }
      With(pairs, body) => {
        for p in pairs {
          walk_expr(p.1, scopes, free)
        }
        let inner : Map[String, Bool] = Map([])
        for p in pairs {
          bind_target(p.0, inner)
        }
        scopes.push(inner)
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      Autoescape(e, body) | Show(e, body) => {
        walk_expr(e, scopes, free)
        scopes.push(Map([]))
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      Once(key, body) => {
        if key is Some(k) {
          walk_expr(k, scopes, free)
        }
        scopes.push(Map([]))
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      CustomTag(_, args, body) => {
        args.each(a => walk_arg(a, scopes, free))
        scopes.push(Map([]))
        walk_nodes_vars(body, scopes, free)
        ignore(scopes.pop())
      }
      TransOut(t) => {
        for pair in t.vars {
          walk_expr(pair.1, scopes, free)
        }
        if t.count is Some(c) {
          walk_expr(c, scopes, free)
        }
      }
      Element(el) => {
        walk_expr(el.tag, scopes, free)
        el.attrs.each(a => if a.value is Some(x) { walk_expr(x, scopes, free) })
        el.splats.each(s => walk_expr(s, scopes, free))
        walk_nodes_vars(el.body, scopes, free)
      }
      Case(subj, arms, otherwise) => {
        walk_expr(subj, scopes, free)
        for arm in arms {
          arm.0.each(c => walk_expr(c, scopes, free))
          scopes.push(Map([]))
          walk_nodes_vars(arm.1, scopes, free)
          ignore(scopes.pop())
        }
        scopes.push(Map([]))
        walk_nodes_vars(otherwise, scopes, free)
        ignore(scopes.pop())
      }
    }
  }
}

///|
/// Statically analyze an AST and return all external free variable names,
/// excluding `for` loop targets, `set` bindings, `macro` parameters, `with`
/// bindings, imported names, and `known_globals`.
pub fn undeclared_variables(
  nodes : Array[Node],
  known_globals~ : Array[String] = [],
) -> Array[String] {
  let root : Map[String, Bool] = Map([])
  for g in known_globals {
    root[g] = true
  }
  let scopes : Array[Map[String, Bool]] = [root, Map([])]
  let free : Map[String, Bool] = Map([])
  walk_nodes_vars(nodes, scopes, free)
  let out = free.keys().collect()
  out.sort_by((a, b) => @spec.code_point_compare(a, b))
  out
}
