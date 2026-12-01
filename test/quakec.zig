//! Behavior test harness for the QuakeC backend.

const std = @import("std");

/// A named global value. `val` is a string instead of an f32
/// to avoid needlessly converting to and from strings/floats.
/// Take care that values are not affected by precision loss
/// during parsing!
const Value = struct { name: []const u8, val: []const u8 };

inline fn v(name: []const u8, val: []const u8) Value {
    return .{ .name = name, .val = val };
}

const Case = struct {
    inputs: []const Value = &.{},
    expects: []const Value,
};

const CaseSet = struct {
    name: []const u8,
    source: []const u8,
    cases: []const Case,
    disabled: bool = false,
    /// True if the compile is expected to fail. The case asserts the exit code and
    /// (optionally) an error-message substring. No runner steps are registered.
    expect_compile_error: bool = false,
    error_substring: ?[]const u8 = null,
    // @Todo expect_panic for runtime vm panics
};

/// Behavior test cases.
pub const case_sets = [_]CaseSet{
    // ---------------------------------------------------------------- arithmetic
    // Ports of the f32-applicable arithmetic tests from test/behavior/floatop.zig
    // and test/behavior/math.zig. math.zig's integer tests are recorded in the
    // group @Todo below; floatop.zig's math-function tests likewise.
    .{
        // Port of test "add f32/f64" (f32 half) from test/behavior/floatop.zig
        // (input globals keep the operands runtime-known; the f64/f16/f80/f128
        // variants are excluded - single float type).
        .name = "add-f32",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = in_a + in_b;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "1.25"), v("in_b", "2.75") }, .expects = &.{v("out", "4")} },
        },
    },
    .{
        // Port of test "sub f32/f64" (f32 half) from test/behavior/floatop.zig.
        .name = "sub-f32",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = in_a - in_b;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "1.25"), v("in_b", "2.75") }, .expects = &.{v("out", "-1.5")} },
        },
    },
    .{
        // Port of test "mul f32/f64" (f32 half) from test/behavior/floatop.zig.
        .name = "mul-f32",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = in_a * in_b;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "1.25"), v("in_b", "2.75") }, .expects = &.{v("out", "3.4375")} },
        },
    },
    .{
        // Port of the f32 plain-division half of test "division" from
        // test/behavior/math.zig (generic div helper flattened; expect -> out
        // global; runtime inputs keep the lowering unfolded).
        .name = "div-f32",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = in_a / in_b;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "1"), v("in_b", "2") }, .expects = &.{v("out", "0.5")} },
            .{ .inputs = &.{ v("in_a", "55"), v("in_b", "11") }, .expects = &.{v("out", "5")} },
            .{ .inputs = &.{ v("in_a", "-55"), v("in_b", "11") }, .expects = &.{v("out", "-5")} },
            .{ .inputs = &.{ v("in_a", "0"), v("in_b", "2") }, .expects = &.{v("out", "0")} },
        },
    },
    .{
        // Port of test "float equality" from test/behavior/math.zig
        // (f64 -> f32; expect -> out global).
        .name = "float-equality",
        .source =
        \\var in_x: f32 = 0;
        \\var out: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const y = in_x + 1.0;
        \\    const y2 = in_x + 1.0;
        \\    out = y == y2;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_x", "0.012")}, .expects = &.{v("out", "1")} },
        },
    },
    .{
        // Port of test "assignment operators" from test/behavior/math.zig,
        // limited to the operators shared with f32 (+= -= *= /=); the int-only
        // operators are recorded in the group @Todo below.
        .name = "assignment-operators",
        .source =
        \\var in_i: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var i = in_i;
        \\    i += 5;
        \\    i -= 2;
        \\    i *= 20;
        \\    i /= 3;
        \\    out = i;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_i", "0")}, .expects = &.{v("out", "20")} },
        },
    },
    .{
        // Port of test "neg f32/f64" (f32 half) from test/behavior/floatop.zig
        // (runtime inputs keep the negation lowered; the subnormal
        // signed-zero and nan-signbit halves need std-free signbit checks -
        // see the @Todo below).
        .name = "neg-f32",
        .source =
        \\var in_a: f32 = 0;
        \\var out_neg: f32 = 0;
        \\var out_dneg: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_neg = -in_a;
        \\    out_dneg = -(-in_a);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "4")}, .expects = &.{ v("out_neg", "-4"), v("out_dneg", "4") } },
            .{ .inputs = &.{v("in_a", "-4")}, .expects = &.{ v("out_neg", "4"), v("out_dneg", "-4") } },
            .{ .inputs = &.{v("in_a", "2.5")}, .expects = &.{ v("out_neg", "-2.5"), v("out_dneg", "2.5") } },
            .{ .inputs = &.{v("in_a", "inf")}, .expects = &.{ v("out_neg", "-inf"), v("out_dneg", "inf") } },
            .{ .inputs = &.{v("in_a", "-inf")}, .expects = &.{ v("out_neg", "inf"), v("out_dneg", "-inf") } },
        },
    },
    // @Todo test/behavior/floatop.zig:"neg f32/f64" - subnormal/signed-zero and nan-signbit halves need std-free signbit checks; normals/inf halves ported above.

    // @Note math.zig's integer tests exercise integer semantics (wrapping,
    // overflow, shifts, bit ops), not float-applicable numeric operations, so
    // they are not ported as f32. Blocked on integer support, which caps at
    // 24 unsigned / 25 signed bits - tests written against wider types are
    // not listed.
    // @Todo test/behavior/math.zig:"three expr in a row" - int/bit parts.
    // @Todo test/behavior/math.zig:"assignment operators" - int operators (%= <<= >>= &= ^= |=) on u32; needs narrowing to sub-25-bit types; f32 subset ported above.
    // @Todo test/behavior/math.zig:"xor"
    // @Todo test/behavior/math.zig:"binary not" - u0/u1/u5/u16/i1/i5 cases.
    // @Todo test/behavior/math.zig:"@clz small"
    // @Todo test/behavior/math.zig:"@ctz small"
    // @Todo test/behavior/math.zig:"unsigned negation wrapping"
    // @Todo test/behavior/math.zig:"signed negation wrapping"
    // @Todo test/behavior/math.zig:"negation wrapping"
    // @Todo test/behavior/math.zig:"@addWithOverflow" - u8 cases.
    // @Todo test/behavior/math.zig:"basic @mulWithOverflow" - u8/i8 cases.
    // @Todo test/behavior/math.zig:"@subWithOverflow" - u8/u16 cases.
    // @Todo test/behavior/math.zig:"@shlWithOverflow" - u4/i9/u16 cases.
    // @Todo test/behavior/math.zig:"small int addition"
    // @Todo test/behavior/math.zig:"bit shift a u1"
    // @Todo test/behavior/math.zig:"truncating shift right"
    // @Todo test/behavior/math.zig:"truncating shift left"
    // @Todo test/behavior/math.zig:"exact shift left"
    // @Todo test/behavior/math.zig:"exact shift right"
    // @Todo test/behavior/math.zig:"shift left/right on u0 operand"
    // @Todo test/behavior/math.zig:"overflow arithmetic with u0 values"
    // @Todo test/behavior/math.zig:"umax wrapped squaring" - u4/u8/u12/u16/u24 cases.

    // @Note floatop.zig's math-function tests are blocked on the QuakeC
    // runtime module's builtin lowering. f16/f80/f128/c_longdouble
    // variants are not listed (single float type).
    // @Todo test/behavior/floatop.zig:"@sqrt f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@sin f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@cos f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@tan f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@exp f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@exp2 f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@log f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@log2 f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@log10 f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@abs f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@floor f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@ceil f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"@trunc f32/f64" - f32 half.
    // @Todo test/behavior/math.zig:"@round f32/f64" - f32 half.
    // @Todo test/behavior/floatop.zig:"result location forwarded through unary float builtins"

    // @Note math.zig's float division/remainder variants need rem/mod/div_*
    // AIR lowering, expressible via the runtime module's floor/ceil/trunc;
    // plain f32 division is ported above.
    // @Todo test/behavior/math.zig:"division" - @divExact/@divFloor/@divCeil/@divTrunc f32 halves.
    // @Todo test/behavior/math.zig:"remainder division" - f32 half.
    // @Todo test/behavior/math.zig:"float remainder division using @rem" - f32 half.
    // @Todo test/behavior/math.zig:"float modulo division using @mod" - f32 half.

    // @Note vector tests are blocked on @Vector(3, f32) support; the
    // math-builtin ones additionally need the runtime module.
    // @Todo test/behavior/floatop.zig:"vector cmp f32"
    // @Todo test/behavior/floatop.zig:"@sqrt with vectors"
    // @Todo test/behavior/floatop.zig:"@sin with vectors"
    // @Todo test/behavior/floatop.zig:"@cos with vectors"
    // @Todo test/behavior/floatop.zig:"@tan with vectors"
    // @Todo test/behavior/floatop.zig:"@exp with vectors"
    // @Todo test/behavior/floatop.zig:"@exp2 with @vectors"
    // @Todo test/behavior/floatop.zig:"@log with @vectors"
    // @Todo test/behavior/floatop.zig:"@log2 with vectors"
    // @Todo test/behavior/floatop.zig:"@log10 with vectors"
    // @Todo test/behavior/floatop.zig:"@abs with vectors"
    // @Todo test/behavior/floatop.zig:"@floor with vectors"
    // @Todo test/behavior/floatop.zig:"@ceil with vectors"
    // @Todo test/behavior/floatop.zig:"@trunc with vectors"

    // ---------------------------------------------------------------- branching
    // If/else-if chain and if-expression lowering, comptime-folded prongs,
    // and labeled block breaks; ports of the applicable tests from
    // test/behavior/if.zig.
    .{
        // Port of test "if statements" from test/behavior/if.zig (i32 -> f32;
        // params -> input globals; the unreachable prongs trap when hit, so
        // out_reached proves both callees took their intended branches).
        .name = "if-statements",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var in_c: f32 = 0;
        \\var in_d: f32 = 0;
        \\var in_e: f32 = 0;
        \\var out_reached: bool = false;
        \\
        \\fn shouldBeEqual(a: f32, b: f32) void {
        \\    if (a != b) {
        \\        unreachable;
        \\    } else {
        \\        return;
        \\    }
        \\}
        \\
        \\fn firstEqlThird(a: f32, b: f32, c: f32) void {
        \\    if (a == b) {
        \\        unreachable;
        \\    } else if (b == c) {
        \\        unreachable;
        \\    } else if (a == c) {
        \\        return;
        \\    } else {
        \\        unreachable;
        \\    }
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    shouldBeEqual(in_a, in_b);
        \\    firstEqlThird(in_c, in_d, in_e);
        \\    out_reached = true;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "1"), v("in_b", "1"), v("in_c", "2"), v("in_d", "1"), v("in_e", "2") }, .expects = &.{v("out_reached", "1")} },
        },
    },
    .{
        // Port of test "else if expression" from test/behavior/if.zig
        // (u8 -> f32; expect -> out global; extra cases cover the remaining
        // prongs, which only fold away when the condition is comptime-known).
        .name = "else-if-expression",
        .source =
        \\var in_c: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\fn elseIfExpressionF(c: f32) f32 {
        \\    if (c == 0) {
        \\        return 0;
        \\    } else if (c == 1) {
        \\        return 1;
        \\    } else {
        \\        return @as(f32, 2);
        \\    }
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = elseIfExpressionF(in_c);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_c", "1")}, .expects = &.{v("out", "1")} },
            .{ .inputs = &.{v("in_c", "0")}, .expects = &.{v("out", "0")} },
            .{ .inputs = &.{v("in_c", "2")}, .expects = &.{v("out", "2")} },
        },
    },
    .{
        // Port of test "if prongs cast to expected type instead of peer type
        // resolution" from test/behavior/if.zig (i32 -> f32; expect -> out
        // globals).
        .name = "if-prongs-cast",
        .source =
        \\var in_f: bool = false;
        \\var out_x: f32 = 0;
        \\var out_y: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var x: f32 = 0;
        \\    x = if (in_f) 1 else 2;
        \\    out_x = x;
        \\
        \\    var b = true;
        \\    _ = &b;
        \\    const y: f32 = if (b) 1 else 2;
        \\    out_y = y;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_f", "0")}, .expects = &.{ v("out_x", "2"), v("out_y", "1") } },
        },
    },
    .{
        // Port of test "if-@as-if chain" from test/behavior/if.zig
        // (u32 -> f32; bool vars -> input globals; expect -> out global).
        .name = "if-as-if-chain",
        .source =
        \\var in_fast: bool = false;
        \\var in_very_fast: bool = false;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const num_frames = if (in_fast)
        \\        @as(f32, if (in_very_fast) 16 else 4)
        \\    else
        \\        1;
        \\    out = num_frames;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_fast", "1"), v("in_very_fast", "0") }, .expects = &.{v("out", "4")} },
            .{ .inputs = &.{ v("in_fast", "1"), v("in_very_fast", "1") }, .expects = &.{v("out", "16")} },
            .{ .inputs = &.{ v("in_fast", "0"), v("in_very_fast", "0") }, .expects = &.{v("out", "1")} },
        },
    },
    .{
        // Port of test "labeled break inside comptime if inside runtime if"
        // from test/behavior/if.zig (i32 -> f32; expect -> out global).
        .name = "labeled-break-in-comptime-if",
        .source =
        \\var in_c: bool = false;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var answer: f32 = 0;
        \\    if (in_c) {
        \\        answer = if (true) blk: {
        \\            break :blk 42;
        \\        };
        \\    }
        \\    out = answer;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_c", "1")}, .expects = &.{v("out", "42")} },
        },
    },
    .{
        // Port of test "labeled break from comptime block inside runtime if"
        // from test/behavior/if.zig (expect -> out global).
        .name = "labeled-break-from-comptime-block",
        .source =
        \\var in_c: bool = false;
        \\var out: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var reached = false;
        \\    blk: {
        \\        if (in_c) {
        \\            comptime break :blk;
        \\        }
        \\        reached = true;
        \\    }
        \\    out = reached;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_c", "1")}, .expects = &.{v("out", "0")} },
        },
    },

    // @Note if.zig tests blocked on optionals/structs/enums support.
    // @Todo test/behavior/if.zig:"if copies its payload"
    // @Todo test/behavior/if.zig:"if peer expressions inferred optional type"
    // @Todo test/behavior/if.zig:"if-else expression with runtime condition result location is inferred optional"
    // @Todo test/behavior/if.zig:"result location with inferred type ends up being pointer to comptime_int"
    // @Todo test/behavior/if.zig:"if value shouldn't be load-elided if used later (structs)"
    // @Todo test/behavior/if.zig:"if value shouldn't be load-elided if used later (optionals)"
    // @Todo test/behavior/if.zig:"const result loc, runtime if cond, else unreachable" - needs enums.

    .{
        // Regression test for block-merge liveness. select() is the repro shape: the
        // outer cond_br's then body holds a nested cond_br whose prongs return,
        // and the fall-through re-reads both inputs, so values killed inside
        // one prong must survive the restore replay for the sibling path and
        // be reclaimed by the enclosing block's death list at the merge.
        // merge_temps() adds the slot-recycling half: t is created before the
        // blocks and last used inside the inner then prong, so its slot must
        // be free for the trailing statement's temps after the block-deaths
        // kill runs.
        .name = "branch-merge-liveness",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var in_c: f32 = 0;
        \\var out_select: f32 = 0;
        \\var out_left: f32 = 0;
        \\var out_right: f32 = 0;
        \\
        \\fn select(x: f32, y: f32) f32 {
        \\    if ((x < 0) != (y < 0))
        \\        return if (x < 0) x else y;
        \\    return if (x < y) x else y;
        \\}
        \\
        \\fn merge_temps(x: f32, y: f32, c: f32) void {
        \\    const t = y * c;
        \\    if (x < y) {
        \\        if (y < c) {
        \\            out_left = t + 1;
        \\        } else {
        \\            out_right = c * 3;
        \\        }
        \\        out_left = out_left + x;
        \\    }
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_select = select(in_a, in_b);
        \\    merge_temps(in_a, in_b, in_c);
        \\}
        ,
        .cases = &.{
            // signs differ -> nested select prongs; then y < c false -> else prong of inner.
            .{ .inputs = &.{ v("in_a", "-2"), v("in_b", "5"), v("in_c", "3") }, .expects = &.{
                v("out_select", "-2"),
                v("out_left", "-2"),
                v("out_right", "9"),
            } },
            // both positive -> fall-through select; inner else prong.
            .{ .inputs = &.{ v("in_a", "1"), v("in_b", "7"), v("in_c", "4") }, .expects = &.{
                v("out_select", "1"),
                v("out_left", "1"),
                v("out_right", "12"),
            } },
            // inner then prong: t's slot reclaimed at the block end, reused by the trailing temps.
            .{ .inputs = &.{ v("in_a", "1"), v("in_b", "7"), v("in_c", "20") }, .expects = &.{
                v("out_select", "1"),
                v("out_left", "142"),
                v("out_right", "0"),
            } },
            // both negative, x > y -> select takes y; outer if false -> block body skipped entirely.
            .{ .inputs = &.{ v("in_a", "-4"), v("in_b", "-9"), v("in_c", "2") }, .expects = &.{
                v("out_select", "-9"),
                v("out_left", "0"),
                v("out_right", "0"),
            } },
            // signs differ, x positive -> select returns y; outer if false again.
            .{ .inputs = &.{ v("in_a", "3"), v("in_b", "-6"), v("in_c", "9") }, .expects = &.{
                v("out_select", "-6"),
                v("out_left", "0"),
                v("out_right", "0"),
            } },
        },
    },

    // ---------------------------------------------------------------- globals
    // File-scope global (nav) storage: dat init values, assignment and
    // roundtrip; port of the applicable test from test/behavior/basic.zig.
    .{
        // Port of test "global variables" from test/behavior/basic.zig
        // (i32 -> f32; the mid-test expects are captured through out globals
        // because the runner observes globals only after main returns).
        .name = "global-variables",
        .source =
        \\const g1: f32 = 1233 + 1;
        \\var g2: f32 = 0;
        \\var out_pre: f32 = 0;
        \\var out_post: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_pre = g2;
        \\    g2 = g1;
        \\    out_post = g2;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_pre", "0"), v("out_post", "1234") } },
        },
    },

    // @Note globals.zig tests blocked on arrays (unplanned), vectors,
    // pointers/structs and function pointers.
    // @Todo test/behavior/globals.zig:"store to global array"
    // @Todo test/behavior/globals.zig:"store to global vector"
    // @Todo test/behavior/globals.zig:"slices pointing at the same address as global array"
    // @Todo test/behavior/globals.zig:"global loads can affect liveness"
    // @Todo test/behavior/globals.zig:"global const can be self-referential"
    // @Todo test/behavior/globals.zig:"global var can be self-referential"
    // @Todo test/behavior/globals.zig:"global const can be indirectly self-referential"
    // @Todo test/behavior/globals.zig:"global var can be indirectly self-referential"
    // @Todo test/behavior/globals.zig:"function pointer field call on global extern struct, conditional on global"
    // @Todo test/behavior/globals.zig:"function pointer field call on global extern struct"

    // ---------------------------------------------------------------- float comparison
    // All six comparison opcodes at exact boundaries and NaN self-(in)equality;
    // ports of the applicable blocks of floatop.zig "cmp f32" and math.zig
    // "NaN comparison".
    .{
        // Port of test "cmp f32" from test/behavior/floatop.zig - the two
        // runtime-known blocks (no-decimal-part and non-zero-decimal-part;
        // the comptime halves fold in the frontend). Suffixes distinguish the
        // second block's comparisons at 1.0/2.0.
        .name = "cmp-f32",
        .source =
        \\var in_x: f32 = 0;
        \\var out_eq: bool = false;
        \\var out_ne: bool = false;
        \\var out_gt: bool = false;
        \\var out_lt: bool = false;
        \\var out_gte: bool = false;
        \\var out_lte: bool = false;
        \\var out_ne_1: bool = false;
        \\var out_ne_2: bool = false;
        \\var out_gt_1: bool = false;
        \\var out_lt_2: bool = false;
        \\var out_gte_1: bool = false;
        \\var out_lte_2: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const x = in_x;
        \\    out_eq = x == 1.0;
        \\    out_ne = x != 0.0;
        \\    out_gt = x > 0.0;
        \\    out_lt = x < 2.0;
        \\    out_gte = x >= 1.0;
        \\    out_lte = x <= 1.0;
        \\    out_ne_1 = x != 1.0;
        \\    out_ne_2 = x != 2.0;
        \\    out_gt_1 = x > 1.0;
        \\    out_lt_2 = x < 2.0;
        \\    out_gte_1 = x >= 1.0;
        \\    out_lte_2 = x <= 2.0;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_x", "1")}, .expects = &.{
                v("out_eq", "1"),   v("out_ne", "1"),   v("out_gt", "1"),   v("out_lt", "1"),   v("out_gte", "1"),   v("out_lte", "1"),
                v("out_ne_1", "0"), v("out_ne_2", "1"), v("out_gt_1", "0"), v("out_lt_2", "1"), v("out_gte_1", "1"), v("out_lte_2", "1"),
            } },
            .{ .inputs = &.{v("in_x", "1.5")}, .expects = &.{
                v("out_ne_1", "1"), v("out_ne_2", "1"), v("out_gt_1", "1"), v("out_lt_2", "1"), v("out_gte_1", "1"), v("out_lte_2", "1"),
            } },
        },
    },
    .{
        // Port of test "NaN comparison" (f32 half) from test/behavior/math.zig
        // (math.nan vars -> one input global used for both operands; expect ->
        // out globals).
        .name = "nan-cmp",
        .source =
        \\var in_nan: f32 = 0;
        \\var out_ne: bool = false;
        \\var out_eq: bool = false;
        \\var out_gt: bool = false;
        \\var out_lt: bool = false;
        \\var out_gte: bool = false;
        \\var out_lte: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const nan1 = in_nan;
        \\    const nan2 = in_nan;
        \\    out_ne = nan1 != nan2;
        \\    out_eq = nan1 == nan2;
        \\    out_gt = nan1 > nan2;
        \\    out_lt = nan1 < nan2;
        \\    out_gte = nan1 >= nan2;
        \\    out_lte = nan1 <= nan2;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_nan", "nan")}, .expects = &.{
                v("out_ne", "1"), v("out_eq", "0"), v("out_gt", "0"), v("out_lt", "0"), v("out_gte", "0"), v("out_lte", "0"),
            } },
        },
    },

    // @Note the edges-array half of floatop's "cmp f32" (the 11-edge matrix
    // over -inf ... inf, incl. +/-floatTrueMin) needs arrays and for loops,
    // which are not yet planned; until it lands the inf/nan/-0
    // ordering coverage of the retired float-inf, float-nan-order and
    // cmp-eq-ne sets has no port.
    // @Todo test/behavior/floatop.zig:"cmp f32" - edges-array half; the two runtime blocks ported above.
    // @Todo test/behavior/nan.zig:"nan memory equality" - needs int<->float @bitCast (bit_cast_safe) and byte comparisons.

    .{
        // Port of test "@max" from test/behavior/maximum_minimum.zig
        // (i32 case dropped; std.math.nan -> input global).
        .name = "max-float",
        .source =
        \\var in_y: f32 = 0;
        \\var in_nan: f32 = 0;
        \\var out_lit: f32 = 0;
        \\var out_nan_left: f32 = 0;
        \\var out_nan_right: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_lit = @max(3.2, in_y);
        \\    out_nan_left = @max(in_nan, in_y);
        \\    out_nan_right = @max(in_y, in_nan);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_y", "0.68"), v("in_nan", "nan") }, .expects = &.{
                v("out_lit", "3.2"),
                v("out_nan_left", "0.68"),
                v("out_nan_right", "0.68"),
            } },
        },
    },
    .{
        // Port of test "@min" from test/behavior/maximum_minimum.zig
        // (i32 case dropped; std.math.nan -> input global).
        .name = "min-float",
        .source =
        \\var in_y: f32 = 0;
        \\var in_nan: f32 = 0;
        \\var out_lit: f32 = 0;
        \\var out_nan_left: f32 = 0;
        \\var out_nan_right: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_lit = @min(3.2, in_y);
        \\    out_nan_left = @min(in_nan, in_y);
        \\    out_nan_right = @min(in_y, in_nan);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_y", "0.68"), v("in_nan", "nan") }, .expects = &.{
                v("out_lit", "0.68"),
                v("out_nan_left", "0.68"),
                v("out_nan_right", "0.68"),
            } },
        },
    },
    .{
        // Port of test "@min/max for floats" from
        // test/behavior/maximum_minimum.zig, f32 slice only (other widths
        // unimplemented); std.math.nan -> input global.
        .name = "minmax-arg-order",
        .source =
        \\var in_x: f32 = 0;
        \\var in_y: f32 = 0;
        \\var out_min1: f32 = 0;
        \\var out_min2: f32 = 0;
        \\var out_max1: f32 = 0;
        \\var out_max2: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_min1 = @min(in_x, in_y);
        \\    out_min2 = @min(in_y, in_x);
        \\    out_max1 = @max(in_x, in_y);
        \\    out_max2 = @max(in_y, in_x);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_x", "-3.14"), v("in_y", "5.27") }, .expects = &.{
                v("out_min1", "-3.14"),
                v("out_min2", "-3.14"),
                v("out_max1", "5.27"),
                v("out_max2", "5.27"),
            } },
        },
    },
    .{
        // Port of test "@min/@max more than two arguments" from
        // test/behavior/maximum_minimum.zig (u32 -> f32; consts -> inputs).
        .name = "minmax-three-args",
        .source =
        \\var in_x: f32 = 0;
        \\var in_y: f32 = 0;
        \\var in_z: f32 = 0;
        \\var out_min: f32 = 0;
        \\var out_max: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_min = @min(in_x, in_y, in_z);
        \\    out_max = @max(in_x, in_y, in_z);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_x", "30"), v("in_y", "10"), v("in_z", "20") }, .expects = &.{
                v("out_min", "10"),
                v("out_max", "30"),
            } },
        },
    },

    // @Note the remaining runtime cases are blocked on unimplemented lowering:
    // the vector tests need @Vector(3, f32), and the signed/unsigned integer
    // tests use widths beyond u24/i25 (i32/u31/u32) that will need
    // re-derivation rather than direct porting.
    // @Todo test/behavior/maximum_minimum.zig:"@max on vectors"
    // @Todo test/behavior/maximum_minimum.zig:"@min for vectors"
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max more than two vector arguments"
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max notices vector bounds" - also needs u16/u64/u32 widths.
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max notices bounds from vector types" - also needs u16/u32/u8 widths.
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max notices bounds from vector types when element of comptime-known vector is undef" - also needs u32/u16 widths.
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max with runtime vectors of signed and unsigned integers of same size" - also needs i32/u32 widths.
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max of signed and unsigned runtime integers" - i32/u31 widths.
    // @Todo test/behavior/maximum_minimum.zig:"@min/@max with runtime signed and unsigned integers of same size" - i32/u32 widths.

    // ------------------------------------------------- kept-migrated sets
    // Sets kept from the original qcrun migration
    .{
        .name = "two-ifs",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const s: f32 = if (in_a > 2) 1 else 2;
        \\    if (in_a > 3) {
        \\        out = s + 10;
        \\    } else {
        \\        out = s + 20;
        \\    }
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "4")}, .expects = &.{v("out", "11")} },
            .{ .inputs = &.{v("in_a", "1")}, .expects = &.{v("out", "22")} },
        },
    },
    .{
        .name = "early-return",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    if (in_a > 0) {
        \\        out = 1;
        \\        return;
        \\    }
        \\    out = 2;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "4")}, .expects = &.{v("out", "1")} },
            .{ .inputs = &.{v("in_a", "0")}, .expects = &.{v("out", "2")} },
        },
    },
    .{
        .name = "both-return",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    if (in_a > 0) {
        \\        out = 1;
        \\        return;
        \\    } else {
        \\        out = 2;
        \\        return;
        \\    }
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "4")}, .expects = &.{v("out", "1")} },
            .{ .inputs = &.{v("in_a", "-1")}, .expects = &.{v("out", "2")} },
        },
    },

    // ---------------------------------------------------------------- loops
    // While loops: condition and continue expressions, else clauses, break,
    // and labeled break/continue; ports of test/behavior/while.zig tests.
    .{
        .name = "while-loop",
        .source =
        \\var sum: f32 = 0;
        \\var i: f32 = 0;
        \\export fn main() callconv(.quakec) void {
        \\    while (i < 5) : (i += 1) {
        \\        sum += i;
        \\    }
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{}, .expects = &.{ v("sum", "10"), v("i", "5") } },
        },
    },
    .{
        // Port of test "while with continue expression" from
        // test/behavior/while.zig (i32 -> f32; expect -> out global).
        .name = "while-continue-expr",
        .source =
        \\var out_sum: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var sum: f32 = 0;
        \\    {
        \\        var i: f32 = 0;
        \\        while (i < 10) : (i += 1) {
        \\            if (i == 5) continue;
        \\            sum += i;
        \\        }
        \\    }
        \\    out_sum = sum;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out_sum", "40")} },
        },
    },
    .{
        // Port of test "while with else" from test/behavior/while.zig
        // (i32 -> f32; expect -> out globals).
        .name = "while-else",
        .source =
        \\var out_sum: f32 = 0;
        \\var out_else: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var sum: f32 = 0;
        \\    var i: f32 = 0;
        \\    var got_else: f32 = 0;
        \\    while (i < 10) : (i += 1) {
        \\        sum += 1;
        \\    } else {
        \\        got_else += 1;
        \\    }
        \\    out_sum = sum;
        \\    out_else = got_else;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_sum", "10"), v("out_else", "1") } },
        },
    },
    .{
        // Port of test "continue and break" from test/behavior/while.zig
        // (i32 -> f32; expect -> out globals; counter global -> local).
        .name = "while-continue-and-break",
        .source =
        \\var out_i: f32 = 0;
        \\var out_counter: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var counter: f32 = 0;
        \\    var i: f32 = 0;
        \\    while (true) {
        \\        counter += 2;
        \\        i += 1;
        \\        if (i < 4) {
        \\            continue;
        \\        }
        \\        break;
        \\    }
        \\    out_i = i;
        \\    out_counter = counter;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_i", "4"), v("out_counter", "8") } },
        },
    },
    .{
        // Port of test "break from outer while loop" from
        // test/behavior/while.zig (a normal return -> out global).
        .name = "while-break-outer",
        .source =
        \\var out: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    outer: while (true) {
        \\        while (true) {
        \\            break :outer;
        \\        }
        \\    }
        \\    out = true;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "1")} },
        },
    },
    .{
        // Port of test "continue outer while loop" from
        // test/behavior/while.zig (usize -> f32; expect -> out global).
        .name = "while-continue-outer",
        .source =
        \\var out_i: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var i: f32 = 0;
        \\    outer: while (i < 10) : (i += 1) {
        \\        while (true) {
        \\            continue :outer;
        \\        }
        \\    }
        \\    out_i = i;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out_i", "10")} },
        },
    },
    .{
        // Port of test "while bool 2 break statements and an else" from
        // test/behavior/while.zig (S.entry params -> input globals;
        // expect -> out global).
        .name = "while-bool-else-result",
        .source =
        \\var in_t: bool = false;
        \\var in_f: bool = false;
        \\var out_ok: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var ok = false;
        \\    ok = while (in_t) {
        \\        if (in_f) break false;
        \\        if (in_t) break true;
        \\    } else false;
        \\    out_ok = ok;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_t", "1"), v("in_f", "0") }, .expects = &.{v("out_ok", "1")} },
        },
    },

    // ---------------------------------------------------------------- booleans
    // Short-circuiting or/and with side-effect-tracking bodies, plus bool
    // literals, comparison and comptime not; ports of test/behavior/bool.zig
    // tests.
    .{
        // Port of testShortCircuit from test/behavior/bool.zig. The hit flags
        // check which bodies ran, out_err marks operands/bodies that must not
        // execute (catches eager evaluation and wrong or/and values).
        // out_and_const additionally covers the comptime-RHS `and` shape of
        // the retired and-const-rhs set (`in_a > 2 and true`), which bool.zig
        // has no test for.
        .name = "short-circuit",
        .source =
        \\var in_f: bool = false;
        \\var in_t: bool = true;
        \\var in_a: f32 = 0;
        \\var out_h1: bool = false;
        \\var out_h2: bool = false;
        \\var out_h3: bool = false;
        \\var out_h4: bool = false;
        \\var out_err: bool = false;
        \\var out_and_const: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var hit_1 = in_f;
        \\    var hit_2 = in_f;
        \\    var hit_3 = in_f;
        \\    var hit_4 = in_f;
        \\
        \\    if (in_t or x: {
        \\        out_err = true;
        \\        break :x in_f;
        \\    }) {
        \\        hit_1 = in_t;
        \\    }
        \\    if (in_f or x: {
        \\        hit_2 = in_t;
        \\        break :x in_f;
        \\    }) {
        \\        out_err = true;
        \\    }
        \\
        \\    if (in_t and x: {
        \\        hit_3 = in_t;
        \\        break :x in_f;
        \\    }) {
        \\        out_err = true;
        \\    }
        \\    if (in_f and x: {
        \\        out_err = true;
        \\        break :x in_f;
        \\    }) {
        \\        out_err = true;
        \\    } else {
        \\        hit_4 = in_t;
        \\    }
        \\
        \\    out_h1 = hit_1;
        \\    out_h2 = hit_2;
        \\    out_h3 = hit_3;
        \\    out_h4 = hit_4;
        \\    out_and_const = in_a > 2 and true;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_f", "0"), v("in_t", "1"), v("in_a", "3") }, .expects = &.{
                v("out_h1", "1"),
                v("out_h2", "1"),
                v("out_h3", "1"),
                v("out_h4", "1"),
                v("out_err", "0"),
                v("out_and_const", "1"),
            } },
            .{ .inputs = &.{ v("in_f", "0"), v("in_t", "1"), v("in_a", "1") }, .expects = &.{
                v("out_h1", "1"),
                v("out_h2", "1"),
                v("out_h3", "1"),
                v("out_h4", "1"),
                v("out_err", "0"),
                v("out_and_const", "0"),
            } },
        },
    },
    .{
        // Port of test "bool literals" from test/behavior/bool.zig (expect ->
        // out globals; both sides fold comptime).
        .name = "bool-literals",
        .source =
        \\var out_t: bool = false;
        \\var out_not_f: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_t = true;
        \\    out_not_f = !false;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_t", "1"), v("out_not_f", "1") } },
        },
    },
    .{
        // Port of test "bool cmp" from test/behavior/bool.zig (params ->
        // input globals; expect -> out global; the original's false case plus
        // the true case).
        .name = "bool-cmp",
        .source =
        \\var in_t: bool = false;
        \\var in_f: bool = false;
        \\var out: bool = false;
        \\
        \\fn testBoolCmp(a: bool, b: bool) bool {
        \\    return a == b;
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = testBoolCmp(in_t, in_f);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_t", "1"), v("in_f", "0") }, .expects = &.{v("out", "0")} },
            .{ .inputs = &.{ v("in_t", "1"), v("in_f", "1") }, .expects = &.{v("out", "1")} },
        },
    },
    .{
        // Port of test "compile time bool not" from test/behavior/bool.zig
        // (expect -> out globals).
        .name = "compile-time-bool-not",
        .source =
        \\const global_f = false;
        \\const global_t = true;
        \\const not_global_f = !global_f;
        \\const not_global_t = !global_t;
        \\var out_f: bool = false;
        \\var out_t: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_f = not_global_f;
        \\    out_t = !not_global_t;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_f", "1"), v("out_t", "1") } },
        },
    },
    .{
        // Port of test "or with noreturn operand" from test/behavior/bool.zig
        // (u32 -> f32; expect -> out global; an eager @panic evaluation would
        // trap before out is set).
        .name = "or-noreturn-operand",
        .source =
        \\var in_a: f32 = 0;
        \\var in_b: f32 = 0;
        \\var out: bool = false;
        \\
        \\const S = struct {
        \\    fn foo(a: f32, b: f32) bool {
        \\        return a == 5 or b == 2 or @panic("oh no");
        \\    }
        \\};
        \\
        \\export fn main() callconv(.quakec) void {
        \\    _ = S.foo(in_a, in_b);
        \\    out = true;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{ v("in_a", "2"), v("in_b", "2") }, .expects = &.{v("out", "1")} },
        },
    },
    // @Todo test/behavior/bool.zig:"cast bool to int" - @intFromBool into u1/u32 - integer semantics; counterpart probe is fail-float-from-int below.

    // @Note the retired bool-not set was the only coverage of the runtime `!`
    // lowering (.not -> not_f); bool.zig has no runtime-! test to port in its
    // place.

    // ---------------------------------------------------------------- functions and calls
    // Function definitions and calls: params, locals, scopes, return values,
    // recursion, and the fn-pointer/tail-call fail probes; ports of
    // test/behavior/fn.zig and test/behavior/call.zig tests (the two
    // recursion sets are written for this backend, see their comments).
    .{
        .disabled = true, // @Todo runtime @bitCast lowers to `bit_cast_safe` in safe builds (unimplemented); ints also banned (u24/i25 cap)
        .name = "bitcast-roundtrip",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const bits: u32 = @bitCast(in_a);
        \\    out = @bitCast(bits);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "4")}, .expects = &.{v("out", "4")} },
            .{ .inputs = &.{v("in_a", "-2")}, .expects = &.{v("out", "-2")} },
        },
    },
    .{
        // Port of test "params" from test/behavior/fn.zig (i32 -> f32; literal args).
        .name = "fn-params",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = add(22, 11);
        \\}
        \\
        \\fn add(a: f32, b: f32) f32 {
        \\    return a + b;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "33")} },
        },
    },
    .{
        // Port of test "assign inline fn to const variable" from
        // test/behavior/fn.zig (out global proves execution continued past
        // the inlined call; the original asserts no error).
        .name = "fn-inline-alias",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const a = inlineFn;
        \\    a();
        \\    out = 1;
        \\}
        \\
        \\inline fn inlineFn() void {
        \\    out = 2;
        \\}
        ,
        .cases = &.{.{ .expects = &.{v("out", "1")} }},
    },
    .{
        // Port of test "local variables" from test/behavior/fn.zig
        // (i32 -> f32; unreachable -> out flag; void fn call).
        .name = "fn-local-vars",
        .source =
        \\var in_b: f32 = 0;
        \\var out_ok: bool = false;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    locVars(in_b);
        \\}
        \\
        \\fn locVars(b: f32) void {
        \\    const a: f32 = 1;
        \\    out_ok = a + b == 3;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_b", "2")}, .expects = &.{v("out_ok", "1")} },
        },
    },
    .{
        // Port of test "mutable local variables" from test/behavior/fn.zig
        // (i32 -> f32; zero checked via the return value).
        .name = "fn-mutable-locals",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = mutLocs();
        \\}
        \\
        \\fn mutLocs() f32 {
        \\    var zero: f32 = 0;
        \\    _ = &zero;
        \\    var i: f32 = 0;
        \\    while (i != 3) {
        \\        i += 1;
        \\    }
        \\    return i - zero;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "3")} },
        },
    },
    .{
        // Port of test "separate block scopes" from test/behavior/fn.zig
        // (i32 -> f32; expect -> globals).
        .name = "fn-block-scopes",
        .source =
        \\var out_inner: f32 = 0;
        \\var out_c: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_c = blockScopes();
        \\}
        \\
        \\fn blockScopes() f32 {
        \\    {
        \\        const no_conflict: f32 = 5;
        \\        out_inner = no_conflict;
        \\    }
        \\
        \\    const c = x: {
        \\        const no_conflict: f32 = 10;
        \\        break :x no_conflict;
        \\    };
        \\    return c;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{ v("out_inner", "5"), v("out_c", "10") } },
        },
    },
    .{
        // Port of test "weird function name" from test/behavior/fn.zig
        // (i32 -> f32; expect -> out global).
        .name = "fn-weird-name",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = @"weird function name"();
        \\}
        \\
        \\fn @"weird function name"() f32 {
        \\    return 1234;
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "1234")} },
        },
    },
    .{
        .name = "fn-recursion-fib",
        .source =
        \\var in_n: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\fn fib(n: f32) f32 {
        \\    if (n < 2) {
        \\        return n;
        \\    }
        \\    return fib(n - 1) + fib(n - 2);
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = fib(in_n);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_n", "10")}, .expects = &.{v("out", "55")} },
            .{ .inputs = &.{v("in_n", "0")}, .expects = &.{v("out", "0")} },
            .{ .inputs = &.{v("in_n", "1")}, .expects = &.{v("out", "1")} },
            .{ .inputs = &.{v("in_n", "15")}, .expects = &.{v("out", "610")} },
        },
    },
    .{
        .name = "fn-mutual-recursion",
        .source =
        \\var in_n: f32 = 0;
        \\var out_even: bool = false;
        \\var out_odd: bool = false;
        \\
        \\fn isEven(n: f32) bool {
        \\    if (n == 0) {
        \\        return true;
        \\    }
        \\    return isOdd(n - 1);
        \\}
        \\
        \\fn isOdd(n: f32) bool {
        \\    if (n == 0) {
        \\        return false;
        \\    }
        \\    return isEven(n - 1);
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_even = isEven(in_n);
        \\    out_odd = isOdd(in_n);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_n", "10")}, .expects = &.{ v("out_even", "1"), v("out_odd", "0") } },
            .{ .inputs = &.{v("in_n", "7")}, .expects = &.{ v("out_even", "0"), v("out_odd", "1") } },
        },
    },
    .{
        // Port of test "function parameter self equality" from
        // test/behavior/fn.zig (u32 -> f32; expect -> out globals;
        // S struct methods -> plain fns). Also proves multi-function
        // linking with 6 callees off one caller.
        .name = "fn-param-self-compare",
        .source =
        \\var in_x: f32 = 0;
        \\var out_eq: bool = false;
        \\var out_ne: bool = false;
        \\var out_lt: bool = false;
        \\var out_le: bool = false;
        \\var out_gt: bool = false;
        \\var out_ge: bool = false;
        \\
        \\const S = struct {
        \\    fn equal(x: f32) bool {
        \\        return x == x;
        \\    }
        \\    fn notEqual(x: f32) bool {
        \\        return x != x;
        \\    }
        \\    fn lessThan(x: f32) bool {
        \\        return x < x;
        \\    }
        \\    fn lessThanOrEqual(x: f32) bool {
        \\        return x <= x;
        \\    }
        \\    fn greaterThan(x: f32) bool {
        \\        return x > x;
        \\    }
        \\    fn greaterThanOrEqual(x: f32) bool {
        \\        return x >= x;
        \\    }
        \\};
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out_eq = S.equal(in_x);
        \\    out_ne = S.notEqual(in_x);
        \\    out_lt = S.lessThan(in_x);
        \\    out_le = S.lessThanOrEqual(in_x);
        \\    out_gt = S.greaterThan(in_x);
        \\    out_ge = S.greaterThanOrEqual(in_x);
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_x", "42")}, .expects = &.{
                v("out_eq", "1"),
                v("out_ne", "0"),
                v("out_lt", "0"),
                v("out_le", "1"),
                v("out_gt", "0"),
                v("out_ge", "1"),
            } },
        },
    },
    .{
        // Port of test "function pointers" from test/behavior/fn.zig, in the
        // shape of a too-many-args call. Fails in the caller before the callee's
        // own params are counted, so the substring is the .call error.
        .name = "fail-too-many-args",
        .expect_compile_error = true,
        .error_substring = "too many arguments",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\fn sum9(a: f32, b: f32, c: f32, d: f32, e: f32, f: f32, g: f32, h: f32, i: f32) f32 {
        \\    return a + b + c + d + e + f + g + h + i;
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = sum9(in_a, in_a, in_a, in_a, in_a, in_a, in_a, in_a, in_a);
        \\}
        ,
        .cases = &.{},
    },
    .{
        // Port of test "void parameters" from test/behavior/fn.zig
        // (i32 -> f32; try/expect -> out global).
        .name = "fn-void-params",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    voidFun(in_a, {}, 2, {});
        \\}
        \\
        \\fn voidFun(a: f32, b: void, c: f32, d: void) void {
        \\    _ = b;
        \\    _ = d;
        \\    out = a + c;
        \\}
        ,
        .cases = &.{
            .{ .inputs = &.{v("in_a", "1")}, .expects = &.{v("out", "3")} },
        },
    },
    .{
        // Port of test "function pointers" from test/behavior/fn.zig, reduced
        // to a single indirect call (the original uses an array of pointers).
        .name = "fail-fn-pointer",
        .expect_compile_error = true,
        .error_substring = "unsupported quakec backend type: *const fn",
        .source =
        \\var out: f32 = 0;
        \\
        \\fn fn1() f32 {
        \\    return 5;
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var f: *const fn () f32 = &fn1;
        \\    _ = &f;
        \\    out = f();
        \\}
        ,
        .cases = &.{.{ .expects = &.{v("out", "5")} }},
    },
    .{
        // Port of test "super basic invocations" from test/behavior/call.zig
        // (i32 -> f32; expect -> out global; comptime halves kept).
        .name = "call-super-basic",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const foo = struct {
        \\        fn foo() f32 {
        \\            return 1234;
        \\        }
        \\    }.foo;
        \\
        \\    out = @call(.auto, foo, .{});
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "1234")} },
        },
    },
    .{
        // Port of test "basic invocations" from test/behavior/call.zig
        // (i32 -> f32; expect -> out globals; comptime block kept except the
        // .always_tail line; the runtime-known fn pointer lines dropped).
        .name = "call-basic",
        .source =
        \\var out_auto: f32 = 0;
        \\var out_no_suspend: f32 = 0;
        \\var out_never_inline: f32 = 0;
        \\var out_never_tail: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const foo = struct {
        \\        fn foo(_: f32) f32 {
        \\            return 1234;
        \\        }
        \\    }.foo;
        \\
        \\    out_auto = @call(.auto, foo, .{1});
        \\    out_no_suspend = @call(.no_suspend, foo, .{2});
        \\    out_never_inline = @call(.never_inline, foo, .{3});
        \\    out_never_tail = @call(.never_tail, foo, .{4});
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{
                v("out_auto", "1234"),
                v("out_no_suspend", "1234"),
                v("out_never_inline", "1234"),
                v("out_never_tail", "1234"),
            } },
        },
    },
    .{
        // Port of test "recursive inline call with comptime known argument"
        // from test/behavior/call.zig (i32 -> f32; expect -> out global).
        .name = "call-inline-recursion",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    const S = struct {
        \\        inline fn foo(x: f32) f32 {
        \\            if (x <= 0) {
        \\                return 0;
        \\            } else {
        \\                return x * 2 + foo(x - 1);
        \\            }
        \\        }
        \\    };
        \\
        \\    out = S.foo(4);
        \\}
        ,
        .cases = &.{
            .{ .expects = &.{v("out", "20")} },
        },
    },
    .{
        // Port of test "forced tail call" from test/behavior/call.zig, as an
        // always_tail error probe (the backend rejects tail calls in Sema).
        .name = "fail-always-tail-call",
        .expect_compile_error = true,
        .error_substring = "does not support tail calls",
        .source =
        \\var out: f32 = 0;
        \\
        \\fn foo() f32 {
        \\    return 42;
        \\}
        \\
        \\fn caller() f32 {
        \\    return @call(.always_tail, foo, .{});
        \\}
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = caller();
        \\}
        ,
        .cases = &.{},
    },

    // ---------------------------------------------------------------- compile-fail probes
    // Probes asserting unsupported types fail loudly at compile time instead
    // of silently mis-lowering.
    .{
        // @Todo flip into a positive probe once @intFromBool/u1 lowers
        // (planned f32-stored integers).
        .name = "fail-float-from-int",
        .expect_compile_error = true,
        .error_substring = "unsupported quakec backend type: u1",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    out = @floatFromInt(@intFromBool(in_a > 2));
        \\}
        ,
        .cases = &.{},
    },
    .{
        // f64 is permanently outside the single-float type system; the
        // positive bitcast probe is bitcast-roundtrip (disabled below).
        .name = "fail-oversize-bitcast",
        .expect_compile_error = true,
        .error_substring = "unsupported quakec backend type: f64",
        .source =
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var x: f64 = @bitCast(@as(u64, 2));
        \\    out = 0;
        \\    _ = &x;
        \\}
        ,
        .cases = &.{},
    },
    .{
        // @Todo flip into a positive @Vector(3, f32) behavior set once
        // vectors are supported.
        .name = "fail-vector-local",
        .expect_compile_error = true,
        .error_substring = "unsupported quakec backend type",
        .source =
        \\var in_a: f32 = 0;
        \\var out: f32 = 0;
        \\
        \\export fn main() callconv(.quakec) void {
        \\    var v: @Vector(2, f32) = .{ in_a, 2 };
        \\    out = 0;
        \\    _ = &v;
        \\}
        ,
        .cases = &.{},
    },
};

pub fn addQuakeCTests(
    b: *std.Build,
    step: *std.Build.Step,
    opts: struct {
        compiler_exe: *std.Build.Step.Compile,
        dev_env: @import("../src/dev.zig").Env,
        test_filters: []const []const u8,
    },
) void {
    if (!(opts.dev_env == .full or opts.dev_env == .quakec)) {
        step.dependOn(&b.addFail("the compiler under testing must have the QuakeC backend enabled").step);
        return;
    }
    if (!@import("tests.zig").isNative(&opts.compiler_exe.root_module.resolved_target.?, &b.graph.host.result)) {
        step.dependOn(&b.addFail("the compiler under testing must be built for the host target").step);
        return;
    }

    const qcvm_mod = b.createModule(.{
        .root_source_file = b.path("lib/compiler/qcvm/qcvm.zig"),
    });
    const runner_exe = b.addExecutable(.{
        .name = "qctest",
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/src/qctest.zig"),
            .target = b.graph.host,
            .imports = &.{
                .{ .name = "qcvm", .module = qcvm_mod },
            },
        }),
    });

    const wf = b.addWriteFiles();
    for (case_sets) |set| {
        if (set.disabled) continue;
        for (opts.test_filters) |filter| {
            if (std.mem.find(u8, set.name, filter) != null) break;
        } else if (opts.test_filters.len > 0) continue; // name does not match any filter

        const src = wf.add(b.fmt("cases/{s}.zig", .{set.name}), set.source);
        const compile = b.addRunArtifact(opts.compiler_exe);
        compile.addArgs(&.{ "build-exe", "-fno-llvm", "-fno-lld", "-target", "quakec-freestanding" });
        // compile.addArgs(&.{ "--debug-log", "codegen" });
        compile.addFileArg(src);
        compile.addArgs(&.{ "--name", set.name });
        const dat = compile.addPrefixedOutputFileArg("-femit-bin=", b.fmt("{s}.dat", .{set.name}));
        if (set.expect_compile_error) {
            compile.expectExitCode(1);
            if (set.error_substring) |sub| compile.expectStdErrMatch(sub);
        } else {
            compile.expectExitCode(0);
        }
        step.dependOn(&compile.step);

        if (set.expect_compile_error) continue;
        for (set.cases, 0..) |case, i| {
            const runcase = b.addRunArtifact(runner_exe);
            runcase.addFileArg(dat);
            if (case.inputs.len > 0) {
                runcase.addArg("--input");
                runcase.addArg(joinValues(b, case.inputs));
            }
            if (case.expects.len > 0) {
                runcase.addArg("--expect");
                runcase.addArg(joinValues(b, case.expects));
            }
            runcase.expectExitCode(0);
            if (set.cases.len > 1)
                runcase.setName(b.fmt("test {s}-{d}", .{ set.name, i }))
            else
                runcase.setName(b.fmt("test {s}", .{set.name}));
            step.dependOn(&runcase.step);
        }
    }
}

fn joinValues(b: *std.Build, values: []const Value) []const u8 {
    var alloc_size: usize = 0;
    for (values) |val| alloc_size += 1 + val.name.len + 1 + val.val.len;

    var buf = std.ArrayList(u8).initCapacity(b.allocator, alloc_size) catch @panic("OOM");
    for (values, 0..) |val, i| {
        if (i > 0) buf.appendSliceAssumeCapacity(",");
        buf.appendSliceAssumeCapacity(val.name);
        buf.appendAssumeCapacity('=');
        buf.appendSliceAssumeCapacity(val.val);
    }
    return buf.items;
}
