///|
/// Jinja's `urlize`, over text it escapes first.
fn urlize(
  text : String,
  limit : Int32?,
  rel : String,
  target : String?,
  schemes : Array[String],
) -> String {
  let trim = fn(x : String) {
    match limit {
      Some(n) if char_count(x) > n => chars_slice(x, 0, n) + "..."
      _ => x
    }
  }
  let rel_attr = if rel.is_empty() {
    ""
  } else {
    " rel=\"" + @spec.escape(rel) + "\""
  }
  let target_attr = match target {
    Some(t) if !t.is_empty() => " target=\"" + @spec.escape(t) + "\""
    _ => ""
  }
  let out = StringBuilder()
  for word in split_keeping_space(@spec.escape(text)) {
    if word.iter().head().map(is_space).unwrap_or(true) {
      out.write_string(word)
      continue
    }
    let mut middle = word
    let mut head = ""
    for ;; {
      if middle.has_prefix("(") || middle.has_prefix("<") {
        head = head + middle[:1].to_owned()
        middle = middle[1:].to_owned()
      } else if middle.has_prefix("&lt;") {
        head = head + "&lt;"
        middle = middle[4:].to_owned()
      } else {
        break
      }
    }
    let mut tail = ""
    for ;; {
      if middle.has_suffix("&gt;") {
        tail = "&gt;" + tail
        middle = middle[:middle.length() - 4].to_owned()
      } else if middle.length() > 0 &&
        middle[middle.length() - 1] is (')' | '>' | '.' | ',' | '\n') {
        tail = middle[middle.length() - 1:].to_owned() + tail
        middle = middle[:middle.length() - 1].to_owned()
      } else {
        break
      }
    }
    for pair in [("(", ")"), ("<", ">"), ("&lt;", "&gt;")] {
      let (open, close) = pair
      let opens = count_of(middle, open)
      if opens <= count_of(middle, close) {
        continue
      }
      for _ in 0..<opens.min(count_of(tail, close)) {
        let end = tail.find(close).unwrap() + close.length()
        middle = middle + tail[:end].to_owned()
        tail = tail[end:].to_owned()
      }
    }
    if http_match(middle) {
      let href = if middle.to_lower().has_prefix("https://") ||
        middle.to_lower().has_prefix("http://") {
        middle
      } else {
        "https://" + middle
      }
      middle = "<a href=\"\{href}\"\{rel_attr}\{target_attr}>\{trim(middle)}</a>"
    } else if middle.has_prefix("mailto:") && email_match(middle[7:].to_owned()) {
      middle = "<a href=\"\{middle}\">\{middle[7:]}</a>"
    } else if middle.contains("@") &&
      !middle.has_prefix("www.") &&
      !middle.has_prefix("@") &&
      !middle.contains(":") &&
      email_match(middle) {
      middle = "<a href=\"mailto:\{middle}\">\{middle}</a>"
    } else {
      for scheme in schemes {
        if middle != scheme && middle.has_prefix(scheme) {
          middle = "<a href=\"\{middle}\"\{rel_attr}\{target_attr}>\{middle}</a>"
        }
      }
    }
    out.write_string(head + middle + tail)
  }
  out.to_string()
}

///|
fn count_of(s : String, part : String) -> Int32 {
  let mut n = 0
  let mut rest = s[:]
  while rest.find(part) is Some(at) {
    n += 1
    rest = rest[at + part.length():]
  }
  n
}

///|
/// `re.split(r"(\s+)", text)`: words and the whitespace between them.
fn split_keeping_space(text : String) -> Array[String] {
  let out = []
  let current = StringBuilder()
  let mut in_space = false
  for ch in text {
    let space = is_space(ch)
    if space != in_space && !current.is_empty() {
      out.push(current.to_string())
      current.reset()
    }
    in_space = space
    current.write_char(ch)
  }
  if !current.is_empty() {
    out.push(current.to_string())
  }
  out
}

///|
/// The rest of a URL after its host: an optional port of one to five digits,
/// then optionally a path, query or fragment.
fn url_rest(cs : Array[Char], at : Int32) -> Bool {
  let mut i = at
  if i < cs.length() && cs[i] == ':' {
    let start = i + 1
    i = start
    while i < cs.length() && cs[i].is_ascii_digit() {
      i += 1
    }
    if i == start || i - start > 5 {
      return false
    }
  }
  i == cs.length() || cs[i] is ('/' | '?' | '#')
}

///|
/// Jinja's `_http_re`.
fn http_match(s : String) -> Bool {
  let cs = s.iter().collect()
  let lower = s.to_lower()
  let scheme = if lower.has_prefix("https://") {
    8
  } else if lower.has_prefix("http://") {
    7
  } else {
    0
  }
  let mut end = 0
  while end < cs.length() && !(cs[end] is (':' | '/' | '?' | '#')) {
    end += 1
  }
  if scheme > 0 && cs.length() > scheme && cs[scheme] == '[' {
    match first_index(cs[scheme:], c => c == ']') {
      Some(at) =>
        if ipv6(cs[scheme + 1:scheme + at].to_owned()) &&
          url_rest(cs, scheme + at + 1) {
          return true
        }
      None => ()
    }
  }
  let mut host_end = scheme
  while host_end < cs.length() && !(cs[host_end] is (':' | '/' | '?' | '#')) {
    host_end += 1
  }
  if scheme > 0 &&
    ipv4(cs[scheme:host_end].to_owned()) &&
    url_rest(cs, host_end) {
    return true
  }
  let www = scheme == 0 && lower.has_prefix("www.")
  if scheme > 0 || www {
    let start = if www { 4 } else { scheme }
    let labels = String::from_array(cs[start:host_end])
      .split(".")
      .map(l => l.to_owned())
      .collect()
    if url_rest(cs, host_end) && labels.length() >= 1 {
      let tld = labels[labels.length() - 1]
      let ok_labels = labels[:labels.length() - 1]
        .iter()
        .all(l => {
          !l.is_empty() && l.iter().all(c => is_word(c) || c is ('%' | '-'))
        })
      let tl = tld.iter().collect()
      let ok_tld = (
          tl.length() >= 2 &&
          tl.length() <= 63 &&
          tl.iter().all(c => c.is_ascii_alphabetic())
        ) ||
        (
          tld.to_lower().has_prefix("xn--") &&
          tl.length() >= 6 &&
          tl.length() <= 63 &&
          tl[4:].iter().all(c => is_word(c) || c == '%')
        )
      if ok_labels && ok_tld {
        return true
      }
    }
  }
  if scheme == 0 {
    let labels = String::from_array(cs[:end])
      .split(".")
      .map(l => l.to_owned())
      .collect()
    if labels.length() >= 2 && url_rest(cs, end) {
      let tld = labels[labels.length() - 1].to_lower()
      let ok = ["com", "net", "int", "edu", "gov", "org", "info", "mil"].contains(
          tld,
        ) &&
        labels[:labels.length() - 1]
        .iter()
        .all(l => {
          let n = char_count(l)
          n >= 2 && n <= 63 && l.iter().all(c => is_word(c) || c is ('%' | '-'))
        })
      if ok {
        return true
      }
    }
  }
  false
}

///|
fn ipv4(cs : Array[Char]) -> Bool {
  let parts = String::from_array(cs).split(".").collect()
  parts.length() == 4 &&
  parts
  .iter()
  .all(p => {
    p.length() >= 1 && p.length() <= 3 && p.iter().all(c => c.is_ascii_digit())
  })
}

///|
/// `([\da-f]{0,4}:){2}([\da-f]{0,4}:?){1,6}`, case-insensitive: two groups
/// ending in a colon, then the rest cut into at most six groups of up to
/// four hex digits, each with an optional colon.
fn ipv6(cs : Array[Char]) -> Bool {
  if !cs.iter().all(c => c.is_ascii_hexdigit() || c == ':') {
    return false
  }
  let mut i = 0
  for _ in 0..<2 {
    let start = i
    while i < cs.length() && i - start < 4 && cs[i].is_ascii_hexdigit() {
      i += 1
    }
    if i >= cs.length() || cs[i] != ':' {
      return false
    }
    i += 1
  }
  let pieces = String::from_array(cs[i:])
    .split(":")
    .map(p => p.length())
    .collect()
  let mut groups = 0
  for k, len in pieces {
    let last = k == pieces.length() - 1
    groups += if last { (len + 3) / 4 } else { ((len + 3) / 4).max(1) }
  }
  groups <= 6
}

///|
/// Jinja's `_email_re`: `^\S+@\w[\w.-]*\.\w+$`.
fn email_match(s : String) -> Bool {
  let cs = s.iter().collect()
  for at = cs.length() - 1; at >= 1; at = at - 1 {
    if cs[at] != '@' {
      continue
    }
    if cs[:at].iter().any(is_space) {
      continue
    }
    let domain = cs[at + 1:].to_owned()
    if domain.length() < 3 || !is_word(domain[0]) {
      continue
    }
    if !domain.iter().all(c => is_word(c) || c is ('.' | '-')) {
      continue
    }
    match last_index(domain[:], c => c == '.') {
      Some(dot) if dot >= 1 &&
        dot < domain.length() - 1 &&
        domain[dot + 1:].iter().all(is_word) => return true
      _ => ()
    }
  }
  false
}
