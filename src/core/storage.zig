const std = @import("std");
const core = @import("root.zig");

const assert = std.debug.assert;
const expect = std.testing.expect;
const print = std.fmt.comptimePrint;

pub fn Struct(comptime T: type, comptime I: type) type {
    assert(@typeInfo(I) == .int);
    assert((I != u0) and (@sizeOf(T) > 0));
    assert(@typeInfo(I).int.signedness == .unsigned);

    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        pub const Index = I;
        pub const Field = std.meta.FieldEnum(T);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |i| i,
            else => @compileError(print("'{}' is not a struct", .{T})),
        };

        const len = len: {
            var size = sizeOf(0);
            for (1..info.field_names.len) |i| {
                size += sizeOf(i);
            }

            break :len (size * capacity);
        };

        const offsets = offsets: {
            var field_offsets: [info.field_names.len]usize = @splat(0);
            for (1..field_offsets.len) |i| {
                field_offsets[i] = field_offsets[i - 1] + (sizeOf(i - 1) * capacity);
            }

            break :offsets field_offsets;
        };

        const alignment = alignment: {
            var max_alignment = alignOf(0);
            for (1..info.field_names.len) |i| {
                max_alignment = @max(max_alignment, alignOf(i));
            }

            break :alignment max_alignment;
        };

        pub const capacity = std.math.maxInt(Index) + 1;

        bytes: [len]u8 align(alignment) = @splat(0),

        fn offsetOf(comptime field: Field) usize {
            return offsets[@backingInt(field)];
        }

        fn sizeOf(comptime field_index: usize) usize {
            return @sizeOf(info.field_types[field_index]);
        }

        fn alignOf(comptime field_index: usize) usize {
            return (info.field_attrs[field_index].@"align" orelse @alignOf(info.field_types[field_index]));
        }

        pub inline fn init(storage: *Self) void {
            @memset(&storage.bytes, 0);
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else items: {
                const ptr: [*]const F = @ptrCast(@alignCast(&storage.bytes[offsetOf(field)]));
                break :items ptr[0..capacity];
            };
        }

        pub inline fn fields(storage: *Self, comptime field: Field) []FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else fields: {
                const ptr: [*]F = @ptrCast(@alignCast(&storage.bytes[offsetOf(field)]));
                break :fields ptr[0..capacity];
            };
        }

        pub fn get(storage: Self, index: Index) T {
            var result: T = undefined;
            inline for (info.field_names) |name| {
                @field(result, name) = storage.items(@field(Field, name))[index];
            }

            return result;
        }

        pub fn set(storage: *Self, index: Index, value: T) void {
            inline for (info.field_names) |name| {
                storage.fields(@field(Field, name))[index] = @field(value, name);
            }
        }

        pub fn swap(storage: *Self, a: Index, b: Index) void {
            inline for (info.field_names) |name| {
                const its = storage.fields(@field(Field, name));
                std.mem.swap(@FieldType(T, name), &its[a], &its[b]);
            }
        }
    };
}

test Struct {
    const Storage = Struct(struct { size: usize, offset: usize, handle: u32 }, u6);
    comptime assert(Storage.capacity == 64);

    var storage = Storage{};
    for (storage.items(.size), storage.items(.offset), storage.items(.handle)) |size, offset, handle| {
        try expect(size == 0);
        try expect(offset == 0);
        try expect(handle == 0);
    }
}

pub fn Tracking(comptime T: type, comptime bits: u16) type {
    assert((bits > 0) and (@sizeOf(T) > 0));

    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        const Storage = Struct(core.meta.Inject(T, .{
            .type = i8,
            .layout = .auto,
            .args = .{ .@"struct" = .{} },
            .name = generation_field_name,
        }), @Int(.unsigned, bits));
        const Generation = packed struct(i8) { current: u7, active: bool };

        pub const Field = std.meta.FieldEnum(T);
        pub const Indexer = packed struct(@Int(.unsigned, bits + 7)) { generation: u7, index: Storage.Index };

        const info = switch (@typeInfo(T)) {
            .@"struct" => |i| i,
            else => @compileError(print("'{}' is not a struct", .{T})),
        };

        const generation_field = @field(Storage.Field, generation_field_name);
        const generation_field_name = print("generation_{}_{}", .{ T, @sizeOf(T) });

        pub const capacity = Storage.capacity;

        raw: Storage = .{},

        pub inline fn init(storage: *Self) void {
            storage.raw.init();
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            return storage.raw.items(@field(Storage.Field, @tagName(field)));
        }

        pub inline fn fields(storage: *Self, comptime field: Field) []FieldType(field) {
            return storage.raw.fields(@field(Storage.Field, @tagName(field)));
        }

        pub fn bitmap(storage: Self) @Int(.unsigned, capacity) {
            const Vec = @Vector(capacity, i8);
            const vector: Vec = storage.raw.items(generation_field)[0..capacity].*;
            return @bitCast(vector < @as(Vec, @splat(0)));
        }

        inline fn getGeneration(storage: Self, index: Storage.Index) Generation {
            return @fromBackingInt(@atomicLoad(i8, &storage.raw.items(generation_field)[index], .acquire));
        }

        pub inline fn active(storage: Self, index: Storage.Index) bool {
            return storage.getGeneration(index).active;
        }

        pub fn valid(storage: Self, indexer: Indexer) bool {
            const generation = storage.getGeneration(indexer.index);
            return (generation.active and (generation.current == indexer.generation));
        }

        pub fn activate(storage: *Self, indexer: Indexer) ?Indexer {
            const ptr = &storage.raw.fields(generation_field)[indexer.index];
            const expected = Generation{ .active = false, .current = indexer.generation };
            const new = Generation{ .active = true, .current = indexer.generation +% 1 };

            return if (@cmpxchgStrong(
                i8,
                ptr,
                @backingInt(expected),
                @backingInt(new),
                .acq_rel,
                .monotonic,
            ) == null) .{ .index = indexer.index, .generation = new.current } else null;
        }

        pub fn deactivate(storage: *Self, indexer: Indexer) bool {
            const ptr = &storage.raw.fields(generation_field)[indexer.index];
            const expected = Generation{ .active = true, .current = indexer.generation };
            const new = Generation{ .active = false, .current = indexer.generation };

            return (@cmpxchgStrong(
                i8,
                ptr,
                @backingInt(expected),
                @backingInt(new),
                .acq_rel,
                .monotonic,
            ) == null);
        }

        pub fn insert(storage: *Self, index: Storage.Index, value: T) Indexer {
            storage.set(index, value);
            return .{ .index = index, .generation = storage.getGeneration(index).current };
        }

        pub fn get(storage: Self, index: Storage.Index) T {
            var result: T = undefined;
            inline for (info.field_names) |name| {
                @field(result, name) = storage.raw.items(@field(Storage.Field, name))[index];
            }

            return result;
        }

        pub fn set(storage: *Self, index: Storage.Index, value: T) void {
            inline for (info.field_names) |name| {
                storage.raw.fields(@field(Storage.Field, name))[index] = @field(value, name);
            }
        }

        pub fn swap(storage: *Self, a: Storage.Index, b: Storage.Index) void {
            inline for (info.field_names) |name| {
                const its = storage.raw.fields(@field(Storage.Field, name));
                std.mem.swap(@FieldType(T, name), &its[a], &its[b]);
            }
        }
    };
}

test Tracking {
    const Storage = Tracking(struct { size: usize, offset: usize, handle: u32 }, 6);
    comptime assert(Storage.capacity == 64);

    var storage = Storage{};
    for (storage.items(.size), storage.items(.offset), storage.items(.handle)) |size, offset, handle| {
        try expect(size == 0);
        try expect(offset == 0);
        try expect(handle == 0);
    }
}
