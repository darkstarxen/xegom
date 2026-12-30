const std = @import("std");
const core = @import("root.zig");

const assert = std.debug.assert;
const print = std.fmt.comptimePrint;

pub fn Struct(comptime T: type, comptime I: type) type {
    assert(@typeInfo(I) == .int);
    assert((I != u0) and (@sizeOf(T) > 0));

    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        pub const Index = I;
        pub const Field = std.meta.FieldEnum(T);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |struct_info| struct_info,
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

        pub inline fn item(storage: Self, comptime field: Field, index: Index) FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) @as(F, undefined) else storage.items(field)[index];
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else items: {
                const ptr: [*]const F = @ptrCast(@alignCast(&storage.bytes[offsetOf(field)]));
                break :items ptr[0..capacity];
            };
        }

        pub inline fn ptrOf(storage: *Self, comptime field: Field, index: Index) *FieldType(field) {
            comptime assert(@sizeOf(FieldType(field)) > 0);
            return &storage.fields(field)[index];
        }

        pub inline fn assign(storage: *Self, comptime field: Field, index: Index, value: FieldType(field)) void {
            if (@sizeOf(FieldType(field)) > 0) storage.fields(field)[index] = value;
        }

        pub fn swap(storage: *Self, comptime field: Field, index_0: Index, index_1: Index) void {
            const F = FieldType(field);
            if (@sizeOf(F) > 0) {
                const array = storage.fields(field);
                std.mem.swap(F, &array[index_0], &array[index_1]);
            }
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
                @field(result, name) = storage.item(@field(Field, name), index);
            }

            return result;
        }

        pub fn set(storage: *Self, index: Index, value: T) void {
            inline for (info.field_names) |name| {
                storage.assign(@field(Field, name), index, @field(value, name));
            }
        }
    };
}

pub fn Tracking(comptime T: type, comptime bits: u16) type {
    assert((bits > 0) and (@sizeOf(T) > 0));

    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        const Storage = Struct(Item, @Int(.unsigned, bits));
        const Generation = packed struct(i8) { current: u7, active: bool };
        const Indexer = packed struct(Index) { generation: u7, index: Storage.Index };
        const Item = core.meta.Inject(T, .{
            .type = i8,
            .layout = .auto,
            .name = generation_field_name,
            .extras = .{
                .@"struct" = .{ .attrs = .{}, .backing_int = null },
            },
        });

        pub const Field = std.meta.FieldEnum(T);
        pub const Index = @Int(.unsigned, bits + 7);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |struct_info| struct_info,
            else => @compileError(print("'{}' is not a struct", .{T})),
        };

        const generation_field = @field(Storage.Field, generation_field_name);
        const generation_field_name = print("generation_{}_{}", .{ T, @sizeOf(T) });

        pub const capacity = Storage.capacity;

        raw: Storage = .{},

        pub inline fn init(storage: *Self) void {
            storage.raw.init();
        }

        pub inline fn item(storage: Self, comptime field: Field, index: Index) !FieldType(field) {
            const indexer: Indexer = @fromBackingInt(index);
            return if (storage.valid(index))
                storage.raw.item(@field(Storage.Field, @tagName(field)), indexer.index)
            else
                error.IndexOutOfBound;
        }

        pub inline fn ptrOf(storage: *Self, comptime field: Field, index: Index) !*FieldType(field) {
            const indexer: Indexer = @fromBackingInt(index);
            return if (storage.valid(index))
                storage.raw.ptrOf(@field(Storage.Field, @tagName(field)), indexer.index)
            else
                error.IndexOutOfBound;
        }

        pub inline fn assign(storage: *Self, comptime field: Field, index: Index, value: FieldType(field)) !void {
            const indexer: Indexer = @fromBackingInt(index);
            if (!storage.valid(index)) return error.IndexOutOfBound;

            storage.raw.assign(@field(Storage.Field, @tagName(field)), indexer.index, value);
        }

        pub fn bitmap(storage: Self) @Int(.unsigned, capacity) {
            const Vec = @Vector(capacity, i8);
            const vector: Vec = storage.raw.items(generation_field)[0..capacity].*;
            return @bitCast(vector < @as(Vec, @splat(0)));
        }

        inline fn generationOf(storage: Self, index: Storage.Index) Generation {
            return @fromBackingInt(@atomicLoad(i8, &storage.raw.items(generation_field)[index], .acquire));
        }

        pub inline fn active(storage: Self, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            return storage.generationOf(indexer.index).active;
        }

        pub fn valid(storage: Self, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            const generation = storage.generationOf(indexer.index);
            return (generation.active and (generation.current == indexer.generation));
        }

        pub fn activate(storage: *Self, index: Index) ?Index {
            const indexer: Indexer = @fromBackingInt(index);
            const ptr = storage.raw.ptrOf(generation_field, indexer.index);

            const expected = Generation{ .active = false, .current = indexer.generation };
            const new = Generation{ .active = true, .current = indexer.generation +% 1 };

            return if (@cmpxchgStrong(
                i8,
                ptr,
                @backingInt(expected),
                @backingInt(new),
                .acq_rel,
                .monotonic,
            ) == null) @backingInt(Indexer{ .index = indexer.index, .generation = new.current }) else null;
        }

        pub fn deactivate(storage: *Self, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            const ptr = storage.raw.ptrOf(generation_field, indexer.index);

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

        pub fn insert(storage: *Self, index: Storage.Index, value: T) Index {
            inline for (info.field_names) |name| {
                storage.raw.assign(@field(Storage.Field, name), index, @field(value, name));
            }
            return @backingInt(Indexer{ .index = index, .generation = storage.generationOf(index).current });
        }

        pub fn get(storage: Self, index: Index) !T {
            const indexer: Indexer = @fromBackingInt(index);
            return if (storage.valid(index)) data: {
                var result: T = undefined;
                inline for (info.field_names) |name| {
                    @field(result, name) = storage.raw.item(@field(Storage.Field, name), indexer.index);
                }

                break :data result;
            } else error.IndexOutOfBound;
        }

        pub inline fn set(storage: *Self, index: Index, value: T) !void {
            const indexer: Indexer = @fromBackingInt(index);
            if (!storage.valid(index)) return error.IndexOutOfBound;

            inline for (info.field_names) |name| {
                storage.raw.assign(@field(Storage.Field, name), indexer.index, @field(value, name));
            }
        }
    };
}
