///|
/// One template source returned by a `Loader`, carrying its canonical name,
/// raw text, and an optional version fingerprint for `Loader::is_up_to_date`.
#derive(Eq, Debug)
pub(all) struct TemplateSource {
  /// Canonical sandboxed template name.
  name : String
  /// Template source text.
  source : String
  /// Opaque fingerprint (hash, mtime, or revision string) checked by `is_up_to_date`.
  fingerprint : String
}

///|
pub extend TemplateSource with Eq::{equal, not_equal}

///|
pub extend TemplateSource with Debug::{to_repr}

///|
/// Create a `TemplateSource` with an optional `fingerprint` (defaults to `""`).
pub fn TemplateSource::new(
  name : String,
  source : String,
  fingerprint~ : String = "",
) -> TemplateSource {
  { name, source, fingerprint, }
}

///|
/// Validate and normalize a logical template name through `@moonglob.jail_resolve`,
/// rejecting parent traversals (`../`), absolute paths, drive prefixes,
/// backslashes, NUL bytes, and reserved device names.
pub fn sanitize_template_name(name : String) -> String raise Refused {
  if name.is_empty() {
    raise invalid("unsafe template path: empty template name")
  }
  let resolved = @moonglob.jail_resolve(".", name) catch {
    e => raise invalid("unsafe template path \{repr_text(name)}: \{e}")
  }
  if resolved.is_empty() || resolved == "." {
    raise invalid("unsafe template path \{repr_text(name)}")
  }
  resolved
}

///|
/// Open template loader contract for dynamic, in-memory, prefixed, and
/// chained template lookup without coupling the engine to any filesystem.
pub(open) trait Loader {
  /// Look up a template by its sanitized relative name.
  fn get_source(Self, String) -> TemplateSource?
  /// Report whether a previously compiled template with `fingerprint` is still current.
  fn is_up_to_date(Self, String, String) -> Bool = _
}

///|
impl Loader with fn is_up_to_date(_, _, _) {
  true
}

///|
/// In-memory `Map`-backed `Loader`.
struct MapLoader {
  templates : Map[String, String]
  versions : Map[String, Int32]
}

///|
/// Create a `MapLoader` from an existing map of template names to sources.
pub fn MapLoader::new(templates : Map[String, String]) -> MapLoader {
  let copy : Map[String, String] = Map([])
  let versions : Map[String, Int32] = Map([])
  for k, v in templates {
    copy[k] = v
    versions[k] = 1
  }
  { templates: copy, versions, }
}

///|
/// Create a `MapLoader` from `(name, source)` pairs.
pub fn MapLoader::from_array(entries : Array[(String, String)]) -> MapLoader {
  MapLoader::new(Map::from_array(entries))
}

///|
/// Insert or update a template in this loader, bumping its fingerprint so
/// `Env` recompiles it on next lookup.
pub fn MapLoader::insert(
  self : MapLoader,
  name : String,
  source : String,
) -> Unit {
  self.templates[name] = source
  let next = self.versions.get(name).unwrap_or(0) + 1
  self.versions[name] = next
}

///|
pub impl Loader for MapLoader with fn get_source(self, name) {
  let safe = sanitize_template_name(name) catch { _ => return None }
  match self.templates.get(safe) {
    Some(source) => {
      let fp = self.versions.get(safe).unwrap_or(1).to_string()
      Some(TemplateSource::new(safe, source, fingerprint=fp))
    }
    None => None
  }
}

///|
pub impl Loader for MapLoader with fn is_up_to_date(self, name, fingerprint) {
  let safe = sanitize_template_name(name) catch { _ => return false }
  match self.versions.get(safe) {
    Some(v) => v.to_string() == fingerprint
    None => false
  }
}

///|
/// Dispatches template names of the form `<prefix><delimiter><rest>` to
/// sub-loaders registered per prefix.
struct PrefixLoader {
  mapping : Map[String, &Loader]
  delimiter : String
}

///|
/// Create a `PrefixLoader` routing names by leading prefix before `delimiter`
/// (defaults to `"/"`).
pub fn PrefixLoader::new(
  mapping : Map[String, &Loader],
  delimiter~ : String = "/",
) -> PrefixLoader {
  { mapping: mapping.copy(), delimiter, }
}

///|
fn PrefixLoader::route(
  self : PrefixLoader,
  name : String,
) -> (&Loader, String)? {
  let safe = sanitize_template_name(name) catch { _ => return None }
  guard safe.find(self.delimiter) is Some(at) else { return None }
  let prefix = safe[:at].to_owned()
  let rest = safe[at + self.delimiter.length():].to_owned()
  if rest.is_empty() {
    return None
  }
  match self.mapping.get(prefix) {
    Some(loader) => Some((loader, rest))
    None => None
  }
}

///|
pub impl Loader for PrefixLoader with fn get_source(self, name) {
  match self.route(name) {
    Some((loader, rest)) =>
      match loader.get_source(rest) {
        Some(src) => Some({ ..src, name, })
        None => None
      }
    None => None
  }
}

///|
pub impl Loader for PrefixLoader with fn is_up_to_date(self, name, fingerprint) {
  match self.route(name) {
    Some((loader, rest)) => loader.is_up_to_date(rest, fingerprint)
    None => false
  }
}

///|
/// Tries a sequence of child `Loader` instances in order; the first match wins.
struct ChainLoader {
  loaders : Array[&Loader]
}

///|
/// Create a `ChainLoader` trying `loaders` from first to last.
pub fn ChainLoader::new(loaders : Array[&Loader]) -> ChainLoader {
  { loaders: loaders.copy(), }
}

///|
pub impl Loader for ChainLoader with fn get_source(self, name) {
  let safe = sanitize_template_name(name) catch { _ => return None }
  for loader in self.loaders {
    if loader.get_source(safe) is Some(src) {
      return Some(src)
    }
  }
  None
}

///|
pub impl Loader for ChainLoader with fn is_up_to_date(self, name, fingerprint) {
  let safe = sanitize_template_name(name) catch { _ => return false }
  for loader in self.loaders {
    if loader.get_source(safe) is Some(_) {
      return loader.is_up_to_date(safe, fingerprint)
    }
  }
  false
}

///|
/// Wraps a legacy `(String) -> String?` callback as a `Loader`.
struct FuncLoader {
  load : (String) -> String?
}

///|
/// Wrap a lookup function as a `Loader`.
pub fn FuncLoader::new(load : (String) -> String?) -> FuncLoader {
  { load, }
}

///|
pub impl Loader for FuncLoader with fn get_source(self, name) {
  let safe = sanitize_template_name(name) catch { _ => return None }
  match (self.load)(safe) {
    Some(source) => Some(TemplateSource::new(safe, source))
    None => None
  }
}
