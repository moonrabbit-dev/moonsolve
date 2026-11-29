///|
/// Scenario tests for the PubGrub solver. The registries are small
/// hand-built equivalents of classic pubgrub-rs test scenarios
/// (prefer the highest version, diamond dependencies, backtracking
/// to an older version when the newest conflicts, direct and
/// transitive conflicts, missing root version).

///|
fn v(s : String) -> @version.Version {
  match @version.Version::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad version '\{s}' in test: \{e}")
  }
}

///|
fn r(s : String) -> @range.Range {
  match @range.Range::parse(s) {
    Ok(x) => x
    Err(e) => abort("bad range '\{s}' in test: \{e}")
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
fn must_solve(
  reg : @registry.Registry,
  root : String,
  range : String,
) -> Map[String, @version.Version] {
  match @solver.solve(reg, root, r(range)) {
    Ok(sol) => sol
    Err(_) => abort("expected solving to succeed for root '\{root}'")
  }
}

///|
fn must_fail(
  reg : @registry.Registry,
  root : String,
  range : String,
) -> @solver.SolveError {
  match @solver.solve(reg, root, r(range)) {
    Ok(_) => abort("expected solving to fail for root '\{root}'")
    Err(e) => e
  }
}

///|
fn expect_version(
  sol : Map[String, @version.Version],
  name : String,
  version : String,
) -> Unit {
  match sol.get(name) {
    Some(actual) =>
      if actual.to_string() != version {
        abort("expected '\{name}' to be \{version}, got \{actual.to_string()}")
      }
    None => abort("expected '\{name}' in the solution")
  }
}

///|
test "no dependencies: the highest version in range is chosen" {
  let reg = registry_of([
    pv("foo", "1.0.0", []),
    pv("foo", "1.2.0", []),
    pv("foo", "2.0.0", []),
  ])
  let sol = must_solve(reg, "foo", "^1.0.0")
  expect_version(sol, "foo", "1.2.0")
  assert_eq(sol.length(), 1)
}

///|
test "diamond dependency: ranges from both parents are intersected" {
  // app -> a ^1, app -> b ^1; a 1.0.0 -> c ^1.0.0; b 1.0.0 -> c ^1.2.0.
  // c must lie in ^1.0.0 intersect ^1.2.0 = [1.2.0, 2.0.0).
  let reg = registry_of([
    pv("app", "1.0.0", [("a", "^1.0.0"), ("b", "^1.0.0")]),
    pv("a", "1.0.0", [("c", "^1.0.0")]),
    pv("b", "1.0.0", [("c", "^1.2.0")]),
    pv("c", "1.0.0", []),
    pv("c", "1.2.0", []),
    pv("c", "1.5.0", []),
    pv("c", "2.0.0", []),
  ])
  let sol = must_solve(reg, "app", "1.0.0")
  expect_version(sol, "app", "1.0.0")
  expect_version(sol, "a", "1.0.0")
  expect_version(sol, "b", "1.0.0")
  expect_version(sol, "c", "1.5.0")
  assert_eq(sol.length(), 4)
}

///|
test "backtracking: newest version with an unsatisfiable dependency falls back" {
  // a 2.0.0 needs b ^2.0.0 but only b 1.5.0 exists, so the solver
  // must backtrack to a 1.0.0, which works with b 1.5.0.
  let reg = registry_of([
    pv("a", "2.0.0", [("b", "^2.0.0")]),
    pv("a", "1.0.0", [("b", "^1.0.0")]),
    pv("b", "1.5.0", []),
  ])
  let sol = must_solve(reg, "a", ">=1.0.0")
  expect_version(sol, "a", "1.0.0")
  expect_version(sol, "b", "1.5.0")
}

///|
test "direct conflict: two parents need disjoint ranges of one package" {
  // app -> a, b; a 1.0.0 -> c ^2.0.0; b 1.0.0 -> c ^1.0.0.
  let reg = registry_of([
    pv("app", "1.0.0", [("a", "^1.0.0"), ("b", "^1.0.0")]),
    pv("a", "1.0.0", [("c", "^2.0.0")]),
    pv("b", "1.0.0", [("c", "^1.0.0")]),
    pv("c", "1.0.0", []),
    pv("c", "2.0.0", []),
  ])
  ignore(must_fail(reg, "app", "1.0.0"))
}

///|
test "transitive conflict: the clash surfaces two levels down" {
  // app -> a; a 1.0.0 -> b ^1; b 1.0.0 -> c ^2; a also -> c ^1 via d.
  // app -> a ^1, app -> d ^1; a 1.0.0 -> b ^1.0.0;
  // b 1.0.0 -> c ^2.0.0; d 1.0.0 -> c ^1.0.0.
  let reg = registry_of([
    pv("app", "1.0.0", [("a", "^1.0.0"), ("d", "^1.0.0")]),
    pv("a", "1.0.0", [("b", "^1.0.0")]),
    pv("b", "1.0.0", [("c", "^2.0.0")]),
    pv("d", "1.0.0", [("c", "^1.0.0")]),
    pv("c", "1.0.0", []),
    pv("c", "2.0.0", []),
  ])
  ignore(must_fail(reg, "app", "1.0.0"))
}

///|
test "missing root: the requested package does not exist" {
  let reg = registry_of([pv("foo", "1.0.0", [])])
  ignore(must_fail(reg, "ghost", "^1.0.0"))
}

///|
test "missing root version: no version of the root matches the range" {
  let reg = registry_of([pv("foo", "1.0.0", []), pv("foo", "1.5.0", [])])
  ignore(must_fail(reg, "foo", "^2.0.0"))
}

///|
test "conflict through a shared transitive dependency with a fallback" {
  // app -> a ^1 (a 1.1.0 needs c ^2, a 1.0.0 needs c ^1),
  // app -> b ^1 (b 1.0.0 needs c ^1). Choosing a 1.1.0 conflicts,
  // so the solver must fall back to a 1.0.0.
  let reg = registry_of([
    pv("app", "1.0.0", [("a", "^1.0.0"), ("b", "^1.0.0")]),
    pv("a", "1.1.0", [("c", "^2.0.0")]),
    pv("a", "1.0.0", [("c", "^1.0.0")]),
    pv("b", "1.0.0", [("c", "^1.0.0")]),
    pv("c", "1.0.0", []),
    pv("c", "2.0.0", []),
  ])
  let sol = must_solve(reg, "app", "1.0.0")
  expect_version(sol, "a", "1.0.0")
  expect_version(sol, "c", "1.0.0")
}

///|
test "cycle: mutually dependent packages still solve" {
  // a 1.0.0 -> b ^1.0.0 and b 1.0.0 -> a ^1.0.0.
  let reg = registry_of([
    pv("a", "1.0.0", [("b", "^1.0.0")]),
    pv("b", "1.0.0", [("a", "^1.0.0")]),
  ])
  let sol = must_solve(reg, "a", "^1.0.0")
  expect_version(sol, "a", "1.0.0")
  expect_version(sol, "b", "1.0.0")
}

///|
test "regression case 184: cyclic back-dependency makes every root version fail" {
  let reg = registry_of([
    pv("a", "0.1.0", [("d", ">=0.0.0")]),
    pv("a", "1.0.0", [("d", "<=2.0.0")]),
    pv("a", "1.2.0", [("c", ">=1.1.0, <2.0.0")]),
    pv("b", "0.2.0", []),
    pv("b", "2.0.0", [("a", ">=2.1.0, <2.2.0"), ("d", ">=2.0.0")]),
    pv("c", "1.0.0", [("b", ">=3.0.0, <4.0.0"), ("d", "2.0.0")]),
    pv("c", "3.0.0", [("b", ">=2.0.0, <2.1.0")]),
    pv("d", "0.2.0", [("a", "2.1.0")]),
  ])
  ignore(must_fail(reg, "a", "<=2.0.0"))
}
