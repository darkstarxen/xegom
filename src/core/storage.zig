const std = @import("std");

const fmt = std.fmt;
const mem = std.mem;
const math = std.math;
const meta = std.meta;

const Allocator = mem.Allocator;

const assert = std.debug.assert;
const expect = std.testing.expect;

pub fn Struct(comptime T: type, comptime I: type) type {
    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        pub const Index = I;
        pub const Field = meta.FieldEnum(T);

        const info = switch (@typeInfo(T)) {
            .@"struct" => |tmp| tmp,
            else => @compileError("StructStorage only supports structs."),
        };
        const offsets = offsets: {
            var tmp: [info.field_names.len]usize = @splat(0);
            for (1..tmp.len) |i| {
                tmp[i] = tmp[i - 1] + (sizeOf(i - 1) * capacity);
            }

            break :offsets tmp;
        };

        pub const capacity = math.maxInt(Index) + 1;
        pub const size = size: {
            var tmp = sizeOf(0);
            for (1..info.field_names.len) |i| {
                tmp += sizeOf(i);
            }

            break :size tmp;
        };
        pub const alignment = alignment: {
            var tmp = alignOf(0);
            for (1..info.field_names.len) |i| {
                tmp = @max(tmp, alignOf(i));
            }

            break :alignment tmp;
        };

        bytes: [size * capacity]u8 align(alignment) = @splat(0),

        fn offsetOf(comptime field: Field) usize {
            return offsets[@backingInt(field)];
        }

        fn sizeOf(comptime field_index: usize) usize {
            return @sizeOf(info.field_types[field_index]);
        }

        fn alignOf(comptime field_index: usize) usize {
            return (info.field_attrs[field_index].@"align" orelse @alignOf(info.field_types[field_index]));
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else items: {
                const ptr: [*]const F = @ptrCast(@alignCast(&storage.bytes[comptime offsetOf(field)]));
                break :items ptr[0..capacity];
            };
        }

        pub inline fn fields(storage: *Self, comptime field: Field) []FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else fields: {
                const ptr: [*]F = @ptrCast(@alignCast(&storage.bytes[comptime offsetOf(field)]));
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
    };
}

test Struct {
    const Persion = struct { id: u32, name: []const u8 };
    const Storage = Struct(Persion, u6);

    const size = @sizeOf(Persion) - (@sizeOf(usize) - 4);

    try expect(Storage.size == size);
    try expect(Storage.capacity == 64);
    try expect(Storage.alignment == @alignOf(Persion));

    var storage = Storage{};
    try expect(storage.bytes.len == (size * Storage.capacity));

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
    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        const Storage = Struct(Item, @Int(.unsigned, bits));
        const Generation = packed struct(u8) { current: u7, active: bool };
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
            var field_attrs: [field_count]std.lang.Type.Struct.FieldAttributes = undefined;

            field_attrs[last_field] = .{};
            field_types[last_field] = Generation;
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
            .@"struct" => |tmp| tmp,
            else => @compileError("TrackingStorage only supports structs."),
        };
        const generation_field_name = fmt.comptimePrint("generation_{}_{}", .{ T, @sizeOf(T) });

        pub const capacity = Storage.capacity;
        pub const max_index = math.maxInt(Index);

        raw: Storage = .{},

        inline fn indexOf(index: Index) Storage.Index {
            const indexer: Indexer = @fromBackingInt(index);
            return indexer.index;
        }

        pub inline fn item(storage: Self, comptime field: Field, index: Index) FieldType(field) {
            return storage.raw.items(@field(Storage.Field, @tagName(field)))[indexOf(index)];
        }

        pub inline fn assign(storage: *Self, comptime field: Field, index: Index, value: FieldType(field)) void {
            storage.raw.fields(@field(Storage.Field, @tagName(field)))[indexOf(index)] = value;
        }

        inline fn generationOf(storage: Self, index: Storage.Index) Generation {
            return storage.raw.items(@field(Storage.Field, generation_field_name))[index];
        }

        pub inline fn active(storage: Self, index: Index) bool {
            return storage.generationOf(indexOf(index)).active;
        }

        pub inline fn valid(storage: Self, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            return (storage.generationOf(indexer.index).current == indexer.generation);
        }

        pub fn toggle(storage: *Self, index: Index) Index {
            var indexer: Indexer = @fromBackingInt(index);
            const generation = &storage.raw.fields(@field(
                Storage.Field,
                generation_field_name,
            ))[indexer.index];

            if (generation.current == indexer.generation) {
                generation.active = !generation.active;
                generation.current +%= @intFromBool(generation.active);

                indexer.generation = generation.current;
            }

            return @backingInt(indexer);
        }

        inline fn valueOf(storage: Self, index: Storage.Index) T {
            var result: T = undefined;
            inline for (info.field_names) |name| {
                @field(result, name) = storage.raw.items(@field(Storage.Field, name))[index];
            }

            return result;
        }

        inline fn assignAt(storage: *Self, index: Storage.Index, value: T) void {
            inline for (info.field_names) |name| {
                storage.raw.fields(@field(Storage.Field, name))[index] = @field(value, name);
            }
        }

        pub fn insert(storage: *Self, index: Storage.Index, value: T) Index {
            storage.assignAt(index, value);
            return @backingInt(Indexer{ .index = index, .generation = storage.generationOf(index).current });
        }

        pub fn get(storage: Self, index: Index) T {
            return storage.valueOf(indexOf(index));
        }

        pub inline fn set(storage: *Self, index: Index, value: T) void {
            assert(index == storage.insert(indexOf(index), value));
        }
    };
}

test Tracking {
    const Memory = struct { handle: u32, size: u64, offset: u64 };
    const Storage = Tracking(Memory, 6);

    try expect(Storage.capacity == 64);
    try expect(Storage.max_index == math.maxInt(@Int(.unsigned, 13)));

    var storage = Storage{};
    const m1_inactive = storage.insert(0, .{ .handle = 1, .size = 4, .offset = 8 });

    try expect(storage.valid(m1_inactive));
    try expect(!storage.active(m1_inactive));

    const m1_active = storage.toggle(m1_inactive);
    try expect(m1_inactive != m1_active);
    try expect(storage.valid(m1_active));
    try expect(storage.active(m1_active));
    try expect(!storage.valid(m1_inactive));

    try expect(m1_active == storage.toggle(m1_active));

    const m1 = storage.toggle(m1_active);
    try expect(storage.item(.handle, m1) == 1);
    try expect(storage.item(.size, m1) == 4);
    try expect(storage.item(.offset, m1) == 8);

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
