// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
// PG08: @moonknob.Merge resolve, loop_iters/macro_calls caps, @moonward.ErrorClass
test "PG08 moonknob resolve merges Format, Limits, and Settings" {
  let fmt = @moonpug.Format::resolve(
    base=@moonpug.html,
    trim_blocks=true,
    keep_trailing_newline=true,
  )
  assert_eq(fmt.lang, "html")
  assert_true(fmt.autoescape)
  assert_true(fmt.trim_blocks)
  assert_true(fmt.keep_trailing_newline)
  let base_wins = @moonpug.Format::resolve(
    base=@moonpug.pug,
    lang="html",
    wins=@moonknob.Wins::Base,
  )
  assert_eq(base_wins.lang, "pug")
  let lim = @moonpug.Limits::resolve(
    base=@moonpug.limits,
    loop_iters=42,
    macro_calls=7,
  )
  assert_eq(lim.loop_iters, 42)
  assert_eq(lim.macro_calls, 7)
  assert_eq(lim.depth, @moonpug.limits.depth)
  let cfg = @moonpug.Settings::resolve(
    base=@moonpug.settings,
    force=true,
    limits=lim,
  )
  assert_true(cfg.force)
  assert_eq(cfg.limits.loop_iters, 42)
}

///|
test "PG08 loop_iters and macro_calls budgets raise Exceeded with ErrorClass::Exceeded" {
  let tight_loop = @moonpug.Settings::resolve(
    limits=@moonpug.Limits::resolve(loop_iters=3),
  )
  let loop_res : Result[String, @spec.Refused] = Ok(
    @moonpug.render(
      "{% for i in [1,2,3,4,5] %}{{ i }}{% endfor %}",
      Json::object(Map([])),
      settings=tight_loop,
    ),
  ) catch {
    e => Err(e)
  }
  match loop_res {
    Err(e) => {
      assert_eq(e.error_class(), @moonward.ErrorClass::Exceeded)
      let classified : &@moonward.ErrorClassified = e
      assert_eq(classified.error_class(), @moonward.ErrorClass::Exceeded)
      assert_true(e.cause() is Exceeded(limit=3, got=4, ..))
    }
    Ok(s) => fail("expected loop_iters Exceeded, got \{s}")
  }
  let tight_macro = @moonpug.Settings::resolve(
    limits=@moonpug.Limits::resolve(macro_calls=2),
  )
  let macro_res : Result[String, @spec.Refused] = Ok(
    @moonpug.render(
      "{% macro m() %}x{% endmacro %}{{ m() }}{{ m() }}{{ m() }}",
      Json::object(Map([])),
      settings=tight_macro,
    ),
  ) catch {
    e => Err(e)
  }
  match macro_res {
    Err(e) => {
      assert_eq(e.error_class(), @moonward.ErrorClass::Exceeded)
      assert_true(e.cause() is Exceeded(limit=2, got=3, ..))
    }
    Ok(s) => fail("expected macro_calls Exceeded, got \{s}")
  }
  let syntax_err : Result[String, @spec.Refused] = Ok(
    @moonpug.render("{{ 1 + }}", Json::object(Map([]))),
  ) catch {
    e => Err(e)
  }
  match syntax_err {
    Err(e) => assert_eq(e.error_class(), @moonward.ErrorClass::Refused)
    Ok(_) => fail("expected syntax error")
  }
}

///|
// PG09: Full (line, col, end_line, end_col) Span tracking on AST Node & Expr
test "PG09 AST nodes and expressions carry exact source spans" {
  let reading : @syntax.Reading = {
    lang: @syntax.html,
    force: false,
    template: "span.html",
    line: 1,
    options: @syntax.options,
    safe: true,
    shortcuts: Map([(".", "class"), ("#", "id")]),
    langs: _ => None,
    tags: _ => None,
  }
  let nodes = @syntax.read("hi\n{{ user.name }}", reading)
  let mut found_out = false
  for node in nodes {
    if node.unwrap_span() is Out(expr) {
      found_out = true
      guard node.span() is Some(ns) else { fail("expected span on Out node") }
      assert_eq(ns.line, 2)
      assert_eq(ns.col, 1)
      assert_eq(ns.end_line, 2)
      assert_true(ns.end_col >= 15)
      guard expr.span() is Some(es) else { fail("expected span on Expr") }
      assert_eq(es.line, 2)
      assert_eq(es.col, 4)
      assert_true(es.end_col > es.col)
    }
  }
  assert_true(found_out)
}

///|
// PG13: Context-sensitive XSS auto-escaping across HTML5 and Pug
test "PG13 context-sensitive XSS auto-escaping blocks URL, attr, JS, and CSS injections" {
  // 1. URL scheme whitelist in HTML href/src (including case/whitespace/control obfuscation)
  for
    bad in [
      "javascript:alert(1)", "JaVaScRiPt:alert(1)", "  \t\nj\ra\u{00}vascript:alert(1)",
      "vbscript:msgbox(1)", "data:text/html,<script>alert(1)</script>",
    ] {
    let out = @moonpug.render("<a href=\"{{ u }}\">x</a>", { "u": bad })
    assert_eq(out, "<a href=\"#ZmoonpugZ\">x</a>")
    let pug_out = @moonpug.render(
      "a(href=u) x",
      { "u": bad },
      format=@moonpug.pug,
    )
    assert_eq(pug_out, "<a href=\"#ZmoonpugZ\">x</a>")
  }
  // Safe URLs pass through cleanly
  for
    good in [
      "/docs/start", "https://example.com/a?x=1&y=2", "mailto:hi@example.com", "#section",
    ] {
    let out = @moonpug.render("<a href=\"{{ u }}\">x</a>", { "u": good })
    assert_true(!out.contains("#ZmoonpugZ"))
  }
  // 2. Unquoted HTML attribute prevents attribute-injection breakout
  let unq = @moonpug.render("<div title={{ v }}></div>", {
    "v": "ok onclick=alert(1)",
  })
  assert_eq(unq, "<div title=ok&#32;onclick&#61;alert(1)></div>")
  // 3. <script> JsLiteral escapes </script>, quotes, and U+2028/U+2029
  let js = @moonpug.render("<script>const x = \"{{ s }}\";</script>", {
    "s": "</script><img onerror=1>\u{2028}\u{2029}",
  })
  assert_true(!js.contains("</script><img"))
  assert_true(js.contains("\\u003c\\/script\\u003e"))
  assert_true(js.contains("\\u2028\\u2029"))
  // 4. <style> and style= CssValue neutralize expression() / url(javascript:) / </style>
  let css1 = @moonpug.render("<style>a { background: {{ bg }}; }</style>", {
    "bg": "url(javascript:alert(1))",
  })
  assert_eq(css1, "<style>a { background: #ZmoonpugZ; }</style>")
  let css2 = @moonpug.render("<style>a { content: {{ v }}; }</style>", {
    "v": "</style><script>alert(1)</script>",
  })
  assert_true(!css2.contains("</style><script>"))
  // 5. Pug <script> body interpolation uses JsLiteral context
  let pug_js = @moonpug.render(
    "script\n  | var s = \"#{v}\";",
    { "v": "</script><b>" },
    format=@moonpug.pug,
  )
  assert_true(!pug_js.contains("</script><b>"))
  assert_true(pug_js.contains("\\u003c\\/script\\u003e"))
}

///|
// PG14: Open RenderSink + Template::render_to enforcing Limits.write in-loop
test "PG14 streaming RenderSink adapters and in-loop Limits.write abort" {
  let env = @moonpug.Env::new()
  let tpl = env.compile("Hello {{ name }}!")
  // StringSink
  let ss = @spec.StringSink::new()
  tpl.render_to(ss, { "name": "Ada" })
  assert_eq(ss.to_string(), "Hello Ada!")
  assert_true(ss.write_count() >= 1)
  // BufferSink & @buffer.Buffer direct impl
  let bs = @spec.BufferSink::new()
  tpl.render_to(bs, { "name": "Ada" })
  assert_eq(bs.to_bytes(), b"Hello Ada!")
  let raw_buf = @buffer.Buffer()
  tpl.render_to(raw_buf, { "name": "Ada" })
  assert_eq(raw_buf.to_bytes(), b"Hello Ada!")
  // CallbackSink with flush hook
  let chunks : Array[String] = []
  let flushed = Ref(false)
  let cb = @spec.CallbackSink::new(chunk => chunks.push(chunk.to_owned()), on_flush=() => {
    flushed.val = true
  })
  tpl.render_to(cb, { "name": "Ada" })
  assert_eq(chunks.join(""), "Hello Ada!")
  assert_true(flushed.val)
  // In-loop Limits.write aborts BEFORE writing overflowing chunk to sink
  let tight_env = @moonpug.Env::new(
    settings=@moonpug.Settings::resolve(
      limits=@moonpug.Limits::resolve(write=10),
    ),
  )
  let big = tight_env.compile("{% for i in range(100) %}12345{% endfor %}")
  let received = Ref(0)
  let probe = @spec.CallbackSink::new(chunk => received.val += chunk.length())
  let res : Result[Unit, @spec.Refused] = try {
    big.render_to(probe, Json::object(Map([])))
    Ok(())
  } catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
  assert_true(received.val <= 10)
}

///|
// PG15: HTMX / Islands partial block rendering
test "PG15 render_block evaluates top-level setup and renders only target inherited block" {
  let side_effect = Ref(0)
  let loader = @spec.MapLoader::from_array([
    (
      "base.html", "{% set brand = 'Moon' %}<html><header>{{ bump() }}{% block header %}{% endblock %}</header><tbody>{% block rows %}base{% endblock %}</tbody></html>",
    ),
    (
      "page.html", "{% extends 'base.html' %}{% set prefix = '#' %}{% macro cell(v) %}<td>{{ prefix }}{{ v }}</td>{% endmacro %}{% block header %}<h1>{{ brand }}</h1>{% endblock %}{% block rows %}{% for item in items %}<tr>{{ cell(item) }}</tr>{% endfor %}{% endblock %}",
    ),
  ])
  let env = @moonpug.Env::new().with_loader(loader)
  env.add_global(
    "bump",
    @spec.Value::func("bump", (_, _, _) => {
      side_effect.val += 1
      Text("BUMP")
    }),
  )
  let page = env.template("page.html")
  let data : Json = { "items": ["a", "b"] }
  let fragment = page.render_block("rows", data)
  assert_eq(fragment, "<tr><td>#a</td></tr><tr><td>#b</td></tr>")
  // Outer layout <header> and {{ bump() }} must NOT have executed during render_block!
  assert_eq(side_effect.val, 0)
  // Matches the corresponding subtree inside full page render
  let full = page.render(data)
  assert_true(full.contains("<tbody>" + fragment + "</tbody>"))
  assert_eq(side_effect.val, 1)
  // Streaming variant render_block_to
  let sink = @spec.StringSink::new()
  page.render_block_to(sink, "rows", data)
  assert_eq(sink.to_string(), fragment)
}

///|
// PG16: Open Loader (MapLoader, PrefixLoader, ChainLoader) + @moonglob traversal jail
test "PG16 Loader compositions and moonglob path traversal jail" {
  let theme = @spec.MapLoader::from_array([
    ("card.html", "<div class=\"theme\">{{ x }}</div>"),
  ])
  let fallback = @spec.MapLoader::from_array([
    ("card.html", "<div>{{ x }}</div>"),
    ("footer.html", "<footer>ok</footer>"),
  ])
  let admin = @spec.MapLoader::from_array([("index.html", "<h1>Admin</h1>")])
  let prefixed = @spec.PrefixLoader::new(
    Map([("admin", (admin : &@spec.Loader))]),
  )
  let chain = @spec.ChainLoader::new([theme, prefixed, fallback])
  let env = @moonpug.Env::new().with_loader(chain)
  assert_eq(
    env.template("card.html").render({ "x": "hi" }),
    "<div class=\"theme\">hi</div>",
  )
  let empty = Json::object(Map([]))
  assert_eq(env.template("footer.html").render(empty), "<footer>ok</footer>")
  assert_eq(env.template("admin/index.html").render(empty), "<h1>Admin</h1>")
  // Hot-reload via MapLoader::insert bumping fingerprint (is_up_to_date)
  theme.insert("card.html", "<article>{{ x }}</article>")
  assert_eq(
    env.template("card.html").render({ "x": "v2" }),
    "<article>v2</article>",
  )
  // Traversal attacks must be refused (even with ignore missing!)
  for
    bad_path in [
      "../secret.txt", "a/../../secret.txt", "/etc/passwd", "C:/Windows/win.ini",
      "a\\b.html",
    ] {
    let direct : Result[String, @spec.Refused] = Ok(
      env.template(bad_path).render(empty),
    ) catch {
      e => Err(e)
    }
    assert_true(direct is Err(_))
    let inc : Result[String, @spec.Refused] = Ok(
      env
      .compile("{% include '" + bad_path + "' ignore missing %}")
      .render(empty),
    ) catch {
      e => Err(e)
    }
    assert_true(inc is Err(_))
  }
}

///|
// PG17: Cross-file TemplateFrame call stack, caret diagnostics, and ToJson
test "PG17 cross-file call stack frames, caret diagnostic, and ToJson" {
  let loader = @spec.MapLoader::from_array([
    ("layout.html", "<div>{% block body %}{% endblock %}</div>"),
    (
      "page.html", "{% extends 'layout.html' %}\n{% block body %}\n{% include 'part.html' %}\n{% endblock %}",
    ),
    (
      "part.html", "{% macro boom() %}\n{{ missing_var }}\n{% endmacro %}\n{{ boom() }}",
    ),
  ])
  let env = @moonpug.Env::new().with_loader(loader)
  let empty = Json::object(Map([]))
  let res : Result[String, @spec.Refused] = Ok(
    env.template("page.html").render(empty),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(err) => {
      let frames = err.frames()
      assert_true(frames.length() >= 3)
      let diag = err.format_diagnostic(loader~)
      assert_true(diag.contains("missing_var is undefined"))
      assert_true(diag.contains("part.html:2"))
      assert_true(diag.contains("{{ missing_var }}"))
      assert_true(diag.contains("^"))
      assert_true(diag.contains("stack trace:"))
      assert_true(diag.contains("macro boom"))
      assert_true(diag.contains("include 'part.html'"))
      let j = err.to_json()
      guard j is Object(fields) else { fail("expected JSON object") }
      assert_eq(fields.get("kind"), Some(Json::string("unknown")))
      assert_eq(fields.get("error_class"), Some(Json::string("Refused")))
      guard fields.get("frames") is Some(Array(arr)) else {
        fail("expected frames array in JSON")
      }
      assert_true(arr.length() >= 3)
    }
    Ok(s) => fail("expected error, got \{s}")
  }
}

///|
// PG18: Static AST introspection (undeclared_variables & referenced_templates)
test "PG18 undeclared_variables and referenced_templates static introspection" {
  let env = @moonpug.Env::new()
  let tpl = env.compile(
    (
      #|{% extends 'base.html' %}
      #|{% from 'macros.html' import pill as badge %}
      #|{% set local_val = prefix ~ '!' %}
      #|{% macro render_row(arg) %}{{ arg }}{{ outer_ctx }}{% endmacro %}
      #|{% for item in items %}{{ loop.index }}: {{ item }} {{ local_val }} {{ badge(item) }}{% endfor %}
      #|{% with temp = 1 %}{{ temp }}{{ extra_var }}{% endwith %}
      #|{% include ['custom.html', 'default.html'] %}
    ),
  )
  assert_eq(tpl.undeclared_variables(), [
    "extra_var", "items", "outer_ctx", "prefix",
  ])
  assert_eq(tpl.referenced_templates(), [
    "base.html", "macros.html", "custom.html", "default.html",
  ])
}

///|
// PG21: Compile-time constant folding and adjacent static chunk coalescing
test "PG21 constant folding and chunk coalescing reduce RenderSink write calls by >40%" {
  let env = @moonpug.Env::new()
  // Static-heavy Pug page: without coalescing each tag/attr/close emits ~30+ writes;
  // with coalescing it collapses into 3 writes (prefix + dynamic name + suffix)!
  let pug_tpl = env.compile(
    (
      #|div.page
      #|  header.top
      #|    h1 Welcome
      #|    nav.menu
      #|      a(href="/home") Home
      #|      a(href="/docs") Docs
      #|      a(href="/about") About
      #|  main.content
      #|    p Hello #{name}
      #|  footer.foot
      #|    span Copyright 2026
    ),
    format=@moonpug.pug,
  )
  let sink = @spec.StringSink::new()
  pug_tpl.render_to(sink, { "name": "Ada" })
  assert_eq(
    sink.to_string(),
    "<div class=\"page\"><header class=\"top\"><h1>Welcome</h1><nav class=\"menu\"><a href=\"/home\">Home</a><a href=\"/docs\">Docs</a><a href=\"/about\">About</a></nav></header><main class=\"content\"><p>Hello Ada</p></main><footer class=\"foot\"><span>Copyright 2026</span></footer></div>",
  )
  // 11 nested elements would otherwise take > 33 write_str calls; coalesced takes <= 3 (>90% reduction!)
  assert_true(sink.write_count() <= 3)
  // HTML template with constant arithmetic & string literals folds into 1 write_str call
  let html_tpl = env.compile(
    "<p>{{ 'Hello' ~ ' ' ~ 'World' }}: {{ 2 + 3 * 4 }}</p><div>{{ 'static' }}</div>",
  )
  let hsink = @spec.StringSink::new()
  let empty = Json::object(Map([]))
  html_tpl.render_to(hsink, empty)
  assert_eq(hsink.to_string(), "<p>Hello World: 14</p><div>static</div>")
  assert_eq(hsink.write_count(), 1)
}

///|
// PG22: Host.csp_nonce auto-injection & HTML-safe tojson/json_script
test "PG22 Host.csp_nonce injects nonce on script/style and tojson/json_script escape breakout chars" {
  let host : @moonpug.Host = {
    ..@moonpug.host,
    csp_nonce: Some(() => "r4nd0m-nonce"),
  }
  let html_out = @moonpug.render(
    "<script>console.log(1)</script><script nonce=\"keep\">2</script><style>body{}</style>{{ csp_nonce() }}",
    Json::object(Map([])),
    host~,
  )
  assert_eq(
    html_out, "<script nonce=\"r4nd0m-nonce\">console.log(1)</script><script nonce=\"keep\">2</script><style nonce=\"r4nd0m-nonce\">body{}</style>r4nd0m-nonce",
  )
  let pug_out = @moonpug.render(
    "script\n  | alert(1)\nstyle\n  | p { color: red; }\nscript(nonce='mine')\n  | ok()",
    Json::object(Map([])),
    format=@moonpug.pug,
    host~,
  )
  assert_eq(
    pug_out, "<script nonce=\"r4nd0m-nonce\">alert(1)</script><style nonce=\"r4nd0m-nonce\">p { color: red; }</style><script nonce=\"mine\">ok()</script>",
  )
  // HTML-safe tojson & json_script escape < > & U+2028 U+2029
  let payload = "</script><img onerror=1>&'\u{2028}\u{2029}"
  let tj = @moonpug.render("<script>const d = {{ p|tojson }};</script>", {
    "p": payload,
  })
  assert_true(!tj.contains("</script><img"))
  assert_true(tj.contains("\\u003c"))
  assert_true(tj.contains("\\u003e"))
  assert_true(tj.contains("\\u0026"))
  assert_true(tj.contains("\\u2028"))
  assert_true(tj.contains("\\u2029"))
  let js_tag = @moonpug.render("{{ p|json_script('cfg') }}", { "p": payload })
  assert_true(!js_tag.contains("</script><img"))
  assert_true(js_tag.contains("\\u003C"))
  assert_true(js_tag.contains("\\u003E"))
  assert_true(js_tag.contains("\\u0026"))
  assert_true(js_tag.contains("\\u2028"))
  assert_true(js_tag.contains("\\u2029"))
}
