///|
/// What a tag at the cursor opens: an output, a statement, a comment, a
/// block whose body is taken as it stands, a language block, or a line.
priv enum Opening {
  Var
  Block
  Comment
  /// `raw` or `comment`: the body is taken as it stands.
  Verbatim(String)
  Lang(LangBlock)
  LineStatement
  LineComment
}

///|
/// The source with `\r\n` and `\r` read as `\n` and, unless the options keep
/// it, one trailing newline dropped.
fn normalise(source : String, keep_trailing_newline : Bool) -> String {
  let out = source
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  if !keep_trailing_newline && out.has_suffix("\n") {
    out[:out.length() - 1].to_owned()
  } else {
    out
  }
}

///|
/// The token stream of a template in the brace syntax: template text and
/// tags in order, ending in `Eof`.
pub fn lex_template(
  source : String,
  options : Options,
  template : String,
  reading? : Reading,
  first_line~ : Int32 = 1,
) -> Array[Token] raise @spec.Refused {
  let src = normalise(source, options.keep_trailing_newline)
  let lx = Lexer::new(src, template, line=first_line)
  let out : Array[Token] = []
  let mut line_starting = true
  while !lx.at_end() {
    let start = lx.pos
    let line = lx.line
    let column = lx.column()
    match find_opening(lx, options, first_line) {
      None => {
        lx.advance(src.length())
        out.push({
          tok: Data(src[start:].to_owned()),
          line,
          column,
          end_line: lx.line,
          end_col: lx.column(),
        })
      }
      Some((at, opening, sign, inner)) => {
        let text = strip_before(
          src[start:at].to_owned(),
          sign,
          opening,
          options.lstrip_blocks,
          line_starting,
        )
        lx.advance(at)
        if !text.is_empty() {
          out.push({
            tok: Data(text),
            line,
            column,
            end_line: lx.line,
            end_col: lx.column(),
          })
        }
        let tag_line = lx.line
        let tag_column = lx.column()
        lx.advance(inner)
        let inner_line = lx.line
        let inner_col = lx.column()
        match opening {
          Var => {
            out.push({
              tok: VarBegin,
              line: tag_line,
              column: tag_column,
              end_line: inner_line,
              end_col: inner_col,
            })
            let (line, column) = lx.tag(out, l => {
              l.close_var(options.delimiters)
            })
            out.push({
              tok: VarEnd,
              line,
              column,
              end_line: lx.line,
              end_col: lx.column(),
            })
          }
          Block => {
            out.push({
              tok: BlockBegin,
              line: tag_line,
              column: tag_column,
              end_line: inner_line,
              end_col: inner_col,
            })
            let (line, column) = lx.tag(out, l => {
              l.close_block(options.delimiters, options.trim_blocks)
            })
            out.push({
              tok: BlockEnd,
              line,
              column,
              end_line: lx.line,
              end_col: lx.column(),
            })
          }
          LineStatement => {
            out.push({
              tok: BlockBegin,
              line: tag_line,
              column: tag_column,
              end_line: inner_line,
              end_col: inner_col,
            })
            let (line, column) = lx.tag(out, l => l.close_line())
            out.push({
              tok: BlockEnd,
              line,
              column,
              end_line: lx.line,
              end_col: lx.column(),
            })
          }
          Comment => lx.close_comment(options.delimiters, options.trim_blocks)
          LineComment => {
            let mut i = lx.pos
            while i < src.length() && src.code_unit_at(i) != '\n' {
              i += 1
            }
            lx.advance(i)
          }
          Lang(block) => {
            let lang = match reading {
              Some(r) => r.admit(block)
              None => None
            }
            if lang is Some(l) {
              lx.advance(block.body_at)
              let body_line = lx.line
              lx.advance(block.after)
              out.push({
                tok: Lang(l.name, block.force, block.safe, block.body),
                line: body_line,
                column: tag_column,
                end_line: lx.line,
                end_col: lx.column(),
              })
            } else {
              lx.advance(block.after)
              out.push({
                tok: Data(src[at:block.after].to_owned()),
                line: tag_line,
                column: tag_column,
                end_line: lx.line,
                end_col: lx.column(),
              })
            }
            if block.close_sign == Some('-') {
              lx.skip_space()
            } else if block.close_sign is None &&
              options.trim_blocks &&
              lx.starts("\n") {
              lx.advance(lx.pos + 1)
            }
          }
          Verbatim(word) => {
            let body_line = lx.line
            let body_column = lx.column()
            let (body, end_sign, end_at, after) = lx.verbatim(
              options.delimiters,
              "end" + word,
              options.trim_blocks,
            )
            lx.advance(end_at)
            let end_line = lx.line
            let end_col = lx.column()
            match word {
              "raw" => {
                let body = strip_before(
                  body,
                  end_sign,
                  Block,
                  options.lstrip_blocks,
                  false,
                )
                if !body.is_empty() {
                  out.push({
                    tok: Data(body),
                    line: body_line,
                    column: body_column,
                    end_line,
                    end_col,
                  })
                }
              }
              _ => ()
            }
            lx.advance(after)
          }
        }
      }
    }
    line_starting = lx.pos > 0 && src.code_unit_at(lx.pos - 1) == '\n'
  }
  out.push({
    tok: Eof,
    line: lx.line,
    column: lx.column(),
    end_line: lx.line,
    end_col: lx.column(),
  })
  out
}

///|
/// The next tag at or after the cursor: where it starts, what it is, its
/// whitespace sign, and where its contents begin.
fn find_opening(
  lx : Lexer,
  options : Options,
  first_line : Int32,
) -> (Int32, Opening, Char?, Int32)? raise @spec.Refused {
  let src = lx.src
  let n = src.length()
  let delimiters = options.delimiters
  for i in lx.pos..<n {
    let line_start = i == 0 || src.code_unit_at(i - 1) == '\n'
    if options.line_statement is Some(prefix) && line_start {
      let mut j = i
      while j < n && src.code_unit_at(j) is (' ' | '\t' | '\u{0B}') {
        j += 1
      }
      if starts_at(src, prefix, j) {
        return Some((i, LineStatement, None, j + prefix.length()))
      }
    }
    if options.line_comment is Some(prefix) &&
      (line_start || !is_space(src.code_unit_at(i - 1).to_int())) {
      let mut j = i
      while j < n && src.code_unit_at(j) is (' ' | '\t' | '\u{0B}' | '\u{0C}') {
        j += 1
      }
      if starts_at(src, prefix, j) {
        return Some((i, LineComment, None, j + prefix.length()))
      }
    }
    let width = delimiters.opening(src, i)
    if width == 0 {
      continue
    }
    let opening : Opening = if starts_at(src, delimiters.block_start, i) &&
      delimiters.block_start.length() == width {
      Block
    } else if starts_at(src, delimiters.variable_start, i) &&
      delimiters.variable_start.length() == width {
      Var
    } else {
      Comment
    }
    let sign = if i + width < n && src.code_unit_at(i + width) is ('-' | '+') {
      src.code_unit_at(i + width).to_int().to_char()
    } else {
      None
    }
    let inner = i + width + (if sign is Some(_) { 1 } else { 0 })
    if opening is Block {
      match lang_block(src, inner, lx.template, first_line, delimiters) {
        Some(block) => return Some((i, Lang(block), sign, inner))
        None => ()
      }
      match verbatim_head(src, inner, delimiters) {
        Some((word, after)) => return Some((i, Verbatim(word), sign, after))
        None => ()
      }
    }
    return Some((i, opening, sign, inner))
  }
  None
}

///|
/// Whether the block tag whose contents begin at `at` is `raw` or
/// `comment`, and where its body begins.
fn verbatim_head(
  src : String,
  at : Int32,
  delimiters : Delimiters,
) -> (String, Int32)? {
  let n = src.length()
  let mut i = at
  while i < n && is_space(src.code_unit_at(i).to_int()) {
    i += 1
  }
  for word in ["raw", "comment"] {
    if !starts_at(src, word, i) {
      continue
    }
    let mut j = i + word.length()
    if j < n && is_name_part(src.code_unit_at(j).to_int()) {
      continue
    }
    while j < n && is_space(src.code_unit_at(j).to_int()) {
      j += 1
    }
    if starts_at(src, "-" + delimiters.block_end, j) {
      j += 1 + delimiters.block_end.length()
      while j < n && is_space(src.code_unit_at(j).to_int()) {
        j += 1
      }
      return Some((word, j))
    }
    if starts_at(src, delimiters.block_end, j) {
      return Some((word, j + delimiters.block_end.length()))
    }
  }
  None
}

///|
/// Jinja's whitespace control on the text before a tag: `-` strips all
/// trailing whitespace; otherwise, with `lstrip_blocks`, the indentation
/// before a block or comment tag that starts its line goes.
fn strip_before(
  text : String,
  sign : Char?,
  opening : Opening,
  lstrip_blocks : Bool,
  line_starting : Bool,
) -> String {
  if sign == Some('-') {
    return text.trim_end(chars=" \t\n\r\u{0B}\u{0C}").to_owned()
  }
  if sign == Some('+') || !lstrip_blocks || opening is Var {
    return text
  }
  let l_pos = match text.rev_find("\n") {
    Some(at) => at + 1
    None => 0
  }
  if (l_pos > 0 || line_starting) &&
    l_pos < text.length() &&
    text[l_pos:].iter().all(ch => is_space(ch.to_int())) {
    text[:l_pos].to_owned()
  } else {
    text
  }
}
