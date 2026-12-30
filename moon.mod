name = "moonbitstack/moonpug"

version = "0.7.1"

readme = "README.md"

repository = "https://github.com/moonbitstack/moonpug"

license = "Apache-2.0"

keywords = [
  "template",
  "template-engine",
  "templating",
  "html",
  "html5",
  "pug",
  "jade",
  "markdown",
  "commonmark",
  "gfm",
  "markup",
  "html-escape",
  "whitespace-control",
  "jinja",
  "jinja2",
  "twig",
  "django",
  "liquid",
  "slim",
  "static-site-generator",
  "ssg",
  "code-generation",
  "render",
  "renderer",
  "view",
  "tera",
  "askama",
  "handlebars",
  "xss",
  "autoescape",
  "streaming",
  "htmx",
]

description = "A template engine for MoonBit: HTML, Pug and Markdown pages over one expression language."

source = "src"

import {
  "moonbitstack/moondate@0.6.1",
  "moonbitstack/moonmd@0.4.1",
  "moonbitstack/moonjson@0.8.1",
  "moonbitstack/moonucd@0.4.1",
  "moonbitstack/mooni18n@0.4.1",
  "moonbitstack/moonknob@0.5.1",
  "moonbitstack/moonglob@0.4.1",
  "moonbitstack/moonward@0.5.1",
  "moonbitstack/moonast@0.6.1",
  "moonbitlang/async@0.22.11",
}

preferred_target = "wasm-gc"
