///|
fn filter_length(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("length", [], args, named))
  let n = match value {
    Text(s) | Markup(s) => char_count(s)
    Seq(items) | Tuple(items) => items.length()
    Dict(fields) => fields.length()
    Undefined(name) =>
      if call.refuses(name) {
        raise @spec.unknown("name", name)
      } else {
        0
      }
    Object(obj) =>
      match obj.items() {
        Some(items) => items.length()
        None => raise @spec.invalid("\{obj.kind()} has no length")
      }
    _ => raise @spec.invalid("\{value.kind()} has no length")
  }
  Int(n.to_int64())
}

///|
fn filter_list(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("list", [], args, named))
  Seq(list_of(call, value))
}

///|
fn filter_items(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("items", [], args, named))
  match value {
    Undefined(name) =>
      if call.refuses(name) {
        raise @spec.unknown("name", name)
      } else {
        Seq([])
      }
    Dict(fields) =>
      Seq(
        fields
        .iter()
        .map(pair => @spec.Value::Tuple([Text(pair.0), pair.1]))
        .collect(),
      )
    _ => raise @spec.invalid("items can only get item pairs from a mapping")
  }
}

///|
fn filter_reverse(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  ignore(bind("reverse", [], args, named))
  match value {
    Text(s) => Text(String::from_array(s.iter().collect().rev()))
    Markup(s) => Markup(String::from_array(s.iter().collect().rev()))
    _ => Seq(list_of(call, value).rev())
  }
}

///|
fn filter_join(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("join", ["d", "attribute"], args, named)
  let mut items = list_of(call, value)
  match b.get("attribute") {
    Some(attr) if !(attr is Null) => {
      let get = attrgetter(attr)
      items = items.map(get)
    }
    _ => ()
  }
  let sep = b.get("d").unwrap_or(Text(""))
  if !call.autoescape {
    let parts = []
    for item in items {
      parts.push(call.text(item))
    }
    return Text(parts.join(call.text(sep)))
  }
  let markup = sep is Markup(_) || items.iter().any(item => item is Markup(_))
  if markup {
    let parts = []
    for item in items {
      parts.push(
        match item {
          Markup(s) => s
          other => @spec.escape(call.text(other))
        },
      )
    }
    Markup(parts.join(sep.markup()))
  } else {
    let parts = []
    for item in items {
      parts.push(call.text(item))
    }
    Text(parts.join(call.text(sep)))
  }
}

///|
fn filter_sum(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("sum", ["attribute", "start"], args, named)
  let mut items = list_of(call, value)
  match b.get("attribute") {
    Some(attr) if !(attr is Null) => items = items.map(attrgetter(attr))
    _ => ()
  }
  let mut total = b.get("start").unwrap_or(Int(0))
  for item in items {
    total = add_values(total, item)
  }
  total
}

///|
/// Python's `+` on the values `sum` meets: numbers, lists, tuples.
fn add_values(
  a : @spec.Value,
  b : @spec.Value,
) -> @spec.Value raise @spec.Refused {
  match (a, b) {
    (Int(x), Int(y)) => Int(x + y)
    (Seq(x), Seq(y)) => Seq(x + y)
    (Tuple(x), Tuple(y)) => Tuple(x + y)
    _ =>
      match (a.number(), b.number()) {
        (Some(x), Some(y)) =>
          if a is Double(_) || b is Double(_) {
            Double(x + y)
          } else {
            Int((x + y).to_int64())
          }
        _ => raise @spec.invalid("\{a.kind()} and \{b.kind()} cannot be added")
      }
  }
}

///|
fn filter_map(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  if !call.truthy(value) {
    return Seq([])
  }
  let items = list_of(call, value)
  if items.is_empty() {
    return Seq([])
  }
  if args.is_empty() && named.contains("attribute") {
    for name, _ in named {
      if name != "attribute" && name != "default" {
        raise @spec.invalid("map got an unexpected argument \{name}")
      }
    }
    let get = match named.get("default") {
      Some(d) if !(d is Null) =>
        attrgetter(named.get("attribute").unwrap(), default=d)
      _ => attrgetter(named.get("attribute").unwrap())
    }
    return Seq(items.map(get))
  }
  guard args.length() > 0 else {
    raise @spec.invalid("map requires a filter argument")
  }
  let name = call.text(args[0])
  let rest = args[1:].to_owned()
  let out = []
  for item in items {
    out.push(call.filter(name, item, rest, named))
  }
  Seq(out)
}

///|
/// `select`, `reject`, `selectattr` and `rejectattr`: keep the items whose
/// test (or truth, when no test is named) comes out `keep`.
fn select_or_reject(
  call : @spec.Call,
  who : String,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  keep : Bool,
  attr : Bool,
) -> @spec.Value raise @spec.Refused {
  if !call.truthy(value) {
    return Seq([])
  }
  let items = list_of(call, value)
  if !named.is_empty() {
    raise @spec.invalid("\{who} takes no named arguments")
  }
  let (transform, off) : ((@spec.Value) -> @spec.Value, Int32) = if attr {
    guard args.length() > 0 else {
      raise @spec.invalid("\{who} is missing the attribute name")
    }
    (attrgetter(args[0]), 1)
  } else {
    (fn(x) { x }, 0)
  }
  let check = if args.length() > off {
    Some(call.text(args[off]))
  } else {
    None
  }
  let rest = if args.length() > off + 1 {
    args[off + 1:].to_owned()
  } else {
    []
  }
  let out = []
  for item in items {
    let probe = transform(item)
    let verdict = match check {
      Some(name) => call.check(name, probe, rest)
      None => call.truthy(probe)
    }
    if verdict == keep {
      out.push(item)
    }
  }
  Seq(out)
}

///|
/// What `groupby` gives: a group's key and its items, readable as a tuple
/// or by the names `grouper` and `list`.
priv struct Group {
  grouper : @spec.Value
  items : Array[@spec.Value]
}

///|
impl @spec.Object for Group with fn kind(_) {
  "a group"
}

///|
impl @spec.Object for Group with fn attr(self, name) {
  match name {
    "grouper" => Some(self.grouper)
    "list" => Some(Seq(self.items))
    _ => None
  }
}

///|
impl @spec.Object for Group with fn items(self) {
  Some([self.grouper, Seq(self.items)])
}

///|
impl @spec.Object for Group with fn show(self) {
  @spec.Value::Tuple([self.grouper, Seq(self.items)]).repr()
}

///|
fn filter_groupby(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind(
    "groupby",
    ["attribute", "default", "case_sensitive"],
    args,
    named,
  )
  let attribute = b.need("attribute")
  let case_sensitive = b.flag("case_sensitive", false)
  let default = match b.get("default") {
    Some(Null) | None => None
    some => some
  }
  let key = attrgetter(attribute, lowercase=!case_sensitive, default?)
  let real = attrgetter(attribute, default?)
  let ordered = sorted(list_of(call, value), item => key(item), false)
  let out = []
  let mut i = 0
  while i < ordered.length() {
    let k = key(ordered[i])
    let group = [ordered[i]]
    i += 1
    while i < ordered.length() && key(ordered[i]) == k {
      group.push(ordered[i])
      i += 1
    }
    let grouper = if case_sensitive { k } else { real(group[0]) }
    out.push(@spec.Value::Object(Group::{ grouper, items: group, }))
  }
  Seq(out)
}

///|
fn filter_attr(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("attr", ["name"], args, named)
  let name = call.text(b.need("name"))
  match value {
    Object(obj) =>
      match obj.attr(name) {
        Some(v) => v
        None => Undefined(name)
      }
    _ =>
      match attr(value, name) {
        Some(m) => m
        None => Undefined(name)
      }
  }
}

///|
fn filter_default(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("default", ["default_value", "boolean"], args, named)
  let fallback = b.get("default_value").unwrap_or(Text(""))
  if value is Undefined(_) || (b.flag("boolean", false) && !value.truthy()) {
    fallback
  } else {
    ignore(call)
    value
  }
}
