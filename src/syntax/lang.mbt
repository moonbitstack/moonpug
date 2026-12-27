///|
/// A language a template or a `{% block lang=… %}` is read in: its name,
/// the other names it answers to, how its brace tags treat whitespace, the
/// reader that turns its source into the tree, and the conversion its
/// output goes through. The three built in are registered the same way a
/// user's own is.
pub(all) struct Lang {
  name : String
  aliases : Array[String]
  options : Options
  read : (String, Reading) -> Array[Node] raise @spec.Refused
  /// What the text a stretch in this language rendered becomes. `None`
  /// writes it as it stands; Markdown gives the converter that turns the
  /// Markdown into HTML.
  finish : ((String, Reading) -> String raise @spec.Refused)?
}

///|
/// Where a reader stands: the language and whether it is forced, the
/// template and the line the source starts on, the brace options in effect,
/// whether raw HTML is allowed through, the indentation syntax's shorthand
/// prefixes, and the languages a block may name.
pub(all) struct Reading {
  lang : Lang
  force : Bool
  template : String
  line : Int32
  options : Options
  /// Whether HTML written by the template's author is written as it is.
  /// Off, a converter escapes it, as a Markdown page leaves `html: false`.
  safe : Bool
  shortcuts : Map[String, String]
  langs : (String) -> Lang?
  tags : (String) -> Bool?
}

///|
/// Whether a block in `inner` is read inside this stretch. A forced stretch
/// reads its own language and, outside HTML, HTML; any other block stays
/// text, markers and all.
pub fn Reading::allows(self : Reading, inner : Lang) -> Bool {
  !self.force ||
  inner.name == self.lang.name ||
  (self.lang.name != "html" && inner.name == "html")
}

///|
/// The reading inside a block starting at `line`: its own language and
/// options, and its own force and safety when it gives them, else the
/// enclosing stretch's. A block in the stretch's own language keeps its
/// options; line prefixes carry through.
pub fn Reading::inside(
  self : Reading,
  lang : Lang,
  force : Bool?,
  safe : Bool?,
  line : Int32,
) -> Reading {
  let options = if lang.name == self.lang.name {
    self.options
  } else {
    {
      ..lang.options,
      line_statement: self.options.line_statement,
      line_comment: self.options.line_comment,
      delimiters: self.options.delimiters,
    }
  }
  {
    ..self,
    lang,
    force: force.unwrap_or(self.force),
    safe: safe.unwrap_or(self.safe),
    line,
    options,
  }
}

///|
/// A block in the language named `name`, read into the tree and spliced
/// where it stands; a reader of a user's own language calls this for the
/// blocks it finds. Its output goes through the enclosing stretch's
/// conversion, so a reader that wants the block converted as its own
/// language wants `Reading::stretch`.
pub fn Reading::block(
  self : Reading,
  source : String,
  name : String,
  force : Bool?,
  line : Int32,
) -> Array[Node] raise @spec.Refused {
  match (self.langs)(name) {
    Some(lang) => read(source, self.inside(lang, force, None, line))
    None => raise Unknown(template=self.template, line~, kind="language", name~)
  }
}

///|
/// A block in the language named `name`, kept whole as one node: what it
/// renders is converted by its own language and, inside a stretch that
/// converts its output too, put back after that conversion.
pub fn Reading::stretch(
  self : Reading,
  source : String,
  name : String,
  force : Bool?,
  safe : Bool?,
  line : Int32,
) -> Node raise @spec.Refused {
  match (self.langs)(name) {
    Some(lang) => {
      let inner = self.inside(lang, force, safe, line)
      Stretch(inner, read(source, inner))
    }
    None => raise Unknown(template=self.template, line~, kind="language", name~)
  }
}

///|
/// A source read in the reading's language.
pub fn read(
  source : String,
  reading : Reading,
) -> Array[Node] raise @spec.Refused {
  (reading.lang.read)(source, reading)
}

///|
/// Brace options with nothing trimmed and no line prefixes.
pub let options : Options = {
  trim_blocks: false,
  lstrip_blocks: false,
  keep_trailing_newline: false,
  line_statement: None,
  line_comment: None,
  delimiters,
}

///|
/// HTML: text with `{{ }}`, `{% %}` and `{# #}`, written as it stands.
pub let html : Lang = {
  name: "html",
  aliases: [],
  options,
  read: read_braces,
  finish: None,
}

///|
/// Markdown: the brace syntax, with a tag on a line of its own leaving no
/// blank line behind; what it renders is then read as Markdown and written
/// as HTML.
pub let markdown : Lang = {
  name: "md",
  aliases: ["markdown"],
  options: {
    ..options,
    trim_blocks: true,
    lstrip_blocks: true,
    keep_trailing_newline: true,
  },
  read: read_braces,
  finish: Some((text, reading) => @moonmd.parse(text).html(safe=reading.safe)),
}

///|
/// Pug: elements by indentation, `<` lines passed through, `{% %}` lines as
/// statements; the HTML it writes is already the page.
pub let pug : Lang = {
  name: "pug",
  aliases: ["pg"],
  options,
  read: read_indent,
  finish: None,
}
