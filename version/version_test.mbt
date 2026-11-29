///|
/// Parse `s`, failing the test with the parse error if rejected.
fn must_parse(s : String) -> @version.Version {
  match @version.Version::parse(s) {
    Ok(v) => v
    Err(e) => {
      println("expected '\{s}' to parse, got error: \{e}")
      abort("must_parse failed")
    }
  }
}

///|
/// Assert that `s` is rejected by the parser.
fn must_reject(s : String) -> Unit {
  match @version.Version::parse(s) {
    Ok(v) =>
      abort("expected '\{s}' to be rejected, but it parsed as \{v.to_string()}")
    Err(_) => ()
  }
}

///|
test "semver.org precedence chain" {
  // The official example chain from semver.org:
  // 1.0.0-alpha < 1.0.0-alpha.1 < 1.0.0-alpha.beta < 1.0.0-beta
  // < 1.0.0-beta.2 < 1.0.0-beta.11 < 1.0.0-rc.1 < 1.0.0
  let chain = [
    "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2",
    "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0",
  ]
  let mut i : Int32 = 0
  while i < chain.length() - 1 {
    let a = must_parse(chain[i])
    let b = must_parse(chain[i + 1])
    assert_true(@version.Version::compare(a, b) < 0)
    assert_true(@version.Version::compare(b, a) > 0)
    i = i + 1
  }
  // Every element compares equal to itself.
  for s in chain {
    let v = must_parse(s)
    assert_eq(@version.Version::compare(v, v), 0)
  }
}

///|
test "core fields compare numerically, not lexicographically" {
  assert_true(
    @version.Version::compare(must_parse("1.9.0"), must_parse("1.10.0")) < 0,
  )
  assert_true(
    @version.Version::compare(must_parse("2.0.0"), must_parse("10.0.0")) < 0,
  )
  assert_true(
    @version.Version::compare(must_parse("1.0.9"), must_parse("1.0.10")) < 0,
  )
}

///|
test "build metadata is ignored for precedence but kept for equality" {
  let a = must_parse("1.0.0+build.1")
  let b = must_parse("1.0.0+build.2")
  assert_eq(@version.Version::compare(a, b), 0)
  assert_true(!@version.Version::equal(a, b))
  assert_true(@version.Version::equal(a, must_parse("1.0.0+build.1")))
}

///|
test "parse round-trips through to_string" {
  let samples = [
    "0.0.0", "1.2.3", "10.20.30", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-0.3.7",
    "1.0.0-x-y-z.--", "1.0.0+build.5", "1.0.0-rc.1+build.5", "2.1.3-beta.11+exp.sha.5114f85",
  ]
  for s in samples {
    assert_eq(must_parse(s).to_string(), s)
  }
}

///|
test "parsed fields land in the right places" {
  let v = must_parse("1.2.3-rc.4+build.9")
  assert_eq(v.major, 1)
  assert_eq(v.minor, 2)
  assert_eq(v.patch, 3)
  assert_eq(v.prerelease.length(), 2)
  assert_eq(v.prerelease[0], "rc")
  assert_eq(v.prerelease[1], "4")
  assert_eq(v.build, "build.9")
  let plain = must_parse("4.5.6")
  assert_eq(plain.prerelease.length(), 0)
  assert_eq(plain.build, "")
}

///|
test "invalid inputs are rejected" {
  must_reject("")
  must_reject("1")
  must_reject("1.2")
  must_reject("1.2.3.4")
  must_reject("v1.2.3")
  must_reject("1.2.x")
  must_reject("1.02.3") // leading zero in minor
  must_reject("01.2.3") // leading zero in major
  must_reject("1.2.3-") // empty prerelease
  must_reject("1.2.3-alpha..1") // empty prerelease identifier
  must_reject("1.2.3-01") // numeric prerelease identifier with leading zero
  must_reject("1.2.3-alpha_1") // '_' is not an identifier char
  must_reject("1.2.3+") // empty build metadata
  must_reject("1.2.3+bu ild") // space is not an identifier char
  must_reject("-1.2.3")
  must_reject("1.2.3 ")
  must_reject("99999999999999999999.0.0") // overflows Int32
}
