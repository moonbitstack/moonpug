///|
/// The calendar's month lengths as Django's `timesince` counts them,
/// February always 28.
let month_days : Array[Int32] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]

///|
let time_units : Array[(String, String)] = [
  ("year", "years"),
  ("month", "months"),
  ("week", "weeks"),
  ("day", "days"),
  ("hour", "hours"),
  ("minute", "minutes"),
]

///|
fn unit_text(i : Int32, n : Int64) -> String {
  let (one, many) = time_units[i]
  n.to_string() + "\u{A0}" + (if n == 1L { one } else { many })
}

///|
/// A moment as a datetime: a date alone is its midnight.
fn wall_of(m : @moondate.Moment) -> (@moondate.Date, @moondate.Time, Bool)? {
  match m {
    Zoned(date~, time~, ..) => Some((date, time, true))
    Plain(date~, time~) => Some((date, time, false))
    Day(date~) =>
      Some((date, { hour: 0, minute: 0, second: 0, nano: 0, }, false))
    Clock(_) => None
  }
}

///|
/// Seconds since the epoch of a wall time read in `zone`.
fn seconds_of(
  date : @moondate.Date,
  t : @moondate.Time,
  zone : @moondate.Zone,
) -> Int64 {
  date.days().to_int64() * 86400L +
  t.hour.to_int64() * 3600L +
  t.minute.to_int64() * 60L +
  t.second.to_int64() -
  offset_seconds(zone)
}

///|
/// Django's `timesince`: up to `depth` adjacent units from years down to
/// minutes between `d` and `now`, years and months counted on the calendar;
/// `reversed` measures from `now` to `d`, after `now` is read in `d`'s zone.
/// `None` when the two cannot be compared.
fn timesince(
  d : @moondate.Moment,
  now : @moondate.Moment,
  depth : Int32,
  reversed : Bool,
) -> String? {
  guard wall_of(d) is Some((d_date, d_time, d_aware)) else { return None }
  guard wall_of(now) is Some((n_date0, n_time0, n_aware)) else { return None }
  if d_aware != n_aware {
    return None
  }
  let d_zone = zone_of(d)
  let (n_date, n_time) = if n_aware {
    let shifted = seconds_of(n_date0, n_time0, zone_of(now)) +
      offset_seconds(d_zone)
    let days = if shifted >= 0L {
      shifted / 86400L
    } else {
      (shifted - 86399L) / 86400L
    }
    let rest = shifted - days * 86400L
    (
      @moondate.Date::of_days(days.to_int()),
      @moondate.Time::{
        hour: (rest / 3600L).to_int(),
        minute: (rest / 60L % 60L).to_int(),
        second: (rest % 60L).to_int(),
        nano: n_time0.nano,
      },
    )
  } else {
    (n_date0, n_time0)
  }
  let (d_date, d_time, n_date, n_time) = if reversed {
    (n_date, n_time, d_date, d_time)
  } else {
    (d_date, d_time, n_date, n_time)
  }
  let since = seconds_of(n_date, n_time, Utc) - seconds_of(d_date, d_time, Utc)
  let zero = Some(unit_text(5, 0L))
  if since <= 0L {
    return zero
  }
  let mut total_months = (n_date.year - d_date.year) * 12 +
    (n_date.month - d_date.month)
  if d_date.day > n_date.day || (d_date.day == n_date.day && d_time > n_time) {
    total_months -= 1
  }
  let years = if total_months >= 0 {
    total_months / 12
  } else {
    (total_months - 11) / 12
  }
  let months = total_months - years * 12
  let (pivot_date, pivot_time) = if years != 0 || months != 0 {
    let mut year = d_date.year + years
    let mut month = d_date.month + months
    if month > 12 {
      month -= 12
      year += 1
    }
    let day = d_date.day.min(month_days[month - 1])
    (@moondate.Date::{ year, month, day, }, { ..d_time, nano: 0, })
  } else {
    (d_date, d_time)
  }
  let pivot_nanos = seconds_of(pivot_date, pivot_time, Utc).to_double() * 1.0e9 +
    pivot_time.nano.to_double()
  let now_nanos = seconds_of(n_date, n_time, Utc).to_double() * 1.0e9 +
    n_time.nano.to_double()
  let mut remaining = (now_nanos - pivot_nanos) / 1.0e9
  let partials : Array[Int64] = [years.to_int64(), months.to_int64()]
  for chunk in [604800.0, 86400.0, 3600.0, 60.0] {
    let count = (remaining / chunk).floor()
    partials.push(count.to_int64())
    remaining -= chunk * count
  }
  guard partials.search_by(p => p != 0L) is Some(first) else { return zero }
  let out = []
  let mut i = first
  while i < partials.length() && out.length() < depth {
    if partials[i] == 0L {
      break
    }
    out.push(unit_text(i, partials[i]))
    i += 1
  }
  Some(out.join(", "))
}

///|
fn since_or_until(
  who : String,
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
  until : Bool,
) -> @spec.Value raise @spec.Refused {
  let b = bind(who, ["now", "depth"], args, named)
  if !value.truthy() {
    return Text("")
  }
  let now = match b.get("now") {
    Some(Null) | None =>
      raise @spec.invalid(
        "\{who} needs the moment to measure to, as \{who}(now): templates read no clock",
      )
    Some(v) => v
  }
  let depth = b.int("depth", 2)
  if depth <= 0 {
    raise @spec.invalid("depth must be greater than 0")
  }
  ignore(call)
  match (moment_of(value), moment_of(now)) {
    (Some(d), Some(n)) => Text(timesince(d, n, depth, until).unwrap_or(""))
    _ => Text("")
  }
}

///|
fn filter_timesince(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  since_or_until("timesince", call, value, args, named, false)
}

///|
fn filter_timeuntil(
  call : @spec.Call,
  value : @spec.Value,
  args : Array[@spec.Value],
  named : Map[String, @spec.Value],
) -> @spec.Value raise @spec.Refused {
  since_or_until("timeuntil", call, value, args, named, true)
}
