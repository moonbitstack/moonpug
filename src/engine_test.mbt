// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
struct UpperEngine {
  templates : Map[String, String]
}

///|
impl @moonpug.TemplateEngine for UpperEngine with fn render_values(
  self,
  name,
  context,
) {
  match self.templates.get(name) {
    Some(body) => @moonpug.TemplateEngine::render_source(self, body[:], context)
    None => raise @moonpug.unknown("template", name)
  }
}

///|
impl @moonpug.TemplateEngine for UpperEngine with fn render_source(
  self,
  source,
  context,
) {
  let _ = self
  let mut out = source.to_owned()
  for k, v in context {
    out = out.replace_all(old="{{" + k + "}}", new=v.to_string())
  }
  out.to_upper()
}

///|
impl @moonpug.TemplateEngine for UpperEngine with fn has_template(self, name) {
  self.templates.contains(name)
}

///|
fn render_page(
  engine : &@moonpug.TemplateEngine,
  name : String,
) -> String raise @moonpug.Refused {
  let ctx : Map[String, @moonpug.Value] = Map([("who", Text("moon"))])
  engine.render_values(name, ctx)
}

///|
test "Env and custom TemplateEngine are interchangeable via trait object" {
  let env = @moonpug.Env::new(load=fn(name) {
    if name == "hi.html" {
      Some("<p>hi {{ who }}</p>")
    } else {
      None
    }
  })
  assert_true(env.has_template("hi.html"))
  assert_false(env.has_template("missing.html"))
  assert_eq(render_page(env, "hi.html"), "<p>hi moon</p>")
  let custom : UpperEngine = { templates: Map([("hi.html", "hi {{who}}")]), }
  assert_eq(render_page(custom, "hi.html"), "HI MOON")
  assert_eq(
    @moonpug.render_with(env, "hi.html", { "who": "world" }),
    "<p>hi world</p>",
  )
}

///|
test "Env::set_loader replaces template source and clears cache" {
  let env = @moonpug.Env::new(load=fn(name) {
    if name == "a.html" {
      Some("v1")
    } else {
      None
    }
  })
  assert_eq(env.template("a.html").render_values(Map([])), "v1")
  env.set_loader(fn(name) { if name == "a.html" { Some("v2") } else { None } })
  assert_eq(env.template("a.html").render_values(Map([])), "v2")
}

///|
test "Env::add_tag supports DIY inline and block tags in HTML and Pug frontends" {
  let env = @moonpug.Env::new()
  env.add_tag("badge", (call, pos, named, _body) => {
    let label = match pos.get(0) {
      Some(v) => call.text(v)
      None => ""
    }
    let tone = match named.get("tone") {
      Some(v) => call.text(v)
      None => "info"
    }
    "<span class=\"badge-\{@moonpug.escape(tone)}\">\{@moonpug.escape(label)}</span>"
  })
  env.add_tag("callout", block=true, (call, pos, _named, body) => {
    let title = match pos.get(0) {
      Some(v) => call.text(v)
      None => "Note"
    }
    "<aside data-title=\"\{@moonpug.escape(title)}\">\{body}</aside>"
  })

  // HTML brace syntax
  let html_out = env
    .compile(
      "{% badge \"beta\", tone=\"ok\" %}{% callout title %}hi {{ who }}{% endcallout %}",
    )
    .render({ "title": "Tip", "who": "Leo" })
  assert_eq(
    html_out, "<span class=\"badge-ok\">beta</span><aside data-title=\"Tip\">hi Leo</aside>",
  )

  // Pug indentation syntax shares the exact same custom tags
  let pug_src =
    #|{% badge "v0.6", tone="new" %}
    #|{% callout "Alert" %}
    #|  p Hello {{ who }}
  let pug_out = env
    .compile(pug_src, format=@moonpug.pug)
    .render({ "who": "Moon" })
  assert_eq(
    pug_out, "<span class=\"badge-new\">v0.6</span><aside data-title=\"Alert\"><p>Hello Moon</p></aside>",
  )
}
