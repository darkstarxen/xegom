const std = @import("std");

const meta = std.meta;

const assert = std.debug.assert;
const expect = std.testing.expect;

pub const Generation = packed struct(u8) {
    active: bool,
    current: u7 = 127,
};

pub fn Index(comptime bits: u16) type {
    return packed struct(@Int(.unsigned, bits + 7)) {
        pub const I = @Int(.unsigned, bits);

        index: I,
        generation: u7 = 127,
    };
}

pub fn Struct(comptime T: type, comptime I: type) type {
    return struct {
        const Self = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        pub const Field = meta.FieldEnum(T);

        const field_attrs = @typeInfo(T).@"struct".field_attrs;
        const field_names = @typeInfo(T).@"struct".field_names;
        const field_types = @typeInfo(T).@"struct".field_types;
        const field_offsets = offsets: {
            var tmp: [field_names.len]usize = @splat(0);
            for (1..field_names.len) |field_index| {
                tmp[field_index] = tmp[field_index - 1] + (sizeOf(field_index - 1) * capacity);
            }

            break :offsets tmp;
        };

        const size = size: {
            var tmp = sizeOf(0);
            for (1..field_names.len) |field_index| {
                tmp += sizeOf(field_index);
            }

            break :size tmp;
        };
        const alignment = alignment: {
            var tmp = alignOf(0);
            for (1..field_names.len) |field_index| {
                tmp = @max(tmp, alignOf(field_index));
            }

            break :alignment tmp;
        };

        pub const capacity = std.math.maxInt(I) + 1;

        bytes: [size * capacity]u8 align(alignment) = @splat(0),

        fn offsetOf(comptime field: Field) usize {
            return field_offsets[@backingInt(field)];
        }

        fn sizeOf(comptime field_index: usize) usize {
            return @sizeOf(field_types[field_index]);
        }

        fn alignOf(comptime field_index: usize) usize {
            return (field_attrs[field_index].@"align" orelse @alignOf(field_types[field_index]));
        }

        pub inline fn items(storage: Self, comptime field: Field) []const FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else items: {
                const ptr: [*]const F = @ptrCast(@alignCast(storage.bytes[offsetOf(field)..].ptr));
                break :items ptr[0..capacity];
            };
        }

        pub inline fn fields(storage: *Self, comptime field: Field) []FieldType(field) {
            const F = FieldType(field);
            return if (@sizeOf(F) == 0) &[_]F{} else items: {
                const ptr: [*]F = @ptrCast(@alignCast(storage.bytes[offsetOf(field)..].ptr));
                break :items ptr[0..capacity];
            };
        }

        pub fn set(storage: *Self, index: I, value: T) void {
            inline for (0..field_names.len) |field_index| {
                storage.fields(@fromBackingInt(@intCast(field_index)))[index] = @field(value, field_names[field_index]);
            }
        }

        pub fn get(storage: Self, index: I) T {
            var result: T = undefined;
            inline for (0..field_names.len) |field_index| {
                @field(result, field_names[field_index]) = storage.items(@fromBackingInt(@intCast(field_index)))[index];
            }

            return result;
        }
    };
}

pub fn Tracking(comptime T: type, comptime bits: u16) type {
    return struct {
        const root = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        const Indexer = Index(bits);
        const Storage = Struct(Elem, Indexer.I);
        const Elem = switch (@typeInfo(T)) {
            .@"struct" => |info| Elem: {
                const last_field = info.field_names.len;
                const field_count = last_field + 1;

                var field_types: [field_count]type = undefined;
                var field_names: [field_count][]const u8 = undefined;
                var field_attrs: [field_count]std.lang.Type.Struct.FieldAttributes = undefined;

                field_attrs[last_field] = .{};
                field_types[last_field] = Generation;
                field_names[last_field] = "generation";

                for (0..last_field) |field_index| {
                    field_attrs[field_index] = info.field_attrs[field_index];
                    field_names[field_index] = info.field_names[field_index];
                    field_types[field_index] = info.field_types[field_index];
                }

                break :Elem @Struct(.auto, null, &field_names, &field_types, &field_attrs);
            },
            .@"union" => |info| struct {
                pub const Bare = meta.BareUnion(T);
                pub const Tag = info.tag_type orelse void;

                tag: Tag,
                data: Bare,
                generation: Generation,
            },
            else => @compileError("TrackingStorage only supports structs and unions"),
        };

        pub const Field = switch (@typeInfo(T)) {
            .@"struct" => |info| Field: {
                const IntTag = meta.BackingInt(Storage.Field);

                var field_values: [info.field_names.len]IntTag = undefined;
                for (info.field_names, 0..) |name, field_index| {
                    field_values[field_index] = @backingInt(@field(Storage.Field, name));
                }

                break :Field @Enum(IntTag, .exhaustive, info.field_names, &field_values);
            },
            .@"union" => Field: {
                const IntTag = meta.BackingInt(Storage.Field);
                const field_count = if (Elem.Tag == void) 1 else 2;

                var field_values: [field_count]IntTag = undefined;
                var field_names: [field_count][]const u8 = undefined;

                field_names[0] = "data";
                if (field_count == 2) {
                    field_names[1] = "tag";
                }

                for (field_names, 0..) |name, field_index| {
                    field_values[field_index] = @backingInt(@field(Storage.Field, name));
                }

                break :Field @Enum(IntTag, .exhaustive, &field_names, &field_values);
            },
            else => @compileError("TrackingStorage only supports structs and unions"),
        };
        pub const I = meta.BackingInt(Indexer);

        raw: Storage = .{},

        pub inline fn items(storage: root, comptime field: Field) []const FieldType(field) {
            return storage.raw.items(@fromBackingInt(@backingInt(field)));
        }

        pub inline fn fields(storage: *root, comptime field: Field) []FieldType(field) {
            return storage.raw.fields(@fromBackingInt(@backingInt(field)));
        }

        pub fn valid(storage: root, index: I) bool {
            const indexer: Indexer = @fromBackingInt(index);
            const generation = storage.raw.items(.generation)[indexer.index];
            return (generation.active and (generation.current == indexer.generation));
        }

        pub fn toggle(storage: *root, index: I) I {
            var indexer: Indexer = @fromBackingInt(index);
            const generation = &storage.raw.fields(.generation)[indexer.index];

            if (generation.current == indexer.generation) {
                generation.active = !generation.active;
                generation.current +%= @intFromBool(generation.active);

                indexer.generation = generation.current;
            }

            return @backingInt(indexer);
        }

        fn read(storage: root, index: Indexer.I) T {
            var result: T = undefined;
            switch (@typeInfo(T)) {
                .@"struct" => |info| inline for (info.field_names) |name| {
                    @field(result, name) = storage.items(@field(Field, name))[index];
                },
                .@"union" => {
                    const data = storage.items(.data)[index];
                    result = if (Elem.Tag == void) data else switch (storage.items(.tag)[index]) {
                        inline else => |tag| @unionInit(
                            T,
                            @tagName(tag),
                            @field(data, @tagName(tag)),
                        ),
                    };
                },
                else => unreachable,
            }

            return result;
        }

        fn write(storage: *root, index: Indexer.I, value: T) void {
            switch (@typeInfo(T)) {
                .@"struct" => |info| inline for (info.field_names) |name| {
                    storage.fields(@field(Field, name))[index] = @field(value, name);
                },
                .@"union" => {
                    var data = value;
                    if (Elem.Tag != void) {
                        const tag = meta.activeTag(value);
                        data = switch (tag) {
                            inline else => |t| @unionInit(
                                Elem.Bare,
                                @tagName(t),
                                @field(value, @tagName(t)),
                            ),
                        };

                        storage.fields(.tag)[index] = tag;
                    }

                    storage.fields(.data)[index] = data;
                },
                else => unreachable,
            }
        }

        pub fn insert(storage: *root, index: Indexer.I, value: T) ?I {
            const generation = storage.raw.items(.generation)[index];
            return if (generation.active) null else write: {
                storage.write(index, value);
                break :write @backingInt(Indexer{ .index = index, .generation = generation.current });
            };
        }

        pub inline fn change(storage: *root, index: I, value: T) void {
            const indexer: Indexer = @fromBackingInt(index);
            _ = storage.insert(indexer.index, value);
        }

        pub fn replace(storage: *root, index: I, value: T) I {
            storage.change(index, value);
            return storage.toggle(index);
        }

        pub fn get(storage: root, index: I) ?T {
            const indexer: Indexer = @fromBackingInt(index);
            return if (storage.valid(index)) storage.read(indexer.index) else null;
        }
    };
}

test "tracking" {
    const Range = struct { size: u32, offset: u32 };
    const Storage = Tracking(Range, 6);

    var storage = Storage{};
    var index = storage.insert(0, .{ .size = 0, .offset = 0 }).?;
    try expect(!storage.valid(index));

    const old_invalid = index;
    index = storage.toggle(index);
    try expect(storage.valid(index));

    try expect(old_invalid == storage.toggle(old_invalid));
    try expect(storage.valid(index));

    try expect(index == storage.toggle(index));
    try expect(!storage.valid(index));

    try expect(old_invalid == storage.toggle(old_invalid));
    try expect(!storage.valid(index));

    index = storage.replace(index, .{ .size = 64, .offset = 0 });
    const range = storage.get(index).?;

    std.log.warn("{}", .{range});
}
