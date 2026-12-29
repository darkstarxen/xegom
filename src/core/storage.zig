const std = @import("std");

const fmt = std.fmt;
const mem = std.mem;
const math = std.math;
const meta = std.meta;
const atomic = std.atomic;
const testing = std.testing;

const Atomic = atomic.Value;
const Allocator = mem.Allocator;
const FieldAttributes = std.lang.Type.Struct.FieldAttributes;

const expect = testing.expect;
const assert = std.debug.assert;

pub fn Struct(comptime T: type, comptime I: type) type {
    assert((I != u0) and (@sizeOf(T) > 0));

    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        pub const Index = I;
        pub const Field = meta.FieldEnum(T);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |struct_info| struct_info,
            else => @compileError("StructStorage only supports structs."),
        };

        const len = len: {
            var struct_size = sizeOf(0);
            for (1..info.field_names.len) |i| {
                struct_size += sizeOf(i);
            }

            break :len (struct_size * capacity);
        };

        const offsets = offsets: {
            var field_offsets: [info.field_names.len]usize = @splat(0);
            for (1..field_offsets.len) |i| {
                field_offsets[i] = field_offsets[i - 1] + (sizeOf(i - 1) * capacity);
            }

            break :offsets field_offsets;
        };

        const alignment = alignment: {
            var struct_max_alignment = alignOf(0);
            for (1..info.field_names.len) |i| {
                struct_max_alignment = @max(struct_max_alignment, alignOf(i));
            }

            break :alignment struct_max_alignment;
        };

        pub const capacity = math.maxInt(Index) + 1;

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

test Struct {
    const Persion = struct { id: u32, name: []const u8 };
    const Storage = Struct(Persion, u6);

    var storage = Storage{};
    for (storage.items(.id), storage.items(.name)) |id, name| {
        try expect(id == 0);
        try expect(name.len == 0);
    }

    storage.fields(.id)[32] = 23;
    storage.fields(.name)[32] = "p23";
    storage.set(0, .{ .id = 1, .name = "p1" });
    storage.set(54, .{ .id = 89, .name = "p89" });

    for (storage.items(.id), storage.items(.name), 0..) |id, name, i| {
        if (i == 0) {
            try expect(id == 1);
            try expect(mem.eql(u8, name, "p1"));
        } else if (i == 32) {
            try expect(id == 23);
            try expect(mem.eql(u8, name, "p23"));
        } else if (i == 54) {
            try expect(id == 89);
            try expect(mem.eql(u8, name, "p89"));
        } else {
            try expect(id == 0);
            try expect(name.len == 0);
        }
    }

    var persion = storage.get(0);
    try expect(persion.id == 1);
    try expect(mem.eql(u8, persion.name, "p1"));

    persion = storage.get(32);
    try expect(persion.id == 23);
    try expect(mem.eql(u8, persion.name, "p23"));

    persion = storage.get(54);
    try expect(persion.id == 89);
    try expect(mem.eql(u8, persion.name, "p89"));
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
        const Item = Item: {
            if (@hasField(T, generation_field_name)) @compileError(fmt.comptimePrint(
                "'{}' has field '{}' that TrackingStorage does not support.",
                .{ T, generation_field_name },
            ));

            const last_field = info.field_names.len;
            const field_count = last_field + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]FieldAttributes = undefined;

            field_types[last_field] = i8;
            field_attrs[last_field] = .{};
            field_names[last_field] = generation_field_name;

            for (0..last_field) |i| {
                field_attrs[i] = info.field_attrs[i];
                field_names[i] = info.field_names[i];
                field_types[i] = info.field_types[i];
            }

            break :Item @Struct(.auto, null, &field_names, &field_types, &field_attrs);
        };

        pub const Field = meta.FieldEnum(T);
        pub const Index = @Int(.unsigned, bits + 7);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |struct_info| struct_info,
            else => @compileError("TrackingStorage only supports structs."),
        };

        const generation_field = @field(Storage.Field, generation_field_name);
        const generation_field_name = fmt.comptimePrint("generation_{}_{}", .{ T, @sizeOf(T) });

        pub const capacity = Storage.capacity;

        raw: Storage = .{},

        pub inline fn indexOf(index: Index) Storage.Index {
            const indexer: Indexer = @fromBackingInt(index);
            return indexer.index;
        }

        pub inline fn init(storage: *Self) void {
            storage.raw.init();
        }

        pub inline fn item(storage: Self, comptime field: Field, index: Index) FieldType(field) {
            return storage.raw.item(@field(Storage.Field, @tagName(field)), indexOf(index));
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            return storage.raw.items(@field(Storage.Field, @tagName(field)));
        }

        pub inline fn ptrOf(storage: *Self, comptime field: Field, index: Index) *FieldType(field) {
            return storage.raw.ptrOf(@field(Storage.Field, @tagName(field)), indexOf(index));
        }

        pub inline fn assign(storage: *Self, comptime field: Field, index: Index, value: FieldType(field)) void {
            storage.raw.assign(@field(Storage.Field, @tagName(field)), indexOf(index), value);
        }

        pub inline fn fields(storage: *Self, comptime field: Field) []FieldType(field) {
            return storage.raw.fields(@field(Storage.Field, @tagName(field)));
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
            return storage.generationOf(indexOf(index)).active;
        }

        pub inline fn valid(storage: Self, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            const generation = storage.generationOf(indexer.index);
            return (generation.active and (generation.current == indexer.generation));
        }

        pub fn activate(storage: *Self, index: Index) Index {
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
            ) == null) @backingInt(Indexer{ .index = indexer.index, .generation = new.current }) else index;
        }

        pub fn deactivate(storage: *Self, index: Index) void {
            const indexer: Indexer = @fromBackingInt(index);
            const ptr = storage.raw.ptrOf(generation_field, indexer.index);

            const expected = Generation{ .active = true, .current = indexer.generation };
            const new = Generation{ .active = false, .current = indexer.generation };

            _ = @cmpxchgStrong(
                i8,
                ptr,
                @backingInt(expected),
                @backingInt(new),
                .acq_rel,
                .monotonic,
            );
        }

        pub fn toggle(storage: *Self, index: Index) Index {
            const indexer: Indexer = @fromBackingInt(index);
            const ptr = storage.raw.ptrOf(generation_field, indexer.index);

            const status = @atomicLoad(i8, ptr, .acquire) >= 0;
            const expected = Generation{ .active = !status, .current = indexer.generation };
            const new = Generation{ .active = status, .current = indexer.generation +% @intFromBool(status) };

            return if (@cmpxchgStrong(
                i8,
                ptr,
                @backingInt(expected),
                @backingInt(new),
                .acq_rel,
                .monotonic,
            ) == null) @backingInt(Indexer{ .index = indexer.index, .generation = new.current }) else index;
        }

        pub fn insert(storage: *Self, index: Storage.Index, value: T) Index {
            inline for (info.field_names) |name| {
                storage.raw.assign(@field(Storage.Field, name), index, @field(value, name));
            }
            return @backingInt(Indexer{ .index = index, .generation = storage.generationOf(index).current });
        }

        pub fn get(storage: Self, index: Index) T {
            var result: T = undefined;
            inline for (info.field_names) |name| {
                @field(result, name) = storage.raw.item(@field(Storage.Field, name), indexOf(index));
            }

            return result;
        }

        pub inline fn set(storage: *Self, index: Index, value: T) void {
            assert(index == storage.insert(indexOf(index), value));
        }
    };
}

test Tracking {
    const Memory = struct { handle: u32, size: u64, offset: u64 };
    const Storage = Tracking(Memory, 6);

    var storage = Storage{};
    const m1_inactive = storage.insert(0, .{ .handle = 1, .size = 4, .offset = 8 });

    _ = storage.bitmap();
    try expect(!storage.active(m1_inactive));

    const m1_active = storage.activate(m1_inactive);
    try expect(m1_inactive != m1_active);
    try expect(storage.valid(m1_active));

    try expect(storage.active(m1_inactive));
    try expect(m1_active == storage.toggle(m1_active));

    const m1 = storage.activate(m1_active);
    try expect(storage.item(.handle, m1) == 1);
    try expect(storage.item(.size, m1) == 4);
    try expect(storage.item(.offset, m1) == 8);

    storage.deactivate(m1);
    assert(!storage.valid(m1));

    const m1_metadata = storage.get(m1);
    try expect(m1_metadata.handle == 1);
    try expect(m1_metadata.size == 4);
    try expect(m1_metadata.offset == 8);

    storage.assign(.handle, m1, 3);
    storage.assign(.size, m1, 32);
    storage.assign(.offset, m1, 64);

    try expect(storage.item(.handle, m1) == 3);
    try expect(storage.item(.size, m1) == 32);
    try expect(storage.item(.offset, m1) == 64);

    const m2 = storage.insert(32, .{ .handle = 23, .size = 512, .offset = 1024 });
    const m3 = storage.insert(54, .{ .handle = 89, .size = 2048, .offset = 10240 });

    try expect(storage.item(.handle, m1) == 3);
    try expect(storage.item(.size, m1) == 32);
    try expect(storage.item(.offset, m1) == 64);

    try expect(storage.item(.handle, m2) == 23);
    try expect(storage.item(.size, m2) == 512);
    try expect(storage.item(.offset, m2) == 1024);

    try expect(storage.item(.handle, m3) == 89);
    try expect(storage.item(.size, m3) == 2048);
    try expect(storage.item(.offset, m3) == 10240);

    storage.set(m3, .{ .handle = 49, .size = 128, .offset = 32 });
    try expect(storage.item(.handle, m3) == 49);
    try expect(storage.item(.size, m3) == 128);
    try expect(storage.item(.offset, m3) == 32);
}

pub const PoolOptions = struct { bits: u16 };
pub fn StructPool(comptime T: type, comptime options: PoolOptions) type {
    assert((options.bits < 25) and (@sizeOf(T) > 0));

    return struct {
        const root = @This();

        const Storage = Tracking(Item, options.bits);
        const Indexer = packed struct(u32) {
            index: Storage.Index,
            block: @Int(.unsigned, 32 - (options.bits + 7)),

            inline fn optionalIndex(indexer: @This()) OptionalIndex {
                return @fromBackingInt(@backingInt(indexer));
            }
        };

        const OptionalIndex = enum(u32) {
            none = math.maxInt(u32),
            _,

            inline fn indexer(optional_index: @This()) Indexer {
                return @fromBackingInt(@backingInt(optional_index));
            }
        };

        const Item = if (@hasField(T, next_field_name)) T else Item: {
            const last_field = info.field_names.len;
            const field_count = last_field + 1;

            var field_types: [field_count]type = undefined;
            var field_names: [field_count][]const u8 = undefined;
            var field_attrs: [field_count]FieldAttributes = undefined;

            field_attrs[last_field] = .{};
            field_types[last_field] = OptionalIndex;
            field_names[last_field] = next_field_name;

            for (0..last_field) |i| {
                field_attrs[i] = info.field_attrs[i];
                field_names[i] = info.field_names[i];
                field_types[i] = info.field_types[i];
            }

            break :Item @Struct(.auto, null, &field_names, &field_types, &field_attrs);
        };

        const info = switch (@typeInfo(T)) {
            .@"struct" => |struct_info| struct_info,
            else => @compileError("StructPool only supports structs."),
        };

        const next_field = @field(Storage.Field, next_field_name);
        const next_field_name = if (@sizeOf(T) >= @sizeOf(OptionalIndex)) for (
            info.field_attrs,
            info.field_names,
            info.field_types,
        ) |attrs, name, F| {
            if (@sizeOf(F) < @sizeOf(OptionalIndex)) continue;

            const alignment = attrs.@"align" orelse @alignOf(F);
            if (alignment >= @alignOf(OptionalIndex)) break name;
        } else name: {
            const name = fmt.comptimePrint("next_{}_{}", .{ T, @sizeOf(T) });
            if (@hasField(T, name)) @compileError(fmt.comptimePrint(
                "'{}' has field '{}' that StructPool does not support.",
                .{ T, name },
            ));

            break :name name;
        };

        pub const min_capacity = Storage.capacity;
        pub const max_capacity = (OptionalIndex.none.indexer().block - 1) * min_capacity;
        pub const empty = root{ .free = .none, .blocks = .empty };

        free: OptionalIndex,
        blocks: std.ArrayList(*Storage),

        pub fn deinit(pool: *root, allocator: Allocator) void {
            defer pool.blocks.deinit(allocator);
            for (pool.blocks.items) |storage| allocator.destroy(storage);
        }

        pub fn grow(pool: *root, allocator: Allocator) !void {
            if (pool.blocks.items.len == OptionalIndex.none.indexer().block)
                return error.OutOfMemory;

            const storage = try allocator.create(Storage);
            errdefer allocator.destroy(storage);

            var indexer = Indexer{
                .index = undefined,
                .block = @intCast(pool.blocks.items.len),
            };
            try pool.blocks.insert(allocator, indexer.block, storage);

            storage.init();
            for (0..Storage.capacity) |i| {
                var item: Item = undefined;
                const next: *OptionalIndex = @ptrCast(@alignCast(&@field(item, next_field_name)));

                next.* = pool.free;
                indexer.index = storage.insert(@intCast(i), item);

                pool.free = indexer.optionalIndex();
            }
        }

        pub fn get(pool: root, index: u32) ?T {
            const indexer: Indexer = @fromBackingInt(index);
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            return if (storage.valid(indexer.index)) data: {
                var result: T = undefined;
                inline for (info.field_names) |name| {
                    @field(result, name) = storage.item(@field(Storage.Field, name), indexer.index);
                }

                break :data result;
            } else null;
        }

        pub fn set(pool: root, index: u32, value: T) !void {
            const indexer: Indexer = @fromBackingInt(index);
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            if (storage.valid(indexer.index)) {
                inline for (info.field_names) |name| {
                    storage.assign(@field(Storage.Field, name), indexer.index, @field(value, name));
                }
            } else return error.IndexOutOfBound;
        }

        inline fn nextOf(storage: *Storage, index: Storage.Index) OptionalIndex {
            return nextPtrOf(storage, index).*;
        }

        inline fn nextPtrOf(storage: *Storage, index: Storage.Index) *OptionalIndex {
            return @ptrCast(@alignCast(storage.ptrOf(next_field, index)));
        }

        pub fn append(pool: *root, allocator: Allocator, value: T) !u32 {
            if (pool.free == .none) try pool.grow(allocator);

            var free = pool.free.indexer();
            const storage = pool.blocks.items[free.block];

            const index = free.index;
            assert(!storage.active(index));

            pool.free = nextOf(storage, index);
            inline for (info.field_names) |name| {
                storage.assign(@field(Storage.Field, name), index, @field(value, name));
            }

            free.index = storage.activate(index);
            assert(free.index != index);

            return @backingInt(free);
        }

        pub fn remove(pool: *root, index: u32) void {
            var indexer: Indexer = @fromBackingInt(index);
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            if (storage.valid(indexer.index)) {
                storage.deactivate(indexer.index);

                nextPtrOf(storage, indexer.index).* = pool.free;
                pool.free = indexer.optionalIndex();
            }
        }

        pub fn pop(pool: *root, index: u32) ?T {
            var indexer: Indexer = @fromBackingInt(index);
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            return if (storage.valid(indexer.index)) data: {
                storage.deactivate(indexer.index);

                var data: T = undefined;
                inline for (info.field_names) |name| {
                    @field(data, name) = storage.item(@field(Storage.Field, name), indexer.index);
                }

                nextPtrOf(storage, indexer.index).* = pool.free;
                pool.free = indexer.optionalIndex();

                break :data data;
            } else null;
        }
    };
}

pub fn Pool(comptime T: type, comptime options: PoolOptions) type {
    return struct {
        const Self = @This();

        const Item = switch (@typeInfo(T)) {
            .@"struct" => T,
            .@"union" => |union_info| if (union_info.tag_type) |Tag| struct {
                tag: Tag,
                data: meta.BareUnion(T),
            } else struct { data: T },
            else => struct { data: T },
        };

        raw: StructPool(Item, options),
    };
}

test Pool {
    const Memory = struct { handle: u32, size: u64, offset: u64 };
    const MemoryPool = StructPool(Memory, .{ .bits = 6 });

    const gpa = testing.allocator;
    var pool = MemoryPool.empty;
    defer pool.deinit(gpa);

    const m1 = try pool.append(gpa, .{ .handle = 0, .offset = 0, .size = 8 });
    var memory = pool.get(m1).?;

    try expect(memory.handle == 0);
    try expect(memory.offset == 0);
    try expect(memory.size == 8);

    try pool.set(m1, .{ .handle = 1, .offset = 8, .size = 8 });
    memory = pool.get(m1).?;

    try expect(memory.handle == 1);
    try expect(memory.offset == 8);
    try expect(memory.size == 8);

    pool.remove(m1);
    try expect(pool.get(m1) == null);

    const m2 = try pool.append(gpa, memory);
    const m2_memory = pool.pop(m2).?;

    try expect(pool.get(m2) == null);
    try expect(mem.eql(u8, mem.asBytes(&memory), mem.asBytes(&m2_memory)));
}
