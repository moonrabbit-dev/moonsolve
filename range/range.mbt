///|
/// One end of an interval. `Unbounded` is -infinity on the low side
/// and +infinity on the high side.
priv enum Bound {
  Unbounded
  Inclusive(@version.Version)
  Exclusive(@version.Version)
}

///|
/// A single interval between two bounds. Kept normalized by
/// `normalize`: a stored interval is never empty.
struct Interval {
  low : Bound
  high : Bound
}

///|
/// A set of versions, represented as a normalized list of disjoint,
/// non-adjacent intervals sorted by their low bound.
///
/// Prerelease rule (v1, deliberately simple): versions are compared
/// by plain SemVer precedence everywhere, with no npm-style
/// prerelease gating. Consequences, both intended:
/// - `>=1.0.0` does NOT contain `1.0.0-alpha` (it precedes 1.0.0);
/// - `^1.2.3` DOES contain `1.5.0-beta` (it lies in [1.2.3, 2.0.0)).
/// See docs/design.md.
pub struct Range {
  priv intervals : Array[Interval]
}

///|
/// Compare two bounds as interval LOW ends: unbounded is smallest;
/// at the same version, inclusive starts earlier than exclusive.
fn compare_low(a : Bound, b : Bound) -> Int32 {
  match (a, b) {
    (Unbounded, Unbounded) => 0
    (Unbounded, _) => -1
    (_, Unbounded) => 1
    (Inclusive(x), Inclusive(y)) => @version.Version::compare(x, y)
    (Exclusive(x), Exclusive(y)) => @version.Version::compare(x, y)
    (Inclusive(x), Exclusive(y)) => {
      let c = @version.Version::compare(x, y)
      if c == 0 {
        -1
      } else {
        c
      }
    }
    (Exclusive(x), Inclusive(y)) => {
      let c = @version.Version::compare(x, y)
      if c == 0 {
        1
      } else {
        c
      }
    }
  }
}

///|
/// Compare two bounds as interval HIGH ends: unbounded is largest;
/// at the same version, exclusive ends earlier than inclusive.
fn compare_high(a : Bound, b : Bound) -> Int32 {
  match (a, b) {
    (Unbounded, Unbounded) => 0
    (Unbounded, _) => 1
    (_, Unbounded) => -1
    (Inclusive(x), Inclusive(y)) => @version.Version::compare(x, y)
    (Exclusive(x), Exclusive(y)) => @version.Version::compare(x, y)
    (Exclusive(x), Inclusive(y)) => {
      let c = @version.Version::compare(x, y)
      if c == 0 {
        -1
      } else {
        c
      }
    }
    (Inclusive(x), Exclusive(y)) => {
      let c = @version.Version::compare(x, y)
      if c == 0 {
        1
      } else {
        c
      }
    }
  }
}

///|
/// The version carried by a bound, if any.
fn bound_version(b : Bound) -> @version.Version? {
  match b {
    Unbounded => None
    Inclusive(v) => Some(v)
    Exclusive(v) => Some(v)
  }
}

///|
/// Whether an interval contains no version at all.
fn interval_is_empty(iv : Interval) -> Bool {
  match (bound_version(iv.low), bound_version(iv.high)) {
    (Some(x), Some(y)) => {
      let c = @version.Version::compare(x, y)
      if c > 0 {
        true
      } else if c == 0 {
        // [v, v] holds exactly v; any exclusive end kills it.
        match (iv.low, iv.high) {
          (Inclusive(_), Inclusive(_)) => false
          _ => true
        }
      } else {
        false
      }
    }
    _ => false // an unbounded side always leaves room
  }
}

///|
/// Whether two consecutive (sorted) intervals overlap or touch with
/// no version left uncovered between them, i.e. they must merge.
/// The only touching case that does NOT merge is
/// `..., Exclusive(v)) + (Exclusive(v), ...`, which misses `v`.
fn mergeable(last : Interval, next : Interval) -> Bool {
  match (bound_version(last.high), bound_version(next.low)) {
    (None, _) => true // last already reaches +infinity
    (_, None) => true // next starts at -infinity (only as first)
    (Some(h), Some(l)) => {
      let c = @version.Version::compare(h, l)
      if c > 0 {
        true
      } else if c < 0 {
        false
      } else {
        match (last.high, next.low) {
          (Exclusive(_), Exclusive(_)) => false
          _ => true
        }
      }
    }
  }
}

///|
/// Sort, drop empties, and merge overlapping/touching intervals.
fn normalize(raw : Array[Interval]) -> Array[Interval] {
  let non_empty : Array[Interval] = []
  for iv in raw {
    if !interval_is_empty(iv) {
      non_empty.push(iv)
    }
  }
  non_empty.sort_by(fn(a, b) { compare_low(a.low, b.low) })
  let out : Array[Interval] = []
  for iv in non_empty {
    if out.is_empty() {
      out.push(iv)
    } else {
      let last = out[out.length() - 1]
      if mergeable(last, iv) {
        let high = if compare_high(last.high, iv.high) >= 0 {
          last.high
        } else {
          iv.high
        }
        out[out.length() - 1] = { low: last.low, high, }
      } else {
        out.push(iv)
      }
    }
  }
  out
}

///|
/// Build a range from raw intervals, normalizing them.
fn from_intervals(raw : Array[Interval]) -> Range {
  { intervals: normalize(raw), }
}

///|
/// The empty set of versions.
pub fn Range::empty() -> Range {
  { intervals: [], }
}

///|
/// The set of all versions.
pub fn Range::universe() -> Range {
  { intervals: [{ low: Unbounded, high: Unbounded, }], }
}

///|
/// The set containing exactly one version.
pub fn Range::exact(v : @version.Version) -> Range {
  { intervals: [{ low: Inclusive(v), high: Inclusive(v), }], }
}

///|
/// Whether this set contains no version.
pub fn Range::is_empty(self : Range) -> Bool {
  self.intervals.is_empty()
}

///|
/// Whether `v` belongs to this set.
pub fn Range::contains(self : Range, v : @version.Version) -> Bool {
  for iv in self.intervals {
    let low_ok = match iv.low {
      Unbounded => true
      Inclusive(x) => @version.Version::compare(v, x) >= 0
      Exclusive(x) => @version.Version::compare(v, x) > 0
    }
    let high_ok = match iv.high {
      Unbounded => true
      Inclusive(x) => @version.Version::compare(v, x) <= 0
      Exclusive(x) => @version.Version::compare(v, x) < 0
    }
    if low_ok && high_ok {
      return true
    }
  }
  false
}

///|
/// Intersect two intervals; `None` when the overlap is empty.
fn intersect_interval(a : Interval, b : Interval) -> Interval? {
  let low = if compare_low(a.low, b.low) >= 0 { a.low } else { b.low }
  let high = if compare_high(a.high, b.high) <= 0 { a.high } else { b.high }
  let iv = { low, high, }
  if interval_is_empty(iv) {
    None
  } else {
    Some(iv)
  }
}

///|
/// The set of versions that are in both `self` and `other`.
pub fn Range::intersect(self : Range, other : Range) -> Range {
  let raw : Array[Interval] = []
  for a in self.intervals {
    for b in other.intervals {
      match intersect_interval(a, b) {
        Some(iv) => raw.push(iv)
        None => ()
      }
    }
  }
  from_intervals(raw)
}

///|
/// The set of versions that are in `self` or `other` (or both).
pub fn Range::union(self : Range, other : Range) -> Range {
  let raw : Array[Interval] = []
  for iv in self.intervals {
    raw.push(iv)
  }
  for iv in other.intervals {
    raw.push(iv)
  }
  from_intervals(raw)
}

///|
/// Flip a bound to the other side of its version: inclusive becomes
/// exclusive and vice versa. Unbounded has no flip and never
/// reaches this function (complement handles the ends separately).
fn flip(b : Bound) -> Bound {
  match b {
    Inclusive(v) => Exclusive(v)
    Exclusive(v) => Inclusive(v)
    Unbounded => Unbounded
  }
}

///|
/// The set of all versions NOT in `self`.
pub fn Range::complement(self : Range) -> Range {
  if self.intervals.is_empty() {
    return Range::universe()
  }
  let raw : Array[Interval] = []
  let first = self.intervals[0]
  match first.low {
    Unbounded => ()
    low => raw.push({ low: Unbounded, high: flip(low), })
  }
  let mut i : Int32 = 0
  while i < self.intervals.length() - 1 {
    let a = self.intervals[i]
    let b = self.intervals[i + 1]
    raw.push({ low: flip(a.high), high: flip(b.low), })
    i = i + 1
  }
  let last = self.intervals[self.intervals.length() - 1]
  match last.high {
    Unbounded => ()
    high => raw.push({ low: flip(high), high: Unbounded, })
  }
  from_intervals(raw)
}

///|
/// Whether every version in `self` is also in `other`.
/// Computed as: `self` intersected with the complement of `other`
/// must be empty.
pub fn Range::is_subset(self : Range, other : Range) -> Bool {
  self.intersect(other.complement()).is_empty()
}
