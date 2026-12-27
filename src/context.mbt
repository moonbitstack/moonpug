///|
priv enum HtmlState {
  Text
  TagOpen
  TagName
  TagSpace
  AttrName
  AfterAttrName
  BeforeAttrVal
  AttrValDouble
  AttrValSingle
  AttrValUnquoted
  RawScript
  RawStyle
  Comment
}

///|
/// Incremental HTML5 lexical context tracker used for context-sensitive XSS
/// auto-escaping (`PG13`) and CSP nonce auto-injection (`PG22`).
priv struct HtmlScanner {
  mut state : HtmlState
  mut tag_name : String
  mut attr_name : String
  mut attr_val : String
  mut attr_val_empty : Bool
  mut tag_has_nonce : Bool
  mut tag_script_type : String
  mut raw_tail : String
  mut comment_tail : String
}

///|
fn HtmlScanner::new() -> HtmlScanner {
  {
    state: Text,
    tag_name: "",
    attr_name: "",
    attr_val: "",
    attr_val_empty: true,
    tag_has_nonce: false,
    tag_script_type: "",
    raw_tail: "",
    comment_tail: "",
  }
}

///|
fn HtmlScanner::finish_attr(self : HtmlScanner) -> Unit {
  let attr = self.attr_name.to_lower()
  if attr == "nonce" {
    self.tag_has_nonce = true
  } else if attr == "type" && self.tag_name == "script" {
    self.tag_script_type = self.attr_val
  }
  self.attr_name = ""
  self.attr_val = ""
  self.attr_val_empty = true
}

///|
fn HtmlScanner::finish_tag(self : HtmlScanner, self_closing : Bool) -> Unit {
  if !self.attr_name.is_empty() {
    self.finish_attr()
  }
  if !self_closing &&
    self.tag_name == "script" &&
    is_js_script_type(self.tag_script_type) {
    self.state = RawScript
    self.raw_tail = ""
  } else if !self_closing && self.tag_name == "style" {
    self.state = RawStyle
    self.raw_tail = ""
  } else {
    self.state = Text
  }
  self.tag_name = ""
  self.tag_has_nonce = false
  self.tag_script_type = ""
}

///|
fn HtmlScanner::step_char(
  self : HtmlScanner,
  ch : Char,
  out : StringBuilder?,
  csp_nonce : (() -> String)?,
) -> Unit {
  match self.state {
    Text =>
      if ch == '<' {
        self.state = TagOpen
        self.tag_name = ""
        self.attr_name = ""
        self.attr_val = ""
        self.attr_val_empty = true
        self.tag_has_nonce = false
        self.tag_script_type = ""
        self.comment_tail = "<"
      }
    TagOpen =>
      if is_ascii_alpha(ch) {
        self.tag_name = ch.to_string().to_lower()
        self.state = TagName
      } else if ch == '!' {
        self.comment_tail = "<!"
        self.state = Comment
      } else if ch == '<' {
        self.comment_tail = "<"
      } else {
        self.state = Text
      }
    Comment => {
      self.comment_tail = self.comment_tail + ch.to_string()
      if self.comment_tail.length() > 8 {
        self.comment_tail = self.comment_tail[self.comment_tail.length() - 8:].to_owned()
      }
      if self.comment_tail.has_suffix("-->") ||
        (!self.comment_tail.contains("--") && ch == '>') {
        self.state = Text
        self.comment_tail = ""
      }
    }
    TagName =>
      if is_tag_name_char(ch) {
        self.tag_name = self.tag_name + ch.to_string().to_lower()
      } else if is_html_space(ch) {
        self.state = TagSpace
      } else if ch == '>' {
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else if ch == '/' {
        self.state = TagSpace
      } else {
        self.state = Text
      }
    TagSpace =>
      if is_html_space(ch) {
        ()
      } else if ch == '>' {
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else if ch == '/' {
        ()
      } else if is_attr_name_char(ch) {
        self.attr_name = ch.to_string()
        self.attr_val = ""
        self.attr_val_empty = true
        self.state = AttrName
      } else {
        self.state = Text
      }
    AttrName =>
      if is_attr_name_char(ch) {
        self.attr_name = self.attr_name + ch.to_string()
      } else if ch == '=' {
        self.state = BeforeAttrVal
      } else if is_html_space(ch) {
        self.state = AfterAttrName
      } else if ch == '>' {
        self.finish_attr()
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else if ch == '/' {
        self.finish_attr()
        self.state = TagSpace
      } else {
        self.state = Text
      }
    AfterAttrName =>
      if is_html_space(ch) {
        ()
      } else if ch == '=' {
        self.state = BeforeAttrVal
      } else if ch == '>' {
        self.finish_attr()
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else if is_attr_name_char(ch) {
        self.finish_attr()
        self.attr_name = ch.to_string()
        self.attr_val = ""
        self.attr_val_empty = true
        self.state = AttrName
      } else {
        self.finish_attr()
        self.state = TagSpace
      }
    BeforeAttrVal =>
      if is_html_space(ch) {
        ()
      } else if ch == '"' {
        self.attr_val_empty = true
        self.state = AttrValDouble
      } else if ch == '\'' {
        self.attr_val_empty = true
        self.state = AttrValSingle
      } else if ch == '>' {
        self.finish_attr()
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else {
        self.attr_val = ch.to_string()
        self.attr_val_empty = false
        self.state = AttrValUnquoted
      }
    AttrValDouble =>
      if ch == '"' {
        self.finish_attr()
        self.state = TagSpace
      } else {
        self.attr_val = self.attr_val + ch.to_string()
        if !is_html_space(ch) {
          self.attr_val_empty = false
        }
      }
    AttrValSingle =>
      if ch == '\'' {
        self.finish_attr()
        self.state = TagSpace
      } else {
        self.attr_val = self.attr_val + ch.to_string()
        if !is_html_space(ch) {
          self.attr_val_empty = false
        }
      }
    AttrValUnquoted =>
      if is_html_space(ch) {
        self.finish_attr()
        self.state = TagSpace
      } else if ch == '>' {
        self.finish_attr()
        self.maybe_inject_nonce(out, csp_nonce, false)
        self.finish_tag(false)
      } else {
        self.attr_val = self.attr_val + ch.to_string()
        self.attr_val_empty = false
      }
    RawScript => {
      self.raw_tail = self.raw_tail + ch.to_string().to_lower()
      if self.raw_tail.length() > 16 {
        self.raw_tail = self.raw_tail[self.raw_tail.length() - 16:].to_owned()
      }
      if ch == '>' && self.raw_tail.contains("</script") {
        self.state = Text
        self.raw_tail = ""
      }
    }
    RawStyle => {
      self.raw_tail = self.raw_tail + ch.to_string().to_lower()
      if self.raw_tail.length() > 16 {
        self.raw_tail = self.raw_tail[self.raw_tail.length() - 16:].to_owned()
      }
      if ch == '>' && self.raw_tail.contains("</style") {
        self.state = Text
        self.raw_tail = ""
      }
    }
  }
  if out is Some(buf) {
    buf.write_char(ch)
  }
}

///|
fn HtmlScanner::maybe_inject_nonce(
  self : HtmlScanner,
  out : StringBuilder?,
  csp_nonce : (() -> String)?,
  _self_closing : Bool,
) -> Unit {
  guard out is Some(buf) && csp_nonce is Some(get_nonce) else { return }
  if !self.tag_has_nonce &&
    (self.tag_name == "script" || self.tag_name == "style") {
    buf.write_string(" nonce=\"")
    buf.write_string(@spec.escape(get_nonce()))
    buf.write_char('"')
  }
}

///|
/// Advance the HTML5 scanner across literal template text, optionally
/// injecting CSP `nonce` attributes on `<script>` and `<style>` open tags.
fn HtmlScanner::feed_literal(
  self : HtmlScanner,
  text : String,
  csp_nonce : (() -> String)?,
) -> String {
  if csp_nonce is None {
    for ch in text {
      self.step_char(ch, None, None)
    }
    return text
  }
  let buf = StringBuilder()
  for ch in text {
    self.step_char(ch, Some(buf), csp_nonce)
  }
  buf.to_string()
}
