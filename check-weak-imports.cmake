# Fails if any Apple static archive weakly imports a symbol that is not allowed.  Run by the target
# that sessiondep_check_weak_imports() in Deps.cmake creates:
#
#     cmake -DNM=... -DARCHIVES=... -DALLOWED=... -P check-weak-imports.cmake
#
# ALLOWED entries are archive:member:symbol, each a regular expression matched in full: archive
# against the archive's file name without its extension, member against the name of the object file
# inside it, and symbol against the Mach-O name, leading underscore included.  An archive merged from
# others has one name for all of them, so there the member is what says which library a call is in.

cmake_policy(VERSION 3.18)

# Facts about the SDK rather than about any library, so they apply to every caller, and are not
# reported when they match nothing: whether they do depends on the deployment target and on what the
# caller's code happens to use.
set(sdk_allowed
    # The SDK's own FD_SET checks this for null before calling it.
    ".*:.*:___darwin_check_fd_set_overflow"
)

set(allowed_archive)
set(allowed_member)
set(allowed_symbol)
foreach(entry IN LISTS sdk_allowed ALLOWED)
    if(NOT entry MATCHES "^([^:]+):([^:]+):([^:]+)$")
        message(FATAL_ERROR "check-weak-imports: malformed allowlist entry '${entry}': expected archive:member:symbol")
    endif()
    list(APPEND allowed_archive "${CMAKE_MATCH_1}")
    list(APPEND allowed_member "${CMAKE_MATCH_2}")
    list(APPEND allowed_symbol "${CMAKE_MATCH_3}")
endforeach()
list(LENGTH allowed_archive allowed_count)

set(failures)
set(allowed_seen)
foreach(archive IN LISTS ARCHIVES)
    get_filename_component(name "${archive}" NAME_WE)
    # Without -arch all, nm reads only the build machine's slice of a universal archive that has one.
    execute_process(COMMAND "${NM}" -m -A -arch all "${archive}"
        OUTPUT_VARIABLE out ERROR_VARIABLE err RESULT_VARIABLE rc)
    if(NOT rc EQUAL 0)
        message(FATAL_ERROR "check-weak-imports: ${NM} -m -A -arch all ${archive} failed:\n${err}")
    endif()

    # -A prefixes each line with archive:member: so the member that imports it can be named, and a
    # universal archive's lines with "(for architecture ARCH):" before that.  nm prints the same
    # "(undefined) weak external" for machine code and for LTO bitcode.
    string(REGEX MATCHALL "[^\n]*\\(undefined\\) weak external [^\n]*" lines "${out}")
    foreach(line IN LISTS lines)
        if(NOT line MATCHES "^(\\(for architecture ([^)]+)\\):)?.*:([^:]+): +\\(undefined\\) weak external ([^ ]+)")
            message(FATAL_ERROR "check-weak-imports: cannot parse nm line: ${line}")
        endif()
        set(arch "${CMAKE_MATCH_2}")
        set(member "${CMAKE_MATCH_3}")
        set(symbol "${CMAKE_MATCH_4}")

        set(ok FALSE)
        if(allowed_count GREATER 0)
            math(EXPR last "${allowed_count} - 1")
            foreach(i RANGE ${last})
                list(GET allowed_archive ${i} a)
                list(GET allowed_member ${i} m)
                list(GET allowed_symbol ${i} s)
                if(name MATCHES "^(${a})$" AND member MATCHES "^(${m})$" AND symbol MATCHES "^(${s})$")
                    set(ok TRUE)
                    list(APPEND allowed_seen "${a}:${m}:${s}")
                    break()
                endif()
            endforeach()
        endif()
        if(NOT ok)
            if(arch)
                set(arch " [${arch}]")
            endif()
            list(APPEND failures "${name}(${member})${arch}: ${symbol}")
        endif()
    endforeach()
endforeach()

# An entry that no longer matches anything is either a fixed import or a typo, and either way it
# should not sit there silently permitting a future one.
foreach(entry IN LISTS ALLOWED)
    if(NOT entry IN_LIST allowed_seen)
        message(WARNING "check-weak-imports: allowlist entry '${entry}' matched nothing")
    endif()
endforeach()

if(failures)
    list(REMOVE_DUPLICATES failures)
    list(JOIN failures "\n  " report)
    message(FATAL_ERROR "check-weak-imports: unexpected weak imports\n  ${report}\n"
        "Each is a function the SDK declares as newer than the deployment target, and is null when "
        "called on an older OS.  Stop the library calling it (for a session-deps recipe, make its "
        "configure not find it: see deps/libevent_core.cmake), or, only if every call is behind "
        "__builtin_available, allow it in the ALLOW list of the sessiondep_check_weak_imports() "
        "call that runs this check.")
endif()

list(LENGTH ARCHIVES archive_count)
message(STATUS "check-weak-imports: ${archive_count} archives, no unexpected weak imports")
