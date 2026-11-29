///|
/// moonsolve command-line demo.
///
/// Run from the project root:
///
///   moon run cmd/main            # scenario A: a solvable diamond
///   moon run cmd/main conflict   # scenario B: a version conflict,
///                                # explained in plain language
///   moon run cmd/main all        # both scenarios, one after another
///
/// Both registries are hard-coded below; the solving and the
/// explanation are done by the real library packages (`solver` and
/// `report`), so what you see is exactly what an embedding tool
/// would get.

///|
fn v(s : String) -> @version.Version {
  match @version.Version::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad version '\{s}' in demo data: \{e}")
  }
}

///|
fn r(s : String) -> @range.Range {
  match @range.Range::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad range '\{s}' in demo data: \{e}")
  }
}

///|
fn pv(
  name : String,
  version : String,
  deps : Array[(String, String)],
) -> @registry.PackageVersion {
  let converted : Array[(String, @range.Range)] = []
  for (d, dr) in deps {
    converted.push((d, r(dr)))
  }
  @registry.PackageVersion::new(name, v(version), converted)
}

///|
fn registry_of(pvs : Array[@registry.PackageVersion]) -> @registry.Registry {
  let reg = @registry.Registry::new()
  for x in pvs {
    reg.add(x)
  }
  reg
}

///|
/// Scenario A: a diamond dependency that has a solution.
/// app depends on http and json; both end up depending on text, so
/// text must satisfy the intersection of both parents' ranges.
fn scenario_a() -> Unit {
  println("== Scenario A: diamond dependency (solvable) ==")
  println("app 1.0.0 depends on http ^1.0.0 and json ^1.0.0.")
  println(
    "http 1.1.0 depends on text ^1.2.0; json 1.2.0 depends on text ^1.1.0.",
  )
  println("text is available as 1.0.0, 1.2.0, 1.5.0 and 2.0.0.")
  println("")
  let reg = registry_of([
    pv("app", "1.0.0", [("http", "^1.0.0"), ("json", "^1.0.0")]),
    pv("http", "1.0.0", [("text", "^1.0.0")]),
    pv("http", "1.1.0", [("text", "^1.2.0")]),
    pv("json", "1.0.0", [("text", "^1.0.0")]),
    pv("json", "1.2.0", [("text", "^1.1.0")]),
    pv("text", "1.0.0", []),
    pv("text", "1.2.0", []),
    pv("text", "1.5.0", []),
    pv("text", "2.0.0", []),
  ])
  match @solver.solve(reg, "app", r("1.0.0")) {
    Ok(sol) => {
      println("Solving succeeded. Selected versions:")
      println(@report.describe_solution(sol))
    }
    Err(e) => {
      println("Solving failed:")
      println(@report.explain_failure(e))
    }
  }
}

///|
/// Scenario B: a classic version conflict. web and api both depend
/// on lib, but on disjoint major versions, so no assignment exists;
/// the report package explains why, in plain language.
fn scenario_b() -> Unit {
  println("== Scenario B: version conflict (unsolvable) ==")
  println("app 1.0.0 depends on web ^1.0.0 and api ^1.0.0.")
  println("web 1.0.0 depends on lib ^2.0.0; api 1.0.0 depends on lib ^1.0.0.")
  println("lib is available as 1.0.0 and 2.0.0.")
  println("")
  let reg = registry_of([
    pv("app", "1.0.0", [("web", "^1.0.0"), ("api", "^1.0.0")]),
    pv("web", "1.0.0", [("lib", "^2.0.0")]),
    pv("api", "1.0.0", [("lib", "^1.0.0")]),
    pv("lib", "1.0.0", []),
    pv("lib", "2.0.0", []),
  ])
  match @solver.solve(reg, "app", r("1.0.0")) {
    Ok(sol) => {
      println("Solving succeeded. Selected versions:")
      println(@report.describe_solution(sol))
    }
    Err(e) => {
      println("Solving failed. Explanation:")
      println(@report.explain_failure(e))
    }
  }
}

///|
fn main {
  let mut want_conflict = false
  let mut want_all = false
  for arg in @env.args() {
    if arg == "conflict" {
      want_conflict = true
    }
    if arg == "all" {
      want_all = true
    }
  }
  if want_all {
    scenario_a()
    println("")
    scenario_b()
  } else if want_conflict {
    scenario_b()
  } else {
    scenario_a()
  }
}
