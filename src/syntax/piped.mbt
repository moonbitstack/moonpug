///|
/// The indentation of the next line, if the cursor stands on a newline.
fn PugLexer::indentation(self : PugLexer) -> Int32? raise @spec.Refused {
  if self.unit() != '\n' {
    return None
  }
  let mut i = self.pos + 1
  let mut tabs = 0
  let mut spaces = 0
  while i < self.src.length() && self.src.code_unit_at(i) == '\t' {
    tabs += 1
    i += 1
  }
  while i < self.src.length() && self.src.code_unit_at(i) == ' ' {
    spaces += 1
    i += 1
  }
  match self.tabs {
    Some(true) => Some(tabs)
    Some(false) => {
      if tabs > 0 {
        raise self.fail("invalid indentation: tabs and spaces cannot be mixed")
      }
      Some(spaces)
    }
    None =>
      if tabs > 0 {
        self.tabs = Some(true)
        Some(tabs)
      } else {
        if spaces > 0 {
          self.tabs = Some(false)
        }
        Some(spaces)
      }
  }
}

///|
fn PugLexer::indent(self : PugLexer) -> Bool raise @spec.Refused {
  let levels = match self.indentation() {
    Some(n) => n
    None => return false
  }
  self.consume(1 + levels)
  if self.unit() is (' ' | '\t') {
    raise self.fail("invalid indentation: tabs and spaces cannot be mixed")
  }
  if self.unit() == '\n' {
    self.interpolation = true
    self.push(Newline)
    return true
  }
  if levels < self.indents[0] {
    let mut outdents = 0
    while self.indents[0] > levels {
      if self.indents.length() > 1 && self.indents[1] < levels {
        raise self.fail(
          "inconsistent indentation: expecting either \{self.indents[1]} or \{self.indents[0]}",
        )
      }
      outdents += 1
      self.indents.remove(0) |> ignore
    }
    for _ in 0..<outdents {
      self.push(Outdent)
    }
  } else if levels > 0 && levels != self.indents[0] {
    self.push(Indent)
    self.indents.insert(0, levels)
  } else {
    self.push(Newline)
  }
  self.interpolation = true
  true
}

///|
/// The text block under a `.`, a comment or a filter: the lines indented
/// further than the current level, their extra indentation kept.
fn PugLexer::pipeless(
  self : PugLexer,
  indents? : Int32,
) -> Bool raise @spec.Refused {
  while self.blank() {

  }
  let start_pos = self.pos
  let start_line = self.line
  let start_column = self.column
  let found = match indents {
    Some(n) => n
    None =>
      match self.indentation() {
        Some(n) => n
        None => return false
      }
  }
  if found <= self.indents[0] {
    return false
  }
  self.push(StartPipeless)
  let lines = []
  let matched = []
  let mut ptr = self.pos
  for ;; {
    if ptr >= self.src.length() {
      break
    }
    let next_nl = match self.src[ptr + 1:].find("\n") {
      Some(at) => ptr + 1 + at
      None => self.src.length()
    }
    let line = self.src[ptr + 1:next_nl].to_owned()
    let mut level = 0
    while level < line.length() && line.code_unit_at(level) is (' ' | '\t') {
      level += 1
    }
    let deep = level >= found
    let empty = line.trim(chars=" \t").is_empty()
    if deep || empty {
      matched.push(deep)
      lines.push(
        if line.length() >= found {
          line[found:].to_owned()
        } else {
          ""
        },
      )
      ptr = next_nl
    } else if level > self.indents[0] {
      self.tokens.pop() |> ignore
      self.pos = start_pos
      self.line = start_line
      self.column = start_column
      return self.pipeless(indents=level)
    } else {
      break
    }
  }
  self.consume(ptr - self.pos)
  if self.pos >= self.src.length() {
    while !lines.is_empty() && lines[lines.length() - 1] == "" {
      lines.pop() |> ignore
    }
  }
  let base_line = start_line + 1
  for i, text in lines {
    if i > 0 {
      self.push(Newline, line=base_line + i, column=1)
    }
    self.add_text(
      text,
      line=base_line + i,
      column=found + 1,
      html=false,
      start=-1,
    )
  }
  self.push(EndPipeless)
  true
}

///|
fn PugLexer::text(self : PugLexer) -> Bool raise @spec.Refused {
  let line = self.line
  let column = self.column
  let entry = self.pos
  let start = if self.unit() == '|' {
    if self.unit(ahead=1) == ' ' {
      entry + 2
    } else {
      entry + 1
    }
  } else if self.unit() == ' ' {
    entry + 1
  } else {
    return false
  }
  let text = self.line_rest(start)
  self.consume(start - entry + text.length())
  if text.is_empty() {
    self.push(Text(""), line~, column~)
  } else {
    self.add_text(
      text,
      line~,
      column=column + start - entry,
      html=false,
      start~,
    )
  }
  true
}

///|
fn PugLexer::text_html(self : PugLexer) -> Bool raise @spec.Refused {
  if self.unit() != '<' {
    return false
  }
  let line = self.line
  let column = self.column
  let start = self.pos
  let text = self.line_rest(self.pos)
  self.consume(text.length())
  self.add_text(text, line~, column~, html=true, start~)
  true
}

///|
/// Text with `#{}`, `!{}`, `{{ }}` and `#[ ]` read out of it; a backslash
/// before `#{`, `!{` or `#[` keeps it as written. `start` is where `value`
/// begins in the source, so a `]` closing a tag interpolation can stop the
/// lexer right after itself.
fn PugLexer::add_text(
  self : PugLexer,
  value : String,
  line~ : Int32,
  column~ : Int32,
  html~ : Bool,
  start~ : Int32,
) -> Unit raise @spec.Refused {
  let buf = StringBuilder()
  let marks = self.delimiters()
  let mut i = 0
  let n = value.length()
  let flush = fn(at : Int32) {
    if !buf.is_empty() {
      self.push(
        if html {
          TextHtml(buf.to_string())
        } else {
          Text(buf.to_string())
        },
        line~,
        column=column + at,
      )
      buf.reset()
    }
  }
  let mut run_start = 0
  while i < n {
    let unit = value.code_unit_at(i).to_int()
    if self.interpolated && unit == ']' {
      flush(run_start)
      if start >= 0 {
        self.pos = start + i + 1
        self.column = column + i + 1
      }
      self.ended = true
      return
    }
    if !self.interpolation {
      buf.write_char(unit.unsafe_to_char())
      i += 1
      continue
    }
    if unit == '\\' &&
      i + 2 < n &&
      (
        (
          value.code_unit_at(i + 1) is ('#' | '!') &&
          value.code_unit_at(i + 2) == '{'
        ) ||
        (value.code_unit_at(i + 1) == '#' && value.code_unit_at(i + 2) == '[')
      ) {
      buf.write_string(value[i + 1:i + 3].to_owned())
      i += 3
      continue
    }
    if unit is ('#' | '!') && i + 1 < n && value.code_unit_at(i + 1) == '{' {
      let close = match matching_bracket(value, i + 1) {
        Some(c) => c
        None => raise self.fail("no closing } for the interpolation")
      }
      flush(run_start)
      let src = {
        text: value[i + 2:close].to_owned(),
        line,
        column: column + i + 2,
      }
      self.push(Interp(src, unit == '#'), line~, column=column + i)
      i = close + 1
      run_start = i
      continue
    }
    if starts_at(value, marks.variable_start, i) {
      let open = marks.variable_start.length()
      match value[i + open:].find(marks.variable_end) {
        Some(at) => {
          flush(run_start)
          let src = {
            text: value[i + open:i + open + at].to_owned(),
            line,
            column: column + i + open,
          }
          self.push(Interp(src, true), line~, column=column + i)
          i = i + open + at + marks.variable_end.length()
          run_start = i
          continue
        }
        None => ()
      }
    }
    if unit == '#' && i + 1 < n && value.code_unit_at(i + 1) == '[' {
      flush(run_start)
      self.push(StartTagInterp, line~, column=column + i)
      let child = PugLexer::new(
        value[i + 2:].to_owned(),
        self.template,
        line~,
        column=column + i + 2,
        interpolated=true,
      )
      child.run()
      for token in child.tokens {
        self.tokens.push(token)
      }
      self.push(EndTagInterp, line~, column=child.column)
      let consumed = child.pos
      i = i + 2 + consumed
      run_start = i
      continue
    }
    buf.write_char(unit.unsafe_to_char())
    i += 1
  }
  flush(run_start)
}
