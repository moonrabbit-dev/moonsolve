///|
/// Rendering of solver results as human-readable text, in the
/// style of PubGrub's own error reports: a derivation graph is
/// walked bottom-up, every incompatibility becomes one line, and
/// derived incompatibilities cite the two facts they were derived
/// from ("Because ... and ..., ..."). Every line is generated
/// from the actual incompatibility it describes — dependency
/// lines come from `Dependency` causes, no-version lines from
/// `NoVersions` causes, and derived lines embed their parents'
/// conclusions — so the text never invents a reason the solver
/// did not actually derive.

///|
/// How a package is named in prose: the synthetic root package
/// reads as "the root project".
fn display_name(pkg : String, root_pkg : String) -> String {
  if pkg == root_pkg {
    "the root project"
  } else {
    pkg
  }
}

///|
/// A term as a noun phrase: `foo 1.0.0` for an exact version,
/// `foo >=1.0.0 <2.0.0` for a positive range term, and the same
/// prefixed with `not` for a negative term.
fn term_text(t : @solver.Term, root_pkg : String) -> String {
  let name = display_name(t.pkg, root_pkg)
  match t.range.singleton() {
    Some(ver) =>
      if t.pkg == root_pkg {
        name
      } else if t.positive {
        "\{name} \{ver.to_string()}"
      } else {
        "not \{name} \{ver.to_string()}"
      }
    None =>
      if t.positive {
        "\{name} \{t.range.to_string()}"
      } else {
        "not \{name} \{t.range.to_string()}"
      }
  }
}

///|
/// The conclusion an incompatibility expresses, as a clause that
/// can end a sentence or follow "Because": a single positive term
/// is forbidden, a single negative term means its positive form
/// is required, several terms are mutually incompatible. The
/// special incompatibility that ends every failed solve — a
/// single positive term about the root package — concludes that
/// version solving failed.
fn conclusion(inc : @solver.Incompatibility, root_pkg : String) -> String {
  if inc.terms.is_empty() {
    return "version solving failed"
  }
  if inc.terms.length() == 1 {
    let t = inc.terms[0]
    if t.positive {
      if t.pkg == root_pkg {
        "version solving failed"
      } else {
        "\{term_text(t, root_pkg)} is forbidden"
      }
    } else {
      "\{term_text(t.negate(), root_pkg)} is required"
    }
  } else {
    let mut out = ""
    let mut first = true
    for t in inc.terms {
      if first {
        out = term_text(t, root_pkg)
        first = false
      } else {
        out = out + " and " + term_text(t, root_pkg)
      }
    }
    out + " are incompatible"
  }
}

///|
/// A clause describing an incompatibility's content, used both as
/// the incompatibility's own line (for external causes) and
/// embedded after "Because" in a derived incompatibility's line.
/// For derived incompatibilities the description is their
/// conclusion; for external ones it states the underlying fact.
fn describe(inc : @solver.Incompatibility, root_pkg : String) -> String {
  match inc.cause {
    Dependency(pkg, ver) => {
      // The incompatibility {pkg = ver, not dep in R} exists
      // because pkg ver depends on dep in R. A self-dependency
      // normalizes to a single term; fall back to the conclusion
      // in that case.
      let mut dep_term : @solver.Term? = None
      for t in inc.terms {
        if !t.positive {
          dep_term = Some(t)
        }
      }
      match dep_term {
        Some(dep) =>
          if pkg == root_pkg {
            "the root project depends on " + term_text(dep.negate(), root_pkg)
          } else {
            "\{pkg} \{ver.to_string()} depends on " +
            term_text(dep.negate(), root_pkg)
          }
        None => conclusion(inc, root_pkg)
      }
    }
    NoVersions => {
      let t = inc.terms[0]
      "no versions of \{display_name(t.pkg, root_pkg)} match \{t.range.to_string()}"
    }
    Root => "the root project must be part of the solution"
    Derived(_, _) => conclusion(inc, root_pkg)
  }
}

///|
/// Uppercase the first character of a clause to start a sentence,
/// but only for clauses that begin with a known sentence starter
/// ("no versions of ...", "the root project ..."): a clause that
/// begins with a package name keeps the name's original casing.
fn capitalize(s : String) -> String {
  if !s.has_prefix("no versions of ") && !s.has_prefix("the root project") {
    return s
  }
  let chars = s.to_array()
  if chars.is_empty() {
    return s
  }
  let first = chars[0]
  if first >= 'a' && first <= 'z' {
    chars[0] = (first.to_int() - 32).unsafe_to_char()
  }
  String::from_array(chars)
}

///|
/// Emit the line for one incompatibility into `lines`, after the
/// lines of everything it was derived from (post-order), at most
/// once per incompatibility id.
fn explain_into(
  err : @solver.SolveError,
  id : Int32,
  lines : Array[String],
  seen : Map[Int32, Bool],
) -> Unit {
  match seen.get(id) {
    Some(_) => return
    None => ()
  }
  seen[id] = true
  let inc = err.incompatibilities[id]
  let root_pkg = err.root_package
  let line = match inc.cause {
    Derived(a, b) => {
      explain_into(err, a, lines, seen)
      explain_into(err, b, lines, seen)
      "Because " +
      describe(err.incompatibilities[a], root_pkg) +
      " and " +
      describe(err.incompatibilities[b], root_pkg) +
      ", " +
      conclusion(inc, root_pkg) +
      "."
    }
    _ => capitalize(describe(inc, root_pkg)) + "."
  }
  lines.push(line)
}

///|
/// Render a failed solve as a multi-line explanation: the
/// derivation graph of the root incompatibility, one line per
/// incompatibility, ending with the conclusion that version
/// solving failed.
pub fn explain_failure(err : @solver.SolveError) -> String {
  let lines : Array[String] = []
  let seen : Map[Int32, Bool] = Map([])
  explain_into(err, err.root, lines, seen)
  let mut out = ""
  let mut first = true
  for line in lines {
    if first {
      out = line
      first = false
    } else {
      out = out + "\n" + line
    }
  }
  let root_inc = err.incompatibilities[err.root]
  if conclusion(root_inc, err.root_package) != "version solving failed" {
    out = out + "\nSo, version solving failed."
  }
  out
}

///|
/// Render a successful solve as a version list, one
/// `name version` per line, sorted by package name.
pub fn describe_solution(sol : Map[String, @version.Version]) -> String {
  let names : Array[String] = []
  for (name, _) in sol {
    names.push(name)
  }
  names.sort_by(fn(a, b) { String::lexical_compare(a, b) })
  let mut out = ""
  let mut first = true
  for name in names {
    let line = "\{name} \{sol.get(name).unwrap().to_string()}"
    if first {
      out = line
      first = false
    } else {
      out = out + "\n" + line
    }
  }
  out
}
