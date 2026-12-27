///|
pub impl ToJson for TemplateFrame with fn to_json(self) {
  let fields : Map[String, Json] = Map([
    ("template", Json::string(self.template)),
    ("line", Json::number(self.line.to_double(), repr=self.line.to_string())),
    (
      "column",
      Json::number(self.column.to_double(), repr=self.column.to_string()),
    ),
  ])
  if !self.label.is_empty() {
    fields["label"] = Json::string(self.label)
  }
  Json::object(fields)
}

///|
pub extend TemplateFrame with ToJson::{to_json}

///|
fn refused_kind(err : Refused) -> String {
  match err.cause() {
    Syntax(..) => "syntax"
    Unknown(..) => "unknown"
    Invalid(..) => "invalid"
    Exceeded(..) => "exceeded"
    Traced(..) => "traced"
  }
}

///|
fn refused_column(err : Refused) -> Int32 {
  match err.cause() {
    Syntax(column~, ..) => column
    _ => 0
  }
}

///|
fn source_line(source : String, line : Int32) -> String? {
  if line <= 0 {
    return None
  }
  let mut cur : Int32 = 1
  for part in source.split("\n") {
    if cur == line {
      let s = part.to_owned()
      return Some(
        if s.has_suffix("\r") {
          s[:s.length() - 1].to_owned()
        } else {
          s
        },
      )
    }
    cur += 1
  }
  None
}

///|
fn write_snippet(
  out : StringBuilder,
  loader : &Loader?,
  template : String,
  line : Int32,
  column : Int32,
) -> Unit {
  guard loader is Some(l) else { return }
  guard template != "" && line > 0 else { return }
  guard l.get_source(template) is Some(src) else { return }
  guard source_line(src.source, line) is Some(text) else { return }
  let num = line.to_string()
  let pad = " ".repeat(num.length())
  out.write_string(" \{pad} |\n")
  out.write_string(" \{num} | \{text}\n")
  let caret_col = if column > 0 {
    column - 1
  } else {
    let mut lead : Int32 = 0
    while lead < text.length() &&
          (text.code_unit_at(lead) == ' ' || text.code_unit_at(lead) == '\t') {
      lead += 1
    }
    lead
  }
  let indent = " ".repeat(caret_col.max(0))
  out.write_string(" \{pad} | \{indent}^\n")
}

///|
/// Format a multi-line human-readable diagnostic with optional source snippet
/// caret highlighting (when `loader` provides template text) and the full
/// cross-template call stack (`extends`, `include`, `macro`).
pub fn Refused::format_diagnostic(self : Refused, loader? : &Loader) -> String {
  let root = self.cause()
  let kind = refused_kind(root)
  let msg = refused_message(root)
  let (template, line) = root.place()
  let col = refused_column(root)
  let out = StringBuilder()
  out.write_string("error[\{kind}]: \{msg}\n")
  if template != "" {
    out.write_string("  --> \{template}")
    if line > 0 {
      out.write_string(":\{line}")
      if col > 0 {
        out.write_string(":\{col}")
      }
    }
    out.write_string("\n")
    write_snippet(out, loader, template, line, col)
  }
  let frames = self.frames()
  if frames.length() > 1 {
    out.write_string("stack trace:\n")
    for i, frame in frames {
      let label = if frame.label.is_empty() {
        if i == 0 {
          "origin"
        } else {
          "caller"
        }
      } else {
        frame.label
      }
      out.write_string("  #\{i} in \{label} at \{frame.template}")
      if frame.line > 0 {
        out.write_string(":\{frame.line}")
        if frame.column > 0 {
          out.write_string(":\{frame.column}")
        }
      }
      out.write_string("\n")
      if i > 0 {
        write_snippet(out, loader, frame.template, frame.line, frame.column)
      }
    }
  }
  out.to_string()
}

///|
pub impl ToJson for Refused with fn to_json(self) {
  let root = self.cause()
  let (template, line) = root.place()
  let col = refused_column(root)
  let fields : Map[String, Json] = Map([
    ("kind", Json::string(refused_kind(root))),
    ("error_class", Json::string(root.error_class().to_string())),
    ("template", Json::string(template)),
    ("line", Json::number(line.to_double(), repr=line.to_string())),
    ("column", Json::number(col.to_double(), repr=col.to_string())),
    ("message", Json::string(refused_message(root))),
    ("frames", Json::array(self.frames().map(f => Json(f)))),
  ])
  match root {
    Syntax(reason~, ..) | Invalid(reason~, ..) =>
      fields["reason"] = Json::string(reason)
    Unknown(kind~, name~, ..) => {
      fields["target_kind"] = Json::string(kind)
      fields["name"] = Json::string(name)
    }
    Exceeded(limit~, got~, ..) => {
      fields["limit"] = Json::number(limit.to_double(), repr=limit.to_string())
      fields["got"] = Json::number(got.to_double(), repr=got.to_string())
    }
    Traced(..) => ()
  }
  Json::object(fields)
}

///|
pub extend Refused with ToJson::{to_json}
