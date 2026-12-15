// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Adapts a `@mooni18n.Catalog` and `@mooni18n.Locale` into the
/// `(singular, plural, count) -> String?` translator hook used by `Env` and
/// `render`.
pub fn catalog_translator(
  catalog : &@mooni18n.Catalog,
  locale : @mooni18n.Locale,
) -> (String, String?, Int32?) -> String? {
  fn(msg, plural, count) {
    match count {
      Some(n) => {
        let cat = @mooni18n.cardinal(locale, n)
        match catalog.lookup_plural(locale, msg, cat) {
          Some(hit) => Some(hit)
          None =>
            match catalog.lookup(locale, msg) {
              Some(hit) => Some(hit)
              None =>
                match plural {
                  Some(p) => if n == 1 { Some(msg) } else { Some(p) }
                  None => None
                }
            }
        }
      }
      None => catalog.lookup(locale, msg)
    }
  }
}

///|
/// Binds a `@mooni18n.Catalog` and `@mooni18n.Locale` as this environment's
/// translation source for `gettext` and `{% trans %}` blocks.
pub fn Env::set_catalog(
  self : Env,
  catalog : &@mooni18n.Catalog,
  locale : @mooni18n.Locale,
) -> Unit {
  self.translate = Some(catalog_translator(catalog, locale))
}

///|
/// Looks up a key (or plural form when `count` is provided) in `catalog` for
/// `locale` and formats it via `@mooni18n.format_icu`.
pub fn format_message(
  catalog : &@mooni18n.Catalog,
  locale : @mooni18n.Locale,
  key : String,
  args : Map[String, String],
  count~ : Int32? = None,
) -> String {
  let template = match count {
    Some(n) => {
      let cat = @mooni18n.cardinal(locale, n)
      match catalog.lookup_plural(locale, key, cat) {
        Some(hit) => hit
        None => catalog.lookup(locale, key).unwrap_or(key)
      }
    }
    None => catalog.lookup(locale, key).unwrap_or(key)
  }
  @mooni18n.format_icu(locale, template, args, count~)
}
