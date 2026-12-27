///|
/// The moment a value names: ISO 8601 text, or seconds since the epoch. An
/// empty value, or text that is not a date, names none, which Django's date
/// filters answer with empty text.
fn moment_of(value : @spec.Value) -> @moondate.Moment? {
  match value {
    Text(s) | Markup(s) =>
      if s.is_empty() {
        None
      } else {
        Some(@moondate.of_isoformat(s)) catch {
          _ => None
        }
      }
    Int(n) => Some(@moondate.Moment::of_epoch(n, zone=Utc))
    Double(d) if !d.is_nan() && !d.is_inf() => {
      let whole = d.floor()
      let nano = ((d - whole) * 1.0e9).round().to_int()
      Some(@moondate.Moment::of_epoch(whole.to_int64(), nano~, zone=Utc))
    }
    _ => None
  }
}

///|
/// A moment as the date filters show it: one with a zone is read in UTC,
/// the time zone this library takes, as Django shows an aware time in its
/// current zone; one without is shown as written.
fn local_of(value : @spec.Value) -> @moondate.Moment? {
  match moment_of(value) {
    Some(Zoned(_) as m) => m.astimezone(Offset(0))
    other => other
  }
}

///|
/// The English names Django's default locale gives months and weekdays.
let month_names : Array[String] = [
  "January", "February", "March", "April", "May", "June", "July", "August", "September",
  "October", "November", "December",
]

///|
let month_ap : Array[String] = [
  "Jan.", "Feb.", "March", "April", "May", "June", "July", "Aug.", "Sept.", "Oct.",
  "Nov.", "Dec.",
]

///|
let weekday_names : Array[String] = [
  "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
]

///|
/// The formats Django's English locale names, by setting.
let named_formats : Map[String, String] = Map([
  ("DATE_FORMAT", "N j, Y"),
  ("DATETIME_FORMAT", "N j, Y, P"),
  ("TIME_FORMAT", "P"),
  ("YEAR_MONTH_FORMAT", "F Y"),
  ("MONTH_DAY_FORMAT", "F j"),
  ("SHORT_DATE_FORMAT", "m/d/Y"),
  ("SHORT_DATETIME_FORMAT", "m/d/Y P"),
])

///|
fn pad2(n : Int32) -> String {
  if n < 10 {
    "0" + n.to_string()
  } else {
    n.to_string()
  }
}

///|
/// The zone a moment is read in: its own, or UTC for one written without,
/// the default time zone this library takes.
fn zone_of(m : @moondate.Moment) -> @moondate.Zone {
  match m {
    Zoned(zone~, ..) => zone
    _ => Utc
  }
}

///|
/// The offset in whole seconds, floored, as Python's
/// `timedelta.days * 86400 + timedelta.seconds` reads it.
fn offset_seconds(zone : @moondate.Zone) -> Int64 {
  let n = zone.nanos()
  let s = n / 1_000_000_000L
  if n < 0L && n % 1_000_000_000L != 0L {
    s - 1L
  } else {
    s
  }
}

///|
/// The zone's name as Python's `tzname()` gives it: a named zone's
/// abbreviation, or `timezone`'s spelling of a fixed offset, which keeps
/// microseconds and no finer.
fn zone_name(zone : @moondate.Zone) -> String {
  if zone is Named({ abbrev, .. }) && abbrev != "" {
    return abbrev
  }
  let micros = zone.nanos() / 1000L
  if micros == 0L {
    return "UTC"
  }
  let sign = if micros < 0L { "-" } else { "+" }
  let a = micros.abs()
  let head = "UTC" +
    sign +
    pad2((a / 3_600_000_000L).to_int()) +
    ":" +
    pad2((a / 60_000_000L % 60L).to_int())
  let s = (a / 1_000_000L % 60L).to_int()
  let us = (a % 1_000_000L).to_int()
  if us != 0 {
    let digits = us.to_string()
    head +
    ":" +
    pad2(s) +
    "." +
    "000000"[:6 - digits.length()].to_owned() +
    digits
  } else if s != 0 {
    head + ":" + pad2(s)
  } else {
    head
  }
}

///|
fn signed_offset(zone : @moondate.Zone) -> String {
  let s = offset_seconds(zone)
  let sign = if s < 0L { "-" } else { "+" }
  let a = s.abs()
  sign + pad2((a / 3600L).to_int()) + pad2((a / 60L % 60L).to_int())
}

///|
let time_codes : String = "aAefgGhHiOPsTuZ"

///|
/// A moment written in Django's date format, PHP's letters: `\` escapes the
/// next character. `time_only` is the `time` filter, which knows the time
/// letters alone; a date letter there gives `None`. A date without a time
/// refuses the time letters, as Django's does.
fn django_format(
  m : @moondate.Moment,
  format : String,
  time_only : Bool,
) -> String? raise @spec.Refused {
  let has_date = !(m is Clock(_))
  let has_time = !(m is Day(_))
  let date = m.date().unwrap_or({ year: 1900, month: 1, day: 1, })
  let t = m.time()
  let zone = zone_of(m)
  let hour12 = if t.hour % 12 == 0 { 12 } else { t.hour % 12 }
  let f = if t.minute == 0 {
    hour12.to_string()
  } else {
    hour12.to_string() + ":" + pad2(t.minute)
  }
  let meridiem = if t.hour > 11 { "p.m." } else { "a.m." }
  let out = StringBuilder()
  let chars = format.iter().collect()
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    i += 1
    if ch == '\\' && i < chars.length() {
      out.write_char(chars[i])
      i += 1
      continue
    }
    if !"aAbcdDeEfFgGhHiIjlLmMnNoOPrsStTUuwWyYzZ".contains_char(ch) {
      out.write_char(ch)
      continue
    }
    let time_code = time_codes.contains_char(ch)
    if time_only && !time_code {
      return None
    }
    if time_code && !has_time {
      raise @spec.invalid(
        "the format for a date may not contain time letters, found \{ch}",
      )
    }
    if !time_code && !has_date {
      return None
    }
    let piece = match ch {
      'a' => meridiem
      'A' => if t.hour > 11 { "PM" } else { "AM" }
      'e' => if m is Zoned(_) { zone_name(zone) } else { "" }
      'f' => f
      'g' => hour12.to_string()
      'G' => t.hour.to_string()
      'h' => pad2(hour12)
      'H' => pad2(t.hour)
      'i' => pad2(t.minute)
      'O' => signed_offset(zone)
      'P' =>
        if t.minute == 0 && t.hour == 0 {
          "midnight"
        } else if t.minute == 0 && t.hour == 12 {
          "noon"
        } else {
          f + " " + meridiem
        }
      's' => pad2(t.second)
      'T' => zone_name(zone)
      'u' => {
        let micro = (t.nano / 1000).to_string()
        "000000"[:6 - micro.length()].to_owned() + micro
      }
      'Z' => offset_seconds(zone).to_string()
      'b' => month_names[date.month - 1][:3].to_owned().to_lower()
      'c' => m.isoformat()
      'd' => pad2(date.day)
      'D' => weekday_names[(date.weekday() + 6) % 7][:3].to_owned()
      'E' | 'F' => month_names[date.month - 1]
      'I' => "0"
      'j' => date.day.to_string()
      'l' => weekday_names[(date.weekday() + 6) % 7]
      'L' => if @moondate.leap(date.year) { "True" } else { "False" }
      'm' => pad2(date.month)
      'M' => month_names[date.month - 1][:3].to_owned()
      'n' => date.month.to_string()
      'N' => month_ap[date.month - 1]
      'o' => date.isocalendar().0.to_string()
      'r' => {
        let day = weekday_names[(date.weekday() + 6) % 7][:3].to_owned()
        let month = month_names[date.month - 1][:3].to_owned()
        let year = date.year.to_string()
        "\{day}, \{pad2(date.day)} \{month} \{year} \{pad2(t.hour)}:\{pad2(t.minute)}:\{pad2(t.second)} \{signed_offset(zone)}"
      }
      'S' =>
        if date.day is (11 | 12 | 13) {
          "th"
        } else {
          match date.day % 10 {
            1 => "st"
            2 => "nd"
            3 => "rd"
            _ => "th"
          }
        }
      't' => @moondate.length(date.year, date.month).to_string()
      'U' => {
        let wall = date.days().to_int64() * 86400L +
          t.hour.to_int64() * 3600L +
          t.minute.to_int64() * 60L +
          t.second.to_int64()
        (wall - offset_seconds(zone)).to_string()
      }
      'w' => date.weekday().to_string()
      'W' => date.isocalendar().1.to_string()
      'y' => pad2(date.year % 100)
      'Y' => {
        let y = date.year.to_string()
        "0000"[:(4 - y.length()).max(0)].to_owned() + y
      }
      'z' => date.yearday().to_string()
      _ => ""
    }
    out.write_string(piece)
  }
  Some(out.to_string())
}

///|
/// A format argument: a Django format setting by name, else the letters
/// themselves.
fn format_arg(
  call : @spec.Call,
  arg : @spec.Value?,
  fallback : String,
) -> String raise @spec.Refused {
  let given = match arg {
    Some(Null) | None => fallback
    Some(v) => call.text(v)
  }
  named_formats.get(given).unwrap_or(given)
}

///|
fn filter_date(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("date", ["arg"], args, named)
  let format = format_arg(call, b.get("arg"), "DATE_FORMAT")
  match local_of(value) {
    Some(m) => Text(django_format(m, format, false).unwrap_or(""))
    None => Text("")
  }
}

///|
fn filter_time(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  let b = bind("time", ["arg"], args, named)
  let format = format_arg(call, b.get("arg"), "TIME_FORMAT")
  match local_of(value) {
    Some(m) =>
      Text(django_format(m, format, true).unwrap_or("")) catch {
        _ => Text("")
      }
    None => Text("")
  }
}
