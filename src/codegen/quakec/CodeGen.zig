//! QuakeC codegen.
//! This lowers AIR into MIR.

const std = @import("std");
const link = @import("../../link.zig");
const codegen = @import("../../codegen.zig");
const qc_types = @import("types.zig");
const qcvm = @import("qcvm");

const log = std.log.scoped(.codegen);
const assert = std.debug.assert;

const CodeGen = @This();
const Mir = @import("Mir.zig");
const Zcu = @import("../../Zcu.zig");
const Air = @import("../../Air.zig");
const Type = @import("../../Type.zig");
const Value = @import("../../Value.zig");
const InternPool = @import("../../InternPool.zig");

// Value represents a compile-time known value, such as an integer, struct, etc.
// Type represents a compile-time known type, such as u8 (all types are compile-time known).
// Both are actually indexes into InternPool, with the index value being one of the known InternPool.Index tag values.
// I'm not 100% sure how InternPool works, but I think it stores deduplicated Values and Types.
// Note that Values can hold types! E.g. `const c = u8;` is represented by a Value of "u8" of Type "type".
// Specifically, `Value{ .ip_index = .u8_type }` and `Type{ .ip_index = .type_type }`

// Air.Ref.toIndex() returns non-null if the Ref references an Air instruction. Used when working with the result of an instruction.
// Air.Ref.toInterned() returns non-null if the Ref references a value stored in InternPool. Used when working with a constant value.

// NAVs are Named Addressable Values. They may be mutable or constant.
// UAVs are Unnamed Addressable Values. They are all constant.

pub fn legalizeFeatures(_: *const std.Target) ?*const Air.Legalize.Features {
    // @Todo after the implementation here has stabalized, consider what features
    // can be enabled.
    return null;
}

// @Cleanup while our CodeGen is a file struct, it's never actually instantiated anywhere outside
// this file. It matches the style of the other backends, but it's unecessary and I don't like it.

pt: Zcu.PerThread,
func_index: InternPool.Index,
air: *const Air,
liveness: Air.Liveness,

/// Locals are allocated for each parameter. These MUST be the first `num_params` locals emitted in the frame.
// @Todo we could spill extra arguments into dedicated globals and manually generate stmts to copy/access them
// in the function body.
num_params: u8 = 0,

// The plan here is to allocate stack-frame, global, or constant slots when they are accessed by an AIR instruction.
// The terminology used here is in the context of Zig code, i.e.
// locals means stack local variables, globals means global scope variables, immediate means a constant, etc.

/// In-flight results of lowered AIR instructions. This allows us to track the
/// lifetimes of values used during computation and allocate them to the
/// appropriate memory regions. A memory region may be recycled when its value dies.
live_values: std.AutoArrayHashMapUnmanaged(Air.Inst.Index, ValueSlot) = .empty,

/// Used for block and loop instructions
blocks: std.AutoHashMapUnmanaged(Air.Inst.Index, Block) = .empty,

/// Record of how `live_values` are modified when emitting a branch.
/// Use this data to restore the pre-branch state so the peer branch can be emitted correctly.
branch_undo_stack: std.ArrayList(struct {
    inst: Air.Inst.Index,
    slot: ValueSlot,
    slot_kind: Mir.ValueType,
    action: enum { created, killed },
}) = .empty,
branch_depth: usize = 0,

/// List of value slots in the function "stack" frame.
/// @Incomplete vectors are explicitly ignored for now and will require a refactor.
frame: std.ArrayList(Mir.ValueType) = .empty,
free_frame_slots: std.ArrayList(u32) = .empty,

statements: std.ArrayList(Mir.Statement) = .empty,

/// Where the result of a lowered AIR instruction currently lives.
// @Todo typed indices?
const ValueSlot = union(enum) {
    /// Value lives in a recyclable frame slot. Usually produced by intermediate
    /// computations. Index into `frame`.
    temp: u32,
    /// Value is a stack allocated variable and is never recycled.
    /// Index into `frame`.
    local: u32,
};

const Block = struct {
    /// Indices of goto statements in the block body to fixup.
    fixups: std.ArrayList(u32),
    /// Always an index into `frame`.
    result_slot: ?u32,
};

pub fn generate(
    lf: *link.File,
    pt: Zcu.PerThread,
    func_index: InternPool.Index,
    air: *const Air,
    liveness: *const ?Air.Liveness,
) link.Error!Mir {
    assert(lf.tag == .quakec);
    const zcu = pt.zcu;

    var function: CodeGen = .{
        .func_index = func_index,
        .pt = pt,
        .air = air,
        .liveness = liveness.*.?,
    };
    defer function.deinit();

    log.debug("\n{f}\n\nstarting codegen:", .{AirDump{ .cg = &function }});

    try function.genBody(air.getMainBody());

    var mir: Mir = .{
        .statements = &.{}, // assigned after errdefer
        .locals = &.{}, // assigned after errdefer
        .num_params = function.num_params,
    };
    errdefer mir.deinit(zcu.gpa);
    mir.statements = try function.statements.toOwnedSlice(zcu.gpa);
    mir.locals = try zcu.gpa.dupe(Mir.ValueType, function.frame.items);
    return mir;
}

fn deinit(cg: *CodeGen) void {
    const gpa = cg.pt.zcu.gpa;
    cg.statements.deinit(gpa);
    cg.live_values.deinit(gpa);
    {
        var iter = cg.blocks.valueIterator();
        while (iter.next()) |block| block.fixups.deinit(gpa);
        cg.blocks.deinit(gpa);
    }
    cg.branch_undo_stack.deinit(gpa);
    cg.frame.deinit(gpa);
    cg.free_frame_slots.deinit(gpa);
    cg.* = undefined;
}

fn genBody(cg: *CodeGen, body: []const Air.Inst.Index) !void {
    const liveness = cg.liveness;
    const pt = cg.pt;
    const zcu = pt.zcu;
    const ip = &zcu.intern_pool;
    const air = cg.air;

    const air_tags: []const Air.Inst.Tag = air.instructions.items(.tag);
    const air_data: []const Air.Inst.Data = air.instructions.items(.data);
    for (body) |inst_idx| {
        if (liveness.isUnused(inst_idx) and !air.mustLower(inst_idx, &pt.zcu.intern_pool))
            continue;

        // errdefer {
        log.debug("{f}", .{AirDump{ .cg = cg, .inst = inst_idx }});
        // }

        switch (air_tags[@backingInt(inst_idx)]) {
            else => |air_tag| return cg.fail("unimplemented air: {f} {t}", .{ inst_idx, air_tag }),
            .arg => {
                const arg = air_data[@backingInt(inst_idx)].arg;

                if (cg.num_params >= qcvm.Function.MAX_PARAMETERS) return cg.fail(
                    "exceeded maximum number of function parameters (max {d})",
                    .{qcvm.Function.MAX_PARAMETERS},
                );

                const slot = try cg.frameAllocLiveValue(inst_idx, try cg.getQCType(arg.ty), .local);
                assert(slot == cg.num_params); // args must be the first frame slots allocated
                cg.num_params += 1;
            },
            .alloc => {
                const ty = air_data[@backingInt(inst_idx)].ty;
                const qc_ty = try cg.getQCType(ty.childType(pt.zcu));
                _ = try cg.frameAllocLiveValue(inst_idx, qc_ty, .local);
            },
            .dbg_stmt, .dbg_empty_stmt => {}, // ignored, quakec doesn't support debug info
            .dbg_var_ptr, .dbg_var_val, .dbg_arg_inline => {}, // ignored, quakec doesn't support debug info
            // @Todo globaldefs functionally act as debug symbols. Generate them for .dbg_* locals? Or for Debug & ReleaseSafe modes?
            .trap, .breakpoint => {
                // QuakeC has no trap statement, so emit an invalid one instead
                const OpcodeInt = @typeInfo(Mir.Opcode).@"enum".tag_type;
                try cg.statements.append(zcu.gpa, .{
                    .op = @fromBackingInt(std.math.maxInt(OpcodeInt)),
                });
            },
            .store, .store_safe => {
                // I'm assuming that air instruction arguments that use/reference the "result" of previous instructions need to be dereferenced, implying that I need to track those results in CodeGen so they can be used later. That explains the hashmaps and "resolveInst" funcs used in other backends.

                // I can't construct global data here since codegen runs on individual functions. That needs to be handled by the linker. So, I need to generate MIR with enough metadata to reconstruct/allocate globals. That probably means working with the linker to keep global references in sync so they can be resolved at link time. Kinda like relocations.

                const bin_op = air_data[@backingInt(inst_idx)].bin_op;
                const ptr_ty = air.typeOf(bin_op.lhs, ip);
                const ptr_info = ptr_ty.ptrInfo(zcu);

                if (ptr_info.packed_offset.host_size != 0) return cg.fail("QuakeC backend does not support non-ABI-aligned pointers", .{});
                if (bin_op.rhs.toInterned()) |intern| if (ip.isUndef(intern)) continue; // skip store of undefined. If this store is part of a declaration then the linker will ensure the variable is zeroed.

                const rhs = try cg.resolveOperand(bin_op.rhs);
                const lhs = try cg.resolvePtrOperand(bin_op.lhs);
                log.debug("lhs = {t}, rhs = {t}", .{ lhs, rhs });

                try cg.statements.append(zcu.gpa, .{
                    .op = .store_f,
                    .args = .{ rhs, lhs, .void },
                });

                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(bin_op.lhs);
                if (liveness.operandDies(inst_idx, 1)) try cg.killValue(bin_op.rhs);
            },
            .load => {
                // operand is a pointer to a local or global register
                const ty_op = air_data[@backingInt(inst_idx)].ty_op;
                const ptr_ty = air.typeOf(ty_op.operand, ip);
                const ptr_info = ptr_ty.ptrInfo(zcu);
                assert(Type.fromInterned(ptr_info.child).eql(ty_op.ty));

                if (ptr_info.packed_offset.host_size != 0) return cg.fail("QuakeC backend does not support non-ABI-aligned pointers", .{});

                const qc_ty = try cg.getQCType(ty_op.ty);

                const src = try cg.resolvePtrOperand(ty_op.operand);

                if (liveness.isUnused(inst_idx)) {
                    // Unused mustLower load (e.g. volatile): @Todo perform the
                    // read once discard targets are representable (needs a
                    // Mir.Statement.Arg variant resolving to OFS_NULL; note a 3-word
                    // discard must NOT target OFS_NULL, it would clobber
                    // OFS_RETURN). For now emit nothing.
                } else {
                    // Move policy: copy the value into a temp slot so nothing
                    // can clobber the in-flight value before its last use
                    // (e.g. a later store to the source, or a builtin writing
                    // a global).
                    // @UpgradePath alias + materialize-on-hazard removes the move.

                    const slot = try cg.frameAllocLiveValue(inst_idx, qc_ty, .temp);
                    try cg.statements.append(zcu.gpa, .{
                        .op = .store_f,
                        .args = .{ src, .{ .local = slot }, .void },
                    });
                }

                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(ty_op.operand);
            },
            .add, .sub, .mul, .div_float => |op| {
                // Both operands are the same type as the result (float for now).
                // They are either the result of an air instruction or a constant,
                // never pointers.
                const bin_op = air_data[@backingInt(inst_idx)].bin_op;
                const qc_ty = try cg.getQCType(air.typeOf(bin_op.lhs, ip));

                const a = try cg.resolveOperand(bin_op.lhs);
                const b = try cg.resolveOperand(bin_op.rhs);

                // Free dying operands before allocating the result so chained
                // ops (a*b*c) reuse the dying slot. Safe since the VM reads a/b
                // before writing c, so c == a or c == b is fine.
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(bin_op.lhs);
                if (liveness.operandDies(inst_idx, 1)) try cg.killValue(bin_op.rhs);

                const slot = try cg.frameAllocLiveValue(inst_idx, qc_ty, .temp);
                try cg.statements.append(zcu.gpa, .{
                    .op = switch (op) {
                        .add => .add_f,
                        .sub => .sub_f,
                        .mul => .mul_f,
                        .div_float => .div_f,
                        else => unreachable,
                    },
                    .args = .{ a, b, .{ .local = slot } },
                });
            },
            .neg => {
                const un_op = air_data[@backingInt(inst_idx)].un_op;

                // There is no negate qc instruction, so emit -1 * x instead.
                const value_idx = try ip.get(zcu.gpa, zcu.comp.io, pt.tid, .{
                    .float = .{ .ty = .f32_type, .storage = .{ .f32 = -1.0 } },
                });

                const a: Mir.Statement.Arg = .{ .immediate = .fromInterned(value_idx) };
                const b = try cg.resolveOperand(un_op);
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(un_op);

                const slot = try cg.frameAllocLiveValue(inst_idx, .float, .temp);
                try cg.statements.append(zcu.gpa, .{
                    .op = .mul_f,
                    .args = .{ a, b, .{ .local = slot } },
                });
            },
            .cmp_eq, .cmp_neq, .cmp_gt, .cmp_gte, .cmp_lt, .cmp_lte => |op| {
                const bin_op = air_data[@backingInt(inst_idx)].bin_op;

                const a = try cg.resolveOperand(bin_op.lhs);
                const b = try cg.resolveOperand(bin_op.rhs);

                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(bin_op.lhs);
                if (liveness.operandDies(inst_idx, 1)) try cg.killValue(bin_op.rhs);

                const slot = try cg.frameAllocLiveValue(inst_idx, .float, .temp);
                try cg.statements.append(zcu.gpa, .{
                    .op = switch (op) {
                        .cmp_eq => .eq_f,
                        .cmp_neq => .ne_f,
                        .cmp_gt => .gt,
                        .cmp_gte => .ge,
                        .cmp_lt => .lt,
                        .cmp_lte => .le,
                        else => unreachable,
                    },
                    .args = .{ a, b, .{ .local = slot } },
                });
            },
            .min, .max => |op| {
                const bin_op = air_data[@backingInt(inst_idx)].bin_op;

                const a = try cg.resolveOperand(bin_op.lhs);
                const b = try cg.resolveOperand(bin_op.rhs);

                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(bin_op.lhs);
                if (liveness.operandDies(inst_idx, 1)) try cg.killValue(bin_op.rhs);

                // emit quakec_rt min_f/max_f call
                try cg.statements.ensureUnusedCapacity(zcu.gpa, 4);
                cg.statements.appendAssumeCapacity(.{
                    .op = .store_f,
                    .args = .{ a, .{ .special = .arg0 }, .void },
                });
                cg.statements.appendAssumeCapacity(.{
                    .op = .store_f,
                    .args = .{ b, .{ .special = .arg1 }, .void },
                });

                const result_slot = try cg.frameAllocLiveValue(inst_idx, .float, .temp);
                cg.statements.appendAssumeCapacity(.{
                    .op = .call2,
                    .args = .{ .{ .rt_func = switch (op) {
                        .min => .min_f,
                        .max => .max_f,
                        else => unreachable,
                    } }, .void, .void },
                });

                // store the return value in the function's frame
                cg.statements.appendAssumeCapacity(.{
                    .op = .store_f,
                    .args = .{ .{ .special = .@"return" }, .{ .local = result_slot }, .void },
                });
            },
            .not => {
                const ty_op = air_data[@backingInt(inst_idx)].ty_op;
                if (ty_op.ty.toIntern() != .bool_type) return cg.fail("bitwise not is unsupported", .{});

                const src = try cg.resolveOperand(ty_op.operand);
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(ty_op.operand);

                const slot = try cg.frameAllocLiveValue(inst_idx, .float, .temp);
                try cg.statements.append(zcu.gpa, .{
                    .op = .not_f,
                    .args = .{ src, .void, .{ .local = slot } },
                });
            },
            .bit_cast => {
                const ty_op = air_data[@backingInt(inst_idx)].ty_op;
                const wanted_ty = ty_op.ty;
                const wanted_bitsize = wanted_ty.bitSize(zcu);
                if (wanted_bitsize > 32) return cg.fail(
                    "@bitCast()-ing values greater than 32 bits is unsupported (size: {d})",
                    .{wanted_bitsize},
                );

                const qc_ty = try cg.getQCType(wanted_ty);

                // @Todo bitcasts should be a no-op since all lowered types are the same size,
                // but we need to adhere to the live_value semantics which requires a move.
                // Same move policy as .load, save to temp so in-flight value isn't clobbered
                // @UpgradePath alias + materialize-on-hazard removes the move.
                const src = try cg.resolveOperand(ty_op.operand);
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(ty_op.operand);

                const slot = try cg.frameAllocLiveValue(inst_idx, qc_ty, .temp);
                try cg.statements.append(zcu.gpa, .{
                    .op = .store_f,
                    .args = .{ src, .{ .local = slot }, .void },
                });
            },
            .float_from_int => {
                const ty_op = air_data[@backingInt(inst_idx)].ty_op;
                const ty = ty_op.ty.toIntern();
                if (ty != .f32_type) return cg.fail(
                    "only f32s are supported, got {f}",
                    .{Type.fromInterned(ty).fmt(zcu)},
                );

                // @Todo the plan for ints is either to ban them outright (breaking a lot of the language)
                // or require them to be logically representable as f32s (u24 and i25 max). In-bounds int
                // math should work fine, and f32/i25/u24 casts are implicit in >=0.16.0!
                // I like the second option, but until then this is illegal behavior.
                return cg.fail("integers are not implemented yet: {f} {t}", .{ inst_idx, Air.Inst.Tag.float_from_int });
            },
            inline .block, .dbg_inline_block => |op| {
                const block = if (comptime op == .block) air.unwrapBlock(inst_idx) else air.unwrapDbgBlock(inst_idx);

                // The block may have a return value, which is filled by .br instructions in the body
                const block_result_slot: ?u32 = if (!liveness.isUnused(inst_idx) and block.ty.hasRuntimeBits(zcu))
                    try cg.frameAllocLiveValue(inst_idx, try cg.getQCType(block.ty), .temp)
                else
                    null;

                try cg.blocks.putNoClobber(zcu.gpa, inst_idx, .{
                    .fixups = .empty,
                    .result_slot = block_result_slot,
                });
                try cg.genBody(block.body);

                for (cg.liveness.getBlock(inst_idx).deaths) |dead| {
                    // most of these should have already been killed,
                    // but there may be some stragglers.
                    try cg.killValue(dead.toRef());
                }

                // omit jump to block end if it's the last statement in the block
                omit_last_goto: {
                    const last = cg.statements.lastPtr() orelse break :omit_last_goto;
                    if (last.op == .goto and last.args[0].jump_to_stmt == 0) {
                        const block_data = cg.blocks.getPtr(inst_idx).?;
                        const fixup_idx = block_data.fixups.last() orelse break :omit_last_goto;
                        if (&cg.statements.items[fixup_idx] == last) {
                            _ = cg.statements.pop();
                            _ = block_data.fixups.pop();
                        }
                    }
                }

                const block_end = cg.statements.items.len;
                cg.applyBlockJumpFixups(inst_idx, @intCast(block_end));
            },
            .br => {
                const br = air_data[@backingInt(inst_idx)].br;
                const block = cg.blocks.getPtr(br.block_inst).?;

                if (block.result_slot) |frame_slot| {
                    const src = try cg.resolveOperand(br.operand);
                    try cg.statements.append(zcu.gpa, .{
                        .op = .store_f,
                        .args = .{ src, .{ .local = frame_slot }, .void },
                    });
                }
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(br.operand);

                // emit jump to block end
                try cg.emitBlockJump(block);
            },
            .loop => {
                const block = air.unwrapBlock(inst_idx);
                assert(block.ty.isNoReturn(zcu));

                try cg.blocks.putNoClobber(zcu.gpa, inst_idx, .{
                    .fixups = .empty,
                    .result_slot = null,
                });

                const loop_start = cg.statements.items.len;
                try cg.genBody(block.body);
                cg.applyBlockJumpFixups(inst_idx, @intCast(loop_start));
            },
            .repeat => {
                const repeat = air_data[@backingInt(inst_idx)].repeat;
                const block = cg.blocks.getPtr(repeat.loop_inst).?;
                try cg.emitBlockJump(block); // emit jump to loop start
            },
            .cond_br => {
                const cond_br = air.unwrapCondBr(inst_idx);

                // ifnot condition +then_body_len
                // then body
                // goto +else_body_len
                // else body

                const condition = try cg.resolveOperand(cond_br.condition);
                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(cond_br.condition);

                const ifnot_idx = cg.statements.items.len;
                try cg.statements.append(zcu.gpa, .{
                    .op = .ifnot,
                    .args = .{ condition, .{ .jump_to_stmt = 0 }, .void },
                });

                const undo_start = cg.branch_undo_stack.items.len;
                cg.branch_depth += 1;

                const liveness_cond_br = liveness.getCondBr(inst_idx);

                log.debug("<<<<<<<< then_deaths", .{});
                for (liveness_cond_br.then_deaths) |dead_inst| try cg.killValue(dead_inst.toRef());
                log.debug(">>>>>>>> then_deaths_end", .{});
                try cg.genBody(cond_br.then_body); // .br instruction in the body will handle jumping past the other branch
                // fixup the jump offset
                cg.statements.items[ifnot_idx].args[1].jump_to_stmt = @intCast(cg.statements.items.len);

                try cg.restoreLiveValues(undo_start);

                log.debug("<<<<<<<< else_deaths", .{});
                for (liveness_cond_br.else_deaths) |dead_inst| try cg.killValue(dead_inst.toRef());
                log.debug(">>>>>>>> else_deaths_end ", .{});
                try cg.genBody(cond_br.else_body);

                cg.branch_depth -= 1;
                if (cg.branch_depth > 0)
                    try cg.restoreLiveValues(undo_start)
                else
                    cg.branch_undo_stack.shrinkRetainingCapacity(undo_start);
            },
            .call_always_tail => return cg.fail("tail calls are unsupported", .{}),
            .call, .call_never_inline, .call_never_tail => {
                const call = air.unwrapCall(inst_idx);
                // call instruction operand liveness is special and requires iterating a BigTomb
                var operand_dies = cg.liveness.iterateBigTomb(inst_idx);

                const operand = try cg.resolveOperand(call.callee);
                if (operand_dies.feed()) try cg.killValue(call.callee);

                // @Cleanup prefer one way to get the necessary function info
                const func_idx: InternPool.Nav.Index = switch (operand) {
                    .immediate => |val| switch (ip.indexToKey(val.toIntern())) {
                        inline .func, .@"extern" => |key| key.owner_nav,
                        .ptr => |ptr| if (ptr.byte_offset == 0)
                            ptr.base_addr.nav
                        else
                            return cg.fail("unable to lower callee to function index", .{}),
                        else => unreachable,
                    },
                    // a function pointer is really just a u24 index (not backed by f32!)
                    // into the progs.dat function table.
                    else => return cg.fail("@Incomplete function pointers", .{}),
                };

                // ignore non-runtime args
                var runtime_args: std.ArrayList(Air.Inst.Ref) = try .initCapacity(zcu.gpa, call.args.len);
                defer runtime_args.deinit(zcu.gpa);
                for (call.args) |arg| {
                    if (air.typeOf(arg, ip).hasRuntimeBits(zcu)) runtime_args.appendAssumeCapacity(arg);
                }

                const num_args: u16 = @intCast(runtime_args.items.len);
                if (num_args > qcvm.Function.MAX_PARAMETERS) return cg.fail(
                    "unable to lower function call, too many arguments (max {d}, found {d})",
                    .{ qcvm.Function.MAX_PARAMETERS, num_args },
                );
                try cg.statements.ensureUnusedCapacity(zcu.gpa, num_args + 2);

                // store args in special registers
                for (runtime_args.items, 0..) |arg_ref, _arg_idx| {
                    const arg_idx: u8 = @intCast(_arg_idx);

                    const src = try cg.resolveOperand(arg_ref);
                    assert(qc_types.storageSize(qc_types.storageType(air.typeOf(arg_ref, ip), ip).?) == 1); // @Todo handle all QC types
                    const dest: qcvm.SpecialRegisterOffset = @fromBackingInt(
                        @backingInt(qcvm.SpecialRegisterOffset.arg0) + arg_idx * 3,
                    );

                    cg.statements.appendAssumeCapacity(.{
                        .op = .store_f,
                        .args = .{ src, .{ .special = dest }, .void },
                    });
                }

                for (call.args) |arg_ref| {
                    if (operand_dies.feed()) try cg.killValue(arg_ref);
                }

                // if the function is comptime known, pass its Nav
                // @Incomplete if it's a function pointer, just pass the register
                cg.statements.appendAssumeCapacity(.{
                    .op = @fromBackingInt(@backingInt(Mir.Opcode.call0) + num_args),
                    .args = .{ .{ .func = func_idx }, .void, .void },
                });

                const callee_ty = air.typeOf(call.callee, ip);
                const fn_ty = switch (callee_ty.zigTypeTag(zcu)) {
                    .@"fn" => callee_ty,
                    .pointer => callee_ty.childType(zcu),
                    else => unreachable,
                };
                const return_ty = fn_ty.fnReturnType(zcu);
                if (!liveness.isUnused(inst_idx) and return_ty.hasRuntimeBits(zcu)) {
                    // store the return value in the function's frame
                    const return_slot = try cg.frameAllocLiveValue(inst_idx, try cg.getQCType(return_ty), .temp);
                    cg.statements.appendAssumeCapacity(.{
                        .op = .store_f,
                        .args = .{ .{ .special = .@"return" }, .{ .local = return_slot }, .void },
                    });
                }
            },
            .ret, .ret_safe => {
                const un_op = air_data[@backingInt(inst_idx)].un_op;
                const ty = air.typeOf(un_op, ip);

                if (!ty.hasRuntimeBits(zcu)) {
                    try cg.statements.append(zcu.gpa, .{ .op = .done });
                } else {
                    const return_value = try cg.resolveOperand(un_op);
                    try cg.statements.append(zcu.gpa, .{
                        .op = .@"return",
                        .args = .{ return_value, .void, .void },
                    });
                }

                if (liveness.operandDies(inst_idx, 0)) try cg.killValue(un_op);
            },
        }
    }
}

fn getQCType(cg: CodeGen, ty: Type) !Mir.ValueType {
    return qc_types.storageType(ty, &cg.pt.zcu.intern_pool) orelse cg.fail(
        "unsupported quakec backend type: {f}",
        .{ty.fmt(cg.pt.zcu)},
    );
}

fn fail(cg: CodeGen, comptime fmt: []const u8, args: anytype) Zcu.CodegenFailError {
    const zcu = cg.pt.zcu;
    // @Todo show the line we failed on, not just the function
    const func = zcu.funcInfo(cg.func_index);
    return zcu.codegenFail(func.owner_nav, fmt, args);
}

/// Resolves an AIR operand to a MIR statement argument. Instruction results
/// come from `live_values` and constants are interned into `immediates`.
fn resolveOperand(cg: *CodeGen, ref: Air.Inst.Ref) !Mir.Statement.Arg {
    if (ref.toIndex()) |inst_idx| {
        const in_flight = cg.live_values.get(inst_idx) orelse
            return cg.fail("internal error: no live value for %{d}", .{@backingInt(inst_idx)});
        return toStmtArg(in_flight);
    }
    const zcu = cg.pt.zcu;
    const val: Value = .fromInterned(ref.toInterned().?);
    _ = try cg.getQCType(val.typeOf(zcu)); // @Todo handle all QC types
    return .{ .immediate = val };
}

/// Resolves an AIR pointer operand to a MIR statement argument.
/// Returns the slot of the pointee.
fn resolvePtrOperand(cg: *CodeGen, ref: Air.Inst.Ref) !Mir.Statement.Arg {
    if (ref.toIndex()) |inst_idx| {
        const in_flight = cg.live_values.get(inst_idx) orelse
            return cg.fail(
                "internal error: no live value for pointer operand %{d}",
                .{@backingInt(inst_idx)},
            );
        return toStmtArg(in_flight);
    }
    const zcu = cg.pt.zcu;
    const ip = &zcu.intern_pool;
    const ptr_val: Value = .fromInterned(ref.toInterned().?);
    assert(ptr_val.typeOf(zcu).isSinglePointer(zcu)); // @Todo is it possible to lower stores to other pointer types?
    const nav_idx = Value.pointerNav(ptr_val, zcu) orelse
        return cg.fail("@Todo pointer operand does not point to a global", .{});
    _ = try cg.getQCType(.fromInterned(ip.getNav(nav_idx).resolved.?.type)); // @Todo handle all QC types
    return .{ .global = nav_idx };
}

fn toStmtArg(in_flight: ValueSlot) Mir.Statement.Arg {
    return switch (in_flight) {
        .temp => |slot| .{ .local = slot },
        .local => |slot| .{ .local = slot },
    };
}

/// Kills a live value and recycles its slot if it's a temp.
/// Call this only after the operand has been resolved into a statement argument,
/// and the instruction has died as per its Liveness.
///
/// Passing an interned Value or an already killed live value is a no-op.
fn killValue(cg: *CodeGen, operand: Air.Inst.Ref) !void {
    const inst_idx = operand.toIndex() orelse return;
    log.debug("killing value: {f}", .{inst_idx});
    const entry = cg.live_values.fetchSwapRemove(inst_idx) orelse return;
    if (cg.branch_depth > 0) {
        try cg.branch_undo_stack.append(cg.pt.zcu.gpa, .{
            .inst = inst_idx,
            .slot = entry.value,
            .slot_kind = switch (entry.value) {
                .temp, .local => |slot| cg.frame.items[slot],
            },
            .action = .killed,
        });
    }
    switch (entry.value) {
        .temp => |slot| try cg.free_frame_slots.append(cg.pt.zcu.gpa, slot),
        .local => {},
    }
}

fn saveLiveValue(
    cg: *CodeGen,
    inst_idx: Air.Inst.Index,
    slot: ValueSlot,
    kind: Mir.ValueType,
) !void {
    try cg.live_values.putNoClobber(cg.pt.zcu.gpa, inst_idx, slot);
    if (cg.branch_depth > 0)
        try cg.branch_undo_stack.append(cg.pt.zcu.gpa, .{
            .inst = inst_idx,
            .slot = slot,
            .slot_kind = kind,
            .action = .created,
        });
}

fn restoreLiveValues(cg: *CodeGen, undo_start: usize) !void {
    if (undo_start >= cg.branch_undo_stack.items.len) return;
    for (0..cg.branch_undo_stack.items.len - undo_start) |_| {
        const entry = cg.branch_undo_stack.pop().?;

        // Local branch slots are not restored/recycled here, even though they could be.
        // Recycling them would save frame space for other variables outside the branch,
        // but then we could have multiple globaldefs referencing the same memory location,
        // on top of creating another edge case. It's a trade off between simplicity and space savings.

        log.debug("undo {t}: {f}", .{ entry.action, entry.inst });

        // reverse the recorded action
        switch (entry.action) {
            .created => switch (entry.slot) {
                .temp => |slot| {
                    assert(std.meta.eql(cg.live_values.fetchSwapRemove(entry.inst).?.value, entry.slot));
                    assert(cg.frame.items[slot] == entry.slot_kind);
                    try cg.free_frame_slots.append(cg.pt.zcu.gpa, slot);
                },
                .local => {}, // these slots are permanently allocated
            },
            .killed => {
                try cg.live_values.putNoClobber(cg.pt.zcu.gpa, entry.inst, entry.slot);
                switch (entry.slot) {
                    .temp => |slot| {
                        cg.frame.items[slot] = entry.slot_kind;
                        for (cg.free_frame_slots.items, 0..) |free, i| {
                            if (free == slot) {
                                _ = cg.free_frame_slots.swapRemove(i);
                                break;
                            }
                        } else unreachable;
                    },
                    .local => {}, // these slots are permanently allocated
                }
            },
        }
    }
}

const FrameAllocMode = enum { local, temp };
/// Returns a frame slot for a value to live in.
/// If in temp mode: allocates or reuses a recyclable slot for an intermediate value.
/// If in local mode: allocates a permanent slot for a variable, doesn't reuse slots.
/// @Incomplete vectors are explicitly ignored for now and will require a refactor.
fn frameAlloc(cg: *CodeGen, ty: Mir.ValueType, mode: FrameAllocMode) !u32 {
    assert(ty != .vector);
    if (mode == .temp) {
        if (cg.free_frame_slots.pop()) |slot| {
            cg.frame.items[slot] = ty;
            return slot;
        }
    }
    try cg.frame.append(cg.pt.zcu.gpa, ty);
    return @intCast(cg.frame.items.len - 1);
}

/// See `frameAlloc()` and `saveLiveValue()`
fn frameAllocLiveValue(
    cg: *CodeGen,
    inst: Air.Inst.Index,
    ty: Mir.ValueType,
    mode: FrameAllocMode,
) !u32 {
    const slot = try cg.frameAlloc(ty, mode);
    try cg.saveLiveValue(
        inst,
        if (mode == .temp) .{ .temp = slot } else .{ .local = slot },
        ty,
    );
    return slot;
}

fn emitBlockJump(cg: *CodeGen, block: *Block) !void {
    const gpa = cg.pt.zcu.gpa;
    try cg.statements.append(gpa, .{
        .op = .goto,
        .args = .{ .{ .jump_to_stmt = 0 }, .void, .void },
    });
    // record jump offset needs fixup
    try block.fixups.append(gpa, @intCast(cg.statements.items.len - 1));
}

fn applyBlockJumpFixups(
    cg: *CodeGen,
    inst_idx: Air.Inst.Index,
    jump_target_stmt_idx: u32,
) void {
    var block_data = cg.blocks.fetchRemove(inst_idx).?.value;
    defer block_data.fixups.deinit(cg.pt.zcu.gpa);
    for (block_data.fixups.items) |fixup_idx| {
        const stmt = &cg.statements.items[fixup_idx];
        switch (stmt.op) {
            .goto => stmt.args[0].jump_to_stmt = jump_target_stmt_idx,
            else => unreachable,
        }
    }
}

const AirDump = struct {
    cg: *const CodeGen,
    inst: ?Air.Inst.Index = null,
    pub fn format(d: @This(), w: *std.Io.Writer) std.Io.Writer.Error!void {
        if (d.inst) |inst|
            d.cg.air.writeInst(w, inst, d.cg.pt.zcu, d.cg.liveness)
        else
            d.cg.air.write(w, d.cg.pt.zcu, d.cg.liveness) catch {};
    }
};
