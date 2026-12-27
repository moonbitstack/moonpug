///|
/// Python's `sorted`: stable, with a comparison that may refuse, and with
/// `reverse` keeping equal items in their original order.
fn sorted(
  items : Array[@spec.Value],
  key : (@spec.Value) -> @spec.Value,
  reverse : Bool,
) -> Array[@spec.Value] raise @spec.Refused {
  let keyed = items.map(item => (key(item), item))
  let n = keyed.length()
  let mut src = keyed
  let mut width = 1
  while width < n {
    let dst = []
    let mut lo = 0
    while lo < n {
      let mid = (lo + width).min(n)
      let hi = (lo + 2 * width).min(n)
      let mut i = lo
      let mut j = mid
      while i < mid && j < hi {
        let order = src[j].0.compare(src[i].0)
        let take_right = if reverse { order > 0 } else { order < 0 }
        if take_right {
          dst.push(src[j])
          j += 1
        } else {
          dst.push(src[i])
          i += 1
        }
      }
      while i < mid {
        dst.push(src[i])
        i += 1
      }
      while j < hi {
        dst.push(src[j])
        j += 1
      }
      lo = hi
    }
    src = dst
    width *= 2
  }
  src.map(pair => pair.1)
}

///|
/// Lowercase a string key, Jinja's `ignore_case`.
fn ignore_case(value : @spec.Value) -> @spec.Value {
  match value {
    Text(s) => Text(@moonucd.lower(s))
    Markup(s) => Markup(@moonucd.lower(s))
    other => other
  }
}

///|
/// The steps of an `attribute=` argument: `a.b.0` splits at dots and a step
/// written in digits indexes.
fn attribute_parts(attribute : @spec.Value) -> Array[@spec.Value] {
  match attribute {
    Null => []
    Text(s) | Markup(s) =>
      s
      .split(".")
      .map(part => {
        let p = part.to_owned()
        if !p.is_empty() && p.iter().all(is_digit) {
          @spec.Value::Int(@string.parse_int64(p) catch { _ => 0L })
        } else {
          Text(p)
        }
      })
      .collect()
    other => [other]
  }
}

///|
/// Jinja's `make_attrgetter`: follow the steps by item lookup, falling back
/// to an undefined value, or to `default` when one is given.
fn attrgetter(
  attribute : @spec.Value,
  lowercase~ : Bool = false,
  default? : @spec.Value,
) -> (@spec.Value) -> @spec.Value {
  let parts = attribute_parts(attribute)
  item => {
    let mut at = item
    for part in parts {
      at = match at.item(part) {
        Some(v) => v
        None => Undefined(part.to_string())
      }
      if default is Some(d) && at is Undefined(_) {
        at = d
      }
    }
    if lowercase {
      ignore_case(at)
    } else {
      at
    }
  }
}

///|
/// Jinja's `make_multi_attrgetter`: several comma-separated attributes,
/// compared as a list.
fn multi_attrgetter(
  attribute : @spec.Value,
  lowercase : Bool,
) -> (@spec.Value) -> @spec.Value {
  let getters = match attribute {
    Text(s) | Markup(s) =>
      s
      .split(",")
      .map(part => attrgetter(Text(part.to_owned()), lowercase~))
      .collect()
    Null => [attrgetter(Null, lowercase~)]
    other => [attrgetter(other, lowercase~)]
  }
  item => Seq(getters.map(get => get(item)))
}

///|
fn list_of(
  call : @spec.Call,
  value : @spec.Value,
) -> Array[@spec.Value] raise @spec.Refused {
  call.items(value)
}

///|
fn filter_batch(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("batch", ["linecount", "fill_with"], args, named)
  let count = b.int("linecount", 0)
  if count <= 0 {
    raise @spec.invalid("batch wants a positive line count")
  }
  let fill = b.get("fill_with")
  let out = []
  let mut row = []
  for item in list_of(call, value) {
    if row.length() == count {
      out.push(@spec.Value::Seq(row))
      row = []
    }
    row.push(item)
  }
  if !row.is_empty() {
    if fill is Some(f) && !(f is Null) {
      while row.length() < count {
        row.push(f)
      }
    }
    out.push(Seq(row))
  }
  Seq(out)
}

///|
fn filter_slice(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("slice", ["slices", "fill_with"], args, named)
  let slices = b.int("slices", 0)
  if slices <= 0 {
    raise @spec.invalid("slice wants a positive number of slices")
  }
  let fill = b.get("fill_with")
  let seq = list_of(call, value)
  let length = seq.length()
  let per = length / slices
  let extra = length % slices
  let mut offset = 0
  let out = []
  for number in 0..<slices {
    let start = offset + number * per
    if number < extra {
      offset += 1
    }
    let end = offset + (number + 1) * per
    let part = seq[start:end].to_owned()
    if fill is Some(f) && !(f is Null) && number >= extra {
      part.push(f)
    }
    out.push(@spec.Value::Seq(part))
  }
  Seq(out)
}

///|
fn filter_dictsort(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("dictsort", ["case_sensitive", "by", "reverse"], args, named)
  let fields = match value {
    Dict(fields) => fields
    _ => raise @spec.invalid("dictsort wants a mapping, not \{value.kind()}")
  }
  let pos = match b.text(call, "by", "key") {
    "key" => 0
    "value" => 1
    _ => raise @spec.invalid("you can only sort by either key or value")
  }
  let case_sensitive = b.flag("case_sensitive", false)
  let pairs = fields
    .iter()
    .map(pair => @spec.Value::Tuple([Text(pair.0), pair.1]))
    .collect()
  let key = fn(pair : @spec.Value) -> @spec.Value {
    match pair {
      Tuple(p) => if case_sensitive { p[pos] } else { ignore_case(p[pos]) }
      other => other
    }
  }
  Seq(sorted(pairs, key, b.flag("reverse", false)))
}

///|
fn filter_sort(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("sort", ["reverse", "case_sensitive", "attribute"], args, named)
  let getter = multi_attrgetter(
    b.get("attribute").unwrap_or(Null),
    !b.flag("case_sensitive", false),
  )
  Seq(
    sorted(list_of(call, value), item => getter(item), b.flag("reverse", false)),
  )
}

///|
fn filter_unique(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("unique", ["case_sensitive", "attribute"], args, named)
  let getter = attrgetter(
    b.get("attribute").unwrap_or(Null),
    lowercase=!b.flag("case_sensitive", false),
  )
  let seen : Array[@spec.Value] = []
  let out = []
  for item in list_of(call, value) {
    let key = getter(item)
    if !seen.contains(key) {
      seen.push(key)
      out.push(item)
    }
  }
  Seq(out)
}

///|
fn min_or_max(
  call : @spec.Call,
  who : String,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  larger : Bool,
) -> @spec.Value raise @spec.Refused {
  let b = bind(who, ["case_sensitive", "attribute"], args, named)
  let items = list_of(call, value)
  if items.is_empty() {
    return Undefined("no aggregated item, the sequence was empty")
  }
  let getter = attrgetter(
    b.get("attribute").unwrap_or(Null),
    lowercase=!b.flag("case_sensitive", false),
  )
  let mut best = items[0]
  let mut best_key = getter(best)
  for item in items[1:] {
    let key = getter(item)
    let order = key.compare(best_key)
    if (larger && order > 0) || (!larger && order < 0) {
      best = item
      best_key = key
    }
  }
  best
}

///|
fn filter_first(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("first", [], args, named))
  match list_of(call, value) {
    [] => Undefined("no first item, the sequence was empty")
    items => items[0]
  }
}

///|
fn filter_last(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("last", [], args, named))
  match list_of(call, value) {
    [] => Undefined("no last item, the sequence was empty")
    items => items[items.length() - 1]
  }
}

///|
fn filter_random(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("random", [], args, named))
  let items = list_of(call, value)
  if items.is_empty() {
    return Undefined("no random item, the sequence was empty")
  }
  let draw = call.draw()
  let seed = (draw.to_int64() * 2654435761L + items.length().to_int64()) %
    4294967296L
  items[(seed % items.length().to_int64()).to_int()]
}
