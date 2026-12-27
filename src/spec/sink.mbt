///|
/// Safe placeholder written in place of a disallowed URL scheme or dangerous
/// CSS expression during context-sensitive XSS auto-escaping.
pub let unsafe_url_placeholder : String = "#ZmoonpugZ"

///|
/// HTML5 lexical context controlling context-sensitive XSS auto-escaping.
#derive(Eq, Debug)
pub(all) enum EscapeContext {
  /// Standard HTML element body text (`&`, `<`, `>`, `"`, `'`).
  HtmlText
  /// Quoted HTML attribute value (`"..."` or `'...'`).
  HtmlAttrQuoted
  /// Unquoted HTML attribute value (also escapes whitespace, `=`, `` ` ``, `/`).
  HtmlAttrUnquoted
  /// URL-bearing attribute (`href`, `src`, `action`, `formaction`, `xlink:href`, etc.):
  /// enforces scheme whitelist (`http`, `https`, `mailto`, `tel`, `ftp`, `ftps`, or relative).
  UrlHrefSrc
  /// Inside `<script>` JavaScript or JSON literal context (`\u003c`, `\u2028`, etc.).
  JsLiteral
  /// Inside `<style>` or `style="..."` CSS value context.
  CssValue
  /// Raw unescaped text (`text` format or `{% autoescape false %}`).
  RawText
}

///|
pub extend EscapeContext with Eq::{equal, not_equal}

///|
pub extend EscapeContext with Debug::{to_repr}

///|
fn strip_control_and_space(s : String) -> String {
  let out = StringBuilder()
  for ch in s {
    let code = ch.to_int()
    if code > 0x20 && code != 0x7F {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
/// Report whether `url` is safe for a URL-bearing HTML attribute (`href`,
/// `src`, `action`, etc.): strips ASCII whitespace/control obfuscation and
/// permits only relative URLs or whitelisted schemes (`http`, `https`,
/// `mailto`, `tel`, `ftp`, `ftps`).
pub fn is_safe_url(url : String) -> Bool {
  let compact = strip_control_and_space(url).to_lower()
  if compact.is_empty() {
    return true
  }
  for i in 0..<compact.length() {
    let u = compact.code_unit_at(i).to_int()
    if u is ('/' | '?' | '#') {
      return true
    }
    if u == ':' {
      let scheme = compact[:i].to_owned()
      return scheme is ("http" | "https" | "mailto" | "tel" | "ftp" | "ftps")
    }
  }
  true
}

///|
fn escape_attr_unquoted(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    match ch {
      '&' => out.write_string("&amp;")
      '<' => out.write_string("&lt;")
      '>' => out.write_string("&gt;")
      '"' => out.write_string("&#34;")
      '\'' => out.write_string("&#39;")
      '`' => out.write_string("&#96;")
      '=' => out.write_string("&#61;")
      '/' => out.write_string("&#47;")
      ' ' => out.write_string("&#32;")
      '\t' => out.write_string("&#9;")
      '\n' => out.write_string("&#10;")
      '\r' => out.write_string("&#13;")
      '\u{0C}' => out.write_string("&#12;")
      c => out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn hex4(code : Int32) -> String {
  let hex = code.to_string(radix=16)
  "\\u" + "0".repeat((4 - hex.length()).max(0)) + hex
}

///|
fn escape_js_literal(text : String) -> String {
  let out = StringBuilder()
  for ch in text {
    let code = ch.to_int()
    match ch {
      '\\' => out.write_string("\\\\")
      '/' => out.write_string("\\/")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      '<' => out.write_string("\\u003c")
      '>' => out.write_string("\\u003e")
      '&' => out.write_string("\\u0026")
      '\'' => out.write_string("\\u0027")
      '"' => out.write_string("\\u0022")
      '\u{2028}' => out.write_string("\\u2028")
      '\u{2029}' => out.write_string("\\u2029")
      _ if code < 0x20 => out.write_string(hex4(code))
      c => out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn has_dangerous_css(text : String) -> Bool {
  let compact = strip_control_and_space(text).to_lower()
  compact.contains("expression(") ||
  compact.contains("javascript:") ||
  compact.contains("vbscript:") ||
  compact.contains("behavior:") ||
  compact.contains("@import") ||
  compact.contains("-moz-binding") ||
  compact.contains("url(data:")
}

///|
fn escape_css_value(text : String) -> String {
  if has_dangerous_css(text) {
    return unsafe_url_placeholder
  }
  let out = StringBuilder()
  let mut prev_slash = false
  let mut prev_star = false
  for ch in text {
    let code = ch.to_int()
    if prev_slash && ch == '*' {
      out.write_string("\\2a ")
      prev_slash = false
      prev_star = false
      continue
    }
    if prev_star && ch == '/' {
      out.write_string("\\2f ")
      prev_slash = false
      prev_star = false
      continue
    }
    prev_slash = ch == '/'
    prev_star = ch == '*'
    match ch {
      '<' => out.write_string("\\3c ")
      '>' => out.write_string("\\3e ")
      '"' => out.write_string("\\22 ")
      '\'' => out.write_string("\\27 ")
      '\\' => out.write_string("\\5c ")
      '{' => out.write_string("\\7b ")
      '}' => out.write_string("\\7d ")
      '\n' => out.write_string("\\a ")
      '\r' => out.write_string("\\d ")
      '\u{0C}' => out.write_string("\\c ")
      _ if code == 0 => out.write_string("\\0 ")
      c => out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// Escape `text` according to the active HTML5 `EscapeContext`.
pub fn escape_in_context(text : String, context : EscapeContext) -> String {
  match context {
    RawText => text
    HtmlText | HtmlAttrQuoted => escape(text)
    HtmlAttrUnquoted => escape_attr_unquoted(text)
    UrlHrefSrc =>
      if is_safe_url(text) {
        escape(text)
      } else {
        unsafe_url_placeholder
      }
    JsLiteral => escape_js_literal(text)
    CssValue => escape_css_value(text)
  }
}

///|
/// Open streaming output contract receiving rendered template chunks.
pub(open) trait RenderSink {
  /// Write one rendered chunk to the sink.
  fn write_str(Self, StringView) -> Unit raise Refused
  /// Flush any buffered chunks; no-op by default.
  fn flush(Self) -> Unit = _
}

///|
impl RenderSink with fn flush(_) {
  ()
}

///|
pub impl RenderSink for StringBuilder with fn write_str(self, chunk) {
  self.write_view(chunk)
}

///|
pub impl RenderSink for @buffer.Buffer with fn write_str(self, chunk) {
  self.write_string_utf8(chunk)
}

///|
/// In-memory `StringBuilder`-backed `RenderSink` that also tracks chunk write counts.
struct StringSink {
  buf : StringBuilder
  mut writes : Int32
}

///|
/// Create an empty `StringSink`.
pub fn StringSink::new() -> StringSink {
  { buf: StringBuilder(), writes: 0, }
}

///|
/// Return the accumulated string contents.
pub fn StringSink::to_string(self : StringSink) -> String {
  self.buf.to_string()
}

///|
/// Return how many times `write_str` was called on this sink.
pub fn StringSink::write_count(self : StringSink) -> Int32 {
  self.writes
}

///|
pub impl RenderSink for StringSink with fn write_str(self, chunk) {
  self.writes += 1
  self.buf.write_view(chunk)
}

///|
/// UTF-8 `@buffer.Buffer`-backed `RenderSink`.
struct BufferSink {
  buf : @buffer.Buffer
  mut writes : Int32
}

///|
/// Create a `BufferSink` with optional initial byte capacity.
pub fn BufferSink::new(capacity~ : Int32 = 256) -> BufferSink {
  { buf: @buffer.Buffer(capacity~), writes: 0, }
}

///|
/// Return the accumulated UTF-8 bytes.
pub fn BufferSink::to_bytes(self : BufferSink) -> Bytes {
  self.buf.to_bytes()
}

///|
/// Return how many times `write_str` was called on this sink.
pub fn BufferSink::write_count(self : BufferSink) -> Int32 {
  self.writes
}

///|
pub impl RenderSink for BufferSink with fn write_str(self, chunk) {
  self.writes += 1
  self.buf.write_string_utf8(chunk)
}

///|
/// Streaming `RenderSink` adapter invoking caller-supplied callbacks per chunk.
struct CallbackSink {
  on_write : (StringView) -> Unit raise Refused
  on_flush : (() -> Unit)?
}

///|
/// Wrap a chunk callback (and optional `flush` hook) as a `RenderSink`.
pub fn CallbackSink::new(
  on_write : (StringView) -> Unit raise Refused,
  on_flush? : () -> Unit,
) -> CallbackSink {
  { on_write, on_flush, }
}

///|
pub impl RenderSink for CallbackSink with fn write_str(self, chunk) {
  (self.on_write)(chunk)
}

///|
pub impl RenderSink for CallbackSink with fn flush(self) {
  match self.on_flush {
    Some(f) => f()
    None => ()
  }
}
