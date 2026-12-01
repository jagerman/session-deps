# Session Project CMake static dependency build tools

This package contains various common cmake code for loading dependencies, optionally from the system
or with fallback (or in some cases, only) static builds.

The scripts contained in this repository used to be scattered and duplicated around several separate
Session projects; this repo exists to consolidate the efforts of maintaining the various
dependencies of the many Session subprojects.

## Usage example:

    include(session-deps/Deps.cmake)

    # Search for a dependency, setting up a static build if not found or system deps are disabled.
    # This call requires that the package be one of the packages with static builds supported by
    # this repository.
    session_dep(libngtcp2 1.5.0)
    target_link_libraries(mylib PRIVATE sessiondep::libngtcp2)

    # Look for a system dependency and, if not found, add the given subdirectory for submodule
    # cmake projects *outside* this repository.  The first two arguments are as above; the third is
    # the subdirectory to add if the system lib is not found; and the fourth (and beyond, if given)
    # is the name of the target that session::${pkg} should point at if the subdirectory approach is
    # taken.
    sessiondep_or_submodule(CLI11 2.2.0 path/to/cli11 CLI11::CLI11)

The first example above will attempt to find ngtcp2 via system library (at least version 1.5.0), and
if not found will fall back to a static build.  The second example loads attempts to load CLI11 via
system library, and if found makes `CLI11::CLI11` an alias for it; if not found then it runs
`add_subdirectory(path/to/cli11)` and expects the submodule itself to provide the CLI11::CLI11
target.

## CMake options

### `BUILD_STATIC_DEPS=ON`

This is the "all static" master switch: if set to true (e.g. via `-DBUILD_STATIC_DEPS=ON` or
`set(BUILD_STATIC_DEPS ON CACHE BOOL "")`) then all `session_dep(...)` calls build static
dependencies and ignore anything on the system, and all `sessiondep_or_submodule(...)` calls
similarly force the submodule to be used (as if `DEPS_FORCE_SUBMODULE=ON` was set).

### `BUILD_STATIC_${pkg}=ON`

This variable is a per-package override that forces the named package in question to ignore system
libraries and use a static build.  Note that system library dependencies of ${pkg} may still be
used.  This option has no effect when the global `SESSIONDEPS_STATIC` option is turned on.

### `SESSIONDEPS_LTO=ON/OFF`

Enabled or disable LTO for static dependency builds, where supported.

### `SESSIONDEPS_ALLOW_NO_NASM=OFF/ON`

Building libjpeg-turbo or dav1d for an x86 target needs `nasm` for their hand-written assembly, and
configuring fails without it.  Turning this on builds them without it instead, with a warning: they
work, but JPEG and AVIF decoding is several times slower, so never use it for a build that ships.
Other architectures never need nasm, and nor does a project that builds neither library.

### `LIBHEIF_WITH_LIBDE265=OFF/ON`

Off by default, so a static libheif decodes AVIF (AV1) but not HEIC (HEVC).  HEVC is covered by
actively licensed patents, so this is only for people building for their own use: **never enable it
for a build that is distributed.**  It has no effect on a system libheif, whose codec support is
whatever the system package provides.

### `DEPS_FORCE_SUBMODULE=ON`

This flag forces all `sessiondep_or_submodule` calls to take the submodule route, bypassing the
detection of system libraries.  Note that this behaviour is also enabled by `BUILD_STATIC_DEPS=ON`.

### `DEPS_FORCE_${pkg}_SUBMODULE=ON`

This flag overrides `sessiondep_or_submodule` for just a single package to force that package to
ignore system libs and use a submodule.

### `LOCAL_MIRROR`

This can be set to a mirror to check first for downloads, with fallback to the upstream download
URL, when download static sources.  For instance, CI jobs for Session projects typically set this to
https://builds.session.codes/deps/.  (Note that source files are hashed and verified, so use of a local mirror
does not allow modified source packages).

### `SUBMODULE_CHECK`

Can be set to `OFF` to turn submodule check failures performed by the check_submodule() into
non-fatal warnings instead of errors.

## Duplicate dependency handling

This code can safely be used by multiple callers with different requirements without worrying about
getting mixed versions.  For example, if project A requires xyz>=1.1 and also uses a submodule B
that uses this code and requires xyz>=1.2, then the system library will only be used if it can
satisfy both requirements.  If the system version found was 1.1.5 then this will build and link to
the static library for both dependencies.

## `session_dep(...)`

This function is used to look for a system dependency, and if not found, build the dependency as a
static library using one of the available static dep build scripts in this repository.  Typical
usage specifies the pkg-config library name and the minimum required version such as:

    session_dep(libngtcp2 1.5.0)

This will make available a sessiondep::libngtcp2 target that is either a system library >= 1.5.0, or
alternatively the local static build of libngtcp2.

Optional arguments that can be added after the version are as follows:

    WITH pkgspec [pkgspec2 ...]

If the dependency is a library that produces requires multiple separate library targets then WITH
allows you to ensure that all of them are available, and falls back to a static build if any are
missing.  For example:

    session_dep(libngtcp2 1.5.0 WITH libngtcp2_crypto_gnutls)

will create sessiondep::libngtcp2 and sessiondep::libngtcp2_crypto_gnutls targets, either both
loaded from the system, or both coming from a static dep build.

## `sessiondep_or_submodule(...)`

This is similar to `session_dep` in that it first attempts to load a system library, but if it fails
then instead of using a repo build scripts it instead adds a given submodule path (relative to where
the function is called) via `add_subdirectory(dir)`.  This is intended for builds where the
dependency builds easily via existing cmake build scripts (without needing the heavier external
project dep building infrastructure used by the static builds in this repository).

This function takes 4 arguments:

- pkgconfig library name
- minimum required version
- path to fallback submodule to add via `add_subdirectory` if the library was not found
- cmake alias target to create.  This target must be the same as one created by the subdirectory.

If the target to create *already* exists when this function is called then this function produces a
fatal error: loading the same target from different places requires care and if desiged, the caller
should pre-check whether the target already exists.

## `check_submodule(...)`

This function checks that a submodule (and nested submodules within it) is checked out up to date
with the current git commit, producing a fatal error if not (to ensure that submodules get updated).
The checks can be bypassed using `-DSUBMODULE_CHECK=OFF` on the command line (e.g. when doing dev
work that is updating submodules).

This takes the relative path to the submodule as the first argument, and optional remaining
arguments of relative paths *within* that submodule to also check nested submodules.  For example:

    check_submodule(oxen-encoding)
    check_submodule(oxen-logging fmt spdlog)

ensures that each of oxen-encoding, oxen-logging, oxen-logging/fmt, and oxen-logging/spdlog are up
to date.

## Checking for Apple weak imports

On Apple platforms a function that the SDK declares as newer than the deployment target is weakly
imported: the code links, and the function is null, crashing whatever calls it, on an older OS.
Nothing at compile or link time objects, and configure checks cannot see availability, so libraries
end up calling such functions unconditionally (`pipe2` in libevent crashed every iOS device older
than 27 at its first event loop).

`sessiondep_check_weak_imports()` creates a target that lists what the given archives weakly import,
with `nm`, and fails on anything not known to be guarded.  The archive worth checking is the one you
ship: a project that merges its dependencies into a single static library should check that, since
it also contains code that session-deps never built.

    sessiondep_check_weak_imports(check-weak-imports
        ARCHIVES ${CMAKE_CURRENT_BINARY_DIR}/libmything.a
        DEPENDS mything-bundle)
    add_dependencies(mything-test check-weak-imports)

- The first argument names the target to create.
- `ARCHIVES` takes static library targets, built or imported, or archive paths.  A target is
  depended on automatically; a path produced by something cmake only knows as a custom target (an
  archive-merging step, say) needs that target named in `DEPENDS`.
- `ALLOW` takes entries `archive:member:symbol`, each a regular expression that must match in full:
  the archive's file name without its extension, the object file inside it, and the Mach-O symbol
  name, leading underscore included.  An entry is for a symbol whose every call is behind
  `__builtin_available`, which weakly imports it all the same, and is scoped so that the same
  function called unguarded from elsewhere still fails.  In a merged archive the archive name is the
  same for everything, so scope by member there.  An entry that matches nothing is reported, since
  it is either stale or a typo.  Allowances that are facts about the SDK itself (the null check
  inside its own `FD_SET`) are built in and need not be repeated.

The target is not built by default: make it a dependency of whatever your build or CI already runs.
It only does anything on Apple, and is an empty target elsewhere, so that dependency needs no
platform check of its own.  It can only find something when the deployment target is older than
the SDK.

## Adding new builds

Static package builds go into deps/PKG.cmake, where PKG is the pkg-config name, and generally should
make use of deps/StaticBuild.cmake as much as possible for compiler flags and settings, by calling
the `sessiondep_build_external()` and `sessiondep_static_target()` functions.

The individual `deps/PKG.cmake` should never be included directly, but only through the
`session_dep()` function.  Various deps themselves make use of `session_dep()` for sub-dependencies
and require it to exist when they are invoked.

Important: remember to bump the `session_deps_version` in Deps.cmake when committing a new package
or fix: when session-deps is loaded from multiple projects in the same build, deps are loaded from
the instance with the highest version!

More advanced builds may need to do things differently than what the StaticBuild functions allow: if
so the build is expected to create a `sessiondep_ext_PKG` cmake target carrying the library
dependencies, include directories, and so on.  This target will be aliased to the sessiondep::PKG
target when doing a static build.  It is acceptable for that target to be an interface library (e.g.
to link to multiple sub-targets).

## Rejecting unsuitable system packages

Sometimes a system package is present and new enough and still cannot be used, for reasons its
version does not express: typically something about what it was built against.  A `check/PKG.cmake`
file, if one exists, is included immediately after `session_dep()` finds a system PKG and gets a
say.  Setting `sessiondep_reject_system` to a short reason rejects it, which falls back to the
static build exactly as not having found it would:

    # check/libfoo.cmake
    if(<some test that says the system libfoo won't do>)
        set(sessiondep_reject_system "was built without widget support")
    endif()

producing, at configure time:

    -- Found libfoo 1.2.3 but it was built without widget support; falling back to static build

Note that this is for packages that are genuinely unusable, not merely not preferred: rejecting one
means building it instead, so a check that is too eager costs everyone build time.  The reason
string is shown to whoever is building, so it should say what is wrong in a way that suggests what
to install instead.

`check/libcurl.cmake` is the worked example: a system libcurl that brings in an ngtcp2 crypto
backend other than the gnutls one cannot coexist with liboxenquic in the same process, because
ngtcp2's backends all export the same symbols, so whichever the loader reaches first is used by
both.  A libcurl built against a different TLS library but with no HTTP/3 at all is fine, which is
why that check tests for the ngtcp2 backend rather than for the TLS library.
