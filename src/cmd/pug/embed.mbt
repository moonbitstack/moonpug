// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Validate every template file inside an embedded directory at compile time
/// and emit a zero-filesystem `EmbeddedLoader` implementation for `name`.
fn emit_embed(
  dirs : Map[String, Array[(String, String)]],
  name : String,
  public : Bool,
  args : @attr.Args,
  file : String,
) -> String raise {
  let dir = match args.str("dir") {
    Some(d) => d
    None => fail("\{file}: #pug.embed on `\{name}` requires `dir=\"...\"`")
  }
  let entries = match dirs.get(dir) {
    Some(es) => es
    None =>
      fail(
        "\{file}: #pug.embed(dir=\{qstr(dir)}) directory not found or unreadable",
      )
  }
  let prefix = args.str("prefix").unwrap_or("")
  let env = @moonpug.Env::new()
  let validated : Array[(String, String)] = []
  for pair in entries {
    let (rel, source) = pair
    let logical = if prefix.is_empty() { rel } else { prefix + "/" + rel }
    let safe = @spec.sanitize_template_name(logical) catch {
      e => fail("\{file}: #pug.embed invalid template path `\{logical}`: \{e}")
    }
    // Compile-time syntax check: fail codegen immediately if any template is malformed.
    ignore(
      env.compile(source, name=safe) catch {
        e => fail("\{file}: #pug.embed failed syntax check for `\{safe}`: \{e}")
      },
    )
    validated.push((safe, source))
  }
  validated.sort_by((a, b) => a.0.compare(b.0))
  let vis = if public { "pub " } else { "" }
  let map_entries : Array[String] = []
  let name_entries : Array[String] = []
  let match_arms : Array[String] = []
  for pair in validated {
    let (k, v) = pair
    let qk = qstr(k)
    let qv = qstr(v)
    map_entries.push("    (\{qk}, \{qv}),")
    name_entries.push("    \{qk},")
    match_arms.push(
      "    \{qk} => Some(@spec.TemplateSource::new(\{qk}, \{qv}, fingerprint=\"embedded\"))",
    )
  }
  let entries_body = map_entries.join("\n")
  let names_body = name_entries.join("\n")
  let arms_body = match_arms.join("\n")
  let impl_vis = if public { "pub " } else { "" }
  (
    $|\{vis}fn \{name}::sources() -> Map[String, String] {
    $|  Map([
    $|\{entries_body}
    $|  ])
    $|}
    $|
    $|\{vis}fn \{name}::names() -> Array[String] {
    $|  [
    $|\{names_body}
    $|  ]
    $|}
    $|
    $|\{vis}fn \{name}::loader() -> @spec.MapLoader {
    $|  @spec.MapLoader::new(\{name}::sources())
    $|}
    $|
    $|\{impl_vis}impl @spec.Loader for \{name} with fn get_source(_, template_name) {
    $|  let safe = @spec.sanitize_template_name(template_name) catch { _ => return None }
    $|  match safe {
    $|\{arms_body}
    $|    _ => None
    $|  }
    $|}
  )
}
