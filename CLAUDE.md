# session-deps

Builds the Session projects' C/C++ dependencies from source, statically, for Linux, Apple platforms
(macOS and, via `SDK_NAME`, iOS), Windows (mingw-w64 cross) and Android.  libsodium, zstd and simdutf
also build with MSVC, for libsession-util-nodejs; no CI here covers that.  Consumed as a submodule: a
project includes `Deps.cmake` and asks for what it needs with `session_dep()`, which finds a suitable
system package or falls back to building one here.

CI builds Android and iOS but cannot run what it builds for them, so code guarded by `ANDROID` or an
Apple SDK check that compiles and links can still be broken at runtime without anyone noticing.

`README.md` documents the user-facing side — the cmake options, `session_dep()`, how to add a
package, and `check/PKG.cmake` system-package rejection.  Read it first; this file is what it does
not say.

## Required for every recipe PR

**A branch that changes a recipe, a patch, or `StaticBuild.cmake` must bump `session_deps_version` in
`Deps.cmake` before it is merged: once per branch, not once per commit.**  When several projects in
one build tree carry this submodule, the highest version wins and the others are ignored, so a fix
in a copy with a stale version silently does nothing.

## Layout

| path | what |
| --- | --- |
| `Deps.cmake` | entry point; `session_dep()`, the system-vs-static decision, version handshake, and the functions consumers call |
| `check-weak-imports.cmake` | the `-P` script behind `sessiondep_check_weak_imports()`, with the SDK's own allowances |
| `deps/StaticBuild.cmake` | shared machinery: toolchain flags, the `sessiondep_*` functions |
| `deps/PKG.cmake` | one recipe per package, named for its pkg-config module |
| `deps/patches/` | patches applied to upstream sources |
| `deps/extra/` | other files a recipe uses: helper scripts, vendored files; outside the recipe glob |
| `check/PKG.cmake` | optional veto on an otherwise acceptable system package |
| `test/` | a project that builds every recipe and uses each one; what CI runs |
| `.woodpecker/build.star` | CI workflows |

## Recipes

A recipe is included only via `session_dep()`, never directly, and ends up providing
`sessiondep::PKG`.  Most of one looks like:

    set(LIBFOO_VERSION 1.2.3)
    set(LIBFOO_MIRROR https://example.com/download)
    set(LIBFOO_SOURCE libfoo-${LIBFOO_VERSION}.tar.xz)
    set(LIBFOO_HASH SHA512=...)

    session_dep(zlib 1.2)             # sub-dependencies, same mechanism

    sessiondep_build_external(libfoo
        PATCHES libfoo-something.patch
        CONFIGURE_COMMAND ...          # omit to get the standard ./configure
        DEPENDS sessiondep::zlib
    )
    sessiondep_static_simple(libfoo sessiondep::zlib)

Functions, all in `deps/StaticBuild.cmake` unless noted:

- `session_dep(PKG minver [WITH ...])` — *`Deps.cmake`*; the only way to pull in a dependency.
- `sessiondep_build_external(name ...)` — wraps `ExternalProject_Add` with the right compiler,
  flags, prefix and cross settings.  Takes `PATCHES`, `DEPENDS`, `CONFIGURE_COMMAND`,
  `BUILD_COMMAND`, `INSTALL_COMMAND`, `BUILD_BYPRODUCTS`, `PATCH_COMMAND`.
- `sessiondep_static_target(target ext libfoo.a [deps...])` — one imported archive.
- `sessiondep_static_simple(name [deps...])` — the common case: one archive named after the recipe.
- `sessiondep_bundle(name targets...)` — an interface target over several archives (see `icu-io`).
- `sessiondep_link_flags(out targets...)` — flattens cmake targets to a linker argument list, for
  handing to a foreign build system's `LIBS=`.
- `sessiondep_expand_urls(out file mirrors...)` — applies `LOCAL_MIRROR`.
- `sessiondep_nasm_missing(out name slower)` — for a recipe with x86 assembly: TRUE when the target
  is x86 and nasm is absent, which is fatal unless `SESSIONDEPS_ALLOW_NO_NASM` is on.  Checked from
  the recipe, not up front, so projects that never build such a recipe never need nasm.

Build settings come from promoted cache variables, not from computing your own: `sessiondeps_cc`,
`sessiondeps_cxx`, `sessiondeps_CFLAGS`, `sessiondeps_CXXFLAGS`, `sessiondeps_ldflags`,
`sessiondeps_make`, `sessiondeps_patch`, `sessiondeps_cross_host`, `sessiondeps_cross_rc`, and
`sessiondeps_cpu_family`, the target CPU in meson's vocabulary (`x86_64`, `x86`, `aarch64`, `arm`,
`s390x`; empty for anything else) for recipes whose upstream optimises only some architectures.
Anything set as `deps_foo` near the end of `StaticBuild.cmake` is promoted to `sessiondeps_foo`; add
to the `foreach` promotion list when introducing one.

`CONFIGURE_COMMAND` takes one of three forms: a literal command (the default is `./configure`),
`DEFAULT_CMAKE` followed by `-D` options, or `DEFAULT_MESON` followed by `-D` options.  The latter
two also supply the build and install commands, and build out-of-source.

A sub-cmake takes no `CFLAGS`, so `DEFAULT_CMAKE` forwards what it needs from them as
`CMAKE_C_FLAGS` and `CMAKE_CXX_FLAGS`: the C++ stdlib, and on Apple
`-Werror=unguarded-availability-new`.  A recipe that passes its own `-DCMAKE_CXX_FLAGS` replaces
that, and has to start from `sessiondeps_cmake_cxxflags` (libheif does).

`DEFAULT_MESON` pins `--libdir=lib`, because meson otherwise honours the distro's multiarch layout
and installs to `lib/x86_64-linux-gnu`, where `sessiondep_static_target()` does not look.  It also
passes `--wrap-mode=nodownload`: left alone, meson resolves a missing dependency by fetching it from
WrapDB at configure time, which would bring in code that never went through our hash-pinned
tarballs.  Subprojects already vendored in the tarball (glib ships gvdb that way) still resolve.

meson has no `--host`, so a cross build is described by a cross file, generated once in
`StaticBuild.cmake` as `sessiondeps_meson_cross`.  Its `cpu_family` has to come from meson's own
fixed vocabulary, which is neither cmake's spelling nor the triplet's, so it is
`sessiondeps_cpu_family`; an architecture that leaves that empty is a fatal error in a cross build
rather than a guess.

**OpenSSL does not take `--host`.**  It picks its target from `POSIX::uname()` with no environment
override, so a cross build must name the target (`./Configure mingw64`) and pass the cross `AR` and
`RANLIB`; `SYSTEM=MINGW64` was an OpenSSL 1.x thing and has been inert since 3.0.  Its archives are
also rewritten after installation (`deps/extra/libssl-hide-internals.cmake`) so that only the public API is
global: its assembly shares global names with gnutls's copy of the same code, and a static archive
has no version script to hide them.

## Patches

Recipes name patches with `PATCHES`, bare filenames relative to `deps/patches/`.  Every patch is
applied with `-p1`; a patch from elsewhere that strips differently gets `a/` and `b/` prefixes added
to its headers rather than its own strip level.

`patch` runs as `patch -N -f` so it can never stop for input.  On a terminal an unapplyable patch
otherwise waits for an answer forever instead of failing.  Do not "fix" that with `--batch`: despite
the name it answers *yes, it looks reversed*, reverse-applies and exits **0**, which for a patch
upstream has since adopted means silently deleting the fix.

Generating one:

- **Produce it with `diff -u`, never by hand.**  Hand-written hunk headers get the line counts wrong
  and apply with fuzz or silently wrong.  Copy the file to a scratch directory, edit the copy, and
  `diff -u --label a/path --label b/path`.
- Verify with `patch -p1 -F0 --dry-run` against a *pristine* extracted tarball.  Fuzz means the
  context does not really match.
- Prefer a patch from MSYS2, MXE, Debian or the distro that already solved it over writing one;
  note the provenance at the top of the file.
- Explain *why* upstream needs it at the top of the patch file, above the diff.
- Re-check patches on a version bump.  A patch upstream has adopted now fails the build (good), but
  one whose context merely drifted can apply in the wrong place.

## Things that have bitten us

**A static archive nothing references contributes nothing.**  Linking against a `.a` proves the
target and its flags are coherent, not that its symbols exist or its headers are installed.  This is
why `test/main.cpp` calls into every library.

**libtool absorbs a `.a` named on a link line.**  Passing archive *paths* in an autotools `LIBS=`
gets their members copied into the library being built — a `libcurl.a` with `libgnutls.a` inside it.
Pass `-L`/`-l` instead; `sessiondep_link_flags()` does.

**Link order matters and cmake only knows what you tell it.**  A single-pass linker takes each
archive once, in order, so an archive that references a symbol must come *before* the one defining
it.  Declare the dependency between `sessiondep_static_target()`s rather than relying on the order
they happen to appear in; `icuuc` referencing `icudata` is the worked example.

**A Windows static library usually needs a define saying so.**  Headers that support both DLL and
static builds default to `__declspec(dllimport)`, so callers look for `__imp_foo` and the plain
symbol in the archive does not match.  The target must carry the library's own opt-out as an
`INTERFACE` definition — `UTF8PROC_STATIC`, `CURL_STATICLIB`, `ZMQ_STATIC`, `NGTCP2_STATICLIB`.
Windows also wants system libraries named explicitly (`ws2_32` for anything doing sockets,
`iphlpapi`, `crypt32`, `bcrypt`).

**Cross builds run host-compiled tools against target config.**  The worst bugs here come from a
tool built for the build machine making decisions with `#if` on *its* platform while reading the
target's settings — ICU's `pkgdata` names the data library that way and silently produces one nobody
installs.  When a cross build misbehaves, ask which machine the deciding code was compiled for.

**An optional dependency left at its default is a system library waiting to leak in.**  On a native
build the pkg-config search path is our destdir *followed by the system's*, so that a static
libvips can sit on a system glib.  The cost is that any recipe which leaves an optional dependency
to autodetection can find a system copy, record it in its own `.a`, and fail the *final* link on
symbols from a library that was never in the destdir — libtiff picked up the system `libdeflate`
this way and the error named only `libdeflate_*`, several steps from the cause.  Set every optional
dependency explicitly, including the ones you are turning off, and including the ones that are not
codecs.

**`--default-library=static` does not make meson link its dependencies statically.**  It governs
what the project builds; dependency resolution still runs a plain `pkg-config --libs`, which omits
`Requires.private` and `Libs.private` — where a static library records what it needs.  That is what
`-Dprefer_static=true` in `DEFAULT_MESON` is for; without it libheif linked without libde265 and
dav1d.  It does **not** reliably pick up `Cflags.private`, which is where a library tends to hide
its Windows "I am static" define: meson only passes `--static` for compile flags from 1.11 on, and
CI images carry older ones (Debian trixie's is 1.7.0).  A define a meson consumer needs goes in the
public `Cflags`; `libheif-pc-static-cflags.patch` moves libheif's there.

**`prefer_static` hides the destdir from meson's library search.**  Dependencies with no pkg-config
method — `intl` and `iconv` among them — end in `find_library()`, which normally runs a `-lname`
link test that sees the `-L` in `c_link_args`.  With `prefer_static` on it runs a filesystem scan of
the compiler's built-in directories instead, and a library installed here is simply not found.  glib
turns it back off for this reason; a recipe whose dependencies include such a library needs the
same.

**Autotools flags can be silently inert.**  `AC_ARG_WITH` names are collected at generation time, so
a flag whose handling sits inside a conditional is accepted and ignored with no warning
(`--without-ssl` does nothing for unbound once `--with-nettle` is given).  Check that a flag reaches
`config.h`/`configdata.pm` rather than assuming.

**Autoconf cannot see Apple API availability.**  The SDK declares functions with the OS version that
introduced them, and a deployment target older than that makes every call a weak import that is
null on the older OS.  A configure link test still succeeds, so the library calls the function
unguarded and crashes there: `pipe2` (iOS/macOS 27) in libevent and libmicrohttpd, `strchrnul`
(18.4) in libidn2.  On `APPLE`, preset the configure cache variable that check sets, which is not
always `ac_cv_func_NAME`: libmicrohttpd's is `mhd_cv_works_func_pipe2`, and where gnulib has a
`gl_cv_onwards_func_NAME` check, `=future` is the result gnulib itself gives for a function too new
for the target, and the only one that makes callers use its replacement.  Meson's bare
`cc.has_function(f)` is just as blind and has no cache variable to preset, so glib's `pipe2` is
patched off its function list on Apple.  `check-weak-imports` finds the next one.

**`sessiondep_check_weak_imports()` is called by consumers, not just by `test/`.**  It lives in
`Deps.cmake` because that is all a consumer is guaranteed to have loaded (`StaticBuild.cmake` comes
in only with a static build), and its script is found relative to the copy that defined it, so the
highest-versioned copy's script runs.  A consumer checks what it ships, which can be one archive
merged from many (libsession's `libsession-util.a`), where only the member says which library an
object came from: that is why allowlist entries carry a member field.  Changing the entry format,
or what the function creates, breaks consumers' calls.  An
allowance that is a fact about the SDK belongs in the script's `sdk_allowed`, which every caller
gets; one about a particular library belongs to the caller that ships it.

**`deps/sqlite3.cmake` is an alias** that bundles `sqlite3mc`; there is no separate stock sqlite3
build.

## Testing

`test/` builds every recipe — globbed, so a new recipe is covered without being listed — and links
`main.cpp`, which calls something from each and prints its version.  `HAVE_DEP_*` is defined per
recipe built, so the calls follow `SKIP_DEPS`.

The glob covers building, but the calls in `main.cpp` are written by hand, so **a new recipe gets
built and linked with nothing exercising it until someone adds one**.  Add the call with the recipe.

    cmake -S test -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DLOCAL_MIRROR=https://builds.session.codes/deps
    ninja -C build

`-DSKIP_DEPS='libfoo;libbar'` drops recipes; it lives in the CI job rather than in the cmake so a
skip is visible where it applies instead of switching off coverage everywhere.

A full run builds everything and is slow.  To iterate on one dep, build just its target
(`ninja sessiondep_libfoo_external`), or work in a scratch copy of the extracted source with the
recipe's own configure line — `make -k` there finds every compile error in one pass instead of one
per CI round trip.

## CI

Woodpecker, configured by `.woodpecker/build.star` (Starlark, evaluated by our
session-woodpecker-config extension).  One workflow per platform: Debian sid, bookworm (arm64) and
trixie (armhf), Ubuntu jammy, mingw cross, macOS arm and intel, Android (arm64-v8a, armeabi-v7a,
x86_64) and iOS (device, simulator).  Each builds `test/` and runs `deps-test` where the agent can
execute it: natively, or under wine for mingw.  The Android and iOS workflows only build.  The ELF
ones, Linux and Android, also build `check-pic`, which links each archive whole into a shared object
of its own: everything here ends up inside one, and `deps-test` is an executable.  The Apple ones
build `check-weak-imports`, which fails on any weak import the SDK's allowances in
`check-weak-imports.cmake` do not cover (the test adds none of its own): a function newer than the
deployment target, which the iOS workflows (target 13) can find and the macOS ones, built for the
SDK's own version, cannot.

The arm builders run out of memory above 4 concurrent compiles, so those workflows pass `jobs = 4`.
