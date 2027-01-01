const std = @import("std");
const core = @import("root.zig");

const assert = std.debug.assert;
const print = std.fmt.comptimePrint;

pub const Options = struct { bits: u16 };
pub fn Struct(comptime T: type, comptime options: Options) type {
    assert((options.bits < 25) and (@sizeOf(T) > 0));

    return struct {
        const root = @This();

        fn FieldType(comptime field: Field) type {
            return @FieldType(T, @tagName(field));
        }

        const Storage = core.storage.Struct(
            if (@hasField(T, next_field_name)) T else core.meta.Inject(T, .{
                .layout = .auto,
                .type = OptionalIndex,
                .name = next_field_name,
                .args = .{ .@"struct" = .{} },
            }),
            @Int(.unsigned, options.bits),
        );
        const OptionalIndex = enum(u32) {
            none = std.math.maxInt(u32),
            _,

            inline fn indexer(optional_index: @This()) Indexer {
                return @fromBackingInt(@backingInt(optional_index));
            }
        };

        pub const Field = std.meta.FieldEnum(T);
        pub const Indexer = packed struct(u32) {
            index: Storage.Index,
            block: @Int(.unsigned, 32 - options.bits),

            inline fn optionalIndex(indexer: @This()) OptionalIndex {
                return @fromBackingInt(@backingInt(indexer));
            }
        };

        const info = switch (@typeInfo(T)) {
            .@"struct" => |i| i,
            else => @compileError(print("'{}' is not a struct", .{T})),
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
        } else print("next_{}_{}", .{ T, @sizeOf(T) });

        pub const min_capacity = Storage.capacity;
        pub const max_capacity = (empty.free.indexer().block - 1) * min_capacity;
        pub const empty = root{ .free = .none, .blocks = .empty };

        free: OptionalIndex,
        blocks: std.ArrayList(*Storage),

        pub fn deinit(pool: *root, allocator: std.mem.Allocator) void {
            defer pool.blocks.deinit(allocator);
            for (pool.blocks.items) |storage| allocator.destroy(storage);
        }

        pub fn grow(pool: *root, allocator: std.mem.Allocator) !void {
            if (pool.blocks.items.len == empty.free.indexer().block)
                return error.OutOfMemory;

            const storage = try allocator.create(Storage);
            errdefer allocator.destroy(storage);

            var indexer = Indexer{
                .index = undefined,
                .block = @intCast(pool.blocks.items.len),
            };
            try pool.blocks.insert(allocator, indexer.block, storage);

            storage.init();
            for (1..Storage.capacity) |i| {
                indexer.index = @intCast(i - 1);
                setNext(storage, @intCast(i), indexer.optionalIndex());
            }

            defer pool.free = indexer.optionalIndex();
            setNext(storage, 0, pool.free);
        }

        pub fn items(pool: root, comptime field: Field, indexer: Indexer) []const FieldType(field) {
            const storage = pool.blocks.items[indexer.block];
            return storage.items(@field(Storage.Field, @tagName(field)));
        }

        pub fn fields(pool: root, comptime field: Field, indexer: Indexer) []FieldType(field) {
            const storage = pool.blocks.items[indexer.block];
            return storage.fields(@field(Storage.Field, @tagName(field)));
        }

        pub fn get(pool: root, indexer: Indexer) T {
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            return if (@hasField(T, next_field_name))
                storage.get(indexer.index)
            else data: {
                var result: T = undefined;
                inline for (info.field_names) |name| {
                    @field(result, name) = storage.items(@field(Storage.Field, name))[indexer.index];
                }

                break :data result;
            };
        }

        pub fn set(pool: root, indexer: Indexer, value: T) void {
            assert(indexer.block < pool.blocks.items.len);

            const storage = pool.blocks.items[indexer.block];
            if (@hasField(T, next_field_name))
                storage.set(indexer.index, value)
            else {
                inline for (info.field_names) |name| {
                    storage.fields(@field(Storage.Field, name))[indexer.index] = @field(value, name);
                }
            }
        }

        inline fn getNext(storage: *Storage, index: Storage.Index) OptionalIndex {
            return if (!@hasField(T, next_field_name))
                storage.items(next_field)[index]
            else
                getNextPtr(storage, index).*;
        }

        inline fn setNext(storage: *Storage, index: Storage.Index, next: OptionalIndex) void {
            if (!@hasField(T, next_field_name)) {
                storage.fields(next_field)[index] = next;
            } else {
                getNextPtr(storage, index).* = next;
            }
        }

        inline fn getNextPtr(storage: *Storage, index: Storage.Index) *OptionalIndex {
            return @ptrCast(@alignCast(&storage.fields(next_field)[index]));
        }

        pub fn append(pool: *root, allocator: std.mem.Allocator, value: T) !Indexer {
            if (pool.free == .none) try pool.grow(allocator);

            const indexer = pool.free.indexer();
            const storage = pool.blocks.items[indexer.block];

            pool.free = getNext(storage, indexer.index);
            if (@hasField(T, next_field_name))
                storage.set(indexer.index, value)
            else {
                inline for (info.field_names) |name| {
                    storage.fields(@field(Storage.Field, name))[indexer.index] = @field(value, name);
                }
            }

            return indexer;
        }

        pub fn remove(pool: *root, indexer: Indexer) void {
            assert(indexer.block < pool.blocks.items.len);

            defer pool.free = indexer.optionalIndex();
            setNext(pool.blocks.items[indexer.block], indexer.index, pool.free);
        }

        pub fn pop(pool: *root, indexer: Indexer) T {
            assert(indexer.block < pool.blocks.items.len);

            defer pool.free = indexer.optionalIndex();
            const storage = pool.blocks.items[indexer.block];
            defer setNext(storage, indexer.index, pool.free);

            return if (@hasField(T, next_field_name))
                storage.get(indexer.index)
            else data: {
                var result: T = undefined;
                inline for (info.field_names) |name| {
                    @field(result, name) = storage.items(@field(Storage.Field, name))[indexer.index];
                }

                break :data result;
            };
        }
    };
}

pub const PoolOptions = Options;
pub fn Pool(comptime T: type, comptime options: PoolOptions) type {
    assert((options.bits < 25) and (@sizeOf(T) > 0));

    return switch (@typeInfo(T)) {
        .@"struct" => Struct(T, .{ .bits = options.bits }),
        else => |info| struct {
            const Self = @This();

            const FieldType = BackingPool.FieldType;
            const BackingPool = Struct(Item, .{ .bits = options.bits });
            const Item = if (info == .@"union") TaggedUnion: {
                if (info.@"union".tag_type) |Tag| break :TaggedUnion struct {
                    const Bare = std.meta.BareUnion(T);

                    tag: Tag,
                    data: Bare,

                    fn from(data: T) @This() {
                        const tag = std.meta.activeTag(data);
                        return .{
                            .tag = tag,
                            .data = switch (tag) {
                                inline else => |t| @unionInit(
                                    Bare,
                                    @tagName(t),
                                    @field(data, @tagName(t)),
                                ),
                            },
                        };
                    }

                    fn to(it: @This()) T {
                        return switch (it.tag) {
                            inline else => |t| @unionInit(
                                T,
                                @tagName(t),
                                @field(it.data, @tagName(t)),
                            ),
                        };
                    }
                };
            } else struct {
                data: T,

                inline fn from(data: T) @This() {
                    return .{ .data = data };
                }

                inline fn to(it: @This()) T {
                    return it.data;
                }
            };

            pub const Field = BackingPool.Field;
            pub const Indexer = BackingPool.Indexer;

            pub const min_capacity = BackingPool.min_capacity;
            pub const max_capacity = BackingPool.max_capacity;
            pub const empty = Self{ .raw = .empty };

            raw: BackingPool,

            pub fn deinit(pool: *Self, allocator: std.mem.Allocator) void {
                pool.raw.deinit(allocator);
            }

            pub fn grow(pool: *Self, allocator: std.mem.Allocator) !void {
                try pool.raw.grow(allocator);
            }

            pub fn items(pool: Self, comptime field: Field, indexer: Indexer) []const FieldType(field) {
                return pool.raw.items(field, indexer);
            }

            pub fn fields(pool: Self, comptime field: Field, indexer: Indexer) []FieldType(field) {
                return pool.raw.fields(field, indexer);
            }

            pub fn get(pool: Self, indexer: Indexer) T {
                return pool.raw.get(indexer).to();
            }

            pub fn set(pool: Self, indexer: Indexer, value: T) void {
                pool.raw.set(indexer, .from(value));
            }

            pub fn append(pool: *Self, allocator: std.mem.Allocator, value: T) !Indexer {
                return pool.raw.append(allocator, .from(value));
            }

            pub fn remove(pool: *Self, indexer: Indexer) void {
                pool.raw.remove(indexer);
            }

            pub fn pop(pool: *Self, indexer: Indexer) T {
                return pool.raw.pop(indexer).to();
            }
        },
    };
}
