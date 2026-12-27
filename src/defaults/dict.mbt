///|
fn dict_method(fields : Map[String, @spec.Value], name : String) -> @spec.Func? {
  let key_of = fn(v : @spec.Value) { v.to_string() }
  let run : @spec.Func = match name {
    "items" =>
      (_, a, n) => {
        none_args(a, n, name)
        Seq(
          fields.iter().map(p => @spec.Value::Tuple([Text(p.0), p.1])).collect(),
        )
      }
    "keys" =>
      (_, a, n) => {
        none_args(a, n, name)
        Seq(fields.keys().map(k => @spec.Value::Text(k)).collect())
      }
    "values" =>
      (_, a, n) => {
        none_args(a, n, name)
        Seq(fields.values().collect())
      }
    "get" =>
      (_, a, _) => {
        match a {
          [k] => fields.get(key_of(k)).unwrap_or(Null)
          [k, d] => fields.get(key_of(k)).unwrap_or(d)
          _ => raise @spec.invalid("get expected one or two arguments")
        }
      }
    "pop" =>
      (_, a, _) => {
        match a {
          [k] =>
            match fields.get(key_of(k)) {
              Some(v) => {
                fields.remove(key_of(k))
                v
              }
              None => raise @spec.unknown("key", key_of(k))
            }
          [k, d] => {
            let v = fields.get(key_of(k)).unwrap_or(d)
            fields.remove(key_of(k))
            v
          }
          _ => raise @spec.invalid("pop expected one or two arguments")
        }
      }
    "setdefault" =>
      (_, a, _) => {
        let (k, d) = match a {
          [k] => (key_of(k), @spec.Value::Null)
          [k, d] => (key_of(k), d)
          _ => raise @spec.invalid("setdefault expected one or two arguments")
        }
        match fields.get(k) {
          Some(v) => v
          None => {
            fields[k] = d
            d
          }
        }
      }
    "update" =>
      (_, a, n) => {
        match a {
          [] => ()
          [Dict(other)] =>
            for k, v in other {
              fields[k] = v
            }
          [Seq(pairs) | Tuple(pairs)] =>
            for p in pairs {
              match p {
                Seq([k, v]) | Tuple([k, v]) => fields[key_of(k)] = v
                _ => raise @spec.invalid("update wants pairs")
              }
            }
          _ => raise @spec.invalid("update expected at most one mapping")
        }
        for k, v in n {
          fields[k] = v
        }
        Null
      }
    "copy" =>
      (_, a, n) => {
        none_args(a, n, name)
        Dict(fields.copy())
      }
    "clear" =>
      (_, a, n) => {
        none_args(a, n, name)
        fields.clear()
        Null
      }
    _ => return None
  }
  Some(run)
}
