///|
/// One concrete version of a package, together with the dependency
/// constraints it imposes when selected: a list of
/// (package name, acceptable version range) pairs.
pub struct PackageVersion {
  name : String
  version : @version.Version
  dependencies : Array[(String, @range.Range)]
}

///|
/// Construct a package version directly from its parts.
pub fn PackageVersion::new(
  name : String,
  version : @version.Version,
  dependencies : Array[(String, @range.Range)],
) -> PackageVersion {
  { name, version, dependencies, }
}

///|
/// An in-memory package registry: package name -> the versions
/// known for that package.
///
/// Versions of a package are kept sorted ascending by SemVer
/// precedence, regardless of insertion order. This package is the
/// data-source seam of moonsolve: v1 ships this in-memory
/// implementation for tests and embedding; a mooncakes-index-backed
/// source is planned for v2 (see docs/design.md).
pub struct Registry {
  priv packages : Map[String, Array[PackageVersion]]
}

///|
/// An empty registry.
pub fn Registry::new() -> Registry {
  { packages: Map([]), }
}

///|
/// Add one package version to the registry, keeping the package's
/// version list sorted ascending. Adding the same name+version
/// again replaces its dependency list.
pub fn Registry::add(self : Registry, pv : PackageVersion) -> Unit {
  let existing = match self.packages.get(pv.name) {
    Some(xs) => xs
    None => []
  }
  let out : Array[PackageVersion] = []
  let mut inserted = false
  for x in existing {
    if @version.Version::equal(x.version, pv.version) {
      continue // replaced by the new entry below
    }
    if !inserted && @version.Version::compare(pv.version, x.version) < 0 {
      out.push(pv)
      inserted = true
    }
    out.push(x)
  }
  if !inserted {
    out.push(pv)
  }
  self.packages[pv.name] = out
}

///|
/// All known versions of `name`, ascending by SemVer precedence.
/// Empty when the package is unknown.
pub fn Registry::versions_of(
  self : Registry,
  name : String,
) -> Array[PackageVersion] {
  match self.packages.get(name) {
    Some(xs) => xs
    None => []
  }
}

///|
/// The dependencies declared by one concrete package version.
/// Empty when that name+version is unknown (or has no dependencies);
/// use `versions_of` to tell the two cases apart.
pub fn Registry::dependencies_of(
  self : Registry,
  name : String,
  version : @version.Version,
) -> Array[(String, @range.Range)] {
  for pv in self.versions_of(name) {
    if @version.Version::equal(pv.version, version) {
      return pv.dependencies
    }
  }
  []
}

///|
/// The names of all packages in the registry, sorted.
pub fn Registry::package_names(self : Registry) -> Array[String] {
  let names : Array[String] = []
  for name, _ in self.packages {
    names.push(name)
  }
  names.sort_by(fn(a, b) { String::lexical_compare(a, b) })
  names
}
