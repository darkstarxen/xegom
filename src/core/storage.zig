const std = @import("std");

const math = std.math;
const meta = std.meta;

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

        const field_attrs = @typeInfo(T).@"struct".field_attrs;
        const field_names = @typeInfo(T).@"struct".field_names;
        const field_types = @typeInfo(T).@"struct".field_types;
        const field_offsets = offsets: {
            var tmp: [field_names.len]usize = @splat(0);
            for (1..tmp.len) |i| {
                tmp[i] = tmp[i - 1] + (sizeOf(i - 1) * capacity);
            }

            break :offsets tmp;
        };

        const size = size: {
            var tmp = sizeOf(0);
            for (1..field_names.len) |i| {
                tmp += sizeOf(i);
            }

            break :size tmp;
        };
        const alignment = alignment: {
            var tmp = alignOf(0);
            for (1..field_names.len) |i| {
                tmp = @max(tmp, alignOf(i));
            }

            break :alignment tmp;
        };

        pub const capacity = max_index + 1;
        pub const max_index = math.maxInt(Index);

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
            return if (@sizeOf(F) == 0) &[_]F{} else fields: {
                const ptr: [*]F = @ptrCast(@alignCast(storage.bytes[offsetOf(field)..].ptr));
                break :fields ptr[0..capacity];
            };
        }

        pub fn get(storage: Self, index: Index) T {
            var result: T = undefined;
            inline for (field_names, 0..) |name, i| {
                @field(result, name) = storage.items(@fromBackingInt(@intCast(i)))[index];
            }

            return result;
        }

        pub fn set(storage: *Self, index: Index, value: T) void {
            inline for (field_names, 0..) |name, i| {
                storage.fields(@fromBackingInt(@intCast(i)))[index] = @field(value, name);
            }
        }
    };
}

pub fn Tracking(comptime T: type, comptime bits: u16) type {
    return struct {
        const root = @This();

        const Storage = Struct(Elem, @Int(.unsigned, bits));
        const Generation = packed struct(u8) { current: u7, active: bool };
        const Indexer = packed struct(Index) { generation: u7, index: Storage.Index };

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

                for (0..last_field) |i| {
                    field_attrs[i] = info.field_attrs[i];
                    field_names[i] = info.field_names[i];
                    field_types[i] = info.field_types[i];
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

        pub const Index = @Int(.unsigned, bits + 7);

        pub const capacity = Storage.capacity;
        pub const max_index = math.maxInt(Index);

        raw: Storage = .{},

        fn generationOf(storage: root, index: Storage.Index) Generation {
            return storage.raw.items(.generation)[index];
        }

        pub fn valid(storage: root, index: Index) bool {
            const indexer: Indexer = @fromBackingInt(index);
            const generation = storage.generationOf(indexer.index);
            return (generation.active and (generation.current == indexer.generation));
        }

        pub fn toggle(storage: *root, index: Index) Index {
            var indexer: Indexer = @fromBackingInt(index);
            const generation = &storage.raw.fields(.generation)[indexer.index];

            if (generation.current == indexer.generation) {
                generation.active = !generation.active;
                generation.current +%= @intFromBool(generation.active);

                indexer.generation = generation.current;
            }

            return @backingInt(indexer);
        }

        fn valueOf(storage: root, index: Storage.Index) T {
            var result: T = undefined;
            switch (@typeInfo(T)) {
                .@"struct" => |info| inline for (info.field_names) |name| {
                    @field(result, name) = storage.raw.items(@field(Storage.Field, name))[index];
                },
                .@"union" => {
                    const data = storage.raw.items(.data)[index];
                    result = if (Elem.Tag == void) data else switch (storage.raw.items(.tag)[index]) {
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

        fn assignAt(storage: *root, index: Storage.Index, value: T) void {
            switch (@typeInfo(T)) {
                .@"struct" => |info| inline for (info.field_names) |name| {
                    storage.raw.fields(@field(Storage.Field, name))[index] = @field(value, name);
                },
                .@"union" => {
                    storage.raw.fields(.data)[index] = if (Elem.Tag == void) value else data: {
                        const tag = meta.activeTag(value);
                        storage.raw.fields(.tag)[index] = tag;
                        break :data switch (tag) {
                            inline else => |t| @unionInit(
                                Elem.Bare,
                                @tagName(t),
                                @field(value, @tagName(t)),
                            ),
                        };
                    };
                },
                else => unreachable,
            }
        }

        pub fn insert(storage: *root, index: Storage.Index, value: T) ?Index {
            const generation = storage.generationOf(index);
            return if (generation.active) null else assign: {
                storage.assignAt(index, value);
                break :assign @backingInt(Indexer{ .index = index, .generation = generation.current });
            };
        }

        pub inline fn change(storage: *root, index: Index, value: T) void {
            const indexer: Indexer = @fromBackingInt(index);
            _ = storage.insert(indexer.index, value);
        }

        pub fn replace(storage: *root, index: Index, value: T) Index {
            storage.change(index, value);
            return storage.toggle(index);
        }

        pub fn get(storage: root, index: Index) ?T {
            const indexer: Indexer = @fromBackingInt(index);
            return if (storage.valid(index)) storage.valueOf(indexer.index) else null;
        }
    };
}
