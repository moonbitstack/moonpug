// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn qstr(s : String) -> String {
  @quote.string(s).to_string()
}

///|
fn resolve_format(
  format_name : String?,
  path : String?,
) -> @moonpug.Format raise {
  match format_name {
    Some("html") => @moonpug.html
    Some("pug") | Some("pg") => @moonpug.pug
    Some("md") | Some("markdown") => @moonpug.markdown
    Some("text") => @moonpug.text
    Some(other) => fail("unknown #pug.template format `\{other}`")
    None =>
      match path {
        Some(p) => @moonpug.format_of(p)
        None => @moonpug.html
      }
  }
}

///|
fn lang_of(format : @moonpug.Format) -> @syntax.Lang {
  match format.lang {
    "pug" | "pg" => @syntax.pug
    "md" | "markdown" => @syntax.markdown
    _ => @syntax.html
  }
}

///|
fn parse_template_nodes(
  source : String,
  name : String,
  format : @moonpug.Format,
) -> Array[@syntax.Node] raise {
  ignore(@moonpug.Env::new().compile(source, name~, format~))
  let lang = lang_of(format)
  let reading : @syntax.Reading = {
    lang,
    force: false,
    template: name,
    line: 1,
    options: {
      trim_blocks: format.trim_blocks,
      lstrip_blocks: format.lstrip_blocks,
      keep_trailing_newline: format.keep_trailing_newline,
      line_statement: None,
      line_comment: None,
      delimiters: @syntax.delimiters,
    },
    safe: format.safe,
    shortcuts: Map([(".", "class"), ("#", "id")]),
    langs: n => {
      match n {
        "html" => Some(@syntax.html)
        "pug" | "pg" => Some(@syntax.pug)
        "md" | "markdown" => Some(@syntax.markdown)
        _ => None
      }
    },
    tags: _ => None,
  }
  @syntax.read(source, reading)
}

///|
fn is_url_attr_name(name : String) -> Bool {
  match name.to_lower() {
    "href"
    | "src"
    | "action"
    | "formaction"
    | "xlink:href"
    | "poster"
    | "cite"
    | "data"
    | "background" => true
    _ => false
  }
}

///|
fn static_context_after(text : String, current : String) -> String {
  let lower = text.to_lower()
  if lower.contains("<script") && !lower.contains("</script>") {
    return "JsLiteral"
  }
  if lower.contains("</script>") {
    return "HtmlText"
  }
  if lower.contains("<style") && !lower.contains("</style>") {
    return "CssValue"
  }
  if lower.contains("</style>") {
    return "HtmlText"
  }
  let trimmed = lower.trim_end(chars=" \t")
  if trimmed.has_suffix("href=\"") ||
    trimmed.has_suffix("href='") ||
    trimmed.has_suffix("src=\"") ||
    trimmed.has_suffix("src='") ||
    trimmed.has_suffix("action=\"") ||
    trimmed.has_suffix("action='") {
    return "UrlHrefSrc"
  }
  if trimmed.has_suffix("style=\"") || trimmed.has_suffix("style='") {
    return "CssValue"
  }
  if trimmed.has_suffix("=\"") || trimmed.has_suffix("='") {
    return "HtmlAttrQuoted"
  }
  if trimmed.has_suffix("=") {
    return "HtmlAttrUnquoted"
  }
  if current != "HtmlText" &&
    (text.contains("\"") || text.contains("'") || text.contains(">")) {
    return "HtmlText"
  }
  current
}

///|
priv struct EmitState {
  fields : Map[String, String]
  locals : Array[Map[String, String]]
  autoescape : Bool
  mut ctx : String
  lines : Array[String]
}

///|
fn EmitState::emit_nodes(
  self : EmitState,
  nodes : Array[@syntax.Node],
  indent : String,
) -> Unit raise {
  for node in nodes {
    match node.unwrap_span() {
      Line(_) => ()
      Stretch(_, body) => self.emit_nodes(body, indent)
      Text(s) =>
        if !s.is_empty() {
          self.ctx = static_context_after(s, self.ctx)
          self.lines.push("\{indent}sink.write_str(\{qstr(s)}[:])")
        }
      Out(e) => {
        let (code, safe) = self.expr_to_string(e)
        if safe || !self.autoescape {
          self.lines.push("\{indent}sink.write_str((\{code})[:])")
        } else {
          let ctx_name = self.ctx
          self.lines.push(
            "\{indent}sink.write_str(@spec.escape_in_context(\{code}, @spec.EscapeContext::\{ctx_name})[:])",
          )
        }
      }
      Raw(e) => {
        let (code, _) = self.expr_to_string(e)
        self.lines.push("\{indent}sink.write_str((\{code})[:])")
      }
      If(branches, otherwise) => {
        for idx, br in branches {
          let kw = if idx == 0 { "if" } else { "} else if" }
          self.lines.push("\{indent}\{kw} \{self.expr_bool(br.0)} {")
          self.emit_nodes(br.1, indent + "  ")
        }
        if !otherwise.is_empty() {
          self.lines.push("\{indent}} else {")
          self.emit_nodes(otherwise, indent + "  ")
        }
        self.lines.push("\{indent}}")
      }
      For(target~, iter~, body~, otherwise~, ..) => {
        guard target is Name(v) else {
          fail("#pug.template `for` target must be a simple identifier")
        }
        let (it_code, it_ty) = self.expr_raw(iter)
        let elem_ty = match @gen.type_args(it_ty) {
          Some((_, [inner])) => inner
          _ => "String"
        }
        if !otherwise.is_empty() {
          self.lines.push("\{indent}if (\{it_code}).is_empty() {")
          self.emit_nodes(otherwise, indent + "  ")
          self.lines.push("\{indent}} else {")
        }
        let pad = if otherwise.is_empty() { indent } else { indent + "  " }
        self.lines.push("\{pad}for \{v} in \{it_code} {")
        self.locals.push(Map([(v, elem_ty)]))
        self.emit_nodes(body, pad + "  ")
        ignore(self.locals.pop())
        self.lines.push("\{pad}}")
        if !otherwise.is_empty() {
          self.lines.push("\{indent}}")
        }
      }
      Set(Name(v), e) => {
        let (code, ty) = self.expr_raw(e)
        self.lines.push("\{indent}let \{v} = \{code}")
        self.locals[self.locals.length() - 1][v] = ty
      }
      Doctype(_) =>
        self.lines.push("\{indent}sink.write_str(\"<!DOCTYPE html>\"[:])")
      Comment(body) => {
        self.lines.push("\{indent}sink.write_str(\"<!--\"[:])")
        self.emit_nodes(body, indent)
        self.lines.push("\{indent}sink.write_str(\"-->\"[:])")
      }
      Element(el) => self.emit_element(el, indent)
      _ => fail("unsupported template statement in #pug.template")
    }
  }
}

///|
fn EmitState::emit_element(
  self : EmitState,
  el : @syntax.Element,
  indent : String,
) -> Unit raise {
  let (tag_code, _) = self.expr_to_string(el.tag)
  let static_tag = match el.tag.unwrap_span() {
    Lit(Text(t)) => Some(t)
    _ => None
  }
  match static_tag {
    Some(t) => self.lines.push("\{indent}sink.write_str(\{qstr("<" + t)}[:])")
    None => {
      self.lines.push("\{indent}sink.write_str(\"<\"[:])")
      self.lines.push("\{indent}sink.write_str((\{tag_code})[:])")
    }
  }
  let classes : Array[String] = []
  let others : Array[@syntax.Attr] = []
  for attr in el.attrs {
    if attr.name == "class" {
      if attr.value is Some(v) {
        classes.push(self.expr_to_string(v).0)
      }
    } else {
      others.push(attr)
    }
  }
  if !classes.is_empty() {
    self.lines.push("\{indent}sink.write_str(\" class=\\\"\"[:])")
    for idx, c in classes {
      if idx > 0 {
        self.lines.push("\{indent}sink.write_str(\" \"[:])")
      }
      self.lines.push("\{indent}sink.write_str(@spec.escape(\{c})[:])")
    }
    self.lines.push("\{indent}sink.write_str(\"\\\"\"[:])")
  }
  for attr in others {
    match attr.value {
      None =>
        self.lines.push(
          "\{indent}sink.write_str(\{qstr(" " + attr.name + "=\"" + attr.name + "\"")}[:])",
        )
      Some(v) => {
        let (vc, safe) = self.expr_to_string(v)
        let prefix = " " + attr.name + "=\""
        self.lines.push("\{indent}sink.write_str(\{qstr(prefix)}[:])")
        if attr.escape && self.autoescape && !safe {
          let ctx = if is_url_attr_name(attr.name) {
            "UrlHrefSrc"
          } else if attr.name.to_lower() == "style" {
            "CssValue"
          } else {
            "HtmlAttrQuoted"
          }
          self.lines.push(
            "\{indent}sink.write_str(@spec.escape_in_context(\{vc}, @spec.EscapeContext::\{ctx})[:])",
          )
        } else {
          self.lines.push("\{indent}sink.write_str((\{vc})[:])")
        }
        self.lines.push("\{indent}sink.write_str(\"\\\"\"[:])")
      }
    }
  }
  if el.self_close {
    self.lines.push("\{indent}sink.write_str(\"/>\"[:])")
    return
  }
  self.lines.push("\{indent}sink.write_str(\">\"[:])")
  self.emit_nodes(el.body, indent)
  match static_tag {
    Some(t) =>
      self.lines.push("\{indent}sink.write_str(\{qstr("</" + t + ">")}[:])")
    None => {
      self.lines.push("\{indent}sink.write_str(\"</\"[:])")
      self.lines.push("\{indent}sink.write_str((\{tag_code})[:])")
      self.lines.push("\{indent}sink.write_str(\">\"[:])")
    }
  }
}

///|
fn emit_template(
  files : Map[String, String],
  name : String,
  fields : Array[@gen.Field],
  public : Bool,
  args : @attr.Args,
  file : String,
) -> String raise {
  let path = args.str("path")
  let source = match (args.str("source"), path) {
    (Some(s), _) => s
    (None, Some(p)) =>
      match files.get(p) {
        Some(s) => s
        None =>
          fail("\{file}: #pug.template(path=\{qstr(p)}) could not read file")
      }
    (None, None) =>
      fail(
        "\{file}: #pug.template on `\{name}` requires `source=\"...\"` or `path=\"...\"`",
      )
  }
  let format = resolve_format(args.str("format"), path)
  let tpl_name = path.unwrap_or(name)
  let nodes = parse_template_nodes(source, tpl_name, format)
  let field_map : Map[String, String] = Map([])
  for f in fields {
    field_map[f.name] = f.ty
  }
  let undeclared = @syntax.undeclared_variables(nodes)
  for v in undeclared {
    if !field_map.contains(v) {
      let known = fields.map(f => f.name).join(", ")
      fail(
        "\{file}: #pug.template on `\{name}` references unknown field `\{v}` (declared: [\{known}])",
      )
    }
  }
  let state : EmitState = {
    fields: field_map,
    locals: [Map([])],
    autoescape: format.autoescape,
    ctx: if format.autoescape {
      "HtmlText"
    } else {
      "RawText"
    },
    lines: [],
  }
  state.emit_nodes(nodes, "  ")
  state.lines.push("  sink.flush()")
  let vis = if public { "pub " } else { "" }
  let body = state.lines.join("\n")
  (
    $|\{vis}fn \{name}::render_to(self : \{name}, sink : &@spec.RenderSink) -> Unit raise @spec.Refused {
    $|\{body}
    $|}
    $|
    $|\{vis}fn \{name}::render(self : \{name}) -> String raise @spec.Refused {
    $|  let buf = StringBuilder()
    $|  self.render_to(buf)
    $|  buf.to_string()
    $|}
  )
}
