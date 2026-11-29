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
fn must_reject_range(s : String) -> Unit {
  match @range.Range::parse(s) {
    Ok(_) => abort("expected range '\{s}' to be rejected")
    Err(_) => ()
  }
}

///|
test "caret range bounds" {
  let range = r("^1.2.3")
  assert_true(range.contains(v("1.2.3")))
  assert_true(range.contains(v("1.9.9")))
  assert_true(!range.contains(v("2.0.0")))
  assert_true(!range.contains(v("1.2.2")))
  // Zero-major caret rules.
  let zero = r("^0.2.3")
  assert_true(zero.contains(v("0.2.9")))
  assert_true(!zero.contains(v("0.3.0")))
  let zero_zero = r("^0.0.3")
  assert_true(zero_zero.contains(v("0.0.3")))
  assert_true(!zero_zero.contains(v("0.0.4")))
}

///|
test "tilde ranges" {
  let range = r("~1.2")
  assert_true(range.contains(v("1.2.0")))
  assert_true(range.contains(v("1.2.9")))
  assert_true(!range.contains(v("1.3.0")))
  assert_true(!range.contains(v("1.1.9")))
  let full = r("~1.2.3")
  assert_true(full.contains(v("1.2.3")))
  assert_true(full.contains(v("1.2.9")))
  assert_true(!full.contains(v("1.3.0")))
  assert_true(!full.contains(v("1.2.2")))
  let major_only = r("~1")
  assert_true(major_only.contains(v("1.9.0")))
  assert_true(!major_only.contains(v("2.0.0")))
}

///|
test "comparator conjunction via comma (AND)" {
  let range = r(">=1.0.0,<2.0.0")
  assert_true(range.contains(v("1.0.0")))
  assert_true(range.contains(v("1.5.0")))
  assert_true(!range.contains(v("0.9.9")))
  assert_true(!range.contains(v("2.0.0")))
  let strict = r(">1.0.0,<=2.0.0")
  assert_true(!strict.contains(v("1.0.0")))
  assert_true(strict.contains(v("2.0.0")))
  assert_true(!strict.contains(v("2.0.1")))
}

///|
test "disjunction via || (OR)" {
  let range = r(">=2.0.0 || <1.0.0")
  assert_true(range.contains(v("0.5.0")))
  assert_true(range.contains(v("2.0.0")))
  assert_true(range.contains(v("3.0.0")))
  assert_true(!range.contains(v("1.5.0")))
  let carets = r("^1.0.0 || ^2.0.0")
  assert_true(carets.contains(v("1.5.0")))
  assert_true(carets.contains(v("2.5.0")))
  assert_true(!carets.contains(v("3.0.0")))
}

///|
test "exact and x-ranges" {
  let exact = r("1.2.3")
  assert_true(exact.contains(v("1.2.3")))
  assert_true(!exact.contains(v("1.2.4")))
  assert_true(!exact.contains(v("1.2.2")))
  let with_eq = r("=1.2.3")
  assert_true(with_eq.contains(v("1.2.3")))
  assert_true(!with_eq.contains(v("1.2.4")))
  let x_minor = r("1.2")
  assert_true(x_minor.contains(v("1.2.0")))
  assert_true(x_minor.contains(v("1.2.9")))
  assert_true(!x_minor.contains(v("1.3.0")))
  let x_major = r("1")
  assert_true(x_major.contains(v("1.9.9")))
  assert_true(!x_major.contains(v("2.0.0")))
}

///|
test "empty ranges" {
  assert_true(r(">=2.0.0,<1.0.0").is_empty())
  assert_true(r("^1.0.0").intersect(r("^2.0.0")).is_empty())
  assert_true(@range.Range::empty().is_empty())
  assert_true(!@range.Range::universe().is_empty())
  assert_true(!r("^1.0.0").is_empty())
}

///|
test "complement round-trip" {
  let a = r("^1.2.3")
  let not_a = a.complement()
  assert_true(!not_a.contains(v("1.5.0")))
  assert_true(not_a.contains(v("2.0.0")))
  assert_true(not_a.contains(v("1.0.0")))
  // A ∪ ¬A = universe: sample versions on both sides of the boundary.
  let union = a.union(not_a)
  for s in ["0.0.1", "1.2.2", "1.2.3", "1.9.9", "2.0.0", "5.0.0"] {
    assert_true(union.contains(v(s)))
  }
  // A ∩ ¬A = ∅.
  assert_true(a.intersect(not_a).is_empty())
  // Double complement restores membership.
  let nn = not_a.complement()
  assert_true(nn.contains(v("1.5.0")))
  assert_true(!nn.contains(v("2.0.0")))
  // Complement of universe is empty and vice versa.
  assert_true(@range.Range::universe().complement().is_empty())
  assert_true(@range.Range::empty().complement().contains(v("9.9.9")))
}

///|
test "subset checks" {
  assert_true(r("1.2.3").is_subset(r("^1.2.3")))
  assert_true(r("^1.2.3").is_subset(r(">=1.0.0")))
  assert_true(r("~1.2.3").is_subset(r("^1.2.3")))
  assert_true(!r("^1.2.3").is_subset(r("~1.2.3")))
  assert_true(!r("^2.0.0").is_subset(r("^1.0.0")))
  assert_true(r("^1.0.0").is_subset(r("^1.0.0 || ^2.0.0")))
  assert_true(@range.Range::empty().is_subset(r("^1.0.0")))
  assert_true(r("^1.0.0").is_subset(@range.Range::universe()))
}

///|
test "prerelease follows plain SemVer order (documented v1 rule)" {
  // No npm-style gating: 1.0.0-alpha precedes 1.0.0, so >=1.0.0
  // excludes it, while the caret range includes later prereleases
  // that fall inside [1.2.3, 2.0.0).
  assert_true(!r(">=1.0.0").contains(v("1.0.0-alpha")))
  assert_true(r("^1.2.3").contains(v("1.5.0-beta")))
  assert_true(r(">=1.0.0-alpha").contains(v("1.0.0-alpha")))
  assert_true(r(">=1.0.0-alpha").contains(v("1.0.0")))
}

///|
test "invalid constraints are rejected" {
  must_reject_range("")
  must_reject_range("^")
  must_reject_range(">=")
  must_reject_range(">=1.0.0,")
  must_reject_range("|| ^1.0.0")
  must_reject_range("^1.0.0 ||")
  must_reject_range("banana")
  must_reject_range("^1.2.3.4")
  must_reject_range("^01.2.3")
  must_reject_range("1.2-alpha") // prerelease needs a full version
}
