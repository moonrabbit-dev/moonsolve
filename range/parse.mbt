///|
/// Constraint-string parsing.
///
/// Grammar (v1):
///   constraint := or_group ("||" or_group)*
///   or_group   := comparator ("," comparator)*     // AND
///   comparator := ("^" | "~" | ">=" | "<=" | ">" | "<" | "=")? version
///   version    := full SemVer, or a partial `major` / `major.minor`
///
/// Semantics:
/// - bare / `=` with a full version: exactly that version;
///   with a partial version: the x-range (`1.2` = [1.2.0, 1.3.0),
///   `1` = [1.0.0, 2.0.0)).
/// - `^`: compatible range. `^1.2.3` = [1.2.3, 2.0.0);
///   `^0.2.3` = [0.2.3, 0.3.0); `^0.0.3` = [0.0.3, 0.0.4).
/// - `~`: patch-level range. `~1.2.3` = [1.2.3, 1.3.0);
///   `~1.2` = [1.2.0, 1.3.0); `~1` = [1.0.0, 2.0.0).
/// - comparators with partial versions fill missing components
///   with 0 (simple rule, documented): `>=1.2` means `>=1.2.0`,
///   `>1.2` means `>1.2.0`.
/// - prerelease/build parts require a full version.

///|
/// Split `s` on a multi-character separator, returning the pieces
/// (always at least one, possibly empty).
fn split_on_text(s : String, sep : String) -> Array[String] {
  let sep_chars = sep.to_array()
  let chars = s.to_array()
  let parts : Array[String] = []
  let mut cur : Array[Char] = []
  let mut i : Int32 = 0
  while i < chars.length() {
    let mut matched = i + sep_chars.length() <= chars.length()
    if matched {
      let mut j : Int32 = 0
      while j < sep_chars.length() {
        if chars[i + j] != sep_chars[j] {
          matched = false
          break
        }
        j = j + 1
      }
    }
    if matched {
      parts.push(String::from_array(cur))
      cur = []
      i = i + sep_chars.length()
    } else {
      cur.push(chars[i])
      i = i + 1
    }
  }
  parts.push(String::from_array(cur))
  parts
}

///|
/// Parse a non-negative integer component (digits, no leading zeros).
fn parse_uint(s : String) -> Result[Int32, String] {
  if s.is_empty() {
    return Err("empty number in version constraint")
  }
  for ch in s {
    if ch < '0' || ch > '9' {
      return Err("invalid number '\{s}' in version constraint")
    }
  }
  if s.length() > 1 && s.to_array()[0] == '0' {
    return Err("number '\{s}' must not have a leading zero")
  }
  let mut acc : Int32 = 0
  for ch in s {
    let digit = ch.to_int() - '0'.to_int()
    if acc > 214748364 || (acc == 214748364 && digit > 7) {
      return Err("number '\{s}' is too large")
    }
    acc = acc * 10 + digit
  }
  Ok(acc)
}

///|
/// Parse a possibly-partial version: returns the version (missing
/// components filled with 0) and how many components were given
/// (1, 2 or 3). A prerelease/build suffix forces a full version.
fn parse_partial(s : String) -> Result[(@version.Version, Int32), String] {
  // The core is the part before any '-' or '+'.
  let mut core_end = s.length()
  let chars = s.to_array()
  let mut i : Int32 = 0
  while i < chars.length() {
    if chars[i] == '-' || chars[i] == '+' {
      core_end = i
      break
    }
    i = i + 1
  }
  let core = s[:core_end].to_owned()
  let dot_parts = split_on_text(core, ".")
  if dot_parts.length() > 3 {
    return Err("too many components in version '\{s}'")
  }
  if core_end != s.length() {
    // Has prerelease/build: must be a valid full version.
    if dot_parts.length() != 3 {
      return Err("prerelease/build require a full version, got '\{s}'")
    }
    return match @version.Version::parse(s) {
      Ok(v) => Ok((v, 3))
      Err(e) => Err(e)
    }
  }
  let major = match parse_uint(dot_parts[0]) {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  let minor = if dot_parts.length() >= 2 {
    match parse_uint(dot_parts[1]) {
      Ok(n) => n
      Err(e) => return Err(e)
    }
  } else {
    0
  }
  let patch = if dot_parts.length() >= 3 {
    match parse_uint(dot_parts[2]) {
      Ok(n) => n
      Err(e) => return Err(e)
    }
  } else {
    0
  }
  Ok((@version.Version::new(major, minor, patch, [], ""), dot_parts.length()))
}

///|
fn bump_major(v : @version.Version) -> @version.Version {
  @version.Version::new(v.major + 1, 0, 0, [], "")
}

///|
fn bump_minor(v : @version.Version) -> @version.Version {
  @version.Version::new(v.major, v.minor + 1, 0, [], "")
}

///|
fn bump_patch(v : @version.Version) -> @version.Version {
  @version.Version::new(v.major, v.minor, v.patch + 1, [], "")
}

///|
/// A range consisting of the single interval [low, high).
fn half_open(low : @version.Version, high : @version.Version) -> Range {
  from_intervals([{ low: Inclusive(low), high: Exclusive(high), }])
}

///|
/// Compile one comparator (already trimmed, no separators) to a range.
fn parse_comparator(text : String) -> Result[Range, String] {
  let (op, rest) = if text.has_prefix(">=") {
    (">=", text[2:].to_owned())
  } else if text.has_prefix("<=") {
    ("<=", text[2:].to_owned())
  } else if text.has_prefix(">") {
    (">", text[1:].to_owned())
  } else if text.has_prefix("<") {
    ("<", text[1:].to_owned())
  } else if text.has_prefix("^") {
    ("^", text[1:].to_owned())
  } else if text.has_prefix("~") {
    ("~", text[1:].to_owned())
  } else if text.has_prefix("=") {
    ("=", text[1:].to_owned())
  } else {
    ("=", text)
  }
  let version_text = rest.trim().to_owned()
  if version_text.is_empty() {
    return Err("missing version in comparator '\{text}'")
  }
  let (base, parts) = match parse_partial(version_text) {
    Ok(x) => x
    Err(e) => return Err(e)
  }
  let range = match op {
    "=" =>
      if parts == 3 {
        Range::exact(base)
      } else if parts == 2 {
        half_open(base, bump_minor(base))
      } else {
        half_open(base, bump_major(base))
      }
    "^" =>
      if parts == 1 {
        half_open(base, bump_major(base))
      } else if parts == 2 {
        if base.major > 0 {
          half_open(base, bump_major(base))
        } else {
          half_open(base, bump_minor(base))
        }
      } else if base.major > 0 {
        half_open(base, bump_major(base))
      } else if base.minor > 0 {
        half_open(base, bump_minor(base))
      } else {
        half_open(base, bump_patch(base))
      }
    "~" =>
      if parts == 1 {
        half_open(base, bump_major(base))
      } else {
        half_open(base, bump_minor(base))
      }
    ">=" => from_intervals([{ low: Inclusive(base), high: Unbounded, }])
    ">" => from_intervals([{ low: Exclusive(base), high: Unbounded, }])
    "<=" => from_intervals([{ low: Unbounded, high: Inclusive(base), }])
    "<" => from_intervals([{ low: Unbounded, high: Exclusive(base), }])
    _ => return Err("unknown operator in comparator '\{text}'")
  }
  Ok(range)
}

///|
/// Parse a constraint string such as `^1.2.3`,
/// `>=1.0.0,<2.0.0` or `^1.0.0 || ^2.0.0`.
/// Returns `Err` with a human-readable reason on bad input.
pub fn Range::parse(input : String) -> Result[Range, String] {
  let trimmed = input.trim().to_owned()
  if trimmed.is_empty() {
    return Err("constraint string is empty")
  }
  let mut result = Range::empty()
  for group in split_on_text(trimmed, "||") {
    let group = group.trim().to_owned()
    if group.is_empty() {
      return Err("empty alternative in constraint '\{input}'")
    }
    let mut conjunction = Range::universe()
    for piece in split_on_text(group, ",") {
      let piece = piece.trim().to_owned()
      if piece.is_empty() {
        return Err("empty comparator in constraint '\{input}'")
      }
      let r = match parse_comparator(piece) {
        Ok(r) => r
        Err(e) => return Err(e)
      }
      conjunction = conjunction.intersect(r)
    }
    result = result.union(conjunction)
  }
  Ok(result)
}
