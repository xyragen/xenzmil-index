# Xenzmil package index

`index.yml` is the deterministic metadata catalog consumed by `xenz sync`,
package search, and dependency resolution. It uses YAML because package
maintainers already use YAML and can inspect or edit this index with common
tools.

```yaml
schema: 2
packages:
  - category: "sys-apps"
    name: "example"
    version: "1.0.0"
    description: "Example package"
    upstream_commit: "0123456789abcdef0123456789abcdef01234567"
    build_dependencies: ["sys-devel/meson", "sys-devel/ninja"]
    runtime_dependencies: ["sys-libs/glibc"]
```

Every value in a package entry is a string. Entries are sorted by category and
name. The indexer derives category from the first package directory and reads
the package name, version, description, and pinned upstream commit from its
locked `pkg_config.yml`. Optional `dependencies.yml` files beside package
recipes declare `build_dependencies` and `runtime_dependencies` as
`category/name` identifiers. Dependency lists are sorted during generation.
Invalid manifests, directory/name mismatches, orphan dependency files, and
duplicate package identifiers stop the update without replacing the previous
index. Dependency identifiers may refer to packages supplied by another
repository, so the indexer does not require every dependency to be present in
the local package checkout.

## Generate the index

The indexer uses the documented `config.schema.loadFile` API from the
`packagepatch` checkout to validate package manifests. By default it looks for
the sibling checkout at `../pakpatch`; set `PACKAGEPATCH_ROOT` or pass the path
as the third argument to override it.

```sh
lua scripts/indexPackages.lua /path/to/xenz-pkg-repo
lua scripts/indexPackages.lua /path/to/xenz-pkg-repo index.yml /path/to/pakpatch
```

The output defaults to this repository's `index.yml`. It is written to a
temporary sibling and atomically renamed into place after all package
manifests validate. The source package layout must be `category/name/` with a
`pkg_config.yml` directly inside each package directory.

Run the Lua and LuaJIT tests with:

```sh
make test
```
