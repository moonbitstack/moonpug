///|
/// Python's `int()` of a value, as Django's `add` and `get_digit` try it.
fn python_int(value : @spec.Value) -> Int64? raise @spec.Refused {
  match value {
    Int(n) => Some(n)
    Bool(b) => Some(if b { 1 } else { 0 })
    Double(d) =>
      if d.is_nan() || d.is_inf() {
        None
      } else {
        Some(truncate_int(d))
      }
    Text(s) | Markup(s) => parse_int(s, 10)
    _ => None
  }
}

///|
fn filter_add(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("add", ["arg"], args, named).need("arg")
  match (python_int(value), python_int(arg)) {
    (Some(a), Some(b)) => return Int(a + b)
    _ => ()
  }
  ignore(call)
  match (value, arg) {
    (Text(a) | Markup(a), Text(b) | Markup(b)) => Text(a + b)
    (Seq(a), Seq(b)) => Seq(a + b)
    (Tuple(a), Tuple(b)) => Tuple(a + b)
    (Int(_) | Double(_) | Bool(_), Int(_) | Double(_) | Bool(_)) =>
      Double(value.number().unwrap() + arg.number().unwrap())
    _ => Text("")
  }
}

///|
fn filter_addslashes(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("addslashes", [], args, named))
  let text = soft(call, value)
    .replace_all(old="\\", new="\\\\")
    .replace_all(old="\"", new="\\\"")
    .replace_all(old="'", new="\\'")
  if value is Markup(_) {
    Markup(text)
  } else {
    Text(text)
  }
}

///|
fn filter_capfirst(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("capfirst", [], args, named))
  let text = soft(call, value)
  let out = match text.iter().head() {
    Some(first) =>
      @moonucd.upper(first.to_string()) +
      text.exact_view(start=first.utf16_len()).to_owned()
    None => text
  }
  if value is Markup(_) {
    Markup(out)
  } else {
    Text(out)
  }
}

///|
fn filter_cut(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = call.text(bind("cut", ["arg"], args, named).need("arg"))
  let out = soft(call, value).replace_all(old=arg, new="")
  match value {
    Markup(_) if arg != ";" => Markup(out)
    _ => Text(out)
  }
}

///|
fn filter_default_if_none(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("default_if_none", ["arg"], args, named).need("arg")
  ignore(call)
  if value is Null {
    arg
  } else {
    value
  }
}

///|
/// What Django's `escapejs` writes for a character, or `None` to keep it.
fn js_escape(ch : Char) -> String? {
  let code = ch.to_int()
  match ch {
    '\\'
    | '\''
    | '"'
    | '>'
    | '<'
    | '&'
    | '='
    | '-'
    | ';'
    | '`'
    | '\u{2028}'
    | '\u{2029}' => ()
    _ => if !(code < 32 || (code >= 0x7F && code < 0xA0)) { return None }
  }
  let hex = "0123456789ABCDEF"
  let digits = StringBuilder()
  for shift in [12, 8, 4, 0] {
    digits.write_char(hex[(code >> shift) & 0xF].to_int().unsafe_to_char())
  }
  Some("\\u" + digits.to_string())
}

///|
fn filter_escapejs(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("escapejs", [], args, named))
  let out = StringBuilder()
  for ch in soft(call, value) {
    match js_escape(ch) {
      Some(e) => out.write_string(e)
      None => out.write_char(ch)
    }
  }
  Markup(out.to_string())
}

///|
fn filter_get_digit(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("get_digit", ["arg"], args, named).need("arg")
  ignore(call)
  guard python_int(arg) is Some(place) && python_int(value) is Some(n) else {
    return value
  }
  if place < 1L {
    return Int(n)
  }
  let digits = n.to_string()
  let at = digits.length() - place.to_int()
  if at < 0 {
    return Int(0)
  }
  let digit = digits[at:at + 1].to_owned()
  Int(parse_int(digit, 10).unwrap_or(0))
}

///|
/// The characters Django's `iri_to_uri` leaves as they are, besides letters,
/// digits and `_.-~`.
let iri_safe : String = "/#%[]=:;$&()+,!?*@'~"

///|
fn filter_iriencode(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("iriencode", [], args, named))
  let hex = "0123456789ABCDEF"
  let out = StringBuilder()
  for byte in @utf8.encode(soft(call, value)) {
    let b = byte.to_int()
    let ch = b.unsafe_to_char()
    if b < 0x80 &&
      (
        ch.is_ascii_alphabetic() ||
        ch.is_ascii_digit() ||
        "_.-~".contains_char(ch) ||
        iri_safe.contains_char(ch)
      ) {
      out.write_char(ch)
    } else {
      out.write_char('%')
      out.write_char(hex[b >> 4].to_int().unsafe_to_char())
      out.write_char(hex[b & 0xF].to_int().unsafe_to_char())
    }
  }
  Text(out.to_string())
}

///|
fn filter_json_script(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("json_script", ["element_id"], args, named)
  let json = json_dumps(value, None, sort=false)
    .replace_all(old=">", new="\\u003E")
    .replace_all(old="<", new="\\u003C")
    .replace_all(old="&", new="\\u0026")
  let id = match b.get("element_id") {
    Some(Null) | None => ""
    Some(Markup(s)) => s
    Some(v) => @spec.escape(call.text(v))
  }
  Markup(
    if id.is_empty() {
      "<script type=\"application/json\">\{json}</script>"
    } else {
      "<script id=\"\{id}\" type=\"application/json\">\{json}</script>"
    },
  )
}

///|
/// Text with `\r\n` and `\r` read as `\n`.
fn normalise_newlines(s : String) -> String {
  s.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
}

///|
/// The text of a value for a filter that builds markup: escaped when
/// escaping is on and the value is not trusted already.
fn markup_input(
  call : @spec.Call,
  value : @spec.Value,
) -> String raise @spec.Refused {
  match value {
    Markup(s) => s
    _ =>
      if call.autoescape {
        @spec.escape(soft(call, value))
      } else {
        soft(call, value)
      }
  }
}

///|
fn filter_linebreaks(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("linebreaks", [], args, named))
  let text = normalise_newlines(soft(call, value))
  let escape = call.autoescape && !(value is Markup(_))
  let paras = []
  let mut start = 0
  let mut i = 0
  while i < text.length() {
    if text.code_unit_at(i) == '\n' &&
      i + 1 < text.length() &&
      text.code_unit_at(i + 1) == '\n' {
      paras.push(text[start:i].to_owned())
      while i < text.length() && text.code_unit_at(i) == '\n' {
        i += 1
      }
      start = i
    } else {
      i += 1
    }
  }
  paras.push(text[start:].to_owned())
  let out = paras.map(p => {
    let body = if escape { @spec.escape(p) } else { p }
    "<p>" + body.replace_all(old="\n", new="<br>") + "</p>"
  })
  Markup(out.join("\n\n"))
}

///|
fn filter_linebreaksbr(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("linebreaksbr", [], args, named))
  let text = normalise_newlines(markup_input(call, value))
  Markup(text.replace_all(old="\n", new="<br>"))
}

///|
fn filter_linenumbers(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("linenumbers", [], args, named))
  let lines = soft(call, value).split("\n").map(l => l.to_owned()).collect()
  let width = lines.length().to_string().length()
  let escape = call.autoescape && !(value is Markup(_))
  let out = lines.mapi((i, line) => {
    let n = (i + 1).to_string()
    let padded = "0000000000"[:(width - n.length()).max(0)].to_owned() + n
    padded + ". " + (if escape { @spec.escape(line) } else { line })
  })
  Markup(out.join("\n"))
}
