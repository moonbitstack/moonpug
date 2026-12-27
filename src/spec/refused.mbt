///|
/// One frame in a cross-template rendering stack (`extends`, `include`,
/// `import`, or `macro` invocation).
#derive(Eq, Debug)
pub(all) struct TemplateFrame {
  /// Template name where this frame originated.
  template : String
  /// One-based source line number (`0` when unknown).
  line : Int32
  /// One-based source column number (`0` when unknown).
  column : Int32
  /// Kind and name of the transition, such as `"include 'header.html'"` or `"macro badge"`.
  label : String
}

///|
pub extend TemplateFrame with Eq::{equal, not_equal}

///|
pub extend TemplateFrame with Debug::{to_repr}

///|
/// Construct a call-stack frame for cross-template diagnostics.
pub fn TemplateFrame::new(
  template : String,
  line : Int32,
  column~ : Int32 = 0,
  label~ : String = "",
) -> TemplateFrame {
  { template, line, column, label, }
}

///|
/// Why a template could not be read or rendered. Every variant names the
/// template and the one-based line it stopped at; a fault raised by an
/// extension carries an empty name and line `0` until the engine fills in
/// where it was called from.
#derive(Eq, Debug)
pub(all) suberror Refused {
  /// The source is not well formed.
  Syntax(template~ : String, line~ : Int32, column~ : Int32, reason~ : String)
  /// A name that resolves to nothing: a variable under the strict policy,
  /// a filter, a test, a template, an attribute. `kind` says which.
  Unknown(template~ : String, line~ : Int32, kind~ : String, name~ : String)
  /// The source is well formed and the values do not fit: wrong arguments,
  /// a type an operation does not take.
  Invalid(template~ : String, line~ : Int32, reason~ : String)
  /// A bound in `Limits` was crossed.
  Exceeded(template~ : String, line~ : Int32, limit~ : Int32, got~ : Int32)
  /// A refusal wrapped with its cross-template call stack (`extends`,
  /// `include`, `import`, or `macro`).
  Traced(cause~ : Refused, frames~ : Array[TemplateFrame])
}

///|
pub extend Refused with Eq::{equal, not_equal}

///|
pub extend Refused with Debug::{to_repr}

///|
pub extend Refused with Show::{output, to_string}

///|
/// Map a template refusal to `@moonward.ErrorClass`: syntax, unknown, and
/// invalid faults classify as `Refused`; resource limit breaches classify as
/// `Exceeded`.
pub fn Refused::error_class(self : Refused) -> @moonward.ErrorClass {
  match self {
    Syntax(..) | Unknown(..) | Invalid(..) => @moonward.ErrorClass::Refused
    Exceeded(..) => @moonward.ErrorClass::Exceeded
    Traced(cause~, ..) => cause.error_class()
  }
}

///|
pub impl @moonward.ErrorClassified for Refused with fn error_class(self) {
  self.error_class()
}

///|
/// Unwrap any `Traced` call-stack layers to the underlying root refusal.
pub fn Refused::cause(self : Refused) -> Refused {
  match self {
    Traced(cause~, ..) => cause.cause()
    other => other
  }
}

///|
/// Return the cross-template call stack ordered from innermost failure site
/// outward to the outermost caller.
pub fn Refused::frames(self : Refused) -> Array[TemplateFrame] {
  match self {
    Traced(frames~, ..) => frames.copy()
    Syntax(template~, line~, column~, ..) =>
      if template == "" {
        []
      } else {
        [TemplateFrame::new(template, line, column~)]
      }
    Unknown(template~, line~, ..)
    | Invalid(template~, line~, ..)
    | Exceeded(template~, line~, ..) =>
      if template == "" {
        []
      } else {
        [TemplateFrame::new(template, line)]
      }
  }
}

///|
/// Attach an outer caller frame (`extends`, `include`, `macro`, or `import`)
/// to this refusal without losing its root cause.
pub fn Refused::push_frame(self : Refused, frame : TemplateFrame) -> Refused {
  match self {
    Traced(cause~, frames~) => {
      let next = frames.copy()
      next.push(frame)
      Traced(cause~, frames=next)
    }
    root => {
      let base = root.frames()
      base.push(frame)
      Traced(cause=root, frames=base)
    }
  }
}

///|
pub impl Show for Refused with fn output(self, logger) {
  let root = self.cause()
  let (template, line) = root.place()
  if template != "" {
    logger.write_string(template)
    if line > 0 {
      logger.write_string(":\{line}")
    }
    match root {
      Syntax(column~, ..) if column > 0 => logger.write_string(":\{column}")
      _ => ()
    }
    logger.write_string(": ")
  }
  logger.write_string(refused_message(root))
}

///|
fn refused_message(err : Refused) -> String {
  match err.cause() {
    Syntax(reason~, ..) | Invalid(reason~, ..) => reason
    Unknown(kind="name", name~, ..) => "\{name} is undefined"
    Unknown(kind~, name~, ..) => "no \{kind} named \{name}"
    Exceeded(limit~, got~, ..) => "\{got} exceeds the limit of \{limit}"
    Traced(..) => ""
  }
}

///|
/// The template and line a fault names.
pub fn Refused::place(self : Refused) -> (String, Int32) {
  match self {
    Syntax(template~, line~, ..)
    | Unknown(template~, line~, ..)
    | Invalid(template~, line~, ..)
    | Exceeded(template~, line~, ..) => (template, line)
    Traced(cause~, ..) => cause.place()
  }
}

///|
/// The same fault, placed at `template` and `line` if it has no place yet.
pub fn Refused::at(self : Refused, template : String, line : Int32) -> Refused {
  match self {
    Traced(cause~, frames~) => {
      let placed = cause.at(template, line)
      if placed == cause {
        self
      } else {
        Traced(cause=placed, frames~)
      }
    }
    _ => {
      if self.place().0 != "" {
        return self
      }
      match self {
        Syntax(column~, reason~, ..) =>
          Syntax(template~, line~, column~, reason~)
        Unknown(kind~, name~, ..) => Unknown(template~, line~, kind~, name~)
        Invalid(reason~, ..) => Invalid(template~, line~, reason~)
        Exceeded(limit~, got~, ..) => Exceeded(template~, line~, limit~, got~)
        Traced(..) => self
      }
    }
  }
}

///|
/// A fault an extension raises; the engine adds the template and line.
pub fn invalid(reason : String) -> Refused {
  Invalid(template="", line=0, reason~)
}

///|
/// A name that resolves to nothing, raised from an extension.
pub fn unknown(kind : String, name : String) -> Refused {
  Unknown(template="", line=0, kind~, name~)
}
