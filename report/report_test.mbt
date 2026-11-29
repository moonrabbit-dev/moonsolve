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
fn contains(haystack : String, needle : String) -> Bool {
  let h = haystack.to_array()
  let n = needle.to_array()
  if n.is_empty() {
    return true
  }
  let mut i = 0
  while i + n.length() <= h.length() {
    let mut matched = true
    let mut j = 0
    while j < n.length() {
      if h[i + j] != n[j] {
        matched = false
        break
      }
      j = j + 1
    }
    if matched {
      return true
    }
    i = i + 1
  }
  false
}

///|
test "failure explanation names the conflicting packages and versions" {
  // app -> a ^1, b ^1; a 1.0.0 -> c ^2.0.0; b 1.0.0 -> c ^1.0.0.
  let reg = @registry.Registry::new()
  reg.add(pv("app", "1.0.0", [("a", "^1.0.0"), ("b", "^1.0.0")]))
  reg.add(pv("a", "1.0.0", [("c", "^2.0.0")]))
  reg.add(pv("b", "1.0.0", [("c", "^1.0.0")]))
  reg.add(pv("c", "1.0.0", []))
  reg.add(pv("c", "2.0.0", []))
  let err = match @solver.solve(reg, "app", r("1.0.0")) {
    Ok(_) => abort("expected solving to fail")
    Err(e) => e
  }
  let text = @report.explain_failure(err)
  assert_true(contains(text, "a 1.0.0 depends on c"))
  assert_true(contains(text, "b 1.0.0 depends on c"))
  assert_true(contains(text, "are incompatible"))
  assert_true(contains(text, "version solving failed"))
}

///|
test "failure explanation reports a range with no matching versions" {
  let reg = @registry.Registry::new()
  reg.add(pv("foo", "1.0.0", []))
  reg.add(pv("foo", "1.5.0", []))
  let err = match @solver.solve(reg, "foo", r("^2.0.0")) {
    Ok(_) => abort("expected solving to fail")
    Err(e) => e
  }
  let text = @report.explain_failure(err)
  assert_true(contains(text, "No versions of foo match"))
  assert_true(contains(text, "version solving failed"))
}

///|
test "solution description lists the chosen versions sorted by name" {
  let reg = @registry.Registry::new()
  reg.add(pv("app", "1.0.0", [("a", "^1.0.0"), ("b", "^1.0.0")]))
  reg.add(pv("a", "1.0.0", [("c", "^1.0.0")]))
  reg.add(pv("b", "1.0.0", [("c", "^1.2.0")]))
  reg.add(pv("c", "1.0.0", []))
  reg.add(pv("c", "1.5.0", []))
  let sol = match @solver.solve(reg, "app", r("1.0.0")) {
    Ok(s) => s
    Err(_) => abort("expected solving to succeed")
  }
  let text = @report.describe_solution(sol)
  assert_eq(text, "a 1.0.0\napp 1.0.0\nb 1.0.0\nc 1.5.0")
}
