#!/bin/sh -e

# shellcheck disable=SC2086

dir=$(dirname "$(readlink -f "$0")")
cd "$dir" || exit

# shellcheck source=./cbase/common.sh
. "./cbase/common.sh"

mkdir -p bin gen

script=$(basename "$0")
common_build_parse_args "$@"

case "$mode" in
bench|build|callgrind|check|cross|debug|debug-fast|fast_feedback|perf|preprocessor|standalone|test)
    ;;
*)
    common_build_unknown_mode
    ;;
esac

CC=$(common_get_compiler "$mode")

is_msvc=0
is_clang_cl=0
is_cl=0
msvc_compiler=clang-cl

case "$CC" in
clang-cl|*/clang-cl|clang-cl.exe|*/clang-cl.exe)
    is_msvc=1
    is_clang_cl=1
    msvc_compiler=clang-cl
    ;;
cl|*/cl|cl.exe|*/cl.exe)
    is_msvc=1
    is_cl=1
    msvc_compiler=cl
    ;;
esac

common_build_print_invocation "$script"

if [ "$mode" = perf ]; then
    if [ "$(uname -s)" != Linux ]; then
        error "perf mode requires Linux.\n"
        exit 1
    fi
    if ! common_command_exists perf; then
        error "perf is required for perf mode.\n"
        exit 1
    fi
fi

CPPFLAGS="$CPPFLAGS -I. -Isrc -Icbase"

CFLAGS="$CFLAGS -std=c11"
CFLAGS="$CFLAGS -Wfatal-errors"

LDFLAGS="$LDFLAGS -lm"

case "$mode" in
debug)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=1"
    CFLAGS="$CFLAGS -g3"
    ;;
debug-fast)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=1"
    CFLAGS="$CFLAGS -g2 -O2 -flto"
    CFLAGS="$CFLAGS -fsanitize-trap=undefined"
    ;;
build|preprocessor|standalone|test|bench|check|perf)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=0"
    CFLAGS="$CFLAGS -g -O2 -flto"
    if [ "$mode" = perf ]; then
        CFLAGS="$CFLAGS -fno-omit-frame-pointer"
    fi
    ;;
cross)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=0"
    CFLAGS="$CFLAGS -g -O2"
    ;;
fast_feedback)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=0"
    ;;
callgrind)
    CPPFLAGS="$CPPFLAGS -DDEBUGGING=0"
    CPPFLAGS="$CPPFLAGS -DBENCHMARK=1"
    CFLAGS="$CFLAGS -g3 -O2 -flto"
    ;;
bench|build|callgrind|check|cross|debug|debug-fast|fast_feedback|perf|preprocessor|standalone|test)
    ;;
*)
    common_build_unknown_mode
    ;;
esac

# trace_on
# common_build_tags cbase . posix
# trace_off

preproc_exe=bin/meta_preproc

if [ "$is_cl" -eq 1 ]; then
    preproc_exe=$preproc_exe.exe
fi

if [ "$is_msvc" -eq 1 ]; then
    if [ -z "$CLANG_CL_TARGET" ]; then
        case "$(uname -a)" in
        *Linux*|*Darwin*|*BSD*)
            if [ "$is_clang_cl" -eq 1 ]; then
                CLANG_CL_TARGET=$(cc -dumpmachine 2>/dev/null || true)
            fi
            ;;
        esac
    fi

    if [ "$is_clang_cl" -eq 1 ] && [ -n "$CLANG_CL_TARGET" ]; then
        CFLAGS="$CFLAGS --target=$CLANG_CL_TARGET"
    fi

    CPPFLAGS=$(common_gcc_flags_to_msvc "$msvc_compiler" $CPPFLAGS)
    CFLAGS=$(common_gcc_flags_to_msvc "$msvc_compiler" $CFLAGS)
    LDFLAGS=$(common_gcc_flags_to_msvc "$msvc_compiler" $LDFLAGS)
fi

meta_build_exe() {
    output=$1
    source=$2

    if [ "$is_cl" -eq 1 ]; then
        $CC $CPPFLAGS $CFLAGS /Fe$output "$source" $LDFLAGS
    else
        $CC $CPPFLAGS $CFLAGS "$source" -o "$output" $LDFLAGS
    fi
}

meta_check_preproc() {
    preproc_cc_prof=$(common_cdepends_compiler_profile "$CC")
    preproc_os_prof=$(common_cdepends_os_profile "$(uname -s)")
    preproc_debug=0
    case "$mode" in
    debug|debug-fast)
        preproc_debug=1
        ;;
    esac
    set -- -I. -Isrc -Icbase "-DDEBUGGING=$preproc_debug" \
        --source src/meta_preproc_0_main.c \
        --key "$CC" --key "$CPPFLAGS" --key "$CFLAGS" --key "$LDFLAGS"
    if [ -n "$preproc_cc_prof" ]; then
        set -- --compiler "$preproc_cc_prof" "$@"
    fi
    if [ -n "$preproc_os_prof" ]; then
        set -- --os "$preproc_os_prof" "$@"
    fi
    common_cdepends_check "$preproc_exe" "" "$@"
}

meta_gen_header() {
    gen_out=$1
    gen_in=$2

    common_cdepends_check "$gen_out" "" \
        --dep "$gen_in" --dep "$preproc_exe" --key meta_preproc
    if [ "$COMMON_CDEPENDS_VERDICT" = stale ]; then
        "./$preproc_exe" "$gen_in" > "${gen_out}.tmp"
        mv -f "${gen_out}.tmp" "$gen_out"
        common_cdepends_record "$gen_out" ""
    fi
}

meta_gen_patterns() {
    set -- --dep process_patterns.sh --key process_patterns
    for pat_file in "$dir/0patterns"/*; do
        if [ -f "$pat_file" ]; then
            set -- "$@" --dep "$pat_file"
        fi
    done
    common_cdepends_check "gen/main_bench_patterns.h" "" "$@"
    if [ "$COMMON_CDEPENDS_VERDICT" = stale ]; then
        ./process_patterns.sh gen/main_bench_patterns.h "$dir/0patterns"
        common_cdepends_record "gen/main_bench_patterns.h" ""
    fi
}

meta_check_preproc
if [ "$COMMON_CDEPENDS_VERDICT" = stale ]; then
    trace_on
    meta_build_exe "$preproc_exe" src/meta_preproc_0_main.c
    trace_off
    common_cdepends_record "$preproc_exe" ""
else
    printf "Preprocessor is up to date.\n"
fi

if [ "$mode" = "preprocessor" ]; then
    exit 0
fi

printf "\nChecking generated files...\n"

meta_gen_header "gen/main_tests_array2.h" src/main_tests_array.h
meta_gen_header "gen/main_standalone_cases2.h" src/main_standalone_cases.h
meta_gen_header "gen/main_bench_regexes2.h" src/main_bench_regexes.h
meta_gen_patterns
meta_gen_header "gen/main_bench_patterns2.h" gen/main_bench_patterns.h

test_exe=bin/meta_test
bench_exe=bin/meta_bench
standalone_exe=bin/meta_standalone
cross_use_standalone=0

if [ "$is_cl" -eq 1 ]; then
    test_exe=$test_exe.exe
    bench_exe=$bench_exe.exe
    standalone_exe=$standalone_exe.exe
fi

if [ "$mode" = "cross" ]; then
    common_build_cross_all
    cross="$target"

    CFLAGS="$CFLAGS -target $cross"

    case "$cross" in
    *windows*)
        test_exe=bin/meta_test.exe
        bench_exe=bin/meta_bench.exe
        standalone_exe=bin/meta_standalone.exe
        cross_use_standalone=1
        ;;
    *)
        ;;
    esac
fi

case "$mode" in
build)
    trace_on
    meta_build_exe "$test_exe" src/main_test.c
    meta_build_exe "$bench_exe" src/main_bench.c
    trace_off
    ;;
fast_feedback)
    trace_on
    meta_build_exe "$test_exe" src/main_test.c
    trace_off
    ;;
standalone)
    trace_on
    meta_build_exe "$standalone_exe" src/main_standalone.c
    "$standalone_exe"
    trace_off
    ;;
test)
    TEST_DEFINE_MODULE=0 \
    TEST_DEFINE_TESTING=0 \
    TEST_EXE_PATH=$test_exe \
    TEST_REQUIRE_TESTING_MARKER=0 \
    TEST_SKIP_MAIN=0 \
        common_test "" src/main_test.c
    ;;
bench|perf)
    trace_on
    meta_build_exe "$bench_exe" src/main_bench.c
    if [ "$mode" = bench ]; then
        "$bench_exe" --max-input-len 1024
    fi
    trace_off
    ;;
debug|debug-fast)
    trace_on
    meta_build_exe "$test_exe" src/main_test.c
    trace_off
    ;;
callgrind)
    trace_on
    meta_build_exe "$bench_exe" src/main_bench.c
    valgrind --tool=callgrind "$bench_exe"
    trace_off
    ;;
cross)
    trace_on
    if [ "$cross_use_standalone" = 1 ]; then
        meta_build_exe "$standalone_exe" src/main_standalone.c
    else
        meta_build_exe "$test_exe" src/main_test.c
        meta_build_exe "$bench_exe" src/main_bench.c
    fi
    trace_off
    ;;
check)
    (
        common_build_run_analyzers debug
    )
    echo "static analysis finished."
    exit
    ;;
esac

if [ "$mode" = perf ]; then
    perf_exe="$bench_exe"
    perf_base=${perf_exe##*/}
    shift
    if [ "$#" -eq 0 ]; then
        set -- --max-input-len 1024
    fi
    perf_out=${PERF_OUT:-${perf_base}.perf}
    perf_flags=${PERF_FLAGS:--F 999 -e cycles:u --call-graph fp}
    perf_stat_flags=${PERF_STAT_FLAGS:--r 2 -d -d}
    mkdir -p "$(dirname "$perf_out")"
    rm -f "$perf_out.data" "$perf_out.flat.txt" \
        "$perf_out.inclusive.txt" "$perf_out.callgraph.txt"

    trace_on
    perf record $perf_flags -o "$perf_out.data" \
        -- "$perf_exe" $PERF_ARGS "$@"
    perf report --stdio -i "$perf_out.data" --no-children \
        --sort=dso,symbol --percent-limit=0.1 -g none \
        > "$perf_out.flat.txt"
    perf report --stdio -i "$perf_out.data" --children \
        --sort=dso,symbol --percent-limit=0.5 -g none \
        > "$perf_out.inclusive.txt"
    perf report --stdio -i "$perf_out.data" --children \
        --percent-limit=1 -g graph,0.5,caller \
        > "$perf_out.callgraph.txt"
    trace_off
    printf '%s\n' "$perf_out.data" "$perf_out.flat.txt" \
        "$perf_out.inclusive.txt" "$perf_out.callgraph.txt"
    symbols=$(awk -v dso="$perf_base" '
        $1 ~ /^[0-9]+(\.[0-9]+)?%$/ && $2 == dso && \
                $3 == "[.]" && \
                $4 ~ /^[[:alpha:]_][[:alnum:]_.]*$/ {
            print $4
            if (++count == 10) exit
        }
    ' "$perf_out.flat.txt")
    for symbol in $symbols; do
        annotation="$perf_out.$symbol.annotate.txt"
        perf annotate --stdio --source -i "$perf_out.data" \
            "$symbol" > "$annotation"
        printf '%s\n' "$annotation"
    done

    if [ "${PERF_STAT:-1}" != 0 ]; then
        rm -f "$perf_out.stat.txt"
        trace_on
        perf stat $perf_stat_flags -o "$perf_out.stat.txt" \
            -- "$perf_exe" $PERF_ARGS "$@"
        trace_off
        echo "$perf_out.stat.txt"
    fi
fi
