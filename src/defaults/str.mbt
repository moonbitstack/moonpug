///|
fn string_method(value : @spec.Value, s : String, name : String) -> @spec.Func? {
  let wrap = fn(t : String) { same_kind(value, t) }
  let run : @spec.Func = match name {
    "upper" =>
      (_, a, n) => {
        none_args(a, n, name)
        wrap(@moonucd.upper(s))
      }
    "lower" =>
      (_, a, n) => {
        none_args(a, n, name)
        wrap(@moonucd.lower(s))
      }
    "casefold" =>
      (_, a, n) => {
        none_args(a, n, name)
        wrap(@moonucd.fold(s))
      }
    "capitalize" =>
      (_, a, n) => {
        none_args(a, n, name)
        wrap(py_capitalize(s))
      }
    "title" =>
      (_, a, n) => {
        none_args(a, n, name)
        wrap(py_title(s))
      }
    "swapcase" =>
      (_, a, n) => {
        none_args(a, n, name)
        let out = StringBuilder()
        for ch in s {
          let t = ch.to_string()
          out.write_string(
            if is_upper_char(ch) {
              @moonucd.lower(t)
            } else if is_lower_char(ch) {
              @moonucd.upper(t)
            } else {
              t
            },
          )
        }
        wrap(out.to_string())
      }
    "strip" | "lstrip" | "rstrip" =>
      (call, a, _) => {
        let chars = match a.get(0) {
          Some(Null) | None => None
          Some(_) => Some(text_arg(call, a, 0, name))
        }
        let cs = s.iter().collect()
        let drop = match chars {
          Some(set) => {
            let members = set.iter().collect()
            (c : Char) => members.contains(c)
          }
          None => is_space
        }
        let mut lo = 0
        let mut hi = cs.length()
        if name != "rstrip" {
          while lo < hi && drop(cs[lo]) {
            lo += 1
          }
        }
        if name != "lstrip" {
          while hi > lo && drop(cs[hi - 1]) {
            hi -= 1
          }
        }
        wrap(String::from_array(cs[lo:hi]))
      }
    "split" | "rsplit" =>
      (call, a, n) => {
        let b = bind(name, ["sep", "maxsplit"], a, n)
        let sep = match b.get("sep") {
          Some(Null) | None => None
          Some(v) => Some(call.text(v))
        }
        Seq(
          py_split(s, sep, b.int("maxsplit", -1), name == "rsplit").map(p => {
            wrap(p)
          }),
        )
      }
    "splitlines" =>
      (_, a, n) => {
        let b = bind(name, ["keepends"], a, n)
        Seq(py_splitlines(s, b.flag("keepends", false)).map(p => wrap(p)))
      }
    "startswith" => (call, a, _) => Bool(affix(call, s, a, name, false))
    "endswith" => (call, a, _) => Bool(affix(call, s, a, name, true))
    "replace" =>
      (call, a, n) => {
        let b = bind(name, ["old", "new", "count"], a, n)
        wrap(
          py_replace(
            s,
            call.text(b.need("old")),
            call.text(b.need("new")),
            b.int("count", -1),
          ),
        )
      }
    "find" | "rfind" | "index" | "rindex" =>
      (call, a, _) => {
        let (start, end) = bounds(a, char_count(s), name)
        let at = find_index(
          s,
          text_arg(call, a, 0, name),
          name.has_prefix("r"),
          start~,
          end~,
        )
        if at < 0 && name.has_suffix("index") {
          raise @spec.invalid("substring not found")
        }
        Int(at.to_int64())
      }
    "count" =>
      (call, a, _) => {
        let needle = text_arg(call, a, 0, name)
        let (start, end) = bounds(a, char_count(s), name)
        Int(
          if start > char_count(s) {
            0L
          } else if needle.is_empty() {
            ((end - start).max(0) + 1).to_int64()
          } else if end <= start {
            0L
          } else {
            count_of(chars_slice(s, start, end), needle).to_int64()
          },
        )
      }
    "join" =>
      (call, a, _) => {
        let parts = []
        for item in call.items(one(a, name)) {
          match item {
            Text(t) | Markup(t) => parts.push(t)
            other =>
              raise @spec.invalid(
                "sequence item: expected str instance, \{other.kind()} found",
              )
          }
        }
        wrap(parts.join(s))
      }
    "center" | "ljust" | "rjust" =>
      (call, a, _) => {
        let width = match a.get(0) {
          Some(Int(w)) => w.to_int()
          _ => raise @spec.invalid("\{name} wants an integer width")
        }
        let fill = match a.get(1) {
          Some(Text(f)) if char_count(f) == 1 => f
          Some(_) =>
            raise @spec.invalid(
              "the fill character must be exactly one character long",
            )
          None => " "
        }
        let len = char_count(s)
        if len >= width {
          return wrap(s)
        }
        let gap = width - len
        ignore(call)
        wrap(
          match name {
            "ljust" => s + fill.repeat(gap)
            "rjust" => fill.repeat(gap) + s
            _ => {
              let left = gap / 2 + (gap & width & 1)
              fill.repeat(left) + s + fill.repeat(gap - left)
            }
          },
        )
      }
    "zfill" =>
      (_, a, _) => {
        let width = match a.get(0) {
          Some(Int(w)) => w.to_int()
          _ => raise @spec.invalid("zfill wants an integer width")
        }
        let len = char_count(s)
        if len >= width {
          return wrap(s)
        }
        if s.has_prefix("+") || s.has_prefix("-") {
          wrap(s[:1].to_owned() + "0".repeat(width - len) + s[1:].to_owned())
        } else {
          wrap("0".repeat(width - len) + s)
        }
      }
    "partition" | "rpartition" =>
      (call, a, _) => {
        let sep = text_arg(call, a, 0, name)
        if sep.is_empty() {
          raise @spec.invalid("empty separator")
        }
        let at = find_index(s, sep, name == "rpartition")
        if at < 0 {
          if name == "partition" {
            Tuple([wrap(s), wrap(""), wrap("")])
          } else {
            Tuple([wrap(""), wrap(""), wrap(s)])
          }
        } else {
          let n = char_count(sep)
          Tuple([
            wrap(chars_slice(s, 0, at)),
            wrap(sep),
            wrap(chars_slice(s, at + n, char_count(s))),
          ])
        }
      }
    "removeprefix" =>
      (call, a, _) => {
        let p = text_arg(call, a, 0, name)
        wrap(if s.has_prefix(p) { s[p.length():].to_owned() } else { s })
      }
    "removesuffix" =>
      (call, a, _) => {
        let p = text_arg(call, a, 0, name)
        wrap(
          if !p.is_empty() && s.has_suffix(p) {
            s[:s.length() - p.length()].to_owned()
          } else {
            s
          },
        )
      }
    "format" =>
      (call, a, n) => wrap(str_format(call, s, a, n, escape=value is Markup(_)))
    "format_map" =>
      (call, a, n) => {
        guard a is [Dict(fields)] && n.is_empty() else {
          raise @spec.invalid("format_map takes one mapping")
        }
        wrap(str_format(call, s, [], fields, escape=value is Markup(_)))
      }
    "expandtabs" =>
      (_, a, n) => {
        let size = match (a, n.get("tabsize")) {
          ([], None) => 8
          ([Int(t)], None) | ([], Some(Int(t))) => t.to_int()
          _ => raise @spec.invalid("expandtabs takes one integer")
        }
        let out = StringBuilder()
        let mut column = 0
        for c in s {
          match c {
            '\t' =>
              if size > 0 {
                let gap = size - column % size
                out.write_string(" ".repeat(gap))
                column += gap
              }
            '\n' | '\r' => {
              out.write_char(c)
              column = 0
            }
            _ => {
              out.write_char(c)
              column += 1
            }
          }
        }
        wrap(out.to_string())
      }
    "isprintable" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(
          s
          .iter()
          .all(c => {
            c == ' ' ||
            !(@moonucd.category(c) is (Cc | Cf | Cs | Co | Cn | Zl | Zp | Zs))
          }),
        )
      }
    "isalpha" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!s.is_empty() && s.iter().all(is_alpha))
      }
    "isalnum" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!s.is_empty() && s.iter().all(is_alnum))
      }
    "isdigit" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!s.is_empty() && s.iter().all(is_digit))
      }
    "isdecimal" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(
          !s.is_empty() &&
          s.iter().all(c => @moonucd.numeric(c) is Some(Decimal)),
        )
      }
    "isnumeric" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!s.is_empty() && s.iter().all(c => @moonucd.numeric(c) is Some(_)))
      }
    "isspace" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(!s.is_empty() && s.iter().all(is_space))
      }
    "islower" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(py_islower(s))
      }
    "isupper" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(py_isupper(s))
      }
    "isascii" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(s.iter().all(c => c.is_ascii()))
      }
    "istitle" =>
      (_, a, n) => {
        none_args(a, n, name)
        Bool(
          !s.is_empty() &&
          py_title(s) == s &&
          s.iter().any(c => @moonucd.has(c, Cased)),
        )
      }
    "isidentifier" =>
      (_, a, n) => {
        none_args(a, n, name)
        let cs = s.iter().collect()
        Bool(
          !cs.is_empty() &&
          (cs[0] == '_' || @moonucd.has(cs[0], XidStart)) &&
          cs[1:].iter().all(c => @moonucd.has(c, XidContinue)),
        )
      }
    _ => return None
  }
  Some(run)
}
