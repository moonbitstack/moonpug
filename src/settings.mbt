///|
/// What a template writes, and so how it reads: the name of its language,
/// whether output is escaped, whether HTML the author wrote is written as
/// it stands, and how whitespace around tags is handled.
#derive(Eq, Debug)
pub(all) struct Format {
  lang : String
  autoescape : Bool
  /// Whether HTML the template's author wrote reaches the page as it
  /// stands. Off, a converter escapes it, the way a Markdown page leaves
  /// `html: false`; `{% block lang=md safe=false %}` turns it off for one
  /// stretch.
  safe : Bool
  trim_blocks : Bool
  lstrip_blocks : Bool
  keep_trailing_newline : Bool
}

///|
pub extend Format with Eq::{equal, not_equal}

///|
pub extend Format with Debug::{to_repr}

///|
pub impl @moonknob.Mergeable for Format with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let k = fn(name : String) -> String {
    if prefix.is_empty() {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    lang: merge.pick(k("lang"), self.lang, Some(other.lang)),
    autoescape: merge.pick(
      k("autoescape"),
      self.autoescape,
      Some(other.autoescape),
    ),
    safe: merge.pick(k("safe"), self.safe, Some(other.safe)),
    trim_blocks: merge.pick(
      k("trim_blocks"),
      self.trim_blocks,
      Some(other.trim_blocks),
    ),
    lstrip_blocks: merge.pick(
      k("lstrip_blocks"),
      self.lstrip_blocks,
      Some(other.lstrip_blocks),
    ),
    keep_trailing_newline: merge.pick(
      k("keep_trailing_newline"),
      self.keep_trailing_newline,
      Some(other.keep_trailing_newline),
    ),
  }
}

///|
/// Resolve a `Format` through `@moonknob.Merge` (`Preset < Base < Flat`).
#callsite(autofill(loc))
pub fn Format::resolve(
  base~ : Format = html,
  lang? : String,
  autoescape? : Bool,
  safe? : Bool,
  trim_blocks? : Bool,
  lstrip_blocks? : Bool,
  keep_trailing_newline? : Bool,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Format] = Ignore,
  loc~ : SourceLoc,
) -> Format {
  let m = @moonknob.Merge::new(wins)
  let merged : Format = {
    lang: m.pick("lang", base.lang, lang),
    autoescape: m.pick("autoescape", base.autoescape, autoescape),
    safe: m.pick("safe", base.safe, safe),
    trim_blocks: m.pick("trim_blocks", base.trim_blocks, trim_blocks),
    lstrip_blocks: m.pick("lstrip_blocks", base.lstrip_blocks, lstrip_blocks),
    keep_trailing_newline: m.pick(
      "keep_trailing_newline",
      base.keep_trailing_newline,
      keep_trailing_newline,
    ),
  }
  m.settle(clash, base, merged, "moonpug: format and arguments", loc~)
}

///|
/// HTML in the brace syntax, escaped.
pub let html : Format = {
  lang: "html",
  autoescape: true,
  safe: true,
  trim_blocks: false,
  lstrip_blocks: false,
  keep_trailing_newline: false,
}

///|
/// Pug, escaped.
pub let pug : Format = { ..html, lang: "pug", }

///|
/// Markdown: the brace syntax, escaped, then read as Markdown and written as
/// HTML; a tag on a line of its own leaves no blank line behind.
pub let markdown : Format = {
  lang: "md",
  autoescape: true,
  safe: true,
  trim_blocks: true,
  lstrip_blocks: true,
  keep_trailing_newline: true,
}

///|
/// Plain text in the brace syntax: nothing escaped.
pub let text : Format = { ..html, autoescape: false, }

///|
/// The format a template's name implies: `.pug` and `.pg` are Pug, `.html`,
/// `.htm`, `.xml`, `.svg` and `.xhtml` are escaped HTML, `.md` and
/// `.markdown` are Markdown and so write HTML, anything else is text.
pub fn format_of(name : String) -> Format {
  let ext = match name.rev_find(".") {
    Some(at) => name[at + 1:].to_lower()
    None => ""
  }
  match ext {
    "pug" | "pg" => pug
    "html" | "htm" | "xml" | "svg" | "xhtml" => html
    "md" | "markdown" => markdown
    _ => text
  }
}

///|
/// Bounds on what one render may do.
#derive(Eq, Debug)
pub(all) struct Limits {
  /// Nested macro calls, includes, extends and recursive loops.
  depth : Int32
  /// The longest sequence `range` builds.
  range : Int32
  /// Characters one buffer may take: the page being written, or a block
  /// captured for a macro, a filter or `set`. Each buffer counts on its own
  /// and the text carried between them is counted where it lands, so the
  /// number is the length of the longest stretch written at once.
  write : Int32
  /// Maximum cumulative loop iterations allowed within one render.
  loop_iters : Int32
  /// Maximum cumulative macro or mixin calls allowed within one render.
  macro_calls : Int32
}

///|
pub extend Limits with Eq::{equal, not_equal}

///|
pub extend Limits with Debug::{to_repr}

///|
pub impl @moonknob.Mergeable for Limits with fn merge_into(
  self,
  other,
  merge,
  prefix,
) {
  let k = fn(name : String) -> String {
    if prefix.is_empty() {
      name
    } else {
      @moonknob.Merge::scoped_name(prefix, name)
    }
  }
  {
    depth: merge.pick(k("depth"), self.depth, Some(other.depth)),
    range: merge.pick(k("range"), self.range, Some(other.range)),
    write: merge.pick(k("write"), self.write, Some(other.write)),
    loop_iters: merge.pick(
      k("loop_iters"),
      self.loop_iters,
      Some(other.loop_iters),
    ),
    macro_calls: merge.pick(
      k("macro_calls"),
      self.macro_calls,
      Some(other.macro_calls),
    ),
  }
}

///|
/// Resolve a `Limits` budget through `@moonknob.Merge` (`Preset < Base < Flat`).
#callsite(autofill(loc))
pub fn Limits::resolve(
  base~ : Limits = limits,
  depth? : Int32,
  range? : Int32,
  write? : Int32,
  loop_iters? : Int32,
  macro_calls? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Limits] = Ignore,
  loc~ : SourceLoc,
) -> Limits {
  let m = @moonknob.Merge::new(wins)
  let merged : Limits = {
    depth: m.pick("depth", base.depth, depth),
    range: m.pick("range", base.range, range),
    write: m.pick("write", base.write, write),
    loop_iters: m.pick("loop_iters", base.loop_iters, loop_iters),
    macro_calls: m.pick("macro_calls", base.macro_calls, macro_calls),
  }
  m.settle(clash, base, merged, "moonpug: limits and arguments", loc~)
}

///|
/// A thousand levels, as Python allows; a hundred thousand items, Jinja's
/// sandbox bound on `range`; eight mebibytes of output, past which a
/// template is looping rather than rendering a page.
pub let limits : Limits = {
  depth: 1000,
  range: 100000,
  write: 8388608,
  loop_iters: 100000,
  macro_calls: 10000,
}

///|
/// Everything an environment is configured with.
pub(all) struct Settings {
  /// The format of a source compiled without a name.
  format : Format
  /// The format of a template from its name.
  formats : (String) -> Format
  /// Whether a template reads only its own language, leaving blocks in
  /// another as text.
  force : Bool
  /// What using an undefined name does.
  undefined : Undefined
  /// A prefix that makes a whole line a statement, as `# for x in y`.
  line_statement : String?
  /// A prefix that makes the rest of a line a comment.
  line_comment : String?
  /// The strings that open and close a tag.
  delimiters : Delimiters
  /// The indentation syntax's shorthand prefixes and the attribute each
  /// one names: `.` writes a class, `#` an id, and a prefix of your own
  /// writes whatever attribute you give it.
  shortcuts : Map[String, String]
  limits : Limits
}

///|
/// Resolve a `Settings` record through `@moonknob.Merge` (`Preset < Base < Flat`).
#callsite(autofill(loc))
pub fn Settings::resolve(
  base~ : Settings = settings,
  format? : Format,
  formats? : (String) -> Format,
  force? : Bool,
  undefined? : Undefined,
  line_statement? : String?,
  line_comment? : String?,
  delimiters? : Delimiters,
  shortcuts? : Map[String, String],
  limits? : Limits,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Settings] = Ignore,
  loc~ : SourceLoc,
) -> Settings {
  let m = @moonknob.Merge::new(wins)
  let resolved_formats = match (wins, formats) {
    (Extra, Some(f)) => f
    _ => base.formats
  }
  let merged : Settings = {
    format: m.pick("format", base.format, format),
    formats: resolved_formats,
    force: m.pick("force", base.force, force),
    undefined: m.pick("undefined", base.undefined, undefined),
    line_statement: m.pick(
      "line_statement",
      base.line_statement,
      line_statement,
    ),
    line_comment: m.pick("line_comment", base.line_comment, line_comment),
    delimiters: m.pick("delimiters", base.delimiters, delimiters),
    shortcuts: m.pick("shortcuts", base.shortcuts, shortcuts),
    limits: m.pick("limits", base.limits, limits),
  }
  m.settle(clash, base, merged, "moonpug: settings and arguments", loc~)
}

///|
/// HTML for an unnamed source, the format by extension for a named one,
/// every language read, undefined names refused, no line prefixes, `{{ }}`
/// for tags, `.` for a class and `#` for an id.
pub let settings : Settings = {
  format: html,
  formats: format_of,
  force: false,
  undefined: Strict,
  line_statement: None,
  line_comment: None,
  delimiters,
  shortcuts: Map([(".", "class"), ("#", "id")]),
  limits,
}
