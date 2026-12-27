///|
/// Where templates come from and what they all see: the settings, the
/// filters, tests and global values, the loader and the seams for
/// translation and caching. Compiled templates are kept per environment.
struct Env {
  settings : Settings
  filters : Map[String, @spec.Filter]
  tests : Map[String, @spec.Test]
  globals : Map[String, @spec.Value]
  mut loader : &@spec.Loader?
  langs : Map[String, Lang]
  tags : Map[String, (Bool, @spec.Tag)]
  mut translate : ((String, String?, Int32?) -> String?)?
  cache : ((String, () -> String raise @spec.Refused) -> String raise @spec.Refused)?
  mut csp_nonce : (() -> String)?
  compiled : Map[String, (String, Template)]
}

///|
/// An environment with the built-in languages, filters, tests and globals.
///
/// `load` turns a template name into its source for `extends`, `include`,
/// `import` and `Env::template`; without it those are refused. `translate`
/// answers gettext and `{% trans %}`: given a message, its context and the
/// plural count, the translation or `None`. `cache` stores what
/// `{% once key %}` renders: given the key and a way to render, the text.
pub fn Env::new(
  settings~ : Settings = settings,
  load? : (String) -> String?,
  loader? : &@spec.Loader,
  translate? : (String, String?, Int32?) -> String?,
  cache? : (String, () -> String raise @spec.Refused) -> String raise @spec.Refused,
) -> Env {
  let active_loader : &@spec.Loader? = match (loader, load) {
    (Some(l), _) => Some(l)
    (None, Some(f)) => Some(@spec.FuncLoader::new(f))
    (None, None) => None
  }
  let env = {
    settings,
    filters: @defaults.filters(),
    tests: @defaults.tests(),
    globals: @defaults.globals(),
    langs: Map([]),
    tags: Map([]),
    loader: active_loader,
    translate,
    cache,
    csp_nonce: None,
    compiled: Map([]),
  }
  for lang in [@syntax.html, @syntax.markdown, @syntax.pug] {
    env.add_lang(lang)
  }
  env
}

///|
/// Register what a template asks of the program around it: an address by
/// name, where its files sit, the token a form carries, and the clock. Each
/// seam that is given becomes a global of the same name; one that is not
/// stays undefined.
pub fn Env::add_host(self : Env, host~ : Host = host) -> Unit {
  for name, value in @defaults.host_globals(host) {
    self.globals[name] = value
  }
  if host.csp_nonce is Some(nonce) {
    self.csp_nonce = Some(nonce)
  }
}

///|
/// Attach an open `Loader` implementation (`MapLoader`, `PrefixLoader`,
/// `ChainLoader`, or custom) to this environment, clearing compiled cache.
pub fn Env::with_loader(self : Env, loader : &@spec.Loader) -> Env {
  self.loader = Some(loader)
  self.compiled.clear()
  self
}

///|
/// Return the currently configured `Loader`, if any, for diagnostics or lookup.
pub fn Env::loader(self : Env) -> &@spec.Loader? {
  self.loader
}

///|
/// Register a language under its name and aliases, replacing any that
/// answer to the same; `Format.lang` and `{% block lang=… %}` find it.
pub fn Env::add_lang(self : Env, lang : Lang) -> Unit {
  self.langs[lang.name] = lang
  for other in lang.aliases {
    self.langs[other] = lang
  }
}

///|
/// Register a filter, replacing any of the same name.
pub fn Env::add_filter(
  self : Env,
  name : String,
  filter : @spec.Filter,
) -> Unit {
  self.filters[name] = filter
}

///|
/// Register a test, replacing any of the same name.
pub fn Env::add_test(self : Env, name : String, test_ : @spec.Test) -> Unit {
  self.tests[name] = test_
}

///|
/// Make a value visible to every template, replacing any of the same name;
/// a function is `Value::func(name, …)`.
pub fn Env::add_global(self : Env, name : String, value : @spec.Value) -> Unit {
  self.globals[name] = value
}

///|
/// Register a DIY custom statement tag `{% name ... %}` (inline by default,
/// or closed by `{% end<name> %}` when `block=true`) across both brace and
/// indentation frontends.
pub fn Env::add_tag(
  self : Env,
  name : String,
  block~ : Bool = false,
  tag : @spec.Tag,
) -> Unit {
  self.tags[name] = (block, tag)
  self.compiled.clear()
}

///|
/// Replaces the dynamic template loader and clears compiled template cache.
pub fn Env::set_loader(self : Env, load : (String) -> String?) -> Unit {
  self.loader = Some(@spec.FuncLoader::new(load))
  self.compiled.clear()
}

///|
pub impl @spec.TemplateEngine for Env with fn render_values(self, name, context) {
  self.template(name).render_values(context)
}

///|
pub impl @spec.TemplateEngine for Env with fn render_source(
  self,
  source,
  context,
) {
  self.compile(source).render_values(context)
}

///|
/// Reports whether a named template is compiled or available from the loader.
pub fn Env::has_template(self : Env, name : String) -> Bool {
  let safe = @spec.sanitize_template_name(name) catch { _ => return false }
  self.compiled.contains(safe) ||
  (match self.loader {
    Some(l) => l.get_source(safe) is Some(_)
    None => false
  })
}

///|
pub impl @spec.TemplateEngine for Env with fn has_template(self, name) {
  self.has_template(name)
}

///|
/// Read a source into a template. A `name` picks the format by its
/// extension and appears in errors; `format` overrides either.
pub fn Env::compile(
  self : Env,
  source : StringView,
  name? : String,
  format? : Format,
) -> Template raise @spec.Refused {
  let chosen = match (format, name) {
    (Some(f), _) => f
    (None, Some(n)) => (self.settings.formats)(n)
    (None, None) => self.settings.format
  }
  let template = name.unwrap_or("<template>")
  let settings = self.settings
  let lang = match self.langs.get(chosen.lang) {
    Some(l) => l
    None => raise Unknown(template~, line=0, kind="language", name=chosen.lang)
  }
  let reading : Reading = {
    lang,
    force: settings.force,
    template,
    line: 1,
    options: {
      trim_blocks: chosen.trim_blocks,
      lstrip_blocks: chosen.lstrip_blocks,
      keep_trailing_newline: chosen.keep_trailing_newline,
      line_statement: settings.line_statement,
      line_comment: settings.line_comment,
      delimiters: settings.delimiters,
    },
    safe: chosen.safe,
    shortcuts: settings.shortcuts,
    langs: n => self.langs.get(n),
    tags: n => self.tags.get(n).map(pair => pair.0),
  }
  let parsed = @syntax.read(source.to_owned(), reading)
  let raw_nodes = [@syntax.Node::Stretch(reading, parsed)]
  let optimized = optimize_nodes(
    parsed,
    chosen.autoescape,
    allow_const_out=lang.finish is None,
  )
  let nodes = [@syntax.Node::Stretch(reading, optimized)]
  { env: self, name: template, format: chosen, nodes, raw_nodes, }
}

///|
/// The template the loader finds under `name`, compiled once and kept.
pub fn Env::template(self : Env, name : String) -> Template raise @spec.Refused {
  match self.find(name) {
    Some(t) => t
    None => raise Unknown(template="", line=0, kind="template", name~)
  }
}

///|
fn Env::find(self : Env, name : String) -> Template? raise @spec.Refused {
  let safe = @spec.sanitize_template_name(name)
  match (self.compiled.get(safe), self.loader) {
    (Some((fp, tpl)), Some(l)) if l.is_up_to_date(safe, fp) => return Some(tpl)
    (Some((_, tpl)), None) => return Some(tpl)
    _ => ()
  }
  match self.loader {
    Some(l) =>
      match l.get_source(safe) {
        Some(src) => {
          let t = self.compile(src.source, name=safe)
          self.compiled[safe] = (src.fingerprint, t)
          Some(t)
        }
        None => None
      }
    None => None
  }
}

///|
fn Env::source_checked(
  self : Env,
  name : String,
) -> String? raise @spec.Refused {
  let safe = @spec.sanitize_template_name(name)
  match self.loader {
    Some(l) => l.get_source(safe).map(s => s.source)
    None => None
  }
}

///|
fn Env::call(self : Env, autoescape : Bool) -> @spec.Call {
  @spec.Call::new(
    autoescape~,
    undefined=self.settings.undefined,
    range=self.settings.limits.range,
    filters=self.filters,
    tests=self.tests,
    translate?=self.translate,
  )
}
