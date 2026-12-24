#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <sys/wait.h>
#include <unistd.h>

#include <gc.h>

#include "../../include/kriol/constants.hh"

#define CHECK(cond) \
    do { \
        if (!(cond)) { \
            fprintf(stderr, "%s:%d: check failed: %s\n", __FILE__, __LINE__, #cond); \
            exit(1); \
        } \
    } while (0)

typedef struct KriolSpiaFrame KriolSpiaFrame;

typedef struct {
    const char* File;
    int32_t Line;
} KriolLocation;

void __kriol_gc_init(void);
char* __kriol_format(const char* fmt, ...);

KriolSpiaFrame* __kriol_spia_push(void* storage);
void __kriol_spia_pop(void);
const char* __kriol_spia_message(void);
const char* __kriol_spia_kind(void);
const char* __kriol_spia_file(void);
int32_t __kriol_spia_line(void);
const KriolLocation* __kriol_spia_call(void);
_Noreturn void __kriol_spia_throw(const char* kind, const char* message, const char* origin_file,
                                  int32_t origin_line, const KriolLocation* call);
int __kriol_spia_active(void);
void* __kriol_sempri_enter(void);
void __kriol_sempri_leave(void* previous);
void __kriol_check_div(int64_t lhs, int64_t rhs, int32_t signed_bits, const KriolLocation* at);
void __kriol_check_fdiv(double divisor, const KriolLocation* at);
void __kriol_check_bounds(int64_t index, int64_t size, const KriolLocation* at);
void __kriol_assert(int cond, const KriolLocation* at);
_Noreturn void __kriol_exit(int64_t code, int32_t is_signed, const KriolLocation* at);
_Noreturn void __kriol_panic(const char* message);
_Noreturn void __kriol_fail_at(const char* kind, const char* message, const KriolLocation* at);
_Noreturn void __kriol_raise(const char* message, const char* kind, const char* origin_file,
                             int32_t origin_line, const KriolLocation* call);

/* Generated code keeps each frame in the stack of the function that has the spia. */
#define SPIA_STORAGE(name) _Alignas(KR_SPIA_FRAME_ALIGN) unsigned char name[KR_SPIA_FRAME_BYTES]

/* Static, like the constants of the generated code: a location outlives any jump. */
static const KriolLocation* at(int32_t line) {
    static KriolLocation locations[1024];
    CHECK(line >= 0 && (size_t)line < sizeof locations / sizeof *locations);
    locations[line] = (KriolLocation){"modulu.kriol", line};
    return &locations[line];
}

static jmp_buf* frame_jump(KriolSpiaFrame* frame) {
    return (jmp_buf*)frame;
}

__attribute__((noinline)) static void divide_by_zero(void) {
    __kriol_spia_throw("divizon", "x", "modulu.kriol", 7, at(7));
}

__attribute__((noinline)) static void fail_with(const char* kind, int32_t line) {
    __kriol_spia_throw(kind, "inner", "modulu.kriol", line, at(line));
}

__attribute__((noinline)) static void fail_with_stack_message(int32_t line) {
    char message[64];
    snprintf(message, sizeof message, "stack message %d", (int)line);
    __kriol_spia_throw("indisi", message, "modulu.kriol", line, at(line));
}

__attribute__((noinline)) static void clobber_stack(void) {
    volatile char scratch[4096];
    for (size_t i = 0; i < sizeof scratch; ++i)
        scratch[i] = 'z';
}

static void frames_live_in_the_callers_storage(void) {
    SPIA_STORAGE(storage);
    KriolSpiaFrame* frame = __kriol_spia_push(storage);
    CHECK((void*)frame == (void*)storage);
    CHECK(__kriol_spia_active());
    __kriol_spia_pop();
    CHECK(!__kriol_spia_active());
}

static void catches_a_throw_from_a_deeper_call(void) {
    CHECK(!__kriol_spia_active());

    volatile int caught = 0;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    CHECK(__kriol_spia_active());

    if (setjmp(*frame_jump(frame)) == 0) {
        divide_by_zero();
    } else {
        caught = 1;
        CHECK(strcmp(__kriol_spia_kind(), "divizon") == 0);
        CHECK(strcmp(__kriol_spia_message(), "x") == 0);
        CHECK(__kriol_spia_line() == 7);
    }

    CHECK(caught);
    __kriol_spia_pop();
    CHECK(!__kriol_spia_active());
}

static void nested_throw_reaches_the_inner_frame(void) {
    volatile int outer_caught = 0;
    volatile int inner_caught = 0;

    SPIA_STORAGE(outer_storage);
    KriolSpiaFrame* outer = __kriol_spia_push(outer_storage);
    if (setjmp(*frame_jump(outer)) == 0) {
        SPIA_STORAGE(inner_storage);
        KriolSpiaFrame* inner = __kriol_spia_push(inner_storage);
        if (setjmp(*frame_jump(inner)) == 0) {
            fail_with("paniku", 11);
        } else {
            inner_caught = 1;
            CHECK(strcmp(__kriol_spia_kind(), "paniku") == 0);
            CHECK(__kriol_spia_line() == 11);
        }
        __kriol_spia_pop();

        CHECK(__kriol_spia_active());
        fail_with("lansa", 13);
    } else {
        outer_caught = 1;
        CHECK(strcmp(__kriol_spia_kind(), "lansa") == 0);
        CHECK(__kriol_spia_line() == 13);
    }
    __kriol_spia_pop();

    CHECK(inner_caught);
    CHECK(outer_caught);
    CHECK(!__kriol_spia_active());
}

static void churn_the_collector(void) {
    GC_gcollect();
    for (int i = 0; i < 100000; ++i)
        CHECK(__kriol_format("churn %d", i) != NULL);
}

static void message_built_on_the_stack_survives_the_jump(void) {
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0) {
        fail_with_stack_message(21);
    }
    clobber_stack();
    churn_the_collector();
    CHECK(strcmp(__kriol_spia_message(), "stack message 21") == 0);
    CHECK(__kriol_spia_line() == 21);
    __kriol_spia_pop();
}

static void kind_freed_after_the_throw_survives_the_jump(void) {
    char* volatile kind = malloc(8);
    CHECK(kind != NULL);
    memcpy(kind, "toma", 5);

    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0) {
        __kriol_spia_throw(kind, "heap kind", "modulu.kriol", 30, at(30));
    }
    memset(kind, 'x', 7);
    free(kind);
    CHECK(strcmp(__kriol_spia_kind(), "toma") == 0);
    churn_the_collector();
    CHECK(strcmp(__kriol_spia_kind(), "toma") == 0);
    CHECK(strcmp(__kriol_spia_message(), "heap kind") == 0);
    __kriol_spia_pop();
}

static void repeated_throws_into_one_frame_keep_the_latest_error(void) {
    enum { throw_count = 1000 };
    volatile int throws = 0;

    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    setjmp(*frame_jump(frame));
    if (throws < throw_count) {
        ++throws;
        fail_with_stack_message(throws);
    }

    clobber_stack();
    CHECK(throws == throw_count);
    CHECK(strcmp(__kriol_spia_message(), "stack message 1000") == 0);
    CHECK(__kriol_spia_line() == throw_count);
    __kriol_spia_pop();
    CHECK(!__kriol_spia_active());
}

/* An error raised in one file by a call in another keeps both. */
static void a_caught_error_keeps_its_origin_and_its_call(void) {
    char* volatile file = malloc(16);
    CHECK(file != NULL);
    memcpy(file, "origem.kriol", 13);

    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0)
        __kriol_raise("falhou", "lansa", file, 11, at(12));
    memset(file, 'x', 12);
    free(file);
    CHECK(strcmp(__kriol_spia_file(), "origem.kriol") == 0);
    CHECK(__kriol_spia_line() == 11);
    CHECK(__kriol_spia_call() == at(12));
    __kriol_spia_pop();
}

static void child_raise_runtime_error_without_a_file(const char* kind) {
    __kriol_raise("falhou", kind, NULL, 0, at(12));
}

static void sempri_hides_the_enclosing_frames(void) {
    volatile int inner_caught = 0;
    volatile int outer_caught = 0;

    SPIA_STORAGE(outer_storage);
    KriolSpiaFrame* outer = __kriol_spia_push(outer_storage);
    if (setjmp(*frame_jump(outer)) == 0) {
        void* previous = __kriol_sempri_enter();
        CHECK(!__kriol_spia_active());

        SPIA_STORAGE(inner_storage);
        KriolSpiaFrame* inner = __kriol_spia_push(inner_storage);
        CHECK(__kriol_spia_active());
        if (setjmp(*frame_jump(inner)) == 0)
            fail_with("divizon", 3);
        else
            inner_caught = 1;
        __kriol_spia_pop();

        CHECK(!__kriol_spia_active());
        __kriol_sempri_leave(previous);
        CHECK(__kriol_spia_active());
        fail_with("lansa", 4);
    } else {
        outer_caught = 1;
        CHECK(__kriol_spia_line() == 4);
    }
    __kriol_spia_pop();

    CHECK(inner_caught);
    CHECK(outer_caught);
    CHECK(!__kriol_spia_active());
}

static void nested_sempri_restore_their_floor(void) {
    SPIA_STORAGE(outer_storage);
    KriolSpiaFrame* outer = __kriol_spia_push(outer_storage);
    void* first = __kriol_sempri_enter();
    SPIA_STORAGE(middle_storage);
    KriolSpiaFrame* middle = __kriol_spia_push(middle_storage);
    CHECK(__kriol_spia_active());
    void* second = __kriol_sempri_enter();
    CHECK(!__kriol_spia_active());
    __kriol_sempri_leave(second);
    CHECK(__kriol_spia_active());
    __kriol_spia_pop();
    CHECK(!__kriol_spia_active());
    __kriol_sempri_leave(first);
    CHECK(__kriol_spia_active());
    __kriol_spia_pop();
    CHECK(!__kriol_spia_active());
    (void)outer;
    (void)middle;
}

static void expect_check_kind(void (*trigger)(void), const char* kind, const char* message, int32_t line) {
    volatile int caught = 0;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0) {
        trigger();
    } else {
        caught = 1;
        CHECK(strcmp(__kriol_spia_kind(), kind) == 0);
        CHECK(strcmp(__kriol_spia_message(), message) == 0);
        CHECK(strcmp(__kriol_spia_file(), line == 0 ? "" : "modulu.kriol") == 0);
        CHECK(__kriol_spia_line() == line);
    }
    CHECK(caught);
    __kriol_spia_pop();
}

static void trigger_div(void) { __kriol_check_div(1, 0, 64, at(3)); }
static void trigger_overflow(void) { __kriol_check_div(INT64_MIN, -1, 64, at(4)); }
static void trigger_fdiv(void) { __kriol_check_fdiv(0.0, at(5)); }
static void trigger_bounds(void) { __kriol_check_bounds(5, 3, at(4)); }
static void trigger_assert(void) { __kriol_assert(0, at(2)); }
static void trigger_fail_at(void) { __kriol_fail_at("paniku", "boom", at(9)); }
static void trigger_raise(void) { __kriol_raise("falhou", "lansa", "modulu.kriol", 11, at(12)); }
static void trigger_zeroed_erru(void) { __kriol_raise(NULL, NULL, NULL, 0, at(6)); }

static void runtime_checks_throw_with_their_kind(void) {
    expect_check_kind(trigger_div, "divizon", "divisão por zero", 3);
    expect_check_kind(trigger_overflow, "divizon", "o resultado da divisão não cabe no tipo do número inteiro", 4);
    expect_check_kind(trigger_fdiv, "divizon", "divisão por zero", 5);
    expect_check_kind(trigger_bounds, "indisi", "o índice 5 está fora do array, que vai de 0 a 2", 4);
    expect_check_kind(trigger_assert, "konfirma", "a condição de konfirma é falsa", 2);
    expect_check_kind(trigger_fail_at, "paniku", "boom", 9);
    expect_check_kind(trigger_raise, "lansa", "falhou", 11);
    expect_check_kind(trigger_zeroed_erru, "lansa", "", 0);
    CHECK(!__kriol_spia_active());
}

typedef struct {
    int status;
    char stderr_text[256];
} ChildResult;

static ChildResult run_child(void (*body)(const char*), const char* kind) {
    ChildResult result = {-1, ""};
    int fds[2];
    CHECK(pipe(fds) == 0);
    fflush(NULL);
    pid_t pid = fork();
    CHECK(pid >= 0);
    if (pid == 0) {
        close(fds[0]);
        dup2(fds[1], STDERR_FILENO);
        body(kind);
        _exit(99);
    }
    close(fds[1]);
    size_t used = 0;
    ssize_t got;
    while (used < sizeof result.stderr_text - 1 &&
           (got = read(fds[0], result.stderr_text + used, sizeof result.stderr_text - 1 - used)) > 0)
        used += (size_t)got;
    close(fds[0]);
    int status = 0;
    CHECK(waitpid(pid, &status, 0) == pid);
    result.status = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    return result;
}

static void child_exit_out_of_range(const char* kind) {
    (void)kind;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0)
        __kriol_exit(300, 1, at(1));
    _exit(99);
}

static void child_panic(const char* kind) {
    (void)kind;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0)
        __kriol_panic("x");
    _exit(99);
}

static void child_raise_without_handler(const char* kind) {
    __kriol_raise("falhou", kind, "origem.kriol", 11, at(12));
}

static void child_raise_zeroed_erru(const char* kind) {
    (void)kind;
    __kriol_raise(NULL, NULL, NULL, 0, at(6));
}

static void child_fail_in_sempri(const char* kind) {
    (void)kind;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0) {
        __kriol_sempri_enter();
        __kriol_fail_at("divizon", "divisão por zero", at(8));
    }
    _exit(99);
}

static void child_raise_in_sempri(const char* kind) {
    (void)kind;
    SPIA_STORAGE(frame_storage);
    KriolSpiaFrame* frame = __kriol_spia_push(frame_storage);
    if (setjmp(*frame_jump(frame)) == 0) {
        __kriol_sempri_enter();
        __kriol_raise("falhou", "lansa", "origem.kriol", 11, at(12));
    }
    _exit(99);
}

static void expect_child(void (*body)(const char*), const char* kind, const char* expected_stderr) {
    ChildResult result = run_child(body, kind);
    CHECK(result.status == 1);
    CHECK(strcmp(result.stderr_text, expected_stderr) == 0);
}

static void uncatchable_errors_still_terminate(void) {
    expect_child(child_exit_out_of_range, "",
                 "modulu.kriol:1: erro de execução: o código de saída de 'sai' tem de estar entre 0 e 255, mas é 300\n");
    expect_child(child_panic, "", "kriol: erro de execução: x\n");
}

static void errors_in_a_sempri_terminate(void) {
    expect_child(child_fail_in_sempri, "", "modulu.kriol:8: erro de execução: divisão por zero\n");
    expect_child(child_raise_in_sempri, "", "modulu.kriol:12: erro não tratado: falhou\n");
}

static void raise_without_a_handler_reports_by_kind(void) {
    const char* runtime_kinds[] = {"divizon", "indisi", "konfirma", "paniku"};
    for (size_t i = 0; i < sizeof runtime_kinds / sizeof *runtime_kinds; ++i)
        expect_child(child_raise_without_handler, runtime_kinds[i], "origem.kriol:11: erro de execução: falhou\n");

    const char* value_kinds[] = {"lansa", "konverti", "toma"};
    for (size_t i = 0; i < sizeof value_kinds / sizeof *value_kinds; ++i)
        expect_child(child_raise_without_handler, value_kinds[i], "modulu.kriol:12: erro não tratado: falhou\n");

    expect_child(child_raise_runtime_error_without_a_file, "paniku", "kriol: erro de execução: falhou\n");
    expect_child(child_raise_zeroed_erru, "", "modulu.kriol:6: erro não tratado: \n");
}

int main(void) {
    __kriol_gc_init();
    frames_live_in_the_callers_storage();
    catches_a_throw_from_a_deeper_call();
    nested_throw_reaches_the_inner_frame();
    message_built_on_the_stack_survives_the_jump();
    kind_freed_after_the_throw_survives_the_jump();
    repeated_throws_into_one_frame_keep_the_latest_error();
    runtime_checks_throw_with_their_kind();
    a_caught_error_keeps_its_origin_and_its_call();
    sempri_hides_the_enclosing_frames();
    nested_sempri_restore_their_floor();
    uncatchable_errors_still_terminate();
    errors_in_a_sempri_terminate();
    raise_without_a_handler_reports_by_kind();
    return 0;
}
