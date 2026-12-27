///|
/// The same kind of text as `like`: safe stays safe.
fn same_kind(like : @spec.Value, text : String) -> @spec.Value {
  match like {
    Markup(_) => Markup(text)
    _ => Text(text)
  }
}

///|
/// Python's `soft_str`: safe text stays as written, anything else prints.
fn soft(call : @spec.Call, value : @spec.Value) -> String raise @spec.Refused {
  call.text(value)
}

///|
fn filter_upper(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("upper", [], args, named))
  same_kind(value, @moonucd.upper(soft(call, value)))
}

///|
fn filter_lower(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("lower", [], args, named))
  same_kind(value, @moonucd.lower(soft(call, value)))
}

///|
fn filter_capitalize(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("capitalize", [], args, named))
  same_kind(value, py_capitalize(soft(call, value)))
}

///|
fn filter_title(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("title", [], args, named))
  same_kind(value, jinja_title(soft(call, value)))
}

///|
fn filter_center(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("center", ["width"], args, named)
  same_kind(value, py_center(soft(call, value), b.int("width", 80)))
}

///|
fn filter_trim(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("trim", ["chars"], args, named)
  let chars = match b.get("chars") {
    Some(Null) | None => None
    Some(v) => Some(call.text(v))
  }
  same_kind(value, py_strip(soft(call, value), chars))
}

///|
fn filter_string(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("string", [], args, named))
  same_kind(value, soft(call, value))
}

///|
fn filter_safe(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("safe", [], args, named))
  Markup(soft(call, value))
}

///|
fn filter_escape(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("escape", [], args, named))
  match value {
    Markup(_) => value
    _ => Markup(@spec.escape(soft(call, value)))
  }
}

///|
fn filter_forceescape(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("forceescape", [], args, named))
  Markup(@spec.escape(soft(call, value)))
}

///|
fn filter_wordcount(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("wordcount", [], args, named))
  Int(words(soft(call, value)).length().to_int64())
}

///|
fn filter_replace(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("replace", ["old", "new", "count"], args, named)
  let old = b.need("old")
  let new = b.need("new")
  let count = b.int("count", -1)
  if !call.autoescape {
    return Text(
      py_replace(soft(call, value), call.text(old), call.text(new), count),
    )
  }
  let markup = old is Markup(_) || (new is Markup(_) && !(value is Markup(_)))
  if markup || value is Markup(_) {
    let base = value.markup()
    Markup(py_replace(base, old.markup(), new.markup(), count))
  } else {
    Text(py_replace(soft(call, value), call.text(old), call.text(new), count))
  }
}

///|
fn filter_truncate(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind(
    "truncate",
    ["length", "killwords", "end", "leeway"],
    args,
    named,
  )
  let s = soft(call, value)
  let length = b.int("length", 255)
  let killwords = b.flag("killwords", false)
  let end = b.text(call, "end", "...")
  let leeway = b.int("leeway", 5)
  let end_len = char_count(end)
  if length < end_len {
    raise @spec.invalid(
      "truncate expects a length of at least \{end_len}, got \{length}",
    )
  }
  if leeway < 0 {
    raise @spec.invalid(
      "truncate expects a leeway of at least 0, got \{leeway}",
    )
  }
  if char_count(s) <= length + leeway {
    return same_kind(value, s)
  }
  let head = chars_slice(s, 0, length - end_len)
  if killwords {
    return same_kind(value, head + end)
  }
  let kept = match head.rev_find(" ") {
    Some(at) => head[:at].to_owned()
    None => head
  }
  same_kind(value, kept + end)
}

///|
fn filter_indent(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("indent", ["width", "first", "blank"], args, named)
  let indention = match b.get("width") {
    Some(Text(w) | Markup(w)) => w
    _ => " ".repeat(b.int("width", 4))
  }
  let first = b.flag("first", false)
  let blank = b.flag("blank", false)
  let s = soft(call, value) + "\n"
  let lines = py_splitlines(s, false)
  let mut rv = if blank {
    lines.join("\n" + indention)
  } else if lines.is_empty() {
    ""
  } else {
    let rest = lines[1:].map(line => {
      if line.is_empty() {
        line
      } else {
        indention + line
      }
    })
    if rest.length() > 0 {
      lines[0] + "\n" + rest.join("\n")
    } else {
      lines[0]
    }
  }
  if first {
    rv = indention + rv
  }
  same_kind(value, rv)
}
