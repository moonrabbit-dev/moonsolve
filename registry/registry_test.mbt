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
test "versions are kept sorted ascending regardless of insertion order" {
  let reg = @registry.Registry::new()
  reg.add(pv("foo", "1.2.0", []))
  reg.add(pv("foo", "0.9.0", []))
  reg.add(pv("foo", "2.0.0", []))
  reg.add(pv("foo", "1.0.0", []))
  let versions = reg.versions_of("foo")
  assert_eq(versions.length(), 4)
  assert_eq(versions[0].version.to_string(), "0.9.0")
  assert_eq(versions[1].version.to_string(), "1.0.0")
  assert_eq(versions[2].version.to_string(), "1.2.0")
  assert_eq(versions[3].version.to_string(), "2.0.0")
}

///|
test "unknown package has no versions and no dependencies" {
  let reg = @registry.Registry::new()
  assert_eq(reg.versions_of("ghost").length(), 0)
  assert_eq(reg.dependencies_of("ghost", v("1.0.0")).length(), 0)
}

///|
test "dependencies_of returns the declared dependencies" {
  let reg = @registry.Registry::new()
  reg.add(pv("foo", "1.0.0", [("bar", "^2.0.0"), ("baz", ">=1.0.0, <1.5.0")]))
  reg.add(pv("foo", "2.0.0", []))
  let deps = reg.dependencies_of("foo", v("1.0.0"))
  assert_eq(deps.length(), 2)
  assert_eq(deps[0].0, "bar")
  assert_true(deps[0].1.contains(v("2.3.0")))
  assert_true(!deps[0].1.contains(v("1.0.0")))
  assert_eq(deps[1].0, "baz")
  assert_true(deps[1].1.contains(v("1.4.0")))
  assert_true(!deps[1].1.contains(v("1.5.0")))
  // The other version declares no dependencies.
  assert_eq(reg.dependencies_of("foo", v("2.0.0")).length(), 0)
  // An unknown version of a known package has no dependencies.
  assert_eq(reg.dependencies_of("foo", v("9.9.9")).length(), 0)
}

///|
test "re-adding the same version replaces its dependencies" {
  let reg = @registry.Registry::new()
  reg.add(pv("foo", "1.0.0", [("bar", "^1.0.0")]))
  reg.add(pv("foo", "1.0.0", [("bar", "^2.0.0"), ("qux", "^1.0.0")]))
  assert_eq(reg.versions_of("foo").length(), 1)
  assert_eq(reg.dependencies_of("foo", v("1.0.0")).length(), 2)
}

///|
test "package_names lists every package sorted" {
  let reg = @registry.Registry::new()
  reg.add(pv("zeta", "1.0.0", []))
  reg.add(pv("alpha", "1.0.0", []))
  reg.add(pv("mid", "1.0.0", []))
  assert_eq(reg.package_names(), ["alpha", "mid", "zeta"])
}
