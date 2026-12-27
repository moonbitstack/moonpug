///|
/// Try to pre-render a static non-void Pug element's opening tag into a single
/// literal string when it contains no dynamic tag/attrs/splats, no `script`/`style`
/// CSP-nonce sensitivity, and no `Extends`/`BlockDef`/`Yield` directives.
fn static_open_tag(
  el : @syntax.Element,
  autoescape : Bool,
) -> (String, String)? {
  if el.self_close || !el.splats.is_empty() {
    return None
  }
  guard eval_const(el.tag) is Some(Text(tag) | Markup(tag)) else { return None }
  let lower = tag.to_lower()
  if lower == "script" || lower == "style" || void_elements.contains(lower) {
    return None
  }
  if has_structural_directive(el.body) {
    return None
  }
  let classes : Array[String] = []
  let others : Array[(String, String)] = []
  for attr in el.attrs {
    guard attr.value is Some(expr) else { return None }
    guard eval_const(expr) is Some(v) else { return None }
    match v {
      Text(raw) | Markup(raw) => {
        let is_markup = v is Markup(_)
        if attr.name == "class" {
          let c = if attr.escape && !is_markup {
            @spec.escape(raw)
          } else {
            raw
          }
          if !c.is_empty() {
            classes.push(c)
          }
        } else if raw.is_empty() && attr.name == "style" {
          ()
        } else {
          let val = if attr.escape && autoescape && !is_markup {
            if is_url_attr(attr.name) {
              @spec.escape_in_context(raw, UrlHrefSrc)
            } else if attr.name.to_lower() == "style" {
              @spec.escape_in_context(raw, CssValue)
            } else {
              @spec.escape(raw)
            }
          } else if attr.escape && !is_markup {
            @spec.escape(raw)
          } else {
            raw
          }
          others.push((attr.name, val))
        }
      }
      _ => return None
    }
  }
  let out = StringBuilder()
  out.write_char('<')
  out.write_string(tag)
  if !classes.is_empty() {
    out.write_string(" class=\"")
    out.write_string(classes.join(" "))
    out.write_char('"')
  }
  for pair in others {
    out.write_char(' ')
    out.write_string(pair.0)
    out.write_string("=\"")
    out.write_string(pair.1)
    out.write_char('"')
  }
  out.write_char('>')
  Some((out.to_string(), "</" + tag + ">"))
}

///|
/// Compile-time constant folding and adjacent static chunk coalescing pass
/// (`PG21`): collapses constant interpolations and adjacent static literal
/// chunks (including static Pug tag heads/tails) into contiguous `Text` nodes,
/// reducing `RenderSink::write_str` calls while keeping output byte-identical.
fn optimize_nodes(
  nodes : Array[@syntax.Node],
  autoescape : Bool,
  allow_const_out~ : Bool = true,
) -> Array[@syntax.Node] {
  let out : Array[@syntax.Node] = []
  let pending = StringBuilder()
  let mut pending_line : Int32? = None
  let scanner = HtmlScanner::new()
  let flush_text = () => {
    if !pending.is_empty() {
      if pending_line is Some(line) {
        out.push(Line(line))
        pending_line = None
      }
      out.push(Text(pending.to_string()))
      pending.reset()
    }
  }
  let push_text = (text : String, line : Int32?) => {
    if !text.is_empty() {
      if pending.is_empty() {
        pending_line = line
      }
      pending.write_string(text)
      ignore(scanner.feed_literal(text, None))
    }
  }
  let mut cur_line : Int32? = None
  let mut i = 0
  while i < nodes.length() {
    let raw = nodes[i]
    i += 1
    match raw {
      Line(n) => cur_line = Some(n)
      _ => {
        let span = raw.span()
        let inner = raw.unwrap_span()
        let emit_node = (n : @syntax.Node) => {
          flush_text()
          if cur_line is Some(l) {
            out.push(Line(l))
            cur_line = None
          }
          match span {
            Some(s) => out.push(Spanned(s, n))
            None => out.push(n)
          }
        }
        match inner {
          Text(t) => push_text(t, cur_line)
          Out(e) if allow_const_out &&
            scanner.escape_context() is (HtmlText | RawText) =>
            match eval_const(e) {
              Some(Markup(s)) => push_text(s, cur_line)
              Some(v) => {
                let s = v.to_string()
                let rendered = if autoescape { @spec.escape(s) } else { s }
                push_text(rendered, cur_line)
              }
              None => {
                scanner.note_dynamic("x")
                emit_node(Out(e))
              }
            }
          Raw(e) if allow_const_out =>
            match eval_const(e) {
              Some(Markup(s)) => push_text(s, cur_line)
              Some(v) => push_text(v.to_string(), cur_line)
              None => emit_node(Raw(e))
            }
          Element(el) =>
            match static_open_tag(el, autoescape) {
              Some((open, close)) => {
                push_text(open, cur_line)
                let body = optimize_nodes(el.body, autoescape, allow_const_out~)
                for b in body {
                  match b.unwrap_span() {
                    Line(n) => cur_line = Some(n)
                    Text(t) => push_text(t, cur_line)
                    _ => {
                      flush_text()
                      out.push(b)
                    }
                  }
                }
                push_text(close, cur_line)
              }
              None => {
                let keep_raw = el.self_close ||
                  (match eval_const(el.tag) {
                    Some(Text(t) | Markup(t)) =>
                      void_elements.contains(t.to_lower())
                    _ => false
                  })
                emit_node(
                  Element({
                    ..el,
                    body: if keep_raw {
                      el.body
                    } else {
                      optimize_nodes(el.body, autoescape, allow_const_out~)
                    },
                  }),
                )
              }
            }
          For(target~, iter~, cond~, recursive~, each~, body~, otherwise~) =>
            emit_node(
              For(
                target~,
                iter~,
                cond~,
                recursive~,
                each~,
                body=optimize_nodes(body, autoescape, allow_const_out~),
                otherwise=optimize_nodes(
                  otherwise,
                  autoescape,
                  allow_const_out~,
                ),
              ),
            )
          If(branches, otherwise) =>
            emit_node(
              If(
                branches.map(b => {
                  (b.0, optimize_nodes(b.1, autoescape, allow_const_out~))
                }),
                optimize_nodes(otherwise, autoescape, allow_const_out~),
              ),
            )
          SetBlock(t, f, body) =>
            emit_node(
              SetBlock(t, f, optimize_nodes(body, autoescape, allow_const_out~)),
            )
          MacroDef(m) =>
            emit_node(
              MacroDef({
                ..m,
                body: optimize_nodes(m.body, autoescape, allow_const_out~),
              }),
            )
          CallBlock(p, c, body) =>
            emit_node(
              CallBlock(
                p,
                c,
                optimize_nodes(body, autoescape, allow_const_out~),
              ),
            )
          FilterBlock(c, body) =>
            emit_node(
              FilterBlock(c, optimize_nodes(body, autoescape, allow_const_out~)),
            )
          BlockDef(b) =>
            emit_node(
              BlockDef({
                ..b,
                body: optimize_nodes(b.body, autoescape, allow_const_out~),
              }),
            )
          Include(e, missing~, context~, raw~, inline~, block~) =>
            emit_node(
              Include(
                e,
                missing~,
                context~,
                raw~,
                inline~,
                block=optimize_nodes(block, autoescape, allow_const_out~),
              ),
            )
          With(ps, body) =>
            emit_node(
              With(ps, optimize_nodes(body, autoescape, allow_const_out~)),
            )
          Autoescape(e, body) =>
            emit_node(
              Autoescape(
                e,
                optimize_nodes(body, autoescape, allow_const_out=false),
              ),
            )
          Show(e, body) =>
            emit_node(
              Show(e, optimize_nodes(body, autoescape, allow_const_out~)),
            )
          Once(k, body) =>
            emit_node(
              Once(k, optimize_nodes(body, autoescape, allow_const_out~)),
            )
          CustomTag(name, args, body) =>
            emit_node(
              CustomTag(
                name,
                args,
                optimize_nodes(body, autoescape, allow_const_out~),
              ),
            )
          Stretch(reading, body) =>
            emit_node(
              Stretch(
                reading,
                optimize_nodes(
                  body,
                  autoescape,
                  allow_const_out=reading.lang.finish is None && allow_const_out,
                ),
              ),
            )
          Comment(body) =>
            emit_node(
              Comment(optimize_nodes(body, autoescape, allow_const_out~)),
            )
          Case(s, arms, otherwise) =>
            emit_node(
              Case(
                s,
                arms.map(a => {
                  (a.0, optimize_nodes(a.1, autoescape, allow_const_out~))
                }),
                optimize_nodes(otherwise, autoescape, allow_const_out~),
              ),
            )
          other => emit_node(other)
        }
      }
    }
  }
  flush_text()
  out
}
