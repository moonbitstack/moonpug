///|
/// gettext's result as Jinja's new-style gettext gives it: the translation
/// is a format string filled from the named values, and trusted markup when
/// output is escaped, with the values escaped into it.
fn translated(
  call : @spec.Call,
  text : String,
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let s = percent(call, text, Dict(named), escape=call.autoescape)
  if call.autoescape {
    Markup(s)
  } else {
    Text(s)
  }
}

///|
fn global_gettext(
  call : @spec.Call,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  guard args is [msg] else { raise @spec.invalid("gettext takes one message") }
  let msgid = call.text(msg)
  translated(call, call.translate(msgid).unwrap_or(msgid), named)
}

///|
fn global_ngettext(
  call : @spec.Call,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  guard args is [one, many, num] else {
    raise @spec.invalid("ngettext takes a singular, a plural and a number")
  }
  let n = whole(num, "ngettext").to_int()
  let singular = call.text(one)
  let fallback = if n == 1 { singular } else { call.text(many) }
  let vars = named.copy()
  if !vars.contains("num") {
    vars["num"] = num
  }
  translated(call, call.translate(singular, count=n).unwrap_or(fallback), vars)
}

///|
fn global_pgettext(
  call : @spec.Call,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  guard args is [ctx, msg] else {
    raise @spec.invalid("pgettext takes a context and a message")
  }
  let msgid = call.text(msg)
  let vars = named.copy()
  if !vars.contains("context") {
    vars["context"] = ctx
  }
  translated(
    call,
    call.translate(msgid, context=call.text(ctx)).unwrap_or(msgid),
    vars,
  )
}

///|
fn global_npgettext(
  call : @spec.Call,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  guard args is [ctx, one, many, num] else {
    raise @spec.invalid(
      "npgettext takes a context, a singular, a plural and a number",
    )
  }
  let n = whole(num, "npgettext").to_int()
  let singular = call.text(one)
  let fallback = if n == 1 { singular } else { call.text(many) }
  let vars = named.copy()
  if !vars.contains("context") {
    vars["context"] = ctx
  }
  if !vars.contains("num") {
    vars["num"] = num
  }
  translated(
    call,
    call
    .translate(singular, context=call.text(ctx), count=n)
    .unwrap_or(fallback),
    vars,
  )
}
