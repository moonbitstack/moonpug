///|
/// `{% trans %}`, as Jinja's i18n extension reads it.
fn Parser::parse_trans(self : Parser) -> Node raise @spec.Refused {
  let context = match self.current().tok {
    Str(s) => {
      ignore(self.next())
      Some(s)
    }
    _ => None
  }
  let vars : Array[(String, Expr)] = []
  let mut count : Expr? = None
  let mut trimmed : Bool? = None
  while self.current().tok != BlockEnd {
    if !vars.is_empty() {
      self.expect_op(",")
    }
    if self.skip_op(":") {
      break
    }
    let name = self.expect_name()
    if vars.iter().any(pair => pair.0 == name) {
      raise self.fail("translatable variable \{name} defined twice")
    }
    let value = if self.skip_op("=") {
      self.parse_expression()
    } else if trimmed is None && name is ("trimmed" | "notrimmed") {
      trimmed = Some(name == "trimmed")
      continue
    } else {
      Name(name)
    }
    vars.push((name, value))
    if count is None {
      count = Some(value)
    }
  }
  self.expect(BlockEnd)
  let (singular_names, singular) = self.trans_block(true)
  if count is None && !singular_names.is_empty() {
    count = Some(Name(singular_names[0]))
  }
  let mut plural = None
  let referenced = singular_names
  if self.skip_name("pluralize") {
    if self.current().tok != BlockEnd {
      let name = self.expect_name()
      match vars.iter().find_first(pair => pair.0 == name) {
        Some(pair) => count = Some(pair.1)
        None => raise self.fail("unknown variable \{name} for pluralisation")
      }
    }
    self.expect(BlockEnd)
    let (plural_names, text) = self.trans_block(false)
    plural = Some(text)
    referenced.append(plural_names)
  }
  ignore(self.next())
  for name in referenced {
    if !vars.iter().any(pair => pair.0 == name) {
      vars.push((name, Name(name)))
    }
  }
  if plural is Some(_) && count is None {
    raise self.fail("pluralize without variables")
  }
  let squeeze = fn(s : String) {
    if trimmed == Some(true) {
      s.split_whitespace()
    } else {
      s
    }
  }
  let escaped = !referenced.is_empty()
  let fix = fn(s : String) {
    if escaped {
      s
    } else {
      s.replace_all(old="%%", new="%")
    }
  }
  TransOut({
    context,
    singular: fix(squeeze(singular)),
    plural: plural.map(p => fix(squeeze(p))),
    vars,
    count: if plural is Some(_) {
      count
    } else {
      None
    },
  })
}

///|
/// The text of a translatable section up to `pluralize` or `endtrans`, with
/// each `{{ name }}` written as `%(name)s`. The current token is left on the
/// closing tag's name.
fn Parser::trans_block(
  self : Parser,
  pluralize : Bool,
) -> (Array[String], String) raise @spec.Refused {
  let names = []
  let buf = StringBuilder()
  for ;; {
    match self.current().tok {
      Data(text) => {
        buf.write_string(text.replace_all(old="%", new="%%"))
        ignore(self.next())
      }
      VarBegin => {
        ignore(self.next())
        let name = self.expect_name()
        names.push(name)
        buf.write_string("%(\{name})s")
        self.expect(VarEnd)
      }
      BlockBegin => {
        ignore(self.next())
        match self.current().tok {
          Name("endtrans") => break
          Name("pluralize") if pluralize => break
          Name("pluralize") =>
            raise self.fail(
              "a translatable section can have only one pluralize section",
            )
          Name("trans") =>
            raise self.fail(
              "trans blocks cannot be nested; did you mean endtrans?",
            )
          tok =>
            raise self.fail(
              "control structures in translatable sections are not allowed; saw \{describe(tok)}",
            )
        }
      }
      Eof => raise self.fail("the translation block is never closed")
      tok => raise self.fail("unexpected \{describe(tok)}")
    }
  }
  (names, buf.to_string())
}

///|
/// Collapse runs of whitespace to one space and trim the ends, as the
/// `trimmed` modifier does.
fn String::split_whitespace(self : String) -> String {
  let parts = []
  let word = StringBuilder()
  for ch in self {
    if ch is (' ' | '\t' | '\n' | '\r' | '\u{0B}' | '\u{0C}') {
      if !word.is_empty() {
        parts.push(word.to_string())
        word.reset()
      }
    } else {
      word.write_char(ch)
    }
  }
  if !word.is_empty() {
    parts.push(word.to_string())
  }
  parts.join(" ")
}
