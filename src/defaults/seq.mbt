///|
/// Python's `str.split(sep, maxsplit)` and `rsplit`.
fn py_split(
  s : String,
  sep : String?,
  maxsplit : Int32,
  right : Bool,
) -> Array[String] raise @spec.Refused {
  match sep {
    None => {
      let parts = py_split_ws(s)
      if maxsplit < 0 || parts.length() <= maxsplit + 1 {
        return parts
      }
      let cs = s.iter().collect()
      if right {
        let out = []
        let mut end = cs.length()
        while end > 0 && is_space(cs[end - 1]) {
          end -= 1
        }
        let mut splits = 0
        while splits < maxsplit {
          let mut start = end
          while start > 0 && !is_space(cs[start - 1]) {
            start -= 1
          }
          out.push(String::from_array(cs[start:end]))
          splits += 1
          end = start
          while end > 0 && is_space(cs[end - 1]) {
            end -= 1
          }
          if end == 0 {
            break
          }
        }
        if end > 0 {
          out.push(String::from_array(cs[:end]))
        }
        out.rev()
      } else {
        let out = []
        let mut start = 0
        while start < cs.length() && is_space(cs[start]) {
          start += 1
        }
        let mut splits = 0
        while splits < maxsplit && start < cs.length() {
          let mut end = start
          while end < cs.length() && !is_space(cs[end]) {
            end += 1
          }
          out.push(String::from_array(cs[start:end]))
          splits += 1
          start = end
          while start < cs.length() && is_space(cs[start]) {
            start += 1
          }
        }
        if start < cs.length() {
          out.push(String::from_array(cs[start:]))
        }
        out
      }
    }
    Some("") => raise @spec.invalid("empty separator")
    Some(sep) => {
      let all = s.split(sep).map(p => p.to_owned()).collect()
      if maxsplit < 0 || all.length() <= maxsplit + 1 {
        all
      } else if right {
        let keep = all.length() - maxsplit
        [all[:keep].join(sep), ..all[keep:]]
      } else {
        [..all[:maxsplit], all[maxsplit:].join(sep)]
      }
    }
  }
}

///|
/// Python's `str.title`: a letter after a non-cased character goes up,
/// every other cased letter down.
fn py_title(s : String) -> String {
  let out = StringBuilder()
  let mut previous_cased = false
  for ch in s {
    let text = ch.to_string()
    if previous_cased {
      out.write_string(@moonucd.lower(text))
    } else {
      out.write_string(@moonucd.title(text))
    }
    previous_cased = @moonucd.has(ch, Cased) ||
      @moonucd.category(ch) is (Lu | Ll | Lt)
  }
  out.to_string()
}

///|
fn find_index(
  haystack : String,
  needle : String,
  right : Bool,
  start~ : Int32 = 0,
  end? : Int32,
) -> Int32 {
  let h = haystack.iter().collect()
  let n = needle.iter().collect()
  let end = end.unwrap_or(h.length())
  if start > h.length() {
    return -1
  }
  let last = end - n.length()
  if last < start {
    return -1
  }
  let matches = fn(i : Int32) {
    for j, c in n {
      if h[i + j] != c {
        return false
      }
    }
    true
  }
  if right {
    for i = last; i >= start; i = i - 1 {
      if matches(i) {
        return i
      }
    }
  } else {
    for i in start..<=last {
      if matches(i) {
        return i
      }
    }
  }
  -1
}

///|
fn list_method(items : Array[@spec.Value], name : String) -> @spec.Func? {
  let run : @spec.Func = match name {
    "append" =>
      (_, a, _) => {
        items.push(one(a, name))
        Null
      }
    "extend" =>
      (call, a, _) => {
        for item in call.items(one(a, name)) {
          items.push(item)
        }
        Null
      }
    "insert" =>
      (_, a, _) => {
        guard a is [Int(i), x] else {
          raise @spec.invalid("insert expected an index and a value")
        }
        let n = items.length()
        let at = if i < 0 { (i.to_int() + n).max(0) } else { i.to_int().min(n) }
        items.insert(at, x)
        Null
      }
    "pop" =>
      (_, a, _) => {
        if items.is_empty() {
          raise @spec.invalid("pop from empty list")
        }
        let i = match a {
          [] => items.length() - 1
          [Int(i)] =>
            if i < 0 {
              i.to_int() + items.length()
            } else {
              i.to_int()
            }
          _ => raise @spec.invalid("pop expected at most one integer")
        }
        if i < 0 || i >= items.length() {
          raise @spec.invalid("pop index out of range")
        }
        items.remove(i)
      }
    "remove" =>
      (_, a, _) => {
        let x = one(a, name)
        match items.search(x) {
          Some(i) => {
            ignore(items.remove(i))
            Null
          }
          None => raise @spec.invalid("list.remove(x): x not in list")
        }
      }
    "index" => (_, a, _) => Int(index_items(items, a, "list"))
    "count" => (_, a, _) => Int(count_items(items, a))
    "reverse" =>
      (_, a, n) => {
        none_args(a, n, name)
        items.rev_in_place()
        Null
      }
    "copy" =>
      (_, a, n) => {
        none_args(a, n, name)
        Seq(items.copy())
      }
    "clear" =>
      (_, a, n) => {
        none_args(a, n, name)
        items.clear()
        Null
      }
    "sort" =>
      (_, a, n) => {
        if !a.is_empty() {
          raise @spec.invalid("sort takes no positional arguments")
        }
        let b = bind(name, ["reverse"], a, n)
        let ordered = sorted(items, x => x, b.flag("reverse", false))
        for i, v in ordered {
          items[i] = v
        }
        Null
      }
    _ => return None
  }
  Some(run)
}
