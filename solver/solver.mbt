///|
/// The PubGrub solver core, following the algorithm description in
/// Dart pub's solver documentation
/// (https://github.com/dart-lang/pub/blob/master/doc/solver.md):
/// unit propagation over incompatibilities, conflict resolution by
/// generalized resolution with backjumping, and decision making
/// that prefers the package with the fewest candidate versions
/// (choosing its highest candidate).
///
/// Deliberate simplifications relative to full PubGrub (see also
/// docs/design.md):
/// - dependency incompatibilities are per package version
///   ({pkg = v, not dep in R}) instead of collapsing adjacent
///   versions with identical dependencies into one range term;
/// - unit propagation rescans all incompatibilities instead of
///   indexing them by the most recently changed package;
/// - decision levels count every decision, including the root
///   package's (the root decision is level 1, derivations before
///   any decision are level 0).

///|
/// The synthetic package that roots every solve: it has a single
/// version whose only dependency is the user's actual root
/// requirement. The `$` makes collisions with real package names
/// impossible in practice.
pub let root_package_name : String = "$root"

///|
/// One entry of the partial solution: either a decision (a guessed
/// package version) or a derivation (a term forced by an
/// incompatibility). `cause` is the id of the incompatibility that
/// derived the assignment, or -1 for decisions. `level` is the
/// decision level: the number of decisions at or before this
/// assignment, root decision included.
priv struct Assignment {
  term : Term
  cause : Int32
  level : Int32
  decision : Bool
}

///|
/// Mutable solver state for one `solve` run.
priv struct Solver {
  registry : @registry.Registry
  root_pkg : String
  root_version : @version.Version
  incompats : Array[Incompatibility]
  mut trail : Array[Assignment]
  mut level : Int32
  dep_added : Array[String]
}

///|
/// What went wrong when solving fails: the derivation graph rooted
/// at `root` (an index into `incompatibilities`). Derived
/// incompatibilities point at their two parents by id, so the
/// whole proof that no solution exists can be walked from here.
/// This is the input the `report` package renders into text.
pub struct SolveError {
  root : Int32
  incompatibilities : Array[Incompatibility]
  root_package : String
}

///|
/// The accumulated intersection of all assignment terms about
/// `pkg` among the first `limit` assignments of `trail`, plus
/// `extra` when present: a single term whose denoted set is the
/// intersection of the denoted sets of those assignments. This is
/// the partial solution's complete state for one package (the
/// same representation pubgrub-rs uses). `None` when there are no
/// assignments about the package at all.
///
/// The `extra` slot exists for conflict resolution's "previous
/// satisfier" search, which evaluates the partial solution up to
/// some earlier assignment plus the satisfier itself.
fn pkg_term(
  trail : Array[Assignment],
  limit : Int32,
  extra : Assignment?,
  pkg : String,
) -> Term? {
  let mut acc : Term? = None
  let mut i = 0
  while i < limit {
    let a = trail[i]
    if a.term.pkg == pkg {
      acc = match acc {
        Some(prev) => Some(term_intersect(prev, a.term))
        None => Some(a.term)
      }
    }
    i = i + 1
  }
  match extra {
    Some(a) =>
      if a.term.pkg == pkg {
        acc = match acc {
          Some(prev) => Some(term_intersect(prev, a.term))
          None => Some(a.term)
        }
      }
    None => ()
  }
  acc
}

///|
/// How a set of assignments relates to a term, per the identities
/// in the PubGrub documentation: the assignments satisfy the term
/// iff their intersection is a subset of the term's denoted set,
/// and contradict it iff that intersection is disjoint with it.
/// The intersection is represented as a single accumulated term
/// per package (see `pkg_term`), exactly as in pubgrub-rs; a
/// package with no assignments is inconclusive for every term.
priv enum Rel {
  Satisfied
  Contradicted
  Inconclusive
}

///|
fn term_relation(
  trail : Array[Assignment],
  limit : Int32,
  extra : Assignment?,
  t : Term,
) -> Rel {
  match pkg_term(trail, limit, extra, t.pkg) {
    None => Inconclusive
    Some(acc) =>
      if term_subset(acc, t) {
        Satisfied
      } else if term_disjoint(acc, t) {
        Contradicted
      } else {
        Inconclusive
      }
  }
}

///|
/// How a set of assignments relates to an incompatibility:
/// satisfied when every term is satisfied (a conflict), almost
/// satisfied when exactly one term is inconclusive and the rest
/// are satisfied (unit propagation can derive that term's
/// negation), and "other" in every remaining case.
priv enum IncRel {
  IncSatisfied
  IncAlmost(Term)
  IncOther
}

///|
fn incompat_relation(
  trail : Array[Assignment],
  limit : Int32,
  extra : Assignment?,
  inc : Incompatibility,
) -> IncRel {
  let mut unsatisfied : Term? = None
  let mut inconclusive_count = 0
  for t in inc.terms {
    match term_relation(trail, limit, extra, t) {
      Contradicted => return IncOther
      Inconclusive => {
        inconclusive_count = inconclusive_count + 1
        unsatisfied = Some(t)
      }
      Satisfied => ()
    }
  }
  if inconclusive_count == 0 {
    IncSatisfied
  } else if inconclusive_count == 1 {
    IncAlmost(unsatisfied.unwrap())
  } else {
    IncOther
  }
}

///|
/// The accumulated intersection term for a package under the full
/// current trail.
fn accumulated_term(s : Solver, pkg : String) -> Term? {
  pkg_term(s.trail, s.trail.length(), None, pkg)
}

///|
/// Register an incompatibility: normalize its terms, return the id
/// of an existing identical incompatibility when there is one
/// (learned incompatibilities are only useful once), otherwise
/// append it with the next id.
fn add_incompat(
  s : Solver,
  raw_terms : Array[Term],
  cause : IncompatCause,
) -> Int32 {
  let drop_root = match cause {
    Derived(_, _) => true
    _ => false
  }
  let terms = normalize_terms(raw_terms, s.root_pkg, s.root_version, drop_root)
  let mut i = 0
  while i < s.incompats.length() {
    if terms_equal(s.incompats[i].terms, terms) {
      return i
    }
    i = i + 1
  }
  let id = s.incompats.length()
  s.incompats.push({ id, terms, cause, })
  id
}

///|
/// Remove every assignment with a decision level above `level`
/// and reset the solver's current level accordingly. Trail levels
/// are non-decreasing, so this is a prefix truncation.
fn backtrack(s : Solver, level : Int32) -> Unit {
  let kept : Array[Assignment] = []
  for a in s.trail {
    if a.level <= level {
      kept.push(a)
    }
  }
  s.trail = kept
  s.level = match kept.length() {
    0 => 0
    n => kept[n - 1].level
  }
}

///|
/// The outcome of one unit propagation pass.
priv enum PropResult {
  Quiescent
  Conflict(Int32)
}

///|
/// Unit propagation: repeatedly scan the incompatibilities; when
/// one is almost satisfied, derive the negation of its unsatisfied
/// term (recording the incompatibility as the derivation's cause)
/// and rescan. Returns the id of a satisfied incompatibility (a
/// conflict) or `Quiescent` when no more derivations exist.
fn propagate(s : Solver) -> PropResult {
  let mut outcome : PropResult? = None
  while outcome is None {
    let mut derived = false
    let mut i = 0
    while i < s.incompats.length() {
      let inc = s.incompats[i]
      match incompat_relation(s.trail, s.trail.length(), None, inc) {
        IncSatisfied => {
          outcome = Some(Conflict(inc.id))
          break
        }
        IncAlmost(t) => {
          s.trail.push({
            term: t.negate(),
            cause: inc.id,
            level: s.level,
            decision: false,
          })
          derived = true
          break
        }
        IncOther => ()
      }
      i = i + 1
    }
    if outcome is None && !derived {
      outcome = Some(Quiescent)
    }
  }
  outcome.unwrap()
}

///|
/// The earliest assignment index at which `inc` becomes satisfied
/// by the partial solution prefix ending at that assignment.
/// Callers guarantee `inc` is satisfied by the full trail, so the
/// result is never -1 for them.
fn satisfier_index(s : Solver, inc : Incompatibility) -> Int32 {
  let mut k = 0
  while k < s.trail.length() {
    match incompat_relation(s.trail, k + 1, None, inc) {
      IncSatisfied => return k
      _ => ()
    }
    k = k + 1
  }
  -1
}

///|
/// The earliest assignment index before `sat_idx` at which `inc`
/// is satisfied by the prefix ending there *plus* the satisfier
/// assignment itself; -1 when there is none.
fn previous_satisfier_index(
  s : Solver,
  inc : Incompatibility,
  sat_idx : Int32,
) -> Int32 {
  let satisfier = s.trail[sat_idx]
  let mut k = 0
  while k < sat_idx {
    match incompat_relation(s.trail, k + 1, Some(satisfier), inc) {
      IncSatisfied => return k
      _ => ()
    }
    k = k + 1
  }
  -1
}

///|
/// Build the prior cause of a conflict: the generalized resolution
/// of the current incompatibility `inc` with the cause `cause_inc`
/// of the derivation `satisfier_term` that satisfied it. The two
/// incompatibilities' terms are unioned, the terms about the
/// satisfier's package are removed, and — unless the satisfier on
/// its own satisfies `inc`'s term about that package — the merged
/// term (the union of the two package terms) is added back.
fn build_prior_cause(
  inc : Incompatibility,
  cause_inc : Incompatibility,
  pkg : String,
  satisfier_term : Term,
) -> Array[Term] {
  let raw : Array[Term] = []
  for t in inc.terms {
    if t.pkg != pkg {
      raw.push(t)
    }
  }
  for t in cause_inc.terms {
    if t.pkg != pkg {
      raw.push(t)
    }
  }
  let term = find_term(inc.terms, pkg).unwrap()
  let cause_term = find_term(cause_inc.terms, pkg).unwrap()
  // The satisfier satisfies `term` on its own iff it is a subset
  // of `term` in the term algebra; in that case plain resolution
  // ({q, r} without a merged term) applies.
  if !term_subset(satisfier_term, term) {
    raw.push(term_union(term, cause_term))
  }
  raw
}

///|
/// Conflict resolution, per the PubGrub documentation: starting
/// from a satisfied incompatibility, repeatedly replace it by its
/// prior cause until the satisfying assignment is a decision or
/// sits at a different decision level than the previous satisfier.
/// Then backtrack to the previous satisfier's level and return the
/// learned incompatibility's id; it is guaranteed to be almost
/// satisfied by the backtracked partial solution. Fails with the
/// root incompatibility's id when the conflict proves that no
/// solution exists (the incompatibility is empty, or a single
/// positive term about the root package).
fn conflict_resolution(s : Solver, conflict_id : Int32) -> Result[Int32, Int32] {
  let mut current_id = conflict_id
  let mut rounds = 0
  let mut result : Result[Int32, Int32]? = None
  while result is None {
    rounds = rounds + 1
    if rounds > 100000 {
      abort("moonsolve: conflict resolution did not converge")
    }
    let inc = s.incompats[current_id]
    if inc.terms.is_empty() {
      result = Some(Err(current_id))
    } else if inc.terms.length() == 1 &&
      inc.terms[0].positive &&
      inc.terms[0].pkg == s.root_pkg {
      result = Some(Err(current_id))
    } else {
      let sat_idx = satisfier_index(s, inc)
      if sat_idx < 0 {
        abort("moonsolve: conflicting incompatibility has no satisfier")
      }
      let satisfier = s.trail[sat_idx]
      let prev_idx = previous_satisfier_index(s, inc, sat_idx)
      let prev_level = if prev_idx >= 0 { s.trail[prev_idx].level } else { 0 }
      if satisfier.decision || prev_level != satisfier.level {
        backtrack(s, prev_level)
        result = Some(Ok(current_id))
      } else {
        // The satisfier is a derivation at the same level as the
        // previous satisfier: resolve with its cause and continue
        // with the prior cause.
        let cause_inc = s.incompats[satisfier.cause]
        let raw = build_prior_cause(
          inc,
          cause_inc,
          satisfier.term.pkg,
          satisfier.term,
        )
        let new_id = add_incompat(s, raw, Derived(current_id, satisfier.cause))
        if new_id == current_id {
          abort("moonsolve: conflict resolution made no progress")
        }
        current_id = new_id
      }
    }
  }
  result.unwrap()
}

///|
/// The outcome of one decision-making step.
priv enum DecisionResult {
  Solved
  Progressed
}

///|
/// Packages whose accumulated intersection term is positive (they
/// are required to be selected, with the accumulated term's range
/// as their current constraint) but that have no decision yet,
/// sorted by name for determinism. This mirrors pubgrub-rs, where
/// only a positive accumulated term makes a package a candidate
/// for decision making.
fn undecided_packages(s : Solver) -> Array[String] {
  let names : Array[String] = []
  for a in s.trail {
    let pkg = a.term.pkg
    if names.contains(pkg) {
      continue
    }
    names.push(pkg)
  }
  let candidates : Array[String] = []
  for pkg in names {
    let mut decided = false
    for b in s.trail {
      if b.decision && b.term.pkg == pkg {
        decided = true
        break
      }
    }
    if decided {
      continue
    }
    match accumulated_term(s, pkg) {
      Some(acc) => if acc.positive { candidates.push(pkg) }
      None => ()
    }
  }
  candidates.sort_by(fn(a, b) { String::lexical_compare(a, b) })
  candidates
}

///|
/// Decision making: pick the undecided package with the fewest
/// candidate versions (ties broken by name) and decide its highest
/// candidate. The chosen version's dependencies are first turned
/// into incompatibilities. When the package has no candidate at
/// all, a NoVersions incompatibility holding its accumulated term
/// is registered instead, which unit propagation will immediately
/// turn into a conflict for conflict resolution to learn from.
fn make_decision(s : Solver) -> DecisionResult {
  let pkgs = undecided_packages(s)
  if pkgs.is_empty() {
    return Solved
  }
  let mut best_pkg = pkgs[0]
  let mut best_term = accumulated_term(s, best_pkg).unwrap()
  let mut best_cands : Array[@version.Version] = []
  let mut first = true
  for name in pkgs {
    let acc = accumulated_term(s, name).unwrap()
    let cands : Array[@version.Version] = []
    for pv in s.registry.versions_of(name) {
      if acc.range.contains(pv.version) {
        cands.push(pv.version)
      }
    }
    if first || cands.length() < best_cands.length() {
      best_pkg = name
      best_term = acc
      best_cands = cands
      first = false
    }
  }
  if best_cands.is_empty() {
    // No version of this package matches its accumulated term:
    // register that term itself as a NoVersions incompatibility.
    // Unit propagation will find it satisfied and hand it to
    // conflict resolution.
    ignore(add_incompat(s, [best_term], NoVersions))
    return Progressed
  }
  // versions_of is ascending, so the last candidate is the highest.
  let chosen = best_cands[best_cands.length() - 1]
  let key = best_pkg + "@" + chosen.to_string()
  if !s.dep_added.contains(key) {
    s.dep_added.push(key)
    for (dep, dep_range) in s.registry.dependencies_of(best_pkg, chosen) {
      ignore(
        add_incompat(
          s,
          [
            Term::new(best_pkg, @range.Range::exact(chosen), true),
            Term::new(dep, dep_range, false),
          ],
          Dependency(best_pkg, chosen),
        ),
      )
    }
  }
  s.level = s.level + 1
  s.trail.push({
    term: Term::new(best_pkg, @range.Range::exact(chosen), true),
    cause: -1,
    level: s.level,
    decision: true,
  })
  Progressed
}

///|
/// Solve for a selection of versions: every package reachable from
/// `root_name` (constrained to `root_range`) gets exactly one
/// version such that every selected version's dependencies are
/// satisfied by the selection. On success returns the selection
/// (root package included, the synthetic root excluded); on
/// failure, the derivation graph proving unsatisfiability.
pub fn solve(
  registry : @registry.Registry,
  root_name : String,
  root_range : @range.Range,
) -> Result[Map[String, @version.Version], SolveError] {
  // Work on a copy of the caller's registry extended with the
  // synthetic root package, so `solve` never mutates its input.
  let reg = @registry.Registry::new()
  for name in registry.package_names() {
    for pv in registry.versions_of(name) {
      reg.add(pv)
    }
  }
  let root_version = @version.Version::new(1, 0, 0, [], "")
  reg.add(
    @registry.PackageVersion::new(root_package_name, root_version, [
      (root_name, root_range),
    ]),
  )
  let s : Solver = {
    registry: reg,
    root_pkg: root_package_name,
    root_version,
    incompats: [],
    trail: [],
    level: 0,
    dep_added: [],
  }
  // The root package must be selected: {not root = 1.0.0}.
  ignore(
    add_incompat(
      s,
      [Term::new(root_package_name, @range.Range::exact(root_version), false)],
      Root,
    ),
  )
  let mut result : Result[Map[String, @version.Version], SolveError]? = None
  let mut steps = 0
  while result is None {
    steps = steps + 1
    if steps > 100000 {
      abort("moonsolve: solver iteration limit exceeded")
    }
    match propagate(s) {
      Conflict(conflict_id) =>
        match conflict_resolution(s, conflict_id) {
          Err(root_id) =>
            result = Some(
              Err({
                root: root_id,
                incompatibilities: s.incompats,
                root_package: root_package_name,
              }),
            )
          Ok(learned_id) => {
            // The learned incompatibility is almost satisfied by
            // the backtracked partial solution: derive the
            // negation of its unsatisfied term and keep going.
            let learned = s.incompats[learned_id]
            match incompat_relation(s.trail, s.trail.length(), None, learned) {
              IncAlmost(t) =>
                s.trail.push({
                  term: t.negate(),
                  cause: learned_id,
                  level: s.level,
                  decision: false,
                })
              _ =>
                abort(
                  "moonsolve: learned incompatibility is not almost satisfied after backtrack",
                )
            }
          }
        }
      Quiescent =>
        match make_decision(s) {
          Solved => {
            let solution : Map[String, @version.Version] = Map([])
            for a in s.trail {
              if a.decision && a.term.pkg != root_package_name {
                solution[a.term.pkg] = a.term.range.singleton().unwrap()
              }
            }
            result = Some(Ok(solution))
          }
          Progressed => ()
        }
    }
  }
  result.unwrap()
}
