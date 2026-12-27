// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "pug.template inline HTML source generates typed render_to and verifies syntax" {
  let src =
    #|#pug.template(source="<h1>{{ title }}</h1><a href=\"{{ url }}\">{{ label }}</a><ul>{% for item in items %}<li>{{ item }}</li>{% endfor %}</ul>")
    #|pub struct Page {
    #|  title : String
    #|  url : String
    #|  label : String
    #|  items : Array[String]
    #|}
  let rendered = @gen.render(PugGenerator::new(), [("page.mbt", src)])
  @gen.verify_generated_source(rendered, file="page.g.mbt")
  assert_true(rendered.contains("pub fn Page::render_to"))
  assert_true(rendered.contains("pub fn Page::render"))
  assert_true(rendered.contains("self.title"))
  assert_true(rendered.contains("UrlHrefSrc"))
  assert_true(rendered.contains("for item in self.items"))
}

///|
test "pug.template with path and pug format generates element writes" {
  let src =
    #|#pug.template(path="card.pug")
    #|pub struct Card {
    #|  title : String
    #|  href : String
    #|}
  let files = Map([("card.pug", "div.card\n  a(href=href)= title")])
  let rendered = @gen.render(PugGenerator::new(files~), [("card.mbt", src)])
  @gen.verify_generated_source(rendered, file="card.g.mbt")
  assert_true(rendered.contains("pub fn Card::render_to"))
  assert_true(rendered.contains("self.href"))
  assert_true(rendered.contains("self.title"))
  assert_true(rendered.contains("UrlHrefSrc"))
}

///|
test "pug.template rejects unknown struct field at codegen time" {
  let src =
    #|#pug.template(source="<p>{{ usr_name }}</p>")
    #|pub struct User {
    #|  user_name : String
    #|}
  let res : Result[String, Error] = Ok(
    @gen.render(PugGenerator::new(), [("user.mbt", src)]),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(e) => assert_true(e.to_string().contains("usr_name"))
    Ok(_) => fail("expected unknown field error")
  }
}

///|
test "pug.embed validates directory templates and generates EmbeddedLoader" {
  let src =
    #|#pug.embed(dir="templates")
    #|pub struct SiteAssets {}
  let dirs = Map([
    (
      "templates",
      [
        ("base.html", "<html>{% block body %}{% endblock %}</html>"),
        ("home.pug", "h1= title"),
      ],
    ),
  ])
  let rendered = @gen.render(PugGenerator::new(dirs~), [("assets.mbt", src)])
  @gen.verify_generated_source(rendered, file="assets.g.mbt")
  assert_true(rendered.contains("pub fn SiteAssets::loader()"))
  assert_true(rendered.contains("impl @spec.Loader for SiteAssets"))
  assert_true(rendered.contains("base.html"))
  assert_true(rendered.contains("home.pug"))
}

///|
test "pug.embed fails build immediately on syntax error inside embedded directory" {
  let src =
    #|#pug.embed(dir="broken")
    #|pub struct BrokenAssets {}
  let dirs = Map([("broken", [("bad.html", "{{ 1 + }}")])])
  let res : Result[String, Error] = Ok(
    @gen.render(PugGenerator::new(dirs~), [("broken.mbt", src)]),
  ) catch {
    e => Err(e)
  }
  match res {
    Err(e) => assert_true(e.to_string().contains("bad.html"))
    Ok(_) => fail("expected syntax failure on broken embedded template")
  }
}

///|
// Demonstrate compiled typed template output matches dynamic Env byte-for-byte.
struct DemoPage {
  title : String
  url : String
  items : Array[String]
}

///|
fn DemoPage::render_to(
  self : DemoPage,
  sink : &@spec.RenderSink,
) -> Unit raise @spec.Refused {
  sink.write_str("<h1>"[:])
  sink.write_str(
    @spec.escape_in_context(self.title, @spec.EscapeContext::HtmlText)[:],
  )
  sink.write_str("</h1><a href=\""[:])
  sink.write_str(
    @spec.escape_in_context(self.url, @spec.EscapeContext::UrlHrefSrc)[:],
  )
  sink.write_str("\">go</a><ul>"[:])
  for item in self.items {
    sink.write_str("<li>"[:])
    sink.write_str(
      @spec.escape_in_context(item, @spec.EscapeContext::HtmlText)[:],
    )
    sink.write_str("</li>"[:])
  }
  sink.write_str("</ul>"[:])
  sink.flush()
}

///|
test "typed render_to output matches dynamic Env byte-for-byte" {
  let tpl = "<h1>{{ title }}</h1><a href=\"{{ url }}\">go</a><ul>{% for item in items %}<li>{{ item }}</li>{% endfor %}</ul>"
  let page : DemoPage = {
    title: "A <B> & C",
    url: "javascript:alert(1)",
    items: ["x", "<y>"],
  }
  let sink = @spec.StringSink::new()
  page.render_to(sink)
  let data : Json = {
    "title": "A <B> & C",
    "url": "javascript:alert(1)",
    "items": ["x", "<y>"],
  }
  let dynamic = @moonpug.render(tpl, data)
  assert_eq(sink.to_string(), dynamic)
  assert_eq(
    sink.to_string(),
    "<h1>A &lt;B&gt; &amp; C</h1><a href=\"#ZmoonpugZ\">go</a><ul><li>x</li><li>&lt;y&gt;</li></ul>",
  )
}
