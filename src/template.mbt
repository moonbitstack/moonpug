///|
/// A compiled template, ready to render any number of times.
struct Template {
  env : Env
  name : String
  format : Format
  nodes : Array[@syntax.Node]
  raw_nodes : Array[@syntax.Node]
}

///|
/// The name the template was compiled under.
pub fn Template::name(self : Template) -> String {
  self.name
}

///|
fn Template::is_context_aware(self : Template) -> Bool {
  self.format.autoescape &&
  (
    self.format.lang == "html" ||
    self.format.lang == "pug" ||
    self.format.lang == "pg"
  )
}

///|
fn[C : ToJson] context_values(
  name : String,
  context : C,
) -> Map[String, @spec.Value] raise @spec.Refused {
  match @spec.Value::of_json(Json(context)) {
    Dict(fields) => fields
    other =>
      raise Invalid(
        template=name,
        line=0,
        reason="the context must be a mapping, not \{other.kind()}",
      )
  }
}

///|
/// Render with a context of data: a `Json` object, or any value whose
/// `to_json` gives one.
pub fn[C : ToJson] Template::render(
  self : Template,
  context : C,
) -> String raise @spec.Refused {
  self.render_values(context_values(self.name, context))
}

///|
/// Stream rendered output incrementally into `sink`, enforcing `Limits.write`
/// in-loop before emitting overflowing chunks.
pub fn[C : ToJson] Template::render_to(
  self : Template,
  sink : &@spec.RenderSink,
  context : C,
) -> Unit raise @spec.Refused {
  self.render_values_to(sink, context_values(self.name, context))
}

///|
/// Render with values that may hold functions and objects as well as data.
pub fn Template::render_values(
  self : Template,
  values : Map[String, @spec.Value],
) -> String raise @spec.Refused {
  let out = StringBuilder()
  self.render_values_to(out, values)
  out.to_string()
}

///|
/// Stream rendered output with explicit `Value` bindings directly into `sink`.
pub fn Template::render_values_to(
  self : Template,
  sink : &@spec.RenderSink,
  values : Map[String, @spec.Value],
) -> Unit raise @spec.Refused {
  let run = Run::new(
    self.env,
    self.name,
    self.format.autoescape,
    values.copy(),
    sink,
    context_aware=self.is_context_aware(),
  )
  run.scopes[0]["self"] = Object(Blocks::{ run, })
  run.render_chain(self.nodes)
  sink.flush()
}

///|
/// Render only the named `{% block %}` subtree (evaluating top-level `set`,
/// `macro`, `import`, and `extends` bindings first) for HTMX / Islands
/// partial fragment responses.
pub fn[C : ToJson] Template::render_block(
  self : Template,
  block_name : String,
  context : C,
) -> String raise @spec.Refused {
  self.render_block_values(block_name, context_values(self.name, context))
}

///|
/// Stream only the named `{% block %}` subtree directly into `sink`.
pub fn[C : ToJson] Template::render_block_to(
  self : Template,
  sink : &@spec.RenderSink,
  block_name : String,
  context : C,
) -> Unit raise @spec.Refused {
  self.render_block_values_to(
    sink,
    block_name,
    context_values(self.name, context),
  )
}

///|
/// Render only the named `{% block %}` subtree with explicit `Value` bindings.
pub fn Template::render_block_values(
  self : Template,
  block_name : String,
  values : Map[String, @spec.Value],
) -> String raise @spec.Refused {
  let out = StringBuilder()
  self.render_block_values_to(out, block_name, values)
  out.to_string()
}

///|
/// Stream only the named `{% block %}` subtree with explicit `Value` bindings
/// into `sink`.
pub fn Template::render_block_values_to(
  self : Template,
  sink : &@spec.RenderSink,
  block_name : String,
  values : Map[String, @spec.Value],
) -> Unit raise @spec.Refused {
  let run = Run::new(
    self.env,
    self.name,
    self.format.autoescape,
    values.copy(),
    sink,
    context_aware=self.is_context_aware(),
  )
  run.scopes[0]["self"] = Object(Blocks::{ run, })
  run.render_single_block(self.nodes, block_name)
  sink.flush()
}

///|
/// Statically return all external undeclared variable names referenced by this
/// template, excluding `for` loop targets, `set` bindings, `macro` parameters,
/// `with` bindings, imported names, and environment globals.
pub fn Template::undeclared_variables(self : Template) -> Array[String] {
  let globals = self.env.globals.keys().collect()
  @syntax.undeclared_variables(self.raw_nodes, known_globals=globals)
}

///|
/// Statically return all template names referenced by `extends`, `include`,
/// `import`, and `from ... import` string literals in this template.
pub fn Template::referenced_templates(self : Template) -> Array[String] {
  @syntax.referenced_templates(self.raw_nodes)
}

///|
/// Compile and render `source` in one call. `format`, `force`, `delimiters`
/// and `shortcuts` override the settings' own; `load`, `translate` and
/// `cache` are the seams `Env::new` takes.
pub fn[C : ToJson] render(
  source : StringView,
  context : C,
  settings~ : Settings = settings,
  format? : Format,
  force? : Bool,
  delimiters? : Delimiters,
  shortcuts? : Map[String, String],
  host? : Host,
  load? : (String) -> String?,
  translate? : (String, String?, Int32?) -> String?,
  cache? : (String, () -> String raise @spec.Refused) -> String raise @spec.Refused,
) -> String raise @spec.Refused {
  let resolved = Settings::resolve(
    base=settings,
    force?,
    delimiters?,
    shortcuts?,
  )
  let env = Env::new(settings=resolved, load?, translate?, cache?)
  if host is Some(h) {
    env.add_host(host=h)
  }
  env.compile(source, format?).render(context)
}
