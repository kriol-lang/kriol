#!/usr/bin/env bash
# Usage: run_tests.sh <path-to-kriol-binary> <project-root>

set -e

KRIOL="$1"
ROOT="$2"

if [ -z "$KRIOL" ] || [ -z "$ROOT" ]; then
    echo "Usage: run_tests.sh <kriol-binary> <project-root>"
    exit 1
fi

# macOS has no GNU timeout; Homebrew's coreutils installs it as gtimeout.
if command -v timeout >/dev/null 2>&1; then
    TIMEOUT=timeout
elif command -v gtimeout >/dev/null 2>&1; then
    TIMEOUT=gtimeout
else
    echo "run_tests.sh needs GNU timeout (on macOS: brew install coreutils)" >&2
    exit 1
fi

echo -e "\n~~ Running tests ~~\n"
pass=0; fail=0
failed_tests=""

record_failure() {
    fail=$((fail+1))
    failed_tests="${failed_tests}\n  - $1"
}

stdin_for() {
    local source="$1"
    local fixture="${source}.stdin"

    if [ -f "$fixture" ]; then
        printf '%s' "$fixture"
    else
        printf '%s' /dev/null
    fi
}

# A '<source>.stdout' fixture is the exact output the program must write.
matches_stdout() {
    [ ! -f "$1.stdout" ] || cmp -s "$1.stdout" "$2"
}

# The value of the first '// <key>: <value>' line of a source file.
directive() {
    sed -n "s|^// $2: ||p" "$1" | head -n 1
}

# Runs a compiled program on its fixtures: '<runner> <program>' must exit 0 and
# write the expected output. An empty runner executes the program directly.
# Why the last program test failed, shown under its FAIL line.
DETAIL=$(mktemp /tmp/kriol_detail_XXXX)
trap 'rm -f "$DETAIL"; [ -z "${shimdir:-}" ] || rm -rf "$shimdir"' EXIT

# Writes a failed run to $DETAIL: its exit status, what it wrote to stderr and
# how its output differs from the expected one.
describe_run() {
    local source="$1" status="$2" out="$3" err="$4"
    {
        echo "exit status $status$([ "$status" -eq 124 ] && echo " (timed out)")"
        [ ! -s "$err" ] || head -n 10 "$err"
        [ ! -f "$source.stdout" ] || diff "$source.stdout" "$out" | head -n 10
    } > "$DETAIL"
}

runs_cleanly() {
    local source="$1" runner="$2" program="$3" out err status=0
    out=$(mktemp /tmp/kriol_out_XXXX); err=$(mktemp /tmp/kriol_err_XXXX)
    "$TIMEOUT" 5 $runner "$program" < "$(stdin_for "$source")" > "$out" 2> "$err" || status=$?
    local ok=1
    [ "$status" -eq 0 ] && matches_stdout "$source" "$out" || ok=0
    [ $ok -eq 1 ] || describe_run "$source" "$status" "$out" "$err"
    rm -f "$out" "$err"
    [ $ok -eq 1 ]
}

# Runs a compiled program that must stop with a runtime error: a non-zero exit
# status (or the '// exit:' one), the '// expect:' message on stderr, and only
# the expected output before it. A '// env:' line sets variables for the run.
stops_as_expected() {
    local source="$1" runner="$2" program="$3" out err status=0 ok=1
    out=$(mktemp /tmp/kriol_out_XXXX); err=$(mktemp /tmp/kriol_err_XXXX)
    env $(directive "$source" env) "$TIMEOUT" 5 $runner "$program" < "$(stdin_for "$source")" > "$out" 2> "$err" || status=$?
    local expected_status expected_message
    expected_status=$(directive "$source" exit)
    expected_message=$(directive "$source" expect)
    if [ -n "$expected_status" ]; then
        [ "$status" -eq "$expected_status" ] || ok=0
    else
        [ "$status" -ne 0 ] && [ "$status" -ne 124 ] || ok=0
    fi
    [ -z "$expected_message" ] || grep -Fq -- "$expected_message" "$err" || ok=0
    matches_stdout "$source" "$out" || ok=0
    [ $ok -eq 1 ] || describe_run "$source" "$status" "$out" "$err"
    rm -f "$out" "$err"
    [ $ok -eq 1 ]
}

# Compiles one source for a target ('' is native) and checks it with a test
# function: runs_cleanly or stops_as_expected.
program_test() {
    local source="$1" target="$2" check="$3" label="$4"
    local program runner="" target_args=()
    printf "  %-44s" "$label"
    program=$(mktemp /tmp/kriol_XXXX)
    if [ -n "$target" ]; then
        target_args=(--target "$target")
        runner="node --no-warnings $ROOT/tests/wasm/run_wasi.mjs"
    fi
    if "$KRIOL" "$source" "${target_args[@]}" -o "$program" > "$DETAIL" 2>&1 && \
       "$check" "$source" "$runner" "$program"; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "$label"
        sed 's/^/      /' "$DETAIL"
    fi
    rm -f "$program"
}

# ---- examples/*.kriol and tests/pass/*.kr: compile, run and compare output ----
# A test of more than one file is a folder: main.kr and the modules it imports.
shopt -s nullglob
PROGRAMS=("$ROOT"/examples/*.kriol "$ROOT"/tests/pass/*.kr "$ROOT"/tests/pass/*/main.kr)
PANICS=("$ROOT"/tests/panic/*.kr "$ROOT"/tests/panic/*/main.kr)
shopt -u nullglob

for f in "${PROGRAMS[@]}"; do
    program_test "$f" "" runs_cleanly "$f"
done

# ---- tests/panic/*.kr: programs that must stop with a runtime error ----------
for f in "${PANICS[@]}"; do
    program_test "$f" "" stops_as_expected "$f"
done

# ---- command-line source text ---------------------------------------------
printf "  %-44s" "inline source text"
tmpbin=$(mktemp /tmp/kriol_text_XXXX)
if "$KRIOL" --text 'fn inisiu() { mostraln("Kualeh, Mundu!"); }' -o "$tmpbin" 2>/dev/null && \
   [ "$("$TIMEOUT" 5 "$tmpbin")" = "Kualeh, Mundu!" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "inline source text"
fi
rm -f "$tmpbin"

# ---- the toolchain the compiler drives must stay quiet ---------------------
# Prints why a compile was not clean, or nothing at all when it was.
silent_link_problem() {
    local status="$1" out="$2" program="$3"
    [ "$status" -eq 0 ] || { echo "compiler exited $status"; return 0; }
    [ -x "$program" ] || { echo "no executable produced"; return 0; }
    [ -z "$out" ] || echo "wrote to stdout or stderr"
}

printf "  %-44s" "silent link"
tmpbin=$(mktemp /tmp/kriol_silent_XXXX)
link_status=0
link_out=$("$KRIOL" --text 'fn inisiu() { mostraln("x"); }' -o "$tmpbin" 2>&1) || link_status=$?
link_problem=$(silent_link_problem "$link_status" "$link_out" "$tmpbin")
if [ -z "$link_problem" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL ($link_problem)"; record_failure "silent link"
    [ -z "$link_out" ] || printf '%s\n' "$link_out" | sed 's/^/      /'
fi
rm -f "$tmpbin"

# ---- the link flags the compiler chooses per platform ----------------------
# A silent link does not prove which flags produced the silence: a linker that
# ignores the deployment target is just as quiet as one that receives it.
link_flag_problem() {
    local status="$1" shim_dir="$2" program="$3"
    [ -f "$shim_dir/called" ] || { echo "linker shim never invoked"; return 0; }
    [ ! -s "$shim_dir/verdict" ] || { cat "$shim_dir/verdict"; return 0; }
    [ "$status" -eq 0 ] || { echo "compiler exited $status"; return 0; }
    [ -x "$program" ] || echo "no executable produced"
}

printf "  %-44s" "platform link flags"
real_linker=$(command -v clang || command -v cc || true)
if [ "$(uname -s)" = Darwin ]; then
    flag_want='-mmacosx-version-min=' flag_reject='-no-pie'
else
    flag_want='-no-pie' flag_reject='-mmacosx-version-min='
fi
if [ -z "$real_linker" ]; then
    echo " FAIL (no clang or cc on PATH)"; record_failure "platform link flags"
else
    shimdir=$(mktemp -d /tmp/kriol_shim_XXXX)
    # The compiler turns a failing linker into its own exit 1, so the shim
    # reports which flag was wrong through a file instead of a status. It
    # records that it ran at all, because a shim the compiler never reaches
    # would otherwise look like a clean link, and it restores PATH before
    # handing over, or a real linker that re-invokes itself by name recurses.
    outer_path="$PATH"
    cat > "$shimdir/clang" <<SHIM
#!/bin/sh
: > '$shimdir/called'
printf '%s\n' "\$@" | grep -q -- '^$flag_want' ||
    { echo 'linker never got $flag_want' > '$shimdir/verdict'; exit 1; }
printf '%s\n' "\$@" | grep -q -- '^$flag_reject' &&
    { echo 'linker got $flag_reject' > '$shimdir/verdict'; exit 1; }
exec env PATH='$outer_path' '$real_linker' "\$@"
SHIM
    chmod +x "$shimdir/clang"
    tmpbin=$(mktemp /tmp/kriol_flags_XXXX)
    flag_status=0
    PATH="$shimdir:$PATH" "$KRIOL" --text 'fn inisiu() {}' -o "$tmpbin" >/dev/null 2>&1 || flag_status=$?
    flag_problem=$(link_flag_problem "$flag_status" "$shimdir" "$tmpbin")
    if [ -z "$flag_problem" ]; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL ($flag_problem)"; record_failure "platform link flags"
    fi
    rm -rf "$shimdir"
    rm -f "$tmpbin"
fi

# ---- optimization levels -----------------------------------------------------
for level in 0 3; do
    printf "  %-44s" "optimization level $level"
    tmpbin=$(mktemp /tmp/kriol_opt_XXXX)
    if "$KRIOL" --opt-lvl "$level" --text 'fn inisiu() { int[3] a = [1, 2, 3]; mostraln(a[2] / a[0]); }' -o "$tmpbin" 2>/dev/null && \
       [ "$("$TIMEOUT" 5 "$tmpbin")" = "3" ]; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "optimization level $level"
    fi
    rm -f "$tmpbin"
done

for program in spia_locals_survive_longjmp spia_locals_survive_longjmp_outside; do
    printf "  %-44s" "spia keeps locals at --opt-lvl 3: ${program#spia_locals_survive_}"
    tmpbin=$(mktemp /tmp/kriol_opt_XXXX)
    LOCALS="$ROOT/tests/pass/$program.kr"
    if "$KRIOL" --opt-lvl 3 "$LOCALS" -o "$tmpbin" > "$DETAIL" 2>&1 && runs_cleanly "$LOCALS" "" "$tmpbin"; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "spia keeps locals at --opt-lvl 3: $program"
        sed 's/^/      /' "$DETAIL"
    fi
    rm -f "$tmpbin"
done

printf "  %-44s" "sempri copies share locals at --opt-lvl 0"
tmpbin=$(mktemp /tmp/kriol_opt_XXXX)
SEMPRI="$ROOT/tests/pass/spia_sempri_large_local_many_exits.kr"
if "$KRIOL" --opt-lvl 0 "$SEMPRI" -o "$tmpbin" > "$DETAIL" 2>&1 && runs_cleanly "$SEMPRI" "" "$tmpbin"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "sempri copies share locals at --opt-lvl 0"
    sed 's/^/      /' "$DETAIL"
fi
rm -f "$tmpbin"

# ---- unhandled errors: warning, --strict and the runtime stop -------------------
UNHANDLED='fn f() int : Erru { lansa Erru{mensagem = "boom"}; } fn inisiu() { int x = f(); mostraln("never"); }'

printf "  %-44s" "unhandled error warns"
tmpbin=$(mktemp /tmp/kriol_warn_XXXX)
if "$KRIOL" --text "$UNHANDLED" -o "$tmpbin" 2>&1 | grep -Fq "aviso:" && [ -x "$tmpbin" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "unhandled error warns"
fi

printf "  %-44s" "unhandled error stops the program"
unhandled_status=0
unhandled_out=$("$TIMEOUT" 5 "$tmpbin" 2>&1) || unhandled_status=$?
if [ "$unhandled_status" -ne 0 ] && echo "$unhandled_out" | grep -Fq "boom" && ! echo "$unhandled_out" | grep -Fq "never"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "unhandled error stops the program"
fi
rm -f "$tmpbin"

printf "  %-44s" "--strict rejects warnings"
if "$KRIOL" --strict --text "$UNHANDLED" -o /dev/null >/dev/null 2>&1; then
    echo " FAIL (should have been rejected)"; record_failure "--strict rejects warnings"
else
    echo " PASS"; pass=$((pass+1))
fi

printf "  %-44s" "--strict accepts clean programs"
tmpbin=$(mktemp /tmp/kriol_strict_XXXX)
if "$KRIOL" --strict "$ROOT/tests/pass/error_union_basic.kr" -o "$tmpbin" >/dev/null 2>&1; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "--strict accepts clean programs"
fi
rm -f "$tmpbin"

OOPS_CALL="$ROOT/tests/pass/spia_oops_unhandled_call.kr"
printf "  %-44s" "unhandled call in oops warns of the return"
if "$KRIOL" "$OOPS_CALL" -o /dev/null 2>&1 | grep -Fq "aviso: o erro de 'falha' não é tratado, por isso é devolvido a quem chamou esta função; usa 'spia'"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "unhandled call in oops warns of the return"
fi

printf "  %-44s" "--strict rejects an unhandled call in oops"
if "$KRIOL" --strict "$OOPS_CALL" -o /dev/null >/dev/null 2>&1; then
    echo " FAIL (should have been rejected)"; record_failure "--strict rejects an unhandled call in oops"
else
    echo " PASS"; pass=$((pass+1))
fi

for program in spia_sempri_unhandled_call_is_fatal spia_sempri_unhandled_call_in_oops_is_fatal; do
    printf "  %-44s" "unhandled call in sempri warns of the stop: ${program#spia_sempri_}"
    if "$KRIOL" "$ROOT/tests/panic/$program.kr" -o /dev/null 2>&1 \
            | grep -Fq "aviso: o erro de 'falha' não é tratado, por isso o programa termina se a função falhar; usa 'spia'"; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "unhandled call in sempri warns of the stop: $program"
    fi
done

for program in spia_lexical spia_value_error_from_callee spia_sempri_catches_its_own; do
    printf "  %-44s" "--strict accepts $program"
    tmpbin=$(mktemp /tmp/kriol_strict_XXXX)
    if "$KRIOL" --strict "$ROOT/tests/pass/$program.kr" -o "$tmpbin" >/dev/null 2>&1; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "--strict accepts $program"
    fi
    rm -f "$tmpbin"
done

# ---- renamed words: the old name still compiles, with a warning ------------
DEPRECATED="$ROOT/tests/pass/deprecated_names.kr"
deprecated_out=$("$KRIOL" "$DEPRECATED" -o /dev/null 2>&1)
for old in "mostran:mostraln:5 7"; do
    IFS=: read -r name current lines <<< "$old"
    printf "  %-44s" "'$name' warns that it is now '$current'"
    missing=""
    for line in $lines; do
        echo "$deprecated_out" | grep -Fq "deprecated_names.kr:$line: aviso: '$name' está obsoleto; usa '$current'" \
            || missing="$missing $line"
    done
    if [ -z "$missing" ]; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL (no warning on line$missing)"; record_failure "'$name' warns that it is now '$current'"
        echo "$deprecated_out" | sed 's/^/      /'
    fi
done

printf "  %-44s" "one warning per use of an old name"
if [ "$(echo "$deprecated_out" | grep -Fc "está obsoleto")" -eq 2 ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "one warning per use of an old name"
    echo "$deprecated_out" | sed 's/^/      /'
fi

printf "  %-44s" "--strict rejects the old name"
if "$KRIOL" --strict "$DEPRECATED" -o /dev/null >/dev/null 2>&1; then
    echo " FAIL (should have been rejected)"; record_failure "--strict rejects the old name"
else
    echo " PASS"; pass=$((pass+1))
fi

printf "  %-44s" "--strict accepts mostraln"
if "$KRIOL" --strict --text 'fn inisiu() { si nau { mostra("a"); } sinon { mostraln("b"); } }' -o /dev/null >/dev/null 2>&1; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "--strict accepts mostraln"
fi

# ---- intermediate files stay out of the output directory --------------------
printf "  %-44s" "output directory left untouched"
tmpdir=$(mktemp -d /tmp/kriol_out_XXXX)
echo precious > "$tmpdir/program.o"
if "$KRIOL" --text 'fn inisiu() { mostraln("x"); }' -o "$tmpdir/program" 2>/dev/null && \
   [ "$(cat "$tmpdir/program.o" 2>/dev/null)" = "precious" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "output directory left untouched"
fi
rm -rf "$tmpdir"

# ---- command-line errors ------------------------------------------------------
# rejects_with <label> <expected message> <kriol arguments...>
rejects_with() {
    local label="$1" expected="$2" output
    shift 2
    printf "  %-44s" "$label"
    if output=$("$KRIOL" "$@" 2>&1); then
        echo " FAIL (should have been rejected)"; record_failure "$label"
    elif ! printf '%s' "$output" | grep -Fq -- "$expected"; then
        echo " FAIL (expected: $expected)"; record_failure "$label"
    else
        echo " PASS"; pass=$((pass+1))
    fi
}

tmpdir=$(mktemp -d /tmp/kriol_cli_XXXX)
mkdir "$tmpdir/folder.kriol"
echo 'fn inisiu() { mostraln("txt"); }' > "$tmpdir/program.txt"
rejects_with "cli: missing input" "falta o programa a compilar" -o /dev/null
rejects_with "cli: file and --text together" "um ficheiro ou --text" \
    "$tmpdir/program.txt" --text 'fn inisiu() {}'
rejects_with "cli: missing file" "não existe" "$tmpdir/missing.kriol"
rejects_with "cli: directory as input" "não é um ficheiro" "$tmpdir/folder.kriol"
rejects_with "cli: unknown extension" "não tem a extensão de um programa Kriol" "$tmpdir/program.txt"
rejects_with "cli: invalid optimization level" "o nível de otimização tem de ser" --text 'fn inisiu() {}' --opt-lvl 5
rejects_with "cli: unknown target" "não é suportado" --text 'fn inisiu() {}' --target sparc
rejects_with "cli: unknown option" "a opção '--sem-isto' não existe" --sem-isto
rejects_with "cli: option without a value" "falta o valor da opção '-o'" --text 'fn inisiu() {}' -o
rejects_with "cli: import in --text" "impristan" --text 'impristan modulu; fn inisiu() {}'
rejects_with "cli: two files" "está a mais" "$tmpdir/a.kriol" "$tmpdir/b.kriol"

# KRIOL_VERSION (set by the CMake check target) is the version CMakeLists.txt declares.
printf "  %-44s" "cli: --version"
if [ -n "${KRIOL_VERSION:-}" ]; then
    expected_version="^Kriol v${KRIOL_VERSION//./\\.}$"
else
    expected_version="^Kriol v[0-9]+\.[0-9]+\.[0-9]+$"
fi
if "$KRIOL" --version | grep -Eq "$expected_version"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: --version"
fi

printf "  %-44s" "cli: --help"
if "$KRIOL" --help | grep -Fq "Utilização: kriol"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: --help"
fi

# --print-words is for syntax/'s check, not for people: --help leaves it out.
printf "  %-44s" "cli: --print-words is hidden from --help"
if "$KRIOL" --print-words >/dev/null && ! "$KRIOL" --help | grep -Fq -- "--print-words"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: --print-words is hidden from --help"
fi

printf "  %-44s" "cli: --ignore-extension"
if "$KRIOL" --ignore-extension "$tmpdir/program.txt" -o "$tmpdir/program" 2>/dev/null && \
   [ "$("$TIMEOUT" 5 "$tmpdir/program")" = "txt" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: --ignore-extension"
fi

# A file named without a folder looks for its modules in the current one.
printf "  %-44s" "cli: import from the current folder"
echo 'impristan modulu; fn inisiu() { mostraln(modulu::x); }' > "$tmpdir/main.kriol"
echo 'int x = 7;' > "$tmpdir/modulu.kriol"
if (cd "$tmpdir" && "$KRIOL" main.kriol -o program 2>/dev/null) && \
   [ "$("$TIMEOUT" 5 "$tmpdir/program")" = "7" ]; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: import from the current folder"
fi

printf "  %-44s" "cli: --emit-ir writes the IR"
if "$KRIOL" --emit-ir --text 'fn inisiu() {}' -o "$tmpdir/program.ll" 2>/dev/null && \
   grep -Fq "define" "$tmpdir/program.ll"; then
    echo " PASS"; pass=$((pass+1))
else
    echo " FAIL"; record_failure "cli: --emit-ir writes the IR"
fi
rm -rf "$tmpdir"

# ---- tests/fail/*.kr -------------------------------------------------------
# A '// expect: <text>' line names a diagnostic the compiler must report.
if [ -d "$ROOT/tests/fail" ]; then
    for f in "$ROOT"/tests/fail/*.kr "$ROOT"/tests/fail/*/main.kr; do
        [ -f "$f" ] || continue
        printf "  %-44s" "$f"
        tmpbin=$(mktemp /tmp/kriol_fail_bin_XXXX)
        expected=$(sed -n 's|^// expect: ||p' "$f" | head -n 1)

        if output=$("$TIMEOUT" 10 "$KRIOL" "$f" -o "$tmpbin" 2>&1); then
            echo " FAIL (should have been rejected)"
            record_failure "$f"
        elif [ -n "$expected" ] && ! printf '%s' "$output" | grep -Fq -- "$expected"; then
            echo " FAIL (expected: $expected)"
            record_failure "$f"
        else
            echo " PASS (rejected)"; pass=$((pass+1))
        fi
        rm -f "$tmpbin"
    done
fi

# ---- wasm32-wasi compile checks --------------------------------------------
# KRIOL_ENABLE_WASM=1 (set by the CMake check target) makes the wasm tests required.
wasm_tests_unavailable() {
    if [ "${KRIOL_ENABLE_WASM:-}" = 1 ]; then
        printf "  %-44s FAIL (%s)\n" "wasm32-wasi tests" "$1"
        record_failure "wasm32-wasi tests: $1, but KRIOL_ENABLE_WASM is ON"
    else
        echo "  Skipping wasm32-wasi tests: $1"
    fi
}

if ! "$KRIOL" --target wasm32-wasi --text 'fn inisiu() {}' --emit-ir >/dev/null 2>&1; then
    wasm_tests_unavailable "kriol cannot compile for wasm32-wasi"
else
    printf "  %-44s" "wasm32-wasi hello_world"
    tmpwasm=$(mktemp /tmp/kriol_wasm_XXXX.wasm)
    if "$KRIOL" "$ROOT/examples/hello_world.kriol" --target wasm32-wasi -o "$tmpwasm" 2>/dev/null; then
        if command -v file >/dev/null 2>&1; then
            if file "$tmpwasm" | grep -Fq "WebAssembly"; then
                echo " PASS"; pass=$((pass+1))
            else
                echo " FAIL (not a WebAssembly module)"
                record_failure "wasm32-wasi hello_world"
            fi
        else
            echo " PASS"; pass=$((pass+1))
        fi
    else
        echo " FAIL"; record_failure "wasm32-wasi hello_world"
    fi
    rm -f "$tmpwasm"

    printf "  %-44s" "wasm32-wasi f-string runtime"
    tmpwasm=$(mktemp /tmp/kriol_wasm_fstr_gc_XXXX.wasm)
    if "$KRIOL" "$ROOT/tests/pass/mostra_interpolation.kr" --target wasm32-wasi -o "$tmpwasm" 2>/dev/null; then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "wasm32-wasi f-string runtime"
    fi
    rm -f "$tmpwasm"

    # The same programs again as wasm modules, when Node can run them.
    if command -v node >/dev/null 2>&1; then
        for f in "${PROGRAMS[@]}"; do
            program_test "$f" wasm32-wasi runs_cleanly "wasm: ${f#"$ROOT"/}"
        done
        for f in "${PANICS[@]}"; do
            # The GC's heap limit, which makes this one run out of memory, is native only.
            [ "${f##*/}" != spia_oom_not_caught.kr ] || continue
            program_test "$f" wasm32-wasi stops_as_expected "wasm: ${f#"$ROOT"/}"
        done
    else
        wasm_tests_unavailable "node is not on the PATH"
    fi
fi

# ---- syntax/: the words editors and sites colour match the compiler ---------
# A change to a keyword, type or prelude function fails here until
# syntax/kriol-syntax.json follows it. The compiler prints its words with the
# hidden --print-words option.
# syntax_test <label> <command...>: runs a Node command, shows its failures.
syntax_test() {
    local label="$1" output
    shift
    printf "  %-44s" "$label"
    if output=$(KRIOL="$KRIOL" "$@" 2>&1); then
        echo " PASS"; pass=$((pass+1))
    else
        echo " FAIL"; record_failure "$label"
        printf '%s\n' "$output" | grep -E '^ *(not ok|\+ )|differs|^  [a-zA-Z]' | sed 's/^/      /'
    fi
}

if command -v node >/dev/null 2>&1; then
    syntax_test "syntax: word lists and grammar" node --test "$ROOT"/syntax/test/*.test.js
    syntax_test "syntax: words match kriol --print-words" node "$ROOT/syntax/scripts/check-compiler.js" "$KRIOL"
else
    printf "  %-44s SKIP (node is not on the PATH)\n" "syntax: word lists and grammar"
fi

echo -e "\n  $pass/$((pass+fail)) passed\n"

if [ $fail -ne 0 ]; then
    echo -e "Failed tests:$failed_tests\n"
fi

[ $fail -eq 0 ]
