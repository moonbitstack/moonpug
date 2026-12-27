///|
/// Python's `urllib.parse.quote` over UTF-8: letters, digits and `_.-~`
/// stay, so does `/` unless `query`; in a query a space becomes `+`.
fn url_quote(text : String, query : Bool) -> String {
  let out = StringBuilder()
  for byte in @utf8.encode(text) {
    let ch = byte.to_int()
    if (ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= '0' && ch <= '9') ||
      ch is ('_' | '.' | '-' | '~') ||
      (!query && ch == '/') {
      out.write_char(ch.unsafe_to_char())
    } else if query && ch == ' ' {
      out.write_char('+')
    } else {
      let hex = ch.to_string(radix=16).to_upper()
      out.write_string("%" + (if hex.length() < 2 { "0" } else { "" }) + hex)
    }
  }
  out.to_string()
}

///|
fn filter_urlencode(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("urlencode", [], args, named))
  let pairs : Array[(@spec.Value, @spec.Value)] = match value {
    Text(_) | Markup(_) | Int(_) | Double(_) | Bool(_) | Null =>
      return Text(url_quote(call.text(value), false))
    Dict(fields) =>
      fields.iter().map(p => (@spec.Value::Text(p.0), p.1)).collect()
    _ => {
      let out = []
      for item in call.items(value) {
        match item {
          Seq([k, v]) | Tuple([k, v]) => out.push((k, v))
          _ =>
            raise @spec.invalid(
              "urlencode wants a mapping or a sequence of pairs",
            )
        }
      }
      out
    }
  }
  let parts = []
  for pair in pairs {
    parts.push(
      url_quote(call.text(pair.0), true) +
      "=" +
      url_quote(call.text(pair.1), true),
    )
  }
  Text(parts.join("&"))
}

///|
fn filter_xmlattr(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("xmlattr", ["autospace"], args, named)
  let fields = match value {
    Dict(fields) => fields
    _ => raise @spec.invalid("xmlattr wants a mapping, not \{value.kind()}")
  }
  let items = []
  for key, item in fields {
    if item is (Null | Undefined(_)) {
      continue
    }
    if key.iter().any(ch => is_space(ch) || ch is ('/' | '>' | '=')) {
      raise @spec.invalid(
        "invalid character in attribute name: \{@spec.repr_text(key)}",
      )
    }
    items.push(@spec.escape(key) + "=\"" + item.markup() + "\"")
  }
  let mut rv = items.join(" ")
  if b.flag("autospace", true) && !rv.is_empty() {
    rv = " " + rv
  }
  if call.autoescape {
    Markup(rv)
  } else {
    Text(rv)
  }
}

///|
fn filter_tojson(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("tojson", ["indent"], args, named)
  let indent = match b.get("indent") {
    Some(Null) | None => None
    Some(_) => Some(b.int("indent", 0))
  }
  ignore(call)
  Markup(
    json_dumps(value, indent)
    .replace_all(old="<", new="\\u003c")
    .replace_all(old=">", new="\\u003e")
    .replace_all(old="&", new="\\u0026")
    .replace_all(old="'", new="\\u0027"),
  )
}

///|
fn filter_pprint(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("pprint", [], args, named))
  ignore(call)
  Text(pformat(value))
}

///|
fn filter_urlize(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind(
    "urlize",
    ["trim_url_limit", "nofollow", "target", "rel", "extra_schemes"],
    args,
    named,
  )
  let limit = match b.get("trim_url_limit") {
    Some(Null) | None => None
    Some(_) => Some(b.int("trim_url_limit", 0))
  }
  let rel_parts : Array[String] = match b.get("rel") {
    Some(Null) | None => []
    Some(v) => py_split_ws(call.text(v))
  }
  if b.flag("nofollow", false) {
    rel_parts.push("nofollow")
  }
  rel_parts.push("noopener")
  let unique = []
  for part in rel_parts {
    if !unique.contains(part) {
      unique.push(part)
    }
  }
  unique.sort_by((a, c) => @spec.code_point_compare(a, c))
  let rel = unique.join(" ")
  let target = match b.get("target") {
    Some(Null) | None => None
    Some(v) => Some(call.text(v))
  }
  let schemes = match b.get("extra_schemes") {
    Some(Null) | None => []
    Some(v) => {
      let out = []
      for s in call.items(v) {
        let scheme = call.text(s)
        if !valid_scheme(scheme) {
          raise @spec.invalid(
            "\{@spec.repr_text(scheme)} is not a valid URI scheme prefix",
          )
        }
        out.push(scheme)
      }
      out
    }
  }
  let rv = urlize(soft(call, value), limit, rel, target, schemes)
  if call.autoescape {
    Markup(rv)
  } else {
    Text(rv)
  }
}

///|
/// `^([\w.+-]{2,}:(/){0,2})$`.
fn valid_scheme(s : String) -> Bool {
  let cs = s.iter().collect()
  let mut i = 0
  while i < cs.length() && (is_word(cs[i]) || cs[i] is ('.' | '+' | '-')) {
    i += 1
  }
  if i < 2 || i >= cs.length() || cs[i] != ':' {
    return false
  }
  let slashes = cs.length() - i - 1
  slashes <= 2 && cs[i + 1:].iter().all(c => c == '/')
}
