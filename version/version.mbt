///|
/// A semantic version (semver.org 2.0.0): `major.minor.patch`,
/// an optional prerelease (dot-separated identifiers after `-`),
/// and optional build metadata (after `+`).
///
/// Precedence (`compare`) follows the semver.org rules and ignores
/// build metadata. `equal` is full structural equality, build included.
pub struct Version {
  major : Int32
  minor : Int32
  patch : Int32
  prerelease : Array[String]
  build : String
}

///|
/// Construct a version directly from its parts.
pub fn Version::new(
  major : Int32,
  minor : Int32,
  patch : Int32,
  prerelease : Array[String],
  build : String,
) -> Version {
  { major, minor, patch, prerelease, build, }
}

///|
/// Split `s` on every occurrence of `sep`. Always returns at least
/// one part (possibly empty), mirroring `String::split` semantics.
fn split_on(s : String, sep : Char) -> Array[String] {
  let parts : Array[String] = []
  let mut cur : Array[Char] = []
  for ch in s {
    if ch == sep {
      parts.push(String::from_array(cur))
      cur = []
    } else {
      cur.push(ch)
    }
  }
  parts.push(String::from_array(cur))
  parts
}

///|
/// Split `s` at the first occurrence of `sep`, returning the part
/// before it and the part after it (without the separator).
/// Returns `None` when `sep` does not occur.
fn split_once(s : String, sep : Char) -> (String, String)? {
  let cur : Array[Char] = []
  let rest : Array[Char] = []
  let mut found = false
  for ch in s {
    if found {
      rest.push(ch)
    } else if ch == sep {
      found = true
    } else {
      cur.push(ch)
    }
  }
  if found {
    Some((String::from_array(cur), String::from_array(rest)))
  } else {
    None
  }
}

///|
/// Whether `ch` may appear in a prerelease or build identifier:
/// ASCII alphanumerics and hyphen, per the SemVer grammar.
fn is_ident_char(ch : Char) -> Bool {
  (ch >= '0' && ch <= '9') ||
  (ch >= 'A' && ch <= 'Z') ||
  (ch >= 'a' && ch <= 'z') ||
  ch == '-'
}

///|
/// Whether `s` is a non-empty all-digit string.
fn is_numeric_text(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  for ch in s {
    if ch < '0' || ch > '9' {
      return false
    }
  }
  true
}

///|
/// Parse a SemVer numeric component: digits only, no leading zeros
/// ("0" itself is fine), must fit in an `Int32`.
fn parse_number(s : String, what : String) -> Result[Int32, String] {
  if !is_numeric_text(s) {
    return Err("\{what} must be a non-negative integer, got '\{s}'")
  }
  if s.length() > 1 {
    let first = s.to_array()[0]
    if first == '0' {
      return Err("\{what} must not have a leading zero, got '\{s}'")
    }
  }
  let mut acc : Int32 = 0
  for ch in s {
    let digit = ch.to_int() - '0'.to_int()
    // Guard: acc * 10 + digit must stay <= 2147483647.
    if acc > 214748364 || (acc == 214748364 && digit > 7) {
      return Err("\{what} is too large, got '\{s}'")
    }
    acc = acc * 10 + digit
  }
  Ok(acc)
}

///|
/// Validate one dot-separated identifier list (prerelease or build).
/// Every identifier must be non-empty and use only identifier chars.
/// Numeric prerelease identifiers must not have leading zeros
/// (build identifiers may).
fn parse_identifiers(
  s : String,
  what : String,
  numeric_no_leading_zero : Bool,
) -> Result[Array[String], String] {
  let parts = split_on(s, '.')
  for part in parts {
    if part.is_empty() {
      return Err("\{what} contains an empty identifier, got '\{s}'")
    }
    for ch in part {
      if !is_ident_char(ch) {
        return Err("\{what} contains an invalid character, got '\{s}'")
      }
    }
    if numeric_no_leading_zero && is_numeric_text(part) && part.length() > 1 {
      let first = part.to_array()[0]
      if first == '0' {
        return Err(
          "\{what} numeric identifier must not have a leading zero, got '\{s}'",
        )
      }
    }
  }
  Ok(parts)
}

///|
/// Parse a SemVer string such as `1.2.3`, `1.0.0-rc.1` or
/// `1.0.0+build.5`. Returns `Err` with a human-readable reason
/// for anything that is not valid SemVer.
pub fn Version::parse(input : String) -> Result[Version, String] {
  if input.is_empty() {
    return Err("version string is empty")
  }
  // Build metadata: everything after the first '+'. A present '+'
  // with an empty tail is an error, not "no build metadata".
  let (no_build, build) = match split_once(input, '+') {
    Some((head, tail)) => {
      match parse_identifiers(tail, "build metadata", false) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      (head, tail)
    }
    None => (input, "")
  }
  // Prerelease: everything after the first '-' of what remains.
  // Same rule: a present '-' demands a valid identifier list.
  let (core, prerelease) = match split_once(no_build, '-') {
    Some((head, tail)) =>
      match parse_identifiers(tail, "prerelease", true) {
        Ok(ids) => (head, ids)
        Err(e) => return Err(e)
      }
    None => (no_build, [])
  }
  let parts = split_on(core, '.')
  if parts.length() != 3 {
    return Err("version core must be exactly major.minor.patch, got '\{core}'")
  }
  let major = match parse_number(parts[0], "major") {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let minor = match parse_number(parts[1], "minor") {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let patch = match parse_number(parts[2], "patch") {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  Ok({ major, minor, patch, prerelease, build, })
}

///|
/// Compare two prerelease identifier lists by semver.org precedence:
/// a version without prerelease outranks one with; numeric identifiers
/// compare numerically and rank below alphanumeric ones; alphanumeric
/// identifiers compare in ASCII order; a shorter list ranks below a
/// longer one when all shared identifiers are equal.
fn compare_prerelease(a : Array[String], b : Array[String]) -> Int32 {
  if a.is_empty() && b.is_empty() {
    return 0
  }
  if a.is_empty() {
    return 1 // release > prerelease
  }
  if b.is_empty() {
    return -1
  }
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut i : Int32 = 0
  while i < n {
    let x = a[i]
    let y = b[i]
    if x != y {
      let x_num = is_numeric_text(x)
      let y_num = is_numeric_text(y)
      if x_num && y_num {
        // No leading zeros, so a longer digit string is a bigger
        // number; equal lengths compare lexicographically.
        if x.length() != y.length() {
          return if x.length() < y.length() { -1 } else { 1 }
        }
        return if String::lexical_compare(x, y) < 0 { -1 } else { 1 }
      } else if x_num {
        return -1 // numeric < alphanumeric
      } else if y_num {
        return 1
      } else {
        // NOTE: String's `<` operator is not plain lexicographic
        // order in this toolchain; `String::lexical_compare` is.
        return if String::lexical_compare(x, y) < 0 { -1 } else { 1 }
      }
    }
    i = i + 1
  }
  if a.length() == b.length() {
    0
  } else if a.length() < b.length() {
    -1
  } else {
    1
  }
}

///|
/// SemVer precedence: compare major, minor, patch numerically, then
/// prerelease by the semver.org rules. Build metadata is ignored.
/// Returns a negative number, zero, or a positive number.
pub fn Version::compare(a : Version, b : Version) -> Int32 {
  if a.major != b.major {
    return if a.major < b.major { -1 } else { 1 }
  }
  if a.minor != b.minor {
    return if a.minor < b.minor { -1 } else { 1 }
  }
  if a.patch != b.patch {
    return if a.patch < b.patch { -1 } else { 1 }
  }
  compare_prerelease(a.prerelease, b.prerelease)
}

///|
/// Full structural equality, build metadata included. Note this is
/// stricter than precedence: `1.0.0+a` and `1.0.0+b` compare equal
/// but are not `equal`.
pub fn Version::equal(a : Version, b : Version) -> Bool {
  if a.major != b.major || a.minor != b.minor || a.patch != b.patch {
    return false
  }
  if a.build != b.build {
    return false
  }
  if a.prerelease.length() != b.prerelease.length() {
    return false
  }
  let mut i : Int32 = 0
  while i < a.prerelease.length() {
    if a.prerelease[i] != b.prerelease[i] {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Render back to canonical SemVer text. For any valid input `s`
/// without redundant characters, `parse(s).to_string() == s`.
pub fn Version::to_string(self : Version) -> String {
  let mut out = "\{self.major}.\{self.minor}.\{self.patch}"
  if !self.prerelease.is_empty() {
    let mut pre = ""
    let mut first = true
    for id in self.prerelease {
      if first {
        pre = id
        first = false
      } else {
        pre = pre + "." + id
      }
    }
    out = out + "-" + pre
  }
  if self.build != "" {
    out = out + "+" + self.build
  }
  out
}
