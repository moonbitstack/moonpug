///|
/// Whether an HTML attribute carries a navigable or resource URL requiring
/// scheme whitelist validation (`UrlHrefSrc`).
fn is_url_attr(name : String) -> Bool {
  match name.to_lower() {
    "href"
    | "src"
    | "action"
    | "formaction"
    | "xlink:href"
    | "poster"
    | "cite"
    | "data"
    | "background"
    | "lowsrc"
    | "dynsrc" => true
    _ => false
  }
}

///|
/// Whether a `<script type="...">` attribute denotes executable JavaScript or
/// JSON data (as opposed to HTML templates like `text/x-template`).
fn is_js_script_type(ty : String) -> Bool {
  let lower = ty.trim(chars=" \t\r\n").to_lower()
  lower.is_empty() ||
  lower == "module" ||
  lower == "text/javascript" ||
  lower == "application/javascript" ||
  lower == "text/ecmascript" ||
  lower == "application/ecmascript" ||
  lower == "application/json" ||
  lower == "application/ld+json" ||
  lower.has_suffix("+json")
}

///|
fn is_ascii_alpha(ch : Char) -> Bool {
  (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
}

///|
fn is_html_space(ch : Char) -> Bool {
  ch is (' ' | '\t' | '\n' | '\r' | '\u{0C}')
}

///|
fn is_tag_name_char(ch : Char) -> Bool {
  is_ascii_alpha(ch) || (ch >= '0' && ch <= '9') || ch is ('-' | ':' | '_')
}

///|
fn is_attr_name_char(ch : Char) -> Bool {
  !is_html_space(ch) && !(ch is ('=' | '>' | '/' | '"' | '\'' | '<'))
}

///|
fn HtmlScanner::escape_context(self : HtmlScanner) -> @spec.EscapeContext {
  match self.state {
    RawScript => JsLiteral
    RawStyle => CssValue
    AttrValDouble | AttrValSingle => {
      let attr = self.attr_name.to_lower()
      if is_url_attr(attr) && self.attr_val_empty {
        UrlHrefSrc
      } else if attr == "style" {
        CssValue
      } else {
        HtmlAttrQuoted
      }
    }
    BeforeAttrVal | AttrValUnquoted => {
      let attr = self.attr_name.to_lower()
      if is_url_attr(attr) && self.attr_val_empty {
        UrlHrefSrc
      } else if attr == "style" {
        CssValue
      } else {
        HtmlAttrUnquoted
      }
    }
    _ => HtmlText
  }
}

///|
fn HtmlScanner::is_unquoted_attr(self : HtmlScanner) -> Bool {
  self.state is (BeforeAttrVal | AttrValUnquoted)
}

///|
/// Escape a dynamic interpolated string in the scanner's active HTML5 context.
fn HtmlScanner::escape_dynamic(self : HtmlScanner, text : String) -> String {
  let ctx = self.escape_context()
  let mut out = @spec.escape_in_context(text, ctx)
  if self.is_unquoted_attr() && ctx is (UrlHrefSrc | CssValue) {
    out = @spec.escape_in_context(out, HtmlAttrUnquoted)
  }
  self.note_dynamic(out)
  out
}

///|
fn HtmlScanner::note_dynamic(self : HtmlScanner, written : String) -> Unit {
  match self.state {
    BeforeAttrVal => {
      self.state = AttrValUnquoted
      if written.iter().any(ch => !is_html_space(ch)) {
        self.attr_val_empty = false
      }
    }
    AttrValDouble | AttrValSingle | AttrValUnquoted =>
      if written.iter().any(ch => !is_html_space(ch)) {
        self.attr_val_empty = false
      }
    _ => ()
  }
}
