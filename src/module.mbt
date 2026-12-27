///|
/// An included template with the include's block in place of each `yield`;
/// with no `yield`, the block goes at the end of the innermost last element,
/// as Pug places it.
fn apply_yield(
  nodes : Array[@syntax.Node],
  block : Array[@syntax.Node],
) -> Array[@syntax.Node] {
  let found = Ref(false)
  fn swap(ns : Array[@syntax.Node]) -> Array[@syntax.Node] {
    let out = []
    for n in ns {
      match n {
        Spanned(span, inner) => {
          let replaced = swap([inner])
          if replaced.length() == 1 {
            out.push(@syntax.Node::Spanned(span, replaced[0]))
          } else {
            out.append(replaced)
          }
        }
        Yield => {
          found.val = true
          out.append(block)
        }
        Element(el) => out.push(Element({ ..el, body: swap(el.body), }))
        For(target~, iter~, cond~, recursive~, each~, body~, otherwise~) =>
          out.push(
            For(
              target~,
              iter~,
              cond~,
              recursive~,
              each~,
              body=swap(body),
              otherwise=swap(otherwise),
            ),
          )
        If(branches, otherwise) =>
          out.push(If(branches.map(b => (b.0, swap(b.1))), swap(otherwise)))
        BlockDef(b) => out.push(BlockDef({ ..b, body: swap(b.body), }))
        Stretch(reading, body) => out.push(Stretch(reading, swap(body)))
        other => out.push(other)
      }
    }
    out
  }
  let swapped = swap(nodes)
  if found.val {
    return swapped
  }
  fn last(ns : Array[@syntax.Node]) -> Array[@syntax.Node] {
    let out = ns.copy()
    for i = out.length() - 1; i >= 0; i = i - 1 {
      match out[i].unwrap_span() {
        Element(el) if el.body
          .iter()
          .any(n => !(n.unwrap_span() is (Line(_) | Text(_)))) => {
          out[i] = Element({ ..el, body: last(el.body), })
          return out
        }
        For(target~, iter~, cond~, recursive~, each~, body~, otherwise~) if !body.is_empty() => {
          out[i] = For(
            target~,
            iter~,
            cond~,
            recursive~,
            each~,
            body=last(body),
            otherwise~,
          )
          return out
        }
        Line(_) | Text(_) => continue
        Stretch(reading, body) => {
          out[i] = Stretch(reading, last(body))
          return out
        }
        _ => break
      }
    }
    out.append(block)
    out
  }
  last(swapped)
}

///|
/// A template imported as a module: the names its top level defines.
priv struct Module {
  name : String
  fields : Map[String, @spec.Value]
}

///|
impl @spec.Object for Module with fn kind(self) {
  "the template \{self.name}"
}

///|
impl @spec.Object for Module with fn attr(self, name) {
  if name.has_prefix("_") {
    None
  } else {
    self.fields.get(name)
  }
}

///|
impl @spec.Object for Module with fn show(self) {
  "<Template module \{@spec.repr_text(self.name)}>"
}

///|
fn Run::import_module(
  self : Run,
  value : @spec.Value,
  context : Bool,
) -> @spec.Value raise @spec.Refused {
  let template = match self.resolve(value, false) {
    Some(t) => t
    None => raise @spec.unknown("template", value.to_string())
  }
  self.enter()
  defer self.leave()
  let top : Map[String, @spec.Value] = if context {
    self.visible()
  } else {
    Map([])
  }
  let caller_template = self.template
  let caller_line = self.line
  let buf = StringBuilder()
  let module_run = Run::new(
    self.env,
    template.name,
    template.format.autoescape,
    top,
    buf,
    context_aware=template.is_context_aware(),
  )
  let module_run = {
    ..module_run,
    depth: self.depth,
    loop_iters: self.loop_iters,
    macro_calls: self.macro_calls,
  }
  let own : Map[String, @spec.Value] = Map([])
  module_run.scopes.push(own)
  module_run.scopes[0]["self"] = Object(Blocks::{ run: module_run, })
  module_run.render_chain(template.nodes) catch {
    e =>
      raise e.push_frame(
        @spec.TemplateFrame::new(
          caller_template,
          caller_line,
          label="import '\{template.name}'",
        ),
      )
  }
  let fields = Map([])
  for k, v in own {
    if !k.has_prefix("_") {
      fields[k] = v
    }
  }
  Object(Module::{ name: template.name, fields, })
}

///|
/// Execute only top-level setup statements (`set`, `macro`, `import`,
/// `from import`, `extends`) without emitting output, for partial block
/// rendering (`Template::render_block`).
fn Run::eval_setup(
  self : Run,
  nodes : Array[@syntax.Node],
) -> Unit raise @spec.Refused {
  for node in nodes {
    match node {
      Line(n) => self.line = n
      Spanned(span, inner) => {
        self.line = span.line
        self.column = span.col
        self.eval_setup([inner])
      }
      Stretch(_, body) => self.eval_setup(body)
      Set(_, _)
      | SetBlock(_, _, _)
      | MacroDef(_)
      | Import(_, _, ..)
      | FromImport(_, _, ..)
      | Extends(_) => {
        let template = self.template
        let line = self.line
        self.run_node(node) catch {
          e => raise e.at(template, line)
        }
      }
      _ => ()
    }
  }
}

///|
/// File blocks and evaluate top-level setup across the inheritance chain, then
/// render only `block_name` into the active sink.
fn Run::render_single_block(
  self : Run,
  nodes : Array[@syntax.Node],
  block_name : String,
) -> Unit raise @spec.Refused {
  self.file_blocks(nodes, self.template, self.current)
  self.eval_setup(nodes)
  while self.parents.pop() is Some(parent) {
    self.enter()
    let saved_template = self.template
    self.extended = false
    self.template = parent.name
    self.file_blocks(parent.nodes, parent.name, self.current)
    let res : Result[Unit, @spec.Refused] = try {
      self.eval_setup(parent.nodes)
      Ok(())
    } catch {
      e => Err(e)
    }
    self.template = saved_template
    self.leave()
    if res is Err(e) {
      raise e
    }
  }
  self.extended = false
  if !self.blocks.contains(block_name) {
    raise Unknown(template=self.template, line=0, kind="block", name=block_name)
  }
  self.render_block(block_name)
}
