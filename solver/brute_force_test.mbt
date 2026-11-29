///|
/// Differential property tests: the PubGrub solver is checked
/// against an independent brute-force enumerator on hundreds of
/// small random registries generated with a fixed-seed LCG (so
/// failures reproduce exactly). The brute-force solver shares no
/// code with the PubGrub implementation: it enumerates version
/// assignments by plain backtracking search over the requirement
/// closure.
///
/// Assertions, per random case:
/// - solver says SAT  => brute force finds a solution, and the
///   solver's own solution passes a full constraint validation;
/// - solver says UNSAT => brute force finds no solution.

///|
/// A tiny linear congruential generator (Knuth's MMIX constants)
/// so random test cases are reproducible without any library.
priv struct Rng {
  mut state : Int64
}

///|
fn Rng::new(seed : Int64) -> Rng {
  { state: if seed == 0L { 1L } else { seed }, }
}

///|
fn Rng::next_u31(self : Rng) -> Int64 {
  self.state = self.state * 6364136223846793005L + 1442695040888963407L
  (self.state >> 33) & 2147483647L
}

///|
fn Rng::below(self : Rng, n : Int32) -> Int32 {
  (self.next_u31() % n.to_int64()).to_int()
}

///|
fn Rng::pick(self : Rng, xs : Array[String]) -> String {
  xs[self.below(xs.length())]
}

///|
/// The version pool random registries draw from.
fn version_pool() -> Array[String] {
  ["0.1.0", "0.2.0", "1.0.0", "1.1.0", "1.2.0", "2.0.0", "2.1.0", "3.0.0"]
}

///|
/// A random range expression (as a constraint string) over pool
/// versions: caret, tilde, comparators, an exact version, a
/// two-sided interval, or "anything".
fn random_range_text(rng : Rng) -> String {
  let pool = version_pool()
  let w = rng.pick(pool)
  match rng.below(7) {
    0 => "^" + w
    1 => "~" + w
    2 => ">=" + w
    3 => "<=" + w
    4 => w
    5 => {
      // An interval [w, w2) with w2 a later pool version; fall
      // back to a caret range when w is the last pool entry.
      let mut idx = 0
      while pool[idx] != w {
        idx = idx + 1
      }
      if idx + 1 < pool.length() {
        ">=" + w + ", <" + pool[idx + 1]
      } else {
        "^" + w
      }
    }
    _ => ">=0.0.0"
  }
}

///|
/// Generate one small random registry: 2-4 packages, 1-3 versions
/// each, each version carrying 0-2 dependencies on other packages
/// with random ranges. Returns the registry plus a random root
/// requirement (the first package, a random range).
fn random_registry(rng : Rng) -> (@registry.Registry, String, @range.Range) {
  let all_names = ["a", "b", "c", "d"]
  let npkgs = 2 + rng.below(3)
  let pool = version_pool()
  let reg = @registry.Registry::new()
  let mut p = 0
  while p < npkgs {
    let name = all_names[p]
    // Pick 1-3 distinct pool versions: shuffle indices by
    // repeated sampling without replacement.
    let nvers = 1 + rng.below(3)
    let chosen : Array[String] = []
    while chosen.length() < nvers {
      let cand = rng.pick(pool)
      if !chosen.contains(cand) {
        chosen.push(cand)
      }
    }
    for ver in chosen {
      let deps : Array[(String, @range.Range)] = []
      let ndeps = rng.below(3)
      let mut d = 0
      while d < ndeps {
        // Dependency target: any package except this one.
        let target = all_names[rng.below(npkgs)]
        if target != name {
          let mut already = false
          for (existing, _) in deps {
            if existing == target {
              already = true
            }
          }
          if !already {
            deps.push((target, r(random_range_text(rng))))
          }
        }
        d = d + 1
      }
      reg.add(@registry.PackageVersion::new(name, v(ver), deps))
    }
    p = p + 1
  }
  (reg, all_names[0], r(random_range_text(rng)))
}

///|
/// Render a registry as text, for failure diagnostics.
fn dump_registry(reg : @registry.Registry) -> String {
  let mut out = "registry:\n"
  for name in reg.package_names() {
    for pv in reg.versions_of(name) {
      out = out + "  \{name} \{pv.version.to_string()} deps:"
      for (dep, dr) in pv.dependencies {
        out = out + " [\{dep} \{dr.to_string()}]"
      }
      out = out + "\n"
    }
  }
  out
}

///|
/// Accumulate every range currently required for each package:
/// the root requirement plus the dependencies of every assigned
/// package version.
fn required_ranges(
  reg : @registry.Registry,
  assignment : Map[String, @version.Version],
  root_name : String,
  root_range : @range.Range,
) -> Map[String, Array[@range.Range]] {
  let reqs : Map[String, Array[@range.Range]] = Map([])
  fn push_req(name : String, range : @range.Range) -> Unit {
    match reqs.get(name) {
      Some(xs) => xs.push(range)
      None => reqs[name] = [range]
    }
  }
  push_req(root_name, root_range)
  for (name, ver) in assignment {
    for (dep, dr) in reg.dependencies_of(name, ver) {
      push_req(dep, dr)
    }
  }
  reqs
}

///|
/// The brute-force oracle: plain backtracking search. Picks the
/// alphabetically first required-but-unassigned package, tries
/// each of its versions that satisfies every currently required
/// range, and recurses. Returns a complete assignment (exactly
/// the requirement closure) or `None`.
fn bf_search(
  reg : @registry.Registry,
  root_name : String,
  root_range : @range.Range,
  assignment : Map[String, @version.Version],
) -> Map[String, @version.Version]? {
  let reqs = required_ranges(reg, assignment, root_name, root_range)
  // Every assigned version must satisfy every range required for
  // it (a later assignment may have added a conflicting range).
  for (name, ver) in assignment {
    match reqs.get(name) {
      Some(rs) =>
        for range in rs {
          if !range.contains(ver) {
            return None
          }
        }
      None => ()
    }
  }
  let names = reg.package_names()
  // Required packages in deterministic order: the requirement
  // map's keys, sorted.
  let req_names : Array[String] = []
  for (name, _) in reqs {
    req_names.push(name)
  }
  req_names.sort_by(fn(a, b) { String::lexical_compare(a, b) })
  ignore(names)
  let mut pending : String? = None
  for name in req_names {
    match assignment.get(name) {
      None => {
        pending = Some(name)
        break
      }
      Some(_) => ()
    }
  }
  match pending {
    None => Some(assignment)
    Some(pkg) => {
      let rs = reqs.get(pkg).unwrap()
      for pv in reg.versions_of(pkg) {
        let mut ok = true
        for range in rs {
          if !range.contains(pv.version) {
            ok = false
          }
        }
        if ok {
          assignment[pkg] = pv.version
          let res = bf_search(reg, root_name, root_range, assignment)
          match res {
            Some(sol) => return Some(sol)
            None => ()
          }
          ignore(assignment.remove(pkg))
        }
      }
      None
    }
  }
}

///|
fn brute_force(
  reg : @registry.Registry,
  root_name : String,
  root_range : @range.Range,
) -> Map[String, @version.Version]? {
  bf_search(reg, root_name, root_range, Map([]))
}

///|
/// Validate a solver-produced solution against the registry from
/// first principles. Returns `None` when valid, or a description
/// of the first problem found.
fn validate_solution(
  reg : @registry.Registry,
  root_name : String,
  root_range : @range.Range,
  sol : Map[String, @version.Version],
) -> String? {
  match sol.get(root_name) {
    Some(ver) =>
      if !root_range.contains(ver) {
        return Some("root \{root_name} \{ver.to_string()} is out of range")
      }
    None => return Some("root \{root_name} is missing from the solution")
  }
  for (name, ver) in sol {
    let mut exists = false
    for pv in reg.versions_of(name) {
      if @version.Version::equal(pv.version, ver) {
        exists = true
      }
    }
    if !exists {
      return Some("\{name} \{ver.to_string()} does not exist in the registry")
    }
    for (dep, dr) in reg.dependencies_of(name, ver) {
      match sol.get(dep) {
        Some(dv) =>
          if !dr.contains(dv) {
            return Some(
              "\{name} \{ver.to_string()} needs \{dep} in \{dr.to_string()}, got \{dv.to_string()}",
            )
          }
        None =>
          return Some(
            "\{name} \{ver.to_string()} needs \{dep}, which is missing",
          )
      }
    }
  }
  // Minimality: every member besides the root must be required by
  // the root requirement or by another member's dependencies.
  for (name, _) in sol {
    if name == root_name {
      continue
    }
    let mut needed = false
    for (other, over) in sol {
      for (dep, _) in reg.dependencies_of(other, over) {
        if dep == name {
          needed = true
        }
      }
    }
    if !needed {
      return Some("\{name} is in the solution but nothing requires it")
    }
  }
  None
}

///|
test "property: solver agrees with brute force on random registries" {
  let cases = 300
  let mut sat = 0
  let mut unsat = 0
  let mut i = 0
  while i < cases {
    let rng = Rng::new((i + 1).to_int64() * 1000003L + 17L)
    let (reg, root_name, root_range) = random_registry(rng)
    let expected = brute_force(reg, root_name, root_range)
    let context = "case \{i} (root \{root_name} in \{root_range.to_string()}):\n" +
      dump_registry(reg)
    match (@solver.solve(reg, root_name, root_range), expected) {
      (Ok(sol), Some(_)) => {
        sat = sat + 1
        match validate_solution(reg, root_name, root_range, sol) {
          Some(msg) => abort("invalid solution in \{context}problem: \{msg}")
          None => ()
        }
      }
      (Err(_), None) => unsat = unsat + 1
      (Ok(_), None) =>
        abort("solver says SAT but brute force says UNSAT in \{context}")
      (Err(_), Some(_)) =>
        abort(
          "solver says UNSAT but brute force found a solution in \{context}",
        )
    }
    i = i + 1
  }
  // The generator must actually exercise both outcomes.
  assert_true(sat >= 20)
  assert_true(unsat >= 20)
}
