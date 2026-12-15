// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "catalog_translator and Env::set_catalog bridge mooni18n Catalog to moonpug" {
  let de = @mooni18n.Locale::parse("de-DE")
  let cat = @mooni18n.MapCatalog::new()
  cat.insert(de, "Hello", "Hallo")
  cat.insert_plural(de, "items", @mooni18n.PluralCategory::One, "1 Gegenstand")
  cat.insert_plural(
    de,
    "items",
    @mooni18n.PluralCategory::Other,
    "%(count)s Gegenstände",
  )

  let empty : Map[String, Json] = Map([])
  let rendered = @moonpug.render(
    "{% trans %}Hello{% endtrans %}",
    empty,
    translate=@moonpug.catalog_translator(cat, de),
  )
  assert_eq(rendered, "Hallo")

  let env = @moonpug.Env::new()
  env.set_catalog(cat, de)
  let tpl = env.compile(
    "{% trans count=n %}items{% pluralize %}items{% endtrans %}",
    name="items.html",
  )
  assert_eq(tpl.render({ "n": 1 }), "1 Gegenstand")
  assert_eq(tpl.render({ "n": 3 }), "3 Gegenstände")
}

///|
test "format_message resolves PO/FTL catalogs and ICU pluralization" {
  let en = @mooni18n.Locale::parse("en-US")
  let ftl =
    #|greeting = Hello, {$name}!
  let cat = @mooni18n.parse_ftl(en, ftl)
  let msg = @moonpug.format_message(cat, en, "greeting", { "name": "Leo" })
  assert_eq(msg, "Hello, Leo!")

  let po =
    #|msgid "welcome"
    #|msgstr "Welcome, {user}!"
  let po_cat = @mooni18n.parse_po(en, po)
  let msg2 = @moonpug.format_message(po_cat, en, "welcome", { "user": "HB" })
  assert_eq(msg2, "Welcome, HB!")
}
