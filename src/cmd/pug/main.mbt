// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct PugGenerator {
  files : Map[String, String]
  dirs : Map[String, Array[(String, String)]]
}

///|
fn PugGenerator::new(
  files~ : Map[String, String] = Map([]),
  dirs~ : Map[String, Array[(String, String)]] = Map([]),
) -> PugGenerator {
  { files, dirs, }
}

///|
let template_spec : @attr.Spec = @attr.Spec::new("pug.template")
  .optional("path", Str)
  .optional("source", Str)
  .optional("format", Str)

///|
let embed_spec : @attr.Spec = @attr.Spec::new("pug.embed")
  .required("dir", Str)
  .optional("prefix", Str)

///|
impl @gen.Generator for PugGenerator with fn name(_) {
  "moonpug"
}

///|
impl @gen.Generator for PugGenerator with fn generate(self, decls) {
  let blocks : Array[String] = []
  for decl in decls {
    match decl {
      Struct(name~, fields~, attrs~, public~, file~, ..) => {
        if @attr.find(attrs, "pug.template") is Some(a) {
          let args = template_spec.bind(a, file~)
          blocks.push(
            emit_template(self.files, name, fields, public, args, file),
          )
        }
        if @attr.find(attrs, "pug.embed") is Some(a) {
          let args = embed_spec.bind(a, file~)
          blocks.push(emit_embed(self.dirs, name, public, args, file))
        }
      }
      _ => ()
    }
  }
  if blocks.is_empty() {
    @quote.join([])
  } else {
    @quote.items(blocks.join("\n\n")).render()
  }
}

///|
fn dirname_of(path : String) -> String {
  match path.rev_find("/") {
    Some(i) => path[:i].to_owned()
    None =>
      match path.rev_find("\\") {
        Some(i) => path[:i].to_owned()
        None => "."
      }
  }
}

///|
fn join_rel(base : String, rel : String) -> String {
  if rel.has_prefix("/") ||
    rel.has_prefix("\\") ||
    (rel.length() > 1 && rel.get_char(1) is Some(':')) {
    rel
  } else if base == "." || base.is_empty() {
    rel
  } else {
    base + "/" + rel
  }
}

///|
async fn collect_dir(
  root : String,
  prefix : String,
  out : Array[(String, String)],
) -> Unit {
  let entries = @fs.readdir(root, sort=true)
  for entry in entries {
    let full = join_rel(root, entry)
    let rel = if prefix.is_empty() { entry } else { prefix + "/" + entry }
    match @fs.kind(full) {
      Directory => collect_dir(full, rel, out)
      Regular => {
        let text = @fs.read_file(full).text()
        out.push((rel, text))
      }
      _ => ()
    }
  }
}

///|
async fn preload(
  args : ArrayView[String],
) -> (Map[String, String], Map[String, Array[(String, String)]]) {
  let files : Map[String, String] = Map([])
  let dirs : Map[String, Array[(String, String)]] = Map([])
  let mut base_dir : String? = None
  let inputs : Array[String] = []
  let mut i = 0
  while i < args.length() {
    match args[i] {
      "-C" if i + 1 < args.length() => {
        base_dir = Some(args[i + 1])
        i += 2
      }
      "-o" | "--out-dir" if i + 1 < args.length() => i += 2
      arg if arg.has_prefix("-") => i += 1
      arg => {
        inputs.push(arg)
        i += 1
      }
    }
  }
  for raw in inputs {
    let path = match base_dir {
      Some(d) => join_rel(d, raw)
      None => raw
    }
    if !@fs.exists(path) {
      continue
    }
    let src = @fs.read_file(path).text()
    let decls = @gen.read(path, src) catch { _ => continue }
    let parent = dirname_of(path)
    for decl in decls {
      guard decl is Struct(attrs~, file~, ..) else { continue }
      if @attr.find(attrs, "pug.template") is Some(a) {
        let bound = template_spec.bind(a, file~) catch { _ => continue }
        if bound.str("path") is Some(tpl_path) {
          let resolved = join_rel(parent, tpl_path)
          if @fs.exists(resolved) {
            files[tpl_path] = @fs.read_file(resolved).text()
          }
        }
      }
      if @attr.find(attrs, "pug.embed") is Some(a) {
        let bound = embed_spec.bind(a, file~) catch { _ => continue }
        if bound.str("dir") is Some(dir_path) {
          let resolved = join_rel(parent, dir_path)
          if @fs.exists(resolved) {
            let collected : Array[(String, String)] = []
            collect_dir(resolved, "", collected)
            dirs[dir_path] = collected
          }
        }
      }
    }
  }
  (files, dirs)
}

///|
async fn main {
  let args = @env.args()[1:]
  let (files, dirs) = preload(args)
  @cli.run(PugGenerator::new(files~, dirs~), args)
}
