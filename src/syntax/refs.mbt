///|
fn extract_template_names(
  expr : Expr,
  out : Array[String],
  seen : Map[String, Bool],
) -> Unit {
  match expr.unwrap_span() {
    Lit(Text(s) | Markup(s)) =>
      if !seen.contains(s) {
        seen[s] = true
        out.push(s)
      }
    List(items) | Tuple(items) =>
      items.each(item => extract_template_names(item, out, seen))
    _ => ()
  }
}

///|
fn walk_refs(
  nodes : Array[Node],
  out : Array[String],
  seen : Map[String, Bool],
) -> Unit {
  for node in nodes {
    match node {
      Spanned(_, inner) => walk_refs([inner], out, seen)
      Extends(e) | Import(e, _, ..) | FromImport(e, _, ..) =>
        extract_template_names(e, out, seen)
      Include(e, block~, ..) => {
        extract_template_names(e, out, seen)
        walk_refs(block, out, seen)
      }
      Stretch(_, body)
      | Comment(body)
      | SetBlock(_, _, body)
      | CallBlock(_, _, body)
      | FilterBlock(_, body)
      | With(_, body)
      | Autoescape(_, body)
      | Show(_, body)
      | Once(_, body)
      | CustomTag(_, _, body) => walk_refs(body, out, seen)
      BlockDef(b) => walk_refs(b.body, out, seen)
      MacroDef(m) => walk_refs(m.body, out, seen)
      Element(el) => walk_refs(el.body, out, seen)
      For(body~, otherwise~, ..) => {
        walk_refs(body, out, seen)
        walk_refs(otherwise, out, seen)
      }
      If(branches, otherwise) => {
        branches.each(b => walk_refs(b.1, out, seen))
        walk_refs(otherwise, out, seen)
      }
      Case(_, arms, otherwise) => {
        arms.each(a => walk_refs(a.1, out, seen))
        walk_refs(otherwise, out, seen)
      }
      _ => ()
    }
  }
}

///|
/// Statically extract all template names referenced by `extends`, `include`,
/// `import`, and `from ... import` string literals in `nodes`.
pub fn referenced_templates(nodes : Array[Node]) -> Array[String] {
  let out : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  walk_refs(nodes, out, seen)
  out
}
