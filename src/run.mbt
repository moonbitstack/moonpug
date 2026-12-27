///|
/// A block definition, the template it came from, and the stretch it was
/// read in, so that a block written in Markdown is read as Markdown wherever
/// the layout that renders it was written.
priv struct Frame {
  block : @syntax.Block
  template : String
  reading : Reading?
}

///|
/// One render in flight: the output sink, the scopes, the block definitions
/// the inheritance chain filed, and where in which template it stands.
priv struct Run {
  env : Env
  mut call : @spec.Call
  mut sink : &@spec.RenderSink
  mut written : Int32
  mut scopes : Array[Map[String, @spec.Value]]
  mut template : String
  mut line : Int32
  mut column : Int32
  mut terse : Bool
  mut xml : Bool
  depth : Ref[Int32]
  loop_iters : Ref[Int32]
  macro_calls : Ref[Int32]
  once : Map[String, String]
  mut blocks : Map[String, Array[Frame]]
  mut braking : Bool
  mut skipping : Bool
  mut extended : Bool
  mut parents : Array[Template]
  /// What the stretches being converted hold back until their conversion is
  /// done, innermost last: a nested stretch's output and the text the
  /// conversion must not touch.
  slots : Array[Array[String]]
  /// Whether the output stands at the start of a line, which is where a
  /// block of another language may be placed without splitting a paragraph.
  mut at_line_start : Bool
  /// The language the output being written is read in.
  mut current : Reading?
  /// Active HTML5 lexical context scanner for context-sensitive escaping.
  mut scanner : HtmlScanner
  /// Whether HTML5 context-sensitive escaping is enabled for the active stretch.
  mut context_aware : Bool
}

///|
fn Run::new(
  env : Env,
  template : String,
  autoescape : Bool,
  context : Map[String, @spec.Value],
  sink : &@spec.RenderSink,
  context_aware~ : Bool = true,
) -> Run {
  {
    env,
    call: env.call(autoescape),
    sink,
    written: 0,
    scopes: [context],
    template,
    line: 1,
    column: 0,
    terse: false,
    xml: false,
    depth: Ref(0),
    loop_iters: Ref(0),
    macro_calls: Ref(0),
    once: Map([]),
    blocks: Map([]),
    braking: false,
    skipping: false,
    extended: false,
    parents: [],
    slots: [],
    at_line_start: true,
    current: None,
    scanner: HtmlScanner::new(),
    context_aware,
  }
}

///|
fn Run::autoescape(self : Run) -> Bool {
  self.call.autoescape
}

///|
fn Run::set_autoescape(self : Run, on : Bool) -> Unit {
  self.call = self.call.escaping(on)
}

///|
/// The value a name has here: innermost scope first, then the globals,
/// else undefined.
fn Run::lookup(self : Run, name : String) -> @spec.Value {
  for i = self.scopes.length() - 1; i >= 0; i = i - 1 {
    match self.scopes[i].get(name) {
      Some(v) => return v
      None => ()
    }
  }
  match self.env.globals.get(name) {
    Some(v) => v
    None => Undefined(name)
  }
}

///|
fn Run::bind(self : Run, name : String, value : @spec.Value) -> Unit {
  self.scopes[self.scopes.length() - 1][name] = value
}

///|
fn Run::push(self : Run, scope : Map[String, @spec.Value]) -> Unit {
  self.scopes.push(scope)
}

///|
fn Run::pop(self : Run) -> Unit {
  ignore(self.scopes.pop())
}

///|
/// Run `body` inside a new scope.
fn Run::scoped(
  self : Run,
  scope : Map[String, @spec.Value],
  body : () -> Unit raise @spec.Refused,
) -> Unit raise @spec.Refused {
  self.push(scope)
  defer self.pop()
  body()
}

///|
/// Every name visible here, innermost winning.
fn Run::visible(self : Run) -> Map[String, @spec.Value] {
  let flat = Map([])
  for scope in self.scopes {
    for k, v in scope {
      flat[k] = v
    }
  }
  flat
}

///|
/// Run `body` with output going to a fresh buffer, and return what it wrote.
/// Each buffer counts what is written into it on its own, so text carried
/// from one buffer to another is counted where it lands, not twice.
fn Run::capture(
  self : Run,
  body : () -> Unit raise @spec.Refused,
) -> String raise @spec.Refused {
  let outer = self.sink
  let written = self.written
  let extended = self.extended
  let at_line_start = self.at_line_start
  let scanner = self.scanner
  let buf = StringBuilder()
  self.sink = buf
  self.written = 0
  self.extended = false
  self.at_line_start = true
  self.scanner = HtmlScanner::new()
  defer {
    self.sink = outer
    self.written = written
    self.extended = extended
    self.at_line_start = at_line_start
    self.scanner = scanner
  }
  body()
  buf.to_string()
}

///|
/// Count one more level of nesting, refused past the bound.
fn Run::enter(self : Run) -> Unit raise @spec.Refused {
  self.depth.val += 1
  let limit = self.env.settings.limits.depth
  if self.depth.val > limit {
    let got = self.depth.val
    self.depth.val -= 1
    raise Exceeded(template="", line=0, limit~, got~)
  }
}

///|
fn Run::leave(self : Run) -> Unit {
  self.depth.val -= 1
}

///|
/// Count one loop iteration, refused immediately past `Limits.loop_iters`.
fn Run::tick_loop(self : Run) -> Unit raise @spec.Refused {
  self.loop_iters.val += 1
  let limit = self.env.settings.limits.loop_iters
  if self.loop_iters.val > limit {
    raise Exceeded(
      template=self.template,
      line=self.line,
      limit~,
      got=self.loop_iters.val,
    )
  }
}

///|
/// Count one macro/mixin invocation, refused immediately past `Limits.macro_calls`.
fn Run::tick_macro(self : Run) -> Unit raise @spec.Refused {
  self.macro_calls.val += 1
  let limit = self.env.settings.limits.macro_calls
  if self.macro_calls.val > limit {
    raise Exceeded(
      template=self.template,
      line=self.line,
      limit~,
      got=self.macro_calls.val,
    )
  }
}

///|
/// Write output directly to the active `RenderSink`, refused immediately past
/// `Limits.write` without allocating the full oversized output.
fn Run::write(self : Run, text : String) -> Unit raise @spec.Refused {
  if text.is_empty() {
    return
  }
  let next = self.written + text.length()
  let limit = self.env.settings.limits.write
  if next > limit {
    raise Exceeded(template=self.template, line=self.line, limit~, got=next)
  }
  self.written = next
  self.sink.write_str(text[:])
  self.at_line_start = text.code_unit_at(text.length() - 1) == '\n'
}

///|
/// Write static template markup, advancing the HTML5 context scanner and
/// auto-injecting CSP `nonce` on `<script>`/`<style>` when configured.
fn Run::write_literal(self : Run, text : String) -> Unit raise @spec.Refused {
  if self.context_aware && self.autoescape() {
    let processed = self.scanner.feed_literal(text, self.env.csp_nonce)
    self.write(processed)
  } else {
    self.write(text)
  }
}

///|
/// Write a value as output: context-sensitively escaped when escaping is on
/// and it is not already safe `Markup`.
fn Run::emit(self : Run, value : @spec.Value) -> Unit raise @spec.Refused {
  match value {
    Markup(s) => {
      if self.context_aware {
        self.scanner.note_dynamic(s)
      }
      self.write(s)
    }
    _ => {
      let text = self.call.text(value)
      if !self.autoescape() {
        self.write(text)
      } else if self.context_aware {
        self.write(self.scanner.escape_dynamic(text))
      } else {
        self.write(@spec.escape(text))
      }
    }
  }
}

///|
/// Text built from rendered output: safe when escaping is on.
fn Run::rendered(self : Run, text : String) -> @spec.Value {
  if self.autoescape() {
    Markup(text)
  } else {
    Text(text)
  }
}
