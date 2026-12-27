///|
fn justify(
  who : String,
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  left : Bool,
) -> @spec.Value raise @spec.Refused {
  let width = bind(who, ["arg"], args, named).int("arg", 0)
  let text = soft(call, value)
  let length = text.iter().count()
  if length >= width {
    return if value is Markup(_) { Markup(text) } else { Text(text) }
  }
  let pad = " ".repeat(width - length)
  let out = if left { text + pad } else { pad + text }
  if value is Markup(_) {
    Markup(out)
  } else {
    Text(out)
  }
}

///|
fn filter_ljust(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  justify("ljust", call, value, args, named, true)
}

///|
fn filter_rjust(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  justify("rjust", call, value, args, named, false)
}

///|
/// The keypad digit of each letter.
let keypad : String = "22233344455566677778889999"

///|
fn filter_phone2numeric(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("phone2numeric", [], args, named))
  let out = StringBuilder()
  for ch in @moonucd.lower(soft(call, value)) {
    if ch >= 'a' && ch <= 'z' {
      out.write_char(
        keypad[ch.to_int() - 'a'.to_int()].to_int().unsafe_to_char(),
      )
    } else {
      out.write_char(ch)
    }
  }
  if value is Markup(_) {
    Markup(out.to_string())
  } else {
    Text(out.to_string())
  }
}

///|
fn filter_pluralize(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("pluralize", ["arg"], args, named).text(call, "arg", "s")
  let spec = if arg.contains(",") { arg } else { "," + arg }
  let bits = spec.split(",").map(b => b.to_owned()).collect()
  if bits.length() > 2 {
    return Text("")
  }
  let (one, many) = (bits[0], bits[1])
  let count = match value {
    Int(_) | Double(_) | Bool(_) => value.number()
    Text(s) | Markup(s) =>
      match parse_float(s) {
        Some(d) => Some(d)
        None => return Text("")
      }
    Seq(items) | Tuple(items) => Some(items.length().to_double())
    Dict(fields) => Some(fields.length().to_double())
    _ => None
  }
  Text(
    match count {
      Some(n) => if n == 1.0 { one } else { many }
      None => ""
    },
  )
}

///|
fn filter_spaceless(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("spaceless", [], args, named))
  let text = soft(call, value).trim().to_owned()
  let out = StringBuilder()
  let mut i = 0
  while i < text.length() {
    let unit = text.code_unit_at(i)
    out.write_char(unit.to_int().unsafe_to_char())
    i += 1
    if unit == '>' {
      let mut j = i
      while j < text.length() &&
            is_space(text.code_unit_at(j).to_int().unsafe_to_char()) {
        j += 1
      }
      if j > i && j < text.length() && text.code_unit_at(j) == '<' {
        i = j
      }
    }
  }
  match value {
    Markup(_) => Markup(out.to_string())
    _ => Text(out.to_string())
  }
}

///|
fn filter_truncatewords(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("truncatewords", ["arg"], args, named).need("arg")
  let text = soft(call, value)
  guard python_int(arg) is Some(length) else { return Text(text) }
  if length <= 0L {
    return Text("")
  }
  let all = py_split_ws(text)
  if all.length().to_int64() > length {
    let kept = all[:length.to_int()].to_owned().join(" ")
    Text(if kept.has_suffix(" …") { kept } else { kept + " …" })
  } else {
    Text(all.join(" "))
  }
}

///|
/// Django's `_walk_items`: each item with the list that follows it, if one
/// does, as its children.
fn walk_items(
  items : Array[@spec.Value],
) -> Array[(@spec.Value, Array[@spec.Value]?)] {
  let out = []
  let mut i = 0
  while i < items.length() {
    let item = items[i]
    match items.get(i + 1) {
      Some(Seq(children) | Tuple(children)) => {
        out.push((item, Some(children)))
        i += 2
      }
      _ => {
        out.push((item, None))
        i += 1
      }
    }
  }
  out
}

///|
fn filter_unordered_list(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("unordered_list", [], args, named))
  fn format(
    items : Array[@spec.Value],
    tabs : Int32,
  ) -> String raise @spec.Refused {
    let indent = "\t".repeat(tabs)
    let out = []
    for pair in walk_items(items) {
      let (item, children) = pair
      let sublist = match children {
        Some(c) if !c.is_empty() =>
          "\n\{indent}<ul>\n\{format(c, tabs + 1)}\n\{indent}</ul>\n\{indent}"
        _ => ""
      }
      let text = match item {
        Markup(s) => s
        _ =>
          if call.autoescape {
            @spec.escape(item.to_string())
          } else {
            item.to_string()
          }
      }
      out.push("\{indent}<li>\{text}\{sublist}</li>")
    }
    out.join("\n")
  }
  Markup(format(call.items(value), 1))
}

///|
fn filter_yesno(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let arg = bind("yesno", ["arg"], args, named).text(
    call, "arg", "yes,no,maybe",
  )
  let bits = arg.split(",").map(b => b.to_owned()).collect()
  if bits.length() < 2 {
    return value
  }
  let (yes, no, maybe) = if bits.length() == 3 {
    (bits[0], bits[1], bits[2])
  } else {
    (bits[0], bits[1], bits[1])
  }
  Text(
    match value {
      Null => maybe
      _ => if value.truthy() { yes } else { no }
    },
  )
}
