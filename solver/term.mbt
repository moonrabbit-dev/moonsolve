///|
/// A statement about one package, PubGrub's fundamental unit:
/// a positive term asserts "the selected version of `package`
/// lies in `range`"; a negative term asserts the opposite, and is
/// also true when the package is not selected at all.
///
/// Terms denote sets of versions: a positive term denotes its
/// range, a negative term denotes the complement of its range.
/// All set operations below work on those denoted sets.
pub struct Term {
  pkg : String
  range : @range.Range
  positive : Bool
}

///|
/// Construct a term directly from its parts.
pub fn Term::new(pkg : String, range : @range.Range, positive : Bool) -> Term {
  { pkg, range, positive, }
}

///|
/// The same statement about the same versions, with opposite truth
/// value: the negation of `foo in ^1.0.0` is `foo not in ^1.0.0`.
pub fn Term::negate(self : Term) -> Term {
  { pkg: self.pkg, range: self.range, positive: !self.positive, }
}

///|
/// The set of versions denoted by a term: its range when positive,
/// the complement of its range when negative.
fn term_set(t : Term) -> @range.Range {
  if t.positive {
    t.range
  } else {
    t.range.complement()
  }
}

///|
/// Structural equality of terms (ranges compare as sets).
pub fn Term::equal(a : Term, b : Term) -> Bool {
  a.pkg == b.pkg && a.positive == b.positive && a.range.equal(b.range)
}

///|
/// The union of two terms, with PubGrub's polarity-aware set
/// algebra (as in pubgrub-rs's `Term::union`): the union is
/// negative when at least one input is negative, because a
/// negative term allows the package to be unselected. Note this
/// is NOT plain union of denoted sets: `Positive(r)` asserts the
/// package is selected with a version in `r`, while
/// `Negative(r)` asserts it is unselected or outside `r`, and the
/// algebra keeps that distinction. This is the merged term
/// produced by generalized resolution in conflict resolution:
/// if the union term is true, at least one input term is true.
fn term_union(a : Term, b : Term) -> Term {
  match (a.positive, b.positive) {
    (true, true) =>
      { pkg: a.pkg, range: a.range.union(b.range), positive: true, }
    (true, false) =>
      {
        // Positive(p) union Negative(n) = Negative(n \ p)
        pkg: a.pkg,
        range: b.range.intersect(a.range.complement()),
        positive: false,
      }
    (false, true) =>
      {
        // Negative(n) union Positive(p) = Negative(n \ p)
        pkg: a.pkg,
        range: a.range.intersect(b.range.complement()),
        positive: false,
      }
    (false, false) =>
      {
        // Negative(r1) union Negative(r2) = Negative(r1 intersect r2)
        pkg: a.pkg,
        range: a.range.intersect(b.range),
        positive: false,
      }
  }
}

///|
/// Whether `a` is a subset of `b` in PubGrub's term algebra
/// (`a` intersect `b` == `a`): every selection state that makes
/// `a` true also makes `b` true. The polarity cases are the ones
/// pubgrub-rs uses; in particular a negative term is never a
/// subset of a positive one, since only the negative term allows
/// the package to be unselected.
fn term_subset(a : Term, b : Term) -> Bool {
  match (a.positive, b.positive) {
    (true, true) => a.range.is_subset(b.range)
    (true, false) => a.range.intersect(b.range).is_empty()
    (false, true) => false
    (false, false) => b.range.is_subset(a.range)
  }
}

///|
/// Whether two terms are mutually exclusive: their intersection
/// (in the polarity-aware algebra) is the never-true term
/// `Positive(empty)`. Two negative terms are never disjoint,
/// since both allow the package to be unselected.
fn term_disjoint(a : Term, b : Term) -> Bool {
  let both = term_intersect(a, b)
  both.positive && both.range.is_empty()
}

///|
/// The term denoting the intersection of the two terms' denoted
/// sets: it is true exactly when both input terms are true. Used
/// to normalize incompatibilities to one term per package.
fn term_intersect(a : Term, b : Term) -> Term {
  if !a.positive && !b.positive {
    // ~A intersect ~B = ~(A union B)
    { pkg: a.pkg, range: a.range.union(b.range), positive: false, }
  } else {
    { pkg: a.pkg, range: term_set(a).intersect(term_set(b)), positive: true, }
  }
}

///|
/// Why an incompatibility exists. External incompatibilities come
/// from facts about the registry (a package version's dependency,
/// a range with no matching versions, the root requirement);
/// derived ones are produced by conflict resolution and record
/// the two incompatibilities they were resolved from.
pub enum IncompatCause {
  Root
  NoVersions
  Dependency(String, @version.Version)
  Derived(Int32, Int32)
}

///|
/// A set of terms that must not all be true at once. Normalized
/// (by `normalize_terms`) to at most one term per package, with
/// terms sorted by package name. `id` is the incompatibility's
/// index in the solver's incompatibility list and is what
/// `Derived` causes and derivation records refer to.
pub struct Incompatibility {
  id : Int32
  terms : Array[Term]
  cause : IncompatCause
}

///|
/// The term in `terms` that refers to `pkg`, if any.
fn find_term(terms : Array[Term], pkg : String) -> Term? {
  for t in terms {
    if t.pkg == pkg {
      return Some(t)
    }
  }
  None
}

///|
/// Normalize a raw term list: merge terms that refer to the same
/// package (by intersection) and sort by package name. When
/// `drop_root_positive` is set and more than one term remains,
/// positive terms about the root package whose range contains the
/// root version are dropped: the root is always selected at that
/// version, so such a term is always satisfied and carries no
/// information (this is PubGrub's own normalization for derived
/// incompatibilities).
fn normalize_terms(
  raw : Array[Term],
  root_pkg : String,
  root_version : @version.Version,
  drop_root_positive : Bool,
) -> Array[Term] {
  let merged : Array[Term] = []
  for t in raw {
    let mut replaced = false
    let mut i = 0
    while i < merged.length() {
      if merged[i].pkg == t.pkg {
        merged[i] = term_intersect(merged[i], t)
        replaced = true
        break
      }
      i = i + 1
    }
    if !replaced {
      merged.push(t)
    }
  }
  merged.sort_by(fn(a, b) { String::lexical_compare(a.pkg, b.pkg) })
  if drop_root_positive && merged.length() > 1 {
    let kept : Array[Term] = []
    for t in merged {
      let droppable = t.pkg == root_pkg &&
        t.positive &&
        t.range.contains(root_version)
      if !droppable {
        kept.push(t)
      }
    }
    kept
  } else {
    merged
  }
}

///|
/// Whether two normalized term lists are the same incompatibility
/// content (same terms, order-insensitive because both are sorted
/// by package name after normalization).
fn terms_equal(a : Array[Term], b : Array[Term]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut i = 0
  while i < a.length() {
    if !Term::equal(a[i], b[i]) {
      return false
    }
    i = i + 1
  }
  true
}
