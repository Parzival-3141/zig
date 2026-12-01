pub inline fn symbol(comptime func: *const anyopaque, comptime name: []const u8) void {
    @export(func, .{
        .name = name,
        // @Cleanup does linkage/visibility even matter to us?
        .linkage = .weak,
        .visibility = .hidden,
    });
}

comptime {
    symbol(&min_f, "min_f");
    symbol(&max_f, "max_f");
}

fn min_f(x: f32, y: f32) callconv(.quakec) f32 {
    if (isNan(x)) return y;
    if (isNan(y)) return x;
    // handle signed zeroes
    if ((x < 0) != (y < 0))
        return if (x < 0) x else y;
    return if (x < y) x else y;
}

fn max_f(x: f32, y: f32) callconv(.quakec) f32 {
    if (isNan(x)) return y;
    if (isNan(y)) return x;
    // handle signed zeroes
    if ((x < 0) != (y < 0))
        return if (x < 0) y else x;
    return if (x < y) y else x;
}

inline fn isNan(x: anytype) bool {
    return x != x;
}
