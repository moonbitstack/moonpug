///|
/// The elements Django's parser leaves without a closing tag: HTML's void
/// set, which the indentation syntax writes as `<br>`, plus the two
/// deprecated ones it still knows, `frame` and `spacer`.
let void_elements : Array[String] = [
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param",
  "source", "track", "wbr", "frame", "spacer",
]

///|
/// A cut in progress: the bound, what has been written, the tags still open
/// and whether the text ran out before the bound did.
priv struct Cut {
  by_words : Bool
  length : Int32
  raw_len : Int32
  suffix : String
  out : StringBuilder
  open : Array[String]
  mut remaining : Int32
  mut processed : Int32
  mut written : Int32
  mut done : Bool
}

///|
fn Cut::new(
  length : Int32,
  by_words : Bool,
  suffix : String,
  raw_len : Int32,
) -> Cut {
  {
    by_words,
    length,
    raw_len,
    suffix,
    out: StringBuilder(),
    open: [],
    remaining: if by_words {
      length
    } else {
      length - 1
    },
    processed: 0,
    written: 0,
    done: false,
  }
}

///|
fn Cut::emit(self : Cut, text : String) -> Unit {
  if text.is_empty() {
    return
  }
  self.out.write_string(text)
  self.written += text.iter().count()
}

///|
/// The text with the notice of a cut, unless it already ends with one.
fn Cut::noticed(self : Cut, text : String) -> String {
  if !self.suffix.is_empty() && text.has_suffix(self.suffix) {
    text
  } else {
    text + self.suffix
  }
}

///|
/// A run of text between tags: escaped, cut where the bound falls.
fn Cut::data(self : Cut, text : String) -> Unit {
  if self.done || text.is_empty() {
    return
  }
  let parts = if self.by_words { word_parts(text) } else { [] }
  let count = if self.by_words { parts.length() } else { text.iter().count() }
  let kept = if self.by_words {
    let take = self.remaining.max(0).min(parts.length())
    let pieces = if take == 0 { [] } else { parts[:take].to_owned() }
    @spec.escape(pieces.join(" "))
  } else {
    @spec.escape(prefix_of(text, self.remaining))
  }
  if !self.by_words {
    self.processed += count
    if self.processed == self.length && self.written + count == self.raw_len {
      // The bound falls exactly at the end of the text: nothing is cut, and
      // nothing in it is escaped, which is what Django writes here.
      self.emit(text)
      self.done = true
      return
    }
  }
  if self.remaining < count {
    self.remaining = 0
    self.emit(self.noticed(kept))
    self.done = true
  } else {
    self.remaining -= count
    self.emit(kept)
  }
}

///|
/// A start tag, as it was written, and the name that decides whether it
/// stays open.
fn Cut::start_tag(
  self : Cut,
  raw : String,
  name : String,
  empty : Bool,
) -> Unit {
  if self.done {
    return
  }
  self.emit(raw)
  if void_elements.contains(name) {
    return
  }
  if empty {
    self.emit("</" + name + ">")
  } else {
    self.open.push(name)
  }
}

///|
fn Cut::end_tag(self : Cut, name : String) -> Unit {
  if self.done || void_elements.contains(name) {
    return
  }
  self.emit("</" + name + ">")
  if !self.open.is_empty() && self.open[self.open.length() - 1] == name {
    ignore(self.open.pop())
  }
}

///|
/// The text. Tags the cut left open are closed only when the cut happened:
/// a text that ends before the bound is written as it stands.
fn Cut::finish(self : Cut) -> String {
  while self.done && !self.open.is_empty() {
    let name = self.open.pop().unwrap()
    self.out.write_string("</" + name + ">")
  }
  self.out.to_string()
}

///|
/// The first `n` characters of `text`.
fn prefix_of(text : String, n : Int32) -> String {
  if n <= 0 {
    return ""
  }
  let out = StringBuilder()
  for i, ch in text {
    if i >= n {
      break
    }
    out.write_char(ch)
  }
  out.to_string()
}

///|
/// Django's split of a run of text into words and the whitespace that
/// separates them, dropped as `re.split` drops it.
fn word_parts(text : String) -> Array[String] {
  let cs = text.iter().collect()
  let n = cs.length()
  let out = []
  let mut i = 0
  let mut run_start = 0
  while i < n {
    if is_space(cs[i]) {
      // A run of whitespace between two other characters separates words.
      let mut j = i
      while j < n && is_space(cs[j]) {
        j += 1
      }
      if i > run_start && j < n {
        out.push(String::from_array(cs[run_start:i]))
        run_start = j
      }
      i = j
    } else {
      i += 1
    }
  }
  if run_start < n {
    out.push(String::from_array(cs[run_start:]))
  }
  out
}

///|
/// Whether a character can begin a tag name.
fn is_tag_letter(ch : Char) -> Bool {
  (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
}
